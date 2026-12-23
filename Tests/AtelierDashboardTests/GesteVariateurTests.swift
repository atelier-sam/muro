// GesteVariateurTests.swift
//
// Le geste d'une lampe (V1.7) : toucher court = basculer, appui long de 0,35 s = mode réglage, glissé de toute la hauteur
// de la tuile = 100 %, molette et flèches = ±5 % avec 400 ms de calme, Échap annule, UNE requête par geste, la dernière
// valeur remplace l'attente. Aucune horloge, aucune fenêtre : les événements portent leur instant.

import Foundation
import Testing
@testable import AtelierDashboard

@Suite("Geste d'un variateur : seuils, valeur, annulation")
struct GesteVariateurTests {
    private static let h = 200.0

    private func geste(_ niveau: Int = 40, pas: Int = 1) -> GesteVariateur {
        GesteVariateur(niveau: niveau, hauteur: Self.h, pas: pas)
    }

    // MARK: Toucher court et appui long

    @Test("toucher court : relâcher avant 0,35 s bascule, sans changer le niveau")
    func toucherCourt() {
        var g = geste()
        g.toucher(t: 0, y: 100)
        #expect(g.phase == .appui)
        #expect(g.echeance == GesteVariateur.dureeAppuiLong)
        #expect(g.relacher(t: 0.2) == .basculer)
        #expect(g.niveau == 40)
        #expect(g.phase == .repos)
        #expect(g.echeance == nil)
    }

    @Test("un doigt qui tremble (dans la tolérance) reste un toucher")
    func toucherAvecTremblement() {
        var g = geste()
        g.toucher(t: 0, y: 100)
        #expect(g.deplacer(t: 0.1, y: 100 + GesteVariateur.toleranceToucher) == .rien)
        #expect(g.phase == .appui)
        #expect(g.relacher(t: 0.2) == .basculer)
    }

    @Test("un doigt qui défile avant 0,35 s n'est ni un toucher ni un réglage : rien ne part")
    func defilementAbandonne() {
        var g = geste()
        g.toucher(t: 0, y: 100)
        _ = g.deplacer(t: 0.1, y: 100 + GesteVariateur.toleranceToucher + 1)
        #expect(g.phase == .termine)
        #expect(g.deplacer(t: 0.5, y: 10) == .rien)
        #expect(g.niveau == 40, "un abandon ne règle rien, même passé 0,35 s")
        #expect(g.relacher(t: 0.6) == .rien)
        #expect(g.phase == .repos)
    }

    @Test("le seuil de l'appui long : 0,349 s n'y est pas, 0,35 s y est")
    func seuilAppuiLong() {
        var avant = geste()
        avant.toucher(t: 1, y: 100)
        _ = avant.battement(t: 1 + GesteVariateur.dureeAppuiLong - 0.001)
        #expect(avant.phase == .appui)
        #expect(!avant.estEnReglage)

        var pile = geste()
        pile.toucher(t: 1, y: 100)
        _ = pile.battement(t: 1 + GesteVariateur.dureeAppuiLong)
        #expect(pile.phase == .reglage)
        #expect(pile.estEnReglage)
        #expect(pile.echeance == nil, "en réglage, plus aucune minuterie à attendre")
    }

    @Test("un relâcher après 0,35 s sans mouvement est un appui long, pas un toucher : rien ne part")
    func relacherApresAppuiLongSansBattement() {
        var g = geste()
        g.toucher(t: 0, y: 100)
        #expect(g.relacher(t: 0.5) == .rien, "le battement n'a pas été servi à temps : le résultat ne change pas")
        #expect(g.niveau == 40)
    }

    // MARK: Glissé

    @Test("glissé : toute la hauteur de la tuile vaut 100 %, vers le haut augmente")
    func glisseToutLaHauteur() {
        var g = geste(0)
        g.toucher(t: 0, y: 200)
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 0)
        #expect(g.niveau == 100)

        var moitie = geste(0)
        moitie.toucher(t: 0, y: 200)
        _ = moitie.battement(t: 0.35)
        _ = moitie.deplacer(t: 0.4, y: 100)
        #expect(moitie.niveau == 50)

        var bas = geste(100)
        bas.toucher(t: 0, y: 0)
        _ = bas.battement(t: 0.35)
        _ = bas.deplacer(t: 0.4, y: 200)
        #expect(bas.niveau == 0)
    }

    @Test("le glissé est RELATIF : le niveau ne saute pas sous le doigt à l'entrée, et reste borné de 0 à 100")
    func glisseRelatifEtBorne() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.battement(t: 0.35)
        #expect(g.niveau == 40, "entrer en réglage ne change rien")
        _ = g.deplacer(t: 0.4, y: 100)  // un quart de la hauteur vers le haut
        #expect(g.niveau == 65)
        _ = g.deplacer(t: 0.5, y: -5_000)
        #expect(g.niveau == 100)
        _ = g.deplacer(t: 0.6, y: 50_000)
        #expect(g.niveau == 0)
    }

    @Test("le glissé commence là où le doigt était à l'appui long, pas là où il l'a posé")
    func ancreALAppuiLong() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.deplacer(t: 0.2, y: 145)  // dans la tolérance : toujours un appui
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 145)
        #expect(g.niveau == 40, "le doigt n'a pas bougé depuis l'appui long")
        _ = g.deplacer(t: 0.5, y: 95)
        #expect(g.niveau == 65)
    }

    @Test("un déplacement qui arrive APRÈS l'échéance entre d'abord en réglage, ancré où le doigt était")
    func deplacementApresEcheance() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.deplacer(t: 0.6, y: 100)  // la minuterie n'est pas passée : le temps, lui, l'a fait
        #expect(g.phase == .reglage)
        #expect(g.niveau == 65)
    }

    @Test("relâcher en réglage envoie UNE fois le niveau, seulement s'il a changé")
    func relacherEnvoie() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 100)
        #expect(g.relacher(t: 0.9) == .envoyer(65))
        #expect(g.phase == .repos)
        #expect(g.relacher(t: 1) == .rien, "un second relâcher n'envoie rien")

        var inchange = geste(40)
        inchange.toucher(t: 0, y: 150)
        _ = inchange.battement(t: 0.35)
        #expect(inchange.relacher(t: 0.9) == .rien, "appui long sans glissé : pas de requête")
    }

    @Test("un glissé qui revient à la valeur de départ n'envoie rien")
    func glisseRevenuAuDepart() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 50)
        _ = g.deplacer(t: 0.5, y: 150)
        #expect(g.niveau == 40)
        #expect(g.relacher(t: 0.6) == .rien)
    }

    @Test("pendant le glissé la valeur se pose sur la grille du pas, et un doigt qui tremble ne bouge rien")
    func glisseSurLaGrille() {
        var g = geste(63, pas: 5)
        g.toucher(t: 0, y: 150)
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 149)  // 0,5 % : moins qu'une demi-marche
        #expect(g.niveau == 63, "le tremblement ne déplace pas 63 sur 65")
        _ = g.deplacer(t: 0.5, y: 100)  // +25 % → 88 → la marche de 5 la plus proche : 90
        #expect(g.niveau == 90)
        #expect(g.niveau % 5 == 0)
    }

    // MARK: Échap

    @Test("Échap en réglage rend la valeur d'avant, et le relâcher qui suit n'envoie rien")
    func echapEnReglage() {
        var g = geste(40)
        g.toucher(t: 0, y: 150)
        _ = g.battement(t: 0.35)
        _ = g.deplacer(t: 0.4, y: 50)
        #expect(g.niveau != 40)
        g.echap()
        #expect(g.niveau == 40)
        #expect(g.phase == .termine)
        #expect(g.deplacer(t: 0.5, y: 0) == .rien)
        #expect(g.niveau == 40, "le doigt encore posé ne règle plus rien")
        #expect(g.relacher(t: 0.6) == .rien)
        #expect(g.phase == .repos)
    }

    @Test("Échap pendant l'appui : ni toucher ni réglage")
    func echapPendantLAppui() {
        var g = geste()
        g.toucher(t: 0, y: 100)
        g.echap()
        #expect(g.relacher(t: 0.1) == .rien)
    }

    @Test("Échap pendant le calme d'une molette : la valeur d'avant revient, rien ne part")
    func echapPendantLeCalme() {
        var g = geste(40)
        g.fleche(t: 0, haut: true)
        #expect(g.niveau == 45)
        g.echap()
        #expect(g.niveau == 40)
        #expect(g.echeance == nil)
        #expect(g.battement(t: 1) == .rien)
    }

    // MARK: Molette et flèches

    @Test("flèches : ±5 %, une seule requête après 400 ms de calme, la dernière valeur")
    func flechesUneSeuleRequete() {
        var g = geste(40)
        g.fleche(t: 0.0, haut: true)
        g.fleche(t: 0.1, haut: true)
        g.fleche(t: 0.2, haut: false)
        g.fleche(t: 0.3, haut: true)
        #expect(g.niveau == 50)
        #expect(g.echeance == 0.3 + GesteVariateur.calmeClavier, "la dernière action repousse l'échéance")
        #expect(g.battement(t: 0.5) == .rien, "pas encore de calme")
        #expect(g.niveau == 50)
        #expect(g.battement(t: 0.8) == .envoyer(50))
        #expect(g.battement(t: 0.9) == .rien, "une rafale = une requête")
        #expect(g.phase == .repos)
    }

    @Test("des flèches qui reviennent à la valeur de départ n'envoient rien ; aux butées, rien ne dépasse")
    func flechesButees() {
        var retour = geste(40)
        retour.fleche(t: 0, haut: true)
        retour.fleche(t: 0.1, haut: false)
        #expect(retour.battement(t: 1) == .rien)

        var haut = geste(98)
        haut.fleche(t: 0, haut: true)
        #expect(haut.niveau == 100)
        #expect(haut.battement(t: 1) == .envoyer(100))

        var plein = geste(100)
        plein.fleche(t: 0, haut: true)
        #expect(plein.battement(t: 1) == .rien, "déjà au maximum : rien à envoyer")

        var bas = geste(3)
        bas.fleche(t: 0, haut: false)
        #expect(bas.niveau == 0)
    }

    @Test("un cran vaut au moins un pas du paramètre")
    func cranAuMoinsUnPas() {
        var g = geste(0, pas: 25)
        g.fleche(t: 0, haut: true)
        #expect(g.niveau == 25)
        g.fleche(t: 0.1, haut: true)
        #expect(g.niveau == 50)
    }

    @Test("molette : un cran tous les `seuilMolette` points, le reste se cumule, un changement de sens repart de zéro")
    func molette() {
        var g = geste(40)
        g.molette(t: 0, delta: GesteVariateur.seuilMolette / 2)
        #expect(g.niveau == 40, "un demi-cran ne change rien")
        #expect(g.phase == .repos)
        g.molette(t: 0.05, delta: GesteVariateur.seuilMolette / 2)
        #expect(g.niveau == 45)
        // Deux crans et demi d'un coup : il reste un demi-cran vers le haut.
        g.molette(t: 0.1, delta: GesteVariateur.seuilMolette * 2.5)
        #expect(g.niveau == 55, "deux crans d'un coup")
        // Le sens change : ce demi-cran vers le haut est oublié (sans cela, deux demi-crans vers le bas ne feraient
        // qu'un demi-cran net).
        g.molette(t: 0.15, delta: -GesteVariateur.seuilMolette / 2)
        #expect(g.niveau == 55)
        g.molette(t: 0.2, delta: -GesteVariateur.seuilMolette / 2)
        #expect(g.niveau == 50, "deux demi-crans dans le même sens font un cran")
        #expect(g.battement(t: 1) == .envoyer(50))
    }

    @Test("molette et flèches sont sans effet pendant un doigt posé")
    func clavierPendantLeDoigt() {
        var g = geste(40)
        g.toucher(t: 0, y: 100)
        g.fleche(t: 0.1, haut: true)
        g.molette(t: 0.1, delta: 100)
        #expect(g.niveau == 40)
        #expect(g.phase == .appui)
    }

    @Test("un doigt qui arrive pendant le calme d'une molette la clôt : une requête, puis le geste commence")
    func doigtPendantLeCalme() {
        var g = geste(40)
        g.fleche(t: 0, haut: true)
        #expect(g.toucher(t: 0.1, y: 100) == .envoyer(45))
        #expect(g.relacher(t: 0.2) == .basculer)
        #expect(g.niveau == 45)
        #expect(g.battement(t: 1) == .rien, "la rafale a déjà été envoyée, une seule fois")
    }

    // MARK: Reprise de l'état, valeurs absurdes

    @Test("le niveau du plugin n'est repris qu'à l'arrêt, tel quel (63 reste 63)")
    func poserNiveau() {
        var g = geste(40, pas: 5)
        g.poser(niveau: 63)
        #expect(g.niveau == 63)
        g.toucher(t: 0, y: 150)
        g.poser(niveau: 10)
        #expect(g.niveau == 63, "un geste en cours garde sa valeur")
        g.poser(niveau: 500)
        #expect(g.niveau == 63)
        _ = g.relacher(t: 0.1)
        g.poser(niveau: 500)
        #expect(g.niveau == 100, "borné")
        g.poser(niveau: -4)
        #expect(g.niveau == 0)
    }

    @Test("une position ou un défilement non fini, une hauteur nulle : rien ne bouge, rien ne plante")
    func valeursAbsurdes() {
        var g = geste(40)
        g.toucher(t: 0, y: .nan)
        _ = g.battement(t: 0.35)
        #expect(g.deplacer(t: 0.4, y: .infinity) == .rien)
        #expect(g.deplacer(t: 0.5, y: -.infinity) == .rien)
        #expect(g.niveau == 40)
        g.hauteur = 0
        _ = g.deplacer(t: 0.6, y: 10)
        #expect(g.niveau == 40, "hauteur nulle : pas de division")
        g.hauteur = .nan
        _ = g.deplacer(t: 0.7, y: 10)
        #expect(g.niveau == 40)
        _ = g.relacher(t: 0.8)

        g.molette(t: 1, delta: .nan)
        g.molette(t: 1, delta: .infinity)
        #expect(g.niveau == 40)
        #expect(g.phase == .repos)
    }

    // MARK: Propriété : sur n'importe quelle suite d'événements

    @Test("sur des milliers de suites d'événements : le niveau reste de 0 à 100, et une fois le doigt levé et le calme passé, plus rien ne part")
    func proprieteSuitesAleatoires() {
        var generateur = SystemRandomNumberGenerator()
        for _ in 0..<3_000 {
            var g = geste(Int.random(in: 0...100, using: &generateur), pas: [1, 5, 10, 25].randomElement(using: &generateur) ?? 1)
            var t = 0.0
            var doigtPose = false
            for _ in 0..<Int.random(in: 1...25, using: &generateur) {
                t += Double.random(in: 0...0.6, using: &generateur)
                switch Int.random(in: 0..<8, using: &generateur) {
                case 0 where !doigtPose:
                    doigtPose = true
                    g.toucher(t: t, y: Double.random(in: 0...200, using: &generateur))
                case 1 where doigtPose:
                    _ = g.deplacer(t: t, y: Double.random(in: -50...250, using: &generateur))
                case 2 where doigtPose:
                    doigtPose = false
                    _ = g.relacher(t: t)
                case 3: _ = g.battement(t: t)
                case 4: g.echap()
                case 5: g.fleche(t: t, haut: Bool.random(using: &generateur))
                case 6: g.molette(t: t, delta: Double.random(in: -30...30, using: &generateur))
                default: break
                }
                #expect((0...100).contains(g.niveau), "niveau hors bornes : \(g.niveau)")
            }
            // Le doigt se lève, le temps passe : tout est clos.
            if doigtPose { _ = g.relacher(t: t) }
            t += 5
            _ = g.battement(t: t)
            #expect(g.phase == .repos)
            #expect(g.echeance == nil)
            #expect(g.battement(t: t + 5) == .rien, "plus rien à envoyer une fois le calme passé")
        }
    }
}

@Suite("Une requête à la fois : la dernière valeur remplace l'attente, jamais une file")
struct EnvoiUniqueTests {

    @Test("libre : la première valeur part tout de suite")
    func libre() {
        var e = EnvoiUnique<Int>()
        #expect(e.estLibre)
        #expect(e.demander(60) == 60)
        #expect(!e.estLibre)
        #expect(e.terminer() == nil, "rien en attente : rien ne repart")
        #expect(e.estLibre)
    }

    @Test("pendant une requête en vol, la dernière valeur REMPLACE l'attente : trois gestes = deux requêtes, pas trois")
    func laDerniereRemplace() {
        var e = EnvoiUnique<Int>()
        var parties: [Int] = []
        if let v = e.demander(10) { parties.append(v) }
        if let v = e.demander(20) { parties.append(v) }
        if let v = e.demander(30) { parties.append(v) }
        #expect(parties == [10], "une seule requête en vol")
        #expect(e.attente == 30)
        if let v = e.terminer() { parties.append(v) }
        #expect(parties == [10, 30], "la dernière valeur seulement, 20 est perdu exprès")
        #expect(e.terminer() == nil)
        #expect(e.estLibre)
    }

    @Test("une requête en échec libère aussi : la valeur en attente part quand même")
    func echecLibere() {
        var e = EnvoiUnique<Int>()
        _ = e.demander(10)
        _ = e.demander(20)
        #expect(e.terminer() == 20)
        #expect(e.enVol == 20)
        #expect(e.terminer() == nil)
    }
}
