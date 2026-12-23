// IdentiteProduitTests.swift
//
// P4 : l'identité du produit, vue du MOTEUR seul (ces épreuves ne lient aucun exécutable : aucun produit n'a déclaré la
// sienne). Sans produit, rien ne doit aller chez l'atelier : tout est sous le dossier temporaire. L'identité de l'atelier,
// elle, est vérifiée par les épreuves du cœur, qui lient l'exécutable privé (`IdentiteDuProduitTests`).

import Foundation
import Testing
@testable import MonitorEngine

@Suite("Identité du produit : sans produit, rien chez personne ; une identité standard suit les dossiers de macOS")
struct IdentiteProduitTests {

    @Test("sans produit déclaré : l'identité jetable, tous ses dossiers sous le dossier temporaire")
    func sansProduit() {
        let i = IdentiteProduit.courante
        #expect(i == IdentiteProduit.sansProduit)
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).standardizedFileURL.path
        for d in [i.dossierEtat, i.dossierSupport, i.dossierJournaux, i.dossierCaches] {
            #expect(d.standardizedFileURL.path.hasPrefix(tmp), "\(d.path) hors du dossier temporaire")
        }
        #expect(!i.identifiantPaquet.contains("atelier"))
        #expect(StatePersistence.stateURL.deletingLastPathComponent() == i.dossierEtat)
    }

    @Test("une identité standard : Application Support, Logs, Caches ; l'état dans Application Support s'il n'est pas dit")
    func standard() {
        let i = IdentiteProduit.standard(nomCourt: "Essai", nomAffiche: "Essai affiché", identifiantPaquet: "fr.exemple.essai",
                                         agentHTTP: "Essai", icone: nil, home: URL(fileURLWithPath: "/Users/exemple/x"))
        #expect(i.dossierSupport.path == "/Users/exemple/x/Library/Application Support/Essai")
        #expect(i.dossierEtat == i.dossierSupport)
        #expect(i.dossierJournaux.path == "/Users/exemple/x/Library/Logs/Essai")
        #expect(i.dossierCaches.path == "/Users/exemple/x/Library/Caches/fr.exemple.essai")
        #expect(i.agentSondes == "Essai-watchdog/1.0 (swift)")
        // Sans prénom, le mur salue sans nom ; un prénom vide compte comme aucun.
        #expect(i.prenom == nil && i.salut == "Bonjour")
        #expect(IdentiteProduit.sansProduit.salut == "Bonjour")
        let nomme = IdentiteProduit.standard(nomCourt: "Essai", nomAffiche: "Essai", identifiantPaquet: "fr.exemple.essai",
                                             agentHTTP: "Essai", icone: nil, prenom: "Zoé", home: URL(fileURLWithPath: "/Users/exemple/x"))
        #expect(nomme.salut == "Bonjour Zoé")
        #expect(IdentiteProduit.standard(nomCourt: "E", nomAffiche: "E", identifiantPaquet: "e", agentHTTP: "E", icone: nil,
                                         prenom: "").salut == "Bonjour")
        #expect(i.lignesPourLeScript == ["NOM_COURT=Essai", "NOM_AFFICHE=Essai affiché", "IDENTIFIANT=fr.exemple.essai", "ICONE="])
    }

    @Test("l'impression pour le script : seulement sur son argument, jamais en premier mot (le nom du binaire)")
    func impression() {
        #expect(IdentiteProduit.imprimerSiDemande(["Muro"]) == nil)
        #expect(IdentiteProduit.imprimerSiDemande(["--identite-produit"]) == nil, "argv[0] n'est pas un argument")
        let ligne = IdentiteProduit(nomCourt: "a", nomAffiche: "b\nc", identifiantPaquet: "d", dossierEtat: URL(fileURLWithPath: "/"),
                                    dossierSupport: URL(fileURLWithPath: "/"), dossierJournaux: URL(fileURLWithPath: "/"),
                                    dossierCaches: URL(fileURLWithPath: "/"), agentHTTP: "", agentSondes: "", icone: nil)
        #expect(ligne.lignesPourLeScript[1] == "NOM_AFFICHE=b c", "une valeur ne casse jamais une ligne du script")
    }
}
