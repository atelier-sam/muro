import SwiftUI
import AppKit
import QuartzCore

// Le MORPH de la carte plein cadre, par INSTANTANÉ Core Animation (chantier « Animations de base », phase C).
//
// POURQUOI cet instantané (16/11 : « le contenu grandit avec la carte », et la personne propose de passer par la carte
// graphique) : le spike du 15/11 a mesuré qu'un contenu SwiftUI mis à l'échelle à chaque image rastérise ses glyphes
// à ~100 tailles qui restent en cache (109 / 63 / 5 Mo de fuite en 30 cycles) ; ne grandir que le cadre était plat mais
// laissait le texte en fondu. Ici le texte est rastérisé UNE fois par geste, à sa taille FINALE, puis c'est le serveur de
// rendu qui met un bitmap à l'échelle, sans que l'app redessine quoi que ce soit.
//
// Le déroulé d'une OUVERTURE (tout dans le même tour de boucle : la personne ne voit jamais la carte à plein cadre) :
//   1. `Presentation` monte la carte vivante (à sa taille finale, comme n'importe quelle carte) ;
//   2. la carte est photographiée par AppKit (`cacheDisplay` de l'hôte, sur le cadre du canevas : TextField, ProgressView,
//      DragScroll, tout ce qu'un `ImageRenderer` ne dessine pas), le MUR dessous retiré du dessin le temps de la photo
//      (`murMasque` : la carte le couvre, et `cacheDisplay` rend en logiciel ses flous et ses ombres, ~220 ms), puis la
//      carte est MASQUÉE (`carteMasquee`, observé par la racine) ;
//   3. une couche porte l'instantané à la place de la source et un ressort Core Animation la mène au plein cadre
//      (cadre, coins, échelle du contenu). Le cadre est OPAQUE (fond de la carte) de bout en bout : le mur n'y transparaît
//      jamais ; le contenu monte DANS le cadre sur le premier tiers de la course, et une ombre à `shadowPath` détache le
//      cadre du mur pendant le vol seulement ;
//   4. à la fin la carte vivante est démasquée SOUS la couche, qui s'efface (un fondu court cache ce qui aurait bougé
//      entre l'instantané et la carte vivante), puis est retirée : l'image est libérée.
// La FERMETURE joue la même chose à l'envers, avec l'instantané de la carte telle qu'elle est À CET INSTANT et la
// position COURANTE de sa source (registre `RegistreSources`) ; sans source, la carte remonte et se fond.
//
// RIEN de permanent : une seule couche à la fois, ajoutée au geste et retirée à sa fin ; aucune minuterie, aucun
// `CADisplayLink` ; l'instantané n'est jamais gardé (le tenir en cache ferait de lui la fuite qu'on évite).
//
// « Réduire les animations » : forme `fondu` (jeton `dureeReduite`), jamais de déplacement ni d'échelle.
// Fenêtre cachée ou instantané impossible : le morph s'efface, la carte apparaît ou disparaît sec (le coordinateur
// reste cohérent, rien n'attend un achèvement qui ne viendrait pas).

/// La couche qui porte le morph : une vue transparente par-dessus l'hôte, qui ne prend jamais un clic.
final class CoucheMorphVue: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

/// Donne au morph une vue DE la fenêtre du mur (son contenu est l'hôte à photographier).
struct SondeHote: NSViewRepresentable {
    let morph: MorphInstantane

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        morph.sonde = v
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) { morph.sonde = nsView }
}

@MainActor @Observable
final class MorphInstantane: PiloteMorph {

    /// La carte vivante est-elle cachée SOUS la couche ? (La racine la rend transparente et intouchable.)
    private(set) var carteMasquee = false

    /// Le mur est-il retiré du dessin ? Vrai pendant la seule photo de la carte (le mur dessous ne s'y voit pas et
    /// coûterait plus de 200 ms à rendre) ; jamais à la fin d'un tour de boucle.
    private(set) var murMasque = false

    /// Une vue de la fenêtre du mur : `window.contentView` est l'hôte à photographier.
    @ObservationIgnored weak var sonde: NSView?
    /// Le cadre du canevas dans l'hôte (`onGeometryChange(.global)`), MESURÉ : jamais déduit de la taille de la fenêtre.
    @ObservationIgnored var cadreCanevas: CGRect = .zero
    /// La taille logique de ce canevas (`PlanCanevas`), mesurée avec son cadre.
    @ObservationIgnored var tailleCanevas = RepereCanevas.mur
    /// D'où part la carte : le cadre COURANT d'une source (le registre).
    @ObservationIgnored var cadreDeSource: (SourceId) -> CadreSource? = { _ in nil }
    /// La fenêtre se voit-elle ? Une fenêtre masquée ou cachée par une autre n'a rien à animer : la carte s'ouvre sans
    /// couche (le morph ne rend jamais pour personne). Les bancs, dont la fenêtre est à 2 % d'opacité (macOS la déclare
    /// alors « occultée »), en posent une autre définition : jamais l'app.
    @ObservationIgnored var fenetreVisible: (NSWindow) -> Bool = { $0.isVisible && $0.occlusionState.contains(.visible) }

    // Relevés pour les bancs (jamais lus par l'app).
    /// Durée du dernier instantané (mise en page de la carte + `cacheDisplay`), en millisecondes.
    @ObservationIgnored private(set) var dernierInstantaneMs: Double = 0
    /// Taille en octets du dernier instantané.
    @ObservationIgnored private(set) var dernierInstantaneOctets: Int = 0
    /// Où est passé le temps du dernier instantané : la photo elle-même (`cacheDisplay`, qui met aussi la carte en page),
    /// puis le masquage de la carte vivante et la mise à jour forcée qui le prend en compte.
    @ObservationIgnored private(set) var dernierePhotoMs: Double = 0
    @ObservationIgnored private(set) var dernierMasquageMs: Double = 0
    /// Nombre de morphs joués jusqu'au bout.
    @ObservationIgnored private(set) var morphsAchieves = 0
    /// Où la couche en était quand le dernier morph a fini : une fermeture doit finir SUR la source (cadre, coins) et
    /// transparente avant que la carte soit démontée ; une ouverture, au plein cadre.
    @ObservationIgnored private(set) var etatALaFin: EtatMorph?
    /// Ce que la couche montre MAINTENANT (nil sans couche) : les captures et les tests le lisent.
    var etatDeLaCouche: EtatMorph? { vol.map(etatCourant) }
    /// L'instantané du vol en cours, tel que la couche le porte (nil sans couche) : les captures le composent à la main.
    var instantaneCourant: CGImage? { vol?.image }
    /// Les couches du vol en cours, pour les tests (nil sans couche) : jamais lues par l'app.
    var coucheOmbre: CALayer? { vol?.ombre }
    var coucheCadre: CALayer? { vol?.conteneur }
    var coucheContenu: CALayer? { vol?.contenu }

    /// Le vol en cours : une seule couche à la fois.
    @ObservationIgnored private var vol: Vol?
    /// Numéro du dernier départ : l'achèvement d'un vol repris ne compte plus.
    @ObservationIgnored private var jeton = 0

    private final class Vol {
        let vue: CoucheMorphVue
        /// L'ombre portée : une couche À PART, sous le cadre. Le conteneur rogne ses coins (`masksToBounds`), et une
        /// couche qui rogne rogne aussi sa propre ombre ; celle-ci porte un `shadowPath` (pas d'ombre déduite de l'alpha,
        /// qui demanderait une passe hors écran à chaque image).
        let ombre = CALayer()
        /// Le cadre qui voyage : opaque (fond de la carte), il rogne ses coins et son contenu.
        let conteneur = CALayer()
        /// L'instantané, qui monte dans le cadre sur le premier tiers.
        let contenu = CALayer()
        /// Le jeu de couleurs de l'ombre (plus dense en thème sombre, où un noir sur un fond presque noir ne se voit pas).
        var opaciteOmbreMax: Float = Float(MorphGeometrie.ombreOpaciteClair)
        /// Seul le morph de CADRE a une ombre : la remontée et le fondu n'ont pas de cadre à détacher du mur, et la couche
        /// d'ombre (au fond plein, voir `creerVol`) y resterait visible sous un cadre qui se fond.
        var ombreActive = false
        /// Le filet clair du thème sombre (nil en clair : l'ombre y suffit). Sa couleur est celle d'un jeton de la
        /// `Palette`, son opacité suit celle de l'ombre : nulle à la source et au plein cadre.
        var couleurFilet: NSColor?
        let repere: RepereCanevas
        /// L'instantané : tenu par `contenu.contents`, libéré avec la couche.
        var image: CGImage?
        /// La couche s'efface sur la carte vivante : plus de reprise possible, il faut un instantané neuf.
        var enRemise = false

        init(vue: CoucheMorphVue, repere: RepereCanevas) {
            self.vue = vue
            self.repere = repere
        }
    }

    /// Une couche existe-t-elle ? (Tests : rien ne survit à un morph fini.)
    var couchePresente: Bool { vol != nil }

    init() {}

    // MARK: Jouer

    func jouer(forme: FormePresentation, sens: SensMorph, source: SourceCarte,
               achevement: @escaping @MainActor () -> Void) {
        jeton += 1
        let ce = jeton

        guard let hote = hoteVisible() else {
            sansCouche(achevement)
            return
        }
        let repere = RepereCanevas(cadre: cadreCanevas, canevas: tailleCanevas)

        // Une couche déjà là qui s'efface sur la carte vivante n'est plus un instantané fidèle : on la retire et on en
        // reprend un (une fermeture juste après la fin d'une ouverture).
        if let v = vol, v.enRemise { retirer() }

        let formeReelle = formeEffective(forme, source: source)
        if vol == nil {
            guard let v = creerVol(hote: hote, repere: repere) else {
                sansCouche(achevement)
                return
            }
            vol = v
            let (depart, arrivee) = extremites(formeReelle, source: source, repere: repere)
            poser(sens == .ouverture ? depart : arrivee, sur: v)
        }
        guard let v = vol else { return }

        let (depart, arrivee) = extremites(formeReelle, source: source, repere: v.repere)
        animer(v, forme: formeReelle, sens: sens, depart: depart, arrivee: arrivee) { [weak self] in
            guard let self, self.jeton == ce, let courant = self.vol, courant === v else { return }
            self.fin(sens: sens, forme: formeReelle, vol: v, achevement: achevement)
        }
    }

    /// Pose la couche à la progression `t` du morph `cadre`, SANS l'animer ni attendre rien : les captures (0 / 0,5 / 1).
    /// La carte vivante reste masquée jusqu'à `arreter()`.
    func figer(progression t: Double, source: SourceCarte, forme: FormePresentation = .cadre) {
        guard let hote = hoteVisible() else { return }
        let repere = RepereCanevas(cadre: cadreCanevas, canevas: tailleCanevas)
        if vol == nil {
            guard let v = creerVol(hote: hote, repere: repere) else { return }
            vol = v
        }
        guard let v = vol else { return }
        let formeReelle = formeEffective(forme, source: source)
        v.ombreActive = formeReelle == .cadre
        let (depart, arrivee) = extremites(formeReelle, source: source, repere: v.repere)
        let etat: EtatMorph
        switch formeReelle {
        case .cadre:
            let plein = v.repere.versFenetre(v.repere.plein)
            guard let cs = cadreDeSource(source.origine.id) else { return }
            etat = MorphGeometrie.etat(progression: t, depart: v.repere.versFenetre(cs.cadre), arrivee: plein,
                                       rayonDepart: v.repere.versFenetre(cs.rayonEffectif))
        case .remontee:
            etat = MorphGeometrie.etatSimple(progression: t, depart: depart, arrivee: arrivee,
                                             partOpacite: MorphGeometrie.partFonduRemontee)
        case .fondu:
            etat = MorphGeometrie.etatSimple(progression: t, depart: depart, arrivee: arrivee, partOpacite: 1)
        }
        poser(etat, sur: v)
    }

    /// Retire la couche et rend la carte vivante : fin de geste, ou démontage (tests, captures).
    func arreter() {
        jeton += 1
        retirer()
        carteMasquee = false
        murMasque = false
    }

    // MARK: Étapes

    /// Fin d'un vol. L'ouverture démasque la carte SOUS la couche et l'efface ; la fermeture au cadre laisse le coordinateur
    /// démonter la carte (progression 0 : rien ne saute) et efface la couche en fondu court sur la tuile vivante ; la
    /// remontée et le fondu, déjà transparents, retirent la couche aussitôt.
    private func fin(sens: SensMorph, forme: FormePresentation, vol v: Vol, achevement: @escaping @MainActor () -> Void) {
        morphsAchieves += 1
        etatALaFin = etatCourant(v)
        switch sens {
        case .ouverture:
            carteMasquee = false
            v.enRemise = true
            effacer(v, duree: Self.dureeEffacement)
            achevement()
        case .fermeture where forme == .cadre:
            // Le cadre est revenu sur la tuile : un fond plein de la couleur de la carte, qui la recouvre. Le retirer d'un
            // coup ferait revenir le contenu de la tuile d'un coup ; la couche s'efface donc en fondu court (`fonduCourt`)
            // et la tuile vivante revient dessous. Marquée « en remise » AVANT l'achèvement : une ouverture mise en attente
            // (lancée par l'achèvement) retire cette couche et prend SON instantané, jamais celui-ci.
            v.enRemise = true
            achevement()
            if vol === v {
                carteMasquee = false
                effacer(v, duree: Self.dureeFonduTuile)
            }
        case .fermeture:
            // Remontée ou fondu : la couche est déjà transparente (son retrait ne se voit pas) et part AVANT l'achèvement :
            // celui-ci peut rouvrir une autre carte, qui doit prendre SON instantané et non reprendre la couche de
            // l'ancienne. La carte reste masquée tant que le coordinateur ne l'a pas démontée : jamais une image de la
            // carte pleine page entre la couche et son retrait.
            retirer()
            achevement()
            if vol == nil { carteMasquee = false }
        }
    }

    /// Ni fenêtre visible ni instantané : la carte apparaît ou disparaît sec, le coordinateur est averti au tour suivant
    /// (jamais pendant l'appel : il n'a pas fini de poser son état).
    private func sansCouche(_ achevement: @escaping @MainActor () -> Void) {
        retirer()
        carteMasquee = false
        DispatchQueue.main.async { MainActor.assumeIsolated { achevement() } }
    }

    private func hoteVisible() -> NSView? {
        guard let fenetre = sonde?.window, fenetreVisible(fenetre),
              let hote = fenetre.contentView, cadreCanevas.width > 1, cadreCanevas.height > 1,
              hote.bounds.contains(cadreCanevas.insetBy(dx: 0.5, dy: 0.5))
        else { return nil }
        return hote
    }

    /// Une source dont le cadre n'est pas mesuré n'a rien à quoi se relier : la carte remonte et se fond.
    private func formeEffective(_ forme: FormePresentation, source: SourceCarte) -> FormePresentation {
        forme == .cadre && cadreDeSource(source.origine.id) == nil ? .remontee : forme
    }

    // MARK: Instantané

    /// Photographie la carte vivante, à sa taille finale, puis la masque. Le tout dans le même tour de boucle : SwiftUI
    /// met sa vue à jour pendant `cacheDisplay` (mesuré), la personne ne voit jamais la carte à plein cadre.
    private func creerVol(hote: NSView, repere: RepereCanevas) -> Vol? {
        let debut = CACurrentMediaTime()
        carteMasquee = false
        // Le mur dessous n'est pas dans la photo : la carte plein cadre le couvre, et `cacheDisplay` rend en logiciel tout
        // ce que l'hôte peint (flous, ombres, dégradés : ~220 ms mesurés pour le mur, ~1 ms pour la carte seule). Il est
        // retiré du dessin le temps de la photo, dans le même tour de boucle : la personne ne le voit jamais absent.
        murMasque = true
        forcerMiseAJour(hote)
        let rep: NSBitmapImageRep
        let image: CGImage
        // La carte seule : sur un écran très large, les cartes à sa droite ne sont pas dans la photo.
        let zone = repere.versFenetre(repere.plein)
        if let r = hote.bitmapImageRepForCachingDisplay(in: zone) {
            hote.cacheDisplay(in: zone, to: r)
            rep = r
        } else {
            murMasque = false
            return nil
        }
        guard let i = rep.cgImage else { murMasque = false; return nil }
        image = i
        let apresPhoto = CACurrentMediaTime()
        murMasque = false
        carteMasquee = true
        // SwiftUI traite aussi le masquage tout de suite : un tour de boucle de plus laisserait passer UNE image de la carte
        // à plein cadre sous la couche. Une `cacheDisplay` d'un point suffit à vider la mise à jour en attente.
        forcerMiseAJour(hote)
        let fini = CACurrentMediaTime()
        dernierInstantaneMs = (fini - debut) * 1000
        dernierePhotoMs = (apresPhoto - debut) * 1000
        dernierMasquageMs = (fini - apresPhoto) * 1000
        dernierInstantaneOctets = rep.bytesPerRow * rep.pixelsHigh

        // Au-dessus de l'hôte, dans leur superviseur COMMUN (le cadre de la fenêtre) : AppKit refuse une sous-vue d'une
        // `NSHostingView` (« may result in a broken view hierarchy », et chaque ajout coûte un diagnostic d'exécution).
        guard let parent = hote.superview else { return nil }
        let vue = CoucheMorphVue(frame: hote.frame)
        vue.autoresizingMask = [.width, .height]
        vue.wantsLayer = true
        let racine = CALayer()
        racine.isGeometryFlipped = true
        vue.layer = racine
        let v = Vol(vue: vue, repere: repere)
        v.image = image
        v.conteneur.masksToBounds = true
        v.conteneur.anchorPoint = .zero
        // Le FOND de la carte, lu sur l'instantané lui-même (un pixel de l'angle, hors de tout contenu) : le cadre est
        // opaque de la première à la dernière image, le mur ne s'y voit jamais.
        let fond = rep.colorAt(x: min(2, rep.pixelsWide - 1), y: min(2, rep.pixelsHigh - 1))?.usingColorSpace(.sRGB)
        let couleurFond = fond?.cgColor ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        v.conteneur.backgroundColor = couleurFond
        // La couche d'ombre a le MÊME fond, sous le cadre (rien n'en dépasse : même forme, même ressort) : une couche sans
        // contenu n'est pas dessinée par le rendu logiciel (`cacheDisplay`, les captures et les tests), et l'ombre à
        // `shadowPath` n'y apparaissait pas.
        v.ombre.backgroundColor = couleurFond
        if let f = fond {
            let luminance = 0.2126 * f.redComponent + 0.7152 * f.greenComponent + 0.0722 * f.blueComponent
            if luminance < 0.35 {
                v.opaciteOmbreMax = Float(MorphGeometrie.ombreOpaciteSombre)
                // En sombre, la carte et le mur ne diffèrent que de 5 à 9 niveaux : une ombre noire n'y dit rien. Un filet
                // clair d'un point, pris au texte de la palette sombre (jamais un littéral), détache le cadre.
                v.couleurFilet = NSColor(Palette.night.text).usingColorSpace(.sRGB)
            }
        }
        let e = repere.echelle
        v.ombre.anchorPoint = .zero
        v.ombre.shadowColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        v.ombre.shadowOpacity = 0
        v.ombre.shadowRadius = MorphGeometrie.ombreFlou * e
        // Le repère de la racine est retourné (y vers le bas) : un décalage positif descend l'ombre.
        v.ombre.shadowOffset = CGSize(width: 0, height: MorphGeometrie.ombreDecalage * e)
        v.contenu.anchorPoint = .zero
        v.contenu.contents = image
        v.contenu.contentsGravity = .resize
        v.contenu.contentsScale = CGFloat(rep.pixelsWide) / max(1, zone.width)
        // Un bitmap réduit à 30 % sans mipmaps scintille ; la fenêtre de la carte, elle, n'est jamais agrandie.
        v.contenu.minificationFilter = .trilinear
        v.contenu.magnificationFilter = .linear
        v.conteneur.addSublayer(v.contenu)
        racine.addSublayer(v.ombre)
        racine.addSublayer(v.conteneur)
        parent.addSubview(vue, positioned: .above, relativeTo: hote)
        return v
    }

    private func forcerMiseAJour(_ hote: NSView) {
        guard let petite = hote.bitmapImageRepForCachingDisplay(in: NSRect(x: 0, y: 0, width: 1, height: 1)) else { return }
        hote.cacheDisplay(in: NSRect(x: 0, y: 0, width: 1, height: 1), to: petite)
    }

    private func retirer() {
        guard let v = vol else { return }
        v.contenu.contents = nil
        v.image = nil
        v.conteneur.removeAllAnimations()
        v.contenu.removeAllAnimations()
        v.ombre.removeAllAnimations()
        v.ombre.shadowPath = nil
        v.ombre.removeFromSuperlayer()
        v.conteneur.removeFromSuperlayer()
        v.vue.layer = nil
        v.vue.removeFromSuperview()
        vol = nil
    }

    // MARK: Géométrie

    /// Les deux bouts du voyage, dans le repère de la fenêtre.
    private func extremites(_ forme: FormePresentation, source: SourceCarte, repere: RepereCanevas) -> (EtatMorph, EtatMorph) {
        let plein = repere.versFenetre(repere.plein)
        let arrivee = EtatMorph(cadre: plein, rayon: 0, echelleContenu: 1, opacite: 1)
        switch forme {
        case .cadre:
            if let cs = cadreDeSource(source.origine.id) {
                let depart = MorphGeometrie.etat(progression: 0, depart: repere.versFenetre(cs.cadre), arrivee: plein,
                                                 rayonDepart: repere.versFenetre(cs.rayonEffectif))
                return (depart, arrivee)
            }
            return extremites(.remontee, source: source, repere: repere)
        case .remontee:
            var depart = arrivee
            depart.cadre.origin.y += repere.versFenetre(CGFloat(Mouvement.decalageRemontee))
            depart.opacite = 0
            return (depart, arrivee)
        case .fondu:
            var depart = arrivee
            depart.opacite = 0
            return (depart, arrivee)
        }
    }

    /// Applique un état SANS animation.
    private func poser(_ e: EtatMorph, sur v: Vol) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        v.conteneur.position = e.cadre.origin
        v.conteneur.bounds = CGRect(origin: .zero, size: e.cadre.size)
        v.conteneur.cornerRadius = e.rayon
        v.conteneur.opacity = Float(e.opacite)
        v.contenu.opacity = Float(e.fonduContenu)
        v.contenu.position = .zero
        v.contenu.bounds = CGRect(origin: .zero, size: v.repere.versFenetre(v.repere.plein).size)
        v.contenu.transform = CATransform3DMakeScale(e.echelleContenu, e.echelleContenu, 1)
        v.ombre.isHidden = !v.ombreActive
        v.ombre.position = e.cadre.origin
        v.ombre.bounds = CGRect(origin: .zero, size: e.cadre.size)
        v.ombre.cornerRadius = e.rayon
        v.ombre.shadowPath = Self.cheminOmbre(taille: e.cadre.size, rayon: e.rayon)
        v.ombre.shadowOpacity = Float(e.ombre) * v.opaciteOmbreMax
        if let filet = v.couleurFilet, v.ombreActive {
            v.conteneur.borderWidth = MorphGeometrie.filetEpaisseur
            v.conteneur.borderColor = Self.couleurFilet(filet, intensite: e.ombre)
        } else {
            v.conteneur.borderWidth = 0
        }
        CATransaction.commit()
    }

    /// La couleur du filet à l'intensité `intensite` (0…1 : celle de l'ombre) : la couleur du jeton, son opacité maximale
    /// (`MorphGeometrie.filetOpacite`) multipliée.
    static func couleurFilet(_ base: NSColor, intensite: Double) -> CGColor {
        base.withAlphaComponent(CGFloat(MorphGeometrie.filetOpacite * min(1, max(0, intensite)))).cgColor
    }

    /// Le chemin de l'ombre : le cadre arrondi, en repère de la couche. Le rayon ne tombe jamais à 0 (un rectangle pur n'a
    /// pas la structure d'un rectangle arrondi, et Core Animation n'interpole que deux chemins de même structure).
    static func cheminOmbre(taille: CGSize, rayon: CGFloat) -> CGPath {
        let r = min(max(rayon, 0.5), min(taille.width, taille.height) / 2)
        return CGPath(roundedRect: CGRect(origin: .zero, size: taille), cornerWidth: r, cornerHeight: r, transform: nil)
    }

    // MARK: Animation

    /// Les valeurs que la couche montre MAINTENANT (le vol repris part de là), ou celles du modèle si rien ne vole.
    private func etatCourant(_ v: Vol) -> EtatMorph {
        let c = v.conteneur.presentation() ?? v.conteneur
        let k = v.contenu.presentation() ?? v.contenu
        let echelle = (k.value(forKeyPath: "transform.scale") as? CGFloat) ?? 1
        let o = v.ombre.presentation() ?? v.ombre
        return EtatMorph(cadre: CGRect(origin: c.position, size: c.bounds.size), rayon: c.cornerRadius,
                         echelleContenu: echelle, opacite: Double(c.opacity), fonduContenu: Double(k.opacity),
                         ombre: v.opaciteOmbreMax > 0 ? Double(o.shadowOpacity / v.opaciteOmbreMax) : 0)
    }

    private func animer(_ v: Vol, forme: FormePresentation, sens: SensMorph, depart: EtatMorph, arrivee: EtatMorph,
                        fini: @escaping @MainActor () -> Void) {
        var de = etatCourant(v)
        var vers = sens == .ouverture ? arrivee : depart
        let ressort = RessortCA.carte
        let duree: CFTimeInterval
        switch forme {
        case .cadre, .remontee: duree = Self.dureeRessort
        case .fondu: duree = Mouvement.dureeReduite
        }
        // Une fermeture « fondu » se fait sur place : seule l'opacité s'en va.
        if forme == .fondu, sens == .fermeture { vers.cadre = de.cadre; vers.rayon = de.rayon; vers.echelleContenu = de.echelleContenu }
        // Réduire basculé EN COURS D'OUVERTURE (le ressort a déjà fait une part du chemin) : la couche SAUTE au plein cadre,
        // là où une ouverture née sous Réduire commence, et ne fait que s'y fondre. Jamais un cadre qui finit de grandir,
        // même en 0,15 s : ce serait un mouvement de plus (PLAN v2 : « sans déplacement ni échelle »).
        if forme == .fondu, sens == .ouverture { de.cadre = vers.cadre; de.rayon = vers.rayon; de.echelleContenu = vers.echelleContenu }

        // Les valeurs finales sont posées d'abord (sans animation) : la couche reste là où le ressort la laisse.
        v.ombreActive = forme == .cadre
        poser(vers, sur: v)
        // Un vol de CADRE repris en fondu (Réduire basculé en route) laisse ses animations propres au cadre (le contenu qui
        // monte, l'ombre, le filet) : elles ne servent plus à rien, et le contenu en route resterait translucide.
        if forme != .cadre {
            v.contenu.removeAnimation(forKey: "morph.fondu")
            v.ombre.removeAllAnimations()
            v.conteneur.removeAnimation(forKey: "morph.filet")
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { fini() } }
        switch forme {
        case .cadre, .remontee:
            v.conteneur.add(ressortCA("position", de: NSValue(point: de.cadre.origin), vers: NSValue(point: vers.cadre.origin),
                                      ressort: ressort, duree: duree), forKey: "morph.position")
            v.conteneur.add(ressortCA("bounds", de: NSValue(rect: CGRect(origin: .zero, size: de.cadre.size)),
                                      vers: NSValue(rect: CGRect(origin: .zero, size: vers.cadre.size)),
                                      ressort: ressort, duree: duree), forKey: "morph.bounds")
            v.conteneur.add(ressortCA("cornerRadius", de: de.rayon as NSNumber, vers: vers.rayon as NSNumber,
                                      ressort: ressort, duree: duree), forKey: "morph.rayon")
            v.contenu.add(ressortCA("transform.scale", de: de.echelleContenu as NSNumber, vers: vers.echelleContenu as NSNumber,
                                    ressort: ressort, duree: duree), forKey: "morph.echelle")
        case .fondu:
            for (chemin, a, b, cle) in [
                ("position", NSValue(point: de.cadre.origin), NSValue(point: vers.cadre.origin), "morph.position"),
                ("bounds", NSValue(rect: CGRect(origin: .zero, size: de.cadre.size)),
                 NSValue(rect: CGRect(origin: .zero, size: vers.cadre.size)), "morph.bounds"),
            ] as [(String, NSValue, NSValue, String)] {
                v.conteneur.add(fonduCA(chemin, de: a, vers: b, duree: duree), forKey: cle)
            }
            v.conteneur.add(fonduCA("cornerRadius", de: de.rayon as NSNumber, vers: vers.rayon as NSNumber, duree: duree),
                            forKey: "morph.rayon")
            v.contenu.add(fonduCA("transform.scale", de: de.echelleContenu as NSNumber,
                                  vers: vers.echelleContenu as NSNumber, duree: duree), forKey: "morph.echelle")
        }
        if forme == .cadre {
            // Le cadre reste OPAQUE de bout en bout : seuls le contenu (qui monte dans le cadre) et l'ombre bougent, tous
            // deux comme des fonctions de la PROGRESSION du cadre (les mêmes que `MorphGeometrie.etat`, donc que les
            // captures), échantillonnées sur le ressort.
            let p0 = MorphGeometrie.progression(cadre: de.cadre, depart: depart.cadre, arrivee: arrivee.cadre)
            let p1: Double = sens == .ouverture ? 1 : 0
            v.ombre.add(ressortCA("position", de: NSValue(point: de.cadre.origin), vers: NSValue(point: vers.cadre.origin),
                                  ressort: ressort, duree: duree), forKey: "morph.position")
            v.ombre.add(ressortCA("bounds", de: NSValue(rect: CGRect(origin: .zero, size: de.cadre.size)),
                                  vers: NSValue(rect: CGRect(origin: .zero, size: vers.cadre.size)),
                                  ressort: ressort, duree: duree), forKey: "morph.bounds")
            v.ombre.add(ressortCA("cornerRadius", de: de.rayon as NSNumber, vers: vers.rayon as NSNumber,
                                  ressort: ressort, duree: duree), forKey: "morph.rayon")
            v.ombre.add(ressortCA("shadowPath", de: Self.cheminOmbre(taille: de.cadre.size, rayon: de.rayon) as Any,
                                  vers: Self.cheminOmbre(taille: vers.cadre.size, rayon: vers.rayon) as Any,
                                  ressort: ressort, duree: duree), forKey: "morph.chemin")
            v.contenu.add(imagesCles("opacity", ressort: ressort, duree: duree, p0: p0, p1: p1,
                                     valeur: { Float(MorphGeometrie.fonduContenu(progression: $0)) }),
                          forKey: "morph.fondu")
            let maxOmbre = v.opaciteOmbreMax
            v.ombre.add(imagesCles("shadowOpacity", ressort: ressort, duree: duree, p0: p0, p1: p1,
                                   valeur: { Float(MorphGeometrie.ombre(progression: $0)) * maxOmbre }),
                        forKey: "morph.ombre")
            if let filet = v.couleurFilet {
                v.conteneur.add(imagesClesCouleur("borderColor", ressort: ressort, duree: duree, p0: p0, p1: p1) {
                    Self.couleurFilet(filet, intensite: MorphGeometrie.ombre(progression: $0))
                }, forKey: "morph.filet")
            }
        } else {
            v.conteneur.add(opaciteCA(de: de.opacite, vers: vers.opacite, forme: forme, sens: sens, duree: duree,
                                      couche: v.conteneur),
                            forKey: "morph.opacite")
        }
        CATransaction.commit()
    }

    /// Une propriété qui suit la progression du cadre : des images clés LINÉAIRES prises sur le ressort lui-même.
    private func imagesCles(_ chemin: String, ressort: RessortCA, duree: CFTimeInterval, p0: Double, p1: Double,
                            valeur: (Double) -> Float) -> CAKeyframeAnimation {
        let s = MorphGeometrie.echantillons(ressort: ressort, duree: duree, de: p0, vers: p1) { Double(valeur($0)) }
        let a = CAKeyframeAnimation(keyPath: chemin)
        a.values = s.valeurs.map { Float($0) as NSNumber }
        a.keyTimes = s.instants.map { $0 as NSNumber }
        a.calculationMode = .linear
        a.duration = duree
        return a
    }

    /// Idem pour une couleur (le filet) : des images clés linéaires de `CGColor` sur le ressort, `valeur` rendant la couleur
    /// à une progression donnée.
    private func imagesClesCouleur(_ chemin: String, ressort: RessortCA, duree: CFTimeInterval, p0: Double, p1: Double,
                                   valeur: (Double) -> CGColor) -> CAKeyframeAnimation {
        let s = MorphGeometrie.echantillons(ressort: ressort, duree: duree, de: p0, vers: p1) { $0 }
        let a = CAKeyframeAnimation(keyPath: chemin)
        a.values = s.valeurs.map { valeur($0) }
        a.keyTimes = s.instants.map { $0 as NSNumber }
        a.calculationMode = .linear
        a.duration = duree
        return a
    }

    /// Le ressort d'une propriété, avec les nombres du jeton `.carte`.
    private func ressortCA(_ chemin: String, de: Any, vers: Any, ressort: RessortCA, duree: CFTimeInterval) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: chemin)
        a.mass = ressort.masse
        a.stiffness = ressort.raideur
        a.damping = ressort.amortissement
        a.initialVelocity = 0
        a.fromValue = de
        a.toValue = vers
        a.duration = duree
        return a
    }

    private func fonduCA(_ chemin: String, de: Any, vers: Any, duree: CFTimeInterval) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: chemin)
        a.fromValue = de
        a.toValue = vers
        a.duration = duree
        return a
    }

    /// L'opacité : la tuile se fond dans la carte sur le premier tiers de l'ouverture, la carte se fond dans la tuile sur
    /// le dernier tiers de la fermeture ; ailleurs, un fondu simple.
    private func opaciteCA(de: Double, vers: Double, forme: FormePresentation, sens: SensMorph,
                           duree: CFTimeInterval, couche: CALayer?) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = Float(de)
        a.toValue = Float(vers)
        a.fillMode = .backwards
        switch forme {
        case .cadre:
            // Fondu LINÉAIRE (aucune courbe nommée, la garde du mouvement les refuse hors `Mouvement`) : sur un tiers de
            // ressort, la courbe de l'échelle porte déjà le geste, le fondu n'a pas à en rajouter une.
            let part = duree * MorphGeometrie.partFondu
            a.duration = part
            // La carte reste opaque pendant les deux premiers tiers de la fermeture, puis se fond dans la tuile.
            if sens == .fermeture { a.beginTime = (couche?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()) + duree - part }
        case .remontee:
            a.duration = duree * MorphGeometrie.partFonduRemontee
        case .fondu:
            a.duration = duree
        }
        return a
    }

    /// La carte vivante est démasquée sous la couche : celle-ci s'efface, puis part avec son image.
    private func effacer(_ v: Vol, duree: CFTimeInterval) {
        // C'est la RACINE qui s'efface, pas le seul cadre : la couche d'ombre, dessous, a un fond plein (voir `creerVol`) et
        // resterait seule, opaque, sur la carte vivante pendant le fondu.
        guard let racine = v.vue.layer else { retirer(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                // Un autre vol a pu reprendre la main (une fermeture pendant l'effacement) : ne retirer QUE cette couche.
                if let self, let courant = self.vol, courant === v { self.retirer() }
            }
        }
        racine.opacity = 0
        racine.add(fonduCA("opacity", de: Float(1), vers: Float(0), duree: duree), forKey: "morph.efface")
        CATransaction.commit()
    }

    /// Le ressort du jeton `.carte`, jusqu'à ce que son écart devienne invisible (`RessortCA.dureeUtile`).
    static let dureeRessort: CFTimeInterval = RessortCA.carte.dureeUtile()
    /// Le fondu qui cache ce qui a pu bouger entre l'instantané et la carte vivante.
    static let dureeEffacement: CFTimeInterval = 0.12
    /// Le retour en fondu de la tuile vivante à la fin d'une fermeture : le jeton `fonduCourt` (0,2 s ; 0,15 s sous
    /// « Réduire », où la fermeture est déjà un fondu et ne passe pas par là).
    @MainActor static var dureeFonduTuile: CFTimeInterval { Mouvement.Jeton.fonduCourt.forme(reduit: Mouvement.preference.reduit).duree }
}
