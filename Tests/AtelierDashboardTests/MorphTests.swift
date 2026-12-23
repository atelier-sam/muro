import SwiftUI
import XCTest
@testable import AtelierDashboard

// Le morph de la carte plein cadre (chantier « Animations de base », phase C) : sa géométrie PURE, son ressort, le
// registre des sources, et le coordinateur branché sur un morph factice.
//
// Core Animation lui-même se prouve dans `MorphInstantaneTests` (une vraie fenêtre) ; ici, aucun écran.

private let tuile = CGRect(x: 20, y: 80, width: 300, height: 180)
private let plein = CGRect(x: 0, y: 0, width: 960, height: 540)

// MARK: - La géométrie

final class MorphGeometrieTests: XCTestCase {

    func testAProgressionZeroLaCoucheEstLaSource() {
        let e = MorphGeometrie.etat(progression: 0, depart: tuile, arrivee: plein, rayonDepart: 20)
        XCTAssertEqual(e.cadre, tuile)
        XCTAssertEqual(e.rayon, 20)
        XCTAssertEqual(e.opacite, 1, "le cadre est opaque dès la première image : le mur ne s'y voit jamais")
        XCTAssertEqual(e.fonduContenu, 0, "à la source, le cadre est le fond plein de la carte : le contenu n'a pas commencé de monter")
        XCTAssertEqual(e.ombre, 0, "l'ombre n'existe que pendant le vol : la source a déjà la sienne")
        XCTAssertEqual(e.echelleContenu, MorphGeometrie.echelleDepart(depart: tuile, arrivee: plein), accuracy: 1e-9)
    }

    func testAProgressionUnLaCoucheEstLePleinCadre() {
        let e = MorphGeometrie.etat(progression: 1, depart: tuile, arrivee: plein, rayonDepart: 20)
        XCTAssertEqual(e.cadre, plein)
        XCTAssertEqual(e.rayon, 0, "une carte plein cadre n'a pas de coins")
        XCTAssertEqual(e.echelleContenu, 1, accuracy: 1e-9, "l'instantané est à SA taille : aucun flou d'agrandissement à l'arrivée")
        XCTAssertEqual(e.opacite, 1)
        XCTAssertEqual(e.fonduContenu, 1)
        XCTAssertEqual(e.ombre, 0, "au plein cadre la carte vivante reprend la main : une ombre y sauterait au retrait de la couche")
    }

    func testAMiCourseCadreRayonEtEchelleSontAuMilieu() {
        let e = MorphGeometrie.etat(progression: 0.5, depart: tuile, arrivee: plein, rayonDepart: 20)
        XCTAssertEqual(e.cadre.minX, 10, accuracy: 1e-9)
        XCTAssertEqual(e.cadre.minY, 40, accuracy: 1e-9)
        XCTAssertEqual(e.cadre.width, 630, accuracy: 1e-9)
        XCTAssertEqual(e.cadre.height, 360, accuracy: 1e-9)
        XCTAssertEqual(e.rayon, 10, accuracy: 1e-9)
        let s0 = MorphGeometrie.echelleDepart(depart: tuile, arrivee: plein)
        XCTAssertEqual(e.echelleContenu, (s0 + 1) / 2, accuracy: 1e-9)
    }

    func testLeContenuMonteDansLePremierTiers() {
        XCTAssertEqual(MorphGeometrie.fonduContenu(progression: 0), 0)
        XCTAssertEqual(MorphGeometrie.fonduContenu(progression: MorphGeometrie.partFondu / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.fonduContenu(progression: MorphGeometrie.partFondu), 1, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.fonduContenu(progression: 0.9), 1)
    }

    func testLesOpacitesRestentDansZeroUnMemeQuandLeRessortDepasse() {
        for t in [-0.2, -0.01, 0, 0.3, 1.0, 1.04, 1.5] {
            let e = MorphGeometrie.etat(progression: t, depart: tuile, arrivee: plein, rayonDepart: 20)
            for (nom, o) in [("couche", e.opacite), ("contenu", e.fonduContenu), ("ombre", e.ombre)] {
                XCTAssertTrue((0...1).contains(o), "t = \(t) : opacité \(nom) \(o)")
            }
        }
    }

    func testLeCadreEstOpaqueATouteProgression() {
        // Le critère de la double exposition : la couche n'est JAMAIS rendue translucide (le mur s'y verrait) ; ce qui
        // monte, c'est le contenu DANS un cadre au fond plein.
        for i in 0...40 {
            let t = Double(i) / 40 * 1.2 - 0.1
            XCTAssertEqual(MorphGeometrie.etat(progression: t, depart: tuile, arrivee: plein, rayonDepart: 20).opacite, 1, "t = \(t)")
        }
    }

    func testLOmbreNExisteQuePendantLeVol() {
        XCTAssertEqual(MorphGeometrie.ombre(progression: 0), 0)
        XCTAssertEqual(MorphGeometrie.ombre(progression: 1), 0)
        XCTAssertEqual(MorphGeometrie.ombre(progression: 0.5), 1, "à mi-course l'ombre est pleine : c'est là que le bord doit se lire")
        XCTAssertEqual(MorphGeometrie.ombre(progression: 0.25), 1, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.ombre(progression: 0.75), 1, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.ombre(progression: MorphGeometrie.partOmbre / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.ombre(progression: 1 - MorphGeometrie.partOmbre / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MorphGeometrie.ombre(progression: -0.3), 0)
        XCTAssertEqual(MorphGeometrie.ombre(progression: 1.04), 0, "une surcourse du ressort n'allume pas l'ombre")
    }

    func testLaProgressionSeLitSurLeCadre() {
        for t in [0.0, 0.1, 0.5, 0.9, 1.0, 1.03] {
            let e = MorphGeometrie.etat(progression: t, depart: tuile, arrivee: plein, rayonDepart: 20)
            XCTAssertEqual(MorphGeometrie.progression(cadre: e.cadre, depart: tuile, arrivee: plein), t, accuracy: 1e-6)
        }
        // Une source de la largeur du plein cadre (rien à lire en largeur) se lit en hauteur ; deux cadres égaux : arrivé.
        let basse = CGRect(x: 0, y: 400, width: 960, height: 40)
        XCTAssertEqual(MorphGeometrie.progression(cadre: CGRect(x: 0, y: 220, width: 960, height: 290), depart: basse, arrivee: plein), 0.5, accuracy: 1e-6)
        XCTAssertEqual(MorphGeometrie.progression(cadre: plein, depart: plein, arrivee: plein), 1)
    }

    func testLesEchantillonsSuiventLeRessortEtLaFonction() {
        let ressort = RessortCA.carte
        let duree = ressort.dureeUtile()
        let s = MorphGeometrie.echantillons(ressort: ressort, duree: duree, de: 0, vers: 1) { MorphGeometrie.fonduContenu(progression: $0) }
        XCTAssertEqual(s.instants.first, 0)
        XCTAssertEqual(s.instants.last, 1)
        XCTAssertEqual(s.valeurs.first, 0, "départ à la source : le contenu n'est pas monté")
        XCTAssertEqual(s.valeurs.last, 1)
        XCTAssertEqual(s.instants.count, s.valeurs.count)
        XCTAssertEqual(s.instants, s.instants.sorted(), "des temps croissants : sinon l'animation à images clés est refusée")
        // Le contenu est monté avant d'avoir parcouru la moitié du temps : le fondu suit la progression, qui part vite.
        let i = s.instants.firstIndex { $0 >= 0.5 }!
        XCTAssertEqual(s.valeurs[i], 1, "à mi-temps le ressort a dépassé le premier tiers de la course")
        // Une fermeture reprise à mi-course part de la valeur du cadre, pas de 1.
        let r = MorphGeometrie.echantillons(ressort: ressort, duree: duree, de: 0.5, vers: 0) { MorphGeometrie.ombre(progression: $0) }
        XCTAssertEqual(r.valeurs.first, 1)
        XCTAssertEqual(r.valeurs.last, 0)
    }

    func testUneSurcourseNeDonneJamaisUneTailleNegative() {
        // Le ressort (amortissement 0,82) dépasse l'arrivée de ~1 % ; un autre ressort pourrait repasser sous zéro au
        // départ : la taille et le rayon sont bornés.
        let e = MorphGeometrie.etat(progression: -3, depart: tuile, arrivee: plein, rayonDepart: 20)
        XCTAssertGreaterThanOrEqual(e.cadre.width, 0)
        XCTAssertGreaterThanOrEqual(e.cadre.height, 0)
        XCTAssertGreaterThanOrEqual(e.rayon, 0)
        XCTAssertGreaterThanOrEqual(e.echelleContenu, 0)
    }

    func testLInstantaneCouvreToujoursLeCadreDeLaSourceAuPleinCadre() {
        // « Couvrir » : à toute progression, l'instantané mis à l'échelle déborde le cadre (aucune bande vide), pour une
        // source large, haute, carrée ou ronde.
        let sources = [
            tuile,
            CGRect(x: 600, y: 10, width: 120, height: 40),     // capsule d'en-tête, très large
            CGRect(x: 900, y: 20, width: 36, height: 36),      // rond de raccourci
            CGRect(x: 40, y: 100, width: 140, height: 400),    // colonne haute
        ]
        for source in sources {
            for i in 0...40 {
                let t = Double(i) / 40
                let e = MorphGeometrie.etat(progression: t, depart: source, arrivee: plein, rayonDepart: 14)
                XCTAssertGreaterThanOrEqual(plein.width * e.echelleContenu + 1e-6, e.cadre.width, "source \(source), t = \(t)")
                XCTAssertGreaterThanOrEqual(plein.height * e.echelleContenu + 1e-6, e.cadre.height, "source \(source), t = \(t)")
            }
        }
    }

    func testUneArriveeSansSurfaceNeDivisePasParZero() {
        XCTAssertEqual(MorphGeometrie.echelleDepart(depart: tuile, arrivee: .zero), 1)
    }

    func testLEchelleDeDepartEstLePlusGrandRapport() {
        // 300/960 = 0,3125 ; 180/540 = 0,333… : la hauteur gagne (couvrir, pas contenir).
        XCTAssertEqual(MorphGeometrie.echelleDepart(depart: tuile, arrivee: plein), 180.0 / 540.0, accuracy: 1e-9)
    }
}

// MARK: - Du canevas à la fenêtre

final class RepereCanevasTests: XCTestCase {

    func testUnCanevasAEchelleUnEtCentre() {
        let r = RepereCanevas(cadre: CGRect(x: 160, y: 90, width: 960, height: 540))
        XCTAssertEqual(r.echelle, 1)
        XCTAssertEqual(r.versFenetre(CGRect(x: 10, y: 20, width: 30, height: 40)), CGRect(x: 170, y: 110, width: 30, height: 40))
    }

    func testUnCanevasAgrandiALEchelleDeLEcran() {
        let r = RepereCanevas(cadre: CGRect(x: 0, y: 36, width: 1920, height: 1080))
        XCTAssertEqual(r.echelle, 2)
        XCTAssertEqual(r.versFenetre(CGRect(x: 10, y: 20, width: 30, height: 40)), CGRect(x: 20, y: 76, width: 60, height: 80))
        XCTAssertEqual(r.versFenetre(CGFloat(14)), 28, "le rayon des coins suit l'échelle")
        XCTAssertEqual(r.versFenetre(r.plein), r.cadre, "le plein cadre du canevas EST le cadre mesuré")
    }
}

// MARK: - Le ressort

final class RessortCATests: XCTestCase {

    func testLeRessortCAEstCeluiDuJetonCarte() {
        guard case let .ressort(reponse, amortissement) = Mouvement.Jeton.carte.forme else { return XCTFail("`.carte` est un ressort") }
        let r = RessortCA.carte
        let omega = 2 * Double.pi / reponse
        XCTAssertEqual(r.raideur, omega * omega, accuracy: 1e-9)
        XCTAssertEqual(r.amortissement, 2 * amortissement * omega, accuracy: 1e-9)
        XCTAssertEqual(r.masse, 1)
    }

    func testLeRessortPartDeZeroEtArriveAUn() {
        let r = RessortCA.carte
        XCTAssertEqual(r.valeur(a: 0), 0)
        XCTAssertEqual(r.valeur(a: r.dureeUtile()), 1, accuracy: 0.002)
        XCTAssertEqual(r.valeur(a: 5), 1, accuracy: 1e-6)
    }

    func testLeRessortDepasseUnPeuLaCibleCommeLeSwiftUI() {
        // ζ = 0,82 : dépassement e^(−πζ/√(1−ζ²)) ≈ 1,1 % de la course (vitesse initiale nulle).
        let r = RessortCA.carte
        let pic = stride(from: 0.0, through: 1.0, by: 0.002).map(r.valeur(a:)).max() ?? 0
        XCTAssertGreaterThan(pic, 1.005)
        XCTAssertLessThan(pic, 1.03, "un ressort qui dépasse de plus de 3 % ferait déborder la carte hors du canevas")
    }

    func testLaDureeUtileEstCourteEtBornee() {
        let d = RessortCA.carte.dureeUtile()
        XCTAssertGreaterThan(d, 0.3, "la période du ressort est 0,42 s")
        XCTAssertLessThan(d, 1.2, "au-delà, l'écart est invisible : une couche tenue plus longtemps coûte pour rien")
    }

    func testUnRessortSurAmortiNeDepassePas() {
        let r = RessortCA(reponse: 0.3, amortissement: 1)
        XCTAssertLessThanOrEqual(stride(from: 0.0, through: 2.0, by: 0.01).map(r.valeur(a:)).max() ?? 0, 1.000001)
    }
}

// MARK: - Le registre des sources

@MainActor
final class RegistreSourcesTests: XCTestCase {

    private let instance = UUID()

    func testUneSourceNonPoseeNEstPasMesuree() {
        let r = RegistreSources()
        XCTAssertNil(r.cadre(de: .pastilleServeur))
        XCTAssertFalse(r.estMesuree(.tuile(.services)))
    }

    func testUneSourcePoseeSeRetrouveAvecSonRayon() {
        let r = RegistreSources()
        r.poser(.tuile(.services), instance: instance, CadreSource(cadre: tuile, rayon: 20))
        XCTAssertEqual(r.cadre(de: .tuile(.services))?.cadre, tuile)
        XCTAssertEqual(r.cadre(de: .tuile(.services))?.rayonEffectif, 20)
        XCTAssertTrue(r.estMesuree(.tuile(.services)))
    }

    func testUneCapsuleOuUnRondPrendLaMoitieDuPetitCote() {
        let c = CadreSource(cadre: CGRect(x: 0, y: 0, width: 200, height: 44), rayon: nil)
        XCTAssertEqual(c.rayonEffectif, 22)
    }

    func testLaSourceSeDeplaceEtLaLectureSuit() {
        // Un glissement de page réécrit le cadre : la fermeture lit celui du MOMENT.
        let r = RegistreSources()
        r.poser(.tuile(.rdv), instance: instance, CadreSource(cadre: tuile, rayon: 20))
        let plusLoin = tuile.offsetBy(dx: 60, dy: 0)
        r.poser(.tuile(.rdv), instance: instance, CadreSource(cadre: plusLoin, rayon: 20))
        XCTAssertEqual(r.cadre(de: .tuile(.rdv))?.cadre, plusLoin)
        XCTAssertEqual(r.effectif, 1, "une vue = une entrée, réécrite")
    }

    func testRetirerOubliePuisLaSourceNExistePlus() {
        let r = RegistreSources()
        r.poser(.plusRaccourcis, instance: instance, CadreSource(cadre: CGRect(x: 880, y: 20, width: 36, height: 36), rayon: nil))
        r.retirer(.plusRaccourcis, instance: instance)
        XCTAssertNil(r.cadre(de: .plusRaccourcis))
        XCTAssertEqual(r.effectif, 0, "rien ne s'accumule quand les vues partent")
    }

    func testUneSourceHorsDuCanevasNEstPasUneSource() {
        // La page voisine du carrousel reste montée, hors cadre : sa tuile n'est pas celle qu'on voit.
        let r = RegistreSources()
        r.poser(.tuile(.weather), instance: instance, CadreSource(cadre: tuile.offsetBy(dx: 960, dy: 0), rayon: 20))
        XCTAssertNil(r.cadre(de: .tuile(.weather)))
        // À moitié sortie (en plein glissement) : pas une cible non plus.
        r.poser(.tuile(.weather), instance: instance, CadreSource(cadre: tuile.offsetBy(dx: 800, dy: 0), rayon: 20))
        XCTAssertNil(r.cadre(de: .tuile(.weather)))
    }

    func testUnCadreSansSurfaceOuInvalideNEstPasUneSource() {
        let r = RegistreSources()
        r.poser(.pastilleServeur, instance: instance, CadreSource(cadre: CGRect(x: 100, y: 10, width: 0, height: 0), rayon: nil))
        XCTAssertNil(r.cadre(de: .pastilleServeur))
        r.poser(.pastilleServeur, instance: instance, CadreSource(cadre: CGRect(x: CGFloat.nan, y: 10, width: 100, height: 30), rayon: nil))
        XCTAssertNil(r.cadre(de: .pastilleServeur))
        r.poser(.pastilleServeur, instance: instance, CadreSource(cadre: CGRect(x: 100, y: 10, width: CGFloat.infinity, height: 30), rayon: nil))
        XCTAssertNil(r.cadre(de: .pastilleServeur))
    }

    func testUnRaccourciSurPlusieursPagesPrendLaVueQuiEstALEcran() {
        let id = SourceId.raccourci(UUID())
        let r = RegistreSources()
        let horsEcran = UUID(), visible = UUID()
        let rond = CGRect(x: 880, y: 20, width: 36, height: 36)
        r.poser(id, instance: horsEcran, CadreSource(cadre: rond.offsetBy(dx: 960, dy: 0), rayon: nil))
        r.poser(id, instance: visible, CadreSource(cadre: rond, rayon: nil))
        XCTAssertEqual(r.cadre(de: id)?.cadre, rond)
        r.retirer(id, instance: visible)
        XCTAssertNil(r.cadre(de: id), "la seule vue restante est hors cadre")
    }

    func testDeuxSourcesDeLaMemeIdentiteTousDeuxVisiblesDonnentUnResultatStable() {
        let r = RegistreSources()
        let a = UUID(), b = UUID()
        r.poser(.toutesLesAttentes, instance: a, CadreSource(cadre: CGRect(x: 700, y: 20, width: 100, height: 40), rayon: nil))
        r.poser(.toutesLesAttentes, instance: b, CadreSource(cadre: CGRect(x: 300, y: 20, width: 100, height: 40), rayon: nil))
        let premier = r.cadre(de: .toutesLesAttentes)
        for _ in 0..<20 { XCTAssertEqual(r.cadre(de: .toutesLesAttentes), premier) }
        XCTAssertEqual(premier?.cadre.minX, 300, "à égalité, le plus à gauche")
    }
}

// MARK: - Le coordinateur et le morph

/// Un morph factice : il note ce qu'on lui demande et rend l'achèvement quand le test le décide.
@MainActor
private final class MorphFaux: PiloteMorph {
    struct Appel: Equatable {
        var forme: FormePresentation
        var sens: SensMorph
        var source: SourceCarte
    }
    private(set) var appels: [Appel] = []
    private var achevements: [@MainActor () -> Void] = []

    func jouer(forme: FormePresentation, sens: SensMorph, source: SourceCarte,
               achevement: @escaping @MainActor () -> Void) {
        appels.append(Appel(forme: forme, sens: sens, source: source))
        achevements.append(achevement)
    }

    /// Rend l'achèvement du n-ième appel (1 = le premier).
    func acheve(_ appel: Int) { achevements[appel - 1]() }
}

@MainActor
private final class PiloteTemoin: PiloteCarte {
    private(set) var departs = 0
    private var achevements: [@MainActor () -> Void] = []

    func jouer(achevement: @escaping @MainActor () -> Void, _ corps: () -> Void) {
        departs += 1
        achevements.append(achevement)
        corps()
    }

    func acheve(_ depart: Int) { achevements[depart - 1]() }
}

private let tuileServices = SourceCarte(kind: .services, id: .tuile(.services), point: CGPoint(x: 120, y: 200))
private let tuileRdv = SourceCarte(kind: .rdv, id: .tuile(.rdv), point: CGPoint(x: 500, y: 200))

@MainActor
final class PresentationMorphTests: XCTestCase {

    private func fabrique(sourceMesuree: @escaping @MainActor (SourceId) -> Bool = { _ in true },
                          retourInterne: @escaping @MainActor (WidgetKind) -> Bool = { _ in false },
                          delaiFilet: Duration? = nil,
                          reduit: Bool = false) -> (Presentation, MorphFaux, PiloteTemoin) {
        let morph = MorphFaux()
        let pilote = PiloteTemoin()
        return (Presentation(reduit: reduit, pilote: pilote, morph: morph, delaiFilet: delaiFilet,
                             retourInterne: retourInterne, sourceMesuree: sourceMesuree), morph, pilote)
    }

    func testOuvrirDemandeLeMorphEtSonAchevementLaPoseOuverte() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)

        XCTAssertEqual(morph.appels, [.init(forme: .cadre, sens: .ouverture, source: tuileServices)])
        XCTAssertEqual(p.phase, .ouvrante)
        morph.acheve(1)
        XCTAssertEqual(p.phase, .ouverte)
    }

    func testLAchevementDeSwiftUINeConcluPasUnMorphEnCours() {
        // Sous le morph, SwiftUI n'a rien à animer : son achèvement viendrait tout de suite et ouvrirait la carte à
        // mi-course. Seul celui du morph compte.
        let (p, morph, pilote) = fabrique()
        p.ouvrir(tuileServices)
        pilote.acheve(1)
        XCTAssertEqual(p.phase, .ouvrante)
        morph.acheve(1)
        XCTAssertEqual(p.phase, .ouverte)
    }

    func testLeRetourRameneLeMorphALaSourceEtDemonteALaFin() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        morph.acheve(1)

        XCTAssertEqual(p.retour(), .fermee)
        XCTAssertEqual(morph.appels.last, .init(forme: .cadre, sens: .fermeture, source: tuileServices))
        XCTAssertEqual(p.phase, .fermante)
        XCTAssertNotNil(p.affichee, "la carte reste montée tant que le morph la ramène")

        morph.acheve(2)
        XCTAssertEqual(p.phase, .fermee)
        XCTAssertNil(p.affichee)
    }

    func testLaFermetureDureEstUneRemonteeParLeMorph() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        morph.acheve(1)
        p.fermetureDure()
        XCTAssertEqual(morph.appels.last, .init(forme: .remontee, sens: .fermeture, source: tuileServices))
    }

    func testUneSourceNonMesureeOuvreEnRemontee() {
        let (p, morph, _) = fabrique(sourceMesuree: { _ in false })
        p.ouvrir(tuileServices)
        XCTAssertEqual(morph.appels.first?.forme, .remontee, "sans cadre de source, rien à quoi relier la carte")
    }

    func testSousReduireLeMorphEstUnFondu() {
        let (p, morph, _) = fabrique(reduit: true)
        p.ouvrir(tuileServices)
        XCTAssertEqual(morph.appels.first?.forme, .fondu)
    }

    func testReduireBasculePendantLeVolRejoueEnFonduEtPerimeLAncienAchevement() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        p.reduitChange(true)

        XCTAssertEqual(morph.appels.count, 2)
        XCTAssertEqual(morph.appels.last?.forme, .fondu)
        morph.acheve(1)   // l'ancien vol rappelle après coup : périmé
        XCTAssertEqual(p.phase, .ouvrante)
        morph.acheve(2)
        XCTAssertEqual(p.phase, .ouverte)
    }

    func testEchapPendantLOuvertureReprendLeMorphDansLAutreSens() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        _ = p.retour()

        XCTAssertEqual(morph.appels.map(\.sens), [.ouverture, .fermeture])
        morph.acheve(1)   // l'ouverture interrompue : sans effet
        XCTAssertEqual(p.phase, .fermante)
        morph.acheve(2)
        XCTAssertEqual(p.phase, .fermee)
    }

    func testUnNiveauRemonteNeJoueAucunMorph() {
        let (p, morph, _) = fabrique(retourInterne: { _ in true })
        p.ouvrir(tuileServices)
        morph.acheve(1)

        XCTAssertEqual(p.retour(), .niveauRemonte)
        XCTAssertEqual(morph.appels.count, 1, "remonter d'un niveau DANS la carte ne la fait pas voyager")
        XCTAssertEqual(p.phase, .ouverte)
    }

    func testCarteVersCarteNeRejoueAucunMorph() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        morph.acheve(1)
        p.ouvrir(SourceCarte(kind: .raccourcis, id: .uneCarte, point: .zero))
        // Le contenu est remplacé sur place : la carte ne s'est pas refermée, elle ne se rouvre pas.
        XCTAssertEqual(morph.appels.count, 1)
        XCTAssertEqual(p.phase, .ouverte)
    }

    func testUneOuvertureMiseEnAttentePartALaFinDeLaFermeture() {
        let (p, morph, _) = fabrique()
        p.ouvrir(tuileServices)
        morph.acheve(1)
        _ = p.retour()
        p.ouvrir(tuileRdv)
        XCTAssertEqual(morph.appels.count, 2, "pas de morph tant que l'ancienne carte se ferme")

        morph.acheve(2)
        XCTAssertEqual(morph.appels.count, 3)
        XCTAssertEqual(morph.appels.last, .init(forme: .cadre, sens: .ouverture, source: tuileRdv))
        XCTAssertEqual(p.phase, .ouvrante)
    }

    func testLeFiletNEstPlusArmeUneFoisLeMorphAchieve() {
        // « Rien ne survit à la transition » : ni couche, ni minuterie.
        let (p, morph, _) = fabrique(delaiFilet: .seconds(5))
        p.ouvrir(tuileServices)
        XCTAssertTrue(p.filetArme)
        morph.acheve(1)
        XCTAssertFalse(p.filetArme)
        _ = p.retour()
        XCTAssertTrue(p.filetArme)
        morph.acheve(2)
        XCTAssertFalse(p.filetArme)
    }

    func testLeFiletConcluSiLeMorphNeRappelleJamais() async throws {
        let (p, _, _) = fabrique(delaiFilet: .milliseconds(40))
        p.ouvrir(tuileServices)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(p.phase, .ouverte, "sans filet, une carte restée « ouvrante » resterait masquée pour toujours")
    }
}
