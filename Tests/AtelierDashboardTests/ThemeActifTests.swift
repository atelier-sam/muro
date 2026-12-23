import XCTest
import SwiftUI
import AppKit
import MonitorEngine
@testable import AtelierDashboard

// Le thème actif du mur (V1 §1.4) : l'Atelier est celui d'avant les thèmes au bit près, un thème vérifié le remplace,
// un thème refusé ou disparu laisse l'Atelier et le DIT, et le choix tient d'un lancement à l'autre.
//
// Chaque essai travaille dans un dossier de thèmes JETABLE et une suite de préférences JETABLE (jamais le dossier ni
// les préférences de la personne), et remet l'Atelier en service à la sortie : le thème actif est global au processus.
@MainActor
final class ThemeActifTests: XCTestCase {

    private var dossier: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("themes-app-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        suite = "fr.exemple.dashboard.test.themes.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        ThemeActif.reinitialiser()
    }

    override func tearDown() {
        ThemeActif.reinitialiser()
        defaults?.removePersistentDomain(forName: suite)
        if let dossier { try? FileManager.default.removeItem(at: dossier) }
    }

    private func reglages() -> SettingsStore { SettingsStore(dossierThemes: dossier, defaults: defaults) }

    private func poser(_ nom: String, depuis exemple: String? = nil, texte: String? = nil) throws {
        let cible = dossier.appendingPathComponent("\(nom).theme.json")
        if let texte { try Data(texte.utf8).write(to: cible); return }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("plugin-sdk/exemples/themes/\(exemple ?? nom).theme.json")
        try FileManager.default.copyItem(at: source, to: cible)
    }

    // MARK: L'Atelier est celui d'avant

    /// Les valeurs que `Tokens.swift` écrivait en dur avant les thèmes : si l'une bouge, l'Atelier a changé.
    func testLAtelierEstExactementLaPaletteDAvantLesThemes() {
        XCTAssertEqual(Palette.day.bg, Color(hex: "F6F1EA")); XCTAssertEqual(Palette.day.surface, Color(hex: "FFFDFA"))
        XCTAssertEqual(Palette.day.surfaceDeep, Color(hex: "ECE3D7")); XCTAssertEqual(Palette.day.text, Color(hex: "26201A"))
        XCTAssertEqual(Palette.day.textMuted, Color(hex: "6B6460")); XCTAssertEqual(Palette.day.textDim, Color(hex: "A39A8E"))
        XCTAssertEqual(Palette.day.accent, Color(hex: "D84D2B")); XCTAssertEqual(Palette.day.moss, Color(hex: "5C7A4F"))
        XCTAssertEqual(Palette.day.gold, Color(hex: "C08A2E"))
        XCTAssertEqual(Palette.night.bg, Color(hex: "14110D")); XCTAssertEqual(Palette.night.surface, Color(hex: "1E1914"))
        XCTAssertEqual(Palette.night.surfaceDeep, Color(hex: "2A231B")); XCTAssertEqual(Palette.night.text, Color(hex: "F3EDE4"))
        XCTAssertEqual(Palette.night.textMuted, Color(hex: "B3A895")); XCTAssertEqual(Palette.night.textDim, Color(hex: "7D7163"))
        XCTAssertEqual(Palette.night.accent, Color(hex: "E86A47")); XCTAssertEqual(Palette.night.moss, Color(hex: "8BA06A"))
        XCTAssertEqual(Palette.night.gold, Color(hex: "D6A93F"))
    }

    func testLesOmbresDeLAtelierSontLeNoirDEnAvant() {
        // `.black.opacity(…)` d'avant : l'ombre de l'Atelier est du noir, et le mode clair se reconnaît.
        XCTAssertEqual(Palette.day.ombre, Color(hex: "000000")); XCTAssertEqual(Palette.night.ombre, Color(hex: "000000"))
        XCTAssertTrue(Palette.day.estClair); XCTAssertFalse(Palette.night.estClair)
    }

    func testLAtelierMetInterAuxTitresEtAuCorps() {
        XCTAssertEqual(ThemeActif.titres, "Inter"); XCTAssertEqual(ThemeActif.corps, "Inter")
    }

    // MARK: Un thème vérifié remplace l'Atelier

    func testUnThemeVerifieRemplaceLesPalettesEtLesPolices() throws {
        try poser("ardoise")
        let s = reglages()
        let avant = s.versionTheme
        s.themeId = "ardoise"
        XCTAssertNil(s.refusThemeChoisi)
        XCTAssertEqual(ThemeActif.theme.nom, "Ardoise")
        XCTAssertNotEqual(Palette.day.bg, Color(hex: "F6F1EA"))
        XCTAssertEqual(ThemeActif.titres, "Playfair Display"); XCTAssertEqual(ThemeActif.corps, "Poppins")
        XCTAssertGreaterThan(s.versionTheme, avant, "les vues doivent se redessiner")
        s.themeId = ""
        XCTAssertEqual(Palette.day.bg, Color(hex: "F6F1EA"), "revenir à l'Atelier le remet à l'identique")
        XCTAssertEqual(ThemeActif.titres, "Inter")
    }

    func testUnThemeSeProjetteSurLesDouzeJetonsDesDeuxModes() throws {
        try poser("ardoise")
        let t = try ThemeJetons.lire(Data(contentsOf: dossier.appendingPathComponent("ardoise.theme.json")))
        for (mode, p) in [(ModeTheme.clair, Palette(t, .clair)), (.sombre, Palette(t, .sombre))] {
            XCTAssertEqual(p.bg, Color(hex: t.couleur(.fond, mode).hex)); XCTAssertEqual(p.surface, Color(hex: t.couleur(.surface, mode).hex))
            XCTAssertEqual(p.surfaceDeep, Color(hex: t.couleur(.surfaceProfonde, mode).hex))
            XCTAssertEqual(p.text, Color(hex: t.couleur(.texte, mode).hex)); XCTAssertEqual(p.textMuted, Color(hex: t.couleur(.texteSecondaire, mode).hex))
            XCTAssertEqual(p.textDim, Color(hex: t.couleur(.texteTertiaire, mode).hex)); XCTAssertEqual(p.accent, Color(hex: t.couleur(.accent, mode).hex))
            XCTAssertEqual(p.moss, Color(hex: t.couleur(.succes, mode).hex)); XCTAssertEqual(p.gold, Color(hex: t.couleur(.alerte, mode).hex))
            XCTAssertEqual(p.danger, Color(hex: t.couleur(.danger, mode).hex)); XCTAssertEqual(p.trait, Color(hex: t.couleur(.trait, mode).hex))
            XCTAssertEqual(p.ombre, Color(hex: t.couleur(.ombre, mode).hex)); XCTAssertEqual(p.estClair, mode == .clair)
        }
    }

    // MARK: Refus, disparition : l'Atelier, et la phrase

    func testUnThemeRefuseLaisseLAtelierEtDitPourquoi() throws {
        try poser("casse", texte: "{")
        let s = reglages()
        s.themeId = "casse"
        XCTAssertEqual(ThemeActif.theme, .atelier)
        let phrase = try XCTUnwrap(s.refusThemeChoisi)
        XCTAssertTrue(phrase.contains("« casse »") && phrase.contains("L'Atelier est utilisé"), phrase)
        XCTAssertEqual(s.themeId, "casse", "le choix n'est pas effacé : un fichier réparé reprend sa place")
    }

    func testUnFichierDisparuLaisseLAtelierEtDitPourquoi() throws {
        try poser("ardoise")
        let s = reglages()
        s.themeId = "ardoise"
        try FileManager.default.removeItem(at: dossier.appendingPathComponent("ardoise.theme.json"))
        s.rechargerThemes()
        XCTAssertEqual(ThemeActif.theme, .atelier)
        XCTAssertTrue(try XCTUnwrap(s.refusThemeChoisi).contains("n'est plus dans le dossier"))
        try poser("ardoise")
        s.rechargerThemes()
        XCTAssertEqual(ThemeActif.theme.nom, "Ardoise", "le fichier revenu reprend sa place")
        XCTAssertNil(s.refusThemeChoisi)
    }

    func testUnFichierDevenuIllisibleRepasseALAtelierEtDitPourquoi() throws {
        try poser("perso", depuis: "ardoise")
        let s = reglages()
        s.themeId = "perso"
        XCTAssertEqual(ThemeActif.theme.nom, "Ardoise")
        try poser("perso", texte: "{")                       // le même fichier, cassé après coup
        s.rechargerThemes()
        XCTAssertEqual(ThemeActif.theme, .atelier, "un thème refusé ne reste jamais en service")
        XCTAssertTrue(try XCTUnwrap(s.refusThemeChoisi).contains("« perso »"))
    }

    func testUnChangementDeThemeFaitRedessinerLesVues() throws {
        try poser("ardoise")
        let s = reglages()
        // Ce que fait SwiftUI : lire `theme(hour:)` dans un `body`, puis être prévenu quand la lecture n'est plus vraie.
        let prevenu = expectation(description: "la vue est prévenue")
        withObservationTracking { _ = s.theme(hour: 12) } onChange: { prevenu.fulfill() }
        s.themeId = "ardoise"
        wait(for: [prevenu], timeout: 2)
    }

    func testTypoSuitLesFamillesDuTheme() throws {
        Fonts.register()
        try poser("ardoise")
        let s = reglages()
        XCTAssertEqual(Typo.serif(14), Font.custom("Inter", size: 14).weight(.semibold))
        s.themeId = "ardoise"
        XCTAssertEqual(Typo.serif(14), Font.custom("Playfair Display", size: 14).weight(.semibold), "les titres : la famille des titres")
        XCTAssertEqual(Typo.number(40), Font.custom("Playfair Display", size: 40).weight(.bold), "les chiffres : celle des titres")
        XCTAssertEqual(Typo.sans(13, weight: .medium), Font.custom("Poppins", size: 13).weight(.medium), "le texte : la famille du corps")
    }

    func testLaPaletteLisibleSurUnGlowNeChangePasLesOmbresDEnAvant() {
        // Comme avant les thèmes : l'ancienne comparaison `bg == Palette.day.bg` ne reconnaissait jamais cette palette
        // (son fond vient de la pochette), donc les ombres de l'Ambient gardent les opacités du sombre, même sur une
        // pochette claire. Le pixel de l'Ambient ne bouge pas.
        XCTAssertFalse(Palette.day.legibleOver([Color.orange], dark: false).estClair)
        XCTAssertFalse(Palette.night.legibleOver([Color.orange], dark: true).estClair)
    }

    func testUnFichierRetoucheEstRelu() throws {
        try poser("perso", depuis: "ardoise")
        let s = reglages()
        s.themeId = "perso"
        let v = s.versionTheme
        // Le même nom, un autre nom de thème : « Relire » le met en service sans rien changer d'autre.
        let texte = try String(contentsOf: dossier.appendingPathComponent("perso.theme.json"), encoding: .utf8)
            .replacingOccurrences(of: "\"Ardoise\"", with: "\"Ardoise bis\"")
        try poser("perso", texte: texte)
        s.rechargerThemes()
        XCTAssertEqual(ThemeActif.theme.nom, "Ardoise bis")
        XCTAssertGreaterThan(s.versionTheme, v)
    }

    // MARK: Le choix tient

    func testLeChoixTientDUnLancementALAutre() throws {
        try poser("ardoise")
        reglages().themeId = "ardoise"
        ThemeActif.reinitialiser()                      // un nouveau processus repart de l'Atelier
        let relance = reglages()                       // …et lit le choix dans les préférences
        XCTAssertEqual(relance.themeId, "ardoise")
        XCTAssertEqual(ThemeActif.theme.nom, "Ardoise", "le thème est en service dès le lancement")
    }

    func testSansChoixLeDossierNEstJamaisLu() {
        // Atelier par défaut : un dossier absent, illisible ou énorme ne ralentit ni ne casse le lancement.
        let s = SettingsStore(dossierThemes: dossier.appendingPathComponent("absent", isDirectory: true), defaults: defaults)
        XCTAssertEqual(s.themes, .vide); XCTAssertNil(s.refusThemeChoisi); XCTAssertEqual(ThemeActif.theme, .atelier)
    }

    // MARK: Les polices du thème sont celles qui sont embarquées

    func testChaquePoliceQuUnThemePeutChoisirEstEmbarquee() {
        Fonts.register()
        XCTAssertTrue(Fonts.registered)
        let familles = Set(NSFontManager.shared.availableFontFamilies)
        for police in ThemeJetons.polices {
            XCTAssertTrue(familles.contains(police), "« \(police) » est autorisée par un thème mais n'est pas enregistrée par Fonts")
        }
    }

    func testLesPolicesAutoriseesCorrespondentAuxFichiersEmbarques() throws {
        // Un nom de fichier par famille au moins : ajouter une famille aux thèmes sans l'embarquer ferait un trou muet.
        let attendus: [String: String] = ["Inter": "Inter", "Poppins": "Poppins-Regular", "Playfair Display": "PlayfairDisplay"]
        XCTAssertEqual(Set(attendus.keys), Set(ThemeJetons.polices))
        for (_, fichier) in attendus { XCTAssertTrue(Fonts.noms.contains(fichier), "« \(fichier) » n'est pas dans Fonts.noms") }
    }

    // MARK: Le plan de la liste

    func testLaListeCommenceParLAtelierPuisLesFichiersDansLOrdre() throws {
        try poser("ardoise"); try poser("casse", texte: "{")
        let s = reglages()
        s.rechargerThemes()
        let lignes = ApparencePlan.lignes(themes: s.themes, choisi: "")
        XCTAssertEqual(lignes.map(\.id), ["", "ardoise", "casse"])
        XCTAssertEqual(lignes.map(\.titre), ["Atelier", "Ardoise", "casse"])
        XCTAssertEqual(lignes.map(\.choisi), [true, false, false])
        XCTAssertEqual(lignes.map(\.choisissable), [true, true, false], "un thème refusé ne se choisit pas")
        XCTAssertNotNil(lignes[2].refus)
        XCTAssertEqual(lignes[1].teintesClair.count, 4); XCTAssertEqual(lignes[1].teintesSombre.count, 4)
        XCTAssertEqual(lignes[0].teintesClair.first, "#F6F1EA", "l'Atelier montre son fond clair")
    }

    func testLeChoixSeMarqueSurSaLigne() throws {
        try poser("ardoise")
        let s = reglages(); s.rechargerThemes()
        let lignes = ApparencePlan.lignes(themes: s.themes, choisi: "ardoise")
        XCTAssertEqual(lignes.map(\.choisi), [false, true])
    }

    func testLeDetailDitLaPolice() throws {
        try poser("ardoise")
        let s = reglages(); s.rechargerThemes()
        let lignes = ApparencePlan.lignes(themes: s.themes, choisi: "")
        // La version se dit à droite de la ligne (champ `version`), plus dans le détail (une seule fois à l'écran).
        XCTAssertEqual(lignes[0].detail, "Celui de l'app · Police Inter")
        XCTAssertNotNil(lignes[0].version, "l'Atelier dit la version du registre (theme-atelier)")
        XCTAssertEqual(lignes[1].detail, "ardoise.theme.json · Titres en Playfair Display, texte en Poppins")
        XCTAssertEqual(lignes[1].version, "1.0.0", "celle de l'exemple du SDK aussi")
    }

    /// V1.9 : un thème qui ne dit pas sa version reste choisissable et le dit (« non versionné »), jamais une erreur.
    func testUnThemeSansVersionLeDit() throws {
        let exemple = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("plugin-sdk/exemples/themes/ardoise.theme.json"), encoding: .utf8)
        let ancien = "{ \"theme\": 1, \"version\": \"1.0.0\" }"
        XCTAssertTrue(exemple.contains(ancien), "l'exemple du SDK ne porte plus sa version : ce test doit suivre")
        try poser("ancien", texte: exemple.replacingOccurrences(of: ancien, with: "{ \"theme\": 1 }"))
        let s = reglages(); s.rechargerThemes()
        let ligne = try XCTUnwrap(ApparencePlan.lignes(themes: s.themes, choisi: "").first { $0.id == "ancien" })
        XCTAssertTrue(ligne.choisissable)
        XCTAssertEqual(ligne.detail, "ancien.theme.json · Titres en Playfair Display, texte en Poppins · non versionné")
    }

    func testLePiedDitCombienDeFichiersNeSontPasLus() {
        XCTAssertNil(ApparencePlan.pied(themes: .vide))
        XCTAssertEqual(ApparencePlan.pied(themes: DossierThemes.Liste(entrees: [], ignores: 1)),
                       "Un fichier de plus n'est pas lu (32 au plus).")
        XCTAssertEqual(ApparencePlan.pied(themes: DossierThemes.Liste(entrees: [], ignores: 5)),
                       "5 fichiers de plus ne sont pas lus (32 au plus).")
    }

    func testLEchecDeLaLectureNeLaisseJamaisUneLigneMuette() throws {
        // Même un fichier que rien ne lit (vide) apparaît, avec sa phrase.
        try poser("vide", texte: "")
        let s = reglages(); s.rechargerThemes()
        let ligne = try XCTUnwrap(ApparencePlan.lignes(themes: s.themes, choisi: "").first { $0.id == "vide" })
        XCTAssertNotNil(ligne.refus)
    }
}
