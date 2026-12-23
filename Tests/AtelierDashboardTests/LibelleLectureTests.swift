// LibelleLectureTests.swift
//
// Le petit titre de la musique (musique M1, 27/11) : « EN LECTURE · … » ne finit plus sur un point suivi de RIEN. Une seule
// fonction pour la tuile, ses formes compactes et l'Ambient ; l'appareil quand la source le dit, sinon la source.

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("LibelleLecture : jamais un point suivi de rien")
struct LibelleLectureTests {

    private func now(joue: Bool = true, appareil: String = "", source: String = "Spotify", enPanne: Bool = false) -> NowPlaying {
        var n = NowPlaying(title: "T", artist: "A", album: "", progress: 0, elapsed: "0:00", duration: "0:00",
                           isPlaying: joue, device: appareil)
        n.sourceNom = source
        n.sourceEnPanne = enPanne
        return n
    }

    // MARK: Le défaut constaté

    @Test("l'appareil est vide (Spotify ne l'a pas encore dit) : le libellé nomme la SOURCE, jamais un point suivi de rien")
    func appareilVide() {
        #expect(LibelleLecture.etiquette(.enLecture, now: now(appareil: "")) == "EN LECTURE · SPOTIFY")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(appareil: "")) == "À L'ÉCOUTE · SPOTIFY")
    }

    @Test("un appareil fait d'espaces est vide")
    func appareilBlanc() {
        #expect(LibelleLecture.etiquette(.enLecture, now: now(appareil: "  \n ")) == "EN LECTURE · SPOTIFY")
    }

    @Test("l'appareil, quand la source le dit, passe avant le nom de la source")
    func appareilConnu() {
        #expect(LibelleLecture.etiquette(.enLecture, now: now(appareil: "Salon")) == "EN LECTURE · SALON")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(appareil: "Mac mini de Camille")) == "À L'ÉCOUTE · MAC MINI DE CAMILLE")
    }

    @Test("ni appareil ni nom de source : le libellé s'arrête au mot, sans point")
    func toutVide() {
        let e = LibelleLecture.etiquette(.enLecture, now: now(appareil: "", source: ""))
        #expect(e == "EN LECTURE")
        #expect(!e.contains("·"))
    }

    @Test("aucun libellé, dans aucun état ni aucune tournure, ne finit sur un point ou un blanc")
    func jamaisDeQueueVide() {
        for joue in [true, false] { for panne in [true, false] { for app in ["", " ", "Salon"] { for src in ["", "Spotify", " "] {
            for t in [LibelleLecture.Tournure.enLecture, .aLEcoute] { for compact in [true, false] {
                let e = LibelleLecture.etiquette(t, now: now(joue: joue, appareil: app, source: src, enPanne: panne), avecProvenance: !compact)
                #expect(!e.hasSuffix("·") && !e.hasSuffix(" "), "« \(e) »")
                #expect(!e.isEmpty)
            } }
        } } } }
    }

    // MARK: Les états

    @Test("en pause : « EN PAUSE », sans appareil")
    func enPause() {
        #expect(LibelleLecture.etiquette(.enLecture, now: now(joue: false, appareil: "Salon")) == "EN PAUSE")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(joue: false, appareil: "Salon")) == "EN PAUSE")
    }

    @Test("une source en panne n'est pas « en pause » : « MUSIQUE », sans appareil")
    func enPanne() {
        #expect(LibelleLecture.etiquette(.enLecture, now: now(joue: true, appareil: "Salon", enPanne: true)) == "MUSIQUE")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(joue: false, enPanne: true)) == "MUSIQUE")
    }

    @Test("les formes compactes (une ligne sans place) n'ajoutent pas la provenance")
    func compactes() {
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(appareil: "Salon"), avecProvenance: false) == "À L'ÉCOUTE")
        #expect(LibelleLecture.etiquette(.aLEcoute, now: now(joue: false), avecProvenance: false) == "EN PAUSE")
    }

    @Test("la petite case écrit le mot seul, en minuscules sauf l'initiale")
    func motSeul() {
        #expect(LibelleLecture.mot(.aLEcoute, now: now()) == "À l'écoute")
        #expect(LibelleLecture.mot(.enLecture, now: now()) == "En lecture")
        #expect(LibelleLecture.mot(.aLEcoute, now: now(joue: false)) == "En pause")
        #expect(LibelleLecture.mot(.aLEcoute, now: now(enPanne: true)) == "Musique")
    }

    // MARK: Le nom de la source

    @Test("le nom de chaque source : Spotify, Le Mac, le plugin par son manifeste puis par son dossier, jamais la clé brute")
    func nomDeSource() {
        #expect(LibelleLecture.nomDeSource(.spotify) == "Spotify")
        #expect(LibelleLecture.nomDeSource(.macSysteme) == "Le Mac")
        #expect(LibelleLecture.nomDeSource(.plugin("radio#principal"), nomPlugin: "Radio du salon") == "Radio du salon")
        #expect(LibelleLecture.nomDeSource(.plugin("radio#principal")) == "radio")
        #expect(LibelleLecture.nomDeSource(.plugin("radio#salon"), nomPlugin: "  ") == "radio · salon")
    }

    @Test("la provenance : l'appareil, sinon la source, sinon rien")
    func provenance() {
        #expect(LibelleLecture.provenance(appareil: "Salon", source: "Spotify") == "Salon")
        #expect(LibelleLecture.provenance(appareil: "", source: "Spotify") == "Spotify")
        #expect(LibelleLecture.provenance(appareil: " ", source: " ") == "")
    }
}
