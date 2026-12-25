import Foundation
import MonitorEngine

/// Ce que Réglages › Musique dit, calculé à part de la vue pour être testé sans écran (V1 §1.5, M3).
///
/// Une ligne d'état pour le réglage en service, et, quand une source FORCÉE ne répond pas, la proposition de passer à
/// l'autre : la même phrase que le mur (`PhraseSourceMusique`), jamais une seconde formulation qui dériverait. En
/// Automatique, rien à proposer : le mur prend déjà ce qui marche ; la ligne dit ce qu'il peut montrer.
struct MusiquePlan: Equatable {
    /// La ligne d'état du réglage en service.
    let etat: String
    let enPanne: Bool
    /// Le réglage proposé en un geste quand une source forcée est en panne ; nil sinon.
    let proposition: ChoixSourceMusique?

    /// « Ce qui joue sur le Mac » peut-il marcher ? Non quand l'adaptateur n'est pas livré, ou quand la sonde (ou le flux)
    /// l'a vu en panne sur ce Mac. Alors le réglage ne PROPOSE pas « Le Mac seulement » (M3 : jamais une source qui ne peut
    /// pas marcher), et Automatique dit qu'il montre Spotify seulement.
    static func macPossible(adaptateurLivre: Bool, santeMac: SanteSource) -> Bool {
        adaptateurLivre && !santeMac.estIndisponible
    }

    /// Pourquoi le Mac ne peut pas marcher, en quelques mots ; nil quand il le peut.
    static func raisonMac(adaptateurLivre: Bool, santeMac: SanteSource, macOS: String) -> String? {
        if !adaptateurLivre { return L("non livrée dans cette version de l'app") }
        if santeMac.estIndisponible { return L("en panne sous macOS \(macOS)") }
        return nil
    }

    /// - Parameters:
    ///   - sante: la santé de chaque source, telle que la dernière lecture du mur l'a vue (`EtatMusique`).
    ///   - adaptateurLivre: l'adaptateur de « ce qui joue sur le Mac » est-il dans l'application ?
    ///   - nom: le nom du plugin quand la source forcée en est un (sa phrase d'échec le dit).
    static func calculer(choix: ChoixSourceMusique, sante: (IdentifiantSource) -> SanteSource, adaptateurLivre: Bool,
                         macOS: String, nom: String? = nil) -> MusiquePlan {
        let santeMac = adaptateurLivre ? sante(.macSysteme) : .indisponible(.adaptateurAbsent)
        let macOK = macPossible(adaptateurLivre: adaptateurLivre, santeMac: santeMac)
        guard let choisie = choix.forcee else {
            let spotifyMuet = sante(.spotify).estIndisponible
            let raison = raisonMac(adaptateurLivre: adaptateurLivre, santeMac: santeMac, macOS: macOS) ?? ""
            let etat = switch (spotifyMuet, macOK) {
            case (false, true): L("Fonctionne. Le mur montre ce qui joue : Spotify quand il joue, sinon ce que le Mac annonce.")
            case (false, false): L("Le mur montre Spotify seulement : « ce qui joue sur le Mac » est \(raison).")
            case (true, true): L("Spotify ne répond plus : le mur montre ce qui joue sur le Mac en attendant.")
            case (true, false): L("Spotify ne répond plus, et « ce qui joue sur le Mac » est \(raison).")
            }
            return MusiquePlan(etat: etat, enPanne: spotifyMuet || !macOK, proposition: nil)
        }
        let s = choisie == .macSysteme ? santeMac : sante(choisie)
        let enPanne = s.estIndisponible
        var proposition: ChoixSourceMusique? = enPanne ? .forcee(choisie.autre) : nil
        // L'autre est le Mac et il ne peut pas marcher : rien à proposer plutôt qu'une source morte.
        if proposition == .macSysteme, !macOK { proposition = nil }
        return MusiquePlan(etat: PhraseSourceMusique.etat(source: choisie, sante: s, macOS: macOS, nom: nom),
                           enPanne: enPanne, proposition: proposition)
    }
}
