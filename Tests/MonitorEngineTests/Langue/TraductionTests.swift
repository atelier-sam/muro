import Foundation
import Testing
@testable import MonitorEngine

/// Sans jamais poser la langue du processus : les autres épreuves lisent des phrases françaises en parallèle.
struct TraductionTests {
    private func dite(_ p: Phrase, _ table: [String: String]) -> String { p.dite(table: table) }

    @Test func leFrancaisSeulDuMacDonneLeFrancais() {
        #expect(Langue.preferee(["fr-FR", "en-US"]) == .francais)
        #expect(Langue.preferee(["fr"]) == .francais && Langue.preferee(["fr_CA"]) == .francais)
        #expect(Langue.preferee(["en-GB", "fr-FR"]) == .anglais && Langue.preferee(["de-DE"]) == .anglais)
        #expect(Langue.preferee(["fry-NL"]) == .anglais, "le frison n'est pas le français")
        #expect(Langue.preferee([]) == .anglais)
    }

    @Test func sansTableLaPhraseSortTelleQuelle() {
        let n = 3
        #expect(L("Il reste \(n) min") == "Il reste 3 min")
        #expect(L("100 % des cartes") == "100 % des cartes")
        #expect(Traduction.langue == .francais)
    }

    @Test func uneValeurGardeSaPlaceMemeQuandLAnglaisChangeLOrdre() {
        let a = "Musique", b = "Météo"
        let p: Phrase = "\(a) remplace \(b)"
        #expect(p.cle == "%@ remplace %@")
        #expect(dite(p, [p.cle: "%2$@ is replaced by %1$@"]) == "Météo is replaced by Musique")
    }

    @Test func uneTraductionQuiPerdUneValeurEstEcartee() {
        let n = 2
        let p: Phrase = "\(n) cartes"
        #expect(dite(p, [p.cle: "cards"]) == "2 cartes")
        #expect(dite(p, [p.cle: "%@ cards of %@"]) == "2 cartes")
    }

    @Test func uneValeurNEstJamaisRelueCommeUnModele() {
        let nom = "100 %@ %1$@"
        #expect(dite("Plugin \(nom)", ["Plugin %@": "%@ plugin"]) == "100 %@ %1$@ plugin")
        #expect(L("Plugin \(nom)") == "Plugin 100 %@ %1$@")
    }

    @Test func unFichierDePhrasesSeLit() throws {
        let f = FileManager.default.temporaryDirectory.appending(path: "traduction-\(UUID().uuidString).strings")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data("/* accueil */\n\"Plus tard\" = \"Later\";\n".utf8).write(to: f)
        #expect(Traduction.lire(f) == ["Plus tard": "Later"])
        #expect(Traduction.lire(f.appendingPathExtension("absent")) == nil)
    }

    @Test func uneDateSuitLOrdreDeLaRegion() {
        let jour = Date(timeIntervalSince1970: 1_780_228_800)   // 31 mai 2026, 12 h UTC
        func dit(_ langue: Langue, _ region: String) -> String {
            let f = DateFormatter(); f.timeZone = TimeZone(identifier: "UTC")
            Traduction.regler(f, motif: "EEEE d MMMM", langue: langue, locale: langue.locale(region: region))
            return f.string(from: jour)
        }
        #expect(dit(.francais, "FR") == "dimanche 31 mai")
        #expect(dit(.anglais, "US") == "Sunday, May 31")
        #expect(dit(.anglais, "GB").contains("31 May"))
    }

    @Test func lesDatesSuiventLaLangue() {
        #expect(Langue.francais.locale(region: "US").identifier == "fr_FR")
        #expect(Langue.anglais.locale(region: "FR").identifier == "en_FR" && Langue.anglais.locale(region: nil).identifier == "en_US")
    }
}
