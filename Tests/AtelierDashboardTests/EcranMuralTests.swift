import Testing
import CoreGraphics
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
}
