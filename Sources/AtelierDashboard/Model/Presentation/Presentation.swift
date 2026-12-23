import SwiftUI

// Le COORDINATEUR de la carte plein cadre (chantier « Animations de base », phase B1).
//
// Il remplace `AppModel.detail` / `openDetail(_:at:in:)` : un `Bool` et un point ne disent ni où on en est de la
// transition, ni d'où la carte est partie, ni ce qu'un deuxième geste doit en faire. Tout le raisonnement est dans
// `EtatPresentation` (pur, testé sans fenêtre) ; ici ne reste que l'exécution : jouer le mouvement `.carte`, attendre
// son achèvement, armer un filet si l'achèvement ne vient pas.
//
// Hors d'`AppModel` exprès : le modèle de l'app change dix fois par seconde (lecture, services, météo) et les vues qui
// lisent la carte ne doivent pas être invalidées par lui, ni lui par elles.
//
// Deux gestes de fermeture, jamais une (AGENTS.md « Retours dans une carte plein écran ») :
//  - `retour()` : Échap, ⌘←, bouton latéral, glissé horizontal, « Retour ». Remonte d'UN niveau DANS la carte
//    (`retourInterne`), et ne ferme que s'il n'y en a plus ;
//  - `fermetureDure()` : ⌘1…9, ⌃Tab, ⌘⇧[ ] et les demandes de page, qui changent de page juste après.

/// Ce qu'un RETOUR a fait : le coordinateur le dit, l'appelant décide du reste (sans carte, Échap vide la recherche
/// de la page Agents, et rien d'autre).
enum ResultatRetour: Equatable, Sendable {
    case aucuneCarte, niveauRemonte, fermee
}

/// Qui joue le mouvement. L'app joue le jeton `.carte` ; un test joue tout de suite et tient l'achèvement à la main
/// (SwiftUI n'en livre aucun hors d'une fenêtre qui s'affiche).
@MainActor
protocol PiloteCarte {
    /// Joue `corps` (le changement d'état visible) sous le mouvement de la carte ; rappelle `achevement` à la fin.
    func jouer(achevement: @escaping @MainActor () -> Void, _ corps: () -> Void)
}

/// Le pilote de l'app : le jeton `.carte`, sous la préférence « Réduire les animations » en vigueur.
struct PiloteMouvement: PiloteCarte {
    func jouer(achevement: @escaping @MainActor () -> Void, _ corps: () -> Void) {
        Mouvement.changer(.carte, achevement: achevement, corps)
    }
}

/// Dans quel sens la carte voyage.
enum SensMorph: Equatable, Sendable {
    /// De la source au plein cadre.
    case ouverture
    /// Du plein cadre à la source (ou, sans source, vers rien : remontée, fondu).
    case fermeture
}

/// Qui joue le MORPH (phase C) : une couche Core Animation qui porte un instantané de la carte (`MorphInstantane`).
/// La carte vivante reste montée sous la couche, masquée ; le coordinateur n'attend que la FIN.
///
/// Ce protocole est la couture entre la machine (pure, testée) et Core Animation (qui ne se teste pas sans fenêtre) :
/// les tests y branchent un faux qui tient l'achèvement à la main.
@MainActor
protocol PiloteMorph: AnyObject {
    /// Joue la transition `forme` de la carte `source` dans le sens `sens`. `achevement` est rappelé UNE fois, quand la
    /// couche a fini (ou tout de suite, sans rien jouer, si elle ne peut pas : fenêtre cachée, instantané impossible).
    /// Un nouvel appel pendant le vol reprend la couche là où elle en est ; l'achèvement du vol précédent ne vient pas.
    func jouer(forme: FormePresentation, sens: SensMorph, source: SourceCarte,
               achevement: @escaping @MainActor () -> Void)
}

@MainActor @Observable
final class Presentation {
    /// Tout l'état, en un seul bloc : une vue qui lit `detail` ET `affichee` ne les voit jamais l'un sans l'autre.
    private(set) var etat: EtatPresentation

    /// L'INTENTION : la carte que la personne veut voir. `nil` dès le geste de fermeture (la molette dégèle).
    var detail: SourceCarte? { etat.detail }
    /// Ce qui est MONTÉ : reste posé pendant `.fermante`, tombe à l'achèvement.
    var affichee: SourceCarte? { etat.affichee }
    var phase: PhasePresentation { etat.phase }
    var forme: FormePresentation { etat.forme }
    var carteVoulue: Bool { etat.carteVoulue }

    /// De combien la carte est tirée par le geste de retour à la molette (`RetourVertical`), en points du canevas.
    private(set) var tirage: CGFloat = 0
    /// Le plus loin qu'elle aille : un signe, pas un déplacement.
    static let tirageMax: CGFloat = 28

    @ObservationIgnored private let pilote: PiloteCarte
    /// Le morph (phase C). Sans lui (tests de la machine, captures d'écrans qui ne montent pas de carte), la transition
    /// est celle du pilote SwiftUI et c'est SON achèvement qui compte.
    @ObservationIgnored private let morph: PiloteMorph?
    /// Remonte d'UN niveau dans la carte `kind` ; vrai si le geste a été consommé (la carte reste alors ouverte).
    @ObservationIgnored private let retourInterne: @MainActor (WidgetKind) -> Bool
    /// Le cadre de cette source est-il mesuré MAINTENANT ? (Le registre de sources de la phase C ; ici, par défaut,
    /// aucune source n'est mesurée : la carte n'a rien à retrouver.)
    @ObservationIgnored private let sourceMesuree: @MainActor (SourceId) -> Bool
    /// Après ce délai, une animation dont l'achèvement n'est pas venu est tenue pour finie. `nil` : pas de filet (tests).
    @ObservationIgnored private let delaiFilet: Duration?
    @ObservationIgnored private var filet: Task<Void, Never>?

    /// Plus longue que n'importe quel ressort du jeton `.carte` (réponse 0,42 s) : le filet ne double jamais l'achèvement.
    static let delaiFiletParDefaut: Duration = .seconds(2)

    init(reduit: Bool? = nil,
         pilote: PiloteCarte = PiloteMouvement(),
         morph: PiloteMorph? = nil,
         delaiFilet: Duration? = Presentation.delaiFiletParDefaut,
         retourInterne: @escaping @MainActor (WidgetKind) -> Bool = { _ in false },
         sourceMesuree: @escaping @MainActor (SourceId) -> Bool = { _ in false }) {
        self.etat = EtatPresentation(reduit: reduit ?? Mouvement.preference.reduit)
        self.pilote = pilote
        self.morph = morph
        self.delaiFilet = delaiFilet
        self.retourInterne = retourInterne
        self.sourceMesuree = sourceMesuree
    }

    // MARK: Gestes

    /// Ouvrir une carte depuis `source`.
    func ouvrir(_ source: SourceCarte) {
        tirage = 0
        var suivant = etat
        let commande = suivant.ouvrir(source, mesuree: sourceMesuree(source.origine.id))
        appliquer(suivant, commande)
    }

    /// RETOUR : remonte d'un niveau dans la carte, sinon la ferme. Le niveau et la fermeture se jouent dans UNE seule
    /// transaction animée : un seul départ, un seul achèvement.
    @discardableResult
    func retour() -> ResultatRetour {
        guard let ouverte = etat.detail else { return .aucuneCarte }
        // Avant le mouvement du retour : le morph photographie la carte à sa place.
        tirage = 0
        var resultat = ResultatRetour.fermee
        jouer {
            if retourInterne(ouverte.kind) {
                resultat = .niveauRemonte
                return nil
            }
            return fermer(.retour)
        }
        return resultat
    }

    /// FERMETURE DURE, sans étape : la page change juste après.
    func fermetureDure() {
        tirage = 0
        var suivant = etat
        let commande = suivant.fermer(.dure, sourceDisponible: sourceDisponible(etat.affichee))
        appliquer(suivant, commande)
    }

    /// La carte suit le geste de retour : `part` du seuil, signée. Pendant le geste elle colle au doigt ; lâchée (0), elle
    /// revient par un seul ressort. Sous « Réduire les animations » elle ne bouge pas.
    func tirer(_ part: CGFloat) {
        guard etat.phase == .ouverte, !etat.reduit else { tirage = 0; return }
        if part == 0 {
            if tirage != 0 { Mouvement.changer(.petit) { tirage = 0 } }
        } else {
            tirage = part * Self.tirageMax
        }
    }

    /// « Réduire les animations » a changé (la racine le lit dans `\.mouvementReduit`).
    func reduitChange(_ reduit: Bool) {
        var suivant = etat
        let commande = suivant.reduitChange(reduit)
        appliquer(suivant, commande)
    }

    /// L'animation `generation` est finie : `Mouvement.changer(achevement:)`, ou le filet.
    func acheve(_ generation: Int) {
        // Le départ courant est fini : le filet n'a plus rien à rattraper (aucune minuterie ne survit à la transition).
        if generation == etat.generation { filet?.cancel(); filet = nil }
        var suivant = etat
        let commande = suivant.acheve(generation)
        appliquer(suivant, commande)
    }

    /// Aucun filet armé (tests : « rien ne survit à la transition »).
    var filetArme: Bool { filet != nil }

    // MARK: Interne

    private func sourceDisponible(_ source: SourceCarte?) -> Bool {
        source.map { sourceMesuree($0.origine.id) } ?? false
    }

    /// Fermeture : applique l'état et rend le numéro du départ à attendre. Appelée DANS la transaction animée.
    private func fermer(_ mode: ModeFermeture) -> Int? {
        var suivant = etat
        let commande = suivant.fermer(mode, sourceDisponible: sourceDisponible(etat.affichee))
        etat = suivant
        if case let .animer(_, generation) = commande { return generation }
        return nil
    }

    /// Exécute la commande que la machine a rendue. Un événement sans effet (`aucune` et rien de changé) ne touche à rien.
    private func appliquer(_ suivant: EtatPresentation, _ commande: CommandePresentation) {
        switch commande {
        case .aucune:
            // Un changement interne sans rendu (une ouverture mise en attente, l'achèvement d'une ouverture) : pas
            // d'animation, le jeton n'est pas joué.
            if suivant != etat { etat = suivant }
        case .remplacer:
            jouer { etat = suivant; return nil }
        case .animer(_, let generation):
            jouer { etat = suivant; return generation }
        }
    }

    /// Joue `corps` sous le mouvement de la carte. `corps` rend le numéro d'animation à attendre (`nil` : rien à attendre :
    /// un niveau remonté, un contenu remplacé). L'achèvement n'agit que pour CE numéro ; un filet le double.
    private func jouer(_ corps: () -> Int?) {
        let attente = Attente()
        pilote.jouer(achevement: { [weak self, attente] in
            // Avec le morph, c'est LUI qui dit la fin : l'achèvement SwiftUI (qui n'a rien à animer, la carte vivante est
            // masquée sous la couche) viendrait avant, et ouvrirait la carte à mi-course.
            guard let generation = attente.generation, !attente.parMorph else { return }
            self?.acheve(generation)
        }, {
            attente.generation = corps()
        })
        guard let generation = attente.generation else { return }
        if let morph, let source = etat.affichee {
            attente.parMorph = true
            morph.jouer(forme: etat.forme, sens: etat.phase == .fermante ? .fermeture : .ouverture, source: source,
                        achevement: { [weak self] in self?.acheve(generation) })
        }
        armerFilet(generation)
    }

    /// Le numéro que l'achèvement doit retrouver, posé APRÈS le départ (la machine le donne en répondant).
    private final class Attente {
        var generation: Int?
        /// Le morph joue ce départ : l'achèvement du pilote SwiftUI ne compte pas.
        var parMorph = false
    }

    private func armerFilet(_ generation: Int) {
        filet?.cancel()
        guard let delaiFilet else { return }
        filet = Task { [weak self] in
            try? await Task.sleep(for: delaiFilet)
            guard !Task.isCancelled else { return }
            self?.acheve(generation)
        }
    }
}
