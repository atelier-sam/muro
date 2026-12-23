import XCTest
import CoreLocation
import Foundation
@testable import AtelierDashboard

// Le lieu de la météo, suggestions pendant la frappe et « Utiliser ma position » (retour du 1/12).
//  - La règle des suggestions est PURE (`SuggestionsLieu`) : jeton de frappe, réponse périmée jetée, clavier, phrases.
//  - Le pilote (`RechercheLieuModele`) n'ajoute que l'attente et le réseau, ici un DOUBLE (aucune socket).
//  - La position passe par une PORTE : un double ici ; CoreLocation, CLGeocoder et le réseau ne sont JAMAIS appelés.

// MARK: - Doubles

private func lieuTrouve(_ nom: String, _ i: Int, precision: String = "Lozère, France") -> GeocodageMeteo.LieuTrouve {
    .init(id: "\(nom)-\(i)", lieu: LieuMeteo(nom: nom, latitude: 44 + Double(i) / 10, longitude: 3, fuseau: "Europe/Paris"),
          precision: precision)
}

private let troisLieux: [GeocodageMeteo.LieuTrouve] = (0..<3).map { lieuTrouve("Saint-Martin", $0) }

/// Une réponse d'Open-Meteo pour le nom cherché, au format documenté.
private func corps(_ nom: String) -> Data {
    Data(#"{"results":[{"id":1,"name":"\#(nom)","latitude":45.75,"longitude":4.85,"timezone":"Europe/Paris","country":"France"}]}"#.utf8)
}

/// La porte de position, en double : elle rend ce qu'on lui dit, et peut rester suspendue (« en cours ») jusqu'à `relacher`.
@MainActor
final class PositionFictive: FournisseurPosition {
    var issue: IssuePosition
    private(set) var appels = 0
    private let bloquer: Bool
    private var attente: CheckedContinuation<Void, Never>?

    init(_ issue: IssuePosition, bloquer: Bool = false) { self.issue = issue; self.bloquer = bloquer }

    func positionUnique() async -> IssuePosition {
        appels += 1
        if bloquer { await withCheckedContinuation { attente = $0 } }
        return issue
    }

    func relacher() { attente?.resume(); attente = nil }
}

/// Ce que `PositionLieuModele.demander` a passé à l'appelant (une boîte de l'acteur principal, comme les réglages qu'il écrit).
@MainActor
private final class Choix { var lieu: LieuMeteo? }

final class SuggestionsLieuTests: XCTestCase {

    // MARK: La règle pure

    func testRienSousDeuxCaracteresAucuneDemande() {
        var s = SuggestionsLieu()
        XCTAssertNil(s.saisir("L"))
        XCTAssertEqual(s.etat, .tropCourt)
        XCTAssertEqual(s.phrase, "Encore une lettre : la recherche commence à 2 caractères.")
        XCTAssertNil(s.saisir("   "))
        XCTAssertEqual(s.etat, .repos)
        XCTAssertNil(s.phrase)
    }

    /// La règle principale : une réponse d'une frappe dépassée ne remplace JAMAIS la liste.
    func testUneReponsePerimeeEstJetee() throws {
        var s = SuggestionsLieu()
        let lyo = try XCTUnwrap(s.saisir("Lyo"))
        let lyon = try XCTUnwrap(s.saisir("Lyon"))
        XCTAssertNotEqual(lyo.jeton, lyon.jeton)
        XCTAssertFalse(s.recevoir(.lieux(troisLieux), pour: lyo), "la réponse de « Lyo » arrive après la frappe de « Lyon »")
        XCTAssertEqual(s.etat, .enCours("Lyon"), "la liste n'a pas bougé")
        XCTAssertFalse(s.recevoir(.echec("panne"), pour: lyo), "un échec périmé ne se dit pas non plus")
        XCTAssertEqual(s.etat, .enCours("Lyon"))
        XCTAssertTrue(s.recevoir(.lieux(troisLieux), pour: lyon))
        XCTAssertEqual(s.lieux, troisLieux)
    }

    /// Le cas que la comparaison des textes laissait passer (P3) : la frappe revient au même texte.
    func testUnRetourAuMemeTexteNeRendPasValableLAncienneReponse() throws {
        var s = SuggestionsLieu()
        let premier = try XCTUnwrap(s.saisir("Lyo"))
        _ = s.saisir("Lyon")
        let dernier = try XCTUnwrap(s.saisir("Lyo"))
        XCTAssertEqual(premier.texte, dernier.texte)
        XCTAssertFalse(s.recevoir(.aucun, pour: premier))
        XCTAssertEqual(s.etat, .enCours("Lyo"))
        XCTAssertTrue(s.recevoir(.aucun, pour: dernier))
    }

    func testEffacerJetteLaReponseEnVol() throws {
        var s = SuggestionsLieu()
        let d = try XCTUnwrap(s.saisir("Lyon"))
        s.effacer()
        XCTAssertFalse(s.recevoir(.lieux(troisLieux), pour: d))
        XCTAssertEqual(s.etat, .repos)
        XCTAssertTrue(s.lieux.isEmpty)
    }

    func testAucunLieuSeulementSurUneVraieReponseVideEtLaPanneEnPhrase() throws {
        var s = SuggestionsLieu()
        let d = try XCTUnwrap(s.saisir("Zzzqx"))
        s.recevoir(.aucun, pour: d)
        XCTAssertEqual(s.phrase, "Aucun lieu ne s'appelle « Zzzqx ».")
        XCTAssertFalse(s.phraseEstUnEchec)

        let e = try XCTUnwrap(s.saisir("Lyon"))
        XCTAssertEqual(s.phrase, "Recherche de « Lyon »…")
        s.recevoir(.echec("Pas de réseau : la recherche reprendra quand le Mac sera en ligne."), pour: e)
        XCTAssertEqual(s.phrase, "Pas de réseau : la recherche reprendra quand le Mac sera en ligne.")
        XCTAssertTrue(s.phraseEstUnEchec)
        XCTAssertTrue(s.lieux.isEmpty, "jamais une liste vide muette : la phrase dit la panne")
    }

    func testSixLieuxAuPlus() throws {
        XCTAssertEqual(GeocodageMeteo.nombreMaximal, 6)
        var s = SuggestionsLieu()
        let d = try XCTUnwrap(s.saisir("Saint"))
        s.recevoir(.lieux((0..<9).map { lieuTrouve("Saint", $0) }), pour: d)
        XCTAssertEqual(s.lieux.count, 6)
        let url = try XCTUnwrap(GeocodageMeteo.requete("Saint")?.url)
        let q = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(q.queryItems?.first { $0.name == "count" }?.value, "6", "le service n'en envoie pas plus")
    }

    func testLeClavierDesigneChoisitEtFerme() throws {
        var s = SuggestionsLieu()
        XCTAssertEqual(s.touche(.bas), .ignore, "sans liste, ↓ reste au champ")
        XCTAssertEqual(s.touche(.echap), .ignore, "sans liste, Échap reste au système")
        let d = try XCTUnwrap(s.saisir("Saint-Martin"))
        XCTAssertEqual(s.touche(.entree), .ignore, "Entrée pendant la recherche ne choisit rien")
        s.recevoir(.lieux(troisLieux), pour: d)

        XCTAssertNil(s.designee)
        XCTAssertEqual(s.ligneDEntree, 0, "sans désignation, Entrée prend la première (le bouton plein)")
        XCTAssertEqual(s.touche(.bas), .gere); XCTAssertEqual(s.designee, 0)
        XCTAssertEqual(s.touche(.bas), .gere); XCTAssertEqual(s.designee, 1)
        XCTAssertEqual(s.touche(.bas), .gere); XCTAssertEqual(s.touche(.bas), .gere)
        XCTAssertEqual(s.designee, 2, "↓ s'arrête à la dernière ligne")
        XCTAssertEqual(s.touche(.haut), .gere); XCTAssertEqual(s.designee, 1)
        XCTAssertEqual(s.ligneDEntree, 1)
        XCTAssertEqual(s.touche(.entree), .choisi(troisLieux[1].lieu))

        XCTAssertEqual(s.touche(.echap), .gere)
        XCTAssertTrue(s.lieux.isEmpty, "Échap ferme la liste")
        XCTAssertEqual(s.saisie, "Saint-Martin", "le texte reste")
        XCTAssertEqual(s.phrase, "3 lieux trouvés : ↓ pour revoir la liste.")
        XCTAssertEqual(s.touche(.entree), .ignore, "liste fermée : Entrée ne choisit rien d'invisible")
        XCTAssertEqual(s.touche(.echap), .ignore, "liste déjà fermée : Échap revient au système")
        XCTAssertEqual(s.touche(.bas), .gere)
        XCTAssertEqual(s.lieux, troisLieux, "↓ rouvre la liste")
        XCTAssertEqual(s.designee, 0)
    }

    func testHautSansDesignationPartDeLaDerniere() throws {
        var s = SuggestionsLieu()
        let d = try XCTUnwrap(s.saisir("Saint-Martin"))
        s.recevoir(.lieux(troisLieux), pour: d)
        XCTAssertEqual(s.touche(.haut), .gere)
        XCTAssertEqual(s.designee, 2)
        _ = s.touche(.haut); _ = s.touche(.haut); _ = s.touche(.haut)
        XCTAssertEqual(s.designee, 0, "↑ s'arrête à la première")
    }

    func testUneFrappeEffaceLaDesignation() throws {
        var s = SuggestionsLieu()
        let d = try XCTUnwrap(s.saisir("Saint-Martin"))
        s.recevoir(.lieux(troisLieux), pour: d)
        _ = s.touche(.bas); _ = s.touche(.bas)
        _ = s.saisir("Saint-Marti")
        XCTAssertNil(s.designee)
        XCTAssertTrue(s.lieux.isEmpty, "pendant la nouvelle recherche, l'ancienne liste n'est plus celle du champ")
    }

    // MARK: Le pilote (attente et réseau en double)

    @MainActor
    func testLAttenteParDefautEst300ms() {
        XCTAssertEqual(RechercheLieuModele.attenteParDefaut, .milliseconds(300))
    }

    /// Bout à bout : la réponse de « Lyo » arrive APRÈS la frappe de « Lyon », pendant que « Lyon » est encore en vol, et le
    /// double ignore l'annulation (comme une requête déjà partie) : seul le jeton la jette.
    @MainActor
    func testUneReponseEnRetardNeRemplaceJamaisLaRechercheCourante() async throws {
        let lecteur: GeocodageMeteo.Lecteur = { req in
            let nom = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value ?? ""
            // Le sommeil n'est pas interrompu par l'annulation (`try?`) : la réponse part quand même.
            try? await Task.sleep(for: .milliseconds(nom == "Lyo" ? 80 : 400))
            return (corps(nom == "Lyo" ? "Lyonnais périmé" : "Lyon"),
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let r = RechercheLieuModele(geocodage: GeocodageMeteo(lire: lecteur), attente: .zero)
        r.saisir("Lyo")
        try await Task.sleep(for: .milliseconds(20))   // « Lyo » est en vol
        r.saisir("Lyon")
        try await Task.sleep(for: .milliseconds(200))  // la réponse de « Lyo » est arrivée
        XCTAssertEqual(r.etat, .enCours("Lyon"), "la réponse de « Lyo » a été jetée")
        await r.attendre()
        XCTAssertEqual(r.lieux.map(\.lieu.nom), ["Lyon"])
    }

    @MainActor
    func testLeClavierPasseParLePilote() async {
        let r = RechercheLieuModele(geocodage: GeocodageMeteo(lire: { req in
            (corps("Lyon"), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }), attente: .zero)
        r.saisir("Lyon")
        await r.attendre()
        XCTAssertEqual(r.touche(.bas), .gere)
        XCTAssertEqual(r.designee, 0)
        guard case .choisi(let l) = r.touche(.entree) else { return XCTFail("Entrée choisit") }
        XCTAssertEqual(l.nom, "Lyon")
    }

    // MARK: La position (porte en double)

    private let montreal = TimeZone(identifier: "America/Montreal")!

    func testLArrondiADeuxDecimales() {
        XCTAssertEqual(PositionMeteo.arrondir(44.51837), 44.52)
        XCTAssertEqual(PositionMeteo.arrondir(-3.5049), -3.5)
        XCTAssertEqual(PositionMeteo.arrondir(3.4962), 3.5, accuracy: 0.0001)
    }

    func testLeLieuDeLaPosition() throws {
        let l = try XCTUnwrap(PositionMeteo.lieu(ReperePosition(latitude: 45.89917, longitude: 6.12928, ville: "Annecy",
                                                                fuseau: "Europe/Paris"), fuseauDuMac: montreal))
        XCTAssertEqual(l, LieuMeteo(nom: "Annecy", latitude: 45.9, longitude: 6.13, fuseau: "Europe/Paris"))
    }

    func testSansNomMaPositionEtSansFuseauCeluiDuMac() throws {
        let l = try XCTUnwrap(PositionMeteo.lieu(ReperePosition(latitude: 45.5, longitude: -73.56, ville: "  ", fuseau: nil),
                                                 fuseauDuMac: montreal))
        XCTAssertEqual(l.nom, "Ma position")
        XCTAssertEqual(l.fuseau, "America/Montreal")
        let illisible = try XCTUnwrap(PositionMeteo.lieu(ReperePosition(latitude: 45.5, longitude: -73.56, ville: nil,
                                                                        fuseau: "Pas/UnFuseau"), fuseauDuMac: montreal))
        XCTAssertEqual(illisible.fuseau, "America/Montreal", "un fuseau inconnu du système retombe sur celui du Mac")
        XCTAssertNil(PositionMeteo.lieu(ReperePosition(latitude: 91, longitude: 0, ville: "X", fuseau: nil)))
    }

    @MainActor
    func testUnePositionTrouveeEstChoisieArrondieEtDite() async {
        let porte = PositionFictive(.trouvee(ReperePosition(latitude: 45.89917, longitude: 6.12928, ville: "Annecy", fuseau: nil)))
        let m = PositionLieuModele(fournisseur: porte, fuseauDuMac: montreal)
        let choisi = Choix()
        m.demander { choisi.lieu = $0 }
        XCTAssertEqual(m.etat, .enCours)
        XCTAssertEqual(m.phrase, "Recherche de la position du Mac…")
        await m.attendre()
        let attendu = LieuMeteo(nom: "Annecy", latitude: 45.9, longitude: 6.13, fuseau: "America/Montreal")
        XCTAssertEqual(choisi.lieu, attendu, "le lieu ARRONDI est passé à l'appelant (qui l'écrit dans les réglages)")
        XCTAssertEqual(m.etat, .trouvee(attendu))
        XCTAssertEqual(m.phrase, "Lieu pris de la position du Mac : Annecy.")
        XCTAssertFalse(m.phraseEstUnEchec)
        m.oublier()
        XCTAssertNil(m.phrase, "un lieu choisi par son nom efface la phrase")
    }

    @MainActor
    func testUnNomManquantSeDitSansEchec() async {
        let porte = PositionFictive(.trouvee(ReperePosition(latitude: 44.5, longitude: 3.5, ville: nil, fuseau: nil)))
        let m = PositionLieuModele(fournisseur: porte, fuseauDuMac: montreal)
        let choisi = Choix()
        m.demander { choisi.lieu = $0 }
        await m.attendre()
        XCTAssertEqual(choisi.lieu?.nom, "Ma position")
        XCTAssertEqual(m.phrase, "Lieu pris de la position du Mac (le nom de la ville n'a pas pu être lu).")
        XCTAssertFalse(m.phraseEstUnEchec)
    }

    @MainActor
    func testRefusServiceCoupeEtEchecSeDisentEnPhraseSansRienChoisir() async {
        let cas: [(IssuePosition, String)] = [
            (.refusee, "La localisation est refusée à l'app. Autorise-la dans Réglages Système › Confidentialité et sécurité › Service de localisation."),
            (.serviceCoupe, "Le service de localisation est coupé sur ce Mac. Active-le dans Réglages Système › Confidentialité et sécurité › Service de localisation."),
            (.echec("Pas de réseau : la position du Mac n'a pas pu être lue."), "Pas de réseau : la position du Mac n'a pas pu être lue."),
            (.trouvee(ReperePosition(latitude: 200, longitude: 0, ville: "X", fuseau: nil)),
             "La position lue n'a pas de sens (coordonnées hors limites)."),
        ]
        for (issue, phrase) in cas {
            let m = PositionLieuModele(fournisseur: PositionFictive(issue))
            m.demander { _ in XCTFail("rien n'est choisi sur \(issue)") }
            await m.attendre()
            XCTAssertEqual(m.phrase, phrase)
            XCTAssertTrue(m.phraseEstUnEchec, "\(issue)")
            XCTAssertFalse(m.occupe)
        }
    }

    @MainActor
    func testUneSeuleDemandeALaFois() async {
        let porte = PositionFictive(.refusee, bloquer: true)
        let m = PositionLieuModele(fournisseur: porte)
        m.demander { _ in }
        await Task.yield()
        m.demander { _ in }
        XCTAssertTrue(m.occupe)
        m.oublier()
        XCTAssertEqual(m.etat, .enCours, "une demande en cours continue de se dire")
        porte.relacher()
        await m.attendre()
        XCTAssertEqual(porte.appels, 1, "toucher deux fois ne lance pas deux demandes")
        XCTAssertEqual(m.etat, .refusee)
    }

    /// Les erreurs de CoreLocation en phrase (les valeurs `CLError` se construisent sans appeler le service).
    func testLesErreursDeCoreLocationEnPhrase() {
        XCTAssertEqual(PositionCoreLocation.issue(CLError(.denied)), .refusee)
        XCTAssertEqual(PositionCoreLocation.issue(CLError(.network)), .echec("Pas de réseau : la position du Mac n'a pas pu être lue."))
        XCTAssertEqual(PositionCoreLocation.issue(CLError(.locationUnknown)),
                       .echec("Le Mac n'a pas trouvé sa position (aucun réseau Wi-Fi alentour ?)."))
        XCTAssertEqual(PositionCoreLocation.issue(URLError(.badURL)), .echec("La position du Mac n'a pas pu être lue."))
    }
}
