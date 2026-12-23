import XCTest
import MonitorEngine
@testable import AtelierDashboard

// Réglages > Plugins (PLAN §1.10, D-R5 à D-R7, D-R10) : ce que la liste unique et la fiche DISENT. Le plan est pur ; les essais lui
// donnent le registre réel et de vrais plugins dans un dossier jetable. Gardé : trois groupes dans l'ordre, un problème d'abord,
// « Ajouter » pour une unité facultative non ajoutée, un seul bouton plein par fiche, chaque unité du registre une ligne.

@MainActor
final class PlanPluginsTests: XCTestCase {

    private var banc: BancPlugins!

    override func setUpWithError() throws { banc = try BancPlugins.creer() }
    override func tearDown() { banc.nettoyer() }

    private func modele() async -> ModelePlugins {
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              jetons: JetonsPlugin(racine: "fr.exemple.dashboard.test.plan-plugins-\(UUID().uuidString)."),
                              lecteur: { _, _, _, _ in .failure(.sortieVide) })
        await m.decouvrir()
        return m
    }

    private func plan(_ m: ModelePlugins? = nil, ajoutees: Set<String>? = nil, natifs: [UniteNative] = RegistreVersionsNatives.unites) -> PlanPlugins {
        PlanPlugins.calculer(natifs: natifs, plugins: m?.groupes ?? [], ajoutees: ajoutees)
    }

    private func groupe(_ p: PlanPlugins, _ id: PlanPlugins.IdGroupe) -> [PlanPlugins.Ligne] { p.groupes.first { $0.id == id }?.lignes ?? [] }

    // MARK: Les groupes

    func testSansPluginDuDossierIlYADeuxGroupesDansCetOrdre() {
        let p = plan()
        XCTAssertEqual(p.groupes.map(\.titre), ["Ajoutés par toi", "Officiels"])
        XCTAssertEqual(p.aRegler, 0)
    }

    func testLeThemeAtelierEstUnThemeEtPasUnPlugin() {
        XCTAssertNil(plan().fiche("natif:\(PlanVersions.idThemeAtelier)"))
        XCTAssertFalse(plan().lignes.contains { $0.id == "natif:\(PlanVersions.idThemeAtelier)" })
    }

    func testLesOfficielsSontLesUnitesPubliquesEtLAtelierEstAjouteParToi() {
        let p = plan()
        let publiques = RegistreVersionsNatives.unites.filter { $0.portee == .publique && $0.id != PlanVersions.idThemeAtelier }
        let atelier = RegistreVersionsNatives.unites.filter { $0.portee == .atelier }
        XCTAssertEqual(Set(groupe(p, .officiels).map(\.id)), Set(publiques.map { "natif:\($0.id)" }))
        XCTAssertEqual(Set(groupe(p, .ajoutes).map(\.id)), Set(atelier.map { "natif:\($0.id)" }))
        XCTAssertFalse(publiques.isEmpty); XCTAssertFalse(atelier.isEmpty)
    }

    func testMaisonEstOfficielleSansEtreDOffice() throws {
        let p = plan()
        XCTAssertTrue(groupe(p, .officiels).contains { $0.id == "natif:maison" }, "publique : « Officiels », comme la musique")
        let u = try XCTUnwrap(RegistreVersionsNatives.unites.first { $0.id == "maison" })
        XCTAssertFalse(u.dOffice)
    }

    func testChaqueUniteDuRegistreAUneLigneEtUneFiche() throws {
        let p = plan()
        for u in RegistreVersionsNatives.unites where u.id != PlanVersions.idThemeAtelier {
            let ligne = try XCTUnwrap(p.lignes.first { $0.id == "natif:\(u.id)" }, "pas de ligne pour \(u.id)")
            XCTAssertEqual(ligne.version, u.version.texte)
            XCTAssertNil(ligne.droite, "la version est dans la fiche, pas à droite de la liste")
            XCTAssertFalse(ligne.sous.contains(" · "), "une seule information sous le nom de \(u.id) : « \(ligne.sous) »")
            let fiche = try XCTUnwrap(p.fiche(ligne.id))
            XCTAssertEqual(fiche.version, u.version.texte)
            XCTAssertFalse(fiche.nom.isEmpty)
        }
    }

    /// Retour du 30/11 : trop d'étiquettes sur la plupart des plugins. La ligne dit d'où il lit, pas aussi ce qu'il apporte.
    func testLaLigneDUneUniteDitSaSourceSeulement() throws {
        let p = plan()
        let caisse = try XCTUnwrap(RegistreVersionsNatives.unites.first { $0.origine != nil })
        let ligne = try XCTUnwrap(p.lignes.first { $0.id == "natif:\(caisse.id)" })
        XCTAssertEqual(ligne.sous, caisse.origine)
    }

    func testCeQuIlMontreGardeLaFormeSansLesTailles() {
        XCTAssertEqual(PlanPlugins.ceQuIlMontre("une jauge, dans les formes petite, moyenne"), "Une jauge")
        XCTAssertEqual(PlanPlugins.ceQuIlMontre("un chiffre"), "Un chiffre")
        XCTAssertNil(PlanPlugins.ceQuIlMontre(nil))
        XCTAssertNil(PlanPlugins.ceQuIlMontre("  "))
    }

    func testChaqueUniteDuRegistreDitCeQuElleApporte() {
        for u in RegistreVersionsNatives.unites where u.id != PlanVersions.idThemeAtelier {
            XCTAssertNotNil(DeclarationsUnites.apporte(u.id), "« \(u.id) » ne dit pas ce qu'elle apporte")
        }
    }

    // MARK: « Ajouter »

    func testUneUniteFacultativeNonAjouteeMontreAjouterAuLieuDeSesReglages() throws {
        let sansMaison = plan(ajoutees: [])
        let f = try XCTUnwrap(sansMaison.fiche("natif:maison"))
        XCTAssertEqual(f.gestes, [.ajouter])
        XCTAssertTrue(f.gestes[0].estPrincipal)
        XCTAssertEqual(f.reglages, [])
        XCTAssertEqual(f.legende, "pas encore ajoutée")
        XCTAssertEqual(try XCTUnwrap(sansMaison.lignes.first { $0.id == "natif:maison" }).sous, "Pas encore ajouté")
    }

    func testUneUniteDOfficeNEstJamaisProposeeALAjout() throws {
        let p = plan(ajoutees: [])
        for id in ["horloge", "meteo", "musique", "rdv", "services"] {
            let f = try XCTUnwrap(p.fiche("natif:\(id)"))
            XCTAssertEqual(f.gestes, [], "« \(id) » est d'office : ni Ajouter ni Retirer")
            XCTAssertNotEqual(f.legende, "pas encore ajoutée")
        }
    }

    func testRienDeChoisiVeutDireToutEstAjoute() throws {
        let p = plan(ajoutees: nil)
        let f = try XCTUnwrap(p.fiche("natif:maison"))
        XCTAssertEqual(f.gestes, [.retirer])
        XCTAssertEqual(f.legende, "ajoutée")
        // La caisse n'est pas là d'office (retour : « un plugin comme tous les autres ») : elle se retire aussi.
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:caisse")).gestes, [.retirer])
    }

    func testAjouterRendLesReglagesDeLUnite() throws {
        let f = try XCTUnwrap(plan(ajoutees: ["maison"]).fiche("natif:maison"))
        XCTAssertEqual(f.gestes, [.retirer])
    }

    // MARK: Les pages de réglages d'une unité

    func testLesReglagesDUneUniteSontOuvertsDepuisSaFiche() throws {
        let p = plan()
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:musique")).reglages.map(\.id), ["musique"])
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:services")).reglages.map(\.id), ["services"])
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:raccourcis")).reglages.map(\.id), ["raccourcis"])
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:caisse")).reglages.map(\.id), ["caisse"])
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:horloge")).reglages, [])
    }

    func testUnePageDeReglagesRamenaASaFiche() {
        for page in DeclarationsUnites.toutesLesPages {
            let cible = CibleReglages.page(page)
            XCTAssertEqual(cible.section, .plugins)
            XCTAssertEqual(cible.sousPage, page)
            XCTAssertEqual(cible.fiche, "natif:\(page.uniteId ?? "?")")
            // « cookies » attend son unité (R5) : jamais une page dont la fiche manque à l'arrivée.
            XCTAssertTrue(plan().fiche(cible.fiche) != nil || page.uniteId == "cookies", "la fiche de « \(page.id) » existe")
        }
    }

    func testLesLiensDirectsDAvantLaRefonteOuvrentLaFicheEtLaPage() {
        XCTAssertEqual(CibleReglages.services, CibleReglages(.plugins, fiche: "natif:services", sousPage: SousPageReglages.services))
        // Celui des cookies : avec son unité, dans `ModuleCookiesTests` (P2c).
    }

    func testLesPagesDeclareesSontOuvertesParLeursUnites() {
        var vues: Set<String> = []
        for u in RegistreVersionsNatives.unites { for p in DeclarationsUnites.pages(pourUnite: u.id) { vues.insert(p.id) } }
        // « cookies » et « autorisations » attendent leur unité (ajoutée avec la page, R5) : jamais une page sans fiche à l'arrivée.
        let attendues = Set(DeclarationsUnites.toutesLesPages.map(\.id)).subtracting(["cookies", "autorisations"])
        XCTAssertTrue(attendues.isSubset(of: vues), "des pages ne sont ouvertes par aucune fiche : \(attendues.subtracting(vues))")
    }

    /// Ajoutée, la fiche d'une unité ouvre TOUTES les pages déclarées pour elle, dans l'ordre de la table : les cookies ouvrent
    /// la synchronisation PUIS les autorisations macOS qu'elle demande. Sans ce témoin, « Autorisations » pouvait disparaître de
    /// sa fiche en silence : `ReglagesAtteignablesTests` monte la page par son lien direct, pas par la fiche.
    func testLaFicheDUneUniteAjouteeOuvreToutesSesPages() throws {
        let unites = Set(DeclarationsUnites.toutesLesPages.compactMap(\.uniteId))
        let p = plan(ajoutees: unites)
        for id in unites.sorted() {
            let f = try XCTUnwrap(p.fiche("natif:\(id)"), id)
            XCTAssertEqual(f.reglages.map(\.id), DeclarationsUnites.toutesLesPages.filter { $0.uniteId == id }.map(\.id), id)
        }
        XCTAssertEqual(try XCTUnwrap(p.fiche("natif:cookies")).reglages.map(\.id), ["cookies", "autorisations"])
    }

    /// La caisse : de l'atelier (donc jamais d'office) ET dotée d'une page de réglages. Pas ajoutée : « Ajouter »
    /// au lieu de ses réglages ; ajoutée : ses réglages, « Retirer », et elle se dit « installée » (pas « ajoutée »,
    /// mot des officiels facultatifs comme la maison).
    func testUneUniteDeLAtelierAvecDesReglagesNeLesMontreQuAjoutee() throws {
        let caisse = try XCTUnwrap(RegistreVersionsNatives.unites.first { $0.id == "caisse" })
        XCTAssertEqual(caisse.portee, .atelier)
        XCTAssertFalse(DeclarationsUnites.pages(pourUnite: "caisse").isEmpty, "le témoin a besoin d'une unité AVEC des réglages")

        let absente = try XCTUnwrap(plan(ajoutees: []).fiche("natif:caisse"))
        XCTAssertEqual(absente.reglages, [])
        XCTAssertEqual(absente.gestes, [.ajouter])
        XCTAssertEqual(absente.legende, "pas encore ajoutée")

        let presente = try XCTUnwrap(plan(ajoutees: ["caisse"]).fiche("natif:caisse"))
        XCTAssertEqual(presente.reglages, DeclarationsUnites.pages(pourUnite: "caisse"))
        XCTAssertEqual(presente.gestes, [.retirer])
        XCTAssertEqual(presente.legende, "installée")
        XCTAssertEqual(try XCTUnwrap(plan(ajoutees: ["maison"]).fiche("natif:maison")).legende, "ajoutée")
    }

    // MARK: Un plugin du dossier

    func testUnPluginJamaisApprouveAttendUneDecisionEtComptePourLeBadge() async throws {
        try banc.installer("sonde", nom: "Sonde", version: "1.2.0")
        let m = await modele()
        let p = plan(m)
        XCTAssertEqual(p.aRegler, 1)
        let ligne = try XCTUnwrap(groupe(p, .aRegler).first)
        XCTAssertEqual(ligne.id, "plugin:sonde")
        XCTAssertEqual(ligne.sous, "Attend ton accord")
        XCTAssertTrue(ligne.probleme)
        XCTAssertEqual(ligne.version, "1.2.0")
        let f = try XCTUnwrap(p.fiche(ligne.id))
        XCTAssertEqual(f.gestes, [.approuver(libelle: "Approuver la 1.2.0"), .refuser])
        XCTAssertEqual(f.gestes.filter(\.estPrincipal).count, 1, "un seul bouton plein par fiche")
        XCTAssertEqual(f.avis?.titre, "Attend ton accord")
        XCTAssertEqual(f.genre, .dossier(pluginId: "sonde"))
    }

    func testUnPluginApprouveTourneEtSeDesactive() async throws {
        try banc.installer("sonde", version: "1.2.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        let p = plan(m)
        XCTAssertEqual(p.aRegler, 0)
        let ligne = try XCTUnwrap(groupe(p, .ajoutes).first { $0.id == "plugin:sonde" })
        let attendu = PlanPlugins.ceQuIlMontre(PlanApprobationPlugin.calculer(m.entrees[0]).affichage) ?? "Actif"
        XCTAssertEqual(ligne.sous, attendu, "l'état normal ne se dit pas : la ligne dit ce qu'il montre")
        XCTAssertNil(ligne.droite)
        XCTAssertFalse(ligne.probleme)
        let f = try XCTUnwrap(p.fiche(ligne.id))
        XCTAssertEqual(f.gestes, [.desactiver, .relire, .oublier])
        XCTAssertNil(f.avis)
        XCTAssertEqual(f.duo.first { $0.libelle == "Approuvée" }?.valeur, "1.2.0")
        XCTAssertEqual(f.gestes.filter(\.estPrincipal).count, 0, "rien à décider : aucun bouton plein")
    }

    /// Approuvé et actif, mais un exemplaire a été réglé par une version plus récente que celle installée : c'est un problème
    /// sur lequel agir (« à régler »), alors que l'état d'approbation seul dirait « Actif ».
    func testUnExemplairePlusRecentFaitPasserUnPluginApprouveARegler() async throws {
        try banc.installer("sonde", version: "1.0.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        var e = try XCTUnwrap(m.entrees.first)
        // Contrôle positif : sans l'exemplaire, il est actif et ne demande rien.
        XCTAssertFalse(try XCTUnwrap(groupe(plan(m), .ajoutes).first { $0.id == "plugin:sonde" }).probleme)
        e.exemplaire = ExemplairePlugin(plugin: "sonde", id: "salon", nom: "Salon", versionPosee: "9.0.0")
        let p = PlanPlugins.calculer(natifs: RegistreVersionsNatives.unites, plugins: [[e]], ajoutees: nil)
        let ligne = try XCTUnwrap(groupe(p, .aRegler).first { $0.id == "plugin:sonde" })
        XCTAssertEqual(ligne.sous, "Un exemplaire est plus récent que le plugin")
        XCTAssertTrue(ligne.probleme)
        XCTAssertEqual(p.aRegler, 1)
    }

    /// Un plugin qui déclare des réglages ne les ouvre qu'une fois approuvé : avant, rien ne dit à la personne de remplir ce
    /// qu'un code qu'elle n'a pas accepté va lire.
    func testLesReglagesDUnPluginNApparaissentQuApresSonAccord() async throws {
        try banc.installer("sonde", version: "1.0.0")
        try banc.modifierManifeste("sonde") {
            $0["schema"] = 2
            $0["reglages"] = [["cle": "serveur", "type": "adresse", "libelle": "Serveur", "requis": false]]
        }
        let m = await modele()
        XCTAssertEqual(try XCTUnwrap(plan(m).fiche("plugin:sonde")).reglages, [], "pas approuvé : aucun réglage")
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        XCTAssertEqual(try XCTUnwrap(plan(m).fiche("plugin:sonde")).reglages, [SousPageReglages.exemplaires(pluginId: "sonde")])
    }

    func testUneDescenteDemandeUnAccordAPartEtNommeLesDeuxVersions() async throws {
        try banc.installer("sonde", version: "2.0.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        try banc.modifierManifeste("sonde") { $0["version"] = "1.0.0" }
        await m.decouvrir()
        let p = plan(m)
        let ligne = try XCTUnwrap(groupe(p, .aRegler).first)
        XCTAssertEqual(ligne.sous, "Plus ancienne que la version approuvée")
        let f = try XCTUnwrap(p.fiche(ligne.id))
        XCTAssertEqual(f.gestes.first, .approuver(libelle: "Approuver la 1.0.0"))
        XCTAssertNotNil(f.caseDescente, "la case « geste explicite » reste")
        XCTAssertTrue(try XCTUnwrap(f.avis).phrase.contains("2.0.0"))
        XCTAssertTrue(try XCTUnwrap(f.avis).phrase.contains("1.0.0"))
        // La phrase de la descente est dans l'avis et la case ; en puce, elle se dirait une troisième fois (capture du 23/11).
        XCTAssertEqual(f.phrases, [])
        let v = PlanVersions.calculer(natifs: [], plugins: m.groupes, themes: .vide, gabarits: .vide)
        XCTAssertFalse(try XCTUnwrap(v.fiche("plugin:sonde")).phrases.isEmpty, "témoin : PlanVersions a bien une phrase à taire")
    }

    func testUnPluginModifieDepuisSonAccordRedemandeSonAccord() async throws {
        try banc.installer("sonde", version: "1.0.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        try banc.modifierManifeste("sonde") { $0["relecture_s"] = 300 }
        await m.decouvrir()
        let p = plan(m)
        let ligne = try XCTUnwrap(groupe(p, .aRegler).first)
        XCTAssertEqual(ligne.sous, "A changé depuis ton accord")
        let f = try XCTUnwrap(p.fiche(ligne.id))
        XCTAssertEqual(f.gestes, [.approuver(libelle: "Approuver ce qui a changé"), .refuser, .oublier])
        XCTAssertNil(f.caseDescente)
    }

    func testUnManifesteIllisibleDitRefuseALaPlaceDeLaVersion() async throws {
        let d = banc.dossier("casse")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data("{ pas du json".utf8).write(to: d.appendingPathComponent("plugin.json"))
        let m = await modele()
        let p = plan(m)
        let ligne = try XCTUnwrap(groupe(p, .aRegler).first { $0.id == "plugin:casse" })
        XCTAssertEqual(ligne.version, "refusé")
        XCTAssertTrue(ligne.versionRefusee)
        XCTAssertEqual(ligne.droite, "refusé", "le seul mot qui reste à droite de la liste")
        XCTAssertEqual(ligne.sous, "Manifeste refusé")
        XCTAssertEqual(try XCTUnwrap(p.fiche(ligne.id)).gestes, [], "rien à approuver : il n'y a pas de manifeste")
        let f = try XCTUnwrap(p.fiche(ligne.id))
        let avis = try XCTUnwrap(f.avis)
        XCTAssertFalse(f.phrases.contains(avis.phrase), "l'avis dit déjà la raison : \(f.phrases)")
        let v = PlanVersions.calculer(natifs: [], plugins: m.groupes, themes: .vide, gabarits: .vide)
        XCTAssertTrue(try XCTUnwrap(v.fiche("plugin:casse")).phrases.contains(avis.phrase), "témoin : PlanVersions la dit")
    }

    func testUnPluginRefuseNeSignaleRienEtSeReprend() async throws {
        try banc.installer("sonde", version: "1.0.0")
        let m = await modele()
        await m.refuser("sonde")
        let p = plan(m)
        XCTAssertEqual(p.aRegler, 0, "un refus de la personne n'est pas un problème")
        let ligne = try XCTUnwrap(groupe(p, .ajoutes).first { $0.id == "plugin:sonde" })
        XCTAssertEqual(ligne.sous, "Refusé par toi")
        XCTAssertEqual(ligne.version, "1.0.0")
        XCTAssertEqual(try XCTUnwrap(p.fiche(ligne.id)).gestes, [.revenirSurRefus])
    }

    func testUnPluginDesactiveSeReactive() async throws {
        try banc.installer("sonde", version: "1.0.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("sonde", vue: try XCTUnwrap(m.entrees[0].empreinte)))
        await m.regler("sonde", actif: false)
        let p = plan(m)
        let ligne = try XCTUnwrap(groupe(p, .ajoutes).first { $0.id == "plugin:sonde" })
        XCTAssertEqual(ligne.sous, "Désactivé")
        XCTAssertEqual(try XCTUnwrap(p.fiche(ligne.id)).gestes, [.activer, .oublier])
    }

    // MARK: L'ordre

    func testLesProblemesPassentAvantEtLeResteSuitLOrdreAlphabetique() async throws {
        try banc.installer("zeta", nom: "Zéta", version: "1.0.0")
        try banc.installer("alpha", nom: "Alpha", version: "1.0.0")
        try banc.installer("beta", nom: "Bêta", version: "1.0.0")
        let m = await modele()
        await XCTAssertTrueAsync(await m.approuver("alpha", vue: try XCTUnwrap(m.entree("alpha")?.empreinte)))
        await XCTAssertTrueAsync(await m.approuver("beta", vue: try XCTUnwrap(m.entree("beta")?.empreinte)))
        let p = plan(m)
        XCTAssertEqual(groupe(p, .aRegler).map(\.id), ["plugin:zeta"])
        // Alpha et Bêta sont à égalité (aucun problème) : alphabétique, accent ignoré, et les deux précèdent « Zéta » (qui est au
        // groupe « À régler »). Les unités de l'atelier partagent le groupe « Ajoutés par toi » et suivent l'ordre du français.
        let noms = groupe(p, .ajoutes).map(\.nom)
        let (ia, ib) = (try XCTUnwrap(noms.firstIndex(of: "Alpha")), try XCTUnwrap(noms.firstIndex(of: "Bêta")))
        XCTAssertLessThan(ia, ib)
        XCTAssertFalse(noms.contains("Zéta"))
    }

    func testChaqueNomEstAssaini() async throws {
        try banc.installer("sonde", nom: "Son\u{202E}de", version: "1.0.0")
        let m = await modele()
        let ligne = try XCTUnwrap(plan(m).lignes.first { $0.id == "plugin:sonde" })
        XCTAssertFalse(ligne.nom.unicodeScalars.contains("\u{202E}"), "un nom de plugin ne retourne pas le texte")
    }

    /// La planche : « Lampe fictive » et « Météo marine » (une décision à prendre) avant « ancien-venu » (un manifeste refusé, sans geste),
    /// quoique « ancien-venu » vienne le premier par l'alphabet. Chaque classe garde son ordre alphabétique.
    func testUnManifesteRefuseVientApresLesProblemesSurLesquelsOnAgit() {
        let refuse = PlanPlugins.Ligne(id: "plugin:ancien-venu", nom: "ancien-venu", sous: "Manifeste refusé", probleme: true,
                                       version: "refusé", versionRefusee: true)
        let lampe = PlanPlugins.Ligne(id: "plugin:lampe", nom: "Lampe fictive", sous: "", probleme: true,
                                      version: "1.0.0", versionRefusee: false)
        let meteo = PlanPlugins.Ligne(id: "plugin:meteo", nom: "Météo marine", sous: "", probleme: true,
                                      version: "0.3.0-beta.2", versionRefusee: false)
        let calme = PlanPlugins.Ligne(id: "plugin:agenda", nom: "Agenda", sous: "", probleme: false, version: "1.0.0", versionRefusee: false)
        XCTAssertEqual(PlanPlugins.ordonner([calme, refuse, meteo, lampe]).map(\.id),
                       ["plugin:lampe", "plugin:meteo", "plugin:ancien-venu", "plugin:agenda"])
    }

    func testOrdonnerEstStableSurDeuxNomsIdentiques() {
        let a = PlanPlugins.Ligne(id: "b", nom: "Même", sous: "", probleme: false, version: "1.0.0", versionRefusee: false)
        let b = PlanPlugins.Ligne(id: "a", nom: "Même", sous: "", probleme: false, version: "1.0.0", versionRefusee: false)
        XCTAssertEqual(PlanPlugins.ordonner([a, b]).map(\.id), ["a", "b"])
        XCTAssertEqual(PlanPlugins.ordonner([b, a]).map(\.id), ["a", "b"])
    }

    /// « casse et accents ignorés » : « Écran » et « Ecran » sont le MÊME nom pour l'ordre, départagés par
    /// l'identifiant (sans l'option, le français range « Ecran » avant « Écran » et l'identifiant ne joue plus).
    func testLesAccentsNeDepartagentPasDeuxNoms() {
        let accent = PlanPlugins.Ligne(id: "a", nom: "Écran", sous: "", probleme: false, version: "1.0.0", versionRefusee: false)
        let sans = PlanPlugins.Ligne(id: "b", nom: "Ecran", sous: "", probleme: false, version: "1.0.0", versionRefusee: false)
        XCTAssertEqual(PlanPlugins.ordonner([sans, accent]).map(\.id), ["a", "b"])
        XCTAssertEqual(PlanPlugins.ordonner([accent, sans]).map(\.id), ["a", "b"])
    }

    func testEstAjouteeParRegle() throws {
        let maison = try XCTUnwrap(RegistreVersionsNatives.unites.first { $0.id == "maison" })
        let horloge = try XCTUnwrap(RegistreVersionsNatives.unites.first { $0.id == "horloge" })
        XCTAssertTrue(PlanPlugins.estAjoutee(maison, nil))
        XCTAssertTrue(PlanPlugins.estAjoutee(maison, ["maison"]))
        XCTAssertFalse(PlanPlugins.estAjoutee(maison, []))
        XCTAssertFalse(PlanPlugins.estAjoutee(maison, ["autre"]))
        XCTAssertTrue(PlanPlugins.estAjoutee(horloge, []), "d'office : toujours ajoutée")
    }
}

// MARK: - Les déclarations des unités

/// Ce que `DeclarationsUnites` dit ne contredit pas le registre : une ligne dont l'unité n'existe plus ferait fuir une unité de
/// l'atelier dans un Dashboard publié (V4), ou montrerait une page sans fiche.
final class GardeDeclarationsUnitesTests: XCTestCase {
    private var ids: Set<String> { Set(RegistreVersionsNatives.unites.map(\.id)) }

    /// Bibliothèque de connecteurs (30/11) : une unité déclare des connecteurs du REGISTRE, et une unité du registre.
    func testChaqueBesoinNommeUneUniteEtUnConnecteurConnus() {
        let connus = Set(RegistreConnecteurs.livres.map(\.id))
        for (unite, besoins) in DeclarationsUnites.besoins {
            XCTAssertTrue(ids.contains(unite), "« \(unite) » déclare un connecteur sans être au registre")
            XCTAssertFalse(besoins.isEmpty, "« \(unite) » : une déclaration vide ne dit rien")
            for b in besoins {
                XCTAssertTrue(connus.contains(b.connecteur), "« \(unite) » demande « \(b.connecteur) », inconnu du registre")
                XCTAssertFalse(b.usage.isEmpty)
            }
        }
        for (connecteur, unite) in DeclarationsUnites.reautorisation {
            XCTAssertTrue(connus.contains(connecteur)); XCTAssertTrue(ids.contains(unite))
            XCTAssertTrue(DeclarationsUnites.besoins(pourUnite: unite).contains { $0.connecteur == connecteur },
                          "« \(unite) » offre un chemin pour « \(connecteur) » sans le déclarer")
        }
        // Les quatre comptes d'avant gardent leurs utilisateurs (Square : la caisse ET les rendez-vous de l'atelier).
        let square = DeclarationsUnites.besoins.filter { $0.value.contains { $0.connecteur == .square } }.keys
        XCTAssertEqual(Set(square), ["caisse", "rdv-square"])
    }

    func testChaquePageDeclareeAUnIdentifiantUnique() {
        let pages = DeclarationsUnites.toutesLesPages
        XCTAssertEqual(Set(pages.map(\.id)).count, pages.count)
        for p in pages { XCTAssertFalse(p.titre.isEmpty); XCTAssertFalse(p.resume.isEmpty) }
    }

    func testChaquePhraseApporteEstPourUneUniteDuRegistreOuLeFutur() {
        // Une phrase pour une unité que le registre n'a pas (encore) n'est tolérée que pour « cookies » (R5 l'ajoute avec sa page).
        for id in DeclarationsUnites.apporte.keys where !ids.contains(id) {
            XCTAssertEqual(id, "cookies", "« \(id) » : une phrase pour une unité inconnue")
        }
    }

    func testUnePagePasseParSonUnite() {
        for p in DeclarationsUnites.toutesLesPages {
            let u = p.uniteId
            XCTAssertNotNil(u)
            XCTAssertTrue(ids.contains(u ?? "") || u == "cookies", "la page « \(p.id) » est portée par « \(u ?? "?") », absente du registre")
        }
    }
}
