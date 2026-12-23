// VersionFacultativeTests.swift
//
// La version FACULTATIVE d'un thème ou d'un gabarit de musique (V1.9, PLAN §1.9 D-V6) : absente, « non versionné » ; écrite,
// du SemVer 2.0 strict ou un refus qui NOMME la version lue. Les verdicts et les phrases par document sont déjà tenus par les
// vecteurs d'or (`themes.json`, `gabarits-musique.json`, lus par le SDK Rust aussi) ; ici, le lecteur partagé, la preuve que
// la version du FORMAT n'est jamais prise pour celle de l'unité, et le lien entre l'Atelier embarqué et le registre.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Version facultative d'un thème ou d'un gabarit")
struct VersionFacultativeTests {

    @Test("absente : nil, jamais une erreur ; écrite et valide : rendue telle quelle, construction comprise")
    func absenteEtValide() throws {
        #expect(try VersionSemVer.lireFacultative(nil) == nil)
        #expect(try VersionSemVer.lireFacultative("1.2.3") == "1.2.3")
        #expect(try VersionSemVer.lireFacultative("1.0.0-rc.1+b5") == "1.0.0-rc.1+b5")
    }

    @Test("écrite et fausse : le refus nomme LA version lue et la correction")
    func fausse() {
        let attendus: [(Any, String)] = [
            ("v1", "la version « v1 » n'est pas du SemVer 2.0 : retire le « v » du début"),
            ("1.0", "la version « 1.0 » n'est pas du SemVer 2.0 : il faut trois nombres séparés par des points, comme 1.2.3"),
            ("", "la version «  » n'est pas du SemVer 2.0 : la version est vide"),
        ]
        for (entree, phrase) in attendus {
            do { _ = try VersionSemVer.lireFacultative(entree); Issue.record("« \(entree) » devait être refusée") }
            catch { #expect(error.detail == phrase, "« \(entree) » : \(error.detail)") }
        }
    }

    @Test("ce qui n'est pas un texte (nombre, null, liste) est refusé, jamais lu comme absent")
    func pasUnTexte() {
        let phrase = "« version » s'écrit entre guillemets, comme \"1.0.0\""
        for entree: Any in [1, 1.5, true, NSNull(), ["1.0.0"]] {
            do { _ = try VersionSemVer.lireFacultative(entree); Issue.record("\(entree) devait être refusé") }
            catch { #expect(error.detail == phrase, "\(entree) : \(error.detail)") }
        }
    }

    @Test("une version trop longue n'est citée que sur 40 caractères")
    func extrait() {
        let longue = String(repeating: "x", count: 100)
        do { _ = try VersionSemVer.lireFacultative(longue); Issue.record("devait être refusée") }
        catch {
            #expect(error.detail.contains("« " + String(repeating: "x", count: 40) + " »"), "\(error.detail)")
            #expect(!error.detail.contains(String(repeating: "x", count: 41)), "\(error.detail)")
        }
    }

    // MARK: Les deux versions d'un thème ne se confondent jamais

    private func theme(extension porte: String) throws -> ThemeJetons {
        let exemple = try VecteursTheme.exemple("atelier")
        var texte = String(decoding: exemple, as: UTF8.self)
        // La version que l'exemple porte est celle du REGISTRE (test plus haut) : la lire là, jamais la recopier ici.
        let version = try #require(RegistreVersionsNatives.unite(id: "theme-atelier")?.version.texte)
        let ancien = "{ \"theme\": 1, \"version\": \"\(version)\" }"
        #expect(texte.contains(ancien), "l'exemple du SDK ne porte plus sa version : ce test doit suivre")
        texte = texte.replacingOccurrences(of: ancien, with: porte)
        return try ThemeJetons.lire(Data(texte.utf8))
    }

    @Test("`theme` (le format) n'est jamais lu comme la version du thème, ni l'inverse")
    func formatEtUnite() throws {
        #expect(try theme(extension: "{ \"theme\": 1 }").version == nil, "pas de version écrite : « non versionné », même avec theme: 1")
        #expect(try theme(extension: "{ \"theme\": 1, \"version\": \"3.1.4\" }").version == "3.1.4")
        // La version de l'unité ne remplace pas celle du format : sans `theme`, le thème est refusé même avec une version.
        #expect(throws: ErreurThemeJetons.self) { try theme(extension: "{ \"version\": \"1.0.0\" }") }
    }

    @Test("un thème plus récent que le Dashboard garde sa phrase de format : la version de l'unité n'est pas jugée avant")
    func formatPlusRecent() {
        do { _ = try theme(extension: "{ \"theme\": 2, \"version\": \"beta\" }"); Issue.record("devait être refusé") }
        catch let erreur as ErreurThemeJetons { #expect(erreur.phrase.contains("version plus récente (v2)"), "\(erreur.phrase)") }
        catch { Issue.record("autre erreur : \(error)") }
    }

    @Test("l'Atelier embarqué porte la version du REGISTRE (un seul endroit la dit), et l'exemple du SDK la même")
    func atelierEmbarque() throws {
        let registre = try #require(RegistreVersionsNatives.unite(id: "theme-atelier")?.version.texte)
        #expect(ThemeJetons.atelier.version == registre)
        #expect(try ThemeJetons.lire(VecteursTheme.exemple("atelier")).version == registre,
                "l'exemple atelier.theme.json doit porter la version du registre « theme-atelier » : monte les deux ensemble")
    }

    @Test("un gabarit ne confond pas `schema` et `version`")
    func gabarit() throws {
        let sans = Data(#"{"schema":1,"nom":"T","tuile":[{"bloc":"titre","place":[0,0,12,2]}]}"#.utf8)
        #expect(try GabaritMusique.lire(sans).version == nil)
        let avec = Data(#"{"schema":1,"nom":"T","version":"0.3.0","tuile":[{"bloc":"titre","place":[0,0,12,2]}]}"#.utf8)
        #expect(try GabaritMusique.lire(avec).version == "0.3.0")
        let faux = Data(#"{"schema":1,"nom":"T","version":"1","tuile":[{"bloc":"titre","place":[0,0,12,2]}]}"#.utf8)
        #expect(throws: ErreurGabaritMusique.self) { try GabaritMusique.lire(faux) }
    }
}
