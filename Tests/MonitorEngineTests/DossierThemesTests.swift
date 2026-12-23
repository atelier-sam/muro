// DossierThemesTests.swift
//
// Le dossier des thèmes de la personne (V1 §1.4) : un fichier refusé est LISTÉ avec sa phrase, un lien n'est jamais
// suivi, un fichier trop gros n'est jamais lu, l'ordre est celui des octets du nom. Aucun chemin de disque en dur :
// chaque essai travaille dans son propre dossier temporaire, effacé à la fin.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Thèmes : le dossier de la personne")
struct DossierThemesTests {

    /// Un dossier temporaire à soi, effacé à la sortie du corps.
    private func dansUnDossier(_ corps: (URL) throws -> Void) throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("themes-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        try corps(d)
    }

    private func ecrire(_ d: URL, _ nom: String, _ data: Data) throws {
        try data.write(to: d.appendingPathComponent(nom))
    }

    @Test("un dossier absent est vide : une personne qui n'a rien posé n'a rien à voir")
    func absent() {
        let inexistant = FileManager.default.temporaryDirectory.appendingPathComponent("themes-absent-\(UUID().uuidString)")
        #expect(DossierThemes.lister(inexistant) == .vide)
    }

    @Test("un thème valide est listé sous le nom de son fichier, un thème cassé avec la phrase de son refus")
    func valideEtRefuse() throws {
        try dansUnDossier { d in
            try ecrire(d, "ardoise.theme.json", try VecteursTheme.exemple("ardoise"))
            try ecrire(d, "casse.theme.json", Data("{".utf8))
            let liste = DossierThemes.lister(d)
            #expect(liste.entrees.map(\.id) == ["ardoise", "casse"])
            #expect(liste.entree("ardoise")?.theme?.nom == "Ardoise")
            guard case .refuse(let phrase)? = liste.entree("casse")?.issue else { Issue.record("« casse » devait être refusé"); return }
            #expect(phrase.hasPrefix("Le thème n'est pas du JSON lisible"))
            #expect(liste.ignores == 0)
        }
    }

    @Test("ni les autres fichiers, ni les fichiers cachés, ni un dossier nommé comme un thème n'y sont")
    func ignoreCeQuiNEstPasUnTheme() throws {
        try dansUnDossier { d in
            try ecrire(d, "notes.txt", Data("x".utf8))
            try ecrire(d, ".cache.theme.json", try VecteursTheme.exemple("atelier"))
            try ecrire(d, ".theme.json", try VecteursTheme.exemple("atelier"))
            try FileManager.default.createDirectory(at: d.appendingPathComponent("dossier.theme.json"), withIntermediateDirectories: false)
            try ecrire(d, "vrai.theme.json", try VecteursTheme.exemple("atelier"))
            #expect(DossierThemes.lister(d).entrees.map(\.id) == ["vrai"])
        }
    }

    @Test("un lien n'est JAMAIS suivi : il est listé refusé, même vers un thème valide")
    func lienRefuse() throws {
        try dansUnDossier { d in
            let cible = d.appendingPathComponent("cible.txt")
            try (try VecteursTheme.exemple("atelier")).write(to: cible)
            try FileManager.default.createSymbolicLink(at: d.appendingPathComponent("lien.theme.json"), withDestinationURL: cible)
            guard case .refuse(let phrase)? = DossierThemes.lister(d).entree("lien")?.issue else {
                Issue.record("un lien devait être refusé"); return
            }
            #expect(phrase.contains("lien"))
        }
    }

    @Test("un fichier de plus de 16 Ko est refusé sur sa taille, sans être lu")
    func tropGros() throws {
        try dansUnDossier { d in
            try ecrire(d, "gros.theme.json", Data(repeating: 0x20, count: ThemeJetons.tailleMax + 100))
            guard case .refuse(let phrase)? = DossierThemes.lister(d).entree("gros")?.issue else {
                Issue.record("un fichier trop gros devait être refusé"); return
            }
            #expect(phrase == ErreurThemeJetons.tailleExcessive(ThemeJetons.tailleMax + 100).phrase)
        }
    }

    @Test("un fichier de 16 Ko pile n'est pas refusé sur sa taille")
    func seizeKoPile() throws {
        try dansUnDossier { d in
            try ecrire(d, "pile.theme.json", Data(repeating: 0x20, count: ThemeJetons.tailleMax))
            // 16 384 espaces : lu, puis refusé comme JSON illisible (et non comme trop gros).
            guard case .refuse(let phrase)? = DossierThemes.lister(d).entree("pile")?.issue else {
                Issue.record("un fichier vide de JSON devait être refusé"); return
            }
            #expect(phrase.hasPrefix("Le thème n'est pas du JSON lisible"))
        }
    }

    @Test("un fichier vide dit son refus en phrase, il ne fait pas disparaître le thème")
    func fichierVide() throws {
        try dansUnDossier { d in
            try ecrire(d, "vide.theme.json", Data())
            guard case .refuse(let phrase)? = DossierThemes.lister(d).entree("vide")?.issue else {
                Issue.record("un fichier vide devait être refusé"); return
            }
            #expect(phrase.hasPrefix("Le thème n'est pas du JSON lisible"))
        }
    }

    @Test("l'ordre est celui des octets du nom (majuscules avant minuscules), jamais celui du disque")
    func ordreDesOctets() throws {
        try dansUnDossier { d in
            for nom in ["b", "a", "Z", "é", "a-2"] { try ecrire(d, "\(nom).theme.json", Data("{".utf8)) }
            #expect(DossierThemes.lister(d).entrees.map(\.id) == ["Z", "a", "a-2", "b", "é"])
        }
    }

    @Test("trente-deux fichiers sont lus, le reste est compté sans être lu")
    func plafondDeFichiers() throws {
        try dansUnDossier { d in
            for k in 0..<(DossierThemes.maxFichiers + 3) { try ecrire(d, String(format: "t%03d.theme.json", k), Data("{".utf8)) }
            let liste = DossierThemes.lister(d)
            #expect(liste.entrees.count == DossierThemes.maxFichiers)
            #expect(liste.ignores == 3)
            #expect(liste.entrees.last?.id == String(format: "t%03d", DossierThemes.maxFichiers - 1))
        }
    }

    @Test("le dossier par défaut est dans Application Support de la personne, sous AtelierDashboard/themes")
    func dossierParDefaut() {
        let d = DossierThemes.dossierParDefaut()
        #expect(d.path.hasSuffix("/Application Support/\(IdentiteProduit.courante.nomCourt)/themes")) // celui du produit (P4)
    }
}
