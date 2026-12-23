import Foundation
import SwiftUI
import Testing
@testable import AtelierDashboard

// Capsule des services de la scène Ambient (retour du 07/10 : « pk je voi plus l'état des conteneurs
// depuis la page musique »). Elle se cachait dès qu'un service tombait : précisément quand il fallait
// la voir.
@Suite struct CapsuleServicesTests {

    private func etat(_ statuts: [(String, ServiceItem.Status)]) -> DisplayState {
        var d = DisplayState.mock
        d.services = statuts.map { ServiceItem(name: $0.0, status: $0.1, meta: "") }
        return d
    }

    @Test func unServiceTombeEstNommeEnOrange() {
        let d = etat([("Plex", .down), ("Gitea", .ok), ("NATS", .ok)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false)
                == CapsuleServices(texte: "Plex en panne · 2/3", teinte: .panne))
    }

    @Test func plusieursPannesSontComptees() {
        let d = etat([("Plex", .down), ("Gitea", .down), ("NATS", .warn)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false)
                == CapsuleServices(texte: "2 services en panne · 1/3", teinte: .panne))
    }

    @Test func laPannePasseAvantCeQuiEstASurveiller() {
        let d = etat([("Plex", .warn), ("Gitea", .down)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false)?.teinte == .panne)
    }

    @Test func aSurveillerEnAmbre() {
        let d = etat([("Plex", .warn), ("Gitea", .ok)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false)
                == CapsuleServices(texte: "1 à surveiller · 2/2", teinte: .doute))
    }

    @Test func toutVaBien() {
        let d = etat([("Plex", .ok), ("Gitea", .ok)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false)
                == CapsuleServices(texte: "Tout va bien · 2/2", teinte: .bien))
    }

    @Test func unFluxQuOnNePeutPlusCroireNeDitJamaisToutVaBien() {
        let d = etat([("Plex", .ok)])
        #expect(CapsuleServices.pour(d, aveugle: true, perime: false)
                == CapsuleServices(texte: "Surveillance en pause", teinte: .doute))
        #expect(CapsuleServices.pour(d, aveugle: false, perime: true)
                == CapsuleServices(texte: "États des services périmés", teinte: .doute))
    }

    // Défaut de sonde (04/11/2026) : le Mac ne pouvait plus ouvrir de connexion, 30 services peints en
    // panne. La capsule de l'Ambient dit la cause, en ambre, au lieu de « 30 services en panne ».
    @Test func unDefautDeSondeNeDitJamaisUnePanneNiToutVaBien() {
        let d = etat([("Plex", .warn), ("Gitea", .warn)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false, defautDeSonde: true)
                == CapsuleServices(texte: "Le Mac ne peut plus sonder", teinte: .doute))
        let sain = etat([("Plex", .ok)])
        #expect(CapsuleServices.pour(sain, aveugle: false, perime: false, defautDeSonde: true)?.teinte == .doute)
    }

    @Test func desSondesSuspectesSontNommeesEnAmbre() {
        let d = etat([("Plex", .ok)])
        #expect(CapsuleServices.pour(d, aveugle: false, perime: false, sondesSuspectes: true)
                == CapsuleServices(texte: "Sondes en cause", teinte: .doute))
    }

    @Test func prioriteAveugleDefautSuspectesPerime() {
        let d = etat([("Plex", .ok)])
        func texte(_ a: Bool, _ s: Bool, _ u: Bool, _ p: Bool) -> String? {
            CapsuleServices.pour(d, aveugle: a, perime: p, defautDeSonde: s, sondesSuspectes: u)?.texte
        }
        #expect(texte(true, true, true, true) == "Surveillance en pause")
        #expect(texte(false, true, true, true) == "Le Mac ne peut plus sonder")
        #expect(texte(false, false, true, true) == "Sondes en cause")
        #expect(texte(false, false, false, true) == "États des services périmés")
        #expect(texte(false, false, false, false) == "Tout va bien · 1/1")
    }

    @Test func aucunServiceConnuNeDitRien() {
        #expect(CapsuleServices.pour(etat([]), aveugle: false, perime: false) == nil)
    }

    // MARK: La pastille de l'en-tête du Dashboard (27/11) : la MÊME capsule que l'Ambient, une seule source

    /// La table des causes (`BandeauFlux`) a quatre titres ; la capsule en tire son texte sans le recopier.
    private func flux(_ bits: Int, age: TimeInterval = 600) -> BandeauFlux? {
        BandeauFlux.pour(aveugle: bits & 1 != 0, defautDeSonde: bits & 2 != 0, sondesSuspectes: bits & 4 != 0,
                         perime: bits & 8 != 0, ageSeconds: age)
    }

    @Test func laCapsuleDUnFluxEstLeTitreDeLaTableEnAmbre() throws {
        for bits in 1..<16 {
            let f = try #require(flux(bits))
            let c = CapsuleServices(flux: f)
            #expect(c.texte == f.titre, "combinaison \(bits)")
            #expect(c.teinte == .doute, "un flux qu'on ne peut plus croire est ambre, jamais une panne (\(bits))")
        }
    }

    /// L'Ambient et la pastille du Dashboard disent la même chose sur les 16 combinaisons, et sans flux douteux jamais un
    /// titre de flux.
    @Test func lAmbientEtLaPastilleDisentLaMemeChose() throws {
        let d = etat([("Plex", .ok)])
        let titres = Set((1..<16).compactMap { flux($0)?.titre })
        for bits in 0..<16 {
            let pour = CapsuleServices.pour(d, aveugle: bits & 1 != 0, perime: bits & 8 != 0,
                                            defautDeSonde: bits & 2 != 0, sondesSuspectes: bits & 4 != 0)
            if let f = flux(bits) {
                #expect(pour == CapsuleServices(flux: f), "combinaison \(bits)")
            } else {
                let capsule = try #require(pour)
                #expect(capsule == CapsuleServices(texte: "Tout va bien · 1/1", teinte: .bien))
                #expect(!titres.contains(capsule.texte))
            }
        }
    }

    /// Le titre ne dépend pas de l'âge (celui-ci ne sert qu'à la phrase de la carte) : l'Ambient le construit avec 0.
    @Test func leTitreNeDependPasDeLAge() throws {
        for bits in 1..<16 {
            let recent = try #require(flux(bits, age: 0))
            let ancien = try #require(flux(bits, age: 86_400))
            #expect(recent.titre == ancien.titre, "combinaison \(bits)")
        }
    }

    @Test func lesQuatreTitresDuFluxPassentSurDeuxLignesSansMotSeul() {
        #expect(CapsuleServices(texte: "Surveillance en pause", teinte: .doute).lignes == ["Surveillance", "en pause"])
        #expect(CapsuleServices(texte: "Le Mac ne peut plus sonder", teinte: .doute).lignes == ["Le Mac ne peut", "plus sonder"])
        #expect(CapsuleServices(texte: "Sondes en cause", teinte: .doute).lignes == ["Sondes", "en cause"])
        #expect(CapsuleServices(texte: "États des services périmés", teinte: .doute).lignes == ["États des", "services périmés"])
    }

    @Test func lesLignesRemisesBoutABoutRedonnentLeTexte() {
        let textes = ["Surveillance en pause", "Le Mac ne peut plus sonder", "Sondes en cause", "États des services périmés",
                      "Plex en panne · 2/3", "Tout va bien · 2/2", "Pause", "Un deux", "", "Antidisestablishmentarianisme"]
        for t in textes {
            let l = CapsuleServices(texte: t, teinte: .bien).lignes
            #expect(l.joined(separator: " ") == t, "« \(t) »")
            #expect(l.count <= 2, "« \(t) » : \(l)")
        }
    }

    /// Un texte court reste sur une ligne ; un seul mot long aussi (on ne coupe jamais un mot).
    @Test func unTexteCourtOuUnMotSeulResteSurUneLigne() {
        #expect(CapsuleServices(texte: "Tout va bien", teinte: .bien).lignes == ["Tout va bien"])
        #expect(CapsuleServices(texte: "Antidisestablishmentarianisme", teinte: .bien).lignes == ["Antidisestablishmentarianisme"])
    }

    /// La table des teintes est celle de la palette, la même pour l'Ambient et la pastille du Dashboard.
    @Test func lesTeintesSontCellesDeLaPalette() {
        for p in [Palette.day, Palette.night] {
            #expect(p.couleur(.panne) == p.accent)
            #expect(p.couleur(.doute) == p.gold)
            #expect(p.couleur(.bien) == p.moss)
        }
    }
}
