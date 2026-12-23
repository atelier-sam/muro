// VisibiliteServices.swift
//
// « Quels services le Mac surveille » : lire et changer `monitored_by: [mac]` dans le services.yaml que le
// moteur lit (sa `SourceDeConfiguration` ; dans le produit privé, le module du moteur copie celui du serveur par scp).
// `ConfigSchema.servicesMac` ne garde que les services dont `monitored_by`
// contient « mac » : ce réglage décide donc de ce que le Mac SONDE, AFFICHE et ALERTE. Un service retiré
// n'est plus sondé du tout (pas de Telegram non plus), ce n'est pas seulement un masquage.
//
// Remplace le helper Python `toggle_visibility.py`, qui vivait hors du dépôt (~/Library/Application Support)
// et exigeait pyyaml : il rechargeait le fichier avec `yaml.safe_dump`, ce qui RÉÉCRIVAIT tout le fichier
// (les commentaires faits à la main, comme le bloc des sondes ops, disparaissaient à chaque bascule).
//
// Ici l'édition est CHIRURGICALE : seules les lignes `monitored_by` du service visé changent, tout le reste
// du fichier est rendu octet pour octet. Et rien n'est écrit qu'après VÉRIFICATION : le texte modifié est
// relu par Yams, et doit être identique à l'original partout sauf sur la liste `monitored_by` du service
// visé, qui doit valoir exactement ce qui est demandé. Une forme qu'on ne sait pas éditer proprement
// (alias YAML, liste multiligne en flux, clé sur la ligne du tiret) est REFUSÉE avec sa raison, jamais
// devinée.

import Foundation
import Yams

public enum VisibiliteServices {

    public enum Categorie: String, Sendable, Equatable {
        case manuel, npm, docker, autre
    }

    /// Un service du fichier, tel que l'écran de visibilité le montre.
    public struct Ligne: Equatable, Identifiable, Sendable {
        public let id: String
        public let nom: String
        public let type: String
        public let categorie: Categorie
        /// Le Mac le surveille (`monitored_by` contient « mac »).
        public let visibleMac: Bool
        public let container: String?
        public let url: String?

        public init(id: String, nom: String, type: String, categorie: Categorie, visibleMac: Bool,
                    container: String?, url: String?) {
            self.id = id; self.nom = nom; self.type = type; self.categorie = categorie
            self.visibleMac = visibleMac; self.container = container; self.url = url
        }
    }

    public enum Erreur: Error, Equatable, LocalizedError, Sendable {
        case yamlIllisible(String)
        case serviceIntrouvable(String)
        case serviceEnDouble(String)
        case formeInattendue(String)
        case verificationEchouee(String)
        case transport(String)

        public var errorDescription: String? {
            switch self {
            case .yamlIllisible(let r): "Le fichier services.yaml est illisible : \(r)"
            case .serviceIntrouvable(let id): "Le service « \(id) » n'est plus dans services.yaml."
            case .serviceEnDouble(let id): "Le service « \(id) » figure deux fois dans services.yaml : rien n'est modifié."
            case .formeInattendue(let r): "Ce service ne s'édite pas sans risque ici (\(r)). Modifie-le à la main dans services.yaml."
            case .verificationEchouee(let r): "Le fichier modifié n'a pas passé la vérification (\(r)) : rien n'a été écrit."
            case .transport(let r): r
            }
        }
    }

    // MARK: Lecture

    public static let marqueur = "mac"

    public static func lister(yaml: String) throws -> [Ligne] {
        try services(de: yaml).map { s in
            let id = (s["id"] as? String) ?? "?"
            return Ligne(
                id: id,
                nom: (s["name"] as? String) ?? id,
                type: (s["type"] as? String) ?? "?",
                categorie: categorie(id: id, manuel: (s["manual"] as? Bool) ?? false),
                visibleMac: liste(s["monitored_by"]).contains(marqueur),
                container: s["container"] as? String,
                url: s["url"] as? String)
        }
    }

    /// La famille que l'écran affiche, d'après le préfixe de l'identifiant (comme le faisait le helper).
    static func categorie(id: String, manuel: Bool) -> Categorie {
        if id.hasPrefix("ar-") { return .manuel }
        if id.hasPrefix("npm-") { return .npm }
        if id.hasPrefix("docker-") { return .docker }
        return manuel ? .manuel : .autre
    }

    private static func services(de yaml: String) throws -> [[String: Any]] {
        let racine = try charger(yaml)
        return (racine["services"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func charger(_ yaml: String) throws -> [String: Any] {
        do {
            guard let racine = try Yams.load(yaml: yaml) as? [String: Any] else {
                throw Erreur.yamlIllisible("la racine n'est pas un dictionnaire")
            }
            return racine
        } catch let e as Erreur {
            throw e
        } catch {
            throw Erreur.yamlIllisible("\(error)")
        }
    }

    private static func liste(_ v: Any?) -> [String] { (v as? [Any])?.compactMap { $0 as? String } ?? [] }

    // MARK: Édition

    /// Le texte du fichier où le service `id` est (ou n'est plus) surveillé par le Mac. Identique à l'entrée
    /// si c'est déjà le cas. Lève plutôt que de produire un fichier douteux.
    public static func regler(yaml: String, id: String, visible: Bool) throws -> String {
        guard !yaml.contains("\r") else { throw Erreur.formeInattendue("fins de ligne Windows") }
        let avant = try charger(yaml)
        let cibles = ((avant["services"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.filter { ($0["id"] as? String) == id }
        guard let cible = cibles.first else { throw Erreur.serviceIntrouvable(id) }
        guard cibles.count == 1 else { throw Erreur.serviceEnDouble(id) }

        if let brut = cible["monitored_by"], !(brut is [Any]), !(brut is NSNull) {
            throw Erreur.formeInattendue("« monitored_by » n'est pas une liste")
        }
        let ancienne = liste(cible["monitored_by"])
        var voulue = ancienne
        if visible { if !voulue.contains(marqueur) { voulue.append(marqueur) } }
        else { voulue.removeAll { $0 == marqueur } }
        if voulue == ancienne, cible["monitored_by"] != nil || !visible { return yaml }

        var lignes = yaml.components(separatedBy: "\n")
        guard let region = try regionDuService(lignes, id: id) else { throw Erreur.serviceIntrouvable(id) }
        try remplacer(&lignes, region: region, par: voulue)
        let apres = lignes.joined(separator: "\n")
        try verifier(avant: avant, apres: apres, id: id, voulue: voulue)
        return apres
    }

    // MARK: Les lignes d'un service

    /// Où est le service dans les lignes : [debut, fin[, et la colonne de ses clés.
    private struct Region {
        var debut: Int
        var fin: Int
        var colonneCles: Int
    }

    private static func indentation(_ l: String) -> Int { l.prefix { $0 == " " }.count }

    private static func estVideOuCommentaire(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || t.hasPrefix("#")
    }

    /// Coupe un commentaire de fin de ligne (« # » précédé d'un espace, hors guillemets).
    private static func sansCommentaire(_ s: String) -> String {
        var guillemet: Character?
        var precedent: Character = " "
        for (i, c) in s.enumerated() {
            if let g = guillemet { if c == g { guillemet = nil } }
            else if c == "\"" || c == "'" { guillemet = c }
            else if c == "#", precedent == " " { return String(s.prefix(i)).trimmingCharacters(in: .whitespaces) }
            precedent = c
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func sansGuillemets(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2, let a = t.first, let b = t.last, a == b, a == "\"" || a == "'" { t = String(t.dropFirst().dropLast()) }
        return t
    }

    private static func regionDuService(_ lignes: [String], id: String) throws -> Region? {
        guard let racine = lignes.firstIndex(where: { sansCommentaire($0) == "services:" }) else {
            throw Erreur.formeInattendue("pas de bloc « services: » au premier niveau")
        }
        guard let premier = lignes.indices.first(where: { $0 > racine && !estVideOuCommentaire(lignes[$0]) }),
              lignes[premier].drop(while: { $0 == " " }).hasPrefix("-") else { return nil }
        let indentListe = indentation(lignes[premier])

        // Les débuts de service, jusqu'à la fin du bloc.
        var debuts: [Int] = []
        var finBloc = lignes.count
        for i in premier..<lignes.count {
            let l = lignes[i]
            if estVideOuCommentaire(l) { continue }
            let ind = indentation(l)
            let tiret = l.dropFirst(ind).hasPrefix("- ") || l.dropFirst(ind) == "-"
            if ind == indentListe, tiret { debuts.append(i) }
            else if ind < indentListe || (ind == indentListe && !tiret) { finBloc = i; break }
        }
        for (n, debut) in debuts.enumerated() {
            let fin = n + 1 < debuts.count ? debuts[n + 1] : finBloc
            let apresTiret = lignes[debut].dropFirst(indentListe + 1)
            let colonne = indentListe + 1 + apresTiret.prefix { $0 == " " }.count
            if try identifiant(lignes, debut: debut, fin: fin, colonne: colonne) == id {
                return Region(debut: debut, fin: fin, colonneCles: colonne)
            }
        }
        return nil
    }

    private static func identifiant(_ lignes: [String], debut: Int, fin: Int, colonne: Int) throws -> String? {
        for i in debut..<fin {
            var l = lignes[i]
            if i == debut { l = String(l.dropFirst(colonne)) ; if !l.hasPrefix("id:") { continue } }
            else {
                guard indentation(l) == colonne, l.dropFirst(colonne).hasPrefix("id:") else { continue }
                l = String(l.dropFirst(colonne))
            }
            return sansGuillemets(sansCommentaire(String(l.dropFirst(3))))
        }
        return nil
    }

    private static func remplacer(_ lignes: inout [String], region: Region, par voulue: [String]) throws {
        let cle = region.colonneCles
        let marge = String(repeating: " ", count: cle)

        // La ligne `monitored_by:` du service (jamais sur la ligne du tiret).
        if lignes[region.debut].dropFirst(cle).hasPrefix("monitored_by:") {
            throw Erreur.formeInattendue("« monitored_by » est sur la ligne du tiret")
        }
        guard let ligneCle = ((region.debut + 1)..<region.fin).first(where: {
            indentation(lignes[$0]) == cle && lignes[$0].dropFirst(cle).hasPrefix("monitored_by:")
        }) else {
            // Pas de clé : on l'ajoute après la dernière ligne de contenu du service.
            let dernier = ((region.debut)..<region.fin).last { !estVideOuCommentaire(lignes[$0]) } ?? region.debut
            var neuves = [marge + "monitored_by:"]
            neuves += voulue.map { marge + "  - " + $0 }
            if voulue.isEmpty { neuves = [marge + "monitored_by: []"] }
            lignes.insert(contentsOf: neuves, at: dernier + 1)
            return
        }

        let reste = String(lignes[ligneCle].dropFirst(cle + "monitored_by:".count))
        let valeur = sansCommentaire(reste)
        let commentaire = reste.count > valeur.count ? String(reste.dropFirst(reste.range(of: valeur)?.upperBound.utf16Offset(in: reste) ?? reste.count)) : ""

        if valeur.hasPrefix("[") {
            guard valeur.hasSuffix("]") else { throw Erreur.formeInattendue("liste en flux sur plusieurs lignes") }
            lignes[ligneCle] = marge + "monitored_by: [" + voulue.joined(separator: ", ") + "]" + commentaire
            return
        }
        guard valeur.isEmpty else { throw Erreur.formeInattendue("« monitored_by » n'est pas une liste") }

        // Liste en bloc : les lignes `- x` qui suivent, à une indentation d'au moins celle de la clé.
        var finListe = ligneCle + 1
        var indentItems: Int?
        while finListe < region.fin {
            let l = lignes[finListe]
            let ind = indentation(l)
            let t = l.dropFirst(ind)
            guard !estVideOuCommentaire(l), ind >= cle, t.hasPrefix("- ") || t == "-" else { break }
            if indentItems == nil { indentItems = ind }
            guard ind == indentItems else { throw Erreur.formeInattendue("éléments de « monitored_by » mal alignés") }
            let valeurItem = sansCommentaire(String(t.dropFirst(1)))
            guard !valeurItem.hasPrefix("&"), !valeurItem.hasPrefix("*"), !valeurItem.hasPrefix("|"), !valeurItem.hasPrefix(">") else {
                throw Erreur.formeInattendue("alias ou texte multiligne dans « monitored_by »")
            }
            finListe += 1
        }
        let margeItems = String(repeating: " ", count: indentItems ?? (cle + 2))
        if voulue.isEmpty {
            lignes.replaceSubrange(ligneCle..<finListe, with: [marge + "monitored_by: []" + commentaire])
        } else {
            lignes.replaceSubrange(ligneCle..<finListe,
                                   with: [marge + "monitored_by:" + commentaire] + voulue.map { margeItems + "- " + $0 })
        }
    }

    // MARK: Vérification

    /// Le texte modifié, relu, ne diffère de l'original que par la liste du service visé.
    private static func verifier(avant: [String: Any], apres texte: String, id: String, voulue: [String]) throws {
        let apres: [String: Any]
        do { apres = try charger(texte) } catch { throw Erreur.verificationEchouee("le texte modifié ne se relit plus") }

        let sansServices = { (d: [String: Any]) -> NSDictionary in
            var c = d; c.removeValue(forKey: "services"); return NSDictionary(dictionary: c)
        }
        guard sansServices(avant).isEqual(to: sansServices(apres) as! [AnyHashable: Any]) else {
            throw Erreur.verificationEchouee("des réglages hors des services ont changé")
        }
        let a = ((avant["services"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        let b = ((apres["services"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }
        guard a.count == b.count else { throw Erreur.verificationEchouee("le nombre de services a changé") }
        for (x, y) in zip(a, b) {
            if (x["id"] as? String) == id {
                var sx = x, sy = y
                sx.removeValue(forKey: "monitored_by"); sy.removeValue(forKey: "monitored_by")
                guard NSDictionary(dictionary: sx).isEqual(to: sy) else {
                    throw Erreur.verificationEchouee("un autre champ de « \(id) » a changé")
                }
                guard liste(y["monitored_by"]) == voulue else {
                    throw Erreur.verificationEchouee("« monitored_by » de « \(id) » vaut \(liste(y["monitored_by"])), pas \(voulue)")
                }
            } else {
                guard NSDictionary(dictionary: x).isEqual(to: y) else {
                    throw Erreur.verificationEchouee("un autre service (« \((x["id"] as? String) ?? "?") ») a changé")
                }
            }
        }
    }
}
