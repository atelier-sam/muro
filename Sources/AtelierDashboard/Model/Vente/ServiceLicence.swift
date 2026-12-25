// ServiceLicence.swift
//
// Les trois demandes au service de vente. Tout ce qui n'est pas une réponse prévue par le contrat est `injoignable` : une panne
// ne retire jamais rien à la personne.

import Foundation

/// Un Mac qui occupe déjà une place de la clé.
struct MacActif: Equatable, Sendable {
    let nom: String
    let le: Date?
}

/// Toutes les places de la clé sont prises. Leur nombre est celui du service, jamais une constante d'ici.
struct ClePleine: Equatable, Sendable {
    let places: Int
    let macs: [MacActif]
}

enum ReponseActivation: Equatable, Sendable {
    case licence(String), inconnue, coupee, complete(ClePleine), trop, injoignable
}

struct ServiceLicence: Sendable {
    let base: URL
    var delai: TimeInterval = 15

    func activer(cle: String, appareil: String, nom: String) async -> ReponseActivation {
        guard let (statut, corps) = await poster("activer", ["cle": cle, "appareil": appareil, "nom": String(nom.prefix(60))]) else {
            return .injoignable
        }
        switch statut {
        case 200: return (corps["licence"] as? String).map(ReponseActivation.licence) ?? .injoignable
        case 402: return .inconnue
        case 403: return .coupee
        case 409: return .complete(Self.pleine(corps))
        // L'autre 429, `trop_de_demandes`, passe tout seul : c'est le « réessaie dans un moment » d'une panne.
        case 429 where corps["erreur"] as? String == "trop_d_activations": return .trop
        default: return .injoignable
        }
    }

    /// Vrai si aucune place n'est tenue : le service vient de la libérer, ou il ne connaît pas cette licence (sa base a été
    /// restaurée). Tout autre 404 est une panne.
    func liberer(_ licence: String) async -> Bool {
        guard let (statut, corps) = await poster("liberer", ["licence": licence]) else { return false }
        return statut == 200 || statut == 404 && corps["erreur"] as? String == "licence_inconnue"
    }

    /// `false` = le service dit que la licence ne vaut plus ; `nil` = pas de réponse sûre.
    func verifier(_ licence: String) async -> Bool? {
        guard let (statut, corps) = await poster("verifier", ["licence": licence]), statut == 200 else { return nil }
        return corps["valide"] as? Bool
    }

    /// Sans `places`, la liste le dit : une clé pleine a autant de Mac que de places.
    static func pleine(_ corps: [String: Any]) -> ClePleine {
        let macs = (corps["appareils"] as? [[String: Any]] ?? []).prefix(20).map {
            MacActif(nom: String(($0["nom"] as? String ?? "Mac").prefix(60)), le: ($0["le"] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
        let dites = (corps["places"] as? Int).flatMap { (1...1000).contains($0) ? $0 : nil }
        return ClePleine(places: dites ?? (macs.isEmpty ? 3 : macs.count), macs: Array(macs))
    }

    private func poster(_ route: String, _ objet: [String: String]) async -> (Int, [String: Any])? {
        var r = URLRequest(url: base.appending(path: route), timeoutInterval: delai)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: objet)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (octets, reponse) = try? await session.data(for: r), octets.count < 65_536,
              let http = reponse as? HTTPURLResponse else { return nil }
        return (http.statusCode, (try? JSONSerialization.jsonObject(with: octets)) as? [String: Any] ?? [:])
    }
}
