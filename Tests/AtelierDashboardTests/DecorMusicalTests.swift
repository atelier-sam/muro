import AppKit
import SwiftUI
import QuartzCore
import XCTest
@testable import AtelierDashboard

// Le décor musical joué par Core Animation (chantier #13, 16/11) : l'onde du Dashboard et le halo de la page Ambient
// tenaient l'app à ~17 % de CPU en lecture. Ces tests prouvent que la forme Core Animation montre la MÊME chose que la
// forme SwiftUI des captures (géométrie pure, puis au pixel), et qu'une vue réelle pose ses boucles, réagit, et s'arrête.
//
// L'onde plus vivante (28/11 : « J'aime bien les rythmes, mais il faut juste que ça soit plus vivant ») : la musique
// relue 30 fois par seconde, le flou jamais étiré (photos à plusieurs hauteurs), chaque vague à sa façon, plus vite
// quand la musique s'emporte, des crêtes inégales.
@MainActor
final class DecorMusicalTests: XCTestCase {

    // MARK: - L'onde : une bande qui défile reproduit exactement l'onde calculée

    func testLaBandeDecaleeReproduitLOndeAChaqueInstant() {
        let w = 1280.0, h = 230.0
        for vague in PlanOnde.vagues {
            for t in [0.0, 0.7, 3.2, 9.9, 17.5, 123.4] {
                let d = PlanOnde.decalage(t: t, largeur: w, vague: vague)
                for x in stride(from: 0.0, through: w, by: 37) {
                    // Le point de la photo (prise à t = 0) qui se trouve en x après le décalage d : vague ET relief.
                    let photo = PlanOnde.y(x: x - d, largeur: w, hauteurZone: h, t: 0, vague: vague, ampleur: 1)
                    let calcule = PlanOnde.y(x: x, largeur: w, hauteurZone: h, t: t, vague: vague, ampleur: 1)
                    XCTAssertEqual(photo, calcule, accuracy: 1e-6, "vague \(vague.frequence), t = \(t), x = \(x)")
                }
            }
        }
    }

    func testLaBandeCouvreToujoursToutLaZone() {
        let w = 1280.0
        for vague in PlanOnde.vagues {
            let b = PlanOnde.bande(largeur: w, vague: vague)
            for k in 0...40 {
                let d = b.fin * Double(k) / 40
                XCTAssertLessThanOrEqual(b.xDebut + d, 1e-9, "bord gauche découvert (vague \(vague.frequence))")
                XCTAssertGreaterThanOrEqual(b.xFin + d, w - 1e-9, "bord droit découvert (vague \(vague.frequence))")
            }
            // Le décalage joué par le serveur de rendu reste dans [0, fin].
            for t in stride(from: 0.0, through: 60, by: 0.37) {
                let d = PlanOnde.decalage(t: t, largeur: w, vague: vague)
                XCTAssertTrue(b.fin < 0 ? (d <= 0 && d >= b.fin) : (d >= 0 && d <= b.fin), "t = \(t) : \(d)")
            }
        }
    }

    func testLeRaccordDeLaBoucleNeSeVoitPas() {
        // Au bout d'une période de MOTIF, la bande montre exactement l'image de son départ (vague et relief) : la boucle
        // recommence sans saut.
        let w = 1280.0, h = 230.0
        for vague in PlanOnde.vagues {
            let fin = PlanOnde.bande(largeur: w, vague: vague).fin
            for x in stride(from: 0.0, through: w, by: 23) {
                XCTAssertEqual(PlanOnde.y(x: x - fin, largeur: w, hauteurZone: h, t: 0, vague: vague, ampleur: 1.1),
                               PlanOnde.y(x: x, largeur: w, hauteurZone: h, t: 0, vague: vague, ampleur: 1.1), accuracy: 1e-6)
            }
            XCTAssertEqual(abs(PlanOnde.decalage(t: PlanOnde.dureeMotif(vague) * 0.999_999, largeur: w, vague: vague)),
                           abs(fin), accuracy: 0.01)
        }
    }

    // MARK: - Relief et bornes

    func testLesCretesNeMontentPasPartoutPareilEtNeDepassentJamaisLaZone() {
        let w = 1280.0, h = 230.0
        for vague in PlanOnde.vagues {
            // Le relief de la maquette : 0,82 ± 0,28.
            let reliefs = stride(from: 0.0, to: PlanOnde.periodeMotif(largeur: w, vague: vague), by: 3)
                .map { PlanOnde.relief(xi: $0, largeur: w, vague: vague) }
            XCTAssertGreaterThanOrEqual(reliefs.min()!, 0.54 - 1e-9)
            XCTAssertLessThanOrEqual(reliefs.max()!, 1.10 + 1e-9)
            XCTAssertGreaterThan(reliefs.max()! - reliefs.min()!, 0.4, "un relief qui ne varie pas : toutes les crêtes pareilles")

            // Les crêtes successives (x où la bosse vaut 1) n'ont pas toutes la même hauteur.
            let p = PlanOnde.periode(largeur: w, vague: vague)
            let cretes = (0..<vague.periodesRelief).map { n -> Double in
                let xi = p / 4 + Double(n) * p   // sin(2π xi / P) = 1
                return PlanOnde.crete(ampleur: 1, relief: PlanOnde.relief(xi: xi, largeur: w, vague: vague), vague: vague)
            }
            XCTAssertGreaterThan(cretes.max()! - cretes.min()!, 0.1, "vague \(vague.frequence) : crêtes \(cretes)")

            // Jamais au-dessus de la zone, même à la musique la plus forte et au réglage le plus haut.
            for a in [PlanOnde.ampleurMin, 1, vague.ampleurMax, vague.ampleurMax * 1.5] {
                for t in [0.0, 4.4, 31.7] {
                    for x in stride(from: -200.0, through: w + 200, by: 7) {
                        let y = PlanOnde.y(x: x, largeur: w, hauteurZone: h, t: t, vague: vague, ampleur: a)
                        XCTAssertGreaterThanOrEqual(y, 0, "la crête sort de la zone (a = \(a))")
                        XCTAssertLessThanOrEqual(y, h)
                    }
                }
            }
        }
    }

    func testLesPhotosCouvrentToutCeQueLaMusiquePeutDemander() {
        let fort = AudioLevels(level: 1, bass: 1)
        XCTAssertEqual(PlanOnde.ampleur(fort, dynamisme: 1), PlanOnde.vagues[0].ampleurMax, accuracy: 1e-9)
        XCTAssertEqual(PlanOnde.ciblePetite(fort, dynamisme: 1), PlanOnde.vagues[1].ampleurMax, accuracy: 1e-9)
        XCTAssertEqual(PlanOnde.ampleur(.zero, dynamisme: 0.6), PlanOnde.ampleurMin, accuracy: 1e-9, "le socle visible en silence")
        XCTAssertEqual(PlanOnde.ciblePetite(.zero, dynamisme: 0.6), PlanOnde.ampleurMin, accuracy: 1e-9)
        for vague in PlanOnde.vagues {
            XCTAssertEqual(PlanOnde.ampleurPhoto(0, vague: vague), PlanOnde.ampleurMin, accuracy: 1e-9)
            XCTAssertEqual(PlanOnde.ampleurPhoto(PlanOnde.niveauxPhoto - 1, vague: vague), vague.ampleurMax, accuracy: 1e-9)
            // Deux photos voisines : moins de 26 pt d'écart de crête sur 230 (sous le flou de 36 pt, un seul bord).
            let ecart = 230 * vague.hauteur * 1.1 * (PlanOnde.ampleurPhoto(1, vague: vague) - PlanOnde.ampleurPhoto(0, vague: vague))
            XCTAssertLessThan(ecart, 26, "vague \(vague.frequence) : \(ecart) pt entre deux photos")
        }
    }

    func testLaPileDeCouchesMontreExactementLInterpolationEntreDeuxPhotos() {
        // Photo du bas (alpha a) puis la couche d'écart à l'opacité f : a + f·d·(1 − a) doit valoir a + f·(b − a).
        for a in stride(from: 0.0, through: 0.7, by: 0.05) {
            for b in stride(from: a, through: 0.7, by: 0.05) {
                let d = PlanOnde.alphaEcart(bas: a, haut: b)
                for f in [0.0, 0.25, 0.5, 0.9, 1] {
                    XCTAssertEqual(a + f * d * (1 - a), a + f * (b - a), accuracy: 1e-9)
                }
            }
        }
        // Les opacités des couches : socle plein, couches pleines sous le rang, la suivante en fraction, rien au-dessus.
        XCTAssertEqual((0..<PlanOnde.niveauxPhoto).map { PlanOnde.opaciteCouche($0, rang: 2.25) }, [1, 1, 1, 0.25, 0, 0, 0, 0])
        XCTAssertEqual((0..<PlanOnde.niveauxPhoto).map { PlanOnde.opaciteCouche($0, rang: 0) }, [1, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(PlanOnde.rang(ampleur: 9, vague: PlanOnde.vagues[0]), Double(PlanOnde.niveauxPhoto - 1))
        XCTAssertEqual(PlanOnde.rang(ampleur: 0.1, vague: PlanOnde.vagues[0]), 0)
    }

    // MARK: - Réaction : chaque vague à sa façon

    func testLeLissageNeDependPasDeLaCadence() {
        let unPas = PlanOnde.lisser(0.5, vers: 1, dt: 1.0 / 30, constante: 0.15)
        let deuxPas = PlanOnde.lisser(PlanOnde.lisser(0.5, vers: 1, dt: 1.0 / 60, constante: 0.15), vers: 1, dt: 1.0 / 60, constante: 0.15)
        XCTAssertEqual(unPas, deuxPas, accuracy: 1e-12)
        XCTAssertEqual(PlanOnde.lisser(0.3, vers: 1, dt: 0, constante: 0.15), 0.3, "un pas nul ne bouge rien")
    }

    func testLaPetiteVagueMonteEn015EtRedescendEn05() {
        let lv = AudioLevels(level: 1, bass: 0)
        let cible = PlanOnde.ciblePetite(lv, dynamisme: 0.6)
        var r = PlanOnde.Reaction.silence
        // 0,15 s ne tombe pas sur un nombre entier de lectures à 30 Hz (4,5) : 5 pas de 0,03 s, même durée.
        for _ in 0..<5 { r = PlanOnde.pas(r, lv, dynamisme: 0.6, dt: 0.03) }
        XCTAssertEqual((r.petite - 0.5) / (cible - 0.5), 1 - exp(-1), accuracy: 0.01, "montée : 63 % en 0,15 s")
        XCTAssertEqual(r.grande, PlanOnde.ampleur(lv, dynamisme: 0.6), accuracy: 1e-12, "la grande ne se lisse pas")
        let haut = r.petite
        for _ in 0..<Int(0.5 * PlanOnde.cadence) { r = PlanOnde.pas(r, .zero, dynamisme: 0.6, dt: 1 / PlanOnde.cadence) }
        XCTAssertEqual((haut - r.petite) / (haut - 0.5), 1 - exp(-1), accuracy: 0.01, "descente : 63 % en 0,5 s")
        XCTAssertEqual(r.grande, 0.5, accuracy: 1e-12, "la grande retombe aussitôt")
    }

    func testLesVaguesCoulentPlusViteQuandLaMusiqueSEmporteSansSaut() {
        var r = PlanOnde.Reaction.silence
        XCTAssertEqual(r.vitesseRelative, 1)
        var precedente = r.vitesseRelative
        for _ in 0..<Int(4 * PlanOnde.cadence) {
            r = PlanOnde.pas(r, AudioLevels(level: 1, bass: 1), dynamisme: 0.6, dt: 1 / PlanOnde.cadence)
            // Lissé sur 0,8 s : d'une lecture à l'autre la vitesse bouge de 3 % au plus (jamais un à-coup).
            XCTAssertLessThan(r.vitesseRelative - precedente, 0.033)
            precedente = r.vitesseRelative
        }
        XCTAssertEqual(r.vitesseRelative, 1 + PlanOnde.emportement, accuracy: 0.02, "à fond : × 1,8")
    }

    /// La musique simulée comme `AudioAnalyzer` (~94 tampons/s, attaque 0,6, relâche 0,08 pour les basses et 0,10 pour
    /// le niveau) : des coups à 118 battements par minute, de 70 ms, de force variable (mêmes valeurs à chaque essai).
    private struct Musique {
        var env = AudioLevels.zero
        let coups: [(debut: Double, force: Double)]
        init() {
            var graine: UInt64 = 0x5EED, debut = 0.31
            var c: [(Double, Double)] = []
            for _ in 0..<60 {
                graine = graine &* 6364136223846793005 &+ 1442695040888963407
                c.append((debut, 0.72 + 0.28 * Double(graine >> 33) / Double(1 << 31)))
                debut += 60.0 / 118
            }
            coups = c
        }
        mutating func tampon(_ t: Double) {
            let coup = coups.first { t >= $0.debut && t < $0.debut + 0.07 }
            let tb = coup?.force ?? 0.1, tl = 0.4 + (coup == nil ? 0 : 0.18)
            env.level += (tl - env.level) * (tl > env.level ? 0.6 : 0.10)
            env.bass += (tb - env.bass) * (tb > env.bass ? 0.6 : 0.08)
        }
    }

    /// Pour chaque coup, la part de sa montée que l'onde montre en lisant la musique `parSeconde` fois par seconde.
    private func partsVues(parSeconde: Double) -> [Double] {
        var m = Musique()
        var r = PlanOnde.Reaction.silence
        let dtTampon = 1.0 / 94, dtLecture = 1 / parSeconde
        var t = 0.0, prochaineLecture = 0.0
        var vraies: [(t: Double, a: Double)] = [], lues: [(t: Double, a: Double)] = []
        while t < m.coups.last!.debut + 0.6 {
            m.tampon(t)
            vraies.append((t, PlanOnde.ampleur(m.env, dynamisme: 0.6)))
            if t >= prochaineLecture {
                r = PlanOnde.pas(r, m.env, dynamisme: 0.6, dt: dtLecture)
                lues.append((t, r.grande))
                prochaineLecture += dtLecture
            }
            t += dtTampon
        }
        return m.coups.map { c in
            let socle = vraies.last { $0.t < c.debut }?.a ?? 0.5
            let fenetre = { (p: (t: Double, a: Double)) in p.t >= c.debut && p.t < c.debut + 0.3 }
            let sommet = vraies.filter(fenetre).map(\.a).max() ?? socle
            let vu = lues.filter(fenetre).map(\.a).max() ?? socle
            return (vu - socle) / max(sommet - socle, 1e-9)
        }
    }

    func testChaqueCoupEstVuA30HzPasA10Hz() {
        let a30 = partsVues(parSeconde: PlanOnde.cadence)
        let a10 = partsVues(parSeconde: 10)
        print("ONDE coups vus à 30 Hz : min \(String(format: "%.2f", a30.min()!)) ; à 10 Hz : min \(String(format: "%.2f", a10.min()!)), "
              + "\(a10.filter { $0 < 0.9 }.count)/\(a10.count) sous 90 %")
        XCTAssertGreaterThanOrEqual(a30.min()!, 0.9, "à 30 Hz un coup est vu à moins de 90 % de son sommet")
        // Le témoin : à 10 Hz (le mur du 16 au 28/11), des coups sont pris à moitié. Sans cela le test ne prouve rien.
        XCTAssertGreaterThan(a10.filter { $0 < 0.9 }.count, a10.count / 5, "à 10 Hz tous les coups seraient vus : témoin mort")
        XCTAssertEqual(PlanOnde.cadence, 30, "la cadence de l'onde")
    }

    // MARK: - Le halo : les boucles démarrent à la phase de chaque blob

    func testLesBouclesDuHaloSontALaPhaseDeLaFormeSwiftUI() {
        for i in 0..<PlanHalo.ancrages.count {
            let ph = PlanHalo.phase(i)
            XCTAssertEqual(sin(PlanHalo.omegaX * -PlanHalo.avanceX(i) + ph), -1, accuracy: 1e-9)
            XCTAssertEqual(cos(PlanHalo.omegaY * -PlanHalo.avanceY(i) + ph * 1.4), -1, accuracy: 1e-9)
            XCTAssertEqual(sin(PlanHalo.omegaSouffle * -PlanHalo.avanceSouffle(i) + ph), -1, accuracy: 1e-9)
        }
        // Une demi-période de boucle = une demi-période de la sinusoïde.
        XCTAssertEqual(PlanHalo.demiPeriodeX * 2 * PlanHalo.omegaX, 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(PlanHalo.demiPeriodeY * 2 * PlanHalo.omegaY, 2 * .pi, accuracy: 1e-9)
    }

    func testLaMusiqueAmplifieLaDeriveEtGonfleLeBlobCommeLaFormeSwiftUI() {
        // Core Animation : la dérive vit sous la couche « ampli » (échelle a) ; la taille est ramenée par « gonfle » (g/a).
        let r = 0.7
        let a = PlanHalo.ampleurDerive(reaction: r)
        let base = PlanHalo.derive(1, t: 4, largeur: 1280, hauteur: 720, reaction: 0)
        let musicale = PlanHalo.derive(1, t: 4, largeur: 1280, hauteur: 720, reaction: r)
        XCTAssertEqual(Double(musicale.width), Double(base.width) * a, accuracy: 1e-6)
        XCTAssertEqual(Double(musicale.height), Double(base.height) * a, accuracy: 1e-6)
        let tailleCA = a * (PlanHalo.gonflement(reaction: r) / a)
        XCTAssertEqual(tailleCA, PlanHalo.gonflement(reaction: r), accuracy: 1e-9)
    }

    func testLAvanceDUneBoucleEstRameneeDansSonCycle() {
        let g = Mouvement.boucleCA([Mouvement.animationCA(chemin: "opacity", de: 0, vers: 1)], demiPeriode: 2, avance: -9)
        XCTAssertEqual(g.timeOffset, 3, accuracy: 1e-9)       // −9 mod 4
        XCTAssertTrue(g.autoreverses)
        XCTAssertEqual(g.repeatCount, .infinity)
    }

    func testChangerLaVitesseNeFaitPasSauterLaPhase() {
        let couche = CALayer()
        Mouvement.changerVitesseCA(couche, vitesse: 1.6)
        let avant = couche.convertTime(CACurrentMediaTime(), from: nil)
        Mouvement.changerVitesseCA(couche, vitesse: 1.1)
        let apres = couche.convertTime(CACurrentMediaTime(), from: nil)
        XCTAssertEqual(apres, avant, accuracy: 0.005, "le temps local saute au changement de vitesse : le motif sauterait")
        let t0 = CACurrentMediaTime(), l0 = couche.convertTime(t0, from: nil)
        XCTAssertEqual(couche.convertTime(t0 + 2, from: nil) - l0, 2.2, accuracy: 1e-6, "le temps local avance à la vitesse posée")
        Mouvement.remettreTempsCA(couche)
        XCTAssertEqual(couche.speed, 1)
        XCTAssertEqual(couche.timeOffset, 0)
    }

    // MARK: - Vues réelles

    private func fenetre(_ vue: NSView, taille: CGSize) -> NSWindow {
        let f = NSWindow(contentRect: CGRect(origin: .zero, size: taille), styleMask: .borderless,
                         backing: .buffered, defer: false)
        f.isReleasedWhenClosed = false
        vue.frame = CGRect(origin: .zero, size: taille)
        f.contentView = vue
        vue.layoutSubtreeIfNeeded()
        return f
    }

    private func attendues(_ k: Int, _ a: Double) -> [Double] {
        let u = PlanOnde.rang(ampleur: a, vague: PlanOnde.vagues[k])
        return (0..<PlanOnde.niveauxPhoto).map { PlanOnde.opaciteCouche($0, rang: u) }
    }

    private func assertOpacites(_ vue: VueOndeCA, _ k: Int, _ a: Double, _ message: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        for (o, e) in zip(vue.opacites(k), attendues(k, a)) {
            XCTAssertEqual(o, e, accuracy: 1e-5, message, file: file, line: line)
        }
    }

    func testLOndeReelleDefileReagitChaqueVagueASaFaconEtSArrete() throws {
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        let niveaux = AudioLevels(level: 0.5, bass: 0.8)
        vue.niveaux = { niveaux }
        let debut = Date()
        let f = fenetre(vue, taille: CGSize(width: 1280, height: 230))
        defer { f.close() }
        vue.layout()
        // Les photos se prennent une fois par TAILLE (au premier affichage) ; une autre pochette ne fait que re-teinter.
        attendreTeinte(vue)
        print("ONDE photos (2 vagues × \(PlanOnde.niveauxPhoto) hauteurs) prêtes en \(Int(Date().timeIntervalSince(debut) * 1000)) ms, "
              + "plus long morceau sur le fil principal \(Int(vue.plusLongBlocage * 1000)) ms")
        let t1 = Date()
        vue.couleur = .systemBlue
        vue.layout()
        let filPrincipal = Date().timeIntervalSince(t1)
        XCTAssertTrue(vue.teinteEnCours, "la re-teinte se calcule hors du fil principal")
        XCTAssertTrue(vue.photosPosees, "pendant la re-teinte, les anciennes images restent : jamais une onde absente")
        attendreTeinte(vue)
        print("ONDE re-teinte : fil principal \(Int(filPrincipal * 1000)) ms, images prêtes en "
              + "\(Int(Date().timeIntervalSince(t1) * 1000)) ms")
        XCTAssertTrue(vue.photosPosees, "les deux vagues sont photographiées à chaque hauteur")
        XCTAssertTrue(vue.aucuneEchelle, "aucune couche étirée : le flou garde sa forme")
        assertOpacites(vue, 0, 0.5, "silence avant la première lecture")

        vue.basculer(anime: true)
        XCTAssertEqual(vue.defilementsPoses, 2)
        // Première lecture : la grande prend aussitôt l'ampleur des basses, la petite (lissée) n'a pas encore bougé.
        assertOpacites(vue, 0, PlanOnde.ampleur(niveaux, dynamisme: vue.dynamisme), "la grande suit les basses")
        assertOpacites(vue, 1, 0.5, "la petite se lisse : elle ne saute pas au premier coup")

        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertGreaterThan(vue.reaction.petite, 0.6, "la petite a monté vers le niveau")
        XCTAssertLessThan(vue.reaction.petite, PlanOnde.ciblePetite(niveaux, dynamisme: vue.dynamisme))
        assertOpacites(vue, 1, vue.reaction.petite, "les couches de la petite suivent SA réaction")
        XCTAssertGreaterThan(vue.vitesseBande(0), 1.05, "la musique accélère le défilement")
        XCTAssertEqual(vue.vitesseBande(0), vue.vitesseBande(1), "les deux vagues accélèrent ensemble")
        XCTAssertTrue(vue.aucuneEchelle)

        vue.basculer(anime: false)
        XCTAssertEqual(vue.defilementsPoses, 0, "une page qu'on ne regarde pas n'a aucune boucle en vol")
        XCTAssertEqual(vue.vitesseBande(0), 1, "le temps des bandes est remis à zéro")
    }

    /// Le contrôle de la cadence sur une vraie vue : l'onde lit la musique ~30 fois par seconde, le halo ~10 (inchangé).
    func testLOndeLitLaMusique30FoisParSecondeEtLeHalo10() throws {
        // Session verrouillée ou écran éteint : macOS regroupe les minuteries de tout le processus, même sous une activité
        // `.latencyCritical` (mesuré le 28/11 : 7,5 lectures/s pour l'onde, 7 pour le halo ; le prototype à minuterie
        // 30 Hz du banc, sur le code d'AVANT, tombait aussi à 6,5). Ce qui ne dépend pas du système est toujours
        // vérifié (la minuterie demandée) ; le débit réel ne l'est que si le halo, témoin, tient ses 10 lectures.
        let activite = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                              reason: "mesure de cadence de l'onde")
        defer { ProcessInfo.processInfo.endActivity(activite) }
        final class Compte { var n = 0 }
        let onde = VueOndeCA(frame: .zero), cOnde = Compte()
        onde.couleur = .systemOrange
        onde.niveaux = { cOnde.n += 1; return AudioLevels(level: 0.5, bass: 0.5) }
        let halo = VueHaloMusicalCA(couleurs: [.systemRed]), cHalo = Compte()
        halo.niveaux = { cHalo.n += 1; return AudioLevels(level: 0.5, bass: 0.5) }
        let f1 = fenetre(onde, taille: CGSize(width: 1280, height: 230)), f2 = fenetre(halo, taille: CGSize(width: 640, height: 360))
        defer { onde.basculer(anime: false); halo.basculer(anime: false); f1.close(); f2.close() }
        onde.layout(); halo.layout()
        onde.basculer(anime: true); halo.basculer(anime: true)
        let n0 = cOnde.n, h0 = cHalo.n
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        let parSeconde = Double(cOnde.n - n0) / 2, haloParSeconde = Double(cHalo.n - h0) / 2
        print("ONDE lectures/s = \(parSeconde), halo = \(haloParSeconde)")
        XCTAssertEqual(VueOndeCA.intervalleReaction, 1.0 / 30, accuracy: 1e-12)
        XCTAssertEqual(VueHaloMusicalCA.intervalleReaction, 0.1, accuracy: 1e-12, "le halo garde sa cadence")
        XCTAssertEqual(try XCTUnwrap(onde.intervalleMinuterie), 1.0 / 30, accuracy: 1e-9, "la minuterie posée par l'onde")
        XCTAssertEqual(try XCTUnwrap(halo.intervalleMinuterie), 0.1, accuracy: 1e-9, "la minuterie posée par le halo")
        XCTAssertLessThanOrEqual(haloParSeconde, 11, "le halo lit plus souvent qu'avant")
        guard haloParSeconde >= 9 else {
            throw XCTSkip("minuteries regroupées par le système (halo à \(haloParSeconde)/s au lieu de 10) : "
                          + "débit réel de l'onde non mesurable ici, seule la minuterie demandée est vérifiée")
        }
        XCTAssertGreaterThan(parSeconde, 24, "l'onde lit la musique moins de 25 fois par seconde")
        XCTAssertLessThanOrEqual(parSeconde, 31)
    }

    /// Attend la fin d'une re-teinte (calculée hors du fil principal, posée par le fil principal).
    private func attendreTeinte(_ vue: VueOndeCA, file: StaticString = #filePath, line: UInt = #line) {
        let limite = Date().addingTimeInterval(20)
        while vue.teinteEnCours && Date() < limite { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(vue.teinteEnCours, "la re-teinte ne finit jamais", file: file, line: line)
    }

    /// Une taille neuve ne fige pas le mur (28/11). Avant : `layout()` prenait les 16 photos ET calculait leurs alphas et
    /// leurs écarts, pixel par pixel, sur le fil principal (2,8 à 4,2 s en debug, mesuré) : le montage d'une page du
    /// Dashboard figeait les apparitions et les ressorts de SwiftUI (morph et carrousel rouges). Désormais `layout()` rend
    /// la main tout de suite, les photos se prennent une par tour de boucle, le calcul se fait ailleurs, et les ANCIENNES
    /// images restent dans leurs anciens cadres jusqu'à la pose (jamais un flou étiré, jamais une onde absente).
    func testUneTailleNeuveNeFigePasLeFilPrincipalEtGardeLesAnciennesImages() {
        func largeurAttendue(_ w: Double) -> Double {
            let b = PlanOnde.bande(largeur: w, vague: PlanOnde.vagues[0])
            return b.xFin - b.xDebut + 2 * Double(PlanOnde.marge)
        }
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        let f = fenetre(vue, taille: CGSize(width: 960, height: 230))
        defer { f.close() }
        let t0 = CACurrentMediaTime()
        vue.layout()
        let duLayout = CACurrentMediaTime() - t0
        XCTAssertLessThan(duLayout, 0.03, "layout() d'une taille neuve a pris \(Int(duLayout * 1000)) ms sur le fil principal")
        XCTAssertTrue(vue.teinteEnCours, "la préparation se poursuit hors de layout()")
        XCTAssertFalse(vue.photosPosees, "rien n'est posé tant que la préparation n'est pas finie")
        attendreTeinte(vue)
        XCTAssertTrue(vue.photosPosees)
        // Le seuil laisse de la marge à un Mac chargé ; un morceau fait UNE photo (~5 ms) ou la pose. Le témoin : l'ancien
        // code passait 2,8 à 4,2 s d'un seul tenant.
        XCTAssertLessThan(vue.plusLongBlocage, 0.1, "un morceau de préparation a tenu le fil principal \(Int(vue.plusLongBlocage * 1000)) ms")

        // Nouvelle taille : les images de l'ancienne restent posées, à l'échelle 1, jusqu'à la pose des nouvelles.
        f.setContentSize(CGSize(width: 1280, height: 230))
        vue.frame = CGRect(x: 0, y: 0, width: 1280, height: 230)
        vue.layout()
        XCTAssertTrue(vue.teinteEnCours)
        XCTAssertTrue(vue.photosPosees, "pendant la préparation d'une taille neuve, les anciennes images restent")
        XCTAssertTrue(vue.aucuneEchelle, "aucune couche étirée pendant la préparation")
        XCTAssertEqual(vue.largeurBande(0), largeurAttendue(960), accuracy: 0.5, "l'ancienne bande garde son ancien cadre")
        attendreTeinte(vue)
        XCTAssertEqual(vue.largeurBande(0), largeurAttendue(1280), accuracy: 0.5, "la bande prend le cadre de la taille neuve")
    }

    // MARK: - Les poses de la musique (tâche #73)

    private func passage(_ pose: PoseDecor, _ effets: Set<EffetPonctuel> = [], numero: Int? = nil,
                         instantane: Bool = true) -> PassageDecor {
        PassageDecor(pose: pose, effets: effets, numero: numero, frais: numero != nil, instantane: instantane)
    }

    func testLOndeAssoupieSeCoucheRalentitRespireEtNeLitPlusLaMusique() throws {
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        vue.niveaux = { AudioLevels(level: 0.5, bass: 0.8) }
        let f = fenetre(vue, taille: CGSize(width: 1280, height: 230))
        defer { f.close() }
        vue.layout()
        attendreTeinte(vue)
        XCTAssertTrue(vue.assoupiesPhotographiees, "le socle assoupi et la lumière sont photographiés avec les couches")
        vue.basculer(anime: true)
        vue.appliquer(passage(.vivant))
        XCTAssertNotNil(vue.intervalleMinuterie, "vivante : la musique est lue")

        vue.appliquer(passage(.assoupi))   // posée d'un coup (sous « Réduire », ou au premier passage)
        XCTAssertNil(vue.intervalleMinuterie, "assoupie : plus aucune lecture des niveaux (la capture audio est arrêtée)")
        XCTAssertEqual(vue.defilementsPoses, 2, "les boucles restent (jouées par le serveur de rendu), ralenties")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))   // l'achèvement de la transaction ralentit la bande
        XCTAssertEqual(vue.vitesseBande(0), Double(PlanOnde.vitesseAssoupie), accuracy: 1e-6)
        XCTAssertTrue(vue.soufflePose, "la ligne assoupie respire")
        XCTAssertEqual(vue.abaissement, Double(PlanOnde.abaissementAssoupi), accuracy: 1e-6, "couchée, jamais étirée")
        XCTAssertTrue(vue.aucuneEchelle)
        for k in PlanOnde.vagues.indices {
            XCTAssertEqual(vue.opaciteAssoupie(k), Double(PlanOnde.opaciteAssoupie), accuracy: 1e-6)
            XCTAssertTrue(vue.opacites(k).allSatisfy { $0 == 0 }, "le socle vif s'efface sous le socle décoloré")
        }

        vue.appliquer(passage(.vivant, [.releve], numero: 1, instantane: true))
        XCTAssertNotNil(vue.intervalleMinuterie, "réveillée : la lecture reprend")
        XCTAssertEqual(vue.vitesseBande(0), 1, accuracy: 0.2)
        XCTAssertFalse(vue.soufflePose)
        XCTAssertEqual(vue.abaissement, 0, accuracy: 1e-6)
        XCTAssertEqual(vue.opaciteAssoupie(0), 0, accuracy: 1e-6)
    }

    func testFigerArreteLeTempsSansRetirerLesBouclesEtLeReveilRepartDOuElleEtait() {
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        let f = fenetre(vue, taille: CGSize(width: 960, height: 230))
        defer { f.close() }
        vue.layout()
        attendreTeinte(vue)
        vue.basculer(anime: true)
        vue.appliquer(passage(.vivant))
        vue.appliquer(passage(.fige))
        XCTAssertEqual(vue.vitesseConteneur, 0, "figée : le temps s'arrête net")
        XCTAssertEqual(vue.defilementsPoses, 2, "les boucles restent posées : elles repartent d'où elles étaient")
        XCTAssertNil(vue.intervalleMinuterie)
        vue.appliquer(passage(.vivant))
        XCTAssertEqual(vue.vitesseConteneur, 1)
        XCTAssertNotNil(vue.intervalleMinuterie)
    }

    func testUnPassageNeJoueQuUneFoisEtLeBalayageSeCacheEnsuite() {
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        let f = fenetre(vue, taille: CGSize(width: 960, height: 230))
        defer { f.close() }
        vue.layout()
        attendreTeinte(vue)
        vue.basculer(anime: true)
        vue.appliquer(passage(.vivant, [.balayage], numero: 3))
        XCTAssertTrue(vue.lumiereEnCourse, "la lumière passe")
        RunLoop.main.run(until: Date().addingTimeInterval(Mouvement.dureeTransitionCA(.balayage) * 1.6 + 0.3))
        XCTAssertFalse(vue.lumiereEnCourse, "puis se cache : rien ne reste à composer")
        vue.appliquer(passage(.vivant, [.balayage], numero: 3))
        XCTAssertFalse(vue.lumiereEnCourse, "le même passage relu (SwiftUI rappelle `updateNSView`) ne rejoue rien")
        var perime = passage(.vivant, [.balayage], numero: 4)
        perime.frais = false
        vue.appliquer(perime)
        XCTAssertFalse(vue.lumiereEnCourse, "un passage qui n'est plus frais ne se joue pas")
    }

    func testLeHaloAssoupiPasseAuxCouleursDecoloreesPuisRalentitSaDerive() {
        let vue = VueHaloMusicalCA(couleurs: [.systemRed, .systemBlue])
        let f = fenetre(vue, taille: CGSize(width: 960, height: 540))
        defer { f.close() }
        vue.layout()
        vue.basculer(anime: true)
        vue.appliquer(passage(.vivant))
        XCTAssertNotNil(vue.intervalleMinuterie)
        vue.appliquer(passage(.assoupi))
        XCTAssertTrue(vue.assoupisPhotographies, "les disques assoupis sont photographiés à la première pause")
        XCTAssertNil(vue.intervalleMinuterie, "assoupi : la musique n'est plus lue")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(vue.opacitesBlob(0).vif, 0, accuracy: 1e-6)
        XCTAssertEqual(vue.opacitesBlob(0).assoupi, PlanHalo.opacite, accuracy: 1e-6)
        XCTAssertEqual(vue.vitesseDerive(0), Double(PlanHalo.vitesseAssoupie), accuracy: 1e-6, "la dérive ralentit")
        vue.appliquer(passage(.fige))
        XCTAssertEqual(vue.vitesseConteneur, 0)
        vue.appliquer(passage(.vivant))
        XCTAssertEqual(vue.vitesseConteneur, 1)
        XCTAssertEqual(vue.vitesseDerive(0), 1, accuracy: 1e-6)
        XCTAssertEqual(vue.opacitesBlob(0).vif, PlanHalo.opacite, accuracy: 1e-6)
        XCTAssertEqual(vue.opacitesBlob(0).assoupi, 0, accuracy: 1e-6)
        XCTAssertNotNil(vue.intervalleMinuterie)
    }

    func testUneVueHorsFenetreNAnimeRien() {
        let vue = VueOndeCA(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
        vue.basculer(anime: true)
        XCTAssertEqual(vue.defilementsPoses, 0, "sans fenêtre, rien ne tourne (la minuterie retiendrait la vue)")
    }

    // MARK: - Rendu : la forme Core Animation montre ce que montrent les captures

    /// Opacité (0…1) de chaque pixel, ligne 0 = HAUT de l'image.
    private struct Alphas {
        let largeur: Int, hauteur: Int
        let valeurs: [Double]
        func a(_ x: Int, _ y: Int) -> Double { valeurs[y * largeur + x] }
    }

    private func contexte(_ l: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private func alphas(_ ctx: CGContext) -> Alphas {
        let l = ctx.width, h = ctx.height
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: l * h * 4)
        return Alphas(largeur: l, hauteur: h, valeurs: (0..<(l * h)).map { Double(p[$0 * 4 + 3]) / 255 })
    }

    /// La vraie arborescence de couches de la vue (modèle, sans les boucles : t = 0).
    private func rendreCouches(_ vue: NSView, png nom: String? = nil) -> Alphas {
        let ctx = contexte(Int(vue.bounds.width), Int(vue.bounds.height))
        vue.layer!.render(in: ctx)
        if let nom { enregistrer(ctx, nom) }
        return alphas(ctx)
    }

    /// La preuve à REGARDER : `build/snapshots/onde/<nom>.png` (local, rien n'est publié).
    private func enregistrer(_ ctx: CGContext, _ nom: String) {
        guard let image = ctx.makeImage() else { return }
        let dossier = DossierSnapshots.url("onde")
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: dossier.appendingPathComponent("\(nom).png"))
    }

    private func reference(_ niveaux: AudioLevels, dynamisme: Double, taille: CGSize, png nom: String) throws -> Alphas {
        let vue = AmbientWave(color: Color(nsColor: .systemOrange), levels: { niveaux }, dynamism: dynamisme)
            .environment(\.instantFige, Date(timeIntervalSinceReferenceDate: 0))
            .frame(width: taille.width, height: taille.height)
        let renderer = ImageRenderer(content: vue)
        renderer.scale = 1
        renderer.isOpaque = false
        let image = try XCTUnwrap(renderer.cgImage)
        let ctx = contexte(Int(taille.width), Int(taille.height))
        ctx.draw(image, in: CGRect(origin: .zero, size: taille))
        enregistrer(ctx, nom)
        return alphas(ctx)
    }

    func testLOndeCoreAnimationAMemeImageQueLaFormeDesCaptures() throws {
        let taille = CGSize(width: 1280, height: 230)
        let vue = VueOndeCA(frame: .zero)
        vue.couleur = .systemOrange
        let f = fenetre(vue, taille: taille)
        defer { f.close() }
        vue.layout()
        attendreTeinte(vue)

        // Le silence, la musique typique, une basse forte, et des niveaux qui tombent ENTRE deux photos pour chaque vague
        // (le fondu de deux photos voisines ne doit pas montrer deux crêtes).
        let cas: [(nom: String, niveaux: AudioLevels, dynamisme: Double)] = [
            ("silence", .zero, 0.6),
            ("typique", AudioLevels(level: 0.45, bass: 0.4), 0.6),
            ("basse-forte", AudioLevels(level: 0.7, bass: 0.95), 1),
            ("entre-deux-photos", AudioLevels(level: 0.5, bass: 0.62), 0.6),
        ]
        // Seuils mesurés le 28/11 (8 hauteurs) : pire pixel 0,051 à 0,082, profil 0,015 à 0,030. L'écart est lisse et
        // vient du BAS de la zone (la pile de couches compose les deux vagues sans opacité de groupe, chaque alpha arrondi
        // à 8 bits) : il existe déjà en silence, où seules les photos du socle sont montrées. Le témoin en fin de test
        // prouve que ces seuils voient une erreur d'UNE photo (≈ 25 pt de crête), donc a fortiori deux crêtes.
        let seuilPixel = 0.11, seuilProfil = 0.04
        func pireEcart(_ a: Alphas, _ b: Alphas) -> Double {
            var pire = 0.0
            for y in 0..<a.hauteur {
                for x in stride(from: 300, to: 980, by: 4) { pire = max(pire, abs(a.a(x, y) - b.a(x, y))) }
            }
            return pire
        }
        var bilan: [String] = []
        var profils: [String: [Double]] = [:]
        var dernier: (attendu: Alphas, reaction: PlanOnde.Reaction)?
        for c in cas {
            let r = PlanOnde.repos(c.niveaux, dynamisme: c.dynamisme)
            vue.dynamisme = c.dynamisme
            vue.imposer(r)
            let attendu = try reference(c.niveaux, dynamisme: c.dynamisme, taille: taille, png: "\(c.nom)-captures")
            let obtenu = rendreCouches(vue, png: "\(c.nom)-core-animation")

            // Pixel par pixel sur les colonnes centrales (aux bords, la forme SwiftUI s'estompe : son tracé s'arrête au
            // cadre, la bande Core Animation le dépasse, ce qui est voulu).
            let pire = pireEcart(attendu, obtenu)
            dernier = (attendu, r)
            func profil(_ a: Alphas) -> [Double] {
                (0..<a.hauteur).map { y in stride(from: 300, to: 980, by: 4).map { a.a($0, y) }.reduce(0, +) / 170 }
            }
            let pa = profil(attendu), po = profil(obtenu)
            profils[c.nom] = po
            let ecart = zip(pa, po).map { abs($0 - $1) }.max() ?? 1
            bilan.append("\(c.nom) : rangs \(String(format: "%.2f", PlanOnde.rang(ampleur: r.grande, vague: PlanOnde.vagues[0]))) / "
                         + "\(String(format: "%.2f", PlanOnde.rang(ampleur: r.petite, vague: PlanOnde.vagues[1]))), "
                         + "pire pixel \(String(format: "%.3f", pire)), profil \(String(format: "%.3f", ecart))")
            XCTAssertGreaterThan(pa.max() ?? 0, 0.2, "\(c.nom) : la référence dessine bien une onde")
            XCTAssertLessThan(ecart, seuilProfil, "\(c.nom) : profil vertical CA ≠ captures (écart \(ecart))")
            XCTAssertLessThan(pire, seuilPixel, "\(c.nom) : un pixel CA s'écarte de la capture de \(pire) (deux crêtes ? onde retournée ?)")
            // L'onde monte du BAS : le bas est plus couvert que le haut.
            XCTAssertGreaterThan(po[Int(taille.height) - 5], po[5] + 0.2, c.nom)
        }
        // Témoin : la même scène montrée UNE photo trop haut (les deux vagues) doit sortir des seuils. Sinon le test
        // ne verrait rien, et sa réussite ne prouverait rien.
        let (attendu, r) = try XCTUnwrap(dernier)
        func unePhotoDePlus(_ a: Double, _ vague: PlanOnde.Vague) -> Double {
            a + PlanOnde.ampleurPhoto(1, vague: vague) - PlanOnde.ampleurPhoto(0, vague: vague)
        }
        vue.imposer(PlanOnde.Reaction(grande: unePhotoDePlus(r.grande, PlanOnde.vagues[0]),
                                      petite: unePhotoDePlus(r.petite, PlanOnde.vagues[1]), niveauLent: r.niveauLent))
        let decale = rendreCouches(vue, png: "temoin-une-photo-de-plus")
        let pireTemoin = pireEcart(attendu, decale)
        bilan.append("témoin une photo de plus : pire pixel \(String(format: "%.3f", pireTemoin))")
        XCTAssertGreaterThan(pireTemoin, seuilPixel, "le test pixel ne voit pas une erreur d'une photo : seuil trop lâche")
        print("ONDE " + bilan.joined(separator: " | "))
        // La masse de l'onde monte avec la musique (l'ampleur n'est pas un détail du rendu).
        func centre(_ p: [Double]) -> Double { zip(p.indices, p).map { Double($0) * $1 }.reduce(0, +) / max(p.reduce(0, +), 1e-9) }
        XCTAssertGreaterThan(centre(profils["silence"]!), centre(profils["basse-forte"]!) + 10, "en silence la masse descend")
    }

    func testLeBlobDuHaloEstCentreSurSonAncrage() {
        let taille = CGSize(width: 1280, height: 720)
        let vue = VueHaloMusicalCA(couleurs: [.systemRed])
        let f = fenetre(vue, taille: taille)
        defer { f.close() }
        vue.layout()
        let a = rendreCouches(vue)
        var meilleur = (x: 0, y: 0, v: -1.0)
        for y in stride(from: 0, to: a.hauteur, by: 2) {
            for x in stride(from: 0, to: a.largeur, by: 2) where a.a(x, y) > meilleur.v { meilleur = (x, y, a.a(x, y)) }
        }
        // Ancrage du blob 0 depuis le centre, repère « y vers le bas » comme SwiftUI.
        let ancre = PlanHalo.ancrages[0]
        let attenduX = taille.width / 2 + ancre.x * taille.width, attenduY = taille.height / 2 + ancre.y * taille.height
        XCTAssertEqual(Double(meilleur.x), Double(attenduX), accuracy: 40, "blob mal placé horizontalement")
        XCTAssertEqual(Double(meilleur.y), Double(attenduY), accuracy: 40, "blob retourné ou mal placé verticalement")
        XCTAssertEqual(meilleur.v, PlanHalo.opacite, accuracy: 0.12, "opacité discrète du halo")
    }

    func testUneMemeTeinteRefabriqueeNeRephotographiePas() {
        let a = NSColor(Color(hex: "C2412D")), b = NSColor(Color(hex: "C2412D"))
        XCTAssertTrue(VueOndeCA.memeTeinte(a, b))
        XCTAssertFalse(VueOndeCA.memeTeinte(a, NSColor(Color(hex: "3A6EA5"))))
    }

    func testLeHaloReelPoseSesTroisBouclesParBlobEtSArrete() {
        let vue = VueHaloMusicalCA(couleurs: [.systemRed, .systemBlue, .systemGreen, .systemPink])
        let f = fenetre(vue, taille: CGSize(width: 1280, height: 720))
        defer { f.close() }
        vue.layout()
        XCTAssertEqual(vue.nombreDeBlobs, 3, "trois blobs au plus")
        XCTAssertTrue(vue.photosPosees)
        vue.basculer(anime: true)
        for i in 0..<3 {
            XCTAssertEqual(Set(vue.boucles(du: i)), [VueHaloMusicalCA.cleX, VueHaloMusicalCA.cleY, VueHaloMusicalCA.cleSouffle])
        }
        vue.basculer(anime: false)
        for i in 0..<3 { XCTAssertTrue(vue.boucles(du: i).isEmpty) }
    }
}
