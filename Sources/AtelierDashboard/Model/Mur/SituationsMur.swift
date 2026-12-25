import Foundation
import MonitorEngine

// MARK: - Les situations de l'aperçu du mur par priorité (BRIEF §7) : « que montrerait le mur si… »
//
// L'arrangeur montre la PAGE ENTIÈRE que donnerait le rangement dans six situations (la maquette du 14/12) : maintenant, la
// musique qui joue, un rendez-vous dans 30 minutes, un service tombé, un agent qui attend, un soir calme. Les cinq dernières
// sont les scénarios de démonstration du produit (`ScenariosDemo`, ceux de l'aperçu des Réglages et des captures) : une seule
// définition. « Maintenant » est l'état vivant, donné par l'appelant.
//
// Ce qu'une carte a à dire et ce qui est en alerte se lisent par les MÊMES fonctions que le mur vivant
// (`ModuleUnite.aQuelqueChoseADire`, `Alertes.detecter`), jamais une table recopiée.

struct SituationMur: Identifiable, Sendable {
    let id: String
    /// Le symbole de l'onglet (consigne : des symboles, pas des phrases).
    let symbole: String
    /// Le nom court, lu par VoiceOver et sous le symbole.
    let nom: String
    let etat: DisplayState
}

enum SituationsMur {
    /// Le scénario de démonstration de chaque situation, dans l'ordre de la maquette.
    static let scenarios: [(id: String, symbole: String, nom: String, scenario: String)] = [
        ("musique", "♪", L("Musique"), "musique"),
        ("rdv", "⏰", L("RDV 30 min"), "rdv-imminent"),
        ("service", "⚠", L("Service tombé"), "panne"),
        ("agent", "✋", L("Agent attend"), "agent-attend"),
        ("calme", "☾", L("Soir calme"), "rien"),
    ]

    /// « Maintenant » (l'état donné) puis les cinq situations de démonstration présentes dans ce produit.
    static func toutes(maintenant: DisplayState) -> [SituationMur] {
        let demos = Dictionary(ScenariosDemo.tous().map { ($0.nom, $0.etat) }, uniquingKeysWith: { premier, _ in premier })
        return [SituationMur(id: "maintenant", symbole: "◷", nom: L("Maintenant"), etat: maintenant)]
            + scenarios.compactMap { s in demos[s.scenario].map { SituationMur(id: s.id, symbole: s.symbole, nom: s.nom, etat: $0) } }
    }

    /// Les natifs qui ont quelque chose à dire dans cet état, plus les plugins donnés (leur présence vient de leurs données).
    static func aDire(_ d: DisplayState, now: Date, plugins: Set<WidgetRef> = []) -> Set<WidgetRef> {
        Set(RegistreModules.tous.filter { $0.aQuelqueChoseADire(d, now: now) }.map { WidgetRef.natif($0.kind) }).union(plugins)
    }

    /// Les natifs qui n'ont rien à montrer dans cet état.
    static func vides(_ d: DisplayState) -> Set<WidgetRef> {
        Set(RegistreModules.tous.filter { !$0.aUnContenu(d) }.map { WidgetRef.natif($0.kind) })
    }

    /// Les cartes en alerte dans cet état, de la plus forte à la plus faible (sans tenue : un aperçu n'a pas de passé).
    static func urgentes(_ d: DisplayState, now: Date, echecsAutorises: [WidgetRef] = []) -> [WidgetRef] {
        TableAlertes.production.trier(Alertes.detecter(d, now: now, echecsAutorises: echecsAutorises)).map(\.ref)
    }
}
