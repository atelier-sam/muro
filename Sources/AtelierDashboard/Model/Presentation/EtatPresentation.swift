import Foundation

// La machine à états PURE de la carte plein cadre (chantier « Animations de base », phase B1).
//
// POURQUOI une machine et pas un `Bool` : avant elle, `AppModel.detail` était à la fois l'INTENTION (« la personne veut
// la carte ») et ce qui était MONTÉ (la vue). Une transition ne vit qu'entre les deux : tant que la carte rétrécit vers
// sa tuile, elle doit rester montée alors que la personne l'a déjà refermée (la molette dégèle, Échap n'a plus de carte
// à fermer). Deux valeurs, donc, plus la phase qui dit où on en est :
//
//   detail   = l'INTENTION. `nil` dès le geste de fermeture.
//   affichee = ce qui est MONTÉ. Reste posé pendant `.fermante`, tombe à l'achèvement : démontage à progression 0.
//   phase    = .fermee → .ouvrante → .ouverte → .fermante → .fermee
//   forme    = COMMENT la transition en cours se joue (`FormePresentation`), décidée au DÉPART du geste.
//
// Chaque départ d'animation prend un NUMÉRO (`generation`). L'achèvement d'un ressort arrive après coup : un Échap
// pendant l'ouverture inverse la course, et l'achèvement de l'ouverture (arrivé tard, ou jamais) ne doit ni rouvrir ni
// démonter la carte qui se referme. Seul l'achèvement du numéro COURANT compte.
//
// Aucun SwiftUI ici : `Presentation` (le coordinateur) exécute les `Commande` ; tout le raisonnement se teste sans
// fenêtre. Les cas limites du PLAN y sont : double toucher, Échap pendant l'ouverture, ouverture pendant la
// fermeture, achèvement périmé, remplacement d'une carte par une autre, Réduire basculé en route, source disparue
// (une page du carrousel qui s'en va sous la carte), fermeture dure par-dessus un retour.

enum PhasePresentation: Equatable, Sendable {
    case fermee, ouvrante, ouverte, fermante
}

/// Comment la carte entre ou sort. Décidé au départ du geste, jamais pendant (sauf Réduire, qui l'emporte).
enum FormePresentation: Equatable, Sendable {
    /// Le cadre de la carte relie sa SOURCE au plein cadre (ouverture, et retour vers une source qui existe encore).
    case cadre
    /// Aucun élément d'origine à retrouver : la carte remonte et se fond (AGENTS.md « sans lien → remontée + fade »).
    /// C'est aussi la fermeture DURE, et le retour vers une source qui a disparu.
    case remontee
    /// « Réduire les animations » : fondu seul, aucun déplacement ni échelle.
    case fondu
}

/// Le geste de fermeture : RETOUR d'un niveau arrivé au bout de la carte, ou FERMETURE DURE (la carte s'en va sans
/// étape parce que la page change juste après). AGENTS.md « Retours dans une carte plein écran » : deux fermetures.
enum ModeFermeture: Equatable, Sendable {
    case retour, dure
}

/// Ce que le coordinateur doit faire après un événement.
enum CommandePresentation: Equatable, Sendable {
    /// Rien à jouer (geste ignoré, ou déjà fait).
    case aucune
    /// Animer la progression vers `cible` (1 = pleine page, 0 = la source). `generation` identifie CE départ.
    case animer(cible: Double, generation: Int)
    /// Changer le contenu de la carte déjà ouverte (carte → carte) : la progression ne bouge pas.
    case remplacer
}

struct EtatPresentation: Equatable, Sendable {
    private(set) var phase: PhasePresentation = .fermee
    /// L'intention : la carte que la personne veut voir. `nil` dès qu'elle a demandé la fermeture.
    private(set) var detail: SourceCarte?
    /// La carte montée. Reste posée jusqu'à l'achèvement de la fermeture.
    private(set) var affichee: SourceCarte?
    /// Numéro du dernier départ d'animation.
    private(set) var generation = 0
    /// Comment la transition courante se joue.
    private(set) var forme: FormePresentation = .cadre
    /// « Réduire les animations » en vigueur.
    private(set) var reduit: Bool

    /// Une ouverture demandée pendant que la carte se REFERME sur une AUTRE source : elle joue dès la fermeture finie
    /// (la jouer aussitôt ferait sauter le cadre entre deux sources à mi-course).
    private(set) var enAttente: Demande?

    struct Demande: Equatable, Sendable {
        var source: SourceCarte
        /// Le cadre de la source était mesuré quand la personne a touché.
        var mesuree: Bool
    }

    init(reduit: Bool = false) { self.reduit = reduit }

    /// La valeur vers laquelle la progression va : 1 tant que la personne veut la carte, 0 sinon.
    var cible: Double { detail == nil ? 0 : 1 }

    /// Une carte est voulue (le mur gèle sa molette et ses minuteries) : l'INTENTION, pas le montage.
    var carteVoulue: Bool { detail != nil }

    /// Deux sources sont-elles le même endroit ? L'identité compte, pas le point touché (deux touchers du même
    /// bouton ne tombent jamais au même pixel).
    private static func memeSource(_ a: SourceCarte?, _ b: SourceCarte) -> Bool {
        guard let a else { return false }
        return a.kind == b.kind && a.origine.id == b.origine.id
    }

    // MARK: Événements

    /// Ouvrir une carte. `mesuree` : le cadre de sa source est connu (sinon la carte n'a rien à quoi se relier).
    mutating func ouvrir(_ source: SourceCarte, mesuree: Bool = true) -> CommandePresentation {
        switch phase {
        case .fermee:
            return demarrerOuverture(source, mesuree: mesuree)

        case .ouvrante:
            // Double toucher, ou autre tuile touchée pendant la croissance : ignoré. La carte ne change pas de source en
            // route ; une seconde plus tard le geste est permis.
            return .aucune

        case .ouverte:
            if Self.memeSource(detail, source) { return .aucune }
            // Une carte du panneau de droite : elle part de SA place et glisse à gauche, comme une ouverture.
            if source.origine.id.estDuPanneau { return demarrerOuverture(source, mesuree: mesuree) }
            // Carte → carte (un raccourci de la carte « … » mène à « Tout relancer ») : le contenu change, le cadre reste.
            detail = source
            affichee = source
            return .remplacer

        case .fermante:
            if Self.memeSource(affichee, source) {
                // Rouvrir la carte qui se referme : on repart de la progression COURANTE, sans saut (SwiftUI
                // retarget le ressort) ; le départ précédent devient périmé.
                enAttente = nil
                return demarrerOuverture(source, mesuree: mesuree)
            }
            enAttente = Demande(source: source, mesuree: mesuree)
            return .aucune
        }
    }

    /// Fermer. `sourceDisponible` : le cadre de la source existe ENCORE à cet instant (la page qui la porte peut être
    /// partie sous la carte : un rangement du mur retire la page 2). Lu au DÉPART de la fermeture, pas à l'ouverture.
    mutating func fermer(_ mode: ModeFermeture, sourceDisponible: Bool) -> CommandePresentation {
        switch phase {
        case .fermee:
            return .aucune

        case .fermante:
            // Échap tenu, ou fermeture dure qui suit un retour : une seule fermeture, mais plus aucune ouverture
            // en attente (la personne a refermé). Une fermeture DURE par-dessus un retour qui file vers sa source
            // change la forme : la page glisse déjà, la source s'en va avec elle.
            enAttente = nil
            if mode == .dure, forme == .cadre { forme = .remontee }
            return .aucune

        case .ouvrante, .ouverte:
            // Échap PENDANT l'ouverture : la course s'inverse là où elle en est.
            detail = nil
            enAttente = nil
            forme = Self.formeDeFermeture(mode, sourceDisponible: sourceDisponible, reduit: reduit)
            phase = .fermante
            generation += 1
            return .animer(cible: 0, generation: generation)
        }
    }

    /// L'animation `generation` est finie (achèvement du ressort, ou filet de sécurité). Périmée → ignorée.
    mutating func acheve(_ generation: Int) -> CommandePresentation {
        guard generation == self.generation else { return .aucune }
        switch phase {
        case .ouvrante:
            phase = .ouverte
            return .aucune
        case .fermante:
            // Démontage à progression 0 : plus rien de monté. Une ouverture en attente part tout de suite.
            phase = .fermee
            affichee = nil
            if let suivante = enAttente {
                enAttente = nil
                return demarrerOuverture(suivante.source, mesuree: suivante.mesuree)
            }
            return .aucune
        case .fermee, .ouverte:
            return .aucune
        }
    }

    /// « Réduire les animations » a changé. Pendant une transition, passer à Réduire la TERMINE en fondu court (le
    /// ressort en route serait un mouvement de plus) : nouveau départ, même cible, ancien achèvement périmé. Revenir
    /// au mouvement normal ne change que les gestes suivants (la transition en route finit son fondu).
    mutating func reduitChange(_ nouveau: Bool) -> CommandePresentation {
        guard nouveau != reduit else { return .aucune }
        reduit = nouveau
        guard nouveau else { return .aucune }
        switch phase {
        case .ouvrante, .fermante:
            forme = .fondu
            generation += 1
            return .animer(cible: cible, generation: generation)
        case .ouverte, .fermee:
            return .aucune
        }
    }

    // MARK: Interne

    private mutating func demarrerOuverture(_ source: SourceCarte, mesuree: Bool) -> CommandePresentation {
        detail = source
        affichee = source
        forme = reduit ? .fondu : (mesuree ? .cadre : .remontee)
        phase = .ouvrante
        generation += 1
        return .animer(cible: 1, generation: generation)
    }

    /// Réduire l'emporte ; la fermeture dure est une remontée ; le retour rejoint sa source si elle existe encore.
    static func formeDeFermeture(_ mode: ModeFermeture, sourceDisponible: Bool, reduit: Bool) -> FormePresentation {
        if reduit { return .fondu }
        switch mode {
        case .dure: return .remontee
        case .retour: return sourceDisponible ? .cadre : .remontee
        }
    }
}
