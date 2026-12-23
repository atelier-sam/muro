// PasserelleAbonnement.swift
//
// La PASSERELLE d'un abonnement (V1.7 bis) : UNE connexion WebSocket que l'HÔTE ouvre vers un Home Assistant, pour qu'un
// changement arrive à la page Maison sans que personne ne relise rien. Au repos : une connexion ouverte, zéro requête.
//
// CE QU'ELLE FAIT, dans l'ordre : ouvre (`auth_required`), s'authentifie (le jeton lu à cet instant, jamais gardé), s'abonne
// aux seules entités AFFICHÉES (`subscribe_entities` filtré), dit « connectée » (l'hôte relit alors le plugin EN ENTIER : l'état
// d'avant la connexion est inconnu), puis, à chaque changement RÉEL du miroir, attend 300 ms de calme et rend le groupe.
// Tombée, elle rouvre à 1, 2, 4… 60 s. Un jeton refusé l'arrête net : HA bannit l'adresse après quelques échecs d'authentification.
//
// CE QU'ELLE NE FAIT PAS : aucune interrogation périodique (le seul réveil de repos est le ping de maintien, qui détecte une
// connexion morte après une mise en veille ou un changement de réseau), aucune horloge d'images, aucun jeton dans un rapport ni
// dans une phrase. Le plugin ne voit jamais la socket : il reçoit l'évènement comme DONNÉE sur son entrée.
//
// TESTABLE : le transport, l'heure et le sommeil sont injectés. Les essais jouent un serveur écrit à la main sur un transport
// factice, avec une horloge qu'ils font avancer à la main.

import Foundation

/// Une connexion WebSocket. Le vrai transport est `TransportURLSession` ; les essais posent un faux.
public protocol TransportWebSocket: Sendable {
    func envoyer(_ texte: String) async throws
    /// Le message suivant ; lève quand la connexion se ferme.
    func recevoir() async throws -> String
    func fermer()
}

public typealias FabriqueTransport = @Sendable (URL) -> TransportWebSocket

public actor PasserelleAbonnement {

    public enum Rapport: Equatable, Sendable {
        /// Connectée, authentifiée, abonnée : l'hôte relit le plugin en entier.
        case connectee
        /// Un groupe de changements, après l'antirebond. `evenement` : l'entrée du plugin (le miroir entier) ; `nil` quand elle
        /// dépasse la borne : l'hôte relit alors le plugin normalement.
        case changements(Set<String>, evenement: Data?)
        /// La connexion est tombée (une phrase, jamais le jeton) ; la prochaine tentative part dans `retard` secondes.
        case deconnectee(phrase: String, retard: TimeInterval)
        /// Le serveur a refusé le jeton : plus aucune tentative tant que `redemarrer()` n'est pas appelé.
        case jetonRefuse
    }

    public struct Configuration: Sendable {
        public var url: URL
        /// Le jeton, lu à CHAQUE ouverture (jamais gardé par la passerelle) ; `nil` : il n'est pas posé. Asynchrone : celui
        /// d'une connexion OAuth se rafraîchit d'abord (V2 §2.4f).
        public var jeton: @Sendable () async -> String?
        public var attributs: [String]
        public var entites: Set<String>
        public var delaiAntirebond: TimeInterval
        public var delaiPing: TimeInterval
        public var delaiPong: TimeInterval
        public var delaiPoignee: TimeInterval

        public init(url: URL, jeton: @escaping @Sendable () async -> String?, attributs: [String] = [], entites: Set<String> = [],
                    delaiAntirebond: TimeInterval = AntireboundEvenements.delaiParDefaut,
                    delaiPing: TimeInterval = 55, delaiPong: TimeInterval = 10, delaiPoignee: TimeInterval = 10) {
            self.url = url
            self.jeton = jeton
            self.attributs = attributs
            self.entites = entites
            self.delaiAntirebond = delaiAntirebond
            self.delaiPing = delaiPing
            self.delaiPong = delaiPong
            self.delaiPoignee = delaiPoignee
        }
    }

    private enum Echec: Error {
        case protocole
        case jetonAbsent
        case jetonRefuse
        case delai
        case fermee
        case redirection

        var phrase: String {
            switch self {
            case .protocole: "Le serveur n'a pas répondu comme un Home Assistant."
            case .jetonAbsent: "Le jeton n'est pas posé."
            case .jetonRefuse: "Le serveur a refusé le jeton."
            case .delai: "Le serveur n'a pas répondu à temps."
            case .fermee: "La connexion s'est fermée."
            case .redirection: "Le serveur a redirigé la connexion ailleurs : elle n'est pas suivie et le jeton n'a pas été envoyé."
            }
        }
    }

    private let config: Configuration
    private let fabrique: FabriqueTransport
    private let maintenant: @Sendable () -> Date
    private let dormir: @Sendable (TimeInterval) async throws -> Void
    private let rapporter: @Sendable (Rapport) -> Void

    private var miroir: MiroirEntites
    private var antirebond: AntireboundEvenements
    private var reconnexion = ReconnexionAbonnement()
    private var boucle: Task<Void, Never>?
    private var minuteur: Task<Void, Never>?
    private var transport: TransportWebSocket?
    private var prochainId = 1
    private var abonnement: Int?
    /// Les changements d'avant le premier évènement d'un abonnement sont ceux de l'instantané : l'hôte les a déjà par sa relecture.
    private var instantanePasLu = true
    /// Compte des messages reçus : le ping le compare à celui d'avant pour savoir si la connexion vit.
    private var signesDeVie = 0
    private var arretee = true

    public init(configuration: Configuration, fabrique: @escaping FabriqueTransport,
                maintenant: @escaping @Sendable () -> Date = { Date() },
                dormir: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                rapport: @escaping @Sendable (Rapport) -> Void) {
        self.config = configuration
        self.fabrique = fabrique
        self.maintenant = maintenant
        self.dormir = dormir
        self.rapporter = rapport
        self.miroir = MiroirEntites(suivies: configuration.entites, attributs: configuration.attributs)
        self.antirebond = AntireboundEvenements(delai: configuration.delaiAntirebond)
    }

    // MARK: Vie

    /// Ouvre la connexion (et la rouvre quand elle tombe). Sans effet si elle tourne déjà.
    public func demarrer() {
        guard boucle == nil else { return }
        arretee = false
        boucle = Task { [self] in await executer() }
    }

    /// Ferme tout : la page Maison n'est plus visible, ou l'exemplaire a disparu.
    public func arreter() {
        arretee = true
        boucle?.cancel()
        boucle = nil
        minuteur?.cancel()
        minuteur = nil
        transport?.fermer()
        transport = nil
        antirebond.vider()
        miroir.vider()
        abonnement = nil
    }

    /// Repart après un jeton refusé (la personne en a posé un autre).
    public func redemarrer() {
        arreter()
        reconnexion = ReconnexionAbonnement()
        demarrer()
    }

    /// Les entités que la page affiche ont changé : ce qui n'est plus affiché sort du miroir, et l'abonnement est refait pour
    /// ce qui est nouveau. Un ensemble identique ne fait rien.
    public func suivre(_ entites: Set<String>) async {
        guard entites != miroir.suivies else { return }
        let nouvelles = miroir.suivre(entites)
        guard !nouvelles.isEmpty, let t = transport, let ancien = abonnement else { return }
        // Une nouvelle liste = un nouvel abonnement ; l'ancien est fermé d'abord pour ne pas recevoir deux fois.
        abonnement = nil
        instantanePasLu = true
        let id = prendreId()
        try? await t.envoyer(HomeAssistantProtocole.desabonner(id: id, abonnement: ancien))
        await abonner(t)
    }

    public var entitesSuivies: Set<String> { miroir.suivies }

    // MARK: La boucle de connexion

    private func executer() async {
        while !Task.isCancelled && !arretee {
            let t = fabrique(config.url)
            transport = t
            let retard: TimeInterval
            let phrase: String
            do {
                try await session(t)
                // `session` ne rend la main qu'en levant : une connexion saine ne finit pas d'elle-même.
                throw Echec.fermee
            } catch is CancellationError {
                t.fermer()
                return
            } catch Echec.jetonRefuse {
                t.fermer()
                transport = nil
                abonnement = nil
                boucle = nil
                rapporter(.jetonRefuse)
                return
            } catch let e as Echec {
                phrase = e.phrase
                retard = reconnexion.echec()
            } catch is RedirectionRefusee {
                phrase = Echec.redirection.phrase
                retard = reconnexion.echec()
            } catch {
                phrase = "La connexion au serveur est tombée."
                retard = reconnexion.echec()
            }
            t.fermer()
            transport = nil
            abonnement = nil
            minuteur?.cancel()
            antirebond.vider()
            miroir.vider()
            guard !Task.isCancelled && !arretee else { return }
            rapporter(.deconnectee(phrase: phrase, retard: retard))
            do { try await dormir(retard) } catch { return }
        }
    }

    private func session(_ t: TransportWebSocket) async throws {
        // 1. La poignée de main : le serveur parle le premier.
        let accueil = try await recevoirAvecEcheance(t)
        guard case .authRequise = HomeAssistantProtocole.lire(accueil) else { throw Echec.protocole }
        guard let jeton = await config.jeton(), !jeton.isEmpty else { throw Echec.jetonAbsent }
        try await t.envoyer(HomeAssistantProtocole.auth(jeton: jeton))
        let verdict = try await recevoirAvecEcheance(t)
        switch HomeAssistantProtocole.lire(verdict) {
        case .authOk: break
        case .authInvalide: throw Echec.jetonRefuse
        default: throw Echec.protocole
        }
        // 2. L'abonnement aux seules entités affichées.
        instantanePasLu = true
        await abonner(t)

        let ping = Task { [self] in await boucleDePing(t) }
        defer { ping.cancel() }

        // 3. Ce que le serveur pousse, jusqu'à ce que la connexion tombe.
        while true {
            let texte = try await t.recevoir()
            signesDeVie += 1
            try Task.checkCancellation()
            traiter(HomeAssistantProtocole.lire(texte))
        }
    }

    private func abonner(_ t: TransportWebSocket) async {
        let id = prendreId()
        abonnement = id
        try? await t.envoyer(HomeAssistantProtocole.abonner(id: id, entites: miroir.suivies.sorted()))
    }

    private func prendreId() -> Int {
        defer { prochainId += 1 }
        return prochainId
    }

    private func traiter(_ m: HomeAssistantProtocole.Message) {
        switch m {
        case .resultat(let id, let succes) where id == abonnement:
            if succes {
                reconnexion.reussite()
                rapporter(.connectee)
            }
        case .evenement(let id, let e) where id == abonnement:
            let changees = miroir.appliquer(e)
            if instantanePasLu {
                // L'instantané initial remplit le miroir ; ce n'est pas un changement.
                instantanePasLu = false
                return
            }
            guard !changees.isEmpty else { return }
            antirebond.noter(changees, a: maintenant())
            // Après un calme, le service est dû à l'instant même (bord montant) : rendu ici, sans passer par un minuteur.
            if let e = antirebond.echeance, e <= maintenant() {
                minuteur?.cancel()
                minuteur = nil
                servir()
            } else {
                programmerLeService()
            }
        default:
            break
        }
    }

    // MARK: Le minuteur d'antirebond : UN réveil, à la date dite

    private func programmerLeService() {
        guard let echeance = antirebond.echeance else { return }
        minuteur?.cancel()
        let reste = max(echeance.timeIntervalSince(maintenant()), 0)
        minuteur = Task { [self] in
            do { try await dormir(reste) } catch { return }
            await servir()
        }
    }

    private func servir() {
        guard !arretee, let groupe = antirebond.prelever(a: maintenant()) else {
            // Réveillé trop tôt (un évènement est arrivé entre-temps) : l'échéance a reculé, un autre réveil est posé.
            if antirebond.echeance != nil, !arretee { programmerLeService() }
            return
        }
        rapporter(.changements(groupe, evenement: miroir.evenement(changees: groupe)))
    }

    // MARK: Le ping de maintien

    private func boucleDePing(_ t: TransportWebSocket) async {
        while !Task.isCancelled {
            do { try await dormir(config.delaiPing) } catch { return }
            let avant = signesDeVie
            let id = prendreId()
            do { try await t.envoyer(HomeAssistantProtocole.ping(id: id)) } catch { t.fermer(); return }
            do { try await dormir(config.delaiPong) } catch { return }
            // Pas un seul message depuis le ping : la connexion est morte (veille, changement de réseau). Elle se rouvre.
            if signesDeVie == avant { t.fermer(); return }
        }
    }

    // MARK: Lire avec échéance

    private func recevoirAvecEcheance(_ t: TransportWebSocket) async throws -> String {
        let delai = config.delaiPoignee
        let attente = dormir
        return try await withThrowingTaskGroup(of: String?.self) { groupe in
            groupe.addTask { try await t.recevoir() }
            groupe.addTask {
                try await attente(delai)
                return nil
            }
            defer { groupe.cancelAll() }
            guard let premier = try await groupe.next() else { throw Echec.fermee }
            guard let texte = premier else { t.fermer(); throw Echec.delai }
            return texte
        }
    }
}

// MARK: - Le vrai transport

/// Le serveur a répondu à la poignée de main par une redirection, que le transport ne suit PAS : le jeton n'est parti vers
/// aucune autre adresse. La passerelle en fait une phrase.
public struct RedirectionRefusee: Error, Sendable {}

/// Le délégué de la session du transport : refuse toute redirection de la poignée de main, et se souvient d'en avoir vu une.
/// Pourquoi : le jeton part par un MESSAGE, une fois la connexion ouverte. Une session qui suit la redirection y envoie ce
/// jeton à l'adresse que le serveur a désignée, qui peut être un autre hôte, ou la même en clair (`ws://`), alors que seul
/// le site déclaré par le manifeste (et en `wss`) a le droit de le recevoir (revue de 19e6b1d, A3).
private final class RefusDeRedirection: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let verrou = NSLock()
    private var _vue = false

    var redirectionVue: Bool { verrou.withLock { _vue } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        verrou.withLock { _vue = true }
        completionHandler(nil)   // nil : la redirection n'est pas suivie
    }
}

/// `URLSessionWebSocketTask`. Une session éphémère par connexion : rien n'est mis en cache, aucun cookie, aucun jeton gardé,
/// et aucune redirection suivie.
public final class TransportURLSession: TransportWebSocket, @unchecked Sendable {
    private let tache: URLSessionWebSocketTask
    private let session: URLSession
    private let refus: RefusDeRedirection

    public init(url: URL) {
        let r = RefusDeRedirection()
        refus = r
        let s = URLSession(configuration: .ephemeral, delegate: r, delegateQueue: nil)
        session = s
        tache = s.webSocketTask(with: url)
        tache.maximumMessageSize = HomeAssistantProtocole.messageMax
        tache.resume()
    }

    public func envoyer(_ texte: String) async throws {
        do { try await tache.send(.string(texte)) } catch { throw erreur(error) }
    }

    public func recevoir() async throws -> String {
        do {
            switch try await tache.receive() {
            case .string(let s): return s
            case .data(let d): return String(decoding: d, as: UTF8.self)
            @unknown default: return ""
            }
        } catch {
            throw erreur(error)
        }
    }

    /// Une connexion qui échoue après une redirection refusée n'est pas « tombée » : le serveur l'a déplacée, et le dit.
    private func erreur(_ e: Error) -> Error { refus.redirectionVue ? RedirectionRefusee() : e }

    public func fermer() {
        tache.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    public static let fabrique: FabriqueTransport = { TransportURLSession(url: $0) }
}
