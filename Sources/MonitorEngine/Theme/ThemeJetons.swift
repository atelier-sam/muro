// ThemeJetons.swift
//
// Le THÈME en jetons (V1 §1.4) : un fichier JSON au format DTCG restreint qui donne au mur ses couleurs et ses deux
// familles de police. Un thème est une DONNÉE : jamais du code, jamais une police chargée, jamais une adresse.
//
// C'est le MÊME contrat que `plugin-sdk/crates/dashboard-plugin/src/theme.rs` : les deux lisent
// `plugin-sdk/vecteurs/themes.json` et doivent y rendre le même verdict, le même code, la même phrase. Les règles :
//   - douze jetons de couleur dans chacun des deux modes (clair, sombre), tous requis, aucun autre ;
//   - une couleur est l'objet DTCG 2025.10 en sRGB (`colorSpace`, `components`, `alpha`, `hex` facultatif qui doit
//     dire la même chose) ; les composantes sont arrondies à 8 bits, c'est ce que le Dashboard peint, donc ce que
//     le contraste juge ; les dix premiers jetons sont OPAQUES, seuls `trait` et `ombre` peuvent être translucides ;
//   - deux familles, `titres` et `corps`, choisies parmi les polices EMBARQUÉES dans le Dashboard (`polices`) ;
//   - le contraste WCAG 2 est vérifié dans chaque mode (`regles`), et un refus est une phrase qui nomme le jeton, le
//     mode et la mesure. L'ordre des refus est fixe (le premier rencontré est celui qu'on rend) : JSON, structure,
//     nom, version, clair, sombre, polices, contrastes ;
//   - deux versions, jamais confondues (V1.9) : `$extensions` → `theme` est la version du FORMAT (un entier, ce que ce
//     Dashboard lit) ; `$extensions` → `version`, FACULTATIVE, est celle de CE thème (SemVer 2.0 strict). Absente, le thème
//     est « non versionné » ; écrite et fausse, le refus nomme la version lue et la correction.

import Foundation

/// Un des deux modes d'un thème.
public enum ModeTheme: String, CaseIterable, Sendable {
    case clair, sombre
}

/// Un jeton de couleur. L'ordre des cas est l'ordre où le fichier est jugé.
public enum JetonTheme: String, CaseIterable, Sendable {
    case fond, surface
    case surfaceProfonde = "surface-profonde"
    case texte
    case texteSecondaire = "texte-secondaire"
    case texteTertiaire = "texte-tertiaire"
    case accent, succes, alerte, danger, trait, ombre

    /// Un jeton opaque ne peut pas être translucide : le contraste d'un fond ou d'un texte qui laisse voir ce qu'il y a
    /// dessous ne se mesure pas.
    public var opaque: Bool { self != .trait && self != .ombre }
}

/// Une couleur sRGB sur 8 bits par canal : ce que le Dashboard peint.
public struct CouleurTheme: Equatable, Hashable, Sendable {
    public let r, g, b, a: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// `"F6F1EA"` ou `"26201A1F"` (sans dièse) : la forme que les tables du code écrivent.
    init(_ hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0
        if hex.count == 8 {
            self.init(r: UInt8(v >> 24 & 0xFF), g: UInt8(v >> 16 & 0xFF), b: UInt8(v >> 8 & 0xFF), a: UInt8(v & 0xFF))
        } else {
            self.init(r: UInt8(v >> 16 & 0xFF), g: UInt8(v >> 8 & 0xFF), b: UInt8(v & 0xFF))
        }
    }

    /// `#RRGGBB`, ou `#RRGGBBAA` si la couleur est translucide.
    public var hex: String {
        let base = String(format: "#%02X%02X%02X", r, g, b)
        return a == 255 ? base : base + String(format: "%02X", a)
    }

    /// La luminance relative WCAG 2 (sRGB), de 0 (noir) à 1 (blanc).
    public var luminance: Double {
        func lineaire(_ c: UInt8) -> Double {
            let v = Double(c) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lineaire(r) + 0.7152 * lineaire(g) + 0.0722 * lineaire(b)
    }

    /// Le contraste WCAG 2 entre deux couleurs opaques : de 1 (aucun) à 21 (noir sur blanc).
    public static func contraste(_ x: CouleurTheme, _ y: CouleurTheme) -> Double {
        let (lx, ly) = (x.luminance, y.luminance)
        let (haut, bas) = lx >= ly ? (lx, ly) : (ly, lx)
        return (haut + 0.05) / (bas + 0.05)
    }
}

/// Pourquoi un thème est refusé. `code` est le code stable que les vecteurs d'or comparent des deux côtés.
public enum ErreurThemeJetons: Error, Equatable, Sendable {
    case jsonIllisible(String)
    case tailleExcessive(Int)
    case invalide(String)
    case jetonManquant(ModeTheme, JetonTheme)
    case couleurInvalide(chemin: String, raison: String)
    case policeRefusee(role: String, nom: String)
    case contraste(mode: ModeTheme, jeton: JetonTheme, sur: JetonTheme, ratio: Double, requis: Double)

    public var code: String {
        switch self {
        case .jsonIllisible: "json_illisible"
        case .tailleExcessive: "taille_excessive"
        case .invalide: "theme_invalide"
        case .jetonManquant: "theme_jeton_manquant"
        case .couleurInvalide: "theme_couleur_invalide"
        case .policeRefusee: "theme_police_refusee"
        case .contraste: "theme_contraste_insuffisant"
        }
    }

    /// Tous les codes, pour prouver que chacun a un vecteur d'or.
    public static let codes = [
        "json_illisible", "taille_excessive", "theme_invalide", "theme_jeton_manquant",
        "theme_couleur_invalide", "theme_police_refusee", "theme_contraste_insuffisant",
    ]

    /// La phrase dite à la personne, en français (les mêmes mots que le SDK Rust).
    public var phrase: String {
        switch self {
        case .jsonIllisible(let d): "Le thème n'est pas du JSON lisible (\(d))."
        case .tailleExcessive(let n): "Le thème dépasse 16 Ko (\(n) octets)."
        case .invalide(let d): "Le thème est mal écrit : \(d)."
        case .jetonManquant(let mode, let jeton): "Il manque « \(jeton.rawValue) » dans « \(mode.rawValue) »."
        case .couleurInvalide(let chemin, let raison): "La couleur « \(chemin) » n'est pas valable : \(raison)."
        case .policeRefusee(let role, let nom):
            "La police « \(nom) » (« \(role) ») n'est pas embarquée dans l'app : \(ThemeJetons.polices.joined(separator: ", "))."
        case .contraste(let mode, let jeton, let sur, let ratio, let requis):
            "Le contraste de « \(jeton.rawValue) » sur « \(sur.rawValue) » est de \(ThemeJetons.ratioEnTexte(ratio)):1 en \(mode.rawValue) ; il en faut au moins \(ThemeJetons.ratioEnTexte(requis)):1."
        }
    }
}

/// Un thème lu et vérifié.
public struct ThemeJetons: Equatable, Sendable {
    /// Son nom, montré à la personne.
    public let nom: String
    private let clair: [JetonTheme: CouleurTheme]
    private let sombre: [JetonTheme: CouleurTheme]
    /// La famille des titres (une de `polices`).
    public let titres: String
    /// La famille du corps de texte (une de `polices`).
    public let corps: String
    /// La version de CE thème (SemVer 2.0 strict, `$extensions` → `version`) si son auteur l'a écrite ; nil = « non
    /// versionné » (V1.9, PLAN §1.9 D-V6 : les fichiers de la personne existent déjà). Jamais `versionTheme`, qui est la
    /// version du FORMAT que ce Dashboard lit.
    public let version: String?
    /// La chorégraphie de la musique que CE thème déclare (`$extensions` → `choregraphie`, tâche #73), FACULTATIVE et lue
    /// sans jamais refuser le thème : un effet inconnu ou non permis est ignoré avec sa raison (`ChoregraphieMusique.swift`).
    public let choregraphie: ChoregraphieDeclaree

    /// Taille d'un fichier de thème.
    public static let tailleMax = 16 * 1024
    /// Version du format que ce Dashboard comprend (`$extensions` → `theme`).
    public static let versionTheme = 1
    /// La clé de `$extensions` qui porte la version du format.
    public static let extensionCle = "fr.atelier-sam.dashboard"
    /// Les familles de police EMBARQUÉES dans le Dashboard : les seules qu'un thème peut nommer.
    public static let polices = ["Inter", "Poppins", "Playfair Display"]
    /// Longueur du nom d'un thème (`$description`), en scalaires Unicode.
    public static let borneNom = 40
    /// Les contrastes exigés dans chaque mode : (texte, fond, plancher). Les trois premiers sont des textes lus (4,5:1,
    /// le plancher AA du texte courant) ; l'accent est une couleur de composant graphique (3:1).
    public static let regles: [(jeton: JetonTheme, sur: JetonTheme, requis: Double)] = [
        (.texte, .fond, 4.5), (.texte, .surface, 4.5), (.texteSecondaire, .surface, 4.5), (.accent, .fond, 3.0),
    ]

    init(nom: String, clair: [JetonTheme: CouleurTheme], sombre: [JetonTheme: CouleurTheme], titres: String, corps: String,
         version: String? = nil, choregraphie: ChoregraphieDeclaree = .vide) {
        self.nom = nom; self.clair = clair; self.sombre = sombre; self.titres = titres; self.corps = corps
        self.version = version
        self.choregraphie = choregraphie
    }

    /// La couleur d'un jeton dans un mode (un thème lu les a toutes : le noir n'est qu'un filet pour le compilateur).
    public func couleur(_ jeton: JetonTheme, _ mode: ModeTheme) -> CouleurTheme {
        (mode == .clair ? clair : sombre)[jeton] ?? CouleurTheme(r: 0, g: 0, b: 0)
    }

    /// `4,5` : une décimale, virgule française. Le contraste est TRONQUÉ, jamais arrondi : « 4,4 » ne devient pas « 4,5 »
    /// sous un plancher de 4,5.
    public static func ratioEnTexte(_ ratio: Double) -> String {
        String(format: "%.1f", (ratio * 10).rounded(.down) / 10).replacingOccurrences(of: ".", with: ",")
    }

    /// Les contrastes de `regles`, clair puis sombre : le premier qui manque est rendu.
    public func verifierContrastes() throws(ErreurThemeJetons) {
        for mode in ModeTheme.allCases {
            for (jeton, sur, requis) in Self.regles {
                let ratio = CouleurTheme.contraste(couleur(jeton, mode), couleur(sur, mode))
                if ratio < requis { throw .contraste(mode: mode, jeton: jeton, sur: sur, ratio: ratio, requis: requis) }
            }
        }
    }

    // MARK: Le thème par défaut

    /// L'Atelier : ce que le mur peignait avant les thèmes, au bit près. `plugin-sdk/exemples/themes/atelier.theme.json`
    /// dit la même chose (un test les compare), et le SDK Rust le vérifie de son côté.
    public static let atelier = ThemeJetons(
        nom: "Atelier",
        clair: [
            .fond: .init("F6F1EA"), .surface: .init("FFFDFA"), .surfaceProfonde: .init("ECE3D7"),
            .texte: .init("26201A"), .texteSecondaire: .init("6B6460"), .texteTertiaire: .init("A39A8E"),
            .accent: .init("D84D2B"), .succes: .init("5C7A4F"), .alerte: .init("C08A2E"), .danger: .init("B3392A"),
            .trait: .init("26201A1F"), .ombre: .init("000000"),
        ],
        sombre: [
            .fond: .init("14110D"), .surface: .init("1E1914"), .surfaceProfonde: .init("2A231B"),
            .texte: .init("F3EDE4"), .texteSecondaire: .init("B3A895"), .texteTertiaire: .init("7D7163"),
            .accent: .init("E86A47"), .succes: .init("8BA06A"), .alerte: .init("D6A93F"), .danger: .init("E5604F"),
            .trait: .init("F3EDE41F"), .ombre: .init("000000"),
        ],
        titres: "Inter", corps: "Inter",
        // La version de l'Atelier est celle du REGISTRE (`theme-atelier`) : un seul endroit la dit. L'exemple du SDK doit
        // porter la même, et `atelierEmbarqueEgalExemple` rougit sinon.
        version: RegistreVersionsNatives.unite(id: "theme-atelier")?.version.texte)

    // MARK: La lecture

    /// Lit et vérifie un thème : grammaire JSON stricte, structure, couleurs, polices, puis contrastes — dans cet
    /// ordre, et le PREMIER refus est celui qu'on rend (le même ordre côté SDK).
    public static func lire(_ data: Data) throws(ErreurThemeJetons) -> ThemeJetons {
        let arbre: Any
        do { arbre = try JSONLu.parser(data, tailleMax: tailleMax) }
        catch {
            switch error.code {
            case .tailleExcessive: throw .tailleExcessive(data.count)
            default: throw .jsonIllisible(error.detail ?? "")
            }
        }
        let racine = try objet(arbre, "le thème")
        try clesPermises(racine, ["$description", "$extensions", "clair", "sombre", "typo"], "le thème")
        let nom = try lireNom(racine)
        let (version, choregraphie) = try verifierExtension(racine)
        let clair = try lireMode(racine, .clair)
        let sombre = try lireMode(racine, .sombre)
        guard let typoBrut = racine["typo"] else { throw .invalide("le groupe « typo » manque") }
        let typo = try objet(typoBrut, "« typo »")
        try clesPermises(typo, ["titres", "corps"], "« typo »")
        let titres = try lirePolice(typo, "titres")
        let corps = try lirePolice(typo, "corps")
        let theme = ThemeJetons(nom: nom, clair: clair, sombre: sombre, titres: titres, corps: corps, version: version,
                                choregraphie: choregraphie)
        try theme.verifierContrastes()
        return theme
    }

    private static func objet(_ v: Any, _ de: String) throws(ErreurThemeJetons) -> [String: Any] {
        guard let o = v as? [String: Any] else { throw .invalide("\(de) doit être un objet") }
        return o
    }

    /// Refuse la PREMIÈRE clé (dans l'ordre des octets UTF-8) qui n'est pas permise.
    private static func clesPermises(_ m: [String: Any], _ permises: [String], _ de: String) throws(ErreurThemeJetons) {
        let cles = m.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        if let inconnue = cles.first(where: { !permises.contains($0) }) {
            throw .invalide("clé inconnue « \(inconnue) » dans \(de)")
        }
    }

    private static func lireNom(_ racine: [String: Any]) throws(ErreurThemeJetons) -> String {
        guard let nom = racine["$description"] as? String else {
            throw .invalide("« $description » (le nom du thème) manque ou n'est pas un texte")
        }
        let scalaires = nom.unicodeScalars
        let n = scalaires.count
        // « Contrôle » au sens de la catégorie Cc (`char::is_control` côté Rust), « espace » au sens de White_Space
        // (`str::trim`) : le nom ne commence ni ne finit par un blanc.
        let blancAuBord = (scalaires.first?.properties.isWhitespace ?? false) || (scalaires.last?.properties.isWhitespace ?? false)
        if n == 0 || n > borneNom || scalaires.contains(where: { $0.properties.generalCategory == .control }) || blancAuBord {
            throw .invalide("« $description » doit faire de 1 à \(borneNom) caractères, sans retour à la ligne ni espace aux bords")
        }
        return nom
    }

    /// L'extension du Dashboard : la version du FORMAT (`theme`, obligatoire), facultatives la version de CE thème
    /// (`version`, SemVer 2.0 strict) et sa chorégraphie de la musique (`choregraphie`, lue sans jamais refuser). Rend ces
    /// deux dernières.
    private static func verifierExtension(_ racine: [String: Any]) throws(ErreurThemeJetons)
        -> (String?, ChoregraphieDeclaree) {
        guard let brut = racine["$extensions"] else { throw .invalide("« $extensions » manque (elle porte la version du format)") }
        let ext = try objet(brut, "« $extensions »")
        try clesPermises(ext, [extensionCle], "« $extensions »")
        guard let porteBrut = ext[extensionCle] else { throw .invalide("« $extensions » doit contenir « \(extensionCle) »") }
        let porte = try objet(porteBrut, "« \(extensionCle) »")
        try clesPermises(porte, ["choregraphie", "theme", "version"], "« \(extensionCle) »")
        guard let v = JSONLu.entier(porte["theme"]) else { throw .invalide("« theme » doit être l'entier \(versionTheme)") }
        if v == versionTheme {
            let version: String?
            do { version = try VersionSemVer.lireFacultative(porte["version"]) }
            catch { throw .invalide(error.detail) }
            return (version, ChoregraphieDeclaree.lire(porte["choregraphie"], source: .theme))
        }
        if v > versionTheme {
            throw .invalide("ce thème est d'une version plus récente (v\(v)) que celle de cette app (v\(versionTheme))")
        }
        throw .invalide("« theme » doit être l'entier \(versionTheme)")
    }

    /// `x` entre 0 et 1, arrondi à 8 bits (la moitié s'éloigne de zéro, comme `f64::round` côté Rust).
    private static func huitBits(_ x: Any?) -> UInt8? {
        guard let f = JSONLu.nombre(x), f.isFinite, (0.0...1.0).contains(f) else { return nil }
        return UInt8((f * 255).rounded())
    }

    private static func lireCouleur(_ v: Any, _ mode: ModeTheme, _ jeton: JetonTheme) throws(ErreurThemeJetons) -> CouleurTheme {
        let chemin = "\(mode.rawValue).\(jeton.rawValue)"
        func refus(_ raison: String) -> ErreurThemeJetons { .couleurInvalide(chemin: chemin, raison: raison) }
        guard let jt = v as? [String: Any] else { throw refus("un jeton est un objet « $type » + « $value »") }
        if jt.keys.contains(where: { !["$type", "$value", "$description"].contains($0) }) {
            throw refus("seuls « $type », « $value » et « $description » sont permis")
        }
        guard (jt["$type"] as? String) == "color" else { throw refus("« $type » doit valoir « color »") }
        guard let valeur = jt["$value"] as? [String: Any] else { throw refus("« $value » doit être un objet (colorSpace, components)") }
        if valeur.keys.contains(where: { !["colorSpace", "components", "alpha", "hex"].contains($0) }) {
            throw refus("seuls « colorSpace », « components », « alpha » et « hex » sont permis")
        }
        guard (valeur["colorSpace"] as? String) == "srgb" else { throw refus("« colorSpace » doit valoir « srgb »") }
        guard let composantes = valeur["components"] as? [Any], composantes.count == 3 else {
            throw refus("« components » doit être trois nombres")
        }
        var rvb: [UInt8] = []
        for x in composantes {
            guard let c = huitBits(x) else { throw refus("chaque composante est un nombre entre 0 et 1") }
            rvb.append(c)
        }
        var a: UInt8 = 255
        if let brutAlpha = valeur["alpha"] {
            guard let c = huitBits(brutAlpha) else { throw refus("« alpha » est un nombre entre 0 et 1") }
            a = c
        }
        let couleur = CouleurTheme(r: rvb[0], g: rvb[1], b: rvb[2], a: a)
        if let h = valeur["hex"] {
            let attendu = String(format: "#%02X%02X%02X", couleur.r, couleur.g, couleur.b)
            if (h as? String).map(majusculesASCII) != attendu { throw refus("« hex » dit autre chose que « components »") }
        }
        if jeton.opaque && a != 255 { throw refus("cette couleur doit être opaque") }
        return couleur
    }

    /// `to_ascii_uppercase` : seules les lettres a-z montent, comme côté Rust (`uppercased()` de Swift est Unicode).
    private static func majusculesASCII(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { (0x61...0x7A).contains($0.value) ? Unicode.Scalar($0.value - 0x20)! : $0 }))
    }

    private static func lireMode(_ racine: [String: Any], _ mode: ModeTheme) throws(ErreurThemeJetons) -> [JetonTheme: CouleurTheme] {
        guard let brut = racine[mode.rawValue] else { throw .invalide("le groupe « \(mode.rawValue) » manque") }
        let groupe = try objet(brut, "« \(mode.rawValue) »")
        try clesPermises(groupe, JetonTheme.allCases.map(\.rawValue), "« \(mode.rawValue) »")
        var sortie: [JetonTheme: CouleurTheme] = [:]
        for jeton in JetonTheme.allCases {
            guard let v = groupe[jeton.rawValue] else { throw .jetonManquant(mode, jeton) }
            sortie[jeton] = try lireCouleur(v, mode, jeton)
        }
        return sortie
    }

    private static func lirePolice(_ typo: [String: Any], _ role: String) throws(ErreurThemeJetons) -> String {
        guard let v = typo[role] as? [String: Any] else { throw .invalide("« typo.\(role) » manque ou n'est pas un objet") }
        if v.keys.contains(where: { !["$type", "$value", "$description"].contains($0) }) {
            throw .invalide("seuls « $type », « $value » et « $description » sont permis dans « typo.\(role) »")
        }
        guard (v["$type"] as? String) == "fontFamily" else { throw .invalide("« typo.\(role).$type » doit valoir « fontFamily »") }
        guard let nom = v["$value"] as? String else { throw .invalide("« typo.\(role).$value » doit être UN nom de famille (un texte)") }
        guard polices.contains(nom) else { throw .policeRefusee(role: role, nom: nom) }
        return nom
    }
}
