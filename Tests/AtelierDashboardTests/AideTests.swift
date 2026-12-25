import XCTest
@testable import MonitorEngine
@testable import AtelierDashboard

/// Réglages › Aide : ce qui part ne nomme rien de la personne, et aucun essai n'ouvre d'e-mail, de lien ou de presse-papiers.
@MainActor final class AideTests: XCTestCase {
    private let produit = AideProduit(contact: URL(string: "mailto:aide@exemple.test")!,
                                      question: URL(string: "https://exemple.test/q")!,
                                      idee: URL(string: "https://exemple.test/i")!,
                                      guide: URL(string: "https://exemple.test/g")!)

    private var contexte = ContexteProbleme(version: "1.0.0", langue: "en français", mac: "Mac mini M4", macos: "27.2",
                                            ecran: CGSize(width: 1280, height: 720))

    /// L'app de l'atelier ne déclare pas d'éditeur public : pas de section.
    func testLAppPriveeNAPasLaSection() {
        XCTAssertNil(ProduitDashboard.aide)
        XCTAssertFalse(SectionReglages.allCases.contains(.aide))
        XCTAssertFalse(SectionReglages.groupes.flatMap(\.sections).contains(.aide))
    }

    func testAideEstLaDerniereDuGroupeLeMac() {
        XCTAssertEqual(SectionReglages.groupes(vendu: true, aide: true).last?.sections,
                       [.notifications, .avance, .licence, .aide])
        XCTAssertEqual(SectionReglages.sections(vendu: false, aide: true).last, .aide)
    }

    func testUnPluginPersonnelNEstJamaisNomme() throws {
        let banc = try BancPlugins.creer()
        defer { banc.nettoyer() }
        try banc.installer("catalogue", nom: "Flux public")
        // Une marque écrite à la main ne rend pas un plugin public.
        try banc.installer("perso", nom: "Portail de Camille Durand")
        let origine = OrigineCatalogue(version: "1.0.0", sha256: "ab", source: "exemple/flux", auteur: "exemple", commit: "ab")
        try JSONEncoder().encode(origine).write(to: banc.dossier("perso").appending(path: InstallationCatalogue.marque))
        let groupes = ["catalogue", "perso"].map { id in
            let dossier = banc.dossier(id)
            let decouvert = PluginDecouvert(id: id, dossier: dossier,
                                            lecture: DecouvertePlugins.lireManifeste(dossier: dossier, id: id))
            return [EntreePlugin(decouvert: decouvert, approbation: .approuve,
                                 provenance: id == "catalogue" ? .venue(version: "1.0.0", auteur: "exemple", source: "https://exemple.invalid/flux") : nil)]
        }

        let texte = ContexteProbleme.lire(groupes: groupes).texte(message: "", produit: "Muro")

        XCTAssertTrue(texte.contains("Flux public 1.0.0, et 1 à toi"), texte)
        XCTAssertFalse(texte.contains("Camille"), texte)
        XCTAssertFalse(texte.contains("perso"), texte)
    }

    /// La phrase d'une source en panne peut contenir une adresse : le rapport ne dit que la phrase de la liste fermée.
    func testLeTexteDUneErreurNEntrePasDansLeRapport() {
        let modele = AppModel()
        modele.pannesDuMur = PannesDuMur()
        modele.etatMusique = EtatMusique()
        modele.etatMusique.noter(.indisponible(.illisible), de: modele.sourceMusique)
        modele.publier {
            $0.now.sourceEnPanne = true
            $0.now.artist = "Erreur sur http://maison.exemple.test:8123 (camille@exemple.test)"
        }
        modele.noterPannes()
        var c = contexte
        c.pannes = modele.pannesDuMur.liste

        let texte = c.texte(message: "", produit: "Muro")

        XCTAssertTrue(texte.contains("réponse illisible"), texte)
        XCTAssertFalse(texte.contains("maison.exemple"), texte)
        XCTAssertFalse(texte.contains("camille@"), texte)
    }

    func testLesMotifsDUnAgendaEtDUneMeteo() {
        let pannes = ReleveDesPannes.relever(musique: .saine, meteoRatee: true, calendrier: .aAutoriser, agenda: .indisponible)
        XCTAssertEqual(pannes, [PanneCarte(carte: .weather, motif: .pasDeReponse), PanneCarte(carte: .rdv, motif: .accesRefuse)])
    }

    func testLeTexteCommenceParLeMessageEtDitQuandIlEstVide() {
        XCTAssertTrue(contexte.texte(message: "  \n", produit: "Muro").hasPrefix("(rien écrit)\n"))
        XCTAssertTrue(contexte.texte(message: "\nLa météo est vide.", produit: "Muro").hasPrefix("La météo est vide.\n"))
    }

    func testLeNomDuMac() {
        XCTAssertEqual(ContexteProbleme.nomDuMac(produit: "Mac mini (2024)", puce: "Apple M4", modele: "Mac16,11"), "Mac mini M4")
        XCTAssertEqual(ContexteProbleme.nomDuMac(produit: nil, puce: nil, modele: "Macmini8,1"), "Macmini8,1")
    }

    func testSansCompteEmailLeTexteEstCopieEtLAdresseDite() {
        var copies: [String] = []
        let modele = modele(email: false, copier: { copies.append($0) })

        modele.ecrire()

        XCTAssertEqual(copies, [modele.texte])
        XCTAssertEqual(modele.retourRapport, "Copié. Envoie-le à aide@exemple.test.")
    }

    func testAvecUnCompteLEmailPorteLeTexteMontre() {
        var envois: [[String]] = []
        let modele = modele(email: true, ecrit: { envois.append($0) })
        modele.message = "La météo est vide."

        modele.ecrire()
        modele.ecrireLicence()

        XCTAssertEqual(envois.count, 2)
        XCTAssertEqual(envois[0][0], "aide@exemple.test")
        XCTAssertTrue(envois[0][1].hasSuffix("1.0.0 : un problème"), envois[0][1])
        XCTAssertEqual(envois[0][2], modele.texte)
        XCTAssertTrue(envois[1][1].hasSuffix(" : ma licence"), envois[1][1])
        XCTAssertEqual(envois[1][2], "")
        XCTAssertNil(modele.retourRapport)
    }

    private func modele(email: Bool, ecrit: @escaping @MainActor ([String]) -> Void = { _ in },
                        copier: @escaping @MainActor (String) -> Void = { _ in }) -> ModeleAide {
        let c = contexte
        let gestes = GestesAide(ecrireEmail: { ecrit([$0, $1, $2]); return email }, copier: copier, ouvrir: { _ in })
        return ModeleAide(produit: produit, vendu: true, gestes: gestes, lire: { _ in c })
    }
}
