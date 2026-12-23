// SuiviGesteTests.swift
//
// Le suivi du dernier geste dans la fenêtre du mur (musique M1) : le tri des événements, la date notée, et le SEUL réveil
// que la bascule automatique arme. Horloge injectée ; aucun événement n'est posté au système, aucune fenêtre n'est montrée.

import AppKit
import Foundation
import Testing
@testable import AtelierDashboard

@MainActor
@Suite("SuiviGeste : le dernier geste dans la fenêtre du mur")
struct SuiviGesteTests {

    private final class Horloge: @unchecked Sendable {
        var maintenant = Date(timeIntervalSince1970: 1_800_000_000)
    }

    /// Une fenêtre qu'on ne montre jamais : seule son identité compte.
    private func fenetre() -> NSWindow {
        _ = NSApplication.shared
        return NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
    }

    /// Attend (au plus 2 s) qu'une condition devienne vraie, sans durée figée.
    private func attendre(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    // MARK: Le tri

    @Test("aucun geste noté au départ")
    func depart() {
        #expect(SuiviGeste(fenetre: { nil }).dernier == nil)
    }

    @Test("un vrai geste dans la fenêtre du mur est noté à l'heure de l'horloge")
    func gesteDansLeMur() {
        let mur = fenetre(), h = Horloge()
        let s = SuiviGeste(maintenant: { h.maintenant }, fenetre: { mur })
        s.recevoir(dans: mur, brut: .clic)
        #expect(s.dernier == h.maintenant)
        h.maintenant.addTimeInterval(12)
        s.recevoir(dans: mur, brut: .sourisBougee(dx: 4, dy: 1))
        #expect(s.dernier == h.maintenant)
    }

    @Test("un geste dans une AUTRE fenêtre (popover de la barre des menus, Réglages) ne compte pas")
    func autreFenetre() {
        let mur = fenetre(), autre = fenetre()
        let s = SuiviGeste(fenetre: { mur })
        s.recevoir(dans: autre, brut: .clic)
        s.recevoir(dans: nil, brut: .touche)
        #expect(s.dernier == nil)
    }

    @Test("sans fenêtre du mur connue, rien ne compte")
    func pasDeMur() {
        let s = SuiviGeste(fenetre: { nil })
        s.recevoir(dans: fenetre(), brut: .clic)
        #expect(s.dernier == nil)
    }

    @Test("un pointeur immobile dans la fenêtre du mur n'est PAS un geste : la date ne bouge pas")
    func pointeurImmobile() {
        let mur = fenetre()
        let s = SuiviGeste(fenetre: { mur })
        s.recevoir(dans: mur, brut: .sourisBougee(dx: 0, dy: 0))
        s.recevoir(dans: mur, brut: .molette(inertie: true))
        s.recevoir(dans: mur, brut: nil)
        #expect(s.dernier == nil)
    }

    // MARK: Les événements système (fabriqués, jamais postés)

    @Test("un clic, une touche, un mouvement sans delta : lus comme tels")
    func evenementsFabriques() throws {
        let clic = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let bouge = try #require(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
                                                    windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        let touche = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                                                   isARepeat: false, keyCode: 0))
        #expect(SuiviGeste.brut(clic) == .clic)
        #expect(SuiviGeste.brut(touche) == .touche)
        // Un mouvement fabriqué n'a aucun delta : c'est exactement le pointeur posé, et il ne doit pas compter.
        #expect(SuiviGeste.brut(bouge) == .sourisBougee(dx: 0, dy: 0))
        #expect(SuiviGeste.brut(bouge)?.estUnGeste == false)
    }

    @Test("un événement sans fenêtre (rien n'est posté au système) est ignoré par `recevoir`")
    func evenementSansFenetre() throws {
        let mur = fenetre()
        let s = SuiviGeste(fenetre: { mur })
        let clic = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        s.recevoir(clic)
        #expect(s.dernier == nil)
    }

    // MARK: Le réveil

    @Test("le réveil part à l'échéance, une fois, puis plus rien n'est armé")
    func reveilPart() async {
        let s = SuiviGeste(fenetre: { nil })
        var parti = 0
        s.reveiller(a: Date().addingTimeInterval(0.05)) { parti += 1 }
        #expect(s.reveilArme)
        await attendre { parti == 1 }
        #expect(parti == 1)
        #expect(!s.reveilArme, "le mur au repos n'a aucune échéance")
    }

    @Test("armer un second réveil remplace le premier : un seul part")
    func reveilRemplace() async {
        let s = SuiviGeste(fenetre: { nil })
        var premier = 0, second = 0
        s.reveiller(a: Date().addingTimeInterval(0.30)) { premier += 1 }
        s.reveiller(a: Date().addingTimeInterval(0.05)) { second += 1 }
        await attendre { second == 1 }
        try? await Task.sleep(for: .milliseconds(400))
        #expect(second == 1 && premier == 0)
    }

    @Test("annuler le réveil : il ne part jamais")
    func reveilAnnule() async {
        let s = SuiviGeste(fenetre: { nil })
        var parti = 0
        s.reveiller(a: Date().addingTimeInterval(0.05)) { parti += 1 }
        s.annulerReveil()
        #expect(!s.reveilArme)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(parti == 0)
    }

    @Test("arrêter le suivi annule aussi le réveil")
    func arretAnnule() async {
        let s = SuiviGeste(fenetre: { nil })
        var parti = 0
        s.reveiller(a: Date().addingTimeInterval(0.05)) { parti += 1 }
        s.arreter()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(parti == 0 && !s.reveilArme)
    }
}
