// FiltreActionsPlugin.swift
//
// Une réponse de plugin peut DEMANDER d'ouvrir une adresse ou une application ; elle ne peut jamais l'obtenir
// d'elle-même. Une action n'est ouverte que si, ensemble :
//
//  1. le plugin est APPROUVÉ (et non suspendu, refusé ou coupé) ;
//  2. le MANIFESTE — dont l'empreinte a été approuvée — la déclare : le type, le schéma et le site pour une
//     adresse, l'identifiant de paquet pour une application ;
//  3. l'adresse est lue sans ambiguïté : l'analyseur étroit d'`AdressePlugin` ET `URLComponents`/`URL`, celui
//     qui ouvrira vraiment, doivent s'accorder sur le schéma, le site et l'absence d'identifiant. Sinon refus.
//
// `file:` est refusé quel que soit le manifeste : il ouvrirait n'importe quel fichier du Mac. Fonction PURE,
// partagée avec le SDK Rust par `plugin-sdk/vecteurs/filtre-actions.json` (mêmes codes de refus).
//
// Aucun port n'est déclaré dans un manifeste : le site est l'unité de confiance (la personne approuve
// « ouvrir des adresses de 192.0.2.1 »), le port ne change pas de qui on parle.

import Foundation

public enum CodeRefusAction: String, Sendable, CaseIterable {
    case schemaInterdit = "schema_interdit"
    case urlInvalide = "url_invalide"
    case actionNonDeclaree = "action_non_declaree"
    case schemaHorsManifeste = "schema_hors_manifeste"
    case hoteHorsManifeste = "hote_hors_manifeste"
    case urlAmbigue = "url_ambigue"
    case appInvalide = "app_invalide"
    case appHorsManifeste = "app_hors_manifeste"
    /// Le manifeste ne déclare aucune commande de cet identifiant.
    case commandeHorsManifeste = "commande_hors_manifeste"
    /// La commande pilote l'élément touché, et un simple bouton n'en montre aucun.
    case commandeSurElement = "commande_sur_element"
    /// Propre à l'application (l'état d'approbation n'existe pas dans le SDK) : jamais dans les vecteurs d'or.
    case pluginNonApprouve = "plugin_non_approuve"
}

public struct RefusAction: Error, Equatable, Sendable {
    public let code: CodeRefusAction
    public let detail: String?

    init(_ code: CodeRefusAction, _ detail: String? = nil) { self.code = code; self.detail = detail }

    /// Le refus de l'application quand le plugin n'est pas (ou plus) approuvé : l'état d'approbation n'est pas
    /// dans le filtre partagé avec le SDK, c'est l'hôte qui le dit.
    public static let pluginNonApprouve = RefusAction(.pluginNonApprouve)

    /// La phrase dite à la personne. Le détail est du texte du plugin, borné et sans retour à la ligne.
    public var phrase: String {
        let d = detail.map { " (« \($0) »)" } ?? ""
        switch code {
        case .schemaInterdit: return "Ce type d'adresse n'est jamais ouvert par un plugin\(d)."
        case .urlInvalide: return "L'adresse demandée n'est pas lisible sans ambiguïté\(d)."
        case .actionNonDeclaree: return "Le manifeste du plugin ne déclare pas ce genre d'action."
        case .schemaHorsManifeste: return "Le manifeste du plugin n'autorise pas ce type d'adresse\(d)."
        case .hoteHorsManifeste: return "Le manifeste du plugin n'autorise pas ce site\(d)."
        case .urlAmbigue: return "L'adresse est lue différemment par le système : elle n'est pas ouverte\(d)."
        case .appInvalide: return "L'identifiant d'application demandé n'est pas valable\(d)."
        case .appHorsManifeste: return "Le manifeste du plugin n'autorise pas cette application\(d)."
        case .commandeHorsManifeste: return "Le manifeste du plugin ne déclare pas cette commande\(d)."
        case .commandeSurElement: return "Cette commande pilote l'appareil touché, et ce bouton n'en montre aucun\(d)."
        case .pluginNonApprouve: return "Ce plugin n'est pas approuvé : aucune de ses actions n'est ouverte."
        }
    }
}

/// Ce que l'hôte peut ouvrir, une fois le filtre passé.
public enum OuvertureAutorisee: Equatable, Sendable {
    case url(String)
    case app(id: String)
    /// Une commande du manifeste, par identifiant : l'hôte l'exécute au toucher.
    case commande(id: String)
    /// Un geste à la musique en cours (le manifeste COMMANDE `musique.source@1`) : l'hôte le passe à la source choisie.
    case musique(CommandeMusique)

    /// L'arbre canonique des vecteurs d'or.
    public var normalise: [String: Any] {
        switch self {
        case .url(let u): ["type": "url", "url": u]
        case .app(let id): ["type": "app", "id": id]
        case .commande(let id): ["type": "commande", "id": id]
        case .musique(let g): ["type": "musique", "geste": g.nomContrat]
        }
    }
}

public enum FiltreActionsPlugin {

    /// Le filtre complet : approbation, puis manifeste, puis lecture de l'adresse.
    public static func evaluer(_ action: ActionDemandee, manifeste: ManifestePlugin,
                               etat: EtatApprobation) throws(RefusAction) -> OuvertureAutorisee {
        guard etat.lancable else { throw RefusAction(.pluginNonApprouve) }
        return try evaluer(action, autorisees: manifeste.actionsAutorisees, commandes: manifeste.commandes,
                           points: manifeste.points)
    }

    /// Le filtre sans l'état d'approbation : c'est la partie partagée avec le SDK Rust. `commandes` et `points` sont les
    /// champs du même nom du manifeste : une commande n'est accordée que si le manifeste la déclare, un geste de musique
    /// que s'il COMMANDE `musique.source@1` (le lire ne suffit pas, en être la source non plus). SANS valeur par
    /// défaut : un appelant qui les oublie refuserait tout, ou pire croirait les avoir jugés.
    public static func evaluer(_ action: ActionDemandee, autorisees: [ActionAutorisee],
                               commandes: [CommandePlugin], points: PointsPlugin) throws(RefusAction) -> OuvertureAutorisee {
        switch action {
        case .url(_, let brut): return .url(try evaluerURL(brut, autorisees: autorisees))
        case .app(_, let id): return .app(id: try evaluerApp(id, autorisees: autorisees))
        case .commande(let id): return .commande(id: try evaluerCommande(id, commandes: commandes))
        case .musique(let g):
            guard points.commande(PointsPlugin.musiqueSource) else { throw RefusAction(.actionNonDeclaree) }
            return .musique(g)
        }
    }

    // MARK: Commandes

    private static func evaluerCommande(_ id: String, commandes: [CommandePlugin]) throws(RefusAction) -> String {
        guard !commandes.isEmpty else { throw RefusAction(.actionNonDeclaree) }
        guard let commande = commandes.first(where: { $0.id == id }) else { throw RefusAction(.commandeHorsManifeste, extrait(id)) }
        // Un bouton d'action n'est pas un élément affiché : il n'a pas d'entité à envoyer. Seuls les éléments riches pilotent.
        guard !commande.surElement else { throw RefusAction(.commandeSurElement, extrait(id)) }
        return id
    }

    /// Le geste d'un élément RICHE affiché : même jugement qu'un bouton (approbation, commande du manifeste), sauf qu'il peut
    /// citer une commande sur l'élément touché. L'entité elle-même se juge à l'envoi (`ExecutionCommandePlugin.preparer`).
    public static func evaluerGeste(commande id: String, manifeste: ManifestePlugin,
                                    etat: EtatApprobation) throws(RefusAction) -> CommandePlugin {
        guard etat.lancable else { throw RefusAction(.pluginNonApprouve) }
        guard !manifeste.commandes.isEmpty else { throw RefusAction(.actionNonDeclaree) }
        guard let c = manifeste.commandes.first(where: { $0.id == id }) else { throw RefusAction(.commandeHorsManifeste, extrait(id)) }
        return c
    }

    // MARK: Adresses

    private static func evaluerURL(_ brut: String, autorisees: [ActionAutorisee]) throws(RefusAction) -> String {
        // 1. `file:` & co. d'abord, sur le schéma APPARENT : « file:///etc/hosts » n'a pas de site, l'analyseur
        //    étroit le refuserait pour une autre raison, et la phrase serait trompeuse.
        if let apparent = schemaApparent(brut), AdressePlugin.schemasInterdits.contains(apparent) {
            throw RefusAction(.schemaInterdit, apparent)
        }
        guard let adresse = AdressePlugin.analyser(brut) else {
            throw RefusAction(.urlInvalide, extrait(brut))
        }
        // 2. Le manifeste : au moins une déclaration d'adresses, dont une avec ce schéma, et parmi celles-là
        //    une avec ce site.
        let declarations = autorisees.compactMap { a -> (schemas: [String], hotes: [String])? in
            if case .url(let s, let h) = a { return (s, h) } else { return nil }
        }
        guard !declarations.isEmpty else { throw RefusAction(.actionNonDeclaree) }
        let memeSchema = declarations.filter { $0.schemas.contains(adresse.schema) }
        guard !memeSchema.isEmpty else { throw RefusAction(.schemaHorsManifeste, adresse.schema) }
        guard memeSchema.contains(where: { d in d.hotes.contains { AdressePlugin.correspond(hote: adresse.hote, motif: $0) } }) else {
            throw RefusAction(.hoteHorsManifeste, adresse.hote)
        }
        // 3. Le second avis : celui qui ouvrira.
        guard systemeLitPareil(brut, adresse) else { throw RefusAction(.urlAmbigue, extrait(brut)) }
        return brut
    }

    /// Le schéma écrit avant le premier « : », en minuscules ASCII, s'il a la forme d'un schéma.
    static func schemaApparent(_ brut: String) -> String? {
        guard let i = brut.unicodeScalars.firstIndex(of: ":") else { return nil }
        let candidat = AdressePlugin.minusculesASCII(String(brut.unicodeScalars[..<i]))
        return AdressePlugin.schemaValide(candidat) ? candidat : nil
    }

    /// `URLComponents` et `URL` — ce que `NSWorkspace.open` utilisera — lisent-ils le même schéma, le même
    /// site, le même port, et aucun identifiant ?
    static func systemeLitPareil(_ brut: String, _ adresse: AdressePlugin) -> Bool {
        guard let c = URLComponents(string: brut),
              c.scheme.map(AdressePlugin.minusculesASCII) == adresse.schema,
              c.host.map(AdressePlugin.minusculesASCII) == adresse.hote,
              c.user == nil, c.password == nil,
              c.port == adresse.port,
              let u = URL(string: brut),
              u.scheme.map(AdressePlugin.minusculesASCII) == adresse.schema,
              u.host.map(AdressePlugin.minusculesASCII) == adresse.hote,
              u.user == nil, u.password == nil,
              u.port == adresse.port else { return false }
        return true
    }

    // MARK: Applications

    private static func evaluerApp(_ id: String, autorisees: [ActionAutorisee]) throws(RefusAction) -> String {
        guard AdressePlugin.identifiantApplicationValide(id) else { throw RefusAction(.appInvalide, extrait(id)) }
        let declarations = autorisees.compactMap { a -> [String]? in
            if case .app(let ids) = a { return ids } else { return nil }
        }
        guard !declarations.isEmpty else { throw RefusAction(.actionNonDeclaree) }
        guard declarations.contains(where: { $0.contains(id) }) else { throw RefusAction(.appHorsManifeste, id) }
        return id
    }

    /// Un morceau de ce que le plugin a écrit, pour la phrase : borné, sans retour à la ligne.
    private static func extrait(_ s: String) -> String {
        TextePlugin.assainir(s, max: 60)
    }
}
