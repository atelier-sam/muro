import SwiftUI

/// Barre interactive générique de la musique : remplissage + poignée ; clic ou glissé = positionnement (0 à 1). Servait à
/// `MusicBlock` seul ; les blocs « progression » et « contrôles » d'un gabarit de plugin (`MusiqueGabaritVue`) la
/// partagent, pour que la barre du Dashboard et celle d'un gabarit soient LA MÊME (même cible tactile, même poignée).
struct BarreScrub: View {
    let p: Palette
    /// 0 à 1.
    let valeur: Double
    let hauteur: CGFloat
    /// Une source qui ne sait pas se positionner : une barre à lire, pas à toucher.
    let actif: Bool
    let onScrub: (Double) -> Void
    /// La couleur de la partie lue : l'accent par défaut. La tuile héros la passe à l'encre (maquette du 30/11 : le disque
    /// de lecture y est la SEULE couleur d'accent).
    var remplissage: Color? = nil
    /// Le diamètre de la poignée : `hauteur + 6` par défaut, 0 = pas de poignée (le volume de la tuile héros).
    var poignee: CGFloat? = nil
    /// L'épaisseur de la piste PENDANT le glissé (la tuile héros : 3 au repos, 6 sous le doigt), nil = elle ne change pas.
    /// Une barre inactive ne se glisse pas, donc ne s'épaissit pas.
    var glissee: CGFloat? = nil

    @GestureState private var enGlisse = false

    init(p: Palette, valeur: Double, hauteur: CGFloat, actif: Bool, remplissage: Color? = nil, poignee: CGFloat? = nil,
         glissee: CGFloat? = nil, onScrub: @escaping (Double) -> Void) {
        self.p = p; self.valeur = valeur; self.hauteur = hauteur; self.actif = actif
        self.remplissage = remplissage; self.poignee = poignee; self.glissee = glissee; self.onScrub = onScrub
    }

    var body: some View {
        let d = poignee ?? hauteur + 6
        // Sans poignée choisie, la piste garde son dessin d'avant : elle remplit tout le cadre (hauteur + 6), comme la
        // poignée. Avec une poignée choisie, la piste a SA hauteur (la barre fine de la tuile héros, poignée plus grosse).
        let repos = poignee == nil ? hauteur + 6 : hauteur
        let piste = enGlisse && actif ? (glissee ?? repos) : repos
        // Le cadre prend la plus grande épaisseur dès le départ : la barre s'épaissit sans pousser ce qui l'entoure.
        let cadre = max(d, repos, glissee ?? 0)
        GeometryReader { geo in
            let w = geo.size.width
            let x = max(0, min(1, valeur)) * w
            ZStack(alignment: .leading) {
                Capsule().fill(p.surfaceDeep).frame(height: piste)
                Capsule().fill(remplissage ?? p.accent).frame(width: x, height: piste)
                if d > 0 {
                    Circle().fill(p.text).frame(width: d, height: d)
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: x - d / 2)
                }
            }
            .frame(height: cadre)
            .animationMouvement(.petit, value: piste)
            .contentShape(Rectangle().inset(by: -10))   // cible tactile élargie
            .gesture(DragGesture(minimumDistance: 0)
                .updating($enGlisse) { _, etat, _ in etat = true }
                .onEnded { g in onScrub(max(0, min(1, g.location.x / w))) })
        }
        .frame(height: cadre)
        .allowsHitTesting(actif)
    }
}
