import SwiftUI
import XCTest
@testable import AtelierDashboard

/// Le chemin de la transformation paroles ↔ lecteur, rejoué sans fenêtre à tous les avancements (retour du 24/11 : « ça saute de
/// partout »). Les mesures sont celles du mur (canevas 960 × 540, bloc de 864 × 325 en lecture, 261 en pause), à la louche
/// haute : un texte y prend toute la largeur de sa colonne.
final class PlanDispositionMusiqueTests: XCTestCase {

    typealias Plan = PlanDispositionMusique

    /// Un cas de mesure : la hauteur du bloc, le titre sur une ou deux lignes, une ligne de playlist ou pas.
    struct Cas: CustomStringConvertible {
        let hauteur: CGFloat
        let deuxLignes: Bool
        let playlist: Bool
        var description: String { "H=\(hauteur) titre \(deuxLignes ? 2 : 1) ligne(s)\(playlist ? " + playlist" : "")" }
    }

    static let cas: [Cas] = [325, 261].flatMap { h in
        [false, true].flatMap { deux in [false, true].map { Cas(hauteur: h, deuxLignes: deux, playlist: $0) } }
    }

    /// Les mesures d'un cas, le titre du lecteur borné comme le fait la mise en page (`hauteurMaxTitreLecteur`).
    static func plan(_ c: Cas) -> Plan {
        let taille = CGSize(width: 864, height: c.hauteur)
        let colL = Plan(taille: taille).largeurColonneLecteur
        var m = Plan.Mesures()
        m.badge = CGSize(width: 230, height: 17)
        m.titreParoles = CGSize(width: c.deuxLignes ? 252 : 200, height: c.deuxLignes ? 60 : 30)
        m.artisteLecteur = CGSize(width: colL, height: 29)
        m.artisteParoles = CGSize(width: 252, height: 21)
        m.progression = 29
        m.playlist = c.playlist ? 20 : nil
        m.commandes = 54
        m.reserveTitre = 60
        let borne = Plan(taille: taille, mesures: m).hauteurMaxTitreLecteur
        m.titreLecteur = CGSize(width: c.deuxLignes ? colL : 420, height: min(c.deuxLignes ? 120 : 60, borne))
        return Plan(taille: taille, mesures: m)
    }

    /// Le rectangle VU d'un rôle : sa place, mise à l'échelle depuis son coin haut gauche, remontée comprise.
    static func vu(_ plan: Plan, _ role: RoleMusique, _ p: Double) -> CGRect {
        let pl = plan.placement(role, p: p)
        let r = Plan.rendu(role, p: p)
        return CGRect(x: pl.origine.x, y: pl.origine.y + r.decalage,
                      width: pl.taille.width * r.echelle, height: pl.taille.height * r.echelle)
    }

    static let identite: [RoleMusique] = [.badge, .titreLecteur, .titreParoles, .artisteLecteur, .artisteParoles]
    static let autour: [RoleMusique] = [.commandes, .progression, .playlist, .paroles]
    static let avancements: [Double] = stride(from: 0.0, through: 1.0, by: 0.005).map { $0 }
    /// En deçà, un élément ne se voit plus (sur le fond du mur, 3 % d'un texte clair).
    static let seuilVisible = 0.03

    // MARK: Extrémités

    func testLecteurAZero() {
        let plan = Self.plan(Cas(hauteur: 325, deuxLignes: false, playlist: true))
        let pochette = plan.placement(.pochette, p: 0)
        XCTAssertEqual(pochette.taille.width, 280)
        XCTAssertEqual(pochette.origine.y, (325 - 280) / 2, "la pochette du lecteur est centrée sur la hauteur du bloc")
        for role in [RoleMusique.badge, .titreLecteur, .artisteLecteur, .progression, .commandes, .playlist] {
            XCTAssertEqual(plan.placement(role, p: 0).origine.x, 312, "\(role) commence la colonne à droite de la pochette")
        }
        let col = plan.colonneLecteur
        let bas = plan.placement(.playlist, p: 0).cadre.maxY
        XCTAssertEqual(col[0], 325 - bas, accuracy: 0.01, "la colonne du lecteur est centrée")
        XCTAssertEqual(Plan.rendu(.titreLecteur, p: 0).opacite, 1)
        XCTAssertEqual(Plan.rendu(.titreParoles, p: 0).opacite, 0)
        XCTAssertEqual(Plan.rendu(.paroles, p: 0).opacite, 0)
        XCTAssertEqual(Plan.rendu(.progression, p: 0).opacite, 1)
    }

    func testParolesAUn() {
        let plan = Self.plan(Cas(hauteur: 325, deuxLignes: true, playlist: true))
        let pochette = plan.placement(.pochette, p: 1)
        XCTAssertEqual(pochette.origine, .zero)
        XCTAssertLessThanOrEqual(pochette.taille.width, 240)
        for role in [RoleMusique.badge, .titreParoles, .artisteParoles] {
            XCTAssertEqual(plan.placement(role, p: 1).origine.x, 0, "\(role) est sous la pochette")
        }
        let commandes = plan.placement(.commandes, p: 1)
        XCTAssertEqual(commandes.origine, CGPoint(x: 286, y: 325 - 54))
        XCTAssertEqual(commandes.taille.width, 864 - 286)
        let paroles = plan.placement(.paroles, p: 1).cadre
        XCTAssertEqual(paroles, CGRect(x: 286, y: 0, width: 578, height: 325 - 14 - 54))
        XCTAssertEqual(Plan.rendu(.paroles, p: 1).opacite, 1)
        XCTAssertEqual(Plan.rendu(.titreLecteur, p: 1).opacite, 0)
        XCTAssertEqual(Plan.rendu(.progression, p: 1).opacite, 0)
        XCTAssertEqual(Plan.rendu(.playlist, p: 1).opacite, 0)
    }

    /// La pochette des paroles garde la MÊME taille qu'un titre tienne sur une ligne ou sur deux : changer de morceau ne la
    /// fait pas grandir ni rapetisser.
    func testPochetteDesParolesNeDependPasDuTitre() {
        for h in [CGFloat(325), 261] {
            let une = Self.plan(Cas(hauteur: h, deuxLignes: false, playlist: false)).pochetteParoles
            let deux = Self.plan(Cas(hauteur: h, deuxLignes: true, playlist: true)).pochetteParoles
            XCTAssertEqual(une, deux, "H=\(h)")
        }
    }

    // MARK: Le bloc ne grandit jamais

    /// Avant, la disposition des paroles faisait 364 points dans une place de 325 : le bloc débordait et repoussait l'horloge.
    /// Ici aucun rôle visible ne sort du bloc, à aucun avancement. Seule exception, mesurée : ce qui s'efface en descendant
    /// (la remontée à l'envers de la playlist, au bas de la colonne) entre dans la marge VIDE sous le bloc, jamais au-delà.
    func testRienNeSortDuBloc() {
        let margeSousLeBloc: CGFloat = 16   // `AmbientScene` : `.padding(.vertical, 16)`, puis la marge du canevas
        XCTAssertLessThan(CGFloat(Mouvement.decalageRemontee), margeSousLeBloc)
        for c in Self.cas {
            let plan = Self.plan(c)
            let bloc = CGRect(origin: .zero, size: plan.taille).insetBy(dx: -0.5, dy: -0.5)
            for p in Self.avancements {
                for role in RoleMusique.allCases where role != .reserveTitre && (role != .playlist || c.playlist) {
                    let rendu = Plan.rendu(role, p: p)
                    guard rendu.opacite > Self.seuilVisible else { continue }
                    let r = Self.vu(plan, role, p).offsetBy(dx: 0, dy: -rendu.decalage)
                    XCTAssertTrue(bloc.contains(r), "\(c) p=\(p) : \(role) \(r) sort du bloc")
                }
            }
        }
    }

    // MARK: Aucune collision en route

    /// L'identité (badge, titre, artiste) ne passe sur rien d'autre que la pochette, qui la couvre (elle est dessinée au-dessus).
    /// C'est le défaut qu'avait la bascule d'avant : titre et artiste traversaient la barre de commandes et les paroles.
    func testLIdentiteNeTraverseNiCommandesNiParoles() {
        for c in Self.cas {
            let plan = Self.plan(c)
            for p in Self.avancements {
                for a in Self.identite where Plan.rendu(a, p: p).opacite > Self.seuilVisible {
                    let ra = Self.vu(plan, a, p).insetBy(dx: 0.5, dy: 0.5)
                    for b in Self.autour where (b != .playlist || c.playlist) && Plan.rendu(b, p: p).opacite > Self.seuilVisible {
                        let rb = Self.vu(plan, b, p)
                        XCTAssertFalse(ra.intersects(rb), "\(c) p=\(p) : \(a) \(ra) passe sur \(b) \(rb)")
                    }
                }
            }
        }
    }

    /// Les commandes glissent vers le bas en même temps que la progression et la playlist s'effacent : elles ne passent jamais
    /// sur une ligne encore visible.
    func testLesCommandesNePassentPasSurCeQuiSEfface() {
        for c in Self.cas {
            let plan = Self.plan(c)
            for p in Self.avancements {
                let commandes = Self.vu(plan, .commandes, p).insetBy(dx: 0.5, dy: 0.5)
                for b in [RoleMusique.progression, .playlist] where (b != .playlist || c.playlist) {
                    guard Plan.rendu(b, p: p).opacite > Self.seuilVisible else { continue }
                    XCTAssertFalse(commandes.intersects(Self.vu(plan, b, p)), "\(c) p=\(p) : commandes sur \(b)")
                }
            }
        }
    }

    // MARK: Les deux couches d'un texte

    /// À tout avancement, les deux couches d'un texte sont VUES au même corps : le fondu croisé entre elles ne montre jamais
    /// un grand titre sur un petit.
    func testLesCouchesOntLeMemeCorpsAToutAvancement() {
        for p in Self.avancements {
            let tl = Plan.rendu(.titreLecteur, p: p).echelle * Plan.corpsTitreLecteur
            let tp = Plan.rendu(.titreParoles, p: p).echelle * Plan.corpsTitreParoles
            XCTAssertEqual(tl, tp, accuracy: 0.001, "titre p=\(p)")
            let al = Plan.rendu(.artisteLecteur, p: p).echelle * Plan.corpsArtisteLecteur
            let ap = Plan.rendu(.artisteParoles, p: p).echelle * Plan.corpsArtisteParoles
            XCTAssertEqual(al, ap, accuracy: 0.001, "artiste p=\(p)")
            let somme = Plan.rendu(.titreLecteur, p: p).opacite + Plan.rendu(.titreParoles, p: p).opacite
            XCTAssertEqual(somme, 1, accuracy: 1e-9, "les deux couches se relaient sans trou ni double, p=\(p)")
        }
    }

    /// Les deux couches d'un texte partent et arrivent au même point : elles voyagent ensemble.
    func testLesCouchesVoyagentEnsemble() {
        let plan = Self.plan(Cas(hauteur: 325, deuxLignes: true, playlist: true))
        for p in Self.avancements {
            XCTAssertEqual(plan.placement(.titreLecteur, p: p).origine, plan.placement(.titreParoles, p: p).origine)
            XCTAssertEqual(plan.placement(.artisteLecteur, p: p).origine, plan.placement(.artisteParoles, p: p).origine)
        }
    }

    // MARK: Continuité

    /// Aucun saut entre deux images voisines : d'un avancement au suivant (pas de 0,005), aucun rôle ne bouge de plus de
    /// 4 points ni ne change d'opacité de plus de 5 %.
    func testLeCheminEstContinu() {
        for c in Self.cas {
            let plan = Self.plan(c)
            for (a, b) in zip(Self.avancements, Self.avancements.dropFirst()) {
                for role in RoleMusique.allCases where role != .reserveTitre {
                    let ra = Self.vu(plan, role, a), rb = Self.vu(plan, role, b)
                    XCTAssertLessThan(abs(ra.minX - rb.minX) + abs(ra.minY - rb.minY), 4, "\(c) \(role) saute entre \(a) et \(b)")
                    let oa = Plan.rendu(role, p: a).opacite, ob = Plan.rendu(role, p: b).opacite
                    XCTAssertLessThan(abs(oa - ob), 0.05, "\(c) \(role) clignote entre \(a) et \(b)")
                }
            }
        }
    }

    /// Le ressort de la porte dépasse sa cible : la transformation, elle, ne rebondit pas.
    func testLAvancementEstBorne() {
        let plan = Self.plan(Cas(hauteur: 325, deuxLignes: false, playlist: true))
        for role in RoleMusique.allCases {
            XCTAssertEqual(plan.placement(role, p: 1.04), plan.placement(role, p: 1))
            XCTAssertEqual(plan.placement(role, p: -0.04), plan.placement(role, p: 0))
            XCTAssertEqual(Plan.rendu(role, p: 1.04), Plan.rendu(role, p: 1))
        }
    }

    // MARK: Le titre du lecteur

    /// Un titre de deux lignes en pause (bloc de 261) se réduit pour tenir ; la borne ne descend jamais sous une ligne.
    func testLaHauteurDuTitreDuLecteurEstBornee() {
        let plan = Self.plan(Cas(hauteur: 261, deuxLignes: true, playlist: true))
        XCTAssertLessThan(plan.hauteurMaxTitreLecteur, 120)
        XCTAssertGreaterThanOrEqual(plan.hauteurMaxTitreLecteur, Plan.corpsTitreLecteur * 0.5 * 1.25)
        let minuscule = Plan(taille: CGSize(width: 864, height: 80), mesures: plan.mesures)
        XCTAssertEqual(minuscule.hauteurMaxTitreLecteur, Plan.corpsTitreLecteur * 0.5 * 1.25)
    }

    func testTailleSansPropositionEstLIdeale() {
        XCTAssertEqual(DispositionMusique.taille(.unspecified), CGSize(width: 864, height: 341))
        XCTAssertEqual(DispositionMusique.taille(.infinity), CGSize(width: 864, height: 341))
        XCTAssertEqual(DispositionMusique.taille(ProposedViewSize(width: 700, height: 300)), CGSize(width: 700, height: 300))
    }

    /// Debout (23/12) : dans les deux dispositions on lit de haut en bas, sans que rien ne se recouvre ni ne sorte du bloc.
    func testDeboutToutSEmpileSansSeRecouvrir() {
        let taille = CGSize(width: 524, height: 820)
        var m = Plan.Mesures()
        m.badge = CGSize(width: 230, height: 17)
        m.titreLecteur = CGSize(width: 420, height: 120)
        m.titreParoles = CGSize(width: 300, height: 60)
        m.artisteLecteur = CGSize(width: 440, height: 29)
        m.artisteParoles = CGSize(width: 200, height: 21)
        m.progression = 29
        m.playlist = 20
        m.commandes = 54
        m.reserveTitre = 60
        let plan = Plan(taille: taille, mesures: m, debout: true)
        let lecteur: [RoleMusique] = [.pochette, .badge, .titreLecteur, .artisteLecteur, .progression, .commandes, .playlist]
        let paroles: [RoleMusique] = [.pochette, .badge, .titreParoles, .artisteParoles, .progression, .commandes, .paroles]
        for (p, roles) in [(0.0, lecteur), (1.0, paroles)] {
            var bas: CGFloat = 0
            for role in roles {
                let cadre = plan.placement(role, p: p).cadre
                XCTAssertGreaterThanOrEqual(cadre.minY, bas - 0.01, "\(role) à p=\(p)")
                XCTAssertGreaterThanOrEqual(cadre.minX, 0, "\(role) à p=\(p)")
                XCTAssertLessThanOrEqual(cadre.maxX, taille.width + 0.01, "\(role) à p=\(p)")
                bas = cadre.maxY
            }
            XCTAssertLessThanOrEqual(bas, taille.height + 0.01, "p=\(p)")
        }
        XCTAssertGreaterThan(plan.placement(.pochette, p: 0).taille.width, plan.placement(.pochette, p: 1).taille.width)
        XCTAssertGreaterThan(plan.placement(.paroles, p: 1).taille.height, 150, "les paroles gardent de quoi se lire")
        XCTAssertEqual(Plan.rendu(.progression, p: 1, debout: true).opacite, 1, "la barre reste avec les paroles")
    }
}
