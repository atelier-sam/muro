import AppKit
import Testing
@testable import AtelierDashboard

// Dalle murale reconnue quelle que soit sa définition (12/10 : en 1280×720, l'app ne la voyait plus).
@Suite struct EcranMuralTests {
    private let poste: [(nom: String, taille: CGSize)] = [
        ("DELL S3425DW", CGSize(width: 3440, height: 1440)),
        ("Wokyis", CGSize(width: 1280, height: 720)),
        ("HP 27xq", CGSize(width: 2560, height: 1440)),
        ("BenQ RL2455", CGSize(width: 1080, height: 1920)),
    ]

    @Test func reconnueParSonNomEn1280x720() {
        #expect(EcranMural.choisir(poste) == 1)
    }

    @Test func reconnueParSonNomEnHiDPI() {
        var e = poste
        e[1].taille = CGSize(width: 960, height: 540)
        #expect(EcranMural.choisir(e) == 1)
    }

    @Test func secoursParLaTailleSiLeNomManque() {
        #expect(EcranMural.choisir([("DELL", CGSize(width: 3440, height: 1440)),
                                    ("Écran", CGSize(width: 960, height: 540))]) == 1)
        #expect(EcranMural.choisir([("Écran", CGSize(width: 1280, height: 720))]) == 0)
    }

    /// 17/12 : lancée pendant que la dalle dormait, la fenêtre restait sur le grand écran une fois la dalle rallumée.
    @Test func laFenetreRevientSurLaDalleQuandElleReapparait() {
        #expect(EcranMural.retour(dallePresente: true, surLaDalle: false, pleinEcran: false) == .reconfigurer)
        #expect(EcranMural.retour(dallePresente: true, surLaDalle: false, pleinEcran: true) == .sortirDuPleinEcran)
        #expect(EcranMural.retour(dallePresente: true, surLaDalle: true, pleinEcran: true) == .rien)
        #expect(EcranMural.retour(dallePresente: true, surLaDalle: true, pleinEcran: false) == .rien)
        // Sans dalle (dev sur le Mac, dalle endormie) : la fenêtre ne bouge pas.
        #expect(EcranMural.retour(dallePresente: false, surLaDalle: false, pleinEcran: true) == .rien)
        #expect(EcranMural.retour(dallePresente: false, surLaDalle: false, pleinEcran: false) == .rien)
    }

    @Test func sansDalleAucunEcranNEstChoisi() {
        #expect(EcranMural.choisir([("DELL", CGSize(width: 3440, height: 1440)),
                                    ("HP", CGSize(width: 2560, height: 1440))]) == nil)
    }

    // 24/12 : un écran qui n'est pas la dalle Wokyis se choisit, ou se retient quand on y met le mur en plein écran.
    private let branches = [EcranBranche(id: "D", nom: "DELL", taille: CGSize(width: 3440, height: 1440)),
                            EcranBranche(id: "W", nom: "Wokyis", taille: CGSize(width: 1280, height: 720)),
                            EcranBranche(id: "X", nom: "XENEON EDGE", taille: CGSize(width: 1280, height: 360), echelle: 2)]

    @Test func lEcranChoisiPasseAvantLaDalleReconnue() {
        #expect(EcranMural.choisir(branches, choix: .auto) == 1)
        #expect(EcranMural.choisir(branches, choix: .ecran(id: "X", nom: "XENEON EDGE")) == 2)
        #expect(EcranMural.choisir(branches, choix: .ecran(id: "parti", nom: "Ancien")) == 1, "débranché : la règle automatique")
        #expect(EcranMural.choisir(branches, choix: .libre) == nil)
    }

    @Test func lePleinEcranFaitALaMainSeRetientSaufSurLEcranPrincipal() {
        #expect(ChoixEcran.auto.retient(id: "X", principal: false, parLApp: false))
        #expect(ChoixEcran.ecran(id: "W", nom: "Wokyis").retient(id: "X", principal: false, parLApp: false), "le dernier geste gagne")
        #expect(!ChoixEcran.auto.retient(id: "D", principal: true, parLApp: false))
        #expect(!ChoixEcran.auto.retient(id: "W", principal: false, parLApp: true), "l'app l'a fait d'elle-même")
        #expect(!ChoixEcran.libre.retient(id: "X", principal: false, parLApp: false))
        #expect(!ChoixEcran.ecran(id: "X", nom: "").retient(id: "X", principal: false, parLApp: false))
    }

    @Test func leChoixSeRelitEtSeProposeMemeDebranche() throws {
        let nom = "EcranMuralTests-\(UUID().uuidString)"
        let ud = try #require(UserDefaults(suiteName: nom))
        defer { ud.removePersistentDomain(forName: nom) }
        #expect(ChoixEcran.lire(ud) == .auto)
        for c in [ChoixEcran.ecran(id: "X", nom: "XENEON EDGE"), .libre, .auto] {
            c.ecrire(ud)
            #expect(ChoixEcran.lire(ud) == c)
            #expect(ChoixEcran.depuis(idDOption: c.idDOption, branches: branches) == c)
        }
        #expect(ChoixEcran.auto.options(branches).map(\.id) == ["", "D", "W", "X", "libre"])
        #expect(ChoixEcran.auto.options(branches)[3].titre == "XENEON EDGE (2560 × 720)")
        #expect(ChoixEcran.ecran(id: "parti", nom: "Ancien").options(branches).map(\.id) == ["", "D", "W", "X", "parti", "libre"])
    }

    /// Sans titre, la fenêtre couvrait tout mais AppKit lui refusait le clavier : la recherche du mur ne marchait plus.
    @MainActor @Test func laFenetreQuiCouvreGardeLeClavierEtTientDansTousLesMenus() throws {
        let ecran = try #require(NSScreen.screens.first).frame
        final class FenetreDEssai: NSWindow {}   // jamais la classe commune : la réponse posée vaudrait pour les autres essais
        let w = FenetreDEssai(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: WindowConfigurator.masqueDuMur,
                         backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        let autre = FenetreDEssai(contentRect: w.frame, styleMask: WindowConfigurator.masqueDuMur, backing: .buffered, defer: true)
        autre.isReleasedWhenClosed = false
        ClavierSansTitre.accorder(w)
        #expect(w.canBecomeKey && w.canBecomeMain)
        #expect(!autre.canBecomeKey, "seule la fenêtre du mur change")
        ClavierSansTitre.retirer(w)
        #expect(!w.canBecomeKey)
        w.setFrame(ecran, display: false)
        #expect(w.frame == ecran, "calée sous la barre des menus")
        #expect(WindowConfigurator.niveauDuMur > .statusBar)
        #expect(WindowConfigurator.niveauDuMur < .popUpMenu, "un menu du mur s'ouvrirait dessous")
    }

    @Test func unSecondMurSeFermeSaufSurUnBanc() {
        #expect(EcranMural.enTrop(dejaLa: true, banc: false))
        #expect(!EcranMural.enTrop(dejaLa: false, banc: false), "le premier, ou un mur rouvert après ⌘W")
        #expect(!EcranMural.enTrop(dejaLa: true, banc: true))
    }

    /// 24/12 : en plein écran de macOS, le mur lancé par le système tournait dans un espace que personne ne voyait.
    @Test func leMurCouvreSonEcranSaufLEcranPrincipal() {
        #expect(EcranMural.pose(ecranPrincipal: false, enPleinEcran: false, premiere: true) == .couvrir)
        #expect(EcranMural.pose(ecranPrincipal: false, enPleinEcran: false, premiere: false) == .couvrir)
        #expect(EcranMural.pose(ecranPrincipal: false, enPleinEcran: true, premiere: true) == .sortirPuisCouvrir, "restauré par macOS")
        #expect(EcranMural.pose(ecranPrincipal: false, enPleinEcran: true, premiere: false) == .laisser, "un geste de la personne")
        #expect(EcranMural.pose(ecranPrincipal: true, enPleinEcran: false, premiere: true) == .pleinEcran)
        #expect(EcranMural.pose(ecranPrincipal: true, enPleinEcran: true, premiere: true) == .laisser)
    }
}
