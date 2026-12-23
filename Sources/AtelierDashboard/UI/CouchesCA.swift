import AppKit
import SwiftUI
import QuartzCore

// Les briques communes des vues jouées par Core Animation qui montrent du TEXTE (le temps écoulé qui roule,
// la ligne de paroles qui glisse) : une vue sans interaction dont les couches sont posées à la main, la
// photographie d'une vue SwiftUI en image, la mesure d'une vue SwiftUI.
//
// Pourquoi (23/11, CPU à 13-15 % en musique, budget 6 %) : chaque image d'une animation SwiftUI repasse TOUT l'arbre
// du mur (quatre pages montées), et le lecteur en déclenchait une rafale toutes les 3 s : le chiffre du temps écoulé
// qui défile (0,45 s) et la ligne de paroles qui change (ressort 0,55 s + échelle et ombre de la ligne). Ablation :
// sans ces deux mouvements, Ambient tombait de 19 % à 1,4 %. Même principe que le décor musical (`DecorMusical.swift`) :
// SwiftUI DESSINE le texte une fois (`PhotoVue`), l'app pose les couches et la valeur d'arrivée, le serveur de rendu
// joue le mouvement. Aucune image de glyphe n'est plus rastérisée pendant le mouvement : c'est aussi la règle
// anti-fuite de `ChiffreAnime` tenue à la source (les glyphes sont photographiés une fois, jamais interpolés).

/// Une NSView de couches : aucune interaction, un conteneur en coordonnées « y vers le bas » (comme SwiftUI).
@MainActor
class VueCouchesCA: NSView {
    /// Le conteneur, `y` vers le bas : la position d'une couche fille est celle qu'a la vue SwiftUI qu'elle remplace.
    let conteneur = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        conteneur.isGeometryFlipped = true
        conteneur.masksToBounds = false
        layer?.addSublayer(conteneur)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        conteneur.frame = bounds
        CATransaction.commit()
        apresMiseEnPage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        echelleChangee()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        echelleChangee()
    }

    /// Joue `corps` sur le fil principal, `delai` secondes plus tard. Sert à retirer ce qui sort (un chiffre remplacé,
    /// une ligne qui quitte la fenêtre) quand son mouvement, joué par le serveur de rendu, est fini.
    func apres(_ delai: TimeInterval, _ corps: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delai))
            corps()
        }
    }

    /// À surcharger : la taille de la vue a pu changer.
    func apresMiseEnPage() {}
    /// À surcharger : la définition d'écran ou le zoom de la vue a pu changer (re-photographier à la bonne définition).
    func echelleChangee() {}

    /// Pixels par point À L'ÉCRAN : la densité de la fenêtre fois le zoom que SwiftUI applique au canevas (`scaleEffect`
    /// sur le canevas de 960 x 540, jusqu'à 1,33 sur la dalle 1280 x 720). Une image photographiée à moins serait
    /// étirée (floue), à plus serait réduite pour rien. Arrondie au quart : un redimensionnement fin de la fenêtre ne
    /// re-photographie pas tout. Jamais sous 1.
    var echelleReelle: CGFloat {
        let densite = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        var zoom: CGFloat = 1
        if let couche = layer, let racine = window?.contentView?.layer, couche !== racine {
            let a = couche.convert(CGPoint.zero, to: racine)
            let b = couche.convert(CGPoint(x: 100, y: 0), to: racine)
            let mesure = abs(b.x - a.x) / 100
            if mesure.isFinite, mesure > 0.1 { zoom = mesure }
        }
        return max(1, (densite * zoom * 4).rounded() / 4)
    }
}

/// Une vue SwiftUI photographiée ou mesurée, pour la poser comme image sur une couche.
@MainActor
enum PhotoVue {
    /// Une image et sa taille en POINTS (pixels / échelle).
    struct Photo {
        let image: CGImage
        let taille: CGSize
    }

    /// Photographie `vue` à `echelle` pixels par point, fond transparent. Une fois par texte, jamais par image.
    static func photographier<V: View>(_ vue: V, echelle: CGFloat) -> Photo? {
        let rendu = ImageRenderer(content: vue)
        rendu.scale = echelle
        rendu.isOpaque = false
        guard let image = rendu.cgImage else { return nil }
        return Photo(image: image, taille: CGSize(width: CGFloat(image.width) / echelle,
                                                  height: CGFloat(image.height) / echelle))
    }

    private static let hote = NSHostingView(rootView: AnyView(EmptyView()))

    /// La taille que SwiftUI donne à `vue` (fractionnaire, sans rastériser quoi que ce soit). Un seul hôte réutilisé :
    /// mesurer soixante lignes de paroles n'en monte pas soixante.
    static func mesurer<V: View>(_ vue: V) -> CGSize {
        hote.rootView = AnyView(vue)
        return hote.fittingSize
    }
}
