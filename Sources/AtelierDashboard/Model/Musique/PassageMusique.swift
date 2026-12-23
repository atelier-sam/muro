import Foundation
import Observation
import MonitorEngine

// LES PASSAGES DE LA MUSIQUE (tâche #73, 01/12 : « Si on met en pause ou en lecture, que l'on ait des vraies
// animations »). Le relevé du lecteur (toutes les 3 s, ou au fil des notifications du Mac) dit un ÉTAT ; l'écran a besoin
// de savoir quel PASSAGE vient d'avoir lieu (rien → lecture, lecture → pause…) pour jouer l'effet que la chorégraphie
// résolue (`ChoregraphieMusique`) attache à ce moment.
//
// Tout ce qui décide est PUR et testé (`PassageMusiqueTests`) :
//   - `EtatLecture` : ce que le passage regarde (un titre, la lecture, l'identité du morceau) ;
//   - `PassageMusique.entre` : le moment d'un état à l'autre ;
//   - `AntiRebondPassage` : une pause d'un instant (moins de `delai`, le rebond d'un relevé) ne joue RIEN, au lieu de deux
//     passages (pause puis lecture). Une pause ou un arrêt ne sont retenus qu'une fois confirmés ; la lecture, l'apparition
//     et le changement de morceau partent tout de suite (la personne vient de toucher « lecture » : l'anneau n'attend pas).
// `ModeleSceneMusicale` ne fait que les appliquer au fil du temps (une relecture programmée pour confirmer une pause).

/// Ce qu'un passage regarde dans le lecteur.
struct EtatLecture: Equatable, Sendable {
    /// Un morceau est là (titre lu, source saine). « Rien en lecture » et la phrase d'une source en panne ne sont pas des
    /// morceaux.
    var titre: Bool
    /// Il joue.
    var enLecture: Bool
    /// Qui il est (titre et artiste) : un autre morceau est un CHANGEMENT. Vide sans morceau.
    var identite: String

    static let rien = EtatLecture(titre: false, enLecture: false, identite: "")

    init(titre: Bool, enLecture: Bool, identite: String) {
        self.titre = titre
        self.enLecture = titre && enLecture
        self.identite = titre ? identite : ""
    }

    init(_ now: NowPlaying) {
        let present = !now.sourceEnPanne && !now.title.isEmpty && now.title != NowPlaying.rienEnLecture
        self.init(titre: present, enLecture: now.isPlaying, identite: "\(now.title)|\(now.artist)")
    }

    var phase: PhaseMusique { !titre ? .arret : (enLecture ? .lecture : .pause) }
}

/// L'état durable de la musique, celui que le décor TIENT (le passage, lui, ne dure que le temps de son effet).
enum PhaseMusique: Equatable, Sendable {
    case lecture, pause, arret
}

enum PassageMusique {
    /// Le moment d'un état à l'autre, nil quand rien ne mérite un effet (même état, ou un morceau qui arrive déjà en
    /// pause : le décor se pose assoupi, sans éveil ni balayage).
    static func entre(avant: EtatLecture, apres: EtatLecture) -> MomentMusique? {
        guard avant != apres else { return nil }
        guard apres.titre else { return avant.titre ? .arret : nil }
        guard avant.titre else { return apres.enLecture ? .apparition : nil }
        if avant.identite != apres.identite { return .changement }
        if apres.enLecture != avant.enLecture { return apres.enLecture ? .lecture : .pause }
        return nil
    }
}

/// Un passage à jouer : le moment, un numéro (qui distingue deux passages au même moment) et son instant.
struct Passage: Equatable, Sendable {
    let moment: MomentMusique
    let numero: Int
    let instant: Date

    /// Au-delà, un passage n'est plus joué par une vue qui le découvre en se montant (une page du carrousel bâtie plus
    /// tard rejouerait sinon l'anneau d'une reprise d'il y a dix minutes).
    static let fraicheur: TimeInterval = 1.5

    func frais(a maintenant: Date) -> Bool { maintenant.timeIntervalSince(instant) <= Self.fraicheur }
}

/// L'anti-rebond des passages, PUR : l'état retenu, et l'état observé qui attend sa confirmation.
struct AntiRebondPassage: Equatable, Sendable {
    /// Une pause ou un arrêt plus courts que cela ne jouent rien (le rebond d'un relevé, un morceau qui s'enchaîne).
    static let delai: TimeInterval = 0.9

    private(set) var retenu: EtatLecture
    private(set) var enAttente: (etat: EtatLecture, depuis: Date)?

    init(retenu: EtatLecture = .rien) { self.retenu = retenu }

    static func == (a: AntiRebondPassage, b: AntiRebondPassage) -> Bool {
        a.retenu == b.retenu && a.enAttente?.etat == b.enAttente?.etat && a.enAttente?.depuis == b.enAttente?.depuis
    }

    struct Sortie: Equatable, Sendable {
        /// Le moment à jouer tout de suite.
        var moment: MomentMusique?
        /// Quand relire pour confirmer l'état en attente (nil : rien n'attend).
        var revoirA: Date?
    }

    /// Un relevé du lecteur à l'instant `t`.
    mutating func observer(_ e: EtatLecture, a t: Date) -> Sortie {
        if e == retenu {
            enAttente = nil            // retour à l'état retenu avant confirmation : RIEN ne s'est passé
            return Sortie()
        }
        let moment = PassageMusique.entre(avant: retenu, apres: e)
        if moment == .pause || moment == .arret {
            // Un départ attend sa confirmation ; un même état déjà en attente garde son heure de départ.
            if enAttente?.etat != e { enAttente = (e, t) }
            return Sortie(moment: nil, revoirA: (enAttente?.depuis ?? t).addingTimeInterval(Self.delai))
        }
        enAttente = nil
        retenu = e
        return Sortie(moment: moment, revoirA: nil)
    }

    /// La relecture programmée : l'état en attente est retenu s'il a tenu `delai`.
    mutating func revoir(a t: Date) -> Sortie {
        guard let attente = enAttente else { return Sortie() }
        let echeance = attente.depuis.addingTimeInterval(Self.delai)
        guard t >= echeance else { return Sortie(moment: nil, revoirA: echeance) }
        let moment = PassageMusique.entre(avant: retenu, apres: attente.etat)
        retenu = attente.etat
        enAttente = nil
        return Sortie(moment: moment, revoirA: nil)
    }
}

/// Ce que le décor lit : la phase retenue et le dernier passage. Une seule par processus (`ModeleSceneMusicale`), posée en
/// environnement : la tuile, l'onde, le halo, le bouton de lecture lisent la MÊME.
struct SceneMusicale: Equatable, Sendable {
    var phase: PhaseMusique
    var passage: Passage?

    /// La scène qu'une vue déduit d'un état seul (captures, tests, une surface sans modèle) : la phase, aucun passage.
    static func depuis(_ now: NowPlaying) -> SceneMusicale { SceneMusicale(phase: EtatLecture(now).phase, passage: nil) }
}

/// Applique l'anti-rebond au fil du temps. Possédé par la racine (`RootView`), qui le nourrit à chaque changement du
/// lecteur et le pose en environnement.
@MainActor @Observable
final class ModeleSceneMusicale {
    private(set) var scene = SceneMusicale(phase: .arret, passage: nil)
    @ObservationIgnored private var anti = AntiRebondPassage()
    @ObservationIgnored private var numero = 0
    @ObservationIgnored private var relecture: Task<Void, Never>?
    /// L'horloge (injectée par les tests).
    @ObservationIgnored var horloge: () -> Date = { Date() }

    func observer(_ now: NowPlaying) { appliquer(anti.observer(EtatLecture(now), a: horloge())) }

    private func appliquer(_ s: AntiRebondPassage.Sortie) {
        relecture?.cancel()
        relecture = nil
        let phase = anti.retenu.phase
        var neuve = scene
        neuve.phase = phase
        if let m = s.moment {
            numero += 1
            neuve.passage = Passage(moment: m, numero: numero, instant: horloge())
        }
        if neuve != scene { scene = neuve }
        if let echeance = s.revoirA {
            let attente = max(0, echeance.timeIntervalSince(horloge()))
            relecture = Task { [weak self] in
                try? await Task.sleep(for: .seconds(attente))
                guard !Task.isCancelled, let self else { return }
                self.appliquer(self.anti.revoir(a: self.horloge()))
            }
        }
    }

    /// Pour les tests : la relecture programmée, jouée tout de suite à l'horloge courante.
    func revoirMaintenant() { appliquer(anti.revoir(a: horloge())) }
}

extension NowPlaying {
    /// Ce que le lecteur affiche quand la source se tait : ce n'est pas un morceau (`EtatLecture`).
    static let rienEnLecture = L("Rien en lecture")
}
