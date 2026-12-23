import Foundation
import MonitorEngine

// MARK: - Ce que la galerie du catalogue montre (V5, PLAN §5 ; pur, testé)
//
// Réglages › Plugins › « Catalogue » : la liste des plugins publiés, et la fiche de celui qu'on choisit. Ce plan ne lit rien et
// ne décide de rien de dangereux : il met en mots ce que `LecteurCatalogue` a lu (un index SIGNÉ, vérifié) et ce que
// `PropositionCatalogue` propose pour chaque plugin (installer, mettre à jour, rien). La vue ne fait que le dessiner.
//
// Trois règles de la V5 se lisent ici :
//  - catalogue pas encore publié (aucune adresse, aucune clé dans l'app) : UNE phrase, « Le catalogue n'est pas encore
//    publié. », et rien d'autre (aucune requête n'est partie, `LecteurCatalogue` le garantit) ;
//  - les capacités d'un plugin se disent en MOTS (`CapacitesPlugin.phrase`), jamais en éléments bruts ;
//  - une mise à jour dit ce qui S'AJOUTE (en rouge dans la vue) et ce qui part ; un plugin posé par la personne n'est jamais
//    proposé au remplacement.

struct PlanCatalogue: Equatable {
    enum Etat: Equatable {
        /// La première lecture n'a pas encore rendu.
        case lecture
        case nonPublie
        /// Ni l'index ni une copie gardée valable : la phrase dit pourquoi.
        case indisponible
        case liste
    }

    enum Bouton: Equatable {
        case installer
        /// `confirmationSimple` : capacités égales ou en baisse, un oui suffit ; sinon l'approbation complète, dans la fiche du
        /// plugin, avec ce qui s'ajoute en rouge.
        case mettreAJour(confirmationSimple: Bool)
    }

    struct Ligne: Equatable, Identifiable {
        let id: String
        let nom: String
        let sous: String
        /// « Installé », « Mise à jour »… ; nil : rien à dire (pas installé).
        let droite: String?
        /// La mise à jour demande plus que l'accord : la ligne le signale (point ambre) avant même d'ouvrir la fiche.
        let demandePlus: Bool
    }

    struct Paire: Equatable {
        let libelle: String
        let valeur: String
    }

    struct Fiche: Equatable {
        let id: String
        let nom: String
        let version: String
        let origine: String
        let duo: [Paire]
        /// Ce que ce plugin pourra faire, en mots. Une phrase « rien » quand il ne demande rien.
        let capacites: [String]
        /// Mise à jour : ce qui s'ajoute depuis l'accord (rouge), ce qui part (muet).
        let ajouts: [String]
        let retirees: [String]
        /// Où en est ce plugin chez la personne (« Installé, à jour. », la version qu'elle a…).
        let etat: String?
        let bouton: Bouton?
    }

    let etat: Etat
    /// La phrase de la page quand il n'y a pas de liste (non publié, indisponible), ou l'avertissement d'une liste montrée
    /// depuis la copie gardée (« Hors ligne… »).
    let phrase: String?
    let lignes: [Ligne]
    let fiches: [String: Fiche]

    static let phraseNonPublie = L("Le catalogue n'est pas encore publié.")
    static let phraseLecture = L("Lecture du catalogue…")

    func fiche(_ id: String) -> Fiche? { fiches[id] }

    static func calculer(_ resultat: ResultatLectureCatalogue?, installes: [String: PropositionCatalogue.Installe]) -> PlanCatalogue {
        guard let resultat else { return PlanCatalogue(etat: .lecture, phrase: phraseLecture, lignes: [], fiches: [:]) }
        switch resultat.etat {
        case .nonPublie:
            return PlanCatalogue(etat: .nonPublie, phrase: phraseNonPublie, lignes: [], fiches: [:])
        case .indisponible:
            let raison = resultat.avertissement.map { assainir($0) } ?? L("Le catalogue n'a pas pu être lu.")
            return PlanCatalogue(etat: .indisponible, phrase: raison, lignes: [], fiches: [:])
        case .lu(let index):
            var lignes: [Ligne] = [], fiches: [String: Fiche] = [:]
            // Rangés par nom (plié), puis par identifiant : l'ordre de l'index ne dit rien à la personne.
            let tries = index.fiches.sorted {
                let (a, b) = ($0.manifeste.nom.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil),
                              $1.manifeste.nom.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
                return a == b ? $0.id < $1.id : a < b
            }
            for f in tries {
                let p = PropositionCatalogue.proposer(f, installe: installes[f.id])
                let format = installes[f.id]?.accord?.formatCapacites ?? CapacitesPlugin.formatCourant
                let fiche = fiche(f, proposition: p, formatAccord: format)
                fiches[f.id] = fiche
                lignes.append(Ligne(id: f.id, nom: fiche.nom, sous: "\(assainir(f.auteur, max: 80)) · \(fiche.version)",
                                    droite: droite(p), demandePlus: !fiche.ajouts.isEmpty))
            }
            if lignes.isEmpty {
                return PlanCatalogue(etat: .liste, phrase: resultat.avertissement.map { assainir($0) } ?? L("Le catalogue ne propose encore aucun plugin."),
                                     lignes: [], fiches: [:])
            }
            return PlanCatalogue(etat: .liste, phrase: resultat.avertissement.map { assainir($0) }, lignes: lignes, fiches: fiches)
        }
    }

    // MARK: Une fiche

    /// `formatAccord` : le format des capacités de l'accord (1 avant la V5). Il ne change que ce qui est DIT en rouge, jamais le
    /// geste : la proposition (confirmation simple ou approbation complète) compare toujours toutes les capacités.
    static func fiche(_ f: FicheCatalogue, proposition p: PropositionCatalogue,
                      formatAccord: Int = CapacitesPlugin.formatCourant) -> Fiche {
        let elements = CapacitesPlugin(manifeste: f.manifeste).elements
        // Un module publié a toujours au moins « tourner dans la boîte » (`boite:`) ; la phrase « rien » ne sert qu'à ne jamais
        // montrer une liste vide si le contrat venait à publier autre chose.
        let capacites = elements.isEmpty
            ? [L("Rien : il ne lit aucun site ni aucun fichier, et ne lance rien.")]
            : elements.map { assainir(CapacitesPlugin.phrase($0)) }
        var ajouts: [String] = [], retirees: [String] = []
        var etat: String?, bouton: Bouton?
        switch p {
        case .installer:
            bouton = .installer
        case .aJour:
            etat = L("Installé, à jour.")
        case .miseAJour(let de, let a, let evolution, let confirmation):
            let (vDe, vA) = (assainir(de, max: 64), assainir(a, max: 64))
            bouton = .mettreAJour(confirmationSimple: confirmation == .simple)
            switch evolution {
            case .enHausse(let liste)?:
                ajouts = CapacitesPlugin.ajoutsDicibles(liste, formatAccord: formatAccord).map { assainir(CapacitesPlugin.phrase($0)) }
                etat = ajouts.isEmpty
                    // Seules des sortes que l'accord (d'avant la V5) ne savait pas noter : rien à accuser, mais on relit tout.
                    ? L("Tu as la version \(vDe). Ton accord ne notait pas tout ce qu'il peut faire : tu relis tout avant d'approuver la \(vA).")
                    : L("Tu as la version \(vDe). La \(vA) demande plus que ton accord : tu relis tout avant de l'approuver.")
            case .enBaisse(let liste)?:
                retirees = liste.map { assainir(CapacitesPlugin.phrase($0)) }
                etat = L("Tu as la version \(vDe). La \(vA) demande moins que ton accord : un oui suffit.")
            case .egales?:
                etat = vDe == vA
                    ? L("Le module publié a changé sans changer de numéro. Il ne demande rien de plus que ton accord : un oui suffit.")
                    : L("Tu as la version \(vDe). La \(vA) ne demande rien de plus que ton accord : un oui suffit.")
            case nil:
                // Aucun accord comparable : jamais approuvé, refusé, éteint, ou d'avant la V1.9 (capacités non notées).
                etat = L("Tu as la version \(vDe). Ton accord n'est pas en service ou ne notait pas ce qu'il pouvait faire : tu relis tout avant d'approuver la \(vA).")
            }
        case .plusAncienne(let installee, let catalogue):
            etat = L("Tu as la version \(assainir(installee, max: 64)), plus récente que celle du catalogue (\(assainir(catalogue, max: 64))).")
        case .pasDuCatalogue:
            etat = L("Un plugin « \(assainir(f.id, max: 64)) » que tu as posé toi-même est déjà dans ton dossier : le catalogue ne le remplace pas.")
        }
        let duo = [
            Paire(libelle: L("Source"), valeur: assainir(f.source, max: 200)),
            Paire(libelle: "Commit", valeur: String(f.commit.prefix(12))),
            Paire(libelle: "SHA-256", valeur: String(f.sha256.prefix(12))),
        ]
        return Fiche(id: f.id, nom: assainir(f.manifeste.nom, max: 80), version: assainir(f.version, max: 64),
                     origine: "par \(assainir(f.auteur, max: 80))", duo: duo, capacites: capacites, ajouts: ajouts,
                     retirees: retirees, etat: etat, bouton: bouton)
    }

    static func droite(_ p: PropositionCatalogue) -> String? {
        switch p {
        case .installer: nil
        case .aJour: L("Installé")
        case .miseAJour: L("Mise à jour")
        case .plusAncienne: L("Plus récent ici")
        case .pasDuCatalogue: L("Déjà dans ton dossier")
        }
    }

    static func assainir(_ s: String, max: Int = 400) -> String { TextePlugin.assainir(s, max: max) }
}
