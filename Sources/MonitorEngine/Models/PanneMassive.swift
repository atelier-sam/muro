// PanneMassive.swift
//
// État d'une panne massive consolidée (un seul message pour N services down) et décision de sa
// RÉSOLUTION. Pur et sans E/S : la boucle du Backend ne fait que lui passer la mesure du cycle.
//
// POURQUOI un type à part : la résolution se décidait sur `confirmedDown.isEmpty`, c'est-à-dire sur
// « aucun service MESURÉ down ». Or un défaut de sonde (plus de flux réseau, EMFILE…) sort le service de
// la mesure : si les membres de la panne passent en défaut et que les autres répondent, `confirmedDown`
// est vide, « panne résolue » part sur Telegram, le verrou tombe, et les membres restent `down` dans le
// magasin sans que personne ne les ait remesurés (revue Codex, 04/11/2026). « Aucun down mesuré » n'est
// pas « tous rétablis » : une sonde exclue reste INCONNUE, elle ne compte jamais comme rétablie.

import Foundation

struct PanneMassive: Equatable, Sendable {

    /// Issue d'un cycle pendant qu'une panne massive est en cours.
    enum Issue: Equatable, Sendable {
        /// Chaque membre a été MESURÉ ok dans ce cycle et rien d'autre n'est down.
        case resolue
        /// Rien n'est mesuré down, mais au moins un membre n'a pas été mesuré ok dans ce cycle (sonde en
        /// défaut, retombé en attente…) : on ne sait pas. Ni « résolu » ni alerte ; le verrou reste.
        case enAttente
        /// Des services restent down (confirmés) alors que le quorum de masse n'est plus atteint.
        case partielle
    }

    /// Verrou : une panne massive a été annoncée et n'est pas encore close. Évite de ré-alerter par
    /// service pendant ce temps et déclenche UN message de résolution à la sortie.
    private(set) var active = false

    /// Services déclarés down par la panne : réunion des « down confirmés » de chaque cycle de
    /// déclaration (un service qui tombe pendant que la panne dure en fait partie).
    private(set) var membres: Set<String> = []

    /// Le message « Panne massive » est-il PARTI pour cette panne ? Le verrou se pose aussi quand il a été sauté
    /// (cooldown d'une heure du message de masse) ; « Panne massive résolue » ne part alors pas : ce serait un
    /// « revenu » sans alerte, le défaut corrigé le 29/11 pour les services (cf `PlanAlertes`).
    private(set) var annoncee = false

    /// Une panne massive vient d'être déclarée (ou re-déclarée) avec ces services down ; `annoncee` = son message
    /// est parti ce cycle. Une fois annoncée, elle le reste jusqu'à la clôture.
    mutating func declarer(down ids: [String], annoncee nouvelle: Bool = true) {
        active = true
        membres.formUnion(ids)
        annoncee = annoncee || nouvelle
    }

    /// Retire les membres que le cycle ne sonde plus du tout (service retiré ou désactivé de la
    /// config) : ils ne pourront jamais être mesurés ok, ils ne doivent pas garder la panne ouverte.
    mutating func elaguer(sondes ids: [String]) {
        membres.formIntersection(ids)
    }

    /// Clôt la panne (résolue, ou abandonnée au profit de l'alerting par service).
    mutating func cloturer() {
        active = false
        annoncee = false
        membres.removeAll()
    }

    /// Issue du cycle, lue sur la MESURE seulement. nil = pas de panne massive en cours.
    ///
    /// - `statuts` : statut APRÈS ce cycle (`ok` | `down_pending` | `down`) des seuls services MESURÉS.
    ///   Un service en défaut de sonde en est ABSENT, donc n'est jamais « rétabli ».
    /// - Un down confirmé quelconque (membre ou non) donne `partielle` : c'était déjà le comportement.
    /// - Aucun membre connu (verrou levé sans cycle de déclaration) : rien à attendre, `resolue`.
    func issue(statuts: [String: String]) -> Issue? {
        guard active else { return nil }
        if statuts.values.contains("down") { return .partielle }
        return membres.allSatisfy { statuts[$0] == "ok" } ? .resolue : .enAttente
    }

    /// Faut-il passer ce service dans l'alerting par service ce cycle ? Pendant `enAttente`, la reprise
    /// d'un membre n'est PAS dite à part (elle le sera dans la résolution consolidée, une fois) : sinon
    /// vingt membres qui reviennent un par un feraient vingt « service revenu » avant le message final.
    func alerteParService(_ id: String, issue: Issue?) -> Bool {
        issue != .enAttente || !membres.contains(id)
    }
}
