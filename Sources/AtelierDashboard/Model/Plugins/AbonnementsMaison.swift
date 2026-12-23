import Foundation
import MonitorEngine

// MARK: - Les abonnements des cartes Maison (V1.7 bis)
//
// Une carte Maison dont le manifeste déclare un `abonnement` suit le réel par POUSSÉE : l'HÔTE tient une connexion WebSocket vers
// Home Assistant (`PasserelleAbonnement`), le plugin ne voit jamais la socket ni le jeton. Ce gestionnaire décide QUAND cette
// connexion existe et pour QUELLES entités :
//
//  - elle n'existe que tant qu'une tuile Maison de l'exemplaire est VISIBLE (carrousel sur sa page, app non occultée : c'est
//    `animationsVivantes` qui le dit à la vue). Aucune tuile visible = connexion fermée, rien ne reste ouvert pour une page que
//    personne ne regarde ;
//  - elle ne suit que les entités AFFICHÉES (l'union de ce que chaque tuile visible déclare) ; un changement de l'affichage
//    refait l'abonnement pour ce qui est nouveau (`PasserelleAbonnement.suivre`) ;
//  - le jeton est lu au trousseau à CHAQUE ouverture, après vérification du site (`JetonsPlugin.jeton(abonnement:…)`) ;
//  - ses rapports arrivent DANS L'ORDRE (un flux par connexion, jamais une tâche par rapport) : « connectée » avant le premier
//    changement, « tombée » après le dernier.
//
// Il ne lit jamais le plugin lui-même : il rend les rapports au modèle (`surRapport`), qui relit.

/// Ce qu'une tuile Maison dit d'elle-même : est-elle regardée, et quelles entités affiche-t-elle ?
struct PresenceMaison: Equatable, Sendable {
    var visible: Bool
    var entites: Set<String>

    static let absente = PresenceMaison(visible: false, entites: [])
}

/// Ce que le modèle sait de la connexion d'un exemplaire.
enum EtatAbonnement: Equatable, Sendable {
    /// Aucune tuile visible, ou aucun abonnement déclaré : pas de connexion, la cadence du manifeste s'applique.
    case ferme
    /// Ouverte ou en cours d'ouverture, pas encore abonnée.
    case connexion
    /// Connectée et abonnée : un changement arrive tout seul.
    case vivant
    /// Tombée ; elle rouvre seule (1, 2, 4… 60 s). La phrase ne contient jamais le jeton.
    case tombe(String)
    /// Le serveur a refusé le jeton : plus aucune tentative avant que la personne en pose un autre.
    case jetonRefuse
    /// L'abonnement ne peut pas s'ouvrir (adresse illisible, jeton absent ou hors site) : la phrase dit lequel.
    case impossible(String)

    /// Un changement arrive-t-il sans qu'on le demande ? Seul « vivant » le dit.
    var estVivant: Bool { self == .vivant }
}

@MainActor
final class AbonnementsMaison {
    typealias Rapport = PasserelleAbonnement.Rapport

    /// Ce que le gestionnaire demande au modèle pour ouvrir une connexion : le manifeste et l'exemplaire APPROUVÉS et réglés,
    /// ou `nil` (rien n'est ouvert pour un plugin non approuvé, éteint ou à régler).
    var cible: (String) -> (manifeste: ManifestePlugin, exemplaire: ExemplairePlugin)? = { _ in nil }
    /// Un rapport de la connexion de l'exemplaire `id`, dans l'ordre.
    var surRapport: (String, Rapport) -> Void = { _, _ in }
    /// L'état d'un exemplaire a changé.
    var surEtat: (String, EtatAbonnement) -> Void = { _, _ in }

    private let jetons: JetonsPlugin
    private let fabrique: FabriqueTransport
    private let delaiAntirebond: TimeInterval

    private struct Ouvert {
        let passerelle: PasserelleAbonnement
        let connexion: ConnexionAbonnement
        let attributs: [String]
        let lecteur: Task<Void, Never>
    }

    /// Les connexions ouvertes, par exemplaire.
    private var ouverts: [String: Ouvert] = [:]
    /// Ce que chaque tuile visible dit d'elle-même : exemplaire → tuile → présence.
    private var presences: [String: [UUID: PresenceMaison]] = [:]
    private(set) var etats: [String: EtatAbonnement] = [:]

    init(jetons: JetonsPlugin = .production, fabrique: @escaping FabriqueTransport = TransportURLSession.fabrique,
         delaiAntirebond: TimeInterval = AntireboundEvenements.delaiParDefaut) {
        self.jetons = jetons
        self.fabrique = fabrique
        self.delaiAntirebond = delaiAntirebond
    }

    // MARK: Ce que les tuiles disent

    /// La tuile `jeton` de l'exemplaire `id` dit qu'elle est (in)visible et ce qu'elle affiche. Rouvre, referme ou met à jour la
    /// connexion en conséquence.
    func presence(_ id: String, jeton: UUID, _ p: PresenceMaison) {
        if p.visible { presences[id, default: [:]][jeton] = p } else { presences[id]?[jeton] = nil }
        if presences[id]?.isEmpty == true { presences[id] = nil }
        reconcilier(id)
    }

    /// Les entités que les tuiles visibles de cet exemplaire affichent (vide : rien n'est visible).
    func entitesAffichees(de id: String) -> Set<String> {
        (presences[id] ?? [:]).values.filter(\.visible).reduce(into: Set<String>()) { $0.formUnion($1.entites) }
    }

    /// Une tuile visible au moins ?
    func estRegarde(_ id: String) -> Bool { !(presences[id] ?? [:]).isEmpty }

    /// L'exemplaire a changé (approbation, manifeste, réglage, jeton) : la connexion se refait sur ce qui est vrai maintenant.
    /// `jetonPose` : la personne vient de poser un jeton, une connexion arrêtée pour jeton refusé repart.
    func actualiser(_ id: String, jetonPose: Bool = false) {
        if jetonPose, let o = ouverts[id], etats[id] == .jetonRefuse {
            Task { await o.passerelle.redemarrer() }
            poser(id, .connexion)
            return
        }
        reconcilier(id)
    }

    /// L'exemplaire a CHANGÉ (manifeste, réglage, jeton, approbation) : la connexion d'avant, ouverte pour un autre état, se
    /// ferme et se rouvre sur ce qui est vrai maintenant (si une tuile est encore regardée).
    func reinitialiser(_ id: String) {
        guard ouverts[id] != nil else { reconcilier(id); return }
        fermer(id)
        reconcilier(id)
    }

    /// Ferme tout (le modèle s'arrête, la fenêtre se ferme).
    func fermerTout() {
        for id in Array(ouverts.keys) { fermer(id) }
        presences.removeAll()
    }

    // MARK: Décider

    private func reconcilier(_ id: String) {
        guard estRegarde(id), let c = cible(id), let abonnement = c.manifeste.abonnement else {
            fermer(id)
            return
        }
        let entites = entitesAffichees(de: id)
        guard !entites.isEmpty else { fermer(id); return }

        switch JetonsPlugin.connexion(abonnement, manifeste: c.manifeste, exemplaire: c.exemplaire) {
        case .failure(let echec):
            fermer(id)
            poser(id, .impossible(echec.phrase))
        case .success(let connexion):
            if let o = ouverts[id] {
                if o.connexion != connexion || o.attributs != abonnement.attributs {
                    // La personne a changé l'adresse (ou le manifeste ses attributs) : une autre connexion, pas la même rafistolée.
                    fermer(id)
                    ouvrir(id, connexion: connexion, abonnement: abonnement, manifeste: c.manifeste, exemplaire: c.exemplaire,
                           entites: entites)
                } else {
                    let p = o.passerelle
                    Task { await p.suivre(entites) }
                }
            } else {
                ouvrir(id, connexion: connexion, abonnement: abonnement, manifeste: c.manifeste, exemplaire: c.exemplaire,
                       entites: entites)
            }
        }
    }

    private func ouvrir(_ id: String, connexion: ConnexionAbonnement, abonnement: AbonnementPlugin, manifeste: ManifestePlugin,
                        exemplaire: ExemplairePlugin, entites: Set<String>) {
        let trousseau = jetons, site = connexion.site
        // Lu à chaque ouverture, hors du fil principal, jamais gardé : un jeton remplacé est pris à la reconnexion suivante ;
        // celui d'une connexion OAuth (V2 §2.4f) est rafraîchi d'abord s'il le faut.
        let jeton: @Sendable () async -> String? = {
            if case .success(let s) = await trousseau.jetonConnecte(abonnement: abonnement, site: site, manifeste: manifeste,
                                                                    exemplaire: exemplaire) {
                return s
            }
            return nil
        }
        let (flux, sortie) = AsyncStream<Rapport>.makeStream(bufferingPolicy: .unbounded)
        let configuration = PasserelleAbonnement.Configuration(url: connexion.url, jeton: jeton, attributs: abonnement.attributs,
                                                               entites: entites, delaiAntirebond: delaiAntirebond)
        let passerelle = PasserelleAbonnement(configuration: configuration, fabrique: fabrique, rapport: { sortie.yield($0) })
        let lecteur = Task { [weak self] in
            for await r in flux {
                guard let self, !Task.isCancelled else { return }
                self.recevoir(r, de: id)
            }
        }
        ouverts[id] = Ouvert(passerelle: passerelle, connexion: connexion, attributs: abonnement.attributs, lecteur: lecteur)
        poser(id, .connexion)
        Task { await passerelle.demarrer() }
    }

    private func fermer(_ id: String) {
        if let o = ouverts.removeValue(forKey: id) {
            o.lecteur.cancel()
            let p = o.passerelle
            Task { await p.arreter() }
        }
        if etats[id] != nil && etats[id] != .ferme { poser(id, .ferme) }
    }

    private func recevoir(_ r: Rapport, de id: String) {
        // Un rapport d'une connexion déjà fermée n'est plus à nous.
        guard ouverts[id] != nil else { return }
        switch r {
        case .connectee: poser(id, .connexion)   // « vivant » se pose APRÈS la relecture entière (`marquerVivant`)
        case .changements: break
        case .deconnectee(let phrase, _): poser(id, .tombe(phrase))
        case .jetonRefuse: poser(id, .jetonRefuse)
        }
        surRapport(id, r)
    }

    /// Le modèle a relu l'exemplaire en entier après « connectée » : la poussée prend le relais de la cadence.
    func marquerVivant(_ id: String) {
        guard ouverts[id] != nil, etats[id] == .connexion else { return }
        poser(id, .vivant)
    }

    private func poser(_ id: String, _ e: EtatAbonnement) {
        guard etats[id] != e else { return }
        etats[id] = e
        surEtat(id, e)
    }
}
