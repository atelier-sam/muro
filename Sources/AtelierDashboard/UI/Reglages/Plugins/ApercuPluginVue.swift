import SwiftUI
import MonitorEngine

// MARK: - La vraie carte d'un plugin, à la taille d'une case de la bibliothèque
//
// La carte est dessinée par le moteur du mur (`CartePluginVue`, `MaisonVue`, le module d'une unité), à sa taille de mur puis mise à
// l'échelle de la place donnée. Jamais une image fournie par l'auteur. La vue est SOUPLE (elle prend le cadre qu'on lui donne) :
// c'est ce qui lui permet de voyager d'un écran à l'autre par `glisse`, position et taille ensemble.

struct ApercuPluginVue: View {
    enum Contenu {
        /// `reponse` : l'exemple publié, sinon la dernière lecture ; `nil` = carte neutre.
        case plugin(manifeste: ManifestePlugin?, reponse: ReponsePlugin?, nom: String)
        case natif(WidgetKind, nom: String)

        var nom: String {
            switch self {
            case .plugin(_, _, let nom), .natif(_, let nom): nom
            }
        }
    }

    let contenu: Contenu
    /// `nil` : la forme préférée du plugin.
    var forme: Forme? = nil
    /// La carte n'est pas grossie au-delà de cette échelle (la planche : 1,62 en grand).
    var echelleMax: CGFloat = 1.62

    @Namespace private var ns
    private let p = Palette.night
    static let rayon: CGFloat = 12
    static let marge: CGFloat = 10

    var body: some View {
        GeometryReader { g in
            let choisie = formeChoisie
            let taille = choisie.taille(grille: .mur)
            let e = max(0.05, min((g.size.width - 2 * Self.marge) / taille.width, (g.size.height - 2 * Self.marge) / taille.height, echelleMax))
            carte(choisie)
                .frame(width: taille.width, height: taille.height)
                .scaleEffect(e)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .background(p.bg, in: RoundedRectangle(cornerRadius: Self.rayon, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Self.rayon, style: .continuous))
        // Un aperçu se regarde : rien ne s'y clique, rien n'y bouge au repos.
        .allowsHitTesting(false)
        .environment(\.animationsVivantes, false)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: L("Aperçu de la carte « \(contenu.nom) »")))
    }

    private var module: (any WidgetModule)? {
        guard case .natif(let kind, _) = contenu else { return nil }
        return RegistreWidgets.module(.natif(kind))
    }

    private var formeChoisie: Forme {
        if let forme { return forme }
        switch contenu {
        case .plugin(let manifeste, _, _): return manifeste.flatMap { FormesPlugin.formes($0).first } ?? .medium
        case .natif: return module?.formes.first ?? .medium
        }
    }

    @ViewBuilder private func carte(_ forme: Forme) -> some View {
        switch contenu {
        case .natif:
            if let module {
                // Une situation FICTIVE et calme : la fenêtre des Réglages se capture, aucune donnée de la personne n'y passe.
                module.vue(forme: forme, contexte: ContexteWidget(p: p, d: Self.demonstration, ns: ns))
            } else {
                neutre(forme)
            }
        case .plugin(let manifeste, let reponse, _):
            if let manifeste, let reponse, let presentation = RenduPlugin.presentation(manifeste: manifeste, reponse: reponse, maintenant: nil),
               case .donnees(let lue) = presentation.affichage {
                if lue.commandesRiches.isEmpty {
                    CartePluginVue(p: p, presentation: presentation, forme: forme, grille: .mur,
                                   actions: RenduPlugin.actions(manifeste: manifeste, reponse: lue))
                } else {
                    let etat = EtatMaison()
                    MaisonVue(p: p, elements: lue.commandesRiches, epoque: presentation.epoch ?? 0, forme: forme, grille: .mur,
                              etat: etat, envoyeur: EnvoyeurMaison(etat: etat, envoyer: { _, _, _ in .annulee }),
                              maintenant: Date(timeIntervalSince1970: TimeInterval(presentation.epoch ?? 0)))
                }
            } else {
                neutre(forme)
            }
        }
    }

    /// Un exemple illisible ou absent : la carte dit son nom, jamais un trou.
    private func neutre(_ forme: Forme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "puzzlepiece.extension").font(.system(size: 34)).foregroundStyle(p.textDim)
            Spacer(minLength: 0)
            Text(verbatim: contenu.nom).font(Typo.sans(18, weight: .semibold)).foregroundStyle(p.textMuted).lineLimit(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardFill(p, padding: PlanCartePlugin.marge(forme))
    }

    private static let demonstration: DisplayState = {
        let scenarios = ScenariosDemo.apercu()
        return (scenarios.first { $0.nom == "musique" } ?? scenarios[0]).etat
    }()
}

extension ModeleCatalogue {
    /// Ce que montre la carte d'un plugin hors d'un parcours : l'exemple publié d'abord (la fenêtre se capture et se partage),
    /// la dernière lecture seulement pour un plugin qui n'a pas d'exemple.
    func contenuApercu(_ id: String, nom: String, plugins: ModelePlugins) -> ApercuPluginVue.Contenu {
        let fiche = ficheQuiParle(de: id)
        let entree = plugins.entree(id)
        return .plugin(manifeste: entree?.manifeste ?? fiche?.manifeste, reponse: fiche?.exemple ?? entree?.lecture.reponse, nom: nom)
    }
}
