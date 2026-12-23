import AppKit
import Foundation

/// Le dernier geste de la personne dans la fenêtre du mur, et le réveil qui rend la main à la bascule automatique
/// quand le silence atteint son délai (`PlanAutoBascule`).
///
/// Un moniteur d'événements LOCAL (comme `WheelNav` et `KeyNav`) : il ne reçoit que ce que l'app reçoit, jamais un
/// geste fait sur un autre écran du Mac (la souris de la personne qui travaille ailleurs ne gèle pas le mur), et il n'exige
/// aucune permission « Accessibilité ». Il laisse passer chaque événement tel quel, il ne consomme rien.
///
/// Rien ne tourne en boucle : un geste ne fait qu'écrire une date. Le seul minuteur est UN réveil, armé quand la
/// bascule attend un silence (au plus un délai) et jamais autrement : mur au repos sur sa page, aucune échéance.
@MainActor
final class SuiviGeste {
    /// L'instant du dernier geste ; nil tant qu'il n'y en a pas eu.
    private(set) var dernier: Date?
    /// Appelé après chaque geste noté (le gel des Réglages se repose au premier geste après le silence, M7). Rien par défaut.
    var auGeste: (@MainActor () -> Void)?

    private let maintenant: () -> Date
    private let fenetre: () -> NSWindow?
    private var jeton: Any?
    private var reveil: Task<Void, Never>?

    /// - Parameters:
    ///   - maintenant: l'horloge (injectée : les tests ne lisent pas l'heure du Mac).
    ///   - fenetre: la fenêtre dont les gestes comptent ; par défaut celle du mur (`FenetreMurale`).
    init(maintenant: @escaping () -> Date = { Date() }, fenetre: @escaping () -> NSWindow? = { FenetreMurale.fenetre }) {
        self.maintenant = maintenant
        self.fenetre = fenetre
    }

    /// Les événements qui peuvent être un geste. Tout le reste (rafraîchissement, minuterie…) n'est pas écouté.
    nonisolated static let evenementsEcoutes: NSEvent.EventTypeMask = [
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown,
    ]

    /// Le geste brut d'un événement du système, ou nil s'il n'en est pas un.
    nonisolated static func brut(_ e: NSEvent) -> GesteBrut? {
        switch e.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return .sourisBougee(dx: Double(e.deltaX), dy: Double(e.deltaY))
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return .clic
        case .scrollWheel:
            return .molette(inertie: e.momentumPhase != [])
        case .keyDown:
            return .touche
        default:
            return nil
        }
    }

    /// Note un geste à l'instant. Aussi appelé pour un geste que le moniteur ne voit pas (le raccourci global ⌥⌘P).
    func noter() { dernier = maintenant() }

    /// Branche le moniteur (idempotent).
    func demarrer() {
        guard jeton == nil else { return }
        jeton = NSEvent.addLocalMonitorForEvents(matching: Self.evenementsEcoutes) { [weak self] e in
            MainActor.assumeIsolated { self?.recevoir(e) }
            return e
        }
    }

    /// Reçoit un événement : il compte s'il est dans la fenêtre du mur et si c'est un vrai geste.
    func recevoir(_ e: NSEvent) { recevoir(dans: e.window, brut: Self.brut(e)) }

    /// Le tri, sans événement système : `fenetreDeLEvenement` est celle où l'événement est arrivé (le popover de la barre
    /// des menus, une fenêtre de Réglages ne comptent pas), `brut` ce qu'il était (nil : pas un geste).
    func recevoir(dans fenetreDeLEvenement: NSWindow?, brut: GesteBrut?) {
        guard let mur = fenetre(), fenetreDeLEvenement === mur, let brut, brut.estUnGeste else { return }
        noter()
        auGeste?()
    }

    /// Débranche le moniteur et annule le réveil en attente.
    func arreter() {
        if let jeton { NSEvent.removeMonitor(jeton); self.jeton = nil }
        reveil?.cancel(); reveil = nil
    }

    // MARK: Le réveil

    /// Arme UN réveil à `echeance` (remplace le précédent) : `action` part à l'échéance, sauf annulation.
    func reveiller(a echeance: Date, _ action: @escaping @MainActor () -> Void) {
        reveil?.cancel()
        let delai = max(0, echeance.timeIntervalSince(maintenant()))
        reveil = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delai))
            guard !Task.isCancelled else { return }
            self?.reveil = nil
            action()
        }
    }

    /// Un réveil est-il armé ? (preuve de test : le mur au repos n'a aucune échéance.)
    var reveilArme: Bool { reveil != nil }

    /// Annule le réveil armé, s'il y en a un.
    func annulerReveil() { reveil?.cancel(); reveil = nil }
}
