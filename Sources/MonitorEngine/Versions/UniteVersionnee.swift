// UniteVersionnee.swift
//
// Ce qu'est une UNITÉ LIVRÉE du Dashboard et ce qu'on dit d'elle (PLAN §1.9, 23/11 : « chaque widget/plugin
// doit être versionné de toute manière ») : un widget natif (horloge, musique…), un plugin, un gabarit de musique, un
// thème. Chacune a UNE version SemVer 2.0 (`VersionSemVer`), et une SOURCE que les Réglages disent à côté.
//
// ⚠ Deux numéros qu'on ne mélange jamais :
//   - la version d'une UNITÉ : ce que son auteur a livré (`1.2.0`) ;
//   - la version du CONTRAT (`versionContratPlugin`, le `schema` d'un manifeste) : ce que l'hôte comprend.
// Un plugin en 1.0.0 peut parler le contrat 2 ; un contrat 3 ne change la version d'aucun plugin.

import Foundation

/// D'où vient une unité : la pastille que les Réglages montrent à côté de sa version.
public enum SourceUnite: String, Sendable, CaseIterable, Codable {
    /// Livrée avec l'application : son code est ici (`RegistreVersionsNatives`).
    case natif
    /// Un programme tiers, approuvé par la personne (`plugin.json`).
    case plugin
    /// Un gabarit de la musique, posé dans le dossier des gabarits.
    case gabarit
    /// Un thème posé dans le dossier des thèmes.
    case theme

    /// Le mot que la personne lit.
    public var libelle: String {
        switch self {
        case .natif: L("natif")
        case .plugin: L("plugin")
        case .gabarit: L("gabarit")
        case .theme: L("thème")
        }
    }
}

/// À QUI sert une unité native (23/11 : « La caisse, c'est un plugin comme tous les autres. Il n'est pas là
/// d'office. Si on publie notre solution, il ne faut pas que les gens puissent avoir accès à ça. »).
///
/// Le registre ne dit pas seulement ce qui existe, il dit ce qu'un Dashboard PUBLIÉ montrerait : une unité `publique`
/// est ce que tout le monde a (l'horloge, la météo, la musique, les rendez-vous d'un agenda iCal, la santé des services,
/// le thème Atelier) ; une unité `atelier` dépend de l'installation privée (sa caisse Square, son serveur, ses agents,
/// son gestionnaire de secrets…) et n'est jamais présentée comme livrée avec le Dashboard : les Réglages la rangent avec les plugins,
/// et aucune page commune ne la nomme (`GardePorteeReglagesTests`).
///
/// La valeur écrite dans le littéral est `public` / `atelier` ; le cas Swift s'appelle `publique` parce que `public`
/// est un mot du langage.
public enum PorteeUnite: String, Sendable, CaseIterable {
    case publique = "public"
    case atelier
}

/// Une unité NATIVE telle que le registre la porte : sa version, sa portée, et l'empreinte des sources qui la composent.
public struct UniteNative: Equatable, Sendable, Identifiable {
    /// Identifiant stable (`musique`, `meteo`…) : minuscules, chiffres et tirets.
    public let id: String
    /// Le nom que la personne lit (le même que celui du widget dans le mur : une seule table de titres).
    public let nom: String
    /// À qui elle sert : tout le monde (`publique`) ou l'installation de l'atelier seulement (`atelier`).
    public let portee: PorteeUnite
    /// D'où vient ce qu'une unité `atelier` branche (« Square », « Home Assistant »…) : la fiche dit « Square, installé par
    /// toi ». Obligatoire pour une unité `atelier`, absente pour une unité `publique` (le lecteur du registre le refuse
    /// autrement : une unité de l'atelier ne se range pas sans dire d'où elle vient).
    public let origine: String?
    /// Présente dès l'installation d'un Dashboard publié (`d_office`, demande relayée par le coordinateur, 23/11) : une chose DISTINCTE de
    /// la portée. Horloge, météo, musique, rendez-vous iCal, santé des services et thème Atelier sont d'office ; Maison est
    /// publique (Home Assistant est un produit répandu, pas l'atelier) mais n'est PAS d'office : un plugin officiel que
    /// l'on ajoute, et les Réglages montrent « Ajouter » au lieu de ses réglages tant qu'il ne l'est pas. Une unité `atelier`
    /// n'est jamais d'office, par construction : le lecteur du registre refuse le contraire.
    public let dOffice: Bool
    public let version: VersionSemVer
    /// Les fichiers qui COMPOSENT l'unité, tels que le registre les déclare : un fichier, ou un dossier (terminé par
    /// `/`) pris en profondeur. Chemins depuis la racine du dépôt.
    public let declare: [String]
    /// Chemin → sha256, pour chaque fichier développé de `declare`, tel qu'il était à la dernière montée.
    public let fichiers: [String: String]
    /// sha256 des lignes `chemin<TAB>sha`, triées par chemin : ce que la garde compare.
    public let empreinte: String

    public var source: SourceUnite { .natif }

    /// `portee` et `dOffice` n'ont PAS de valeur par défaut : décider à qui sert une unité, et si elle est là d'office, est un
    /// geste, pas un oubli.
    public init(id: String, nom: String, portee: PorteeUnite, origine: String? = nil, dOffice: Bool, version: VersionSemVer,
                declare: [String], fichiers: [String: String], empreinte: String) {
        self.id = id; self.nom = nom; self.portee = portee; self.origine = origine; self.dOffice = dOffice
        self.version = version
        self.declare = declare
        self.fichiers = fichiers; self.empreinte = empreinte
    }
}

/// Pourquoi le registre n'a pas pu être lu. Il est du CODE (un littéral compilé) : une erreur ici est une faute du
/// développeur, que `GardeVersionsNativesTests` attrape ; la phrase dit quoi corriger.
public enum ErreurRegistreVersions: Error, Equatable, Sendable {
    case illisible(String)
    case schemaInconnu(Int)
    case uniteInvalide(id: String, raison: String)
    case doublon(String)

    public var phrase: String {
        switch self {
        case .illisible(let r): "Le registre des versions est illisible : \(r)."
        case .schemaInconnu(let s): "Le registre des versions est en schéma \(s), ce code lit le schéma \(RegistreVersionsNatives.schema)."
        case .uniteInvalide(let id, let raison): "L'unité « \(id) » du registre des versions est invalide : \(raison)."
        case .doublon(let id): "L'unité « \(id) » est écrite deux fois dans le registre des versions."
        }
    }
}
