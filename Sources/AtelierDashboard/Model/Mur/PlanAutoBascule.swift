import Foundation

// La bascule AUTOMATIQUE du carrousel (Ambient ↔ Dashboard) : quand la changer, et quand attendre.
//
// Pourquoi ce plan (27/11 : « il faut scroller dans le widget pour que ça suive ») : la bascule était coupée tant
// que le POINTEUR était sur la fenêtre (`onHover`). Or la souris de la personne reste posée sur l'écran du mur : plus aucune
// bascule, jamais, tant qu'il ne fait pas défiler. L'intention de cette garde (ne pas changer de page sous sa main) est
// juste ; sa mesure ne l'était pas : un pointeur IMMOBILE n'est pas un geste.
//
// Règle : un GESTE dans la fenêtre du mur (mouvement de souris, clic, molette, touche) gèle la bascule pendant
// `delaiSansGeste` ; passé ce silence, la page suit le contexte. Les autres gels ne changent pas : une carte ouverte
// et une recherche en cours (la frappe partirait avec la page) retiennent la bascule jusqu'à ce qu'ils se lèvent.
//
// Pur : l'horloge est une ENTRÉE (`maintenant`), jamais lue ici. La vue ne décide rien, elle exécute la décision et
// arme UN réveil à l'échéance qu'elle donne (`SuiviGeste.reveiller`).
enum PlanAutoBascule {

    /// Le silence qui lève le gel : aucun geste dans la fenêtre du mur depuis ce délai (secondes).
    static let delaiSansGeste: TimeInterval = 30

    struct Entree: Equatable {
        /// La page « idéale » selon le contexte (`autoTarget` : Ambient si tout va bien et que ça joue, sinon Dashboard).
        var cible: DashPage?
        /// La page regardée en ce moment.
        var regardee: DashPage?
        /// Les pages du mur : une cible qui n'y est pas (la page 2 rangée) ne se rejoint pas.
        var pages: [DashPage]
        /// Une carte plein cadre est ouverte (`detailOpen`).
        var carteOuverte: Bool
        /// Une recherche est en cours sur la page Agents.
        var rechercheEnCours: Bool
        /// Le mur est en cours d'arrangement (#72, `ModeleDispositionMur.enArrangement`) : la page ne part pas sous les cartes
        /// qu'on range, et le Dashboard reste la page d'arrivée du mode.
        var arrangement: Bool
        /// Le dernier geste dans la fenêtre du mur ; nil = aucun depuis le lancement.
        var dernierGeste: Date?
        var maintenant: Date

        init(cible: DashPage?, regardee: DashPage?, pages: [DashPage], carteOuverte: Bool = false,
             rechercheEnCours: Bool = false, arrangement: Bool = false, dernierGeste: Date? = nil, maintenant: Date) {
            self.cible = cible; self.regardee = regardee; self.pages = pages
            self.carteOuverte = carteOuverte; self.rechercheEnCours = rechercheEnCours; self.arrangement = arrangement
            self.dernierGeste = dernierGeste; self.maintenant = maintenant
        }
    }

    enum Decision: Equatable {
        /// Rien à faire : déjà sur la bonne page, ou pas de cible qu'on puisse rejoindre.
        case rienAFaire
        /// Aller à cette page maintenant.
        case aller(DashPage)
        /// Un geste est trop récent : réévaluer à cette échéance (le silence y atteint `delaiSansGeste`, sauf nouveau geste).
        case attendreLeSilence(jusqua: Date)
        /// Une carte est ouverte, une recherche en cours ou le mur en cours d'arrangement : la bascule est retenue jusqu'à la levée du gel.
        case gele
    }

    static func decider(_ e: Entree) -> Decision {
        guard let cible = e.cible, e.pages.contains(cible), cible != e.regardee else { return .rienAFaire }
        if e.carteOuverte || e.rechercheEnCours || e.arrangement { return .gele }
        if let geste = e.dernierGeste {
            // Un geste daté du FUTUR (horloge reculée) compte pour « à l'instant » : l'attente reste bornée à un délai.
            let ecoule = max(0, e.maintenant.timeIntervalSince(geste))
            if ecoule < delaiSansGeste {
                return .attendreLeSilence(jusqua: e.maintenant.addingTimeInterval(delaiSansGeste - ecoule))
            }
        }
        return .aller(cible)
    }

    /// La sortie du mode « arranger » (M9, revue AVAL #72) : le mode a rangé le carrousel sur le Dashboard sans que la cible
    /// change, donc rien n'avait armé de bascule. Elle est à réévaluer (armée en attente, puis `decider`) quand la cible est une
    /// page du mur qu'on ne regarde pas.
    static func aReevaluerALaSortieDuMode(cible: DashPage?, regardee: DashPage?, pages: [DashPage]) -> Bool {
        guard let cible else { return false }
        return pages.contains(cible) && cible != regardee
    }
}

/// Ce que la fenêtre du mur reçoit, réduit à ce qui compte pour savoir si quelqu'un est là. Pur : le tri entre un vrai
/// geste et le bruit (un pointeur immobile, l'inertie d'une molette) est testé sans événement système.
enum GesteBrut: Equatable, Sendable {
    /// Le pointeur s'est déplacé (ou glisse, bouton enfoncé) de ce delta.
    case sourisBougee(dx: Double, dy: Double)
    /// Un bouton de la souris (ou un doigt posé sur l'écran tactile).
    case clic
    /// La molette ou le glissé du trackpad ; `inertie` : la glisse qui continue après le doigt levé.
    case molette(inertie: Bool)
    case touche

    /// Est-ce un geste de la personne ? Un delta nul n'en est pas un : AppKit PEUT rejouer un `mouseMoved` immobile quand
    /// le contenu change sous un pointeur posé (précaution, non mesurée sur le mur), et l'inertie d'une molette suit un
    /// geste déjà compté. Sans ce tri, un pointeur laissé sur le mur pourrait geler la bascule : le défaut même.
    var estUnGeste: Bool {
        switch self {
        case .sourisBougee(let dx, let dy): dx.isFinite && dy.isFinite && (dx != 0 || dy != 0)
        case .molette(let inertie): !inertie
        case .clic, .touche: true
        }
    }
}
