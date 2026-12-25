// PublicationCatalogue.swift
//
// Ce qu'une fiche dit de plus que le manifeste (index 2) : sa présentation en deux langues, sa réponse d'exemple, le résultat
// des contrôles ; et les RETRAITS, les versions que l'app arrête. Mêmes règles que le SDK (`dashboard_plugin::publication`),
// prouvées par les mêmes vecteurs (`plugin-sdk/vecteurs/catalogue.json`).
//
// Un texte n'est jamais réparé : signé, il est montré tel quel. Trop long, ou écrit avec de quoi mettre en forme (HTML,
// Markdown), il est refusé.

import Foundation

/// Un texte dans les deux langues de l'app, toutes deux obligatoires.
public struct TextesPublies: Equatable, Sendable, Codable {
    public let fr: String
    public let en: String

    public init(fr: String, en: String) { self.fr = fr; self.en = en }

    /// Celui de la langue en service.
    public var enService: String { Traduction.langue == .anglais ? en : fr }

    static func lire(_ v: Any?, max: Int) -> TextesPublies? {
        guard let o = PublicationCatalogue.deuxLangues(v), let fr = JSONLu.chaine(o["fr"]), let en = JSONLu.chaine(o["en"]),
              PublicationCatalogue.texteSimple(fr, max: max), PublicationCatalogue.texteSimple(en, max: max) else { return nil }
        return TextesPublies(fr: fr, en: en)
    }
}

/// Les mots par lesquels on cherche un plugin, dans les deux langues.
public struct MotsClesPublies: Equatable, Sendable {
    public let fr: [String]
    public let en: [String]

    public init(fr: [String], en: [String]) { self.fr = fr; self.en = en }

    static func lire(_ v: Any?) -> MotsClesPublies? {
        guard let o = PublicationCatalogue.deuxLangues(v) else { return nil }
        func liste(_ cle: String) -> [String]? {
            guard let brute = JSONLu.tableau(o[cle]), PublicationCatalogue.motsCles.contains(brute.count) else { return nil }
            let mots = brute.compactMap { JSONLu.chaine($0) }.filter { PublicationCatalogue.texteSimple($0, max: PublicationCatalogue.motCleMax) }
            // Les doublons se jugent en octets, comme le SDK : l'égalité de Swift confond « é » et « e » + accent.
            guard mots.count == brute.count, Set(mots.map { TexteExact($0) }).count == mots.count else { return nil }
            return mots
        }
        guard let fr = liste("fr"), let en = liste("en") else { return nil }
        return MotsClesPublies(fr: fr, en: en)
    }
}

/// Ce qu'une fiche apporte à Muro. Liste fermée ; cette app ne lit encore que les deux types `lus` et PASSE les autres fiches,
/// sans refuser l'index : la bibliothèque peut en ouvrir un nouveau sans perdre les apps d'avant.
public enum TypePublication: String, CaseIterable, Sendable {
    case carte, connecteur, theme
    case presentationMusique = "presentation_musique"
    case sourceMusique = "source_musique"

    /// Les deux sont des modules WebAssembly.
    static let lus: Set<TypePublication> = [.carte, .sourceMusique]

    /// Le type que ce manifeste a, parmi ceux qui sont lus.
    static func du(_ m: ManifestePlugin) -> TypePublication { m.points.remplit.contains("musique.source@1") ? .sourceMusique : .carte }
}

/// La liste fermée des rayons de la bibliothèque.
public enum CategoriePlugin: String, CaseIterable, Sendable {
    case maison, musique, infos, mac, travail, autre
}

/// Le résultat des contrôles d'une version, tel qu'il se montre sur sa fiche.
public struct ControlesPlugin: Equatable, Sendable {
    /// Le module reconstruit depuis le code, au commit de la fiche, a la même empreinte.
    public let reconstruit: Bool
    /// Le nombre de failles connues dans ses dépendances.
    public let failles: Int
    /// Une personne a relu cette version.
    public let relu: Bool

    public init(reconstruit: Bool, failles: Int, relu: Bool) {
        self.reconstruit = reconstruit; self.failles = failles; self.relu = relu
    }

    static func lire(_ v: Any?) -> ControlesPlugin? {
        guard let o = JSONLu.objet(v), Set(o.keys) == ["reconstruit", "failles", "relu"],
              let reconstruit = o["reconstruit"] as? Bool, let failles = JSONLu.entier(o["failles"]), failles >= 0,
              let relu = o["relu"] as? Bool else { return nil }
        return ControlesPlugin(reconstruit: reconstruit, failles: failles, relu: relu)
    }
}

/// Des versions que l'app arrête, avec la raison qu'elle dit à la personne.
public struct RetraitCatalogue: Equatable, Sendable {
    public enum Versions: Equatable, Sendable {
        /// Toutes, passées et à venir.
        case toutes
        /// Celles-ci, comparées mot pour mot.
        case liste([String])
    }

    public let id: String
    public let versions: Versions
    /// Les SHA-256 des modules arrêtés. Le nom et la version d'un dossier se changent à la main ; l'empreinte du fichier, non.
    public let modules: [String]
    /// Une version visée au moins n'a pas d'empreinte connue, et l'éditeur l'a retirée quand même. Sans ce champ, une liste vide est
    /// un oubli, et l'index est refusé.
    public let modulesInconnus: Bool
    public let raison: TextesPublies
    /// L'instant du retrait (secondes depuis 1970).
    public let le: Int

    public init(id: String, versions: Versions, modules: [String], modulesInconnus: Bool = false, raison: TextesPublies, le: Int) {
        self.id = id; self.versions = versions; self.modules = modules; self.modulesInconnus = modulesInconnus
        self.raison = raison; self.le = le
    }

    public func vise(_ id: String, version: String) -> Bool {
        guard self.id == id else { return false }
        switch versions {
        case .toutes: return true
        case .liste(let l): return l.contains(version)
        }
    }
}

enum PublicationCatalogue {
    static let nomMax = 30, descriptionMax = 80, nouveautesMax = 120, raisonMax = 280
    static let motCleMax = 24, motsCles = 3...6
    /// `modulesMax` : bien plus que de versions nommées, « toutes » porte chaque module connu du plugin.
    static let retraitsMax = 1000, versionsMax = 100, modulesMax = 1000

    /// Un compte GitHub : lettres, chiffres et traits d'union simples, jamais au bord, 39 caractères au plus.
    static func compteGitHub(_ s: String) -> Bool {
        s.utf8.count <= 39 && s.utf8.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false).allSatisfy { mot in
            !mot.isEmpty && mot.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }
        }
    }

    /// Les deux noms de la fiche sont exactement les deux du manifeste (`nom`, et `nom_traduit` s'il change d'une langue à l'autre),
    /// dans un ordre ou dans l'autre. Un `nom_traduit` que la fiche n'emploie pas ne serait vu par aucun contrôle.
    static func nomsDuManifeste(_ n: TextesPublies, _ m: ManifestePlugin) -> Bool {
        let montres = [n.fr, n.en].map { TexteExact($0) }, siens = [m.nom, m.nomTraduit ?? m.nom].map { TexteExact($0) }
        return montres == siens || montres == siens.reversed()
    }

    /// La ponctuation qu'un nom publié peut porter, espaces compris (les deux insécables du français aussi).
    private static let ponctuationDuNom = " \u{A0}\u{202F}!\"$%&'()+,-./:;=?@«»‘’“”–—…·°€".unicodeScalars

    /// Le premier caractère qu'un nom publié ne peut pas porter. Permis : lettres latines, accents compris, chiffres, ponctuation
    /// courante. Une liste de ce qui est permis : un « А » cyrillique ou un caractère invisible se lisent comme un autre nom. Même
    /// liste que le SDK (`caractere_refuse`).
    static func caractereRefuse(_ s: String) -> Unicode.Scalar? {
        s.unicodeScalars.first { u in
            switch u.value {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x17F, 0x1A0...0x1A1, 0x1AF...0x1B0,
                 0x218...0x21B, 0x1E00...0x1EFF: false
            default: !ponctuationDuNom.contains(u)
            }
        }
    }

    /// Une seule phrase : rien ne suit un point final.
    static func unePhrase(_ s: String) -> Bool { ![". ", "! ", "? ", "… "].contains { TexteExact.contient(s, $0) } }

    /// Ce qui manque à ces données pour remplir cette taille : un champ que la carte y montre, ou des lignes. Une carte à moitié
    /// vide dans la bibliothèque ne dit pas ce que le plugin sait faire.
    static func manque(_ d: DonneesPlugin, _ forme: FormePlugin) -> String? {
        if forme == .small { return nil }
        let haute = forme == .tall || forme == .large || forme == .full
        switch d {
        case .stat(let s):
            if s.libelle == nil { return "libelle" }
            return forme != .medium && s.detail == nil ? "detail" : nil
        case .gauge(let g):
            if g.libelle == nil { return "libelle" }
            return haute && g.texte == nil ? "texte" : nil
        case .status(let s): return s.message == nil ? "message" : nil
        case .text(let t): return haute && t.titre == nil ? "titre" : nil
        case .list(let l):
            let min = switch forme {
            case .small, .medium: 3
            case .wide: 4
            case .tall, .large: 6
            case .full: 8
            }
            return l.lignes.count < min ? "\(min) lignes" : nil
        }
    }

    /// Un texte nu : non vide, tel que l'assainissement le laisserait, dans sa borne, sans signe de mise en forme ni adresse.
    static func texteSimple(_ s: String, max: Int) -> Bool {
        !s.isEmpty && !s.unicodeScalars.contains { "<>`*_[]{}\\|~#".unicodeScalars.contains($0) }
            && !TexteExact.contient(s, "://") && TexteExact(TextePlugin.assainir(s, max: max)) == TexteExact(s)
    }

    static func deuxLangues(_ v: Any?) -> ObjetJSON? {
        guard let o = JSONLu.objet(v), o.keys.allSatisfy({ $0 == "fr" || $0 == "en" }) else { return nil }
        return o
    }

    /// Un instant, jamais après `genere` : l'index ne parle pas du futur.
    static func date(_ v: Any?, genere: Int) -> Int? {
        guard let n = JSONLu.entier(v), n > 0, n <= genere else { return nil }
        return n
    }

    /// La liste des retraits. Le champ est obligatoire, même vide : un index ne peut pas l'oublier en silence. Une version n'est
    /// visée qu'une fois, sinon la raison dite dépendrait de l'ordre.
    static func retraits(_ v: Any?, genere: Int) throws(ErreurCatalogue) -> [RetraitCatalogue] {
        guard let liste = JSONLu.tableau(v), liste.count <= retraitsMax else { throw ErreurCatalogue(.retraitsInvalides) }
        var lus: [RetraitCatalogue] = []
        for (i, brut) in liste.enumerated() {
            let r = try retrait(brut, rang: i, genere: genere)
            let enDouble: Bool
            switch r.versions {
            case .toutes: enDouble = lus.contains { $0.id == r.id }
            case .liste(let l):
                enDouble = Set(l).count != l.count || l.contains { v in lus.contains { $0.vise(r.id, version: v) } }
            }
            if enDouble { throw ErreurCatalogue(.retraitEnDouble, r.id) }
            lus.append(r)
        }
        return lus
    }

    private static func retrait(_ brut: Any, rang i: Int, genere: Int) throws(ErreurCatalogue) -> RetraitCatalogue {
        guard let o = JSONLu.objet(brut) else { throw ErreurCatalogue(.retraitInvalide, "retrait \(i)") }
        try IndexCatalogue.champsConnus(o, ["id", "versions", "modules", "modules_inconnus", "raison", "le"], ou: "retrait \(i)")
        guard let id = JSONLu.chaine(o["id"]), ManifestePlugin.idValide(id) else { throw ErreurCatalogue(.idInvalide, "retrait \(i)") }
        let versions: RetraitCatalogue.Versions
        if JSONLu.chaine(o["versions"]) == "toutes" {
            versions = .toutes
        } else if let l = JSONLu.tableau(o["versions"]), (1...versionsMax).contains(l.count) {
            let lues = l.compactMap { JSONLu.chaine($0) }.filter { VersionSemVer.lireOuNil($0) != nil }
            guard lues.count == l.count else { throw ErreurCatalogue(.retraitInvalide, "\(id) : versions") }
            versions = .liste(lues)
        } else {
            throw ErreurCatalogue(.retraitInvalide, "\(id) : versions")
        }
        // Une seule écriture : vrai, ou absent.
        let inconnus = o["modules_inconnus"] != nil
        guard !inconnus || o["modules_inconnus"] as? Bool == true else {
            throw ErreurCatalogue(.retraitInvalide, "\(id) : modules_inconnus")
        }
        guard let modules = empreintes(o["modules"]), !modules.isEmpty || inconnus else {
            throw ErreurCatalogue(.retraitInvalide, "\(id) : modules")
        }
        guard let raison = TextesPublies.lire(o["raison"], max: raisonMax) else { throw ErreurCatalogue(.retraitInvalide, "\(id) : raison") }
        guard let le = date(o["le"], genere: genere) else { throw ErreurCatalogue(.retraitInvalide, "\(id) : le") }
        return RetraitCatalogue(id: id, versions: versions, modules: modules, modulesInconnus: inconnus, raison: raison, le: le)
    }

    /// La liste des empreintes d'un retrait, chacune une seule fois.
    private static func empreintes(_ v: Any?) -> [String]? {
        guard let l = JSONLu.tableau(v), l.count <= modulesMax else { return nil }
        let lues = l.compactMap { JSONLu.chaine($0) }.filter { $0.utf8.count == 64 && IndexCatalogue.hexMinuscule($0) }
        return lues.count == l.count && Set(lues).count == l.count ? lues : nil
    }
}
