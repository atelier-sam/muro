import Foundation
import Testing
@testable import MonitorEngine

// Pastille de la barre des menus (chantier CPU du 06/11) : mêmes règles de couleur que l'ancien label,
// et une valeur ÉGALE d'une seconde à l'autre tant que rien d'affiché ne change (c'est ce qui évite
// de réimprimer la pastille chaque seconde).
@Suite("PastilleMenu")
struct PastilleMenuTests {

    private func meta(_ id: String, critique: Bool = false) -> ServiceMeta {
        let json = """
        {"name":"\(id)","type":"http","critical":\(critique),"url":"https://\(id)","monitored_by":[]}
        """
        var m = try! JSONDecoder().decode(ServiceMeta.self, from: Data(json.utf8))
        m.id = id
        return m
    }

    private func service(_ id: String, _ statut: String, critique: Bool = false, verifie: TimeInterval = T0) -> Service {
        let json = #"{"status":"\#(statut)","last_check_ts":\#(verifie),"last_raw_status":""}"#
        let s = try! JSONDecoder().decode(ServiceState.self, from: Data(json.utf8))
        return Service(id: id, meta: meta(id, critique: critique), state: s)
    }

    private static let T0: TimeInterval = 1_000_000
    private func a(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: Self.T0 + s) }

    @Test func toutVaBienEstVertAvecLeCompte() {
        let p = PastilleMenu.calculer(services: [service("a", "ok"), service("b", "ok")],
                                      surveillanceFigee: false, now: a(10))
        #expect(p == PastilleMenu(teinte: .vert, ok: 2, total: 2))
    }

    @Test func uneSecondeDePlusDonneLaMemePastille() {
        let services = [service("a", "ok"), service("b", "down")]
        let p1 = PastilleMenu.calculer(services: services, surveillanceFigee: false, now: a(10))
        let p2 = PastilleMenu.calculer(services: services, surveillanceFigee: false, now: a(11))
        #expect(p1 == p2)
    }

    @Test func critiqueRougeAlerteOrangeInconnuNeutre() {
        #expect(PastilleMenu.calculer(services: [service("a", "ok"), service("b", "down", critique: true)],
                                      surveillanceFigee: false, now: a(10)).teinte == .rouge)
        #expect(PastilleMenu.calculer(services: [service("a", "ok"), service("b", "down")],
                                      surveillanceFigee: false, now: a(10)).teinte == .orange)
        #expect(PastilleMenu.calculer(services: [service("a", "ok"), service("b", "ok", verifie: 0)],
                                      surveillanceFigee: false, now: a(10)).teinte == .neutre)
    }

    @Test func figeeOuVideEstNeutreJamaisVert() {
        #expect(PastilleMenu.calculer(services: [service("a", "ok")], surveillanceFigee: true, now: a(10)).teinte == .neutre)
        #expect(PastilleMenu.calculer(services: [], surveillanceFigee: false, now: a(10)) == .vide)
    }

    @Test func leVieillissementChangeLaPastille() {
        // Le tick sert à CA : un « ok » qui n'est plus vérifié devient inconnu, la pastille change.
        let services = [service("a", "ok")]
        let frais = PastilleMenu.calculer(services: services, surveillanceFigee: false, now: a(10))
        let vieux = PastilleMenu.calculer(services: services, surveillanceFigee: false,
                                          now: a(Service.staleThreshold + 60))
        #expect(frais.teinte == .vert)
        #expect(vieux == PastilleMenu(teinte: .neutre, ok: 0, total: 1))
    }
}
