import SwiftUI

// Le branchement SwiftUI du morph de la carte plein cadre (chantier « Animations de base », phase C).
//
// Trois pièces, que la racine (`RootView`) pose et que les tests de fenêtre posent à l'IDENTIQUE (un test qui recopierait
// ce câblage prouverait la copie, pas l'app) :
//  - `CarteMorphee` : la carte vivante, montée tant que `Presentation.affichee` l'est, masquée sous la couche pendant
//    le morph, jamais animée par SwiftUI ;
//  - `mesureCanevas(pour:)` : où le canevas (960 × 540, mis à l'échelle et centré) tombe dans la fenêtre ;
//  - `hoteDuMorph(_:registre:)` : la fenêtre que le morph photographie, et le registre où les sources écrivent leur cadre.

/// La carte plein cadre : mise en page UNE fois, à sa taille finale, dès que `Presentation` la monte.
struct CarteMorphee<Carte: View>: View {
    let presentation: Presentation
    let morph: MorphInstantane
    @ViewBuilder let carte: (SourceCarte) -> Carte

    var body: some View {
        // `affichee` (et non `detail`) : la carte reste montée pendant sa fermeture, le temps que le morph la ramène.
        if let ouverte = presentation.affichee {
            carte(ouverte)
                // Elle suit un peu le geste de retour à la molette (`Presentation.tirer`).
                .offset(y: presentation.tirage)
                // Masquée sous la couche : l'instantané qui voyage EST la carte, deux fois la même image se verraient.
                .opacity(morph.carteMasquee ? 0 : 1)
                // Aucun geste sur une carte qui voyage (un coordinateur le dit : `phase`).
                .allowsHitTesting(presentation.phase == .ouverte)
                // `.aucune` : ni fondu ni échelle de la part de SwiftUI (sinon le fondu par défaut s'ajouterait au morph).
                .apparition(.aucune)
        }
    }
}

extension View {
    /// Le mur (tout ce qui est SOUS la carte) : retiré du dessin le temps de la photo de la carte, qui le couvre. Sans
    /// cela `cacheDisplay` rend en logiciel flous, ombres et dégradés du mur pour rien (~220 ms mesurés).
    func murSousLaCarte(_ morph: MorphInstantane) -> some View {
        opacity(morph.murMasque ? 0 : 1)
    }

    /// Mesure le cadre du canevas dans la fenêtre (à poser sur la vue de LA taille de l'écran, après `scaleEffect` et
    /// son `frame`) : le morph pose sa couche en repère de fenêtre, il ne déduit rien de la taille de la fenêtre.
    /// `registre` : une source hors du canevas ne compte pas, il doit donc connaître sa taille.
    func mesureCanevas(pour morph: MorphInstantane, canevas: CGSize = RepereCanevas.mur, registre: RegistreSources? = nil) -> some View {
        onGeometryChange(for: CGRect.self, of: { g in
            let f = g.frame(in: .global)
            let mur = canevas
            let s = min(f.width / mur.width, f.height / mur.height)
            return CGRect(x: f.midX - mur.width * s / 2, y: f.midY - mur.height * s / 2,
                          width: mur.width * s, height: mur.height * s)
        }) { morph.cadreCanevas = $0 }
        .onChange(of: canevas, initial: true) { _, taille in
            morph.tailleCanevas = taille
            registre?.canevas = CGRect(origin: .zero, size: taille)
        }
    }

    /// La fenêtre dont le contenu est photographié par le morph, et le registre des sources que ses vues remplissent.
    func hoteDuMorph(_ morph: MorphInstantane, registre: RegistreSources) -> some View {
        background(SondeHote(morph: morph))
            .environment(\.registreSources, registre)
    }
}
