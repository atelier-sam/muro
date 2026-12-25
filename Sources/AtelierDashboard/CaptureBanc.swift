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
// `--taille 2560x1080` : le mur à la forme d'un autre écran, avec en plus le mur par priorité, l'arrangeur, le briefing et deux
// cartes ouvertes ; les Réglages, qui ne dépendent pas de l'écran, sont laissés.
// `--film heure|ouverture` : un mouvement image par image (`CaptureFilm`).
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
            guard let taille = tailleDemandee(argv) else { return dire(.usage(phraseTaille)) }
            do { try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true) }
            catch { return dire(.ecriture(chemin: dossier.path, raison: error.localizedDescription)) }
            _ = NSApplication.shared   // une fenêtre (même jamais montrée) veut l'application ; ce mode tourne dès `App.init`
            Fonts.register()
            if let code = CaptureFilm.siDemande(argv, dossier: dossier, taille: taille) { return code }
            var planches: [(String, AnyView, CGSize, Bool)] = []
            // `--cas` : les seules données d'exception (`casExceptions`), chacune sur le mur et dans les cartes ouvertes.
            let cas = argv.contains("--cas")
            if cas {
                for (nom, d) in casExceptions {
                    for sombre in [false, true] {
                        let suffixe = sombre ? "sombre" : "clair"
                        planches += exceptions(d, sombre: sombre, taille: taille).map { ("cas-\(nom)-\($0.0)-\(suffixe)", $0.1, taille, sombre) }
                    }
                }
            }
            for sombre in cas ? [] : [false, true] {
                let suffixe = sombre ? "sombre" : "clair"
                planches.append(("mur-demo-\(suffixe)", AnyView(mur(.mock, sombre: sombre, taille: taille)), taille, sombre))
                planches.append(("mur-journee-\(suffixe)", AnyView(mur(journee, sombre: sombre, enMusique: true, taille: taille)), taille, sombre))
                planches.append(("musique-\(suffixe)", AnyView(mur(journee, sombre: sombre, page: .ambient, enMusique: true, taille: taille)), taille,
                                 sombre))
                planches.append(("mur-neuf-\(suffixe)", AnyView(mur(etatNeuf, sombre: sombre, taille: taille)), taille, sombre))
                // Les écrans où la forme change le plus : la musique sans paroles puis sans pochette, les cartes ouvertes, la haute
                // météo. Aussi sur la référence : c'est elle qui prouve, octet pour octet, que le 16:9 n'a pas bougé.
                planches += pages(sombre: sombre, taille: taille).map { ("\($0.0)-\(suffixe)", $0.1, taille, sombre) }
                planches += planchesDesServices(sombre: sombre, taille: taille).map { ("\($0.0)-\(suffixe)", $0.1, $0.2, sombre) }
                if let vente = ProduitDashboard.vente {
                    planches += planchesDeVente(vente, sombre: sombre, taille: taille).map { ("\($0.0)-\(suffixe)", $0.1, $0.2, sombre) }
                }
                if taille != tailleMur {
                    planches += autresEcrans(sombre: sombre, taille: taille).map { ("\($0.0)-\(suffixe)", $0.1, taille, sombre) }
                }
            }
            let settings = SettingsStore()
            let tailleReglages = CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
            for section in SectionReglages.allCases where taille == tailleMur && !cas && section != .licence {
                planches.append(("reglages-\(section.rawValue)-clair", AnyView(reglages(section, settings: settings)), tailleReglages,
                                 false))
                // La page Aide en sombre aussi : son champ et ses boutons se jugent sur les deux fonds.
                if section == .aide {
                    planches.append(("reglages-\(section.rawValue)-sombre",
                                     AnyView(reglages(section, settings: settings, sombre: true)), tailleReglages, true))
                }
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
        let dessin = HorsEcran(vue, taille: taille, sombre: sombre)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        return dessin.photo()?.representation(using: .png, properties: [:])
    }

    /// Comme `dessiner`, sans figer l'application pendant la seconde d'attente (l'image de « Partager mon mur »).
    static func dessinerSansBloquer(_ vue: AnyView, taille: CGSize, sombre: Bool) async -> CGImage? {
        let dessin = HorsEcran(vue, taille: taille, sombre: sombre)
        try? await Task.sleep(for: .seconds(1))
        return Task.isCancelled ? nil : dessin.photo()?.cgImage
    }

    /// Une vue posée dans une fenêtre jamais montrée, à photographier une fois ses apparitions jouées.
    @MainActor
    private struct HorsEcran {
        let hote: NSHostingView<AnyView>
        let fenetre: NSWindow

        init(_ vue: AnyView, taille: CGSize, sombre: Bool) {
            hote = NSHostingView(rootView: vue)
            hote.frame = NSRect(origin: .zero, size: taille)
            hote.appearance = NSAppearance(named: sombre ? .darkAqua : .aqua)
            fenetre = Fenetres.creerPourDessiner(hote)
            hote.layoutSubtreeIfNeeded()
        }

        func photo() -> NSBitmapImageRep? {
            hote.layoutSubtreeIfNeeded()
            guard let rep = hote.bitmapImageRepForCachingDisplay(in: hote.bounds) else { return nil }
            hote.cacheDisplay(in: hote.bounds, to: rep)
            return rep
        }
    }

    /// Le mur en PNG à la définition de la dalle (1 280 × 720 px), comme les captures des épreuves (`CaptureMural.Cadre`).
    nonisolated static let tailleMur = CGSize(width: 1280, height: 720)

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
        // Dans l'unité du produit : une averse de 80 % devient 4 mm, 20 % ne mouille pas.
        func pluie(_ p: Int) -> Pluie {
            ProduitDashboard.meteo.pluieEnMillimetres ? .quantite(p <= 20 ? 0 : pow(Double(p - 20) / 30, 2)) : .probabilite(p)
        }
        d.weather.hourly = ciel.enumerated().map { i, c in HourPoint(hour: "\((14 + i) % 24)h", temp: c.1, icon: c.0, pluie: pluie(c.2)) }
        d.weather.feels = "13°"
        // Les jours tels que la météo les écrit (« auj. » puis le jour court), pour la haute météo et la carte ouverte.
        let semaine = [("cloud.sun.fill", 14, 8, 10), ("sun.max.fill", 13, 7, 0), ("cloud.rain.fill", 11, 5, 70), ("cloud.fill", 9, 3, 20),
                       ("cloud.sun.fill", 8, 2, 5), ("sun.max.fill", 9, 1, 0), ("cloud.fill", 10, 4, 15)]
        let format = DateFormatter()
        format.locale = Traduction.locale; format.timeZone = .gmt; format.dateFormat = "EEE"
        d.weather.daily = semaine.enumerated().map { n, j in
            // Demain est un jeudi, comme le 1er janvier 1970.
            DayPoint(day: n == 0 ? L("auj.") : format.string(from: Date(timeIntervalSince1970: Double(n - 1) * 86_400)),
                     hi: j.1, lo: j.2, icon: j.0, pluie: pluie(j.3))
        }
        return d
    }

    static var couleursDeDemo: [Color] { PochetteDeDemo.couleurs }

    /// Une journée où rien n'a de pochette : le morceau joue, l'image manque.
    static var journeeSansPochette: DisplayState {
        var d = journee
        d.now.artURL = ""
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

    static let phraseTaille = "--taille attend une largeur et une hauteur en pixels, par exemple 2560x1080."

    /// La taille demandée par `--taille LxH` ; celle de la dalle sans l'option ; nil si elle est illisible (pur).
    static func tailleDemandee(_ argv: [String]) -> CGSize? {
        guard let i = argv.firstIndex(of: "--taille") else { return tailleMur }
        guard i + 1 < argv.count else { return nil }
        let n = argv[i + 1].split(separator: "x").compactMap { Int($0) }
        guard n.count == 2, n.allSatisfy({ (100...8000).contains($0) }) else { return nil }
        return CGSize(width: n[0], height: n[1])
    }

    /// Pose une vue du mur comme la racine : sur le canevas de l'écran `taille`, agrandi pour le remplir, horloges figées.
    static func poser(_ vue: some View, taille: CGSize, sombre: Bool = false) -> some View {
        let plan = PlanCanevas.pour(taille)
        return vue
            .environment(\.planCanevas, plan)
            .environment(\.zoomDuCanevas, plan.echelle(dans: taille))
            .environment(\.instantFige, Date(timeIntervalSinceReferenceDate: 800_000_000))
            .coordinateSpace(name: "canvas")
            .frame(width: plan.canevas.width, height: plan.canevas.height)
            .scaleEffect(plan.echelle(dans: taille))
            .frame(width: taille.width, height: taille.height)
            .clipped()
            .environment(\.colorScheme, sombre ? .dark : .light)
    }

    /// Un mur NEUF du produit dans un dossier temporaire, au battement de `d` : jamais le vrai `mur.json`.
    static func murNeuf(_ d: DisplayState, rangement: Bool) -> ModeleDispositionMur {
        let fichier = FileManager.default.temporaryDirectory.appending(path: "capture-banc-\(UUID().uuidString)/mur.json")
        try? FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fichier.deletingLastPathComponent()) }
        let mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: fichier), preferencesP3: nil, murNeuf: .parDefaut,
                                       rangementActif: rangement)
        mur.battre(d, now: Date(timeIntervalSinceReferenceDate: 800_000_000))
        return mur
    }

    /// La musique sans paroles puis sans pochette, et les cartes ouvertes : à toutes les tailles, la référence comprise.
    private static func pages(sombre: Bool, taille: CGSize) -> [(String, AnyView)] {
        let p: Palette = sombre ? .night : .day
        func musique(_ d: DisplayState) -> AnyView {
            AnyView(mur(d, sombre: sombre, page: .ambient, enMusique: true, paroles: false, taille: taille))
        }
        func carte(_ kind: WidgetKind) -> AnyView {
            AnyView(poser(CarteDemo(p: p, d: journee, kind: kind), taille: taille, sombre: sombre))
        }
        return [("musique-sans-paroles", musique(journee)), ("musique-sans-pochette", musique(journeeSansPochette)),
                ("carte-meteo", carte(.weather)), ("carte-rdv", carte(.rdv)), ("carte-services", carte(.services)),
                ("carte-musique", carte(.spotify))]
    }

    /// Un cas d'exception partout où une carte le montre : le mur, la page musique et les cartes ouvertes.
    private static func exceptions(_ d: DisplayState, sombre: Bool, taille: CGSize) -> [(String, AnyView)] {
        let p: Palette = sombre ? .night : .day
        func carte(_ kind: WidgetKind) -> AnyView {
            AnyView(poser(CarteDemo(p: p, d: d, kind: kind), taille: taille, sombre: sombre))
        }
        return [("mur", AnyView(mur(d, sombre: sombre, taille: taille))),
                ("musique", AnyView(mur(d, sombre: sombre, page: .ambient, enMusique: true, paroles: false, taille: taille))),
                ("meteo", carte(.weather)), ("rdv", carte(.rdv)), ("services", carte(.services))]
    }

    /// Ce que l'écran d'une autre forme change au-delà des pages du mur.
    private static func autresEcrans(sombre: Bool, taille: CGSize) -> [(String, AnyView)] {
        let p: Palette = sombre ? .night : .day
        let plan = PlanCanevas.pour(taille)
        let range = murNeuf(journee, rangement: true)
        func murRange(_ d: DisplayState) -> AnyView {
            AnyView(poser(PageMurApercu(p: p, d: d, affichage: murNeuf(d, rangement: true).affichage(plan)), taille: taille, sombre: sombre))
        }
        // La page Maison d'un écran en hauteur : des tuiles sans état (`TuileStatique`), aucun plugin derrière.
        let maison: [(String, AnyView)] = plan.enHauteur
            ? [("maison", AnyView(poser(PageMaisonDemo(p: p, grille: plan.grille), taille: taille, sombre: sombre)))] : []
        return maison + [("mur-range-journee", murRange(journee)), ("mur-range-panne", murRange(.mock)),
                ("arrangeur", AnyView(poser(ArrangerRangementVue(p: p, d: journee, mur: range, taille: plan.canevas, ecran: plan),
                                            taille: taille, sombre: sombre))),
                ("briefing", AnyView(poser(BriefingScene(p: p, d: journee), taille: taille, sombre: sombre))),
                // L'en-tête le plus chargé du produit : un flux douteux, et la température, dont la carte n'est pas au mur.
                ("mur-flux", AnyView(poser(FluxDemo(p: p, d: journee, plan: plan), taille: taille, sombre: sombre)))]
    }

    private struct PageMaisonDemo: View {
        let p: Palette
        let grille: GeometrieGrille
        var body: some View {
            func lampe(_ id: String, _ nom: String, _ piece: String, _ niveau: Int) -> ElementRiche {
                ElementRiche(id: id, libelle: nom, piece: piece,
                             genre: .variateur(variantes: VarianteRiche.allCases, allume: niveau > 0, niveau: niveau, couleur: nil),
                             basculer: "b", regler: "r")
            }
            let elements = [
                lampe("a", "Plafonnier", "Salon", 70), lampe("b", "Lampadaire", "Salon", 0),
                ElementRiche(id: "v", libelle: "Volet", piece: "Salon", genre: .volet(ouverture: 40), regler: "o"),
                ElementRiche(id: "t", libelle: "Chauffage", piece: "Salon",
                             genre: .thermostat(consigne: 20.5, mesure: 19.2, bornes: BornesRiche(min: 10, max: 28, pas: 0.5)),
                             regler: "c"),
                lampe("c", "Suspension", "Cuisine", 100),
                ElementRiche(id: "i", libelle: "Cafetière", piece: "Cuisine", genre: .interrupteur(allume: false), basculer: "b"),
                lampe("d", "Chevet", "Chambre", 25), lampe("e", "Bureau", "Chambre", 0),
            ]
            return MaisonMiseEnPage(p: p, elements: elements, forme: .large, grille: grille) { e, el, taille in
                if case .autres(let n) = e.dessin {
                    DessinAutres(p: p, taille: taille, nombre: n)
                } else if let el {
                    TuileStatique(p: p, element: el, emplacement: e, taille: taille)
                }
            }
            .padding(24)
            .background(p.bg)
        }
    }

    /// Les écrans d'un produit vendu, états FICTIFS : la carte de fin, l'en-tête le plus chargé avec la pastille, la page Licence.
    private static func planchesDeVente(_ vente: VenteProduit, sombre: Bool, taille: CGSize) -> [(String, AnyView, CGSize)] {
        let p: Palette = sombre ? .night : .day
        let plan = PlanCanevas.pour(taille)
        let fin = FinEssaiVue(p: p, licence: .fige(.termine, vente: vente),
                              page: murNeuf(journee, rangement: true).affichage(plan).premiere, aUneCle: {})
        var planches = [("vente-fin", AnyView(poser(fin, taille: taille, sombre: sombre)), taille)]
        for (nom, jours) in [("vente-pastille", 3), ("vente-pastille-dernier", 0)] {
            let d = { var d = journee; d.dayLabel = "mercredi 30 septembre"; d.clock = "23:59"; return d }()
            planches.append((nom, AnyView(poser(FluxDemo(p: p, d: d, plan: plan, perime: jours == 0).environment(\.joursDEssai, jours),
                                                taille: taille, sombre: sombre)), taille))
        }
        let autreMac = FinEssaiVue(p: p, licence: .fige(.termine, vente: vente, dUnAutreMac: true),
                                   page: murNeuf(journee, rangement: true).affichage(plan).premiere, aUneCle: {})
        planches.append(("vente-fin-autre-mac", AnyView(poser(autreMac, taille: taille, sombre: sombre)), taille))
        let retiree = FinEssaiVue(p: p, licence: .fige(.termine, vente: vente, retiree: true),
                                  page: murNeuf(journee, rangement: true).affichage(plan).premiere, aUneCle: {})
        planches.append(("vente-fin-retiree", AnyView(poser(retiree, taille: taille, sombre: sombre)), taille))
        guard taille == tailleMur else { return planches }
        planches.append(("vente-menu", AnyView(MenuFinEssai(licence: .fige(.termine, vente: vente), reglages: { _ in })
            .environment(\.colorScheme, sombre ? .dark : .light)), CGSize(width: 240, height: 150)))
        let jour = { (j: Double) in Date(timeIntervalSince1970: 1_798_030_000 - j * 86_400) }
        let macs = [MacActif(nom: L("MacBook du salon"), le: jour(290)), MacActif(nom: "Mac mini", le: jour(250)),
                    MacActif(nom: L("iMac bureau"), le: jour(230))]
        let etats: [(String, ModeleLicence)] = [
            ("essai", .fige(.essai(restants: 9), vente: vente)), ("termine", .fige(.termine, vente: vente, avis: .cleMalFormee)),
            ("trop", .fige(.termine, vente: vente, avis: .trop)),
            ("autre-mac", .fige(.termine, vente: vente, dUnAutreMac: true)),
            ("coupee", .fige(.termine, vente: vente, avis: .coupee)), ("retiree", .fige(.termine, vente: vente, retiree: true)),
            ("active", .fige(.active(finDeCle: "7Q2X", le: jour(0)), vente: vente)),
            ("trois-mac", .fige(.essai(restants: 9), vente: vente, complete: ClePleine(places: 3, macs: macs)))]
        let cadre = CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
        for (nom, modele) in etats {
            var sources = SourcesReglages.reelles
            sources.ecrans = [EcranBranche(id: "A", nom: "XENEON EDGE", taille: CGSize(width: 2560, height: 720))]
            sources.licence = modele
            planches.append(("vente-licence-\(nom)", AnyView(
                ReglagesHoteVue(navigation: NavigationReglages(section: .licence), settings: SettingsStore(), sources: sources, feuxDessines: true)
                    .frame(width: cadre.width, height: cadre.height).environment(\.colorScheme, sombre ? .dark : .light)), cadre))
        }
        return planches
    }

    private struct FluxDemo: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        let plan: PlanCanevas
        var perime = true
        var body: some View {
            let musique = Placement(ref: .natif(.spotify), forme: .large, colonne: 0, ligne: 0,
                                    etendue: Etendue(colonnes: plan.grille.colonnes, lignes: plan.grille.lignes))
            let page = AffichageMur.Page(placements: [musique], grille: plan.grille)
            // La date la plus longue, mesurée pour la rangée de raccourcis.
            let d = { var d = self.d; d.dayLabel = "mercredi 30 septembre"; d.clock = "23:59"; return d }()
            PagedDashboard(p: p, d: d, ns: ns, pages: [.dashboard], feedStale: perime, feedAgeSeconds: 600,
                           affichage: AffichageMur(premiere: page, seconde: page, composition: nil), injections: [])
        }
    }

    private struct CarteDemo: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        let kind: WidgetKind
        @Environment(\.planCanevas) private var plan
        var body: some View {
            // Comme la racine le compose : sur un écran très large, la carte à gauche et les autres à droite.
            ZStack {
                if plan.doublePanneau {
                    let gauche = WidgetRef(carte: kind)
                    PanneauCarteOuverte(p: p, d: d, ecran: plan, page: CaptureBanc.murNeuf(d, rangement: true).panneau(plan, sans: gauche),
                                        gauche: gauche, ouvert: true)
                }
                DetailOverlay(p: p, kind: kind, d: d, ns: ns).enPanneauGauche(plan)
            }
        }
    }

    /// Un mur, page Dashboard, posé au canevas de la dalle (960 × 540 pt) puis agrandi à 1 280 px. Le mur par défaut du
    /// PRODUIT (`parDefautDesNatifs`, cases comblées comprises) : ce qu'une installation neuve trouve.
    private static func mur(_ d: DisplayState, sombre: Bool, page: DashPage = .dashboard, enMusique: Bool = false,
                            paroles: Bool = true, taille: CGSize) -> some View {
        poser(MurDemo(p: sombre ? .night : .day, d: d, page: page, enMusique: enMusique, paroles: paroles,
                      affichage: murNeuf(d, rangement: false).affichage(PlanCanevas.pour(taille))), taille: taille, sombre: sombre)
    }

    /// Le mur de démonstration, sans sa pose à l'écran (`CaptureFilm`).
    static func murDeDemo(_ d: DisplayState, page: DashPage, taille: CGSize) -> some View {
        MurDemo(p: .day, d: d, page: page, enMusique: false, paroles: false,
                affichage: murNeuf(d, rangement: false).affichage(PlanCanevas.pour(taille)))
    }

    private struct MurDemo: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        let page: DashPage
        let enMusique: Bool
        let paroles: Bool
        let affichage: AffichageMur
        var body: some View {
            // Les alertes déplacent comme sur le vrai mur (`murNeuf` les a battues) : un service en panne prend la grande case.
            // Sans elles, la démo (un service tombé) gonflait la tuile des services dans le rail et écrasait celle des
            // rendez-vous en un filet vide (capture du 01/12).
            PagedDashboard(p: p, d: d, ns: ns, pages: [page], initial: page, autoTarget: nil,
                           coverColors: enMusique ? PochetteDeDemo.couleurs : [], coverDark: true,
                           levels: { enMusique ? AudioLevels(level: 0.55, bass: 0.7) : .zero },
                           lyrics: enMusique && paroles ? parolesDeDemo : nil, position: { 14 }, showLyrics: enMusique && paroles,
                           modules: RegistreWidgets.natifs, affichage: affichage, injections: [])
                .environment(\.sceneMusicale, enMusique ? SceneMusicale(phase: .lecture, passage: nil) : nil)
        }
    }

    /// Une page des Réglages, à la taille de la fenêtre (1100 × 650 pt).
    private static func reglages(_ section: SectionReglages, settings: SettingsStore, sombre: Bool = false) -> some View {
        var sources = SourcesReglages.reelles
        // La page Aide montrerait ce Mac et les plugins de la personne : ici un rapport inventé, et des gestes sans effet.
        sources.aide = ProduitDashboard.aide.map { produit in
            ModeleAide(produit: produit, vendu: ProduitDashboard.vente != nil,
                       gestes: GestesAide(ecrireEmail: { _, _, _ in true }, copier: { _ in }, ouvrir: { _ in }),
                       lire: { _ in rapportDeDemo })
        }
        return ReglagesHoteVue(navigation: NavigationReglages(cible: CibleReglages(section)), settings: settings,
                               sources: sources, maintenant: Date(timeIntervalSinceReferenceDate: 800_000_000),
                               feuxDessines: true)
            .frame(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
            .environment(\.colorScheme, sombre ? .dark : .light)
    }

    private static var rapportDeDemo: ContexteProbleme {
        ContexteProbleme(
            version: "1.0.0", langue: Traduction.langue == .francais ? L("en français") : L("en anglais"),
            mac: "Mac mini M4", macos: "27.2", ecran: tailleMur,
            plugins: [PluginDuRapport(nom: "Home Assistant", version: "1.0.0")], autres: 1,
            pannes: [PanneCarte(carte: .weather, motif: .pasDeReponse)])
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
