// ProtocoleBoite.swift
//
// Le fil entre l'application et l'hôte de la boîte WebAssembly (`dashboard-plugin-hote`, dans `Contents/Helpers`) :
// une ligne JSON par message, dans les deux sens. Pur, sans processus : encodage des lignes de l'application, décodage
// TOLÉRANT et CIBLÉ des lignes de l'hôte (un champ inconnu est ignoré, un type inconnu se dit `autre`). La référence
// est `plugin-sdk/crates/dashboard-plugin-hote/src/protocole.rs` : les deux côtés se lisent l'un l'autre.
//
// L'hôte ne fait AUCUNE requête : un `http-get` du plugin arrive ici comme une ligne `http`, que l'application juge
// (`ExemplairePlugin.adresseDeBoite`), remplit (`JetonsPlugin.entetes(nommes:…)`, trousseau lu APRÈS le jugement),
// envoie par sa session de sondes, et rend par une ligne `http`. Un jeton ne traverse jamais l'hôte.

import Foundation

/// Le paquet du contrat que cette application parle. Un hôte qui annonce un autre paquet n'est pas employé.
public enum ContratBoite {
    public static let paquet = "dashboard:plugin@2.0.0"
    /// Le corps d'une réponse HTTP rendue au plugin (`bornes::CORPS`).
    public static let corpsMax = 1 << 20
    /// Les en-têtes d'une réponse rendus au plugin (`bornes::ENTETES_REPONSE`).
    public static let entetesReponseMax = 32
    /// La durée totale d'un rendu côté hôte (`bornes::DUREE_TOTALE`), et la marge au-delà de laquelle l'application
    /// considère l'hôte comme fautif : il aurait dû rendre sa ligne `fin` lui-même.
    public static let dureeTotale: TimeInterval = 30
    public static let margeApplication: TimeInterval = 5
}

/// Ce que l'application a obtenu pour une lecture demandée par le plugin.
public enum ResultatHttpBoite: Equatable, Sendable {
    case reponse(statut: Int, entetes: [(String, String)], corps: Data)
    /// Refusée avant tout envoi (site non déclaré, jeton absent…) ; la raison, en une phrase.
    case refusee(String)
    case injoignable(String)
    case delaiDepasse
    case tropGrosse
    /// Une redirection, jamais suivie.
    case redirection(Int)

    public static func == (a: ResultatHttpBoite, b: ResultatHttpBoite) -> Bool {
        switch (a, b) {
        case let (.reponse(s1, e1, c1), .reponse(s2, e2, c2)):
            s1 == s2 && c1 == c2 && e1.count == e2.count && zip(e1, e2).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        case let (.refusee(x), .refusee(y)), let (.injoignable(x), .injoignable(y)): x == y
        case (.delaiDepasse, .delaiDepasse), (.tropGrosse, .tropGrosse): true
        case let (.redirection(x), .redirection(y)): x == y
        default: false
        }
    }
}

/// Comment un rendu a fini, vu de l'hôte.
public enum FinBoite: Equatable, Sendable {
    /// La réponse du plugin : texte JSON, jugé ensuite comme celle de tout autre transport (`ReponsePlugin`).
    case reponse(String)
    /// Le plugin dit qu'il ne peut pas rendre : `configuration`, `service` ou `interne`.
    case erreur(cote: String, message: String)
    /// La boîte a arrêté le rendu, ou n'a pas pu le lancer : code stable (`Echec::code` côté Rust).
    case echec(cause: String, detail: String?)
}

/// Une ligne de l'hôte.
public enum SortieBoite: Equatable, Sendable {
    case pret(version: String, wit: String, moteur: String)
    case http(id: UInt64, lecture: UInt32, url: String, entetes: [String])
    case journal(id: UInt64, message: String)
    case fin(id: UInt64, FinBoite, calculMs: UInt64, dureeMs: UInt64, lectures: UInt32, journal: String?)
    /// L'hôte n'a pas compris une ligne de l'application : c'est une faute de CE côté-ci.
    case protocole(String)
    /// Un type que cette version ne connaît pas : ignoré (un hôte plus récent peut en dire davantage).
    case autre(String)
    /// La ligne ne se lit pas : l'hôte parle autrement, on ne continue pas avec lui.
    case illisible(String)
}

public enum ProtocoleBoite {

    // MARK: Application → hôte

    /// Demande de rendu. `fuseau` est la TABLE des changements de décalage du Mac autour de l'instant du rendu, jamais un
    /// décalage unique (`TableFuseau`). Sa forme sur le fil, que `protocole.rs` (`Entree::Rendre`) lit à l'identique :
    ///
    ///     "fuseau": {"debut_s": 1763000000, "fin_s": 1832000000, "decalage_debut_min": 60,
    ///                "changements": [{"epoque_s": 1774746000, "decalage_min": 120}, …]}
    ///
    /// `debut_s` / `fin_s` : la fenêtre (secondes depuis 1970, au plus 800 jours) ; `decalage_debut_min` : le décalage au
    /// début ; `changements` : l'instant où chaque nouveau décalage commence, strictement croissants, dans
    /// `]debut_s, fin_s]`, soixante-quatre au plus, décalages entre −1080 et 1080 minutes. L'hôte REFUSE la ligne entière
    /// (réponse `protocole`) pour une table qui ne tient pas ces règles ; hors fenêtre, il sert le décalage de la borne
    /// la plus proche.
    public static func rendre(id: UInt64, module: String, sha256: String, config: String, fuseau: TableFuseau) -> Data {
        ligne(["op": "rendre", "id": id, "module": module, "sha256": sha256, "config": config,
               "fuseau": fuseau.objet])
    }

    public static func http(id: UInt64, lecture: UInt32, _ r: ResultatHttpBoite) -> Data {
        let resultat: [String: Any]
        switch r {
        case .reponse(let statut, let entetes, let corps):
            resultat = ["type": "reponse", "statut": statut, "entetes": entetes.map { [$0.0, $0.1] },
                        "corps_b64": corps.base64EncodedString()]
        case .refusee(let raison): resultat = ["type": "refusee", "raison": raison]
        case .injoignable(let raison): resultat = ["type": "injoignable", "raison": raison]
        case .delaiDepasse: resultat = ["type": "delai-depasse"]
        case .tropGrosse: resultat = ["type": "trop-grosse"]
        case .redirection(let statut): resultat = ["type": "redirection", "statut": statut]
        }
        return ligne(["op": "http", "id": id, "lecture": lecture, "resultat": resultat])
    }

    public static func annuler(id: UInt64) -> Data { ligne(["op": "annuler", "id": id]) }
    public static let quitter = Data(#"{"op":"quitter"}"#.utf8 + [0x0A])

    private static func ligne(_ objet: [String: Any]) -> Data {
        // Les valeurs sont des chaînes, des entiers, des tableaux de chaînes : la sérialisation ne peut pas échouer. Le
        // repli est une ligne que l'hôte refusera (`protocole`), jamais un crash.
        var d = (try? JSONSerialization.data(withJSONObject: objet, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        d.append(0x0A)
        return d
    }

    // MARK: Hôte → application

    public static func decoder(_ ligne: Data) -> SortieBoite {
        guard let o = (try? JSONSerialization.jsonObject(with: ligne)) as? [String: Any] else {
            return .illisible("ligne qui n'est pas un objet JSON")
        }
        guard let type = o["type"] as? String else { return .illisible("ligne sans « type »") }
        func entier<T: FixedWidthInteger>(_ cle: String) -> T? {
            // `JSONSerialization` rend des NSNumber : un booléen ou un réel n'est pas un entier ici.
            guard let n = o[cle] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            let d = n.doubleValue
            guard d.rounded() == d, let v = Int64(exactly: d) else { return nil }
            return T(exactly: v)
        }
        switch type {
        case "pret":
            guard let version = o["version"] as? String, let wit = o["wit"] as? String else {
                return .illisible("« pret » incomplet")
            }
            return .pret(version: version, wit: wit, moteur: o["moteur"] as? String ?? "")
        case "http":
            guard let id: UInt64 = entier("id"), let lecture: UInt32 = entier("lecture"), let url = o["url"] as? String,
                  let entetes = o["entetes"] as? [String] else { return .illisible("« http » incomplet") }
            return .http(id: id, lecture: lecture, url: url, entetes: entetes)
        case "journal":
            guard let id: UInt64 = entier("id"), let message = o["message"] as? String else {
                return .illisible("« journal » incomplet")
            }
            return .journal(id: id, message: message)
        case "fin":
            guard let id: UInt64 = entier("id"), let r = o["resultat"] as? [String: Any], let t = r["type"] as? String else {
                return .illisible("« fin » incomplet")
            }
            let fin: FinBoite
            switch t {
            case "reponse":
                guard let texte = r["texte"] as? String else { return .illisible("« fin » sans texte") }
                fin = .reponse(texte)
            case "erreur":
                guard let cote = r["cote"] as? String, let message = r["message"] as? String else {
                    return .illisible("« fin » d'erreur incomplète")
                }
                fin = .erreur(cote: cote, message: message)
            case "echec":
                guard let cause = r["cause"] as? String else { return .illisible("« fin » d'échec sans cause") }
                fin = .echec(cause: cause, detail: r["detail"] as? String)
            default:
                // Une fin que cette version ne sait pas lire reste une fin : le rendu ne doit pas attendre pour rien.
                fin = .echec(cause: t, detail: nil)
            }
            return .fin(id: id, fin, calculMs: entier("calcul_ms") ?? 0, dureeMs: entier("duree_ms") ?? 0,
                        lectures: entier("lectures") ?? 0, journal: o["journal"] as? String)
        case "protocole":
            return .protocole(o["detail"] as? String ?? "")
        default:
            return .autre(type)
        }
    }
}

// MARK: - Ce que la personne lit

/// Pourquoi un plugin `wasm` n'a pas rendu. Aucune phrase ne porte un corps de réponse ni une valeur de jeton.
public enum EchecBoite: Error, Equatable, Sendable {
    /// L'hôte est absent, s'est arrêté, ou parle un autre contrat.
    case indisponible(String)
    /// La boîte a arrêté le rendu (code stable, détail éventuel).
    case echec(cause: String, detail: String?)
    /// Le plugin dit lui-même qu'il ne peut pas rendre.
    case erreurPlugin(cote: String, message: String)

    public var phrase: String {
        switch self {
        case .indisponible(let raison):
            return "La boîte des plugins WebAssembly n'est pas disponible : \(raison)."
        case .erreurPlugin(let cote, let message):
            let m = TextePlugin.assainir(message, max: 200)
            switch cote {
            case "configuration": return "Le plugin dit que ses réglages ne vont pas : « \(m) »"
            case "service": return "Le plugin dit que son service ne répond pas comme prévu : « \(m) »"
            default: return "Le plugin dit qu'il a rencontré un problème : « \(m) »"
            }
        case .echec(let cause, let detail):
            let d = detail.map { TextePlugin.assainir($0, max: 120) }.flatMap { $0.isEmpty ? nil : $0 }
            let suite = d.map { " (\($0))" } ?? ""
            switch cause {
            case "module-illisible": return "Le module du plugin n'a pas pu être lu\(suite)."
            case "empreinte": return "Le module a changé depuis son approbation : il n'est pas lancé."
            case "module-invalide": return "Ce fichier n'est pas un module WebAssembly que la boîte sait lancer\(suite)."
            case "acces-refuse": return "Le module demande un accès que la boîte ne donne pas\(suite)."
            case "version-plus-recente": return "Le module est écrit pour une version plus récente de l'app\(suite)."
            case "instanciation": return "Le module n'a pas pu démarrer\(suite)."
            case "echeance-calcul": return "Le plugin a calculé plus de 2 s : il a été arrêté."
            case "echeance-totale": return "Le plugin n'a pas fini en \(Int(ContratBoite.dureeTotale)) s : il a été arrêté."
            case "memoire": return "Le plugin a demandé plus de 32 Mo de mémoire : il a été arrêté."
            case "pile": return "Le plugin s'est enfoncé trop loin (pile pleine) : il a été arrêté."
            case "piege": return "Le plugin s'est arrêté sur une faute\(suite)."
            case "reponse-trop-grosse": return "La réponse du plugin dépasse \(ReponsePlugin.tailleMax / 1024) Ko."
            case "config-trop-grosse": return "La configuration de cet exemplaire est trop longue : rien n'est lancé."
            case "annule": return "La lecture a été annulée."
            case "application-partie": return "La boîte a perdu le fil de l'app pendant le rendu."
            case "occupe": return "La boîte rend déjà deux plugins : celui-ci sera lu au prochain passage."
            case "doublon": return "Un rendu de ce plugin est déjà en cours."
            default: return "La boîte a arrêté le plugin (\(TextePlugin.assainir(cause, max: 40)))\(suite)."
            }
        }
    }
}
