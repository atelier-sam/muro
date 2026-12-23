// GabaritMusique.swift
//
// UN GABARIT DE MUSIQUE (V1.7 étape 4, D12 « tout remplaçable »).
//
// Un gabarit est une COMPOSITION DÉCLARATIVE des blocs que le Dashboard sait dessiner (pochette, titre, artiste,
// paroles, onde, contrôles, progression, néon) : où ils se posent, quelle place ils prennent, dans quel ordre, avec
// quelques paramètres d'une liste FERMÉE. Jamais du dessin : un document ne peut ni peindre, ni charger une image ou
// une police, ni appeler quoi que ce soit. La boîte reste intacte, comme pour un thème (`ThemeJetons`).
//
// Deux surfaces portent un gabarit : la TUILE du Dashboard (la tuile musique en forme héros) et l'AMBIENT (la page
// plein cadre). Une surface que le document ne décrit pas garde le dessin du Dashboard.
//
// Le document :
//
//   { "schema": 1, "nom": "Affiche",
//     "tuile":   [ { "bloc": "pochette", "place": [0, 0, 5, 6], "rayon": 18 },
//                  { "bloc": "titre",    "place": [5, 0, 7, 2], "lignes": 2, "taille": "grand" }, … ],
//     "ambient": [ … ],
//     "choregraphie": { "lecture": "releve" } }      ← facultative, jamais un refus (`ChoregraphieMusique.swift`)
//
// `place` = [colonne, ligne, colonnes, lignes] sur une grille de 12 colonnes × 6 lignes qui couvre la surface. L'ORDRE du
// tableau est l'ordre de lecture et de peinture. Règles : chaque bloc une fois par surface ; aucun bloc posé sur un autre
// (le néon, un fond de lumière, est la seule exception) ; le titre est obligatoire (une surface qui ne dit pas ce qui joue
// n'est pas une surface de musique) ; l'onde, qui ANIME, n'existe que sur l'ambient (règle CPU de la musique : la tuile du
// Dashboard n'a aucune animation perpétuelle).
//
// Le SDK Rust applique les mêmes refus dans le MÊME ordre, prouvés par les mêmes vecteurs d'or
// (`plugin-sdk/vecteurs/gabarits-musique.json`). Le PREMIER refus est celui qu'on rend.

import Foundation

/// Les blocs que le Dashboard dessine. Le nom (`rawValue`) est celui du document ET l'identité du bloc pour le glissement
/// entre la tuile et l'ambient : ne jamais le renommer.
public enum BlocMusique: String, Sendable, CaseIterable, Equatable, Hashable {
    case pochette, titre, artiste, paroles, onde, controles, progression, neon

    /// Ce bloc peut-il se poser sur cette surface ? Seule l'onde est restreinte (elle anime).
    public func permisSur(_ surface: SurfaceMusique) -> Bool { self != .onde || surface == .ambient }

    /// Le néon est un fond de lumière : il se pose DERRIÈRE les autres, qui peuvent le recouvrir.
    public var estFond: Bool { self == .neon }

    /// Les paramètres que ce bloc accepte, dans le document.
    public var parametresPermis: [String] {
        switch self {
        case .pochette: ["rayon"]
        case .titre: ["lignes", "taille"]
        case .artiste: ["taille"]
        case .controles: ["volume"]
        case .progression: ["temps"]
        case .neon: ["intensite"]
        case .paroles, .onde: []
        }
    }
}

public enum SurfaceMusique: String, Sendable, CaseIterable, Equatable, Hashable {
    case tuile, ambient
}

public enum TailleTexte: String, Sendable, CaseIterable, Equatable { case petit, moyen, grand }
public enum IntensiteNeon: String, Sendable, CaseIterable, Equatable { case doux, normal, fort }

/// Les paramètres d'un bloc : une liste fermée, chacun facultatif (nil = le choix du Dashboard).
public struct ParametresBloc: Equatable, Sendable {
    /// Pochette : rayon des coins, 0 à 32 pt.
    public var rayon: Int?
    /// Titre : nombre de lignes, 1 à 3.
    public var lignes: Int?
    /// Titre, artiste : le corps du texte.
    public var taille: TailleTexte?
    /// Contrôles : le curseur de volume (seulement si la source règle le volume).
    public var volume: Bool?
    /// Progression : les temps écoulé et total sous la barre.
    public var temps: Bool?
    /// Néon : la force de la lumière.
    public var intensite: IntensiteNeon?

    public init(rayon: Int? = nil, lignes: Int? = nil, taille: TailleTexte? = nil, volume: Bool? = nil,
                temps: Bool? = nil, intensite: IntensiteNeon? = nil) {
        self.rayon = rayon; self.lignes = lignes; self.taille = taille
        self.volume = volume; self.temps = temps; self.intensite = intensite
    }

    public static let aucun = ParametresBloc()
}

/// Un bloc posé sur la grille de sa surface.
public struct PlacementBloc: Equatable, Sendable, Identifiable {
    public let bloc: BlocMusique
    public let colonne: Int
    public let ligne: Int
    public let colonnes: Int
    public let lignes: Int
    public let parametres: ParametresBloc
    public var id: BlocMusique { bloc }

    public init(_ bloc: BlocMusique, colonne: Int, ligne: Int, colonnes: Int, lignes: Int, parametres: ParametresBloc = .aucun) {
        self.bloc = bloc; self.colonne = colonne; self.ligne = ligne
        self.colonnes = colonnes; self.lignes = lignes; self.parametres = parametres
    }

    /// Deux blocs se recouvrent-ils (cases communes) ?
    func recouvre(_ autre: PlacementBloc) -> Bool {
        colonne < autre.colonne + autre.colonnes && autre.colonne < colonne + colonnes
            && ligne < autre.ligne + autre.lignes && autre.ligne < ligne + lignes
    }
}

/// Pourquoi un gabarit est refusé. `code` est le code stable que les vecteurs d'or comparent des deux côtés.
public enum ErreurGabaritMusique: Error, Equatable, Sendable {
    case jsonIllisible(String)
    case tailleExcessive(Int)
    case invalide(String)
    case schemaTropRecent(Int)
    case blocInconnu(String)
    case blocInterdit(SurfaceMusique, BlocMusique)
    case blocEnDouble(SurfaceMusique, BlocMusique)
    case placeInvalide(SurfaceMusique, BlocMusique, String)
    case parametreInvalide(SurfaceMusique, BlocMusique, String)
    case superposition(SurfaceMusique, BlocMusique, BlocMusique)
    case titreManquant(SurfaceMusique)

    public static let codes = [
        "json_illisible", "taille_excessive", "gabarit_invalide", "gabarit_schema_trop_recent", "gabarit_bloc_inconnu",
        "gabarit_bloc_interdit", "gabarit_bloc_en_double", "gabarit_place_invalide", "gabarit_parametre_invalide",
        "gabarit_superposition", "gabarit_titre_manquant",
    ]

    public var code: String {
        switch self {
        case .jsonIllisible: "json_illisible"
        case .tailleExcessive: "taille_excessive"
        case .invalide: "gabarit_invalide"
        case .schemaTropRecent: "gabarit_schema_trop_recent"
        case .blocInconnu: "gabarit_bloc_inconnu"
        case .blocInterdit: "gabarit_bloc_interdit"
        case .blocEnDouble: "gabarit_bloc_en_double"
        case .placeInvalide: "gabarit_place_invalide"
        case .parametreInvalide: "gabarit_parametre_invalide"
        case .superposition: "gabarit_superposition"
        case .titreManquant: "gabarit_titre_manquant"
        }
    }

    /// La phrase dite à la personne, en français (les mêmes mots que le SDK Rust).
    public var phrase: String {
        switch self {
        case .jsonIllisible(let d): "Le gabarit n'est pas du JSON lisible (\(d))."
        case .tailleExcessive(let n): "Le gabarit dépasse 16 Ko (\(n) octets)."
        case .invalide(let d): "Le gabarit est mal écrit : \(d)."
        case .schemaTropRecent(let v): "Ce gabarit est d'une version plus récente (v\(v)) que celle de cette app (v\(GabaritMusique.version))."
        case .blocInconnu(let nom):
            "Le bloc « \(nom) » n'existe pas : \(BlocMusique.allCases.map(\.rawValue).joined(separator: ", "))."
        case .blocInterdit(let s, let b):
            "Le bloc « \(b.rawValue) » ne se pose pas sur « \(s.rawValue) » : l'onde bouge sans cesse, elle reste à l'ambient."
        case .blocEnDouble(let s, let b): "Le bloc « \(b.rawValue) » est posé deux fois sur « \(s.rawValue) »."
        case .placeInvalide(let s, let b, let d): "La place de « \(b.rawValue) » sur « \(s.rawValue) » n'est pas valable : \(d)."
        case .parametreInvalide(let s, let b, let d): "Le réglage de « \(b.rawValue) » sur « \(s.rawValue) » n'est pas valable : \(d)."
        case .superposition(let s, let a, let b):
            "Sur « \(s.rawValue) », « \(a.rawValue) » et « \(b.rawValue) » se recouvrent : seuls les blocs néon se posent sous les autres."
        case .titreManquant(let s): "Sur « \(s.rawValue) », il manque le bloc « titre » : une surface doit dire ce qui joue."
        }
    }
}

/// Un gabarit lu et vérifié.
public struct GabaritMusique: Equatable, Sendable {
    public let nom: String
    /// La version de CE gabarit (SemVer 2.0 strict, `version` à la racine) si son auteur l'a écrite ; nil = « non
    /// versionné » (V1.9, PLAN §1.9 D-V6). Jamais `schema`, qui est la version du FORMAT que ce Dashboard lit.
    public let version: String?
    /// nil = la tuile garde le dessin du Dashboard.
    public let tuile: [PlacementBloc]?
    /// nil = l'ambient garde le dessin du Dashboard.
    public let ambient: [PlacementBloc]?
    /// La chorégraphie de la musique que CE gabarit déclare (clé `choregraphie` à la racine, tâche #73), FACULTATIVE et
    /// lue sans jamais refuser le gabarit : un effet inconnu ou non permis est ignoré avec sa raison. Le gabarit choisit
    /// dans le catalogue des effets (`EffetDecor`), il ne dessine rien : la même règle que ses blocs.
    public let choregraphie: ChoregraphieDeclaree

    public init(nom: String, tuile: [PlacementBloc]?, ambient: [PlacementBloc]?, version: String? = nil,
                choregraphie: ChoregraphieDeclaree = .vide) {
        self.nom = nom; self.tuile = tuile; self.ambient = ambient; self.version = version
        self.choregraphie = choregraphie
    }

    public func blocs(_ surface: SurfaceMusique) -> [PlacementBloc]? { surface == .tuile ? tuile : ambient }

    // MARK: Les bornes

    public static let colonnes = 12
    public static let lignes = 6
    public static let tailleMax = 16 * 1024
    public static let version = 1
    public static let borneNom = 40
    public static let rayonMax = 32
    public static let lignesTitreMax = 3

    // MARK: La lecture

    /// Lit et vérifie un gabarit : grammaire JSON stricte, structure, puis chaque surface (tuile, ambient) bloc par bloc,
    /// puis les superpositions, puis le titre. Le PREMIER refus est celui qu'on rend (le même ordre côté SDK).
    public static func lire(_ data: Data) throws(ErreurGabaritMusique) -> GabaritMusique {
        let arbre: Any
        do { arbre = try JSONLu.parser(data, tailleMax: tailleMax) }
        catch {
            switch error.code {
            case .tailleExcessive: throw .tailleExcessive(data.count)
            default: throw .jsonIllisible(error.detail ?? "")
            }
        }
        guard let racine = JSONLu.objet(arbre) else { throw .invalide("le gabarit doit être un objet") }
        try clesPermises(racine, ["schema", "nom", "version", "tuile", "ambient", "choregraphie"], "le gabarit")

        guard let schemaBrut = racine["schema"] else { throw .invalide("« schema » manque") }
        guard let schema = JSONLu.entier(schemaBrut), schema >= 1 else { throw .invalide("« schema » doit être un entier d'au moins 1") }
        if schema > version { throw .schemaTropRecent(schema) }

        let nom = TextePlugin.assainir(JSONLu.chaine(racine["nom"]) ?? "", max: borneNom)
        guard !nom.isEmpty else { throw .invalide("« nom » manque ou n'est pas un texte") }
        // La version de CE gabarit : facultative (les fichiers de la personne existent déjà), SemVer 2.0 strict quand elle est écrite.
        let versionDuGabarit: String?
        do { versionDuGabarit = try VersionSemVer.lireFacultative(racine["version"]) }
        catch { throw .invalide(error.detail) }

        let tuile = try lireSurface(racine["tuile"], .tuile)
        let ambient = try lireSurface(racine["ambient"], .ambient)
        guard tuile != nil || ambient != nil else { throw .invalide("ni « tuile » ni « ambient » : il n'y a rien à poser") }
        // La chorégraphie en dernier, et jamais un refus : le gabarit est déjà jugé valable.
        return GabaritMusique(nom: nom, tuile: tuile, ambient: ambient, version: versionDuGabarit,
                              choregraphie: ChoregraphieDeclaree.lire(racine["choregraphie"], source: .gabarit))
    }

    /// Refuse la PREMIÈRE clé (dans l'ordre des octets UTF-8) qui n'est pas permise.
    private static func clesPermises(_ m: [String: Any], _ permises: [String], _ de: String) throws(ErreurGabaritMusique) {
        let cles = m.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        if let inconnue = cles.first(where: { !permises.contains($0) }) {
            // Les 40 premiers SCALAIRES (comme `texte::extrait` côté Rust), jamais 40 graphèmes : même phrase des deux côtés.
            throw .invalide("clé inconnue « \(ReglagePlugin.extrait(inconnue, 40)) » dans \(de)")
        }
    }

    private static func lireSurface(_ brut: Any?, _ surface: SurfaceMusique) throws(ErreurGabaritMusique) -> [PlacementBloc]? {
        guard let brut else { return nil }
        guard let liste = JSONLu.tableau(brut) else { throw .invalide("« \(surface.rawValue) » doit être une liste de blocs") }
        guard !liste.isEmpty else { throw .invalide("« \(surface.rawValue) » est vide : sans titre, elle ne dit pas ce qui joue") }
        var posees: [PlacementBloc] = []
        for entree in liste {
            guard let o = JSONLu.objet(entree) else { throw .invalide("chaque bloc de « \(surface.rawValue) » est un objet") }
            let bloc = try lireBloc(o, surface)
            if posees.contains(where: { $0.bloc == bloc }) { throw .blocEnDouble(surface, bloc) }
            let (c, l, w, h) = try lirePlace(o, bloc, surface)
            let parametres = try lireParametres(o, bloc, surface)
            posees.append(PlacementBloc(bloc, colonne: c, ligne: l, colonnes: w, lignes: h, parametres: parametres))
        }
        // Aucun bloc sur un autre : le premier couple (dans l'ordre du document) qui se recouvre, hors néon.
        for (i, a) in posees.enumerated() where !a.bloc.estFond {
            for b in posees[(i + 1)...] where !b.bloc.estFond && a.recouvre(b) { throw .superposition(surface, a.bloc, b.bloc) }
        }
        guard posees.contains(where: { $0.bloc == .titre }) else { throw .titreManquant(surface) }
        return posees
    }

    private static func lireBloc(_ o: [String: Any], _ surface: SurfaceMusique) throws(ErreurGabaritMusique) -> BlocMusique {
        let permises = ["bloc", "place"] + BlocMusique.allCases.flatMap(\.parametresPermis)
        guard let nom = JSONLu.chaine(o["bloc"]) else { throw .invalide("un bloc de « \(surface.rawValue) » n'a pas de « bloc »") }
        guard let bloc = BlocMusique(rawValue: nom) else { throw .blocInconnu(ReglagePlugin.extrait(nom, 40)) }
        // Une clé qu'aucun bloc ne connaît est refusée tout de suite ; une clé d'un AUTRE bloc l'est au paramètre.
        try clesPermises(o, permises, "le bloc « \(bloc.rawValue) »")
        guard bloc.permisSur(surface) else { throw .blocInterdit(surface, bloc) }
        return bloc
    }

    private static func lirePlace(_ o: [String: Any], _ bloc: BlocMusique, _ surface: SurfaceMusique)
        throws(ErreurGabaritMusique) -> (Int, Int, Int, Int) {
        func refus(_ d: String) -> ErreurGabaritMusique { .placeInvalide(surface, bloc, d) }
        guard let brut = JSONLu.tableau(o["place"]), brut.count == 4 else {
            throw refus("« place » est [colonne, ligne, colonnes, lignes], quatre entiers")
        }
        let v = brut.compactMap { JSONLu.entier($0) }
        guard v.count == 4 else { throw refus("« place » est [colonne, ligne, colonnes, lignes], quatre entiers") }
        let (c, l, w, h) = (v[0], v[1], v[2], v[3])
        guard w >= 1, h >= 1 else { throw refus("un bloc prend au moins une case en largeur et en hauteur") }
        // `c <= colonnes - w` et non `c + w <= colonnes` : un fichier qui écrit 9223372036854775807 ferait DÉBORDER la somme
        // (Int : arrêt du processus). w >= 1 est acquis, la soustraction ne peut pas déborder.
        guard c >= 0, l >= 0, c <= colonnes - w, l <= lignes - h else {
            throw refus("la grille a \(colonnes) colonnes et \(lignes) lignes, le bloc en sortirait")
        }
        return (c, l, w, h)
    }

    private static func lireParametres(_ o: [String: Any], _ bloc: BlocMusique, _ surface: SurfaceMusique)
        throws(ErreurGabaritMusique) -> ParametresBloc {
        func refus(_ d: String) -> ErreurGabaritMusique { .parametreInvalide(surface, bloc, d) }
        // Dans l'ordre des octets UTF-8 : le même premier refus des deux côtés.
        let cles = o.keys.filter { $0 != "bloc" && $0 != "place" }
            .sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        if let etrangere = cles.first(where: { !bloc.parametresPermis.contains($0) }) {
            throw refus("« \(etrangere) » ne s'applique pas à ce bloc")
        }
        var p = ParametresBloc()
        if let brut = o["rayon"] {
            guard let n = JSONLu.entier(brut), (0...rayonMax).contains(n) else { throw refus("« rayon » est un entier de 0 à \(rayonMax)") }
            p.rayon = n
        }
        if let brut = o["lignes"] {
            guard let n = JSONLu.entier(brut), (1...lignesTitreMax).contains(n) else { throw refus("« lignes » est un entier de 1 à \(lignesTitreMax)") }
            p.lignes = n
        }
        if let brut = o["taille"] {
            guard let s = JSONLu.chaine(brut), let t = TailleTexte(rawValue: s) else { throw refus("« taille » est petit, moyen ou grand") }
            p.taille = t
        }
        if let brut = o["volume"] {
            guard let b = brut as? Bool else { throw refus("« volume » est true ou false") }
            p.volume = b
        }
        if let brut = o["temps"] {
            guard let b = brut as? Bool else { throw refus("« temps » est true ou false") }
            p.temps = b
        }
        if let brut = o["intensite"] {
            guard let s = JSONLu.chaine(brut), let i = IntensiteNeon(rawValue: s) else { throw refus("« intensite » est doux, normal ou fort") }
            p.intensite = i
        }
        return p
    }
}
