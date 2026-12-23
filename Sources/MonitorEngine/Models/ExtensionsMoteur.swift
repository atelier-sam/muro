// ExtensionsMoteur.swift
//
// Ce qu'un module INSCRIT auprès du moteur de surveillance (P2f, décision « unités en modules » du 30/11). Le cœur du
// moteur ne nomme plus rien de l'installation privée : ni ses quatre types de sonde (`ssh-docker`, `ssh-json`,
// `plex-remote`, `netdata-alarms`), ni la lecture de `services.yaml` par scp sur le serveur, ni le cooldown des alertes
// stocké sur le serveur, ni la cause commune « le serveur domestique », ni l'alias SSH de cette machine. Le module privé
// du moteur les fournit dans UNE `ExtensionMoteur` ; le PROCESSUS qui fait tourner le moteur (l'app, dont
// le moteur tourne dans le processus) la lie ; une build publique ne la liera pas.
//
// Le branchement est celui des unités du mur (`InscriptionsUnites.swift`, P2a) : le cœur déclare `ExtensionsDuProduit` et
// un type vide `ProduitMoteur` ; l'EXÉCUTABLE ajoute la conformité (`Sources/AtelierDashboardApp/ModulesEnregistres.swift`).
// Le cœur la trouve par un transtypage ordinaire de métatype, une fois, au premier accès. Liaison statique, aucun
// chargement dynamique. Les épreuves du cœur, qui lient l'exécutable, voient donc les mêmes sondes que l'app ; celles du
// moteur (`MonitorEngineTests`), qui ne le lient pas, voient le moteur PUBLIC (registre vide) et construisent le registre
// de l'atelier explicitement quand elles le jugent (`RegistreMoteur([ExtensionAtelier.moteur])`).
//
// Différence voulue avec les unités : un produit SANS conformité n'est pas une faute ici, c'est le moteur public (source
// locale, magasin en mémoire, aucun type de l'atelier). L'oubli dans l'app privée ne serait pas muet : chaque sonde de
// l'atelier passerait en ambre « type de sonde inconnu », la source locale dirait au journal qu'elle n'a pas de fichier,
// et `ExtensionsDuProduitTests` (épreuves du cœur) rougit.
//
// Alternatives écartées :
//  - un appel `RegistreMoteur.inscrire(…)` dans `main` : toutes les épreuves du cœur (captures du mur, des Réglages, de la
//    barre des menus) devraient le refaire, et un oubli changerait ce qu'elles montrent sans le dire ;
//  - la conformité déclarée par le module lui-même : deux modules qui étendraient le moteur se disputeraient la même
//    conformité ; c'est le produit qui choisit ses modules, comme pour les unités.

import Foundation

/// Une règle de cause commune : des hôtes qui SONT une même machine, et des domaines dont tous les sous-domaines y
/// aboutissent. Elle ne fait que NOMMER la cause dans un message groupé (cf `CauseCommune`).
public struct RegleCauseCommune: Sendable, Equatable {
    /// La clé de la cause (par exemple « serveur »).
    public let cle: String
    /// Ce que dit l'en-tête d'un message groupé (« passent par le serveur »).
    public let chemin: String
    public let hotes: Set<String>
    public let domaines: [String]

    public init(cle: String, chemin: String, hotes: Set<String>, domaines: [String]) {
        self.cle = cle; self.chemin = chemin; self.hotes = hotes; self.domaines = domaines
    }
}

/// Ce qu'un module fournit au moteur. Chaque champ est facultatif ; ce qu'aucun module ne fournit garde le comportement
/// du cœur (cf `RegistreMoteur`).
public struct ExtensionMoteur: Sendable {
    /// Les types de sonde que le module sait faire.
    public var sondes: [TypeDeSonde]
    /// D'où lire `services.yaml` (une seule source par produit).
    public var sourceDeConfiguration: (any SourceDeConfiguration)?
    /// Où noter le dernier envoi d'une alerte (un seul magasin par produit).
    public var magasinCooldown: (any MagasinCooldown)?
    /// Les causes communes connues (message groupé).
    public var causesCommunes: [RegleCauseCommune]
    /// L'hôte SSH d'un `auto_restart` qui n'en nomme pas.
    public var hoteSSHParDefaut: String?
    /// Corroboration d'une panne massive par la flotte de conteneurs (cf `Backend.doitAlerter`) ; nil = jamais mesurée,
    /// donc jamais une raison de se taire. L'argument est l'échéance en secondes.
    public var flotte: (@Sendable (TimeInterval) async -> Checks.FlotteDocker?)?
    public var redemarreurAutomatique: (any RedemarreurAutomatique)?
    public var actionsConteneur: (any ActionsConteneur)?
    /// Les clés de secret du module (P3 : le registre des secrets est ouvert, cf `Secrets.swift`).
    public var clesDeSecrets: [SecretKey]
    /// Les sources de secrets interrogées après le trousseau, dans l'ordre des extensions puis de la liste.
    public var sourcesDeSecrets: [any SourceSecrets]
    /// Les connecteurs du module : montrés dans les Réglages seulement si chacune de leurs clés est inscrite.
    public var connecteurs: [Connecteur]

    public init(sondes: [TypeDeSonde] = [], sourceDeConfiguration: (any SourceDeConfiguration)? = nil,
                 magasinCooldown: (any MagasinCooldown)? = nil, causesCommunes: [RegleCauseCommune] = [],
                 hoteSSHParDefaut: String? = nil,
                 flotte: (@Sendable (TimeInterval) async -> Checks.FlotteDocker?)? = nil,
                 redemarreurAutomatique: (any RedemarreurAutomatique)? = nil,
                 actionsConteneur: (any ActionsConteneur)? = nil,
                 clesDeSecrets: [SecretKey] = [], sourcesDeSecrets: [any SourceSecrets] = [],
                 connecteurs: [Connecteur] = []) {
        self.sondes = sondes
        self.sourceDeConfiguration = sourceDeConfiguration
        self.magasinCooldown = magasinCooldown
        self.causesCommunes = causesCommunes
        self.hoteSSHParDefaut = hoteSSHParDefaut
        self.flotte = flotte
        self.redemarreurAutomatique = redemarreurAutomatique
        self.actionsConteneur = actionsConteneur
        self.clesDeSecrets = clesDeSecrets
        self.sourcesDeSecrets = sourcesDeSecrets
        self.connecteurs = connecteurs
    }
}

/// Ce que l'exécutable fournit : les extensions du moteur qu'il lie.
public protocol ExtensionsDuProduit {
    static var extensionsDuMoteur: [ExtensionMoteur] { get }
}

/// Le type que l'exécutable étend de `ExtensionsDuProduit`. Vide : il ne sert qu'à porter la conformité.
public enum ProduitMoteur {
    /// Les extensions du produit, lues une fois ; aucune = le moteur public.
    static let extensions: [ExtensionMoteur] = {
        guard let liste = (ProduitMoteur.self as Any.Type) as? any ExtensionsDuProduit.Type else { return [] }
        return liste.extensionsDuMoteur
    }()
}

/// Les extensions d'un produit, réunies, avec le comportement du cœur pour ce qu'aucune ne fournit.
public struct RegistreMoteur: Sendable {
    private let sondes: [TypeDeService: TypeDeSonde]
    public let source: any SourceDeConfiguration
    public let magasin: any MagasinCooldown
    public let causes: [RegleCauseCommune]
    public let hoteSSHParDefaut: String?
    public let flotte: (@Sendable (TimeInterval) async -> Checks.FlotteDocker?)?
    public let redemarreur: (any RedemarreurAutomatique)?
    public let actionsConteneur: (any ActionsConteneur)?
    public let clesDeSecrets: [SecretKey]
    public let sourcesDeSecrets: [any SourceSecrets]
    public let connecteurs: [Connecteur]

    /// Réunit `extensions`. Deux modules qui inscrivent le même type, un type du cœur réinscrit, deux sources, deux
    /// magasins… sont des fautes de PROGRAMME (le produit lie deux fois la même chose) : arrêt au premier accès, avec la
    /// phrase, jamais un choix silencieux de l'un des deux.
    public init(_ extensions: [ExtensionMoteur]) {
        var sondes: [TypeDeService: TypeDeSonde] = [:]
        for s in extensions.flatMap(\.sondes) {
            precondition(!TypeDeService.duCoeur.contains(s.type), "Le type de sonde « \(s.type) » est celui du cœur : un module ne le réinscrit pas.")
            precondition(sondes[s.type] == nil, "Le type de sonde « \(s.type) » est inscrit deux fois.")
            sondes[s.type] = s
        }
        self.sondes = sondes
        func unSeul<T>(_ valeurs: [T], _ quoi: String) -> T? {
            precondition(valeurs.count <= 1, "\(valeurs.count) modules fournissent \(quoi) : un seul par produit.")
            return valeurs.first
        }
        self.source = unSeul(extensions.compactMap(\.sourceDeConfiguration), "la source de configuration")
            ?? SourceConfigurationLocale()
        self.magasin = unSeul(extensions.compactMap(\.magasinCooldown), "le magasin du cooldown")
            ?? MagasinCooldownEnMemoire()
        self.causes = extensions.flatMap(\.causesCommunes)
        self.hoteSSHParDefaut = unSeul(extensions.compactMap(\.hoteSSHParDefaut), "l'hôte SSH par défaut")
        self.flotte = unSeul(extensions.compactMap(\.flotte), "la corroboration par la flotte")
        self.redemarreur = unSeul(extensions.compactMap(\.redemarreurAutomatique), "le redémarrage automatique")
        self.actionsConteneur = unSeul(extensions.compactMap(\.actionsConteneur), "les gestes sur les conteneurs")
        self.clesDeSecrets = extensions.flatMap(\.clesDeSecrets)
        self.sourcesDeSecrets = extensions.flatMap(\.sourcesDeSecrets)
        self.connecteurs = extensions.flatMap(\.connecteurs)
    }

    /// Le registre du produit qui a lié le moteur (pour l'app privée, celui de son installation).
    public static let produit = RegistreMoteur(ProduitMoteur.extensions)

    public func sonde(_ type: TypeDeService) -> TypeDeSonde? { sondes[type] }

    /// Les types inscrits, triés (journal, épreuves).
    public var typesInscrits: [TypeDeService] { sondes.keys.sorted { $0.rawValue < $1.rawValue } }
}
