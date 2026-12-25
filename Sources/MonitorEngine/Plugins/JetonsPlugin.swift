// JetonsPlugin.swift
//
// Les JETONS d'un plugin au trousseau (V1 §1.2) : où ils vivent, et comment une requête les reçoit.
//
// Où : le trousseau macOS, un SERVICE par plugin et par exemplaire (`<identifiant-du-paquet>.plugin.<plugin>.<exemplaire>`),
// compte = nom du jeton. Même primitive que les secrets de l'app (`Keychain`), jamais une seconde implémentation ;
// un exemplaire retiré se vide d'un coup, et un exemplaire n'atteint jamais le jeton d'un autre.
//
// Qui lit : SEUL ce module, pour remplir un en-tête (`entetes`) au moment d'une requête. La valeur ne remonte jamais
// à la vue (`poser`, `effacer` et `estPose` sont tout ce que l'interface voit), ni dans une phrase d'échec, ni sur
// l'entrée d'un plugin `exec` (`ExemplairePlugin.entreeExec` ne connaît que les réglages), ni dans son environnement.
//
// Où elle part : un jeton ne part que vers SES sites (`HotesSecretPlugin`), sous le protocole que la personne a donné. Le site
// ET le protocole de la requête sont confrontés à la liste (`sites`) AVANT que le trousseau soit lu : une requête vers un autre
// site, ou vers le même en clair, ne touche pas la valeur. Et l'adresse d'un exemplaire ne suffit pas : la clé est rangée avec le site
// pour lequel elle a été donnée (`SitesDuJeton.swift`), une adresse changée depuis ne la reçoit pas.
//
// Un jeton DÉCLARÉ par OAuth 2 (V2 §2.4f, `SecretPlugin.oauth2`) ne se colle pas : il vient d'une connexion que
// l'application mène (`ConnexionsPlugins`), et il n'est JAMAIS lu brut au trousseau (l'élément d'une connexion porte aussi
// son rafraîchissement). Les requêtes qui partent pour de vrai demandent leurs en-têtes par `entetesConnectes`, qui
// rafraîchit le jeton d'accès juste avant, toujours APRÈS le jugement du site.

import Foundation

/// Les quatre gestes que `JetonsPlugin` fait au trousseau. Remplaçables par un essai : par ssh le trousseau est verrouillé, et
/// l'envoi d'une commande avec son jeton doit pouvoir s'éprouver sans lui (`TrousseauMemoire`, côté essais).
struct RangementJetons: Sendable {
    let lire: @Sendable (_ nom: String, _ service: String) -> String?
    let poser: @Sendable (_ valeur: String, _ nom: String, _ service: String) -> Bool
    let effacer: @Sendable (_ nom: String, _ service: String) -> Void
    let existe: @Sendable (_ nom: String, _ service: String) -> Bool

    static let trousseau = RangementJetons(
        lire: { Keychain.get($0, service: $1) }, poser: { Keychain.set($0, account: $1, service: $2) },
        effacer: { Keychain.delete($0, service: $1) }, existe: { Keychain.exists($0, service: $1) })
}

public struct JetonsPlugin: Sendable {
    /// Le préfixe des services de production. Les essais en prennent un autre (`<identifiant-du-paquet>.test.…`).
    /// Celui du PRODUIT (P4) : dans le produit privé, `<identifiant-du-paquet>.plugin.`, comme avant.
    public static let racineProduction = IdentiteProduit.courante.identifiantPaquet + ".plugin."
    public static let production = JetonsPlugin()

    let racine: String
    /// Les connexions OAuth des exemplaires (V2 §2.4f), partagées par tout ce qui lit ou commande.
    public let connexions: ConnexionsPlugins
    /// Vide un service du trousseau et dit si plus rien n'y reste (`Keychain.deleteAll`). Remplaçable par un essai, qui
    /// ne peut pas faire refuser une suppression au trousseau réel.
    private let viderService: @Sendable (String) -> Bool
    let rangement: RangementJetons

    /// `viderService` : `nil` = le vrai trousseau (`Keychain.deleteAll`). Optionnel plutôt qu'une valeur par défaut, parce
    /// que `Keychain` est interne au moteur et qu'une valeur par défaut d'un `init` public ne peut pas le nommer.
    public init(racine: String = JetonsPlugin.racineProduction, connexions: ConnexionsPlugins = .commun,
                viderService: (@Sendable (String) -> Bool)? = nil) {
        self.racine = racine; self.connexions = connexions
        self.viderService = viderService ?? { Keychain.deleteAll(service: $0) }
        self.rangement = .trousseau
    }

    /// Le même, sur un autre rangement que le trousseau : pour les essais seulement (interne au moteur).
    init(racine: String, connexions: ConnexionsPlugins, rangement: RangementJetons,
         viderService: @escaping @Sendable (String) -> Bool) {
        self.racine = racine; self.connexions = connexions; self.rangement = rangement; self.viderService = viderService
    }

    /// Les mêmes jetons, avec ceux que la personne vient de taper À LA PLACE des leurs, pour UN essai (« Connecter »). Rien ne
    /// s'écrit ni ne s'efface par eux : le trousseau n'apprend un jeton qu'une fois l'essai réussi et le parcours terminé. Un jeton tapé vaut
    /// pour l'adresse tapée à côté de lui (`e`) ; un jeton déjà rangé garde son site, et ne part pas vers une autre.
    public func pourUnEssai(_ tapes: [String: String], de e: ExemplairePlugin, manifeste: ManifestePlugin) -> JetonsPlugin {
        let vrai = rangement, ici = service(plugin: e.plugin, exemplaire: e.id)
        var saisis: [String: String] = [:]
        for (nom, valeur) in tapes { saisis[nom] = Self.ecriture(valeur, nom: nom, de: e, manifeste: manifeste) }
        let ranges = saisis
        @Sendable func saisi(_ nom: String, _ service: String) -> String? { service == ici ? ranges[nom] : nil }
        return JetonsPlugin(racine: racine, connexions: connexions, rangement: RangementJetons(
            lire: { saisi($0, $1) ?? vrai.lire($0, $1) }, poser: { _, _, _ in false }, effacer: { _, _ in },
            existe: { saisi($0, $1) != nil || vrai.existe($0, $1) }), viderService: { _ in false })
    }

    /// Le service d'un exemplaire. Ni un identifiant de plugin ni celui d'un exemplaire ne porte de point : le
    /// couple se lit sans ambiguïté.
    public func service(plugin: String, exemplaire: String) -> String { "\(racine)\(plugin).\(exemplaire)" }

    // MARK: Ce que l'interface voit (jamais la valeur)

    /// Pose (remplace) le jeton SANS site : il ne vaut que pour des sites écrits au manifeste. Une clé que la personne donne passe par
    /// `poser(_:nom:de:manifeste:)`. Rend `false` si le trousseau a refusé : la personne doit le savoir, pas croire à un jeton posé.
    @discardableResult
    public func poser(_ valeur: String, plugin: String, exemplaire: String, nom: String) -> Bool {
        guard !valeur.isEmpty else { return false }
        return rangement.poser(valeur, nom, service(plugin: plugin, exemplaire: exemplaire))
    }

    public func effacer(plugin: String, exemplaire: String, nom: String) {
        rangement.effacer(nom, service(plugin: plugin, exemplaire: exemplaire))
    }

    /// Efface tous les jetons que le manifeste déclare pour cet exemplaire (l'exemplaire est retiré), connexions comprises.
    ///
    /// Rend `true` quand le trousseau ne garde plus rien pour cet exemplaire, `false` quand il a refusé de supprimer ou que
    /// des entrées restent (`Keychain.deleteAll`) : l'appelant qui annonce le retrait le dit alors à la personne, au lieu de
    /// la laisser croire que ses jetons sont partis (re-revue Codex de 19e6b1d). Le retrait lui-même n'en dépend pas.
    @discardableResult
    public func effacerTout(de e: ExemplairePlugin, manifeste: ManifestePlugin) -> Bool {
        let srv = service(plugin: e.plugin, exemplaire: e.id)
        // Les noms déclarés d'abord (le chemin qu'un test peut suivre), puis TOUT le service : un jeton qu'une version
        // précédente du manifeste déclarait part aussi (revue Codex du 25/11/2026), et chaque connexion OAuth de
        // l'exemplaire, déclarée ou non aujourd'hui, est oubliée.
        // D'abord périmer ce qui est en vol (la génération de chaque compte du service avance, de façon synchrone) : un
        // rafraîchissement dont la réponse arrive entre un effacement et le suivant ne doit pas réécrire ce qui vient de partir.
        //
        // Le retrait des clients ET tout l'effacement sont UNE section critique du registre : sinon une lecture encore en vol
        // de cet exemplaire fait naître, entre les deux, un client neuf (génération courante) qui lit les anciens jetons,
        // rafraîchit, et réécrit des jetons après l'effacement (relecture de 3c067ac). La fermeture ne rappelle JAMAIS le
        // registre : elle n'efface que le trousseau (`effacerRangement`, jamais `oublier`).
        var vide = false
        connexions.oublierTout(service: srv) {
            for s in manifeste.secrets {
                effacer(plugin: e.plugin, exemplaire: e.id, nom: s.nom)
                // Synchrone, comme avant : les jetons d'une connexion déclarée s'effacent avant que l'appelant ne rende la main.
                if s.oauth2 != nil { connexions.effacerRangement(service: srv, nom: s.nom) }
            }
            vide = viderService(srv)
        }
        return vide
    }

    public func estPose(plugin: String, exemplaire: String, nom: String) -> Bool {
        rangement.existe(nom, service(plugin: plugin, exemplaire: exemplaire))
    }

    /// Les noms des jetons DÉCLARÉS que cet exemplaire détient : collés au trousseau, ou, pour un jeton OAuth, une
    /// connexion faite avec la déclaration en vigueur (`ConnexionsPlugins.estConnecte`).
    public func nomsPoses(de e: ExemplairePlugin, manifeste: ManifestePlugin) -> Set<String> {
        let srv = service(plugin: e.plugin, exemplaire: e.id)
        return Set(manifeste.secrets.filter { s in
            s.oauth2 == nil ? estPose(plugin: e.plugin, exemplaire: e.id, nom: s.nom)
                : connexions.estConnecte(service: srv, secret: s)
        }.map(\.nom))
    }

    // MARK: Ce que seul le moteur lit

    /// La valeur seule, SANS juger son site : pour une requête, c'est `cle(de:exemplaire:manifeste:)`.
    func lire(plugin: String, exemplaire: String, nom: String) -> String? {
        rangement.lire(nom, service(plugin: plugin, exemplaire: exemplaire)).map { CleRangee(ecriture: $0).valeur }
    }
}

// MARK: - Les en-têtes d'une requête

/// Pourquoi une requête ne part pas. Aucune de ces phrases ne porte une valeur : un libellé, un nom d'en-tête, un site.
public enum EchecJeton: Error, Equatable, Sendable {
    /// Le trousseau n'a pas ce jeton pour cet exemplaire (libellé).
    case jetonAPoser(String)
    /// Ce que le trousseau garde n'est plus un jeton valable (libellé).
    case jetonIllisible(String)
    /// Le site de la requête n'est pas l'un de ceux du jeton (libellé, site).
    case jetonHorsSite(String, String)
    /// Le site est le bon, pas le protocole : le jeton a été accordé sous un autre (libellé, protocole de la requête, le sien).
    case jetonAutreProtocole(String, demande: String, accorde: String)
    /// La clé a été donnée pour une autre adresse que celle de l'exemplaire, ou on ne sait pas pour laquelle (libellé).
    case jetonAutreAdresse(String)
    /// Un en-tête ne se forme pas : valeur de réglage manquante, ou valeur finale illisible (nom de l'en-tête).
    case enteteIllisible(String)
    case adresseIllisible
    /// Un module `wasm` nomme un en-tête que son manifeste ne déclare pas (nom, borné par l'hôte à 64 octets).
    case enteteNonDeclare(String)
    /// Une connexion OAuth (V2 §2.4f) n'est pas faite pour cet exemplaire, ou plus avec la déclaration en vigueur (libellé).
    case connexionAFaire(String)
    /// La connexion n'a pas rendu de jeton d'accès (libellé, cause).
    case connexion(String, EchecOAuth)
    /// Le jeton d'une connexion OAuth ne part que chiffré (https, wss) : RFC 6750 § 5.3, et un jeton de compte en clair sur
    /// le réseau se lit et se rejoue (libellé). Un jeton COLLÉ garde http : Home Assistant au salon parle souvent en clair.
    case connexionSansChiffrement(String)

    public var phrase: String {
        switch self {
        case .jetonAPoser(let l): "Le jeton « \(l) » n'est pas posé : rien n'est lu."
        case .jetonIllisible(let l): "Le jeton « \(l) » n'est plus lisible au trousseau : pose-le de nouveau. Rien n'est lu."
        case .jetonHorsSite(let l, let s):
            "Le jeton « \(l) » ne part pas vers « \(s) » : ce n'est pas l'un de ses sites. Rien n'est envoyé."
        case .jetonAutreProtocole(let l, let d, let a):
            "Le jeton « \(l) » est donné pour « \(a):// » : il ne part pas en « \(d):// ». Rien n'est envoyé."
        case .jetonAutreAdresse(let l):
            L("La clé « \(l) » n'a pas été donnée pour cette adresse : redonne-la dans Réglages › Plugins. Rien n'est envoyé.")
        case .enteteIllisible(let n): "L'en-tête « \(n) » ne peut pas se former (réglage manquant ou valeur illisible) : rien n'est lu."
        case .adresseIllisible: "L'adresse de la requête n'est pas lisible : rien n'est envoyé."
        case .enteteNonDeclare(let n):
            "L'en-tête « \(TextePlugin.assainir(n, max: 64)) » n'est pas déclaré par le manifeste : rien n'est envoyé."
        case .connexionAFaire(let l):
            "La connexion « \(l) » n'est pas faite : touche « Se connecter » dans le formulaire de cet exemplaire. Rien n'est lu."
        case .connexion(let l, let e):
            e.aReconnecter
                ? "La connexion « \(l) » est à refaire. \(e.phrase) Rien n'est lu."
                : "La connexion « \(l) » n'a pas rendu de jeton. \(e.phrase) Rien n'est lu."
        case .connexionSansChiffrement(let l):
            "La connexion « \(l) » ne part que vers une adresse chiffrée (https) : rien n'est lu."
        }
    }
}

extension JetonsPlugin {

    /// Un site où un jeton peut partir, et le PROTOCOLE sous lequel il y a été accordé.
    struct SiteAccorde: Equatable {
        let hote: HoteAutorise
        /// `nil` : personne ne l'a dit (un site écrit au manifeste, ou une adresse sans protocole dans un manifeste d'avant
        /// `{reglage.cle.origine}`). Le protocole de la requête est alors celui que le manifeste approuvé écrit, comme avant.
        let protocole: ProtocoleAdresse?

        /// Exactement ce site, exactement ce protocole. L'égalité, pas « au moins aussi sûr » : ce qui part est ce qui a été dit.
        func couvre(_ h: HoteAutorise, protocole p: ProtocoleAdresse) -> Bool {
            hote == h && (protocole.map { $0 == p } ?? true)
        }

        func couvre(_ a: AdressePlugin) -> Bool {
            guard let p = ProtocoleAdresse(rawValue: a.schema) else { return false }
            return couvre(HoteAutorise(hote: a.hote, port: a.port), protocole: p)
        }
    }

    /// Les sites où le jeton de cet exemplaire peut partir : ceux du manifeste, ou le site que la personne a choisi, avec le
    /// protocole qu'elle a écrit. Sans protocole écrit, un manifeste qui cite l'origine de ce réglage reçoit celui par défaut :
    /// c'est celui que le formulaire montre, et une autre adresse du même manifeste ne peut pas y revenir en clair.
    static func sites(de secret: SecretPlugin, exemplaire: ExemplairePlugin, manifeste: ManifestePlugin) -> [SiteAccorde] {
        switch secret.hotes {
        case .liste(let l):
            return l.compactMap { brut in
                guard case .success(let a) = AdresseReglage.normaliser(brut) else { return nil }
                return SiteAccorde(hote: HoteAutorise(hote: a.hote, port: a.port), protocole: nil)
            }
        case .adresse(let cle):
            guard let r = manifeste.reglages.first(where: { $0.cle == cle }),
                  let a = exemplaire.adresse(choisiePour: r) else { return [] }
            return [SiteAccorde(hote: HoteAutorise(hote: a.site.hote, port: a.site.port),
                                protocole: a.ecrit ?? (manifeste.citeLOrigine(de: cle) ? a.protocole : nil))]
        }
    }

    /// Les en-têtes de la requête de CET exemplaire vers `adresse` (déjà remplie et jugée) : gabarits remplis par les
    /// réglages de l'exemplaire et par ses jetons. Un jeton n'est lu qu'APRÈS avoir vérifié que le site de la requête
    /// est l'un des siens ; s'il ne l'est pas, ou s'il manque, la requête ne part pas.
    public func entetes(manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                        adresse: String) -> Result<[String: String], EchecJeton> {
        entetes(modeles: manifeste.entetes, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse)
    }

    /// Les en-têtes d'une lecture de la BOÎTE (V2) : seulement ceux que le module NOMME (`noms`, sans casse), parmi ceux
    /// que le manifeste déclare. Le module ne voit jamais une valeur ; il dit lesquels il veut, l'application les forme
    /// ici, par les mêmes règles qu'une lecture `http` (jeton lu après le jugement du site). Un nom que le manifeste ne
    /// déclare pas refuse la requête entière : un module qui demande ce qu'il n'a pas annoncé ne part pas à moitié.
    ///
    /// `collecte` : reçoit chaque valeur de jeton posée dans un en-tête de CETTE lecture, pour que l'application la masque
    /// dans tout texte que le module rend ensuite (`CollecteSecrets`).
    public func entetes(nommes noms: [String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                        adresse: String, collecte: CollecteSecrets? = nil) -> Result<[String: String], EchecJeton> {
        Self.modeles(nommes: noms, manifeste: manifeste).flatMap {
            entetes(modeles: $0, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse, collecte: collecte)
        }
    }

    /// Les modèles des en-têtes qu'un module nomme. Un nom que le manifeste ne déclare pas refuse le tout.
    static func modeles(nommes noms: [String], manifeste: ManifestePlugin) -> Result<[String: String], EchecJeton> {
        var choisis: [String: String] = [:]
        for nom in noms {
            guard let declare = manifeste.entetes.keys.first(where: { $0.caseInsensitiveCompare(nom) == .orderedSame }) else {
                return .failure(.enteteNonDeclare(nom))
            }
            choisis[declare] = manifeste.entetes[declare]
        }
        return .success(choisis)
    }

    /// Les en-têtes d'une COMMANDE (V1 §1.3) : mêmes modèles, mêmes règles, même primitive que la lecture. Il n'y a
    /// qu'un endroit où un jeton sort du trousseau.
    public func entetes(commande: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                        adresse: String) -> Result<[String: String], EchecJeton> {
        entetes(modeles: commande.entetes, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse)
    }

    /// Les en-têtes d'une LECTURE DÉCLARÉE d'un module : ceux que le manifeste écrit pour elle, jamais ceux que le module
    /// nommerait. `collecte` : comme pour toute lecture de la boîte.
    public func entetesConnectes(lecture: LectureDeclareePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                 adresse: String, collecte: CollecteSecrets? = nil) async -> Result<[String: String], EchecJeton> {
        await entetesConnectes(modeles: lecture.entetes, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse, collecte: collecte)
    }

    // MARK: Les mêmes, pour une requête qui part (connexions OAuth comprises, V2 §2.4f)

    /// Les en-têtes d'une lecture `http`, le jeton d'une connexion rafraîchi juste avant s'il le faut.
    public func entetesConnectes(manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                 adresse: String) async -> Result<[String: String], EchecJeton> {
        await entetesConnectes(modeles: manifeste.entetes, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse)
    }

    /// Les en-têtes qu'un module de la boîte nomme.
    public func entetesConnectes(nommes noms: [String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                 adresse: String, collecte: CollecteSecrets? = nil) async -> Result<[String: String], EchecJeton> {
        switch Self.modeles(nommes: noms, manifeste: manifeste) {
        case .failure(let e): return .failure(e)
        case .success(let m):
            return await entetesConnectes(modeles: m, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse,
                                          collecte: collecte)
        }
    }

    /// Les en-têtes d'une commande.
    public func entetesConnectes(commande: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                 adresse: String) async -> Result<[String: String], EchecJeton> {
        await entetesConnectes(modeles: commande.entetes, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse)
    }

    private func entetesConnectes(modeles: [String: String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                  adresse: String, collecte: CollecteSecrets? = nil) async -> Result<[String: String], EchecJeton> {
        switch await jetonsDeConnexion(modeles: modeles, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse) {
        case .failure(let e): return .failure(e)
        case .success(let j):
            return entetes(modeles: modeles, manifeste: manifeste, exemplaire: exemplaire, adresse: adresse, connexions: j,
                           collecte: collecte)
        }
    }

    /// Les jetons d'accès des connexions que ces modèles citent ET qui peuvent partir vers `adresse` : le site d'abord,
    /// la connexion ensuite (une requête vers un autre site ne rafraîchit rien, ne joint aucun fournisseur). Une
    /// connexion citée mais hors site est laissée à `entetes`, qui refuse avec la phrase du site.
    func jetonsDeConnexion(modeles: [String: String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                           adresse: String) async -> Result<[String: String], EchecJeton> {
        guard let cible = AdressePlugin.analyser(adresse) else { return .success([:]) }
        var cites: [String] = []
        for nom in modeles.keys.sorted() {
            guard case .success(let morceaux) = SecretPlugin.decouper(modeles[nom] ?? "") else { continue }
            for case .secret(let cle) in morceaux where !cites.contains(cle) { cites.append(cle) }
        }
        let srv = service(plugin: exemplaire.plugin, exemplaire: exemplaire.id)
        var sortie: [String: String] = [:]
        for cle in cites {
            // En clair, rien n'est rafraîchi ni demandé au fournisseur : `entetes` refuse ensuite avec sa phrase.
            guard let s = manifeste.secrets.first(where: { $0.nom == cle }), s.oauth2 != nil, cible.schema == "https",
                  Self.sites(de: s, exemplaire: exemplaire, manifeste: manifeste).contains(where: { $0.couvre(cible) }) else { continue }
            // Une préparation que l'échéance a annulée (`LecteurPlugin.auPlus`) ne lance pas la demande du compte SUIVANT :
            // personne n'attend plus ce jeton, et le fournisseur ne doit pas recevoir une requête pour rien (re-revue Codex de
            // 19e6b1d). Seule une NOUVELLE demande est refusée : un rafraîchissement déjà lancé et partagé
            // (`ClientOAuth.jetonValable`) va à son terme, il servira la lecture suivante.
            guard !Task.isCancelled else { return .failure(.connexion(s.libelle, .annulee)) }
            switch await connexions.jeton(service: srv, secret: s) {
            case .success(let j): sortie[cle] = j
            case .failure(.nonConnecte): return .failure(.connexionAFaire(s.libelle))
            case .failure(let e): return .failure(.connexion(s.libelle, e))
            }
        }
        return .success(sortie)
    }

    /// `connexions` : les jetons d'accès des connexions OAuth, par nom de jeton, déjà obtenus pour CE site
    /// (`jetonsDeConnexion`). Un jeton OAuth absent d'ici n'est jamais cherché au trousseau : la requête ne part pas.
    private func entetes(modeles: [String: String], manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                         adresse: String, connexions: [String: String] = [:],
                         collecte: CollecteSecrets? = nil) -> Result<[String: String], EchecJeton> {
        guard !modeles.isEmpty else { return .success([:]) }
        guard let cible = AdressePlugin.analyser(adresse) else { return .failure(.adresseIllisible) }
        let lu = HoteAutorise(hote: cible.hote, port: cible.port)

        var sortie: [String: String] = [:]
        for nom in modeles.keys.sorted() {
            guard case .success(let morceaux) = SecretPlugin.decouper(modeles[nom] ?? "") else {
                return .failure(.enteteIllisible(nom))
            }
            var valeur = ""
            var borne = SecretPlugin.borneValeurRemplie
            for m in morceaux {
                switch m {
                case .texte(let t):
                    valeur += t
                case .valeur, .element:
                    // Ni la valeur d'un geste ni l'élément touché n'ont leur place dans un en-tête (le manifeste le refuse déjà).
                    return .failure(.enteteIllisible(nom))
                case .reglage(let cle):
                    guard let r = manifeste.reglages.first(where: { $0.cle == cle }), r.type != .adresse,
                          let v = exemplaire.valeur(de: r) else { return .failure(.enteteIllisible(nom)) }
                    valeur += v.enTexte
                case .secret(let cle):
                    guard let s = manifeste.secrets.first(where: { $0.nom == cle }) else {
                        return .failure(.enteteIllisible(nom))
                    }
                    // Le site d'abord : une requête vers un autre site ne touche pas le trousseau.
                    let permis = Self.sites(de: s, exemplaire: exemplaire, manifeste: manifeste)
                    guard let accorde = permis.first(where: { $0.hote == lu }) else { return .failure(.jetonHorsSite(s.libelle, lu.ecriture)) }
                    // Le protocole ensuite, toujours avant le trousseau : un jeton accordé en https ne part jamais en http.
                    guard accorde.couvre(cible) else {
                        return .failure(.jetonAutreProtocole(s.libelle, demande: cible.schema, accorde: accorde.protocole?.rawValue ?? ""))
                    }
                    if s.oauth2 != nil {
                        // Chiffré seulement (revue Codex du 25/11/2026 : le site se jugeait par hôte et port, et un
                        // `http://` du même hôte emportait le jeton du compte en clair).
                        guard cible.schema == "https" else { return .failure(.connexionSansChiffrement(s.libelle)) }
                        // Jamais le trousseau brut : l'élément d'une connexion porte aussi son rafraîchissement.
                        guard let acces = connexions[s.nom] else { return .failure(.connexionAFaire(s.libelle)) }
                        guard Self.estUnJetonValable(acces, borne: ConnexionsPlugins.borneJetonAcces) else {
                            return .failure(.connexion(s.libelle, .reponseIllisible))
                        }
                        valeur += acces
                        collecte?.ajouter(acces)
                        borne = SecretPlugin.borneValeurRemplie + ConnexionsPlugins.borneJetonAcces
                        continue
                    }
                    switch self.cle(de: s, exemplaire: exemplaire, manifeste: manifeste) {
                    case .failure(let e): return .failure(e)
                    case .success(let secret):
                        valeur += secret
                        collecte?.ajouter(secret)
                    }
                }
            }
            // Rien ne sort de l'ASCII imprimable : ni retour à la ligne (injection d'un second en-tête), ni octet exotique.
            guard !valeur.isEmpty, valeur.unicodeScalars.count <= borne,
                  valeur.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) else {
                return .failure(.enteteIllisible(nom))
            }
            sortie[nom] = valeur
        }
        return .success(sortie)
    }

    /// Ce que le trousseau garde est-il encore un jeton que la saisie aurait accepté ?
    static func estUnJetonValable(_ s: String, borne: Int = SecretPlugin.borneValeur) -> Bool {
        (1...borne).contains(s.unicodeScalars.count)
            && s.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value <= 0x7E }
    }
}

// MARK: - Les valeurs de jeton d'UN rendu, pour les masquer dans tout ce qu'un service a écrit

/// Les valeurs de jeton posées dans les en-têtes des lectures d'UN rendu de la boîte (V2 §2.3), et le masque qui les
/// retire de tout ce qu'un service a écrit. Le module ne voit jamais un jeton ; mais il lit un SERVICE, et un service
/// qui répète l'en-tête reçu (un écho de débogage, un message d'erreur « jeton invalide : … », un lien `next` qui le
/// porte) remet la valeur dans ce que le module lit, puis la recopie dans son erreur, son rendu, ou l'adresse d'une
/// requête vers un AUTRE site de son manifeste (revue Codex, re-revue de 19e6b1d ; décision de contrat v35, C2).
///
/// Deux gardes s'appuient sur elle, dans `LecteurPlugin.lectureDeBoite` :
///  1. la réponse d'une lecture est masquée AVANT d'être remise à l'hôte, corps ET en-têtes : le module ne reçoit jamais
///     la valeur, il ne peut donc ni la lire, ni la ré-encoder, ni la recopier. C'est la garde qui ferme ;
///  2. une lecture dont l'adresse porte une valeur notée n'est pas envoyée (`adresseContientUneValeur`). Elle double la
///     première : aucun chemin légitime ne met un jeton dans l'adresse d'un `http-get` (le module n'en a jamais la
///     valeur, et le manifeste refuse `{secret.…}` dans une adresse : `ReglagePlugin.substituerPourAnalyse`).
/// La sortie du module (`LecteurPlugin.octets(de:masquer:)`) passe par le même masque : l'affichage reste fermé.
///
/// Le masque travaille sur les OCTETS, par UNE seule recherche (la version `String` l'appelle) : le corps d'une réponse
/// n'est pas toujours de l'UTF-8, et un jeton ne doit pas s'y cacher derrière un octet invalide. Une valeur est cherchée
/// sous toutes ses écritures à la fois : telle quelle, échappée en JSON (`\"`, `\\`, `\/`, `\u00XX`) et encodée pour
/// cent (`%2B` comme `%2b`, un caractère non réservé encodé aussi), y compris d'un encodage PARTIEL ou mêlé (un `quote`
/// qui laisse la barre nue et encode le `+`). Hors du masque, par choix : les transformations qui changent la valeur
/// elle-même (base64, entités HTML, double encodage, découpage en morceaux). La défense contre elles est que le module
/// n'a jamais la valeur à transformer : c'est la première garde, pas ce masque, qui ferme.
///
/// Une collecte par RENDU, jamais partagée : elle ne porte que ce que les lectures de ce rendu ont injecté, et meurt avec
/// lui. Elle est remplie depuis plusieurs lectures concurrentes, d'où le verrou.
public final class CollecteSecrets: @unchecked Sendable {
    /// Au-dessous de 8 caractères, une valeur n'est pas masquée. Pourquoi : un fragment de 3 ou 4 caractères se trouve
    /// par hasard dans n'importe quel message (« on », « 200 », « api »), et le masquer rendrait l'erreur illisible sans
    /// protéger personne ; un vrai jeton (clé d'API, jeton d'accès OAuth) fait toujours plus que cela.
    public static let longueurMinimale = 8
    public static let masque = "•••"

    private let verrou = NSLock()
    private var valeurs: Set<String> = []

    public init() {}

    /// Note une valeur posée dans un en-tête. Les valeurs trop courtes sont ignorées (cf `longueurMinimale`).
    public func ajouter(_ valeur: String) {
        guard valeur.unicodeScalars.count >= Self.longueurMinimale else { return }
        verrou.withLock { _ = valeurs.insert(valeur) }
    }

    /// Les valeurs notées, les plus longues d'abord. L'ordre n'est plus ce qui évite le reste d'une valeur contenue dans
    /// une autre (les plages trouvées sont fusionnées avant le remplacement) ; il rend la recherche déterministe.
    var notees: [String] {
        verrou.withLock { valeurs.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 } }
    }

    public var estVide: Bool { verrou.withLock { valeurs.isEmpty } }

    // MARK: Le masque

    /// `octets` sans aucune valeur notée : chacune, sous quelque écriture que ce soit (cf la doc du type), devient
    /// « ••• ». C'est LA fonction : la version `String`, celle des en-têtes et celle de la garde d'adresse en dérivent.
    /// Sans valeur notée, ou sans rien à masquer, les octets rendus sont ceux reçus, à l'octet près.
    public func masquer(_ octets: Data) -> Data {
        let aiguilles = Self.aiguilles(notees)
        guard !aiguilles.isEmpty, !octets.isEmpty else { return octets }
        let brut = [UInt8](octets)
        let plages = Self.plages(de: aiguilles, dans: brut)
        guard !plages.isEmpty else { return octets }
        var sortie = Data()
        sortie.reserveCapacity(brut.count)
        var curseur = 0
        for p in plages {
            sortie.append(contentsOf: brut[curseur..<p.lowerBound])
            sortie.append(contentsOf: Self.octetsDuMasque)
            curseur = p.upperBound
        }
        sortie.append(contentsOf: brut[curseur...])
        return sortie
    }

    /// `texte` sans aucune valeur notée : même recherche que `masquer(_: Data)`, qu'elle appelle. Un texte qui ne porte
    /// rien reste le même `String`.
    public func masquer(_ texte: String) -> String {
        let brut = Data(texte.utf8)
        let sortie = masquer(brut)
        return sortie == brut ? texte : String(decoding: sortie, as: UTF8.self)
    }

    /// `texte` masqué si une collecte existe, tel quel sinon.
    static func masquer(_ texte: String, _ collecte: CollecteSecrets?) -> String {
        collecte?.masquer(texte) ?? texte
    }

    /// Cette adresse porte-t-elle une valeur notée, telle quelle ou une fois décodée (pour cent, échappements JSON) ?
    /// La garde d'une lecture : `LecteurPlugin.lectureDeBoite` ne l'envoie pas si c'est le cas.
    public func adresseContientUneValeur(_ adresse: String) -> Bool {
        let aiguilles = Self.aiguilles(notees)
        guard !aiguilles.isEmpty else { return false }
        return !Self.plages(de: aiguilles, dans: Array(adresse.utf8)).isEmpty
    }

    // MARK: La recherche (octets)

    private static let octetsDuMasque = Array(masque.utf8)

    private static func aiguilles(_ valeurs: [String]) -> [[UInt8]] {
        valeurs.map { Array($0.utf8) }.filter { !$0.isEmpty }
    }

    /// Les plages d'octets de `brut` qui portent une valeur, dans les deux lectures du texte (brute, puis décodée),
    /// triées et FUSIONNÉES quand elles se chevauchent : deux valeurs qui se recouvrent donnent UN masque, sans reste.
    private static func plages(de aiguilles: [[UInt8]], dans brut: [UInt8]) -> [Range<Int>] {
        var trouvees: [Range<Int>] = []
        for a in aiguilles {
            for debut in positions(de: a, dans: brut) { trouvees.append(debut..<(debut + a.count)) }
        }
        if let vue = VueDecodee(brut) {
            for a in aiguilles {
                for debut in positions(de: a, dans: vue.octets) {
                    // La plage rendue est celle des octets BRUTS qui ont produit ceux trouvés : un `%2B` s'y masque en entier.
                    trouvees.append(vue.debuts[debut]..<vue.fins[debut + a.count - 1])
                }
            }
        }
        trouvees.sort { $0.lowerBound != $1.lowerBound ? $0.lowerBound < $1.lowerBound : $0.upperBound > $1.upperBound }
        var fusionnees: [Range<Int>] = []
        for p in trouvees {
            if let derniere = fusionnees.last, p.lowerBound < derniere.upperBound {
                fusionnees[fusionnees.count - 1] = derniere.lowerBound..<max(derniere.upperBound, p.upperBound)
            } else {
                fusionnees.append(p)
            }
        }
        return fusionnees
    }

    /// Toutes les positions où `aiguille` apparaît dans `botte`, chevauchements compris (un jeton fait d'un même octet
    /// répété laisserait sinon un reste visible).
    private static func positions(de aiguille: [UInt8], dans botte: [UInt8]) -> [Int] {
        guard let premier = aiguille.first, botte.count >= aiguille.count else { return [] }
        var trouvees: [Int] = []
        botte.withUnsafeBufferPointer { b in
            aiguille.withUnsafeBufferPointer { a in
                guard let base = b.baseAddress, let cible = a.baseAddress else { return }
                var i = 0
                let dernier = b.count - a.count
                while i <= dernier {
                    if b[i] == premier, memcmp(base + i, cible, a.count) == 0 { trouvees.append(i) }
                    i += 1
                }
            }
        }
        return trouvees
    }

    /// Le texte lu comme un service le DÉCODE : `%XX` (hexadécimal des deux casses), et les échappements d'une chaîne JSON
    /// (`\"` `\\` `\/` `\uXXXX`). Chaque octet décodé garde l'étendue des octets BRUTS qui l'ont produit. `nil` quand
    /// le texte ne porte ni `%` ni `\` : il n'y a alors rien à décoder, la lecture brute suffit.
    private struct VueDecodee {
        var octets: [UInt8] = []
        var debuts: [Int] = []
        var fins: [Int] = []

        init?(_ brut: [UInt8]) {
            guard brut.contains(0x25) || brut.contains(0x5C) else { return nil }
            octets.reserveCapacity(brut.count)
            debuts.reserveCapacity(brut.count)
            fins.reserveCapacity(brut.count)
            let n = brut.count
            var i = 0
            while i < n {
                let b = brut[i]
                if b == 0x25, i + 2 < n, let h = Self.hexa(brut[i + 1]), let l = Self.hexa(brut[i + 2]) {
                    ajouter([h << 4 | l], de: i, jusqu: i + 3)
                    i += 3
                } else if b == 0x5C, i + 1 < n, [0x22, 0x5C, 0x2F].contains(brut[i + 1]) {
                    ajouter([brut[i + 1]], de: i, jusqu: i + 2)
                    i += 2
                } else if b == 0x5C, i + 5 < n, brut[i + 1] == 0x75,
                          let c = Self.codeUnicode(brut[(i + 2)...(i + 5)]), let s = Unicode.Scalar(c) {
                    ajouter(Array(String(Character(s)).utf8), de: i, jusqu: i + 6)
                    i += 6
                } else {
                    ajouter([b], de: i, jusqu: i + 1)
                    i += 1
                }
            }
        }

        private mutating func ajouter(_ produits: [UInt8], de debut: Int, jusqu fin: Int) {
            for o in produits { octets.append(o); debuts.append(debut); fins.append(fin) }
        }

        private static func hexa(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: b - 0x30
            case 0x41...0x46: b - 0x41 + 10
            case 0x61...0x66: b - 0x61 + 10
            default: nil
            }
        }

        /// La valeur de quatre chiffres hexadécimaux (`+` → 0x2B).
        private static func codeUnicode(_ quatre: ArraySlice<UInt8>) -> UInt32? {
            var v: UInt32 = 0
            for b in quatre {
                guard let h = hexa(b) else { return nil }
                v = v << 4 | UInt32(h)
            }
            return v
        }
    }
}
