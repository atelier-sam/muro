// ConnexionsPlugins.swift
//
// Les connexions OAuth DÉCLARÉES par un plugin (PLAN V2 §2.4f). Un `secrets[].oauth2` du manifeste devient, pour chaque
// exemplaire, une connexion que l'APPLICATION mène (le navigateur de la personne, PKCE, `ClientOAuth`) ; son jeton
// d'accès est rafraîchi juste avant chaque requête qui le porte (`JetonsPlugin.entetesConnectes`), et ni le plugin ni sa
// réponse ne le voient jamais.
//
// Où vivent les jetons : au trousseau, dans le service de l'exemplaire (`JetonsPlugin.service`), compte `oauth2:<nom>`.
// Un nom de jeton ne porte jamais « : » (`ReglagePlugin.cleValide`) : une connexion ne se lit pas comme un jeton collé, et
// retirer l'exemplaire l'efface avec ses jetons (`JetonsPlugin.effacerTout`).
//
// Ce qui est rangé : les jetons ET l'empreinte de la déclaration qui les a obtenus (autorisation, point de jeton,
// identifiant d'application, portées). Une déclaration changée par une mise à jour du plugin ne retrouve PAS les jetons
// de l'ancienne : un rafraîchissement ne part jamais vers un point de jeton avec lequel la personne ne s'est pas
// connectée. Elle se reconnecte, c'est dit (« La connexion … n'est pas faite »).
//
// Un seul `ClientOAuth` par connexion : c'est lui qui garantit UN rafraîchissement à la fois pour tout ce qui demande
// le jeton de cet exemplaire (lecture, boîte, commandes, abonnement).

import Foundation
import CryptoKit

// MARK: - Le rangement d'une connexion de plugin

/// Au trousseau, l'enveloppe { empreinte, jetons } en UN élément : la déclaration et les jetons s'écrivent ensemble.
public struct RangementOAuthPlugin: RangementOAuth {
    public let service: String
    public let compte: String
    /// L'empreinte de la déclaration en vigueur. Des jetons rangés sous une autre empreinte sont absents pour elle.
    public let empreinte: String

    public init(service: String, compte: String, empreinte: String) {
        self.service = service; self.compte = compte; self.empreinte = empreinte
    }

    private struct Enveloppe: Codable {
        let empreinte: String
        let jetons: JetonsOAuth
    }

    public func lire() -> JetonsOAuth? {
        guard let brut = Keychain.get(compte, service: service),
              let e = try? JSONDecoder().decode(Enveloppe.self, from: Data(brut.utf8)),
              e.empreinte == empreinte else { return nil }
        return e.jetons
    }

    public func ecrire(_ jetons: JetonsOAuth) -> Bool {
        guard let d = try? JSONEncoder().encode(Enveloppe(empreinte: empreinte, jetons: jetons)) else { return false }
        return Keychain.set(String(decoding: d, as: UTF8.self), account: compte, service: service)
    }

    public func effacer() { Keychain.delete(compte, service: service) }
}

// MARK: - Les clients vivants

/// Les clients OAuth vivants, UN par compte (service + nom), dans un registre à verrou et non dans l'acteur : substituer un
/// client et purger ceux d'un exemplaire doivent se DÉCIDER de façon synchrone, au moment de l'appel. Dans un acteur, la purge
/// d'un exemplaire retiré partait dans une tâche et regardait le dictionnaire plus tard : si l'exemplaire avait été recréé sous
/// le même identifiant entre-temps, elle déconnectait le client du NEUF (revue Codex de 19e6b1d, constat A2). Ici, la purge
/// emporte les clients qui existent à l'appel, avance leur génération (`GenerationCompte`) et ne regarde plus jamais le registre.
///
/// Chaque entrée porte la génération de son compte. Le client qui en remplace un autre la reçoit : elle est avancée dans la même
/// section critique que la substitution, avant que le neuf ne soit visible.
final class RegistreConnexions: @unchecked Sendable {
    struct Cle: Hashable {
        let service: String
        let nom: String
    }

    private struct Entree {
        let empreinte: String
        let client: ClientOAuth
        let compte: GenerationCompte
    }

    /// Le client à utiliser, et celui qu'il remplace (à libérer par l'appelant, hors du verrou : c'est un acteur).
    struct Obtenu {
        let client: ClientOAuth
        let remplace: ClientOAuth?
    }

    private let verrou = NSLock()
    private var entrees: [Cle: Entree] = [:]

    /// Le client de cette déclaration. Une autre déclaration en place : sa génération avance (ce qu'il a en vol est périmé
    /// avant même que le neuf existe pour un autre appelant), puis `creer` fabrique le neuf avec cette même génération.
    func obtenir(_ cle: Cle, empreinte: String, creer: (GenerationCompte) -> ClientOAuth) -> Obtenu {
        verrou.withLock {
            let ancien = entrees[cle]
            if let ancien, ancien.empreinte == empreinte { return Obtenu(client: ancien.client, remplace: nil) }
            let compte = ancien?.compte ?? GenerationCompte()
            if ancien != nil { compte.avancer() }
            let neuf = creer(compte)
            entrees[cle] = Entree(empreinte: empreinte, client: neuf, compte: compte)
            return Obtenu(client: neuf, remplace: ancien?.client)
        }
    }

    /// Retire le client d'un compte et périme tout ce qu'il avait en vol. Un compte sans client : rien à rendre, mais
    /// `effacement` s'exécute quand même (le trousseau peut garder des jetons sans client vivant).
    ///
    /// `effacement` (l'effacement du trousseau de ce compte) s'exécute SOUS LE VERROU, juste après le retrait : un retrait
    /// suivi d'un effacement en deux gestes laissait `obtenir` fabriquer, entre les deux, un client NEUF pour une lecture
    /// encore en vol, d'une génération neuve donc courante ; il lisait les anciens jetons, lançait un rafraîchissement, et
    /// sa réponse RÉÉCRIVAIT, après l'effacement, des jetons pour un exemplaire retiré (relecture de 3c067ac). Ici,
    /// `obtenir` attend la fin de l'effacement : le client neuf naît sur un trousseau vide.
    ///
    /// Deux règles pour `effacement` : l'ORDRE des verrous est registre, puis génération d'un compte (`avancer`), jamais
    /// l'inverse ; et il ne rappelle JAMAIS le registre (le verrou n'est pas récursif : ce serait un blocage).
    func retirer(_ cle: Cle, effacement: () -> Void = {}) -> ClientOAuth? {
        verrou.withLock {
            let e = entrees.removeValue(forKey: cle)
            e?.compte.avancer()
            effacement()
            return e?.client
        }
    }

    /// Retire CHAQUE client d'un service (y compris celui d'un jeton que le manifeste ne déclare plus) et périme ce qu'ils
    /// avaient en vol. Le tri se fait ici, sous le verrou : un client créé après cet appel n'en fait pas partie. Mêmes
    /// règles que `retirer` pour `effacement`, qui s'exécute sous le verrou, après le retrait de tous.
    func retirerTout(service: String, effacement: () -> Void = {}) -> [ClientOAuth] {
        verrou.withLock {
            var pris: [ClientOAuth] = []
            for cle in entrees.keys where cle.service == service {
                guard let e = entrees.removeValue(forKey: cle) else { continue }
                e.compte.avancer()
                pris.append(e.client)
            }
            effacement()
            return pris
        }
    }
}

// MARK: - Les connexions

public actor ConnexionsPlugins {
    public static let commun = ConnexionsPlugins()

    /// Le compte d'une connexion dans le service de l'exemplaire.
    public static let prefixeCompte = "oauth2:"
    /// Un jeton d'accès plus long n'est pas posé dans un en-tête (un JWT de fournisseur dépasse rarement 2 Ko).
    public static let borneJetonAcces = 4_096

    /// Fabrique le rangement d'une connexion : le trousseau en production, la mémoire dans les bancs.
    public typealias Fabrique = @Sendable (_ service: String, _ compte: String, _ empreinte: String) -> any RangementOAuth

    private let fabrique: Fabrique
    private let session: URLSession?
    private let echeanceRequete: TimeInterval
    private let horloge: @Sendable () -> Date
    private let configuration: @Sendable (OAuth2Plugin) -> ConfigOAuth?
    private let registre = RegistreConnexions()
    private let avantLiberation: (@Sendable () async -> Void)?
    private let avantPurge: (@Sendable () async -> Void)?
    private let entreRetraitEtEffacement: (@Sendable () -> Void)?

    /// `session` nil : celle des sondes. `echeanceRequete`, `horloge` et `configuration` ne se changent que dans les bancs
    /// (un manifeste n'accepte que des adresses https : le banc redirige le point de jeton vers son serveur local, l'empreinte
    /// reste celle de la déclaration). `avantLiberation`, `avantPurge` et `entreRetraitEtEffacement` aussi : ils suspendent,
    /// dans un banc, l'instant où l'ancien client va être libéré (juste après que le neuf est posé), celui où la purge
    /// différée d'un exemplaire va s'exécuter, et celui qui sépare, dans le retrait d'un exemplaire, le retrait de ses
    /// clients de l'effacement de son trousseau, pour y faire arriver ce que la course produirait par malchance.
    public init(session: URLSession? = nil, echeanceRequete: TimeInterval = ClientOAuth.echeanceRequete,
                horloge: @escaping @Sendable () -> Date = { Date() },
                configuration: @escaping @Sendable (OAuth2Plugin) -> ConfigOAuth? = { $0.config },
                fabrique: @escaping Fabrique = { RangementOAuthPlugin(service: $0, compte: $1, empreinte: $2) },
                avantLiberation: (@Sendable () async -> Void)? = nil,
                avantPurge: (@Sendable () async -> Void)? = nil,
                entreRetraitEtEffacement: (@Sendable () -> Void)? = nil) {
        self.session = session; self.echeanceRequete = echeanceRequete; self.horloge = horloge
        self.configuration = configuration; self.fabrique = fabrique
        self.avantLiberation = avantLiberation; self.avantPurge = avantPurge
        self.entreRetraitEtEffacement = entreRetraitEtEffacement
    }

    public static func compte(_ nom: String) -> String { prefixeCompte + nom }

    /// L'empreinte d'une déclaration : SHA-256 de ses quatre champs, chacun sur sa ligne (aucun ne porte de fin de ligne :
    /// `OAuth2Plugin.lire` refuse les blancs dans une adresse, un identifiant ou une portée).
    public static func empreinte(_ o: OAuth2Plugin) -> String {
        let texte = [o.autorisation, o.jeton, o.clientId, o.portees.joined(separator: " ")].joined(separator: "\n")
        return SHA256.hash(data: Data(texte.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Ce que l'interface voit (jamais une valeur)

    /// Des jetons de CETTE déclaration sont rangés pour l'exemplaire (valables ou non). Un secret sans `oauth2` : non.
    public nonisolated func estConnecte(service: String, secret: SecretPlugin) -> Bool {
        guard let o = secret.oauth2 else { return false }
        return fabrique(service, Self.compte(secret.nom), Self.empreinte(o)).lire() != nil
    }

    /// L'autorisation entière, menée par l'application (voir `ClientOAuth.autoriser`). Une seconde demande pour la même
    /// connexion annule la première.
    public func autoriser(service: String, secret: SecretPlugin, echeance: Duration = ClientOAuth.echeanceAutorisation,
                          ouvrir: @escaping @Sendable (URL) async -> Bool) async -> Result<Void, EchecOAuth> {
        guard let c = await client(service: service, secret: secret) else { return .failure(.reponseIllisible) }
        return await c.autoriser(echeance: echeance, ouvrir: ouvrir).map { _ in () }
    }

    /// « Déconnecter » : l'autorisation en cours s'arrête et les jetons de l'exemplaire sont effacés, quelle que soit la
    /// déclaration qui les a obtenus.
    public func deconnecter(service: String, nom: String) async {
        // Dans cet ordre, sans point de suspension entre les deux premiers : la génération avance (plus aucune écriture
        // tardive d'un client en vol), PUIS le trousseau s'efface, puis ce qui était en vol s'arrête.
        let pris = registre.retirer(RegistreConnexions.Cle(service: service, nom: nom))
        fabrique(service, Self.compte(nom), "").effacer()
        await pris?.liberer()
    }

    /// L'exemplaire est retiré : ses jetons s'effacent TOUT DE SUITE (avant que l'appelant ne rende la main), puis une
    /// autorisation encore ouverte dans le navigateur est annulée, pour qu'elle n'écrive pas dans un exemplaire disparu.
    /// Le client touché est celui qui existe À L'APPEL, pris ici et non dans la tâche : un exemplaire recréé sous le même
    /// identifiant avant qu'elle ne s'exécute a un client à lui, qu'elle ne voit pas (et le trousseau n'est plus touché
    /// par elle : il est déjà effacé). La tâche est rendue pour les bancs ; l'application ne l'attend pas.
    ///
    /// Le retrait du client et l'effacement du trousseau sont UNE section critique du registre : aucun client neuf de ce
    /// compte ne peut naître entre les deux (voir `RegistreConnexions.retirer`).
    @discardableResult
    public nonisolated func oublier(service: String, nom: String) -> Task<Void, Never> {
        let pris = registre.retirer(RegistreConnexions.Cle(service: service, nom: nom)) {
            entreRetraitEtEffacement?()
            effacerRangement(service: service, nom: nom)
        }
        return Task { await self.purger(pris.map { [$0] } ?? []) }
    }

    /// L'exemplaire entier est retiré : CHAQUE connexion de son service est déconnectée, y compris celle d'un jeton que
    /// le manifeste ne déclare plus (son client vivait encore ici et pouvait réécrire). Même règle que `oublier` : les
    /// clients pris sont ceux de l'appel, leur génération avance tout de suite, la tâche ne fait que les libérer.
    ///
    /// `effacement` est l'effacement du trousseau du service (`JetonsPlugin.effacerTout`) : il s'exécute SOUS le verrou du
    /// registre, après le retrait de tous les clients, pour qu'aucun client neuf du service ne naisse avant sa fin. Il ne
    /// rappelle jamais le registre (`oublier`, `deconnecter`, `jeton`…) : le verrou n'est pas récursif.
    @discardableResult
    public nonisolated func oublierTout(service: String, effacement: () -> Void = {}) -> Task<Void, Never> {
        let pris = registre.retirerTout(service: service) {
            entreRetraitEtEffacement?()
            effacement()
        }
        return Task { await self.purger(pris) }
    }

    /// Efface le rangement d'une connexion (au trousseau en production). Ne touche JAMAIS le registre : c'est ce qui
    /// s'appelle sous son verrou.
    public nonisolated func effacerRangement(service: String, nom: String) {
        fabrique(service, Self.compte(nom), "").effacer()
    }

    private func purger(_ clients: [ClientOAuth]) async {
        await avantPurge?()
        for c in clients { await c.liberer() }
    }

    // MARK: Ce que seul le moteur lit

    /// Le jeton d'accès, valable une minute au moins (rafraîchi d'abord s'il le faut). Sans jetons rangés : `.nonConnecte`,
    /// sans réseau.
    func jeton(service: String, secret: SecretPlugin) async -> Result<String, EchecOAuth> {
        guard let c = await client(service: service, secret: secret) else { return .failure(.reponseIllisible) }
        return await c.jetonValable()
    }

    /// Un client par connexion, refait quand la déclaration change (l'ancien et ses jetons sont alors invisibles). La
    /// substitution est UN geste synchrone du registre : la génération du compte avance, puis le neuf est posé avec elle. Un
    /// rafraîchissement que l'ancien avait en vol est donc périmé avant même que le neuf soit visible, et ne peut plus écrire,
    /// au même compte du trousseau, des jetons de l'ancienne déclaration par-dessus ceux que le neuf vient d'obtenir ni
    /// effacer ces derniers sur un `invalid_grant`. Libérer l'ancien (annuler son autorisation ouverte) vient APRÈS, et
    /// peut attendre : rien ne dépend plus de lui.
    private func client(service: String, secret: SecretPlugin) async -> ClientOAuth? {
        guard let o = secret.oauth2, let config = configuration(o) else { return nil }
        let e = Self.empreinte(o)
        let obtenu = registre.obtenir(RegistreConnexions.Cle(service: service, nom: secret.nom), empreinte: e) { compte in
            ClientOAuth(config: config, rangement: fabrique(service, Self.compte(secret.nom), e), session: session,
                        horloge: horloge, echeanceRequete: echeanceRequete, compte: compte)
        }
        if let remplace = obtenu.remplace {
            await avantLiberation?()
            await remplace.liberer()
        }
        return obtenu.client
    }
}
