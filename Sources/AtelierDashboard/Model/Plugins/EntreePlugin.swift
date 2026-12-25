import Foundation
import MonitorEngine

// MARK: - Un plugin tel que l'application le connaît (valeur, pure)
//
// Découvert sur le disque, jugé par le registre des approbations, lu par la boucle du modèle. Les vues et les
// modules du mur ne voient que cette valeur : ni le disque, ni le registre, ni un processus.

///
/// V1 §1.1 : une entrée est UN EXEMPLAIRE d'un plugin. Le plugin est jugé (approuvé, suspendu…) une seule fois, par
/// son dossier ; ses exemplaires partagent ce verdict et ont chacun leurs réglages, leur dernière lecture et leur
/// place sur le mur. `id` est la clé de l'exemplaire (`plugin#exemplaire`) ; `pluginId`, le dossier : c'est lui que
/// portent les gestes d'approbation.
struct EntreePlugin: Equatable, Sendable, Identifiable {
    let decouvert: PluginDecouvert
    /// L'exemplaire que cette entrée représente (« principal », sans valeur saisie, pour un plugin que personne
    /// n'a dupliqué).
    var exemplaire: ExemplairePlugin
    /// Le verdict d'approbation, empreintes recalculées à la dernière découverte.
    var approbation: EtatApprobation
    /// L'empreinte courante (ce que « Approuver » enregistrera) ; `nil` si le programme est introuvable.
    var empreinte: EmpreintePlugin?
    var probleme: ErreurEmpreinte?
    /// D7 : la personne a-t-elle permis à ce plugin de passer devant le reste du mur quand il répond `fail` ?
    /// Lu du registre ; sans effet tant que le plugin n'est pas approuvé.
    var alerteEchec = false
    /// V1.9 : la version que le registre a notée à l'accord de la personne (`EnregistrementPlugin.version`). `nil` : jamais
    /// approuvé, ou un accord d'avant la V1.9 qui ne notait pas de version. Elle ne décide de rien (l'empreinte seule autorise) :
    /// les Réglages la disent à côté de la version installée, pour que « de 1.2.0 à 1.0.0 » se voie avant le geste.
    var versionApprouvee: String?
    /// V5 : les capacités que le registre a notées à l'accord (`EnregistrementPlugin.capacites`, éléments triés). `nil` : jamais
    /// approuvé, ou un accord d'avant la V1.9. La fiche d'approbation en tire ce qui S'AJOUTE depuis l'accord (en rouge).
    var capacitesApprouvees: [String]?
    /// Le format de ces capacités (`EnregistrementPlugin.formatCapacites`, 1 pour un accord d'avant la V5) : ce que l'accord
    /// savait noter, donc ce qu'on peut lui dire « ajouté » (`CapacitesPlugin.ajoutsDicibles`).
    var formatCapacitesApprouvees = CapacitesPlugin.formatCourant
    /// La marque du dossier. ⚠ N'importe qui l'écrit : elle ne sert qu'à choisir le nom de la langue parmi ceux du manifeste. Pour dire
    /// de qui vient un plugin : `provenance`.
    var origine: OrigineCatalogue?
    /// Ce que l'app a prouvé de sa provenance, à la dernière découverte (`ProvenancesPlugins`).
    var provenance: ProvenancePlugin
    /// Qui publiait la version de l'accord.
    var publicationApprouvee: PublicationApprouvee?
    var lecture: LecturePluginRecue = .aucune
    /// Dernière lecture commencée : la boucle ne relit qu'après `relecture_s`.
    var derniereTentative: Date?
    /// Les NOMS des jetons que le trousseau détient pour cet exemplaire (jamais leur valeur) : sans eux, une lecture dont
    /// les en-têtes citent un jeton ne peut pas partir (`ExemplairePlugin.etat`). Posé par le modèle, qui lit le trousseau.
    var jetonsPoses: Set<String>
    /// V1.7 bis : la connexion d'abonnement de cet exemplaire est ouverte, abonnée, et l'état a été relu en entier depuis. Posé
    /// par le modèle ; tant qu'il est vrai (et la dernière lecture réussie) un changement arrive tout seul : la cadence du
    /// manifeste ne relit plus, et la fraîcheur ne vieillit pas.
    var abonnementVivant = false

    init(decouvert: PluginDecouvert, exemplaire: ExemplairePlugin? = nil, approbation: EtatApprobation,
         empreinte: EmpreintePlugin? = nil, probleme: ErreurEmpreinte? = nil, alerteEchec: Bool = false,
         versionApprouvee: String? = nil, capacitesApprouvees: [String]? = nil,
         formatCapacitesApprouvees: Int = CapacitesPlugin.formatCourant,
         origine: OrigineCatalogue? = nil, provenance: ProvenancePlugin? = nil, publicationApprouvee: PublicationApprouvee? = nil,
         lecture: LecturePluginRecue = .aucune, derniereTentative: Date? = nil, jetonsPoses: Set<String> = []) {
        self.decouvert = decouvert
        self.exemplaire = exemplaire ?? .virtuel(plugin: decouvert.id)
        self.approbation = approbation
        self.empreinte = empreinte
        self.probleme = probleme
        self.alerteEchec = alerteEchec
        self.versionApprouvee = versionApprouvee
        self.capacitesApprouvees = capacitesApprouvees
        self.formatCapacitesApprouvees = formatCapacitesApprouvees
        self.origine = origine
        self.provenance = provenance ?? .nonVerifiee(version: decouvert.manifeste?.version ?? "")
        self.publicationApprouvee = publicationApprouvee
        self.lecture = lecture
        self.derniereTentative = derniereTentative
        self.jetonsPoses = jetonsPoses
    }

    /// Ce qui a changé depuis l'accord dans la publication : l'auteur, le dépôt, le nom d'un jeton, un réglage à taper de plus.
    var changementsPublication: [ChangementPublication] {
        guard let m = manifeste, let avant = publicationApprouvee else { return [] }
        guard let p = provenance.publication else {
            // On savait de qui venait la version acceptée, plus celle-ci : cela aussi se dit.
            return [.origineInconnue] + avant.changements(auteur: avant.auteur, source: avant.source, manifeste: m)
        }
        return avant.changements(auteur: p.auteur, source: p.source, manifeste: m)
    }

    /// La clé de l'exemplaire : unique parmi toutes les entrées.
    var id: String { exemplaire.cle }
    /// Le dossier du plugin : ce que portent l'approbation, le refus, l'interrupteur.
    var pluginId: String { decouvert.id }
    var manifeste: ManifestePlugin? { decouvert.manifeste }
    var ref: WidgetRef { .plugin(decouvert.id, exemplaire: exemplaire.id) }

    /// Le nom lu par la personne : celui de la bibliothèque dans la langue en service, sinon celui du manifeste, sinon le nom du
    /// dossier. Tout ce qui nomme un plugin passe par ici : un autre nom sur la page d'accord ferait approuver un inconnu.
    var nom: String { manifeste?.nom(pour: origine) ?? decouvert.id }

    /// Le nom de l'exemplaire à côté de celui du plugin : « Sonde · Salon ». Le principal SANS nom n'ajoute rien (un plugin de
    /// schéma 1, ou un exemplaire jamais nommé : le titre d'avant). Le principal que la personne a NOMMÉ le dit comme les
    /// autres : deux lampes au mur, « Lampe · Salon » et « Lampe · Cave », jamais « Lampe » à côté de « Lampe · Cave »
    /// (capture V1 §1.6 : la première lampe ne disait pas laquelle elle était).
    var nomComplet: String {
        exemplaire.id == ExemplairePlugin.principal && exemplaire.nom.isEmpty ? nom : "\(nom) · \(exemplaire.nomAffiche)"
    }

    /// Ce qui empêche de lire cet exemplaire (réglages obligatoires sans valeur) ; `.pret` sans manifeste lisible.
    var etatExemplaire: ExemplairePlugin.Etat {
        guard let m = manifeste else { return .pret }
        return exemplaire.etat(manifeste: m, jetonsPoses: jetonsPoses)
    }

    func presentation(maintenant: Date) -> PresentationPlugin? {
        guard let m = manifeste else { return nil }
        return PresentationPlugin.calculer(manifeste: m, approbation: approbation, lecture: lecture, maintenant: maintenant,
                                           nom: nomComplet, abonnementVivant: abonnementVivant)
    }

    /// Son prix (#72, A4) : le nom des connecteurs que son manifeste cite, « sans compte » s'il n'en cite aucun. Nil sans
    /// manifeste lisible : on ne sait pas ce qu'il demande, on ne dit rien plutôt que « sans compte ».
    var prix: String? { manifeste.map { PrixUnite.phrase(connecteursPlugin: $0.connecteurs) } }

    /// Les formes que le manifeste déclare, la préférée d'abord, dans le vocabulaire du mur.
    var formes: [Forme] { FormesPlugin.formes(manifeste) }
    var plafond: Etendue { FormesPlugin.plafond(manifeste?.composant) }

    /// Le mur peut-il poser cet exemplaire ? Approuvé, allumé, manifeste inchangé, au moins une forme, et rien
    /// qui reste à régler.
    var estPosable: Bool { approbation == .approuve && !formes.isEmpty && etatExemplaire.estPret }

    /// Cet exemplaire est-il une source de musique (V2 §2.4d) ? Approuvé, réglé, et son manifeste remplit le point.
    var estSourceMusique: Bool {
        approbation.lancable && etatExemplaire.estPret && manifeste?.points.remplit(PointsPlugin.musiqueSource) == true
    }

    /// Son manifeste LIT-il ce que joue le mur (V2 §2.4e) ? La musique part alors sur son entrée, et il est relu au changement
    /// de morceau. Le droit de lancer reste celui de toute lecture (`ModelePlugins.lire` : approuvé et réglé).
    var litMusique: Bool { manifeste?.points.lit(PointsPlugin.musiqueSource) == true }

    /// Faut-il lire cet exemplaire maintenant ? Approuvé, allumé, réglé, et sa cadence écoulée.
    func estDu(maintenant: Date) -> Bool {
        guard approbation.lancable, etatExemplaire.estPret, let m = manifeste else { return false }
        // Abonné, à jour et sans échec : au repos il n'y a AUCUNE requête (le changement vient seul). Un échec de lecture ou
        // une connexion tombée rend la main à la cadence du manifeste.
        if abonnementVivant, lecture.echec == nil, lecture.reponse != nil { return false }
        guard let derniere = derniereTentative else { return true }
        return maintenant.timeIntervalSince(derniere) >= TimeInterval(m.relectureSecondes)
    }

    /// Ce plugin est-il en échec ET autorisé à le dire fort ? Seule une réponse FRAÎCHE compte : un plugin muet
    /// n'est pas « en panne », il est muet (`AffichagePlugin.statut`).
    func echecAutorise(maintenant: Date) -> Bool {
        guard alerteEchec, approbation == .approuve, case .donnees(let r)? = presentation(maintenant: maintenant)?.affichage
        else { return false }
        return r.statut == .fail
    }
}

/// Les formes d'un manifeste, dans le vocabulaire de l'hôte : le contrat et `Forme` portent les mêmes six noms.
enum FormesPlugin {
    /// La liste tient sur deux colonnes à 3 × 2 ; les autres composants n'ont rien de plus à montrer au-delà de 2 × 2.
    static func plafond(_ composant: ComposantPlugin?) -> Etendue {
        composant == .list ? Etendue(colonnes: 3, lignes: 2) : .plafondParDefaut
    }

    static func formes(_ manifeste: ManifestePlugin?) -> [Forme] {
        (manifeste?.formes ?? []).compactMap { Forme(rawValue: $0.rawValue) }
    }
}
