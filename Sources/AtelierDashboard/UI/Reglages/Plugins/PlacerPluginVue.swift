import SwiftUI
import MonitorEngine

// MARK: - « Il se met là. Ça te va ? »
//
// Le mur réel réduit, dessiné d'abord tel qu'il est (`place.avant`) puis tel qu'il sera (`place.apres`) : les voisines glissent, et la
// carte du plugin, qui n'est pas dans la grille, vole à sa case par-dessus. Rien n'est écrit avant « Terminer ».

struct PlacerPluginVue: View {
    @Environment(\.jetonsReglages) private var j
    let ajout: ModeleAjoutPlugin
    let sujet: ModeleAjoutPlugin.Sujet
    let place: PlaceProposee
    let modules: [any WidgetModule]
    /// Le nom d'une carte que l'aperçu ne sait pas dessiner.
    let nomDe: (WidgetRef) -> String
    let etatMur: DisplayState
    let espace: Namespace.ID
    /// Vrai dès le début pour une capture ; sinon la grille part du mur d'aujourd'hui.
    var dejaApres = false

    @State private var apres = false
    @Namespace private var ns

    /// Toute la largeur de la page (868 sous le rail, deux marges de 32, le cadre de 14) : la fenêtre des Réglages ne change pas de taille.
    static let largeurMur: CGFloat = 776

    var body: some View {
        CadreAjout(retour: L("Retour"), revenir: { ajout.retour() }, pas: ajout.parcours?.pas) {
            VStack(alignment: .leading, spacing: 10) {
                TitreAjout(texte: place.titre).monteEnArrivant()
                if let message = ajout.message { PhraseAmbre(texte: message) }
                mur
                HStack(alignment: .top, spacing: 20) {
                    // Sans case libre, la carte attend à côté des phrases.
                    if place.placement == nil { carte.frame(width: 180, height: 90) }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(place.phrases.enumerated()), id: \.offset) { _, phrase in
                            Text(verbatim: phrase).font(TypoReglages.corps).foregroundStyle(j.muet)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        } pied: {
            PhrasePied(texte: L("Tu pourras le déplacer ou l'agrandir dans Disposition."))
            if place.pleine {
                BoutonReglage(titre: L("Le ranger sans l'afficher"), style: .plein) { ajout.ranger() }
                    .keyboardShortcut(.defaultAction)
            } else {
                if !place.dejaAuMur { BoutonReglage(titre: L("Le ranger sans l'afficher"), style: .discret) { ajout.ranger() } }
                BoutonReglage(titre: L("Terminer"), style: .plein) { ajout.terminer() }
                    .disabled(ajout.travail != nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if dejaApres { apres = true } else { Mouvement.changer(.carte, delai: 0.35) { apres = true } }
        }
    }

    private var page: AffichageMur.Page { apres ? place.apres ?? place.avant : place.avant }

    private var carte: some View {
        ApercuPluginVue(contenu: .plugin(manifeste: sujet.manifeste, reponse: ajout.reponseMontree, nom: sujet.nom),
                        forme: place.placement?.forme)
            .glisse(id: "apercu:plugin:\(sujet.id)", dans: espace)
    }

    private var mur: some View {
        let g = GeometrieGrille.mur
        let e = Self.largeurMur / g.zone.width
        let cible = place.placement
        return ZStack(alignment: .topLeading) {
            GrilleVue(p: .night, d: etatMur, ns: ns, placements: page.placements.filter { $0.ref != place.ref }, geometrie: g, modules: modules)
                .frame(width: g.zone.width, height: g.zone.height, alignment: .topLeading)
                .scaleEffect(e, anchor: .topLeading)
                .frame(width: g.zone.width * e, height: g.zone.height * e, alignment: .topLeading)
                .allowsHitTesting(false)
                .environment(\.animationsVivantes, false)
            // Une carte sans dessin reste une tuile à son nom : un trou dirait que la place est libre.
            ForEach(page.placements.filter { $0.ref != place.ref && RegistreWidgets.module($0.ref, parmi: modules) == nil }, id: \.ref) { p in
                let c = g.cadre(p)
                ApercuPluginVue(contenu: .plugin(manifeste: nil, reponse: nil, nom: nomDe(p.ref)), forme: p.forme)
                    .frame(width: c.width * e, height: c.height * e)
                    .offset(x: c.minX * e, y: c.minY * e)
            }
            // Posée dès le départ à SA case : elle y vient de l'écran d'avant.
            if let cible {
                let c = g.cadre(cible)
                carte
                    .frame(width: c.width * e, height: c.height * e)
                    .offset(x: c.minX * e, y: c.minY * e)
            }
        }
        .padding(14)
        .background(Palette.night.bg, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .animationMouvement(.carte, value: apres)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: L("Aperçu du mur avec « \(sujet.nom) »")))
    }
}
