import AppKit

// Fermer une carte à la MOLETTE (17/12 : « revenir à la carte d'avant, juste en scrollant […] à un endroit où il
// n'y a pas de scroll »). Deux morceaux : `RetourVertical`, la décision (pure, aucune vue), et `ZonesDeMolette`, qui dit
// si quelque chose sous le pointeur garde la molette.

/// La décision, un événement vertical à la fois. Règles :
/// - un geste qui trouve, à un moment quelconque, de quoi défiler dans son sens est perdu pour le retour jusqu'à la fin :
///   une lecture qui arrive en bas ne sort pas de la carte, il faut un geste NEUF (et l'inertie n'en est jamais un) ;
/// - un retour par geste, à un seuil franc ;
/// - une molette de souris n'a pas de début de geste : un silence de `silence` secondes en ouvre un neuf.
struct RetourVertical {
    /// Trackpad : des points. Molette de souris : des crans (jamais sa valeur accélérée, qui sortirait d'un coup sec).
    static let seuilPoints: CGFloat = 120
    static let seuilCrans: CGFloat = 3
    static let silence: TimeInterval = 0.35

    struct Entree {
        var dy: CGFloat
        var precis: Bool
        /// Phases du trackpad. Sans phase (`avecPhase` faux) : une molette de souris.
        var debut = false
        var fin = false
        var avecPhase = true
        var inertie = false
        var instant: TimeInterval
        /// Le délai entre deux retours est écoulé.
        var delaiEcoule = true
    }

    enum Decision: Equatable {
        /// Rien à voir avec un retour : la carte ne bouge pas.
        case rien
        /// La carte suit le geste : part du seuil, signée (le sens de `dy`), entre -1 et 1.
        case suivre(CGFloat)
        /// Geste fini sans atteindre le seuil : la carte revient.
        case relacher
        case retour
    }

    private(set) var accum: CGFloat = 0
    private var bloque = false
    private var rendu = false
    private var dernier: TimeInterval?

    mutating func traiter(_ e: Entree, peutDefiler: (CGFloat) -> Bool) -> Decision {
        if e.inertie { return .rien }
        let neuf = e.debut || (!e.avecPhase && dernier.map { e.instant - $0 > Self.silence } ?? true)
        dernier = e.instant
        if neuf { accum = 0; bloque = false; rendu = false }
        if e.fin {
            let suivait = accum != 0
            accum = 0
            return suivait ? .relacher : .rien
        }
        guard e.dy != 0 else { return .rien }
        if !bloque, peutDefiler(e.dy) {
            bloque = true
            let suivait = accum != 0
            accum = 0
            return suivait ? .relacher : .rien
        }
        guard !bloque, !rendu else { return .rien }
        accum += e.precis ? e.dy : (e.dy > 0 ? 1 : -1)
        let seuil = e.precis ? Self.seuilPoints : Self.seuilCrans
        if abs(accum) >= seuil, e.delaiEcoule {
            accum = 0; rendu = true
            return .retour
        }
        return .suivre(max(-1, min(1, accum / seuil)))
    }
}

/// Ce qui, sous le pointeur, garde la molette pour soi.
enum ZonesDeMolette {
    /// Vrai si le geste (`dy`) a encore quelque chose à faire : une zone défilante qui peut avancer dans ce sens, ou un
    /// appareil en direct (vue web) à l'écran, qui garde la molette où que soit le pointeur.
    @MainActor static func occupee(fenetre: NSWindow?, point: NSPoint, dy: CGFloat) -> Bool {
        guard let contenu = fenetre?.contentView, let parent = contenu.superview else { return false }
        if vueWebPresente(contenu) { return true }
        var vue = contenu.hitTest(parent.convert(point, from: nil))
        while let v = vue {
            if let zone = v as? WheelNSView, zone.peutDefiler?(dy) == true { return true }
            if let zone = v as? NSScrollView, peutDefiler(zone, dy: dy) { return true }
            vue = v.superview
        }
        return false
    }

    /// Le bord d'un `NSScrollView` dans le sens du geste. `dy > 0` remonte vers le haut du contenu.
    @MainActor static func peutDefiler(_ zone: NSScrollView, dy: CGFloat) -> Bool {
        guard let document = zone.documentView else { return false }
        let visible = zone.contentView.bounds
        let cadre = document.frame
        guard cadre.height > visible.height + 1 else { return false }
        let versLeDebutDuDocument = zone.contentView.isFlipped ? dy > 0 : dy < 0
        return versLeDebutDuDocument ? visible.minY > cadre.minY + 0.5 : visible.maxY < cadre.maxY - 0.5
    }

    @MainActor private static func vueWebPresente(_ racine: NSView) -> Bool {
        // Par nom de classe : le cœur ne lie pas WebKit, seule une unité montre un appareil.
        guard let web = NSClassFromString("WKWebView") else { return false }
        func cherche(_ v: NSView) -> Bool {
            if v.isHidden { return false }
            if v.isKind(of: web), !v.visibleRect.isEmpty { return true }
            return v.subviews.contains(where: cherche)
        }
        return cherche(racine)
    }
}
