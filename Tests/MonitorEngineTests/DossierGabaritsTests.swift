// DossierGabaritsTests.swift
//
// Le dossier des gabarits de musique (V1.7 étape 4) : mêmes garanties que le dossier des thèmes. Un fichier refusé est
// LISTÉ avec sa phrase, un lien n'est jamais suivi, un fichier trop gros n'est jamais lu, l'ordre est celui des octets du
// nom. Aucun chemin de disque en dur : chaque essai travaille dans son propre dossier temporaire, effacé à la fin.

import Foundation
import Testing
@testable import MonitorEngine

/// Les gabarits d'exemple du SDK (`plugin-sdk/exemples/gabarits-musique`), lus depuis le dépôt, jamais recopiés.
enum ExemplesGabarits {
    static func octets(_ nom: String, fichier: StaticString = #filePath) throws -> Data {
        var url = URL(fileURLWithPath: "\(fichier)")
        for _ in 0..<3 { url.deleteLastPathComponent() }   // Tests/MonitorEngineTests/X.swift → la racine du dépôt
        return try Data(contentsOf: url.appendingPathComponent("plugin-sdk/exemples/gabarits-musique/\(nom).gabarit.json"))
    }
}

@Suite("Gabarits de musique : le dossier de la personne")
struct DossierGabaritsTests {

    private func dansUnDossier(_ corps: (URL) throws -> Void) throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("gabarits-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        try corps(d)
    }

    private func ecrire(_ d: URL, _ nom: String, _ data: Data) throws { try data.write(to: d.appendingPathComponent(nom)) }

    @Test("l'exemple du SDK est un gabarit valide, tuile et ambient")
    func exempleValide() throws {
        let g = try GabaritMusique.lire(try ExemplesGabarits.octets("affiche"))
        #expect(g.nom == "Affiche")
        #expect(g.tuile?.map(\.bloc) == [.pochette, .titre, .artiste, .progression, .controles])
        #expect(g.ambient?.map(\.bloc) == [.neon, .pochette, .titre, .artiste, .paroles, .onde])
    }

    @Test("un dossier absent est vide")
    func absent() {
        let inexistant = FileManager.default.temporaryDirectory.appendingPathComponent("gabarits-absent-\(UUID().uuidString)")
        #expect(DossierGabarits.lister(inexistant) == .vide)
    }

    @Test("un gabarit valide est listé sous le nom de son fichier, un gabarit cassé avec la phrase de son refus")
    func valideEtRefuse() throws {
        try dansUnDossier { d in
            try ecrire(d, "affiche.gabarit.json", try ExemplesGabarits.octets("affiche"))
            try ecrire(d, "casse.gabarit.json", Data("{".utf8))
            let liste = DossierGabarits.lister(d)
            #expect(liste.entrees.map(\.id) == ["affiche", "casse"])
            #expect(liste.entree("affiche")?.gabarit?.nom == "Affiche")
            #expect(liste.entree("affiche")?.libelle == "Affiche")
            #expect(liste.entree("casse")?.libelle == "casse")
            guard case .refuse(let phrase)? = liste.entree("casse")?.issue else { Issue.record("« casse » devait être refusé"); return }
            #expect(phrase.hasPrefix("Le gabarit n'est pas du JSON lisible"))
            #expect(liste.ignores == 0)
        }
    }

    @Test("ni les autres fichiers, ni les fichiers cachés, ni un dossier nommé comme un gabarit n'y sont")
    func ignoreCeQuiNEstPasUnGabarit() throws {
        try dansUnDossier { d in
            try ecrire(d, "notes.txt", Data("x".utf8))
            try ecrire(d, ".cache.gabarit.json", try ExemplesGabarits.octets("affiche"))
            try FileManager.default.createDirectory(at: d.appendingPathComponent("dossier.gabarit.json"), withIntermediateDirectories: false)
            try ecrire(d, "vrai.gabarit.json", try ExemplesGabarits.octets("affiche"))
            #expect(DossierGabarits.lister(d).entrees.map(\.id) == ["vrai"])
        }
    }

    @Test("un lien n'est JAMAIS suivi : il est listé refusé, même vers un gabarit valide")
    func lienRefuse() throws {
        try dansUnDossier { d in
            let cible = d.appendingPathComponent("cible.txt")
            try (try ExemplesGabarits.octets("affiche")).write(to: cible)
            try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("lien.gabarit.json"), withDestinationURL: cible)
            guard case .refuse(let phrase)? = DossierGabarits.lister(d).entree("lien")?.issue else {
                Issue.record("un lien devait être refusé"); return
            }
            #expect(phrase.contains("lien"))
        }
    }

    @Test("un fichier de plus de 16 Ko est refusé sur sa taille, sans être lu ; 16 Ko pile est lu")
    func tailles() throws {
        try dansUnDossier { d in
            try ecrire(d, "gros.gabarit.json", Data(repeating: 0x20, count: GabaritMusique.tailleMax + 100))
            try ecrire(d, "pile.gabarit.json", Data(repeating: 0x20, count: GabaritMusique.tailleMax))
            let liste = DossierGabarits.lister(d)
            guard case .refuse(let gros)? = liste.entree("gros")?.issue else { Issue.record("trop gros"); return }
            #expect(gros == ErreurGabaritMusique.tailleExcessive(GabaritMusique.tailleMax + 100).phrase)
            guard case .refuse(let pile)? = liste.entree("pile")?.issue else { Issue.record("16 Ko de blancs : illisible"); return }
            #expect(pile.hasPrefix("Le gabarit n'est pas du JSON lisible"))
        }
    }

    @Test("l'ordre est celui des octets du nom, et trente-deux fichiers sont lus, le reste compté")
    func ordreEtPlafond() throws {
        try dansUnDossier { d in
            for nom in ["b", "a", "Z", "é", "a-2"] { try ecrire(d, "\(nom).gabarit.json", Data("{".utf8)) }
            #expect(DossierGabarits.lister(d).entrees.map(\.id) == ["Z", "a", "a-2", "b", "é"])
        }
        try dansUnDossier { d in
            for k in 0..<(DossierGabarits.maxFichiers + 3) { try ecrire(d, String(format: "g%03d.gabarit.json", k), Data("{".utf8)) }
            let liste = DossierGabarits.lister(d)
            #expect(liste.entrees.count == DossierGabarits.maxFichiers)
            #expect(liste.ignores == 3)
        }
    }

    @Test("le dossier par défaut est dans Application Support, sous AtelierDashboard/gabarits-musique")
    func dossierParDefaut() {
        #expect(DossierGabarits.dossierParDefaut().path
            .hasSuffix("/Application Support/\(IdentiteProduit.courante.nomCourt)/gabarits-musique")) // celui du produit (P4)
    }
}
