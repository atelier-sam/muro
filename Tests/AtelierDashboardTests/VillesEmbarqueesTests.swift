import CryptoKit
import Foundation
import MonitorEngine
import Testing
@testable import AtelierDashboard

// La liste de villes embarquée, sur le vrai fichier que l'app publique emporte (`Scripts/villes.py`).

@Suite(.serialized) struct VillesEmbarqueesTests {
    private static let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let donnees = try! Data(contentsOf: racine.appending(path: "Sources/AtelierDashboard/Resources/villes.bin"))
    private static let liste = ListeVilles(compresse: donnees)

    private func noms(_ saisie: String, _ langue: Langue = .francais) throws -> [String] {
        try #require(Self.liste).chercher(saisie, nombre: 8, langue: langue).map(\.lieu.nom)
    }

    @Test func leFichierEstCeluiDuScriptEtTientSousTroisMo() throws {
        let sha = SHA256.hash(data: Self.donnees).map { String(format: "%02x", $0) }.joined()
        #expect(try String(contentsOf: Self.racine.appending(path: "Scripts/villes.sha256"), encoding: .utf8).hasPrefix(sha))
        #expect(Self.donnees.count <= 3_000_000)
        #expect(try #require(Self.liste).nombre > 60_000)
        #expect(VillesEmbarquees.ressource() != nil, "la ressource n'est pas dans le paquet")
    }

    @Test func laMemeVilleDansLesDeuxLangues() throws {
        let l = try #require(Self.liste)
        let a = try #require(l.chercher("Londres", nombre: 8, langue: .francais).first), b = try #require(l.chercher("london", nombre: 8, langue: .francais).first)
        #expect(a == b && a.lieu.nom == "Londres" && a.lieu.fuseau == "Europe/London" && a.precision.hasSuffix("Royaume-Uni"))
        let c = try #require(l.chercher("londres", nombre: 8, langue: .anglais).first)
        #expect(c.id == a.id && c.lieu.nom == "London" && c.precision.hasSuffix("United Kingdom"))
        #expect(abs(a.lieu.latitude - 51.51) < 0.02 && abs(a.lieu.longitude + 0.13) < 0.02)
    }

    @Test func niAccentNiTiretNiMajusculeNeComptent() throws {
        for saisie in ["Saint-Étienne", "saint etienne", "SAINT ETIENNE", "saint  étienne"] {
            #expect(try noms(saisie).first == "Saint-Étienne", "\(saisie)")
        }
        #expect(try noms("l'hay les roses").first == "L'Haÿ-les-Roses")
        #expect(try noms("zurich").first == "Zurich")
    }

    @Test func leNomEntierPuisLeDebutDeMotPuisLaPopulation() throws {
        #expect(try noms("Paris").first == "Paris" && noms("Annecy").first == "Annecy" && noms("Lyon").first == "Lyon")
        let mars = try noms("marsei")
        #expect(mars.first == "Marseille" && mars.count <= 8)
        // Sans le nom entier d'abord, une petite ville au nom court serait noyée sous les grandes qui commencent pareil.
        #expect(try noms("eu").first == "Eu" && noms("gap").first == "Gap")
        let york = try noms("york", .anglais)
        #expect(york.first == "York" && york.contains("New York"))
        // Le milieu d'un mot ne passe jamais devant : « Charleston » est bien plus peuplée qu'Arles.
        #expect(try noms("arles").first == "Arles")
    }

    @Test func rienTrouveEtSaisieVide() throws {
        #expect(try noms("zzzqx").isEmpty && noms("--").isEmpty && noms("a").isEmpty)
    }

    @Test func leDepartementDistingueLesHomonymes() throws {
        let l = try #require(Self.liste).chercher("Saint-Flour", nombre: 8, langue: .francais)
        #expect(l.first?.precision == "Cantal, France")
    }

    @Test func unFichierAbimeNeFaitPasTomberLApp() {
        #expect(ListeVilles(compresse: Self.donnees.prefix(1000)) == nil && ListeVilles(compresse: Data()) == nil)
    }

    @Test func laRechercheDuProduitDitQuandElleNeTrouvePas() async {
        let g = GeocodageMeteo.villesEmbarquees
        #expect(g.nombre == 8)
        #expect(await g.chercher("zzzqx") == .aucun)
        let m = await RechercheLieuModele(geocodage: g, attente: .zero)
        await m.saisir("zzzqx")
        await m.attendre()
        #expect(await m.phrase == "Pas de ville à ce nom. Essaie la plus proche, ou Ma position.")
        await m.saisir("saint")
        await m.attendre()
        #expect(await m.lieux.count == 8)
    }

    /// Le temps se lit sur une construction optimisée : `MESURE_VILLES=1 swift test -c release --filter VillesEmbarquees`.
    @Test func mesure() throws {
        let horloge = ContinuousClock()
        let ouverture = horloge.measure { _ = ListeVilles(compresse: Self.donnees) }
        let l = try #require(Self.liste)
        var pire = Duration.zero
        for saisie in ["pa", "sa", "saint", "londres", "new york", "zzzqx", "a l"] {
            let t = horloge.measure { _ = l.chercher(saisie, nombre: 8, langue: .francais) }
            print("villes « \(saisie) » : \(t)")
            pire = max(pire, t)
        }
        print("villes : \(l.nombre), ouverture \(ouverture), pire recherche \(pire)")
        if ProcessInfo.processInfo.environment["MESURE_VILLES"] != nil { #expect(pire < .milliseconds(30)) }
    }
}
