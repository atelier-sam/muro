import AppKit
import SwiftUI
import XCTest

// De VRAIS événements, livrés par la boucle de l'application (`NSApp`) : moniteurs, chaîne de réponse et gestes SwiftUI les
// reçoivent comme à l'écran. La fenêtre est hors champ mais ordonnée (sans quoi SwiftUI ne reçoit rien). Les points sont en
// coordonnées de fenêtre, origine en bas à gauche.
@MainActor
enum EvenementsReels {
    static func fenetre(_ hote: NSView, _ fenetre: NSWindow) {
        fenetre.isReleasedWhenClosed = false
        fenetre.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        fenetre.orderFrontRegardless()
        hote.layoutSubtreeIfNeeded()
    }

    static func attendre(_ secondes: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(secondes))
    }

    private static func livrer(_ e: NSEvent) {
        NSApp.postEvent(e, atStart: false)
        // Le premier évènement d'un processus d'essai sort de la file avec du retard (24/12 : la molette « ne marchait pas » dès
        // qu'un essai était joué seul). On attend donc CELUI-LÀ, puis on vide la file.
        let limite = Date().addingTimeInterval(3)
        var livre = false
        while let suivant = NSApp.nextEvent(matching: .any, until: livre ? Date().addingTimeInterval(0.02) : limite, inMode: .default,
                                            dequeue: true) {
            NSApp.sendEvent(suivant)
            livre = livre || (suivant.type == e.type && suivant.windowNumber == e.windowNumber
                && abs(suivant.locationInWindow.x - e.locationInWindow.x) < 1.5
                && abs(suivant.locationInWindow.y - e.locationInWindow.y) < 1.5)
        }
        XCTAssertTrue(livre, "l'évènement n'est jamais sorti de la file")
    }

    private typealias PosePoint = @convention(c) (CGEvent, CGPoint) -> Void

    /// Un cran de molette au-dessus de `point`.
    static func molette(_ points: Int32, a point: NSPoint, dans f: NSWindow) throws {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                       wheel1: points, wheel2: 0, wheel3: 0))
        // Le système renseigne la fenêtre visée et le point DANS cette fenêtre (depuis son haut) ; sans eux, AppKit ne
        // livre le cran à personne. Core Graphics n'expose le second que par ce symbole.
        cg.setIntegerValueField(try XCTUnwrap(CGEventField(rawValue: 51)), value: Int64(f.windowNumber))
        let symbole = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation"))
        unsafeBitCast(symbole, to: PosePoint.self)(cg, CGPoint(x: point.x, y: f.frame.height - point.y))
        let e = try XCTUnwrap(NSEvent(cgEvent: cg))
        XCTAssertEqual(e.locationInWindow.x, point.x, accuracy: 1.5, "le cran ne vise pas le point demandé")
        XCTAssertEqual(e.locationInWindow.y, point.y, accuracy: 1.5, "le cran ne vise pas le point demandé")
        livrer(e)
        attendre(0.3)
    }

    private static func souris(_ type: NSEvent.EventType, _ point: NSPoint, _ rang: Int, _ f: NSWindow) throws {
        livrer(try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: f.windowNumber, context: nil, eventNumber: rang, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1)))
    }

    static func clic(a point: NSPoint, dans f: NSWindow) throws {
        try souris(.leftMouseDown, point, 0, f)
        try souris(.leftMouseUp, point, 1, f)
        attendre(0.1)
    }

    /// Un clic maintenu en `depart`, tiré de `montee` points vers le haut, puis relâché.
    static func glisser(de depart: NSPoint, montee: CGFloat, dans f: NSWindow) throws {
        try souris(.leftMouseDown, depart, 0, f)
        for pas in 1...10 {
            try souris(.leftMouseDragged, NSPoint(x: depart.x, y: depart.y + montee * CGFloat(pas) / 10), pas, f)
        }
        try souris(.leftMouseUp, NSPoint(x: depart.x, y: depart.y + montee), 11, f)
        attendre(0.8)
    }
}
