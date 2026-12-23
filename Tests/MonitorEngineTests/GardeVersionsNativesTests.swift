// GardeVersionsNativesTests.swift
//
// LA GARDE MÉCANIQUE des versions natives (PLAN §1.9, D-V3, retour du 23/11 : « chaque widget/plugin doit être versionné de
// toute manière »). Le registre (`RegistreVersionsNatives`) porte, par widget natif, sa version ET l'empreinte de ses
// sources. Ce fichier échoue si l'empreinte d'un widget change sans que sa version monte, et il dit QUEL widget et QUEL
// fichier. Le geste qui la remet au vert est `python3 Scripts/monter-version.py monter <id> --niveau …` : à la main.
//
// Deux familles d'épreuves :
//   1. la garde sur le VRAI dépôt (lu depuis `#filePath`, aucun chemin de disque en dur) ;
//   2. les TÉMOINS : une racine jetable où l'on fabrique chaque écart (modifié, ajouté, retiré, déclaré mais absent,
//      empreinte retouchée) et où la garde DOIT rougir. Sans eux, une garde qui ne voit plus rien resterait verte.

import Foundation
import Testing
@testable import MonitorEngine

enum RacineDepot {
    /// Tests/MonitorEngineTests/<ce fichier> → la racine du dépôt (ou du worktree).
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
}

/// Une racine jetable : des fichiers, et un registre qu'on lit comme le vrai.
final class RacineJetable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("garde-versions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func ecrire(_ chemin: String, _ texte: String) throws {
        let f = url.appendingPathComponent(chemin)
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(texte.utf8).write(to: f)
    }

    func retirer(_ chemin: String) throws { try FileManager.default.removeItem(at: url.appendingPathComponent(chemin)) }

    /// Une unité dont l'empreinte est CELLE du disque à l'instant (la dernière montée).
    func unite(id: String = "u1", nom: String = "Première", version: String = "1.2.3",
               declare: [String]) throws -> UniteNative {
        let calcul = EmpreinteSources.calculer(racine: url, declare: declare)
        #expect(calcul.introuvables.isEmpty, "la racine jetable est mal montée : \(calcul.introuvables)")
        return UniteNative(id: id, nom: nom, portee: .publique, dOffice: true, version: try VersionSemVer.lire(version),
                           declare: declare, fichiers: calcul.fichiers, empreinte: calcul.empreinte)
    }
}

@Suite("Versions natives : la garde sur le dépôt")
struct GardeVersionsNativesDepotTests {

    /// Les unités que le CŒUR livre, dans l'ordre de son registre. Une unité qui s'ajoute ou disparaît change cette liste :
    /// c'est une décision (une version à écrire), pas un effet de bord. Depuis P5.3c (17/12), les unités d'un produit
    /// sont dans le registre de son exécutable (`VersionsDuProduit`) : ces épreuves ne lient aucun exécutable, elles lisent
    /// le registre du cœur seul.
    static let attendues = ["musique", "rdv", "meteo", "horloge", "services", "raccourcis", "maison", "theme-atelier"]

    /// Ce qu'un Dashboard PUBLIÉ propose : horloge, météo, musique, rendez-vous iCal, santé des services, le thème, le
    /// mécanisme des raccourcis, et Maison (Home Assistant est un produit répandu). Une table écrite ici, à la main, et pas
    /// dérivée du registre : y ranger une autre unité est une DÉCISION qui doit casser ce test.
    static let publiques: Set<String> = ["musique", "rdv", "meteo", "horloge", "services", "theme-atelier", "maison", "raccourcis"]

    /// Ce qu'un Dashboard publié a DÈS L'INSTALLATION (`d_office`). Maison est publique mais n'en fait pas partie : un plugin
    /// officiel que l'on ajoute. Même raison de l'écrire à la main.
    static let dOffice: Set<String> = ["musique", "rdv", "meteo", "horloge", "services", "theme-atelier", "raccourcis"]

    @Test("le registre se lit, avec toutes les unités natives attendues")
    func registreLisible() throws {
        let lues = try RegistreVersionsNatives.lire(RegistreVersionsNatives.litteral)
        #expect(lues.map(\.id) == Self.attendues)
        #expect(lues == RegistreVersionsNatives.unites, "le registre publié n'est pas celui du littéral")
        for u in lues {
            #expect(u.source == .natif)
            #expect(!u.nom.isEmpty, "« \(u.id) » n'a pas de nom")
            #expect(!u.fichiers.isEmpty, "« \(u.id) » n'a aucun fichier empreint : `amorcer` n'a pas été joué")
            #expect(u.empreinte.count == 64, "« \(u.id) » : l'empreinte n'est pas un sha256")
        }
    }

    @Test("d'office : sept unités, Maison est publique sans l'être ; aucune unité de l'atelier ne l'est")
    func dOfficeDeChaqueUnite() {
        let dOffice = Set(RegistreVersionsNatives.unites.filter(\.dOffice).map(\.id))
        #expect(dOffice == Self.dOffice, "d'office lues : \(dOffice.sorted())")
        let maison = RegistreVersionsNatives.unites.first { $0.id == "maison" }
        #expect(maison?.portee == .publique && maison?.dOffice == false, "Maison : publique, pas d'office")
        for u in RegistreVersionsNatives.unites where u.portee == .atelier {
            #expect(!u.dOffice, "« \(u.id) » est de l'atelier : elle n'est jamais d'office")
        }
        // D'office ⊂ public : une chose présente chez tout le monde dès l'installation ne peut pas être propre à l'atelier.
        #expect(Self.dOffice.isSubset(of: Self.publiques))
    }

    @Test("le registre du cœur ne porte QUE des unités publiques, les huit attendues, sans origine")
    func porteeDeChaqueUnite() throws {
        // Le littéral du cœur, pas `unites` : une épreuve qui lierait un exécutable verrait aussi les unités de son produit.
        let duCoeur = try RegistreVersionsNatives.lire(RegistreVersionsNatives.litteral)
        let publiques = Set(duCoeur.filter { $0.portee == .publique }.map(\.id))
        #expect(publiques == Self.publiques, "publiques lues : \(publiques.sorted())")
        // Une unité qui n'est pas publique se déclare dans le registre de son produit, jamais au cœur (P5.3c).
        let horsDuCoeur = duCoeur.filter { $0.portee != .publique }.map(\.id)
        #expect(horsDuCoeur.isEmpty, "le cœur nomme des unités qui ne sont pas publiques : \(horsDuCoeur)")
        for u in duCoeur { #expect(u.origine == nil, "« \(u.id) » est publique : elle n'a pas d'origine") }
    }

    @Test("sans produit, les unités sont celles du cœur ; un produit ajoute les siennes après, jamais une du cœur")
    func reunionAvecUnProduit() throws {
        #expect(try RegistreVersionsNatives.reunir(RegistreVersionsNatives.litteral, nil).map(\.id) == Self.attendues)
        let produit = #"{"schema": 1, "unites": [\#(RegistreVersionsNativesLectureTests.uniteAtelier)]}"#
        let reunies = try RegistreVersionsNatives.reunir(RegistreVersionsNatives.litteral, produit)
        #expect(reunies.map(\.id) == Self.attendues + ["de-l-atelier"])
        // Une unité du cœur redéclarée par le produit : refusée, jamais une version choisie en silence.
        let musique = RegistreVersionsNativesLectureTests.uniteAtelier.replacingOccurrences(of: "de-l-atelier", with: "musique")
        #expect(throws: ErreurRegistreVersions.doublon("musique")) {
            _ = try RegistreVersionsNatives.reunir(RegistreVersionsNatives.litteral, #"{"schema": 1, "unites": [\#(musique)]}"#)
        }
        // Un littéral de produit illisible fait échouer la réunion entière : `unites` est alors vide et la garde le dit.
        #expect(throws: (any Error).self) { _ = try RegistreVersionsNatives.reunir(RegistreVersionsNatives.litteral, "{pas du json") }
    }

    @Test("chaque empreinte du registre est celle des sources du dépôt — sinon : quel widget, quel fichier")
    func chaqueEmpreinteEstCelleDesSources() {
        var phrases: [String] = []
        for u in RegistreVersionsNatives.unites {
            phrases += EmpreinteSources.ecarts(racine: RacineDepot.url, unite: u).map(\.phrase)
        }
        #expect(phrases.isEmpty, Comment(rawValue: "\n" + phrases.joined(separator: "\n")))
    }

    @Test("une unité ne déclare que des fichiers du dépôt : jamais absolus, jamais sortis par ..")
    func declareResteDansLeDepot() {
        for u in RegistreVersionsNatives.unites {
            for d in u.declare {
                #expect(d.hasPrefix("Sources/"), "« \(u.id) » déclare « \(d) » hors de Sources/")
            }
        }
    }

    @Test("le registre lui-même n'est dans la liste d'aucune unité : il changerait à chaque montée")
    func leRegistreNEstPasSonPropreSujet() {
        let registre = "Sources/MonitorEngine/Versions/RegistreVersionsNatives.swift"
        for u in RegistreVersionsNatives.unites {
            #expect(!u.fichiers.keys.contains(registre), "« \(u.id) » empreint le registre : la montée ne se stabiliserait jamais")
        }
    }
}

@Suite("Versions natives : les témoins de la garde")
struct GardeVersionsNativesTemoinsTests {

    @Test("l'empreinte est celle des lignes « chemin⇥sha » triées : un vecteur fixé, le même que le script Python")
    func vecteurDEmpreinte() {
        // sha256("a\t1\nb\t2\n") calculé par hashlib ; l'ordre du dictionnaire ne compte pas.
        #expect(EmpreinteSources.empreinte(de: ["b": "2", "a": "1"]) == "6d2d1bd0abaed39e891321f7fb19d3f21108674b420432e927ae2fb4d0b7fb73")
        #expect(EmpreinteSources.empreinte(de: [:]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test("un registre à jour n'a aucun écart")
    func aJour() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n"); try r.ecrire("dir/b.txt", "bravo\n")
        let u = try r.unite(declare: ["a.txt", "dir/"])
        #expect(EmpreinteSources.ecarts(racine: r.url, unite: u).isEmpty)
    }

    @Test("un fichier modifié : la phrase nomme le widget, sa version, le fichier, et le geste")
    func fichierModifie() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n"); try r.ecrire("dir/b.txt", "bravo\n")
        let u = try r.unite(declare: ["a.txt", "dir/"])
        try r.ecrire("dir/b.txt", "bravo changé\n")
        let ecarts = EmpreinteSources.ecarts(racine: r.url, unite: u)
        #expect(ecarts.map(\.genre) == [.modifie])
        #expect(ecarts.first?.fichier == "dir/b.txt")
        let phrase = try #require(ecarts.first?.phrase)
        #expect(phrase.contains("« Première »") && phrase.contains("(u1, 1.2.3)"), Comment(rawValue: phrase))
        #expect(phrase.contains("« dir/b.txt » a changé sans que la version monte"), Comment(rawValue: phrase))
        #expect(phrase.contains("monter u1 --niveau"), Comment(rawValue: phrase))
    }

    @Test("un fichier ajouté dans un dossier déclaré")
    func fichierAjoute() throws {
        let r = try RacineJetable()
        try r.ecrire("dir/b.txt", "bravo\n")
        let u = try r.unite(declare: ["dir/"])
        try r.ecrire("dir/sous/neuf.txt", "neuf\n")
        let ecarts = EmpreinteSources.ecarts(racine: r.url, unite: u)
        #expect(ecarts.map(\.genre) == [.ajoute])
        #expect(ecarts.first?.fichier == "dir/sous/neuf.txt")
    }

    @Test("un fichier retiré")
    func fichierRetire() throws {
        let r = try RacineJetable()
        try r.ecrire("dir/b.txt", "bravo\n"); try r.ecrire("dir/c.txt", "charlie\n")
        let u = try r.unite(declare: ["dir/"])
        try r.retirer("dir/c.txt")
        let ecarts = EmpreinteSources.ecarts(racine: r.url, unite: u)
        #expect(ecarts.map(\.genre) == [.retire])
        #expect(ecarts.first?.fichier == "dir/c.txt")
    }

    @Test("un fichier déclaré qui n'existe plus est une phrase, pas un plantage")
    func declareIntrouvable() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n"); try r.ecrire("seul.txt", "seul\n")
        let u = try r.unite(declare: ["a.txt", "seul.txt"])
        try r.retirer("seul.txt")
        let ecarts = EmpreinteSources.ecarts(racine: r.url, unite: u)
        #expect(ecarts.contains { $0.genre == .declareIntrouvable && $0.fichier == "seul.txt" })
        #expect(ecarts.contains { $0.genre == .retire && $0.fichier == "seul.txt" })
    }

    @Test("un dossier déclaré qui n'existe pas")
    func dossierIntrouvable() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n")
        let u = UniteNative(id: "u1", nom: "Première", portee: .publique, dOffice: true, version: try VersionSemVer.lire("1.0.0"),
                            declare: ["a.txt", "absent/"], fichiers: [:], empreinte: "")
        #expect(EmpreinteSources.ecarts(racine: r.url, unite: u).contains { $0.genre == .declareIntrouvable && $0.fichier == "absent/" })
    }

    @Test("un fichier hors liste ne change rien : la limite assumée, dite une fois")
    func horsListe() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n"); try r.ecrire("hors.txt", "pas déclaré\n")
        let u = try r.unite(declare: ["a.txt"])
        try r.ecrire("hors.txt", "changé mais non déclaré\n")
        #expect(EmpreinteSources.ecarts(racine: r.url, unite: u).isEmpty)
    }

    @Test("un nom caché ne compte pas, ni dans un dossier ni comme dossier")
    func nomsCaches() throws {
        let r = try RacineJetable()
        try r.ecrire("dir/b.txt", "bravo\n")
        let u = try r.unite(declare: ["dir/"])
        try r.ecrire("dir/.DS_Store", "bruit\n"); try r.ecrire("dir/.cache/x.txt", "bruit\n")
        #expect(EmpreinteSources.ecarts(racine: r.url, unite: u).isEmpty)
    }

    @Test("une empreinte retouchée à la main, sans toucher aux fichiers, rougit")
    func empreinteRetouchee() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n")
        let sain = try r.unite(declare: ["a.txt"])
        let retouche = UniteNative(id: sain.id, nom: sain.nom, portee: sain.portee, dOffice: sain.dOffice, version: sain.version,
                                   declare: sain.declare, fichiers: sain.fichiers, empreinte: String(repeating: "0", count: 64))
        let ecarts = EmpreinteSources.ecarts(racine: r.url, unite: retouche)
        #expect(ecarts.map(\.genre) == [.empreinteIncoherente])
    }

    @Test("une montée qui n'a mis à jour que les fichiers notés, pas l'empreinte, rougit aussi")
    func fichiersNotesSansEmpreinte() throws {
        let r = try RacineJetable()
        try r.ecrire("a.txt", "alpha\n")
        let sain = try r.unite(declare: ["a.txt"])
        try r.ecrire("a.txt", "alpha changé\n")
        let nouveau = EmpreinteSources.calculer(racine: r.url, declare: ["a.txt"])
        // Le registre garde l'ANCIENNE empreinte avec les NOUVEAUX fichiers : incohérent, jamais accepté.
        let moitie = UniteNative(id: sain.id, nom: sain.nom, portee: sain.portee, dOffice: sain.dOffice, version: sain.version,
                                 declare: sain.declare, fichiers: nouveau.fichiers, empreinte: sain.empreinte)
        #expect(EmpreinteSources.ecarts(racine: r.url, unite: moitie).map(\.genre) == [.empreinteIncoherente])
    }
}

@Suite("Versions natives : lecture du registre")
struct RegistreVersionsNativesLectureTests {

    /// Une unité de produit bien formée (portée `atelier`, son origine, jamais d'office), pour les épreuves de la réunion.
    static let uniteAtelier = """
        {"id": "de-l-atelier", "nom": "Une", "source": "natif", "portee": "atelier", "origine": "Un service", "d_office": false,
         "version": "1.0.0", "declare": ["Sources/a.swift"], "fichiers": {}, "empreinte": ""}
        """

    private func unite(id: String = "u1", version: String = "1.0.0", extra: String = "", dOffice: Bool = true) -> String {
        """
        {"id": "\(id)", "nom": "Une", "source": "natif", "portee": "public", "d_office": \(dOffice), "version": "\(version)",
         "declare": ["Sources/a.swift"], "fichiers": {}, "empreinte": ""\(extra)}
        """
    }

    private func registre(_ unites: [String], schema: Int = RegistreVersionsNatives.schema) -> String {
        "{\"schema\": \(schema), \"unites\": [\(unites.joined(separator: ","))]}"
    }

    @Test("un registre bien formé se lit")
    func bienForme() throws {
        let lues = try RegistreVersionsNatives.lire(registre([unite(id: "a"), unite(id: "b", version: "0.1.0-beta.1+b5")]))
        #expect(lues.map(\.id) == ["a", "b"])
        #expect(lues[1].version.texte == "0.1.0-beta.1+b5")
    }

    @Test("une version qui n'est pas du SemVer est refusée, avec l'unité et la version en cause")
    func versionRefusee() {
        for mauvaise in ["v1", "1.0", "beta", "01.0.0", "1.0.0 ", ""] {
            do {
                _ = try RegistreVersionsNatives.lire(registre([unite(version: mauvaise)]))
                Issue.record("« \(mauvaise) » aurait dû être refusée")
            } catch {
                #expect(error.phrase.contains("« u1 »"), Comment(rawValue: error.phrase))
                #expect(error.phrase.contains("« \(mauvaise) »") || mauvaise.isEmpty, Comment(rawValue: error.phrase))
            }
        }
    }

    @Test("deux fois la même unité, un schéma inconnu, un JSON cassé, une source qui n'est pas natif")
    func autresRefus() {
        #expect(throws: ErreurRegistreVersions.doublon("u1")) {
            _ = try RegistreVersionsNatives.lire(registre([unite(), unite()]))
        }
        #expect(throws: ErreurRegistreVersions.schemaInconnu(2)) {
            _ = try RegistreVersionsNatives.lire(registre([unite()], schema: 2))
        }
        #expect(throws: ErreurRegistreVersions.illisible("JSON invalide")) {
            _ = try RegistreVersionsNatives.lire("{pas du json")
        }
        let plugin = unite().replacingOccurrences(of: "\"natif\"", with: "\"plugin\"")
        #expect(throws: (any Error).self) { _ = try RegistreVersionsNatives.lire(registre([plugin])) }
    }

    @Test("un chemin déclaré qui sort de la racine est refusé")
    func cheminQuiSort() {
        for mauvais in ["/etc/passwd", "Sources/../../etc/passwd"] {
            let u = unite().replacingOccurrences(of: "Sources/a.swift", with: mauvais)
            #expect(throws: (any Error).self, "« \(mauvais) »") { _ = try RegistreVersionsNatives.lire(registre([u])) }
        }
    }

    @Test("un fichier déclaré deux fois est refusé : l'empreinte le compterait deux fois et la phrase d'écart le dirait deux fois")
    func fichierDeclareDeuxFois() {
        let double = unite().replacingOccurrences(of: "[\"Sources/a.swift\"]", with: "[\"Sources/a.swift\", \"Sources/a.swift\"]")
        #expect(double != unite(), "l'essai doit vraiment doubler la déclaration")
        do {
            _ = try RegistreVersionsNatives.lire(registre([double]))
            Issue.record("une déclaration en double aurait dû être refusée")
        } catch {
            #expect(error.phrase.contains("« u1 »") && error.phrase.contains("sans doublon"), Comment(rawValue: error.phrase))
        }
        // Témoin : deux fichiers différents passent.
        let deux = unite().replacingOccurrences(of: "[\"Sources/a.swift\"]", with: "[\"Sources/a.swift\", \"Sources/b.swift\"]")
        #expect((try? RegistreVersionsNatives.lire(registre([deux])))?.first?.declare == ["Sources/a.swift", "Sources/b.swift"])
    }

    @Test("la portée est obligatoire et jamais devinée : absente ou inconnue, l'unité est refusée et nommée")
    func porteeObligatoire() {
        let sans = unite().replacingOccurrences(of: "\"portee\": \"public\", ", with: "")
        #expect(sans != unite(), "l'essai doit vraiment retirer la portée")
        let inconnue = unite().replacingOccurrences(of: "\"public\"", with: "\"tous\"")
        for (essai, mot) in [(sans, "manque la portée"), (inconnue, "« tous » est inconnue")] {
            do {
                _ = try RegistreVersionsNatives.lire(registre([essai]))
                Issue.record("une portée « \(mot) » aurait dû être refusée")
            } catch {
                #expect(error.phrase.contains("« u1 »") && error.phrase.contains(mot), Comment(rawValue: error.phrase))
            }
        }
    }

    @Test("une unité de l'atelier dit d'où elle vient ; une unité publique n'a pas d'origine")
    func origineSelonLaPortee() throws {
        let atelier = unite(dOffice: false).replacingOccurrences(of: "\"public\"", with: "\"atelier\"")
        // Témoin : avec son origine, l'unité de l'atelier se lit, et la portée est celle qu'on a écrite.
        let lue = try RegistreVersionsNatives.lire(registre([atelier.replacingOccurrences(
            of: "\"empreinte\": \"\"", with: "\"empreinte\": \"\", \"origine\": \"Square\"")]))
        #expect(lue.first?.portee == .atelier && lue.first?.origine == "Square")
        // Sans origine, ou avec une origine vide : refusée.
        for sansOrigine in [atelier,
                            atelier.replacingOccurrences(of: "\"empreinte\": \"\"", with: "\"empreinte\": \"\", \"origine\": \"\"")] {
            do {
                _ = try RegistreVersionsNatives.lire(registre([sansOrigine]))
                Issue.record("une unité de l'atelier sans origine aurait dû être refusée")
            } catch {
                #expect(error.phrase.contains("« u1 »") && error.phrase.contains("d'où elle vient"), Comment(rawValue: error.phrase))
            }
        }
        // Une unité publique qui dit une origine : refusée (elle est livrée avec le Dashboard).
        let publiqueAvecOrigine = unite().replacingOccurrences(
            of: "\"empreinte\": \"\"", with: "\"empreinte\": \"\", \"origine\": \"Square\"")
        do {
            _ = try RegistreVersionsNatives.lire(registre([publiqueAvecOrigine]))
            Issue.record("une unité publique avec une origine aurait dû être refusée")
        } catch {
            #expect(error.phrase.contains("« u1 »") && error.phrase.contains("n'a pas d'origine"), Comment(rawValue: error.phrase))
        }
    }

    @Test("d'office est obligatoire et jamais deviné ; une unité de l'atelier n'est jamais d'office ; une publique peut ne pas l'être")
    func dOfficeObligatoire() throws {
        // Absent ou pas un booléen : refusé, l'unité est nommée.
        let sans = unite().replacingOccurrences(of: "\"d_office\": true, ", with: "")
        #expect(sans != unite(), "l'essai doit vraiment retirer d_office")
        let texte = unite().replacingOccurrences(of: "\"d_office\": true", with: "\"d_office\": \"oui\"")
        for (essai, mot) in [(sans, "manque « d_office »"), (texte, "manque « d_office »")] {
            do {
                _ = try RegistreVersionsNatives.lire(registre([essai]))
                Issue.record("un d_office absent ou mal typé aurait dû être refusé")
            } catch {
                #expect(error.phrase.contains("« u1 »") && error.phrase.contains(mot), Comment(rawValue: error.phrase))
            }
        }
        // Une unité de l'atelier d'office : refusée.
        let atelierDOffice = unite().replacingOccurrences(of: "\"public\"", with: "\"atelier\"")
            .replacingOccurrences(of: "\"empreinte\": \"\"", with: "\"empreinte\": \"\", \"origine\": \"Square\"")
        do {
            _ = try RegistreVersionsNatives.lire(registre([atelierDOffice]))
            Issue.record("une unité de l'atelier d'office aurait dû être refusée")
        } catch {
            #expect(error.phrase.contains("« u1 »") && error.phrase.contains("jamais d'office"), Comment(rawValue: error.phrase))
        }
        // Témoin : publique et PAS d'office (Maison) se lit, avec les deux valeurs telles qu'écrites.
        let lues = try RegistreVersionsNatives.lire(registre([unite(id: "ajoutee", dOffice: false), unite(id: "livree")]))
        #expect(lues.map(\.dOffice) == [false, true])
        #expect(lues.allSatisfy { $0.portee == .publique })
    }

    @Test("un identifiant qui n'est pas minuscules-chiffres-tirets est refusé")
    func identifiantRefuse() {
        #expect(throws: (any Error).self) { _ = try RegistreVersionsNatives.lire(registre([unite(id: "Musique")])) }
    }
}
