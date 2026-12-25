// ConnexionAbonnement.swift
//
// Ce que l'HÔTE fait d'un `abonnement` du manifeste AVANT d'ouvrir une connexion : trouver le site (écrit dans le manifeste, ou
// choisi par la personne pour cet exemplaire), former l'adresse WebSocket, et lire le jeton, dans cet ordre et pas autrement.
//
// POURQUOI ici et pas dans le plugin : le plugin ne tient jamais la connexion et ne voit jamais le jeton (V1 §1.2). L'hôte lit le
// jeton au trousseau À CHAQUE ouverture (jamais gardé en mémoire d'une connexion à l'autre : un jeton remplacé par la personne
// est pris à la reconnexion suivante), et seulement après avoir vérifié que le site est l'un de ceux que ce jeton nomme : le même
// contrôle que pour l'en-tête d'une requête `http` (`JetonsPlugin.entetes`), la même primitive de lecture.

import Foundation

/// Où une connexion d'abonnement s'ouvre : l'adresse WebSocket et le site (pour le juger).
public struct ConnexionAbonnement: Equatable, Sendable {
    public let url: URL
    public let site: HoteAutorise
}

extension JetonsPlugin {

    /// Le site de l'abonnement de CET exemplaire et l'adresse WebSocket qui en découle. Rien n'est lu au trousseau ici.
    public static func connexion(_ a: AbonnementPlugin, manifeste: ManifestePlugin,
                                 exemplaire: ExemplairePlugin) -> Result<ConnexionAbonnement, EchecJeton> {
        let site: HoteAutorise
        switch a.hote {
        case .site(let s):
            guard case .success(let analyse) = AdresseReglage.normaliser(s) else { return .failure(.adresseIllisible) }
            site = HoteAutorise(hote: analyse.hote, port: analyse.port)
        case .adresse(let cle):
            // Le réglage que la personne a rempli : même lecture que pour une requête (`ExemplairePlugin.adresse(choisiePour:)`).
            guard let r = manifeste.reglages.first(where: { $0.cle == cle }),
                  let choisie = exemplaire.adresse(choisiePour: r) else { return .failure(.adresseIllisible) }
            site = HoteAutorise(hote: choisie.site.hote, port: choisie.site.port)
        }
        guard let url = HomeAssistantProtocole.adresse(hote: site.ecriture, securise: chiffree(a, manifeste: manifeste, exemplaire: exemplaire)) else {
            return .failure(.adresseIllisible)
        }
        return .success(ConnexionAbonnement(url: url, site: site))
    }

    /// La connexion s'ouvre-t-elle en `wss` ? Quand le manifeste le demande, ou quand le jeton a été accordé en `https` : l'écoute
    /// porte le même jeton que les requêtes, elle ne peut pas redescendre en clair. Sans protocole connu (un manifeste d'avant
    /// `{reglage.cle.origine}`), `securise` décide seul, comme avant.
    private static func chiffree(_ a: AbonnementPlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin) -> Bool {
        if a.securise { return true }
        guard case .adresse = a.hote, let s = manifeste.secrets.first(where: { $0.nom == a.secret }) else { return false }
        return sites(de: s, exemplaire: exemplaire, manifeste: manifeste).contains { $0.protocole == .https }
    }

    /// Le refus d'un jeton pour cette connexion : hors de ses sites, ou sous un autre protocole que le sien. `nil` : il peut partir.
    private static func refus(du s: SecretPlugin, abonnement a: AbonnementPlugin, site: HoteAutorise, manifeste: ManifestePlugin,
                              exemplaire: ExemplairePlugin) -> EchecJeton? {
        guard let accorde = sites(de: s, exemplaire: exemplaire, manifeste: manifeste).first(where: { $0.hote == site }) else {
            return .jetonHorsSite(s.libelle, site.ecriture)
        }
        let protocole: ProtocoleAdresse = chiffree(a, manifeste: manifeste, exemplaire: exemplaire) ? .https : .http
        guard accorde.couvre(site, protocole: protocole) else {
            return .jetonAutreProtocole(s.libelle, demande: protocole.rawValue, accorde: accorde.protocole?.rawValue ?? "")
        }
        return nil
    }

    /// Le jeton de l'abonnement, lu au trousseau APRÈS avoir vérifié que `site` est l'un des sites de ce jeton. Un jeton absent,
    /// illisible ou hors site : l'échec dit lequel (jamais la valeur), la connexion ne s'ouvre pas.
    public func jeton(abonnement a: AbonnementPlugin, site: HoteAutorise, manifeste: ManifestePlugin,
                      exemplaire: ExemplairePlugin) -> Result<String, EchecJeton> {
        guard let s = manifeste.secrets.first(where: { $0.nom == a.secret }) else { return .failure(.jetonAPoser(a.secret)) }
        if let refus = Self.refus(du: s, abonnement: a, site: site, manifeste: manifeste, exemplaire: exemplaire) { return .failure(refus) }
        // Une connexion OAuth (V2 §2.4f) n'est jamais lue brute : `jetonConnecte` la rafraîchit et rend son jeton d'accès.
        guard s.oauth2 == nil else { return .failure(.connexionAFaire(s.libelle)) }
        return cle(de: s, exemplaire: exemplaire, manifeste: manifeste)
    }

    /// Le jeton de l'abonnement au moment d'OUVRIR la connexion : celui d'une connexion OAuth rafraîchi s'il le faut (site
    /// jugé d'abord), sinon celui du trousseau, comme `jeton(abonnement:…)`.
    public func jetonConnecte(abonnement a: AbonnementPlugin, site: HoteAutorise, manifeste: ManifestePlugin,
                              exemplaire: ExemplairePlugin) async -> Result<String, EchecJeton> {
        guard let s = manifeste.secrets.first(where: { $0.nom == a.secret }), s.oauth2 != nil else {
            return jeton(abonnement: a, site: site, manifeste: manifeste, exemplaire: exemplaire)
        }
        if let refus = Self.refus(du: s, abonnement: a, site: site, manifeste: manifeste, exemplaire: exemplaire) { return .failure(refus) }
        // Le jeton d'un compte ne part que chiffré (wss), comme en https (`JetonsPlugin.entetes`).
        guard a.securise else { return .failure(.connexionSansChiffrement(s.libelle)) }
        switch await connexions.jeton(service: service(plugin: exemplaire.plugin, exemplaire: exemplaire.id), secret: s) {
        case .success(let j) where Self.estUnJetonValable(j, borne: ConnexionsPlugins.borneJetonAcces): return .success(j)
        case .success: return .failure(.connexion(s.libelle, .reponseIllisible))
        case .failure(.nonConnecte): return .failure(.connexionAFaire(s.libelle))
        case .failure(let e): return .failure(.connexion(s.libelle, e))
        }
    }
}
