import MonitorEngine
import SwiftUI

// MARK: - Le mur redessiné pour l'image partagée
//
// Jamais une photo de l'écran ni un flou posé sur le vrai mur : la page est REDESSINÉE à partir de `SceneMur`, qui est tout
// ce que le dessin reçoit. Masque allumé, `SceneMur` ne contient que le permis (`PartageMasque`).

/// Le mur de la personne à l'instant d'une image, tel qu'il est (rien n'est masqué ici).
struct InstantaneMur {
    var d: DisplayState
    var page: DashPage
    var palette: Palette
    var plan: PlanCanevas
    /// Les pages du mur sur ce canevas ; `sansAlertes` : sans les échanges qu'une alerte fait.
    var affichage: (_ sansAlertes: Bool) -> AffichageMur
    var modules: [any WidgetModule]
    var raccourcis: [Raccourci]
    var objectif: Double
    var teintes: [Color]
    /// La pochette est sombre : la page musique prend une palette claire ou sombre selon elle.
    var pochetteSombre: Bool
    var dynamisme: Double
    var gabarit: ResolutionGabaritMusique
}

struct SceneMur {
    /// L'instant de l'image : « demain », « dans 25 min », « en cours » se disent par rapport à lui.
    var instant: Date
    var d: DisplayState
    var musiqueSeule: Bool
    var palette: Palette
    var plan: PlanCanevas
    var placements: [Placement]
    var grille: GeometrieGrille
    /// Les cartes à droite de la page musique, sur un écran très large.
    var panneau: AffichageMur.Page?
    var modules: [any WidgetModule]
    var raccourcis: [Raccourci]
    /// nil : le mur salue comme d'habitude. Sinon le mur est masqué : ce salut-là, et rien des unités dans l'en-tête.
    var salutImpose: String?
    var objectif: Double
    var teintes: [Color]
    var pochetteSombre: Bool
    var dynamisme: Double
    var gabarit: ResolutionGabaritMusique

    @MainActor
    static func depuis(_ i: InstantaneMur, masque: Bool, maintenant: Date = Date()) -> SceneMur {
        // Les pages des unités ne sont pas redessinées : elles montrent le Dashboard.
        let affichage = i.affichage(masque)
        let montree = i.page == .murSuite ? affichage.seconde : affichage.premiere
        let musiqueSeule = i.page == .ambient
        let panneau = musiqueSeule ? affichage.panneauMusique : nil
        var modules = i.modules
        var gabarit = i.gabarit
        if masque {
            modules = modules.map { PartageMasque.widgetsPermis.contains($0.ref) ? $0 : ModuleFloute(de: $0) }
            let connus = Set(modules.map(\.ref))
            // Une carte posée que personne ne sait dessiner sort floue aussi, pas en trou.
            modules += (montree.placements + (panneau?.placements ?? [])).filter { !connus.contains($0.ref) }
                .map { ModuleFloute(ref: $0.ref, formes: [$0.forme]) }
            // La phrase d'un gabarit en échec porte le nom d'un fichier de la personne.
            gabarit = ResolutionGabaritMusique(tuile: gabarit.tuile, ambient: gabarit.ambient, phrase: nil,
                                               choregraphie: gabarit.choregraphie)
        }
        return SceneMur(instant: maintenant, d: masque ? PartageMasque.etat(i.d, maintenant: maintenant) : i.d,
                        musiqueSeule: musiqueSeule, palette: i.palette, plan: i.plan,
                        placements: montree.placements, grille: montree.grille, panneau: panneau, modules: modules,
                        raccourcis: masque ? [] : i.raccourcis,
                        salutImpose: masque ? L("Bonjour") : nil,
                        objectif: masque ? 0 : i.objectif, teintes: i.teintes, pochetteSombre: i.pochetteSombre,
                        dynamisme: i.dynamisme, gabarit: gabarit)
    }
}

/// La carte d'une chose qui n'a pas le droit de paraître : vide et floue, dans la couleur du thème. Elle ne tient AUCUNE
/// donnée de celle qu'elle remplace, seulement sa place.
struct ModuleFloute: WidgetModule {
    let ref: WidgetRef
    let formes: [Forme]

    init(ref: WidgetRef, formes: [Forme]) {
        self.ref = ref
        self.formes = formes
    }

    init(de module: any WidgetModule) { self.init(ref: module.ref, formes: module.formes) }

    var detail: DetailDecision { .aucune }
    func hauteur(pour forme: Forme) -> HauteurDeVue { .cadre }

    func vue(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        AnyView(CarteFloue(p: c.p))
    }
}

private struct CarteFloue: View {
    let p: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array([0.45, 0.75, 0.6].enumerated()), id: \.offset) { _, part in
                GeometryReader { g in
                    Capsule().fill(p.textMuted.opacity(0.35)).frame(width: g.size.width * part)
                }
                .frame(height: 16)
            }
        }
        .blur(radius: 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .cardFill(p)
    }
}

// MARK: La page

struct SceneMurVue: View {
    let s: SceneMur
    @Namespace private var ns

    var body: some View {
        page
            .environment(\.salutImpose, s.salutImpose)
            .environment(\.gabaritMusique, s.gabarit)
            // Plus près de la page que l'horloge des captures (`CaptureBanc.poser`), qui date tout d'un même jour ancien.
            .environment(\.instantFige, s.instant)
    }

    @ViewBuilder private var page: some View {
        let niveaux = { AudioLevels(level: 0.55, bass: 0.7) }
        if s.musiqueSeule {
            AmbientScene(p: s.palette, d: s.d, ns: ns, coverColors: s.teintes, coverDark: s.pochetteSombre,
                         dynamism: s.dynamisme, levels: niveaux, panneau: s.panneau, modules: s.modules, goal: s.objectif)
        } else {
            DashboardScene(p: s.palette, d: s.d, ns: ns, coverColors: s.teintes, dynamism: s.dynamisme, levels: niveaux,
                           modules: s.modules, placements: s.placements,
                           entete: EnteteRaccourcis(raccourcis: s.raccourcis, onReglages: {}),
                           goal: s.objectif, grille: s.grille)
        }
    }
}

// MARK: Ce que la scène masquée impose à l'en-tête

private struct CleSalutImpose: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var salutImpose: String? {
        get { self[CleSalutImpose.self] }
        set { self[CleSalutImpose.self] = newValue }
    }
}
