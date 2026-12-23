// NoteVersionPoseeTests.swift
//
// La note « version posée » (V1.9, PLAN §1.9 D-V4) que `mur.json` et `exemplaires.json` portent : la règle pure
// (`NoteVersionPosee`), ce qu'elle fait d'un exemplaire (`Etat.plusRecent`, jamais lu, jamais lancé) et sa forme dans le
// fichier. Un test pour la règle, un témoin pour le cas voisin qui doit passer : sans témoin, un test qui échoue toujours
// passerait pour une garde.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Note de version posée : le jugement")
struct NoteVersionPoseeVerdictTests {

    @Test("une note plus récente que l'installée est « plus récente », avec les deux numéros")
    func plusRecente() {
        #expect(NoteVersionPosee.verdict(note: "2.0.0", installee: "1.0.0") == .plusRecente(posee: "2.0.0", installee: "1.0.0"))
        // La précédence est celle de SemVer, pas un tri de textes : 10 > 9.
        #expect(NoteVersionPosee.verdict(note: "1.10.0", installee: "1.9.0").estPlusRecente)
        // Une préversion précède sa version : la note « 1.0.0 » est plus récente que l'installée « 1.0.0-rc.1 ».
        #expect(NoteVersionPosee.verdict(note: "1.0.0", installee: "1.0.0-rc.1").estPlusRecente)
    }

    @Test("témoins : la même version, une plus ancienne, une construction différente ne sont PAS plus récentes")
    func temoins() {
        #expect(NoteVersionPosee.verdict(note: "1.0.0", installee: "1.0.0") == .courante)
        #expect(NoteVersionPosee.verdict(note: "1.0.0", installee: "1.1.0") == .courante)
        #expect(NoteVersionPosee.verdict(note: "1.0.0-rc.1", installee: "1.0.0") == .courante)
        // La construction ne compte pas dans la précédence.
        #expect(NoteVersionPosee.verdict(note: "1.0.0+b", installee: "1.0.0+a") == .courante)
    }

    @Test("sans note, rien à juger ; une note qui n'est pas du SemVer est dite, jamais corrigée")
    func absenteEtIllisible() {
        #expect(NoteVersionPosee.verdict(note: nil, installee: "1.0.0") == .absente)
        #expect(NoteVersionPosee.verdict(note: "beta", installee: "1.0.0") == .illisible(texte: "beta"))
        #expect(NoteVersionPosee.verdict(note: "v2", installee: nil) == .illisible(texte: "v2"))
    }

    @Test("une version installée inconnue ou douteuse n'est jamais comparée")
    func installeeInconnue() {
        #expect(NoteVersionPosee.verdict(note: "9.0.0", installee: nil) == .installeeInconnue)
        #expect(NoteVersionPosee.verdict(note: "9.0.0", installee: "1.0") == .installeeInconnue)
    }
}

@Suite("Note de version posée : la note qu'une écriture laisse")
struct NoteVersionPoseeProchaineTests {

    @Test("jamais abaissée : une version plus ancienne qui écrit, même sur un geste, laisse la note plus récente")
    func jamaisAbaissee() {
        #expect(NoteVersionPosee.prochaine(ancienne: "2.0.0", installee: "1.0.0", geste: false) == "2.0.0")
        #expect(NoteVersionPosee.prochaine(ancienne: "2.0.0", installee: "1.0.0", geste: true) == "2.0.0")
    }

    @Test("un geste sur la place renouvelle la note vers le haut ; sans geste, elle reste ce que le fichier disait")
    func geste() {
        #expect(NoteVersionPosee.prochaine(ancienne: "1.0.0", installee: "1.2.0", geste: true) == "1.2.0")
        // Témoin : la même écriture sans geste sur CETTE place ne renouvelle rien (une autre place a bougé).
        #expect(NoteVersionPosee.prochaine(ancienne: "1.0.0", installee: "1.2.0", geste: false) == "1.0.0")
        // Même version : la note ne change pas (la construction écrite la première reste).
        #expect(NoteVersionPosee.prochaine(ancienne: "1.0.0+a", installee: "1.0.0+b", geste: true) == "1.0.0+a")
    }

    @Test("une place sans note n'en reçoit une QUE par un geste : on ne devine pas qui l'avait écrite")
    func sansNote() {
        #expect(NoteVersionPosee.prochaine(ancienne: nil, installee: "1.0.0", geste: false) == nil)
        #expect(NoteVersionPosee.prochaine(ancienne: nil, installee: "1.0.0", geste: true) == "1.0.0")
    }

    @Test("une note illisible est gardée telle quelle, sauf un geste qui la remplace")
    func illisible() {
        #expect(NoteVersionPosee.prochaine(ancienne: "beta", installee: "1.0.0", geste: false) == "beta")
        #expect(NoteVersionPosee.prochaine(ancienne: "beta", installee: "1.0.0", geste: true) == "1.0.0")
    }

    @Test("une version installée inconnue ne change rien (aucun numéro inventé)")
    func installeeInconnue() {
        #expect(NoteVersionPosee.prochaine(ancienne: "2.0.0", installee: nil, geste: true) == "2.0.0")
        #expect(NoteVersionPosee.prochaine(ancienne: nil, installee: nil, geste: true) == nil)
        #expect(NoteVersionPosee.prochaine(ancienne: nil, installee: "1.0", geste: true) == nil)
    }
}

@Suite("Exemplaires : la version posée ferme un exemplaire écrit par une version plus récente")
struct ExemplaireVersionPoseeTests {

    @Test("des réglages écrits par une version PLUS RÉCENTE du plugin : état plusRecent, ni prêt ni « à régler »")
    func etatPlusRecent() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        // Le manifeste de ces essais est en 1.0.0.
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: [:], versionPosee: "2.0.0")
        // Aucun réglage requis n'est saisi : si la version ne passait pas d'abord, la phrase serait « il manque Entité », devinée.
        #expect(e.etat(manifeste: m, jetonsPoses: []) == .plusRecent(posee: "2.0.0", installee: "1.0.0"))
        #expect(!e.etat(manifeste: m, jetonsPoses: []).estPret)
        // Témoins : la même note, une version plus ancienne ou égale, ou pas de note : l'état d'avant.
        e.versionPosee = "1.0.0"
        #expect(e.etat(manifeste: m, jetonsPoses: []) == .aRegler(["Entité"]))
        e.versionPosee = nil
        #expect(e.etat(manifeste: m, jetonsPoses: []) == .aRegler(["Entité"]))
        e.valeurs = ["entite": .texte("light.salon")]; e.versionPosee = "0.9.0"
        #expect(e.etat(manifeste: m, jetonsPoses: []) == .pret)
    }

    @Test("la phrase nomme l'exemplaire et les DEUX versions ; les autres états n'en ont pas")
    func phrase() throws {
        let e = ExemplairePlugin.Etat.plusRecent(posee: "2.1.0", installee: "1.0.0")
        let phrase = try #require(e.phraseDeVersion(nomExemplaire: "Salon"))
        #expect(phrase.contains("« Salon »") && phrase.contains("2.1.0") && phrase.contains("1.0.0"), "\(phrase)")
        #expect(phrase.contains("ni lus ni modifiés"))
        #expect(ExemplairePlugin.Etat.pret.phraseDeVersion(nomExemplaire: "Salon") == nil)
        #expect(ExemplairePlugin.Etat.aRegler(["x"]).phraseDeVersion(nomExemplaire: "Salon") == nil)
    }

    @Test("ce que la personne saisit est écrit PAR la version installée : la note est celle du manifeste")
    func saisieNote() throws {
        let m = try manifesteV2(reglages: [reglageEntite])
        let v = ExemplairePlugin.depuisSaisie(manifeste: m, nom: "Salon", saisies: ["entite": "light.salon"], existants: [], jetonsPoses: [])
        #expect(try #require(v.exemplaire).versionPosee == "1.0.0")
    }

    @Test("dans le fichier : `version_posee`, écrite si elle existe, absente sinon, relue à l'identique")
    func fichier() throws {
        var e = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", valeurs: ["entite": .texte("x")], versionPosee: "1.2.0")
        let encodeur = JSONEncoder(); encodeur.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encodeur.encode(e), as: UTF8.self)
        #expect(json.contains(#""version_posee":"1.2.0""#), "\(json)")
        let relu = try JSONDecoder().decode(ExemplairePlugin.self, from: Data(json.utf8))
        #expect(relu.versionPosee == "1.2.0" && relu == e)

        e.versionPosee = nil
        let sans = String(decoding: try encodeur.encode(e), as: UTF8.self)
        #expect(!sans.contains("version_posee"), "\(sans)")
        // Un fichier d'avant la V1.9 se lit : pas de note, rien d'autre ne change.
        let ancien = #"{"plugin":"maison","id":"salon","nom":"Salon","valeurs":{}}"#
        #expect(try JSONDecoder().decode(ExemplairePlugin.self, from: Data(ancien.utf8)).versionPosee == nil)
    }

    @Test("la note dit QUAND, pas QUOI : deux exemplaires aux mêmes réglages restent égaux")
    func egalite() {
        let a = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", versionPosee: "1.0.0")
        let b = ExemplairePlugin(plugin: "maison", id: "salon", nom: "Salon", versionPosee: "2.0.0")
        #expect(a == b)
        #expect(a != ExemplairePlugin(plugin: "maison", id: "salon", nom: "Autre", versionPosee: "1.0.0"))
    }
}

@Suite("Exemplaires : un plugin plus ancien que les réglages n'est jamais lancé")
struct LectureExemplairePlusRecentTests {

    @Test("lireApprouve refuse un exemplaire écrit par une version plus récente, sans rien lancer ; témoin : sans note il répond")
    func refuseSansLancer() async throws {
        let p = try PluginInstalle(script: #"touch lance; printf '{"schema":1,"generated_at_epoch":\#(Int(Date().timeIntervalSince1970)),"status":"ok","donnees":{"valeur":"1"}}'"#)
        defer { p.nettoyer() }
        try p.approuver()
        let installee = try #require(p.decouvert.manifeste?.version)

        let futur = ExemplairePlugin(plugin: p.id, id: "salon", nom: "Salon", versionPosee: "999.0.0")
        let refus = await LecteurPlugin.lireApprouve(p.decouvert, exemplaire: futur, approbations: p.registre, home: p.banc.racine.path)
        guard case .failure(.nonLancable(let phrase)) = refus else { Issue.record("attendu nonLancable, obtenu \(refus)"); return }
        #expect(phrase.contains("999.0.0") && phrase.contains(installee) && phrase.contains("Rien n'est lancé"), "\(phrase)")
        #expect(!FileManager.default.fileExists(atPath: p.temoin.path), "le plugin a été lancé avec des réglages d'une version plus récente")

        let courant = ExemplairePlugin(plugin: p.id, id: "salon", nom: "Salon", versionPosee: installee)
        let ok = await LecteurPlugin.lireApprouve(p.decouvert, exemplaire: courant, approbations: p.registre, home: p.banc.racine.path)
        guard case .success = ok else { Issue.record("attendu une réponse, obtenu \(ok)"); return }
        #expect(FileManager.default.fileExists(atPath: p.temoin.path))
    }
}
