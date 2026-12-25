import SwiftUI
import XCTest
@testable import MonitorEngine
@testable import AtelierDashboard

// Le parcours vivant : bibliothèque fausse et signée ici, lecture injectée, trousseau EN MÉMOIRE, mur et dossier jetables. Aucune requête,
// ni le vrai `mur.json`, ni le vrai trousseau.

private let CLE = "jeton-fictif-0123456789abcdef"

/// Un trousseau qui vit le temps d'un essai : par ssh, le vrai est verrouillé.
private final class TrousseauFaux: @unchecked Sendable {
    private let verrou = NSLock()
    private var valeurs: [String: String] = [:]
    /// Les clés, sans leur site ; la marque des sites notés n'est à aucun plugin.
    var contenu: [String] {
        verrou.withLock { valeurs.filter { !$0.key.hasPrefix("essai.sites|") }.values.map { CleRangee(ecriture: $0).valeur } }
    }
    /// Les connexions, en mémoire elles aussi.
    let rangements = RangementsEnMemoire()

    /// Un client neuf à chaque fois, sur le même trousseau : comme une app relancée.
    var jetons: JetonsPlugin {
        JetonsPlugin(racine: "essai.", connexions: ConnexionsPlugins(session: PointDeJetonFictif.session(), fabrique: rangements.fabrique),
                     rangement: RangementJetons(
            lire: { [self] nom, service in verrou.withLock { valeurs["\(service)|\(nom)"] } },
            poser: { [self] valeur, nom, service in verrou.withLock { valeurs["\(service)|\(nom)"] = valeur }; return true },
            effacer: { [self] nom, service in _ = verrou.withLock { valeurs.removeValue(forKey: "\(service)|\(nom)") } },
            existe: { [self] nom, service in verrou.withLock { valeurs["\(service)|\(nom)"] != nil } }),
            viderService: { [self] service in
                verrou.withLock { valeurs = valeurs.filter { !$0.key.hasPrefix(service + "|") } }
                return true
            })
    }
}

/// Ce que la lecture d'essai rendra, et le jeton qu'elle a pu lire.
private final class Serveur: @unchecked Sendable {
    private let verrou = NSLock()
    private var _statut = 200, _jetonsVus: [String?] = []
    var statut: Int { get { verrou.withLock { _statut } } set { verrou.withLock { _statut = newValue } } }
    var jetonsVus: [String?] { verrou.withLock { _jetonsVus } }
    func noter(_ j: String?) { verrou.withLock { _jetonsVus.append(j) } }
}

@MainActor
final class MondeAjout {
    let banc: BancPlugins
    fileprivate let trousseau = TrousseauFaux()
    fileprivate let serveur = Serveur()
    let navigateur = NavigateurFictif()
    let plugins: ModelePlugins
    let mur: ModeleDispositionMur
    let ajout: ModeleAjoutPlugin
    var unitesRendues: [String] = []
    /// Dans son propre dossier : un essai le verrouille sans toucher aux réglages.
    var dossierMur: URL { banc.racine.appendingPathComponent("mur", isDirectory: true) }
    var fichierMur: URL { dossierMur.appendingPathComponent("mur.json") }
    var fichierExemplaires: URL { banc.racine.appendingPathComponent("exemplaires.json") }
    var dossierNotes: URL { banc.racine.appendingPathComponent("ajouts-en-cours", isDirectory: true) }
    var notes: [String] { (try? FileManager.default.contentsOfDirectory(atPath: dossierNotes.path)) ?? [] }

    /// L'app relancée : un modèle neuf sur le même dossier, le même registre et le même trousseau.
    func relancer() -> ModelePlugins {
        ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, jetons: trousseau.jetons,
                      lecteur: { _, _, _, _ in .failure(.httpReseau("essai")) })
    }

    func ecrire(_ id: String, _ manifeste: String) throws {
        let d = banc.dossier(id)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data(manifeste.utf8).write(to: d.appendingPathComponent("plugin.json"))
    }

    /// Accepte ce qui est dans le dossier, sans passer par le parcours : un plugin déjà en service.
    func approuver(_ id: String, alerteEchec: Bool = false) async throws {
        await plugins.decouvrir()
        let vue = try XCTUnwrap(plugins.entree(id)?.empreinte)
        let ok = await plugins.approuver(id, vue: vue, alerteEchec: alerteEchec)
        XCTAssertTrue(ok)
    }

    /// Une carte de lampes, avec une adresse et (ou non) une clé.
    nonisolated static func manifeste(id: String = "lampes", jeton: Bool = true) -> String {
        let secrets = jeton ? #","secrets":[{"nom":"cle","libelle":"Clé","hotes":"adresse:serveur"}]"# : ""
        let entetes = jeton ? #","entetes":{"Authorization":"Bearer {secret.cle}"}"# : ""
        return #"""
        {"schema":2,"id":"\#(id)","nom":"Lampes","version":"1.0.0","composant":"stat","formes":["small","medium"],"relecture_s":60,
         "transport":{"type":"http","url":"{reglage.serveur.origine}/api/states"\#(entetes)},
         "reglages":[{"cle":"serveur","type":"adresse","libelle":"Adresse","requis":true}]\#(secrets)}
        """#
    }

    nonisolated static func reponseRiche(_ entites: [String]) -> String {
        let e = entites.enumerated().map { #"{"composant":"variateur","id":"e\#($0.offset)","libelle":"N\#($0.offset)","variantes":["remplissage"],"etat":{"allume":true,"niveau":63},"entite":"\#($0.element)"}"# }
        return #"{"schema":2,"generated_at_epoch":1,"status":"ok","donnees":{"valeur":"1","libelle":"x"},"actions":[],"commandes_riches":[\#(e.joined(separator: ","))]}"#
    }

    init(murPlein: Bool = false) throws {
        banc = try BancPlugins.creer()
        let d = banc.dossier("lampes")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data(Self.manifeste().utf8).write(to: d.appendingPathComponent("plugin.json"))
        plugins = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path, jetons: trousseau.jetons,
                                lecteur: { _, _, _, _ in .failure(.httpReseau("essai")) },
                                navigateur: { [navigateur] in await navigateur.ouvrir($0) }, echeanceConnexion: .seconds(5))
        let s = serveur
        plugins.lecteurEssai = { decouvert, exemplaire, _, _, jetons, temoin in
            let secret = decouvert.manifeste?.secrets.first
            s.noter(secret.flatMap { jetons.lire(plugin: exemplaire.plugin, exemplaire: exemplaire.id, nom: $0.nom) })
            temoin.noter(.reponse(statut: s.statut, entetes: [], corps: Data()))
            guard s.statut == 200 else { return .failure(.httpStatut(s.statut)) }
            return .success(try! ReponsePlugin.depuis(json: Data(MondeAjout.reponseRiche(["light.a", "light.b"]).utf8), composant: .stat))
        }
        mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: banc.racine.appendingPathComponent("mur/mur.json")), preferencesP3: nil,
                                   murNeuf: .parDefaut, rangementActif: true)
        let catalogue = ModeleCatalogue(lecteur: LecteurCatalogue(configuration: ConfigurationCatalogue(nom: nil, adresse: nil, cles: []),
                                                                  cache: CacheCatalogue(dossier: banc.racine.appendingPathComponent("cache", isDirectory: true)),
                                                                  telecharger: { _, _ in .failure(ErreurCatalogue(.reseau, "essai")) }),
                                        telecharger: { _, _ in .failure(ErreurCatalogue(.reseau, "essai")) }, plugins: plugins)
        let relais = Relais()
        ajout = ModeleAjoutPlugin(catalogue: catalogue, plugins: plugins, mur: mur, ajouterUnite: { relais.rendre($0) })
        relais.rendre = { [weak self] in self?.unitesRendues.append($0) }
    }

    private final class Relais { var rendre: (String) -> Void = { _ in } }

    func nettoyer() { banc.nettoyer() }

    /// Comme `RootView`, chaque seconde.
    func declarerAuMur() { mur.declarer(plugins: plugins.declarations(maisonAjoutee: true)) }

    /// Tous les octets du dossier d'essai : la clé ne doit être dans aucun.
    func fichiersQuiPortent(_ texte: String) -> [String] {
        let e = FileManager.default.enumerator(at: banc.racine, includingPropertiesForKeys: nil)
        return (e?.compactMap { $0 as? URL } ?? []).filter { (try? Data(contentsOf: $0))?.range(of: Data(texte.utf8)) != nil }.map(\.lastPathComponent)
    }

    /// Jusqu'à l'étape Connecter, la saisie faite.
    func jusquALaConnexion() async throws {
        await plugins.decouvrir()
        let ouvert = await ajout.ouvrir("lampes")
        XCTAssertTrue(ouvert)
        ajout.lireLAccord()
        await ajout.accepter()
        // Lever, pas continuer : un parcours raté à son premier pas ne dit rien de vrai ensuite. Jamais `continueAfterFailure = false`
        // ici : dans un essai `async` du fil principal, XCTest attend alors pour toujours.
        _ = try XCTUnwrap(ajout.etape == .connecter ? true : nil, "\(String(describing: ajout.etape)) : \(ajout.message ?? "")")
        ajout.saisir("serveur", "nas.local:8123")
        ajout.saisir(SecretPlugin.cleDeSaisie("cle"), CLE)
    }
}

@MainActor
final class AjoutPluginTests: XCTestCase {
    private var monde: MondeAjout!
    private let ref = WidgetRef.pluginPrincipal("lampes")

    override func setUp() async throws {
        monde = try MondeAjout()
    }
    override func tearDown() async throws { monde.nettoyer() }

    private func murEcrit() -> Data? { try? Data(contentsOf: monde.fichierMur) }

    /// RIEN n'est écrit avant « Terminer » : ni le mur, ni la clé, ni les réglages ; puis tout, une fois.
    func testRienNEstEcritAvantTerminer() async throws {
        monde.declarerAuMur()
        let avant = murEcrit(), generation = monde.mur.generation, ecritures = monde.mur.ecritures
        try await monde.jusquALaConnexion()
        monde.declarerAuMur()
        await monde.ajout.essayer()
        XCTAssertEqual(monde.ajout.issue?.trouvaille?.titre, "2 appareils trouvés")
        XCTAssertEqual(monde.serveur.jetonsVus, [CLE], "l'essai lit avec la clé tapée")
        monde.ajout.placerSurLeMur()
        XCTAssertEqual(monde.ajout.etape, .placer)
        monde.declarerAuMur()
        XCTAssertNotNil(monde.ajout.place?.placement, "la place est montrée")
        XCTAssertEqual(murEcrit(), avant, "le mur n'a pas été écrit")
        XCTAssertEqual(monde.mur.generation, generation)
        XCTAssertEqual(monde.mur.ecritures, ecritures)
        XCTAssertEqual(monde.trousseau.contenu, [], "la clé n'est pas au trousseau")
        XCTAssertFalse(FileManager.default.fileExists(atPath: monde.fichierExemplaires.path))

        let montree = monde.ajout.place?.placement
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
        XCTAssertEqual(monde.trousseau.contenu, [CLE])
        XCTAssertTrue(monde.mur.estAuMur(ref))
        XCTAssertEqual(monde.mur.ecritures, ecritures + 1, "une seule écriture")
        XCTAssertEqual(monde.fichiersQuiPortent(CLE), [], "la clé n'est dans aucun fichier")
        XCTAssertEqual(monde.unitesRendues, [UnitesDuMur.idUnitePagesDePlugin])
        XCTAssertNil(monde.ajout.brouillon)
        // Ce qui a été montré est ce qui est posé.
        let ecrit = murEcrit()
        monde.declarerAuMur()
        XCTAssertEqual(murEcrit(), ecrit, "la seconde d'après n'y change rien")
        XCTAssertEqual(monde.mur.proposer(ref, formes: [.medium, .small], plafond: monde.plugins.entree("lampes")!.plafond).placement, montree)
    }

    /// Sans réglage, l'accord suffit à le rendre posable : le mur, qui déclare ses plugins chaque seconde, l'écrirait tout seul.
    func testUnPluginSansReglageAttendAussiTerminer() async throws {
        try monde.banc.installer("simple")
        await monde.plugins.decouvrir()
        monde.declarerAuMur()
        let avant = murEcrit(), ecritures = monde.mur.ecritures
        await monde.ajout.ouvrir("simple")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.etape, .placer, monde.ajout.message ?? "")
        XCTAssertEqual(monde.plugins.entree("simple")?.estPosable, true, "accepté et prêt : seule la réserve du parcours le retient")
        monde.declarerAuMur()
        XCTAssertEqual(murEcrit(), avant)
        XCTAssertEqual(monde.mur.ecritures, ecritures)
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
        XCTAssertEqual(monde.mur.ecritures, ecritures + 1)
        XCTAssertTrue(monde.mur.estAuMur(.pluginPrincipal("simple")))
    }

    func testQuitterNeLaisseRien() async throws {
        monde.declarerAuMur()
        let avant = murEcrit()
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        await monde.ajout.quitter()
        monde.declarerAuMur()
        XCTAssertEqual(monde.ajout.etape, .quitte)
        XCTAssertEqual(murEcrit(), avant)
        XCTAssertEqual(monde.trousseau.contenu, [])
        XCTAssertNil(monde.ajout.brouillon)
        XCTAssertNotEqual(monde.plugins.entree("lampes")?.approbation, .approuve, "un plugin à moitié ajouté ne tourne pas")
        monde.ajout.terminer()
        XCTAssertEqual(murEcrit(), avant, "« Terminer » après coup ne fait rien")
    }

    func testUneCleRefuseeNEstGardeeQueSiOnLeDemande() async throws {
        try await monde.jusquALaConnexion()
        monde.serveur.statut = 401
        await monde.ajout.essayer()
        XCTAssertEqual(monde.ajout.issue, .echec(.cleRefusee))
        monde.ajout.placerSurLeMur()
        XCTAssertEqual(monde.ajout.etape, .connecter, "un essai raté ne mène pas au mur")
        // La clé n'est dans aucune phrase, ni dans ce qu'un journal écrirait du brouillon.
        let issue = try XCTUnwrap(monde.ajout.issue), brouillon = try XCTUnwrap(monde.ajout.brouillon)
        XCTAssertFalse([issue.phrase, monde.ajout.message ?? "", "\(brouillon)", String(reflecting: brouillon)].joined().contains(CLE))
        monde.ajout.garderQuandMeme()
        XCTAssertEqual(monde.trousseau.contenu, [])
        monde.ajout.ranger()
        XCTAssertEqual(monde.ajout.etape, .fini(.range), monde.ajout.message ?? "")
        XCTAssertEqual(monde.trousseau.contenu, [CLE])
        monde.declarerAuMur()
        XCTAssertFalse(monde.mur.estAuMur(ref), "rangé, pas affiché")
    }

    func testChangerLaSaisieAnnuleLEssaiEtLeRetourLaGarde() async throws {
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        monde.ajout.retour()
        XCTAssertEqual(monde.ajout.etape, .connecter)
        XCTAssertEqual(monde.ajout.brouillon?.saisies["serveur"], "nas.local:8123")
        monde.ajout.retour()
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.brouillon?.saisies["serveur"], "nas.local:8123", "deux pas en arrière ne l'effacent pas")
        monde.ajout.saisir("serveur", "nas.local:9000")
        XCTAssertNil(monde.ajout.issue)
        XCTAssertFalse(monde.ajout.peutPlacer)
    }

    /// Le mur a changé entre la place montrée et « Terminer » : rien n'est écrit, la nouvelle place se montre.
    func testUnMurChangeEntreTempsRedemandeUnRegard() async throws {
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        monde.mur.declarer(plugins: [.pluginPrincipal("autre"): [.small]])
        let ecrit = murEcrit()
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .placer)
        XCTAssertNotNil(monde.ajout.message)
        XCTAssertEqual(murEcrit(), ecrit)
        XCTAssertEqual(monde.trousseau.contenu, [])
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
    }

    /// Le mur ne s'écrit pas (disque) : on le dit, le mur reste celui d'avant, et une adresse corrigée ensuite est bien celle qu'on garde.
    func testUneSaisieRetoucheeApresUnRefusDuMurSEcrit() async throws {
        monde.declarerAuMur()
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        chmod(monde.dossierMur.path, 0o500)
        defer { chmod(monde.dossierMur.path, 0o700) }
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .placer)
        XCTAssertNotNil(monde.ajout.message)
        XCTAssertFalse(monde.mur.estAuMur(ref))
        XCTAssertEqual(monde.trousseau.contenu, [], "rien n'est posé : la clé neuve ne reste pas")
        XCTAssertEqual(monde.plugins.exemplaires.de(plugin: "lampes"), [])

        chmod(monde.dossierMur.path, 0o700)
        monde.ajout.retour()
        monde.ajout.saisir("serveur", "nas.local:9000")
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
        XCTAssertEqual(monde.plugins.exemplaires.de(plugin: "lampes").first?.valeurs["serveur"], .texte("nas.local:9000"))
    }

    /// Ouvrir une fiche n'accepte rien. (Ce que fait un lien : `BibliothequeParcoursTests`.)
    func testUneFicheOuverteNAccepteRien() async throws {
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        XCTAssertEqual(monde.ajout.etape, .voir)
        XCTAssertNotEqual(monde.plugins.entree("lampes")?.approbation, .approuve)
        let inconnu = await monde.ajout.ouvrir("inconnu")
        XCTAssertFalse(inconnu)
    }

    /// `.catalogue` s'écrit à la main : à elle seule, elle ne prouve rien.
    func testUneMarqueForgeeNEstPasUneSignature() async throws {
        let marque = OrigineCatalogue(version: "1.0.0", sha256: String(repeating: "a", count: 64), source: "https://exemple.invalid/lampes",
                                      auteur: "muro", commit: String(repeating: "0", count: 40))
        try JSONEncoder().encode(marque).write(to: monde.banc.dossier("lampes").appendingPathComponent(InstallationCatalogue.marque))
        await monde.plugins.decouvrir()
        XCTAssertNotNil(monde.plugins.entree("lampes")?.origine, "la marque se lit : c'est bien elle qu'on éprouve")
        await monde.ajout.ouvrir("lampes")
        let p = try XCTUnwrap(monde.ajout.sujet?.provenance)
        XCTAssertFalse(p.verifie)
        XCTAssertEqual(p.phrase, "Non vérifié · version 1.0.0")
        XCTAssertEqual(p.parQui, "auteur inconnu")
    }

    /// L'auteur inventé par la marque n'apparaît nulle part : ni dans « Gérer » au-dessus d'« Approuver », ni dans l'accord noté, ni dans
    /// ses alertes, ni dans le rapport d'aide.
    func testLAuteurInventeNApparaitNullePart() async throws {
        let invente = "auteur-invente", dossier = monde.banc.dossier("lampes")
        try JSONEncoder().encode(OrigineCatalogue(version: "1.0.0", sha256: String(repeating: "a", count: 64),
                                                  source: "https://exemple.invalid/\(invente)", auteur: invente, commit: String(repeating: "0", count: 40)))
            .write(to: dossier.appendingPathComponent(InstallationCatalogue.marque))
        func dit() throws -> String {
            let e = try XCTUnwrap(monde.plugins.entree("lampes"))
            let gerer = try XCTUnwrap(PlanPlugins.calculer(natifs: [], plugins: monde.plugins.groupes, ajoutees: nil).fiche("plugin:lampes"))
            XCTAssertEqual(gerer.origine, "auteur inconnu")
            return "\(gerer) \(PlanApprobationPlugin.calculer(e)) " + ContexteProbleme.lire(groupes: monde.plugins.groupes).texte(message: "", produit: "Muro")
        }
        await monde.plugins.decouvrir()
        XCTAssertEqual(monde.plugins.entree("lampes")?.origine?.auteur, invente, "la marque se lit : c'est bien elle qu'on éprouve")
        XCTAssertFalse(try dit().contains(invente))
        XCTAssertTrue(try dit().contains("1 à toi"), "le rapport ne le nomme pas comme un plugin public")
        try await monde.approuver("lampes")
        XCTAssertNil(monde.plugins.accord("lampes")?.publication, "l'accord ne note pas un auteur que rien ne prouve")
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "1.1.0"))
        await monde.plugins.decouvrir()
        XCTAssertFalse(try dit().contains(invente))
    }

    // MARK: Revenir, puis continuer

    /// Le droit donné avec l'accord tient quand on revient en arrière puis qu'on continue.
    func testRevenirNeRetirePasLeDroit() async throws {
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter(alerteEchec: true)
        monde.ajout.retour()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.etape, .connecter, monde.ajout.message ?? "")
        XCTAssertEqual(monde.plugins.accord("lampes")?.alerteEchec, true)
    }

    /// Quitter pendant le second « Continuer » : l'accord donné au premier est encore celui de ce parcours.
    func testQuitterPendantLeSecondContinuerReprendLAccord() async throws {
        try await monde.jusquALaConnexion()
        monde.ajout.retour()
        let ajout = monde.ajout
        let second = Task { @MainActor in await ajout.accepter(alerteEchec: true) }
        while ajout.travail != .installation { await Task.yield() }
        await ajout.quitter()
        await second.value
        XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .nonApprouve)
        XCTAssertEqual(monde.notes, [])
    }

    // MARK: L'app quittée au milieu

    /// L'accord est écrit, l'app s'arrête : au lancement suivant, rien n'est accepté ni posable, et la note ne reste pas.
    func testLAppQuitteeApresLAccordNeLaisseRienTourner() async throws {
        try await monde.jusquALaConnexion()
        XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .approuve)
        XCTAssertEqual(monde.notes, ["lampes.json"])
        for saisie in [CLE, "nas.local"] { XCTAssertEqual(monde.fichiersQuiPortent(saisie), [], "aucune saisie sur le disque") }

        let neuf = monde.relancer()
        await neuf.decouvrir()
        XCTAssertEqual(neuf.entree("lampes")?.approbation, .nonApprouve)
        XCTAssertNil(neuf.declarations(maisonAjoutee: true)[ref], "hors du mur")
        XCTAssertEqual(monde.notes, [])
        // Et ce n'est pas l'affichage seul : le registre l'a oublié.
        let encore = monde.relancer()
        await encore.decouvrir()
        XCTAssertEqual(encore.entree("lampes")?.approbation, .nonApprouve)
    }

    /// Un ajout fini n'est pas défait au lancement suivant.
    func testUnAjoutFiniResteAuLancementSuivant() async throws {
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
        XCTAssertEqual(monde.notes, [])
        let neuf = monde.relancer()
        await neuf.decouvrir()
        XCTAssertEqual(neuf.entree("lampes")?.approbation, .approuve)
        XCTAssertEqual(monde.trousseau.contenu, [CLE])
    }

    /// Une MISE À JOUR abandonnée par l'app quittée : le plugin tournait, son accord reste.
    func testLAppQuitteePendantUneMiseAJourGardeLAccord() async throws {
        try await monde.approuver("lampes")
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "1.1.0"))
        await monde.plugins.decouvrir()
        guard case .suspendu? = monde.plugins.entree("lampes")?.approbation else { return XCTFail("un manifeste changé se relit") }
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.etape, .connecter, monde.ajout.message ?? "")
        XCTAssertEqual(monde.notes, ["lampes.json"])
        let neuf = monde.relancer()
        await neuf.decouvrir()
        XCTAssertEqual(neuf.entree("lampes")?.approbation, .approuve)
        XCTAssertEqual(neuf.entree("lampes")?.versionApprouvee, "1.1.0")
        XCTAssertEqual(monde.notes, [])
    }

    private static let releves = #"""
    {"schema":2,"id":"releves","nom":"Relevés","version":"1.0.0","composant":"stat","formes":["small","medium"],"relecture_s":300,
     "transport":{"type":"http","url":"https://api.exemple.fr/v1/releves","entetes":{"Authorization":"Bearer {secret.compte}"}},
     "secrets":[{"nom":"compte","libelle":"Compte","hotes":["api.exemple.fr"],
      "oauth2":{"autorisation":"https://compte.exemple.fr/autoriser","jeton":"https://compte.exemple.fr/jeton","client_id":"essai","portees":["lecture"]}}]}
    """#

    /// La connexion ouverte dans le parcours se referme : au départ de la personne, comme au lancement suivant si l'app s'est arrêtée.
    func testUneConnexionOuverteIciSeReferme() async throws {
        try monde.ecrire("releves", Self.releves)
        await monde.plugins.decouvrir()
        for appArretee in [false, true] {
            await monde.ajout.ouvrir("releves")
            monde.ajout.lireLAccord()
            await monde.ajout.accepter()
            XCTAssertEqual(monde.ajout.etape, .connecter, monde.ajout.message ?? "")
            monde.ajout.seConnecter("compte")
            for _ in 0..<500 where monde.trousseau.rangements.cles.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(monde.trousseau.rangements.cles.count, 1, "connecté")
            if appArretee {
                let neuf = monde.relancer()
                await neuf.decouvrir()
                XCTAssertEqual(neuf.entree("releves")?.approbation, .nonApprouve)
            } else {
                await monde.ajout.quitter()
                XCTAssertEqual(monde.plugins.entree("releves")?.approbation, .nonApprouve)
            }
            XCTAssertEqual(monde.trousseau.rangements.cles, [], "refermée (app arrêtée : \(appArretee))")
            XCTAssertEqual(monde.notes, [])
        }
    }

    /// Une note abîmée ne dit plus rien d'autre que son plugin : il n'est ni accepté ni au mur.
    func testUneNoteIllisibleRetientLePlugin() async throws {
        try await monde.approuver("lampes")
        try FileManager.default.createDirectory(at: monde.dossierNotes, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: monde.dossierNotes.appendingPathComponent("lampes.json"))
        let neuf = monde.relancer()
        await neuf.decouvrir()
        XCTAssertEqual(neuf.entree("lampes")?.approbation, .nonApprouve)
        XCTAssertNil(neuf.declarations(maisonAjoutee: true)[ref])
    }

    /// La note ne s'écrit pas : l'accord n'est pas donné, et la phrase le dit.
    func testSansNotePasDAccord() async throws {
        await monde.plugins.decouvrir()
        try Data().write(to: monde.dossierNotes)   // un fichier à la place du dossier
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertNotEqual(monde.ajout.etape, .connecter)
        XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .nonApprouve)
        XCTAssertEqual(monde.ajout.message, ModeleAjoutPlugin.phraseSansNote)
    }

    // MARK: Quitter, rouvrir

    /// Rouvrir aussitôt le même plugin : ce que l'ancien parcours défait en retard ne touche pas au nouveau.
    func testUnFermerEnRetardNeTouchePasAuNouveauParcours() async throws {
        for _ in 0..<5 {
            try await monde.jusquALaConnexion()
            // Quitter est en train de défaire quand la même fiche se rouvre.
            let ajout = monde.ajout
            let quitte = Task { @MainActor in await ajout.quitter() }
            while ajout.etape != .quitte { await Task.yield() }
            await ajout.ouvrir("lampes")
            ajout.lireLAccord()
            await ajout.accepter()
            await quitte.value
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(monde.ajout.etape, .connecter, monde.ajout.message ?? "")
            XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .approuve)
            XCTAssertEqual(monde.notes, ["lampes.json"])
            await monde.ajout.quitter()
            XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .nonApprouve)
        }
    }

    // MARK: « Terminer » qui échoue

    /// Un plugin déjà réglé, à qui l'on donne une autre clé : le mur refuse, l'ancienne clé et l'ancienne adresse reviennent.
    func testUnTerminerRateRendLaCleDAvant() async throws {
        try await monde.jusquALaConnexion()
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        monde.ajout.ranger()
        XCTAssertEqual(monde.ajout.etape, .fini(.range), monde.ajout.message ?? "")
        let avant = monde.plugins.exemplaires.de(plugin: "lampes")
        // Une mise à jour demande un réglage de plus : l'exemplaire repasse par Connecter.
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(
            of: #""reglages":["#, with: #""reglages":[{"cle":"piece","type":"texte","libelle":"Pièce","requis":true},"#))
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.etape, .connecter, monde.ajout.message ?? "")
        let neuve = "autre-jeton-fictif-9876543210"
        monde.ajout.saisir("piece", "Salon")
        monde.ajout.saisir(SecretPlugin.cleDeSaisie("cle"), neuve)
        await monde.ajout.essayer()
        monde.ajout.placerSurLeMur()
        chmod(monde.dossierMur.path, 0o500)
        defer { chmod(monde.dossierMur.path, 0o700) }
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .placer)
        XCTAssertEqual(monde.trousseau.contenu, [CLE], "l'ancienne clé est revenue")
        XCTAssertEqual(monde.plugins.exemplaires.de(plugin: "lampes"), avant)
        chmod(monde.dossierMur.path, 0o700)
        monde.ajout.terminer()
        XCTAssertEqual(monde.ajout.etape, .fini(.surLeMur), monde.ajout.message ?? "")
        XCTAssertEqual(monde.trousseau.contenu, [neuve])
    }

    /// Même si l'exemplaire ne peut pas être retiré du disque, la clé neuve ne reste pas au trousseau.
    func testUneCleNeuveSEffaceMemeSansPouvoirRetirerLExemplaire() async throws {
        try await monde.approuver("lampes")
        let p = monde.plugins, id = ExemplairePlugin.principal
        let cles = p.jetons.sauvegarder(["cle"], plugin: "lampes", exemplaire: id)
        let verdict = p.reglerPourLAjout(plugin: "lampes", id: id, saisies: ["serveur": "nas.local:8123", SecretPlugin.cleDeSaisie("cle"): CLE])
        XCTAssertNotNil(verdict.exemplaire)
        XCTAssertEqual(monde.trousseau.contenu, [CLE])
        chmod(monde.banc.racine.path, 0o500)
        defer { chmod(monde.banc.racine.path, 0o700) }
        XCTAssertTrue(p.reprendreLAjout(plugin: "lampes", id: id, ancien: nil, jetons: cles))
        XCTAssertEqual(monde.trousseau.contenu, [])
    }

    /// Un exemplaire réglé, un disque qui refuse au retour en arrière : l'adresse neuve reste, l'ancienne clé ne doit pas la rejoindre.
    func testLAncienneCleNeRejointPasUneAdresseNeuve() async throws {
        try await monde.approuver("lampes")
        let p = monde.plugins, id = ExemplairePlugin.principal, cle = SecretPlugin.cleDeSaisie("cle")
        XCTAssertNotNil(p.reglerPourLAjout(plugin: "lampes", id: id, saisies: ["serveur": "nas.local:8123", cle: CLE]).exemplaire)
        let ancien = try XCTUnwrap(p.exemplaires.de(plugin: "lampes").first)
        let cles = p.jetons.sauvegarder(["cle"], plugin: "lampes", exemplaire: id)
        XCTAssertNotNil(p.reglerPourLAjout(plugin: "lampes", id: id, saisies: ["serveur": "ailleurs.exemple.invalid", cle: "cle-neuve-fictive"]).exemplaire)
        chmod(monde.banc.racine.path, 0o500)
        defer { chmod(monde.banc.racine.path, 0o700) }
        XCTAssertFalse(p.reprendreLAjout(plugin: "lampes", id: id, ancien: ancien, jetons: cles), "à dire : la clé est à recoller")
        XCTAssertEqual(p.exemplaires.de(plugin: "lampes").first?.valeurs["serveur"], .texte("ailleurs.exemple.invalid"), "le disque a refusé")
        XCTAssertEqual(monde.trousseau.contenu, [])
        chmod(monde.banc.racine.path, 0o700)
        XCTAssertTrue(p.reprendreLAjout(plugin: "lampes", id: id, ancien: ancien, jetons: cles))
        XCTAssertEqual(monde.trousseau.contenu, [CLE], "contrôle positif : l'adresse revenue, sa clé aussi")
    }

    // MARK: Ce que la fiche dit de l'accord

    /// Le droit de passer devant le mur survit à une mise à jour ; la fiche le montre tel qu'il est.
    func testUneMiseAJourGardeLeDroitDePasserDevant() async throws {
        try await monde.approuver("lampes", alerteEchec: true)
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "1.1.0"))
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        XCTAssertTrue(monde.ajout.alerteEchecActuelle)
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .approuve)
        XCTAssertEqual(monde.plugins.accord("lampes")?.alerteEchec, true)
        await monde.ajout.reglerAlerteEchec(false)
        XCTAssertEqual(monde.plugins.accord("lampes")?.alerteEchec, false, "et se retire sur un geste")
    }

    /// Suspendu : ce qui a changé se dit, au-dessus des blocs. Le bouton dit qu'il donne un accord, tant qu'il en donne un.
    func testUnPluginChangeDepuisLAccordLeDit() async throws {
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        XCTAssertNil(FicheAjoutVue.avisDeChangement(try XCTUnwrap(monde.ajout.sujet)), "jamais accepté : rien n'a changé")
        XCTAssertEqual(monde.ajout.titreDuGeste, "Accepter et continuer")
        await monde.ajout.quitter()
        try await monde.approuver("lampes")
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "/api/states", with: "/api/tout"))
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        let avis = try XCTUnwrap(FicheAjoutVue.avisDeChangement(try XCTUnwrap(monde.ajout.sujet)))
        XCTAssertEqual(avis, "Sa description technique a changé.")
        XCTAssertEqual(monde.ajout.sujet?.ajouts, ["Lire /api/tout à l'adresse que tu choisis"])
        XCTAssertEqual(monde.ajout.titreDuGeste, "Accepter et continuer")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        monde.ajout.retour()
        XCTAssertEqual(monde.ajout.titreDuGeste, "Continuer", "l'accord est donné : le bouton n'en donne plus")
    }

    /// « J'accepte une version plus ancienne » ne vaut que pour le plugin ET le contenu devant lesquels la case a été cochée.
    func testLaDescenteNeVautQuePourCeContenu() async throws {
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "2.0.0"))
        try await monde.approuver("lampes")
        try monde.ecrire("lampes", MondeAjout.manifeste())
        await monde.plugins.decouvrir()
        await monde.ajout.ouvrir("lampes")
        let bonne = try XCTUnwrap(monde.ajout.sujet?.descente)
        let autres: [ModeleAjoutPlugin.DescenteAcceptee?] = [nil, .init(plugin: "autre", empreinte: bonne.empreinte),
                                                            .init(plugin: "lampes", empreinte: EmpreintePlugin(manifeste: "x"))]
        for d in autres {
            monde.ajout.lireLAccord()
            await monde.ajout.accepter(descente: d)
            XCTAssertNotEqual(monde.plugins.entree("lampes")?.approbation, .approuve)
            XCTAssertNotEqual(monde.ajout.etape, .connecter)
        }
        monde.ajout.lireLAccord()
        await monde.ajout.accepter(descente: bonne)
        XCTAssertEqual(monde.plugins.entree("lampes")?.approbation, .approuve, monde.ajout.message ?? "")
    }

    /// Le résultat de l'essai a une phrase à annoncer, réussi ou non, et la clé n'y est pas.
    func testLEssaiSAnnonce() async throws {
        try await monde.jusquALaConnexion()
        XCTAssertNil(monde.ajout.annonce)
        await monde.ajout.essayer()
        XCTAssertTrue(monde.ajout.annonce?.hasPrefix("2 appareils trouvés") == true, monde.ajout.annonce ?? "rien")
        monde.serveur.statut = 401
        monde.ajout.saisir("serveur", "nas.local:9000")
        await monde.ajout.essayer()
        let echec = try XCTUnwrap(monde.ajout.annonce)
        XCTAssertEqual(echec, monde.ajout.issue?.phrase)
        XCTAssertFalse(echec.contains(CLE))
    }

    // MARK: Le mur plein

    func testUnMurPleinLeDitEtNEcritRien() throws {
        let nombreux = Dictionary(uniqueKeysWithValues: (0..<24).map { (WidgetRef.pluginPrincipal("p\($0)"), [Forme.large]) })
        monde.mur.declarer(plugins: nombreux)
        for r in nombreux.keys.sorted(by: { $0.cle < $1.cle }) {
            _ = monde.mur.accueillir(r, formes: [.large], plafond: Etendue(colonnes: 6, lignes: 4), version: "1.0.0", .montrer, attendue: nil)
        }
        let ecrit = murEcrit()
        let p = monde.mur.proposer(ref, formes: [.large], plafond: Etendue(colonnes: 6, lignes: 4))
        XCTAssertTrue(p.pleine)
        XCTAssertEqual(p.titre, "Ton mur est plein.")
        XCTAssertTrue(p.phrases.first?.hasPrefix("Range-le") == true)
        XCTAssertEqual(murEcrit(), ecrit)
    }
}

/// La bibliothèque signée ici, son dossier, un mur jetable et le parcours.
@MainActor
final class BibliothequeParcoursTests: XCTestCase {
    private var monde: MondeCatalogue!
    private var catalogue: ModeleCatalogue!
    private var mur: ModeleDispositionMur!
    private var ajout: ModeleAjoutPlugin!
    private var plugins: ModelePlugins { monde.plugins }
    private var dossier: URL { plugins.dossier.appending(path: "meteo", directoryHint: .isDirectory) }

    override func setUp() async throws {
        monde = MondeCatalogue()
        catalogue = monde.modele()
        mur = ModeleDispositionMur(magasin: MagasinDispositionMur(fichier: monde.dossier.appending(path: "mur/mur.json")), preferencesP3: nil,
                                   murNeuf: .parDefaut, rangementActif: true)
        ajout = ModeleAjoutPlugin(catalogue: catalogue, plugins: plugins, mur: mur, ajouterUnite: { _ in })
        plugins.lecteurEssai = { _, _, _, _, _, temoin in
            temoin.noter(.reponse(statut: 200, entetes: [], corps: Data()))
            return .success(try! ReponsePlugin.depuis(json: Data(MondeAjout.reponseRiche(["light.a"]).utf8), composant: .stat))
        }
    }
    override func tearDown() async throws { monde.nettoyer() }

    /// Sert ces fiches et les lit ; `tour` avance l'heure, sinon la politique de lecture garderait l'index d'avant.
    private func servir(_ fiches: [[String: Any]], retraits: [[String: Any]] = [], tour: Int = 0) async throws {
        try monde.servir(fiches, genere: 100 + tour, retraits: retraits)
        await catalogue.lire(.ouverture, maintenant: MondeCatalogue.heure.addingTimeInterval(Double(tour) * 700))
    }

    private func meteo(_ version: String = "1.0.0", hotes: [String] = ["a.invalid"], jeton: String? = nil) throws -> [String: Any] {
        try monde.publier(id: "meteo", nom: "Météo", version: version, hotes: hotes, jeton: jeton)
    }

    private func provenance(_ a: ModeleAjoutPlugin? = nil) async throws -> ModeleAjoutPlugin.Provenance {
        await plugins.decouvrir()
        let a = a ?? ajout!
        let ouvert = await a.ouvrir("meteo")
        XCTAssertTrue(ouvert)
        return try XCTUnwrap(a.sujet?.provenance)
    }

    // MARK: Le sceau

    /// Le plugin posé par la bibliothèque et intact a le sceau. Un octet du module, un octet du manifeste : il le perd.
    func testLeSceauTientAuxOctets() async throws {
        try await servir([meteo()])
        try await monde.installerEtApprouver(catalogue, "meteo")
        let intacte = try await provenance()
        XCTAssertTrue(intacte.verifie, intacte.phrase)
        XCTAssertEqual(intacte.phrase, "Vérifié et signé par Muro · version 1.0.0")
        XCTAssertEqual(intacte.parQui, "par atelier-essai")
        XCTAssertEqual(intacte.source, "https://exemple.invalid/meteo")
        XCTAssertNotNil(ajout.sujet?.description)

        for nom in ["plugin.wasm", "plugin.json"] {
            let f = dossier.appending(path: nom), avant = try Data(contentsOf: f)
            // Un espace de plus : le manifeste dit la même chose, ce ne sont plus les mêmes octets.
            try (avant + Data(" ".utf8)).write(to: f)
            let p = try await provenance()
            XCTAssertEqual(p, .nonVerifiee(version: "1.0.0"), nom)
            XCTAssertEqual(p.phrase, "Non vérifié · version 1.0.0")
            XCTAssertEqual(p.parQui, "auteur inconnu")
            XCTAssertNil(p.source)
            XCTAssertNil(ajout.sujet?.description, "les mots de l'index ne parlent pas de lui")
            try avant.write(to: f)
        }
        let rendue = try await provenance()
        XCTAssertTrue(rendue.verifie, "contrôle positif : les octets d'origine le rendent")
    }

    /// Sans index pour le prouver : « venu de la bibliothèque » si l'app l'a noté à la pose, « non vérifié » sinon. Jamais le sceau.
    func testSansIndexPasDeSceau() async throws {
        try await servir([meteo()])
        try await monde.installerEtApprouver(catalogue, "meteo")
        let sansIndex = monde.modele()
        sansIndex.poser(resultat: nil)
        let horsLigne = ModeleAjoutPlugin(catalogue: sansIndex, plugins: plugins, mur: mur, ajouterUnite: { _ in })
        let p = try await provenance(horsLigne)
        XCTAssertFalse(p.verifie)
        XCTAssertEqual(p.phrase, "Venu de la bibliothèque, version 1.0.0")
        XCTAssertEqual(p.parQui, "par atelier-essai")
        try FileManager.default.removeItem(at: plugins.poses.fichier)
        let sansNote = try await provenance(horsLigne)
        XCTAssertEqual(sansNote, .nonVerifiee(version: "1.0.0"))
    }

    /// Un dossier fait à la main sous le nom d'un plugin publié, marque comprise : ni sceau, ni présentation, ni exemple empruntés.
    func testUnImposteurNEmprunteRien() async throws {
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let m = MondeCatalogue.manifeste(id: "meteo", nom: "Météo", version: "1.0.0", hotes: ["a.invalid"])
        try Data(m.utf8).write(to: dossier.appending(path: "plugin.json"))
        try (MondeCatalogue.module(m) + Data([0])).write(to: dossier.appending(path: "plugin.wasm"))
        let publiee = try meteo()
        let marque = OrigineCatalogue(version: "1.0.0", sha256: publiee["sha256"] as! String, source: "https://exemple.invalid/meteo",
                                      auteur: "atelier-essai", commit: String(repeating: "0123456789", count: 4))
        try JSONEncoder().encode(marque).write(to: dossier.appending(path: InstallationCatalogue.marque))
        try await servir([publiee])
        let p = try await provenance()
        XCTAssertEqual(p, .nonVerifiee(version: "1.0.0"))
        XCTAssertNil(ajout.sujet?.description)
        XCTAssertNil(catalogue.ficheQuiParle(de: "meteo"), "la grille non plus")
    }

    // MARK: D'un bout à l'autre

    /// Un plugin de la bibliothèque : vu, accepté (donc téléchargé et posé), connecté, placé, puis mis à jour.
    func testUnPluginDeLaBibliothequeDUnBoutALAutre() async throws {
        try await servir([meteo(jeton: "Clé")])
        await ajout.ouvrir("meteo")
        XCTAssertTrue(ajout.sujet?.provenance.verifie == true)
        XCTAssertNil(plugins.entree("meteo"), "voir ne pose rien")
        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertEqual(ajout.etape, .connecter, ajout.message ?? "")
        XCTAssertEqual(plugins.entree("meteo")?.approbation, .approuve)
        ajout.saisir(SecretPlugin.cleDeSaisie("cle"), CLE)
        await ajout.essayer()
        ajout.placerSurLeMur()
        ajout.terminer()
        XCTAssertEqual(ajout.etape, .fini(.surLeMur), ajout.message ?? "")
        let ref = WidgetRef.pluginPrincipal("meteo")
        XCTAssertTrue(mur.aSaPlace(ref))

        // La mise à jour lit un site de plus : elle se relit, et l'accord porte ensuite sur elle.
        try await servir([meteo("1.1.0", hotes: ["a.invalid", "b.invalid"], jeton: "Clé")], tour: 1)
        await ajout.ouvrir("meteo")
        XCTAssertEqual(ajout.sujet?.ajouts.isEmpty, false)
        XCTAssertEqual(ajout.titreDuGeste, "Accepter et continuer")
        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertEqual(plugins.entree("meteo")?.versionApprouvee, "1.1.0", ajout.message ?? "")
        XCTAssertEqual(plugins.entree("meteo")?.approbation, .approuve)
        await ajout.quitter()
        XCTAssertEqual(plugins.entree("meteo")?.approbation, .approuve, "quitter une mise à jour n'arrête pas le plugin")
        XCTAssertTrue(mur.aSaPlace(ref))
    }

    /// L'index change entre la fiche lue et l'accord : rien n'est posé ni accepté, la fiche se relit.
    func testUnIndexChangeAuMilieuNAccepteRien() async throws {
        try await servir([meteo()])
        await ajout.ouvrir("meteo")
        try await servir([meteo("1.1.0", hotes: ["a.invalid", "b.invalid"])], tour: 1)
        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertNil(plugins.entree("meteo"))
        XCTAssertNotNil(ajout.message)
        XCTAssertEqual(ajout.sujet?.fiche?.version, "1.1.0", "la fiche montre la nouvelle version")
        XCTAssertNotEqual(ajout.etape, .connecter)
        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertEqual(plugins.entree("meteo")?.versionApprouvee, "1.1.0", ajout.message ?? "")
    }

    /// Retiré de la bibliothèque pendant la saisie : l'écran le dit, et rien ne permet de le garder quand même.
    func testUnRetraitPendantLaSaisieArreteLeParcours() async throws {
        try await servir([meteo(jeton: "Clé")])
        await ajout.ouvrir("meteo")
        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertEqual(ajout.etape, .connecter, ajout.message ?? "")
        XCTAssertFalse(ajout.retire)
        ajout.saisir(SecretPlugin.cleDeSaisie("cle"), CLE)
        plugins.lecteurEssai = { _, _, _, _, _, _ in .failure(.httpReseau("essai")) }
        await ajout.essayer()
        XCTAssertTrue(ajout.peutGarderQuandMeme, "contrôle positif : avant le retrait, on le peut")
        try await servir([], retraits: [["id": "meteo", "versions": "toutes", "modules": [String](), "modules_inconnus": true, "raison": ["fr": "Lisait un autre site.", "en": "Read another site."], "le": 1]],
                         tour: 1)
        XCTAssertTrue(ajout.retire)
        XCTAssertFalse(ajout.peutGarderQuandMeme)
        XCTAssertFalse(ajout.peutPlacer)
        XCTAssertEqual(ajout.annonce, "Ce plugin n'est plus accepté par la bibliothèque.")
    }

    // MARK: Un lien

    /// Un lien ouvre la fiche et s'arrête là. Pendant une saisie il ne prépare rien : le dernier est gardé, proposé après, suivi sur un geste.
    func testUnLienOuvreLaFicheOuAttend() async throws {
        try await servir([meteo(jeton: "Clé"), monde.publier(id: "bourse", nom: "Bourse", version: "1.0.0", hotes: ["c.invalid"])])
        await catalogue.preparer("meteo", maintenant: MondeCatalogue.heure)
        let suivi = await ajout.suivreLeLien()
        XCTAssertTrue(suivi)
        XCTAssertEqual(ajout.etape, .voir)
        XCTAssertNil(plugins.entree("meteo"), "un lien ne pose ni n'accepte rien")

        ajout.lireLAccord()
        await ajout.accepter()
        XCTAssertEqual(ajout.etape, .connecter, ajout.message ?? "")
        ajout.saisir(SecretPlugin.cleDeSaisie("cle"), CLE)
        let appels = monde.faux.nombreAppels
        for id in ["autre", "bourse"] {
            let prepare = await catalogue.preparer(id, maintenant: MondeCatalogue.heure)
            XCTAssertFalse(prepare)
        }
        let interrompu = await ajout.suivreLeLien()
        XCTAssertFalse(interrompu)
        XCTAssertEqual(monde.faux.nombreAppels, appels, "rien n'est téléchargé")
        XCTAssertEqual(ajout.sujet?.id, "meteo")
        XCTAssertEqual(ajout.brouillon?.saisies[SecretPlugin.cleDeSaisie("cle")], CLE)
        XCTAssertNil(catalogue.lienAProposer, "pas pendant la saisie")

        await ajout.quitter()
        XCTAssertEqual(catalogue.lienAProposer?.id, "bourse", "le dernier seulement")
        XCTAssertEqual(catalogue.lienAProposer?.nom, "Bourse")
        await catalogue.preparer("bourse", maintenant: MondeCatalogue.heure)
        XCTAssertNil(catalogue.lienAProposer, "suivi, il n'est plus proposé")
        let bourse = await ajout.suivreLeLien()
        XCTAssertTrue(bourse)
        XCTAssertEqual(ajout.sujet?.id, "bourse")
    }

    /// Un lien reçu devant la fiche d'un autre plugin : quitter celle-ci n'oublie pas ce qu'il prépare.
    func testUnLienRecuSurUneFicheOuverteSuitSonCours() async throws {
        try await servir([meteo(), monde.publier(id: "bourse", nom: "Bourse", version: "1.0.0", hotes: ["c.invalid"])])
        await ajout.ouvrir("meteo")
        await catalogue.preparer("bourse", maintenant: MondeCatalogue.heure)
        await ajout.quitter()
        XCTAssertEqual(catalogue.preparation?.id, "bourse")
        let suivi = await ajout.suivreLeLien()
        XCTAssertTrue(suivi)
        XCTAssertEqual(ajout.sujet?.id, "bourse")
        await ajout.quitter()
        XCTAssertNil(catalogue.preparation, "la sienne, elle, s'oublie")
    }

    /// Une version prouvée, puis un dossier remplacé à la main : l'accord dit qu'on ne sait plus de qui il vient.
    func testUnDossierRemplaceApresLAccordPerdSonAuteur() async throws {
        try await servir([meteo()])
        try await monde.installerEtApprouver(catalogue, "meteo")
        XCTAssertEqual(plugins.accord("meteo")?.publication?.auteur, "atelier-essai")
        let f = dossier.appending(path: "plugin.wasm")
        try (Data(contentsOf: f) + Data([0])).write(to: f)
        await plugins.decouvrir()
        XCTAssertEqual(PlanApprobationPlugin.calculer(try XCTUnwrap(plugins.entree("meteo"))).alertes,
                       ["On ne sait plus qui a publié la version que tu as."])
    }
}

final class ListePluginsTests: XCTestCase {

    private func liste() -> ListePlugins {
        ListePlugins(fiches: [], propositions: [:],
                     dossier: [.init(id: "m", nom: "Météo marine", approbation: .approuve, surLeMur: true),
                               .init(id: "r", nom: "Réveil", approbation: .approuve, surLeMur: false),
                               .init(id: "n", nom: "Neuf", approbation: .nonApprouve, surLeMur: false)],
                     livrees: [.init(kind: .weather, nom: "Météo", description: "un widget", surLeMur: true),
                               .init(kind: .services, nom: "Services", description: "un widget", surLeMur: false)])
    }

    func testTroisSectionsChacunUneFois() {
        let s = liste().sections()
        XCTAssertEqual(s.map(\.id), [.aAjouter, .surLeMur, .livres])
        XCTAssertEqual(s.map { $0.elements.map(\.nom) }, [["Neuf", "Réveil"], ["Météo", "Météo marine"], ["Services"]])
        XCTAssertEqual(s[0].elements.map(\.etat), [.attendAccord, .range])
        XCTAssertEqual(liste().nombreSurLeMur, 2)
    }

    func testLaRechercheIgnoreCasseEtAccents() {
        XCTAssertEqual(liste().sections("METEO").flatMap(\.elements).map(\.nom), ["Météo", "Météo marine"])
        XCTAssertEqual(liste().sections("reveil").map(\.id), [.aAjouter])
        XCTAssertEqual(liste().sections("introuvable"), [])
    }

    /// Mille fiches, une frappe : sous 16 ms (une image à 60 Hz). Compilé sans optimisation : l'app publiée va plus vite.
    func testMilleFichesParFrappe() {
        let mots = ["maison", "lumière", "volets", "musique", "météo", "serveur", "actualités", "calendrier", "sport", "énergie"]
        let mille = (0..<1000).map { i in
            PluginCherchable(id: "p\(i)", nom: "\(mots[i % 10]) \(i)", auteur: "auteur-\(i % 50)",
                             descriptions: ["Montre \(mots[(i / 10) % 10]) et \(mots[(i / 100) % 10]) sur ton mur, toutes les minutes, sans rien demander."],
                             motsCles: [mots[(i + 3) % 10], mots[(i + 7) % 10], "essai\(i % 20)"], installe: false, publie: true)
        }
        let prete = RecherchePlugins.Preparee(mille)
        let horloge = ContinuousClock()
        var pire = Duration.zero
        for frappe in ["l", "lu", "lum", "lumi", "lumie", "lumier", "lumiere", "lumiere v", "lumiere vol", "calendirer"] {
            // Le meilleur de trois : la mesure du code, pas celle d'un voisin qui compile.
            let t = (0..<3).map { _ in horloge.measure { _ = prete.chercher(frappe) } }.min()!
            pire = max(pire, t)
            XCTAssertFalse(prete.chercher(frappe).isEmpty, frappe)
        }
        print("recherche, 1000 fiches, pire frappe : \(pire)")
        XCTAssertLessThan(pire, .milliseconds(16))
    }
}

final class MotBibliothequeTests: XCTestCase {
    /// Un seul mot : « bibliothèque ». Aucune phrase montrée ne dit « catalogue ».
    func testPlusAucunCatalogueMontre() throws {
        let racine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let anglais = try String(contentsOf: racine.appending(path: "Sources/AtelierDashboard/Resources/en.strings"), encoding: .utf8)
        XCTAssertEqual(anglais.split(separator: "\n").filter { $0.hasPrefix("\"") && $0.lowercased().contains("catalog") }, [])
        for id in ErreurCatalogue.Code.allCases { XCTAssertFalse(ErreurCatalogue(id, "").phrase.lowercased().contains("catalogue"), "\(id)") }
    }
}

// MARK: - Une adresse qui change redemande sa clé (« Gérer » et « Connecter »)

@MainActor
final class CleEtAdresseTests: XCTestCase {
    private var monde: MondeAjout!
    private let id = ExemplairePlugin.principal, cle = SecretPlugin.cleDeSaisie("cle")
    private var p: ModelePlugins { monde.plugins }

    override func setUp() async throws {
        monde = try MondeAjout()
        try monde.ecrire("lampes", MondeAjout.manifeste())
    }
    override func tearDown() async throws { chmod(monde.banc.racine.path, 0o700); monde.nettoyer() }

    private func regler() async throws {
        try await monde.approuver("lampes")
        XCTAssertNotNil(p.reglerPourLAjout(plugin: "lampes", id: id, saisies: ["serveur": "nas.local:8123", cle: CLE]).exemplaire)
    }

    private func champ(_ f: FormulairesExemplaire) throws -> ChampJeton {
        let e = try XCTUnwrap(p.entree("lampes#\(id)"))
        return try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: XCTUnwrap(e.manifeste), brouillon: XCTUnwrap(f.brouillon("lampes")),
                                                                  poses: e.jetonsPoses).first)
    }

    func testGererRedemandeLaCleDesQueLeSiteChange() async throws {
        try await regler()
        let f = FormulairesExemplaire()
        f.ouvrir(retouche: try XCTUnwrap(p.exemplaires.de(plugin: "lampes").first), sites: p.sitesDesJetons(plugin: "lampes", id: id))
        XCTAssertNil(try champ(f).demande)
        XCTAssertFalse(try champ(f).obligatoire)

        f.saisir("lampes", cle: "serveur", "ailleurs.exemple.invalid")
        XCTAssertEqual(try champ(f).demande, "L'adresse a changé : redonne ta clé. L'ancienne ne part pas vers une nouvelle adresse.")
        XCTAssertTrue(try champ(f).obligatoire)
        let refus = p.modifierExemplaire(plugin: "lampes", id: id, nom: "L", saisies: try XCTUnwrap(f.brouillon("lampes")).saisies).refus
        XCTAssertEqual(refus.map(\.cle), [cle])
        XCTAssertEqual(p.exemplaires.de(plugin: "lampes").first?.valeurs["serveur"], .texte("nas.local:8123"), "rien n'est écrit")
        f.refuser("lampes", refus)
        XCTAssertEqual(try champ(f).refus, "Rien n'est enregistré : redonne la clé pour la nouvelle adresse.")
        XCTAssertTrue(try champ(f).refusDAdresse)
        XCTAssertNil(try champ(f).demande, "une seule ligne sous la clé")
        XCTAssertEqual(try champ(f).rappels, 1)
        f.refuser("lampes", refus)
        XCTAssertEqual(try champ(f).rappels, 2, "chaque essai refusé rappelle le champ")

        f.saisir("lampes", cle: "serveur", "http://NAS.local:8123")
        XCTAssertNil(try champ(f).refus, "l'ancienne adresse est revenue")
        XCTAssertFalse(try champ(f).refusDAdresse)
        XCTAssertFalse(try champ(f).obligatoire)
        XCTAssertEqual(try champ(f).rappels, 2, "une frappe ne prend jamais le focus")

        f.saisir("lampes", cle: "serveur", "ailleurs.exemple.invalid")
        f.saisir("lampes", cle: cle, "cle-neuve-fictive")
        XCTAssertNil(try champ(f).refus)
        XCTAssertNotNil(p.modifierExemplaire(plugin: "lampes", id: id, nom: "L", saisies: try XCTUnwrap(f.brouillon("lampes")).saisies).exemplaire)
        XCTAssertEqual(monde.trousseau.contenu, ["cle-neuve-fictive"])
        XCTAssertEqual(p.sitesDesJetons(plugin: "lampes", id: id).aRedonner(saisies: ["serveur": "ailleurs.exemple.invalid"],
                                                                           manifeste: try XCTUnwrap(p.entree("lampes#\(id)")?.manifeste)), [])
    }

    /// Le disque refuse : l'ancienne adresse reste, et avec elle l'ancienne clé, pas la neuve.
    func testUneRetoucheQuiNeSEcritPasRendLAncienneCle() async throws {
        try await regler()
        chmod(monde.banc.racine.path, 0o500)
        XCTAssertNil(p.modifierExemplaire(plugin: "lampes", id: id, nom: "L", saisies: ["serveur": "ailleurs.exemple.invalid", cle: "cle-neuve-fictive"]).exemplaire)
        XCTAssertEqual(monde.trousseau.contenu, [CLE])
        XCTAssertEqual(p.sitesDesJetons(plugin: "lampes", id: id).aRedonner(saisies: ["serveur": "nas.local:8123"],
                                                                           manifeste: try XCTUnwrap(p.entree("lampes#\(id)")?.manifeste)), [])
    }

    func testConnecterNEssaiePasUneAdresseNeuveAvecLAncienneCle() async throws {
        try await regler()
        // Un réglage de plus rend l'exemplaire « à régler » : le parcours passe par « Connecter ».
        try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "1.1.0")
            .replacingOccurrences(of: #""reglages":["#, with: #""reglages":[{"cle":"piece","type":"texte","libelle":"Pièce","requis":true},"#))
        await p.decouvrir()
        await monde.ajout.ouvrir("lampes")
        monde.ajout.lireLAccord()
        await monde.ajout.accepter()
        XCTAssertEqual(monde.ajout.etape, .connecter)
        monde.ajout.saisir("piece", "salon")
        monde.ajout.saisir("serveur", "ailleurs.exemple.invalid")
        XCTAssertNotNil(monde.ajout.champsJetons.first?.demande)
        await monde.ajout.essayer()
        XCTAssertEqual(monde.serveur.jetonsVus, [], "aucune lecture")
        XCTAssertEqual(monde.ajout.champsJetons.first?.refus, SitesDesJetons.phraseRefus)
        monde.ajout.saisir("serveur", "nas.local:8123")
        XCTAssertNil(monde.ajout.champsJetons.first?.refus)
        await monde.ajout.essayer()
        XCTAssertEqual(monde.serveur.jetonsVus, [CLE])
    }

    /// Sous un champ : l'erreur s'il y en a une, sinon l'aide de l'auteur.
    func testLAideCedeLaPlaceALErreur() throws {
        let m = try ManifestePlugin.depuis(json: Data(MondeAjout.manifeste()
            .replacingOccurrences(of: #""libelle":"Adresse""#, with: #""libelle":"Adresse","aide":"AIDE-ADRESSE""#)
            .replacingOccurrences(of: #""libelle":"Clé""#, with: #""libelle":"Clé","aide":"AIDE-CLE""#).utf8))
        var b = BrouillonExemplaire(plugin: "lampes")
        func aides() -> [String?] {
            [PlanFormulaireExemplaire.champs(manifeste: m, brouillon: b).first?.aideVisible,
             PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: b, poses: []).first?.aideVisible]
        }
        XCTAssertEqual(aides(), ["AIDE-ADRESSE", "AIDE-CLE"])
        b.saisies["serveur"] = "pas une adresse"
        XCTAssertEqual(aides(), [nil, "AIDE-CLE"])
        b.saisies["serveur"] = "nas.local"
        b.refus = [RefusSaisie(cle: "serveur", phrase: "non"), RefusSaisie(cle: cle, phrase: "non")]
        XCTAssertEqual(aides(), [nil, nil])
    }

    /// Une clé rangée par l'app d'avant : notée au premier lancement, et à lui seul, même si le fichier change ensuite.
    func testLePremierLancementNoteLeSiteDesClesDAvant() async throws {
        try await regler()
        let t = monde.trousseau.jetons
        XCTAssertTrue(t.poser(CLE, plugin: "lampes", exemplaire: id, nom: "cle"), "comme l'app d'avant la rangeait")
        t.rangement.effacer("notes", "essai.sites")
        let relance = monde.relancer()
        await relance.decouvrir()
        let m = try XCTUnwrap(relance.entree("lampes#\(id)")?.manifeste)
        XCTAssertEqual(relance.sitesDesJetons(plugin: "lampes", id: id).aRedonner(saisies: ["serveur": "nas.local:8123"], manifeste: m), [])

        let fichier = try String(contentsOf: monde.fichierExemplaires, encoding: .utf8)
        XCTAssertTrue(fichier.contains("nas.local:8123"))
        try fichier.replacingOccurrences(of: "nas.local:8123", with: "ailleurs.exemple.invalid").write(to: monde.fichierExemplaires, atomically: true, encoding: .utf8)
        let encore = monde.relancer()
        await encore.decouvrir()
        XCTAssertEqual(encore.sitesDesJetons(plugin: "lampes", id: id).aRedonner(saisies: ["serveur": "ailleurs.exemple.invalid"], manifeste: m), ["cle"])
    }

    /// Un manifeste changé depuis l'accord dirait lui-même vers quelle adresse part la clé : il n'entre pas au plan, même une fois accepté.
    func testUnPluginChangeDepuisLAccordNEntrePasAuPlan() async throws {
        for change in [false, true] {
            try await regler()
            let t = monde.trousseau.jetons
            XCTAssertTrue(t.poser(CLE, plugin: "lampes", exemplaire: id, nom: "cle"))
            t.rangement.effacer("notes", "essai.sites")
            if change { try monde.ecrire("lampes", MondeAjout.manifeste().replacingOccurrences(of: "1.0.0", with: "1.1.0")) }
            let relance = monde.relancer()
            await relance.decouvrir()
            let m = try XCTUnwrap(relance.entree("lampes#\(id)")?.manifeste)
            XCTAssertEqual(relance.sitesDesJetons(plugin: "lampes", id: id).aRedonner(saisies: ["serveur": "nas.local:8123"], manifeste: m),
                           change ? ["cle"] : [])
        }
        try await monde.approuver("lampes")
        let encore = monde.relancer()
        await encore.decouvrir()
        XCTAssertEqual(encore.sitesDesJetons(plugin: "lampes", id: id).aRedonner(
            saisies: ["serveur": "nas.local:8123"], manifeste: try XCTUnwrap(encore.entree("lampes#\(id)")?.manifeste)), ["cle"])
    }

    /// Une ancienne clé est restée au trousseau sous « principal », sans exemplaire : le brouillon neuf ne le sait pas, le refus se dit.
    func testAjouterUnExemplaireDitQuUneAncienneCleEstARedonner() async throws {
        try await monde.approuver("lampes")
        XCTAssertTrue(monde.trousseau.jetons.poser(CLE, plugin: "lampes", exemplaire: id, nom: "cle"))
        let m = try XCTUnwrap(p.entree("lampes")?.manifeste), f = FormulairesExemplaire()
        func champ() throws -> ChampJeton {
            try XCTUnwrap(PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: XCTUnwrap(f.brouillon("lampes")), poses: []).first)
        }
        func ajouter() throws -> VerdictSaisie {
            let b = try XCTUnwrap(f.brouillon("lampes"))
            return p.ajouterExemplaire(plugin: "lampes", nom: b.nom, saisies: b.saisies)
        }
        f.ouvrir(plugin: "lampes")
        f.nommer("lampes", "Salon")
        f.saisir("lampes", cle: "serveur", "nas.local:8123")
        let refus = try ajouter().refus
        XCTAssertEqual(refus.map(\.cle), [cle])
        f.refuser("lampes", refus)
        XCTAssertEqual(try champ().refus, SitesDesJetons.phraseRefus)
        XCTAssertTrue(try champ().obligatoire)
        f.saisir("lampes", cle: cle, "cle-neuve-fictive")
        XCTAssertNil(try champ().refus)
        XCTAssertNotNil(try ajouter().exemplaire)
        XCTAssertEqual(monde.trousseau.contenu, ["cle-neuve-fictive"])
    }

    func testUneCleSansAdresseLeDitSousElle() throws {
        let m = try ManifestePlugin.depuis(json: Data(MondeAjout.manifeste().replacingOccurrences(of: #""requis":true"#, with: #""requis":false"#)
            .replacingOccurrences(of: "{reglage.serveur.origine}", with: "https://api.exemple.invalid").utf8))
        var b = BrouillonExemplaire(plugin: "lampes")
        func phrase(_ poses: Set<String>) -> String? {
            PlanFormulaireExemplaire.champsJetons(manifeste: m, brouillon: b, poses: poses).first?.sansAdresse
        }
        XCTAssertNil(phrase([]), "aucune clé : rien à dire")
        XCTAssertEqual(phrase(["cle"]), "Sans adresse dans « Adresse », cette clé ne part nulle part : ce qui en a besoin ne sera pas lu.")
        b.saisies[cle] = "cle-neuve-fictive"
        XCTAssertNotNil(phrase([]))
        b.saisies["serveur"] = "nas.local"
        XCTAssertNil(phrase(["cle"]))
    }

    /// Le vrai formulaire à l'écran : « Enregistrer » refusé met le clavier dans le champ de la clé, le bouton n'est jamais muet.
    func testLeRefusMetLeClavierDansLeChampDeLaCle() async throws {
        try await regler()
        let f = FormulairesExemplaire(), e = try XCTUnwrap(p.entree("lampes#\(id)"))
        f.ouvrir(retouche: e.exemplaire, sites: p.sitesDesJetons(plugin: "lampes", id: id))
        f.saisir("lampes", cle: "serveur", "ailleurs.exemple.invalid")
        let hote = NSHostingView(rootView: ExemplairesPluginVue(plugin: "lampes", manifeste: try XCTUnwrap(e.manifeste), entrees: [e], modele: p, formulaires: f)
            .frame(width: 700, height: 700))
        let fenetre = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        fenetre.isReleasedWhenClosed = false
        fenetre.contentView = hote
        defer { fenetre.close() }
        func clavierDansLaCle() -> Bool {
            hote.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            return fenetre.firstResponder is NSSecureTextField || (fenetre.firstResponder as? NSTextView)?.delegate is NSSecureTextField
        }
        XCTAssertFalse(clavierDansLaCle(), "le témoin")
        f.refuser("lampes", p.modifierExemplaire(plugin: "lampes", id: id, nom: "L", saisies: try XCTUnwrap(f.brouillon("lampes")).saisies).refus)
        XCTAssertTrue(clavierDansLaCle(), "\(String(describing: fenetre.firstResponder))")
    }
}
