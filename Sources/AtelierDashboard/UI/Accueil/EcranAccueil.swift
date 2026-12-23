import AppKit

// MARK: - Sur quel écran s'ouvre l'accueil (#72, A6) : PUR, testé (`AccueilTests`)
//
// L'accueil demande des permissions (position, calendrier) : macOS pose son invite AVEC la fenêtre qui demande, et le clavier
// (le champ ville) est devant l'écran du Mac, jamais devant la dalle du mur (5", vue de près, souvent en plein écran dans son
// propre Space). D'où : PAS `NSScreen.main` (l'écran de la fenêtre clé, au lancement souvent la dalle elle-même), mais le premier
// écran qui n'est PAS la dalle, dans l'ordre de `NSScreen.screens` (le premier porte la barre des menus). La dalle se reconnaît
// par la règle du mur (`EcranMural.choisir`), jamais une seconde règle. Le même schéma que la fenêtre de Réglages
// (`FenetreReglages.cadreSousLePointeur`) : la décision pure ici, le geste AppKit dans `FenetreAccueil`.
//
// ⚠ `GardeBancTests` compte chaque fichier qui appelle `EcranMural.choisir` : celui-ci y est inscrit, parce qu'il EXCLUT la
// dalle (il ne la choisit jamais pour une fenêtre), et l'ouverture de l'accueil lit `ModeBanc.actif`.

enum EcranAccueil {
    /// L'index de l'écran de l'accueil parmi `ecrans` (l'ordre de `NSScreen.screens`) : le premier qui n'est pas la dalle du mur ;
    /// la dalle seule : elle (aucun autre écran, la personne n'a que celui-là) ; aucun écran : nil (le système place la fenêtre).
    static func choisir(_ ecrans: [(nom: String, taille: CGSize)]) -> Int? {
        guard !ecrans.isEmpty else { return nil }
        let mural = EcranMural.choisir(ecrans)
        return ecrans.indices.first { $0 != mural } ?? ecrans.startIndex
    }

    /// Le cadre de la fenêtre : centré dans la zone VISIBLE de l'écran choisi (sous la barre des menus, à côté du Dock), réduit
    /// à cette zone si l'écran est plus petit que la fenêtre. Arrondi au point : pas de flou de demi-pixel.
    static func cadre(taille: CGSize, zoneVisible zone: NSRect) -> NSRect {
        let largeur = min(taille.width, zone.width), hauteur = min(taille.height, zone.height)
        return NSRect(x: (zone.midX - largeur / 2).rounded(), y: (zone.midY - hauteur / 2).rounded(),
                      width: largeur, height: hauteur)
    }

    /// Le cadre à la hauteur d'une autre étape (L5) : le BORD HAUT reste où il est (AppKit compte depuis le bas, l'origine
    /// descend quand la fenêtre grandit), la hauteur est bornée à la zone visible, et la fenêtre ne passe jamais sous son bas.
    static func cadreAHauteur(_ cadre: NSRect, hauteur: CGFloat, zoneVisible zone: NSRect?) -> NSRect {
        guard hauteur.isFinite, hauteur > 0 else { return cadre }
        let h = zone.map { min(hauteur, $0.height) } ?? hauteur
        var y = cadre.maxY - h
        if let zone { y = max(zone.minY, min(y, zone.maxY - h)) }
        return NSRect(x: cadre.minX, y: y.rounded(), width: cadre.width, height: h.rounded())
    }
}
