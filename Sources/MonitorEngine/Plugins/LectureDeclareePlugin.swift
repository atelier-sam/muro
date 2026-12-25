// LectureDeclareePlugin.swift
//
// Les LECTURES DÉCLARÉES d'un module `wasm` (contrat v2) : une requête écrite d'avance dans le manifeste, que le module ne fait
// que DEMANDER par son identifiant. Même contrat que `plugin-sdk/crates/dashboard-plugin/src/lecture_declaree.rs`, mêmes
// vecteurs (`manifestes-v2.json`, `capacites.json`, `json-canonique.json`).
//
// `http-get` suffit à lire une adresse. Certains serveurs ne répondent à une question que par `POST` (un modèle Home Assistant
// sur `/api/template`) : le module ne peut pas écrire ce corps lui-même, sinon une lecture deviendrait une écriture que personne
// n'a approuvée. Le MANIFESTE l'écrit donc, et c'est lui que la personne approuve :
//  - quatre lectures au plus ; un identifiant (même alphabet qu'une clé de réglage, unique) ; `GET` ou `POST` ;
//  - une adresse jugée comme celle d'une commande, dont le site est l'un des `hotes` du transport, ou un réglage de type adresse ;
//  - un `corps` JSON FIXE avec `POST`, jamais avec `GET` : aucun gabarit du contrat, dans aucune des deux langues. 8 Ko au plus
//    sous sa forme CANONIQUE (`JSONCanonique`), qui est à la fois ce qui part, ce que l'écran d'approbation montre et ce dont la
//    capacité porte l'empreinte : il ne peut pas y avoir d'écart entre les trois ;
//  - jamais un appel de service (`/api/services/…`), en `POST` rien d'autre que `/api/template` sous `/api/`, et un `POST` ne part
//    qu'une fois par rendu (`PostsDuRendu`) ;
//  - des en-têtes comme ceux du transport, sans `Content-Type` (l'hôte pose `application/json` avec un corps) ni ceux qui remplacent
//    l'adresse derrière un relais (`X-Original-URL`).
//
// Limite que l'écran d'approbation doit dire : un `POST` peut agir sur le serveur, et une lecture part sans toucher.

import Foundation

public enum MethodeLecture: String, Equatable, Sendable {
    case get = "GET"
    case post = "POST"
}

public struct LectureDeclareePlugin: Equatable, Sendable {
    public let id: String
    public let methode: MethodeLecture
    /// L'adresse, avec ses gabarits `{reglage.cle}` éventuels.
    public let url: String
    /// Le corps d'un `POST` : FIXE, aucun gabarit n'y est jamais rempli.
    public let corps: CorpsCommande?
    /// nom → modèle de valeur, comme les en-têtes d'un transport `http`.
    public let entetes: [String: String]

    public init(id: String, methode: MethodeLecture, url: String, corps: CorpsCommande? = nil, entetes: [String: String] = [:]) {
        self.id = id; self.methode = methode; self.url = url; self.corps = corps; self.entetes = entetes
    }

    /// Lectures déclarées permises dans un manifeste.
    public static let max = 4
    /// Taille du corps, en octets de sa forme canonique.
    public static let tailleCorps = 8_192

    /// Le début de l'adresse RÉSERVÉE par laquelle un module demande une lecture déclarée : `http-get("lecture:etats", "")`.
    /// Une adresse réservée, et non une fonction de plus dans le WIT : la boîte garde sa version, aucun module compilé n'est à
    /// refaire, et une app plus ancienne refuse la lecture proprement (ce n'est pas une adresse `http`). Elle ne se confond avec
    /// rien : `AdressePlugin.analyser` n'accepte que ce qui porte `://`.
    static let prefixeDemande = "lecture:"

    /// L'identifiant de la lecture déclarée qu'une adresse demande ; `nil` : une adresse ordinaire.
    static func idDemande(_ url: String) -> String? {
        let u = Array(url.utf8), p = Array(prefixeDemande.utf8)
        guard u.starts(with: p) else { return nil }
        return String(decoding: u.dropFirst(p.count), as: UTF8.self)
    }

    /// Les débuts des gabarits du contrat, dans les deux langues. La table des clés anglaises ne traduit PAS ce corps (il
    /// appartient au serveur) : les deux écritures sont donc cherchées ici.
    private static let gabaritsInterdits = ["{reglage.", "{setting.", "{secret.", "{valeur.", "{value.", "{element."]

    /// Le texte exact du corps qui part (`nil` : pas de corps).
    public var corpsEnvoye: String? { corps.map { JSONCanonique.ecrire($0) } }

    /// Le SHA-256 du corps envoyé, en hexadécimal minuscule : un corps qui change est une capacité qui change.
    public var empreinteDuCorps: String? { corpsEnvoye.map { EmpreintesPlugin.sha256(Data($0.utf8)) } }

    /// Les noms des jetons que les en-têtes de cette lecture citent.
    public var nomsDeJetons: [String] { SecretPlugin.nomsCites(dansEntetes: entetes) }

    /// L'arbre canonique des vecteurs d'or.
    var normalise: [String: Any] {
        var o: [String: Any] = ["id": id, "methode": methode.rawValue, "url": url]
        if let corps { o["corps"] = corps.normalise }
        if !entetes.isEmpty { o["entetes"] = entetes }
        return o
    }

    // MARK: Lecture

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.lectureInvalide, detail) }

    /// Le tableau `lectures` d'un manifeste de schéma 2 (absent = aucune).
    static func lire(_ brut: Any?, transport: TransportPlugin, reglages: [ReglagePlugin],
                     secrets: [SecretPlugin]) throws(ErreurContrat) -> [LectureDeclareePlugin] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw refus("lectures") }
        if liste.count > max { throw ErreurContrat(.lecturesTropNombreuses, "\(liste.count)") }
        // Seul un module DEMANDE une lecture : sur un autre transport elle ne partirait jamais, et l'auteur la croirait active.
        guard case .wasm(_, let hotes) = transport else { throw refus("« lectures » n'a de sens qu'avec le transport wasm") }
        var lectures: [LectureDeclareePlugin] = []
        for element in liste {
            let l = try lireUne(element, hotes: hotes, reglages: reglages, secrets: secrets)
            if lectures.contains(where: { $0.id == l.id }) { throw refus("id en double : \(l.id)") }
            lectures.append(l)
        }
        return lectures
    }

    private static func lireUne(_ element: Any, hotes: [String], reglages: [ReglagePlugin],
                                secrets: [SecretPlugin]) throws(ErreurContrat) -> LectureDeclareePlugin {
        guard let o = JSONLu.objet(element) else { throw refus("une lecture doit être un objet") }
        guard let id = JSONLu.chaine(o["id"]), ReglagePlugin.cleValide(id) else {
            throw refus("id : \(JSONLu.chaine(o["id"]).map { ReglagePlugin.extrait($0, 40) } ?? "")")
        }
        guard let methode = JSONLu.chaine(o["methode"]).flatMap(MethodeLecture.init(rawValue:)) else {
            throw refus("\(id) : methode (GET ou POST)")
        }

        guard let url = JSONLu.chaine(o["url"]), url.unicodeScalars.count <= TextePlugin.Borne.url else { throw refus("\(id) : url") }
        let analysable: String
        do { analysable = try ReglagePlugin.substituerPourAnalyse(url, reglages: reglages) }
        catch { throw refus("\(id) : url : gabarit \(error.detail ?? "")") }
        guard let adresse = AdressePlugin.analyser(analysable) else { throw refus("\(id) : url : \(ReglagePlugin.extrait(url, 80))") }
        guard adresse.schema == "http" || adresse.schema == "https" else { throw refus("\(id) : url : schéma \(adresse.schema)") }
        if CiblePlugin.contientUneRemontee(analysable) { throw refus("\(id) : url : « .. » : \(ReglagePlugin.extrait(url, 80))") }
        // Une lecture part toute seule, à chaque passage : appeler un service est le métier d'une commande.
        if let raison = CiblePlugin.lectureQuiAgirait(analysable, post: methode == .post) { throw refus("\(id) : url : \(raison)") }
        // Un site écrit en dur est un site déclaré du module, au port près ; un site-gabarit est celui que la personne choisit.
        if !GabaritPlugin.siteEstUnJeton(url) {
            let ecriture = HoteAutorise(hote: adresse.hote, port: adresse.port).ecriture
            guard hotes.contains(ecriture) else {
                throw refus("\(id) : url : le site « \(ReglagePlugin.extrait(ecriture, 60)) » n'est pas dans « hotes »")
            }
        }

        var corps: CorpsCommande?
        if let brutCorps = o["corps"] {
            guard methode == .post else { throw refus("\(id) : corps : une lecture GET n'en a pas") }
            corps = try lireCorps(id: id, brutCorps)
        }

        let entetes: [String: String]
        do { entetes = try SecretPlugin.lireEntetes(o["entetes"], reglages: reglages, secrets: secrets) }
        catch { throw ErreurContrat(error.code, "\(id) : \(error.detail ?? "")") }
        if entetes.keys.contains(where: { AdressePlugin.minusculesASCII($0) == "content-type" }) {
            throw ErreurContrat(.enteteInvalide, "\(id) : « Content-Type » est posé par l'app")
        }
        if let nom = entetes.keys.sorted().first(where: { CiblePlugin.entetesDeReecriture.contains(AdressePlugin.minusculesASCII($0)) }) {
            throw ErreurContrat(.enteteInvalide, "\(id) : « \(nom) » remplacerait l'adresse de la lecture")
        }
        return LectureDeclareePlugin(id: id, methode: methode, url: url, corps: corps, entetes: entetes)
    }

    private static func lireCorps(id: String, _ brut: Any) throws(ErreurContrat) -> CorpsCommande {
        func mauvais(_ raison: String) -> ErreurContrat { refus("\(id) : corps : \(raison)") }
        guard brut is ObjetJSON || brut is [Any] else { throw mauvais("un objet ou une liste") }
        var noeuds = 0
        let corps = try parcourir(brut, profondeur: 1, noeuds: &noeuds, mauvais: mauvais)
        guard JSONCanonique.ecrire(corps).utf8.count <= tailleCorps else { throw mauvais("8 Ko au plus") }
        return corps
    }

    private static func parcourir(_ v: Any, profondeur: Int, noeuds: inout Int,
                                  mauvais: (String) -> ErreurContrat) throws(ErreurContrat) -> CorpsCommande {
        noeuds += 1
        if noeuds > CommandePlugin.maxNoeudsCorps { throw mauvais("\(CommandePlugin.maxNoeudsCorps) valeurs au plus") }
        func fixe(_ s: String) throws(ErreurContrat) {
            guard let g = gabaritsInterdits.first(where: { TexteExact.contient(s, $0) }) else { return }
            throw mauvais("le corps d'une lecture est fixe, il ne cite pas « \(g)…} »")
        }
        func profondeurPermise() throws(ErreurContrat) {
            guard profondeur <= CommandePlugin.profondeurCorps else { throw mauvais("\(CommandePlugin.profondeurCorps) niveaux au plus") }
        }
        switch v {
        case is NSNull: return .nul
        case let b as Bool: return .booleen(b)
        case let n as Int:
            guard (-CommandePlugin.entierMaxCorps...CommandePlugin.entierMaxCorps).contains(n) else {
                throw mauvais("un nombre du corps est un entier de 15 chiffres au plus")
            }
            return .entier(n)
        // Un décimal ne s'écrit pas pareil dans les deux langages : la forme canonique n'en porte pas.
        case is Double: throw mauvais("un nombre du corps est un entier de 15 chiffres au plus")
        case let s as String:
            try fixe(s)
            return .texte(s)
        case let liste as [Any]:
            try profondeurPermise()
            var sortie: [CorpsCommande] = []
            for e in liste { sortie.append(try parcourir(e, profondeur: profondeur + 1, noeuds: &noeuds, mauvais: mauvais)) }
            return .liste(sortie)
        case let champs as ObjetJSON:
            try profondeurPermise()
            var sortie: [TexteExact: CorpsCommande] = [:]
            for (nom, valeur) in champs {
                try fixe(nom.texte)
                sortie[nom] = try parcourir(valeur, profondeur: profondeur + 1, noeuds: &noeuds, mauvais: mauvais)
            }
            return .objet(sortie)
        default: throw mauvais("valeur inconnue")
        }
    }

}

// MARK: - Une fois par rendu

/// Les lectures `POST` déjà parties pendant UN rendu, par identifiant.
final class PostsDuRendu: @unchecked Sendable {
    private let verrou = NSLock()
    private var partis: Set<String> = []

    /// Vrai la première fois : cette lecture peut partir.
    func reserver(_ id: String) -> Bool { verrou.withLock { partis.insert(id).inserted } }
}

// MARK: - La forme canonique

/// La forme CANONIQUE d'un corps : sans blanc, clés triées par octets, seuls `"`, `\` et les caractères de contrôle échappés
/// (`\u00xx` minuscule), tout le reste tel quel en UTF-8. Écrite à la main : `JSONSerialization` et `serde_json` n'écrivent pas
/// le même texte, or ce qui part, ce que la personne lit et ce dont on prend l'empreinte doivent être les mêmes octets.
enum JSONCanonique {
    static func ecrire(_ c: CorpsCommande) -> String {
        var sortie = String.UnicodeScalarView()
        ecrire(c, &sortie)
        return String(sortie)
    }

    private static func ecrire(_ c: CorpsCommande, _ sortie: inout String.UnicodeScalarView) {
        switch c {
        case .nul: sortie.append(contentsOf: "null".unicodeScalars)
        case .booleen(let b): sortie.append(contentsOf: (b ? "true" : "false").unicodeScalars)
        case .entier(let n): sortie.append(contentsOf: String(n).unicodeScalars)
        case .texte(let s): texte(s, &sortie)
        case .liste(let l):
            sortie.append("[")
            for (i, e) in l.enumerated() {
                if i > 0 { sortie.append(",") }
                ecrire(e, &sortie)
            }
            sortie.append("]")
        case .objet(let o):
            sortie.append("{")
            for (i, cle) in o.keys.sorted().enumerated() {
                if i > 0 { sortie.append(",") }
                texte(cle.texte, &sortie)
                sortie.append(":")
                ecrire(o[cle] ?? .nul, &sortie)
            }
            sortie.append("}")
        }
    }

    private static func texte(_ s: String, _ sortie: inout String.UnicodeScalarView) {
        sortie.append("\"")
        for u in s.unicodeScalars {
            switch u.value {
            case 0x22: sortie.append(contentsOf: "\\\"".unicodeScalars)
            case 0x5C: sortie.append(contentsOf: "\\\\".unicodeScalars)
            case 0..<0x20: sortie.append(contentsOf: String(format: "\\u%04x", u.value).unicodeScalars)
            default: sortie.append(u)
            }
        }
        sortie.append("\"")
    }
}
