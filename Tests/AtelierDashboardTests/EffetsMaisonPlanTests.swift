// EffetsMaisonPlanTests.swift
//
// Les nombres des effets de la page Maison (V1.7) : halo, fond de page, secousse, onde d'une scène, arc et pas d'un
// thermostat. Des fonctions pures : le test les pèse sans rien dessiner.

import CoreGraphics
import Foundation
import Testing
@testable import AtelierDashboard

@Suite("Effets de la page Maison : halo, fond, secousse, onde, arc, pas")
struct EffetsMaisonPlanTests {

    // MARK: Halo

    @Test("une lampe éteinte n'a pas de halo, même à un niveau résiduel")
    func haloEteinte() {
        #expect(HaloLampe.intensite(allume: false, niveau: 80, claire: false) == 0)
        #expect(HaloLampe.intensite(allume: true, niveau: 0, claire: false) == 0)
    }

    @Test("le halo croît avec la luminosité, reste sous 0,8, et brille plus en thème sombre")
    func haloCroissant() {
        var precedent = 0.0
        for n in stride(from: 1, through: 100, by: 11) {
            let sombre = HaloLampe.intensite(allume: true, niveau: n, claire: false)
            #expect(sombre > precedent, "niveau \(n)")
            #expect(sombre <= 0.8 + 1e-12)
            #expect(HaloLampe.intensite(allume: true, niveau: n, claire: true) < sombre)
            precedent = sombre
        }
        #expect(abs(HaloLampe.intensite(allume: true, niveau: 100, claire: false) - 0.8) < 1e-12)
        // Un niveau hors bornes est borné, jamais un halo plus fort que le plein.
        #expect(HaloLampe.intensite(allume: true, niveau: 900, claire: false) == HaloLampe.intensite(allume: true, niveau: 100, claire: false))
    }

    @Test("en thème clair le halo vaut 1,6 fois l'ancien (0,55 x 1,6), reste sous celui du thème sombre, et sa teinte est plus saturée")
    func haloClair() {
        #expect(abs(HaloLampe.facteurClair - 0.88) < 1e-12)
        for n in [1, 20, 60, 100] {
            let sombre = HaloLampe.intensite(allume: true, niveau: n, claire: false)
            let clair = HaloLampe.intensite(allume: true, niveau: n, claire: true)
            #expect(abs(clair - sombre * 0.88) < 1e-12, "niveau \(n)")
            #expect(clair > sombre * 0.55 * 1.5, "la lueur se voit : au moins 1,5 fois l'ancienne")
        }
        // La teinte du halo en thème clair s'éloigne du gris de même luminance ; en thème sombre elle est inchangée.
        let bleue = TeinteLampe(rouge: 0.6, vert: 0.7, bleu: 1)
        #expect(bleue.halo(claire: false) == bleue)
        let claire = bleue.halo(claire: true)
        #expect(claire.bleu - claire.rouge > bleue.bleu - bleue.rouge)
        #expect([claire.rouge, claire.vert, claire.bleu].allSatisfy { $0 >= 0 && $0 <= 1 }, "toujours bornée à 0...1")
    }

    @Test("saturer garde la luminance, borne à 0...1, et k = 1 ne change rien ; k = 0 est le gris")
    func saturation() {
        let t = TeinteLampe(rouge: 0.9, vert: 0.4, bleu: 0.2)
        #expect(t.saturee(1) == t)
        let gris = t.saturee(0)
        #expect(abs(gris.rouge - gris.vert) < 1e-12 && abs(gris.vert - gris.bleu) < 1e-12)
        #expect(abs(gris.rouge - (0.299 * 0.9 + 0.587 * 0.4 + 0.114 * 0.2)) < 1e-12)
        let forte = t.saturee(5)
        #expect([forte.rouge, forte.vert, forte.bleu].allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(t.saturee(.nan) == t, "un facteur illisible ne change rien")
    }

    @Test("l'ampoule allumée garde sa teinte : un peu assombrie en clair, éclaircie en sombre")
    func icone() {
        let t = TeinteLampe(rouge: 0.5, vert: 0.6, bleu: 1)
        let clair = t.icone(claire: true), sombre = t.icone(claire: false)
        #expect(clair.bleu > clair.rouge && sombre.bleu > sombre.rouge, "l'ampoule bleutée reste bleutée")
        #expect(clair.rouge < t.rouge && sombre.rouge > t.rouge)
    }

    // MARK: Remplissage d'une lampe

    @Test("la découpe du liseré : le cadre du texte grossi, jusqu'au bord gauche de la tuile, aux bords fondus")
    func decoupeDuLisere() {
        let bloc = CGRect(x: 14, y: 61, width: 92, height: 62)
        let d = RemplissageLampe.decoupe(bloc: bloc)
        // Elle couvre tout le bloc, avec une marge à droite et en hauteur (une lueur n'a que sa queue sur le chiffre : elle s'efface déjà).
        #expect(d.maxX == bloc.maxX + RemplissageLampe.decoupeDebordDroite)
        #expect(d.minY == bloc.minY - RemplissageLampe.decoupeDebordVertical)
        #expect(d.maxY == bloc.maxY + RemplissageLampe.decoupeDebordVertical)
        #expect(d.minX < 0, "elle va jusqu'au bord gauche : la marge de la tuile ne laisse pas un trait de 6 pt qui se lirait comme une poussière")
        // La hauteur de la marge couvre au moins la demi-lueur : sinon la queue de la lueur resterait sur le haut du chiffre.
        #expect(RemplissageLampe.decoupeDebordVertical >= RemplissageLampe.lueur)
        // Le fondu est franc (un trou net serait un cadre découpé dans la lueur) et reste plus petit que la découpe elle-même.
        #expect(RemplissageLampe.decoupeFondu >= 3)
        #expect(RemplissageLampe.decoupeFondu < RemplissageLampe.decoupeDebordDroite)
        #expect(RemplissageLampe.decoupeRayon >= 4, "le coin arrondi, jamais un angle vif")
        // Un bloc de largeur ou de hauteur nulle ne donne jamais une découpe négative.
        let rien = RemplissageLampe.decoupe(bloc: .zero)
        #expect(rien.width >= 0 && rien.height >= 0)
    }

    // Les encres et la surface du thème sombre de l'Atelier (jetons de `ThemeJetons.atelier`), en composantes 0 à 1.
    private func hex(_ s: String) -> TeinteLampe {
        let v = UInt32(s, radix: 16) ?? 0
        return TeinteLampe(rouge: Double((v >> 16) & 255) / 255, vert: Double((v >> 8) & 255) / 255, bleu: Double(v & 255) / 255)
    }

    /// Les teintes d'essai du plan : or, orange, blanc, bleu clair, jaune pâle, vert vif, magenta, noir.
    private var teintesDuPlan: [TeinteLampe] {
        [hex("FFD6A0"), hex("FF965A"), hex("FFFFFF"), hex("B4D9FF"), hex("FFFF99"), hex("4DFF66"), hex("E633B3"), hex("000000")]
    }

    /// Une SEULE règle dans les deux thèmes : l'opacité la plus forte qui laisse les deux encres à AA, marge comprise.
    private func opacitesRetenues(claire: Bool) -> [Double] {
        // Les jetons de `ThemeJetons.atelier` (surface, texte, texte secondaire).
        let surface = hex(claire ? "FFFDFA" : "1E1914")
        let principale = RemplissageLampe.luminance(hex(claire ? "26201A" : "F3EDE4"))
        let secondaire = RemplissageLampe.luminance(hex(claire ? "6B6460" : "B3A895"))
        var resultat: [Double] = []
        for brute in teintesDuPlan {
            // Comme la vue : la teinte du haut du dégradé (saturée en sombre, telle quelle en clair).
            let teinte = RemplissageLampe.teinteHaut(brute, claire: claire)
            let a = RemplissageLampe.opaciteHautRetenue(teinte: teinte, surface: surface, encrePrincipale: principale,
                                                       encreSecondaire: secondaire, claire: claire)
            resultat.append(a)
            #expect(a >= 0 && a <= RemplissageLampe.opaciteHaut(claire: claire), "jamais au-dessus du plafond")
            let fond = RemplissageLampe.luminance(surface.melange(vers: teinte, a))
            #expect(RemplissageLampe.contraste(luminanceEncre: secondaire, luminanceFond: fond) >= RemplissageLampe.contrasteSecondaire,
                    "la pièce tient 3,0:1 (\(claire ? "clair" : "sombre"))")
            #expect(RemplissageLampe.contraste(luminanceEncre: principale, luminanceFond: fond) >= RemplissageLampe.contrastePrincipal,
                    "le chiffre et le nom tiennent 4,5:1 (\(claire ? "clair" : "sombre"))")
            #expect(RemplissageLampe.encresTiennent(fond: fond, encrePrincipale: principale, encreSecondaire: secondaire) || a == 0,
                    "marge comprise")
        }
        return resultat
    }

    @Test("le haut du dégradé EN CLAIR : une teinte qui tient garde le plafond, le magenta est rendu plus transparent, jamais grisé")
    func hautDuDegradeClair() {
        #expect(RemplissageLampe.contraste(luminanceEncre: 1, luminanceFond: 0) == 21)
        let o = opacitesRetenues(claire: true)
        let plafond = RemplissageLampe.opaciteHaut(claire: true)
        // Or, orange, blanc, bleu clair, jaune pâle, vert vif tiennent déjà : EXACTEMENT le plafond, rien ne bouge d'un pixel.
        for i in 0..<6 { #expect(o[i] == plafond, "la teinte \(i) tient au plafond et ne bouge pas") }
        // Le magenta et le noir, plus sombres, perdent de l'opacité ; le magenta reste franc (plus de 0,35, jamais un gris).
        #expect(o[6] < plafond && o[6] > 0.35, "le magenta est plus transparent qu'au plafond sans être éteint : \(o[6])")
        #expect(o[7] < o[6], "le noir en perd davantage")
    }

    @Test("le haut du dégradé SOMBRE : la teinte la plus lumineuse possible qui laisse les deux encres à AA, pour toute teinte")
    func hautDuDegradeSombre() {
        let surface = hex("1E1914")
        let principale = RemplissageLampe.luminance(hex("F3EDE4")), secondaire = RemplissageLampe.luminance(hex("B3A895"))
        let opacites = opacitesRetenues(claire: false)
        // Une teinte pâle est plus transparente qu'une teinte vive (même luminosité de fond) ; une teinte sombre garde le plafond.
        #expect(opacites[2] < opacites[1], "le blanc est plus transparent que l'orange")
        #expect(opacites[3] < opacites[1] && opacites[4] < opacites[1])
        #expect(opacites[7] == RemplissageLampe.opaciteHaut(claire: false), "du noir ne dépasse jamais la luminosité permise")
        // La teinte reste lumineuse : l'orange tient plus de 0,35 (la surface seule ferait 0), jamais un gris éteint.
        #expect(opacites[1] > 0.35)
        // La teinte du haut est PLUS saturée que celle de la lampe (jamais grisée), et un blanc reste blanc.
        let or = hex("FFD6A0"), saturee = RemplissageLampe.teinteHautSombre(or)
        #expect(saturee.rouge - saturee.bleu > or.rouge - or.bleu, "l'ambre garde sa couleur au lieu de virer au kaki")
        #expect(RemplissageLampe.teinteHautSombre(hex("FFFFFF")) == hex("FFFFFF"))
        // À teinte égale : le rapport (milieu - bas) / (haut - bas) ne bouge pas, l'or ne glisse pas vers le jaune olive.
        func rapport(_ t: TeinteLampe) -> Double { (t.vert - t.bleu) / (t.rouge - t.bleu) }
        #expect(abs(rapport(saturee) - rapport(or)) < 1e-9)
        let vive = RemplissageLampe.teinteHautSombre(hex("2040FF"))
        #expect(vive.rouge >= 0 && vive.bleu <= 1 && vive.vert >= vive.rouge, "toujours dans 0…1, le canal du bas écrêté à 0")
        // Une surface déjà trop claire pour l'encre : rien à poser.
        #expect(RemplissageLampe.opaciteHautRetenue(teinte: hex("FF965A"), surface: hex("FFFFFF"), encrePrincipale: principale,
                                                    encreSecondaire: secondaire, claire: false) == 0)
        // L'encre secondaire est celle qui borne : sans elle le même fond serait permis à une opacité plus forte.
        let teinte = RemplissageLampe.teinteHautSombre(hex("FFD6A0"))
        let avecPiece = RemplissageLampe.opaciteHautRetenue(teinte: teinte, surface: surface, encrePrincipale: principale,
                                                            encreSecondaire: secondaire, claire: false)
        let sansPiece = RemplissageLampe.opaciteHautRetenue(teinte: teinte, surface: surface, encrePrincipale: principale,
                                                            encreSecondaire: principale, claire: false)
        #expect(avecPiece < sansPiece, "la pièce, en gris, borne l'opacité plus que le chiffre")
    }

    @Test("le bord d'un remplissage est ADOUCI : lueur de 6 à 8 pt, filet de 1 pt à 0,35 au plus, jamais un trait opaque")
    func remplissageAdouci() {
        #expect(RemplissageLampe.lueur >= 6 && RemplissageLampe.lueur <= 8)
        #expect(RemplissageLampe.filetEpaisseur <= 1)
        #expect(RemplissageLampe.filetOpacite <= RemplissageLampe.filetOpaciteMax && RemplissageLampe.filetOpaciteMax <= 0.35)
        for claire in [false, true] {
            #expect(RemplissageLampe.pic(claire: claire) < 0.6, "même le cœur de la lueur reste translucide")
            #expect(RemplissageLampe.opaciteHaut(claire: claire) > RemplissageLampe.opaciteBas(claire: claire),
                    "le dégradé est plus lumineux vers le bord haut")
        }
        // Le profil : une cloche de 0 à 0 dont le sommet est au milieu (sur le bord), croissante puis décroissante.
        let profil = RemplissageLampe.profil
        #expect(profil.first?.position == 0 && profil.last?.position == 1)
        #expect(profil.first?.part == 0 && profil.last?.part == 0)
        let sommet = profil.max { $0.part < $1.part }
        #expect(sommet?.position == 0.5 && sommet?.part == 1)
        for (a, b) in zip(profil, profil.dropFirst()) {
            #expect(b.position > a.position)
            if b.position <= 0.5 { #expect(b.part > a.part) } else { #expect(b.part < a.part) }
        }
    }

    @Test("le fond de page est plus discret que le halo et nul à zéro")
    func fondDePage() {
        #expect(FondMaisonPlan.opacite(niveau: 0, claire: false) == 0)
        #expect(FondMaisonPlan.opacite(niveau: 100, claire: false) < HaloLampe.intensite(allume: true, niveau: 100, claire: false))
        #expect(FondMaisonPlan.opacite(niveau: 100, claire: true) < FondMaisonPlan.opacite(niveau: 100, claire: false))
        #expect(FondMaisonPlan.opacite(niveau: -5, claire: false) == 0)
    }

    // MARK: Secousse

    @Test("la secousse part de zéro, revient à zéro, et décroît : six points au plus, UNE fois")
    func secousse() {
        #expect(SecousseCourbe.decalage(progression: 0) == 0)
        #expect(SecousseCourbe.decalage(progression: 1) == 0, "à l'arrivée du compteur, la tuile est à sa place")
        #expect(SecousseCourbe.decalage(progression: 7) == 0)
        var pic = 0.0
        for k in 1..<100 {
            let p = Double(k) / 100
            let x = SecousseCourbe.decalage(progression: p)
            #expect(abs(x) <= SecousseCourbe.amplitude * (1 - p) + 1e-9, "l'enveloppe décroît à \(p)")
            pic = max(pic, abs(x))
        }
        #expect(pic <= 6)
        #expect(pic > 4, "la secousse se voit : plus de quatre points au pic")
    }

    @Test("trois allers-retours : la sinusoïde change de signe cinq fois entre 0 et 1")
    func secousseOscillations() {
        var signe = 0, changements = 0
        for k in 1..<1000 {
            let x = SecousseCourbe.decalage(progression: Double(k) / 1000)
            let s = x > 0 ? 1 : (x < 0 ? -1 : 0)
            if s != 0 { if signe != 0 && s != signe { changements += 1 }; signe = s }
        }
        #expect(changements == 5)
    }

    @Test("une progression non finie ne déplace rien")
    func secousseNonFinie() {
        #expect(SecousseCourbe.decalage(progression: .nan) == 0)
        #expect(SecousseCourbe.decalage(progression: .infinity) == 0)
    }

    // MARK: Onde d'une scène

    @Test("le rayon max va de l'origine au coin le plus éloigné")
    func ondeRayonMax() {
        let t = CGSize(width: 100, height: 60)
        // Origine au centre : la demi-diagonale, 58,31 pt.
        #expect(abs(OndeSceneCourbe.rayonMax(origine: CGPoint(x: 0.5, y: 0.5), taille: t) - (50 * 50 + 30 * 30).squareRoot()) < 1e-9)
        // Origine dans un coin : la diagonale entière.
        #expect(abs(OndeSceneCourbe.rayonMax(origine: CGPoint(x: 0, y: 0), taille: t) - (100 * 100 + 60 * 60).squareRoot()) < 1e-9)
    }

    @Test("le rayon suit le remplissage, jamais négatif quand le ressort repasse sous zéro")
    func ondeRayon() {
        #expect(OndeSceneCourbe.rayon(remplissage: 0, max: 80) == 0)
        #expect(OndeSceneCourbe.rayon(remplissage: 0.5, max: 80) == 40)
        #expect(OndeSceneCourbe.rayon(remplissage: 1, max: 80) == 80)
        #expect(OndeSceneCourbe.rayon(remplissage: -0.03, max: 80) == 0)
        #expect(OndeSceneCourbe.rayon(remplissage: .nan, max: 80) == 0)
    }

    // MARK: Arc

    @Test("l'arc part à 150° et balaie 240° : 150, 270 (en haut), 390")
    func arc() {
        #expect(ArcThermostat.angleDegres(fraction: 0) == 150)
        #expect(ArcThermostat.angleDegres(fraction: 0.5) == 270)
        #expect(ArcThermostat.angleDegres(fraction: 1) == 390)
        #expect(ArcThermostat.angleDegres(fraction: 5) == 390)
        #expect(ArcThermostat.angleDegres(fraction: -1) == 150)
        let haut = ArcThermostat.point(centre: CGPoint(x: 50, y: 50), rayon: 40, degres: 270)
        #expect(abs(haut.x - 50) < 1e-9 && abs(haut.y - 10) < 1e-9, "270° est en haut dans le repère de la vue")
    }

    // MARK: Pas du thermostat

    @Test("un pas de 0,5 monte et descend sur la grille, sans dérive de flottant")
    func pasThermostat() {
        var c = 20.0
        for _ in 0..<7 { c = PasThermostat.apres(c, haut: true, min: 7, max: 28, pas: 0.5) }
        #expect(c == 23.5)
        for _ in 0..<7 { c = PasThermostat.apres(c, haut: false, min: 7, max: 28, pas: 0.5) }
        #expect(c == 20)
        // Un pas de 0,1 : dix pas font un degré exact, pas 0,9999999.
        var d = 19.0
        for _ in 0..<10 { d = PasThermostat.apres(d, haut: true, min: 7, max: 28, pas: 0.1) }
        #expect(d == 20)
    }

    @Test("la consigne ne sort jamais de ses bornes, et une consigne hors grille revient sur la grille")
    func pasBornes() {
        #expect(PasThermostat.apres(28, haut: true, min: 7, max: 28, pas: 0.5) == 28)
        #expect(PasThermostat.apres(7, haut: false, min: 7, max: 28, pas: 0.5) == 7)
        #expect(PasThermostat.apres(20.2, haut: true, min: 7, max: 28, pas: 0.5) == 20.5)
    }

    @Test("des entrées non finies ou un pas nul ne changent pas la consigne")
    func pasInvalide() {
        #expect(PasThermostat.apres(20, haut: true, min: 7, max: 28, pas: 0) == 20)
        #expect(PasThermostat.apres(.nan, haut: true, min: 7, max: 28, pas: 0.5).isNaN)
        #expect(PasThermostat.apres(20, haut: true, min: 28, max: 7, pas: 0.5) == 20)
    }
}
