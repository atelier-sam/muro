import XCTest
import MonitorEngine
@testable import AtelierDashboard

// V1.9 (PLAN §1.9, D-V4) : `exemplaires.json` note la version du plugin installée quand les réglages ont été écrits
// (`version_posee`). Des réglages qu'une version PLUS RÉCENTE a écrits ne sont ni devinés, ni lus, ni réécrits, et une phrase
// dit les deux numéros. Tout se joue dans un dossier jetable, avec un lecteur fictif : jamais le fichier de la personne.

// MARK: - Le fichier

final class MagasinExemplairesVersionPoseeTests: XCTestCase {
    private var dossier: URL!
    private var magasin: MagasinExemplaires { MagasinExemplaires(fichier: dossier.appendingPathComponent("exemplaires.json")) }

    override func setUpWithError() throws {
        dossier = FileManager.default.temporaryDirectory.appendingPathComponent("exemplaires-version-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dossier) }

    func testLaNoteVoyageDansLeFichierEtEstRelueATelleQuelle() throws {
        let liste = [ExemplairePlugin(plugin: "lampe", id: "salon", nom: "Salon", valeurs: ["entite": .texte("x")], versionPosee: "1.2.0"),
                     ExemplairePlugin(plugin: "lampe", id: "cave", nom: "Cave")]
        try magasin.ecrire(liste)
        let texte = try String(contentsOf: magasin.fichier, encoding: .utf8)
        XCTAssertTrue(texte.contains("\"version_posee\" : \"1.2.0\""), texte)
        XCTAssertEqual(texte.components(separatedBy: "version_posee").count - 1, 1, "l'exemplaire sans note n'en reçoit pas en passant")
        guard case .lu(let lus, let phrases) = magasin.lire() else { return XCTFail("illisible") }
        XCTAssertEqual(lus.map(\.versionPosee), ["1.2.0", nil])
        XCTAssertTrue(phrases.isEmpty, "\(phrases)")
        // Le fichier reste en version 1 : l'ajout est une clé de plus, pas un autre format.
        XCTAssertTrue(texte.contains("\"version\" : 1"))
    }

    func testUneNoteQuiNEstPasDuSemVerEstDiteGardeeEtLExemplaireLu() throws {
        try Data(#"""
        {"version":1,"exemplaires":[
          {"plugin":"lampe","id":"salon","nom":"Salon","valeurs":{},"version_posee":"beta"},
          {"plugin":"lampe","id":"cave","nom":"Cave","valeurs":{},"version_posee":"1.0.0"}]}
        """#.utf8).write(to: magasin.fichier)
        guard case .lu(let lus, let phrases) = magasin.lire() else { return XCTFail("illisible") }
        XCTAssertEqual(lus.map(\.cle), ["lampe#salon", "lampe#cave"], "l'exemplaire est lu comme avant")
        XCTAssertEqual(lus.first?.versionPosee, "beta", "la note n'est ni corrigée ni effacée")
        XCTAssertEqual(phrases.count, 1, "\(phrases)")
        XCTAssertTrue(phrases[0].contains("lampe#salon") && phrases[0].contains("beta") && phrases[0].contains("SemVer"), phrases[0])
    }

    func testUneNoteQuiNEstPasUnTexteFaitIgnorerCetExemplaireEtLeDit() throws {
        try Data(#"""
        {"version":1,"exemplaires":[{"plugin":"lampe","id":"salon","nom":"Salon","valeurs":{},"version_posee":7}]}
        """#.utf8).write(to: magasin.fichier)
        guard case .lu(let lus, let phrases) = magasin.lire() else { return XCTFail("illisible") }
        XCTAssertTrue(lus.isEmpty)
        XCTAssertEqual(phrases.count, 1)
    }
}

// MARK: - Le modèle

@MainActor
final class ExemplairesVersionPoseeModeleTests: XCTestCase {
    private var banc: BancPlugins!
    private var horloge: HorlogeDeTest!
    private var journal: JournalLectures!

    private let reglages: [[String: Any]] = [
        ["cle": "entite", "type": "texte", "libelle": "Entité", "requis": true],
    ]

    override func setUpWithError() throws {
        banc = try BancPlugins.creer()
        horloge = HorlogeDeTest()
        journal = JournalLectures()
    }
    override func tearDown() { banc.nettoyer() }

    private var fichierExemplaires: URL { banc.racine.appendingPathComponent("exemplaires.json") }

    private func modele() async -> ModelePlugins {
        let h = horloge!, j = journal!
        let m = ModelePlugins(dossier: banc.plugins, registre: banc.registre, home: banc.racine.path,
                              horloge: { h.maintenant },
                              lecteur: { _, exemplaire, _, _ in
                                  j.noter(exemplaire)
                                  return .success(try! reponse(reponseJSON(epoch: h.epoch)))
                              })
        await m.decouvrir()
        return m
    }

    private func approuver(_ m: ModelePlugins, _ id: String) async throws {
        // Déjà approuvé (le registre survit d'un modèle à l'autre du même banc) : rien à faire.
        guard m.entrees.first(where: { $0.pluginId == id })?.approbation != .approuve else { return }
        let vue = try XCTUnwrap(m.entrees.first { $0.pluginId == id }?.empreinte)
        await XCTAssertTrueAsync(await m.approuver(id, vue: vue, alerteEchec: false))
    }

    /// Un fichier d'exemplaires écrit « par un autre Dashboard » : `salon` porte la note `noteSalon`.
    private func ecrireFichier(noteSalon: String?, avecCave: Bool = false) throws {
        let note = noteSalon.map { #","version_posee":"\#($0)""# } ?? ""
        let cave = avecCave ? #",{"plugin":"lampe","id":"cave","nom":"Cave","valeurs":{"entite":"light.cave"}}"# : ""
        try Data(#"""
        {"version":1,"exemplaires":[{"plugin":"lampe","id":"salon","nom":"Salon","valeurs":{"entite":"light.salon","autre":3}\#(note)}\#(cave)]}
        """#.utf8).write(to: fichierExemplaires)
    }

    func testDesReglagesEcritsParUneVersionPlusRecenteNeSontNiLusNiPosablesNiRetouches() async throws {
        try banc.installerV2("lampe", reglages: reglages)             // le plugin installé est en 1.0.0
        try ecrireFichier(noteSalon: "2.0.0")
        let avant = try Data(contentsOf: fichierExemplaires)
        let m = await modele()
        try await approuver(m, "lampe")

        let e = try XCTUnwrap(m.entree("lampe#salon"))
        XCTAssertEqual(e.etatExemplaire, .plusRecent(posee: "2.0.0", installee: "1.0.0"))
        XCTAssertFalse(e.estPosable, "il ne demande pas de place au mur")
        await m.lire(["lampe#salon"])
        XCTAssertTrue(journal.de("lampe#salon").isEmpty, "ses réglages ne sont jamais passés à un plugin plus ancien")

        // La retouche est refusée DANS LE MODÈLE (la vue masque seulement le bouton), avec les deux numéros.
        let v = m.modifierExemplaire(plugin: "lampe", id: "salon", nom: "Salon bis", saisies: ["entite": "light.autre"])
        XCTAssertNil(v.exemplaire)
        let phrase = try XCTUnwrap(v.refus.first?.phrase)
        XCTAssertTrue(phrase.contains("2.0.0") && phrase.contains("1.0.0") && phrase.contains("« Salon »"), phrase)
        XCTAssertEqual(try Data(contentsOf: fichierExemplaires), avant, "le fichier n'a pas bougé d'un octet")
        XCTAssertEqual(m.exemplaires.de(plugin: "lampe").first?.valeurs["autre"], .nombre(3), "et rien n'a été deviné ni perdu en mémoire")
    }

    func testTemoinLaMemeNoteQueLePluginOuUnePlusAncienneLaisseLExemplaireNormal() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        for note in ["1.0.0", "0.9.0", nil] {
            try ecrireFichier(noteSalon: note)
            let m = await modele()
            try await approuver(m, "lampe")
            XCTAssertEqual(m.entree("lampe#salon")?.etatExemplaire, .pret, "note : \(note ?? "aucune")")
            // Témoin de la lecture : elle PART pour un exemplaire prêt (sans quoi « jamais lu » du test voisin ne prouverait rien).
            let lecturesAvant = journal.de("lampe#salon").count
            await m.lire(["lampe#salon"])
            XCTAssertEqual(journal.de("lampe#salon").count, lecturesAvant + 1, "note : \(note ?? "aucune")")
            let v = m.modifierExemplaire(plugin: "lampe", id: "salon", nom: "Salon", saisies: ["entite": "light.salon"])
            XCTAssertNotNil(v.exemplaire, "note : \(note ?? "aucune") ; refus : \(v.refus)")
        }
    }

    func testAjouterUnExemplaireNeToucheNiLaNoteNiLesReglagesDUnExemplairePlusRecent() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        try ecrireFichier(noteSalon: "2.0.0")
        let m = await modele()
        try await approuver(m, "lampe")
        let v = m.ajouterExemplaire(plugin: "lampe", nom: "Cave", saisies: ["entite": "light.cave"])
        XCTAssertEqual(v.exemplaire?.versionPosee, "1.0.0", "ce que la personne saisit est écrit par la version installée")

        guard case .lu(let ecrits, let phrases) = MagasinExemplaires(fichier: fichierExemplaires).lire() else { return XCTFail("illisible") }
        XCTAssertTrue(phrases.isEmpty, "\(phrases)")
        let salon = try XCTUnwrap(ecrits.first { $0.id == "salon" })
        XCTAssertEqual(salon.versionPosee, "2.0.0", "la note n'est pas abaissée par une écriture d'une version plus ancienne")
        XCTAssertEqual(salon.valeurs, ["entite": .texte("light.salon"), "autre": .nombre(3)], "ni ses réglages")
        // Le neuf prend l'identifiant que le modèle lui donne (le premier exemplaire à régler est « principal »), pas celui du nom.
        let neufId = try XCTUnwrap(v.exemplaire?.id)
        XCTAssertEqual(ecrits.first { $0.id == neufId }?.versionPosee, "1.0.0", "la note est dans le FICHIER, pas seulement en mémoire")
    }

    func testUnExemplaireSansNoteNEnRecoitUneQueParUnGesteSurLui() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        try ecrireFichier(noteSalon: nil, avecCave: true)
        let m = await modele()
        try await approuver(m, "lampe")
        // Une écriture pour une autre raison (la cave est retouchée) ne note pas le salon : on ne devine pas qui l'avait écrit.
        XCTAssertNotNil(m.modifierExemplaire(plugin: "lampe", id: "cave", nom: "Cave", saisies: ["entite": "light.cave2"]).exemplaire)
        guard case .lu(let apres, _) = MagasinExemplaires(fichier: fichierExemplaires).lire() else { return XCTFail("illisible") }
        XCTAssertNil(apres.first { $0.id == "salon" }?.versionPosee)
        XCTAssertEqual(apres.first { $0.id == "cave" }?.versionPosee, "1.0.0")
        // Un geste sur le salon le note.
        XCTAssertNotNil(m.modifierExemplaire(plugin: "lampe", id: "salon", nom: "Salon", saisies: ["entite": "light.salon"]).exemplaire)
        guard case .lu(let fin, _) = MagasinExemplaires(fichier: fichierExemplaires).lire() else { return XCTFail("illisible") }
        XCTAssertEqual(fin.first { $0.id == "salon" }?.versionPosee, "1.0.0")
    }

    func testOnPeutRetirerUnExemplairePlusRecentSurGesteExplicite() async throws {
        try banc.installerV2("lampe", reglages: reglages)
        try ecrireFichier(noteSalon: "2.0.0")
        let m = await modele()
        try await approuver(m, "lampe")
        XCTAssertTrue(m.retirerExemplaire(plugin: "lampe", id: "salon"))
        XCTAssertTrue(m.exemplaires.de(plugin: "lampe").isEmpty)
    }
}
