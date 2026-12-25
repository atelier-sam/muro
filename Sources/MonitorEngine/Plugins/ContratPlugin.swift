// ContratPlugin.swift
//
// Le CONTRAT v1 des plugins de données du Dashboard (P4, PLAN §5) : ce qu'un plugin déclare (manifeste
// `plugin.json`) et ce qu'il répond (JSON de réponse). Un plugin est du code TIERS : tout ce qu'il écrit est
// une donnée à valider, jamais une instruction. D'où trois principes :
//
//  - UNE seule liste d'erreurs, à CODES stables (`CodeErreurContrat`). Les phrases en français sont dites à
//    la personne ; les codes sont ce que les tests comparent, en Swift comme en Rust (`plugin-sdk/`, mêmes
//    fichiers de vecteurs d'or). Une phrase peut changer, un code non.
//  - Le décodage est écrit À LA MAIN sur l'arbre JSON, pas par `Decodable` : les champs inconnus sont
//    ignorés (le contrat grandit sans casser), la version majeure supérieure est refusée avec sa phrase, et
//    chaque défaut a SA raison. Le SDK Rust fait exactement les mêmes choix, sur le même arbre.
//  - Tout texte venu d'un plugin est assaini (`TextePlugin`) et BORNÉ à la lecture : ce que les vues
//    reçoivent est déjà sans caractère de contrôle, sans marque de bidirectionnalité, de longueur finie.

import Foundation

/// Version MAJEURE du contrat que ce Dashboard comprend. Un plugin d'une version supérieure est refusé.
/// La 2 ouvre les réglages par exemplaire et les gabarits d'adresse (V1 §1.1) ; un manifeste ou une réponse de
/// schéma 1 reste lu tel quel : ses champs de la version 2 sont, pour lui, des champs inconnus, donc ignorés.
public let versionContratPlugin = 2
/// La plus ancienne version encore lue.
public let versionContratPluginMin = 1

// MARK: - Les énumérations du contrat

/// Ce qu'un plugin dessine. L'hôte définit le rendu de chaque composant dans chaque forme (`docs/plugins.md`).
public enum ComposantPlugin: String, CaseIterable, Sendable {
    case stat, list, status, gauge, text

    /// Les formes que l'hôte sait dessiner pour ce composant : un manifeste qui en déclare une autre est refusé.
    /// `list` et `text` n'ont pas de rendu dans une case seule (170 × 174 pt : une ligne n'y tient pas). Les
    /// raccourcis ne sont PAS un composant de plugin (R1, 09/11) : ce sont les boutons de l'en-tête, que la
    /// personne compose elle-même.
    public var formesSupportees: [FormePlugin] {
        switch self {
        case .stat, .gauge, .status: FormePlugin.allCases
        case .list, .text: [.medium, .wide, .tall, .large, .full]
        }
    }
}

/// Les six formes du mur (mêmes noms que `Forme` côté application, qui ne se voit pas d'ici).
public enum FormePlugin: String, CaseIterable, Sendable {
    case small, medium, wide, tall, large, full
}

public enum StatutPlugin: String, CaseIterable, Sendable {
    case ok, warn, fail, unknown
}

public enum TendancePlugin: String, CaseIterable, Sendable {
    case hausse, baisse, stable
}

// MARK: - Les erreurs

/// Pourquoi un manifeste ou une réponse est refusé. Les codes sont PARTAGÉS avec le SDK Rust.
public enum CodeErreurContrat: String, Sendable, CaseIterable {
    case jsonIllisible = "json_illisible"
    case tailleExcessive = "taille_excessive"
    case schemaManquant = "schema_manquant"
    case schemaIllisible = "schema_illisible"
    case schemaTropRecent = "schema_trop_recent"
    case idManquant = "id_manquant"
    case idInvalide = "id_invalide"
    case nomManquant = "nom_manquant"
    case versionManquante = "version_manquante"
    /// La version de l'UNITÉ n'est pas du SemVer 2.0 strict (`v1`, `1.0`, `beta`…). Le détail dit laquelle et la correction.
    case versionInvalide = "version_invalide"
    case composantInconnu = "composant_inconnu"
    case formesManquantes = "formes_manquantes"
    case formeInconnue = "forme_inconnue"
    case formeHorsComposant = "forme_hors_composant"
    case transportManquant = "transport_manquant"
    case transportInconnu = "transport_inconnu"
    case argvInvalide = "argv_invalide"
    case argvRelatif = "argv_relatif"
    case shellRefuse = "shell_refuse"
    case urlInvalide = "url_invalide"
    case urlSchemaRefuse = "url_schema_refuse"
    case cheminInvalide = "chemin_invalide"
    case relectureIllisible = "relecture_illisible"
    case relectureTropCourte = "relecture_trop_courte"
    case relectureTropLongue = "relecture_trop_longue"
    case actionsTropNombreuses = "actions_trop_nombreuses"
    case actionTypeInconnu = "action_type_inconnu"
    case actionInvalide = "action_invalide"
    case schemaActionInterdit = "schema_action_interdit"
    case hotesManquants = "hotes_manquants"
    case hoteInvalide = "hote_invalide"
    case appIdInvalide = "app_id_invalide"
    case epochManquant = "epoch_manquant"
    case epochIllisible = "epoch_illisible"
    case statutManquant = "statut_manquant"
    case statutInconnu = "statut_inconnu"
    case donneesManquantes = "donnees_manquantes"
    case donneesInvalides = "donnees_invalides"
    // Contrat v2 (V1 §1.1).
    case reglagesTropNombreux = "reglages_trop_nombreux"
    case reglageInvalide = "reglage_invalide"
    case gabaritInvalide = "gabarit_invalide"
    // Contrat v2 (V1 §1.2) : jetons par référence au trousseau.
    case secretsTropNombreux = "secrets_trop_nombreux"
    case secretInvalide = "secret_invalide"
    case enteteInvalide = "entete_invalide"
    // Contrat v2 (V1 §1.3) : commandes déclarées (POST/PUT sur le toucher de la personne).
    case commandesTropNombreuses = "commandes_trop_nombreuses"
    case commandeInvalide = "commande_invalide"
    // Contrat v2 (V1.7 bis) : le temps réel, une connexion que l'hôte ouvre pour le plugin.
    case abonnementInvalide = "abonnement_invalide"
    // Contrat v2 (V2 § 2.1) : le transport wasm, un module du dossier du plugin exécuté dans la boîte.
    case moduleInvalide = "module_invalide"
    // Contrat v2 (V2 § 2.4) : les points d'extension (`musique.source@1`) et la lecture d'une source de musique.
    case pointInconnu = "point_inconnu"
    case pointInvalide = "point_invalide"
    case musiqueInvalide = "musique_invalide"
    // Contrat v2 (bibliothèque de connecteurs, 30/11) : les comptes que le plugin cite sans les embarquer.
    case connecteurInvalide = "connecteur_invalide"
    // Les clés anglaises (23/12) : les deux écritures de la même clé dans le même objet.
    case cleEnDouble = "cle_en_double"
    // Les lectures déclarées d'un module wasm (23/12) : GET, ou POST au corps fixe.
    case lecturesTropNombreuses = "lectures_trop_nombreuses"
    case lectureInvalide = "lecture_invalide"
}

public struct ErreurContrat: Error, Equatable, Sendable {
    public let code: CodeErreurContrat
    /// Le champ ou la valeur en cause (jamais un secret : c'est ce que le plugin a écrit).
    public let detail: String?

    public init(_ code: CodeErreurContrat, _ detail: String? = nil) {
        self.code = code
        self.detail = detail
    }

    /// La phrase dite à la personne, en français.
    public var phrase: String {
        let d = detail.map { " (\($0))" } ?? ""
        switch code {
        case .jsonIllisible: return "Le fichier n'est pas du JSON lisible\(d)."
        case .tailleExcessive: return "Le fichier dépasse la taille permise\(d)."
        case .schemaManquant: return "Le champ « schema » manque\(d)."
        case .schemaIllisible: return "Le champ « schema » doit être un entier à partir de 1\(d)."
        case .schemaTropRecent:
            return "Ce plugin demande une version du contrat plus récente que celle de cette app (v\(versionContratPlugin))\(d)."
        case .idManquant: return "Le champ « id » manque\(d)."
        case .idInvalide: return "L'identifiant n'est pas valable : minuscules, chiffres et tirets, 40 caractères au plus\(d)."
        case .nomManquant: return "Le champ « nom » manque ou est vide\(d)."
        case .versionManquante: return "Le champ « version » manque ou est vide\(d)."
        case .versionInvalide:
            return "La version doit être du SemVer 2.0 : trois nombres séparés par des points, comme 0.1.0 ou 1.2.3-beta.1\(d)."
        case .composantInconnu: return "Composant inconnu : stat, list, status, gauge ou text\(d)."
        case .formesManquantes: return "Le champ « formes » doit nommer au moins une forme\(d)."
        case .formeInconnue: return "Forme inconnue : small, medium, wide, tall, large ou full\(d)."
        case .formeHorsComposant: return "Ce composant n'a pas de rendu dans cette forme\(d)."
        case .transportManquant: return "Le champ « transport » manque\(d)."
        case .transportInconnu: return "Transport inconnu : exec, http ou file\(d)."
        case .argvInvalide: return "La commande (« argv ») doit être une liste de 1 à 16 textes\(d)."
        case .argvRelatif: return "Le premier élément de « argv » doit être un chemin ABSOLU, sans « .. »\(d)."
        case .shellRefuse: return "Un shell ne peut pas être lancé comme plugin\(d)."
        case .urlInvalide: return "L'adresse n'est pas valable (site obligatoire, ni identifiant ni mot de passe)\(d)."
        case .urlSchemaRefuse: return "Seules les adresses http et https sont lues\(d)."
        case .cheminInvalide: return "Le chemin doit être absolu, sans « .. »\(d)."
        case .relectureIllisible: return "« relecture_s » doit être un entier\(d)."
        case .relectureTropCourte: return "« relecture_s » doit valoir au moins 10 secondes\(d)."
        case .relectureTropLongue: return "« relecture_s » ne dépasse pas 86 400 secondes\(d)."
        case .actionsTropNombreuses: return "Huit actions autorisées au plus\(d)."
        case .actionTypeInconnu: return "Type d'action inconnu : url ou app\(d)."
        case .actionInvalide: return "Une action est mal écrite\(d)."
        case .schemaActionInterdit: return "Ce schéma d'adresse n'est jamais permis (file, javascript, data…)\(d)."
        case .hotesManquants: return "Une action « url » en http ou https doit nommer ses sites (« hotes »)\(d)."
        case .hoteInvalide: return "Nom de site invalide dans « hotes »\(d)."
        case .appIdInvalide: return "Identifiant d'application invalide\(d)."
        case .epochManquant: return "Le champ « generated_at_epoch » manque : sans lui, la fraîcheur est invérifiable\(d)."
        case .epochIllisible: return "« generated_at_epoch » doit être un entier positif (secondes)\(d)."
        case .statutManquant: return "Le champ « status » manque\(d)."
        case .statutInconnu: return "Statut inconnu : ok, warn, fail ou unknown\(d)."
        case .donneesManquantes: return "Le champ « donnees » manque\(d)."
        case .donneesInvalides: return "Les données ne correspondent pas au composant\(d)."
        case .reglagesTropNombreux: return "Douze réglages au plus\(d)."
        case .reglageInvalide: return "Un réglage est mal écrit\(d)."
        case .gabaritInvalide: return "Un gabarit « {reglage.…} » de l'adresse n'est pas valable\(d)."
        case .secretsTropNombreux: return "Quatre jetons au plus\(d)."
        case .secretInvalide: return "Un jeton est mal déclaré\(d)."
        case .enteteInvalide: return "Un en-tête de la requête est mal écrit\(d)."
        case .commandesTropNombreuses: return "Douze commandes au plus\(d)."
        case .commandeInvalide: return "Une commande est mal déclarée\(d)."
        case .abonnementInvalide: return "L'abonnement en temps réel est mal déclaré\(d)."
        case .moduleInvalide:
            return "Le module se nomme comme un fichier du dossier du plugin : minuscules, chiffres, « . _ - », terminé par « .wasm »\(d)."
        case .pointInconnu:
            return "Point d'extension inconnu de cette app, qui connaît « musique.source@1 »\(d)."
        case .pointInvalide: return "Un point d'extension est mal déclaré\(d)."
        case .musiqueInvalide: return "La lecture de musique rendue par le plugin est mal écrite\(d)."
        case .connecteurInvalide:
            return "Le champ « connecteurs » est une liste de huit identifiants au plus (minuscules, chiffres et tirets), sans doublon\(d)."
        case .cleEnDouble:
            return "Une même clé est écrite en français et en anglais dans le même objet : garde une seule des deux\(d)."
        case .lecturesTropNombreuses: return "Quatre lectures déclarées au plus\(d)."
        case .lectureInvalide: return "Une lecture est mal déclarée\(d)."
        }
    }
}

// MARK: - Lecture typée de l'arbre JSON

/// Accès typé à l'arbre de `LecteurJSON`, sans coercition : un booléen n'est pas un nombre, un nombre à virgule
/// n'est pas un entier (le SDK Rust fait la même chose sur `serde_json::Value`). L'arbre ne contient que des
/// types Swift natifs, jamais `NSNumber` : `Any` portant un `Int` ne se laisse pas lire comme un `Bool`.
enum JSONLu {
    /// Imbrication permise : un manifeste en a 4, une réponse 5. Au-delà, c'est une bombe de profondeur.
    static let profondeurMax = 32

    static func parser(_ data: Data, tailleMax: Int) throws(ErreurContrat) -> Any {
        if data.count > tailleMax { throw ErreurContrat(.tailleExcessive, "\(data.count) octets") }
        return try LecteurJSON.lire(data, profondeurMax: profondeurMax)
    }

    static func objet(_ v: Any?) -> ObjetJSON? { v as? ObjetJSON }

    /// Le même arbre, tel que `JSONSerialization` l'écrit.
    static func pourFoundation(_ v: Any) -> Any {
        if let o = v as? ObjetJSON { return o.pourFoundation }
        if let l = v as? [Any] { return l.map(pourFoundation) }
        return v
    }

    static func tableau(_ v: Any?) -> [Any]? { v as? [Any] }
    static func chaine(_ v: Any?) -> String? { v as? String }

    /// Un entier JSON (`60`), jamais `60.0`, `true` ni « 60 ».
    static func entier(_ v: Any?) -> Int? { v as? Int }

    /// Un nombre JSON (entier ou à virgule), jamais un booléen. Fini par construction (`LecteurJSON`).
    static func nombre(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let n = v as? Int { return Double(n) }
        return nil
    }
}

// MARK: - Le texte d'un plugin

/// Toute chaîne venue d'un plugin passe ici avant d'atteindre une vue. Le texte est une DONNÉE : jamais
/// interprété (ni Markdown, ni AttributedString), jamais plus long que la borne du champ, jamais porteur de
/// caractères qui falsifient l'affichage (contrôles, inversion du sens d'écriture).
public enum TextePlugin {
    /// Bornes par champ, en SCALAIRES Unicode (pas en graphèmes : Swift et Rust comptent de la même façon).
    public enum Borne {
        public static let nom = 40
        /// `aide` : une phrase de l'auteur sous un champ du formulaire (`ReglagePlugin.lireAide`).
        public static let aide = 200
        public static let titre = 40, libelle = 32, valeur = 12, unite = 8, detail = 64, message = 80
        public static let texte = 280
        public static let ligneTexte = 48, ligneValeur = 16
        public static let actionLabel = 24
        public static let url = 2048
        public static let lignes = 12, actions = 5
        /// Titre, artiste, album et identité d'un morceau rendus par une source de musique (`musique.source@1`).
        public static let musiqueTexte = 200, musiqueCle = 200
    }

    /// Caractères retirés : marques de sens d'écriture (U+202A à U+202E, U+2066 à U+2069, U+200E, U+200F,
    /// U+061C) qui permettent d'inverser un texte à l'écran, espaces de largeur nulle (U+200B, U+2060,
    /// U+FEFF). La jointure U+200D (émojis composés) reste.
    static func estInvisibleRefuse(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x200B, 0x200E, 0x200F, 0x2060, 0xFEFF, 0x061C: return true
        case 0x202A...0x202E, 0x2066...0x2069: return true
        default: return false
        }
    }

    static func estControle(_ s: Unicode.Scalar) -> Bool {
        s.properties.generalCategory == .control || s.value == 0x2028 || s.value == 0x2029
    }

    /// Assainit puis borne. `multiligne` garde les sauts de ligne (CRLF et CR deviennent LF) ; sinon tout
    /// contrôle devient une espace.
    public static func assainir(_ brut: String, max: Int, multiligne: Bool = false) -> String {
        var sortie = String.UnicodeScalarView()
        var precedentCR = false
        for s in brut.unicodeScalars {
            if estInvisibleRefuse(s) { continue }
            if s.value == 0x0A {
                if precedentCR { precedentCR = false; continue }   // le LF d'un CRLF : déjà posé
                sortie.append(multiligne ? "\n" : " ")
                continue
            }
            precedentCR = s.value == 0x0D
            if s.value == 0x0D { sortie.append(multiligne ? "\n" : " "); continue }
            if estControle(s) { sortie.append(" ") } else { sortie.append(s) }
        }
        var texte = Array(String(sortie).unicodeScalars)
        while let d = texte.first, d == " " || (multiligne && d == "\n") { texte.removeFirst() }
        while let f = texte.last, f == " " || (multiligne && f == "\n") { texte.removeLast() }
        if texte.count > max {
            var coupe = Array(texte.prefix(max - 1))
            while let f = coupe.last, f == " " || (multiligne && f == "\n") { coupe.removeLast() }
            coupe.append("…")
            texte = coupe
        }
        var vue = String.UnicodeScalarView()
        vue.append(contentsOf: texte)
        return String(vue)
    }
}
