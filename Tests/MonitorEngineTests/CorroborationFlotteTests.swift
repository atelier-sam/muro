// CorroborationFlotteTests.swift
//
// Une alerte ne doit partir que si les CONTENEURS vont mal — pas si les sondes
// du Mac échouent. L'ancre TCP ne prouve que la pile réseau de l'hôte : mesuré
// le 2026-09-15, le serveur acceptait une connexion sur le port 22 en une
// milliseconde pendant que 29 checks HTTP sur 39 expiraient, avec ZÉRO
// conteneur en panne. La personne recevait les 29 alertes.
//
// Règle de sûreté que ces cas verrouillent : une corroboration ABSENTE ou
// incertaine laisse toujours passer l'alerte. Seule une corroboration POSITIVE
// — la flotte est intacte — peut faire taire.

import Testing
import Foundation
@testable import MonitorEngine

private func flotte(_ enMarche: Int, redemarrage: Int = 0) -> Checks.FlotteDocker {
    Checks.FlotteDocker(enMarche: enMarche, enRedemarrage: redemarrage)
}

@Suite("Corroboration par la flotte Docker")
struct CorroborationFlotteTests {

    /// MUTATION NOMMÉE : faire renvoyer `true` inconditionnellement à
    /// `doitAlerter` DOIT faire rougir ce cas. C'est le harcèlement mesuré.
    @Test("flotte intacte pendant des checks KO : PAS d'alerte")
    func flotteIntacteNAlertePas() {
        // 154 conteneurs tournent, référence 154, aucun en redémarrage :
        // les services vont bien, ce sont les sondes qui échouent.
        #expect(Backend.doitAlerter(flotte: flotte(154), flotteSaineConnue: 154) == false)
        // Tolérance de 10 % : 140/154 reste « intact ».
        #expect(Backend.doitAlerter(flotte: flotte(140), flotteSaineConnue: 154) == false)
    }

    /// SÛRETÉ : ne jamais se taire sur une mesure absente.
    @Test("corroboration impossible : on alerte quand même")
    func corroborationAbsenteAlerteQuandMeme() {
        #expect(Backend.doitAlerter(flotte: nil, flotteSaineConnue: 154) == true)
    }

    /// SÛRETÉ : sans référence, aucune conclusion possible.
    @Test("aucune référence connue : on alerte")
    func sansReferenceOnAlerte() {
        #expect(Backend.doitAlerter(flotte: flotte(154), flotteSaineConnue: 0) == true)
    }

    /// Un conteneur qui redémarre en boucle est une VRAIE panne, même si le
    /// compte global paraît bon — c'est le cas `ai-platform-api` du 05/09.
    @Test("un seul conteneur en redémarrage suffit à alerter")
    func redemarrageEnBoucleAlerte() {
        #expect(Backend.doitAlerter(flotte: flotte(153, redemarrage: 1),
                                    flotteSaineConnue: 154) == true)
    }

    /// La flotte s'est réellement effondrée → alerte légitime.
    @Test("flotte effondrée : on alerte")
    func flotteEffondreeAlerte() {
        #expect(Backend.doitAlerter(flotte: flotte(12), flotteSaineConnue: 154) == true)
        // Juste sous la tolérance de 90 %.
        #expect(Backend.doitAlerter(flotte: flotte(138), flotteSaineConnue: 154) == true)
    }
}
