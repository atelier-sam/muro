// AlertesRegroupees.swift
//
// Ce que le moteur dit à l'utilisateur sur Telegram pour ses services, décidé ICI, pur et sans E/S. Le Backend mesure, lit le
// cooldown partagé (state.json distant), envoie, et rend l'issue de chaque envoi (`appliquer`). Deux règles, tranchées
// le 29/11 (alertes du serveur sur Telegram, « UN message par problème ») :
//
// 1. Un « revenu » suit une alerte ENVOYÉE. Il ne part que si l'utilisateur a été prévenu de CET épisode
//    (`ServiceRuntimeState.downAlertSent`), une seule fois. Une alerte sautée (cooldown d'une heure, notification
//    coupée) n'a pas de « revenu ». Avant : le « revenu » partait à chaque transition down→ok, avec son propre
//    cooldown de 5 min compté depuis le dernier envoi quel qu'il soit. Journal du 29/11, un site surveillé : UNE alerte
//    à 01:36:21, puis six « revenu » (01:50, 02:30, 02:38, 02:47, 02:53, 03:09) ; inversement, les « revenu » des alertes
//    de 19:43 ont été mangés par ce cooldown de 5 min (l'utilisateur a reçu 11 alertes et aucun retour). Depuis le 22/11 :
//    749 alertes pour 1 165 « revenu ».
//
// 2. Une panne commune fait UN message. Les alertes down confirmées sont RETENUES tant que d'autres services sont en
//    train de tomber (« down_pending ») et au plus `fenetreSecondes` ; puis, si au moins `seuilGroupe` partent
//    ensemble, un seul message les nomme avec leur cause commune. Le retour est consolidé de même. Avant : le
//    29/11 de 19:43:06 à 19:43:57, onze « injoignable » égrenés sur quatre cycles (tous servis par le serveur), et le
//    gel « panne corrélée » n'est arrivé qu'à 19:44:12, alertes déjà parties.
//
// Ce qui reste au-dessus : la panne MASSIVE (`PanneMassive`, quorum de services confirmés down + corroboration par la
// flotte) garde son message consolidé ; ses membres y sont « absorbés » (`absorberDansPanneMassive`), jamais redits
// ici. Le regroupement se place en dessous, pour les pannes communes qui n'atteignent pas le quorum (16/39 à 19:43).
//
// Écartés (stack pre-flight du 29/11) :
//   - relever `cooldown_seconds` ou `flap_threshold_checks` : décision de l'utilisateur, et ça retarde aussi les vraies
//     alertes sans rien regrouper ni réparer le « revenu » orphelin ;
//   - regrouper côté Telegram en ÉDITANT un message déjà posté (editMessageText) : il faudrait garder l'identifiant
//     du message à travers les redémarrages, et un échec d'édition laisse l'utilisateur avec un message faux ; plus fragile
//     qu'une décision prise AVANT l'envoi.

import Foundation

// MARK: - Cause commune

/// Ce qui relie des services tombés ensemble. D'abord l'HÔTE qui les sert (IP ou nom de l'URL, `host` d'une sonde
/// TCP/SSH), puis ce qu'on sait du chemin : les RÈGLES qu'un module inscrit (`RegleCauseCommune` : des hôtes qui sont
/// une même machine, des domaines dont tous les sous-domaines y aboutissent ; dans le produit privé, « le serveur domestique ») et la cause propre
/// à un type de sonde (`TypeDeSonde.causeCommune`). Aucune config ne décrit ces dépendances (ni `services.yaml`, ni
/// `PanneMassive`, qui ne raisonne qu'en quorum) : ces règles sont la seule connaissance ajoutée, et elles ne font que
/// NOMMER la cause dans le message. Le regroupement lui-même ne dépend pas d'elles : des services qui tombent ensemble
/// font un message même si leur cause n'est pas connue. Sans module, la cause est l'hôte (« tous sur exemple.org »).
enum CauseCommune {

    static func cle(_ svc: ServiceConfig, registre: RegistreMoteur = .produit) -> String {
        cle(type: svc.type, url: svc.url, host: svc.host, registre: registre)
    }

    static func cle(type: ServiceConfig.ServiceType, url: String?, host: String?,
                    registre: RegistreMoteur = .produit) -> String {
        if let propre = registre.sonde(type)?.causeCommune { return propre }
        let brut = (url.flatMap { URLComponents(string: $0)?.host } ?? host ?? "").lowercased()
        if brut.isEmpty { return "ce Mac" }   // contrat lu dans un fichier local (`json` + `path`)
        for r in registre.causes {
            if r.hotes.contains(brut) { return r.cle }
            if r.domaines.contains(where: { brut == $0 || brut.hasSuffix("." + $0) }) { return r.cle }
        }
        return brut
    }

    /// Ce que l'en-tête d'un message groupé dit de la cause, ou nil si rien ne domine.
    /// « tous passent par le serveur » si tous la partagent ; « 12 passent par le serveur » si une cause couvre plus
    /// de la moitié ; sinon rien (on ne prétend pas une cause qu'on ne voit pas).
    static func phrase(causes: [String], regles: [RegleCauseCommune] = RegistreMoteur.produit.causes) -> String? {
        guard !causes.isEmpty else { return nil }
        var comptes: [String: Int] = [:]
        for c in causes { comptes[c, default: 0] += 1 }
        // Égalité départagée par le nom : un message stable d'un cycle à l'autre.
        guard let (cle, n) = comptes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }
        let chemin = regles.first(where: { $0.cle == cle })?.chemin ?? "sur \(cle)"
        if n == causes.count { return "tous \(chemin)" }
        if n >= 2 && n * 2 > causes.count { return "\(n) \(chemin)" }
        return nil
    }
}

// MARK: - Réglages, catalogue, messages

/// Réglages du plan. Les deux nombres du regroupement sont choisis sur le journal du Mac (22/11 → 29/11, 749
/// alertes, salves = alertes à moins de 120 s l'une de l'autre) :
/// - `seuilGroupe` = 3 : les salves de 3 et plus portent 549 alertes sur 749 (73 %). À 2 on fondrait des paires qui
///   sont deux faits distincts et servent justement à comparer (Plex LAN / Plex WAN, cloud + webmail.pictanim) ; à 3,
///   trois pannes indépendantes dans la même minute sont invraisemblables.
/// - `fenetreSecondes` = 60 : durée d'une salve de 3 et plus entre sa première et sa dernière alerte : médiane 16 s,
///   84 % en 60 s ou moins (p90 103 s). La retenue s'arrête AVANT dès qu'aucun autre service n'est en train de
///   tomber : un service seul n'attend rien. Au-delà de 60 s l'alerte part quand même : jamais retenue sans fin.
struct ReglagesAlertes: Sendable, Equatable {
    static let seuilGroupeParDefaut = 3
    static let fenetreParDefaut: TimeInterval = 60

    var seuilGroupe: Int = seuilGroupeParDefaut
    var fenetreSecondes: TimeInterval = fenetreParDefaut
    /// `telegram.cooldown_seconds` (décision de l'utilisateur, 3600) : une alerte down par service et par heure.
    var cooldownSecondes: TimeInterval
    /// `telegram.recovery_notify`.
    var retourNotifie: Bool
    /// Signature des messages (« détecté par mac »).
    var source: String
}

/// Nom et cause d'un service : ce qu'un message dit de lui.
struct FicheAlerte: Sendable, Equatable {
    let nom: String
    let cause: String
}

/// Les services connus, dans l'ordre de la config (l'ordre des listes dans les messages, stable d'un cycle à l'autre :
/// les sondes, elles, reviennent dans l'ordre où elles finissent).
struct CatalogueAlertes: Sendable {
    let ordre: [String]
    let fiches: [String: FicheAlerte]
    /// Les règles qui NOMMENT une cause dans l'en-tête d'un message groupé (celles du produit, par défaut).
    let regles: [RegleCauseCommune]

    init(_ entrees: [(id: String, fiche: FicheAlerte)], regles: [RegleCauseCommune] = RegistreMoteur.produit.causes) {
        ordre = entrees.map(\.id)
        fiches = Dictionary(entrees.map { ($0.id, $0.fiche) }, uniquingKeysWith: { premier, _ in premier })
        self.regles = regles
    }

    init(services: [ServiceConfig], registre: RegistreMoteur = .produit) {
        self.init(services.map { (id: $0.id, fiche: FicheAlerte(nom: $0.name, cause: CauseCommune.cle($0, registre: registre))) },
                  regles: registre.causes)
    }

    func nom(_ id: String) -> String { fiches[id]?.nom ?? id }
    func cause(_ id: String) -> String { fiches[id]?.cause ?? id }

    /// `ids` dans l'ordre du catalogue ; un id inconnu (service retiré de la config en cours de route) vient après.
    func trier(_ ids: [String]) -> [String] {
        let rang = Dictionary(ordre.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.sorted { (rang[$0] ?? Int.max, $0) < (rang[$1] ?? Int.max, $1) }
    }
}

/// Ce que la machine à états a décidé pour un service dans ce cycle.
struct TransitionDuCycle: Sendable, Equatable {
    let id: String
    let alerteDown: Bool
    let alerteRetour: Bool
}

/// Un message à envoyer. `ids` = les services dont il parle : c'est sur eux que `appliquer` reporte l'issue.
struct MessagePrevu: Sendable, Equatable {
    enum Genre: Sendable, Equatable { case down, retour }
    let genre: Genre
    let ids: [String]
    let texte: String
    var groupe: Bool { ids.count > 1 }
}

// MARK: - Plan

enum PlanAlertes {

    /// Décision du cycle pour les alertes down, ou pour les « revenu ».
    enum Decision: Equatable, Sendable {
        case rien
        /// Retenue pour regroupement : d'autres services sont en train de tomber (ou de revenir), la fenêtre court.
        case retenir(ids: [String], depuisSecondes: TimeInterval)
        case envoyer(ids: [String])
    }

    // MARK: Transitions

    /// Reporte les transitions du cycle sur les drapeaux. Une alerte down confirmée devient « à envoyer »
    /// (`pendingDownAlert`) SAUF si l'utilisateur croit déjà le service en panne (`downAlertSent` : son « revenu » n'était pas
    /// encore parti, il retombe, rien n'a changé pour l'utilisateur). Un retour annule l'alerte pas encore partie : la panne
    /// s'est finie avant que quiconque soit prévenu, il n'y a ni alerte ni « revenu » (comme `pendingDownAlert` avant).
    static func noterTransitions(_ transitions: [TransitionDuCycle], dans store: inout RuntimeStore) {
        for t in transitions {
            var s = store.get(t.id)
            if t.alerteDown && !s.downAlertSent { s.pendingDownAlert = true }
            if t.alerteRetour { s.pendingDownAlert = false }
            store.set(t.id, s)
        }
    }

    // MARK: Alertes down

    /// Les alertes down à envoyer maintenant, ou à retenir.
    ///
    /// - `mesures` : les services MESURÉS ce cycle et confiés à l'alerting par service (ni défaut de sonde, ni membre
    ///   d'une panne massive en attente). Un service hors de `mesures` garde son alerte pour un cycle suivant.
    /// - Candidat : `down` + alerte à envoyer + utilisateur pas encore prévenu. Une alerte dont l'envoi a échoué reste
    ///   candidate : elle est rejouée à chaque cycle tant que le service est down (garantie T1 de `pendingDownAlert`).
    /// - Retenue : tant qu'un autre service mesuré est en train de tomber (`down_pending`, pas déjà annoncé) ET que la
    ///   plus ancienne candidate a moins de `fenetreSecondes` (depuis sa confirmation, `lastDownTs`, persisté : un
    ///   redémarrage ne remet pas la fenêtre à zéro et ne perd pas l'alerte).
    static func decisionDown(store: RuntimeStore, mesures: [String], catalogue: CatalogueAlertes,
                             maintenant: TimeInterval, reglages: ReglagesAlertes) -> Decision {
        let candidats = catalogue.trier(mesures.filter { id in
            guard let s = store.states[id] else { return false }
            return s.status == "down" && s.pendingDownAlert && !s.downAlertSent
                && !attendLaFinDuDelai(s, maintenant: maintenant, reglages: reglages)
        })
        guard !candidats.isEmpty else { return .rien }
        let imminent = mesures.contains { id in
            guard let s = store.states[id] else { return false }
            return s.status == "down_pending" && !s.downAlertSent
        }
        let age = ageDuPlusAncien(candidats.compactMap { store.states[$0]?.lastDownTs }, maintenant: maintenant)
        if imminent && age < reglages.fenetreSecondes {
            return .retenir(ids: candidats, depuisSecondes: age)
        }
        return .envoyer(ids: candidats)
    }

    /// Une rechute dans le délai ATTEND sa fin, elle ne se perd pas : l'alerte part alors si le service est toujours en
    /// panne, et un retour entre-temps l'annule sans un mot. Jusqu'au 24/12 elle était retirée : 5 pannes de plus d'une
    /// heure en deux jours n'ont prévenu personne. Jugé sur le plancher LOCAL : le magasin partagé ne se relit pas à
    /// chaque cycle pendant une heure.
    static func attendLaFinDuDelai(_ s: ServiceRuntimeState, maintenant: TimeInterval, reglages: ReglagesAlertes) -> Bool {
        reglages.cooldownSecondes > 0 && s.lastAlertTs > 0 && (maintenant - s.lastAlertTs) < reglages.cooldownSecondes
    }

    /// Les services dont l'alerte down tomberait dans le cooldown partagé, avec leur dernier envoi connu : `dernierEnvoi` =
    /// le plus récent (state.json distant, partagé avec le serveur, et plancher local qui survit quand le serveur est
    /// injoignable, cf `TelegramClient.sendAlertWithCooldown`).
    static func enCooldown(_ ids: [String], dernierEnvoi: (String) -> TimeInterval,
                           cooldownSecondes: TimeInterval, maintenant: TimeInterval) -> [String: TimeInterval] {
        guard cooldownSecondes > 0 else { return [:] }
        return ids.reduce(into: [:]) { froids, id in
            let dernier = dernierEnvoi(id)
            if dernier > 0 && (maintenant - dernier) < cooldownSecondes { froids[id] = dernier }
        }
    }

    /// Les messages down de `ids` (sortis de `decisionDown(...) == .envoyer`). Ceux en cooldown attendent sa fin : l'alerte
    /// reste à envoyer, et le plancher local prend l'heure du dernier envoi connu (`attendLaFinDuDelai`). Les autres : un
    /// message groupé dès `seuilGroupe`, sinon un message chacun.
    static func messagesDown(ids: [String], enCooldown: [String: TimeInterval], store: inout RuntimeStore,
                             catalogue: CatalogueAlertes, reglages: ReglagesAlertes) -> [MessagePrevu] {
        var alertables: [String] = []
        for id in ids {
            if let dernier = enCooldown[id] {
                var s = store.get(id)
                s.lastAlertTs = max(s.lastAlertTs, dernier)
                store.set(id, s)
            } else {
                alertables.append(id)
            }
        }
        guard !alertables.isEmpty else { return [] }
        if alertables.count >= reglages.seuilGroupe {
            let texte = TelegramClient.formatGroupedDownMessage(
                services: alertables.map { (nom: catalogue.nom($0), rawStatus: store.get($0).lastRawStatus) },
                cause: CauseCommune.phrase(causes: alertables.map(catalogue.cause), regles: catalogue.regles),
                source: reglages.source)
            return [MessagePrevu(genre: .down, ids: alertables, texte: texte)]
        }
        return alertables.map { id in
            MessagePrevu(genre: .down, ids: [id], texte: TelegramClient.formatDownMessage(
                serviceName: catalogue.nom(id), rawStatus: store.get(id).lastRawStatus, source: reglages.source))
        }
    }

    // MARK: « Revenu »

    /// Les « revenu » à envoyer maintenant, ou à retenir.
    ///
    /// - Candidat : mesuré `ok` ce cycle ET utilisateur prévenu de sa panne (`downAlertSent`). Rien d'autre ne fait un
    ///   « revenu » : c'est la règle 1.
    /// - Retenue : tant qu'un service PRÉVENU de la même cause n'est pas revenu (la panne commune n'est pas finie)
    ///   ET que le plus ancien retour a moins de `fenetreSecondes` (`statusSinceTs`, persisté).
    static func decisionRetour(store: RuntimeStore, mesures: [String], catalogue: CatalogueAlertes,
                               maintenant: TimeInterval, reglages: ReglagesAlertes) -> Decision {
        let candidats = catalogue.trier(mesures.filter { id in
            guard let s = store.states[id] else { return false }
            return s.status == "ok" && s.downAlertSent
        })
        guard !candidats.isEmpty else { return .rien }
        let causes = Set(candidats.map(catalogue.cause))
        let pasFini = catalogue.ordre.contains { id in
            guard let s = store.states[id] else { return false }
            return s.downAlertSent && s.status != "ok" && causes.contains(catalogue.cause(id))
        }
        let age = ageDuPlusAncien(candidats.compactMap { store.states[$0]?.statusSinceTs }, maintenant: maintenant)
        if pasFini && age < reglages.fenetreSecondes {
            return .retenir(ids: candidats, depuisSecondes: age)
        }
        return .envoyer(ids: candidats)
    }

    /// Les messages « revenu » de `ids`. `recovery_notify` coupé : drapeaux remis à faux sans message (l'utilisateur l'a voulu,
    /// ce n'est pas une perte). Un message groupé dès `seuilGroupe` : « Tout est revenu » si plus aucun service
    /// prévenu n'est en panne, sinon le compte et ce qui reste en panne.
    static func messagesRetour(ids: [String], store: inout RuntimeStore, catalogue: CatalogueAlertes,
                               maintenant: TimeInterval, reglages: ReglagesAlertes) -> [MessagePrevu] {
        guard !ids.isEmpty else { return [] }
        guard reglages.retourNotifie else {
            for id in ids {
                var s = store.get(id)
                s.downAlertSent = false
                store.set(id, s)
            }
            return []
        }
        if ids.count >= reglages.seuilGroupe {
            let revenus = Set(ids)
            let encore = catalogue.ordre.filter { id in
                guard !revenus.contains(id), let s = store.states[id] else { return false }
                return s.downAlertSent && s.status != "ok"
            }
            // Durée de la panne : de la première confirmation au dernier retour parmi ces services.
            let debuts = ids.compactMap { store.states[$0]?.lastDownTs }.filter { $0 > 0 }
            let fins = ids.compactMap { store.states[$0]?.statusSinceTs }.filter { $0 > 0 }
            let duree: TimeInterval? = {
                guard let d = debuts.min() else { return nil }
                return max(0, (fins.max() ?? maintenant) - d)
            }()
            let texte = TelegramClient.formatGroupedRecoveryMessage(
                nombre: ids.count, dureeSecondes: duree, encoreEnPanne: encore.map(catalogue.nom),
                source: reglages.source)
            return [MessagePrevu(genre: .retour, ids: ids, texte: texte)]
        }
        return ids.map { id in
            MessagePrevu(genre: .retour, ids: [id], texte: TelegramClient.formatRecoveryMessage(
                serviceName: catalogue.nom(id), rawStatus: store.get(id).lastRawStatus, source: reglages.source))
        }
    }

    // MARK: Issue d'un envoi

    /// Reporte l'issue d'un envoi sur les services dont parle le message.
    /// - down envoyé : l'utilisateur est prévenu (`downAlertSent`), plancher local du cooldown posé (`lastAlertTs`) ;
    /// - down en échec réseau : l'alerte reste à envoyer, rejouée au cycle suivant ;
    /// - down en cooldown : il attend la fin du délai ; notification coupée : retiré, sans drapeau ;
    /// - « revenu » envoyé ou coupé : l'épisode est clos ; en échec réseau : rejoué tant que le service reste ok.
    static func appliquer(_ issue: TelegramClient.AlertOutcome, a message: MessagePrevu, store: inout RuntimeStore,
                          maintenant: TimeInterval, source: String) {
        for id in message.ids {
            var s = store.get(id)
            switch (message.genre, issue) {
            case (.down, .sent):
                s.downAlertSent = true
                s.pendingDownAlert = false
                s.lastAlertTs = maintenant
                s.lastAlertSource = source
            case (.down, .failedToSend), (.down, .skippedCooldown):
                s.pendingDownAlert = true
            case (.down, .skippedDisabled):
                s.pendingDownAlert = false
            case (.retour, .failedToSend):
                break
            case (.retour, .sent), (.retour, .skippedCooldown), (.retour, .skippedDisabled):
                s.downAlertSent = false
            }
            store.set(id, s)
        }
    }

    // MARK: Panne massive (au-dessus du regroupement)

    /// Les services nommés par le message consolidé d'une panne massive (ou par « panne partiellement résorbée ») :
    /// leur alerte retenue ou rejouée ne part plus à part. Annoncée : l'utilisateur est prévenu, leur retour se dira dans la
    /// résolution consolidée (ou par le plan si elle ne part pas). Non annoncée (cooldown du message de masse) : personne
    /// n'est prévenu, donc l'alerte reste à envoyer ; elle part à part si le service est encore en panne après la masse.
    static func absorberDansPanneMassive(_ ids: [String], annoncee: Bool, store: inout RuntimeStore) {
        guard annoncee else { return }
        for id in ids {
            var s = store.get(id)
            s.pendingDownAlert = false
            s.downAlertSent = true
            store.set(id, s)
        }
    }

    /// La résolution consolidée (ou partielle) est PARTIE : ces services revenus n'ont plus de « revenu » à dire.
    static func clorePanneMassive(revenus ids: [String], store: inout RuntimeStore) {
        for id in ids {
            var s = store.get(id)
            s.downAlertSent = false
            store.set(id, s)
        }
    }

    // MARK: -

    /// Âge du plus ancien instant connu. Aucun instant (état écrit avant ces champs) : infini, rien n'est retenu.
    private static func ageDuPlusAncien(_ instants: [TimeInterval], maintenant: TimeInterval) -> TimeInterval {
        guard let plusAncien = instants.filter({ $0 > 0 }).min() else { return .infinity }
        return maintenant - plusAncien
    }
}
