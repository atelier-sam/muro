// ClientOAuth.swift
//
// Le client OAuth de l'application (PLAN V2 §2.4) : mène l'autorisation entière (navigateur, retour local, échange),
// garde les jetons au trousseau, et rend un jeton d'accès VALABLE à qui en a besoin (rafraîchi au besoin, un seul
// rafraîchissement à la fois).
//
// Le jeton ne sort d'ici que par `jetonValable()`, vers l'appelant qui pose l'en-tête `Authorization` d'une requête
// vers un site déclaré. Rien n'est journalisé, aucune phrase ne porte de valeur.

import Foundation

// MARK: - Où vivent les jetons

/// Le rangement des jetons d'UNE connexion. Les trois valeurs (accès, rafraîchissement, échéance) s'écrivent en UNE
/// fois : un rafraîchissement à moitié écrit laisserait un jeton d'accès neuf avec un rafraîchissement déjà remplacé.
public protocol RangementOAuth: Sendable {
    func lire() -> JetonsOAuth?
    func ecrire(_ jetons: JetonsOAuth) -> Bool
    func effacer()
}

/// Au trousseau, un élément par connexion : `service` (celui de l'application, ou celui d'un exemplaire de plugin) et
/// `compte` (le nom de la connexion), valeur = les jetons en JSON.
public struct RangementOAuthTrousseau: RangementOAuth {
    public let service: String
    public let compte: String

    public init(service: String, compte: String) { self.service = service; self.compte = compte }

    /// Une connexion portée par l'application elle-même, rangée dans le service du Dashboard.
    public static func duDashboard(compte: String) -> RangementOAuthTrousseau {
        RangementOAuthTrousseau(service: Keychain.service, compte: compte)
    }

    public func lire() -> JetonsOAuth? {
        guard let brut = Keychain.get(compte, service: service) else { return nil }
        return try? JSONDecoder().decode(JetonsOAuth.self, from: Data(brut.utf8))
    }

    public func ecrire(_ jetons: JetonsOAuth) -> Bool {
        guard let d = try? JSONEncoder().encode(jetons) else { return false }
        return Keychain.set(String(decoding: d, as: UTF8.self), account: compte, service: service)
    }

    public func effacer() { Keychain.delete(compte, service: service) }

    /// Posé ? (sans lire la valeur)
    public var estPose: Bool { Keychain.exists(compte, service: service) }
}

/// En mémoire, pour les bancs.
public final class RangementOAuthMemoire: RangementOAuth, @unchecked Sendable {
    private let verrou = NSLock()
    private var jetons: JetonsOAuth?
    private let refuserEcriture: Bool
    public private(set) var ecritures = 0

    public init(_ jetons: JetonsOAuth? = nil, refuserEcriture: Bool = false) {
        self.jetons = jetons; self.refuserEcriture = refuserEcriture
    }

    public func lire() -> JetonsOAuth? { verrou.withLock { jetons } }
    public func ecrire(_ j: JetonsOAuth) -> Bool {
        verrou.withLock {
            guard !refuserEcriture else { return false }
            ecritures += 1; jetons = j; return true
        }
    }
    public func effacer() { verrou.withLock { jetons = nil } }
}

// MARK: - La génération d'un compte

/// Le compteur de génération d'UN compte du trousseau (service + nom), PARTAGÉ par tous les clients qui s'y succèdent.
///
/// Pourquoi partagé et pas un compteur par client : quand la déclaration d'une connexion change, un client NEUF prend la place
/// de l'ancien, et les deux écrivent au MÊME élément du trousseau. L'ancien peut encore avoir un rafraîchissement en vol ;
/// si sa réponse (des jetons de l'ancienne déclaration, ou un `invalid_grant`) arrive avant qu'il ait été prévenu, elle
/// écrase ou efface les jetons que le neuf vient d'obtenir (revue Codex de 19e6b1d, constat A1). Le compteur est donc avancé
/// de façon SYNCHRONE à la substitution, avant que le neuf ne soit visible, et chaque client le relit sous le verrou au moment
/// d'écrire ou d'effacer : un client d'une génération passée n'écrit ni n'efface rien.
///
/// Une classe sous verrou et pas un acteur : l'avance doit se faire sans attendre (la fonction qui substitue ou purge n'est
/// pas asynchrone), et le contrôle et l'écriture doivent former UN geste (un acteur les séparerait par un point de suspension).
/// Le verrou est tenu pendant l'appel au trousseau : `avancer` ne rend la main qu'une fois terminée l'écriture déjà commencée
/// par un client d'une génération passée, et plus aucune ne démarre ensuite.
public final class GenerationCompte: @unchecked Sendable {
    private let verrou = NSLock()
    private var valeur = 0

    public init() {}

    public func courante() -> Int { verrou.withLock { valeur } }

    /// Passe à la génération suivante : tout ce qui a été lancé sous la précédente est périmé.
    @discardableResult
    public func avancer() -> Int { verrou.withLock { valeur += 1; return valeur } }

    /// Exécute `corps` (une écriture ou un effacement du trousseau) SEULEMENT si `epoque` est encore la génération courante.
    /// `nil` : l'appelant est périmé, rien n'a été fait.
    public func siCourante<T>(_ epoque: Int, _ corps: () -> T) -> T? {
        verrou.withLock { valeur == epoque ? corps() : nil }
    }

    /// Comme `siCourante`, et la génération avance dans le même geste (une autorisation qui range ses jetons rend périmé
    /// tout rafraîchissement lancé avant elle).
    public func avancerSiCourante<T>(_ epoque: Int, _ corps: () -> T) -> T? {
        verrou.withLock {
            guard valeur == epoque else { return nil }
            valeur += 1
            return corps()
        }
    }
}

// MARK: - Le client

public actor ClientOAuth {
    public static let echeanceRequete: TimeInterval = 10
    public static let echeanceAutorisation: Duration = .seconds(300)
    /// Un jeton qui expire dans moins d'une minute se rafraîchit d'abord.
    public static let marge: TimeInterval = 60

    public let config: ConfigOAuth
    private let rangement: any RangementOAuth
    private let session: URLSession
    private let horloge: @Sendable () -> Date
    private var rafraichissementEnCours: Task<Result<String, EchecOAuth>, Never>?
    private var autorisationEnCours: Task<Result<JetonsOAuth, EchecOAuth>, Never>?
    /// La génération du COMPTE (voir `GenerationCompte`) : avance à chaque « Déconnecter », à chaque autorisation écrite et à
    /// chaque substitution du client. Un rafraîchissement ou une autorisation partis sous une autre génération ne touchent
    /// plus au rangement (revue Codex du 25/11/2026 : une réponse de rafraîchissement encore en vol réécrivait les jetons que
    /// « Déconnecter » venait d'effacer, et un `invalid_grant` de l'ancienne connexion effaçait ceux d'une reconnexion faite
    /// entre-temps ; revue de 19e6b1d : la même chose entre deux CLIENTS du même compte, d'où une génération qu'ils
    /// partagent). Toute écriture se fait sur l'acteur ET sous le verrou de la génération, jamais dans une tâche détachée.
    private let compte: GenerationCompte

    private let echeance: TimeInterval

    /// `session` nil : celle des sondes (sans cookie, sans cache, sans redirection suivie). `echeanceRequete` ne se
    /// raccourcit que dans les bancs. `compte` : la génération du compte, partagée avec le client que celui-ci remplace
    /// (`ConnexionsPlugins`) ; seul, un client a la sienne.
    public init(config: ConfigOAuth, rangement: any RangementOAuth, session: URLSession? = nil,
                horloge: @escaping @Sendable () -> Date = { Date() },
                echeanceRequete: TimeInterval = ClientOAuth.echeanceRequete,
                compte: GenerationCompte = GenerationCompte()) {
        self.config = config; self.rangement = rangement; self.session = session ?? ProbeSession.http
        self.horloge = horloge; self.echeance = echeanceRequete; self.compte = compte
    }

    /// Une connexion est posée (des jetons existent, valables ou non).
    public var estConnecte: Bool { rangement.lire() != nil }

    /// Oublie la connexion (« Déconnecter »). Le fournisseur garde l'autorisation : la personne la retire chez lui.
    /// La génération avance AVANT l'effacement : une écriture tardive d'un rafraîchissement n'a plus le droit de le défaire.
    public func deconnecter() {
        compte.avancer()
        liberer()
        rangement.effacer()
    }

    /// Ce client ne sert plus (sa déclaration a changé, ou son exemplaire est retiré) : l'autorisation qu'il avait ouverte
    /// s'arrête et son rafraîchissement n'est plus attendu. Rien n'est écrit ni effacé ici, et la génération n'avance pas :
    /// celui qui remplace ce client l'a déjà avancée, de façon synchrone, avant de le poser. Ce qui empêche une écriture
    /// tardive, c'est cette génération, pas cet appel.
    public func liberer() {
        autorisationEnCours?.cancel()
        autorisationEnCours = nil
        rafraichissementEnCours = nil
    }

    // MARK: Autorisation

    /// L'autorisation entière : un récepteur local, l'adresse ouverte dans le navigateur (`ouvrir`, qui rend `false` si
    /// rien ne s'est ouvert), l'attente du retour, l'échange du code, l'écriture au trousseau. Une seconde demande
    /// pendant la première annule la première : c'est la dernière fenêtre ouverte qui compte.
    public func autoriser(echeance: Duration = ClientOAuth.echeanceAutorisation,
                          ouvrir: @escaping @Sendable (URL) async -> Bool) async -> Result<JetonsOAuth, EchecOAuth> {
        // Une demande déjà annulée qui arrive en retard n'annule pas celle qui l'a remplacée.
        guard !Task.isCancelled else { return .failure(.annulee) }
        autorisationEnCours?.cancel()
        let gen = compte.courante()
        let tache = Task { [config, session, horloge, echeanceRequete = self.echeance] in
            await Self.mener(config: config, session: session, horloge: horloge,
                             echeance: echeance, echeanceRequete: echeanceRequete, ouvrir: ouvrir)
        }
        autorisationEnCours = tache
        let r = await withTaskCancellationHandler { await tache.value } onCancel: { tache.cancel() }
        guard case .success(let jetons) = r else { return r }
        // Déconnectée (génération changée), remplacée par une autre autorisation (ce n'est plus LA tâche en cours, même
        // si elle avait fini avant d'être annulée), ou abandonnée pendant l'échange : rien ne s'écrit.
        guard !Task.isCancelled, autorisationEnCours == tache, compte.courante() == gen else { return .failure(.annulee) }
        autorisationEnCours = nil
        rafraichissementEnCours = nil
        // La génération avance et les jetons s'écrivent dans UN geste : un rafraîchissement de l'ancienne connexion, encore
        // en vol, n'écrira plus rien, et rien n'a pu s'intercaler entre le contrôle et l'écriture.
        guard let ecrit = compte.avancerSiCourante(gen, { rangement.ecrire(jetons) }) else { return .failure(.annulee) }
        return ecrit ? .success(jetons) : .failure(.trousseau)
    }

    /// Le navigateur, le retour, l'échange : RIEN n'est écrit ici (c'est `autoriser`, sur l'acteur, qui écrit).
    private static func mener(config: ConfigOAuth, session: URLSession, horloge: @escaping @Sendable () -> Date,
                              echeance: Duration, echeanceRequete: TimeInterval,
                              ouvrir: @Sendable (URL) async -> Bool) async -> Result<JetonsOAuth, EchecOAuth> {
        guard let defi = DefiPKCE.nouveau(), let etat = AleaOAuth.etat() else { return .failure(.alea) }
        let recepteur: RecepteurRetourOAuth
        switch await RecepteurRetourOAuth.ouvrir(etat: etat) {
        case .success(let r): recepteur = r
        case .failure(let e): return .failure(e)
        }
        defer { recepteur.fermer() }
        let redirection = recepteur.adresseRetour
        guard let url = OAuth.urlAutorisation(config, redirection: redirection, etat: etat, defi: defi) else {
            return .failure(.reponseIllisible)
        }
        guard await ouvrir(url) else { return .failure(Task.isCancelled ? .annulee : .navigateur) }
        guard let issue = await recepteur.attendre(echeance: echeance) else {
            return .failure(Task.isCancelled ? .annulee : .delaiAutorisation)
        }
        guard !Task.isCancelled else { return .failure(.annulee) }
        switch issue {
        case .refus(let code):
            return .failure(code == "access_denied" ? .refusParLaPersonne : .refusFournisseur(code))
        case .code(let code):
            let requete = OAuth.requeteEchange(config, code: code, redirection: redirection, defi: defi)
            let r = await envoyer(requete, session: session, echeance: echeanceRequete, maintenant: horloge, precedent: nil)
            guard case .success = r else { return r }
            return Task.isCancelled ? .failure(.annulee) : r
        }
    }

    // MARK: Jeton valable

    /// Le jeton d'accès à poser dans un en-tête, valable au moins une minute encore. Un seul rafraîchissement à la
    /// fois : dix requêtes qui trouvent le jeton expiré attendent la même réponse du fournisseur. `invalid_grant` efface
    /// la connexion (le fournisseur ne la reconnaît plus : on ne réessaie pas, on la dit à reconnecter).
    public func jetonValable() async -> Result<String, EchecOAuth> {
        guard let jetons = rangement.lire() else { return .failure(.nonConnecte) }
        if jetons.valable(a: horloge(), marge: Self.marge) { return .success(jetons.acces) }
        if let enCours = rafraichissementEnCours { return await enCours.value }
        guard let rafraichissement = jetons.rafraichissement else { return .failure(.pasDeRafraichissement) }
        let gen = compte.courante()
        let tache = Task { [config, session, horloge, echeance] () -> Result<String, EchecOAuth> in
            let requete = OAuth.requeteRafraichissement(config, rafraichissement: rafraichissement)
            let r = await Self.envoyer(requete, session: session, echeance: echeance, maintenant: horloge,
                                       precedent: rafraichissement)
            return await self.conclureRafraichissement(r, generation: gen)
        }
        rafraichissementEnCours = tache
        let r = await tache.value
        // Seulement si c'est encore LE rafraichissement en cours : « Déconnecter » ou une autorisation a pu en lancer un autre.
        if rafraichissementEnCours == tache { rafraichissementEnCours = nil }
        return r
    }

    /// Range ce qu'un rafraichissement a obtenu, sur l'acteur, et seulement si la connexion est encore celle qui l'a lancé.
    /// Le contrôle de la génération et l'écriture (ou l'effacement) sont UN geste sous le verrou du compte : un client que
    /// « Déconnecter », une autorisation ou une substitution a périmé n'écrit ni n'efface rien, même si sa réponse arrive
    /// à l'instant où l'on écrit pour un autre.
    private func conclureRafraichissement(_ r: Result<JetonsOAuth, EchecOAuth>,
                                          generation gen: Int) -> Result<String, EchecOAuth> {
        let issue = compte.siCourante(gen) { () -> Result<String, EchecOAuth> in
            switch r {
            case .success(let neufs):
                return rangement.ecrire(neufs) ? .success(neufs.acces) : .failure(.trousseau)
            // Le fournisseur ne reconnaît plus l'autorisation (`invalid_grant`) ou l'application (`invalid_client`) : ces
            // jetons ne serviront plus. Les garder ferait retenter un rafraîchissement perdu à chaque demande.
            case .failure(let e) where e == .autorisationRetiree || e == .clientRefuse:
                rangement.effacer()
                return .failure(e)
            case .failure(let e):
                return .failure(e)
            }
        }
        return issue ?? .failure(.nonConnecte)
    }

    // MARK: Réseau

    /// Une requête vers le point de jeton : session sans cookie ni cache ni redirection, échéance TOTALE de 10 s, corps
    /// lu au fil de l'eau et coupé au-delà de 64 Ko (le point de jeton d'une connexion déclarée vient d'un manifeste : un
    /// serveur hostile ne fait pas gonfler la mémoire de l'application).
    static func envoyer(_ requete: URLRequest, session: URLSession, echeance: TimeInterval,
                        maintenant: @escaping @Sendable () -> Date, precedent: String?) async -> Result<JetonsOAuth, EchecOAuth> {
        enum Issue: Sendable { case lu(Result<JetonsOAuth, EchecOAuth>), echeance }
        let delai = Duration.seconds(echeance)
        let issue = await withTaskGroup(of: Issue.self) { groupe -> Issue in
            groupe.addTask { .lu(await lire(requete, session: session, maintenant: maintenant, precedent: precedent)) }
            groupe.addTask {
                try? await Task.sleep(for: delai, clock: SuspendingClock())
                return .echeance
            }
            defer { groupe.cancelAll() }
            return await groupe.next() ?? .echeance
        }
        switch issue {
        case .lu(let r): return r
        case .echeance: return .failure(Task.isCancelled ? .annulee : .delaiDepasse)
        }
    }

    private static func lire(_ requete: URLRequest, session: URLSession, maintenant: @Sendable () -> Date,
                             precedent: String?) async -> Result<JetonsOAuth, EchecOAuth> {
        do {
            let (flux, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .failure(.reponseIllisible) }
            var corps = Data()
            for try await octet in flux {
                corps.append(octet)
                if corps.count > OAuth.borneReponse { return .failure(.reponseIllisible) }
            }
            return OAuth.decoderJetons(statut: http.statusCode, corps: corps, maintenant: maintenant(), precedent: precedent)
        } catch is CancellationError {
            return .failure(.annulee)
        } catch let e as URLError where e.code == .cancelled {
            return .failure(.annulee)
        } catch let e as URLError where e.code == .timedOut {
            return .failure(.delaiDepasse)
        } catch {
            return .failure(.injoignable)
        }
    }
}
