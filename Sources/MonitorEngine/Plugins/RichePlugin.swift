// RichePlugin.swift
//
// Les COMMANDES RICHES (contrat v2, phase V1.7) : une lampe qui se règle, un interrupteur, une scène, un thermostat, un
// volet. La réponse d'un plugin DIT l'état de ces objets ; le Dashboard les DESSINE (composants fermés) et c'est lui qui
// envoie les commandes du manifeste quand la personne touche ou glisse. Jumeau du module `riche` du SDK Rust : mêmes
// règles, mêmes codes, mêmes vecteurs d'or (`commandes-riches.json`).
//
//  - composants FERMÉS : variateur, interrupteur, scène, thermostat, volet. Un autre nom n'est pas un trou : la carte le
//    dit en phrase (`.inconnu`) ;
//  - la réponse CITE des commandes par leur identifiant (`basculer`, `regler`, les boutons d'une scène) ; elle n'écrit ni
//    adresse, ni corps, ni texte de bouton (celui du manifeste). `resoudre` confronte chaque citation au manifeste : une
//    commande inconnue, ou qui n'a pas la forme attendue, désactive SON élément seul, avec sa phrase ;
//  - la VALEUR d'un réglage ne vient jamais de la réponse : elle vient du geste, bornée par l'hôte (`ParametrePlugin`). La
//    réponse ne dit que l'ÉTAT présent ;
//  - un élément mal écrit est ÉCARTÉ seul (comme une ligne de liste) ; vingt-quatre au plus ; un identifiant répété :
//    le premier garde la place.
//
// Formes attendues des commandes citées : `basculer` et les boutons d'une scène = SANS valeur ; `regler` d'un variateur
// ou d'un volet = valeur ENTIÈRE de 0 à 100 ; `regler` d'un thermostat = une valeur dont les bornes et le pas sont CEUX
// DU MANIFESTE (une réponse ne règle pas ses propres bornes).

import Foundation

public enum CouleurRiche: Equatable, Sendable {
    case rgb(Int, Int, Int)
    case kelvin(Int)
}

/// Les façons de dessiner un variateur, dans l'ordre par défaut.
public enum VarianteRiche: String, CaseIterable, Equatable, Sendable {
    case remplissage, detaillee, interrupteur
}

/// Une couleur sRGB de 0 à 255 : une couleur de bouton de scène (`couleurs`).
public struct CouleurRGB: Equatable, Sendable {
    public let r: Int
    public let g: Int
    public let b: Int

    public init(_ r: Int, _ g: Int, _ b: Int) {
        self.r = r
        self.g = g
        self.b = b
    }

    var triplet: [Int] { [r, g, b] }
}

public struct BoutonSceneRiche: Equatable, Sendable {
    public let commande: String
    /// Le texte du bouton : celui du manifeste. `nil` tant que la réponse n'a pas été confrontée à lui.
    public var libelle: String?
    /// Les tuiles que la scène règle : des identifiants d'ÉLÉMENTS de la réponse (pas des entités du serveur). Le Dashboard
    /// s'en sert pour relever leurs couleurs après l'activation. Un membre que la réponse n'affiche pas est sans effet.
    public var membres: [String]
    /// Les couleurs que la scène donne aux lampes, quand le plugin les connaît (six au plus). Vide : le Dashboard
    /// utilise celles qu'il a MÉMORISÉES, sinon un bouton neutre.
    public var couleurs: [CouleurRGB]

    public init(commande: String, libelle: String?, membres: [String] = [], couleurs: [CouleurRGB] = []) {
        self.commande = commande
        self.libelle = libelle
        self.membres = membres
        self.couleurs = couleurs
    }
}

// MARK: - L'accessoire universel

/// La teinte d'état d'un accessoire : du calme (`ok`) à l'urgence (`danger`), ou de l'éteint (`inactif`) à l'allumé (`actif`).
public enum TeinteAccessoire: String, CaseIterable, Equatable, Sendable {
    case ok, alerte, danger, actif, inactif
}

/// Ce que l'accessoire dit de lui : une phrase courte, ou une mesure.
public enum EtatAccessoire: Equatable, Sendable {
    case texte(String)
    case valeur(Double, unite: String?)
}

/// Les icônes que la réponse peut demander : une liste FERMÉE de SF Symbols. Un autre nom, ou aucun, donne l'icône générique.
public enum IconeAccessoire: Sendable {
    /// Le nom écrit dans le contrat quand l'icône n'est pas dans la liste.
    public static let generique = "generique"

    /// La liste fermée (noms SF Symbols). `AccessoireIconesTests` vérifie que chacun existe sur ce Mac.
    public static let permises: [String] = [
        "thermometer.medium", "humidity.fill", "drop.fill", "bolt.fill", "sun.max.fill", "wind", "flame.fill", "snowflake",
        "lock.fill", "lock.open.fill", "door.left.hand.closed", "shield.fill", "bell.fill", "video.fill", "figure.walk",
        "fan.fill", "fanblades.fill", "washer.fill", "powerplug.fill", "house.fill", "leaf.fill",
        "hifispeaker.fill", "tv.fill", "play.circle.fill", "speaker.wave.2.fill", "music.note",
        "sparkles", "car.fill", "antenna.radiowaves.left.and.right",
    ]

    /// Le nom du contrat pour ce que la réponse a écrit : le nom lui-même s'il est permis, sinon `generique`.
    public static func nom(_ brut: String?) -> String {
        guard let brut, permises.contains(brut) else { return generique }
        return brut
    }
}

/// Un contrôle d'accessoire : pris dans une liste FERMÉE, chacun cite des commandes du manifeste (jamais une adresse ni un
/// texte de bouton).
public enum ControleAccessoire: Equatable, Sendable {
    /// Une bascule : une commande sans valeur, et l'état présent.
    case bascule(commande: String, etat: Bool)
    /// Une valeur bornée (même geste que le variateur) : sa commande à valeur, la valeur présente, les bornes du MANIFESTE
    /// (`nil` tant que la réponse n'a pas été confrontée à lui).
    case valeur(commande: String, valeur: Double, bornes: BornesRiche?)
    /// Un choix dans une liste de deux à six commandes sans valeur (le texte de chacune vient du manifeste).
    case choix(options: [BoutonSceneRiche], choisi: String?)
    /// Un bouton d'action : une commande sans valeur. `confirmer` : le Dashboard demande confirmation avant l'envoi
    /// (la serrure). Le texte vient du manifeste.
    case action(commande: String, libelle: String?, confirmer: Bool)
}

public struct AccessoireRiche: Equatable, Sendable {
    /// Le nom du contrat de l'icône (`IconeAccessoire.permises`, ou `generique`).
    public var icone: String
    public var etat: EtatAccessoire
    public var teinte: TeinteAccessoire
    public var controles: [ControleAccessoire]

    public init(icone: String = IconeAccessoire.generique, etat: EtatAccessoire, teinte: TeinteAccessoire = .inactif,
                controles: [ControleAccessoire] = []) {
        self.icone = icone
        self.etat = etat
        self.teinte = teinte
        self.controles = controles
    }
}

/// Les bornes d'un thermostat : celles du paramètre de sa commande `regler`.
public struct BornesRiche: Equatable, Sendable {
    public let min: Double
    public let max: Double
    public let pas: Double

    public init(min: Double, max: Double, pas: Double) {
        self.min = min
        self.max = max
        self.pas = pas
    }
}

public enum GenreRiche: Equatable, Sendable {
    case variateur(variantes: [VarianteRiche], allume: Bool, niveau: Int, couleur: CouleurRiche?)
    case interrupteur(allume: Bool)
    case scene(boutons: [BoutonSceneRiche], active: String?)
    case thermostat(consigne: Double, mesure: Double?, bornes: BornesRiche?)
    case volet(ouverture: Int)
    /// L'accessoire universel : icône, état, teinte et zéro à deux contrôles d'une liste fermée (capteur, serrure,
    /// ventilateur, aspirateur, sélecteur, lecteur multimédia…).
    case accessoire(AccessoireRiche)
    /// Un composant que ce Dashboard ne connaît pas (son nom, assaini).
    case inconnu(composant: String)
}

/// Pourquoi une citation de commande est refusée : un code stable et une phrase.
public enum CodeRiche: String, CaseIterable, Equatable, Sendable, Error {
    case commandeHorsManifeste = "commande_hors_manifeste"
    case commandeAvecValeur = "commande_riche_avec_valeur"
    case commandeSansValeur = "commande_riche_sans_valeur"
    case commandeManquante = "commande_riche_manquante"
    /// Une commande sur l'élément touché, citée par un élément qui ne dit pas son entité.
    case entiteManquante = "commande_riche_sans_entite"
    /// Une commande sur l'élément touché, dont les familles ne couvrent pas l'entité de l'élément.
    case entiteHorsDomaines = "commande_riche_hors_domaines"
}

public struct RefusRiche: Error, Equatable, Sendable {
    public let code: CodeRiche
    /// L'identifiant cité (ou le champ manquant).
    public let detail: String

    public init(code: CodeRiche, detail: String) {
        self.code = code
        self.detail = detail
    }

    /// La phrase dite à la personne, sous l'élément.
    public var phrase: String {
        switch code {
        case .commandeHorsManifeste: "Le manifeste du plugin ne déclare pas la commande « \(detail) »."
        case .commandeAvecValeur: "La commande « \(detail) » attend une valeur : ce n'est pas un simple bouton."
        case .commandeSansValeur: "La commande « \(detail) » du manifeste ne règle pas la valeur que ce composant attend."
        case .commandeManquante: "Ce composant a besoin d'une commande de réglage que la réponse ne cite pas."
        case .entiteManquante: "La commande « \(detail) » pilote l'appareil touché, et le plugin ne dit pas lequel c'est."
        case .entiteHorsDomaines: "La commande « \(detail) » du manifeste ne pilote pas cette famille d'appareils."
        }
    }
}

public struct ElementRiche: Equatable, Sendable {
    /// Son identifiant dans la réponse (même alphabet qu'une clé de réglage) : unique.
    public let id: String
    /// Son nom (32 caractères au plus ; vide pour un composant inconnu qui n'en écrit pas).
    public let libelle: String
    public let piece: String?
    public var genre: GenreRiche
    /// La commande sans valeur qui le bascule.
    public var basculer: String?
    /// La commande à valeur qui le règle.
    public var regler: String?
    /// L'entité du serveur que l'élément montre (`light.salon`) : la liste fermée de ce que l'abonnement écoute. Sans
    /// elle l'élément se lit comme avant, et reste hors du flux.
    public var entite: String?
    /// Ce que la confrontation au manifeste a refusé : l'élément reste, sans geste, avec sa phrase.
    public var refus: RefusRiche?

    /// Un élément DÉJÀ résolu (l'hôte ne le construit que depuis une réponse : `RichePlugin.lire` puis `resoudre`).
    /// Public pour les fixtures de l'app (captures, tests de mise en page), qui n'ont pas de plugin derrière.
    public init(id: String, libelle: String, piece: String?, genre: GenreRiche, basculer: String? = nil,
                regler: String? = nil, entite: String? = nil, refus: RefusRiche? = nil) {
        self.id = id
        self.libelle = libelle
        self.piece = piece
        self.genre = genre
        self.basculer = basculer
        self.regler = regler
        self.entite = entite
        self.refus = refus
    }

    /// Les commandes que l'élément cite : bascule, réglage, boutons de scène, puis contrôles d'un accessoire, dans cet ordre
    /// (jumeau de `commandes_citees`). Vide pour un élément refusé.
    public var commandesCitees: [String] {
        var citees = [basculer, regler].compactMap { $0 }
        switch genre {
        case .scene(let boutons, _): citees += boutons.map(\.commande)
        case .accessoire(let a):
            for c in a.controles {
                switch c {
                case .bascule(let commande, _), .valeur(let commande, _, _), .action(let commande, _, _): citees.append(commande)
                case .choix(let options, _): citees += options.map(\.commande)
                }
            }
        default: break
        }
        return citees
    }

    // MARK: Forme canonique (vecteurs d'or)

    /// L'arbre JSON canonique de l'élément : ce que les vecteurs d'or comparent.
    public var normalise: [String: Any] {
        var o: [String: Any] = ["id": id, "libelle": libelle]
        if let piece { o["piece"] = piece }
        switch genre {
        case .variateur(let variantes, let allume, let niveau, let couleur):
            o["composant"] = "variateur"
            o["variantes"] = variantes.map(\.rawValue)
            var etat: [String: Any] = ["allume": allume, "niveau": niveau]
            switch couleur {
            case .rgb(let r, let g, let b)?: etat["rgb"] = [r, g, b]
            case .kelvin(let k)?: etat["kelvin"] = k
            case nil: break
            }
            o["etat"] = etat
        case .interrupteur(let allume):
            o["composant"] = "interrupteur"
            o["etat"] = ["allume": allume]
        case .scene(let boutons, let active):
            o["composant"] = "scene"
            o["boutons"] = boutons.map { b -> [String: Any] in
                var x: [String: Any] = ["commande": b.commande]
                if let l = b.libelle { x["libelle"] = l }
                if !b.membres.isEmpty { x["membres"] = b.membres }
                if !b.couleurs.isEmpty { x["couleurs"] = b.couleurs.map(\.triplet) }
                return x
            }
            o["etat"] = active.map { ["active": $0] } ?? [String: Any]()
        case .accessoire(let a):
            o["composant"] = "accessoire"
            o["icone"] = a.icone
            var etat: [String: Any] = ["teinte": a.teinte.rawValue]
            switch a.etat {
            case .texte(let t): etat["texte"] = t
            case .valeur(let v, let unite):
                etat["valeur"] = v
                if let unite { etat["unite"] = unite }
            }
            o["etat"] = etat
            o["controles"] = a.controles.map(Self.controleNormalise)
        case .thermostat(let consigne, let mesure, let bornes):
            o["composant"] = "thermostat"
            var etat: [String: Any] = ["consigne": consigne]
            if let mesure { etat["mesure"] = mesure }
            o["etat"] = etat
            if let b = bornes { o["bornes"] = ["min": b.min, "max": b.max, "pas": b.pas] }
        case .volet(let ouverture):
            o["composant"] = "volet"
            o["etat"] = ["ouverture": ouverture]
        case .inconnu(let composant):
            o["composant"] = composant
            o["inconnu"] = true
        }
        if let basculer { o["basculer"] = basculer }
        if let regler { o["regler"] = regler }
        if let entite { o["entite"] = entite }
        if let refus { o["refus"] = ["code": refus.code.rawValue, "detail": refus.detail] }
        return o
    }

    /// Un contrôle d'accessoire, en forme canonique.
    private static func controleNormalise(_ c: ControleAccessoire) -> [String: Any] {
        switch c {
        case .bascule(let commande, let etat):
            return ["type": "bascule", "commande": commande, "actif": etat]
        case .valeur(let commande, let valeur, let bornes):
            var x: [String: Any] = ["type": "valeur", "commande": commande, "valeur": valeur]
            if let b = bornes { x["bornes"] = ["min": b.min, "max": b.max, "pas": b.pas] }
            return x
        case .choix(let options, let choisi):
            var x: [String: Any] = ["type": "choix", "options": options.map { b -> [String: Any] in
                var y: [String: Any] = ["commande": b.commande]
                if let l = b.libelle { y["libelle"] = l }
                return y
            }]
            if let choisi { x["choisi"] = choisi }
            return x
        case .action(let commande, let libelle, let confirmer):
            var x: [String: Any] = ["type": "action", "commande": commande, "confirmer": confirmer]
            if let libelle { x["libelle"] = libelle }
            return x
        }
    }

    /// Ce qu'un PLUGIN écrit : la forme canonique, moins ce que seul l'hôte sait après avoir confronté la réponse au
    /// manifeste (`bornes`, `refus`, libellés des boutons), les boutons d'une scène réduits à leurs identifiants (sauf
    /// s'ils portent des `membres` ou des `couleurs`, alors ils restent des objets) et les options d'un choix de même.
    /// Jumeau de `ElementRiche::en_json_ecrit` du SDK Rust.
    public var normaliseEcrit: [String: Any] {
        var o = normalise
        for cle in ["bornes", "refus", "inconnu"] { o[cle] = nil }
        if let boutons = o["boutons"] as? [[String: Any]] { o["boutons"] = boutons.map(Self.boutonEcrit) }
        if let controles = o["controles"] as? [[String: Any]] {
            o["controles"] = controles.map { c -> [String: Any] in
                var c = c
                c["bornes"] = nil
                c["libelle"] = nil
                if let options = c["options"] as? [[String: Any]] { c["options"] = options.compactMap { $0["commande"] } }
                return c
            }
        }
        return o
    }

    /// Un bouton de scène tel qu'un plugin l'écrit : l'identifiant seul, ou un objet s'il déclare ses membres ou couleurs.
    private static func boutonEcrit(_ b: [String: Any]) -> Any {
        var x = b
        x["libelle"] = nil
        if x["membres"] == nil && x["couleurs"] == nil { return x["commande"] as Any }
        return x
    }
}

// MARK: - La lecture

public enum RichePlugin {
    /// Éléments riches permis dans une réponse.
    public static let maxElements = 24
    public static let minBoutons = 2, maxBoutons = 6
    public static let kelvinMin = 1000, kelvinMax = 10_000
    /// Membres d'un bouton de scène (tuiles dont le Dashboard relève les couleurs) et couleurs qu'il peut déclarer.
    public static let maxMembres = 12, maxCouleurs = 6
    /// Contrôles d'un accessoire, et options d'un choix (deux à six, comme les boutons d'une scène).
    public static let maxControles = 2, minOptions = 2, maxOptions = 6
    /// Une entité du serveur : `domaine.objet`, minuscules, chiffres et tirets bas, 128 scalaires au plus, comme celle qu'une
    /// commande envoie (Home Assistant forme des identifiants longs avec le nom de la pièce et de l'appareil).
    public static let maxEntite = DomaineCommande.maxEntite

    /// Bornes de texte des éléments riches (SCALAIRES Unicode, comme le SDK Rust).
    enum Borne {
        static let libelle = 32, piece = 24, composantInconnu = 24, etat = 24
    }

    /// `light.salon` : un domaine, un point, un objet ; chacun de minuscules, chiffres et tirets bas, sans être vide.
    public static func entiteValide(_ s: String) -> Bool {
        guard s.unicodeScalars.count <= maxEntite else { return false }
        let parties = s.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false)
        guard parties.count == 2 else { return false }
        return parties.allSatisfy { p in
            !p.isEmpty && p.allSatisfy { ($0.value >= 0x61 && $0.value <= 0x7A) || ($0.value >= 0x30 && $0.value <= 0x39) || $0.value == 0x5F }
        }
    }

    /// Lit `commandes_riches` : chaque élément mal écrit est écarté seul, le premier d'un identifiant répété garde la
    /// place, vingt-quatre au plus. Une valeur qui n'est pas une liste ne donne rien.
    public static func lire(_ brut: Any?) -> [ElementRiche] {
        guard let liste = JSONLu.tableau(brut) else { return [] }
        var vus = Set<String>()
        var sortie: [ElementRiche] = []
        for e in liste {
            guard sortie.count < maxElements else { break }
            if let el = lireElement(e), vus.insert(el.id).inserted { sortie.append(el) }
        }
        return sortie
    }

    /// Un texte facultatif : absent ou `null` = `.some(nil)` ; mal typé = `nil` (l'élément est écarté).
    private static func texteFacultatif(_ o: ObjetJSON, _ cle: String, max: Int) -> String?? {
        guard let brut = o[cle], !(brut is NSNull) else { return .some(nil) }
        guard let s = JSONLu.chaine(brut) else { return nil }
        let propre = TextePlugin.assainir(s, max: max)
        return .some(propre.isEmpty ? nil : propre)
    }

    /// Une commande citée : absente ou `null` = `.some(nil)` ; un identifiant invalide = `nil` (l'élément est écarté).
    private static func citation(_ o: ObjetJSON, _ cle: String) -> String?? {
        guard let brut = o[cle], !(brut is NSNull) else { return .some(nil) }
        guard let id = JSONLu.chaine(brut), ReglagePlugin.cleValide(id) else { return nil }
        return .some(id)
    }

    private static func booleen(_ v: Any?) -> Bool? {
        // `Bool` d'abord : un entier JSON (`1`) n'est jamais un booléen.
        guard let v, !(v is NSNull), !(v is Int), !(v is Double) else { return nil }
        return v as? Bool
    }

    private static func pourcentage(_ v: Any?) -> Int? {
        guard let n = JSONLu.entier(v), (0...100).contains(n) else { return nil }
        return n
    }

    private static func lireRGB(_ v: Any) -> (Int, Int, Int)? {
        guard let l = JSONLu.tableau(v), l.count == 3 else { return nil }
        var c: [Int] = []
        for x in l {
            guard let n = JSONLu.entier(x), (0...255).contains(n) else { return nil }
            c.append(n)
        }
        return (c[0], c[1], c[2])
    }

    /// `.some(nil)` = aucune couleur ; `nil` = mal écrite ou contradictoire (l'élément est écarté).
    private static func lireCouleur(_ etat: ObjetJSON) -> CouleurRiche?? {
        var rgb: (Int, Int, Int)?
        if let v = etat["rgb"], !(v is NSNull) {
            guard let c = lireRGB(v) else { return nil }
            rgb = c
        }
        var kelvin: Int?
        if let v = etat["kelvin"], !(v is NSNull) {
            guard let k = JSONLu.entier(v), (kelvinMin...kelvinMax).contains(k) else { return nil }
            kelvin = k
        }
        switch (rgb, kelvin) {
        case (.some, .some): return nil  // la réponse se contredit : deux couleurs pour une lampe
        case (let c?, nil): return .some(.rgb(c.0, c.1, c.2))
        case (nil, let k?): return .some(.kelvin(k))
        case (nil, nil): return .some(nil)
        }
    }

    private static func lireVariantes(_ brut: Any?) -> [VarianteRiche]? {
        guard let brut, !(brut is NSNull) else { return VarianteRiche.allCases }
        guard let l = JSONLu.tableau(brut) else { return nil }
        var sortie: [VarianteRiche] = []
        for x in l {
            if let v = JSONLu.chaine(x).flatMap(VarianteRiche.init(rawValue:)), !sortie.contains(v) { sortie.append(v) }
        }
        return sortie
    }

    private static func lireGenre(_ composant: String, _ o: ObjetJSON) -> GenreRiche? {
        let etat = JSONLu.objet(o["etat"])
        switch composant {
        case "variateur":
            guard let etat, let allume = booleen(etat["allume"]) else { return nil }
            let niveau: Int
            if let v = etat["niveau"], !(v is NSNull) {
                guard let n = pourcentage(v) else { return nil }
                niveau = n
            } else {
                niveau = allume ? 100 : 0
            }
            guard let variantes = lireVariantes(o["variantes"]), let couleur = lireCouleur(etat) else { return nil }
            return .variateur(variantes: variantes, allume: allume, niveau: niveau, couleur: couleur)
        case "interrupteur":
            guard let etat, let allume = booleen(etat["allume"]) else { return nil }
            return .interrupteur(allume: allume)
        case "scene":
            guard let liste = JSONLu.tableau(o["boutons"]) else { return nil }
            var boutons: [BoutonSceneRiche] = []
            for b in liste {
                guard let bouton = lireBoutonScene(b), !boutons.contains(where: { $0.commande == bouton.commande }) else {
                    return nil
                }
                boutons.append(bouton)
            }
            guard (minBoutons...maxBoutons).contains(boutons.count) else { return nil }
            var active: String?
            if let v = etat?["active"], !(v is NSNull) {
                guard let a = JSONLu.chaine(v), boutons.contains(where: { $0.commande == a }) else { return nil }
                active = a
            }
            return .scene(boutons: boutons, active: active)
        case "thermostat":
            guard let etat, let consigne = JSONLu.nombre(etat["consigne"]) else { return nil }
            var mesure: Double?
            if let v = etat["mesure"], !(v is NSNull) {
                guard let m = JSONLu.nombre(v) else { return nil }
                mesure = m
            }
            return .thermostat(consigne: consigne, mesure: mesure, bornes: nil)
        case "volet":
            guard let etat, let ouverture = pourcentage(etat["ouverture"]) else { return nil }
            return .volet(ouverture: ouverture)
        case "accessoire":
            guard let etat, let (lu, teinte) = lireEtatAccessoire(etat), let icone = lireIcone(o["icone"]),
                  let controles = lireControles(o["controles"]) else { return nil }
            return .accessoire(AccessoireRiche(icone: icone, etat: lu, teinte: teinte, controles: controles))
        default:
            return .inconnu(composant: TextePlugin.assainir(composant, max: Borne.composantInconnu))
        }
    }

    // MARK: Scène : membres et couleurs

    /// Un bouton de scène : un identifiant seul (la forme d'avant), ou un objet `{commande, membres?, couleurs?}`.
    private static func lireBoutonScene(_ brut: Any) -> BoutonSceneRiche? {
        if let id = JSONLu.chaine(brut) {
            return ReglagePlugin.cleValide(id) ? BoutonSceneRiche(commande: id, libelle: nil) : nil
        }
        guard let o = JSONLu.objet(brut), let id = JSONLu.chaine(o["commande"]), ReglagePlugin.cleValide(id) else { return nil }
        var membres: [String] = []
        if let v = o["membres"], !(v is NSNull) {
            guard let l = JSONLu.tableau(v), l.count <= maxMembres else { return nil }
            for x in l {
                guard let m = JSONLu.chaine(x), ReglagePlugin.cleValide(m) else { return nil }
                if !membres.contains(m) { membres.append(m) }
            }
        }
        var couleurs: [CouleurRGB] = []
        if let v = o["couleurs"], !(v is NSNull) {
            guard let l = JSONLu.tableau(v), l.count <= maxCouleurs else { return nil }
            for x in l {
                guard let c = lireRGB(x) else { return nil }
                couleurs.append(CouleurRGB(c.0, c.1, c.2))
            }
        }
        return BoutonSceneRiche(commande: id, libelle: nil, membres: membres, couleurs: couleurs)
    }

    // MARK: Accessoire

    /// L'état et la teinte : `{texte | valeur+unite?, teinte?}`, exactement l'un des deux premiers.
    private static func lireEtatAccessoire(_ etat: ObjetJSON) -> (EtatAccessoire, TeinteAccessoire)? {
        var teinte = TeinteAccessoire.inactif
        if let v = etat["teinte"], !(v is NSNull) {
            guard let t = JSONLu.chaine(v).flatMap(TeinteAccessoire.init(rawValue:)) else { return nil }
            teinte = t
        }
        let aTexte = etat["texte"].map { !($0 is NSNull) } ?? false
        let aValeur = etat["valeur"].map { !($0 is NSNull) } ?? false
        guard aTexte != aValeur else { return nil }
        if aTexte {
            guard let brut = JSONLu.chaine(etat["texte"]) else { return nil }
            let propre = TextePlugin.assainir(brut, max: Borne.etat)
            return propre.isEmpty ? nil : (.texte(propre), teinte)
        }
        guard let v = JSONLu.nombre(etat["valeur"]), let unite = texteFacultatif(etat, "unite", max: TextePlugin.Borne.unite) else {
            return nil
        }
        return (.valeur(v, unite: unite), teinte)
    }

    /// L'icône : absente ou hors de la liste fermée = l'icône générique ; mal typée = l'élément est écarté.
    private static func lireIcone(_ v: Any?) -> String? {
        guard let v, !(v is NSNull) else { return IconeAccessoire.generique }
        guard let s = JSONLu.chaine(v) else { return nil }
        return IconeAccessoire.nom(s)
    }

    private static func lireControles(_ v: Any?) -> [ControleAccessoire]? {
        guard let v, !(v is NSNull) else { return [] }
        guard let l = JSONLu.tableau(v), l.count <= maxControles else { return nil }
        var sortie: [ControleAccessoire] = []
        for x in l {
            guard let c = lireControle(x) else { return nil }
            sortie.append(c)
        }
        return sortie
    }

    private static func commandeCitee(_ v: Any?) -> String? {
        guard let id = JSONLu.chaine(v), ReglagePlugin.cleValide(id) else { return nil }
        return id
    }

    private static func lireControle(_ brut: Any) -> ControleAccessoire? {
        guard let o = JSONLu.objet(brut), let type = JSONLu.chaine(o["type"]) else { return nil }
        switch type {
        case "bascule":
            guard let c = commandeCitee(o["commande"]), let actif = booleen(o["actif"]) else { return nil }
            return .bascule(commande: c, etat: actif)
        case "valeur":
            guard let c = commandeCitee(o["commande"]), let valeur = JSONLu.nombre(o["valeur"]) else { return nil }
            return .valeur(commande: c, valeur: valeur, bornes: nil)
        case "choix":
            guard let l = JSONLu.tableau(o["options"]), (minOptions...maxOptions).contains(l.count) else { return nil }
            var options: [BoutonSceneRiche] = []
            for x in l {
                guard let id = commandeCitee(x), !options.contains(where: { $0.commande == id }) else { return nil }
                options.append(BoutonSceneRiche(commande: id, libelle: nil))
            }
            var choisi: String?
            if let v = o["choisi"], !(v is NSNull) {
                guard let a = JSONLu.chaine(v), options.contains(where: { $0.commande == a }) else { return nil }
                choisi = a
            }
            return .choix(options: options, choisi: choisi)
        case "action":
            guard let c = commandeCitee(o["commande"]) else { return nil }
            var confirmer = false
            if let v = o["confirmer"], !(v is NSNull) {
                guard let b = booleen(v) else { return nil }
                confirmer = b
            }
            return .action(commande: c, libelle: nil, confirmer: confirmer)
        default:
            return nil
        }
    }

    private static func lireElement(_ brut: Any) -> ElementRiche? {
        guard let o = JSONLu.objet(brut), let composant = JSONLu.chaine(o["composant"]),
              let id = JSONLu.chaine(o["id"]), ReglagePlugin.cleValide(id),
              let libelleLu = texteFacultatif(o, "libelle", max: Borne.libelle),
              let piece = texteFacultatif(o, "piece", max: Borne.piece),
              let basculer = citation(o, "basculer"), let regler = citation(o, "regler"),
              let entite = lireEntite(o["entite"]),
              let genre = lireGenre(composant, o) else { return nil }
        // Un composant connu a un nom ; un composant inconnu n'en a pas besoin pour que la carte le dise.
        let libelle: String
        if let l = libelleLu {
            libelle = l
        } else if case .inconnu = genre {
            libelle = ""
        } else {
            return nil
        }
        return ElementRiche(id: id, libelle: libelle, piece: piece, genre: genre, basculer: basculer, regler: regler,
                            entite: entite, refus: nil)
    }

    /// L'entité du serveur : absente ou `null` = `.some(nil)` ; mal écrite = `nil` (l'élément est écarté).
    private static func lireEntite(_ v: Any?) -> String?? {
        guard let v, !(v is NSNull) else { return .some(nil) }
        guard let s = JSONLu.chaine(v), entiteValide(s) else { return nil }
        return .some(s)
    }

    // MARK: La confrontation au manifeste

    /// Confronte les citations de chaque élément aux commandes du manifeste. Un élément dont une citation est refusée
    /// reste (avec `refus`) mais perd ses commandes : il se montre, sans geste, avec sa phrase. Ordre des vérifications :
    /// `basculer`, boutons de la scène, `regler`, puis la commande de réglage qu'un thermostat exige.
    public static func resoudre(_ elements: [ElementRiche], commandes: [CommandePlugin]) -> [ElementRiche] {
        elements.map { resoudreUn($0, commandes) }
    }

    private static func refuse(_ e: ElementRiche, _ code: CodeRiche, _ detail: String) -> ElementRiche {
        var e = e
        e.refus = RefusRiche(code: code, detail: detail)
        e.basculer = nil
        e.regler = nil
        switch e.genre {
        case .variateur(_, let allume, let niveau, let couleur):
            e.genre = .variateur(variantes: [], allume: allume, niveau: niveau, couleur: couleur)
        case .scene:
            e.genre = .scene(boutons: [], active: nil)
        case .thermostat(let consigne, let mesure, _):
            e.genre = .thermostat(consigne: consigne, mesure: mesure, bornes: nil)
        case .accessoire(var a):
            a.controles = []
            e.genre = .accessoire(a)
        default:
            break
        }
        return e
    }

    /// Les contrôles d'un accessoire confrontés au manifeste : chaque commande citée doit exister et avoir la forme du
    /// contrôle (sans valeur pour une bascule, un choix, une action ; à valeur pour un réglage, dont les bornes sont
    /// celles du manifeste). Rend le premier refus.
    private static func resoudreControles(_ controles: [ControleAccessoire], _ commandes: [CommandePlugin])
        -> Result<[ControleAccessoire], RefusRiche> {
        var sortie: [ControleAccessoire] = []
        for c in controles {
            switch c {
            case .bascule(let commande, let etat):
                if case .failure(let code) = verifierBouton(commande, commandes) { return .failure(RefusRiche(code: code, detail: commande)) }
                sortie.append(.bascule(commande: commande, etat: etat))
            case .valeur(let commande, let valeur, _):
                guard let cmd = commandes.first(where: { $0.id == commande }) else {
                    return .failure(RefusRiche(code: .commandeHorsManifeste, detail: commande))
                }
                guard let p = cmd.parametre?.forme else { return .failure(RefusRiche(code: .commandeSansValeur, detail: commande)) }
                sortie.append(.valeur(commande: commande, valeur: valeur,
                                      bornes: BornesRiche(min: p.minimum, max: p.maximum, pas: p.pas)))
            case .choix(var options, let choisi):
                for i in options.indices {
                    switch verifierBouton(options[i].commande, commandes) {
                    case .success(let cmd): options[i].libelle = cmd.libelle
                    case .failure(let code): return .failure(RefusRiche(code: code, detail: options[i].commande))
                    }
                }
                sortie.append(.choix(options: options, choisi: choisi))
            case .action(let commande, _, let confirmer):
                switch verifierBouton(commande, commandes) {
                case .success(let cmd): sortie.append(.action(commande: commande, libelle: cmd.libelle, confirmer: confirmer))
                case .failure(let code): return .failure(RefusRiche(code: code, detail: commande))
                }
            }
        }
        return .success(sortie)
    }

    /// Un bouton : une commande déclarée et sans valeur.
    private static func verifierBouton(_ id: String, _ commandes: [CommandePlugin]) -> Result<CommandePlugin, CodeRiche> {
        guard let c = commandes.first(where: { $0.id == id }) else { return .failure(.commandeHorsManifeste) }
        return c.parametre == nil ? .success(c) : .failure(.commandeAvecValeur)
    }

    /// Une commande qui cite `{element.entite}` ne vaut que pour un élément qui dit une entité d'une famille déclarée. Jugé ici
    /// pour que l'élément se montre sans geste, avec sa phrase, plutôt que d'échouer au toucher ; `ExecutionCommandePlugin` le
    /// rejuge à l'envoi, sur l'entité que la personne a vue. Premier refus dans l'ordre des citations (`commandesCitees`).
    private static func refusDeLEntite(_ e: ElementRiche, _ commandes: [CommandePlugin]) -> RefusRiche? {
        for id in e.commandesCitees {
            guard let c = commandes.first(where: { $0.id == id }), c.surElement else { continue }
            guard let entite = e.entite else { return RefusRiche(code: .entiteManquante, detail: id) }
            guard c.pilote(entite) else { return RefusRiche(code: .entiteHorsDomaines, detail: id) }
        }
        return nil
    }

    private static func resoudreUn(_ element: ElementRiche, _ commandes: [CommandePlugin]) -> ElementRiche {
        var e = element
        if let id = e.basculer, case .failure(let code) = verifierBouton(id, commandes) { return refuse(e, code, id) }

        if case .scene(var boutons, let active) = e.genre {
            for i in boutons.indices {
                switch verifierBouton(boutons[i].commande, commandes) {
                case .success(let c): boutons[i].libelle = c.libelle
                case .failure(let code): return refuse(e, code, boutons[i].commande)
                }
            }
            e.genre = .scene(boutons: boutons, active: active)
        }

        if case .accessoire(var a) = e.genre {
            switch resoudreControles(a.controles, commandes) {
            case .success(let resolus):
                a.controles = resolus
                e.genre = .accessoire(a)
            case .failure(let refus):
                return Self.refuse(e, refus.code, refus.detail)
            }
        }

        var attenduEntier0a100 = false
        switch e.genre {
        case .variateur, .volet: attenduEntier0a100 = true
        default: break
        }
        var bornesLues: BornesRiche?
        if let id = e.regler {
            guard let c = commandes.first(where: { $0.id == id }) else { return refuse(e, .commandeHorsManifeste, id) }
            guard let p = c.parametre?.forme else { return refuse(e, .commandeSansValeur, id) }
            if attenduEntier0a100 && !p.estUnPourcentageEntier { return refuse(e, .commandeSansValeur, id) }
            bornesLues = BornesRiche(min: p.minimum, max: p.maximum, pas: p.pas)
        }
        if case .thermostat(let consigne, let mesure, _) = e.genre {
            guard let bornes = bornesLues else { return refuse(e, .commandeManquante, "regler") }
            e.genre = .thermostat(consigne: consigne, mesure: mesure, bornes: bornes)
        }

        if let refus = refusDeLEntite(e, commandes) { return refuse(e, refus.code, refus.detail) }

        // Les variantes que les commandes citées permettent.
        let aRegler = e.regler != nil, aBasculer = e.basculer != nil
        if case .variateur(let variantes, let allume, let niveau, let couleur) = e.genre {
            let permises = variantes.filter { v in
                switch v {
                case .remplissage, .detaillee: aRegler
                case .interrupteur: aBasculer
                }
            }
            e.genre = .variateur(variantes: permises, allume: allume, niveau: niveau, couleur: couleur)
        }
        return e
    }
}
