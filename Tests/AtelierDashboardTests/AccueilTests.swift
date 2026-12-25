import XCTest
@testable import AtelierDashboard
import MonitorEngine

// L'accueil du premier démarrage (#72, PLAN.md A6) : l'état « composé » du mur (fichier absent, existant sans le champ,
// illisible, réécritures qui le portent), la place d'une carte acceptée, le plan des étapes, l'écran de la fenêtre, et le
// parcours du modèle avec des DOUBLES (position, géocodage, calendrier) : aucune épreuve ne touche CoreLocation, EventKit ni
// le réseau. Tout se joue dans un dossier jetable, jamais le `mur.json` de la personne.
@MainActor
final class AccueilTests: XCTestCase {

    private var dossier: URL!
    private var fichier: URL { dossier.appendingPathComponent("mur.json") }
    private var magasin: MagasinDispositionMur { MagasinDispositionMur(fichier: fichier) }
    private var suite: String!
    private var defaults: UserDefaults!

    private let musique = WidgetRef.natif(.spotify)
    private let rdv = WidgetRef.natif(.rdv)
    private let declarations = FormesNatives.declarations

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("accueil-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        suite = "fr.exemple.dashboard.test.accueil-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dossier)
        defaults.removePersistentDomain(forName: suite)
    }

    private func mur() -> ModeleDispositionMur { ModeleDispositionMur(magasin: magasin, preferencesP3: nil) }

    private func racine() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fichier)) as? [String: Any])
    }

    // MARK: Le fichier : `compose` à la racine, à côté des poses

    func testComposeSEcritALaRacineEtSeRelit() throws {
        let d = DispositionMur.parDefaut(declarations)
        try magasin.ecrire(d, versionsPosees: [musique.cle: "1.2.0"], compose: false)
        let r = try racine()
        XCTAssertEqual(r["compose"] as? Bool, false)
        XCTAssertEqual(r["version"] as? Int, DispositionMur.versionCourante, "la disposition s'encode toujours elle-même")
        XCTAssertEqual(magasin.sonder().compose, false)
        XCTAssertEqual(magasin.sonder().versionsPosees[musique.cle], "1.2.0", "les notes des poses ne sont pas perdues")
        XCTAssertEqual(magasin.lire(), .lu(d, avertissements: []), "un Dashboard qui ignore la clé lit le même mur")

        try magasin.ecrire(d)   // sans compose : le champ n'est pas écrit
        XCTAssertNil(try racine()["compose"])
        XCTAssertNil(magasin.sonder().compose)
        XCTAssertTrue(magasin.sonder().estCompose, "sans le champ : composé")
    }

    func testUnComposeQuiNEstPasUnBooleenNeFermeRien() throws {
        for brut in [#""compose": 0"#, #""compose": "false""#, #""compose": null"#] {
            try Data(#"{"version":2,\#(brut),"poses":[]}"#.utf8).write(to: fichier)
            XCTAssertNil(magasin.sonder().compose, brut)
            XCTAssertTrue(magasin.sonder().estCompose, "\(brut) : dans le doute, composé (l'accueil ne s'ouvre pas)")
        }
    }

    // MARK: Le modèle : absent / existant sans le champ / illisible

    func testFichierAbsentEcritUnMurAComposer() throws {
        let m = mur()
        XCTAssertFalse(m.compose)
        XCTAssertTrue(m.disposition.poses.allSatisfy { $0.page == .masque })
        XCTAssertEqual(try racine()["compose"] as? Bool, false)
    }

    /// LA règle de la migration : le mur d'une installation existante (un fichier d'avant l'accueil, sans le champ) est composé, et il n'est PAS
    /// réécrit pour autant (le champ apparaît à sa prochaine écriture normale, avec la valeur lue).
    func testFichierExistantSansLeChampEstComposeEtPasReecrit() throws {
        try magasin.ecrire(DispositionMur.parDefaut(declarations))
        let avant = try Data(contentsOf: fichier)
        let m = mur()
        XCTAssertTrue(m.compose, "le mur déjà composé n'ouvre jamais l'accueil")
        XCTAssertEqual(try Data(contentsOf: fichier), avant, "lire ne réécrit pas le fichier pour y ajouter le champ")
        m.changerPage(.natif(.services), page: .seconde)   // une écriture normale
        XCTAssertEqual(try racine()["compose"] as? Bool, true, "le champ arrive avec la valeur lue")
    }

    func testFichierIllisibleEstCompose() throws {
        try Data("{ cassé".utf8).write(to: fichier)
        let m = mur()
        XCTAssertTrue(m.compose)
        XCTAssertNotNil(m.avertissement)
    }

    // MARK: Le modèle : ce qui garde `compose: false`, ce qui le rend vrai

    func testUneReecritureParUnPluginNePerdPasCompose() throws {
        let m = mur()
        let plugin = WidgetRef.plugin("ha", exemplaire: "salon")
        m.declarer(plugins: [plugin: [.small]])
        XCTAssertNotNil(m.disposition.pose(plugin), "le plugin a été déclaré (et le fichier réécrit)")
        XCTAssertEqual(try racine()["compose"] as? Bool, false)
        XCTAssertFalse(mur().compose, "relu : toujours à composer")
    }

    func testUnePoseDeLAccueilNeComposePas() throws {
        let m = mur()
        XCTAssertTrue(m.poserParLAccueil(musique, defaut: PoseParDefaut(rang: 0, page: .premiere, colonne: 0, ligne: 0, forme: .large)))
        XCTAssertEqual(m.disposition.pose(musique), PoseWidget(ref: musique, page: .premiere, colonne: 0, ligne: 0, forme: .large))
        XCTAssertFalse(m.compose, "l'accueil interrompu se rouvre au lancement suivant")
        XCTAssertEqual(try racine()["compose"] as? Bool, false)
    }

    func testUnGesteDArrangementEcritComposeLeMur() throws {
        let m = mur()
        m.poserDepuisLeBac(rdv, page: .premiere, colonne: 0, ligne: 0)
        XCTAssertTrue(m.compose)
        XCTAssertEqual(try racine()["compose"] as? Bool, true)
    }

    func testUnGesteRefuseNeComposePas() {
        let m = mur()
        m.deplacer(musique, colonne: 0, ligne: 0)   // hors du mur : refusé
        XCTAssertNotNil(m.dernierRefus)
        XCTAssertFalse(m.compose)
    }

    func testMarquerComposeEcritUneFoisEtRelitLeDehors() throws {
        let m = mur()
        m.marquerCompose()
        XCTAssertTrue(m.compose)
        XCTAssertEqual(try racine()["compose"] as? Bool, true)
        let signature = magasin.signature()
        m.marquerCompose()
        XCTAssertEqual(magasin.signature(), signature, "déjà composé : rien n'est réécrit")

        // Un fichier changé dehors (un agent remet `compose: false` et pose la musique) est relu, jamais écrasé.
        var d = MigrationDispositionMur.aComposer(declarations: m.declarations)
        let i = try XCTUnwrap(d.poses.firstIndex { $0.ref == musique })
        d.poses[i] = PoseWidget(ref: musique, page: .premiere, colonne: 0, ligne: 0, forme: .large)
        try magasin.ecrire(d, compose: false)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: fichier.path)
        m.marquerCompose()
        XCTAssertEqual(m.disposition.pose(musique)?.page, .premiere, "la musique posée dehors est gardée")
        XCTAssertEqual(try racine()["compose"] as? Bool, true)
    }

    // MARK: Où arrive une carte acceptée (pur)

    private let defautRdv = PoseParDefaut(rang: 2, page: .premiere, colonne: 3, ligne: 1, forme: .medium)

    func testUneCarteAccepteeVaASaCaseParDefautSiElleEstLibre() throws {
        let d = MigrationDispositionMur.aComposer(declarations: declarations)
        let r = try PoseAcceptee.poser(d, rdv, defaut: defautRdv, declarations: declarations).get()
        XCTAssertEqual(r.pose(rdv), PoseWidget(ref: rdv, page: .premiere, colonne: 3, ligne: 1, forme: .medium))
        XCTAssertEqual(r.poses.filter { $0.page != .masque }.count, 1, "rien d'autre ne bouge")
    }

    func testCaseParDefautPriseLaPremierePlaceLibre() throws {
        var d = MigrationDispositionMur.aComposer(declarations: declarations)
        let s = try XCTUnwrap(d.poses.firstIndex { $0.ref == .natif(.services) })
        d.poses[s] = PoseWidget(ref: .natif(.services), page: .premiere, colonne: 3, ligne: 1, forme: .medium)
        let r = try PoseAcceptee.poser(d, rdv, defaut: defautRdv, declarations: declarations).get()
        XCTAssertEqual(r.pose(rdv), PoseWidget(ref: rdv, page: .premiere, colonne: 0, ligne: 0, forme: .medium))
        XCTAssertEqual(r.pose(.natif(.services))?.colonne, 3, "la carte déjà là n'est pas poussée")
    }

    func testPlusAucunePlaceRefusEnPhrase() {
        var d = MigrationDispositionMur.aComposer(declarations: declarations)
        // Le mur plein : dix petites cases tenues par des plugins.
        for c in 0..<5 { for l in 0..<2 {
            d.poses.append(PoseWidget(ref: .plugin("p", exemplaire: "\(c)-\(l)"), page: .premiere, colonne: c, ligne: l, forme: .small))
        } }
        guard case .failure(let refus) = PoseAcceptee.poser(d, rdv, defaut: defautRdv, declarations: declarations) else {
            return XCTFail("le mur plein doit refuser")
        }
        XCTAssertEqual(refus, .pageSansPlace(.premiere))
        XCTAssertFalse(refus.phrase.isEmpty)
    }

    func testDejaSurLeMurRienNeBougeEtInconnuRefuse() throws {
        let d = DispositionMur.parDefaut(declarations)
        XCTAssertEqual(try PoseAcceptee.poser(d, musique, defaut: nil, declarations: declarations).get(), d)
        guard case .failure(.inconnu) = PoseAcceptee.poser(d, .natif(WidgetKind(id: "absent")), defaut: nil, declarations: declarations)
        else { return XCTFail("une carte inconnue est refusée") }
    }

    // MARK: Le plan (pur)

    func testLesEtapesDeCeProduitEtLeurNumero() {
        let toutes = PlanAccueil.etapes { _ in true }
        XCTAssertEqual(toutes, [.musique, .meteo, .rendezVous, .fin])
        XCTAssertEqual(PlanAccueil.numero(.musique, dans: toutes), "1 sur 3")
        XCTAssertEqual(PlanAccueil.numero(.rendezVous, dans: toutes), "3 sur 3")
        XCTAssertNil(PlanAccueil.numero(.fin, dans: toutes))
        XCTAssertEqual(PlanAccueil.suivante(.meteo, dans: toutes), .rendezVous)
        XCTAssertEqual(PlanAccueil.suivante(.fin, dans: toutes), .fin)
        // Une build sans rendez-vous ne le propose pas.
        let sansRdv = PlanAccueil.etapes { $0 != .rdv }
        XCTAssertEqual(sansRdv, [.musique, .meteo, .fin])
        XCTAssertEqual(PlanAccueil.numero(.meteo, dans: sansRdv), "2 sur 2")
    }

    func testLeRecapitulatif() {
        let etapes = PlanAccueil.etapes { _ in true }
        let r = PlanAccueil.recapitulatif([.musique: .retenue, .meteo: .retenue, .rendezVous: .repoussee], etapes: etapes,
                                          lieu: "Lyon")
        XCTAssertEqual(r, [.init(titre: "Musique", ou: "sur le mur"), .init(titre: "Météo, Lyon", ou: "sur le mur"),
                           .init(titre: "Rendez-vous", ou: "dans le bac, pour plus tard")])
        XCTAssertEqual(PlanAccueil.recapitulatif([.meteo: .repoussee], etapes: etapes),
                       [.init(titre: "Météo", ou: "sans lieu pour l'instant")], "la météo n'est pas une carte : aucun bac")
        XCTAssertEqual(PlanAccueil.recapitulatif([:], etapes: etapes), [PlanAccueil.rienPourLInstant])
    }

    func testLaPhraseDuMurSansCarte() {
        XCTAssertEqual(PlanAccueil.phraseMurSansCarte(accueilOuvert: true), "Je te propose quelques cartes sur l'écran du Mac.")
        XCTAssertEqual(PlanAccueil.phraseMurSansCarte(accueilOuvert: false), "Appui long pour arranger le mur.")
    }

    // MARK: L'écran de la fenêtre (pur)

    func testLEcranDeLAccueilNEstJamaisLaDalleQuandIlYEnAUnAutre() {
        let dalle = (nom: "Wokyis", taille: CGSize(width: 1280, height: 720))
        let mac = (nom: "Studio Display", taille: CGSize(width: 2560, height: 1440))
        let sansNom = (nom: "Display", taille: CGSize(width: 960, height: 540))
        XCTAssertEqual(EcranAccueil.choisir([mac]), 0, "un écran : lui")
        XCTAssertEqual(EcranAccueil.choisir([dalle, mac]), 1, "deux écrans dont le mur : l'autre, même si la dalle est la première")
        XCTAssertEqual(EcranAccueil.choisir([mac, dalle]), 0)
        XCTAssertEqual(EcranAccueil.choisir([sansNom, mac]), 1, "la dalle reconnue à sa taille")
        XCTAssertEqual(EcranAccueil.choisir([dalle]), 0, "le mur seul : la personne n'a que lui")
        XCTAssertNil(EcranAccueil.choisir([]))
    }

    func testLeCadreEstCentreDansLaZoneVisibleEtReduitSiBesoin() {
        let zone = NSRect(x: 0, y: 40, width: 1440, height: 860)
        XCTAssertEqual(EcranAccueil.cadre(taille: CGSize(width: 620, height: 540), zoneVisible: zone),
                       NSRect(x: 410, y: 200, width: 620, height: 540))
        let petite = NSRect(x: 1440, y: 0, width: 600, height: 400)
        XCTAssertEqual(EcranAccueil.cadre(taille: CGSize(width: 620, height: 540), zoneVisible: petite),
                       NSRect(x: 1440, y: 0, width: 600, height: 400))
    }

    // MARK: Le parcours (doubles)

    private struct Parcours {
        let modele: ModeleAccueil
        let mur: ModeleDispositionMur
        let position: PositionFictive
        let calendrier: CalendrierFactice
        let choix: ChoixCalendrierMac
        let lieux: Boite
        let fermetures: Boite
        let arrangements: Boite
    }

    @MainActor final class Boite { var lieux: [LieuMeteo] = []; var n = 0 }

    private func parcours(position issue: IssuePosition = .refusee, acces: AccesCalendrier = .nonDemande,
                          reponse: AccesCalendrier = .accorde) -> Parcours {
        let m = mur()
        let porte = PositionFictive(issue)
        let cal = CalendrierFactice(acces: acces)
        cal.reponse = reponse
        let choix = ChoixCalendrierMac(defaults: defaults)
        let lieux = Boite(), fermetures = Boite(), arrangements = Boite()
        let modele = ModeleAccueil(
            mur: m, reglerLieu: { lieux.lieux.append($0) },
            position: PositionLieuModele(fournisseur: porte, fuseauDuMac: TimeZone(identifier: "Europe/Paris")!),
            recherche: RechercheLieuModele(geocodage: GeocodageMeteo(aide: "", repondre: { _ in .aucun }),
                                           attente: .zero),
            calendrier: { cal }, choixCalendrier: choix)
        modele.fermer = { fermetures.n += 1 }
        modele.ouvrirArrangement = { arrangements.n += 1 }
        return Parcours(modele: modele, mur: m, position: porte, calendrier: cal, choix: choix, lieux: lieux,
                        fermetures: fermetures, arrangements: arrangements)
    }

    func testChaqueEtapeDitCeQuElleDemandeParLaPhraseDeSaDeclaration() {
        let p = parcours()
        XCTAssertEqual(p.modele.prix, "sans compte")
        XCTAssertEqual(p.modele.prix, DeclarationsUnites.prix(pourUnite: "musique"), "une seule source : la déclaration (A4)")
        p.modele.musique(false)
        XCTAssertEqual(p.modele.prix, "la position du Mac")
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        XCTAssertEqual(p.modele.prix, "ton calendrier")
    }

    func testLeParcoursOuiPartoutPoseLesCartesAuxCasesParDefaut() async throws {
        let annecy = ReperePosition(latitude: 45.89917, longitude: 6.12928, ville: "Annecy", fuseau: "Europe/Paris")
        let p = parcours(position: .trouvee(annecy))
        XCTAssertEqual(p.modele.etape, .musique)
        XCTAssertEqual(p.modele.numero, "1 sur 3")

        p.modele.musique(true)
        XCTAssertEqual(p.mur.disposition.pose(musique), PoseWidget(ref: musique, page: .premiere, colonne: 0, ligne: 0, forme: .large))
        XCTAssertEqual(p.modele.etape, .meteo)

        await p.modele.utiliserPosition()
        XCTAssertEqual(p.position.appels, 1, "une demande unique, par la porte existante")
        XCTAssertEqual(p.lieux.lieux.map(\.nom), ["Annecy"], "le lieu est réglé (arrondi par la règle de Réglages › Météo)")
        XCTAssertEqual(p.lieux.lieux.first?.latitude, 45.9)
        XCTAssertEqual(p.modele.etape, .rendezVous)

        await p.modele.montrerLesRendezVous()
        XCTAssertTrue(p.choix.actif, "« Calendrier du Mac » est choisi comme source")
        XCTAssertEqual(p.calendrier.demandes, 1, "l'accès est demandé au geste de la personne")
        XCTAssertEqual(p.mur.disposition.pose(rdv), PoseWidget(ref: rdv, page: .premiere, colonne: 3, ligne: 1, forme: .medium))
        XCTAssertEqual(p.modele.etape, .fin)
        XCTAssertEqual(p.modele.recapitulatif.map(\.ou), ["sur le mur", "sur le mur", "sur le mur"])
        XCTAssertFalse(p.mur.compose, "pas encore : la fin n'est pas choisie")

        p.modele.arranger()
        XCTAssertTrue(p.mur.compose)
        XCTAssertEqual(p.fermetures.n, 1)
        XCTAssertEqual(p.arrangements.n, 1, "le mode « arranger » s'ouvre sur le mur")
    }

    func testPositionRefuseeLeChampVilleSurPlaceAvecSaRaison() async {
        let p = parcours(position: .refusee)
        p.modele.musique(false)
        await p.modele.utiliserPosition()
        guard case .ville(let raison) = p.modele.meteo else { return XCTFail("le champ ville, sur place") }
        XCTAssertEqual(raison, p.modele.position.phrase)
        XCTAssertNotNil(raison)
        XCTAssertEqual(p.modele.etape, .meteo, "on reste à l'étape, jamais un renvoi vers les Réglages")
        XCTAssertTrue(p.lieux.lieux.isEmpty)

        let lyon = LieuMeteo(nom: "Lyon", latitude: 45.75, longitude: 4.85, fuseau: "Europe/Paris")
        p.modele.choisirLieu(lyon)
        XCTAssertEqual(p.lieux.lieux, [lyon])
        XCTAssertEqual(p.modele.etape, .rendezVous)
        XCTAssertEqual(p.modele.issues[.meteo], .retenue)
        XCTAssertEqual(p.modele.issues[.musique], .repoussee)
        XCTAssertEqual(p.mur.disposition.pose(musique)?.page, .masque, "« Pas besoin » : au bac")
    }

    func testCalendrierRefuseLaCarteResteAuBac() async {
        let p = parcours(reponse: .refuse)
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        await p.modele.montrerLesRendezVous()
        XCTAssertEqual(p.modele.rendezVous, .refuse(.refuse))
        XCTAssertEqual(p.modele.etape, .rendezVous, "le refus est dit avant de continuer")
        XCTAssertEqual(p.mur.disposition.pose(rdv)?.page, .masque)
        p.modele.continuer()
        XCTAssertEqual(p.modele.etape, .fin)
        XCTAssertEqual(p.modele.recapitulatif.last, .init(titre: "Rendez-vous", ou: "dans le bac, pour plus tard"))
        p.modele.terminer()
        XCTAssertTrue(p.mur.compose)
        XCTAssertEqual(p.arrangements.n, 0)
    }

    func testPlusTardNeDemandeRien() {
        let p = parcours()
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        p.modele.rendezVousPlusTard()
        XCTAssertEqual(p.calendrier.demandes, 0)
        XCTAssertFalse(p.choix.actif)
        XCTAssertEqual(p.modele.etape, .fin)
        XCTAssertTrue(p.mur.disposition.poses.allSatisfy { $0.page == .masque }, "rien posé sans un oui abouti")
    }

    // MARK: Revue AVAL #72 (M5, M14, M15, M16, L2, L5)

    /// M5 : la fin ne compose le mur qu'une fois écrit. Une écriture impossible garde l'accueil ouvert et dit pourquoi.
    func testUneFinQuiNePeutPasEcrireGardeLAccueilOuvert() throws {
        let p = parcours()
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        p.modele.rendezVousPlusTard()
        // Le dossier en lecture seule : le fichier temporaire de l'écriture atomique ne peut pas naître.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dossier.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dossier.path) }
        p.modele.terminer()
        XCTAssertFalse(p.mur.compose, "rien d'écrit : le mur n'est pas composé, même en mémoire")
        XCTAssertEqual(p.fermetures.n, 0, "l'accueil reste ouvert")
        XCTAssertNotNil(p.modele.erreurEcriture)
        XCTAssertEqual(p.modele.erreurEcriture, p.mur.erreurEcriture, "la phrase d'écriture du mur, pas une autre")
        p.modele.arranger()
        XCTAssertEqual(p.arrangements.n, 0, "et le mode ne s'ouvre pas sur un mur non enregistré")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dossier.path)
        p.modele.terminer()
        XCTAssertTrue(p.mur.compose)
        XCTAssertEqual(p.fermetures.n, 1)
        XCTAssertNil(p.modele.erreurEcriture)
        XCTAssertEqual(try racine()["compose"] as? Bool, true)
    }

    /// M14 : « Calendrier du Mac » n'est choisi qu'une fois l'accès accordé ; un refus ne change pas le réglage.
    func testUnRefusNeChoisitPasLeCalendrier() async {
        let p = parcours(reponse: .refuse)
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        await p.modele.montrerLesRendezVous()
        XCTAssertFalse(p.choix.actif, "refusé : le réglage n'a pas bougé")
        XCTAssertEqual(p.calendrier.demandes, 1)
    }

    /// Un produit qui demande avant de chercher des paroles pose la question à l'étape Musique, une fois la musique acceptée.
    func testLaQuestionDesParolesVientApresLaMusiqueAcceptee() {
        var reponses: [Bool] = []
        func modele() -> ModeleAccueil {
            ModeleAccueil(mur: mur(), reglerLieu: { _ in }, parolesAChoisir: true, repondreAuxParoles: { reponses.append($0) })
        }
        let oui = modele()
        oui.musique(true)
        XCTAssertTrue(oui.demandeLesParoles)
        XCTAssertEqual(oui.etape, .musique, "la carte se pose après la réponse")
        XCTAssertNil(oui.issues[.musique])
        oui.paroles(false)
        XCTAssertEqual(reponses, [false])
        XCTAssertEqual(oui.etape, .meteo)
        XCTAssertEqual(oui.issues[.musique], .retenue, "refuser les paroles ne refuse pas la musique")

        let sansMusique = modele()
        sansMusique.musique(false)
        XCTAssertFalse(sansMusique.demandeLesParoles)
        XCTAssertEqual(sansMusique.etape, .meteo)
        XCTAssertEqual(reponses, [false])
    }

    /// M15 : une position qui arrive après la fermeture de l'accueil ne règle rien.
    func testUnePositionTardiveApresLaFermetureNeRegleRien() async {
        let annecy = ReperePosition(latitude: 45.89917, longitude: 6.12928, ville: "Annecy", fuseau: "Europe/Paris")
        let m = mur()
        let porte = PositionFictive(.trouvee(annecy), bloquer: true)
        let lieux = Boite()
        let modele = ModeleAccueil(
            mur: m, reglerLieu: { lieux.lieux.append($0) },
            position: PositionLieuModele(fournisseur: porte, fuseauDuMac: TimeZone(identifier: "Europe/Paris")!),
            recherche: RechercheLieuModele(geocodage: GeocodageMeteo(aide: "", repondre: { _ in .aucun }),
                                           attente: .zero),
            calendrier: { CalendrierFactice(acces: .nonDemande) }, choixCalendrier: ChoixCalendrierMac(defaults: defaults))
        modele.musique(false)
        let enVol = Task { await modele.utiliserPosition() }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(porte.appels, 1)
        modele.annuler()   // la fenêtre se ferme
        porte.relacher()
        await enVol.value
        XCTAssertTrue(lieux.lieux.isEmpty, "le lieu n'est pas réglé dans le dos de la personne")
        XCTAssertEqual(modele.etape, .meteo, "l'accueil fermé n'avance plus")
        await modele.utiliserPosition()
        XCTAssertEqual(porte.appels, 1, "fermé : plus aucune demande")
    }

    /// M15 : un accès au calendrier accordé après la fermeture ne choisit rien et ne pose aucune carte.
    func testUnAccesCalendrierTardifApresLaFermetureNePoseRien() async {
        let p = parcours()
        p.calendrier.bloquer = true
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        let enVol = Task { await p.modele.montrerLesRendezVous() }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertEqual(p.calendrier.demandes, 1)
        p.modele.annuler()
        p.calendrier.relacher()
        await enVol.value
        XCTAssertFalse(p.choix.actif)
        XCTAssertEqual(p.mur.disposition.pose(rdv)?.page, .masque)
    }

    /// M16 : rien qui ouvre une invite du système (Apple Events vers Spotify, capture du son) avant un choix : le lecteur n'est lu
    /// que sur un mur composé ou quand la musique y a été acceptée ; et l'étape 1 ne promet plus « Rien à autoriser ».
    func testAucuneInviteAvantUnChoix() throws {
        // Resserrée par R5 (re-revue Codex #72) : mur composé ET musique sur le mur, rien d'autre.
        XCTAssertFalse(PlanAccueil.lireLeLecteur(compose: false, musiqueSurLeMur: false), "accueil en cours, musique pas choisie")
        XCTAssertFalse(PlanAccueil.lireLeLecteur(compose: false, musiqueSurLeMur: true), "acceptée, mais l'accueil n'est pas fini")
        XCTAssertFalse(PlanAccueil.lireLeLecteur(compose: true, musiqueSurLeMur: false), "« Pas besoin » puis fin : jamais lue")
        XCTAssertTrue(PlanAccueil.lireLeLecteur(compose: true, musiqueSurLeMur: true))
        let sources = try SourceNettoyee.sources()
        let vue = try XCTUnwrap(sources.first { $0.relatif == "Sources/AtelierDashboard/UI/Accueil/AccueilVue.swift" })
        XCTAssertFalse(SourceNettoyee.nettoyer(vue.contenu, garderChaines: true).contains("Rien à autoriser"),
                       "faux dans les deux produits (osascript vers Spotify, capture du son)")
        XCTAssertTrue(vue.contenu.contains("PlanAccueil.phraseAutorisationsMusique"))
        let racineVue = try XCTUnwrap(sources.first { $0.relatif == "Sources/AtelierDashboard/UI/RootView.swift" })
        let racine = SourceNettoyee.nettoyer(racineVue.contenu)
        XCTAssertTrue(racine.contains("guard model.lecteurPermis() else"), "la boucle du lecteur passe par la règle")
        XCTAssertTrue(racine.contains("model.lecteurPermis = {"), "la règle est posée pour le premier remplissage aussi (R5)")
        XCTAssertTrue(racine.contains("PlanAccueil.lireLeLecteur(compose: mur.compose"))
    }

    /// R5 : le parcours « Pas besoin » puis la fin : le mur est composé, la musique au bac, le lecteur reste fermé.
    func testPasBesoinPuisLaFinNOuvreJamaisLeLecteur() {
        let p = parcours()
        p.modele.musique(false)
        p.modele.taperUneVille()
        p.modele.pasDeMeteo()
        p.modele.rendezVousPlusTard()
        p.modele.terminer()
        XCTAssertTrue(p.mur.compose)
        XCTAssertFalse(RootView.lecteurPermis(p.mur), "ni Apple Event ni capture du son")
        p.mur.changerPage(musique, page: .premiere)   // posée à la main : là, oui
        XCTAssertTrue(RootView.lecteurPermis(p.mur))
    }

    /// R4 : le bouton rouge et ⌘W ne ferment pas l'accueil si le mur n'a pas pu être écrit composé ; l'erreur est dite.
    func testLaFermetureDuneFenetreQuiNePeutPasEcrireEstRefusee() throws {
        let p = parcours()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dossier.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dossier.path) }
        XCTAssertFalse(p.modele.fermetureDemandee(), "la fenêtre reste ouverte")
        XCTAssertFalse(p.mur.compose)
        XCTAssertNotNil(p.modele.erreurEcriture)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dossier.path)
        XCTAssertTrue(p.modele.fermetureDemandee())
        XCTAssertTrue(p.mur.compose)
        XCTAssertNil(p.modele.erreurEcriture)
        let lignes = SourceNettoyee.code(try XCTUnwrap(SourceNettoyee.sources().first {
            $0.relatif == "Sources/AtelierDashboard/UI/Accueil/FenetreAccueil.swift" }).contenu)
        XCTAssertTrue(lignes.contains("func windowShouldClose(_ sender: NSWindow) -> Bool {"))
        XCTAssertTrue(lignes.contains("modele.fermetureDemandee()"))
    }

    /// R7 : au placement, largeur ET hauteur sont celles VOULUES, réduites à l'écran ; jamais le cadre d'avant (qu'un petit
    /// écran a réduit) ; et la vue se replie (largeur au plus 620) au lieu d'être rognée.
    func testLePlacementRecalculeLargeurEtHauteur() throws {
        let grand = NSRect(x: 0, y: 40, width: 1440, height: 860)
        let petit = NSRect(x: 1440, y: 0, width: 560, height: 380)
        XCTAssertEqual(FenetreAccueil.cadreAuPlacement(hauteurVoulue: 400, zoneVisible: petit).size, CGSize(width: 560, height: 380))
        XCTAssertEqual(FenetreAccueil.cadreAuPlacement(hauteurVoulue: 400, zoneVisible: grand), NSRect(x: 410, y: 270, width: 620, height: 400),
                       "revenue sur un grand écran : sa taille voulue, pas celle du petit")
        XCTAssertEqual(FenetreAccueil.cadreAuPlacement(hauteurVoulue: .nan, zoneVisible: grand).size.height, AccueilVue.taille.height)
        let vue = SourceNettoyee.nettoyer(try XCTUnwrap(SourceNettoyee.sources().first {
            $0.relatif == "Sources/AtelierDashboard/UI/Accueil/AccueilVue.swift" }).contenu)
        XCTAssertTrue(vue.contains(".frame(maxWidth: Self.taille.width)"))
        XCTAssertFalse(vue.contains(".frame(width: Self.taille.width)"), "jamais une largeur fixe plus grande que la fenêtre")
    }

    /// L5 : la fenêtre prend la hauteur de l'étape (marges comprises), bornée ; elle grandit vers le bas, bord haut fixe.
    func testLaFenetrePrendLaHauteurDeLEtape() {
        let marges = AccueilVue.margeHaut + AccueilVue.margeBas
        XCTAssertEqual(PlanAccueil.hauteurFenetre(etape: 300), 300 + marges)
        XCTAssertEqual(PlanAccueil.hauteurFenetre(etape: 900), AccueilVue.taille.height, "jamais plus que la plus grande")
        XCTAssertEqual(PlanAccueil.hauteurFenetre(etape: 40), PlanAccueil.hauteurMinimale)
        XCTAssertEqual(PlanAccueil.hauteurFenetre(etape: .nan), AccueilVue.taille.height)
        let zone = NSRect(x: 0, y: 40, width: 1440, height: 860)
        let cadre = NSRect(x: 410, y: 200, width: 620, height: 540)
        XCTAssertEqual(EcranAccueil.cadreAHauteur(cadre, hauteur: 400, zoneVisible: zone), NSRect(x: 410, y: 340, width: 620, height: 400),
                       "le bord haut (740) ne bouge pas")
        XCTAssertEqual(EcranAccueil.cadreAHauteur(NSRect(x: 0, y: 60, width: 620, height: 300), hauteur: 540, zoneVisible: zone).minY, 40,
                       "elle ne passe jamais sous le bas de l'écran")
        XCTAssertEqual(EcranAccueil.cadreAHauteur(cadre, hauteur: 2000, zoneVisible: zone).height, 860, "bornée à la zone visible")
    }

    /// L2 : « Revoir l'accueil » rechoisit l'écran d'une fenêtre déjà ouverte (lu dans la source : aucune fenêtre dans un test).
    func testRevoirLAccueilRechoisitLEcran() throws {
        let sources = try SourceNettoyee.sources()
        let fenetre = try XCTUnwrap(sources.first { $0.relatif == "Sources/AtelierDashboard/UI/Accueil/FenetreAccueil.swift" })
        let lignes = SourceNettoyee.code(fenetre.contenu)
        let i = try XCTUnwrap(lignes.firstIndex(of: "if let fenetre {"))
        XCTAssertEqual(lignes[i + 1], "placer(fenetre)", "la fenêtre existante est replacée avant d'être montrée")
        XCTAssertTrue(lignes.contains("modele.annuler()"), "fermer la fenêtre annule les demandes en vol (M15)")
    }

    // MARK: L'ouverture (lecture des sources)

    func testLOuvertureAuLancementLitLeBancEtLEtatDuMur() throws {
        let sources = try SourceNettoyee.sources()
        let fenetre = try XCTUnwrap(sources.first { $0.relatif == "Sources/AtelierDashboard/UI/Accueil/FenetreAccueil.swift" })
        let code = SourceNettoyee.nettoyer(fenetre.contenu)
        XCTAssertTrue(code.contains("guard !ModeBanc.actif, !mur.compose else"), "jamais sur un banc, jamais sur un mur composé")
        XCTAssertFalse(code.contains("NSScreen.main"), "l'écran se choisit par `EcranAccueil`, jamais `NSScreen.main`")
        XCTAssertTrue(code.contains("EcranAccueil.choisir("))
        XCTAssertTrue(code.contains("mur.marquerCompose()"), "fermer la fenêtre compose le mur")
    }
}
