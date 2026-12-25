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
// (méthode + adresse + empreinte du corps), le texte de son bouton et chaque famille d'appareils qu'elle pilote, chaque lecture déclarée (de même), leurs
// en-têtes tels que le manifeste les écrit (un jeton par son nom), les bornes de leurs valeurs, le DÉFAUT de chaque réglage qu'elles
// citent, l'écoute d'un serveur. Ce qui n'en est pas une : le nom, les formes, la cadence, un réglage qu'aucune requête ne cite.
//
// V5 : la même liste est calculée par le SDK Rust (`dashboard_plugin::catalogue::capacites`, CLI `catalogue verifier`) ;
// les vecteurs d'or `plugin-sdk/vecteurs/capacites.json` tiennent les deux à l'identique, octet pour octet.

import Foundation

public struct CapacitesPlugin: Equatable, Sendable {
    /// Triées, sans doublon : deux manifestes qui demandent la même chose ont la même liste, quel que soit leur ordre.
    public let elements: [String]

    public init(elements: [String]) {
        self.elements = Self.trier(Set(elements.map { TexteExact($0) }))
    }

    public static func == (a: Self, b: Self) -> Bool { a.elements.map { TexteExact($0) } == b.elements.map { TexteExact($0) } }

    private static func trier(_ e: Set<TexteExact>) -> [String] { e.sorted().map(\.texte) }

    // MARK: Le format des capacités notées

    /// Le format de la liste que calcule `init(manifeste:)`, noté dans chaque approbation (`EnregistrementPlugin.formatCapacites`).
    /// 1 : la V1.9 (transport, actions, jetons, commandes, écoute). 2 : la V5 y ajoute les sortes de `sortesNeesEnV5`. 3 : les
    /// lectures déclarées (`lecture:`) et les familles pilotées (`pilote:`). 4 : le corps d'une commande (`commande:… sha256:`) et ce
    /// que notent `sortesNeesAvecLesCorps` ; avant, deux commandes de même adresse passaient pour la même, quoi qu'elles envoient.
    public static let formatCourant = 4

    /// Le premier format dont l'écran d'approbation MONTRAIT les lectures déclarées. Une app plus ancienne ignorait ce champ
    /// (« champ inconnu ») : un plugin qui le portait déjà a pu être approuvé sans que personne le lise. Son accord ne vaut pas
    /// pour elles (`EvaluationApprobation`). Les `domaines` n'ont pas ce trou : l'ancienne app refusait `{element.entite}`.
    public static let formatDesLectures = 3

    /// Les sortes d'élément que le format 1 ne savait pas noter. Un accord au format 1 ne les a jamais, même quand le plugin
    /// les avait déjà : leur absence n'y prouve rien.
    public static let sortesNeesEnV5 = ["remplit:", "lit:point:", "commande:point:", "connecteur:", "connexion:"]

    /// Les sortes nées au format 4, avec le corps d'une commande : le défaut des réglages cités, les en-têtes, les bornes, le bouton.
    static let sortesNeesAvecLesCorps = ["defaut:", "entete:", "borne:", "libelle:"]

    /// Les ajouts qu'on peut DIRE « ajoutés depuis ton accord » (en rouge), pour un accord noté au format `formatAccord` avec les
    /// capacités `notees`.
    ///
    /// Un message de sécurité ne doit pas accuser un plugin d'une capacité que l'accord ne savait pas noter : les sortes nées en
    /// V5 (format 1), les lectures déclarées (formats 1 et 2), le corps d'une commande que l'accord connaît déjà, les défauts, les
    /// en-têtes et les bornes (formats 1 à 3)
    /// se taisent ici ; elles restent dans la liste complète de ce que le plugin pourra faire. Une famille pilotée, elle, se dit
    /// toujours : l'ancienne app refusait `{element.entite}`, elle n'a donc pas pu être là. Ce filtre ne touche QUE ce qui est
    /// dit : l'évolution elle-même (`evolution(depuis:)`) les compte toujours, et reste une hausse, donc une approbation
    /// complète (dans le doute, on relit tout).
    public static func ajoutsDicibles(_ ajouts: [String], depuis notees: [String], formatAccord: Int) -> [String] {
        ajouts.filter { e in
            if formatAccord < 2, sortesNeesEnV5.contains(where: { e.hasPrefix($0) }) { return false }
            if formatAccord < formatDesLectures, e.hasPrefix("lecture:") { return false }
            if formatAccord < formatDesCorps, sortesNeesAvecLesCorps.contains(where: { e.hasPrefix($0) }) { return false }
            if formatAccord < formatDesCorps, let sansCorps = commandeSansCorps(e), notees.contains(sansCorps) { return false }
            return true
        }
    }

    /// Le premier format qui note le corps d'une commande.
    static let formatDesCorps = 4

    /// `commande:id POST adresse sha256:…` telle qu'un format d'avant l'écrivait, sans l'empreinte. `nil` : ce n'est pas une
    /// commande à corps. (Une adresse ne porte pas d'espace.)
    private static func commandeSansCorps(_ e: String) -> String? {
        guard e.hasPrefix("commande:"), !e.hasPrefix("commande:point:"), let r = e.range(of: " sha256:", options: .backwards) else { return nil }
        return String(e[..<r.lowerBound])
    }

    /// La même liste, telle que le format 3 l'aurait notée.
    private var auFormat3: CapacitesPlugin {
        CapacitesPlugin(elements: elements.filter { e in !Self.sortesNeesAvecLesCorps.contains { e.hasPrefix($0) } }
            .map { Self.commandeSansCorps($0) ?? $0 })
    }

    /// Les capacités à noter à la place de celles d'un accord d'un format d'avant, pour un manifeste INCHANGÉ depuis cet accord.
    /// `nil` : rien à relever. C'est le cas d'un accord déjà au format courant, et de celui qui ignorait autre chose que ce qui est né au format 4
    /// (un format 1 face à un connecteur) : relever le ferait passer pour approuvé ce que l'accord ne nommait pas.
    static func releve(_ notees: [String]?, format: Int, manifeste: ManifestePlugin) -> [String]? {
        guard format < formatCourant, let notees else { return nil }
        let actuelles = CapacitesPlugin(manifeste: manifeste)
        return actuelles.auFormat3 == CapacitesPlugin(elements: notees) ? actuelles.elements : nil
    }

    public init(manifeste m: ManifestePlugin) {
        var e: [String] = []
        // Le transport tel que le manifeste l'écrit (`{dossier}` non résolu) : un plugin déplacé d'un Mac à l'autre
        // garde les mêmes capacités.
        switch m.transport {
        case .exec(let argv): e.append("lance:\(argv.first ?? "")")
        case .http(let url):
            e.append("lit:\(url)")
            e += Self.deLaRequete("transport", url: url, corps: nil, entetes: m.entetes, m)
        case .file(let chemin): e.append("lit:fichier:\(chemin)")
        case .wasm(let module, let hotes):
            // Le code tourne dans la boîte : ce qu'il peut atteindre, ce sont les sites déclarés, et le site que la personne
            // choisit pour chaque réglage d'adresse (un réglage d'adresse de plus est un site de plus à relire).
            e.append("boite:\(module)")
            e += Self.deLaRequete("transport", url: "", corps: nil, entetes: m.entetes, m)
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
        for c in m.commandes {
            // Son corps aussi est ce que la personne approuve : un corps qui change est une capacité qui change.
            e.append("commande:\(c.id) \(c.methode.rawValue) \(c.url)" + (c.empreinteDuCorps.map { " sha256:\($0)" } ?? ""))
            // Le texte du bouton aussi : « Portail » devenu « Lampe du salon » ouvrirait le portail avec un accord inchangé.
            e.append("libelle:\(c.id) \(c.libelle)")
            e += Self.deLaRequete("commande:\(c.id)", url: c.url, corps: c.corps, entetes: c.entetes, m)
            for (nom, p) in c.parametres {
                e.append((["borne:\(c.id):\(nom)", p.type.rawValue] + [p.minimum, p.maximum, p.pas].map(Self.ecrire)).joined(separator: " "))
            }
            // Une famille de plus, sur une commande déjà approuvée, est un pouvoir de plus : chacune est une capacité.
            for d in c.domaines { e.append("pilote:\(c.id):\(d.rawValue)") }
        }
        // Une lecture part sans toucher : son adresse ET son contenu sont ce que la personne approuve.
        for l in m.lectures {
            e.append("lecture:\(l.id) \(l.methode.rawValue) \(l.url)" + (l.empreinteDuCorps.map { " sha256:\($0)" } ?? ""))
            e += Self.deLaRequete("lecture:\(l.id)", url: l.url, corps: nil, entetes: l.entetes, m)
        }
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

    /// Ce qu'une requête envoie sans que son adresse ni son corps ne le disent : le défaut de chaque réglage qu'elle cite, et chacun
    /// de ses en-têtes tel que le manifeste l'écrit (un jeton y est cité par son nom, sa valeur n'y est pas).
    private static func deLaRequete(_ qui: String, url: String, corps: CorpsCommande?, entetes: [String: String], _ m: ManifestePlugin) -> [String] {
        reglagesAuDefautCites(url: url, corps: corps, entetes: entetes, m).map { "defaut:\($0.cle) \($0.valeur)" }
            + entetes.map { "entete:\(qui) \($0.key): \($0.value)" }
    }

    /// Les réglages qu'une requête cite et dont le manifeste donne un défaut. Un champ laissé vide suit le défaut du manifeste du
    /// JOUR : « light.salon » devenu « switch.portail » ouvrirait le portail sous le même bouton. L'écran d'accord montre la même
    /// liste. `valeur` : la forme canonique (un texte entre guillemets), un nombre sans exposant.
    public static func reglagesAuDefautCites(url: String, corps: CorpsCommande?, entetes: [String: String],
                                             _ m: ManifestePlugin) -> [(cle: String, libelle: String, valeur: String)] {
        let dansLUrl = Set(GabaritPlugin.cles(dans: url))
        return m.reglages.compactMap { r in
            guard let defaut = r.defaut else { return nil }
            let gabarit = SecretPlugin.MorceauModele.reglage(r.cle)
            guard dansLUrl.contains(r.cle) || corps?.cite(gabarit) == true
                    || entetes.values.contains(where: { CorpsCommande.texte($0).cite(gabarit) }) else { return nil }
            let valeur = switch defaut {
            case .texte(let s): JSONCanonique.ecrire(.texte(s))
            case .booleen(let b): JSONCanonique.ecrire(.booleen(b))
            case .nombre(let n): ecrire(n)
            }
            return (r.cle, r.libelle, valeur)
        }
    }

    /// Un nombre en chiffres, sans exposant : Swift écrit « 1e-07 », Rust « 0.0000001 », et la liste doit être la même à l'octet.
    static func ecrire(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        // Les chiffres significatifs les plus courts (les mêmes dans les deux langages), puis la virgule à sa place.
        let morceaux = "\(n.magnitude)".split(separator: "e"), mantisse = morceaux[0].split(separator: ".")
        var chiffres = mantisse.joined(), virgule = mantisse[0].count + (morceaux.count > 1 ? Int(morceaux[1]) ?? 0 : 0)
        while chiffres.hasSuffix("0") { chiffres.removeLast() }
        while chiffres.hasPrefix("0") { chiffres.removeFirst(); virgule -= 1 }
        let signe = n < 0 ? "-" : ""
        if virgule <= 0 { return signe + "0." + String(repeating: "0", count: -virgule) + chiffres }
        if virgule >= chiffres.count { return signe + chiffres + String(repeating: "0", count: virgule - chiffres.count) }
        return signe + chiffres.prefix(virgule) + "." + chiffres.dropFirst(virgule)
    }

    /// Une capacité dite en mots, pour la personne (galerie du catalogue, diff de l'approbation). Le texte vient en partie
    /// du manifeste : l'appelant l'assainit (`TextePlugin.assainir`) avant de le montrer, comme tout ce qui vient d'un plugin.
    /// Un élément qu'aucune règle ne reconnaît se dit tel quel : jamais caché.
    ///
    /// Aucune accolade : `{reglage.serveur.origine}/api` est une notation de manifeste, pas une phrase. La requête exacte reste dans le
    /// détail technique (`PlanApprobationPlugin.requete`).
    public static func phrase(_ element: String) -> String {
        func apres(_ prefixe: String) -> String? { element.hasPrefix(prefixe) ? String(element.dropFirst(prefixe.count)) : nil }
        if let p = apres("lance:") { return L("Lancer le programme \(p)") }
        if let p = apres("lit:fichier:") { return L("Lire le fichier \(p)") }
        if let p = apres("lit:site:") { return L("Lire le site \(p)") }
        if let p = apres("lit:adresse:") { return L("Lire l'adresse que tu choisis (réglage « \(p) »)") }
        if let p = apres("lit:point:") {
            return p.hasPrefix("musique.") ? L("Lire la musique en cours (\(p))") : L("Lire le point \(p)")
        }
        if let p = apres("lit:") { return L("Lire \(enMots(p))") }
        if let p = apres("boite:") { return L("Faire tourner le module \(p) dans la boîte") }
        if let p = apres("ouvre:app:") { return L("Ouvrir l'application \(p)") }
        if let p = apres("ouvre:") { return L("Ouvrir les adresses \(p)") }
        if let p = apres("jeton:"), let fleche = p.range(of: "->") {
            let nom = p[..<fleche.lowerBound], vers = String(p[fleche.upperBound...])
            if let cle = vers.hasPrefix(SecretPlugin.prefixeAdresse) ? String(vers.dropFirst(SecretPlugin.prefixeAdresse.count)) : nil {
                return L("Envoyer le jeton « \(nom) » à l'adresse que tu choisis (réglage « \(cle) »)")
            }
            return L("Envoyer le jeton « \(nom) » à \(vers)")
        }
        if let p = apres("commande:point:") {
            return p.hasPrefix("musique.") ? L("Commander la musique : lecture, pause, morceau suivant (\(p))") : L("Commander le point \(p)")
        }
        if let p = apres("commande:") {
            let m = p.split(separator: " ").map(String.init)
            if m.count == 4 { return L("Envoyer la commande « \(m[0]) » : \(m[1]) \(enMots(m[2])) (contenu \(m[3].dropFirst("sha256:".count).prefix(8)))") }
            if m.count == 3 { return L("Envoyer la commande « \(m[0]) » : \(m[1]) \(enMots(m[2]))") }
            return L("Envoyer la commande \(p)")
        }
        if let p = apres("pilote:") {
            let morceaux = p.split(separator: ":", maxSplits: 1).map(String.init)
            if morceaux.count == 2 {
                let famille = DomaineCommande(rawValue: morceaux[1])?.famille ?? morceaux[1]
                return L("Piloter n'importe quel appareil de la famille « \(famille) » (commande « \(morceaux[0]) »)")
            }
        }
        if let p = apres("lecture:") {
            let m = p.split(separator: " ").map(String.init)
            if m.count == 4 { return L("Lire \(enMots(m[2])) (demande \(m[1]), contenu fixe \(m[3].dropFirst("sha256:".count).prefix(8)))") }
            if m.count == 3 { return L("Lire \(enMots(m[2])) (demande \(m[1]))") }
        }
        if let p = apres("defaut:"), let i = p.firstIndex(of: " ") {
            return L("Envoyer \(p[p.index(after: i)...]) quand le réglage « \(p[..<i]) » est laissé vide")
        }
        if let p = apres("libelle:"), let i = p.firstIndex(of: " ") {
            return L("Écrire « \(p[p.index(after: i)...]) » sur le bouton de la commande « \(p[..<i]) »")
        }
        if let p = apres("borne:") {
            let m = p.split(separator: " ").map(String.init), ou = m[0].split(separator: ":").map(String.init)
            if m.count == 5, ou.count == 2 { return L("Régler « \(ou[1]) » de \(m[2]) à \(m[3]), par pas de \(m[4]) (commande « \(ou[0]) »)") }
        }
        if let p = apres("entete:"), let i = p.firstIndex(of: " ") {
            let qui = p[..<i].split(separator: ":").map(String.init), entete = enMots(String(p[p.index(after: i)...]))
            switch (qui.first, qui.count) {
            case ("commande", 2): return L("Ajouter à la commande « \(qui[1]) » l'en-tête \(entete)")
            case ("lecture", 2): return L("Ajouter à la lecture « \(qui[1]) » l'en-tête \(entete)")
            case ("transport", 1): return L("Ajouter à ses lectures l'en-tête \(entete)")
            default: break
            }
        }
        if let p = apres("ecoute:") { return L("Écouter un serveur en continu (\(p))") }
        if let p = apres("remplit:") {
            return p.hasPrefix("musique.") ? L("Fournir une source de musique (\(p))") : L("Remplir le point \(p)")
        }
        if let p = apres("connecteur:") { return L("Utiliser ton compte « \(p) » de Connexions") }
        if let p = apres("connexion:") {
            let morceaux = p.split(separator: ":", maxSplits: 2).map(String.init)
            if morceaux.count == 3 {
                let (nom, sorte, valeur) = (morceaux[0], morceaux[1], morceaux[2])
                switch sorte {
                case "autorisation": return L("Te faire connecter, pour « \(nom) », sur \(valeur)")
                case "jeton": return L("Échanger les jetons de « \(nom) » avec \(valeur)")
                case "client": return L("Se présenter, pour « \(nom) », comme l'application « \(valeur) »")
                case "portee": return L("Demander l'accès « \(valeur) » pour « \(nom) »")
                default: break
                }
            }
        }
        return element
    }

    /// Une adresse ou un en-tête du manifeste, sans ses accolades : « /api/tout à l'adresse que tu choisis ». Seules les formes du contrat
    /// (`{reglage.…}`, `{secret.…}`, `{element.…}`) se traduisent ; le reste se lit tel quel.
    static func enMots(_ s: String) -> String {
        var s = s
        // En tête : le site est celui que la personne donnera. Le chemin d'abord, il dit ce qui est demandé là.
        if let r = s.range(of: #"^(https?://)?\{reglage\.[^{}]+\}"#, options: .regularExpression) {
            let chemin = String(s[r.upperBound...])
            s = chemin.isEmpty ? L("l'adresse que tu choisis") : L("\(chemin) à l'adresse que tu choisis")
        }
        for (forme, mots) in [("reglage", { (n: String) in L("(ton réglage « \(n) »)") }), ("secret", { L("(ta clé « \($0) »)") }),
                              ("element", { _ in L("(l'appareil touché)") })] as [(String, (String) -> String)] {
            while let r = s.range(of: "\\{\(forme)\\.[^{}]+\\}", options: .regularExpression) {
                s.replaceSubrange(r, with: mots(String(s[r].dropFirst(forme.count + 2).dropLast())))
            }
        }
        return s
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
        let a = Set(avant.elements.map { TexteExact($0) }), c = Set(elements.map { TexteExact($0) })
        let ajouts = Self.trier(c.subtracting(a)), retirees = Self.trier(a.subtracting(c))
        if !ajouts.isEmpty { return .enHausse(ajouts: ajouts) }
        if !retirees.isEmpty { return .enBaisse(retirees: retirees) }
        return .egales
    }
}
