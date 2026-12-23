import Foundation
import MonitorEngine

// MARK: - Ce que le mur montre d'UN plugin (pur, testé)
//
// Un plugin est du code tiers : le mur ne lui fait confiance ni pour sa place ni pour sa couleur. Depuis D7
// (09/11) le plugin ne choisit même plus de note : le mur est rangé par la personne (`DispositionMur`), et la
// seule chose qu'un plugin peut obtenir de plus est, avec SON accord à l'approbation, de passer devant en cas
// d'échec (`EntreePlugin.echecAutorise`). Quatre règles, toutes ici et nulle part ailleurs :
//
//  1. Seul un plugin APPROUVÉ, allumé et dont le manifeste est inchangé est candidat. Suspendu, refusé, coupé :
//     rien sur le mur (la fenêtre de Réglages dit pourquoi), et la place que la personne lui avait donnée est
//     gardée pour son retour (`ModeleDispositionMur`).
//  2. Tant qu'AUCUNE lecture n'a fini, la case dit « Première lecture en cours » : la personne a rangé ce
//     plugin là, le mur le dessine, il ne disparaît pas.
//  3. Un plugin sans réponse FRAÎCHE n'est jamais vert : il se montre « muet », grisé, avec la raison.
//  4. Les formes sont celles du manifeste (l'ordre est la préférence), déjà croisées par le lecteur de manifeste
//     avec ce que l'hôte sait dessiner pour le composant.

/// La dernière lecture d'un plugin, telle que le modèle la garde.
struct LecturePluginRecue: Equatable, Sendable {
    /// La dernière réponse VALABLE (une lecture ratée ne l'efface pas : la fraîcheur la périme toute seule).
    var reponse: ReponsePlugin?
    /// Au moins une lecture a fini (réussie ou non) depuis le lancement.
    var terminee = false
    /// La phrase de la dernière lecture ratée ; `nil` si la dernière a réussi.
    var echec: String?

    static let aucune = LecturePluginRecue()
}

/// Ce que la carte d'un plugin dessine.
enum AffichagePlugin: Equatable, Sendable {
    /// Une réponse fraîche, avec son statut.
    case donnees(ReponsePlugin)
    /// Aucune lecture n'a fini depuis le lancement.
    case enAttente
    /// Pas de réponse fraîche : la phrase (« Muet depuis 12 min ») et, si on la connaît, la raison.
    case muet(phrase: String, raison: String?)

    /// Le statut qu'on AFFICHE : celui du plugin tant qu'il est frais, sinon `unknown` (jamais `ok`).
    var statut: StatutPlugin {
        switch self {
        case .donnees(let r): r.statut
        case .enAttente, .muet: .unknown
        }
    }
}

struct PresentationPlugin: Equatable, Sendable {
    let id: String
    let nom: String
    let composant: ComposantPlugin
    /// La préférée d'abord.
    let formes: [Forme]
    let affichage: AffichagePlugin
    let fraicheur: EtatFraicheur
    /// `generated_at_epoch` de la dernière réponse valable.
    let epoch: Int?

    /// `nil` = le plugin n'est pas candidat (règle 1).
    /// `nom` : le nom à écrire sur la carte (« Sonde · Salon » pour un exemplaire qui n'est pas le principal) ;
    /// sans lui, le nom du manifeste.
    static func calculer(manifeste: ManifestePlugin, approbation: EtatApprobation,
                         lecture: LecturePluginRecue, maintenant: Date, nom: String? = nil,
                         abonnementVivant: Bool = false) -> PresentationPlugin? {
        guard approbation == .approuve else { return nil }
        // V1.7 bis : tant que la connexion d'abonnement vit ET que la dernière lecture a réussi, ce que le plugin a rendu
        // reste vrai (un changement serait arrivé : la page ne « vieillit » pas). Une lecture en échec, ou une connexion
        // tombée, rend la fraîcheur à la date de la réponse : jamais un état périmé dit frais.
        let datee = abonnementVivant && lecture.echec == nil && lecture.reponse != nil
            ? Int(maintenant.timeIntervalSince1970) : lecture.reponse?.generatedAtEpoch
        let fraicheur = FraicheurPlugin.evaluer(generatedAtEpoch: datee,
                                                relectureSecondes: manifeste.relectureSecondes,
                                                maintenant: Int(maintenant.timeIntervalSince1970))
        let affichage: AffichagePlugin
        if !lecture.terminee {
            affichage = .enAttente
        } else if fraicheur.estFrais, let reponse = lecture.reponse {
            affichage = .donnees(reponse)
        } else {
            affichage = .muet(phrase: FraicheurPlugin.phrase(fraicheur) ?? L("Muet"), raison: lecture.echec)
        }
        return PresentationPlugin(id: manifeste.id, nom: nom ?? manifeste.nom, composant: manifeste.composant,
                                  formes: FormesPlugin.formes(manifeste), affichage: affichage,
                                  fraicheur: fraicheur, epoch: lecture.reponse?.generatedAtEpoch)
    }
}
