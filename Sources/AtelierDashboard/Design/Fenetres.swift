import AppKit

// La porte des FENÊTRES (chantier « Animations de base », phase D). Aucune fenêtre n'apparaît, ne revient devant ni ne change
// de cadre ailleurs que par ici : `GardeMouvementTests` refuse `NSWindow(`, `makeKeyAndOrderFront`, `orderOut` et `.setFrame(`
// hors de ce fichier et de `Mouvement.swift`.
//
// Ce que ces trois gestes font de l'animation : RIEN de plus que le système. L'ouverture et la fermeture d'une fenêtre titrée
// sont animées par AppKit (`animationBehavior = .default`), qui suit seul « Réduire les animations » ; l'audit (H1, H3) les
// a mesurées natives. Poser un `NSAnimationContext` par-dessus ferait deux animations sur la même fenêtre. Ce module garde
// donc DEUX promesses : un seul endroit où une fenêtre naît et se montre (la garde le prouve), et un cadre qui se pose en
// glissant quand la fenêtre est déjà visible, sauf sous « Réduire ».

@MainActor
enum Fenetres {

    /// Crée la fenêtre d'un contrôleur de vue. L'animation d'ouverture est celle du système.
    static func creer(contenu: NSViewController) -> NSWindow {
        NSWindow(contentViewController: contenu)
    }

    /// Une fenêtre sans bord pour DESSINER une vue (`CaptureBanc`, P4), jamais montrée : ni `montrer`, ni écran choisi, rien
    /// ne s'affiche et aucun écran ne s'allume. Elle naît ici comme les autres, la garde des fenêtres reste une seule porte.
    static func creerPourDessiner(_ vue: NSView) -> NSWindow {
        let fenetre = NSWindow(contentRect: vue.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        fenetre.appearance = vue.appearance
        fenetre.contentView = vue
        return fenetre
    }

    /// Montre une fenêtre de dessin pour la FILMER (`CaptureFilm`) : une fenêtre jamais montrée n'anime rien. Presque transparente,
    /// sans clic, derrière la main de la personne : elle ne prend ni l'écran ni le clavier.
    static func montrerPourFilmer(_ fenetre: NSWindow) {
        fenetre.alphaValue = 0.02
        fenetre.ignoresMouseEvents = true
        fenetre.orderFrontRegardless()
    }

    /// Montre la fenêtre (ouverture ou retour au premier plan) : animation du système.
    static func montrer(_ fenetre: NSWindow) {
        fenetre.makeKeyAndOrderFront(nil)
    }

    /// Montre la fenêtre du mur au lancement : devant les autres sur son écran, sans activer l'app ni prendre le clavier.
    static func montrerSansPrendreLaMain(_ fenetre: NSWindow) { fenetre.orderFrontRegardless() }

    /// Derrière toutes les autres : l'écran du mur vient de disparaître, le mur ne s'impose pas sur un autre.
    static func rangerDerriere(_ fenetre: NSWindow) { fenetre.orderBack(nil) }

    /// Pose le cadre de la fenêtre. Visible, elle GLISSE vers son cadre (animation de redimensionnement de la fenêtre, celle du
    /// système) ; pas encore visible, ou sous « Réduire les animations », elle y est posée d'un coup (rien à voir bouger).
    static func poser(_ fenetre: NSWindow, cadre: NSRect, reduit: Bool = Mouvement.preference.reduit) {
        let anime = animerLeCadre(visible: fenetre.isVisible, reduit: reduit)
        fenetre.setFrame(cadre, display: true, animate: anime)
    }

    /// La décision, PURE : on ne fait glisser que ce qu'on voit, et jamais sous « Réduire ».
    nonisolated static func animerLeCadre(visible: Bool, reduit: Bool) -> Bool {
        visible && !reduit
    }
}
