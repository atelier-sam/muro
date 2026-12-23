// TableFuseauTests.swift
//
// La table des changements de décalage que l'application donne à la boîte (`TableFuseau`) : exacte sur toute la fenêtre
// (±400 jours autour du rendu) contre `TimeZone.secondsFromGMT(for:)`, sur quatre fuseaux qui ne se ressemblent pas
// (Paris, Santiago de l'hémisphère sud, Lord Howe qui change d'une DEMI-heure, Kolkata qui ne change jamais). La base
// des fuseaux de ce Mac n'a AUCUN changement légal hors heure d'été dans la fenêtre : celui-là se joue par une source
// fabriquée, comme la borne des soixante-quatre changements, qu'aucun fuseau réel n'atteint.

import Foundation
import Testing
@testable import MonitorEngine

/// Le rendu des essais : mercredi 25 novembre 2026, 15 h à Paris.
private let rendu: Int64 = 1_795_615_200

private func fuseau(_ nom: String) throws -> TimeZone {
    try #require(TimeZone(identifier: nom), "fuseau \(nom) absent de la base de ce Mac")
}

private func decalageReel(_ zone: TimeZone, _ t: Int64) -> Int {
    TableFuseau.minutes(secondes: zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(t))))
}

/// Les règles que l'hôte applique à une table reçue (`fuseau.rs`), jouées sur ce que l'application construit : une table
/// qui les enfreindrait ferait refuser le rendu entier.
private func respecteLesReglesDeLHote(_ t: TableFuseau, sourceLoc: SourceLocation = #_sourceLocation) {
    #expect(t.debutS < t.finS, sourceLocation: sourceLoc)
    #expect(t.finS - t.debutS <= 2 * TableFuseau.demiFenetreS, "au plus 800 jours", sourceLocation: sourceLoc)
    #expect(t.changements.count <= TableFuseau.changementsMax, sourceLocation: sourceLoc)
    #expect(abs(t.decalageDebutMin) <= TableFuseau.decalageMaxMin, sourceLocation: sourceLoc)
    var precedent = t.debutS
    for c in t.changements {
        #expect(c.epoqueS > precedent, "changements strictement croissants, après le début", sourceLocation: sourceLoc)
        #expect(c.epoqueS <= t.finS, "chaque changement dans la fenêtre", sourceLocation: sourceLoc)
        #expect(abs(c.decalageMin) <= TableFuseau.decalageMaxMin, sourceLocation: sourceLoc)
        precedent = c.epoqueS
    }
}

@Suite("Fuseau : la table des changements d'heure")
struct TableFuseauTests {

    // MARK: Parité avec le système, sur toute la fenêtre

    @Test("la table dit, toutes les 6 heures de la fenêtre, le décalage que le système donne", arguments: [
        "Europe/Paris", "America/Santiago", "Australia/Lord_Howe", "Asia/Kolkata",
    ])
    func parite(nom: String) throws {
        let zone = try fuseau(nom)
        let table = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: zone)
        respecteLesReglesDeLHote(table)
        #expect(table.debutS == rendu - 400 * 86_400)
        #expect(table.finS == rendu + 400 * 86_400, "aucun fuseau réel n'atteint la borne des soixante-quatre")
        var t = table.debutS
        var ecarts: [Int64] = []
        var verifies = 0
        while t <= table.finS {
            if table.decalage(a: t) != decalageReel(zone, t) { ecarts.append(t) }
            verifies += 1
            t += 6 * 3_600
        }
        #expect(verifies > 3_000, "toute la fenêtre est parcourue (\(verifies) instants)")
        #expect(ecarts.isEmpty, "écarts entre la table et le système à : \(ecarts.prefix(5))")
    }

    @Test("à la seconde de chaque changement : l'ancien décalage une seconde avant, le nouveau à l'instant même")
    func laSecondeExacte() throws {
        for nom in ["Europe/Paris", "America/Santiago", "Australia/Lord_Howe"] {
            let zone = try fuseau(nom)
            let table = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: zone)
            #expect(table.changements.count >= 4, "\(nom) : deux changements par an sur 800 jours")
            for c in table.changements {
                #expect(decalageReel(zone, c.epoqueS - 1) != c.decalageMin, "\(nom) : une seconde avant, l'autre décalage")
                #expect(decalageReel(zone, c.epoqueS) == c.decalageMin, "\(nom) : à la seconde, le nouveau")
                #expect(table.decalage(a: c.epoqueS - 1) == decalageReel(zone, c.epoqueS - 1))
                #expect(table.decalage(a: c.epoqueS) == c.decalageMin)
            }
        }
    }

    // MARK: Les changements connus (zdump de cette base, 2026)

    @Test("Paris : les cinq changements de la fenêtre, les deux de 2026 à la seconde")
    func paris() throws {
        let table = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("Europe/Paris"))
        #expect(table.decalageDebutMin == 120, "le 21 octobre 2025 est encore à l'heure d'été")
        #expect(table.changements == [
            .init(epoqueS: 1_761_440_400, decalageMin: 60),   // 26/10/2025 03:00 → 02:00
            .init(epoqueS: 1_774_746_000, decalageMin: 120),  // 29/03/2026 02:00 → 03:00
            .init(epoqueS: 1_792_890_000, decalageMin: 60),   // 25/10/2026 03:00 → 02:00
            .init(epoqueS: 1_806_195_600, decalageMin: 120),  // 28/03/2027
            .init(epoqueS: 1_824_944_400, decalageMin: 60),   // 31/10/2027
        ])
    }

    @Test("Santiago et Lord Howe : leurs changements de 2026 sont dans la table (l'un de 3 h à 4 h, l'autre d'une demi-heure)")
    func hemisphereSudEtDemiHeure() throws {
        let santiago = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("America/Santiago"))
        #expect(santiago.changements.contains(.init(epoqueS: 1_775_358_000, decalageMin: -240)))
        #expect(santiago.changements.contains(.init(epoqueS: 1_788_667_200, decalageMin: -180)))
        let lordHowe = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("Australia/Lord_Howe"))
        #expect(lordHowe.changements.contains(.init(epoqueS: 1_775_314_800, decalageMin: 630)))
        #expect(lordHowe.changements.contains(.init(epoqueS: 1_791_041_400, decalageMin: 660)))
    }

    @Test("Kolkata ne change jamais : un décalage de début, aucun changement")
    func kolkata() throws {
        let table = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("Asia/Kolkata"))
        #expect(table.decalageDebutMin == 330)
        #expect(table.changements.isEmpty)
        #expect(table.decalage(a: rendu) == 330)
    }

    // MARK: Hors fenêtre : la borne la plus proche

    @Test("hors fenêtre, la table sert le décalage de la borne la plus proche, jamais un décalage inventé")
    func horsFenetre() throws {
        let table = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("Europe/Paris"))
        #expect(table.decalage(a: table.debutS - 50_000_000) == 120, "avant : celui du début (été)")
        #expect(table.decalage(a: table.debutS) == 120)
        #expect(table.decalage(a: table.finS) == 60, "à la fin : l'hiver du dernier changement")
        #expect(table.decalage(a: table.finS + 50_000_000) == 60, "après : celui du dernier changement")
    }

    // MARK: Un changement légal hors heure d'été (source fabriquée : la base de ce Mac n'en a pas dans la fenêtre)

    @Test("un changement de fuseau légal, sans heure d'été, est vu et daté à la seconde")
    func changementLegal() {
        let instant: Int64 = rendu + 90 * 86_400 + 1_234   // une seconde qui n'est ni une heure ronde ni une minute ronde
        let table = TableFuseau.construire(autourDe: rendu) { t in t < instant ? 180 : 120 }
        respecteLesReglesDeLHote(table)
        #expect(table.decalageDebutMin == 180)
        #expect(table.changements == [.init(epoqueS: instant, decalageMin: 120)])
        #expect(table.decalage(a: instant - 1) == 180)
        #expect(table.decalage(a: instant) == 120)
    }

    @Test("contrôle positif : une source sans changement ne fabrique aucun changement")
    func sourceConstante() {
        let table = TableFuseau.construire(autourDe: rendu) { _ in -300 }
        #expect(table.changements.isEmpty)
        #expect(table.decalageDebutMin == -300)
        #expect(table.finS == rendu + TableFuseau.demiFenetreS)
    }

    @Test("deux changements dans la même heure se trouvent tous les deux (le balayage reprend au premier)")
    func deuxChangementsDansUnPas() {
        let premier: Int64 = rendu + 10 * 86_400 + 100
        let second = premier + 1_800
        let table = TableFuseau.construire(autourDe: rendu) { t in t < premier ? 60 : (t < second ? 120 : 180) }
        #expect(table.changements == [.init(epoqueS: premier, decalageMin: 120), .init(epoqueS: second, decalageMin: 180)])
    }

    @Test("un changement qui revient à l'ancien décalage dans la même heure passe inaperçu : un fuseau réel n'en a jamais")
    func allerRetourDansUnPas() {
        // Limite connue du balayage horaire, dite ici pour qu'elle ne soit pas une surprise : deux changements qui se
        // défont en moins d'une heure ne se voient pas. Aucun fuseau de la base n'en a (le plus court écart est de jours).
        let debut: Int64 = rendu + 5 * 86_400 + 77
        let table = TableFuseau.construire(autourDe: rendu) { t in (t >= debut && t < debut + 1_200) ? 120 : 60 }
        #expect(table.changements.isEmpty)
    }

    // MARK: Soixante-quatre changements au plus

    /// Une source qui change tous les `pas` secondes à partir du début de la fenêtre, `n` fois : 60, 120, 60, 120…
    private func alternance(n: Int, pas: Int64) -> (Int64) -> Int {
        let debut = rendu - TableFuseau.demiFenetreS
        return { t in
            let faits = t < debut ? 0 : min(n, Int((t - debut) / pas))
            return faits % 2 == 0 ? 60 : 120
        }
    }

    @Test("contrôle positif : exactement soixante-quatre changements sont tous gardés, la fenêtre reste entière")
    func soixanteQuatreGardes() {
        let table = TableFuseau.construire(autourDe: rendu, decalageA: alternance(n: 64, pas: 10 * 86_400))
        respecteLesReglesDeLHote(table)
        #expect(table.changements.count == 64)
        #expect(table.finS == rendu + TableFuseau.demiFenetreS)
        #expect(table.changements.first?.epoqueS == rendu - TableFuseau.demiFenetreS + 10 * 86_400)
    }

    @Test("soixante-cinq changements : la fenêtre se referme juste avant le soixante-cinquième, jamais plus de 64")
    func soixanteCinqRaccourcissent() {
        let pas: Int64 = 10 * 86_400
        let table = TableFuseau.construire(autourDe: rendu, decalageA: alternance(n: 65, pas: pas))
        respecteLesReglesDeLHote(table)
        #expect(table.changements.count == 64)
        let soixanteCinquieme = rendu - TableFuseau.demiFenetreS + 65 * pas
        #expect(table.finS == soixanteCinquieme - 1)
        #expect(table.finS < rendu + TableFuseau.demiFenetreS)
        // Jusqu'à la fin de la fenêtre refermée, la table dit encore juste.
        let source = alternance(n: 65, pas: pas)
        #expect(table.decalage(a: table.finS) == source(table.finS))
    }

    @Test("une source qui change tous les jours : 64 changements, la fenêtre refermée au 65e jour")
    func changeTousLesJours() {
        let table = TableFuseau.construire(autourDe: rendu, decalageA: alternance(n: 10_000, pas: 86_400))
        respecteLesReglesDeLHote(table)
        #expect(table.changements.count == 64)
        #expect(table.finS == rendu - TableFuseau.demiFenetreS + 65 * 86_400 - 1)
    }

    // MARK: Bornes du décalage

    @Test("un décalage hors de ±1080 minutes est ramené dans les bornes : la table reste acceptée par l'hôte")
    func decalageFou() {
        let table = TableFuseau.construire(autourDe: rendu) { t in t < rendu ? 5_000 : -5_000 }
        respecteLesReglesDeLHote(table)
        #expect(table.decalageDebutMin == 1_080)
        #expect(table.changements == [.init(epoqueS: rendu, decalageMin: -1_080)])
    }

    @Test("secondes en minutes : à la minute près, l'arrondi s'éloigne de zéro à la demi-minute")
    func minutesRondes() {
        #expect(TableFuseau.minutes(secondes: 19_800) == 330)
        #expect(TableFuseau.minutes(secondes: -10_800) == -180)
        #expect(TableFuseau.minutes(secondes: 90) == 2)
        #expect(TableFuseau.minutes(secondes: -90) == -2)
        #expect(TableFuseau.minutes(secondes: 89) == 1)
    }

    // MARK: La zone est un paramètre

    @Test("la table dépend de la zone reçue, jamais de la zone du processus")
    func zoneEnParametre() throws {
        let paris = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try fuseau("Europe/Paris"))
        let utc = TableFuseau.construire(autourDe: Date(timeIntervalSince1970: TimeInterval(rendu)), zone: try #require(TimeZone(secondsFromGMT: 0)))
        #expect(paris != utc)
        #expect(utc.decalageDebutMin == 0 && utc.changements.isEmpty)
    }
}
