import Foundation
import Testing
@testable import MonitorEngine

// « Aucun service surveillé » (P4b) : le mur ne le dit que si c'est VRAI. Une installation neuve du produit public n'a pas de
// `services.yaml`, et la tuile tournait sans fin sur « Connexion aux services… ».
struct ServicesAConfigurerTests {

    private let avecUnServiceDuMac = Data("""
        services:
          - id: site
            name: Mon site
            type: http
            url: https://exemple.fr
            monitored_by: [mac]
        """.utf8)
    private let sansServiceDuMac = Data("""
        services:
          - id: nas
            name: NAS
            type: http
            url: https://nas.exemple.fr
            monitored_by: [serveur]
        """.utf8)

    @Test("un service rapporté par le moteur : jamais « aucun », quoi que dise le fichier")
    func unServiceRapporte() {
        #expect(!ServicesAConfigurer.verdict(rapportes: 1, copie: nil, copieAbsenteDitAucunService: true))
        #expect(!ServicesAConfigurer.verdict(rapportes: 3, copie: sansServiceDuMac, copieAbsenteDitAucunService: true))
    }

    @Test("fichier absent : « aucun » seulement quand la copie EST la source (fichier local), jamais pour une copie distante pas encore faite")
    func fichierAbsent() {
        #expect(ServicesAConfigurer.verdict(rapportes: 0, copie: nil, copieAbsenteDitAucunService: true))
        #expect(!ServicesAConfigurer.verdict(rapportes: 0, copie: nil, copieAbsenteDitAucunService: false))
    }

    @Test("fichier lu : « aucun » s'il ne déclare aucun service pour ce Mac ; un service du Mac, non")
    func fichierLu() {
        #expect(ServicesAConfigurer.verdict(rapportes: 0, copie: sansServiceDuMac, copieAbsenteDitAucunService: true))
        #expect(ServicesAConfigurer.verdict(rapportes: 0, copie: Data("services: []\n".utf8), copieAbsenteDitAucunService: true))
        #expect(!ServicesAConfigurer.verdict(rapportes: 0, copie: avecUnServiceDuMac, copieAbsenteDitAucunService: true))
    }

    @Test("fichier illisible : jamais « aucun » (il est illisible, pas vide)")
    func fichierIllisible() {
        #expect(!ServicesAConfigurer.verdict(rapportes: 0, copie: Data([0xFF, 0xFE]), copieAbsenteDitAucunService: true))
        #expect(!ServicesAConfigurer.verdict(rapportes: 0, copie: Data("services: [ouvert".utf8), copieAbsenteDitAucunService: true))
    }

    @Test("sur une source locale : fichier absent puis écrit, lu à chaque appel")
    func surUneSourceLocale() throws {
        let dossier = FileManager.default.temporaryDirectory.appending(path: "services-a-configurer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dossier) }
        let source = SourceConfigurationLocale(fichier: dossier.appending(path: "services.yaml"))
        #expect(source.copieAbsenteDitAucunService)
        #expect(ServicesAConfigurer.verdict(rapportes: 0, source: source))
        try avecUnServiceDuMac.write(to: source.copieLocale)
        #expect(!ServicesAConfigurer.verdict(rapportes: 0, source: source))
    }
}
