import AppKit
import Darwin
import MonitorEngine
import Observation
import SwiftUI
import XCTest
@testable import AtelierDashboard

// BANC du coût des halos de la page Maison (PLAN §1.8 : « Page Maison, halos et fond, au repos ≤ 2 % »). Il ne joue que sur
// demande :
//
//   MESURE_CPU_MAISON=1 [MESURE_CPU_SECONDES=30] [MESURE_CPU_MAISON_DIR=<dossier>] swift test -c release -Xswiftc -enable-testing \
//       --filter MesureCpuMaisonTests          (release pour un chiffre qui compte : le debug rend les vues 3 à 10 fois plus lentes)
//
// Il monte la VRAIE page (`MaisonVue`, quatorze lampes + une prise, un volet, un capteur, avec le fond qui s'éclaire) dans une
// fenêtre réelle, la même page DEUX fois : lampes ÉTEINTES (ni halo ni lueur de fond : le plancher de la page) puis ALLUMÉES (le
// halo de chaque tuile et la lueur du fond), au repos ; puis allumées avec un changement de tous les niveaux toutes les 3 s (une
// scène). Trois lectures par état :
//
//   1. les ANIMATIONS vivantes dans l'arbre de calques à la fin du repos : la preuve que rien ne tourne en boucle (un halo qui
//      respire, un TimelineView) ; vaut sur n'importe quel écran ;
//   2. le coût d'un REDESSIN COMPLET de la page (`ImageRenderer`, médiane de 12) : ce que paie un changement, flous compris ;
//      vaut sur n'importe quel écran, ne dit rien du compositeur ;
//   3. le temps CPU du PROCESSUS sur la fenêtre de mesure (`getrusage`) : le chiffre du budget.
//
// ⚠ VALIDITÉ DU CHIFFRE 3 : il n'a de sens que si l'écran est ALLUMÉ et la session OUVERTE (`MesureCpuMusiqueTests` : écran en
// veille, SwiftUI met à jour en boucle ou pas du tout, ×3 d'écart mesuré le 23/11). Le banc le DIT sur chaque ligne et ne réveille
// jamais l'écran. ⚠ Le GPU n'est PAS mesuré (il faudrait `powermetrics`, root) : le banc donne ce qui le conditionne (aucune
// animation en boucle, un flou constant dont seule l'OPACITÉ change, le coût d'un redessin) et WindowServer se lit à côté avec
// `ps` pendant le banc (cf. `Scripts/banc-cpu.sh` du chantier CPU).
@MainActor
final class MesureCpuMaisonTests: XCTestCase {

    @Observable final class Pilote {
        var elements: [ElementRiche]
        var epoque = 1
        init(_ e: [ElementRiche]) { elements = e }
    }

    private struct Hote: View {
        let pilote: Pilote
        let p: Palette
        let etat: EtatMaison
        let envoyeur: EnvoyeurMaison
        var body: some View {
            let t = Forme.full.taille(grille: .mur)
            MaisonVue(p: p, elements: pilote.elements, epoque: pilote.epoque, forme: .full, grille: .mur, etat: etat, envoyeur: envoyeur)
                .frame(width: t.width, height: t.height)
                .backgroundPreferenceValue(LueursPageCle.self) { FondLueurs(lueurs: $0, claire: p.estClair) }
                .background(p.bg)
        }
    }

    private static let couleurs: [(Int, Int, Int)] = [(255, 214, 160), (255, 150, 90), (120, 170, 255), (214, 72, 150), (110, 200, 140)]
    private static let pieces = ["Salon", "Cuisine", "Chambre", "Bureau"]

    /// La page fictive : `allumees` ou non, les niveaux décalés de `decalage` (une scène les change tous).
    static func page(allumees: Bool, decalage: Int) -> [ElementRiche] {
        var liste: [ElementRiche] = (0..<14).map { i in
            let niveau = allumees ? 15 + (i * 13 + decalage) % 85 : 0
            let c = couleurs[i % couleurs.count]
            return ElementRiche(id: "lampe-\(i)", libelle: "Lampe \(i + 1)", piece: pieces[i % pieces.count],
                                genre: .variateur(variantes: VarianteRiche.allCases, allume: niveau > 0, niveau: niveau,
                                                  couleur: .rgb(c.0, c.1, c.2)),
                                basculer: "basculer-\(i)", regler: "regler-\(i)")
        }
        liste.append(ElementRiche(id: "prise", libelle: "Prise", piece: "Salon", genre: .interrupteur(allume: allumees), basculer: "basculer-prise"))
        liste.append(ElementRiche(id: "volet", libelle: "Volet", piece: "Chambre", genre: .volet(ouverture: 60), regler: "regler-volet"))
        liste.append(ElementRiche(id: "temp", libelle: "Température", piece: "Chambre",
                                  genre: .accessoire(AccessoireRiche(icone: "thermometer.medium", etat: .valeur(18.6, unite: "°C"), teinte: .ok))))
        return liste
    }

    private func animations(_ l: CALayer) -> Int {
        (l.animationKeys()?.count ?? 0) + (l.sublayers ?? []).reduce(0) { $0 + animations($1) }
    }

    private func cpuProcessus() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    private func mediane(_ v: [Double]) -> Double {
        let s = v.sorted()
        return s.isEmpty ? .nan : (s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2)
    }

    /// Le coût d'un redessin COMPLET, en ms (médiane de `n` rendus après 3 de chauffe).
    private func coutDUnRedessin(_ vue: some View, n: Int = 12) -> Double {
        func un() -> Double {
            let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let r = ImageRenderer(content: vue)
            r.scale = 1
            _ = r.cgImage
            return Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1_000_000
        }
        for _ in 0..<3 { _ = un() }
        return mediane((0..<n).map { _ in un() })
    }

    private struct Etat {
        let nom: String
        let allumees: Bool
        let sceneToutesLes3s: Bool
    }

    private struct Resultat {
        var nom = "", animations = 0, redessinMs = 0.0, cpuPct = 0.0, fiable = false, changements = 0
    }

    private func mesurer(_ e: Etat, secondes: Double) -> Resultat {
        let pilote = Pilote(Self.page(allumees: e.allumees, decalage: 0))
        let etat = EtatMaison()
        let envoyeur = EnvoyeurMaison(etat: etat) { commande, _, _ in .echec(.inconnue(commande)) }
        let hote = Hote(pilote: pilote, p: .night, etat: etat, envoyeur: envoyeur)
        let t = Forme.full.taille(grille: .mur)
        let vue = NSHostingView(rootView: hote)
        let fenetre = NSWindow(contentRect: NSRect(x: 40, y: 40, width: t.width, height: t.height), styleMask: [.borderless],
                               backing: .buffered, defer: false)
        fenetre.contentView = vue
        fenetre.isReleasedWhenClosed = false
        fenetre.orderFrontRegardless()
        defer { fenetre.orderOut(nil); fenetre.close() }

        RunLoop.current.run(until: Date().addingTimeInterval(4))   // chauffe : ressorts d'entrée, caches de texte
        let ecranAllume = CGDisplayIsActive(CGMainDisplayID()) != 0 && CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let visible = fenetre.occlusionState.contains(.visible)

        var r = Resultat()
        r.nom = e.nom
        r.fiable = ecranAllume && visible
        let avant = cpuProcessus(), t0 = Date()
        if e.sceneToutesLes3s {
            var d = 0
            while Date().timeIntervalSince(t0) < secondes {
                d += 17
                pilote.elements = Self.page(allumees: true, decalage: d)
                pilote.epoque += 1
                r.changements += 1
                RunLoop.current.run(until: Date().addingTimeInterval(3))
            }
        } else {
            RunLoop.current.run(until: Date().addingTimeInterval(secondes))
        }
        r.cpuPct = (cpuProcessus() - avant) / Date().timeIntervalSince(t0) * 100
        // Les animations qui vivent ENCORE : à lire APRÈS le repos (une scène vient de finir ses ressorts, 3 s plus tôt).
        r.animations = vue.layer.map { animations($0) } ?? -1
        r.redessinMs = coutDUnRedessin(Hote(pilote: pilote, p: .night, etat: etat, envoyeur: envoyeur))
        return r
    }

    func testMesure() throws {
        guard ProcessInfo.processInfo.environment["MESURE_CPU_MAISON"] != nil else { throw XCTSkip("MESURE_CPU_MAISON non posé") }
        Fonts.register()
        let secondes = Double(ProcessInfo.processInfo.environment["MESURE_CPU_SECONDES"] ?? "") ?? 30
        let etats = [Etat(nom: "lampes éteintes, au repos (plancher)", allumees: false, sceneToutesLes3s: false),
                     Etat(nom: "lampes allumées, au repos (halos + fond)", allumees: true, sceneToutesLes3s: false),
                     Etat(nom: "lampes allumées, une scène toutes les 3 s", allumees: true, sceneToutesLes3s: true)]
        let rs = etats.map { mesurer($0, secondes: secondes) }
        #if DEBUG
        let build = "DEBUG (chiffres CPU 3 à 10 fois trop hauts)"
        #else
        let build = "release"
        #endif
        var lignes = ["BANC DES HALOS DE LA PAGE MAISON — \(Date()) — fenêtre de \(Int(secondes)) s par état, 14 lampes + prise, volet, capteur",
                      "build: \(build)  charge: \(Self.charge())"]
        for r in rs {
            lignes.append(String(format: "%-46@ animations vivantes %2d   redessin complet %6.1f ms   cpu %5.2f %%%@%@",
                                 r.nom as NSString, r.animations, r.redessinMs, r.cpuPct,
                                 r.fiable ? "" : "  (CPU NON FIABLE : écran en veille ou fenêtre non affichée)",
                                 r.changements > 0 ? "  [\(r.changements) scènes]" : ""))
        }
        if rs.count == 3 {
            lignes.append(String(format: "coût des halos et du fond au repos : %+.2f %% de processeur, redessin complet %+.1f ms",
                                 rs[1].cpuPct - rs[0].cpuPct, rs[1].redessinMs - rs[0].redessinMs))
        }
        let texte = lignes.joined(separator: "\n")
        print(texte)
        if let dossier = ProcessInfo.processInfo.environment["MESURE_CPU_MAISON_DIR"] {
            try? FileManager.default.createDirectory(atPath: dossier, withIntermediateDirectories: true)
            try? (texte + "\n").write(toFile: dossier + "/maison-halos.txt", atomically: true, encoding: .utf8)
        }
        // Ce qui vaut partout : au repos rien ne tourne en boucle, halos allumés ou non.
        XCTAssertEqual(rs[0].animations, 0, "des animations vivent sur la page aux lampes éteintes")
        XCTAssertEqual(rs[1].animations, 0, "des animations vivent sur la page aux halos allumés : quelque chose tourne en boucle")
    }

    private static func charge() -> String {
        var l = [Double](repeating: 0, count: 3)
        guard getloadavg(&l, 3) > 0 else { return "?" }
        return String(format: "%.1f (1 min)", l[0])
    }
}
