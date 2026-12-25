import Foundation
import MonitorEngine
import Observation

// MARK: - L'état de l'écran « Services » des Réglages (observable, testé avec un faux serveur)
//
// Lit la liste fraîche du serveur, bascule un service, dit l'échec en phrase. La mécanique (édition
// chirurgicale du YAML, vérification, sauvegarde, copie locale) est dans MonitorEngine
// (`DepotVisibiliteServices`) ; ce modèle ne fait que la tenir pour la vue.

@MainActor
@Observable
final class ModeleVisibiliteServices {

    enum Filtre: Equatable, Sendable {
        case tous, manuels, npm, docker
        var categorie: VisibiliteServices.Categorie? {
            switch self {
            case .tous: nil
            case .manuels: .manuel
            case .npm: .npm
            case .docker: .docker
            }
        }
    }

    private(set) var lignes: [VisibiliteServices.Ligne] = []
    private(set) var charge = false
    private(set) var enChargement = false
    /// La liste vient de la copie locale (le serveur n'a pas répondu) : lisible, pas modifiable.
    private(set) var depuisLaCopieLocale = false
    /// Pourquoi la liste est vide ou périmée.
    private(set) var phrase: String?
    /// Services dont la bascule est en cours (la vue y met un indicateur).
    private(set) var enCours: Set<String> = []
    /// Dernier échec d'une bascule, dit tel quel.
    private(set) var echec: String?

    @ObservationIgnored private let depot: DepotVisibiliteServices

    init(depot: DepotVisibiliteServices = DepotVisibiliteServices()) { self.depot = depot }

    func charger() async {
        enChargement = true
        defer { enChargement = false }
        do {
            let releve = try await depot.lire()
            lignes = Self.trier(releve.lignes)
            depuisLaCopieLocale = releve.depuisLaCopieLocale
            phrase = releve.raison.map { L("\($0) La liste vient de la copie locale : elle se lit, elle ne se modifie pas.") }
        } catch {
            lignes = []
            depuisLaCopieLocale = false
            phrase = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        charge = true
    }

    func basculer(_ id: String, visible: Bool) async {
        guard !depuisLaCopieLocale, !enCours.contains(id) else { return }
        enCours.insert(id)
        defer { enCours.remove(id) }
        do {
            lignes = Self.trier(try await depot.regler(id: id, visible: visible))
            echec = nil
        } catch {
            echec = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    // MARK: Pur

    /// Manuels, NPM, Docker, autres ; puis par nom. L'ordre de l'écran d'avant.
    nonisolated static func trier(_ lignes: [VisibiliteServices.Ligne]) -> [VisibiliteServices.Ligne] {
        let ordre: [VisibiliteServices.Categorie: Int] = [.manuel: 0, .npm: 1, .docker: 2, .autre: 3]
        return lignes.sorted {
            if $0.categorie != $1.categorie { return (ordre[$0.categorie] ?? 9) < (ordre[$1.categorie] ?? 9) }
            return $0.nom.localizedCaseInsensitiveCompare($1.nom) == .orderedAscending
        }
    }

    nonisolated static func filtrer(_ lignes: [VisibiliteServices.Ligne], recherche: String, filtre: Filtre,
                                    seulementSurveilles: Bool) -> [VisibiliteServices.Ligne] {
        let q = recherche.trimmingCharacters(in: .whitespaces)
        return lignes.filter { l in
            if let c = filtre.categorie, l.categorie != c { return false }
            if seulementSurveilles, !l.visibleMac { return false }
            guard !q.isEmpty else { return true }
            return l.nom.localizedCaseInsensitiveContains(q) || l.id.localizedCaseInsensitiveContains(q)
                || (l.container?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var nombreSurveilles: Int { lignes.filter(\.visibleMac).count }
}
