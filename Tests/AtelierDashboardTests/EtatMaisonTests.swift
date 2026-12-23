// EtatMaisonTests.swift
//
// L'optimisme de la page Maison (V1.7) : la valeur demandée s'affiche avant la réponse, la réponse du plugin reprend la
// main dès qu'elle est plus récente (ou après 6 s), un échec rend la valeur du plugin et compte une secousse.

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("État de la page Maison : valeur demandée, confirmation, échec")
@MainActor
struct EtatMaisonTests {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func lampe(niveau: Int = 40) -> ElementRiche {
        ElementRiche(id: "lampe", libelle: "Lampe", piece: "Salon",
                     genre: .variateur(variantes: VarianteRiche.allCases, allume: niveau > 0, niveau: niveau, couleur: nil),
                     basculer: "bascule", regler: "regle")
    }

    // MARK: Projection

    @Test("un niveau demandé recouvre la lampe : allumée à ce niveau, éteinte à zéro, borné à 0-100")
    func projectionNiveau() {
        let l = lampe()
        guard case .variateur(_, let allume, let niveau, _) = ProjectionMaison.projeter(l, .niveau(72)).genre else { Issue.record("genre"); return }
        #expect(allume && niveau == 72)
        guard case .variateur(_, let a0, let n0, _) = ProjectionMaison.projeter(l, .niveau(0)).genre else { Issue.record("genre"); return }
        #expect(!a0 && n0 == 0)
        guard case .variateur(_, _, let n9, _) = ProjectionMaison.projeter(l, .niveau(900)).genre else { Issue.record("genre"); return }
        #expect(n9 == 100)
    }

    @Test("rallumer une lampe sans niveau connu la remet au plein ; l'éteindre garde son niveau")
    func projectionBascule() {
        guard case .variateur(_, let allume, let niveau, _) = ProjectionMaison.projeter(lampe(niveau: 0), .allume(true)).genre else { Issue.record("genre"); return }
        #expect(allume && niveau == 100)
        guard case .variateur(_, let a, let n, _) = ProjectionMaison.projeter(lampe(niveau: 40), .allume(false)).genre else { Issue.record("genre"); return }
        #expect(!a && n == 40)
    }

    @Test("une valeur qui ne va pas avec le composant est ignorée : la projection ne change jamais de genre")
    func projectionIgnoreLeMalAdapte() {
        let inter = ElementRiche(id: "i", libelle: "Prise", piece: nil, genre: .interrupteur(allume: false), basculer: "b")
        #expect(ProjectionMaison.projeter(inter, .niveau(50)) == inter)
        #expect(ProjectionMaison.projeter(inter, .consigne(20)) == inter)
        #expect(ProjectionMaison.projeter(inter, nil) == inter)
        #expect(ProjectionMaison.projeter(inter, .allume(true)).genre == .interrupteur(allume: true))
    }

    @Test("thermostat, volet et scène prennent leur valeur demandée")
    func projectionAutres() {
        let th = ElementRiche(id: "t", libelle: "Chauffage", piece: nil,
                              genre: .thermostat(consigne: 19, mesure: 18.2, bornes: BornesRiche(min: 7, max: 28, pas: 0.5)), regler: "r")
        #expect(ProjectionMaison.projeter(th, .consigne(21.5)).genre
                == .thermostat(consigne: 21.5, mesure: 18.2, bornes: BornesRiche(min: 7, max: 28, pas: 0.5)))
        let vo = ElementRiche(id: "v", libelle: "Volet", piece: nil, genre: .volet(ouverture: 40), regler: "r")
        #expect(ProjectionMaison.projeter(vo, .niveau(65)).genre == .volet(ouverture: 65))
        let sc = ElementRiche(id: "s", libelle: "Scènes", piece: nil,
                              genre: .scene(boutons: [BoutonSceneRiche(commande: "a", libelle: "A"), BoutonSceneRiche(commande: "b", libelle: "B")],
                                            active: "a"))
        guard case .scene(_, let active) = ProjectionMaison.projeter(sc, .scene("b")).genre else { Issue.record("genre"); return }
        #expect(active == "b")
    }

    // MARK: Réconciliation

    @Test("tant que l'envoi est en vol, la valeur demandée reste, quelle que soit la réponse du plugin")
    func enVol() {
        let s = SurchargeMaison(valeur: .niveau(70), envoyeA: t0, epoque: 100, confirmee: false)
        #expect(s.vivante(epoqueCourante: 100, maintenant: t0.addingTimeInterval(30)))
        #expect(s.vivante(epoqueCourante: 999, maintenant: t0.addingTimeInterval(30)))
    }

    @Test("confirmée, elle cède à la première réponse plus récente, ou après 6 s")
    func confirmee() {
        let s = SurchargeMaison(valeur: .niveau(70), envoyeA: t0, epoque: 100, confirmee: true)
        #expect(s.vivante(epoqueCourante: 100, maintenant: t0.addingTimeInterval(2)), "le plugin n'a pas encore répondu")
        #expect(!s.vivante(epoqueCourante: 101, maintenant: t0.addingTimeInterval(2)), "une réponse plus récente reprend la main")
        #expect(!s.vivante(epoqueCourante: 100, maintenant: t0.addingTimeInterval(6)), "un plugin muet ne fige pas la lampe")
    }

    // MARK: L'état observable

    @Test("demander, confirmer puis relire : la valeur disparaît quand la réponse suivante arrive")
    func cycleComplet() {
        let etat = EtatMaison()
        etat.demander(.niveau(80), pour: "lampe", epoque: 100, maintenant: t0)
        #expect(etat.valeur(pour: "lampe", epoqueCourante: 100, maintenant: t0) == .niveau(80))
        etat.confirmer(id: "lampe", maintenant: t0.addingTimeInterval(0.3))
        #expect(etat.valeur(pour: "lampe", epoqueCourante: 100, maintenant: t0.addingTimeInterval(1)) == .niveau(80))
        #expect(etat.valeur(pour: "lampe", epoqueCourante: 101, maintenant: t0.addingTimeInterval(1)) == nil)
        etat.purger(epoqueCourante: 101, maintenant: t0.addingTimeInterval(1))
        #expect(etat.surcharges.isEmpty)
    }

    @Test("un échec rend la valeur du plugin, compte une secousse et dit sa phrase")
    func echec() {
        let etat = EtatMaison()
        etat.demander(.niveau(80), pour: "lampe", epoque: 100, maintenant: t0)
        etat.echouer(id: "lampe", phrase: "Le serveur n'a pas répondu.")
        #expect(etat.valeur(pour: "lampe", epoqueCourante: 100, maintenant: t0) == nil)
        #expect(etat.secousses["lampe"] == 1)
        #expect(etat.phrase.phrase == "Le serveur n'a pas répondu.")
        etat.echouer(id: "lampe", phrase: "Encore.")
        #expect(etat.secousses["lampe"] == 2, "chaque échec est une secousse de plus")
        #expect(etat.secousses["autre"] == nil)
    }

    @Test("la phrase d'un échec se lit sur la tuile qui a échoué, et sur aucune autre")
    func phraseSurSaTuile() {
        let etat = EtatMaison()
        #expect(etat.phrasePour("lampe") == nil)
        etat.echouer(id: "lampe", phrase: "Le serveur n'a pas répondu.")
        #expect(etat.phrasePour("lampe") == "Le serveur n'a pas répondu.")
        #expect(etat.phrasePour("autre") == nil)
        etat.phrase.effacer()
        #expect(etat.phrasePour("lampe") == nil, "la phrase s'est effacée : la tuile reprend sa face normale")
    }

    @Test("une tuile soulevée atténue les autres à 0,8 ; se reposer rend leur pleine opacité, sans retirer une autre levée")
    func levee() {
        let etat = EtatMaison()
        #expect(etat.attenuation(de: "a") == 1)
        etat.lever("a", true)
        #expect(etat.attenuation(de: "a") == 1, "la tuile soulevée garde sa pleine opacité")
        #expect(etat.attenuation(de: "b") == 0.8)
        etat.lever("b", true)
        etat.lever("a", false)
        #expect(etat.tuileLevee == "b", "a se repose après que b s'est levée : b reste")
        etat.lever("b", false)
        #expect(etat.attenuation(de: "a") == 1)
    }

    @Test("le niveau que le doigt montre se pose puis se retire : le halo le suit le temps du geste")
    func niveauMontre() {
        let etat = EtatMaison()
        #expect(etat.niveauxMontres["lampe"] == nil)
        etat.montrer("lampe", niveau: 63)
        #expect(etat.niveauxMontres["lampe"] == 63)
        etat.montrer("lampe", niveau: nil)
        #expect(etat.niveauxMontres.isEmpty)
    }

    @Test("annuler (Échap) retire la valeur sans secousse ni phrase")
    func annulation() {
        let etat = EtatMaison()
        etat.demander(.niveau(10), pour: "lampe", epoque: 1, maintenant: t0)
        etat.annuler(id: "lampe")
        #expect(etat.valeur(pour: "lampe", epoqueCourante: 1, maintenant: t0) == nil)
        #expect(etat.secousses.isEmpty)
        #expect(etat.phrase.phrase == nil)
    }

    @Test("l'élément projeté suit la valeur vivante et rend l'original sinon")
    func elementProjete() {
        let etat = EtatMaison()
        let l = lampe(niveau: 40)
        #expect(etat.elementProjete(l, epoqueCourante: 1, maintenant: t0) == l)
        etat.demander(.niveau(90), pour: "lampe", epoque: 1, maintenant: t0)
        guard case .variateur(_, _, let n, _) = etat.elementProjete(l, epoqueCourante: 1, maintenant: t0).genre else { Issue.record("genre"); return }
        #expect(n == 90)
    }

    @Test("chaque toucher de scène a son numéro d'onde : une onde par toucher")
    func ondes() {
        let etat = EtatMaison()
        etat.lancerOnde(tuile: "s", commande: "a", origine: CGPoint(x: 0.2, y: 0.5))
        etat.lancerOnde(tuile: "s", commande: "b", origine: CGPoint(x: 0.8, y: 0.5))
        #expect(etat.ondes["s"]?.numero == 2)
        #expect(etat.ondes["s"]?.commande == "b")
        #expect(etat.ondes["s"]?.origine == CGPoint(x: 0.8, y: 0.5))
    }
}
