// EntreeMusiquePluginTests.swift
//
// Ce que reçoit un plugin qui LIT `musique.source@1` (PLAN V2 §2.4e) : la clé `musique` sur son entrée, toujours présente
// pour lui et pour lui seul, la position qui avance depuis le relevé, six champs et jamais la pochette ni l'identité du
// morceau, une place réservée pour qu'un titre long ne l'empêche jamais de se lancer. Données FICTIVES.

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Entrée d'un plugin qui lit la musique (V2 §2.4e)")
struct EntreeMusiquePluginTests {

    static let releve = Date(timeIntervalSince1970: 1_790_000_000)

    static func manifeste(points: [String: Any]? = ["lit": ["musique.source@1"]],
                          reglages: [[String: Any]] = []) throws -> ManifestePlugin {
        var o: [String: Any] = [
            "schema": 2, "id": "paroles", "nom": "Paroles", "version": "1.0.0", "composant": "stat", "formes": ["small"],
            "transport": ["type": "exec", "argv": ["/usr/local/bin/paroles"]],
        ]
        if let points { o["points"] = points }
        if !reglages.isEmpty { o["reglages"] = reglages }
        return try ManifestePlugin.depuis(json: JSONSerialization.data(withJSONObject: o))
    }

    static func nocturne(enLecture: Bool = true, position: Double = 74.5, duree: Double = 312) -> LectureTransmise {
        LectureTransmise(titre: "Nocturne", artiste: "Quatuor", album: "Nuits", enLecture: enLecture,
                         positionSecondes: position, dureeSecondes: duree, releveeA: releve)
    }

    static func entree(_ m: ManifestePlugin, _ e: ExemplairePlugin = .virtuel(plugin: "paroles"), musique: LectureTransmise?,
                       apres secondes: Double = 0, evenement: Data? = nil) throws -> (texte: String, arbre: [String: Any]) {
        guard case .donnees(let d) = e.entreeExec(manifeste: m, evenement: evenement, musique: musique,
                                                   maintenant: releve.addingTimeInterval(secondes)) else {
            throw Echec.pasDeDonnees
        }
        let arbre = try #require(try JSONSerialization.jsonObject(with: d) as? [String: Any])
        return (String(decoding: d, as: UTF8.self), arbre)
    }

    enum Echec: Error { case pasDeDonnees }

    static func lecture(_ arbre: [String: Any]) -> [String: Any]? {
        (arbre["musique"] as? [String: Any])?["lecture"] as? [String: Any]
    }

    @Test("un plugin qui lit le point reçoit les six champs, la position avancée depuis le relevé, une seule ligne")
    func litRecoitLaMusique() throws {
        let (texte, arbre) = try Self.entree(try Self.manifeste(), musique: Self.nocturne(), apres: 10)
        let l = try #require(Self.lecture(arbre))
        #expect(l["titre"] as? String == "Nocturne" && l["artiste"] as? String == "Quatuor" && l["album"] as? String == "Nuits")
        #expect(l["en_lecture"] as? Bool == true)
        #expect(l["position_s"] as? Double == 84.5, "74,5 s relevées + 10 s de lecture")
        #expect(l["duree_s"] as? Double == 312)
        #expect(Set(l.keys) == ["titre", "artiste", "album", "en_lecture", "position_s", "duree_s"],
                "ni pochette ni identité du morceau : un id de service ne part pas vers un plugin")
        #expect(texte.contains(#""position_s":84.5"#), "au dixième, lisible")
        #expect(texte.hasSuffix("}\n") && texte.filter { $0 == "\n" }.count == 1, "UNE ligne puis la fin du fichier")
        #expect(arbre["schema"] as? Int == 2 && arbre["exemplaire"] as? String == "principal", "la configuration reste là")
    }

    @Test("rien ne joue, ou l'appelant ne sait pas : la clé est là, la lecture vaut null")
    func rienNeJoue() throws {
        let (texte, arbre) = try Self.entree(try Self.manifeste(), musique: nil)
        #expect(texte.contains(#""musique":{"lecture":null}"#))
        #expect(arbre["musique"] != nil, "un plugin qui lit peut compter sur la clé")
    }

    @Test("un plugin qui ne lit pas le point ne la reçoit jamais, même si l'appelant la passe")
    func autrePluginNeRecoitRien() throws {
        for points in [nil, ["remplit": ["musique.source@1"]] as [String: Any]] {
            let (texte, _) = try Self.entree(try Self.manifeste(points: points), musique: Self.nocturne())
            #expect(!texte.contains("musique") && !texte.contains("Nocturne"), "points : \(String(describing: points))")
        }
        let m1 = try ManifestePlugin.depuis(json: Data(#"{"schema":1,"id":"p","nom":"P","version":"1.0.0","composant":"stat","formes":["small"],"transport":{"type":"exec","argv":["/usr/local/bin/p"]}}"#.utf8))
        #expect(ExemplairePlugin.virtuel(plugin: "p").entreeExec(manifeste: m1, evenement: nil, musique: Self.nocturne()) == .aucune,
                "schéma 1 : /dev/null, comme avant")
    }

    @Test("la position : figée en pause, bornée à la durée, sans borne pour un flux, jamais en arrière")
    func position() throws {
        let m = try Self.manifeste()
        func pos(_ l: LectureTransmise, _ s: Double) throws -> Double? { Self.lecture(try Self.entree(m, musique: l, apres: s).arbre)?["position_s"] as? Double }
        #expect(try pos(Self.nocturne(enLecture: false), 60) == 74.5, "en pause, rien n'avance")
        #expect(try pos(Self.nocturne(), 10_000) == 312, "bornée à la durée")
        #expect(try pos(Self.nocturne(position: 5, duree: 0), 3_600) == 3_605, "un flux (durée 0) n'a pas de borne")
        #expect(try pos(Self.nocturne(), -30) == 74.5, "une horloge qui recule n'enlève rien")
        let folle = LectureTransmise(titre: "N", artiste: "", album: "", enLecture: true, positionSecondes: .nan,
                                     dureeSecondes: .infinity, releveeA: Self.releve)
        let l = try #require(Self.lecture(try Self.entree(m, musique: folle, apres: 5).arbre))
        #expect(l["position_s"] as? Double == 5 && l["duree_s"] as? Double == 0, "NaN et infini : 0, jamais un JSON invalide")
    }

    @Test("les textes sont assainis et bornés comme la réponse d'une source")
    func textesAssainis() throws {
        let l = LectureTransmise(titre: "Noc\u{202E}turne\nlive", artiste: String(repeating: "a", count: 500), album: "",
                                 enLecture: false, positionSecondes: 0, dureeSecondes: 0, releveeA: Self.releve)
        let lu = try #require(Self.lecture(try Self.entree(try Self.manifeste(), musique: l).arbre))
        #expect(lu["titre"] as? String == "Nocturne live", "marque de sens retirée, saut de ligne en espace")
        #expect((lu["artiste"] as? String)?.unicodeScalars.count == TextePlugin.Borne.musiqueTexte)
    }

    @Test("le pire morceau tient dans la place réservée")
    func pireMorceau() throws {
        let m = try Self.manifeste()
        let pire = String(repeating: "\u{1F600}", count: 300)   // 4 octets chacun, borné à 200
        let l = LectureTransmise(titre: pire, artiste: pire, album: pire, enLecture: false,
                                 positionSecondes: 999_999_999.94, dureeSecondes: 1e12, releveeA: Self.releve)
        let avec = try Self.entree(m, musique: l).texte.utf8.count
        let sans = try Self.entree(try Self.manifeste(points: nil), musique: nil).texte.utf8.count
        #expect(avec - sans <= LectureTransmise.placeReservee, "\(avec - sans) octets pour la musique")
        #expect(avec - sans > 2_400, "témoin : c'est bien le pire cas (trois textes de 800 octets)")
    }

    /// Douze réglages de 200 « € » (3 octets) : environ 7,3 Ko, sous les 8 Ko mais sans la place de la musique.
    static func grosseConfiguration(points: [String: Any]?) throws -> (ManifestePlugin, ExemplairePlugin) {
        let reglages: [[String: Any]] = (0..<12).map { ["cle": "r\($0)", "type": "texte", "libelle": "R\($0)", "requis": false] }
        let m = try manifeste(points: points, reglages: reglages)
        var e = ExemplairePlugin.virtuel(plugin: "paroles")
        for r in m.reglages { e.valeurs[r.cle] = .texte(String(repeating: "€", count: 200)) }
        return (m, e)
    }

    @Test("la place est réservée : une configuration qui ne la laisse pas est trop longue, quel que soit le morceau")
    func placeReservee() throws {
        let (lit, e) = try Self.grosseConfiguration(points: ["lit": ["musique.source@1"]])
        #expect(e.entreeExec(manifeste: lit, evenement: nil, musique: nil) == .tropLongue, "même sans morceau : jamais intermittent")
        #expect(e.entreeExec(manifeste: lit, evenement: nil, musique: Self.nocturne()) == .tropLongue)
        let (autre, e2) = try Self.grosseConfiguration(points: nil)
        guard case .donnees(let d) = e2.entreeExec(manifeste: autre, evenement: nil, musique: Self.nocturne()) else {
            Issue.record("témoin : la même configuration passe pour un plugin qui ne lit pas la musique"); return
        }
        #expect(d.count > ExemplairePlugin.entreeMax - LectureTransmise.placeReservee, "témoin : la configuration est bien grosse")
    }

    @Test("l'évènement passe avec la musique ; quand les deux ne tiennent pas, c'est l'évènement qui est lâché")
    func evenementApresLaMusique() throws {
        let m = try Self.manifeste()
        let petit = Data(#"{"type":"homeassistant","changees":["light.salon"]}"#.utf8)
        let (_, arbre) = try Self.entree(m, musique: Self.nocturne(), evenement: petit)
        #expect(arbre["evenement"] != nil && Self.lecture(arbre) != nil)
        // À la frontière : il tient à côté de la seule configuration (environ 80 octets), plus à côté de la musique (environ
        // 200). La musique passe avant.
        let gros = Data(#"{"bourrage":"\#(String(repeating: "x", count: ExemplairePlugin.entreeMax - 150))"}"#.utf8)
        let (_, temoin) = try Self.entree(try Self.manifeste(points: nil), musique: nil, evenement: gros)
        #expect(temoin["evenement"] != nil, "témoin : sans la musique, cet évènement tient")
        let (_, sansEvt) = try Self.entree(m, musique: Self.nocturne(), evenement: gros)
        #expect(sansEvt["evenement"] == nil, "l'évènement n'est qu'un raccourci")
        #expect(Self.lecture(sansEvt)?["titre"] as? String == "Nocturne", "la musique reste")
    }
}
