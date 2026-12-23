import XCTest
import CoreText
@testable import AtelierDashboard

final class FontsTests: XCTestCase {
    func testFontsRegisterFromBundle() {
        Fonts.register()
        XCTAssertTrue(Fonts.registered, "les .ttf doivent être trouvés dans le bundle de ressources")
    }

    /// La police est bien celle du bundle de ressources (et pas un repli système), et elle garde
    /// ses graisses : c'est ce qu'une lecture en mémoire aurait cassé (mesuré le 12/10).
    func testInterEnregistreeDepuisLeBundleAvecSesGraisses() throws {
        Fonts.register()
        let police = CTFontCreateWithName("Inter" as CFString, 31, nil)
        XCTAssertEqual(CTFontCopyFamilyName(police) as String, "Inter")
        let url = try XCTUnwrap(CTFontCopyAttribute(police, kCTFontURLAttribute) as? URL)
        let attendu = try XCTUnwrap(Fonts.bundleRessources()).bundleURL.resolvingSymlinksInPath().path
        XCTAssertTrue(url.resolvingSymlinksInPath().path.hasPrefix(attendu), "\(url.path) hors de \(attendu)")

        let reguliere = CTFontCreateWithName("Inter-Regular" as CFString, 31, nil)
        let grasse = CTFontCreateWithName("Inter-Regular_Bold" as CFString, 31, nil)
        XCTAssertNotEqual(CTFontCopyPostScriptName(reguliere) as String, CTFontCopyPostScriptName(grasse) as String)
    }

    /// Réenregistrer (geste de la garde) ne fait pas perdre la police.
    func testReenregistrerGardeInter() {
        Fonts.register()
        Fonts.reenregistrer()
        XCTAssertEqual(CTFontCopyFamilyName(CTFontCreateWithName("Inter" as CFString, 27, nil)) as String, "Inter")
    }

    /// Une `.app` sans bundle de ressources n'a PAS de repli sur `Bundle.module` (dont le repli est
    /// le dossier de build sur Crucial, avec `fatalError` s'il manque) : pas de police, pas de crash.
    func testUneAppSansRessourcesNeRetombeJamaisSurLeBuild() throws {
        let app = try appFactice(avecRessources: false)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let principal = try XCTUnwrap(Bundle(url: app))
        XCTAssertNil(Fonts.bundleRessources(principal: principal))
    }

    func testUneAppLitSesPolicesDansContentsResources() throws {
        let app = try appFactice(avecRessources: true)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let principal = try XCTUnwrap(Bundle(url: app))
        let b = try XCTUnwrap(Fonts.bundleRessources(principal: principal))
        XCTAssertEqual(b.bundleURL.resolvingSymlinksInPath().path,
                       app.appending(path: "Contents/Resources/\(Self.bundleFactice)").resolvingSymlinksInPath().path)
    }

    /// Le nom du bundle de ressources vaut `<Paquet>_<Cible>` : renommer le PAQUET (le produit public vit dans celui de Muro)
    /// ne doit jamais renvoyer l'app sur `Bundle.module` (`fatalError` dans une `.app`). Le bundle que SwiftPM produit
    /// ici porte bien la fin attendue, et un paquet de n'importe quel nom est trouvé.
    func testLeNomDuPaquetNeCompteJamais() throws {
        // Hors `.app`, `bundleRessources()` rend `Bundle.module` de la cible : le vrai bundle que SwiftPM a nommé.
        let reel = try XCTUnwrap(Fonts.bundleRessources()).bundleURL.lastPathComponent
        XCTAssertTrue(reel.hasSuffix(Fonts.suffixeBundle), "SwiftPM a nommé le bundle \(reel), la fin attendue est \(Fonts.suffixeBundle)")
        for paquet in ["AtelierDashboard", "muro", "Muro", "UnAutre-Paquet"] {
            let dossier = FileManager.default.temporaryDirectory.appending(path: "res-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dossier) }
            let voulu = "\(paquet)_\(Fonts.nomModule).bundle"
            for nom in [voulu, "\(paquet)_AutreCible.bundle", "\(paquet)_\(Fonts.nomModule)App.bundle"] {
                try FileManager.default.createDirectory(at: dossier.appending(path: nom), withIntermediateDirectories: true)
            }
            XCTAssertEqual(Fonts.urlBundle(dans: dossier)?.lastPathComponent, voulu,
                           "le bundle d'un paquet « \(paquet) » doit être trouvé, et lui seul")
        }
        let vide = FileManager.default.temporaryDirectory.appending(path: "res-\(UUID().uuidString)")
        XCTAssertNil(Fonts.urlBundle(dans: vide), "un dossier sans bundle de la cible n'en invente pas")
    }

    /// Un nom de paquet qui n'est PAS celui d'aujourd'hui : l'épreuve ne peut pas réussir parce qu'un littéral coïncide.
    private static var bundleFactice: String { "PaquetRenomme_\(Fonts.nomModule).bundle" }

    private func appFactice(avecRessources: Bool) throws -> URL {
        let fm = FileManager.default
        let racine = fm.temporaryDirectory.appending(path: "app-\(UUID().uuidString)")
        let app = racine.appending(path: "Factice.app")
        let contents = app.appending(path: "Contents")
        try fm.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: contents.appending(path: "Resources"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "fr.exemple.factice", "CFBundleExecutable": "Factice",
                                    "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        if avecRessources {
            try fm.createDirectory(at: contents.appending(path: "Resources/\(Self.bundleFactice)"),
                                   withIntermediateDirectories: true)
        }
        return app
    }
}
