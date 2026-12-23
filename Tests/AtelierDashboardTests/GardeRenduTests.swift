import Testing
import Foundation
import CoreGraphics
import MonitorEngine
@testable import AtelierDashboard

// Garde du rendu (retour du 12/10 : « je veux au moins que ça puisse automatiquement se réparer »).
@Suite struct GardeRenduTests {

    @Test func unTemoinQuiSeDessineNeDeclencheRien() {
        #expect(GardeRendu.decider(echecsConsecutifs: 0, relanceurActif: true) == .rien)
    }

    @Test func premierEchecReenregistreLesPolices() {
        #expect(GardeRendu.decider(echecsConsecutifs: 1, relanceurActif: true) == .reenregistrer)
    }

    @Test func deuxiemeEchecRelanceLApp() {
        #expect(GardeRendu.decider(echecsConsecutifs: 2, relanceurActif: true) == .relancer)
        #expect(GardeRendu.decider(echecsConsecutifs: 7, relanceurActif: true) == .relancer)
    }

    /// Sans relanceur, quitter laisserait le mur NOIR : on ne quitte jamais.
    @Test func sansRelanceurOnNeQuitteJamais() {
        #expect(GardeRendu.decider(echecsConsecutifs: 2, relanceurActif: false) == .reenregistrer)
        #expect(GardeRendu.decider(echecsConsecutifs: 9, relanceurActif: false) == .reenregistrer)
    }

    @Test func lesTaillesChangentDUnTourALAutre() {
        let t = GardeRendu.tailles
        #expect(t.count > 1)
        #expect(zip(t, t.dropFirst() + [t[0]]).allSatisfy { $0 != $1 })
    }

    @Test func uneImageVideNAAucunPixelEncre() throws {
        let ctx = try #require(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(ctx.makeImage())
        #expect(GardeRendu.pixelsEncres(image) == 0)
    }

    @MainActor @Test func leTemoinSeDessineDansLaPoliceDeLApp() {
        Fonts.register()
        for taille in GardeRendu.tailles {
            #expect(GardeRendu.texteSeDessine(taille: taille) == true, "témoin vide à \(taille) pt")
        }
    }

    @Test func relanceurActifSeulementAvecLAgentEtSansPause() throws {
        let fm = FileManager.default
        let maison = fm.temporaryDirectory.appending(path: "maison-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: maison) }
        let agents = maison.appending(path: "Library/LaunchAgents")
        try fm.createDirectory(at: agents, withIntermediateDirectories: true)
        #expect(!GardeRendu.relanceurActif(maison: maison))

        try Data().write(to: agents.appending(path: "\(IdentiteProduit.courante.identifiantPaquet)-watch.plist"))
        #expect(GardeRendu.relanceurActif(maison: maison))

        try Data().write(to: maison.appending(path: ".atelier-dashboard-nowatch"))
        #expect(!GardeRendu.relanceurActif(maison: maison))
    }

    // MARK: - Écran en veille (08/11 : cinq relances pour rien pendant que l'écran dormait)

    @Test func pasDeMesurePendantLaVeille() {
        #expect(!GardeRendu.doitMesurer(ecranEndormi: true, depuisReveil: nil))
        // Même si un réveil ancien est connu : l'écran dort de nouveau, donc on ne mesure pas.
        #expect(!GardeRendu.doitMesurer(ecranEndormi: true, depuisReveil: .seconds(3600)))
    }

    @Test func graceDeCentVingtSecondesApresLeReveil() {
        #expect(!GardeRendu.doitMesurer(ecranEndormi: false, depuisReveil: .zero))
        #expect(!GardeRendu.doitMesurer(ecranEndormi: false, depuisReveil: .seconds(119)))
        #expect(GardeRendu.doitMesurer(ecranEndormi: false, depuisReveil: .seconds(120)))
        #expect(GardeRendu.doitMesurer(ecranEndormi: false, depuisReveil: .seconds(121)))
    }

    /// App lancée écran allumé, jamais vu dormir : on mesure tout de suite (témoin de contrôle).
    @Test func sansReveilConnuOnMesure() {
        #expect(GardeRendu.doitMesurer(ecranEndormi: false, depuisReveil: nil))
    }

    @Test func laGraceParDefautEstCentVingtSecondes() {
        #expect(GardeRendu.graceApresReveil == .seconds(120))
    }

    /// Pendant la veille le témoin n'est même pas dessiné, et la mesure sautée ne compte ni échec ni succès.
    @Test func ecranEndormiLeTemoinNEstPasEvalue() {
        var appels = 0
        let b = GardeRendu.tour(echecs: 1, ecranEndormi: true, depuisReveil: nil,
                                temoin: { appels += 1; return false }, relanceurActif: { true })
        #expect(appels == 0)
        #expect(b == GardeRendu.Bilan(echecs: 0, geste: .rien, issue: .suspendue))
    }

    @Test func pendantLaGraceLeTemoinNEstPasEvalueNonPlus() {
        var appels = 0
        let b = GardeRendu.tour(echecs: 0, ecranEndormi: false, depuisReveil: .seconds(60),
                                temoin: { appels += 1; return false }, relanceurActif: { true })
        #expect(appels == 0)
        #expect(b.issue == .suspendue)
        #expect(b.geste == .rien)
    }

    /// Le compte d'échecs d'affilée repart à zéro au réveil : un échec avant la veille et un échec après
    /// ne font PAS deux d'affilée (sinon l'app quitterait au premier tour après la nuit).
    @Test func leCompteRepartAZeroApresLaVeille() {
        let avant = GardeRendu.tour(echecs: 0, ecranEndormi: false, depuisReveil: nil, temoin: { false }, relanceurActif: { true })
        #expect(avant == GardeRendu.Bilan(echecs: 1, geste: .reenregistrer, issue: .vide))
        let nuit = GardeRendu.tour(echecs: avant.echecs, ecranEndormi: true, depuisReveil: nil, temoin: { false }, relanceurActif: { true })
        #expect(nuit.echecs == 0)
        let apres = GardeRendu.tour(echecs: nuit.echecs, ecranEndormi: false, depuisReveil: .seconds(120), temoin: { false }, relanceurActif: { true })
        #expect(apres == GardeRendu.Bilan(echecs: 1, geste: .reenregistrer, issue: .vide))
    }

    /// TÉMOIN POSITIF : un vrai échec écran allumé relance toujours (deux témoins vides d'affilée).
    @Test func unVraiEchecEcranAllumeRelanceToujours() {
        var echecs = 0
        var gestes: [GardeRendu.Geste] = []
        for _ in 0..<2 {
            let b = GardeRendu.tour(echecs: echecs, ecranEndormi: false, depuisReveil: nil, temoin: { false }, relanceurActif: { true })
            echecs = b.echecs
            gestes.append(b.geste)
        }
        #expect(gestes == [.reenregistrer, .relancer])
    }

    /// Idem après un réveil ancien (plus de 120 s) : la garde a retrouvé tous ses moyens.
    @Test func unVraiEchecLongtempsApresLeReveilRelanceToujours() {
        var echecs = 0
        var dernier = GardeRendu.Geste.rien
        for _ in 0..<2 {
            let b = GardeRendu.tour(echecs: echecs, ecranEndormi: false, depuisReveil: .seconds(7200), temoin: { false }, relanceurActif: { true })
            echecs = b.echecs
            dernier = b.geste
        }
        #expect(dernier == .relancer)
    }

    @Test func sansRelanceurUnVraiEchecNeQuittePas() {
        var echecs = 0
        for _ in 0..<4 {
            let b = GardeRendu.tour(echecs: echecs, ecranEndormi: false, depuisReveil: nil, temoin: { false }, relanceurActif: { false })
            echecs = b.echecs
            #expect(b.geste != .relancer)
        }
        #expect(echecs == 4)
    }

    /// Rendu impossible (`nil`) : pas une preuve de texte vide, le compte ne bouge pas.
    @Test func unRenduImpossibleNeCompteRien() {
        let b = GardeRendu.tour(echecs: 1, ecranEndormi: false, depuisReveil: nil, temoin: { nil }, relanceurActif: { true })
        #expect(b == GardeRendu.Bilan(echecs: 1, geste: .rien, issue: .illisible))
    }

    @Test func unTemoinQuiSeDessineRemetLeCompteAZero() {
        let b = GardeRendu.tour(echecs: 1, ecranEndormi: false, depuisReveil: nil, temoin: { true }, relanceurActif: { true })
        #expect(b == GardeRendu.Bilan(echecs: 0, geste: .rien, issue: .dessine))
    }

    /// La nuit du 08/11 rejouée : écran éteint, témoin vide à chaque minute (7 h = 420 tours), réveil, puis
    /// 120 s de grâce où l'on rend encore vide : aucune relance, aucun réenregistrement, jamais.
    @Test func laNuitDuHuitNovembreNeRelanceRien() {
        var echecs = 0
        for _ in 0..<420 {
            let b = GardeRendu.tour(echecs: echecs, ecranEndormi: true, depuisReveil: nil, temoin: { false }, relanceurActif: { true })
            echecs = b.echecs
            #expect(b.geste == .rien)
        }
        for s in stride(from: 0, to: 120, by: 30) {
            let b = GardeRendu.tour(echecs: echecs, ecranEndormi: false, depuisReveil: .seconds(s), temoin: { false }, relanceurActif: { true })
            echecs = b.echecs
            #expect(b.geste == .rien, "relance à \(s) s après le réveil")
        }
        #expect(echecs == 0)
    }

    // MARK: - VeilleEcran (état pur)

    @Test func laVeilleNeSignaleQueLesChangements() {
        var v = VeilleEcran()
        let t0 = ContinuousClock.now
        #expect(v.observer(endormi: false, a: t0) == nil)          // déjà éveillé : rien à dire
        #expect(v.observer(endormi: true, a: t0) == .veille)
        #expect(v.observer(endormi: true, a: t0 + .seconds(60)) == nil)   // relecture : même état, pas de 2e ligne
        #expect(v.observer(endormi: false, a: t0 + .seconds(100)) == .reveil)
        #expect(v.observer(endormi: false, a: t0 + .seconds(160)) == nil)
    }

    @Test func leTempsDepuisLeReveilSeMesureAPartirDuReveil() {
        var v = VeilleEcran()
        let t0 = ContinuousClock.now
        #expect(v.depuisReveil(a: t0) == nil)                       // jamais dormi
        _ = v.observer(endormi: true, a: t0)
        #expect(v.depuisReveil(a: t0 + .seconds(500)) == nil)       // endormi : pas de réveil en cours
        _ = v.observer(endormi: false, a: t0 + .seconds(1000))
        #expect(v.depuisReveil(a: t0 + .seconds(1119)) == .seconds(119))
        #expect(v.depuisReveil(a: t0 + .seconds(1120)) == .seconds(120))
    }

    @Test func uneNouvelleVeilleEffaceLeReveilPrecedent() {
        var v = VeilleEcran()
        let t0 = ContinuousClock.now
        _ = v.observer(endormi: true, a: t0)
        _ = v.observer(endormi: false, a: t0 + .seconds(10))
        _ = v.observer(endormi: true, a: t0 + .seconds(20))
        #expect(v.endormi)
        #expect(v.depuisReveil(a: t0 + .seconds(30)) == nil)
    }

    // MARK: - SuiviVeille (une ligne par veille et par réveil)

    @MainActor final class Journal { var lignes: [String] = []; var ecranDort = false }

    @MainActor @Test func uneSeuleLigneParVeilleEtParReveil() {
        let j = Journal()
        let suivi = SuiviVeille(lire: { j.ecranDort }, noter: { j.lignes.append($0) })
        suivi.relire()
        #expect(j.lignes.isEmpty)                                   // éveillé au départ : rien

        j.ecranDort = true
        for _ in 0..<30 { suivi.relire() }                          // 30 tours de garde pendant la veille
        suivi.observer(endormi: true)                               // la notification arrive aussi
        #expect(j.lignes == ["mesure suspendue : écran en veille"])
        #expect(suivi.etat.endormi)

        j.ecranDort = false
        for _ in 0..<5 { suivi.relire() }
        suivi.observer(endormi: false)
        #expect(j.lignes == ["mesure suspendue : écran en veille", "mesure reprise dans 120 s"])
        #expect(!suivi.etat.endormi)
        #expect(suivi.depuisReveil() != nil)
    }

    /// Une app relancée pendant la veille n'a jamais reçu `screensDidSleep` : la relecture du système
    /// la rend aveugle dès son premier tour (c'est ce que n'aurait pas fait une notification seule).
    @MainActor @Test func uneAppRelanceePendantLaVeilleLaDecouvreParLaRelecture() {
        let j = Journal()
        j.ecranDort = true
        let suivi = SuiviVeille(lire: { j.ecranDort }, noter: { j.lignes.append($0) })
        suivi.relire()
        #expect(suivi.etat.endormi)
        #expect(j.lignes == ["mesure suspendue : écran en veille"])
    }

    /// Le réveil manqué (notification perdue) est rattrapé par la relecture au tour suivant.
    @MainActor @Test func unReveilManqueEstRattrapeParLaRelecture() {
        let j = Journal()
        let suivi = SuiviVeille(lire: { j.ecranDort }, noter: { j.lignes.append($0) })
        j.ecranDort = true
        suivi.relire()
        j.ecranDort = false
        suivi.relire()
        #expect(!suivi.etat.endormi)
        #expect(j.lignes.last == "mesure reprise dans 120 s")
    }

    /// Relecture réelle du système : elle répond sans planter (la valeur dépend de l'écran, pas assertée).
    @Test func laRelectureDuSystemeRepond() {
        _ = GardeRendu.tousLesEcransDorment()
    }
}
