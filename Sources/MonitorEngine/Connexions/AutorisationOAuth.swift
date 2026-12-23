// AutorisationOAuth.swift
//
// L'AUTORISATION OAUTH 2 MENÉE PAR L'APPLICATION (PLAN V2 §2.4, « connexions déclarées »), partie PURE : ce qui se
// calcule et se juge sans réseau, testé seul.
//
// Pourquoi l'application et pas un serveur : l'autorisation de Spotify revenait jusqu'ici au serveur d'Echo, à l'atelier
// (`EchoAutorisationSpotify`). Un Dashboard publié ne peut pas compter sur un serveur privé. Une application de bureau
// est un client PUBLIC (RFC 8252) : elle ne garde aucun secret client, et PKCE (RFC 7636) remplace ce secret. Le même
// moteur sert Spotify et toute connexion qu'un plugin déclare : le plugin ne voit jamais un jeton, l'application le
// garde au trousseau et l'ajoute aux seules requêtes vers les sites déclarés.
//
// Le retour se fait en BOUCLE LOCALE (`http://127.0.0.1:<port>/retour-oauth`, RFC 8252 §7.3), port choisi par le système
// à chaque autorisation, et non par un schéma d'URL de l'application : c'est la seule redirection que tous les
// fournisseurs acceptent pour une application native (Spotify l'accepte sans port inscrit, depuis 2025 ; Google n'accepte
// qu'elle), et elle s'ouvre dans le navigateur de la personne, où elle est déjà connectée. Un schéma d'URL n'est permis
// que par certains fournisseurs, et une feuille `ASWebAuthenticationSession` ne voit pas les sessions des autres
// navigateurs.
//
// Rien ici ne porte une valeur de jeton dans un texte : les phrases d'échec disent une CAUSE (un code OAuth connu, un
// statut HTTP), jamais un corps de réponse.

import Foundation
import CryptoKit
import Security

// MARK: - Aléa et encodage

/// Base64 « URL » sans remplissage (RFC 4648 §5), celui de PKCE et des états.
enum Base64URL {
    static func encoder(_ d: Data) -> String {
        d.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// L'aléa des autorisations : le générateur du système, jamais un générateur de Swift qu'on pourrait semer.
enum AleaOAuth {
    static func octets(_ n: Int) -> Data? {
        var d = Data(count: n)
        let r = d.withUnsafeMutableBytes { tampon -> OSStatus in
            guard let base = tampon.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, n, base)
        }
        return r == errSecSuccess ? d : nil
    }

    /// Le paramètre `state` : 32 octets, ce que le retour doit rendre tel quel (protection contre un retour forgé).
    static func etat() -> String? { octets(32).map(Base64URL.encoder) }
}

/// Comparaison dont la durée ne dépend pas de l'endroit où deux textes diffèrent.
func egauxEnTempsConstant(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    var difference = UInt8(x.count == y.count ? 0 : 1)
    for i in 0..<max(x.count, y.count) {
        difference |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
    }
    return difference == 0
}

// MARK: - PKCE (RFC 7636)

/// Le vérificateur reste dans l'application ; seul le DÉFI (son empreinte SHA-256) part avec l'autorisation. Le
/// fournisseur ne rend un jeton qu'à qui présente le vérificateur : un code intercepté ne sert à personne d'autre.
public struct DefiPKCE: Sendable, Equatable {
    public let verificateur: String
    public let defi: String
    public static let methode = "S256"

    /// RFC 7636 §4.1 : 43 à 128 caractères parmi `A-Z a-z 0-9 - . _ ~`. Tout autre vérificateur est refusé.
    public init?(verificateur: String) {
        let octets = Array(verificateur.utf8)
        guard (43...128).contains(octets.count), octets.allSatisfy(Self.nonReserve) else { return nil }
        self.verificateur = verificateur
        self.defi = Base64URL.encoder(Data(SHA256.hash(data: Data(octets))))
    }

    /// Un vérificateur neuf : 48 octets d'aléa, soit 64 caractères.
    public static func nouveau() -> DefiPKCE? {
        AleaOAuth.octets(48).flatMap { DefiPKCE(verificateur: Base64URL.encoder($0)) }
    }

    static func nonReserve(_ c: UInt8) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39)
            || c == 0x2D || c == 0x2E || c == 0x5F || c == 0x7E
    }
}

// MARK: - Ce qu'une autorisation demande

/// Un fournisseur et l'application inscrite chez lui. Jugé à la construction : une configuration qui existe est sûre à
/// mener (adresses `https`, identifiant et portées dans l'alphabet permis, aucun paramètre réservé déjà posé).
public struct ConfigOAuth: Sendable, Equatable {
    public let autorisation: URL
    public let jeton: URL
    public let clientId: String
    public let portees: [String]

    public static let maxPortees = 16
    public static let borneClientId = 200
    public static let bornePortee = 100
    /// Les paramètres que l'application pose elle-même : une adresse d'autorisation qui en porte déjà un est refusée
    /// (elle déciderait à la place de l'application où revient le code, ou désactiverait PKCE).
    static let parametresReserves: Set<String> = [
        "response_type", "client_id", "redirect_uri", "scope", "state", "code_challenge", "code_challenge_method",
    ]

    /// `permettreBoucleLocale` : SEULS les bancs l'emploient, pour un faux fournisseur sur `http://127.0.0.1`. Aucun
    /// appel de production ne le passe : une connexion déclarée par un plugin parle toujours `https`.
    public init?(autorisation: String, jeton: String, clientId: String, portees: [String],
                 permettreBoucleLocale: Bool = false) {
        guard let a = Self.adresse(autorisation, boucleLocale: permettreBoucleLocale),
              let j = Self.adresse(jeton, boucleLocale: permettreBoucleLocale),
              Self.clientIdValable(clientId),
              portees.count <= Self.maxPortees, portees.allSatisfy(Self.porteeValable),
              Set(portees).count == portees.count else { return nil }
        let deja = URLComponents(url: a, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard !deja.contains(where: { Self.parametresReserves.contains($0.name.lowercased()) }) else { return nil }
        self.autorisation = a; self.jeton = j; self.clientId = clientId; self.portees = portees
    }

    static func adresse(_ brut: String, boucleLocale: Bool) -> URL? {
        guard brut.utf8.count <= 2048, let c = URLComponents(string: brut), let hote = c.host, !hote.isEmpty,
              c.user == nil, c.password == nil, c.fragment == nil, let url = c.url else { return nil }
        switch c.scheme?.lowercased() {
        case "https": return url
        case "http" where boucleLocale && hote == "127.0.0.1": return url
        default: return nil
        }
    }

    /// RFC 6749 §A.1 : caractères visibles (0x20-0x7E) ; on refuse aussi l'espace, qu'aucun fournisseur n'emploie.
    static func clientIdValable(_ s: String) -> Bool {
        let o = Array(s.utf8)
        return !o.isEmpty && o.count <= borneClientId && o.allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }

    /// RFC 6749 §3.3 : `scope-token = 1*( %x21 / %x23-5B / %x5D-7E )` (ni espace, ni guillemet, ni barre inverse).
    static func porteeValable(_ s: String) -> Bool {
        let o = Array(s.utf8)
        return !o.isEmpty && o.count <= bornePortee
            && o.allSatisfy { $0 == 0x21 || ($0 >= 0x23 && $0 <= 0x5B) || ($0 >= 0x5D && $0 <= 0x7E) }
    }
}

// MARK: - Les adresses et les requêtes

public enum OAuth {
    /// Le chemin du retour. L'adresse à inscrire chez le fournisseur est `http://127.0.0.1/retour-oauth` : le port change
    /// à chaque autorisation, et les fournisseurs qui suivent RFC 8252 §7.3 (Spotify compris) l'acceptent sans port.
    public static let cheminRetour = "/retour-oauth"
    /// Ce que la personne inscrit chez le fournisseur (montré dans Réglages › Connexions).
    public static let adresseRetourAInscrire = "http://127.0.0.1\(cheminRetour)"

    public static func adresseRetour(port: UInt16) -> String { "http://127.0.0.1:\(port)\(cheminRetour)" }

    /// L'adresse que le navigateur ouvre : celle du fournisseur, ses paramètres à elle gardés, les nôtres ajoutés.
    public static func urlAutorisation(_ c: ConfigOAuth, redirection: String, etat: String, defi: DefiPKCE) -> URL? {
        guard var comp = URLComponents(url: c.autorisation, resolvingAgainstBaseURL: false) else { return nil }
        var items = comp.queryItems ?? []
        items += [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: c.clientId),
            URLQueryItem(name: "redirect_uri", value: redirection),
            URLQueryItem(name: "state", value: etat),
            URLQueryItem(name: "code_challenge_method", value: DefiPKCE.methode),
            URLQueryItem(name: "code_challenge", value: defi.defi),
        ]
        if !c.portees.isEmpty { items.append(URLQueryItem(name: "scope", value: c.portees.joined(separator: " "))) }
        // `URLComponents` laisse passer `+` et `&` dans une valeur ; l'encodage strict de chaque valeur évite qu'un
        // client_id ou une portée ne se lise comme deux paramètres chez le fournisseur.
        comp.percentEncodedQuery = items.map { "\(FormulaireOAuth.encoder($0.name))=\(FormulaireOAuth.encoder($0.value ?? ""))" }
            .joined(separator: "&")
        return comp.url
    }

    /// Échange du code contre les jetons (RFC 6749 §4.1.3 + RFC 7636 §4.5). Client public : aucun en-tête
    /// `Authorization`, le vérificateur fait la preuve.
    public static func requeteEchange(_ c: ConfigOAuth, code: String, redirection: String, defi: DefiPKCE) -> URLRequest {
        requete(c.jeton, [
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirection),
            ("client_id", c.clientId), ("code_verifier", defi.verificateur),
        ])
    }

    /// Rafraîchissement (RFC 6749 §6), client public.
    public static func requeteRafraichissement(_ c: ConfigOAuth, rafraichissement: String) -> URLRequest {
        requete(c.jeton, [("grant_type", "refresh_token"), ("refresh_token", rafraichissement), ("client_id", c.clientId)])
    }

    static func requete(_ url: URL, _ champs: [(String, String)]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = ClientOAuth.echeanceRequete
        r.httpShouldHandleCookies = false
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = Data(FormulaireOAuth.corps(champs).utf8)
        return r
    }
}

/// `application/x-www-form-urlencoded` strict : tout ce qui n'est pas « non réservé » (RFC 3986 §2.3) est encodé.
enum FormulaireOAuth {
    static let permis: CharacterSet = {
        var s = CharacterSet()
        s.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s
    }()

    static func encoder(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: permis) ?? "" }

    static func corps(_ champs: [(String, String)]) -> String {
        champs.map { "\(encoder($0.0))=\(encoder($0.1))" }.joined(separator: "&")
    }
}

// MARK: - Le retour du navigateur

/// Ce qu'une requête reçue par le récepteur local veut dire.
public enum LectureRetourOAuth: Equatable, Sendable {
    /// Le code, avec le bon `state` : l'autorisation peut s'échanger.
    case code(String)
    /// Le fournisseur rend une erreur (la personne a refusé : `access_denied`), avec le bon `state`.
    case refus(String)
    /// Une requête qui n'est pas le retour (l'icône du site que le navigateur demande) : 404, on attend encore.
    case etrangere
    /// Le bon chemin, mais un retour qui ne vient pas de NOTRE autorisation (mauvais `state`, code absent, paramètre en
    /// double) : 400, et on attend encore. Le faire échouer laisserait une page quelconque interrompre une autorisation.
    case invalide
}

extension OAuth {
    /// Longueur maximale d'un code reçu.
    static let borneCode = 2048

    /// Lit la ligne de requête HTTP (« GET /retour-oauth?code=…&state=… HTTP/1.1 »).
    public static func lireRetour(ligne: String, etatAttendu: String) -> LectureRetourOAuth {
        let morceaux = ligne.split(separator: " ", omittingEmptySubsequences: false)
        guard morceaux.count == 3, morceaux[2].hasPrefix("HTTP/1."), morceaux[1].hasPrefix("/") else { return .etrangere }
        guard let comp = URLComponents(string: "http://127.0.0.1" + morceaux[1]) else { return .etrangere }
        guard comp.path == cheminRetour else { return .etrangere }
        guard morceaux[0] == "GET" else { return .invalide }
        let items = comp.queryItems ?? []
        // RFC 6749 §3.1 : un paramètre ne figure qu'une fois. Deux `state` ou deux `code` : on ne choisit pas.
        let noms = items.map(\.name)
        guard Set(noms).count == noms.count else { return .invalide }
        func valeur(_ n: String) -> String? { items.first { $0.name == n }?.value }
        guard let etat = valeur("state"), egauxEnTempsConstant(etat, etatAttendu) else { return .invalide }
        if let erreur = valeur("error") {
            return .refus(CodeErreurOAuth.normaliser(erreur))
        }
        guard let code = valeur("code"), !code.isEmpty, code.utf8.count <= borneCode,
              code.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return .invalide }
        return .code(code)
    }
}

/// Un code d'erreur OAuth (`access_denied`, `invalid_grant`…), pris dans une liste FERMÉE : jamais un texte du
/// fournisseur dans une phrase. Le point d'autorisation et le point de jeton viennent d'un manifeste de plugin, donc de
/// n'importe qui : réduire à l'alphabet de RFC 6749 laissait passer « appelle_le_0612345678_pour_debloquer » (revue
/// Codex du 25/11/2026). Un code hors liste devient vide, et la phrase dit seulement que le service a refusé.
enum CodeErreurOAuth {
    /// RFC 6749 § 4.1.2.1 et § 5.2, RFC 6750 § 3.1, OpenID Connect Core § 3.1.2.6.
    static let connus: Set<String> = [
        "access_denied", "invalid_request", "unauthorized_client", "unsupported_response_type", "invalid_scope",
        "server_error", "temporarily_unavailable", "invalid_client", "invalid_grant", "unsupported_grant_type",
        "invalid_token", "insufficient_scope", "interaction_required", "login_required", "account_selection_required",
        "consent_required", "invalid_request_uri", "invalid_request_object", "request_not_supported",
        "request_uri_not_supported", "registration_not_supported",
    ]

    static func normaliser(_ brut: String) -> String {
        // Comparé tel quel : RFC 6749 écrit ces codes en minuscules, un « Access_Denied » n'est pas l'un d'eux.
        connus.contains(brut) ? brut : ""
    }
}

// MARK: - Les jetons

/// Ce que le fournisseur a rendu. `rafraichissement` peut manquer : certains fournisseurs ne le rendent pas à chaque
/// rafraîchissement, et l'ancien reste valable (Spotify le documente ainsi).
public struct JetonsOAuth: Sendable, Equatable, Codable {
    public let acces: String
    public let rafraichissement: String?
    /// Secondes depuis 1970, à la seconde.
    public let expireA: Int64

    public init(acces: String, rafraichissement: String?, expireA: Int64) {
        self.acces = acces; self.rafraichissement = rafraichissement; self.expireA = expireA
    }

    /// Vit-il encore `marge` secondes ? Un jeton qui expire pendant la requête la ferait échouer.
    public func valable(a maintenant: Date, marge: TimeInterval = 60) -> Bool {
        Double(expireA) - marge > maintenant.timeIntervalSince1970
    }
}

/// Pourquoi une autorisation ou un rafraîchissement n'a pas abouti. Une cause, et la phrase qui la dit.
public enum EchecOAuth: Error, Equatable, Sendable {
    /// Le générateur d'aléa du système n'a rien rendu (jamais vu, dit quand même).
    case alea
    /// Le récepteur local n'a pas pu s'ouvrir sur 127.0.0.1.
    case recepteur
    /// Le navigateur n'a pas pu s'ouvrir.
    case navigateur
    /// La personne n'a pas fini dans le délai.
    case delaiAutorisation
    /// Interrompue (fenêtre fermée, autre autorisation lancée).
    case annulee
    /// La personne a refusé chez le fournisseur.
    case refusParLaPersonne
    /// Le fournisseur rend un code d'erreur (sur le retour ou à l'échange).
    case refusFournisseur(String)
    /// `invalid_grant` au rafraîchissement : autorisation retirée, expirée ou remplacée. Il faut se reconnecter.
    case autorisationRetiree
    /// `invalid_client` : l'identifiant d'application n'est pas reconnu (ou l'adresse de retour n'est pas inscrite).
    case clientRefuse
    case injoignable
    case delaiDepasse
    case fournisseurEnPanne(Int)
    case reponseIllisible
    /// Aucun jeton : jamais connecté, ou effacé.
    case nonConnecte
    /// Le jeton a expiré et rien ne permet de le renouveler.
    case pasDeRafraichissement
    /// Le trousseau a refusé d'écrire les jetons.
    case trousseau
    /// L'identifiant de l'application chez le fournisseur (client id) manque ou n'a pas la forme d'un identifiant.
    case sansIdentifiantClient

    /// La personne doit refaire l'autorisation (le bouton « Se connecter » le propose).
    public var aReconnecter: Bool {
        switch self {
        case .autorisationRetiree, .nonConnecte, .pasDeRafraichissement, .clientRefuse: true
        default: false
        }
    }

    public var phrase: String {
        switch self {
        case .alea: "Le Mac n'a pas fourni d'aléa : réessaie."
        case .recepteur: "L'app n'a pas pu ouvrir son adresse de retour sur ce Mac : réessaie."
        case .navigateur: "Le navigateur ne s'est pas ouvert : réessaie."
        case .delaiAutorisation: "La connexion n'a pas été terminée dans le navigateur dans les cinq minutes : recommence."
        case .annulee: "Connexion interrompue."
        case .refusParLaPersonne: "La connexion a été refusée dans le navigateur."
        case .refusFournisseur(let code):
            code.isEmpty ? "Le service a refusé la connexion." : "Le service a refusé la connexion (\(code))."
        case .autorisationRetiree: "L'autorisation a été retirée ou a expiré : reconnecte le compte."
        case .clientRefuse:
            "Le service ne reconnaît pas l'application (identifiant, ou adresse de retour \(OAuth.adresseRetourAInscrire) non inscrite)."
        case .injoignable: "Le service de connexion est injoignable."
        case .delaiDepasse: "Le service de connexion n'a pas répondu dans les 10 secondes."
        case .fournisseurEnPanne(let s): "Le service de connexion est en panne (HTTP \(s))."
        case .reponseIllisible: "Le service de connexion a rendu une réponse illisible."
        case .nonConnecte: "Compte non connecté."
        case .pasDeRafraichissement: "La connexion a expiré : reconnecte le compte."
        case .trousseau: "Le trousseau a refusé d'enregistrer la connexion."
        case .sansIdentifiantClient: "L'identifiant de l'application chez le service (client id) manque ou n'est pas valable."
        }
    }
}

extension OAuth {
    /// Corps d'une réponse du point de jeton, borné.
    static let borneReponse = 65_536
    /// Durée prise quand le fournisseur ne la dit pas (RFC 6749 la recommande sans l'exiger).
    static let dureeParDefaut: Int64 = 3600
    /// Au-delà, la durée annoncée est ramenée à un an : un jeton « éternel » se relit quand même.
    static let dureeMax: Int64 = 31_536_000
    static let borneJeton = 4096

    /// Décode la réponse du point de jeton. `precedent` : le jeton de rafraîchissement en service, gardé quand la
    /// réponse n'en rend pas de nouveau.
    public static func decoderJetons(statut: Int, corps: Data, maintenant: Date, precedent: String?) -> Result<JetonsOAuth, EchecOAuth> {
        guard corps.count <= borneReponse else { return .failure(.reponseIllisible) }
        let objet = (try? JSONSerialization.jsonObject(with: corps)) as? [String: Any]
        switch statut {
        case 200:
            break
        case 400, 401:
            let code = (objet?["error"] as? String).map(CodeErreurOAuth.normaliser) ?? ""
            switch code {
            case "invalid_grant": return .failure(.autorisationRetiree)
            case "invalid_client", "unauthorized_client": return .failure(.clientRefuse)
            default: return .failure(.refusFournisseur(code))
            }
        case 500...599:
            return .failure(.fournisseurEnPanne(statut))
        default:
            return .failure(.refusFournisseur("HTTP \(statut)"))
        }
        guard let o = objet, let acces = o["access_token"] as? String, jetonValable(acces) else { return .failure(.reponseIllisible) }
        // RFC 6750 : seul le type « Bearer » se pose dans un en-tête `Authorization: Bearer`. Un autre type (MAC…) ne
        // se lit pas : on refuse plutôt que d'envoyer un jeton mal formé.
        guard let type = o["token_type"] as? String, type.lowercased() == "bearer" else { return .failure(.reponseIllisible) }
        var duree = dureeParDefaut
        if let brut = o["expires_in"] {
            // Un nombre JSON seulement : `true` se lirait 1 par le pont NSNumber, et un 1e30 n'a pas de valeur Int64.
            guard let n = brut as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue >= 1 else { return .failure(.reponseIllisible) }
            duree = Int64(min(n.doubleValue, Double(dureeMax)))
        }
        var rafraichissement = precedent
        if let r = o["refresh_token"] {
            guard let s = r as? String, jetonValable(s) else { return .failure(.reponseIllisible) }
            rafraichissement = s
        }
        return .success(JetonsOAuth(acces: acces, rafraichissement: rafraichissement,
                                    expireA: Int64(maintenant.timeIntervalSince1970) + duree))
    }

    /// Un jeton se pose dans un en-tête : caractères visibles, sans espace, borné.
    static func jetonValable(_ s: String) -> Bool {
        let o = Array(s.utf8)
        return !o.isEmpty && o.count <= borneJeton && o.allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }
}
