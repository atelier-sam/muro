import Foundation
import Observation

// MARK: - La recherche d'un lieu, frappe après frappe (Réglages › Plugins › Météo › Lieu)
//
// Le pilote des suggestions : la RÈGLE (jeton de frappe, réponse périmée jetée, clavier, phrases) vit dans `SuggestionsLieu`,
// pure et testée ; ce modèle n'ajoute que le temps et le réseau :
//  - une requête 300 ms après la DERNIÈRE frappe seulement (« Lyo » puis « Lyon » tapés vite = une requête, pour « Lyon ») ;
//  - une frappe ANNULE la requête en vol (`URLSession` s'arrête sur l'annulation de sa tâche) ; si sa réponse arrive quand même,
//    son jeton est dépassé et `SuggestionsLieu` la jette.
// L'échec se dit en phrase (`GeocodageMeteo.Reponse.echec`), jamais une liste vide muette.
//
// 300 ms (400 en P3) : la décision des suggestions du 1/12, la même attente que la recherche des projets (`ProjetsModel`) ; assez
// pour qu'une frappe continue ne parte pas lettre par lettre, assez court pour que la liste suive la main.

@MainActor
@Observable
public final class RechercheLieuModele {
    public typealias Etat = SuggestionsLieu.Etat

    public private(set) var suggestions: SuggestionsLieu

    @ObservationIgnored private let geocodage: GeocodageMeteo
    @ObservationIgnored private let attente: Duration
    @ObservationIgnored private var tache: Task<Void, Never>?

    /// Le délai après la dernière frappe, par défaut.
    public nonisolated static let attenteParDefaut: Duration = .milliseconds(300)

    /// Sans `geocodage`, la recherche du produit ; sans `attente`, la sienne (une liste sur place répond plus tôt qu'un service).
    public init(geocodage: GeocodageMeteo? = nil, attente: Duration? = nil) {
        let g = geocodage ?? ProduitDashboard.meteo.geocodage
        self.geocodage = g
        self.attente = attente ?? g.attente
        suggestions = SuggestionsLieu(nombre: g.nombre, phraseAucun: g.phraseAucun)
    }

    /// Où l'on cherche, en une ligne.
    var aide: String { geocodage.aide }

    public var etat: Etat { suggestions.etat }
    /// Le texte du champ tel que la personne l'a tapé.
    public var saisie: String { suggestions.saisie }

    /// Une frappe dans le champ.
    public func saisir(_ texte: String) {
        guard texte != suggestions.saisie else { return }
        tache?.cancel()
        tache = nil
        guard let demande = suggestions.saisir(texte) else { return }
        let attente = self.attente, geocodage = self.geocodage
        tache = Task { [weak self] in
            try? await Task.sleep(for: attente)
            guard !Task.isCancelled else { return }
            let reponse = await geocodage.chercher(demande.texte)
            // Le jeton tranche (pas `Task.isCancelled`) : une réponse arrivée après une frappe est jetée par la règle pure.
            self?.suggestions.recevoir(reponse, pour: demande)
        }
    }

    /// Une touche du champ (↑ ↓ Entrée Échap). Rend ce qu'elle a fait ; un lieu choisi est à écrire par l'appelant.
    public func touche(_ t: SuggestionsLieu.Touche) -> SuggestionsLieu.Geste {
        suggestions.touche(t)
    }

    /// Le lieu est choisi (ou la page se ferme) : la recherche s'arrête et le champ se vide.
    public func effacer() {
        tache?.cancel()
        tache = nil
        suggestions.effacer()
    }

    /// Les épreuves attendent la fin de la recherche en vol (jamais une boucle d'attente).
    func attendre() async { await tache?.value }

    /// La phrase sous le champ, nil = rien à dire (des lieux sont proposés, ou rien n'est tapé).
    public var phrase: String? { suggestions.phrase }
    /// La phrase dit un problème (pour sa teinte).
    public var phraseEstUnEchec: Bool { suggestions.phraseEstUnEchec }
    /// Les lieux proposés (vide hors `.lieux`, ou liste fermée par Échap).
    public var lieux: [GeocodageMeteo.LieuTrouve] { suggestions.lieux }
    /// La ligne désignée au clavier (nil = aucune).
    public var designee: Int? { suggestions.designee }
    /// La ligne qu'Entrée choisirait (le bouton plein).
    public var ligneDEntree: Int? { suggestions.ligneDEntree }
}
