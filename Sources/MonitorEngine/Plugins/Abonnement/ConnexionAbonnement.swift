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
        let ecriture: String
        switch a.hote {
        case .site(let s):
            ecriture = s
        case .adresse(let cle):
            // Le réglage que la personne a rempli : même lecture que pour une requête (`AdresseReglage`).
            guard let r = manifeste.reglages.first(where: { $0.cle == cle && $0.type == .adresse }),
                  case .texte(let saisie)? = exemplaire.valeur(de: r),
                  case .success(let normale) = AdresseReglage.normaliser(saisie) else { return .failure(.adresseIllisible) }
            ecriture = normale.ecriture
        }
        guard case .success(let analyse) = AdresseReglage.normaliser(ecriture),
              let url = HomeAssistantProtocole.adresse(hote: analyse.ecriture, securise: a.securise) else {
            return .failure(.adresseIllisible)
        }
        return .success(ConnexionAbonnement(url: url, site: HoteAutorise(hote: analyse.hote, port: analyse.port)))
    }

    /// Le jeton de l'abonnement, lu au trousseau APRÈS avoir vérifié que `site` est l'un des sites de ce jeton. Un jeton absent,
    /// illisible ou hors site : l'échec dit lequel (jamais la valeur), la connexion ne s'ouvre pas.
    public func jeton(abonnement a: AbonnementPlugin, site: HoteAutorise, manifeste: ManifestePlugin,
                      exemplaire: ExemplairePlugin) -> Result<String, EchecJeton> {
        guard let s = manifeste.secrets.first(where: { $0.nom == a.secret }) else { return .failure(.jetonAPoser(a.secret)) }
        guard Self.sites(de: s, exemplaire: exemplaire, manifeste: manifeste).contains(site) else {
            return .failure(.jetonHorsSite(s.libelle, site.ecriture))
        }
        // Une connexion OAuth (V2 §2.4f) n'est jamais lue brute : `jetonConnecte` la rafraîchit et rend son jeton d'accès.
        guard s.oauth2 == nil else { return .failure(.connexionAFaire(s.libelle)) }
        guard let secret = lire(plugin: exemplaire.plugin, exemplaire: exemplaire.id, nom: s.nom), !secret.isEmpty else {
            return .failure(.jetonAPoser(s.libelle))
        }
        guard Self.estUnJetonValable(secret) else { return .failure(.jetonIllisible(s.libelle)) }
        return .success(secret)
    }

    /// Le jeton de l'abonnement au moment d'OUVRIR la connexion : celui d'une connexion OAuth rafraîchi s'il le faut (site
    /// jugé d'abord), sinon celui du trousseau, comme `jeton(abonnement:…)`.
    public func jetonConnecte(abonnement a: AbonnementPlugin, site: HoteAutorise, manifeste: ManifestePlugin,
                              exemplaire: ExemplairePlugin) async -> Result<String, EchecJeton> {
        guard let s = manifeste.secrets.first(where: { $0.nom == a.secret }), s.oauth2 != nil else {
            return jeton(abonnement: a, site: site, manifeste: manifeste, exemplaire: exemplaire)
        }
        guard Self.sites(de: s, exemplaire: exemplaire, manifeste: manifeste).contains(site) else {
            return .failure(.jetonHorsSite(s.libelle, site.ecriture))
        }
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
