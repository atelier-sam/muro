// CapacitesPlugin.swift
//
// CE QU'UN MANIFESTE DEMANDE DE POUVOIR FAIRE, en une liste de phrases courtes, triée, comparable (PLAN §1.9, D-V5).
// Préparation du catalogue V5, sans le construire : rien ici ne télécharge, ne propose ni n'autorise. L'approbation
// reste le seul geste qui autorise, et elle garde empreinte + version (`EnregistrementPlugin`).
//
// Pourquoi une liste et pas l'empreinte : l'empreinte dit « quelque chose a changé » (un espace suffit). Le catalogue
// aura besoin de distinguer « l'auteur a corrigé une faute » de « l'auteur demande un site de plus ». Cette liste est
// la comparaison, écrite à côté de l'approbation pour qu'on puisse la faire plus tard sans relire un vieux manifeste.
//
// Ce qui compte comme une capacité : le programme lancé, l'adresse ou le fichier lu, chaque adresse ou application que
// le plugin peut demander d'ouvrir, chaque jeton avec chacun des sites vers lesquels il part, chaque commande
// (méthode + adresse), l'écoute d'un serveur. Ce qui n'en est pas une : le nom, les formes, la cadence, les réglages,
// les en-têtes (la valeur d'un jeton ne part que vers ses sites, déjà dits par le jeton).
//
// V5 : la même liste est calculée par le SDK Rust (`dashboard_plugin::catalogue::capacites`, CLI `catalogue verifier`) ;
// les vecteurs d'or `plugin-sdk/vecteurs/capacites.json` tiennent les deux à l'identique, octet pour octet.

import Foundation

public struct CapacitesPlugin: Equatable, Sendable {
    /// Triées, sans doublon : deux manifestes qui demandent la même chose ont la même liste, quel que soit leur ordre.
    public let elements: [String]

    public init(elements: [String]) {
        self.elements = Array(Set(elements)).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    // MARK: Le format des capacités notées

    /// Le format de la liste que calcule `init(manifeste:)`, noté dans chaque approbation (`EnregistrementPlugin.formatCapacites`).
    /// 1 : la V1.9 (transport, actions, jetons, commandes, écoute). 2 : la V5 y ajoute les sortes de `sortesNeesEnV5`.
    public static let formatCourant = 2

    /// Les sortes d'élément que le format 1 ne savait pas noter. Un accord au format 1 ne les a jamais, même quand le plugin
    /// les avait déjà : leur absence n'y prouve rien.
    public static let sortesNeesEnV5 = ["remplit:", "lit:point:", "commande:point:", "connecteur:", "connexion:"]

    /// Les ajouts qu'on peut DIRE « ajoutés depuis ton accord » (en rouge), pour un accord noté au format `formatAccord`.
    ///
    /// Un message de sécurité ne doit pas accuser un plugin d'une capacité que l'accord ne savait pas noter : au format 1, les
    /// sortes nées en V5 se taisent ici (elles restent dans la liste complète de ce que le plugin pourra faire). Ce filtre ne
    /// touche QUE ce qui est dit : l'évolution elle-même (`evolution(depuis:)`) les compte toujours, si bien qu'un accord au
    /// format 1 face à l'une d'elles reste une hausse, donc une approbation complète (dans le doute, on relit tout).
    public static func ajoutsDicibles(_ ajouts: [String], formatAccord: Int) -> [String] {
        guard formatAccord < 2 else { return ajouts }
        return ajouts.filter { e in !sortesNeesEnV5.contains { e.hasPrefix($0) } }
    }

    public init(manifeste m: ManifestePlugin) {
        var e: [String] = []
        // Le transport tel que le manifeste l'écrit (`{dossier}` non résolu) : un plugin déplacé d'un Mac à l'autre
        // garde les mêmes capacités.
        switch m.transport {
        case .exec(let argv): e.append("lance:\(argv.first ?? "")")
        case .http(let url): e.append("lit:\(url)")
        case .file(let chemin): e.append("lit:fichier:\(chemin)")
        case .wasm(let module, let hotes):
            // Le code tourne dans la boîte : ce qu'il peut atteindre, ce sont les sites déclarés, et le site que la personne
            // choisit pour chaque réglage d'adresse (un réglage d'adresse de plus est un site de plus à relire).
            e.append("boite:\(module)")
            for h in hotes { e.append("lit:site:\(h)") }
            for r in m.reglages where r.type == .adresse { e.append("lit:adresse:\(r.cle)") }
        }
        for a in m.actionsAutorisees {
            switch a {
            case .url(let schemas, let hotes):
                for s in schemas { for h in hotes { e.append("ouvre:\(s)://\(h)") } }
            case .app(let ids):
                for i in ids { e.append("ouvre:app:\(i)") }
            }
        }
        for s in m.secrets {
            switch s.hotes {
            case .liste(let sites): for site in sites { e.append("jeton:\(s.nom)->\(site)") }
            case .adresse(let cle): e.append("jeton:\(s.nom)->adresse:\(cle)")
            }
        }
        for c in m.commandes { e.append("commande:\(c.id) \(c.methode.rawValue) \(c.url)") }
        if let a = m.abonnement {
            e.append("ecoute:\(a.type):\(a.hote.normalise):\(a.securise ? "wss" : "ws")")
        }
        // V5 (PLAN §2.4 : « un point rempli et une connexion déclarée font partie des capacités, diff en rouge en V5 »).
        // Le catalogue compare ces listes d'une version à l'autre : sans ces lignes, un plugin qui se mettrait à LIRE la
        // musique, à piloter ses gestes ou à demander une portée OAuth de plus passerait pour une mise à jour « égale ».
        for p in m.points.remplit { e.append("remplit:\(p)") }
        for p in m.points.lit { e.append("lit:point:\(p)") }
        for p in m.points.commande { e.append("commande:point:\(p)") }
        for c in m.connecteurs { e.append("connecteur:\(c)") }
        for s in m.secrets {
            guard let o = s.oauth2 else { continue }
            // Les deux adresses ENTIÈRES (une adresse de jeton qui change d'hôte enverrait le code ailleurs), l'application
            // qui demande, et chaque portée : une de plus est un accès de plus.
            e.append("connexion:\(s.nom):autorisation:\(o.autorisation)")
            e.append("connexion:\(s.nom):jeton:\(o.jeton)")
            e.append("connexion:\(s.nom):client:\(o.clientId)")
            for p in o.portees { e.append("connexion:\(s.nom):portee:\(p)") }
        }
        self.init(elements: e)
    }

    /// Une capacité dite en mots, pour la personne (galerie du catalogue, diff de l'approbation). Le texte vient en partie
    /// du manifeste : l'appelant l'assainit (`TextePlugin.assainir`) avant de le montrer, comme tout ce qui vient d'un plugin.
    /// Un élément qu'aucune règle ne reconnaît se dit tel quel : jamais caché.
    public static func phrase(_ element: String) -> String {
        func apres(_ prefixe: String) -> String? { element.hasPrefix(prefixe) ? String(element.dropFirst(prefixe.count)) : nil }
        if let p = apres("lance:") { return "Lancer le programme \(p)" }
        if let p = apres("lit:fichier:") { return "Lire le fichier \(p)" }
        if let p = apres("lit:site:") { return "Lire le site \(p)" }
        if let p = apres("lit:adresse:") { return "Lire l'adresse que tu choisis (réglage « \(p) »)" }
        if let p = apres("lit:point:") {
            return p.hasPrefix("musique.") ? "Lire la musique en cours (\(p))" : "Lire le point \(p)"
        }
        if let p = apres("lit:") { return "Lire \(p)" }
        if let p = apres("boite:") { return "Faire tourner le module \(p) dans la boîte" }
        if let p = apres("ouvre:app:") { return "Ouvrir l'application \(p)" }
        if let p = apres("ouvre:") { return "Ouvrir les adresses \(p)" }
        if let p = apres("jeton:"), let fleche = p.range(of: "->") {
            let nom = p[..<fleche.lowerBound], vers = String(p[fleche.upperBound...])
            if let cle = vers.hasPrefix(SecretPlugin.prefixeAdresse) ? String(vers.dropFirst(SecretPlugin.prefixeAdresse.count)) : nil {
                return "Envoyer le jeton « \(nom) » à l'adresse que tu choisis (réglage « \(cle) »)"
            }
            return "Envoyer le jeton « \(nom) » à \(vers)"
        }
        if let p = apres("commande:point:") {
            return p.hasPrefix("musique.") ? "Commander la musique : lecture, pause, morceau suivant (\(p))" : "Commander le point \(p)"
        }
        if let p = apres("commande:") {
            let morceaux = p.split(separator: " ", maxSplits: 1)
            if morceaux.count == 2 { return "Envoyer la commande « \(morceaux[0]) » : \(morceaux[1])" }
            return "Envoyer la commande \(p)"
        }
        if let p = apres("ecoute:") { return "Écouter un serveur en continu (\(p))" }
        if let p = apres("remplit:") {
            return p.hasPrefix("musique.") ? "Fournir une source de musique (\(p))" : "Remplir le point \(p)"
        }
        if let p = apres("connecteur:") { return "Utiliser ton compte « \(p) » de Connexions" }
        if let p = apres("connexion:") {
            let morceaux = p.split(separator: ":", maxSplits: 2).map(String.init)
            if morceaux.count == 3 {
                let (nom, sorte, valeur) = (morceaux[0], morceaux[1], morceaux[2])
                switch sorte {
                case "autorisation": return "Te faire connecter, pour « \(nom) », sur \(valeur)"
                case "jeton": return "Échanger les jetons de « \(nom) » avec \(valeur)"
                case "client": return "Se présenter, pour « \(nom) », comme l'application « \(valeur) »"
                case "portee": return "Demander l'accès « \(valeur) » pour « \(nom) »"
                default: break
                }
            }
        }
        return element
    }

    /// Ce que devient la liste d'un plugin d'une version à la suivante.
    public enum Evolution: Equatable, Sendable {
        /// Exactement les mêmes capacités.
        case egales
        /// Au moins une capacité de plus (même si une autre a disparu) : ce que la personne doit relire.
        case enHausse(ajouts: [String])
        /// Rien de plus, au moins une de moins.
        case enBaisse(retirees: [String])
    }

    /// `avant` : ce que la personne a approuvé ; `self` : ce que demande le manifeste d'aujourd'hui.
    public func evolution(depuis avant: CapacitesPlugin) -> Evolution {
        let a = Set(avant.elements), c = Set(elements)
        let ajouts = c.subtracting(a).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        let retirees = a.subtracting(c).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        if !ajouts.isEmpty { return .enHausse(ajouts: ajouts) }
        if !retirees.isEmpty { return .enBaisse(retirees: retirees) }
        return .egales
    }
}
