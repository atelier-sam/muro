import SwiftUI
import MonitorEngine

// L'unité musique (publique, d'office) telle que le mur la connaît (`ModuleUnite`, P1). Toucher sa tuile glisse vers la
// page de la musique (`RoutageTuile`) ; sa carte « Lecture » reste celle qu'ouvre un raccourci.

extension SousPageReglages {
    /// Sa page de réglages (P1d : déclarée par l'unité). Identifiant `musique` : un lien direct s'y fie.
    static let musique = SousPageReglages(id: "musique", titre: L("Musique"),
                                          resume: L("D'où le mur lit ce qui joue, et comment il le dispose"),
                                          icone: .musique, uniteId: "musique")
}

struct ModuleMusique: ModuleUnite {
    var kind: WidgetKind { .spotify }
    var idUnite: String { "musique" }
    var titre: String { L("Musique") }
    var resume: String? { L("La pochette, les paroles et les boutons.") }
    var symbole: String { "music.note" }
    var formes: [Forme] { [.large, .wide, .medium] }
    var plafond: Etendue { Etendue(colonnes: 3, lignes: 2) }
    /// Sa page plein cadre est l'Ambient, une page du cœur (la musique y vit même sans tuile au mur).
    var page: PageUnite { .aucune(raison: "sa page plein cadre est l'Ambient, une page du cœur") }
    /// La lecture est relevée par `AppModel` (`DisplayState.now`), au rythme de 3 s de la boucle du lecteur.
    @MainActor var etat: EtatUnite { .aucun(raison: "relevée par AppModel dans DisplayState.now (boucle de 3 s)") }
    /// D'où le mur lit ce qui joue (la source et sa santé), et le gabarit de sa page.
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("un widget, un gabarit"),
                      pages: .pages([PageReglagesUnite(page: .musique, rang: 0) { c in
                          AnyView(ReglagesMusiqueVue(settings: c.settings, etat: c.sources.etatMusique ?? .partage,
                                                     adaptateurLivre: c.sources.adaptateurLivre,
                                                     sourcesPlugins: c.modele.sourcesMusiqueProposees))
                      }]),
                      // Facultatif (A4) : ce qui joue sur ce Mac arrive sans compte (MediaRemote) ; la plateforme de Spotify ajoute
                      // la file et les autres appareils, dans un produit qui a le droit de lui parler.
                      besoins: ProduitDashboard.spotify == nil ? []
                          : [BesoinConnecteur(.spotify, usage: L("la file d'attente et les commandes"), facultatif: true)])
    }
    var poseParDefaut: PoseParDefaut? { PoseParDefaut(rang: 0, page: .premiere, colonne: 0, ligne: 0, forme: .large) }
    // La moyenne (2 × 1) n'est plus la barre compacte d'une ligne mais le bandeau (pochette 112 pt, titre, trois boutons), qui
    // remplit sa case : sur le mur par priorité les rangées sont fixes, et la barre à sa hauteur naturelle laissait un trou
    // sous elle (mur réel du 15/12, quand la musique rétrécit pour montrer les autres). Avant, étirée, la barre devenait une
    // grande carte vide (01/12) : d'où l'ancienne exception `extensibleDansLaBande`, devenue sans objet.
    // Remplir sa case veut dire être un CADRE, pas une tuile de bande qui partage sa hauteur libre : en bande, elle finissait
    // plus courte que la carte voisine de la même rangée (17/12 : « pas de la même hauteur que les autres »).
    func remplitSaCase(_ forme: Forme) -> Bool { forme == .medium }

    /// Mur par priorité (14/12) : toujours là et VERROUILLÉE (consigne : « fais attention à ce que certains widgets ne se
    /// redimensionnent pas trop, notamment le widget de musique »). Elle a à dire quand un morceau est chargé (joue ou en pause).
    var largeurMinimaleDeCarte: CGFloat { 760 }
    var largeurMinimaleDeCarteDebout: CGFloat { 560 }
    var verrouParDefaut: Bool { true }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool { !d.now.title.isEmpty }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        // Aucun compte Spotify et rien à montrer (P4b) : la phrase et le chemin, sans lecteur ni boutons. Un lecteur vide
        // « En pause sur Spotify » mentait, au rang héros, sur une installation neuve.
        if c.d.musiqueABrancher {
            return forme == .small ? AnyView(PetiteFormeMusiqueABrancher(p: c.p)) : AnyView(MusiqueABrancherVue(p: c.p))
        }
        return switch forme {
        case .wide, .medium: AnyView(MusiqueBandeau(p: c.p, now: c.d.now, forme: forme, onControl: c.onControl))
        case .small: AnyView(PetiteFormeMusique(p: c.p, now: c.d.now, onControl: c.onControl))
        default: AnyView(MusicBlock(p: c.p, now: c.d.now, ns: c.ns, large: false, compact: !forme.rendHeros,
                                    onControl: c.onControl))
        }
    }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        // Pas « Lecture » : ce mot est aussi celui du bouton, et devient « Play » en anglais.
        .carte(titre: L("En lecture"), defilement: .defile,
               contenu: AnyView(MusicDetail(p: c.p, now: c.d.now, onControl: c.onControl)))
    }
}

/// La tuile musique sans compte Spotify (P4b) : même invitation que les tuiles des rendez-vous et des services sans source,
/// au gabarit héros quand la tuile en a la place (l'emblème prend la place de la pochette à venir).
struct MusiqueABrancherVue: View {
    let p: Palette
    static let cible = CibleReglages(.connexions, fiche: ReglagesConnexionsVue.idFiche(.spotify))

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(p: p, title: L("Musique"))
            // Le héros si l'emblème et le texte tiennent, sinon le gabarit tuile (jamais rogné).
            ViewThatFits(in: .vertical) {
                InvitationABrancher(p: p, texte: .musique, cible: Self.cible, gabarit: .heros)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                InvitationABrancher(p: p, texte: .musique, cible: Self.cible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Petite case sans compte Spotify : le titre et un mot.
private struct PetiteFormeMusiqueABrancher: View {
    let p: Palette
    var body: some View {
        FormePetite {
            TitrePetiteForme(L("Musique"), p)
            MotPetiteForme(ProduitDashboard.spotify == nil ? L("rien ne joue") : L("pas branché"), p.textDim)
        }
    }
}
