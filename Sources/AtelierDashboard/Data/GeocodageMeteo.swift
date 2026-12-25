import Foundation

// MARK: - Chercher un lieu de météo par son nom : ce que toute recherche rend, d'où qu'elle vienne
//
// Le cœur ne sait pas où l'on cherche : un service en ligne ou la liste embarquée (`VillesEmbarquees`), au choix du produit
// (`FournisseurMeteo.geocodage`). Une recherche qui n'aboutit pas se dit en PHRASE, jamais par une liste vide muette.

public struct GeocodageMeteo: Sendable {
    /// Un lieu proposé par la recherche.
    public struct LieuTrouve: Equatable, Sendable, Identifiable {
        public let id: String
        public let lieu: LieuMeteo
        /// De quoi distinguer deux homonymes (« Lozère, France ») ; vide si l'on ne sait rien de plus.
        public let precision: String

        public init(id: String, lieu: LieuMeteo, precision: String) {
            self.id = id; self.lieu = lieu; self.precision = precision
        }
    }

    /// Ce que la recherche rend.
    public enum Reponse: Equatable, Sendable {
        case lieux([LieuTrouve])
        /// La recherche a abouti, et aucun lieu ne porte ce nom.
        case aucun
        /// La recherche n'a pas abouti : la phrase dit pourquoi.
        case echec(String)
    }

    /// En dessous, rien n'est cherché : deux lettres au moins.
    static let longueurMinimale = 2
    /// Au-delà, la saisie est coupée : aucun nom de lieu n'est aussi long.
    static let longueurMaximale = 100
    /// Les lieux proposés au plus, sauf avis contraire. Six depuis les suggestions à la frappe (1/12) : la liste se pose sous le
    /// champ et doit tenir dans la fenêtre sans défiler.
    public static let nombreMaximal = 6

    /// Les lieux proposés au plus par CETTE recherche.
    let nombre: Int
    /// L'attente après la dernière frappe.
    let attente: Duration
    /// La ligne sous « Choisir un lieu » : où l'on cherche.
    let aide: String
    /// La phrase quand aucun lieu ne porte ce nom ; nil = celle de `SuggestionsLieu`.
    let phraseAucun: String?
    private let repondre: @Sendable (String) async -> Reponse

    public init(nombre: Int = GeocodageMeteo.nombreMaximal, attente: Duration = RechercheLieuModele.attenteParDefaut, aide: String,
                phraseAucun: String? = nil, repondre: @escaping @Sendable (String) async -> Reponse) {
        self.nombre = nombre; self.attente = attente; self.aide = aide; self.phraseAucun = phraseAucun; self.repondre = repondre
    }

    /// Le texte tel qu'il sera cherché (espaces retirés, coupé), nil sous la longueur minimale.
    static func texteCherche(_ saisie: String) -> String? {
        let net = String(saisie.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longueurMaximale))
        return net.count >= longueurMinimale ? net : nil
    }

    /// Cherche `saisie`. Sous 2 caractères : rien n'est demandé, `.aucun` (l'appelant ne devrait pas demander).
    public func chercher(_ saisie: String) async -> Reponse {
        guard let texte = Self.texteCherche(saisie) else { return .aucun }
        return await repondre(texte)
    }
}
