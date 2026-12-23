// SourcePluginTests.swift
//
// Un plugin qui remplit `musique.source@1` lu comme une source de musique (PLAN V2 §2.4d) : la position avance sur
// l'horloge du relevé, une pochette d'un site non approuvé n'est pas chargée, la santé dit LEQUEL de « rien ne joue » et
// « la source est muette », et un geste que le manifeste ne déclare pas ne part pas. Données FICTIVES.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Source de musique d'un plugin (V2 §2.4d)")
struct SourcePluginTests {

    static let epoch = 1_790_000_000
    static let images = HoteAutorise(hote: "images.exemple.fr", port: nil)

    static func reponse(_ musique: String?) throws -> ReponsePlugin {
        let partie = musique.map { #", "musique": \#($0)"# } ?? ""
        let json = #"{"schema": 2, "generated_at_epoch": \#(epoch), "status": "ok", "donnees": {"valeur": "1"}\#(partie)}"#
        return try ReponsePlugin.depuis(json: Data(json.utf8), composant: .stat)
    }

    static let joue = #"{"lecture": {"titre": "Nocturne", "artiste": "Quatuor", "album": "Nuits", "en_lecture": true, "position_s": 74.5, "duree_s": 312, "pochette": "https://images.exemple.fr/nuits.jpg", "cle": "piste-8812"}}"#

    static func etat(_ r: ReponsePlugin?, source: Bool = true, lu: Bool = true, apres secondes: Double = 0,
                     hotes: [HoteAutorise] = [images], gestes: Set<CommandeMusique> = Set(CommandeMusique.allCases)) -> EtatSourcePlugin {
        EtatSourcePlugin(nom: "Radio · Salon", estSource: source, reponseFraiche: r, luUneFois: lu, hotes: hotes,
                         gestes: gestes, instant: Date(timeIntervalSince1970: Double(epoch) + secondes))
    }

    @Test("ce qui joue : les champs de la réponse, la clé préfixée par l'exemplaire, jamais un id Spotify")
    func lectureLue() throws {
        let l = try #require(SourcePlugin.lecture(de: Self.etat(try Self.reponse(Self.joue)), cle: "radio#salon"))
        #expect(l.titre == "Nocturne" && l.artiste == "Quatuor" && l.album == "Nuits" && l.enLecture)
        #expect(l.positionSecondes == 74.5 && l.dureeSecondes == 312)
        #expect(l.urlPochette == "https://images.exemple.fr/nuits.jpg")
        #expect(l.cle == "plugin:radio#salon:piste-8812")
        #expect(l.identifiantSpotify.isEmpty, "un id de plugin ne part jamais dans une URL de paroles Spotify")
        #expect(l.volume == nil, "le volume ne se dit pas : aucun curseur")
    }

    @Test("sans clé, le titre, l'artiste et l'album font l'identité du morceau")
    func cleDeRepli() throws {
        let r = try Self.reponse(#"{"lecture": {"titre": "Nocturne", "artiste": "Quatuor", "en_lecture": false}}"#)
        let l = try #require(SourcePlugin.lecture(de: Self.etat(r), cle: "radio#salon"))
        #expect(l.cle == "plugin:radio#salon:Nocturne\u{1F}Quatuor\u{1F}")
    }

    @Test("rien en lecture, réponse périmée ou plugin qui n'est plus une source : aucune lecture")
    func aucuneLecture() throws {
        #expect(SourcePlugin.lecture(de: Self.etat(try Self.reponse(#"{"lecture": null}"#)), cle: "r#s") == nil)
        #expect(SourcePlugin.lecture(de: Self.etat(nil), cle: "r#s") == nil)
        #expect(SourcePlugin.lecture(de: Self.etat(try Self.reponse(Self.joue), source: false), cle: "r#s") == nil)
        #expect(SourcePlugin.lecture(de: Self.etat(try Self.reponse(nil)), cle: "r#s") == nil)
    }

    @Test("la position avance depuis l'heure de la réponse, bornée à la durée ; en pause ou dans le futur, elle reste")
    func positionExtrapolee() throws {
        let r = try Self.reponse(Self.joue)
        #expect(SourcePlugin.lecture(de: Self.etat(r, apres: 10), cle: "r#s")?.positionSecondes == 84.5)
        #expect(SourcePlugin.lecture(de: Self.etat(r, apres: 10_000), cle: "r#s")?.positionSecondes == 312, "bornée à la durée")
        #expect(SourcePlugin.lecture(de: Self.etat(r, apres: -30), cle: "r#s")?.positionSecondes == 74.5,
                "une réponse datée du futur (horloge du serveur en avance) n'ajoute rien")
        let pause = try Self.reponse(#"{"lecture": {"titre": "N", "en_lecture": false, "position_s": 12, "duree_s": 300}}"#)
        #expect(SourcePlugin.lecture(de: Self.etat(pause, apres: 60), cle: "r#s")?.positionSecondes == 12)
        let flux = try Self.reponse(#"{"lecture": {"titre": "Direct", "en_lecture": true, "position_s": 5}}"#)
        #expect(SourcePlugin.lecture(de: Self.etat(flux, apres: 3_600), cle: "r#s")?.positionSecondes == 3_605,
                "un flux (durée 0) n'a pas de borne")
    }

    @Test("une pochette n'est gardée que d'un site que l'exemplaire a le droit de joindre, en https")
    func pochetteFiltree() {
        let url = "https://images.exemple.fr/nuits.jpg"
        #expect(SourcePlugin.pochette(url, hotes: [Self.images]) == url)
        #expect(SourcePlugin.pochette(url, hotes: []) == nil, "aucun site approuvé : rien n'est chargé")
        #expect(SourcePlugin.pochette(url, hotes: [HoteAutorise(hote: "radio.exemple.fr", port: nil)]) == nil)
        #expect(SourcePlugin.pochette("https://images.exemple.fr:8443/n.jpg", hotes: [Self.images]) == nil, "le port compte")
        #expect(SourcePlugin.pochette("http://images.exemple.fr/n.jpg", hotes: [Self.images]) == nil)
        #expect(SourcePlugin.pochette("https://user@images.exemple.fr/n.jpg", hotes: [Self.images]) == nil)
        #expect(SourcePlugin.pochette(nil, hotes: [Self.images]) == nil)
    }

    @Test("la santé sépare « rien ne joue », « muette », « illisible » et « n'est plus une source »")
    func sante() throws {
        #expect(SourcePlugin.sante(de: nil) == .indisponible(.pluginAbsent))
        #expect(SourcePlugin.sante(de: Self.etat(try Self.reponse(Self.joue), source: false)) == .indisponible(.pluginAbsent))
        #expect(SourcePlugin.sante(de: Self.etat(nil, lu: false)) == .inconnue, "jamais lue : rien à dire encore")
        #expect(SourcePlugin.sante(de: Self.etat(nil, lu: true)) == .indisponible(.delai))
        #expect(SourcePlugin.sante(de: Self.etat(try Self.reponse(nil))) == .indisponible(.illisible))
        #expect(SourcePlugin.sante(de: Self.etat(try Self.reponse(#"{"lecture": null}"#))) == .saine, "un silence est sain")
    }

    @Test("les gestes d'un manifeste sont ses commandes nommées lecture, pause, suivant, precedent")
    func gestesDeclares() throws {
        let json = #"""
        {"schema": 2, "id": "radio", "nom": "Radio", "version": "1.0.0", "composant": "stat", "formes": ["small"],
         "transport": {"type": "http", "url": "https://radio.exemple.fr/etat"},
         "points": {"remplit": ["musique.source@1"]},
         "commandes": [
           {"id": "pause", "libelle": "Pause", "methode": "POST", "url": "https://radio.exemple.fr/pause"},
           {"id": "suivant", "libelle": "Suivant", "methode": "POST", "url": "https://radio.exemple.fr/suivant"},
           {"id": "volume", "libelle": "Volume", "methode": "POST", "url": "https://radio.exemple.fr/volume"}
         ]}
        """#
        let m = try ManifestePlugin.depuis(json: Data(json.utf8))
        #expect(m.points.remplit(PointsPlugin.musiqueSource))
        #expect(EtatSourcePlugin.gestes(declares: m) == [.pause, .suivant])
    }

    actor Envois { var gestes: [CommandeMusique] = []; func noter(_ g: CommandeMusique) { gestes.append(g) } }

    @Test("un geste non déclaré ne part pas ; un plugin qui n'est plus une source ne reçoit rien")
    func commander() async throws {
        let envois = Envois()
        let r = try Self.reponse(Self.joue)
        func source(_ e: EtatSourcePlugin?) -> SourcePlugin {
            SourcePlugin(cle: "radio#salon", releve: { e }, envoyer: { await envois.noter($0); return true })
        }
        let pauseSeule = source(Self.etat(r, gestes: [.pause]))
        #expect(await pauseSeule.commander(.pause))
        #expect(await !pauseSeule.commander(.suivant))
        #expect(await pauseSeule.gestes() == [.pause])
        #expect(await !source(Self.etat(r, source: false)).commander(.pause))
        #expect(await source(Self.etat(r, source: false)).gestes().isEmpty, "le mur ne dessine aucun bouton")
        #expect(await !source(nil).commander(.pause))
        #expect(await envois.gestes == [.pause], "seul le geste déclaré, d'une vraie source, est parti")
        #expect(await source(Self.etat(r)).nom() == "Radio · Salon")
        #expect(source(nil).identifiant == .plugin("radio#salon"))
    }

    @Test("les phrases d'un plugin source nomment le plugin et proposent Spotify")
    func phrases() throws {
        let absent = try #require(PhraseSourceMusique.phrase(source: .plugin("r#s"), sante: .indisponible(.pluginAbsent),
                                                             macOS: "26", nom: "Radio · Salon"))
        #expect(absent.hasPrefix("Le plugin « Radio · Salon » n'est plus une source de musique"))
        #expect(absent.hasSuffix("Choisis « Spotify » dans Réglages › Plugins › Musique."))
        let muet = try #require(PhraseSourceMusique.phrase(source: .plugin("radio#principal"), sante: .indisponible(.delai), macOS: "26"))
        #expect(muet.hasPrefix("Le plugin « radio » ne répond plus."), "sans nom lisible, celui de son dossier")
        #expect(IdentifiantSource.nomDeRepli(cle: "radio#principal") == "radio")
        #expect(IdentifiantSource.nomDeRepli(cle: "radio#salon") == "radio · salon")
        let illisible = try #require(PhraseSourceMusique.phrase(source: .plugin("r#s"), sante: .indisponible(.illisible),
                                                                macOS: "26", nom: "Radio"))
        #expect(illisible.contains("n'a pas de partie musique"))
        #expect(!muet.contains("macOS"), "la version de macOS n'a rien à voir avec un plugin")
    }
}
