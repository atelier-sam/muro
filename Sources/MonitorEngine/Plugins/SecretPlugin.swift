// SecretPlugin.swift
//
// Les JETONS d'un plugin (contrat v2, V1 §1.2) : des secrets que la personne pose au trousseau, exemplaire par
// exemplaire, et que le manifeste ne fait que NOMMER. Même contrat que `plugin-sdk/crates/dashboard-plugin/src/secret.rs` :
// mêmes vecteurs d'or (`manifestes-v2.json`), mêmes codes.
//
// Un plugin qui parle à un serveur protégé ne reçoit JAMAIS la valeur. Il déclare un jeton (`secrets`), dit à quels
// sites il peut partir (`hotes`), et l'écrit dans un en-tête de sa requête (`entetes` du transport `http` :
// `"Authorization": "Bearer {secret.jeton}"`). C'est l'hôte qui remplit l'en-tête au moment de la requête, et
// seulement si le site de la requête est l'un de ceux du jeton (`JetonsPlugin.entetes`). La valeur n'est ni dans le
// manifeste, ni dans `exemplaires.json`, ni sur l'entrée d'un plugin `exec`, ni dans son environnement, ni dans un
// journal : elle vit au trousseau (`JetonsPlugin`).
//
// Ce fichier juge la FORME d'un manifeste :
//  - quatre jetons au plus ; un nom (même alphabet qu'une clé de réglage) et un libellé ;
//  - les sites d'un jeton : une liste de sites EXACTS (`nas.local:8123`, jamais un motif `*.exemple.fr`, jamais un
//    schéma ni un chemin), OU `adresse:<cle>` : le site que la personne choisit pour cet exemplaire (un réglage de
//    type adresse). Le manifeste seul ne désigne jamais un serveur choisi par la personne ;
//  - huit en-têtes au plus, nom en caractères de jeton HTTP, jamais un en-tête que l'hôte pose lui-même ou qui
//    change le sens de la requête (`Host`, `Cookie`, `Content-Length`, `Proxy-…`…) ;
//  - une valeur d'en-tête en ASCII imprimable, dont les seuls gabarits sont `{secret.nom}` (un jeton déclaré) et
//    `{reglage.cle}` (un réglage déclaré qui n'est pas une adresse).

import Foundation

/// Les sites auxquels un jeton peut être envoyé.
public enum HotesSecretPlugin: Equatable, Sendable {
    /// Des sites exacts, écrits dans le manifeste (`nas.local:8123`), normalisés.
    case liste([String])
    /// Le site que la personne choisit pour l'exemplaire : la clé d'un réglage de type adresse.
    case adresse(String)

    var normalise: Any {
        switch self {
        case .liste(let l): l
        case .adresse(let cle): "\(SecretPlugin.prefixeAdresse)\(cle)"
        }
    }
}

/// Une autorisation OAuth 2 déclarée (V2 §2.4) : le jeton s'obtient par une autorisation que l'APPLICATION mène (PKCE,
/// `AutorisationOAuth`), sans secret client, au lieu d'être collé dans un champ. Le plugin ne voit ni le jeton ni son
/// rafraîchissement. Mêmes règles que `OAuth2` du SDK Rust, plus strictes que `ConfigOAuth` pour que tout ce que le
/// contrat accepte se construise (`config` ne rend jamais nil sur une déclaration lue) :
///  - deux adresses `https` lues par l'analyseur strict, sans fragment, dans l'alphabet de RFC 3986, chaque « % »
///    suivi de deux chiffres hexadécimaux ;
///  - l'adresse d'autorisation ne pose aucun paramètre réservé (`scope`, `redirect_uri`…, casse ignorée) ni un nom de
///    paramètre encodé ;
///  - seize portées au plus, doublons retirés dans l'ordre d'écriture ; un identifiant d'application visible.
public struct OAuth2Plugin: Equatable, Sendable {
    public let autorisation: String
    public let jeton: String
    public let portees: [String]
    public let clientId: String

    public init(autorisation: String, jeton: String, portees: [String], clientId: String) {
        self.autorisation = autorisation; self.jeton = jeton; self.portees = portees; self.clientId = clientId
    }

    var normalise: [String: Any] {
        ["autorisation": autorisation, "jeton": jeton, "portees": portees, "client_id": clientId]
    }

    /// Ce que l'application mène. Ne rend nil sur aucune déclaration lue (contrôle de parité des bancs).
    public var config: ConfigOAuth? {
        ConfigOAuth(autorisation: autorisation, jeton: jeton, clientId: clientId, portees: portees)
    }

    /// RFC 3986 sans le fragment : non réservés, sous-délimiteurs, « : / ? @ » et « % ».
    private static func caractereDAdresse(_ o: UInt8) -> Bool {
        switch o {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        default: Array("-._~!$&'()*+,;=:/?@%".utf8).contains(o)
        }
    }

    static func adresseValide(_ brut: String, autorisation: Bool) -> Bool {
        let o = Array(brut.utf8)
        guard o.allSatisfy(caractereDAdresse) else { return false }
        for (i, c) in o.enumerated() where c == UInt8(ascii: "%") {
            guard i + 2 < o.count, o[i + 1].isHexDigitASCII, o[i + 2].isHexDigitASCII else { return false }
        }
        guard let a = AdressePlugin.analyser(brut), a.schema == "https", !CiblePlugin.contientUneRemontee(brut) else { return false }
        if autorisation, let q = brut.firstIndex(of: "?") {
            for morceau in brut[brut.index(after: q)...].split(separator: "&", omittingEmptySubsequences: false) {
                let nom = morceau.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                if nom.contains("%") || ConfigOAuth.parametresReserves.contains(AdressePlugin.minusculesASCII(String(nom))) {
                    return false
                }
            }
        }
        return true
    }

    static func lire(_ brut: Any, nom: String) throws(ErreurContrat) -> OAuth2Plugin {
        func refus(_ champ: String) -> ErreurContrat { ErreurContrat(.secretInvalide, "\(nom) : oauth2\(champ)") }
        guard let o = JSONLu.objet(brut) else { throw refus("") }
        func adresse(_ cle: String) throws(ErreurContrat) -> String {
            guard let a = JSONLu.chaine(o[cle]), adresseValide(a, autorisation: cle == "autorisation") else {
                throw refus(".\(cle)")
            }
            return a
        }
        let autorisation = try adresse("autorisation")
        let jeton = try adresse("jeton")
        var portees: [String] = []
        if let brutes = o["portees"] {
            guard let liste = JSONLu.tableau(brutes), liste.count <= ConfigOAuth.maxPortees else { throw refus(".portees") }
            for p in liste {
                guard let p = JSONLu.chaine(p), ConfigOAuth.porteeValable(p) else { throw refus(".portees") }
                if !portees.contains(p) { portees.append(p) }
            }
        }
        guard let clientId = JSONLu.chaine(o["client_id"]), ConfigOAuth.clientIdValable(clientId) else {
            throw refus(".client_id")
        }
        return OAuth2Plugin(autorisation: autorisation, jeton: jeton, portees: portees, clientId: clientId)
    }
}

private extension UInt8 {
    var isHexDigitASCII: Bool { (0x30...0x39).contains(self) || (0x41...0x46).contains(self) || (0x61...0x66).contains(self) }
}

/// Un jeton déclaré : un nom, un libellé pour le formulaire, et les sites où il peut partir.
public struct SecretPlugin: Equatable, Sendable {
    public let nom: String
    public let libelle: String
    public let hotes: HotesSecretPlugin
    /// Le jeton s'obtient par OAuth 2 (V2 §2.4) ; nil : il se colle dans le formulaire de l'exemplaire.
    public let oauth2: OAuth2Plugin?
    /// Où trouver ce jeton, en une phrase de l'auteur, montrée sous le champ (comme `ReglagePlugin.aide`).
    public let aide: String?

    public init(nom: String, libelle: String, hotes: HotesSecretPlugin, oauth2: OAuth2Plugin? = nil, aide: String? = nil) {
        self.nom = nom; self.libelle = libelle; self.hotes = hotes; self.oauth2 = oauth2; self.aide = aide
    }

    /// Jetons permis dans un manifeste.
    public static let max = 4
    /// Sites permis pour un jeton.
    public static let maxHotes = 4
    /// En-têtes permis dans un transport `http`.
    public static let maxEntetes = 8
    /// Longueur du nom d'un en-tête.
    public static let borneNomEntete = 64
    /// Longueur du modèle d'une valeur d'en-tête (gabarits compris), en caractères.
    public static let borneValeurEntete = 512
    /// Une fois remplie (jeton et réglages posés), une valeur d'en-tête ne dépasse pas cette longueur.
    public static let borneValeurRemplie = 1024
    /// Longueur d'un jeton saisi.
    public static let borneValeur = 512
    /// Le gabarit d'un jeton dans une valeur d'en-tête : `{secret.nom}`.
    public static let prefixeJeton = "{secret."
    /// L'écriture des sites d'un jeton qui désigne un réglage de type adresse : `adresse:serveur`.
    public static let prefixeAdresse = "adresse:"

    /// Les en-têtes que l'hôte pose lui-même ou qui changeraient le sens de la requête.
    static let entetesRefuses: Set<String> = [
        "host", "content-length", "content-encoding", "transfer-encoding", "connection", "keep-alive", "upgrade",
        "te", "trailer", "expect", "cookie", "set-cookie", "user-agent", "accept-encoding",
    ]
    /// Les familles refusées par leur début (`Proxy-Authorization`, `Sec-Fetch-Mode`…).
    static let prefixesEntetesRefuses = ["proxy-", "sec-"]

    var normalise: [String: Any] {
        var n: [String: Any] = ["nom": nom, "libelle": libelle, "hotes": hotes.normalise]
        if let oauth2 { n["oauth2"] = oauth2.normalise }
        if let aide { n["aide"] = aide }
        return n
    }

    // MARK: Lecture des jetons

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.secretInvalide, detail) }
    private static func refusEntete(_ detail: String) -> ErreurContrat { ErreurContrat(.enteteInvalide, detail) }

    /// Le tableau `secrets` d'un manifeste de schéma 2 (absent = aucun jeton).
    static func lire(_ brut: Any?, reglages: [ReglagePlugin]) throws(ErreurContrat) -> [SecretPlugin] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw refus("secrets") }
        if liste.count > max { throw ErreurContrat(.secretsTropNombreux, "\(liste.count)") }
        var secrets: [SecretPlugin] = []
        for element in liste {
            let s = try lireUn(element, reglages: reglages)
            if secrets.contains(where: { $0.nom == s.nom }) { throw refus("nom en double : \(s.nom)") }
            secrets.append(s)
        }
        return secrets
    }

    private static func lireUn(_ element: Any, reglages: [ReglagePlugin]) throws(ErreurContrat) -> SecretPlugin {
        guard let o = JSONLu.objet(element) else { throw refus("un jeton doit être un objet") }
        guard let nom = JSONLu.chaine(o["nom"]), ReglagePlugin.cleValide(nom) else {
            throw refus("nom : \(JSONLu.chaine(o["nom"]).map { ReglagePlugin.extrait($0, 40) } ?? "")")
        }
        let libelle = TextePlugin.assainir(JSONLu.chaine(o["libelle"]) ?? "", max: TextePlugin.Borne.libelle)
        if libelle.isEmpty { throw refus("\(nom) : libelle") }

        let hotes: HotesSecretPlugin
        if let s = JSONLu.chaine(o["hotes"]) {
            guard s.hasPrefix(prefixeAdresse) else { throw refus("\(nom) : hotes") }
            let cle = String(s.dropFirst(prefixeAdresse.count))
            // Le site est celui que la personne choisit : le réglage doit exister et être une adresse.
            guard reglages.contains(where: { $0.cle == cle && $0.type == .adresse }) else {
                throw refus("\(nom) : hotes : « \(ReglagePlugin.extrait(cle, 40)) » n'est pas un réglage de type adresse")
            }
            hotes = .adresse(cle)
        } else if let liste = JSONLu.tableau(o["hotes"]) {
            guard (1...maxHotes).contains(liste.count) else { throw refus("\(nom) : hotes") }
            var sites: [String] = []
            for h in liste {
                // Aucun blanc rogné : même verdict que le SDK Rust, qui ne rogne rien.
                guard let brut = JSONLu.chaine(h), brut == brut.trimmingCharacters(in: .whitespacesAndNewlines),
                      case .success(let a) = AdresseReglage.normaliser(brut) else {
                    throw refus("\(nom) : site « \(JSONLu.chaine(h).map { ReglagePlugin.extrait($0, 60) } ?? "") »")
                }
                if !sites.contains(a.ecriture) { sites.append(a.ecriture) }
            }
            hotes = .liste(sites)
        } else {
            throw refus("\(nom) : hotes")
        }
        // OAuth 2 après les sites : le jeton d'un fournisseur ne part jamais vers un site choisi après l'approbation.
        var oauth2: OAuth2Plugin?
        if let brut = o["oauth2"] {
            if case .adresse = hotes { throw refus("\(nom) : oauth2 demande des sites écrits dans le manifeste") }
            oauth2 = try OAuth2Plugin.lire(brut, nom: nom)
        }
        guard case .success(let aide) = ReglagePlugin.lireAide(o["aide"]) else { throw refus("\(nom) : aide") }
        return SecretPlugin(nom: nom, libelle: libelle, hotes: hotes, oauth2: oauth2, aide: aide)
    }

    // MARK: Lecture des en-têtes

    /// Ce nom d'en-tête est-il permis à un plugin ?
    public static func nomEntetePermis(_ nom: String) -> Bool {
        let scalaires = Array(nom.unicodeScalars)
        guard (1...borneNomEntete).contains(scalaires.count), scalaires.allSatisfy(estCaractereDeJeton) else { return false }
        let bas = AdressePlugin.minusculesASCII(nom)
        return !entetesRefuses.contains(bas) && !prefixesEntetesRefuses.contains(where: { bas.hasPrefix($0) })
    }

    /// Caractère permis dans un nom d'en-tête HTTP (RFC 9110, « token »).
    private static func estCaractereDeJeton(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: return true
        default: return "!#$%&'*+-.^_`|~".unicodeScalars.contains(s)
        }
    }

    /// `entetes` d'un transport `http` de schéma 2 : un objet nom → modèle de valeur (absent = aucun).
    static func lireEntetes(_ brut: Any?, reglages: [ReglagePlugin],
                            secrets: [SecretPlugin]) throws(ErreurContrat) -> [String: String] {
        guard let brut else { return [:] }
        guard let o = JSONLu.objet(brut) else { throw refusEntete("entetes doit être un objet") }
        if o.count > maxEntetes { throw refusEntete("\(o.count) en-têtes (\(maxEntetes) au plus)") }
        var entetes: [String: String] = [:]
        // L'ordre du dictionnaire importe peu : tous les refus d'en-tête portent le même code.
        for (nom, valeur) in o.map({ ($0.key.texte, $0.value) }) {
            guard nomEntetePermis(nom) else { throw refusEntete("nom : \(ReglagePlugin.extrait(nom, 40))") }
            let bas = AdressePlugin.minusculesASCII(nom)
            if entetes.keys.contains(where: { AdressePlugin.minusculesASCII($0) == bas }) {
                throw refusEntete("en double : \(ReglagePlugin.extrait(nom, 40))")
            }
            guard let modele = JSONLu.chaine(valeur) else {
                throw refusEntete("\(ReglagePlugin.extrait(nom, 40)) : la valeur doit être un texte")
            }
            try verifierModele(nom: nom, modele, reglages: reglages, secrets: secrets)
            entetes[nom] = modele
        }
        return entetes
    }

    /// Les morceaux d'un modèle de valeur : du texte, un jeton `{secret.nom}`, un réglage `{reglage.cle}` ou la valeur
    /// d'un geste `{valeur.nom}` (V1.7 : le corps d'une commande à valeur seulement).
    enum MorceauModele: Equatable {
        case texte(String)
        case secret(String)
        case reglage(String)
        case valeur(String)
        /// `{element.entite}` : l'entité de l'élément que la personne touche (`DomainePlugin`).
        case element
    }

    /// Découpe un modèle de valeur. Rend `nil` (avec la raison) si une accolade n'est pas un gabarit connu : le même
    /// découpage sert à juger le manifeste et à remplir la requête.
    static func decouper(_ modele: String) -> Result<[MorceauModele], RaisonModele> {
        // Sur les OCTETS, comme le SDK Rust : pour `String`, « { » suivi d'une marque combinante est un autre caractère que « { »,
        // et ce qui est un gabarit non fermé d'un côté passerait pour du texte de l'autre. Une accolade est un octet ASCII : elle ne
        // coupe jamais un caractère en deux.
        let ouvre = UInt8(ascii: "{"), ferme = UInt8(ascii: "}")
        func texte(_ o: ArraySlice<UInt8>) -> String { String(decoding: o, as: UTF8.self) }
        var morceaux: [MorceauModele] = []
        var reste = Array(modele.utf8)[...]
        while let i = reste.firstIndex(where: { $0 == ouvre || $0 == ferme }) {
            if i > reste.startIndex { morceaux.append(.texte(texte(reste[..<i]))) }
            if reste[i] == ferme { return .failure(.accoladeSeule) }
            guard let fin = reste[i...].firstIndex(of: ferme) else { return .failure(.nonFerme) }
            let jeton = reste[i...fin]
            /// La clé d'un gabarit de ce préfixe (`{secret.`).
            func cle(_ prefixe: String) -> String? {
                jeton.starts(with: prefixe.utf8) ? texte(jeton.dropFirst(prefixe.utf8.count).dropLast()) : nil
            }
            if let c = cle(prefixeJeton) {
                morceaux.append(.secret(c))
            } else if let c = cle(ReglagePlugin.prefixeJeton) {
                morceaux.append(.reglage(c))
            } else if let c = cle(ParametrePlugin.prefixeValeur) {
                morceaux.append(.valeur(c))
            } else if jeton.elementsEqual(DomaineCommande.gabarit.utf8) {
                morceaux.append(.element)
            } else {
                return .failure(.inconnu(ReglagePlugin.extrait(texte(jeton), 40)))
            }
            reste = reste[(fin + 1)...]
        }
        if !reste.isEmpty { morceaux.append(.texte(texte(reste))) }
        return .success(morceaux)
    }

    enum RaisonModele: Error, Equatable {
        case accoladeSeule, nonFerme, inconnu(String)
    }

    /// Une valeur d'en-tête : de 1 à 512 caractères d'ASCII imprimable ; les seules accolades sont des gabarits
    /// `{secret.nom}` (un jeton déclaré) ou `{reglage.cle}` (un réglage déclaré, qui n'est pas une adresse).
    private static func verifierModele(nom: String, _ modele: String, reglages: [ReglagePlugin],
                                       secrets: [SecretPlugin]) throws(ErreurContrat) {
        func mauvais(_ raison: String) -> ErreurContrat { refusEntete("\(ReglagePlugin.extrait(nom, 40)) : \(raison)") }
        guard (1...borneValeurEntete).contains(modele.unicodeScalars.count) else { throw mauvais("valeur de 1 à 512 caractères") }
        guard modele.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) else {
            throw mauvais("la valeur ne porte que de l'ASCII imprimable")
        }
        let morceaux: [MorceauModele]
        switch decouper(modele) {
        case .success(let m): morceaux = m
        case .failure(.accoladeSeule): throw mauvais("accolade fermante seule")
        case .failure(.nonFerme): throw mauvais("gabarit non fermé")
        case .failure(.inconnu(let j)): throw mauvais("gabarit inconnu : \(j)")
        }
        for m in morceaux {
            switch m {
            case .texte: break
            case .secret(let cle):
                guard secrets.contains(where: { $0.nom == cle }) else {
                    throw mauvais("« \(ReglagePlugin.extrait(cle, 40)) » n'est pas un jeton déclaré")
                }
            case .reglage(let cle):
                guard let r = reglages.first(where: { $0.cle == cle }) else {
                    throw mauvais("« \(ReglagePlugin.extrait(cle, 40)) » n'est pas un réglage déclaré")
                }
                if r.type == .adresse { throw mauvais("une adresse ne se cite pas dans un en-tête") }
            case .valeur:
                throw mauvais("une valeur ne se cite que dans le corps d'une commande, jamais dans un en-tête")
            case .element:
                throw mauvais("l'élément touché ne se cite que dans le corps d'une commande, jamais dans un en-tête")
            }
        }
    }

    /// Les noms de jetons que citent les en-têtes (dans l'ordre d'apparition, sans doublon).
    public static func nomsCites(dansEntetes entetes: [String: String]) -> [String] {
        var vus: [String] = []
        for nom in entetes.keys.sorted() {
            guard case .success(let morceaux) = decouper(entetes[nom] ?? "") else { continue }
            for m in morceaux {
                if case .secret(let cle) = m, !vus.contains(cle) { vus.append(cle) }
            }
        }
        return vus
    }

    // MARK: La saisie d'un jeton (formulaire)

    /// Juge ce que la personne a collé pour CE jeton. `nil` pour une saisie vide (aucun changement) ; sinon la
    /// valeur, rognée aux deux bouts. Visible ASCII sans espace, 512 au plus : c'est ce qui entre dans un en-tête.
    /// Le refus ne cite JAMAIS la valeur.
    public func valider(saisie brute: String) -> Result<String?, RefusSaisie> {
        func refus(_ phrase: String) -> Result<String?, RefusSaisie> {
            .failure(RefusSaisie(cle: Self.cleDeSaisie(nom), phrase: phrase))
        }
        let saisie = brute.trimmingCharacters(in: .whitespacesAndNewlines)
        if saisie.isEmpty { return .success(nil) }
        if saisie.unicodeScalars.count > Self.borneValeur { return refus(L("« \(libelle) » dépasse \(Self.borneValeur) caractères.")) }
        if saisie.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value > 0x7E }) {
            return refus(L("« \(libelle) » : écris seulement le jeton, en caractères simples et sans espace (sans « Bearer » devant)."))
        }
        return .success(saisie)
    }

    /// La clé d'un champ de jeton dans le formulaire : aucun réglage ne peut la porter (une clé de réglage n'a pas de point).
    public static func cleDeSaisie(_ nom: String) -> String { "secret.\(nom)" }
}

extension ManifestePlugin {
    /// Les jetons que la lecture de ce plugin envoie : ceux que ses en-têtes citent, lectures déclarées comprises. Sans eux, la
    /// lecture ne part pas.
    public var secretsDeLecture: [SecretPlugin] {
        let cites = SecretPlugin.nomsCites(dansEntetes: entetes) + lectures.flatMap(\.nomsDeJetons)
        return secrets.filter { cites.contains($0.nom) }
    }

    /// Les noms des en-têtes dont la valeur porte un jeton (triés) : ce que l'écran d'approbation nomme.
    public var entetesPortantUnJeton: [String] {
        entetes.keys.sorted().filter { nom in
            guard case .success(let morceaux) = SecretPlugin.decouper(entetes[nom] ?? "") else { return false }
            return morceaux.contains { if case .secret = $0 { true } else { false } }
        }
    }
}
