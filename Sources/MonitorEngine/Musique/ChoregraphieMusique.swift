// ChoregraphieMusique.swift
//
// LA CHORÉGRAPHIE DE LA MUSIQUE (tâche #73, 01/12 : « que l'on ait des vraies animations » à la lecture et à la
// pause, et « un système un peu ouvert pour ces effets, modifiables selon certains cas, widgets ou extensions »).
//
// Le Dashboard fournit un CATALOGUE FERMÉ d'effets (`EffetDecor`) ; à chaque MOMENT de la musique (`MomentMusique`), un
// thème, un gabarit de musique ou un plugin source de musique CHOISIT l'effet à jouer dans ce catalogue. Il ne dessine
// rien lui-même.
//
// POURQUOI un catalogue et jamais du dessin (sécurité ET processeur) : une extension qui dessinerait son propre effet
// pourrait peindre n'importe quoi par-dessus le mur (une fausse fenêtre, un faux bouton), et elle ramènerait le coût que
// le chantier #13 a chassé (le décor tenait l'app à 17 % de processeur tant qu'il était redessiné par SwiftUI). Chaque
// effet du catalogue est joué par Core Animation dans l'app, mesuré une fois : une extension ne peut qu'en choisir un.
//
// Le document, toujours FACULTATIF (un fichier écrit avant ce contrat se lit exactement comme avant) :
//
//   "choregraphie": { "lecture": "releve", "pause": "figer" }
//
// - dans un thème : `$extensions` → `fr.atelier-sam.dashboard` → `choregraphie` ;
// - dans un gabarit de musique : à la racine, à côté de `tuile` et `ambient` ;
// - dans le manifeste d'un plugin (schéma 2) : à la racine. Il ne vaut que pour SON widget, c'est-à-dire quand ce plugin
//   est la source de musique du mur, et seulement pour la lecture et la pause (la maquette validée : l'apparition, l'arrêt
//   et le changement de morceau appartiennent au thème et au gabarit, qui habillent tout le mur).
//
// La lecture est TOLÉRANTE, jamais un refus : un moment inconnu, un effet inconnu ou un effet qui ne se joue pas à ce
// moment est ignoré, la raison est dite (Réglages peut la montrer), et ce moment retombe sur la source suivante. Un thème,
// un gabarit ou un plugin ne casse jamais pour sa chorégraphie. Le SDK Rust lit la même chose avec les mêmes raisons
// (`plugin-sdk/crates/dashboard-plugin/src/choregraphie.rs`, vecteurs d'or `plugin-sdk/vecteurs/choregraphies.json`).

import Foundation

/// Un moment de la musique, là où un effet se joue. Le nom (`rawValue`) est celui du document : ne jamais le renommer.
public enum MomentMusique: String, Codable, CaseIterable, Sendable, Hashable {
    /// Rien ne jouait, un morceau joue.
    case apparition
    /// La lecture reprend (le même morceau était en pause).
    case lecture
    /// La lecture s'arrête un instant (le morceau reste).
    case pause
    /// Plus rien ne joue (le titre est perdu, la source se tait).
    case arret
    /// Un autre morceau prend la place.
    case changement
}

/// Un effet du catalogue. Le nom (`rawValue`) est celui du document : ne jamais le renommer.
public enum EffetDecor: String, Codable, CaseIterable, Sendable, Hashable {
    /// Un anneau de la couleur de la pochette part du bouton de lecture, puis la relève. Plus le défaut depuis le 02/12
    /// (`defaut` : la relève seule), mais toujours au catalogue.
    case eveil
    /// La pochette revient à sa taille avec un léger rebond, le fond reprend ses couleurs, l'onde se relève.
    case releve
    /// Le fond se décolore et ralentit, la pochette recule, l'onde se couche en une ligne qui respire.
    case assoupissement
    /// Tout s'arrête net à l'état courant.
    case figer
    /// L'onde et le halo s'effacent en fondu.
    case effacer
    /// L'onde descend sous le bord et s'efface.
    case descente
    /// Un fondu simple.
    case fondu
    /// Une montée depuis le bas.
    case montee
    /// Une lumière passe de gauche à droite sur l'onde.
    case balayage
    /// Rien : le nouvel état est posé tel quel.
    case aucun
}

extension MomentMusique {
    /// Les effets PERMIS à ce moment, dans l'ordre où le document et les phrases les citent. La SEULE table : la lecture,
    /// la résolution et l'écran la lisent ici.
    public var effetsPermis: [EffetDecor] {
        switch self {
        case .apparition: [.fondu, .montee, .balayage, .aucun]
        case .lecture: [.eveil, .releve, .aucun]
        case .pause: [.assoupissement, .figer, .effacer]
        case .arret: [.descente, .fondu, .aucun]
        case .changement: [.balayage, .fondu, .aucun]
        }
    }

    public func permet(_ effet: EffetDecor) -> Bool { effetsPermis.contains(effet) }
}

/// D'où vient une chorégraphie déclarée : la résolution les empile dans cet ordre (le plugin d'abord).
public enum SourceChoregraphie: String, Sendable, CaseIterable, Equatable {
    case plugin, gabarit, theme

    /// Les moments que cette source peut choisir. Un plugin n'habille que SON widget : la lecture et la pause.
    public var momentsPermis: [MomentMusique] {
        switch self {
        case .plugin: [.lecture, .pause]
        case .gabarit, .theme: MomentMusique.allCases
        }
    }
}

/// La chorégraphie complète : un effet par moment, tous permis. C'est ce que l'écran lit (une seule, résolue, partout).
public struct ChoregraphieMusique: Codable, Equatable, Sendable {
    public var apparition: EffetDecor
    public var lecture: EffetDecor
    public var pause: EffetDecor
    public var arret: EffetDecor
    public var changement: EffetDecor

    public init(apparition: EffetDecor, lecture: EffetDecor, pause: EffetDecor, arret: EffetDecor, changement: EffetDecor) {
        self.apparition = apparition; self.lecture = lecture; self.pause = pause
        self.arret = arret; self.changement = changement
    }

    /// Ce que le Dashboard joue quand personne n'a rien choisi (la maquette validée). La lecture est une RELÈVE, sans
    /// l'anneau qui partait du bouton (02/12 : « J'aime pas trop cet effet quand j'appuie sur le bouton lecture,
    /// qui crée une sorte d'onde ») ; l'éveil reste au catalogue, un thème, un gabarit ou un plugin peut encore le choisir.
    public static let defaut = ChoregraphieMusique(apparition: .balayage, lecture: .releve, pause: .assoupissement,
                                                   arret: .descente, changement: .balayage)

    public subscript(moment: MomentMusique) -> EffetDecor {
        get {
            switch moment {
            case .apparition: apparition
            case .lecture: lecture
            case .pause: pause
            case .arret: arret
            case .changement: changement
            }
        }
        set {
            switch moment {
            case .apparition: apparition = newValue
            case .lecture: lecture = newValue
            case .pause: pause = newValue
            case .arret: arret = newValue
            case .changement: changement = newValue
            }
        }
    }

    // Décodage TOLÉRANT (même règle que les documents) : un moment absent, un effet inconnu ou non permis garde l'effet
    // par défaut. Jamais une erreur : une chorégraphie gardée par une version plus récente se relit sans casser.
    private enum Cles: String, CodingKey { case apparition, lecture, pause, arret, changement }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        var r = ChoregraphieMusique.defaut
        for moment in MomentMusique.allCases {
            guard let cle = Cles(rawValue: moment.rawValue),
                  let nom = try? c.decodeIfPresent(String.self, forKey: cle),
                  let effet = EffetDecor(rawValue: nom), moment.permet(effet) else { continue }
            r[moment] = effet
        }
        self = r
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Cles.self)
        for moment in MomentMusique.allCases {
            if let cle = Cles(rawValue: moment.rawValue) { try c.encode(self[moment].rawValue, forKey: cle) }
        }
    }

    /// Résout moment par moment : le plugin (pour son widget), puis le gabarit, puis le thème, puis le défaut. Pure.
    public static func resoudre(plugin: ChoregraphieDeclaree = .vide, gabarit: ChoregraphieDeclaree = .vide,
                                theme: ChoregraphieDeclaree = .vide) -> ChoregraphieMusique {
        var r = defaut
        for moment in MomentMusique.allCases {
            if let e = plugin.effets[moment] ?? gabarit.effets[moment] ?? theme.effets[moment] { r[moment] = e }
        }
        return r
    }
}

/// Une chorégraphie telle qu'une source la DÉCLARE : seulement les moments qu'elle a choisis (et qui sont valables), et
/// les raisons de ce qu'elle a écrit et qui a été ignoré.
public struct ChoregraphieDeclaree: Equatable, Sendable {
    /// Les effets retenus, par moment (tous permis à leur moment ET à la source).
    public let effets: [MomentMusique: EffetDecor]
    /// Pourquoi une partie du document a été ignorée, une phrase par entrée, dans l'ordre des clés (octets UTF-8).
    public let raisons: [String]

    public init(effets: [MomentMusique: EffetDecor] = [:], raisons: [String] = []) {
        self.effets = effets; self.raisons = raisons
    }

    public static let vide = ChoregraphieDeclaree()

    public var estVide: Bool { effets.isEmpty && raisons.isEmpty }

    /// Une clé ou un nom d'effet cité dans une phrase : ses 40 premiers scalaires (comme `texte::extrait` côté Rust).
    private static func cite(_ s: String) -> String { ReglagePlugin.extrait(s, 40) }

    /// Lit la valeur de la clé `choregraphie` (déjà passée par le lecteur JSON strict du document). `nil` = la clé est
    /// absente : rien de déclaré, aucune raison. Jamais une erreur.
    public static func lire(_ brut: Any?, source: SourceChoregraphie) -> ChoregraphieDeclaree {
        guard let brut else { return .vide }
        guard let objet = brut as? [String: Any] else {
            return ChoregraphieDeclaree(raisons: ["« choregraphie » doit être un objet { moment: effet } : elle est ignorée."])
        }
        var effets: [MomentMusique: EffetDecor] = [:]
        var raisons: [String] = []
        let cles = objet.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
        for cle in cles {
            guard let moment = MomentMusique(rawValue: cle) else {
                let liste = MomentMusique.allCases.map(\.rawValue).joined(separator: ", ")
                raisons.append("Le moment « \(cite(cle)) » n'existe pas (\(liste)) : il est ignoré.")
                continue
            }
            guard source.momentsPermis.contains(moment) else {
                raisons.append("Un plugin ne choisit que la lecture et la pause de son widget : « \(cle) » garde le sien.")
                continue
            }
            guard let nom = objet[cle] as? String else {
                raisons.append("L'effet de « \(cle) » doit être un nom : « \(cle) » garde le sien.")
                continue
            }
            guard let effet = EffetDecor(rawValue: nom) else {
                raisons.append("L'effet « \(cite(nom)) » n'existe pas : « \(cle) » garde le sien.")
                continue
            }
            guard moment.permet(effet) else {
                let liste = moment.effetsPermis.map(\.rawValue).joined(separator: ", ")
                raisons.append("L'effet « \(nom) » ne se joue pas à « \(cle) » (\(liste)) : « \(cle) » garde le sien.")
                continue
            }
            effets[moment] = effet
        }
        return ChoregraphieDeclaree(effets: effets, raisons: raisons)
    }
}
