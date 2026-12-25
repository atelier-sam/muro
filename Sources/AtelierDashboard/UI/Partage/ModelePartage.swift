import AppKit
import ImageIO
import MonitorEngine
import Observation
import SwiftUI

// L'état d'UNE fenêtre « Partager mon mur ». Il naît avec elle : « Cacher ce qui est à moi » est allumé à chaque ouverture
// et ne s'écrit nulle part.

@MainActor
@Observable
final class ModelePartage {
    struct Choix: Hashable {
        var decor: DecorPartage
        var masque: Bool
        var nom: Bool
    }

    var choix: Choix
    private(set) var decors: [DecorPartage]
    /// Monte à chaque ouverture : la vue refait alors l'image, même si le choix n'a pas changé.
    private(set) var ouverture = 0
    private(set) var vignettes: [DecorPartage: CGImage] = [:]
    private(set) var copiee = false
    /// La dernière image faite, avec le choix qui l'a faite.
    private(set) var rendu: (choix: Choix, image: CGImage)?

    @ObservationIgnored private let instantane: () -> InstantaneMur
    /// Le mur redessiné, masqué et tel quel : changer de décor ne le redessine pas.
    @ObservationIgnored private var murs: [Bool: ComposeurPartage.Mur] = [:]
    @ObservationIgnored private var fonds: [DecorPartage: CGImage] = [:]
    @ObservationIgnored private var fichier: (choix: Choix, url: URL)?

    init(instantane: @escaping () -> InstantaneMur) {
        self.instantane = instantane
        let permis = DecorPartage.permis(mur: instantane().plan.canevas)
        decors = permis
        choix = Choix(decor: permis[0], masque: true, nom: true)
    }

    /// L'image qu'on a le droit de sortir : celle du choix affiché, jamais la précédente. Sans quoi, au moment où l'on
    /// rallume le masque, l'image encore à l'écran porterait les vraies données.
    var image: CGImage? { rendu.flatMap { $0.choix == choix ? $0.image : nil } }

    /// La fenêtre était restée ouverte et le menu la redemande : pour la personne c'est une ouverture, donc le masque est allumé et
    /// le mur est celui de maintenant. L'ancienne image s'en va tout de suite.
    func rouvrir() {
        ouverture += 1
        // Le mur a pu changer d'écran depuis : un bureau en 16:9 le déformerait.
        decors = DecorPartage.permis(mur: instantane().plan.canevas)
        choix.masque = true
        if !decors.contains(choix.decor) { choix.decor = decors[0] }
        murs = [:]; vignettes = [:]; rendu = nil; fichier = nil
    }

    func fabriquer() async {
        let voulu = choix, celle = ouverture
        if murs[voulu.masque] == nil {
            guard let mur = await Self.dessinerLeMur(instantane(), masque: voulu.masque), celle == ouverture else { return }
            murs[voulu.masque] = mur
        }
        guard !Task.isCancelled, voulu == choix, let image = composer(voulu.decor, voulu) else { return }
        rendu = (voulu, image)
        vignettes = Dictionary(uniqueKeysWithValues: decors.compactMap { d in composer(d, voulu).map { (d, $0) } })
    }

    private func composer(_ decor: DecorPartage, _ c: Choix) -> CGImage? {
        guard let mur = murs[c.masque] else { return nil }
        if fonds[decor] == nil, let nom = decor.fond { fonds[decor] = Self.fond(nom) }
        return ComposeurPartage.composer(decor, mur: mur, fond: fonds[decor],
                                         nom: c.nom ? IdentiteProduit.courante.nomAffiche : nil)
    }

    static func fond(_ nom: String) -> CGImage? {
        guard let url = Fonts.bundleRessources()?.url(forResource: nom, withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// La page redessinée hors écran, à la forme de l'écran du mur, 1 600 points de long.
    static func dessinerLeMur(_ i: InstantaneMur, masque: Bool) async -> ComposeurPartage.Mur? {
        let k = 1600 / max(i.plan.canevas.width, i.plan.canevas.height)
        let taille = CGSize(width: (i.plan.canevas.width * k).rounded(), height: (i.plan.canevas.height * k).rounded())
        let sombre = !i.palette.estClair
        let vue = CaptureBanc.poser(SceneMurVue(s: .depuis(i, masque: masque)).mouvementSysteme(), taille: taille,
                                    sombre: sombre)
        guard let image = await CaptureBanc.dessinerSansBloquer(AnyView(vue), taille: taille, sombre: sombre) else { return nil }
        let teintes = i.teintes.isEmpty ? [i.palette.accent, i.palette.moss, i.palette.gold] : i.teintes
        return ComposeurPartage.Mur(image: image, teintes: teintes.map(Self.couleur), fond: couleur(i.palette.bg),
                                    mention: mention(i.d.weather, de: ProduitDashboard.meteo))
    }

    /// La température est toujours dans l'en-tête : sans lieu seulement, l'image ne montre aucune prévision.
    static func mention(_ meteo: WeatherInfo, de fournisseur: FournisseurMeteo) -> String? {
        meteo.lieuManquant ? nil : fournisseur.mentionImage
    }

    private static func couleur(_ c: Color) -> CGColor { NSColor(c).usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0.5, alpha: 1) }

    // MARK: Sortir l'image (seulement sur un geste)

    func copier() {
        guard let png = image.flatMap(ComposeurPartage.png) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        copiee = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            self?.copiee = false
        }
    }

    var nomDeFichier: String { L("Mon mur") + ".png" }

    /// Le fichier à partager ou à faire glisser, écrit au moment du geste dans un dossier temporaire.
    func fichierPourSortir() -> URL? {
        guard let image else { return nil }
        if let f = fichier, f.choix == choix { return f.url }
        let dossier = FileManager.default.temporaryDirectory.appending(path: "partage/\(UUID().uuidString)")
        let url = dossier.appending(path: nomDeFichier)
        do {
            try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
            try ComposeurPartage.png(image)?.write(to: url, options: .atomic)
        } catch { return nil }
        fichier = (choix, url)
        return url
    }

    /// Les fichiers d'une ouverture précédente : gardés jusque-là, l'application qui les reçoit peut les lire tard.
    static func oublierLesAnciensFichiers() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "partage"))
    }
}
