// Service.swift
//
// Vue jointe : ServiceMeta (config statique) + ServiceState (runtime).
// C'est ce que les Views consomment — pas besoin de manipuler les deux
// modèles séparément côté UI. `public` : consommé par l'UI de l'app fusionnée.

import Foundation

/// Vue jointe meta + state d'un service.
public struct Service: Identifiable, Hashable, Sendable {
    public let id: String
    public let meta: ServiceMeta
    public let state: ServiceState?

    public init(id: String, meta: ServiceMeta, state: ServiceState?) {
        self.id = id
        self.meta = meta
        self.state = state
    }

    /// Au-delà de ce délai sans nouveau check, le dernier état connu est
    /// considéré PÉRIMÉ : on ne PEUT plus affirmer qu'il est encore vrai.
    /// Miroir du seuil « non vérifié depuis X » côté dashboard (300s).
    public static let staleThreshold: TimeInterval = 300

    /// Fraîcheur du dernier check — sépare « on sait » de « on ne sait pas ».
    public enum Freshness: Equatable, Sendable {
        case neverProbed              // jamais sondé (state nil / last_check_ts==0)
        case fresh                    // vérifié récemment
        case stale(ageSeconds: Int)   // pas vérifié depuis > staleThreshold
    }

    /// Vrai si le service est encore "neuf" (jamais polled). State == nil ou
    /// last_check_ts == 0.
    public var isFresh: Bool {
        guard let s = state else { return true }
        return s.lastCheckTs == 0
    }

    /// État affiché : ServiceState.Status réel ou .ok par défaut si fresh.
    /// ⚠️ NE PAS utiliser seul pour la couleur — un service jamais sondé renvoie
    /// `.ok` ici (défaut), d'où le faux vert. La VÉRITÉ couleur passe par
    /// `severity(now:)`, qui croise displayStatus AVEC la fraîcheur.
    public var displayStatus: ServiceState.Status {
        state?.status ?? .ok
    }

    /// Fraîcheur du dernier check à l'instant `now`. Pure (testable).
    public func freshness(now: Date = Date()) -> Freshness {
        guard let s = state, s.lastCheckTs > 0 else { return .neverProbed }
        let age = now.timeIntervalSince1970 - s.lastCheckTs
        if age > Self.staleThreshold { return .stale(ageSeconds: Int(age)) }
        return .fresh
    }

    /// Couleur sémantique : status réel CROISÉ avec la fraîcheur. Jamais de
    /// faux vert — un check jamais fait ou périmé devient `.unknown` (gris).
    /// Une alerte déjà connue (down/pending) est CONSERVÉE même périmée
    /// (fail-loud : on n'efface pas une panne au profit d'un « inconnu »).
    public func severity(now: Date = Date()) -> Severity {
        let base: Severity
        switch displayStatus {
        case .ok: base = .nominal
        case .downPending: base = .warning
        case .down: base = meta.critical ? .critical : .warning
        }
        switch freshness(now: now) {
        case .fresh:
            return base
        case .neverProbed, .stale:
            // Pas de mesure fiable courante. Si le dernier état connu était une
            // ALERTE (down/pending persisté), on la CONSERVE (fail-loud : jamais
            // de panne masquée en « inconnu ») ; sinon on n'affirme pas « ok »
            // → inconnu (gris), jamais de faux vert.
            return base == .nominal ? .unknown : base
        }
    }

    /// Couleur sémantique pour le status + criticité, évaluée maintenant.
    /// Pour un rendu qui doit « vieillir » sans nouveau fichier, préférer
    /// `severity(now:)` avec un `now` qui tick (cf StateStore.now).
    public var statusSeverity: Severity { severity() }

    /// Nature de l'échec, pour distinguer une cible JOIGNABLE MAIS LENTE
    /// (timeout applicatif = serveur probablement surchargé) d'une cible
    /// INJOIGNABLE (rien ne répond). Sans ça, une saturation CPU passe pour une
    /// simple « déconnexion ». (F8)
    ///
    /// Logique inversée et robuste (≠ liste de mots-clés fragile) : la SURCHARGE
    /// est le cas étroit — seul un timeout HTTP/applicatif la prouve (le
    /// handshake TCP a abouti, la cible répond mais trop lentement). Un timeout
    /// TCP brut = pas de SYN-ACK = injoignable. Un code HTTP reçu (4xx/5xx) =
    /// la cible répond → erreur applicative, pas injoignabilité. Tout le reste
    /// d'un service down = aucune réponse exploitable = injoignable.
    public enum FailureKind: Sendable { case timeout, unreachable, httpError, other }

    public var failureKind: FailureKind? {
        guard displayStatus != .ok, let raw = state?.lastRawStatus.lowercased() else { return nil }
        // « Le moniteur n'a pas pu vérifier » (SSH KO, réponse illisible, config) :
        // la nature de la panne CIBLE est inconnue → pas de hint (le raw l'explique).
        if raw.contains("ssh error") || raw.contains("illisible") || raw.contains("config error") {
            return .other
        }
        // Surcharge : timeout HTTP/applicatif uniquement (un timeout TCP brut est
        // une injoignabilité, pas une lenteur).
        if raw.contains("timeout") && !raw.hasPrefix("tcp") { return .timeout }
        // Réponse HTTP applicative reçue (code > 0) → erreur serveur, pas réseau.
        if let code = state?.lastStatusCode, code > 0 { return .httpError }
        // Reste d'un service DOWN = rien d'exploitable = injoignable.
        return .unreachable
    }

    /// Indice humain court ajouté à la ligne de status pour qualifier la panne.
    /// (Le code HTTP brut, lui, est déjà parlant → pas de hint pour httpError.)
    public var failureHint: String? {
        switch failureKind {
        case .timeout:     return "lent — surchargé ?"
        case .unreachable: return "injoignable"
        case .httpError, .other, .none: return nil
        }
    }

    public enum Severity: Sendable {
        case nominal     // tout va bien (et vérifié récemment)
        case warning     // dégradé ou non-critique tombé
        case critical    // critique tombé
        case unknown     // jamais sondé ou périmé : on NE SAIT PAS (≠ vert)
    }
}
