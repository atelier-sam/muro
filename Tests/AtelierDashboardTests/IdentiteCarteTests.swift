import XCTest
@testable import MonitorEngine
@testable import AtelierDashboard

// L'IDENTITÉ des places et des lignes d'une carte de plugin (`IdentiteCarte`) : la règle qui permet à l'hôte d'animer une
// arrivée, un départ ou un déplacement au lieu de « la 3e place a changé de contenu ». Pure, sans fenêtre.

final class IdentiteCarteTests: XCTestCase {

    private func ids(_ places: [PlaceCarte]) -> [String] { IdentiteCarte.places(places).map(\.id) }

    func testLaCleDuPluginPrimeSurLeTitre() {
        let p = [PlaceCarte(cle: "job-7", etat: .prise, titre: "Karn"), PlaceCarte(cle: "job-9", etat: .prise, titre: "Karn")]
        XCTAssertEqual(ids(p), ["c:job-7", "c:job-9"])
    }

    /// LA règle : une place qui se libère en tête ne change pas l'identité des suivantes (avec l'index, tout glissait d'un cran).
    func testUnePlaceQuiPartDeTeteNeChangePasLIdentiteDesSuivantes() {
        let avant = [PlaceCarte(cle: "a", etat: .prise), PlaceCarte(cle: "b", etat: .prise), PlaceCarte(cle: "c", etat: .libre)]
        let apres = [PlaceCarte(cle: "b", etat: .prise), PlaceCarte(cle: "c", etat: .libre)]
        XCTAssertEqual(Set(ids(apres)), Set(ids(avant)).subtracting(["c:a"]))
        XCTAssertEqual(IdentiteCarte.places(apres).map(\.rang), [0, 1], "le rang reste la position d'origine")
    }

    func testSansCleLeTitreEtSonRangDOccurrence() {
        let p = [PlaceCarte(etat: .prise, titre: "Karn"), PlaceCarte(etat: .libre, titre: "place"), PlaceCarte(etat: .prise, titre: "Karn")]
        XCTAssertEqual(ids(p), ["t:Karn#0", "t:place#0", "t:Karn#1"])
    }

    func testSansCleNiTitreLaPosition() {
        let p = [PlaceCarte(etat: .libre), PlaceCarte(etat: .libre)]
        XCTAssertEqual(ids(p), ["i:0", "i:1"])
    }

    /// Un appelant qui n'est pas passé par le décodeur peut donner deux fois la même clé : jamais deux identités égales.
    func testDeuxClesEgalesNeDonnentJamaisDeuxIdentitesEgales() {
        let p = [PlaceCarte(cle: "x", etat: .prise, titre: "A"), PlaceCarte(cle: "x", etat: .prise, titre: "B"), PlaceCarte(cle: "x", etat: .prise)]
        let r = ids(p)
        XCTAssertEqual(Set(r).count, r.count, "\(r)")
        XCTAssertEqual(r[0], "c:x")
        XCTAssertEqual(r[1], "t:B#0")
        XCTAssertEqual(r[2], "i:2")
    }

    func testLesPrefixesNeSeConfondentPas() {
        // Un titre qui ressemble à un préfixe ne peut pas égaler une clé ni une position.
        let p = [PlaceCarte(cle: "Karn#0", etat: .prise), PlaceCarte(etat: .prise, titre: "Karn")]
        let r = ids(p)
        XCTAssertEqual(Set(r).count, 2)
    }

    func testLignesTuileEtRonds() {
        let l = [LignePlugin(texte: "Mac", valeur: nil, statut: nil), LignePlugin(texte: "Mac", valeur: nil, statut: nil)]
        XCTAssertEqual(IdentiteCarte.lignesTuile(l).map(\.id), ["t:Mac#0", "t:Mac#1"])
        XCTAssertEqual(IdentiteCarte.ronds([PlaceLignePlugin(etat: .libre), PlaceLignePlugin(etat: .prise)]).map(\.id), ["i:0", "i:1"])
    }

    func testLigneDeCarteParCle() {
        let l = [LigneCarte(cle: "job-1", titre: "Relais"), LigneCarte(cle: "job-2", titre: "Relais")]
        XCTAssertEqual(IdentiteCarte.lignes(l).map(\.id), ["c:job-1", "c:job-2"])
    }
}

// Les couches d'état : prise → libre ne SAUTE pas (mêmes couches, seules les opacités changent), et chaque état a sa signature.

final class CouchesPlaceTests: XCTestCase {

    func testChaqueEtatAUneSignatureDistincte() {
        let detail = EtatPlaceCarte.allCases.map { CouchesPlaceDetail.de($0) }
        for i in detail.indices { for j in detail.indices where i < j { XCTAssertNotEqual(detail[i], detail[j], "\(EtatPlaceCarte.allCases[i]) = \(EtatPlaceCarte.allCases[j])") } }
        let ronds = EtatPlaceCarte.allCases.map { CouchesRond.de($0) }
        for i in ronds.indices { for j in ronds.indices where i < j { XCTAssertNotEqual(ronds[i], ronds[j]) } }
    }

    func testLibreEstUnContourSansFondEtPriseUnFondSansContour() {
        let libre = CouchesPlaceDetail.de(.libre), prise = CouchesPlaceDetail.de(.prise)
        XCTAssertEqual(libre.pointilleLibre, 1); XCTAssertEqual(libre.fondProfond, 0)
        XCTAssertEqual(prise.fondProfond, 1); XCTAssertEqual(prise.pointilleLibre, 0)
    }

    func testToutesLesOpacitesSontEntreZeroEtUn() {
        for e in EtatPlaceCarte.allCases {
            let c = CouchesPlaceDetail.de(e), r = CouchesRond.de(e)
            for v in [c.fondProfond, c.fondAccent, c.fondInconnu, c.traitAccent, c.traitInconnu, c.pointilleLibre, c.pointillePanne,
                      r.pleinTexte, r.pleinAccent, r.pleinGris, r.traitGris, r.pointillePanne] {
                XCTAssertTrue((0...1).contains(v), "\(e)")
            }
        }
    }
}

// La GARDE : chaque type de donnée que le contrat sait envoyer est rattaché à une surface du registre.

final class SurfacesPluginGardeTests: XCTestCase {

    func testChaqueComposantDeTuileADeSaSurface() {
        let exemples: [DonneesPlugin] = [
            .stat(DonneesStat(valeur: "1", unite: nil, libelle: nil, detail: nil, tendance: nil)),
            .list(DonneesListe(titre: nil, lignes: [])),
            .status(DonneesEtat(titre: "t", message: nil)),
            .gauge(DonneesJauge(valeur: 1, min: 0, max: 2, libelle: nil, unite: nil, texte: nil)),
            .text(DonneesTexte(titre: nil, texte: "x")),
        ]
        XCTAssertEqual(Set(exemples.map(\.composant)).count, ComposantPlugin.allCases.count, "un exemple par composant")
        for d in exemples { XCTAssertEqual(SurfacesPlugin.surface(donnees: d), .pluginTuile) }
    }

    func testChaquePieceDeCarteADeSaSurfaceSelonSaZone() {
        let places = PieceCarte.places(titre: nil, places: [])
        let liste = PieceCarte.liste(titre: nil, lignes: [], autres: 0, pied: nil)
        let phrase = PieceCarte.phrase(PhraseCarte(texte: "x"))
        let barres = FixturesCartesPlugin.barres, chiffres = FixturesCartesPlugin.chiffres
        XCTAssertEqual(SurfacesPlugin.surface(piece: places, zone: .colonne), .pluginDetail)
        XCTAssertEqual(SurfacesPlugin.surface(piece: liste, zone: .colonne), .pluginDetail)
        XCTAssertEqual(SurfacesPlugin.surface(piece: phrase, zone: .colonne), .pluginDetail)
        XCTAssertEqual(SurfacesPlugin.surface(piece: phrase, zone: .pied), .pluginDetailPied)
        XCTAssertEqual(SurfacesPlugin.surface(piece: barres, zone: .pied), .pluginDetailPied)
        XCTAssertEqual(SurfacesPlugin.surface(piece: chiffres, zone: .pied), .pluginDetailPied)
    }

    /// Les pièces dont un élément peut porter un détail ont la surface du panneau ; les autres n'en ont pas.
    func testLePanneauDeDetailADeSaSurface() {
        XCTAssertEqual(SurfacesPlugin.surfacePanneau(piece: .places(titre: nil, places: [])), .pluginDetailPanneau)
        XCTAssertEqual(SurfacesPlugin.surfacePanneau(piece: .liste(titre: nil, lignes: [], autres: 0, pied: nil)), .pluginDetailPanneau)
        // 17/12 : une phrase coupée (texte entier au toucher) et les barres (détail au survol) ouvrent aussi le panneau.
        XCTAssertEqual(SurfacesPlugin.surfacePanneau(piece: .phrase(PhraseCarte(texte: "x"))), .pluginDetailPanneau)
        XCTAssertEqual(SurfacesPlugin.surfacePanneau(piece: FixturesCartesPlugin.barres), .pluginDetailPanneau)
        XCTAssertNil(SurfacesPlugin.surfacePanneau(piece: FixturesCartesPlugin.chiffres))
    }
}
