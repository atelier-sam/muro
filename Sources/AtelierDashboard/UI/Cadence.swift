import SwiftUI

// Cadence des animations pilotées par l'horloge (chantier #13, CPU en mode musique).
//
// Pourquoi une primitive : quatre vues redessinaient à chaque image (halo respirant, halo musical,
// onde du Dashboard, paroles), chacune avec son `TimelineView` et son plafond à elle (ou aucun).
// Pire, `PagedDashboard` garde les QUATRE pages vivantes (la page qui glisse ne perd pas son état) :
// l'onde de la page Dashboard et le halo de la page Ambient tournaient donc ENSEMBLE, la page cachée
// comprise. Sur SwiftUI chaque image coûte une mise à jour du graphe de vues (`NSHostingView.layout`
// → `ViewGraph.updateOutputs`, cf sample du 06/11) même quand rien ne se voit.
//
// Deux règles ici, valables pour tout le mur :
// 1. une cadence PLAFONNÉE, nommée et unique par usage (`Cadence`) ;
// 2. une horloge qui S'ARRÊTE quand sa page n'est pas regardée (`animationsVivantes`, posé par le
//    carrousel) ou quand l'app est occultée.
enum Cadence {
    /// Fond musical (halo de la page Ambient) et onde du Dashboard, dans leur forme SwiftUI SEULEMENT :
    /// captures (instant figé) et « Réduire les animations ». En usage normal, depuis le 16/11, ils sont
    /// joués par Core Animation (`DecorMusical.swift`) et l'app ne leur calcule plus aucune image ; seule
    /// leur réaction aux basses est posée 10 fois par seconde (`VueDecorCA.intervalleReaction`).
    /// 20 i/s : les cercles et l'onde bougent lentement (périodes de 25 à 50 s) et sont floutés de 36 à
    /// 150 pt ; au-delà l'œil ne distingue rien, le coût monte linéairement.
    static let fond: TimeInterval = 1.0 / 20.0
    /// Halo respirant autour d'un incident (respiration de ~3 s), plafonné le 06/11.
    static let halo: TimeInterval = 1.0 / 20.0
    /// Paroles : plafond des tests seulement. Depuis le 23/11 les paroles n'ont plus d'horloge à cadence, elles
    /// se réveillent aux débuts de ligne (`PlanParoles`).
    static let paroles: TimeInterval = 1.0 / 10.0
}

private struct AnimationsVivantesKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Les horloges (`HorlogeVivante`) de cette branche de la vue tournent-elles ? Vrai par défaut
    /// (une carte, une capture, un test) ; le carrousel le coupe pour les pages qu'on ne regarde pas.
    var animationsVivantes: Bool {
        get { self[AnimationsVivantesKey.self] }
        set { self[AnimationsVivantesKey.self] = newValue }
    }
}

private struct InstantFigeKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    /// Un instant IMPOSÉ aux horloges (`HorlogeVivante`) : elles ne tournent plus, elles dessinent cet
    /// instant-là. `nil` (le mur réel) = l'horloge tourne. Posé par les captures seulement : sans lui, une
    /// onde ou un halo respirant se retrouve à une phase différente à chaque rendu, et deux captures du MÊME
    /// mur ne se comparent plus au pixel (le piège de la preuve de non-régression de P3 : 0 px d'écart
    /// partout sauf là où le temps passe).
    var instantFige: Date? {
        get { self[InstantFigeKey.self] }
        set { self[InstantFigeKey.self] = newValue }
    }
}

/// `TimelineView` plafonné qui s'arrête avec sa page. Arrêtée, l'horloge garde sa dernière image
/// (le contenu reste dessiné) et ne coûte plus rien ; elle repart à l'instant où la page redevient
/// vivante.
///
/// « Réduire les animations » : un DÉCOR (onde, fond de pochette) ne bouge plus, il garde l'image de son premier
/// dessin. Une horloge qui porte une DONNÉE (les paroles : quelle ligne est la bonne) passe `decor: false` et tourne.
/// `package` depuis P2d (la carte « Tout relancer », module privé des sessions).
public struct HorlogeVivante<Contenu: View>: View {
    let intervalle: TimeInterval
    var decor: Bool = true
    @ViewBuilder let contenu: (Date) -> Contenu

    /// La signature de l'initialiseur membre à membre (qui reste celle des appelants du cœur).
    public init(intervalle: TimeInterval, decor: Bool = true, @ViewBuilder contenu: @escaping (Date) -> Contenu) {
        self.intervalle = intervalle; self.decor = decor; self.contenu = contenu
    }
    @Environment(\.animationsVivantes) private var vivantes
    @Environment(\.instantFige) private var instantFige
    @Environment(\.mouvementReduit) private var reduit
    /// L'instant du premier dessin : l'image que garde un décor sous « Réduire ».
    @State private var instantRepos = Date()

    @ViewBuilder public var body: some View {
        if let instantFige {
            contenu(instantFige)
        } else if decor && reduit {
            contenu(instantRepos)
        } else {
            TimelineView(CadencePlafonnee(intervalle: intervalle, enPause: !vivantes)) { tl in
                contenu(tl.date)
            }
        }
    }
}

/// Un calendrier à intervalle FIXE, qui s'arrête en pause. Jamais `.animation(minimumInterval:)` : ce
/// calendrier-là garde un lien d'affichage ouvert, et SwiftUI repasse tout le graphe du mur et envoie une
/// transaction Core Animation à CHAQUE image de l'écran, le plafond ne bornant que le redessin du contenu
/// (mesuré le 23/11 : ≈ 143 passes/s pour des paroles « à 10 i/s », 19 % de processeur en musique).
struct CadencePlafonnee: TimelineSchedule {
    let intervalle: TimeInterval
    let enPause: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var prochaine: Date? = startDate
        let pas = max(intervalle, 1.0 / 60.0)
        let pause = enPause
        return AnyIterator {
            guard let d = prochaine else { return nil }
            // En pause : une seule date, l'image reste telle quelle et l'horloge ne coûte plus rien.
            prochaine = pause ? nil : d.addingTimeInterval(pas)
            return d
        }
    }
}

/// Quelles pages du carrousel animent leur contenu. Une fonction pure, testée : la page regardée
/// anime aussitôt ; celle qu'on quitte continue le temps du glissement (sinon son onde se figerait
/// en plein mouvement sous les yeux), puis s'arrête.
struct PagesVivantes: Equatable {
    /// Marge ajoutée à la durée du jeton `page` : au-delà, la page quittée est entièrement sortie de l'écran.
    static let margeGlissement: Double = 0.4
    /// Durée du glissement du carrousel (le jeton `page`, ressort de 0,5 s) plus sa marge, soit 900 ms. Dérivée du
    /// jeton : changer la vitesse du glissement déplace aussi le moment où la page quittée s'arrête.
    static let delaiGlissement: Duration =
        .milliseconds(Int(((Mouvement.Jeton.page.duree + margeGlissement) * 1000).rounded()))

    private(set) var pages: Set<DashPage>

    init(regardee: DashPage?) { pages = regardee.map { [$0] } ?? [] }

    /// Une page devient regardée : elle anime tout de suite, les autres continuent le temps du glissement.
    mutating func regarder(_ page: DashPage?) { if let page { pages.insert(page) } }

    /// Le glissement est fini : seule la page regardée reste vivante.
    mutating func poser(sur page: DashPage?) { pages = page.map { [$0] } ?? [] }

    func contient(_ page: DashPage) -> Bool { pages.contains(page) }

    /// Une page anime si elle est vivante ET que l'app est visible (fenêtre occultée, écran en veille :
    /// plus rien ne se dessine pour personne).
    func anime(_ page: DashPage, appVisible: Bool) -> Bool { appVisible && contient(page) }
}
