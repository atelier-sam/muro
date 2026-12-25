import SwiftUI
import XCTest
@testable import MonitorEngine
@testable import AtelierDashboard

// Les écrans de la bibliothèque : ce qui n'est pas à l'écran n'est pas dessiné, et les captures de chaque état (bibliothèque et serveur
// fictifs, trousseau en mémoire, mur jetable).

@MainActor
final class BibliothequeGrilleTests: XCTestCase {

    /// À mille entrées, seules les cartes visibles sont dessinées.
    func testUnApercuHorsDeLEcranNEstPasDessine() throws {
        Fonts.register()
        let monde = try MondeAjout()
        defer { monde.nettoyer() }
        let dossier = (0..<1000).map {
            ListePlugins.DuDossier(id: "p\($0)", nom: "Plugin \($0)", approbation: .nonApprouve, surLeMur: false)
        }
        var dessines: Set<String> = []
        let vue = GrillePluginsVue(
            liste: ListePlugins(fiches: [], propositions: [:], dossier: dossier, livrees: []),
            etat: EtatBibliotheque(ajout: monde.ajout), espace: Namespace().wrappedValue,
            contenu: { .plugin(manifeste: nil, reponse: nil, nom: $0.nom) }, ouvrir: { _ in }, relire: {}, ouvrirDossier: {}, gerer: {},
            dossier: "/essai", apercuDessine: { dessines.insert($0) })
        _ = try CaptureFenetre.pngSansBarre(vue, taille: CGSize(width: 868, height: 650), nom: "mille.png",
                                            dans: DossierSnapshots.url("ajout"), sombre: false, attente: 0.8)
        XCTAssertGreaterThan(dessines.count, 0, "les cartes visibles sont dessinées")
        XCTAssertLessThan(dessines.count, 60, "les autres attendent d'être à l'écran")
    }

    /// Le temps, en millisecondes, pour ouvrir la page à mille plugins puis pour une lettre tapée.
    func testLeTempsAMillePlugins() throws {
        Fonts.register()
        // La première passe paie les polices et SwiftUI : elle ne compte pas. Dix sert d'étalon à mille.
        for (tour, nombre) in [(0, 10), (1, 10), (2, 1000)] { try mesurer(nombre, tour: tour) }
    }

    private func mesurer(_ nombre: Int, tour: Int) throws {
        let monde = try MondeAjout()
        defer { monde.nettoyer() }
        let dossier = (0..<nombre).map {
            ListePlugins.DuDossier(id: "p\($0)", nom: "Plugin \($0)", approbation: .nonApprouve, surLeMur: false)
        }
        let etat = EtatBibliotheque(ajout: monde.ajout)
        let taille = CGSize(width: 868, height: 650)
        // Deux temps à part : SwiftUI qui refait la page, puis l'image hors écran (qu'aucune personne ne paie à la frappe).
        func dessiner(_ hote: NSView) throws -> (page: Duration, image: Duration) {
            let debut = ContinuousClock.now
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001))
            hote.layoutSubtreeIfNeeded()
            let milieu = ContinuousClock.now
            let image = try XCTUnwrap(hote.bitmapImageRepForCachingDisplay(in: hote.bounds))
            hote.cacheDisplay(in: hote.bounds, to: image)
            return (milieu - debut, ContinuousClock.now - milieu)
        }
        let debut = ContinuousClock.now
        let hote = NSHostingView(rootView: GrillePluginsVue(
            liste: ListePlugins(fiches: [], propositions: [:], dossier: dossier, livrees: []), etat: etat,
            espace: Namespace().wrappedValue, contenu: { .plugin(manifeste: nil, reponse: nil, nom: $0.nom) }, ouvrir: { _ in },
            relire: {}, ouvrirDossier: {}, gerer: {}, dossier: "/essai"))
        hote.frame = NSRect(origin: .zero, size: taille)
        let fenetre = Fenetres.creerPourDessiner(hote)
        fenetre.isReleasedWhenClosed = false
        defer { fenetre.contentView = nil; fenetre.close() }
        _ = try dessiner(hote)
        let ouverture = ContinuousClock.now - debut
        // La première frappe paie le champ et la première liste filtrée : les suivantes sont celles qu'on sent.
        etat.recherche = "p"
        _ = try dessiner(hote)
        let sansRien = try dessiner(hote)
        var frappes: [String] = []
        for lettres in ["plugin", "plugin 7", "plugin 77", "plugin 7", "plugin"] {
            etat.recherche = lettres
            let t = try dessiner(hote)
            frappes.append("« \(lettres) » page \(t.page) image \(t.image)")
        }
        if tour > 0 {
            print("TEMPS \(nombre) plugins : ouverture \(ouverture) ; sans rien changer page \(sansRien.page) image \(sansRien.image)")
            for f in frappes { print("TEMPS \(nombre) plugins : \(f)") }
        }
    }

    /// Une carte « Déjà sur ton mur » dit à quoi elle sert, jamais « un widget ».
    func testChaqueUniteATuileSaitSeDire() {
        for m in RegistreModules.tous where !m.formes.isEmpty {
            XCTAssertNotNil(m.resume, m.idUnite)
        }
    }

    /// Une fiche venue d'ailleurs, un écran de gestion, une fiche sans parcours : chacun mène où il faut.
    func testLEcranSuitLaFicheEtLeParcours() async throws {
        let monde = try MondeAjout()
        defer { monde.nettoyer() }
        let etat = EtatBibliotheque(ajout: monde.ajout)
        XCTAssertEqual(etat.ecran(fiche: nil), .grille)
        XCTAssertEqual(etat.ecran(fiche: "plugin:lampes"), .grille, "rien n'est ouvert")
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        XCTAssertEqual(etat.ecran(fiche: "plugin:lampes"), .fiche)
        monde.ajout.lireLAccord()
        XCTAssertEqual(etat.ecran(fiche: "plugin:lampes"), .fiche, "voir et accepter sont un seul écran")
        await monde.ajout.accepter()
        XCTAssertEqual(etat.ecran(fiche: "plugin:lampes"), .connecter)
        XCTAssertEqual(etat.ecran(fiche: "plugin:autre"), .grille)
        etat.natif = .rdv
        XCTAssertEqual(etat.ecran(fiche: nil), .natif(.rdv))
        etat.gerer = true
        XCTAssertEqual(etat.ecran(fiche: "plugin:lampes"), .gerer)
    }
}

@MainActor
final class BibliothequeCapturesTests: XCTestCase {
    private var f: FixturesReglages!
    private var catalogueFictif: MondeCatalogue!
    private var monde: MondeAjout!
    private var taille: CGSize { CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur) }

    override func setUp() async throws {
        Fonts.register()
        f = try FixturesReglages.creer()
        catalogueFictif = MondeCatalogue()
        monde = try MondeAjout()
    }
    override func tearDown() async throws {
        Traduction.poser(.francais, table: [:])
        f.nettoyer()
        catalogueFictif.nettoyer()
        monde.nettoyer()
    }

    private func vue(_ etat: EtatBibliotheque?, plugins: ModelePlugins, catalogue: ModeleCatalogue, mur: ModeleDispositionMur,
                     navigation: NavigationReglages) -> ReglagesHoteVue {
        var sources = f.sources
        sources.plugins = plugins
        sources.catalogue = catalogue
        sources.mur = mur
        sources.bibliothequeOuverte = etat
        return ReglagesHoteVue(navigation: navigation, settings: f.settings, sources: sources, maintenant: CaptureMural.instantFige,
                               feuxDessines: true)
    }

    private func capturer(_ nom: String, _ etat: EtatBibliotheque?, plugins: ModelePlugins, catalogue: ModeleCatalogue,
                          mur: ModeleDispositionMur, fiche: String? = nil, anglaisAussi: Bool = false,
                          langues: [Langue]? = nil) throws {
        let fichier = try XCTUnwrap(Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings")
            ?? Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings", subdirectory: "en.lproj"))
        for langue in langues ?? (anglaisAussi ? [.francais, .anglais] : [.francais]) {
            Traduction.poser(langue, table: Traduction.lire(fichier) ?? [:])
            for sombre in [false, true] {
                let v = vue(etat, plugins: plugins, catalogue: catalogue, mur: mur,
                            navigation: NavigationReglages(cible: CibleReglages(.plugins, fiche: fiche)))
                _ = try CaptureFenetre.pngSansBarre(v, taille: taille,
                                                    nom: "\(nom)\(langue == .anglais ? "-en" : "")-\(sombre ? "sombre" : "clair").png",
                                                    dans: DossierSnapshots.url("ajout"), sombre: sombre, attente: 1.5)
            }
        }
        Traduction.poser(.francais, table: [:])
    }

    private func galerie() async throws -> ModeleCatalogue {
        let m = catalogueFictif.modele()
        try catalogueFictif.servir([
            try catalogueFictif.publier(id: "actualites", nom: "Actualités du jour", version: "1.0.0", hotes: ["actus.exemple.invalid"]),
            try catalogueFictif.publier(id: "bourse", nom: "Bourse du jour", version: "2.0.0", hotes: ["cotes.exemple.invalid"]),
            try catalogueFictif.publier(id: "recettes", nom: "Recette du jour", version: "0.3.0", hotes: ["recettes.exemple.invalid"]),
        ])
        await m.lire(.ouverture, maintenant: MondeCatalogue.heure)
        return m
    }

    func testPageRechercheEtFiche() async throws {
        let m = try await galerie()
        let ajout = ModeleAjoutPlugin(catalogue: m, plugins: catalogueFictif.plugins, mur: f.sources.mur, ajouterUnite: { _ in })
        let etat = EtatBibliotheque(ajout: ajout)
        let c = { (nom: String, fiche: String?, anglais: Bool) in
            try self.capturer(nom, etat, plugins: self.catalogueFictif.plugins, catalogue: m, mur: self.f.sources.mur, fiche: fiche,
                              anglaisAussi: anglais)
        }
        try c("page", nil, true)
        etat.recherche = "recette"
        try c("recherche", nil, false)
        etat.recherche = "zzzz"
        try c("rien-trouve", nil, false)
        etat.recherche = ""
        etat.onglet = .surLeMur
        try c("sur-mon-mur", nil, false)
        etat.onglet = .decouvrir
        await ajout.ouvrir("recettes")
        try c("fiche", "plugin:recettes", false)
        // Les phrases de la fiche s'écrivent à l'ouverture : en anglais, elle se rouvre en anglais.
        let table = try XCTUnwrap(Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings")
            ?? Fonts.bundleRessources()?.url(forResource: "en", withExtension: "strings", subdirectory: "en.lproj"))
        Traduction.poser(.anglais, table: Traduction.lire(table) ?? [:])
        await ajout.quitter()
        await ajout.ouvrir("recettes")
        try capturer("fiche", etat, plugins: catalogueFictif.plugins, catalogue: m, mur: f.sources.mur, fiche: "plugin:recettes",
                     langues: [.anglais])
    }

    func testFichesAVerifierEtProgramme() async throws {
        try ecrire("curieux", #"""
        {"schema":2,"id":"curieux","nom":"Relevé curieux","version":"1.0.0","composant":"stat","formes":["small","medium"],"relecture_s":60,
         "transport":{"type":"http","url":"https://releves.exemple.invalid/a","entetes":{"X-Action":"ouvrir"}}}
        """#)
        try ecrire("script", #"""
        {"schema":2,"id":"script","nom":"Mon script","version":"1.0.0","composant":"stat","formes":["small"],"relecture_s":60,
         "transport":{"type":"exec","argv":["{dossier}/lire.sh"]}}
        """#)
        let script = monde.banc.dossier("script").appendingPathComponent("lire.sh")
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        await monde.plugins.decouvrir()
        for (id, nom) in [("curieux", "fiche-a-verifier"), ("script", "fiche-programme")] {
            let ouvert = await monde.ajout.ouvrir(id)
            XCTAssertTrue(ouvert, id)
            try capturer(nom, EtatBibliotheque(ajout: monde.ajout), plugins: monde.plugins, catalogue: monde.ajout.catalogue,
                         mur: monde.mur, fiche: "plugin:\(id)")
        }
    }

    func testConnecterEtPlacer() async throws {
        await monde.plugins.decouvrir()
        monde.declarerAuMur()
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        let etat = EtatBibliotheque(ajout: monde.ajout)
        func c(_ nom: String, anglais: Bool = false) throws {
            try capturer(nom, etat, plugins: monde.plugins, catalogue: monde.ajout.catalogue, mur: monde.mur, fiche: "plugin:lampes",
                         anglaisAussi: anglais)
        }
        try c("connecter-vide", anglais: true)
        monde.ajout.saisir("serveur", "nas.local:8123")
        monde.ajout.saisir(SecretPlugin.cleDeSaisie("cle"), "jeton-fictif-0123456789abcdef")
        let normal = monde.plugins.lecteurEssai

        monde.plugins.lecteurEssai = { _, _, _, _, _, _ in
            try? await Task.sleep(for: .seconds(60))
            return .failure(.sortieVide)
        }
        let enCours = Task { await monde.ajout.essayer() }
        try await Task.sleep(for: .milliseconds(100))
        try c("connecter-essai")
        monde.ajout.retour()
        enCours.cancel()
        await enCours.value
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()

        monde.plugins.lecteurEssai = { _, _, _, _, _, temoin in
            temoin.noter(.reponse(statut: 401, entetes: [], corps: Data()))
            return .failure(.httpStatut(401))
        }
        await monde.ajout.essayer()
        try c("connecter-cle-refusee")
        monde.plugins.lecteurEssai = { _, _, _, _, _, temoin in
            temoin.noter(.injoignable("essai"))
            return .failure(.httpReseau("essai"))
        }
        await monde.ajout.essayer()
        try c("connecter-sans-reponse")
        monde.plugins.lecteurEssai = normal
        await monde.ajout.essayer()
        try c("connecter-trouve")
        monde.ajout.placerSurLeMur()
        try c("placer")
    }

    /// Un mur plein de vraies cartes (des plugins acceptés), plus deux que rien ne sait dessiner : elles gardent une tuile à leur nom.
    func testPlacerMurPlein() async throws {
        try monde.banc.installer("simple")
        let cartes = (0..<24).map { (id: "p\($0)", forme: Forme.large) } + (0..<30).map { (id: "q\($0)", forme: Forme.small) }
        for (rang, c) in cartes.enumerated() {
            try ecrire(c.id, """
            {"schema":2,"id":"\(c.id)","nom":"Carte \(rang + 1)","version":"1.0.0","composant":"stat","formes":["\(c.forme.rawValue)"],"relecture_s":60,
             "transport":{"type":"http","url":"https://cartes.exemple.invalid/\(c.id)"}}
            """)
        }
        await monde.plugins.decouvrir()
        // Les deux premières restent non acceptées : elles sont au mur sans module pour les dessiner.
        for c in cartes.dropFirst(2) {
            let vue = try XCTUnwrap(monde.plugins.entree(c.id)?.empreinte)
            let approuvee = await monde.plugins.approuver(c.id, vue: vue)
            XCTAssertTrue(approuvee, c.id)
        }
        monde.mur.declarer(plugins: Dictionary(uniqueKeysWithValues: cartes.map { (WidgetRef.pluginPrincipal($0.id), [$0.forme]) }))
        // Les petites, en dernier, bouchent les trous que les grandes laissent.
        for c in cartes {
            _ = monde.mur.accueillir(.pluginPrincipal(c.id), formes: [c.forme], plafond: Etendue(colonnes: 6, lignes: 4), version: "1.0.0",
                                     .montrer, attendue: nil)
        }
        await monde.ajout.ouvrir("simple")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.place?.pleine, true)
        try capturer("placer-mur-plein", EtatBibliotheque(ajout: monde.ajout), plugins: monde.plugins, catalogue: monde.ajout.catalogue,
                     mur: monde.mur, fiche: "plugin:simple")
    }

    /// Les passages, six images chacun : grille vers fiche, fiche vers Connecter, Connecter vers le mur. Essai SYNCHRONE : un geste filmé
    /// peut alors attendre le modèle en faisant tourner la boucle principale.
    func testLeVoyageDeLApercu() throws {
        try monde.banc.installer("simple")
        attendre {
            await self.monde.plugins.decouvrir()
            self.monde.declarerAuMur()
        }
        let zone = CGRect(origin: .zero, size: taille)
        let etat = EtatBibliotheque(ajout: monde.ajout)
        func scene(_ navigation: NavigationReglages) -> AnyView {
            AnyView(vue(etat, plugins: monde.plugins, catalogue: monde.ajout.catalogue, mur: monde.mur, navigation: navigation))
        }
        let navigation = NavigationReglages(cible: CibleReglages(.plugins))
        try filmer("voyage-grille-fiche", scene(navigation), zone: zone) { navigation.fiche = "plugin:simple" }
        attendre {
            await self.monde.ajout.quitter()
            await self.monde.ajout.ouvrir("lampes")
            self.monde.ajout.lireLAccord()
        }
        let surLampes = NavigationReglages(cible: CibleReglages(.plugins, fiche: "plugin:lampes"))
        try filmer("voyage-fiche-connecter", scene(surLampes), zone: zone) {
            Task { await self.monde.ajout.accepter() }
            let limite = Date(timeIntervalSinceNow: 5)
            while monde.ajout.etape != .connecter, Date() < limite { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
        }
        XCTAssertEqual(monde.ajout.etape, .connecter)
        monde.ajout.saisir("serveur", "nas.local:8123")
        monde.ajout.saisir(SecretPlugin.cleDeSaisie("cle"), "cle-d-essai")
        attendre { await self.monde.ajout.essayer() }
        try filmer("voyage-connexion-mur", scene(surLampes), zone: zone) { monde.ajout.placerSurLeMur() }
        XCTAssertEqual(monde.ajout.etape, .placer)
    }

    private func attendre(_ travail: @escaping @MainActor () async -> Void) {
        let fini = expectation(description: "modèle")
        Task { @MainActor in
            await travail()
            fini.fulfill()
        }
        wait(for: [fini], timeout: 30)
    }

    private func filmer(_ nom: String, _ racine: AnyView, zone: CGRect, geste: () -> Void) throws {
        let images = try CaptureFilm.filmer(racine, taille: taille, zone: zone, chauffe: 1.2, ralenti: 6, duree: 0.6, geste: geste)
        let pas = max(1, images.count / 6)
        let six = Array(stride(from: 0, to: images.count, by: pas).map { images[$0] }.prefix(6))
        let planche = try CaptureFilm.planche(six, colonnes: 3, largeur: 550)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: planche).representation(using: .png, properties: [:]))
        let dossier = DossierSnapshots.url("ajout")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        try png.write(to: dossier.appendingPathComponent("\(nom).png"))
    }

    private func ecrire(_ id: String, _ manifeste: String) throws { try monde.ecrire(id, manifeste) }

    // MARK: Ce qui vient du dehors de la fenêtre

    /// À Connecter, le lien d'un site ou un clic sur le Dock ne touche ni à l'étape ni à la saisie ; un geste DANS la fenêtre l'emporte.
    /// Essai SYNCHRONE, sur la vraie page : c'est elle qui protège la saisie.
    func testUnLienNEffacePasLaSaisie() throws {
        attendre { try? await self.monde.jusquALaConnexion() }
        XCTAssertEqual(monde.ajout.etape, .connecter)
        let nav = NavigationReglages(cible: CibleReglages(.plugins, fiche: "plugin:lampes"))
        let hote = NSHostingView(rootView: vue(EtatBibliotheque(ajout: monde.ajout), plugins: monde.plugins, catalogue: monde.ajout.catalogue,
                                               mur: monde.mur, navigation: nav))
        hote.frame = NSRect(origin: .zero, size: taille)
        let fenetre = Fenetres.creerPourDessiner(hote)
        fenetre.isReleasedWhenClosed = false
        defer { fenetre.contentView = nil; fenetre.close() }
        func tourner() {
            hote.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        }
        tourner()
        for (nom, cible) in [("lien", CibleReglages.page(.catalogue)), ("Dock", .general)] {
            nav.demander(cible)
            tourner()
            XCTAssertEqual(monde.ajout.etape, .connecter, nom)
            XCTAssertEqual(monde.ajout.brouillon?.saisies["serveur"], "nas.local:8123", nom)
            XCTAssertEqual(nav.section, .plugins, nom)
            XCTAssertEqual(nav.fiche, "plugin:lampes", nom)
        }
        nav.aller(SectionReglages.general)
        tourner()
        XCTAssertEqual(nav.section, .general, "une autre rubrique, choisie dans la fenêtre, l'emporte")
        // (La page ne quitte pas un parcours qu'on lui a donné, comme ici : ce qu'elle quitte elle-même n'est pas éprouvé là.)
        nav.demander(CibleReglages(.connexions))
        XCTAssertEqual(nav.section, .connexions, "plus de saisie : la demande du dehors est suivie")
    }

    /// La vraie page, avec SON parcours : changer de rubrique ou fermer la fenêtre abandonne l'ajout, et rien n'en reste.
    func testChangerDeRubriqueOuFermerLaFenetreAbandonneLAjout() throws {
        var precedent: ModeleAjoutPlugin?
        for ferme in [false, true] {
            attendre { await self.monde.plugins.decouvrir() }
            let nav = NavigationReglages(cible: CibleReglages(.plugins, fiche: "plugin:lampes")), catalogue = monde.ajout.catalogue
            let hote = NSHostingView(rootView: vue(nil, plugins: monde.plugins, catalogue: catalogue, mur: monde.mur, navigation: nav))
            hote.frame = NSRect(origin: .zero, size: taille)
            let fenetre = Fenetres.creerPourDessiner(hote), cadre = "AtelierDashboard.Reglages.refonte"
            fenetre.isReleasedWhenClosed = false
            // Le nom sous lequel la page reconnaît sa fenêtre.
            if ferme { XCTAssertTrue(fenetre.setFrameAutosaveName(cadre)) }
            defer {
                _ = fenetre.setFrameAutosaveName("")
                NSWindow.removeFrame(usingName: cadre)
                fenetre.contentView = nil
                fenetre.close()
            }
            func tourner(jusqua fait: () -> Bool) {
                for _ in 0..<100 where !fait() {
                    hote.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
                }
            }
            // `catalogue.ajout` : le parcours que la page vient d'ouvrir elle-même.
            tourner { catalogue.ajout !== precedent && catalogue.ajout?.sujet?.id == "lampes" }
            let ajout = try XCTUnwrap(catalogue.ajout, "la page a ouvert sa fiche")
            XCTAssertFalse(ajout === monde.ajout || ajout === precedent)
            precedent = ajout
            attendre {
                ajout.lireLAccord()
                await ajout.accepter()
            }
            XCTAssertEqual(ajout.etape, .connecter, ajout.message ?? "")
            ajout.saisir(SecretPlugin.cleDeSaisie("cle"), "jeton-fictif")
            if ferme {
                NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: fenetre)
            } else {
                nav.aller(SectionReglages.general)
            }
            tourner { ajout.etape == .quitte && self.monde.notes.isEmpty }
            XCTAssertEqual(ajout.etape, .quitte, "fenêtre fermée : \(ferme)")
            XCTAssertNil(ajout.brouillon)
            XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .nonApprouve)
            XCTAssertEqual(monde.notes, [])
        }
    }

    // MARK: Où part une clé

    /// Un plugin sans champ d'adresse qui envoie sa clé à deux sites : les deux sont nommés sous la clé, quel que soit l'état de la connexion.
    func testChaqueCleDitTousSesSites() throws {
        let m = try ManifestePlugin.depuis(json: Data(MondeCatalogue.manifeste(id: "double", nom: "Double", version: "1.0.0",
                                                                              hotes: ["a.exemple.invalid", "b.exemple.invalid"], jeton: "Clé").utf8))
        let brouillon = BrouillonExemplaire(retouche: ExemplairePlugin(plugin: "double", id: ExemplairePlugin.principal), sites: .aucun)
        var champ = try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: brouillon, poses: [], connexions: [:]).first)
        for etat in [nil, .aFaire, .attente, .echec("Refusé."), .connectee] as [ConnexionChamp.Etat?] {
            champ.connexion = etat.map { ConnexionChamp(chez: "compte.exemple.invalid", etat: $0) }
            let dit = ConnecterPluginVue.lignes(champ).joined(separator: " ")
            for site in ["a.exemple.invalid", "b.exemple.invalid"] { XCTAssertTrue(dit.contains(site), "\(String(describing: etat)) : \(dit)") }
        }
    }

    /// L'aide de l'auteur sous ses champs, puis « Gérer » quand l'adresse change : la demande, et le même champ refusé.
    func testAideEtAdresseChangee() async throws {
        try ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: #""libelle":"Adresse""#, with: #""libelle":"Adresse","aide":"Celle que ton navigateur ouvre, comme maison.exemple.fr:8123.""#)
            .replacingOccurrences(of: #""libelle":"Clé""#, with: #""libelle":"Clé","aide":"Ouvre ton profil, puis « Sécurité » : crée une clé de longue durée et copie-la.""#))
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        try capturer("e1-connecter-aide", EtatBibliotheque(ajout: monde.ajout), plugins: monde.plugins, catalogue: monde.ajout.catalogue,
                     mur: monde.mur, fiche: "plugin:lampes")

        let p = monde.plugins, id = ExemplairePlugin.principal
        XCTAssertNotNil(p.reglerPourLAjout(plugin: "lampes", id: id, saisies: ["serveur": "nas.local:8123",
                                                                               SecretPlugin.cleDeSaisie("cle"): "cle-fictive"]).exemplaire)
        let formulaires = FormulairesExemplaire()
        formulaires.ouvrir(retouche: try XCTUnwrap(p.exemplaires.de(plugin: "lampes").first), sites: p.sitesDesJetons(plugin: "lampes", id: id))
        formulaires.nommer("lampes", "Salon")
        func gerer(_ nom: String, puis geste: @escaping @MainActor () -> Void = {}) throws {
            var sources = f.sources
            sources.plugins = p
            for sombre in [false, true] {
                let vue = PagesDesUnitesVue(page: .exemplaires(pluginId: "lampes"), retour: {}, settings: f.settings, modele: p, sources: sources,
                                            formulaires: formulaires, maintenant: CaptureMural.instantFige)
                    .frame(width: taille.width, height: taille.height).background(FondReglages()).jetonsReglages(versionTheme: f.settings.versionTheme)
                // Un minuteur : la file principale est tenue par cet essai, elle ne se vide pas pendant la capture.
                RunLoop.main.add(Timer(timeInterval: 0.4, repeats: false) { _ in MainActor.assumeIsolated { geste() } }, forMode: .common)
                _ = try CaptureFenetre.pngSansBarre(vue, taille: taille, nom: "\(nom)-\(sombre ? "sombre" : "clair").png",
                                                    dans: DossierSnapshots.url("ajout"), sombre: sombre, attente: 1)
            }
        }
        try gerer("e1-gerer-aide")
        formulaires.saisir("lampes", cle: "serveur", "ailleurs.exemple.invalid")
        try gerer("e1-gerer-adresse-changee")
        // Refusé PENDANT que la page est à l'écran, comme le bouton le fait : le champ de la clé prend alors le clavier.
        let refus = p.modifierExemplaire(plugin: "lampes", id: id, nom: "Salon", saisies: try XCTUnwrap(formulaires.brouillon("lampes")).saisies).refus
        try gerer("e1-gerer-refus") { formulaires.refuser("lampes", refus) }
        XCTAssertEqual(formulaires.brouillon("lampes")?.rappels[SecretPlugin.cleDeSaisie("cle")], 2, "le refus est arrivé pendant chaque capture")
    }

    /// Accepté, puis changé dans le dossier.
    func testFicheSuspendue() async throws {
        try await monde.approuver("lampes")
        try ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "/api/states", with: "/api/tout"))
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        try capturer("fiche-suspendue", EtatBibliotheque(ajout: monde.ajout), plugins: monde.plugins, catalogue: monde.ajout.catalogue,
                     mur: monde.mur, fiche: "plugin:lampes")
    }
}
