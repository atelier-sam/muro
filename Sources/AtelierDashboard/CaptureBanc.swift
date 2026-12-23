import AppKit
import Foundation
import SwiftUI
import MonitorEngine

// MARK: - `<binaire> --capture-banc <dossier>` : le mur de démonstration et les Réglages DU PRODUIT, en PNG
//
// Pourquoi dans l'application et pas dans les épreuves (P4) : les épreuves lient l'exécutable PRIVÉ (sa liste d'unités, sa
// démo). Le produit public ne peut pas y entrer (deux listes d'unités dans un même binaire de tests se disputeraient la
// conformité de `ProduitDashboard`). Pour VOIR ce que montre le produit public, c'est donc son binaire qui se dessine.
//
// Même contrat que `--render-plugin` (`RenduPlugin`) :
//  1. rien à l'écran : une fenêtre sans bord jamais montrée, comme les captures des épreuves (aucun écran réveillé) ;
//  2. ni moteur de surveillance, ni réseau, ni relevé : le mur montre `DisplayState.mock` (la démo du produit ; celle du
//     produit public n'a aucun rendez-vous, P4b) puis `etatNeuf` (une installation neuve, sans aucune donnée) ;
//  3. il écrit ses PNG dans le dossier donné et quitte (64 usage, 70 dessin, 73 écriture).
// Les Réglages lisent les réglages du produit qui s'est lancé (ses préférences, son trousseau, son dossier) : jamais ceux de
// l'atelier depuis le produit public (`IdentiteProduit`).

@MainActor
enum CaptureBanc {
    static let drapeau = "--capture-banc"

    /// Le dossier demandé, nil = pas ce mode ; `.failure` = mode demandé sans dossier (pur, testé).
    static func analyser(_ argv: [String]) -> Result<URL, ErreurRenduPlugin>? {
        guard let i = argv.firstIndex(of: drapeau) else { return nil }
        guard i + 1 < argv.count, !argv[i + 1].hasPrefix("--") else {
            return .failure(.usage("\(drapeau) attend le dossier où écrire les captures."))
        }
        return .success(URL(fileURLWithPath: argv[i + 1], isDirectory: true))
    }

    /// Le point d'entrée du processus : nil = pas ce mode ; sinon le code de sortie (la phrase est sur stderr).
    static func siDemande(_ argv: [String]) -> Int32? {
        guard let analyse = analyser(argv) else { return nil }
        func dire(_ e: ErreurRenduPlugin) -> Int32 {
            FileHandle.standardError.write(Data((e.phrase + "\n").utf8))
            return e.codeSortie
        }
        switch analyse {
        case .failure(let e): return dire(e)
        case .success(let dossier):
            do { try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true) }
            catch { return dire(.ecriture(chemin: dossier.path, raison: error.localizedDescription)) }
            _ = NSApplication.shared   // une fenêtre (même jamais montrée) veut l'application ; ce mode tourne dès `App.init`
            Fonts.register()
            var planches: [(String, AnyView, CGSize, Bool)] = []
            for sombre in [false, true] {
                let suffixe = sombre ? "sombre" : "clair"
                planches.append(("mur-demo-\(suffixe)", AnyView(mur(.mock, sombre: sombre)), tailleMur, sombre))
                planches.append(("mur-journee-\(suffixe)", AnyView(mur(journee, sombre: sombre, enMusique: true)), tailleMur, sombre))
                planches.append(("musique-\(suffixe)", AnyView(mur(journee, sombre: sombre, page: .ambient, enMusique: true)), tailleMur,
                                 sombre))
                planches.append(("mur-neuf-\(suffixe)", AnyView(mur(etatNeuf, sombre: sombre)), tailleMur, sombre))
            }
            let settings = SettingsStore()
            let tailleReglages = CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
            for section in SectionReglages.allCases {
                planches.append(("reglages-\(section.rawValue)-clair", AnyView(reglages(section, settings: settings)), tailleReglages,
                                 false))
            }
            for (nom, vue, taille, sombre) in planches {
                guard let png = dessiner(vue, taille: taille, sombre: sombre) else { return dire(.dessin) }
                let url = dossier.appending(path: "\(nom).png")
                do { try png.write(to: url, options: .atomic) }
                catch { return dire(.ecriture(chemin: url.path, raison: error.localizedDescription)) }
                print(url.path)
            }
            return 0
        }
    }

    /// Dessine `vue` comme les captures des épreuves (`CaptureMural`) : dans une fenêtre sans bord JAMAIS montrée (ni
    /// `orderFront`, ni écran choisi : rien ne s'affiche, aucun écran ne s'allume), après une seconde pour les apparitions.
    /// Pas `ImageRenderer` : il dessine l'état d'avant les transitions d'entrée, et les pages des Réglages sortaient vides
    /// (essai du 01/12).
    static func dessiner(_ vue: AnyView, taille: CGSize, sombre: Bool) -> Data? {
        let hote = NSHostingView(rootView: vue)
        hote.frame = NSRect(origin: .zero, size: taille)
        hote.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
        let fenetre = Fenetres.creerPourDessiner(hote)
        return withExtendedLifetime(fenetre) {
            hote.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(1.0))
            hote.layoutSubtreeIfNeeded()
            guard let rep = hote.bitmapImageRepForCachingDisplay(in: hote.bounds) else { return nil }
            hote.cacheDisplay(in: hote.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])
        }
    }

    /// Le mur en PNG à la définition de la dalle (1 280 × 720 px), comme les captures des épreuves (`CaptureMural.Cadre`).
    static let tailleMur = CGSize(width: 1280, height: 720)

    /// Ce que montre une installation NEUVE (P4b) : aucun agenda, aucun service à surveiller, aucun lieu, rien en lecture.
    /// Chaque tuile dit ce qui manque et comment l'ajouter ; aucune donnée de démonstration. L'heure et le jour sont figés pour
    /// que deux captures se comparent.
    static var etatNeuf: DisplayState {
        var d = DisplayState.empty
        d.attenteAgenda = false
        d.sansAgenda = true
        d.servicesAConfigurer = true
        d.sansCompteMusique = true
        d.weather = .sansLieu
        d.dayLabel = L("dimanche 31 mai")
        d.clock = "14:32"
        return d
    }

    /// Une journée ordinaire (23/12) : un morceau, une météo et des rendez-vous INVENTÉS, tout va bien. C'est ce que la plupart
    /// des gens gardent sous les yeux ; `mur-demo`, lui, montre une panne.
    static var journee: DisplayState {
        var d = DisplayState.mock
        d.now = NowPlaying(title: L("Rive claire"), artist: L("Les Toits"), album: L("Rive claire"), progress: 0.47, elapsed: "1:56",
                           duration: "4:05", isPlaying: true, device: "", sourceNom: "Mac", artURL: PochetteDeDemo.poser(),
                           durationSeconds: 245)
        d.services = d.services.map { ServiceItem(name: $0.name, status: .ok, meta: "OK", log: nil) }
        let ciel = [("sun.max.fill", 14, 0), ("sun.max.fill", 14, 0), ("cloud.sun.fill", 13, 5), ("cloud.sun.fill", 13, 10),
                    ("cloud.fill", 12, 20), ("cloud.fill", 11, 35), ("cloud.rain.fill", 10, 60), ("cloud.rain.fill", 9, 75),
                    ("cloud.rain.fill", 9, 80), ("cloud.rain.fill", 8, 70), ("cloud.fill", 8, 30), ("cloud.fill", 8, 20)]
        d.weather.hourly = ciel.enumerated().map { i, c in HourPoint(hour: "\((14 + i) % 24)h", temp: c.1, icon: c.0, precip: c.2) }
        d.weather.feels = "13°"
        return d
    }

    /// Des paroles inventées, mot par mot comme les vraies : aucune chanson réelle dans une image du produit public.
    static var parolesDeDemo: Lyrics {
        let textes = [L("Les toits s'allument un par un"), L("La fenêtre est restée ouverte"), L("La ville parle à voix basse"),
                      L("Et le matin nous attend"), L("Reste encore un instant")]
        return Lyrics(lines: textes.enumerated().map { i, texte in
            let mots = texte.split(separator: " "), debut = 4.0 + Double(i) * 4, pas = 3.6 / Double(mots.count)
            return LyricLine(id: i, start: debut, end: debut + 4, words: mots.enumerated().map { j, mot in
                LyricWord(text: "\(mot) ", start: debut + Double(j) * pas, end: debut + Double(j + 1) * pas)
            })
        }, wordLevel: true, trackID: "demo")
    }

    /// Un mur, page Dashboard, posé au canevas de la dalle (960 × 540 pt) puis agrandi à 1 280 px. Le mur par défaut du
    /// PRODUIT (`parDefautDesNatifs`, cases comblées comprises) : ce qu'une installation neuve trouve.
    private static func mur(_ d: DisplayState, sombre: Bool, page: DashPage = .dashboard, enMusique: Bool = false) -> some View {
        MurDemo(p: sombre ? .night : .day, d: d, page: page, enMusique: enMusique)
            .environment(\.instantFige, Date(timeIntervalSinceReferenceDate: 800_000_000))
            .frame(width: 960, height: 540)
            .scaleEffect(tailleMur.width / 960)
            .frame(width: tailleMur.width, height: tailleMur.height)
            .clipped()
            .environment(\.colorScheme, sombre ? .dark : .light)
    }

    private struct MurDemo: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        let page: DashPage
        let enMusique: Bool
        var body: some View {
            // Les alertes déplacent comme sur le vrai mur (`Alertes.appliquer`) : un service en panne prend la grande case.
            // Sans elles, la démo (un service tombé) gonflait la tuile des services dans le rail et écrasait celle des
            // rendez-vous en un filet vide (capture du 01/12).
            let alertes = Alertes.detecter(d, now: Date(timeIntervalSinceReferenceDate: 800_000_000))
            let disposition = Alertes.appliquer(alertes, a: .parDefautDesNatifs, FormesNatives.declarations).disposition
            PagedDashboard(p: p, d: d, ns: ns, pages: [page], initial: page, autoTarget: nil,
                           coverColors: enMusique ? PochetteDeDemo.couleurs : [], coverDark: true,
                           levels: { enMusique ? AudioLevels(level: 0.55, bass: 0.7) : .zero },
                           lyrics: enMusique ? parolesDeDemo : nil, position: { 14 }, showLyrics: enMusique,
                           modules: RegistreWidgets.natifs, disposition: disposition, injections: [])
                .environment(\.sceneMusicale, enMusique ? SceneMusicale(phase: .lecture, passage: nil) : nil)
        }
    }

    /// Une page des Réglages, à la taille de la fenêtre (1100 × 650 pt).
    private static func reglages(_ section: SectionReglages, settings: SettingsStore) -> some View {
        ReglagesHoteVue(navigation: NavigationReglages(cible: CibleReglages(section)), settings: settings,
                        maintenant: Date(timeIntervalSinceReferenceDate: 800_000_000), feuxDessines: true)
            .frame(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
            .environment(\.colorScheme, .light)
    }
}

/// La pochette inventée des captures : un soleil couchant sur deux collines, celle de la démonstration du site.
@MainActor
private enum PochetteDeDemo {
    static let couleurs = [Color(hex: "D8487F"), Color(hex: "4458C4"), Color(hex: "F0704A")]

    /// La dessine et la pose dans le cache de `CoverArt` : aucun fichier, aucune requête.
    static func poser() -> String {
        let adresse = "demo:pochette"
        let image = NSImage(size: NSSize(width: 600, height: 600), flipped: true) { cadre in
            func teinte(_ h: String) -> NSColor { NSColor(Color(hex: h)) }
            NSGradient(colors: [teinte("2F3A73"), teinte("C9527A"), teinte("F2A765")], atLocations: [0, 0.55, 1],
                       colorSpace: .sRGB)?.draw(in: cadre, angle: 90)
            teinte("FFE2AE").setFill()
            NSBezierPath(ovalIn: NSRect(x: 310, y: 180, width: 180, height: 180)).fill()
            for (couleur, haut, creux) in [("5D2E57", 400.0, 500.0), ("2E1B3A", 510.0, 580.0)] {
                let colline = NSBezierPath()
                colline.move(to: NSPoint(x: 0, y: creux))
                colline.curve(to: NSPoint(x: 330, y: creux - 20), controlPoint1: NSPoint(x: 120, y: haut - 60),
                              controlPoint2: NSPoint(x: 210, y: haut - 40))
                colline.curve(to: NSPoint(x: 600, y: haut + 20), controlPoint1: NSPoint(x: 440, y: creux + 10),
                              controlPoint2: NSPoint(x: 500, y: haut))
                colline.line(to: NSPoint(x: 600, y: 600)); colline.line(to: NSPoint(x: 0, y: 600)); colline.close()
                teinte(couleur).setFill(); colline.fill()
            }
            return true
        }
        CoverArt.cache.setObject(image, forKey: adresse as NSString)
        return adresse
    }
}
