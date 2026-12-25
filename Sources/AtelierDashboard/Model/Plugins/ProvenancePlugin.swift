import Foundation
import MonitorEngine

// MARK: - De qui vient un plugin, pour toute l'app
//
// L'auteur, la source et le sceau se demandent ICI et nulle part ailleurs : la fiche d'ajout, « Gérer », l'accord noté, les alertes
// « a changé d'auteur », le rapport d'aide. La marque `.catalogue` du dossier n'y entre pas : elle s'écrit à la main.

/// Ce que l'app a PROUVÉ de ce qui est dans le dossier.
enum ProvenancePlugin: Equatable, Sendable {
    /// L'index signé annonce exactement ceci (`PreuveSceau`), ou c'est sa fiche même qu'on montre.
    case signee(version: String, auteur: String, source: String)
    /// L'app l'a posé depuis la bibliothèque et il n'a pas bougé (`RegistrePoses`), mais l'index d'aujourd'hui n'en dit rien.
    case venue(version: String, auteur: String, source: String)
    case nonVerifiee(version: String)

    var phrase: String {
        switch self {
        case .signee(let v, _, _): L("Vérifié et signé par Muro · version \(PlanCatalogue.assainir(v, max: 64))")
        case .venue(let v, _, _): L("Venu de la bibliothèque, version \(PlanCatalogue.assainir(v, max: 64))")
        case .nonVerifiee(let v): L("Non vérifié · version \(PlanCatalogue.assainir(v, max: 64))")
        }
    }
    var verifie: Bool { if case .signee = self { true } else { false } }

    /// Qui le publie, si on le sait.
    var publication: (auteur: String, source: String)? {
        switch self {
        case .signee(_, let a, let s), .venue(_, let a, let s): (a, s)
        case .nonVerifiee: nil
        }
    }
    /// À qui la personne fait confiance.
    var parQui: String { publication.map { L("par \(PlanCatalogue.assainir($0.auteur, max: 80))") } ?? L("auteur inconnu") }
    /// Le dépôt du code : une adresse `https` aux règles de l'index.
    var source: String? { publication?.source }
}

/// La réponse, pour chaque plugin du dossier. Lit et hache le module quand l'index annonce le même : hors du fil principal.
final class ProvenancesPlugins: @unchecked Sendable {
    let poses: RegistrePoses
    private let verrou = NSLock()
    private var _fiches: [String: FicheCatalogue] = [:]

    init(poses: RegistrePoses) { self.poses = poses }

    /// Les fiches du dernier index signé et vérifié (`ModeleCatalogue`). Vide : hors ligne, ou pas encore lu.
    var fiches: [String: FicheCatalogue] {
        get { verrou.withLock { _fiches } }
        set { verrou.withLock { _fiches = newValue } }
    }

    func de(_ e: EntreePlugin) -> ProvenancePlugin {
        // `tient` compare d'abord les empreintes de l'examen : un module n'est relu que s'il est déjà celui qu'annonce l'index.
        if let f = fiches[e.pluginId], PreuveSceau.tient(f, dossier: e.decouvert.dossier, empreinte: e.empreinte) {
            return .signee(version: f.version, auteur: f.auteur, source: f.source)
        }
        if let p = poses.pose(e.pluginId, empreinte: e.empreinte) {
            return .venue(version: p.version, auteur: p.auteur, source: p.source)
        }
        return .nonVerifiee(version: e.manifeste?.version ?? "")
    }
}
