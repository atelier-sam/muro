// DomainePlugin.swift
//
// Une commande sur l'ÉLÉMENT TOUCHÉ (contrat v2) : `{element.entite}` dans le corps, `domaines` dans la commande. Même
// contrat que `plugin-sdk/crates/dashboard-plugin/src/domaine.rs`, mêmes vecteurs (`manifestes-v2.json`,
// `entites-commande.json`, `commandes-riches.json`).
//
// Sans elle, une commande ne cite que des réglages : piloter vingt lampes demande vingt réglages et vingt commandes. Avec
// elle, UNE commande pilote l'élément que la personne touche, et seulement s'il est d'une famille déclarée.
//
// C'est la SEULE donnée venue d'une réponse qui entre dans une commande. Elle est donc tenue de tous les côtés :
//  - dans le corps seulement, comme tout le texte d'une chaîne : jamais dans l'adresse ni un en-tête (lecture du manifeste) ;
//  - la commande déclare ses `domaines` (1 à 8, dans une liste FERMÉE), que la personne approuve ; un domaine de plus est une
//    capacité de plus (`CapacitesPlugin`) ;
//  - au toucher, l'hôte prend l'entité de l'élément AFFICHÉ, vérifie sa forme et son domaine (`CommandePlugin.pilote`), et
//    n'envoie rien sinon (`ExecutionCommandePlugin.preparer`).

import Foundation

/// Une famille d'appareils qu'une commande peut piloter. Liste FERMÉE : ce sont les domaines de Home Assistant dont un geste a
/// un sens sur un mur. Ni `automation`, ni `shell_command`, ni `homeassistant`, ni `alarm_control_panel`.
public enum DomaineCommande: String, CaseIterable, Equatable, Hashable, Sendable {
    case light, `switch`
    case inputBoolean = "input_boolean"
    case cover, climate, fan, lock
    case mediaPlayer = "media_player"
    case scene, script, vacuum
    case inputSelect = "input_select"
    case select

    /// Le gabarit de l'entité de l'élément touché, dans le corps d'une commande.
    public static let gabarit = "{element.entite}"
    /// Domaines permis dans une commande.
    public static let max = 8
    /// Longueur d'une entité envoyée (elle est en ASCII : octets, scalaires et caractères se comptent pareil).
    public static let maxEntite = 128

    /// Le domaine d'une entité BIEN FORMÉE : `^[a-z_]+\.[a-z0-9_]+$`, 128 caractères au plus, d'un domaine de la liste. `nil` :
    /// l'entité n'entre dans aucune commande. Rien n'est corrigé : `Light.salon` est refusée, pas mise en minuscules, car ce qui
    /// part doit être ce que l'élément affiché portait.
    ///
    /// Sur les OCTETS : la comparaison de `String` tient deux écritures Unicode différentes pour égales.
    public init?(entite: String) {
        let o = Array(entite.utf8)
        guard o.count <= Self.maxEntite, let point = o.firstIndex(of: UInt8(ascii: ".")) else { return nil }
        let objet = o[(point + 1)...]
        guard !objet.isEmpty, objet.allSatisfy({ b in
            (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == UInt8(ascii: "_")
        }) else { return nil }
        guard let d = Self.allCases.first(where: { $0.rawValue.utf8.elementsEqual(o[..<point]) }) else { return nil }
        self = d
    }

    /// La famille en mots, pour l'écran d'approbation (« lampes, prises… »).
    public var famille: String {
        switch self {
        case .light: L("lampes")
        case .switch: L("prises et interrupteurs")
        case .inputBoolean: L("interrupteurs virtuels")
        case .cover: L("volets, stores et portails")
        case .climate: L("chauffage et climatisation")
        case .fan: L("ventilateurs")
        case .lock: L("serrures")
        case .mediaPlayer: L("lecteurs multimédias")
        case .scene: L("ambiances")
        case .script: L("scripts")
        case .vacuum: L("aspirateurs")
        case .inputSelect: L("listes de choix virtuelles")
        case .select: L("listes de choix")
        }
    }

    /// `domaines` d'une commande (absent = aucun). La raison du refus est rendue à la commande, qui la place dans le sien.
    static func lire(_ brut: Any?) -> Result<[DomaineCommande], RaisonDomaines> {
        guard let brut else { return .success([]) }
        guard let liste = JSONLu.tableau(brut), (1...max).contains(liste.count) else {
            return .failure(RaisonDomaines(phrase: "domaines : une liste de 1 à \(max)"))
        }
        var domaines: [DomaineCommande] = []
        for d in liste {
            // Comparé en octets, comme `init(entite:)`.
            guard let s = JSONLu.chaine(d), let domaine = allCases.first(where: { $0.rawValue.utf8.elementsEqual(s.utf8) }) else {
                return .failure(RaisonDomaines(phrase: "domaines : « \(JSONLu.chaine(d).map { ReglagePlugin.extrait($0, 40) } ?? "") »"))
            }
            if domaines.contains(domaine) { return .failure(RaisonDomaines(phrase: "domaines : « \(domaine.rawValue) » en double")) }
            domaines.append(domaine)
        }
        return .success(domaines)
    }

    struct RaisonDomaines: Error, Equatable { let phrase: String }
}

extension CommandePlugin {
    /// La commande pilote-t-elle l'élément touché (elle déclare des familles) ?
    public var surElement: Bool { !domaines.isEmpty }

    /// Cette entité est-elle bien formée et d'une famille que la commande déclare ?
    public func pilote(_ entite: String) -> Bool {
        DomaineCommande(entite: entite).map { domaines.contains($0) } ?? false
    }
}
