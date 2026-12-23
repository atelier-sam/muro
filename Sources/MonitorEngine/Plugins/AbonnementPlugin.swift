// AbonnementPlugin.swift
//
// L'ABONNEMENT d'un plugin (contrat v2, V1.7 bis) : le temps réel de la page Maison. Même contrat que
// `plugin-sdk/crates/dashboard-plugin/src/abonnement.rs` : mêmes vecteurs d'or (`manifestes-v2.json`), mêmes codes.
//
// Un plugin qui parle à un Home Assistant peut demander au Dashboard d'ÉCOUTER ce serveur plutôt que de le relire :
//
//     "abonnement": {"type": "homeassistant", "hote": "adresse:serveur", "secret": "jeton", "securise": false,
//                    "attributs": ["brightness", "rgb_color"]}
//
// Trois règles de sûreté vivent ici, parce que l'hôte et le SDK doivent les lire pareil :
//  - la connexion est ouverte PAR L'HÔTE, jamais par le plugin : le plugin ne reçoit ni jeton ni socket, seulement
//    des évènements (ce qui a changé) sur son entrée ;
//  - le jeton est CITÉ par son nom (un jeton déclaré dans `secrets`), et il ne part que vers un site de ce jeton :
//    le manifeste est refusé à la lecture si le site de l'abonnement n'est pas l'un de ceux que le jeton nomme
//    (`HotesSecretPlugin`), le même contrôle que pour un en-tête `http` ;
//  - le site est écrit dans le manifeste (un site exact) ou choisi par la personne pour l'exemplaire
//    (`adresse:<cle>`, un réglage de type adresse) : jamais un motif, jamais un schéma ni un chemin.
//
// `attributs` est la liste FERMÉE des attributs d'entité que le plugin lit (douze au plus) : l'hôte ne garde, dans le
// miroir qu'il lui tend, que l'état et ces attributs, ce qui borne la mémoire et l'entrée du plugin (8 Ko).

import Foundation

/// Le site d'un abonnement : exact, écrit dans le manifeste, ou le réglage de type adresse que la personne a rempli.
public enum HoteAbonnement: Equatable, Sendable {
    case site(String)
    case adresse(String)

    var normalise: String {
        switch self {
        case .site(let s): s
        case .adresse(let cle): "\(SecretPlugin.prefixeAdresse)\(cle)"
        }
    }
}

public struct AbonnementPlugin: Equatable, Sendable {
    /// Le seul type connu : le protocole WebSocket de Home Assistant (`subscribe_entities`).
    public static let typeHomeAssistant = "homeassistant"
    /// Attributs d'entité que le plugin peut demander.
    public static let maxAttributs = 12

    public let type: String
    public let hote: HoteAbonnement
    /// Le nom d'un jeton déclaré dans `secrets` du même manifeste.
    public let secret: String
    /// `wss` plutôt que `ws` (le serveur est en HTTPS).
    public let securise: Bool
    public let attributs: [String]

    public init(type: String = AbonnementPlugin.typeHomeAssistant, hote: HoteAbonnement, secret: String,
                securise: Bool = false, attributs: [String] = []) {
        self.type = type
        self.hote = hote
        self.secret = secret
        self.securise = securise
        self.attributs = attributs
    }

    var normalise: [String: Any] {
        ["type": type, "hote": hote.normalise, "secret": secret, "securise": securise, "attributs": attributs]
    }

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.abonnementInvalide, detail) }

    /// Le champ `abonnement` d'un manifeste de schéma 2 (absent ou `null` = aucun abonnement).
    static func lire(_ brut: Any?, reglages: [ReglagePlugin], secrets: [SecretPlugin]) throws(ErreurContrat) -> AbonnementPlugin? {
        guard let brut, !(brut is NSNull) else { return nil }
        guard let o = JSONLu.objet(brut) else { throw refus("abonnement") }

        guard let type = JSONLu.chaine(o["type"]), type == typeHomeAssistant else {
            throw refus("type : \(JSONLu.chaine(o["type"]).map { ReglagePlugin.extrait($0, 40) } ?? "")")
        }
        guard let nomSecret = JSONLu.chaine(o["secret"]), let secret = secrets.first(where: { $0.nom == nomSecret }) else {
            throw refus("secret : « \(JSONLu.chaine(o["secret"]).map { ReglagePlugin.extrait($0, 40) } ?? "") » n'est pas un jeton déclaré")
        }

        guard let hoteBrut = JSONLu.chaine(o["hote"]) else { throw refus("hote") }
        let hote: HoteAbonnement
        if hoteBrut.hasPrefix(SecretPlugin.prefixeAdresse) {
            let cle = String(hoteBrut.dropFirst(SecretPlugin.prefixeAdresse.count))
            guard reglages.contains(where: { $0.cle == cle && $0.type == .adresse }) else {
                throw refus("hote : « \(ReglagePlugin.extrait(cle, 40)) » n'est pas un réglage de type adresse")
            }
            // Le jeton ne part que là où il peut : le même réglage d'adresse que celui qui l'autorise.
            guard secret.hotes == .adresse(cle) else {
                throw refus("hote : le jeton « \(nomSecret) » n'est pas autorisé pour le réglage « \(cle) »")
            }
            hote = .adresse(cle)
        } else {
            // Aucun blanc rogné : même verdict que le SDK Rust, qui ne rogne rien.
            guard hoteBrut == hoteBrut.trimmingCharacters(in: .whitespacesAndNewlines),
                  case .success(let a) = AdresseReglage.normaliser(hoteBrut) else {
                throw refus("hote : « \(ReglagePlugin.extrait(hoteBrut, 60)) »")
            }
            guard case .liste(let sites) = secret.hotes, sites.contains(a.ecriture) else {
                throw refus("hote : le jeton « \(nomSecret) » n'est pas autorisé pour « \(a.ecriture) »")
            }
            hote = .site(a.ecriture)
        }

        var securise = false
        if let v = o["securise"], !(v is NSNull) {
            // Un entier JSON n'est jamais un booléen.
            guard !(v is Int), !(v is Double), let b = v as? Bool else { throw refus("securise") }
            securise = b
        }

        var attributs: [String] = []
        if let v = o["attributs"], !(v is NSNull) {
            guard let l = JSONLu.tableau(v), l.count <= maxAttributs else { throw refus("attributs") }
            for x in l {
                guard let a = JSONLu.chaine(x), ReglagePlugin.cleValide(a), !attributs.contains(a) else {
                    throw refus("attributs : « \(JSONLu.chaine(x).map { ReglagePlugin.extrait($0, 40) } ?? "") »")
                }
                attributs.append(a)
            }
        }
        return AbonnementPlugin(type: type, hote: hote, secret: nomSecret, securise: securise, attributs: attributs)
    }
}
