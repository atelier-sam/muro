// AccessoireEtScenesTests.swift
//
// Les deux pièces PURES de la V1.7 bis côté app : l'accessoire universel (comment une mesure s'écrit, quelle valeur un doigt
// désigne, quand une action demande une seconde touche, comment les contrôles se rangent, ce que montre un contrôle demandé) et
// les couleurs d'un bouton de scène (déclarées, mémorisées, neutres ; relevées sur les lampes membres ; mémoire sur disque).

import Foundation
import Testing
import MonitorEngine
@testable import AtelierDashboard

@Suite("Accessoire : texte, valeur bornée, confirmation, rangement")
struct PlanAccessoireTests {

    private let bornes = BornesRiche(min: 0, max: 100, pas: 5)

    @Test("une mesure s'écrit avec la virgule française et le moins de décimales qui la disent")
    func texteValeur() {
        #expect(PlanAccessoire.texteValeur(21.5) == "21,5")
        #expect(PlanAccessoire.texteValeur(3.14159) == "3,14")
        #expect(PlanAccessoire.texteValeur(12.34) == "12,3")
        #expect(PlanAccessoire.texteValeur(100.4) == "100")
        #expect(PlanAccessoire.texteValeur(20) == "20")
        #expect(PlanAccessoire.texteValeur(5) == "5")
        #expect(PlanAccessoire.texteValeur(0.5) == "0,5")
        #expect(PlanAccessoire.texteValeur(-0.001) == "0")
        #expect(PlanAccessoire.texteValeur(-4.25) == "-4,25")
        #expect(PlanAccessoire.texteValeur(.nan) == "–")
        #expect(PlanAccessoire.texteValeur(.infinity) == "–")
    }

    @Test("l'état d'une mesure porte son unité après une espace insécable")
    func texteEtat() {
        #expect(PlanAccessoire.texteEtat(.valeur(21.5, unite: "°C")) == "21,5\u{00A0}°C")
        #expect(PlanAccessoire.texteEtat(.valeur(40, unite: nil)) == "40")
        #expect(PlanAccessoire.texteEtat(.texte("Verrouillée")) == "Verrouillée")
        #expect(PlanAccessoire.estMesure(.valeur(1, unite: nil)))
        #expect(!PlanAccessoire.estMesure(.texte("Ouverte")))
    }

    @Test("l'icône générique a son symbole, les autres gardent le leur")
    func symbole() {
        #expect(PlanAccessoire.symbole(IconeAccessoire.generique) == PlanAccessoire.symboleGenerique)
        #expect(PlanAccessoire.symbole("lock.fill") == "lock.fill")
    }

    @Test("un doigt désigne une valeur du manifeste, sur la grille du pas, jamais hors des bornes")
    func valeurSurPiste() {
        #expect(PlanAccessoire.valeurSurPiste(x: 100, largeur: 200, bornes: bornes) == 50)
        #expect(PlanAccessoire.valeurSurPiste(x: 103, largeur: 200, bornes: bornes) == 50, "51,5 → 50 sur la grille de 5")
        #expect(PlanAccessoire.valeurSurPiste(x: -30, largeur: 200, bornes: bornes) == 0)
        #expect(PlanAccessoire.valeurSurPiste(x: 900, largeur: 200, bornes: bornes) == 100)
        #expect(PlanAccessoire.valeurSurPiste(x: .nan, largeur: 200, bornes: bornes) == 0)
        #expect(PlanAccessoire.valeurSurPiste(x: 10, largeur: 0, bornes: bornes) == 0)
        #expect(PlanAccessoire.valeurSurPiste(x: 10, largeur: 200, bornes: BornesRiche(min: 3, max: 3, pas: 1)) == 3)
    }

    @Test("la grille du pas ne laisse pas d'erreur de flottant à l'écran ni dans la requête")
    func quantifier() {
        let dixiemes = BornesRiche(min: 0, max: 1, pas: 0.1)
        #expect(PlanAccessoire.quantifier(0.30000000000000004, bornes: dixiemes) == 0.3)
        #expect(PlanAccessoire.quantifier(0.26, bornes: dixiemes) == 0.3)
        #expect(PlanAccessoire.quantifier(7, bornes: dixiemes) == 1)
        #expect(PlanAccessoire.quantifier(-7, bornes: dixiemes) == 0)
        #expect(PlanAccessoire.quantifier(41.3, bornes: BornesRiche(min: 0, max: 100, pas: 0)) == 41.3, "sans pas, la valeur est gardée")
        #expect(PlanAccessoire.quantifier(17, bornes: BornesRiche(min: 16, max: 30, pas: 0.5)) == 17)
    }

    @Test("la fraction dit où est la valeur entre les bornes")
    func fraction() {
        #expect(PlanAccessoire.fraction(valeur: 25, bornes: bornes) == 0.25)
        #expect(PlanAccessoire.fraction(valeur: -5, bornes: bornes) == 0)
        #expect(PlanAccessoire.fraction(valeur: 500, bornes: bornes) == 1)
        #expect(PlanAccessoire.fraction(valeur: 5, bornes: BornesRiche(min: 5, max: 5, pas: 1)) == 0)
        #expect(PlanAccessoire.fraction(valeur: .nan, bornes: bornes) == 0)
    }

    // MARK: Confirmation

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test("une action à confirmer demande deux touchers : le premier arme, le second, dans les 4 s, envoie")
    func confirmation() {
        var c = PlanAccessoire.Confirmation()
        #expect(c.toucher(commande: "ouvrir", confirmer: true, maintenant: t0) == .armer)
        #expect(c.estArmee("ouvrir", maintenant: t0.addingTimeInterval(1)))
        #expect(c.echeance == t0.addingTimeInterval(4))
        #expect(c.toucher(commande: "ouvrir", confirmer: true, maintenant: t0.addingTimeInterval(2)) == .envoyer)
        #expect(c.armee == nil, "envoyée : désarmée")
    }

    @Test("une action armée se désarme au silence et quand on touche un autre bouton")
    func desarmement() {
        var c = PlanAccessoire.Confirmation()
        _ = c.toucher(commande: "ouvrir", confirmer: true, maintenant: t0)
        #expect(!c.estArmee("ouvrir", maintenant: t0.addingTimeInterval(4)))
        #expect(c.toucher(commande: "ouvrir", confirmer: true, maintenant: t0.addingTimeInterval(5)) == .armer, "trop tard : on réarme")

        var d = PlanAccessoire.Confirmation()
        _ = d.toucher(commande: "ouvrir", confirmer: true, maintenant: t0)
        #expect(d.toucher(commande: "fermer", confirmer: true, maintenant: t0.addingTimeInterval(1)) == .armer, "un autre bouton ne confirme pas le premier")
        #expect(d.armee == "fermer")
    }

    @Test("une action sans confirmation part au premier toucher et désarme l'autre")
    func sansConfirmation() {
        var c = PlanAccessoire.Confirmation()
        _ = c.toucher(commande: "ouvrir", confirmer: true, maintenant: t0)
        #expect(c.toucher(commande: "aspirer", confirmer: false, maintenant: t0.addingTimeInterval(1)) == .envoyer)
        #expect(c.armee == nil)
        #expect(c.echeance == nil)
    }

    // MARK: Rangement

    private let bascule = ControleAccessoire.bascule(commande: "b", etat: true)
    private let action = ControleAccessoire.action(commande: "a", libelle: "Ouvrir", confirmer: false)
    private let valeur = ControleAccessoire.valeur(commande: "v", valeur: 3, bornes: BornesRiche(min: 0, max: 10, pas: 1))
    private func choix(_ n: Int) -> ControleAccessoire {
        .choix(options: (0..<n).map { BoutonSceneRiche(commande: "c\($0)", libelle: "C\($0)") }, choisi: "c0")
    }

    @Test("deux contrôles partagent une rangée quand leurs largeurs minimales tiennent")
    func rangees() {
        // Tuile du mur : 216 de large, marges de 14 de chaque côté, 188 utiles.
        #expect(PlanAccessoire.rangees([bascule, action], largeur: 216) == [[0, 1]])
        #expect(PlanAccessoire.rangees([valeur, action], largeur: 216) == [[0], [1]], "96 + 8 + 92 > 188")
        #expect(PlanAccessoire.rangees([bascule, valeur], largeur: 216) == [[0, 1]])
        #expect(PlanAccessoire.rangees([bascule], largeur: 216) == [[0]])
        #expect(PlanAccessoire.rangees([], largeur: 216).isEmpty)
    }

    @Test("un choix a toujours sa rangée à lui")
    func rangeeDuChoix() {
        #expect(PlanAccessoire.rangees([bascule, choix(3)], largeur: 216) == [[0], [1]])
        #expect(PlanAccessoire.rangees([choix(3), bascule], largeur: 216) == [[0], [1]])
        #expect(PlanAccessoire.rangees([choix(2)], largeur: 216) == [[0]])
    }

    @Test("les options d'un choix : trois par ligne au plus, deux par ligne quand elles sont quatre")
    func lignesDeChoix() {
        #expect(PlanAccessoire.lignesDeChoix(0).isEmpty)
        #expect(PlanAccessoire.lignesDeChoix(2) == [0..<2])
        #expect(PlanAccessoire.lignesDeChoix(3) == [0..<3])
        #expect(PlanAccessoire.lignesDeChoix(4) == [0..<2, 2..<4])
        #expect(PlanAccessoire.lignesDeChoix(5) == [0..<3, 3..<5])
        #expect(PlanAccessoire.lignesDeChoix(6) == [0..<3, 3..<6])
    }

    @Test("la hauteur des contrôles compte les rangées, les lignes de choix et les écarts")
    func hauteur() {
        let h = PlanAccessoire.hauteurControle, e = PlanAccessoire.ecartControles
        #expect(PlanAccessoire.hauteurControles([], largeur: 216) == 0)
        #expect(PlanAccessoire.hauteurControles([bascule, action], largeur: 216) == h)
        #expect(PlanAccessoire.hauteurControles([valeur, action], largeur: 216) == 2 * h + e)
        #expect(PlanAccessoire.hauteurControles([choix(4)], largeur: 216) == 2 * h + 6)
    }
}

// MARK: - Ce que montre un contrôle demandé

@Suite("Accessoire : la valeur demandée de chaque contrôle")
@MainActor
struct AccessoireDemandeTests {

    private func accessoire() -> ElementRiche {
        ElementRiche(id: "ventil", libelle: "Ventilateur", piece: "Chambre",
                     genre: .accessoire(AccessoireRiche(
                        icone: "fan.fill", etat: .texte("Marche"), teinte: .actif,
                        controles: [.bascule(commande: "marche", etat: true),
                                    .valeur(commande: "vitesse", valeur: 40, bornes: BornesRiche(min: 0, max: 100, pas: 10)),
                                    ])))
    }

    private func controles(_ e: ElementRiche) -> [ControleAccessoire] {
        if case .accessoire(let a) = e.genre { a.controles } else { [] }
    }

    @Test("chaque contrôle a sa valeur demandée : deux gestes ne se recouvrent pas")
    func parControle() {
        let etat = EtatMaison()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        etat.demander(.controle(commande: "marche", .bascule(false)), pour: "ventil", epoque: 1, maintenant: t0)
        etat.demander(.controle(commande: "vitesse", .valeur(70)), pour: "ventil", epoque: 1, maintenant: t0)
        let projete = etat.elementProjete(accessoire(), epoqueCourante: 1, maintenant: t0)
        #expect(controles(projete) == [.bascule(commande: "marche", etat: false),
                                       .valeur(commande: "vitesse", valeur: 70, bornes: BornesRiche(min: 0, max: 100, pas: 10))])
    }

    @Test("la réponse du plugin reprend la main quand elle est plus récente")
    func reconciliation() {
        let etat = EtatMaison()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        etat.demander(.controle(commande: "marche", .bascule(false)), pour: "ventil", epoque: 1, maintenant: t0)
        etat.confirmer(id: "ventil", cle: "ventil|marche", maintenant: t0)
        #expect(controles(etat.elementProjete(accessoire(), epoqueCourante: 1, maintenant: t0.addingTimeInterval(1)))[0]
                == .bascule(commande: "marche", etat: false), "pas encore de réponse plus récente")
        #expect(controles(etat.elementProjete(accessoire(), epoqueCourante: 2, maintenant: t0.addingTimeInterval(1)))[0]
                == .bascule(commande: "marche", etat: true), "la réponse suivante est la vérité")
    }

    @Test("un échec ne retire que la valeur de CE contrôle, secoue la tuile et dit la phrase")
    func echec() {
        let etat = EtatMaison()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        etat.demander(.controle(commande: "marche", .bascule(false)), pour: "ventil", epoque: 1, maintenant: t0)
        etat.demander(.controle(commande: "vitesse", .valeur(70)), pour: "ventil", epoque: 1, maintenant: t0)
        etat.echouer(id: "ventil", cle: "ventil|marche", phrase: "Le serveur n'a pas répondu.")
        let c = controles(etat.elementProjete(accessoire(), epoqueCourante: 1, maintenant: t0))
        #expect(c[0] == .bascule(commande: "marche", etat: true), "revenue à ce que le plugin disait")
        #expect(c[1] == .valeur(commande: "vitesse", valeur: 70, bornes: BornesRiche(min: 0, max: 100, pas: 10)), "l'autre geste tient")
        #expect(etat.secousses["ventil"] == 1)
        #expect(etat.phrasePour("ventil") == "Le serveur n'a pas répondu.")
    }

    @Test("un choix demandé marque l'option choisie")
    func choix() {
        let selecteur = ElementRiche(id: "mode", libelle: "Mode", piece: nil,
            genre: .accessoire(AccessoireRiche(icone: "wind", etat: .texte("Auto"), teinte: .ok,
                controles: [.choix(options: [BoutonSceneRiche(commande: "auto", libelle: "Auto"),
                                             BoutonSceneRiche(commande: "nuit", libelle: "Nuit")], choisi: "auto")])))
        let etat = EtatMaison()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        etat.demander(.controle(commande: "nuit", .choix), pour: "mode", epoque: 1, maintenant: t0)
        guard case .choix(_, let choisi)? = controles(etat.elementProjete(selecteur, epoqueCourante: 1, maintenant: t0)).first else {
            Issue.record("pas un choix"); return
        }
        #expect(choisi == "nuit")
    }

    @Test("la clé d'une valeur demandée ajoute la commande pour un contrôle, pas pour le reste")
    func cle() {
        #expect(ValeurDemandee.controle(commande: "marche", .bascule(true)).cle(pour: "ventil") == "ventil|marche")
        #expect(ValeurDemandee.niveau(5).cle(pour: "salon") == "salon")
        #expect(ValeurDemandee.scene("film").cle(pour: "ambiances") == "ambiances")
    }
}

// MARK: - Les couleurs d'un bouton de scène

@Suite("Scène : couleurs déclarées, mémorisées, neutres")
struct CouleursSceneTests {

    private let rouge = CouleurRGB(255, 0, 0)
    private let bleu = CouleurRGB(0, 0, 255)

    private func lampe(_ id: String, allume: Bool, niveau: Int = 100, couleur: CouleurRiche?) -> ElementRiche {
        ElementRiche(id: id, libelle: id, piece: nil,
                     genre: .variateur(variantes: [.remplissage], allume: allume, niveau: niveau, couleur: couleur))
    }

    @Test("l'ordre des sources : déclarées, puis mémorisées, puis neutre")
    func ordre() {
        let declare = BoutonSceneRiche(commande: "film", libelle: "Film", couleurs: [rouge])
        let sans = BoutonSceneRiche(commande: "film", libelle: "Film")
        let a = CouleursScene.resoudre(bouton: declare, memorisees: [bleu])
        #expect(a.source == .declaree)
        #expect(a.couleurs == [TeinteLampe(rouge: 1, vert: 0, bleu: 0)])
        let b = CouleursScene.resoudre(bouton: sans, memorisees: [bleu])
        #expect(b.source == .memorisee)
        #expect(b.couleurs == [TeinteLampe(rouge: 0, vert: 0, bleu: 1)])
        let c = CouleursScene.resoudre(bouton: sans, memorisees: [])
        #expect(c.source == .neutre)
        #expect(c.couleurs.isEmpty)
    }

    @Test("on relève les couleurs des lampes membres ALLUMÉES, dans l'ordre des membres, sans doublon")
    func relever() {
        let elements = [lampe("a", allume: true, couleur: .rgb(255, 0, 0)), lampe("b", allume: false, couleur: .rgb(0, 255, 0)),
                        lampe("c", allume: true, couleur: .rgb(0, 0, 255)), lampe("d", allume: true, couleur: .rgb(255, 0, 0))]
        #expect(CouleursScene.relever(membres: ["c", "a", "b", "d"], elements: elements) == [bleu, rouge])
    }

    @Test("une lampe qui ne dit pas sa couleur compte pour le blanc chaud par défaut")
    func parDefaut() {
        let r = CouleursScene.relever(membres: ["a"], elements: [lampe("a", allume: true, couleur: nil)])
        #expect(r == [CouleursScene.couleurRGB(LampeCouleur.depuisKelvin(LampeCouleur.kelvinParDefaut))])
    }

    @Test("aucun membre dans la réponse : rien n'est connu (nil) ; des membres tous éteints : la scène éteint ([])")
    func inconnuOuEteint() {
        let elements = [lampe("a", allume: false, couleur: .rgb(1, 2, 3)), lampe("b", allume: true, niveau: 0, couleur: .rgb(1, 2, 3))]
        #expect(CouleursScene.relever(membres: ["zzz"], elements: elements) == nil)
        #expect(CouleursScene.relever(membres: [], elements: elements) == nil)
        #expect(CouleursScene.relever(membres: ["a", "b"], elements: elements) == [])
    }

    @Test("un membre qui n'est pas une lampe est sans effet")
    func membreNonLampe() {
        let prise = ElementRiche(id: "p", libelle: "Prise", piece: nil, genre: .interrupteur(allume: true))
        #expect(CouleursScene.relever(membres: ["p"], elements: [prise]) == nil)
    }

    @Test("six couleurs au plus")
    func plafond() {
        let lampes = (0..<9).map { lampe("l\($0)", allume: true, couleur: .rgb($0 * 20, 0, 0)) }
        #expect(CouleursScene.relever(membres: lampes.map(\.id), elements: lampes)?.count == RichePlugin.maxCouleurs)
    }

    @Test("la maille 3 × 3 : neuf teintes pour une seule couleur ou plusieurs, vide sans couleur")
    func maille() {
        #expect(CouleursScene.maille([]).isEmpty)
        let seule = CouleursScene.maille([TeinteLampe(rouge: 0.5, vert: 0.2, bleu: 0.1)])
        #expect(seule.count == 9)
        #expect(seule[2] == TeinteLampe(rouge: 0.5, vert: 0.2, bleu: 0.1), "la teinte elle-même au coin haut droit")
        #expect(CouleursScene.luminance(seule[0]) > CouleursScene.luminance(seule[8]), "éclaircie en haut à gauche, assombrie en bas à droite")
        let deux = CouleursScene.maille([TeinteLampe(rouge: 1, vert: 0, bleu: 0), TeinteLampe(rouge: 0, vert: 0, bleu: 1)])
        #expect(deux.count == 9)
        #expect(Set(deux.map { "\($0.rouge)\($0.bleu)" }).count == 2)
    }

    @Test("le texte se lit en sombre sur une maille claire, en clair sur une maille sombre")
    func contraste() {
        let jaune = CouleursScene.maille([TeinteLampe(rouge: 1, vert: 0.95, bleu: 0.4)])
        let nuit = CouleursScene.maille([TeinteLampe(rouge: 0.1, vert: 0.1, bleu: 0.4)])
        #expect(CouleursScene.texteSombre(sur: jaune))
        #expect(!CouleursScene.texteSombre(sur: nuit))
        #expect(!CouleursScene.texteSombre(sur: []))
        #expect(CouleursScene.lueur([TeinteLampe(rouge: 0, vert: 0, bleu: 0.4), TeinteLampe(rouge: 1, vert: 1, bleu: 0)])
                == TeinteLampe(rouge: 1, vert: 1, bleu: 0))
        #expect(CouleursScene.lueur([]) == nil)
    }

    // MARK: La mémoire sur disque

    private func dossierTemporaire() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("couleurs-scenes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    @Test("la mémoire se relit à l'identique, par exemplaire, sans toucher aux autres")
    func memoire() throws {
        let d = try dossierTemporaire()
        defer { try? FileManager.default.removeItem(at: d) }
        let magasin = MagasinCouleursScenes(fichier: d.appendingPathComponent("couleurs-scenes.json"))
        #expect(magasin.lire(instance: "ha#salon").isEmpty, "fichier absent : vide")
        #expect(magasin.ecrire(instance: "ha#salon", ["ambiances": ["film": [rouge, bleu]]]))
        #expect(magasin.ecrire(instance: "ha#cave", ["scenes": ["nuit": [bleu]]]))
        #expect(magasin.lire(instance: "ha#salon") == ["ambiances": ["film": [rouge, bleu]]])
        #expect(magasin.lire(instance: "ha#cave") == ["scenes": ["nuit": [bleu]]])
        #expect(magasin.lire(instance: "ha#autre").isEmpty)
    }

    @Test("un fichier illisible ou d'une autre version donne une mémoire vide, sans rien casser")
    func fichierIllisible() throws {
        let d = try dossierTemporaire()
        defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("couleurs-scenes.json")
        try Data("pas du json".utf8).write(to: f)
        let magasin = MagasinCouleursScenes(fichier: f)
        #expect(magasin.lire(instance: "ha#salon").isEmpty)
        try Data(#"{"version":99,"instances":{"ha#salon":{"a":{"b":[[1,2,3]]}}}}"#.utf8).write(to: f)
        #expect(magasin.lire(instance: "ha#salon").isEmpty)
        // Écrire par-dessus un fichier illisible repart d'un fichier sain.
        #expect(magasin.ecrire(instance: "ha#salon", ["a": ["b": [rouge]]]))
        #expect(magasin.lire(instance: "ha#salon") == ["a": ["b": [rouge]]])
    }

    @Test("une couleur qui n'est pas un triplet d'entiers de 0 à 255 est laissée de côté")
    func lectureTolerante() {
        let triplets: [[Any]] = [[255, 0, 0], [1, 2], [256, 0, 0], ["a", 0, 0], [0, -1, 0], [0, 0, 255]]
        let brut: [String: Any] = ["scene": ["film": triplets]]
        #expect(MagasinCouleursScenes.lireInstance(brut) == ["scene": ["film": [rouge, bleu]]])
    }
}
