// LectureCatalogue.swift
//
// Lire l'index du catalogue (PLAN §5, V5 ; décision 6 du brief) :
//
//  - au plus UNE lecture du réseau par jour en tâche de fond (`RaisonLecture.quotidienne`), et une à l'OUVERTURE de la
//    galerie (`ouverture`), elle-même espacée de 10 minutes au moins : rouvrir la page dix fois ne fait pas dix requêtes ;
//  - hors ligne (ou serveur en panne) : la dernière copie SIGNÉE gardée sur disque, RE-VÉRIFIÉE à chaque lecture (une copie
//    dont la signature ne passe plus, parce que le fichier a été retouché ou que la clé a été retirée de l'application, est
//    JETÉE, jamais montrée) ;
//  - une lecture ratée se retente une heure plus tard, pas le lendemain : la raison d'être de cette lecture est aussi de
//    recevoir les retraits ;
//  - un index reçu dont la signature ne passe pas, ou plus ancien que le dernier accepté (`genere`), est ignoré : la copie reste.
//    Le plus récent accepté est noté dans le carnet : effacer la copie ne rouvre pas la porte à un index d'avant ;
//  - catalogue non publié (`ConfigurationCatalogue.estPublie` faux) : AUCUNE requête, aucune copie relue.
//
// L'EXPIRATION. Un réseau hostile peut bloquer l'index, ou resservir sans fin le dernier d'avant un retrait. L'âge se mesure donc
// sur `genere`, la date que la signature couvre, jamais sur la date de lecture. Passé `ageMax` : l'app le DIT, avec le nombre de
// jours, et n'installe plus rien (installer demande le réseau : une simple panne ne prive de rien). Mais elle n'arrête aucun
// plugin : elle ne sait pas distinguer un réseau hostile d'une panne d'Internet, ou de notre serveur, et des plugins sains ne
// paient pas pour elle. Une horloge reculée ferait paraître neuf un index gelé : un `genere` à plus d'un jour dans le futur prouve
// qu'elle est fausse (`catalogue signer` refuse une telle date), et l'index vaut alors comme périmé. Contrepartie pour l'éditeur : signer à nouveau l'index avant `ageMax`, même sans rien changer.
//
// Le téléchargement est injecté (`TelechargeurCatalogue`) : les épreuves passent un faux (aucune requête réelle), l'app le
// vrai (`TelechargementCatalogue.reel`).

import Foundation

/// Télécharge une adresse, en `plafond` octets au plus.
public typealias TelechargeurCatalogue = @Sendable (URL, Int) async -> Result<Data, ErreurCatalogue>

public enum RaisonLecture: String, Sendable {
    /// La lecture de fond : au plus une par jour.
    case quotidienne
    /// La galerie s'ouvre : une lecture, si la précédente a plus de 10 minutes.
    case ouverture
}

/// Pourquoi on ne croit plus la liste des retraits d'un index.
public enum Peremption: Equatable, Sendable {
    /// Signé depuis ce nombre de jours.
    case jours(Int)
    /// Signé dans le futur : c'est l'heure de ce Mac qui ne va pas, et l'âge de l'index ne se connaît plus.
    case horlogeFausse
}

/// Quand lire le réseau. Pur.
public enum PolitiqueLectureCatalogue {
    public static let intervalleQuotidien: TimeInterval = 86_400
    public static let intervalleOuverture: TimeInterval = 600
    /// Après un échec. Un peu moins d'une heure : la boucle de l'app tourne à l'heure, et manquerait son tour d'une seconde.
    public static let intervalleApresEchec: TimeInterval = 3_300
    /// 30 jours.
    public static let ageMax: TimeInterval = 30 * 86_400

    /// L'avance permise à un index : deux horloges justes diffèrent de quelques minutes, jamais d'un jour.
    public static let avanceMax: TimeInterval = 86_400

    /// nil : l'index est assez récent pour qu'on croie sa liste de retraits.
    public static func peremption(genere: Int, maintenant: Date) -> Peremption? {
        let age = maintenant.timeIntervalSince1970 - TimeInterval(genere)
        if age < -avanceMax { return .horlogeFausse }
        return age > ageMax ? .jours(Int(age / 86_400)) : nil
    }

    /// Selon la dernière requête PARTIE, et si elle a réussi : une panne ne fait pas réessayer en boucle.
    public static func doitLire(_ raison: RaisonLecture, carnet: CacheCatalogue.Carnet, maintenant: Date) -> Bool {
        guard let d = carnet.derniereTentative else { return true }
        let ecart = maintenant.timeIntervalSince(d)
        // Une horloge remise en arrière (ou un fichier d'état écrit « dans le futur ») ne bloque pas la lecture pour toujours.
        if ecart < 0 { return true }
        switch raison {
        case .quotidienne:
            let reussie = carnet.derniereReussite.map { $0 >= d } ?? false
            return ecart >= (reussie ? intervalleQuotidien : intervalleApresEchec)
        case .ouverture: return ecart >= intervalleOuverture
        }
    }
}

/// Ce que la galerie reçoit.
public struct ResultatLectureCatalogue: Equatable, Sendable {
    public enum Etat: Equatable, Sendable {
        /// Pas d'adresse ou pas de clé : rien n'a été demandé à personne.
        case nonPublie
        /// Un index signé, vérifié.
        case lu(IndexCatalogue)
        /// Aucun index valable : ni le réseau, ni une copie.
        case indisponible
    }

    public let etat: Etat
    /// L'index montré est la copie gardée (hors ligne, ou lecture pas encore due).
    public let depuisCopie: Bool
    /// L'instant de la dernière lecture RÉUSSIE du réseau.
    public let luLe: Date?
    /// Ce qui ne va pas, en une phrase (hors ligne, signature refusée…) ; nil si tout va bien.
    public let avertissement: String?
    /// Le dernier index accepté ne dit plus sûrement quels plugins sont retirés. nil : tout va bien, ou aucun index n'a jamais été lu.
    public let peremption: Peremption?

    public init(etat: Etat, depuisCopie: Bool = false, luLe: Date? = nil, avertissement: String? = nil, peremption: Peremption? = nil) {
        self.etat = etat; self.depuisCopie = depuisCopie; self.luLe = luLe; self.avertissement = avertissement
        self.peremption = peremption
    }

    /// Ce que la personne doit savoir quand la liste des retraits est périmée.
    public var phrasePerimee: String? {
        switch peremption {
        case .jours(let n)?: L("La liste des plugins retirés n'a pas pu être vérifiée depuis \(n) jours. Les tiens continuent de marcher, mais un retrait récent t'échapperait. Vérifie ta connexion.")
        case .horlogeFausse?: L("L'heure de ce Mac semble fausse. Règle-la : d'ici là, rien ne s'installe depuis la bibliothèque.")
        case nil: nil
        }
    }

    public static let nonPublie = ResultatLectureCatalogue(etat: .nonPublie)
}

// MARK: - La copie gardée

/// La dernière copie SIGNÉE de l'index, et le carnet des lectures, dans un dossier à part (Application Support du produit).
public struct CacheCatalogue: Sendable {
    public let dossier: URL

    public init(dossier: URL) { self.dossier = dossier }

    /// `<Application Support du produit>/catalogue`.
    public static func parDefaut() -> CacheCatalogue {
        CacheCatalogue(dossier: IdentiteProduit.courante.dossierSupport.appending(path: "catalogue", directoryHint: .isDirectory))
    }

    var urlIndex: URL { dossier.appending(path: "index.json") }
    var urlSignature: URL { dossier.appending(path: "index.json.sig") }
    var urlCarnet: URL { dossier.appending(path: "lectures.json") }

    /// Le carnet : quand la dernière requête est partie, quand la dernière a réussi.
    public struct Carnet: Codable, Equatable, Sendable {
        public var derniereTentative: Date?
        public var derniereReussite: Date?
        /// `genere` du plus récent index accepté : aucun index d'avant ne sera plus cru.
        public var dernierGenere: Int?
        public init(derniereTentative: Date? = nil, derniereReussite: Date? = nil, dernierGenere: Int? = nil) {
            self.derniereTentative = derniereTentative; self.derniereReussite = derniereReussite; self.dernierGenere = dernierGenere
        }
    }

    public func carnet() -> Carnet {
        guard let d = try? Data(contentsOf: urlCarnet), d.count < 4096 else { return Carnet() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode(Carnet.self, from: d)) ?? Carnet()
    }

    public func noter(_ c: Carnet) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        guard let d = try? enc.encode(c) else { return }
        try? creerDossier()
        try? d.write(to: urlCarnet, options: .atomic)
    }

    /// La copie gardée, RE-VÉRIFIÉE avec les clés d'aujourd'hui. nil : aucune copie. Une copie qui ne passe plus est jetée.
    public func relire(cles: [CleCatalogue]) -> Result<IndexCatalogue, ErreurCatalogue>? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: urlIndex.path) || fm.fileExists(atPath: urlSignature.path) else { return nil }
        guard let index = try? Data(contentsOf: urlIndex), index.count <= IndexCatalogue.tailleMax,
              let signature = try? Data(contentsOf: urlSignature) else {
            jeter()
            return .failure(ErreurCatalogue(.signatureIllisible, "copie gardée incomplète"))
        }
        switch SignatureCatalogue.verifier(index: index, signature: signature, cles: cles) {
        case .failure(let e):
            jeter()
            return .failure(e)
        case .success:
            do { return .success(try IndexCatalogue.depuis(json: index)) } catch {
                jeter()
                return .failure(error)
            }
        }
    }

    /// Garde une copie DÉJÀ vérifiée. La signature d'abord : une interruption entre les deux écritures laisse une paire qui
    /// ne se vérifie pas, donc jetée à la prochaine lecture, jamais une copie crue à tort.
    public func garder(index: Data, signature: Data) throws {
        try creerDossier()
        try signature.write(to: urlSignature, options: .atomic)
        try index.write(to: urlIndex, options: .atomic)
    }

    public func jeter() {
        try? FileManager.default.removeItem(at: urlIndex)
        try? FileManager.default.removeItem(at: urlSignature)
    }

    private func creerDossier() throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

// MARK: - La lecture

public struct LecteurCatalogue: Sendable {
    public let configuration: ConfigurationCatalogue
    public let cache: CacheCatalogue
    let telecharger: TelechargeurCatalogue

    public init(configuration: ConfigurationCatalogue, cache: CacheCatalogue, telecharger: @escaping TelechargeurCatalogue) {
        self.configuration = configuration; self.cache = cache; self.telecharger = telecharger
    }

    public func lire(_ raison: RaisonLecture, maintenant: Date = Date()) async -> ResultatLectureCatalogue {
        guard configuration.estPublie, let adresse = configuration.adresse, let adresseSig = configuration.adresseSignature else {
            return .nonPublie
        }
        var carnet = cache.carnet()
        let copie = cache.relire(cles: configuration.cles)
        var avertissementCopie: String?
        var gardee: IndexCatalogue?
        switch copie {
        case .success(let i)?: gardee = i
        case .failure(let e)?: avertissementCopie = L("La copie gardée de la bibliothèque a été jetée : \(e.phrase)")
        case nil: break
        }

        // Le plus récent index jamais accepté. Une copie plus ancienne que lui a été remise là : elle ne vaut pas mieux qu'un
        // index rejoué par le réseau.
        let plancher = max(carnet.dernierGenere ?? 0, gardee?.genere ?? 0)
        if let g = gardee, g.genere < plancher {
            cache.jeter()
            gardee = nil
            avertissementCopie = ErreurCatalogue(.indexPlusAncien).phrase
        }
        let peremption = plancher > 0 ? PolitiqueLectureCatalogue.peremption(genere: plancher, maintenant: maintenant) : nil
        let copieMontree = gardee

        func depuisLaCopie(_ avertissement: String?) -> ResultatLectureCatalogue {
            ResultatLectureCatalogue(etat: copieMontree.map { .lu($0) } ?? .indisponible, depuisCopie: copieMontree != nil,
                                     luLe: carnet.derniereReussite, avertissement: avertissement, peremption: peremption)
        }

        guard PolitiqueLectureCatalogue.doitLire(raison, carnet: carnet, maintenant: maintenant) else {
            return depuisLaCopie(avertissementCopie ?? (copieMontree == nil ? Self.phraseInjoignable : nil))
        }

        carnet.derniereTentative = maintenant
        cache.noter(carnet)
        let recu = await telecharger(adresse, IndexCatalogue.tailleMax)
        let recueSig = await telecharger(adresseSig, SignatureCatalogue.tailleMax)

        /// Rien de lisible n'est arrivé : une panne ordinaire, dite comme telle. Le détail technique va au journal.
        func injoignable(_ e: ErreurCatalogue) -> ResultatLectureCatalogue {
            IdentiteProduit.journal("catalogue").info("\(e.phrase, privacy: .public)")
            return depuisLaCopie(copieMontree == nil ? Self.phraseInjoignable : L("Hors ligne : la dernière liste vérifiée est montrée."))
        }

        let index: Data, signature: Data
        switch (recu, recueSig) {
        case (.success(let i), .success(let s)): index = i; signature = s
        case (.failure(let e), _), (_, .failure(let e)): return injoignable(e)
        }
        // La signature AVANT toute lecture du contenu : un index non signé n'est même pas analysé.
        if case .failure(let e) = SignatureCatalogue.verifier(index: index, signature: signature, cles: configuration.cles) {
            // Pas même une signature : la page d'accueil d'un wifi d'hôtel, bien plus souvent qu'une attaque.
            return e.code == .signatureIllisible ? injoignable(e) : depuisLaCopie(e.phrase)
        }
        let lu: IndexCatalogue
        do { lu = try IndexCatalogue.depuis(json: index) } catch { return depuisLaCopie(error.phrase) }
        if lu.genere < plancher { return depuisLaCopie(ErreurCatalogue(.indexPlusAncien).phrase) }
        do { try cache.garder(index: index, signature: signature) } catch {
            // La copie n'a pas pu être écrite : l'index lu reste montré, il sera relu la prochaine fois.
        }
        if !lu.ecartees.isEmpty {
            let raisons = lu.ecartees.map { "\($0.code.rawValue) \($0.detail ?? "")" }.joined(separator: " ; ")
            IdentiteProduit.journal("catalogue").error("\(lu.ecartees.count) fiche(s) écartée(s) : \(raisons, privacy: .public)")
        }
        carnet.derniereReussite = maintenant
        carnet.dernierGenere = lu.genere
        cache.noter(carnet)
        return ResultatLectureCatalogue(etat: .lu(lu), depuisCopie: false, luLe: maintenant, avertissement: nil,
                                        peremption: PolitiqueLectureCatalogue.peremption(genere: lu.genere, maintenant: maintenant))
    }

    static var phraseInjoignable: String {
        L("La bibliothèque n'est pas joignable pour l'instant. Nouvel essai tout seul dans l'heure ; tes plugins, eux, continuent de marcher.")
    }
}

// MARK: - Le vrai téléchargement

public enum TelechargementCatalogue {
    /// GET `https` seulement, sans cookie ni cache ni identifiant ; redirections suivies seulement vers `https` (un module
    /// publié sur une page de versions est servi par une redirection) ; corps lu jusqu'au plafond, jamais au-delà.
    public static let reel: TelechargeurCatalogue = { url, plafond in
        // Une capture qui monte le mur entier lancerait la lecture de fond : aucune épreuve ne joint la vraie bibliothèque.
        guard !["xctest", "swiftpm-testing-helper"].contains(ProcessInfo.processInfo.processName) else {
            return .failure(ErreurCatalogue(.reseau, "épreuve"))
        }
        guard url.scheme?.lowercased() == "https" else { return .failure(ErreurCatalogue(.reseau, "adresse non https")) }
        var requete = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        requete.setValue(ProbeSession.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (flux, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .failure(ErreurCatalogue(.reseau, "réponse inattendue")) }
            guard http.statusCode == 200 else { return .failure(ErreurCatalogue(.reseau, "HTTP \(http.statusCode)")) }
            if http.expectedContentLength > Int64(plafond) { return .failure(ErreurCatalogue(.reseau, "fichier trop gros")) }
            switch await LecteurPlugin.borner(flux, tailleMax: plafond) {
            case .success(let d): return .success(d)
            case .failure(.httpTropGros): return .failure(ErreurCatalogue(.reseau, "fichier trop gros"))
            case .failure(let e): return .failure(ErreurCatalogue(.reseau, e.phrase))
            }
        } catch {
            return .failure(ErreurCatalogue(.reseau, LecteurPlugin.echec(reseau: error).phrase))
        }
    }

    private final class RedirectionsHttps: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
        }
    }

    private static let session: URLSession = URLSession(configuration: ProbeSession.configuration(), delegate: RedirectionsHttps(),
                                                        delegateQueue: nil)
}
