// FraicheurPlugin.swift
//
// Un plugin « vert » doit avoir RÉPONDU récemment. Un fichier statique ne peut pas signaler sa propre mort
// (leçon des sondes ops du Dashboard) : le programme qui l'écrit tombe, le fichier reste, et montrerait « tout
// va bien » indéfiniment. La fraîcheur se mesure donc sur `generated_at_epoch`, écrit par le plugin à chaque
// réponse, contre l'heure de CE Mac.
//
//  - frais    : réponse d'au plus 3 × `relecture_s` (deux lectures ratées sont tolérées) ;
//  - périmé   : plus vieille — « muet depuis X », jamais vert ;
//  - horloge en avance : `generated_at_epoch` dans le futur au-delà de la tolérance. Sans cette règle, un
//    fichier écrit une fois avec une date lointaine resterait « frais » pour toujours ;
//  - jamais répondu : aucune réponse valable depuis le lancement.
//
// Pure : l'heure est un argument.

import Foundation

public enum EtatFraicheur: Equatable, Sendable {
    case frais(ageSecondes: Int)
    case perime(ageSecondes: Int)
    case horlogeEnAvance(ecartSecondes: Int)
    case jamaisRepondu

    public var estFrais: Bool {
        if case .frais = self { true } else { false }
    }
}

public enum FraicheurPlugin {
    /// Nombre de relectures sans réponse fraîche avant « muet ».
    public static let relecturesTolerees = 3
    /// Avance d'horloge tolérée entre le plugin et ce Mac (secondes) : deux horloges ne sont jamais accordées.
    public static let toleranceAvance = 120

    /// Âge maximal d'une réponse fraîche.
    public static func seuil(relectureSecondes: Int) -> Int { relecturesTolerees * max(relectureSecondes, 1) }

    public static func evaluer(generatedAtEpoch: Int?, relectureSecondes: Int, maintenant: Int) -> EtatFraicheur {
        evaluer(generatedAtEpoch: generatedAtEpoch, seuilSecondes: seuil(relectureSecondes: relectureSecondes), maintenant: maintenant)
    }

    /// Même règle avec un seuil donné directement (le check `json` porte son `max_age_seconds`).
    public static func evaluer(generatedAtEpoch: Int?, seuilSecondes: Int, maintenant: Int) -> EtatFraicheur {
        guard let g = generatedAtEpoch else { return .jamaisRepondu }
        let age = maintenant - g
        if age < -toleranceAvance { return .horlogeEnAvance(ecartSecondes: -age) }
        let borne = max(age, 0)
        return borne <= seuilSecondes ? .frais(ageSecondes: borne) : .perime(ageSecondes: borne)
    }

    /// Le statut qu'on AFFICHE : celui du plugin tant que sa réponse est fraîche, sinon `unknown` — jamais
    /// `ok`, jamais `warn` hérité d'une réponse d'hier.
    public static func statutAffiche(reponse: StatutPlugin?, fraicheur: EtatFraicheur) -> StatutPlugin {
        guard fraicheur.estFrais, let reponse else { return .unknown }
        return reponse
    }

    /// « il y a 4 min », « il y a 2 h », « il y a 3 j » — toujours un nombre entier d'une seule unité.
    public static func dureeEnPhrase(_ secondes: Int) -> String {
        let s = max(secondes, 0)
        if s < 90 { return "\(s) s" }
        if s < 90 * 60 { return "\(Int((Double(s) / 60).rounded())) min" }
        if s < 36 * 3600 { return "\(Int((Double(s) / 3600).rounded())) h" }
        return "\(Int((Double(s) / 86400).rounded())) j"
    }

    /// La phrase de l'état muet, ou `nil` si le plugin est frais.
    public static func phrase(_ etat: EtatFraicheur) -> String? {
        switch etat {
        case .frais: nil
        case .perime(let age): "Muet depuis \(dureeEnPhrase(age))"
        case .horlogeEnAvance(let ecart): "L'horloge du plugin avance de \(dureeEnPhrase(ecart))"
        case .jamaisRepondu: "N'a pas encore répondu"
        }
    }
}
