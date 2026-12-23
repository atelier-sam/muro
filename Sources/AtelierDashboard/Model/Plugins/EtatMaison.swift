// EtatMaison.swift
//
// Ce que la page Maison montre PENDANT qu'un geste est en route (V1.7) : la valeur demandée s'affiche AVANT la réponse du
// plugin (optimiste), le geste est confirmé quand le serveur répond 2xx et que le plugin est relu, annulé par un échec
// (le ressort ramène la tuile, elle se secoue UNE fois, la phrase reste 8 s).
//
// La partie PURE (`ValeurDemandee`, `SurchargeMaison`, `ProjectionMaison`) se teste sans vue ; `EtatMaison` n'est que
// l'état observable qui la porte, un par carte de plugin.
//
// RÈGLE DE RÉCONCILIATION : la réponse du plugin est la vérité. Une surcharge ne la masque que le temps qu'elle n'a pas pu
// la rattraper : tant que l'envoi est en vol, puis jusqu'à la première réponse PLUS RÉCENTE que celle qui l'a vu naître, au
// plus `delaiMax` secondes (un serveur lent ne fait pas revenir la lampe en arrière sous le doigt, un serveur muet
// non plus ne la fige pas).

import Foundation
import MonitorEngine
import Observation

/// Ce que la personne vient de demander à un élément.
enum ValeurDemandee: Equatable, Sendable {
    /// Un variateur ou un volet réglé à ce pourcentage.
    case niveau(Int)
    /// Une lampe ou un interrupteur basculé.
    case allume(Bool)
    /// La consigne d'un thermostat.
    case consigne(Double)
    /// La scène lancée (l'identifiant de sa commande).
    case scene(String)
    /// Le contrôle d'un accessoire (V1.7 bis), cité par sa commande : un accessoire a deux contrôles au plus, chacun sa valeur.
    case controle(commande: String, ControleDemande)

    /// La clé de la surcharge : l'identifiant de l'élément, sauf pour un contrôle d'accessoire, qui ajoute sa commande (deux
    /// contrôles d'un même accessoire ne se recouvrent pas).
    func cle(pour id: String) -> String {
        if case .controle(let commande, _) = self { return "\(id)|\(commande)" }
        return id
    }
}

/// Ce que la personne vient de demander à un contrôle d'accessoire.
enum ControleDemande: Equatable, Sendable {
    case bascule(Bool)
    case valeur(Double)
    /// L'option choisie est la commande de la clé.
    case choix
}

struct SurchargeMaison: Equatable, Sendable {
    var valeur: ValeurDemandee
    var envoyeA: Date
    /// `generatedAtEpoch` de la réponse que la personne avait sous les yeux en demandant.
    var epoque: Int
    /// Le serveur a répondu 2xx : plus rien n'est en vol.
    var confirmee: Bool

    /// Combien de secondes une surcharge confirmée attend la réponse suivante du plugin.
    static let delaiMax: TimeInterval = 6

    /// Vraie tant qu'elle doit recouvrir la réponse du plugin.
    func vivante(epoqueCourante: Int, maintenant: Date) -> Bool {
        guard confirmee else { return true }
        return epoqueCourante <= epoque && maintenant.timeIntervalSince(envoyeA) < Self.delaiMax
    }
}

enum ProjectionMaison {

    /// L'élément tel que la personne doit le voir : la réponse du plugin recouverte de la valeur demandée. Une valeur qui ne
    /// va pas avec le composant (un `niveau` sur un interrupteur) est ignorée : la projection ne change jamais de genre.
    static func projeter(_ e: ElementRiche, _ v: ValeurDemandee?) -> ElementRiche {
        guard let v else { return e }
        var p = e
        switch (e.genre, v) {
        case (.variateur(let variantes, _, let niveau, let couleur), .niveau(let n)):
            let n = min(max(n, 0), 100)
            p.genre = .variateur(variantes: variantes, allume: n > 0, niveau: n, couleur: couleur)
        case (.variateur(let variantes, _, let niveau, let couleur), .allume(let b)):
            // Rallumée sans niveau connu : la lampe revient à son plein, la réponse du plugin corrigera.
            let n = b ? (niveau > 0 ? niveau : 100) : niveau
            p.genre = .variateur(variantes: variantes, allume: b, niveau: n, couleur: couleur)
        case (.interrupteur, .allume(let b)):
            p.genre = .interrupteur(allume: b)
        case (.thermostat(_, let mesure, let bornes), .consigne(let c)):
            p.genre = .thermostat(consigne: c, mesure: mesure, bornes: bornes)
        case (.volet, .niveau(let n)):
            p.genre = .volet(ouverture: min(max(n, 0), 100))
        case (.scene(let boutons, _), .scene(let id)):
            p.genre = .scene(boutons: boutons, active: id)
        case (.accessoire(var a), .controle(let commande, let demande)):
            a.controles = a.controles.map { c in
                switch (c, demande) {
                case (.bascule(let cmd, _), .bascule(let b)) where cmd == commande:
                    .bascule(commande: cmd, etat: b)
                case (.valeur(let cmd, _, let bornes), .valeur(let v)) where cmd == commande:
                    .valeur(commande: cmd, valeur: v, bornes: bornes)
                case (.choix(let options, _), .choix) where options.contains { $0.commande == commande }:
                    .choix(options: options, choisi: commande)
                default:
                    c
                }
            }
            p.genre = .accessoire(a)
        default:
            break
        }
        return p
    }
}

@MainActor @Observable
final class EtatMaison {

    /// La valeur demandée de chaque élément, par identifiant.
    private(set) var surcharges: [String: SurchargeMaison] = [:]
    /// Combien de fois chaque élément a échoué : la tuile se secoue UNE fois à chaque incrément.
    private(set) var secousses: [String: Int] = [:]
    /// Le doigt posé sur une scène : d'où part l'onde, et pour quelle scène (une onde par toucher).
    private(set) var ondes: [String: OndeScene] = [:]
    /// La phrase d'échec de la carte, 8 s.
    let phrase = PhraseEchec()
    /// L'élément dont l'envoi a échoué en dernier : la phrase se lit SUR sa tuile, tant qu'elle dure.
    private(set) var dernierEchec: String?
    /// La tuile soulevée (réglage en cours) : les autres s'atténuent (0,8) pour que le regard reste sur elle.
    private(set) var tuileLevee: String?

    // MARK: Les couleurs des scènes (V1.7 bis)

    /// Ce que chaque scène a donné à ses lampes membres, relevé sur les réponses qui ont suivi son activation (élément → commande
    /// → couleurs). Un CACHE de l'exemplaire, jamais `state.json` : `surMemoire` le fait écrire par le modèle.
    private(set) var couleursMemorisees: CouleursMemorisees = [:]
    /// Appelé quand la mémoire change (le modèle la range sur le disque, hors du fil principal).
    @ObservationIgnored var surMemoire: (@MainActor (CouleursMemorisees) -> Void)?
    /// Les scènes lancées dont le relevé reste ouvert : `élément|commande` → l'instant du toucher. Six secondes
    /// (`CouleursScene.fenetreReleve`) : la relecture immédiate voit parfois la scène à moitié, celle de 2 s la voit entière, et
    /// chacune corrige la précédente.
    @ObservationIgnored private var releves: [String: Date] = [:]

    /// La mémoire lue au démarrage (aucun rappel : ce qui vient du disque n'a pas à y être réécrit).
    func charger(memoire: CouleursMemorisees) { couleursMemorisees = memoire }

    /// La personne touche le bouton `commande` de la scène `id` : le relevé s'ouvre.
    func sceneLancee(id: String, commande: String, maintenant: Date = Date()) {
        releves["\(id)|\(commande)"] = maintenant
    }

    /// L'envoi a échoué : la scène n'a rien changé, rien à relever.
    func sceneEchouee(id: String, commande: String) {
        releves["\(id)|\(commande)"] = nil
    }

    /// Une réponse du plugin arrive : chaque relevé ouvert lit les couleurs des lampes membres de SA scène. Un relevé périmé se
    /// ferme ; une scène dont aucun membre n'est dans la réponse ne change rien (`nil`). Rend vrai si la mémoire a changé.
    @discardableResult
    func relever(elements: [ElementRiche], maintenant: Date = Date()) -> Bool {
        guard !releves.isEmpty else { return false }
        var changee = false
        for (cle, depuis) in releves.sorted(by: { $0.key < $1.key }) {
            guard maintenant.timeIntervalSince(depuis) < CouleursScene.fenetreReleve else { releves[cle] = nil; continue }
            let morceaux = cle.split(separator: "|", maxSplits: 1).map(String.init)
            guard morceaux.count == 2, let scene = elements.first(where: { $0.id == morceaux[0] }),
                  case .scene(let boutons, _) = scene.genre,
                  let bouton = boutons.first(where: { $0.commande == morceaux[1] }), !bouton.membres.isEmpty,
                  let couleurs = CouleursScene.relever(membres: bouton.membres, elements: elements) else { continue }
            guard couleursMemorisees[morceaux[0]]?[morceaux[1]] != couleurs else { continue }
            // Bornée comme à la lecture : 24 éléments, 12 commandes chacun, 6 couleurs chacune.
            guard couleursMemorisees[morceaux[0]] != nil || couleursMemorisees.count < RichePlugin.maxElements else { continue }
            var parCommande = couleursMemorisees[morceaux[0]] ?? [:]
            guard parCommande[morceaux[1]] != nil || parCommande.count < RichePlugin.maxMembres else { continue }
            parCommande[morceaux[1]] = Array(couleurs.prefix(RichePlugin.maxCouleurs))
            couleursMemorisees[morceaux[0]] = parCommande
            changee = true
        }
        if changee { surMemoire?(couleursMemorisees) }
        return changee
    }

    /// Les couleurs dont le bouton `commande` de la scène `id` se peint : déclarées par la réponse, sinon mémorisées, sinon rien.
    func couleurs(scene id: String, bouton: BoutonSceneRiche) -> CouleursScene.Resolution {
        CouleursScene.resoudre(bouton: bouton, memorisees: couleursMemorisees[id]?[bouton.commande] ?? [])
    }

    struct OndeScene: Equatable {
        var commande: String
        /// Le point du toucher dans le repère de la tuile, 0…1 sur chaque axe.
        var origine: CGPoint
        var numero: Int
    }

    init() {}

    // MARK: Un geste, trois issues

    /// La personne demande : la valeur s'affiche tout de suite.
    func demander(_ valeur: ValeurDemandee, pour id: String, epoque: Int, maintenant: Date = Date()) {
        surcharges[valeur.cle(pour: id)] = SurchargeMaison(valeur: valeur, envoyeA: maintenant, epoque: epoque, confirmee: false)
    }

    /// Le serveur a répondu : la surcharge attend la réponse suivante du plugin (ou `delaiMax`). `cle` : la surcharge d'un
    /// contrôle d'accessoire (`ValeurDemandee.cle`), `id` sinon.
    func confirmer(id: String, cle: String? = nil, maintenant: Date = Date()) {
        let k = cle ?? id
        guard var s = surcharges[k] else { return }
        s.confirmee = true
        s.envoyeA = maintenant
        surcharges[k] = s
    }

    /// L'envoi a échoué : la tuile revient à ce que le plugin disait, se secoue, la phrase parle.
    func echouer(id: String, cle: String? = nil, phrase texte: String) {
        surcharges[cle ?? id] = nil
        secousses[id, default: 0] += 1
        dernierEchec = id
        phrase.dire(texte)
    }

    /// Le niveau que le DOIGT (ou la molette) montre en ce moment, avant tout envoi : le halo et la lueur de la page le
    /// suivent, comme le remplissage de la tuile. Absent = rien en cours.
    private(set) var niveauxMontres: [String: Int] = [:]

    /// Un niveau en cours de réglage (`nil` : le geste est fini, la valeur demandée ou celle du plugin reprend la main).
    func montrer(_ id: String, niveau: Int?) {
        if let niveau { niveauxMontres[id] = niveau } else { niveauxMontres[id] = nil }
    }

    /// La phrase que la tuile `id` doit dire : la sienne, tant que sa phrase d'échec dure.
    func phrasePour(_ id: String) -> String? {
        dernierEchec == id ? phrase.phrase : nil
    }

    /// Une tuile se soulève (`true`) ou se repose (`false`). Se reposer ne retire que SA levée : une autre tuile soulevée entre-temps reste.
    func lever(_ id: String, _ levee: Bool) {
        if levee { tuileLevee = id } else if tuileLevee == id { tuileLevee = nil }
    }

    /// Les autres tuiles s'atténuent quand l'une est soulevée.
    func attenuation(de id: String) -> Double {
        guard let l = tuileLevee, l != id else { return 1 }
        return Self.opaciteVoisine
    }

    static let opaciteVoisine: Double = 0.8

    /// L'élément n'a plus de valeur demandée (un geste annulé, Échap).
    func annuler(id: String) { surcharges[id] = nil }

    // MARK: Lecture

    func valeur(pour id: String, epoqueCourante: Int, maintenant: Date = Date()) -> ValeurDemandee? {
        guard let s = surcharges[id], s.vivante(epoqueCourante: epoqueCourante, maintenant: maintenant) else { return nil }
        return s.valeur
    }

    func elementProjete(_ e: ElementRiche, epoqueCourante: Int, maintenant: Date = Date()) -> ElementRiche {
        var projete = ProjectionMaison.projeter(e, valeur(pour: e.id, epoqueCourante: epoqueCourante, maintenant: maintenant))
        // Un accessoire porte une valeur demandée PAR CONTRÔLE (clé « id|commande »), dans l'ordre des commandes pour que deux
        // projections identiques donnent le même élément.
        if case .accessoire = e.genre {
            let prefixe = e.id + "|"
            for cle in surcharges.keys.filter({ $0.hasPrefix(prefixe) }).sorted() {
                guard let s = surcharges[cle], s.vivante(epoqueCourante: epoqueCourante, maintenant: maintenant) else { continue }
                projete = ProjectionMaison.projeter(projete, s.valeur)
            }
        }
        return projete
    }

    /// Retire les surcharges que la réponse a rattrapées (appelé quand une réponse arrive).
    func purger(epoqueCourante: Int, maintenant: Date = Date()) {
        let restantes = surcharges.filter { $0.value.vivante(epoqueCourante: epoqueCourante, maintenant: maintenant) }
        if restantes.count != surcharges.count { surcharges = restantes }
    }

    /// Retire les surcharges que le TEMPS a rattrapées (un plugin muet ne fige pas la lampe) : l'époque n'y compte pas.
    func purgerLesPerimees(maintenant: Date = Date()) { purger(epoqueCourante: Int.min, maintenant: maintenant) }

    // MARK: Onde d'une scène

    /// Le doigt est posé sur le bouton d'une scène : l'onde part de ce point.
    func lancerOnde(tuile id: String, commande: String, origine: CGPoint) {
        let numero = (ondes[id]?.numero ?? 0) + 1
        ondes[id] = OndeScene(commande: commande, origine: origine, numero: numero)
    }
}
