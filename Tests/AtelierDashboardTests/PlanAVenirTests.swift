// PlanAVenirTests.swift
//
// « Depuis · À suivre » (musique M1, 27/11) : la ligne ne nomme jamais le morceau qui joue, se relit au changement de
// morceau, et s'efface quand la relecture ne rend rien pour le morceau en cours. Plan pur : ni réseau, ni horloge.

import Foundation
import Testing
@testable import AtelierDashboard

@Suite("PlanAVenir : la file est celle du morceau qui joue, jamais celle d'avant")
struct PlanAVenirTests {

    private let file = ["Bravo — Beta", "Charlie — Gamma", "Delta — Delta"]

    // MARK: Ce que la file nomme

    @Test("la file ne nomme jamais le morceau en cours (la file du morceau d'avant a le nouveau en tête)")
    func neNommePasLeMorceauEnCours() {
        let r = PlanAVenir.apres(affiche: nil, lue: .init(playlist: "Mix", aVenir: file), cle: "k", titre: "Bravo", artiste: "Beta")
        #expect(r.aVenir == ["Charlie — Gamma", "Delta — Delta"])
        #expect(r.playlist == "Mix" && r.confirmee)
    }

    @Test("le titre se compare sans casse ni accents")
    func titreSansCasse() {
        #expect(PlanAVenir.nomme("Élan — Beta", titre: "ELAN", artiste: "Beta"))
        #expect(PlanAVenir.nomme("bravo — Beta", titre: "Bravo", artiste: "Beta"))
    }

    @Test("un autre morceau du même titre par un autre artiste n'est pas le morceau en cours")
    func memeTitreAutreArtiste() {
        #expect(!PlanAVenir.nomme("Intro — Zèbre", titre: "Intro", artiste: "Alpha"))
        #expect(PlanAVenir.nomme("Intro — Alpha", titre: "Intro", artiste: "Alpha"))
    }

    @Test("le lecteur dit « A, B » là où la file dit « A » : c'est le même morceau")
    func artisteComposite() {
        #expect(PlanAVenir.nomme("Intro — Alpha", titre: "Intro", artiste: "Alpha, Bêta"))
    }

    @Test("un titre vide ne fait rien disparaître de la file")
    func titreVide() {
        #expect(PlanAVenir.sansLeMorceauEnCours(file, titre: "", artiste: "") == file)
    }

    @Test("une ligne sans artiste se compare par son titre")
    func ligneSansArtiste() {
        #expect(PlanAVenir.nomme("Bravo", titre: "Bravo", artiste: "Beta"))
    }

    // MARK: Une relecture qui ne rend rien

    @Test("rien rendu pour le MÊME morceau déjà lu : la ligne juste reste (un raté de réseau ne l'efface pas)")
    func ratéMemeMorceau() {
        let lue = PlanAVenir.apres(affiche: nil, lue: .init(playlist: "Mix", aVenir: file), cle: "k", titre: "Zéro", artiste: "Z")
        let r = PlanAVenir.apres(affiche: lue, lue: nil, cle: "k", titre: "Zéro", artiste: "Z")
        #expect(r.playlist == "Mix" && r.aVenir == file && r.confirmee)
    }

    @Test("rien rendu pour un NOUVEAU morceau : la ligne s'efface (celle d'avant serait fausse)")
    func ratéNouveauMorceau() {
        let ancien = PlanAVenir.apres(affiche: nil, lue: .init(playlist: "Mix", aVenir: file), cle: "a", titre: "Zéro", artiste: "Z")
        let r = PlanAVenir.apres(affiche: ancien, lue: nil, cle: "b", titre: "Un", artiste: "U")
        #expect(r.playlist == nil && r.aVenir.isEmpty && !r.confirmee && r.cle == "b")
    }

    @Test("rien rendu et rien de lu avant : rien à montrer")
    func ratéDeLaPremiereLecture() {
        let r = PlanAVenir.apres(affiche: nil, lue: nil, cle: "k", titre: "T", artiste: "A")
        #expect(r.playlist == nil && r.aVenir.isEmpty)
    }

    @Test("la file d'un morceau, relue plus tard sans résultat, perd le morceau qui vient de commencer")
    func ratéApresUneFileQuiNommeraitLeMorceau() {
        // Le morceau B commence : la file lue pour A avait B en tête. Rien de nouveau n'arrive, B ne doit pas se nommer.
        let pourA = PlanAVenir.Affiche(cle: "k", playlist: "Mix", aVenir: file, confirmee: true)
        let r = PlanAVenir.apres(affiche: pourA, lue: nil, cle: "k", titre: "Bravo", artiste: "Beta")
        #expect(r.aVenir == ["Charlie — Gamma", "Delta — Delta"])
    }

    // MARK: Le changement de morceau

    @Test("au changement de morceau, la file de l'ancien est retirée sans attendre la relecture ; la playlist reste, non confirmée")
    func changementDeMorceau() {
        let ancien = PlanAVenir.Affiche(cle: "a", playlist: "Mix", aVenir: file, confirmee: true)
        let r = PlanAVenir.auChangementDeMorceau(affiche: ancien, cle: "b")
        #expect(r.cle == "b" && r.aVenir.isEmpty && r.playlist == "Mix" && !r.confirmee)
    }

    @Test("la même clé relue au changement ne vide rien (rien n'a changé)")
    func memeCle() {
        let a = PlanAVenir.Affiche(cle: "a", playlist: "Mix", aVenir: file, confirmee: true)
        #expect(PlanAVenir.auChangementDeMorceau(affiche: a, cle: "a") == a)
    }

    @Test("la playlist non confirmée s'efface si la relecture ne rend rien")
    func playlistNonConfirmee() {
        let ancien = PlanAVenir.Affiche(cle: "a", playlist: "Mix", aVenir: file, confirmee: true)
        let enChemin = PlanAVenir.auChangementDeMorceau(affiche: ancien, cle: "b")
        let r = PlanAVenir.apres(affiche: enChemin, lue: nil, cle: "b", titre: "T", artiste: "A")
        #expect(r.playlist == nil && r.aVenir.isEmpty)
    }

    @Test("une relecture qui répond confirme le nouveau morceau, playlist comprise")
    func relectureConfirme() {
        let ancien = PlanAVenir.Affiche(cle: "a", playlist: "Mix", aVenir: file, confirmee: true)
        let enChemin = PlanAVenir.auChangementDeMorceau(affiche: ancien, cle: "b")
        let r = PlanAVenir.apres(affiche: enChemin, lue: .init(playlist: "Autre", aVenir: ["Echo — Eta"]), cle: "b", titre: "T", artiste: "A")
        #expect(r == .init(cle: "b", playlist: "Autre", aVenir: ["Echo — Eta"], confirmee: true))
    }
}
