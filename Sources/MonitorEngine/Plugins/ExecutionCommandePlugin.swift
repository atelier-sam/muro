// ExecutionCommandePlugin.swift
//
// Envoyer UNE commande déclarée (V1 §1.3), sur le toucher de la personne : une requête `POST` ou `PUT` vers un serveur
// qu'elle connaît (allumer une lampe, relancer un service). Deux temps, séparés pour être jugés l'un sans l'autre :
//
//  - `preparer` forme la requête de CET exemplaire, sans réseau : adresse (gabarits remplis, site jugé), corps (valeurs
//    de l'exemplaire ; de la réponse du plugin, seulement l'ENTITÉ de l'élément touché, si la commande déclare sa famille),
//    en-têtes (le jeton n'est lu au trousseau qu'APRÈS le jugement du site et du protocole, comme pour une lecture :
//    `JetonsPlugin.entetes`, une seule primitive) ;
//  - `executer` l'envoie sur la session PARTAGÉE des sondes (ni cookie, ni cache, ni identifiants, redirections
//    refusées : un `POST` suivi vers un autre site y emporterait son corps et son jeton), une seule fois, avec une
//    échéance TOTALE de 10 s. Le verdict est le CODE de la réponse, rien d'autre : le corps n'est jamais lu, et rien de
//    son texte n'entre dans une phrase. (Mesuré le 16/11 : `URLSession.bytes(for:)` ne rend PAS la main à l'en-tête
//    sur ce Mac, il attend la fin d'un corps qui goutte. Un serveur qui goutte son corps de 20 s donne donc « délai
//    dépassé », phrase vraie : on n'a pas vu le code. L'échéance tient dans tous les cas.)
//
// Ce que l'hôte ne fait jamais : relancer une commande qui a échoué, la jouer en boucle, ou la lancer de lui-même (c'est
// le modèle qui la déclenche, au toucher, et qui garde une seule requête en vol par commande).
//
// Un échec se dit en UNE phrase, sans valeur : ni jeton, ni corps, ni en-tête rempli.

import Foundation

/// Pourquoi une commande n'est pas partie, ou n'a pas été prise en compte. Aucune phrase ne porte une valeur : un
/// libellé, un nom d'en-tête, un site, un code HTTP.
public enum EchecCommande: Error, Equatable, Sendable {
    /// Le manifeste ne déclare pas cette commande (identifiant).
    case inconnue(String)
    /// L'adresse ne se forme pas, ou vise un site que cet exemplaire n'a pas le droit de joindre.
    case adresse(GabaritPlugin.Echec)
    /// Un réglage que le corps cite n'a pas de valeur (libellé).
    case reglageManquant(String)
    /// Le corps ne se forme pas (gabarit illisible, valeur d'un type que le corps ne peut pas porter).
    case corpsIllisible
    /// Le corps rempli dépasse la borne.
    case corpsTropGros
    /// La commande attend la valeur d'un geste (V1.7) et n'en a pas reçu.
    case valeurManquante
    /// Le geste ne donne pas un nombre lisible (infini, pas un nombre) : rien n'est envoyé.
    case valeurIllisible
    /// La commande pilote l'élément touché, et le geste n'en désigne aucun (l'élément ne dit pas son entité).
    case elementManquant
    /// L'entité de l'élément touché est mal formée, ou d'une famille que la commande ne déclare pas.
    case elementRefuse
    /// L'élément touché n'est plus celui que l'exemplaire affiche (une réponse est arrivée entre le dessin et le toucher).
    case elementChange
    /// Une fois rempli, le corps désigne un autre appareil que celui qu'on touche (un réglage vaut « lock.entree »).
    case autreCible
    /// Une confirmation attend déjà la réponse de la personne : une seule question à la fois.
    case confirmationEnCours
    /// Le jeton ou un en-tête ne se forme pas : rien n'est envoyé.
    case jeton(EchecJeton)
    /// Le serveur a répondu autre chose que 2xx.
    case statut(Int)
    case reseau(String)
    case delaiDepasse
    /// Ce Mac ne peut plus ouvrir de connexion (errno) : ce n'est PAS le serveur qui a refusé.
    case defautDeSonde(Int)
    case annule
    /// Le même bouton a déjà une requête en route : un second toucher n'en lance pas une deuxième.
    case dejaEnCours

    public var phrase: String {
        switch self {
        case .dejaEnCours: "Cette commande est déjà en route : attends sa réponse."
        case .inconnue: "Cette commande n'existe plus dans le manifeste du plugin."
        case .adresse(let e): e.phrase
        case .reglageManquant(let l): "Il manque le réglage « \(l) » : la commande ne peut pas se former. Rien n'est envoyé."
        case .corpsIllisible: "Le corps de la commande ne se forme pas (gabarit ou valeur illisible). Rien n'est envoyé."
        case .corpsTropGros: "Le corps de la commande, une fois rempli, dépasse \(ExecutionCommandePlugin.corpsMax / 1024) Ko. Rien n'est envoyé."
        case .valeurManquante: "Cette commande attend une valeur (un geste sur le réglage) : rien n'est envoyé."
        case .valeurIllisible: "Le geste ne donne pas une valeur lisible : rien n'est envoyé."
        case .elementManquant: "Le plugin ne dit pas quel appareil est touché. Rien n'est envoyé."
        case .elementRefuse: "Cette commande ne pilote pas cette famille d'appareils. Rien n'est envoyé."
        case .elementChange: "Cet appareil vient de changer sur le mur : touche-le de nouveau. Rien n'est envoyé."
        case .autreCible: "Un réglage ajouterait un autre appareil à cette commande. Rien n'est envoyé."
        case .confirmationEnCours: "Réponds d'abord à la confirmation affichée. Rien n'est envoyé."
        case .jeton(let e): e.phraseDeCommande
        case .statut(let s) where (300...399).contains(s):
            "Le serveur répond par une redirection (HTTP \(s)) : elles ne sont pas suivies. La commande n'est pas prise en compte."
        case .statut(let s) where s == 401 || s == 403:
            "Le serveur refuse la commande (HTTP \(s)) : le jeton est-il valable, et a-t-il le droit de la lancer ?"
        case .statut(let s): "Le serveur répond HTTP \(s) : la commande n'est pas prise en compte."
        case .reseau(let r): "Le serveur n'a pas pu être joint : \(r). La commande n'est pas partie."
        case .delaiDepasse: "Le serveur n'a pas répondu en \(Int(ExecutionCommandePlugin.echeance)) s : on ne sait pas si la commande a été prise en compte."
        case .defautDeSonde: "Ce Mac ne peut plus ouvrir de connexion réseau : la commande n'est pas partie."
        case .annule: "La commande a été annulée."
        }
    }
}

extension EchecJeton {
    /// La phrase d'un jeton qui manque ou d'un en-tête qui ne se forme pas, dite pour une COMMANDE (« rien n'est
    /// envoyé », jamais « rien n'est lu »).
    public var phraseDeCommande: String {
        switch self {
        case .jetonAPoser(let l): "Le jeton « \(l) » n'est pas posé : rien n'est envoyé."
        case .jetonIllisible(let l): "Le jeton « \(l) » n'est plus lisible au trousseau : pose-le de nouveau. Rien n'est envoyé."
        case .jetonHorsSite(let l, let s):
            "Le jeton « \(l) » ne part pas vers « \(s) » : ce n'est pas l'un de ses sites. Rien n'est envoyé."
        case .jetonAutreProtocole, .jetonAutreAdresse: phrase
        case .enteteIllisible(let n): "L'en-tête « \(n) » ne peut pas se former (réglage manquant ou valeur illisible) : rien n'est envoyé."
        case .adresseIllisible: "L'adresse de la commande n'est pas lisible : rien n'est envoyé."
        // Une commande ne forme que les en-têtes de SON manifeste : ce cas naît d'une lecture de la boîte (V2). Il a
        // sa phrase quand même : un switch exhaustif, jamais un « ne peut pas arriver » qui ferait taire le suivant.
        case .enteteNonDeclare(let n):
            "L'en-tête « \(TextePlugin.assainir(n, max: 64)) » n'est pas déclaré par le manifeste : rien n'est envoyé."
        case .connexionAFaire(let l):
            "La connexion « \(l) » n'est pas faite : touche « Se connecter » dans le formulaire de cet exemplaire. Rien n'est envoyé."
        case .connexion(let l, let e):
            e.aReconnecter
                ? "La connexion « \(l) » est à refaire. \(e.phrase) Rien n'est envoyé."
                : "La connexion « \(l) » n'a pas rendu de jeton. \(e.phrase) Rien n'est envoyé."
        case .connexionSansChiffrement(let l):
            "La connexion « \(l) » ne part que vers une adresse chiffrée (https) : rien n'est envoyé."
        }
    }
}

/// Une requête prête à partir. Elle PORTE le jeton (dans ses en-têtes) : elle ne s'écrit jamais telle quelle, ni dans un
/// journal ni dans un message (`description` ne dit que la méthode, l'adresse et le nombre d'en-têtes).
public struct RequeteCommande: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let methode: MethodeCommande
    public let url: URL
    /// Le corps JSON rempli, ou `nil` (pas de corps).
    public let corps: Data?
    /// Les en-têtes remplis, jetons compris. Internes : ni la vue ni un journal n'ont à les voir.
    let entetes: [String: String]

    init(methode: MethodeCommande, url: URL, corps: Data?, entetes: [String: String]) {
        self.methode = methode; self.url = url; self.corps = corps; self.entetes = entetes
    }

    public var description: String { "\(methode.rawValue) \(url.absoluteString) (\(entetes.count) en-tête(s), \(corps?.count ?? 0) octet(s) de corps)" }
    public var debugDescription: String { description }
}

/// Un en-tête tel qu'il partira, sauf ses jetons : ils y sont cités par leur nom (`Bearer {secret.jeton}`).
public struct EnteteApercu: Equatable, Sendable {
    /// En minuscules.
    public let nom: String
    public let valeur: String
    /// L'app sait qu'il ne change pas ce que fait la requête (`CibleSensible.entetes`).
    public let connu: Bool

    public init(nom: String, valeur: String, connu: Bool) { self.nom = nom; self.valeur = valeur; self.connu = connu }
}

/// Ce qui partira : ce que l'hôte juge pour savoir s'il doit demander une confirmation, et ce que sa question montre. Aucune valeur de
/// jeton ici.
public struct ApercuCommande: Equatable, Sendable {
    public let adresse: String
    /// Le corps rempli, à l'octet près.
    public let corps: Data?
    public let methode: MethodeCommande
    /// Le chemin est écrit en entier dans le manifeste : aucun réglage n'y choisit le service.
    public let cheminEcrit: Bool
    /// La cible est écrite en clair dans le manifeste, ou c'est l'élément que la personne touche : aucun réglage ne la choisit.
    public let cibleEcrite: Bool
    /// Triés par nom.
    public let entetes: [EnteteApercu]

    /// Sans précision, rien n'est tenu pour écrit : le doute demande une confirmation.
    public init(adresse: String, corps: Data?, methode: MethodeCommande = .post, cheminEcrit: Bool = false, cibleEcrite: Bool = false,
                entetes: [EnteteApercu] = []) {
        self.adresse = adresse; self.corps = corps; self.methode = methode
        self.cheminEcrit = cheminEcrit; self.cibleEcrite = cibleEcrite; self.entetes = entetes
    }
}

public enum ExecutionCommandePlugin {
    /// Échéance TOTALE d'une commande, en secondes.
    public static let echeance: TimeInterval = 10
    /// Plafond du corps rempli.
    public static let corpsMax = 16 * 1024

    // MARK: Préparer

    /// L'adresse, le corps et les en-têtes de CETTE commande, remplis, sans toucher au trousseau.
    public static func apercu(_ c: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin, geste: Double? = nil,
                              entite: String? = nil) -> Result<ApercuCommande, EchecCommande> {
        preparerSansEntetes(c, manifeste: manifeste, exemplaire: exemplaire, geste: geste, entite: entite).flatMap { p in
            CibleSensible.entetes(c) { cle in
                manifeste.reglages.first { $0.cle == cle }.flatMap { exemplaire.valeur(de: $0)?.enTexte }
            }.map { ApercuCommande(adresse: p.adresse, corps: p.corps, methode: c.methode, cheminEcrit: CibleSensible.cheminEcrit(c),
                                   cibleEcrite: CibleSensible.cibleEcrite(c), entetes: $0) }
        }
    }

    /// Forme la requête de CETTE commande pour CET exemplaire, sans réseau. Le jeton n'est lu qu'après le jugement du
    /// site, et seulement s'il part vers l'un de ses sites ; un réglage manquant arrête tout AVANT le trousseau.
    ///
    /// `geste` est la valeur brute du geste de la personne (V1.7), pour une commande à valeur : l'HÔTE la borne et
    /// l'arrondit au pas du paramètre (`ParametrePlugin.borner`) avant qu'elle n'entre dans le corps. Une commande à
    /// valeur sans geste ne part pas ; un geste donné à un simple bouton est ignoré.
    ///
    /// `entite` est l'entité de l'élément que la personne a TOUCHÉ, pour une commande qui déclare des `domaines` : sa forme et
    /// sa famille sont rejugées ici, au dernier moment, quoi qu'aient dit les étages d'avant. Donnée à une commande qui n'en
    /// déclare pas, elle est ignorée : rien de la réponse n'entre dans une commande ordinaire.
    public static func preparer(_ c: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                jetons: JetonsPlugin, geste: Double? = nil, entite: String? = nil) -> Result<RequeteCommande, EchecCommande> {
        preparerSansEntetes(c, manifeste: manifeste, exemplaire: exemplaire, geste: geste, entite: entite).flatMap { p in
            p.avec(jetons.entetes(commande: c, manifeste: manifeste, exemplaire: exemplaire, adresse: p.adresse))
        }
    }

    /// La même, pour une commande qui PART : le jeton d'une connexion OAuth (V2 §2.4f) est rafraîchi juste avant, après
    /// le jugement du site et le remplissage du corps (une commande refusée ne joint aucun fournisseur).
    public static func preparerConnecte(_ c: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                        jetons: JetonsPlugin, geste: Double? = nil,
                                        entite: String? = nil) async -> Result<RequeteCommande, EchecCommande> {
        switch preparerSansEntetes(c, manifeste: manifeste, exemplaire: exemplaire, geste: geste, entite: entite) {
        case .failure(let e): return .failure(e)
        case .success(let p):
            return p.avec(await jetons.entetesConnectes(commande: c, manifeste: manifeste, exemplaire: exemplaire, adresse: p.adresse))
        }
    }

    /// Une commande formée jusqu'à ses en-têtes : ce qui précède le trousseau.
    private struct SansEntetes {
        let methode: MethodeCommande
        let adresse: String
        let url: URL
        let corps: Data?

        func avec(_ entetes: Result<[String: String], EchecJeton>) -> Result<RequeteCommande, EchecCommande> {
            switch entetes {
            case .failure(let e): return .failure(.jeton(e))
            case .success(var e):
                if corps != nil { e["Content-Type"] = "application/json" }
                return .success(RequeteCommande(methode: methode, url: url, corps: corps, entetes: e))
            }
        }
    }

    private static func preparerSansEntetes(_ c: CommandePlugin, manifeste: ManifestePlugin, exemplaire: ExemplairePlugin,
                                            geste: Double?, entite: String?) -> Result<SansEntetes, EchecCommande> {
        // L'élément d'abord : une entité refusée n'approche ni l'adresse, ni le corps, ni le trousseau.
        var element: String?
        if c.surElement {
            guard let entite else { return .failure(.elementManquant) }
            guard c.pilote(entite) else { return .failure(.elementRefuse) }
            element = entite
        }
        var valeurs: [String: ValeurCommande] = [:]
        if let (nom, forme) = c.parametre {
            guard let geste else { return .failure(.valeurManquante) }
            guard let v = forme.borner(geste) else { return .failure(.valeurIllisible) }
            valeurs[nom] = v
        }
        let adresse: String
        switch exemplaire.adresseDeCommande(manifeste: manifeste, commande: c) {
        case .success(let a): adresse = a
        case .failure(let e): return .failure(.adresse(e))
        }
        guard let url = URL(string: adresse) else { return .failure(.adresse(.adresseRefusee)) }

        var corps: Data?
        if let modele = c.corps {
            switch modele.remplir(reglages: manifeste.reglages, valeurs: valeurs, element: element, valeur: { exemplaire.valeur(de: $0) }) {
            case .failure(let e): return .failure(e)
            case .success(let arbre):
                let ecrit = JSONLu.pourFoundation(arbre)
                guard JSONSerialization.isValidJSONObject(ecrit),
                      let octets = try? JSONSerialization.data(withJSONObject: ecrit, options: [.sortedKeys, .withoutEscapingSlashes]) else {
                    return .failure(.corpsIllisible)
                }
                if let element, !CiblePlugin.neViseQue(element, arbre) { return .failure(.autreCible) }
                guard octets.count <= corpsMax else { return .failure(.corpsTropGros) }
                corps = octets
            }
        }

        // Les en-têtes en dernier (`SansEntetes.avec`) : c'est là, et seulement là, qu'un jeton sort du trousseau.
        return .success(SansEntetes(methode: c.methode, adresse: adresse, url: url, corps: corps))
    }

    // MARK: Envoyer

    /// Envoie la requête UNE fois. `.success` : le serveur a répondu 2xx. Jamais de nouvel essai.
    public static func executer(_ r: RequeteCommande, echeance: TimeInterval = ExecutionCommandePlugin.echeance,
                                session: URLSession? = nil) async -> Result<Void, EchecCommande> {
        var requete = URLRequest(url: r.url)
        requete.httpMethod = r.methode.rawValue
        requete.httpBody = r.corps
        requete.timeoutInterval = echeance
        requete.setValue("application/json", forHTTPHeaderField: "Accept")
        requete.setValue("AtelierDashboard-plugin/1", forHTTPHeaderField: "User-Agent")
        // Les noms que le contrat refuse (`Host`, `Cookie`…) ne peuvent pas arriver ici ; un nom qui s'y glisserait
        // quand même est écarté, comme pour une lecture. `Content-Type` est posé par `preparer`, jamais par un plugin.
        for (nom, valeur) in r.entetes.sorted(by: { $0.key < $1.key }) where SecretPlugin.nomEntetePermis(nom) || nom == "Content-Type" {
            requete.setValue(valeur, forHTTPHeaderField: nom)
        }
        requete.httpShouldHandleCookies = false

        let requeteFixe = requete
        let sessionFixe: URLSession = session ?? ProbeSession.http
        enum Issue: Sendable { case fini(Result<Void, EchecCommande>), echeance }
        let delai = Duration.seconds(max(0.001, echeance))
        do {
            let issue = try await withThrowingTaskGroup(of: Issue.self) { groupe -> Issue in
                groupe.addTask { .fini(await envoyer(requeteFixe, session: sessionFixe)) }
                groupe.addTask {
                    try await Task.sleep(for: delai, clock: SuspendingClock())
                    return .echeance
                }
                defer { groupe.cancelAll() }
                guard let premiere = try await groupe.next() else { return .echeance }
                return premiere
            }
            switch issue {
            case .fini(let r): return r
            case .echeance: return .failure(.delaiDepasse)
            }
        } catch {
            return .failure(.annule)
        }
    }

    private static func envoyer(_ requete: URLRequest, session: URLSession) async -> Result<Void, EchecCommande> {
        do {
            // Le code est tout ce qu'on lit : le flux d'octets est lâché aussitôt (la connexion se ferme), on n'en garde rien.
            let (_, reponse) = try await session.bytes(for: requete)
            guard let http = reponse as? HTTPURLResponse else { return .failure(.reseau("réponse inattendue")) }
            guard (200...299).contains(http.statusCode) else { return .failure(.statut(http.statusCode)) }
            return .success(())
        } catch {
            return .failure(echec(reseau: error))
        }
    }

    /// Le même tri des erreurs réseau que la lecture (`LecteurPlugin.echec(reseau:)`), dit pour une commande.
    static func echec(reseau erreur: Error) -> EchecCommande {
        switch LecteurPlugin.echec(reseau: erreur) {
        case .annule: .annule
        case .defautDeSonde(let c): .defautDeSonde(c)
        case .httpDelaiDepasse: .delaiDepasse
        case .httpReseau(let r): .reseau(r)
        default: .reseau("erreur réseau")
        }
    }
}
