import AppKit
import SwiftUI

// MARK: - Entrer dans le mode « arranger » (#72, A2a) : l'appui long sur une carte, et la demande du menu

/// Ce que l'appui long lit quand il se déclenche : où est la grille de chaque page dans le CANEVAS (960 × 540, écrit par
/// `GrilleVue` quand son cadre change), la page regardée (écrite par le carrousel), et le survol en appoint. Une boîte NON
/// observée : rien ne se redessine quand elle change, rien n'y est lu en continu (`GardeCpuMurTests`).
///
/// POURQUOI le cadre plutôt que le seul survol (A2a, corrigé en A2b) : un doigt sur un écran tactile n'a pas de survol avant le
/// toucher. L'essai réel du 03/12 (un appui de 1,3 s posé sans `mouseMoved` avant) n'ouvrait rien : la carte se cherchait au
/// dernier point SURVOLÉ, qui n'existait pas. Elle se cherche maintenant au point du `mouseDown` lui-même.
@MainActor
final class PointeurGrille {
    private(set) var page: DashPage?
    private(set) var point: CGPoint?
    /// Le cadre de la grille de chaque page, dans le repère du canevas (`"canvas"`, avant la mise à l'échelle).
    private(set) var cadres: [DashPage: CGRect] = [:]
    /// Les cadres DESSINÉS des cartes de bande de chaque page (repère de la grille, `CadresTuilesCle`) : l'appui se résout sur la
    /// carte visible, jamais sur la case (M10).
    private(set) var cartes: [DashPage: [String: CGRect]] = [:]
    private(set) var regardee: DashPage?

    func noter(page: DashPage?, point: CGPoint?) {
        if let point {
            self.page = page; self.point = point
        } else if page == self.page {
            self.point = nil   // le pointeur a quitté CETTE grille (une autre page peut l'avoir déjà pris)
        }
    }

    func noterCadre(page: DashPage?, cadre: CGRect?) {
        guard let page else { return }
        cadres[page] = cadre
    }

    func noterCartes(page: DashPage?, cartes mesurees: [String: CGRect]) {
        guard let page else { return }
        cartes[page] = mesurees
    }

    func regarder(_ page: DashPage?) { regardee = page }

    /// L'appui tel que la racine le résout : la page regardée et le cadre de SA grille, le point APPUYÉ ; le survol en appoint
    /// (une page dont la grille n'a pas encore été mesurée).
    func appui(en pointFenetre: CGPoint) -> AppuiSurLeMur {
        let page = regardee ?? self.page
        return AppuiSurLeMur(page: page, grille: page.flatMap { cadres[$0] }, pointFenetre: pointFenetre,
                             survol: page == self.page ? point : nil, cartes: page.flatMap { cartes[$0] } ?? [:])
    }
}

/// Un appui long sur le mur, avant d'être résolu en carte (`PlanAppuiLong.carteDepuisLaFenetre`).
struct AppuiSurLeMur: Equatable {
    var page: DashPage?
    /// Le cadre de la grille dans le canevas (960 × 540).
    var grille: CGRect?
    /// Le point du `mouseDown`, dans la fenêtre (origine en haut à gauche).
    var pointFenetre: CGPoint
    /// Le dernier survol, dans le repère de la grille : l'appoint quand la grille n'est pas mesurée.
    var survol: CGPoint? = nil
    /// Les cadres dessinés des cartes de bande (repère de la grille) : `PlanAppuiLong.carteSous` (M10).
    var cartes: [String: CGRect] = [:]
}

/// Le relais d'un appui long TENU : le moniteur qui a ouvert le mode avale la suite du geste (la tuile d'en dessous ne doit pas
/// la recevoir) et la passe ici ; l'arrangeur la reprend (`SessionArranger.reprendreAppui`) pour glisser la carte appuyée sans que la
/// main se lève (comme l'écran d'accueil d'iOS). Les points sont ceux de la fenêtre (origine en haut à gauche). Le mouvement
/// arrivé avant que l'arrangeur ne soit monté est rejoué à son branchement.
@MainActor
final class RelaisAppuiLong {
    static let partage = RelaisAppuiLong()

    enum Phase: Equatable {
        case bouge(depart: CGPoint, point: CGPoint)
        case lache(depart: CGPoint, point: CGPoint)
    }

    private(set) var depart: CGPoint?
    private var dernier: CGPoint?
    private var preneur: ((Phase) -> Void)?
    private weak var proprietaire: AnyObject?

    /// L'arrangeur se branche ; le brancher pendant un appui tenu lui rejoue le dernier mouvement.
    func brancher(_ proprietaire: AnyObject, _ preneur: @escaping (Phase) -> Void) {
        self.proprietaire = proprietaire
        self.preneur = preneur
        if let d = depart, let p = dernier { preneur(.bouge(depart: d, point: p)) }
    }

    /// Seul celui qui s'est branché se débranche : l'arrangeur qui part après l'arrivée d'un autre (`.id`) ne le coupe pas.
    func debrancher(_ proprietaire: AnyObject) {
        guard self.proprietaire === proprietaire else { return }
        self.proprietaire = nil
        preneur = nil
    }

    func ouvrir(depart: CGPoint) { self.depart = depart; dernier = nil }

    func bouger(_ point: CGPoint) {
        guard let d = depart else { return }
        dernier = point
        preneur?(.bouge(depart: d, point: point))
    }

    func lacher(_ point: CGPoint) {
        guard let d = depart else { return }
        depart = nil; dernier = nil
        preneur?(.lache(depart: d, point: point))
    }

    /// Le moniteur s'arrête pendant un appui tenu : plus rien à rejouer.
    func oublier() { depart = nil; dernier = nil }
}

private struct PointeurGrilleCle: EnvironmentKey {
    static let defaultValue: PointeurGrille? = nil
}

extension EnvironmentValues {
    /// Posé par le carrousel sur les pages du mur : la grille y note le pointeur. Nil ailleurs (Réglages, captures, l'arrangeur).
    var pointeurGrille: PointeurGrille? {
        get { self[PointeurGrilleCle.self] }
        set { self[PointeurGrilleCle.self] = newValue }
    }
}

/// L'appui long (0,6 s, 8 pt, `PlanAppuiLong`) sur une carte du mur.
///
/// POURQUOI un moniteur local d'événements (schéma de `SuiviGeste`) et pas un `LongPressGesture` : des tuiles portent déjà un
/// `DragGesture(minimumDistance: 0)` (la barre de lecture, `BarreScrub.swift:54` ; le curseur des lampes,
/// `TuileAccessoire.swift:245`) et la tuile entière un toucher (`GrilleVue.swift:80`). Un geste SwiftUI de plus entrerait en
/// concurrence avec eux ; le moniteur voit l'événement AVANT eux, et il peut AVALER le lâcher qui suit le déclenchement : la
/// tuile ne reçoit jamais son « toucher » (aucune carte ne s'ouvre, aucun scrub ne se pose).
/// Pas de minuterie qui tourne : UNE tâche dort 0,6 s, annulée au lâcher ou au premier mouvement de plus de 8 pt.
@MainActor
final class AppuiLongMur {
    /// Faux pendant une carte ouverte ou le mode lui-même : l'appui n'arme rien.
    var actif = true
    /// Au déclenchement, avec le point du `mouseDown` (fenêtre, origine en haut à gauche) : `true` si une carte a été trouvée
    /// sous le doigt et le mode ouvert (la suite du geste est avalée et passée au relais).
    var declencher: (@MainActor (CGPoint) -> Bool)?

    private let fenetre: () -> NSWindow?
    private let relais: RelaisAppuiLong
    private var jeton: Any?
    private var depart: CGPoint?
    private var attente: Task<Void, Never>?
    private var avalerLeLacher = false

    init(fenetre: @escaping () -> NSWindow? = { FenetreMurale.fenetre }, relais: RelaisAppuiLong = .partage) {
        self.fenetre = fenetre
        self.relais = relais
    }

    nonisolated static let evenements: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]

    /// Le point d'un événement dans le repère de SwiftUI `.global` (la vue de contenu, origine en haut à gauche) : celui où la
    /// grille note son cadre. AppKit compte depuis le bas.
    static func pointHautGauche(_ e: NSEvent) -> CGPoint {
        guard let vue = e.window?.contentView else { return e.locationInWindow }
        let p = vue.convert(e.locationInWindow, from: nil)
        return vue.isFlipped ? p : CGPoint(x: p.x, y: vue.bounds.height - p.y)
    }

    func demarrer() {
        guard jeton == nil else { return }
        jeton = NSEvent.addLocalMonitorForEvents(matching: Self.evenements) { [weak self] e in
            let point = Self.pointHautGauche(e)
            let avale = MainActor.assumeIsolated { self?.recevoir(type: e.type, fenetre: e.window, point: point) ?? false }
            return avale ? nil : e
        }
    }

    func arreter() {
        if let jeton { NSEvent.removeMonitor(jeton); self.jeton = nil }
        annuler()
        if avalerLeLacher { relais.oublier() }
        avalerLeLacher = false
    }

    /// Le tri, sans événement système (testé) : rend `true` quand l'événement doit être avalé. `point` : dans la fenêtre,
    /// origine en haut à gauche (`pointHautGauche`).
    func recevoir(type: NSEvent.EventType, fenetre fenetreDeLEvenement: NSWindow?, point: CGPoint) -> Bool {
        switch type {
        case .leftMouseDown:
            annuler()
            avalerLeLacher = false
            guard actif, let mur = fenetre(), fenetreDeLEvenement === mur else { return false }
            depart = point
            attente = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(PlanAppuiLong.duree))
                guard !Task.isCancelled, let self else { return }
                self.attente = nil
                self.depart = nil
                // La carte se cherche au point APPUYÉ, jamais au dernier survol (un doigt n'en a pas).
                if self.declencher?(point) == true {
                    self.avalerLeLacher = true
                    self.relais.ouvrir(depart: point)
                }
            }
            return false
        case .leftMouseDragged:
            if let depart, PlanAppuiLong.abouge(depuis: depart, a: point) { annuler() }
            // Une fois le mode ouvert, le glisser n'est plus pour la tuile d'en dessous : il passe à l'arrangeur.
            if avalerLeLacher { relais.bouger(point) }
            return avalerLeLacher
        case .leftMouseUp:
            annuler()
            if avalerLeLacher { avalerLeLacher = false; relais.lacher(point); return true }
            return false
        default:
            return false
        }
    }

    /// Un appui est-il en attente ? (preuve de test.)
    var enAttente: Bool { attente != nil }

    private func annuler() {
        attente?.cancel(); attente = nil
        depart = nil
    }
}

/// La demande d'arranger le mur venue d'ailleurs que le mur (le menu de l'app, le popover de la barre des menus ; demain la fin
/// de l'accueil). Le mur fermé est rouvert, et la demande l'attend : une notification postée avant qu'il n'écoute serait perdue.
@MainActor
enum DemandeArrangement {
    /// L'instant de la demande en attente ; nil : aucune.
    private(set) static var demandeeA: Date?
    /// Au-delà, une demande que personne n'a prise est périmée (M13, revue AVAL #72) : un mur rouvert des heures plus tard ne doit
    /// pas s'ouvrir en mode « arranger » pour un clic oublié.
    static let peremption: TimeInterval = 5

    static var enAttente: Bool { demandeeA != nil }

    static func demander(maintenant: Date = Date()) {
        demandeeA = maintenant
        if FenetreMurale.fenetre == nil { FenetreMurale.rouvrir?() }
        if let mur = FenetreMurale.fenetre { Fenetres.montrer(mur) }   // la porte des fenêtres (`GardeMouvementTests`)
        NotificationCenter.default.post(name: .arrangerLeMurDemande, object: nil)
    }

    /// Prend la demande en attente (le mur l'ouvre) : vrai une fois par demande, et seulement dans les `peremption` secondes.
    static func prendre(maintenant: Date = Date()) -> Bool {
        defer { demandeeA = nil }
        guard let a = demandeeA else { return false }
        let ecoule = maintenant.timeIntervalSince(a)
        return ecoule >= 0 && ecoule <= peremption
    }
}

extension Notification.Name {
    /// « Arranger le mur » choisi dans un menu : le mur ouvre le mode (`DemandeArrangement`).
    static let arrangerLeMurDemande = Notification.Name("dashboard.arrangerLeMurDemande")
}

/// La grille d'une page du mur note le pointeur (repère de la grille) pour l'appui long. Sans boîte (Réglages, captures,
/// l'arrangeur), rien n'est posé.
struct SuiviPointeurGrille: ViewModifier {
    let pointeur: PointeurGrille?
    let page: DashPage?

    func body(content: Content) -> some View {
        if let pointeur {
            content.onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): pointeur.noter(page: page, point: p)
                case .ended: pointeur.noter(page: page, point: nil)
                }
            }
            // Où est la grille dans le canevas : l'appui long y ramène le point du `mouseDown` (un doigt n'a pas de survol).
            // Écrit quand le cadre CHANGE (rangement, carrousel), jamais lu en continu.
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("canvas")) }) { pointeur.noterCadre(page: page, cadre: $0) }
            // Les cadres DESSINÉS des cartes de bande (M10) : l'appui se résout sur la carte visible. Écrits quand ils changent.
            .onPreferenceChange(CadresTuilesCle.self) { pointeur.noterCartes(page: page, cartes: $0) }
        } else {
            content
        }
    }
}
