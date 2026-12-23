import Foundation

// MARK: - Chercher un lieu de météo par son nom (P3 : le lieu devient un réglage)
//
// Le géocodage d'Open-Meteo (`geocoding-api.open-meteo.com/v1/search`) : le MÊME fournisseur que les prévisions, sans clé ni
// compte, donc rien de plus à configurer pour la personne ni de secret à garder. On n'en garde que ce que les prévisions
// demandent (`LieuMeteo` : nom, coordonnées, fuseau) et de quoi distinguer deux homonymes dans la liste (département, pays).
//
// Le transport est une PORTE (`lire`) : les épreuves y mettent un double, aucune ne joint le réseau. Toute réponse qui n'est
// pas une liste de lieux se dit en PHRASE (pas de réseau, délai, refus du service, réponse illisible) : jamais une liste vide
// muette, qui se lirait « ce lieu n'existe pas ».
//
// Alternatives écartées :
//  - `CLGeocoder` (Apple) : il demande l'autorisation de localisation pour certains usages, ne rend pas le fuseau IANA de façon
//    fiable sur macOS 14, et sa limite de débit n'est pas documentée ;
//  - Nominatim (OpenStreetMap) : un fournisseur de plus, avec une politique d'usage (User-Agent identifiant l'application,
//    une requête par seconde) et sans fuseau.

public struct GeocodageMeteo: Sendable {
    /// La porte du réseau : une requête → le corps et la réponse. Les épreuves y mettent un double.
    public typealias Lecteur = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    /// Un lieu proposé par la recherche.
    public struct LieuTrouve: Equatable, Sendable, Identifiable {
        public let id: String
        public let lieu: LieuMeteo
        /// De quoi distinguer deux homonymes (« Lozère, France ») ; vide si le service ne dit rien de plus.
        public let precision: String

        public init(id: String, lieu: LieuMeteo, precision: String) {
            self.id = id; self.lieu = lieu; self.precision = precision
        }
    }

    /// Ce que la recherche rend.
    public enum Reponse: Equatable, Sendable {
        case lieux([LieuTrouve])
        /// Le service a répondu, et aucun lieu ne porte ce nom.
        case aucun
        /// La recherche n'a pas abouti : la phrase dit pourquoi.
        case echec(String)
    }

    /// En dessous, aucune requête : le service ne rend rien d'utile sous 2 caractères.
    static let longueurMinimale = 2
    /// Au-delà, la saisie est coupée : aucun nom de lieu n'est aussi long.
    static let longueurMaximale = 100
    /// Les lieux proposés au plus (des homonymes, rangés par population par le service). Six depuis les suggestions à la
    /// frappe (1/12) : la liste se pose sous le champ et doit tenir dans la fenêtre sans défiler ; au-delà de six, le lieu
    /// voulu est presque toujours un nom à préciser, pas une ligne de plus.
    static let nombreMaximal = 6
    /// Délai d'une recherche : au-delà, elle est dite en échec.
    static let delai: TimeInterval = 10

    let lire: Lecteur

    public init(lire: @escaping Lecteur = { try await URLSession.shared.data(for: $0) }) {
        self.lire = lire
    }

    /// Le texte tel qu'il sera cherché (espaces retirés, coupé), nil sous la longueur minimale.
    static func texteCherche(_ saisie: String) -> String? {
        let net = String(saisie.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longueurMaximale))
        return net.count >= longueurMinimale ? net : nil
    }

    /// La requête pour `texte` (déjà nettoyé), en français.
    static func requete(_ texte: String) -> URLRequest? {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        c?.queryItems = [
            .init(name: "name", value: texte),
            .init(name: "count", value: String(nombreMaximal)),
            .init(name: "language", value: "fr"),
            .init(name: "format", value: "json"),
        ]
        guard let url = c?.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = delai
        return req
    }

    /// Cherche `saisie`. Sous 2 caractères : aucune requête, `.aucun` (l'appelant ne devrait pas demander).
    public func chercher(_ saisie: String) async -> Reponse {
        guard let texte = Self.texteCherche(saisie), let req = Self.requete(texte) else { return .aucun }
        do {
            let (donnees, reponse) = try await lire(req)
            return Self.decoder(donnees, statut: (reponse as? HTTPURLResponse)?.statusCode)
        } catch {
            return .echec(Self.phrase(error))
        }
    }

    // MARK: Décodage (pur)

    private struct Corps: Decodable {
        struct Resultat: Decodable {
            let id: Int?
            let name: String?
            let latitude: Double?
            let longitude: Double?
            let timezone: String?
            let country: String?
            let admin1: String?
            let admin2: String?
        }
        let results: [Resultat]?
        let error: Bool?
        let reason: String?
    }

    static func decoder(_ donnees: Data, statut: Int?) -> Reponse {
        let corps = try? JSONDecoder().decode(Corps.self, from: donnees)
        if let statut, !(200..<300).contains(statut) {
            let raison = corps?.reason.map { " : \($0)" } ?? ""
            return .echec("Le service de géocodage a refusé la recherche (code \(statut)\(raison)).")
        }
        guard let corps else { return .echec("Réponse illisible du service de géocodage.") }
        if corps.error == true {
            return .echec("Le service de géocodage a refusé la recherche" + (corps.reason.map { " : \($0)" } ?? "") + ".")
        }
        // Un lieu sans nom ou sans coordonnées valables n'est jamais proposé (il donnerait une météo de nulle part).
        let lieux: [LieuTrouve] = (corps.results ?? []).compactMap { r in
            guard let nom = r.name, let lat = r.latitude, let lon = r.longitude else { return nil }
            let lieu = LieuMeteo(nom: nom, latitude: lat, longitude: lon, fuseau: r.timezone ?? "")
            guard lieu.estValable else { return nil }
            // Le département (admin2) dit plus que la région pour distinguer deux homonymes ; la région s'il manque.
            let precision = [r.admin2 ?? r.admin1, r.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            return LieuTrouve(id: r.id.map(String.init) ?? "\(lat),\(lon)", lieu: lieu, precision: precision)
        }
        return lieux.isEmpty ? .aucun : .lieux(Array(lieux.prefix(nombreMaximal)))
    }

    /// Une erreur du transport, en phrase.
    static func phrase(_ erreur: Error) -> String {
        switch (erreur as? URLError)?.code {
        case .notConnectedToInternet?, .networkConnectionLost?, .dataNotAllowed?:
            return "Pas de réseau : la recherche reprendra quand le Mac sera en ligne."
        case .timedOut?:
            return "Le service de géocodage n'a pas répondu (\(Int(delai)) s)."
        case .cannotFindHost?, .dnsLookupFailed?, .cannotConnectToHost?:
            return "Le service de géocodage est injoignable."
        default:
            return "La recherche du lieu a échoué."
        }
    }
}
