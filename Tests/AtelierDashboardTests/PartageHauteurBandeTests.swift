import XCTest
@testable import AtelierDashboard

// P4b (01/12) : la colonne de droite du mur neuf laissait ≈ 170 px de vide sous ses tuiles (≈ 250 px au mur de démo public).
// Règle du moteur de layout (`Grille.partagerHauteur`) : la hauteur libre d'une bande se partage jusqu'au bas du héros, la
// tuile qui a le plus de contenu caché d'abord, sinon à parts égales ; sans hauteur libre, rien ne bouge.
final class PartageHauteurBandeTests: XCTestCase {

    func testSansHauteurLibreRienNeBouge() {
        // 120 + 16 + 228 = 364 : la bande est pleine.
        XCTAssertEqual(Grille.partagerHauteur(naturelles: [120, 228], disponible: 364, ecart: 16), [120, 228])
    }

    func testLaHauteurLibreSePartageAPartsEgales() {
        // 100 + 16 + 100 = 216 ; 148 libres → 74 chacune.
        let h = Grille.partagerHauteur(naturelles: [100, 100], disponible: 364, ecart: 16)
        XCTAssertEqual(h, [174, 174])
        XCTAssertEqual(h.reduce(0, +) + 16, 364, "les tuiles arrivent ensemble au bas de la bande")
    }

    func testLaTuileQuiALePlusDeContenuPrendLeSurplusDAbord() {
        // 148 libres : la deuxième cache 100 pt, la première 30 → 100 puis 30, et les 18 restants à parts égales.
        let h = Grille.partagerHauteur(naturelles: [100, 100], manques: [30, 100], disponible: 364, ecart: 16)
        XCTAssertEqual(h, [139, 209])
    }

    func testUnSurplusCourtVaToutEntierACelleQuiCacheLePlus() {
        // 48 libres, la première cache 200 : elle prend tout, la seconde ne bouge pas.
        let h = Grille.partagerHauteur(naturelles: [150, 150], manques: [200, 10], disponible: 364, ecart: 16)
        XCTAssertEqual(h, [198, 150])
    }

    func testABandeTropCourteLaTuileBorneeCede() {
        // 120 + 16 + 300 = 436 > 364 : la liste des rendez-vous (bornée) cède les 72 qui manquent, la caisse garde sa hauteur.
        let h = Grille.partagerHauteur(naturelles: [120, 300], bornees: [false, true], disponible: 364, ecart: 16)
        XCTAssertEqual(h, [120, 228])
    }

    func testCasLimites() {
        XCTAssertEqual(Grille.partagerHauteur(naturelles: [], disponible: 364, ecart: 16), [])
        XCTAssertEqual(Grille.partagerHauteur(naturelles: [80], disponible: 364, ecart: 16), [364], "une seule tuile descend au bas")
        // Des tableaux annexes mal dimensionnés sont ignorés (jamais un index hors bornes).
        XCTAssertEqual(Grille.partagerHauteur(naturelles: [100, 100], manques: [5], bornees: [true], disponible: 364, ecart: 16),
                       [174, 174])
    }

    // MARK: Les tuiles extensibles (le coordinateur, 01/12 : la barre musique étirée sur le mur de démo public)

    func testUneBarreMusiqueGardeSaHauteurEtLesRendezVousPrennentLeReste() {
        // La barre musique compacte (76 pt, pas extensible) puis la liste des RDV (90 pt, bornée, extensible) :
        // 364 − 76 − 16 − 90 = 182 libres, tous aux RDV, qui descendent au bas de la bande.
        let h = Grille.partagerHauteur(naturelles: [76, 90], bornees: [false, true], extensibles: [false, true],
                                       disponible: 364, ecart: 16)
        XCTAssertEqual(h, [76, 272])
        XCTAssertEqual(h.reduce(0, +) + 16, 364)
    }

    func testUneTuileNonExtensibleNePrendPasLeSurplusMemeAvecDuContenuCache() {
        let h = Grille.partagerHauteur(naturelles: [100, 100], manques: [200, 0], extensibles: [false, true],
                                       disponible: 364, ecart: 16)
        XCTAssertEqual(h, [100, 248])
    }

    func testAucuneTuileExtensibleLeVideResteEnBas() {
        XCTAssertEqual(Grille.partagerHauteur(naturelles: [76, 90], extensibles: [false, false], disponible: 364, ecart: 16),
                       [76, 90])
    }

    @MainActor
    func testLaMusiqueMoyenneRemplitSaCase() {
        // 15/12 : la moyenne est le bandeau, qui remplit sa case (la barre d'une ligne laissait un trou sous elle).
        XCTAssertTrue(ModuleMusique().extensibleDansLaBande(.medium))
        XCTAssertTrue(ModuleRdv().extensibleDansLaBande(.medium))
        XCTAssertTrue(ModuleServices().extensibleDansLaBande(.medium))
        XCTAssertTrue(ModuleNatif(kind: .spotify).extensible(pour: .medium), "la grille lit ce que l'unité déclare")
        XCTAssertTrue(ModuleNatif(kind: .rdv).extensible(pour: .medium))
    }

    // MARK: Le choix du produit

    func testLeMurDeLAtelierGardeSaPileDAvant() {
        // Les épreuves lient l'exécutable PRIVÉ : il déclare ne pas partager (son mur au pixel près, 86/86).
        XCTAssertFalse(ProduitDashboard.hauteurLibrePartagee)
    }
}

// P4b : la musique sans compte Spotify et la pastille des services sans service.
@MainActor
final class MusiqueSansCompteTests: XCTestCase {

    func testSansCompteEtRienAMontrerLaTuileLeDit() {
        var d = DisplayState.empty
        XCTAssertFalse(d.musiqueABrancher, "un état construit à la main a son compte : les captures « chargement » ne bougent pas")
        d.sansCompteMusique = true
        XCTAssertTrue(d.musiqueABrancher)
    }

    func testUneLectureReelleResteMontreeSansCompte() {
        var d = DisplayState.empty
        d.sansCompteMusique = true
        let vide = d.now
        d.now.title = "Midnight City"
        XCTAssertFalse(d.musiqueABrancher, "le Mac qui a joué un titre : c'est une donnée, pas un compte à brancher")
        d.now = vide
        d.now.isPlaying = true
        XCTAssertFalse(d.musiqueABrancher)
        d.now = vide
        d.now.sourceEnPanne = true
        XCTAssertFalse(d.musiqueABrancher, "une source en panne dit sa panne")
    }

    func testLaPhraseEtLeLien() {
        XCTAssertEqual(InvitationTexte.musique.titre, "Spotify n'est pas branché")
        XCTAssertEqual(InvitationTexte.musique.bouton, "Brancher Spotify")
        XCTAssertEqual(MusiqueABrancherVue.cible, CibleReglages(.connexions, fiche: ReglagesConnexionsVue.idFiche(.spotify)),
                       "le bouton ouvre la fiche Spotify des Réglages")
    }

    func testLeBancNeufNAPasDeCompte() {
        XCTAssertTrue(CaptureBanc.etatNeuf.musiqueABrancher)
    }
}
