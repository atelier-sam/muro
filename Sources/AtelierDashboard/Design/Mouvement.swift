import SwiftUI
import AppKit
import Observation

// Le MOUVEMENT de l'app : jetons nommés, « Réduire les animations », portes animées, journal pour les tests.
//
// POURQUOI ce module (chantier « Animations de base », 09/11 : « il ne peut pas y avoir d'affichage de page
// sans animation ») : avant lui, chaque vue posait SON ressort (la même constante recopiée dans sept fichiers, huit
// durées `easeInOut` différentes, 45 `withAnimation`, 45 `.animation(`), rien n'obligeait un affichage neuf à animer,
// et « Réduire les animations » n'était lu qu'à UN endroit (le halo). Ici tout passe par des noms (`Jeton`) : une
// valeur change à un seul endroit, une garde lexicale (`GardeMouvementTests`) refuse tout littéral hors de ce fichier,
// et le réglage système est respecté PARTOUT, sans que chaque vue y pense.
//
// DEUX règles d'animation (PLAN v2, revue d'ingénierie du 16/11) :
//   1. un GESTE (ouvrir/fermer une carte, changer de mode, un retour, un niveau) passe par `Mouvement.changer(jeton)`,
//      qui note le jeton dans `Mouvement.journal` (un test peut dire « cette porte a joué le jeton attendu ») ;
//   2. un affichage piloté par les DONNÉES (bandeau, état plein, lecture → chiffres…) pose
//      `.animationMouvement(jeton, value: <valeur dérivée>)` AU-DESSUS du `if` qui le monte. Jamais dans un `didSet`
//      (la notification d'Observation part avant), jamais autour d'un `refresh` (il animerait tout ce qu'il touche).
//   Un changement volontairement SEC se dit `Mouvement.sec(raison:)` : explicite, daté dans le journal.
//
// « RÉDUIRE LES ANIMATIONS » (macOS > Accessibilité > Affichage) : `PreferenceMouvement` lit
// `NSWorkspace.accessibilityDisplayShouldReduceMotion`, écoute son changement, et la valeur entre dans l'arbre par
// la clé d'environnement `\.mouvementReduit` (posée aux racines par `.mouvementSysteme()`). Chaque jeton a sa forme
// RÉDUITE (un fondu de 0,15 s) ; les apparitions deviennent un fondu sans déplacement ni échelle ; les boucles
// (rotation, halo, onde, fond), les glissements entre groupes et les effets de symbole s'arrêtent.
// Pourquoi pas `\.accessibilityReduceMotion` seul : il ne se lit que dans une vue, on ne peut pas l'injecter (un Mac de
// dev en Réduire ferait flotter les bancs de captures) et il n'atteint ni les gestes d'un coordinateur ni les
// moniteurs NSEvent. Pourquoi pas une lecture statique de NSWorkspace à chaque appel : non observable (la vue ne se
// redessine pas quand le réglage change) et non injectable non plus.

public enum Mouvement {

    // MARK: Jetons

    /// Une courbe d'animation décrite par ses nombres, pour la construire ET la tester (une `Animation` SwiftUI ne
    /// se décompose pas).
    enum Forme: Equatable, Sendable {
        /// Ressort : `response` en secondes, amortissement 0…1.
        case ressort(reponse: Double, amortissement: Double)
        /// Courbe `easeInOut` : fondus, barres, chiffres.
        case entreSortie(duree: Double)
        /// Courbe `easeOut` : ce qui part vite et s'éteint (inertie d'un geste).
        case sortie(duree: Double)

        var animation: Animation {
            let normale: Animation = switch self {
            case let .ressort(reponse, amortissement): .spring(response: reponse, dampingFraction: amortissement)
            case let .entreSortie(duree): .easeInOut(duration: duree)
            case let .sortie(duree): .easeOut(duration: duree)
            }
            let ralenti = Mouvement.ralentiDeBanc
            return ralenti == 1 ? normale : normale.speed(1 / ralenti)
        }

        /// La durée perçue : la `response` d'un ressort, la durée d'une courbe.
        var duree: Double {
            switch self {
            case let .ressort(reponse, _): reponse
            case let .entreSortie(duree), let .sortie(duree): duree
            }
        }
    }

    /// Les mouvements de l'app, un nom par INTENTION (pas par valeur : deux intentions peuvent un jour diverger).
    public enum Jeton: String, CaseIterable, Sendable {
        /// Ressort 0,42 / 0,82 : ouvrir, fermer, naviguer dans une carte plein cadre (niveaux, pages, filtres, toasts
        /// de carte). Ouverture et fermeture (même la DURE) partagent le MÊME ressort : AGENTS.md exige une seule spring.
        case carte
        /// Ressort 0,5 / 0,9 : le glissement d'une page du carrousel à l'autre.
        case page
        /// Ressort 0,3 / 0,85 : un détail qui se déplie, un onglet, un toast, une sélection.
        case petit
        /// Fondu 0,2 s : une phrase d'erreur, un bouton ✕, le pied de recherche, le survol.
        case fonduCourt
        /// Fondu 0,45 s : un texte qui change, une pochette, une barre qui se remplit, un chiffre qui défile.
        case fondu
        /// Fondu 0,7 s : la bascule clair ↔ sombre.
        case theme
        /// Fondu 1,6 s : le fond d'Ambient d'une pochette à l'autre (lent exprès : un fond ne se remarque pas).
        case fond
        /// Ressort 0,55 / 0,9 : la ligne de paroles active.
        case paroles
        /// Ressort du briefing (`BriefingPlan.ressort`) : une ligne qui monte, la salutation qui glisse à sa place.
        case briefing
        /// Sortie 0,35 s : l'inertie d'un glissé dans une liste (`DragScroll`).
        case defilement
        /// Ressort 0,25 / 0,86 (V1.7) : le ressort INTERACTIF d'un réglage au doigt (lampe, thermostat, volet) : plus
        /// vif que `petit` parce qu'il suit un doigt qui vient de se lever, juste assez amorti pour ne pas rebondir
        /// une valeur que la personne a choisie. Le remplissage qui SUIT le doigt n'anime rien : seul le relâchement
        /// passe par ce jeton.
        case reglage
        /// Sortie 0,45 s (V1.7) : la progression 0 → 1 de la secousse d'un échec (la lampe qui ne répond pas). Ce n'est
        /// pas un déplacement qu'on anime mais le TEMPS d'un effet géométrique (`SecousseEffet`) : six points,
        /// amortie, UNE fois. Sous « Réduire » la secousse n'est pas jouée : la phrase dit l'échec.
        case secousse
        /// Fondu 1,2 s (tâche #73) : le décor de la musique qui s'ASSOUPIT à la pause (fond décoloré, pochette en retrait,
        /// onde couchée). Lent exprès : une pause n'est pas une alerte.
        case assoupir
        /// Ressort 0,55 / 0,62 (tâche #73) : l'ÉVEIL à la reprise, la pochette qui revient à sa taille avec un léger rebond
        /// (la maquette : `cubic-bezier(.34, 1.56, .64, 1)` sur 0,9 s), l'onde qui se relève.
        case eveil
        /// Sortie 0,9 s (tâche #73) : l'anneau de la couleur de la pochette qui part du bouton de lecture, UNE fois.
        case anneau
        /// Fondu 1,1 s (tâche #73) : la lumière qui balaie l'onde de gauche à droite (apparition, changement de morceau).
        case balayage
        /// Fondu 0,9 s (tâche #73) : l'onde du Dashboard qui entre (fondu, montée) ou sort (descente sous le bord).
        case decor
        /// Ressort 0,5 / 1, sans rebond : un grand chiffre qui roule d'une ligne (`ChiffresRuban`). Un rebond montrerait un
        /// morceau du chiffre suivant.
        case chiffre
        /// Ressort 0,34 / 1 : les chiffres de l'ouverture, qui comptent depuis zéro (jusqu'à dix lignes d'un trait).
        case compteur
        /// Ressort 0,6 / 1, sans rebond : l'heure qui va du réveil à sa place sur le mur, position et taille ensemble.
        case voyage

        /// La forme normale du jeton.
        var forme: Forme {
            switch self {
            case .carte: .ressort(reponse: 0.42, amortissement: 0.82)
            case .page: .ressort(reponse: 0.5, amortissement: 0.9)
            case .petit: .ressort(reponse: 0.3, amortissement: 0.85)
            case .fonduCourt: .entreSortie(duree: 0.2)
            case .fondu: .entreSortie(duree: 0.45)
            case .theme: .entreSortie(duree: 0.7)
            case .fond: .entreSortie(duree: 1.6)
            case .paroles: .ressort(reponse: 0.55, amortissement: 0.9)
            case .briefing: .ressort(reponse: BriefingPlan.ressort, amortissement: 0.85)
            case .defilement: .sortie(duree: 0.35)
            case .reglage: .ressort(reponse: 0.25, amortissement: 0.86)
            case .secousse: .sortie(duree: 0.45)
            case .assoupir: .entreSortie(duree: 1.2)
            case .eveil: .ressort(reponse: 0.55, amortissement: 0.62)
            case .anneau: .sortie(duree: 0.9)
            case .balayage: .entreSortie(duree: 1.1)
            case .decor: .entreSortie(duree: 0.9)
            case .chiffre: .ressort(reponse: 0.5, amortissement: 1)
            case .compteur: .ressort(reponse: 0.34, amortissement: 1)
            case .voyage: .ressort(reponse: 0.6, amortissement: 1)
            }
        }

        /// La forme sous « Réduire les animations » : un fondu court pour TOUS les jetons (aucun ressort ne rebondit,
        /// aucune durée longue ne s'étire). Le déplacement et l'échelle, eux, sont retirés par les apparitions.
        var formeReduite: Forme { .entreSortie(duree: Mouvement.dureeReduite) }

        func forme(reduit: Bool) -> Forme { reduit ? formeReduite : forme }
        func animation(reduit: Bool) -> Animation { forme(reduit: reduit).animation }

        /// La durée perçue de la forme normale. `package` : valeur par défaut de `chiffreAnime`, qu'un module appelle.
        public var duree: Double { forme.duree }
    }

    /// Durée du fondu de remplacement sous « Réduire les animations ».
    static let dureeReduite: Double = 0.15

    /// Le facteur de RALENTI d'un banc de captures (1 = vitesse réelle, toujours dans l'app). POURQUOI : une photo de
    /// l'Ambient entier par `cacheDisplay` coûte 300 à 900 ms (le rendu repasse par le processeur, flous compris) ; un
    /// ressort de 0,55 s n'y laissait qu'une ou deux images, le film ne disait rien du mouvement. Toutes les animations de
    /// l'app sortant de `Forme.animation` (la garde lexicale l'impose), les ralentir ICI ralentit tout d'un coup, sans
    /// déformer la courbe (`speed` étire le temps, pas la forme) ; le banc divise ensuite ses instants par ce facteur.
    /// Ce qui ne passe pas par un jeton n'est pas ralenti (boucles Core Animation du halo, horloges murales) : le banc
    /// ralentit lui-même la position de lecture. Écrit par un banc seulement, sur le fil principal, avant de rendre.
    nonisolated(unsafe) static var ralentiDeBanc: Double = 1

    // MARK: Préférence

    /// La préférence en vigueur pour les gestes et les animations posées hors d'une vue. Le réglage du système par
    /// défaut ; un test la remplace par une préférence fixe (`PreferenceMouvement(reduit:)`) et la remet.
    @MainActor static var preference: PreferenceMouvement = .systeme

    /// L'animation d'un jeton, sous la préférence en vigueur.
    @MainActor static func animation(_ jeton: Jeton) -> Animation { jeton.animation(reduit: preference.reduit) }

    /// Une courbe de durée CHOISIE (le défilement d'un chiffre, dont la durée est mesurée par le banc de fuite de
    /// glyphes), remplacée par le fondu court sous « Réduire ». Hors jeton : un seul appelant (`chiffreAnime`).
    static func courbe(duree: Double, reduit: Bool) -> Animation {
        Forme.entreSortie(duree: reduit ? dureeReduite : duree).animation
    }

    /// Une animation Core Animation d'un état à l'autre (le halo respirant : le serveur de rendu l'interpole, l'app ne
    /// redessine rien). La construction vit ici parce que la garde refuse `CABasicAnimation(` et `repeatCount` ailleurs.
    /// Les appelants ne la posent jamais sous « Réduire ».
    public static func animationCA(chemin: String, de depart: Double, vers arrivee: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: chemin)
        animation.fromValue = depart
        animation.toValue = arrivee
        return animation
    }

    /// Le va-et-vient infini de ces animations, sur `demiPeriode` dans un sens puis dans l'autre (la respiration du halo :
    /// un cycle complet = deux demi-périodes). Même courbe douce aux deux bouts.
    static func boucleCA(_ animations: [CABasicAnimation], demiPeriode: CFTimeInterval) -> CAAnimationGroup {
        let groupe = CAAnimationGroup()
        groupe.animations = animations
        groupe.duration = demiPeriode
        groupe.autoreverses = true
        groupe.repeatCount = .infinity
        groupe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Survit au passage hors écran et au retour de l'app : sans quoi l'animation finie est retirée.
        groupe.isRemovedOnCompletion = false
        return groupe
    }

    /// Le même va-et-vient, DÉPHASÉ : la boucle démarre `avance` secondes dans son cycle (les blobs du halo musical ne
    /// respirent pas ensemble). L'avance est ramenée dans un cycle complet (deux demi-périodes).
    static func boucleCA(_ animations: [CABasicAnimation], demiPeriode: CFTimeInterval,
                         avance: CFTimeInterval) -> CAAnimationGroup {
        let groupe = boucleCA(animations, demiPeriode: demiPeriode)
        let cycle = demiPeriode * 2
        groupe.timeOffset = (avance.truncatingRemainder(dividingBy: cycle) + cycle).truncatingRemainder(dividingBy: cycle)
        return groupe
    }

    /// Un défilement LINÉAIRE sans fin de `de` à `vers` en `duree`, qui recommence aussitôt (l'onde du Dashboard : une
    /// bande périodique décalée d'exactement une période, le raccord ne se voit pas). Le serveur de rendu le joue seul.
    static func defilementCA(chemin: String, de depart: Double, vers arrivee: Double,
                             duree: CFTimeInterval) -> CABasicAnimation {
        let animation = animationCA(chemin: chemin, de: depart, vers: arrivee)
        animation.duration = duree
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Change la VITESSE des animations d'une couche (le défilement de l'onde, qui coule plus vite quand la musique
    /// s'emporte) SANS saut de phase. Le temps local d'une couche vaut (t − beginTime) × speed + timeOffset : changer
    /// `speed` seul recalculerait tout le temps écoulé à la nouvelle vitesse et le motif sauterait. On recale donc
    /// `timeOffset` sur le temps local de l'instant et `beginTime` sur l'instant : la phase continue d'où elle était.
    /// Jamais un retrait-repose de l'animation (qui repartirait de son début).
    static func changerVitesseCA(_ couche: CALayer, vitesse: Float) {
        let maintenant = CACurrentMediaTime()
        let local = couche.convertTime(maintenant, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        couche.timeOffset = local
        couche.beginTime = maintenant
        couche.speed = vitesse
        CATransaction.commit()
    }

    /// Remet le temps d'une couche à l'identité (vitesse 1, aucun décalage) : avant de reposer ses boucles.
    static func remettreTempsCA(_ couche: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        couche.speed = 1
        couche.timeOffset = 0
        couche.beginTime = 0
        CATransaction.commit()
    }

    /// Une RÉACTION du décor à la musique (l'ampleur suit les basses) : les valeurs posées dans `corps` glissent vers
    /// leur cible en `duree`, interpolées par le serveur de rendu. Sert aux couches Core Animation autonomes (pas celles
    /// qui portent une NSView, dont les actions implicites sont coupées par AppKit).
    static func reagirCA(duree: CFTimeInterval, _ corps: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(duree)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        corps()
        CATransaction.commit()
    }

    /// La forme d'un jeton jouée par Core Animation : le serveur de rendu l'interpole, l'app ne redessine rien (le
    /// temps écoulé qui roule, la ligne de paroles qui glisse : `UI/ChiffresCA.swift`, `UI/ParolesCA.swift`). MÊME
    /// courbe que la forme SwiftUI du jeton : un ressort devient un `CASpringAnimation` de même raideur et même
    /// amortissement (`.spring(response:dampingFraction:)` de SwiftUI a pour raideur (2π / réponse)² et pour
    /// amortissement 2 · ζ · √raideur, à masse 1), une courbe `easeInOut` ou `easeOut` sa fonction de minutage.
    ///
    /// Le MODÈLE de la couche reçoit déjà la valeur d'arrivée (l'appelant la pose avant) : l'animation n'est qu'un
    /// chemin de `de` à `vers`, retirée à sa fin (`isRemovedOnCompletion`). Jamais appelée sous « Réduire » : les
    /// appelants gardent alors la forme SwiftUI, qui se fond sans déplacement ni échelle.
    static func jouerCA(_ jeton: Jeton, chemin: String, de depart: Double, vers arrivee: Double) -> CABasicAnimation {
        switch jeton.forme {
        case let .ressort(reponse, amortissement):
            let ressort = CASpringAnimation(keyPath: chemin)
            let raideur = pow(2 * Double.pi / reponse, 2)
            ressort.mass = 1
            ressort.stiffness = raideur
            ressort.damping = 2 * amortissement * raideur.squareRoot()
            ressort.initialVelocity = 0
            ressort.fromValue = depart
            ressort.toValue = arrivee
            ressort.duration = ressort.settlingDuration
            return ressort
        case let .entreSortie(duree):
            return courbeCA(chemin: chemin, de: depart, vers: arrivee, duree: duree, minutage: .easeInEaseOut)
        case let .sortie(duree):
            return courbeCA(chemin: chemin, de: depart, vers: arrivee, duree: duree, minutage: .easeOut)
        }
    }

    /// Un CHANGEMENT D'ÉTAT d'un décor Core Animation (tâche #73 : l'onde et le halo qui s'assoupissent, se relèvent) :
    /// les valeurs posées dans `corps` sur des couches AUTONOMES glissent vers leur cible à la durée et la courbe du jeton
    /// (un ressort devient sa réponse en `easeOut` : une transaction implicite ne sait pas rebondir). Sous « Réduire » :
    /// posées d'un coup (`reduit`). `fin` est rappelé quand la transaction est jouée (tout de suite sous « Réduire »).
    static func transitionCA(_ jeton: Jeton, reduit: Bool, _ corps: () -> Void, fin: (@MainActor () -> Void)? = nil) {
        CATransaction.begin()
        if reduit {
            CATransaction.setDisableActions(true)
        } else {
            let (duree, minutage): (CFTimeInterval, CAMediaTimingFunctionName) = switch jeton.forme {
            case let .ressort(reponse, _): (reponse * ralentiDeBanc, .easeOut)
            case let .entreSortie(d): (d * ralentiDeBanc, .easeInEaseOut)
            case let .sortie(d): (d * ralentiDeBanc, .easeOut)
            }
            CATransaction.setAnimationDuration(duree)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: minutage))
        }
        if let fin { CATransaction.setCompletionBlock { MainActor.assumeIsolated { fin() } } }
        corps()
        CATransaction.commit()
    }

    /// La durée (s) d'une `transitionCA` de ce jeton.
    static func dureeTransitionCA(_ jeton: Jeton) -> CFTimeInterval { jeton.forme.duree * ralentiDeBanc }

    private static func courbeCA(chemin: String, de depart: Double, vers arrivee: Double, duree: CFTimeInterval,
                                 minutage: CAMediaTimingFunctionName) -> CABasicAnimation {
        let animation = animationCA(chemin: chemin, de: depart, vers: arrivee)
        animation.duration = duree
        animation.timingFunction = CAMediaTimingFunction(name: minutage)
        return animation
    }

    /// La durée pendant laquelle les animations d'un jeton jouées par `jouerCA` tiennent encore le rendu : la durée d'une
    /// courbe, le temps de stabilisation d'un ressort. Sert à retirer ce qui sort (un chiffre remplacé, une ligne qui
    /// quitte la fenêtre) quand son mouvement est fini.
    static func dureeCA(_ jeton: Jeton) -> CFTimeInterval {
        jouerCA(jeton, chemin: "opacity", de: 0, vers: 1).duration
    }

    // MARK: Journal

    /// Ce qu'un geste a joué : un jeton, ou un changement sec voulu avec sa raison.
    enum Entree: Equatable, Sendable {
        case jeton(Jeton)
        case sec(raison: String)
        /// Une surface pilotée par les données a joué la porte de son entrée du registre (`SurfacesAnimees`).
        case porte(SurfaceId, Jeton)
    }

    /// Les derniers gestes passés par `changer` / `sec`, du plus ancien au plus récent. Sert aux tests (« ouvrir cette
    /// carte par sa porte joue le jeton attendu »), borné pour ne jamais grossir dans l'app qui tourne des semaines.
    @MainActor private(set) static var journal: [Entree] = []
    static let plafondJournal = 256

    @MainActor static func viderJournal() { journal.removeAll() }

    /// La porte d'une surface du registre vient de jouer (`View.porte`). Notée APRÈS le changement de valeur : l'animation
    /// est déjà posée sur la transaction quand la ligne arrive.
    @MainActor static func notePorte(_ surface: SurfaceId, _ jeton: Jeton) { noter(.porte(surface, jeton)) }

    /// Un changement SEC posé par une vue (`View.secQuand`) : noté comme `sec(raison:)`.
    @MainActor static func noteSec(_ raison: String) { noter(.sec(raison: raison)) }

    @MainActor private static func noter(_ entree: Entree) {
        journal.append(entree)
        if journal.count > plafondJournal { journal.removeFirst(journal.count - plafondJournal) }
    }

    // MARK: Portes animées

    /// Un GESTE animé : `withAnimation` avec le jeton, noté dans le journal. Le délai (la montée étagée du briefing)
    /// se garde sous « Réduire » : un étagement n'est pas un mouvement.
    @MainActor @discardableResult
    public static func changer<R>(_ jeton: Jeton, delai: Double = 0, _ corps: () throws -> R) rethrows -> R {
        noter(.jeton(jeton))
        var animation = jeton.animation(reduit: preference.reduit)
        if delai > 0 { animation = animation.delay(delai * ralentiDeBanc) }
        return try withAnimation(animation, corps)
    }

    /// Un GESTE animé dont on attend la FIN : `achevement` est rappelé quand l'animation est logiquement achevée (le
    /// ressort a posé sa valeur ; pas quand il a fini de trembler). C'est ce qui démonte une carte à progression 0
    /// (`Presentation`) : démonter au toucher de fermeture couperait l'animation de sortie. L'achèvement peut ne
    /// jamais venir (rien n'a changé, ou un autre geste a repris la valeur) : l'appelant garde un filet.
    @MainActor
    static func changer(_ jeton: Jeton, achevement: @escaping @MainActor () -> Void, _ corps: () -> Void) {
        noter(.jeton(jeton))
        withAnimation(jeton.animation(reduit: preference.reduit), completionCriteria: .logicallyComplete, corps) {
            MainActor.assumeIsolated { achevement() }
        }
    }

    /// Un changement SEC voulu (aucune animation, même celles que des modificateurs poseraient plus bas). La raison
    /// est obligatoire : un sec silencieux est exactement ce que le chantier chasse.
    @MainActor @discardableResult
    static func sec<R>(raison: String, _ corps: () throws -> R) rethrows -> R {
        noter(.sec(raison: raison))
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        return try withTransaction(transaction, corps)
    }

    // MARK: Apparitions

    /// Comment une vue apparaît et disparaît (une `.transition` ne joue que dans une transaction animée : la porte
    /// ou le `.animationMouvement` qui l'enveloppe reste obligatoire). Sous « Réduire » : toujours un fondu.
    public enum Apparition: Equatable, Sendable {
        /// Fondu seul.
        case fondu
        /// Remontée + fondu : « sans élément d'origine » (AGENTS.md). `decalage` en points, vers le bas à l'entrée.
        case remontee(_ decalage: Double = Mouvement.decalageRemontee)
        /// Échelle + fondu depuis un point d'ancrage (la coche qui se pose).
        case echelle(_ depart: Double, ancre: UnitPoint = .center)
        /// Aucun effet de SwiftUI : une autre couche joue l'apparition (la carte plein cadre, dont le morph est une
        /// couche Core Animation, `MorphInstantane`). Sans elle, le fondu par défaut de SwiftUI s'ajouterait au morph.
        case aucune
        /// Le RELAIS d'un contenu qui en remplace un autre à la même place (le titre d'un nouveau morceau, ses paroles) :
        /// l'ancien s'efface sur la première moitié, le nouveau paraît sur la seconde, jamais deux textes lisibles l'un sur
        /// l'autre (24/11 : « ça saute »). Le partant ne compte plus dans la mise en page (`SansEmprise`) : ce qui
        /// l'entoure glisse aussitôt vers la place du nouveau, au lieu d'attendre la fin du fondu puis de sauter. À poser
        /// sous un conteneur aligné en haut à gauche (le partant y reste à sa place), avec `.id(contenu)`.
        case relais
        /// S'ouvre en LARGEUR, sans fondu ni échelle : la colonne de plus d'un nombre qui grandit (9:59 → 10:00). Ses voisines
        /// glissent d'autant.
        case largeur
    }

    /// Le décalage vertical (points) d'une remontée : la même valeur pour la remontée de SwiftUI et celle du morph.
    public static let decalageRemontee: Double = 12
}

// MARK: - Préférence « Réduire les animations »

/// « Réduire les animations » du système, observable et INJECTABLE. Le mur la lit pour ses gestes et la pose dans
/// l'environnement (`\.mouvementReduit`) ; les bancs en fabriquent une fixe, pour qu'un Mac de dev en Réduire ne
/// fasse pas flotter les captures.
@MainActor @Observable
final class PreferenceMouvement {
    /// Faut-il réduire le mouvement ? (Observé : la vue qui le lit se redessine quand le réglage change.)
    private(set) var reduit: Bool

    @ObservationIgnored private let lecture: (@MainActor () -> Bool)?
    /// Posé à l'init, retiré à la destruction : `deinit` n'est pas isolé, d'où `nonisolated(unsafe)`.
    @ObservationIgnored nonisolated(unsafe) private var observateur: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var centre: NotificationCenter?

    /// Une préférence FIXE (les tests, les captures) : n'écoute rien, ne change que par `forcer`.
    init(reduit: Bool) {
        self.reduit = reduit
        self.lecture = nil
    }

    /// Une préférence qui LIT une source (`lecture`) et la relit quand `centre` annonce un changement des options
    /// d'affichage d'accessibilité. Le réglage système : `PreferenceMouvement.systeme`.
    init(lecture: @escaping @MainActor () -> Bool, centre: NotificationCenter) {
        self.reduit = lecture()
        self.lecture = lecture
        self.centre = centre
        self.observateur = centre.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            // La notification part du fil principal ; hors de lui (un test), on y revient.
            if Thread.isMainThread { MainActor.assumeIsolated { self?.relire() } }
            else { Task { @MainActor in self?.relire() } }
        }
    }

    deinit {
        if let observateur, let centre { centre.removeObserver(observateur) }
    }

    /// Le réglage du système, écouté sur le centre de notifications de l'espace de travail.
    static let systeme = PreferenceMouvement(
        lecture: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        centre: NSWorkspace.shared.notificationCenter)

    /// Relit la source (sans effet pour une préférence fixe).
    func relire() {
        guard let lecture else { return }
        let valeur = lecture()
        if valeur != reduit { reduit = valeur }
    }

    /// Impose une valeur : les tests (« Réduire basculé en cours de route »).
    func forcer(_ valeur: Bool) { if valeur != reduit { reduit = valeur } }
}

// MARK: - Environnement

private struct MouvementReduitKey: EnvironmentKey {
    /// Faux par défaut : une carte, une capture, un test ne dépendent pas du Mac qui les joue. Les racines de l'app
    /// la posent d'après le réglage système (`.mouvementSysteme()`).
    static let defaultValue = false
}

private struct VueEnPartanceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// « Réduire les animations » est-il actif pour cette branche de la vue ?
    var mouvementReduit: Bool {
        get { self[MouvementReduitKey.self] }
        set { self[MouvementReduitKey.self] = newValue }
    }

    /// La vue est en train de PARTIR (relais d'`apparition(.relais)`) : ce qu'elle montre doit se figer. Les paroles d'un
    /// morceau qui s'en va suivaient la position du NOUVEAU et défilaient en s'effaçant.
    var vueEnPartance: Bool {
        get { self[VueEnPartanceKey.self] }
        set { self[VueEnPartanceKey.self] = newValue }
    }
}

/// Pose `\.mouvementReduit` d'après `Mouvement.preference`. Lire la préférence DANS le corps abonne la racine à son
/// changement : basculer le réglage système redessine l'arbre.
private struct MouvementSysteme: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.mouvementReduit, Mouvement.preference.reduit)
    }
}

// MARK: - Modificateurs

extension View {

    /// À poser sur CHAQUE racine d'une scène (fenêtre du mur, popover, fenêtre de Réglages) : sans elle, les
    /// modificateurs de ce fichier ne voient jamais « Réduire les animations ».
    func mouvementSysteme() -> some View { modifier(MouvementSysteme()) }

    /// L'animation d'un jeton quand `value` change : la porte des affichages pilotés par les DONNÉES. À poser AU-DESSUS
    /// du `if`/`switch` qui monte la vue (cf motif de `TousProjetsCarte`).
    /// `package` depuis P2d (les cartes des sessions, module privé des sessions).
    public func animationMouvement<V: Equatable>(_ jeton: Mouvement.Jeton, value: V, delai: Double = 0) -> some View {
        modifier(AnimationMouvement(jeton: jeton, valeur: value, delai: delai))
    }

    /// Une vue dont la place est DÉJÀ interpolée par une vue `Animatable` au-dessus d'elle (le chiffre d'un ruban) : elle ne
    /// l'anime pas une seconde fois. Sinon un chiffre plus étroit que le précédent glissait de côté pour se recentrer.
    func sansAnimationPropre() -> some View { transaction { $0.animation = nil } }

    /// Comme `animationMouvement`, mais un jeton nil pose le changement d'un coup (tâche #73 : l'effet « aucun » d'une
    /// chorégraphie de la musique, choisi par un thème, un gabarit ou un plugin).
    public func animationMouvement<V: Equatable>(siJeton jeton: Mouvement.Jeton?, value: V) -> some View {
        modifier(AnimationMouvementFacultative(jeton: jeton, valeur: value))
    }

    /// Les changements de `valeur` ne s'animent PAS : la transaction qui les porte est coupée, même quand un geste animé de
    /// plus haut la couvrait. Noté `sec` dans le journal. Pour un changement de STRUCTURE qui ne doit pas entraîner ce qui
    /// l'entoure (une page arrive dans le carrousel : la page regardée ne bouge pas d'un pixel).
    func secQuand<V: Equatable>(_ valeur: V, raison: String) -> some View {
        transaction(value: valeur) { $0.disablesAnimations = true }
            .onChange(of: valeur) { Mouvement.noteSec(raison) }
    }

    /// La transition d'entrée/sortie d'une vue, avec la forme réduite sous « Réduire les animations ».
    public func apparition(_ style: Mouvement.Apparition = .fondu) -> some View {
        transition(TransitionApparition(style: style))
    }

    /// Une apparition dont l'entrée et la sortie diffèrent (tâche #73 : l'onde de la musique entre en montant ou en fondu,
    /// et sort en descendant sous le bord). Même forme réduite sous « Réduire les animations ».
    public func apparition(entree: Mouvement.Apparition, sortie: Mouvement.Apparition) -> some View {
        transition(AsymmetricTransition(insertion: TransitionApparition(style: entree),
                                        removal: TransitionApparition(style: sortie)))
    }

    /// `matchedGeometryEffect` entre groupes (la tuile d'un agent qui glisse de « Au travail » à « T'attendent »),
    /// supprimé sous « Réduire » : la tuile apparaît à sa place (fondu de `apparition`) au lieu de traverser l'écran.
    /// `package` depuis P2d (la page Agents, module privé des sessions).
    public func glisse<ID: Hashable>(id: ID, dans espace: Namespace.ID) -> some View {
        modifier(Glisse(id: id, espace: espace))
    }

    /// Une page du carrousel de `PagedDashboard`. `regardee` : c'est la page vue ; `visible` : elle est encore vivante (la
    /// quittée, le temps de son fondu) ; `rang` : sa place dans la bande ; `largeur` : celle d'une page. Cf `PageCarrousel`.
    func pageDuCarrousel(regardee: Bool, visible: Bool, rang: Int, largeur: CGFloat, fondu: Double? = nil) -> some View {
        modifier(PageCarrousel(regardee: regardee, visible: visible, rang: rang, largeur: largeur, fondu: fondu))
    }

    /// Le décalage de la BANDE du carrousel pour la page regardée de rang `rang` (à virgule, entre deux pages, dans un vol
    /// figé) : celui de la bande normalement, rien sous « Réduire » (les pages s'empilent, cf `PageCarrousel`) : la bande
    /// ne glisse jamais sous cette préférence.
    func decalageBande(rang: Double, largeur: CGFloat) -> some View { modifier(DecalageBande(rang: rang, largeur: largeur)) }

    /// Un décalage vertical d'ENTRÉE (la tuile qui monte en apparaissant), annulé sous « Réduire ».
    func decalage(y: CGFloat) -> some View { modifier(Decalage(y: y)) }

    /// L'effet de pulsation d'un symbole SF, arrêté sous « Réduire ».
    func pulsationSymbole(actif: Bool) -> some View { modifier(PulsationSymbole(actif: actif)) }

    /// Un symbole SF qui en REMPLACE un autre (pause ↔ lecture des commandes de musique) : le passage natif d'Apple
    /// (`symbolEffect(.replace)`), jamais un fondu ; sec sous « Réduire ». Ponctuel : rien ne tourne en continu.
    func remplacementSymbole() -> some View { modifier(RemplacementSymbole()) }

    /// Une rotation continue (indicateur d'attente, icône d'une opération) : une tour par `periode`, immobile quand
    /// `actif` est faux ou sous « Réduire ». La boucle vit ICI : la garde refuse `repeatForever` partout ailleurs.
    /// `package` depuis P2e (l'icône d'une opération de l'array, page Serveur, module privé du serveur).
    public func rotationContinue(periode: Double, actif: Bool = true) -> some View {
        modifier(RotationContinue(periode: periode, actif: actif))
    }

    /// Le fondu de la bascule clair ↔ sombre. `.animation(_, value:)` posé sur la racine détournait la transaction de
    /// tout l'arbre (un geste simultané perdait son ressort) ; ici le fondu n'est posé QUE si aucune animation ne porte
    /// déjà la transaction. Le thème ne change aucune géométrie : seules les couleurs bougent.
    func themeAnime<V: Equatable>(_ valeur: V) -> some View { modifier(ThemeAnime(valeur: valeur)) }
}

private struct AnimationMouvement<V: Equatable>: ViewModifier {
    let jeton: Mouvement.Jeton
    let valeur: V
    var delai: Double = 0
    @Environment(\.mouvementReduit) private var reduit
    /// Une donnée qui change sur une page qu'on ne regarde pas (ou app occultée) ne s'anime pas : le carrousel garde les
    /// QUATRE pages montées et chaque image d'une animation SwiftUI repasse tout l'arbre, vue ou non (`PagesVivantes`).
    /// Hors page vivante la valeur change d'un coup ; la page regardée, elle, anime aussitôt.
    @Environment(\.animationsVivantes) private var vivantes

    func body(content: Content) -> some View {
        content.animation(vivantes ? jeton.animation(reduit: reduit).delay(delai * Mouvement.ralentiDeBanc) : nil, value: valeur)
    }
}

private struct AnimationMouvementFacultative<V: Equatable>: ViewModifier {
    let jeton: Mouvement.Jeton?
    let valeur: V
    @Environment(\.mouvementReduit) private var reduit
    @Environment(\.animationsVivantes) private var vivantes

    func body(content: Content) -> some View {
        content.animation(vivantes ? jeton?.animation(reduit: reduit) : nil, value: valeur)
    }
}

/// L'effet d'une apparition : `actif` = la vue n'est pas (ou plus) à l'écran. Un `ViewModifier` pour lire l'environnement.
private struct EffetApparition: ViewModifier {
    let style: Mouvement.Apparition
    let actif: Bool
    @Environment(\.mouvementReduit) private var reduit

    @ViewBuilder func body(content: Content) -> some View {
        let opacite = actif ? 0.0 : 1.0
        if style == .aucune {
            content
        } else if reduit {
            content.opacity(opacite)
        } else {
            switch style {
            case .fondu, .aucune, .relais, .largeur:
                content.opacity(opacite)
            case .remontee(let decalage):
                content.offset(y: actif ? decalage : 0).opacity(opacite)
            case .echelle(let depart, let ancre):
                content.scaleEffect(actif ? depart : 1, anchor: ancre).opacity(opacite)
            }
        }
    }
}

private struct TransitionApparition: Transition {
    let style: Mouvement.Apparition

    @ViewBuilder func body(content: Content, phase: TransitionPhase) -> some View {
        if style == .relais {
            SansEmprise(compte: phase != .didDisappear) {
                content.modifier(OpaciteRelais(visible: phase.isIdentity ? 1 : 0))
                    .environment(\.vueEnPartance, phase == .didDisappear)
            }
        } else if style == .largeur {
            OuvertureEnLargeur(part: phase.isIdentity ? 1 : 0) { content }.clipped()
        } else {
            content.modifier(EffetApparition(style: style, actif: !phase.isIdentity))
        }
    }
}

/// L'opacité d'un relais : `visible` va de 0 à 1 (arrivée) ou de 1 à 0 (départ) au rythme de la transaction ; l'opacité
/// n'est non nulle qu'au-dessus de 0,45. Le partant est éteint avant que l'arrivant ne paraisse (à peine 10 % de la course
/// où les deux sont pâles). Sous « Réduire » c'est déjà un fondu : rien à changer. `@preconcurrency Animatable` : SwiftUI lit
/// `animatableData` sur le fil principal (cf `SilenceDuVol`).
private struct OpaciteRelais: ViewModifier, @preconcurrency Animatable {
    var visible: Double
    var animatableData: Double {
        get { visible }
        set { visible = newValue }
    }

    func body(content: Content) -> some View {
        let t = min(1, max(0, (visible - 0.45) / 0.55))
        content.opacity(t * t * (3 - 2 * t))
    }
}

/// La largeur d'une colonne qui s'ouvre (`part` de 0 à 1), collée à droite : ce qui la suit glisse avec elle.
private struct OuvertureEnLargeur: Layout {
    var part: Double
    var animatableData: Double {
        get { part }
        set { part = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let t = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: t.width * part, height: t.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: .unspecified)
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                           cache: inout ()) -> CGFloat? {
        subviews.first.map { bounds.minY + $0.dimensions(in: .unspecified)[guide] }
    }
}

/// Une vue qui, quand `compte` est faux, ne réclame AUCUNE place (taille nulle) mais se dessine toujours à son coin haut
/// gauche, à la taille qu'on lui proposait : le partant d'un relais reste où il était sans pousser l'arrivant.
private struct SansEmprise: Layout {
    var compte: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard compte, let vue = subviews.first else { return .zero }
        return vue.sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for vue in subviews { vue.place(at: bounds.origin, anchor: .topLeading, proposal: proposal) }
    }
}

private struct Glisse<ID: Hashable>: ViewModifier {
    let id: ID
    let espace: Namespace.ID
    @Environment(\.mouvementReduit) private var reduit

    @ViewBuilder func body(content: Content) -> some View {
        if reduit { content } else { content.matchedGeometryEffect(id: id, in: espace) }
    }
}

private struct Decalage: ViewModifier {
    let y: CGFloat
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View { content.offset(y: reduit ? 0 : y) }
}

/// La géométrie du carrousel, PURE (testée sans fenêtre : une photo ne voit pas un fondu de 0,15 s, la fenêtre d'un banc est
/// occultée pour macOS et le rendu saute aux valeurs finales). Les deux modificateurs ci-dessous ne font que l'appliquer.
enum GeometrieCarrousel {
    /// Ce qu'une page reçoit en plus de sa place dans la bande.
    struct Page: Equatable {
        var decalageX: CGFloat
        var opacite: Double
        var touchable: Bool
    }

    /// Le décalage de la bande pour la page regardée `index`. Sous « Réduire » la bande ne bouge jamais.
    static func decalageBande(reduit: Bool, index: Int, largeur: CGFloat) -> CGFloat {
        decalageBande(reduit: reduit, rang: Double(index), largeur: largeur)
    }

    /// Le même, pour un rang à VIRGULE : la bande entre deux pages (un vol figé de la musique, que les captures posent à 25, 50
    /// ou 75 % du glissement).
    static func decalageBande(reduit: Bool, rang: Double, largeur: CGFloat) -> CGFloat {
        reduit ? 0 : -CGFloat(rang) * largeur
    }

    /// Une page de rang `rang` : normalement rien (la bande glisse). Sous « Réduire », ramenée à la place de la première
    /// (toutes empilées), visible si c'est la regardée ou la quittée qui finit son fondu, et seule la regardée reçoit les doigts.
    /// `fondu` : l'opacité de la regardée à un instant FIGÉ du fondu (captures, tests) ; nil = le vrai fondu, joué par SwiftUI.
    static func page(reduit: Bool, regardee: Bool, visible: Bool, rang: Int, largeur: CGFloat, fondu: Double? = nil) -> Page {
        guard reduit else { return Page(decalageX: 0, opacite: 1, touchable: true) }
        let opacite: Double = regardee ? (fondu ?? 1) : (visible ? 1 : 0)
        return Page(decalageX: -CGFloat(rang) * largeur, opacite: opacite, touchable: regardee)
    }
}

private struct DecalageBande: ViewModifier {
    let rang: Double
    let largeur: CGFloat
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View {
        content.offset(x: GeometrieCarrousel.decalageBande(reduit: reduit, rang: rang, largeur: largeur))
    }
}

/// Une page du carrousel. Normalement rien : la bande glisse, les pages restent côte à côte. Sous « Réduire les
/// animations » (PLAN v2 : « fondu 0,15, sans déplacement ni échelle ») la bande ne bouge PAS : les pages sont empilées
/// (chacune ramenée à la place de la première), la regardée est dessus, et son opacité monte de 0 à 1 sur la page qu'on
/// quitte, qui reste dessous le temps du fondu (`visible`) : un fondu enchaîné, jamais un glissement raccourci. Les pages
/// ont chacune leur fond opaque, la quittée ne se devine donc plus une fois la nouvelle à 1.
/// Même structure que « Réduire » soit actif ou non : basculer le réglage ne reconstruit jamais une page (elle y perdrait
/// son état).
private struct PageCarrousel: ViewModifier {
    let regardee: Bool
    let visible: Bool
    let rang: Int
    let largeur: CGFloat
    let fondu: Double?
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View {
        let g = GeometrieCarrousel.page(reduit: reduit, regardee: regardee, visible: visible, rang: rang, largeur: largeur, fondu: fondu)
        content
            .offset(x: g.decalageX)
            .opacity(g.opacite)
            .zIndex(regardee ? 1 : 0)
            .allowsHitTesting(g.touchable)
    }
}

private struct PulsationSymbole: ViewModifier {
    let actif: Bool
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View { content.symbolEffect(.pulse, isActive: actif && !reduit) }
}

private struct RemplacementSymbole: ViewModifier {
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View {
        content.contentTransition(reduit ? .identity : .symbolEffect(.replace))
    }
}

private struct RotationContinue: ViewModifier {
    let periode: Double
    let actif: Bool
    @Environment(\.mouvementReduit) private var reduit
    /// Une page qu'on ne regarde pas (ou une app occultée) ne tourne pas : un `repeatForever` SwiftUI tient un lien
    /// d'affichage ouvert et fait repasser tout le mur à chaque image, vu ou non.
    @Environment(\.animationsVivantes) private var vivantes
    @State private var demarre = false

    func body(content: Content) -> some View {
        let tourne = demarre && actif && !reduit && vivantes
        let boucle: Animation? = tourne ? Animation.linear(duration: periode).repeatForever(autoreverses: false) : nil
        content
            // La boucle ne porte QUE la rotation (`animation(_:body:)`). Avec `.animation(boucle, value: tourne)`, elle
            // prenait tout ce qui changeait dans la même mise à jour, la position comprise : le carrousel qui se pose sur sa
            // page au lancement faisait glisser l'arc en boucle hors de son rond (rond jetable vide sur la capture, 25/11).
            // Une reprise après pause, ou la fin de « Réduire », relance la boucle ; l'arrêt, lui, est SEC (nil) : un
            // retour animé de 360° à 0° ferait tourner l'icône à l'envers.
            .animation(boucle) { $0.rotationEffect(.degrees(tourne ? 360 : 0)) }
            .onAppear { demarre = true }
    }
}

private struct ThemeAnime<V: Equatable>: ViewModifier {
    let valeur: V
    @Environment(\.mouvementReduit) private var reduit

    func body(content: Content) -> some View {
        content.transaction(value: valeur) { transaction in
            if transaction.animation == nil {
                transaction.animation = Mouvement.Jeton.theme.animation(reduit: reduit)
            }
        }
    }
}
