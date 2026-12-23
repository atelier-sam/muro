import Foundation
import MonitorEngine

// MARK: - Les murs de DÉMONSTRATION (Réglages > Widgets, aperçu)
//
// L'aperçu de la grille montre l'effet d'un réglage sur des situations FICTIVES (jamais les rendez-vous, les
// ventes ni les services réels de la personne : une fenêtre de Réglages se partage en capture). C'est aussi
// la définition unique des « sept scénarios du mur » de P1 : les tests de captures et de non-régression la
// lisent (`ScenariosMur` n'y ajoute que de quoi les rendre sans réseau).

public enum ScenariosDemo {

    struct Scenario: Identifiable {
        /// Identifiant stable (nom de fichier des captures).
        let nom: String
        /// Ce que la personne lit dans le sélecteur.
        let titre: String
        let etat: DisplayState
        var id: String { nom }
    }

    // Ce que les unités posent dans ces murs (la caisse du jour, les agents qui attendent…) est déclaré dans LEURS
    // fichiers (`UniteDashboard.demo`, P1c) : ce fichier ne nomme aucune unité.

    /// Tout va bien, rien en lecture, pas de RDV, pas de caisse, pas d'agents.
    static func calme(noms: NomsDeDemo = ProduitDashboard.nomsDeDemoDuProduit ?? .neutres) -> DisplayState {
        var d = DisplayState.demo(noms)
        d.services = d.services.map { var s = $0; s.status = .ok; s.log = nil; return s }
        d.now.isPlaying = false
        d.appointments = []
        return d
    }

    /// Les sept scénarios de P1, dans l'ordre. Le dernier (`chargement`) est l'état avant le premier relevé :
    /// il sert aux captures, pas à l'aperçu.
    static func tous(noms: NomsDeDemo = ProduitDashboard.nomsDeDemoDuProduit ?? .neutres) -> [Scenario] {
        let mock = DisplayState.demo(noms)
        // musique : en lecture, caisse + RDV du jour → héros musique, deux tuiles de rail.
        var musique = calme(noms: noms)
        musique.now.isPlaying = true; musique.now.title = "Midnight City"; musique.now.artist = "M83"
        musique.appointments = mock.appointments

        // panne : un service tombé → Services en héros, la musique descend dans le rail.
        let panne = mock

        // RDV imminent : dans 18 min → l'agenda prend la grande case. Un rendez-vous qu'une unité apporterait (pas l'agenda
        // perso : pastille « atelier ») ; le cœur ne nomme pas l'unité qui l'apporte (P2c). Son libellé est au PRODUIT (P4b) :
        // sans lui, pas de scénario (voir plus bas).
        var rdv = calme(noms: noms)
        if let r = noms.rendezVousImminent {
            rdv.appointments = [Appointment(start: Date().addingTimeInterval(18 * 60), day: r.jour, time: r.heure,
                                            title: r.titre, place: r.lieu, source: L("démo"), categorie: .atelier)]
                + mock.appointments
        }

        // agent qui attend : la tuile de l'unité qui attend une réponse prend la grande case (posée par elle).
        let agent = calme(noms: noms)

        // rien à signaler : musique en pause + services au repos (le mur « calme »).
        let rien = calme(noms: noms)

        // agents au repos devant une musique en pause : leur tuile passe en TÊTE DU RAIL, la musique garde la grande
        // case (c'est le cas qui a cassé un placeur « première case libre »).
        let agentsRail = calme(noms: noms)

        // premier chargement : aucun fait, des placeholders.
        let chargement = DisplayState.empty

        // Un produit sans rendez-vous IMMINENT (le public, P4b) n'a ni la « caisse » dans le titre de la musique, ni ce
        // scénario : un titre ne promet jamais ce que son mur ne montre pas.
        let titreMusique = noms.rendezVousImminent == nil ? L("Musique en cours") : L("Musique en cours, caisse et rendez-vous")
        let scenarios = [Scenario(nom: "musique", titre: titreMusique, etat: musique),
                         Scenario(nom: "panne", titre: L("Un service est tombé"), etat: panne)]
            + (noms.rendezVousImminent == nil ? [] : [Scenario(nom: "rdv-imminent", titre: L("Rendez-vous dans 18 minutes"), etat: rdv)])
            + [Scenario(nom: "agent-attend", titre: L("Un agent attend une réponse"), etat: agent),
               Scenario(nom: "rien", titre: L("Journée calme"), etat: rien),
               Scenario(nom: "agents-en-rail", titre: L("Agents au repos, musique en pause"), etat: agentsRail),
               Scenario(nom: "chargement", titre: L("Premier chargement"), etat: chargement)]
        // Chaque unité pose ce qu'elle montre dans chacun (rien : le mur sans elle, comme une build qui ne l'a pas).
        return scenarios.map { Scenario(nom: $0.nom, titre: $0.titre, etat: RegistreUnites.demo($0.nom, $0.etat)) }
    }

    /// Les scénarios que l'aperçu des Réglages propose (tous sauf le chargement).
    static func apercu() -> [Scenario] { tous().filter { $0.nom != "chargement" } }

    /// Le scénario que le sélecteur de l'aperçu doit marquer pour la demande `nom` : celui-ci s'il est proposé, sinon le
    /// premier. Un nom qui n'en est pas un (« calme », « chargement » que l'aperçu ne propose pas, une faute) laissait
    /// l'APERÇU sur le premier scénario (repli de `scenario`) mais le sélecteur sur une étiquette sans ligne : zone du
    /// sélecteur vide, alors que le mur montrait « Musique en cours » (constaté sur les captures de la phase P4, 09/11).
    /// L'étiquette et ce qui est dessiné doivent toujours parler du même scénario.
    static func nomPropose(_ nom: String, parmi scenarios: [Scenario] = apercu()) -> String {
        scenarios.contains { $0.nom == nom } ? nom : (scenarios.first?.nom ?? nom)
    }
}
