// CorrelatedFreezeTests.swift
//
// Le disjoncteur « panne corrélée » gèle l'état quand plus de la moitié des
// checks tombent dans le même cycle : c'est le lien du moniteur qui casse, pas
// N services qui tombent ensemble. Utile — mais il DOIT être borné.
//
// Incident du 2026-09-15 qui motive ce banc : un gel a duré 3 h 28 (13 164 s).
// Sa seule sortie était « trois cycles consécutifs sous 50 % d'échecs », donc
// inatteignable tant que la cause durait. Pendant tout ce temps l'écran a
// affiché « 19 services actifs » — photographie figée du dernier bon cycle —
// À CÔTÉ de « déconnecté », verdict frais du disjoncteur. Deux vérités
// d'époques différentes, présentées comme si elles étaient simultanées.
//
// Aucun banc ne couvrait cette logique : elle était noyée dans une boucle
// asynchrone, donc intestable. `doitGelerLEtat` a été extraite pour ça.

import Testing
import Foundation
@testable import MonitorEngine

private let borne: TimeInterval = 600  // = Backend.maxCorrelatedFreezeSeconds

@Suite("Disjoncteur panne corrélée")
struct CorrelatedFreezeTests {

    /// MUTATION NOMMÉE : retirer la borne de `doitGelerLEtat` (rendre `true`
    /// dès que `failFraction > 0.5`) DOIT faire rougir ce cas. C'est
    /// exactement le défaut mesuré le 2026-09-15.
    @Test("un gel qui dépasse la borne est LIBÉRÉ, même si la corrélation persiste")
    func gelBorneEstLibere() {
        let debut: TimeInterval = 1_000_000
        // La corrélation dure encore (74 % d'échecs, comme les 29/39 mesurés),
        // mais on a dépassé la borne d'une seconde.
        let gele = Backend.doitGelerLEtat(failFraction: 0.74,
                                          correlatedSinceTs: debut,
                                          now: debut + borne + 1)
        #expect(gele == false,
                "passé la borne, l'état doit repasser : l'alerte est déjà partie")
    }

    /// CONTRÔLE POSITIF : la protection doit continuer de protéger avant la borne.
    /// Sans ce cas, on pourrait « corriger » en supprimant le gel tout court.
    @Test("avant la borne, le gel tient — c'est sa raison d'être")
    func gelTientAvantLaBorne() {
        let debut: TimeInterval = 1_000_000
        #expect(Backend.doitGelerLEtat(failFraction: 0.74,
                                       correlatedSinceTs: debut,
                                       now: debut + 60) == true)
        // Juste avant l'échéance : encore gelé.
        #expect(Backend.doitGelerLEtat(failFraction: 0.74,
                                       correlatedSinceTs: debut,
                                       now: debut + borne - 1) == true)
    }

    /// CONTRÔLE POSITIF : un cycle sain ne gèle jamais, quelle que soit la durée.
    @Test("un cycle sous le seuil ne gèle pas")
    func cycleSainNeGelePas() {
        #expect(Backend.doitGelerLEtat(failFraction: 0.0,
                                       correlatedSinceTs: 0, now: 1_000_000) == false)
        // 50 % pile n'est PAS « plus de 50 % » : la borne du seuil compte.
        #expect(Backend.doitGelerLEtat(failFraction: 0.5,
                                       correlatedSinceTs: 0, now: 1_000_000) == false)
    }

    /// Le tout PREMIER cycle corrélé n'a pas encore d'horodatage de début :
    /// il doit geler, sinon la protection ne s'enclencherait jamais.
    @Test("le premier cycle corrélé gèle, sans horodatage de début")
    func premierCycleCorreleGele() {
        #expect(Backend.doitGelerLEtat(failFraction: 0.74,
                                       correlatedSinceTs: 0, now: 1_000_000) == true)
    }

    /// Le cas réel mesuré, en chiffres : 29 KO sur 39, gel de 13 164 s.
    @Test("le cas mesuré du 2026-09-15 aurait été libéré")
    func casReelDu15Septembre() {
        let debut: TimeInterval = 1_000_000
        let gele = Backend.doitGelerLEtat(failFraction: 29.0 / 39.0,
                                          correlatedSinceTs: debut,
                                          now: debut + 13_164)
        #expect(gele == false, "3 h 28 de gel : la borne aurait dû libérer à 10 min")
    }
}
