import Foundation
import SwiftUI
import Testing
@testable import AtelierDashboard
@testable import MonitorEngine

// Les passages de la musique (tâche #73) : le moment d'un état à l'autre, l'anti-rebond (une pause d'un instant ne joue
// rien), la scène que le décor lit, et le plan du décor (pose, effets, entrée et sortie de l'onde). Pur : aucun écran,
// aucune musique jouée (des `NowPlaying` construits).

private func etat(_ titre: String = "Midnight City", joue: Bool = true, artiste: String = "M83") -> EtatLecture {
    EtatLecture(titre: !titre.isEmpty, enLecture: joue, identite: "\(titre)|\(artiste)")
}

private func lecture(_ titre: String = "Midnight City", joue: Bool = true, panne: Bool = false) -> NowPlaying {
    var n = NowPlaying(title: titre, artist: "M83", album: "", progress: 0, elapsed: "", duration: "", isPlaying: joue,
                       device: "")
    n.sourceEnPanne = panne
    return n
}

@Suite("Musique animée : les passages")
struct PassageMusiqueTests {

    @Test("Chaque passage a son moment")
    func moments() {
        let rien = EtatLecture.rien
        #expect(PassageMusique.entre(avant: rien, apres: etat()) == .apparition)
        #expect(PassageMusique.entre(avant: etat(joue: false), apres: etat()) == .lecture)
        #expect(PassageMusique.entre(avant: etat(), apres: etat(joue: false)) == .pause)
        #expect(PassageMusique.entre(avant: etat(), apres: rien) == .arret)
        #expect(PassageMusique.entre(avant: etat(joue: false), apres: rien) == .arret)
        #expect(PassageMusique.entre(avant: etat(), apres: etat("Wait")) == .changement)
        #expect(PassageMusique.entre(avant: etat(joue: false), apres: etat("Wait")) == .changement)
        // Un morceau qui arrive déjà en pause : le décor se pose assoupi, sans éveil ni balayage.
        #expect(PassageMusique.entre(avant: rien, apres: etat(joue: false)) == nil)
        #expect(PassageMusique.entre(avant: etat(), apres: etat()) == nil)
        #expect(PassageMusique.entre(avant: rien, apres: rien) == nil)
    }

    @Test("« Rien en lecture », un titre vide et une source en panne ne sont pas des morceaux")
    func presence() {
        #expect(EtatLecture(lecture()).titre)
        #expect(!EtatLecture(lecture(NowPlaying.rienEnLecture, joue: false)).titre)
        #expect(!EtatLecture(lecture("")).titre)
        #expect(!EtatLecture(lecture("Spotify ne répond pas", panne: true)).titre)
        #expect(EtatLecture(lecture("", joue: true)) == .rien)
        #expect(EtatLecture(lecture()).phase == .lecture)
        #expect(EtatLecture(lecture(joue: false)).phase == .pause)
        #expect(EtatLecture(lecture("")).phase == .arret)
    }

    @Test("Anti-rebond : une pause plus courte que le délai ne joue rien, ni pause ni lecture")
    func rebond() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var a = AntiRebondPassage(retenu: etat())
        let s1 = a.observer(etat(joue: false), a: t0)
        #expect(s1.moment == nil)
        #expect(s1.revoirA == t0.addingTimeInterval(AntiRebondPassage.delai))
        let s2 = a.observer(etat(), a: t0.addingTimeInterval(0.4))
        #expect(s2.moment == nil && s2.revoirA == nil)
        #expect(a.retenu == etat())
        #expect(a.revoir(a: t0.addingTimeInterval(2)).moment == nil)
    }

    @Test("Anti-rebond : une pause qui tient est retenue à la relecture ; la reprise part tout de suite")
    func pauseConfirmee() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var a = AntiRebondPassage(retenu: etat())
        _ = a.observer(etat(joue: false), a: t0)
        // Un même état relu garde son heure de départ.
        #expect(a.observer(etat(joue: false), a: t0.addingTimeInterval(0.5)).revoirA == t0.addingTimeInterval(AntiRebondPassage.delai))
        #expect(a.revoir(a: t0.addingTimeInterval(0.5)).moment == nil)       // trop tôt : rien
        #expect(a.revoir(a: t0.addingTimeInterval(AntiRebondPassage.delai)).moment == .pause)
        #expect(a.retenu == etat(joue: false))
        #expect(a.observer(etat(), a: t0.addingTimeInterval(5)).moment == .lecture)
    }

    @Test("Anti-rebond : l'arrêt attend aussi ; un morceau qui s'enchaîne pendant l'attente est un changement")
    func arretEtEnchainement() {
        let t0 = Date(timeIntervalSinceReferenceDate: 1000)
        var a = AntiRebondPassage(retenu: etat())
        #expect(a.observer(.rien, a: t0).moment == nil)
        #expect(a.observer(etat("Wait"), a: t0.addingTimeInterval(0.3)).moment == .changement)
        #expect(a.revoir(a: t0.addingTimeInterval(3)).moment == nil)
        #expect(a.observer(.rien, a: t0.addingTimeInterval(4)).moment == nil)
        #expect(a.revoir(a: t0.addingTimeInterval(5)).moment == .arret)
        #expect(a.observer(etat(), a: t0.addingTimeInterval(6)).moment == .apparition)
    }

    @Test("La scène : la phase retenue, un numéro neuf par passage, l'horloge pour la fraîcheur")
    @MainActor func scene() {
        var t = Date(timeIntervalSinceReferenceDate: 1000)
        let m = ModeleSceneMusicale()
        m.horloge = { t }
        m.observer(lecture())
        #expect(m.scene.phase == .lecture)
        #expect(m.scene.passage?.moment == .apparition)
        let premier = m.scene.passage?.numero
        m.observer(lecture(joue: false))
        #expect(m.scene.phase == .lecture)               // pas encore confirmée
        t = t.addingTimeInterval(1)
        m.revoirMaintenant()
        #expect(m.scene.phase == .pause)
        #expect(m.scene.passage?.moment == .pause)
        #expect(m.scene.passage?.numero != premier)
        #expect(m.scene.passage?.frais(a: t.addingTimeInterval(1)) == true)
        #expect(m.scene.passage?.frais(a: t.addingTimeInterval(Passage.fraicheur + 0.1)) == false)
        #expect(SceneMusicale.depuis(lecture(joue: false)) == SceneMusicale(phase: .pause, passage: nil))
    }
}

@Suite("Musique animée : le plan du décor")
struct PlanDecorMusicalTests {
    private let defaut = ChoregraphieMusique.defaut
    private func passage(_ m: MomentMusique) -> Passage { Passage(moment: m, numero: 1, instant: Date()) }
    private func avec(_ moment: MomentMusique, _ effet: EffetDecor) -> ChoregraphieMusique {
        var c = ChoregraphieMusique.defaut
        c[moment] = effet
        return c
    }

    @Test("La pose suit la phase et l'effet de la pause ; seul l'arrêt démonte le décor")
    func poses() {
        #expect(PlanDecorMusical.pose(.lecture, defaut) == .vivant)
        #expect(PlanDecorMusical.pose(.pause, defaut) == .assoupi)
        #expect(PlanDecorMusical.pose(.pause, avec(.pause, .figer)) == .fige)
        #expect(PlanDecorMusical.pose(.pause, avec(.pause, .effacer)) == .efface)
        #expect(PlanDecorMusical.pose(.arret, defaut) == nil)
        #expect(PlanDecorMusical.decorMonte(.pause))
        #expect(!PlanDecorMusical.decorMonte(.arret))
        // La réaction ne tourne que vivante (aucune lecture des niveaux en pause) ; la pochette ne recule qu'assoupie.
        #expect(PoseDecor.vivant.reagit && !PoseDecor.assoupi.reagit && !PoseDecor.fige.reagit)
        #expect(PoseDecor.assoupi.pochetteEnRetrait && !PoseDecor.fige.pochetteEnRetrait)
    }

    @Test("Le fond de la pochette de l'Ambient : en lecture et en pause, sauf effacé, jamais sans couleurs")
    func fondPochette() {
        #expect(PlanDecorMusical.fondPochette(.lecture, defaut, couleurs: true))
        #expect(PlanDecorMusical.fondPochette(.pause, defaut, couleurs: true))
        #expect(!PlanDecorMusical.fondPochette(.pause, avec(.pause, .effacer), couleurs: true))
        #expect(!PlanDecorMusical.fondPochette(.arret, defaut, couleurs: true))
        #expect(!PlanDecorMusical.fondPochette(.lecture, defaut, couleurs: false))
    }

    @Test("Les effets ponctuels d'un passage, et aucun sous « Réduire les animations »")
    func effets() {
        // Le défaut ne lance plus l'anneau à la reprise (retour du 02/12) ; l'éveil choisi par un thème le lance encore.
        #expect(PlanDecorMusical.effets(passage(.lecture), defaut, reduit: false) == [.releve])
        #expect(PlanDecorMusical.effets(passage(.lecture), avec(.lecture, .eveil), reduit: false) == [.anneau, .releve])
        #expect(PlanDecorMusical.effets(passage(.lecture), avec(.lecture, .aucun), reduit: false).isEmpty)
        #expect(PlanDecorMusical.effets(passage(.apparition), defaut, reduit: false) == [.balayage])
        #expect(PlanDecorMusical.effets(passage(.changement), defaut, reduit: false) == [.balayage])
        #expect(PlanDecorMusical.effets(passage(.changement), avec(.changement, .fondu), reduit: false).isEmpty)
        #expect(PlanDecorMusical.effets(passage(.pause), defaut, reduit: false).isEmpty)
        for m in MomentMusique.allCases { #expect(PlanDecorMusical.effets(passage(m), defaut, reduit: true).isEmpty) }
        #expect(PlanDecorMusical.effets(nil, defaut, reduit: false).isEmpty)
    }

    @Test("L'onde entre et sort par l'effet de l'apparition et de l'arrêt")
    func entreeSortie() {
        #expect(PlanDecorMusical.entreeOnde(defaut) == .fondu)            // balayage : fondu, puis la lumière
        #expect(PlanDecorMusical.entreeOnde(avec(.apparition, .montee)) == .remontee(PlanOnde.montee))
        #expect(PlanDecorMusical.entreeOnde(avec(.apparition, .aucun)) == .aucune)
        #expect(PlanDecorMusical.sortieOnde(defaut) == .remontee(PlanOnde.descente))
        #expect(PlanDecorMusical.sortieOnde(avec(.arret, .fondu)) == .fondu)
        #expect(PlanDecorMusical.sortieOnde(avec(.arret, .aucun)) == .aucune)
    }

    @Test("Le jeton de la pochette : assoupir, l'éveil qui rebondit, rien pour « aucun »")
    func jetonPochette() {
        let reprise = SceneMusicale(phase: .lecture, passage: passage(.lecture))
        #expect(PlanDecorMusical.jetonPochette(retrait: true, scene: reprise, defaut) == .assoupir)
        #expect(PlanDecorMusical.jetonPochette(retrait: false, scene: reprise, defaut) == .eveil)
        #expect(PlanDecorMusical.jetonPochette(retrait: false, scene: reprise, avec(.lecture, .aucun)) == nil)
        #expect(PlanDecorMusical.jetonPochette(retrait: false, scene: SceneMusicale(phase: .arret, passage: passage(.arret)),
                                               defaut) == .fondu)
    }

    @Test("Le passage d'une vue Core Animation : figer et effacer se posent d'un coup, un passage périmé ne rejoue rien")
    func passageDecor() {
        let t = Date(timeIntervalSinceReferenceDate: 1000)
        let reprise = SceneMusicale(phase: .lecture, passage: Passage(moment: .lecture, numero: 7, instant: t))
        let p = PassageDecor.depuis(reprise, defaut, reduit: false, maintenant: t.addingTimeInterval(0.2))
        #expect(p.pose == .vivant && p.numero == 7 && p.frais && !p.instantane && p.effets.contains(.releve))
        #expect(!PassageDecor.depuis(reprise, defaut, reduit: false, maintenant: t.addingTimeInterval(9)).frais)
        #expect(PassageDecor.depuis(reprise, defaut, reduit: true).instantane)
        #expect(PassageDecor.depuis(reprise, avec(.lecture, .aucun), reduit: false).instantane)
        let figee = SceneMusicale(phase: .pause, passage: nil)
        #expect(PassageDecor.depuis(figee, avec(.pause, .figer), reduit: false).instantane)
        #expect(!PassageDecor.depuis(figee, defaut, reduit: false).instantane)
    }

    @Test("La teinte assoupie : décolorée vers la luminance, puis assombrie (les filtres de la maquette)")
    func teinte() {
        let gris = PlanDecorMusical.teinteAssoupie(r: 0.5, g: 0.5, b: 0.5)
        #expect(abs(gris.r - 0.41) < 0.001 && abs(gris.g - 0.41) < 0.001)
        let rouge = PlanDecorMusical.teinteAssoupie(r: 1, g: 0, b: 0)
        #expect(rouge.r < 0.82 && rouge.g > 0 && rouge.r > rouge.g)      // moins saturé, plus sombre
    }
}
