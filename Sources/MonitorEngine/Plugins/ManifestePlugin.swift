// ManifestePlugin.swift
//
// `plugin.json` : ce qu'un plugin DÉCLARE. Le manifeste est ce que la personne approuve (écran
// d'approbation, `ApprobationsPlugins`) : son empreinte est enregistrée, et un changement suspend le
// plugin. Il dit ce qui sera lancé ou lu, les formes que le plugin remplit, la cadence et — surtout — les
// actions qu'il pourra demander (`actions_autorisees`) : aucune action ne sort de ce que le manifeste a
// déclaré (`FiltreActionsPlugin`).
//
// Règles de validité (partagées avec le SDK Rust, mêmes vecteurs d'or) : voir `docs/plugins.md`.

import Foundation

// MARK: - Le transport : d'où vient la réponse

public enum TransportPlugin: Equatable, Sendable {
    /// Lance `argv` (premier élément = chemin ABSOLU de l'exécutable). Jamais par un shell.
    case exec(argv: [String])
    /// GET sur une adresse http ou https.
    case http(url: String)
    /// Lit un fichier (un autre programme l'écrit).
    case file(chemin: String)
    /// Un module WebAssembly du dossier du plugin, exécuté dans la boîte (contrat v2, PLAN V2 § 2.1) : il ne lit aucun
    /// fichier et ne lance aucun programme ; ses lectures passent par l'application, qui ne joint que `hotes` (normalisés,
    /// `site` ou `site:port`) et les sites que la personne a choisis. `module` est un NOM de fichier, jamais un chemin.
    case wasm(module: String, hotes: [String])

    public var nom: String {
        switch self {
        case .exec: "exec"
        case .http: "http"
        case .file: "file"
        case .wasm: "wasm"
        }
    }

    /// Les transports dont les requêtes portent des en-têtes : `http` (sa lecture) et `wasm` (les lectures qu'il demande,
    /// en-têtes NOMMÉS par le module, formés par l'application).
    var porteDesEntetes: Bool {
        switch self {
        case .http, .wasm: true
        case .exec, .file: false
        }
    }
}

// MARK: - Les actions qu'un plugin PEUT demander

/// Une action déclarée dans `actions_autorisees`. Le manifeste fixe les schémas, les sites et les
/// applications ; la réponse ne fait que choisir parmi eux.
public enum ActionAutorisee: Equatable, Sendable {
    /// Une adresse : son schéma est dans `schemas`, son site dans `hotes` (`*.exemple.fr` couvre les
    /// sous-domaines, jamais le domaine lui-même).
    case url(schemas: [String], hotes: [String])
    /// L'ouverture d'une application, par identifiant de paquet.
    case app(ids: [String])

    public var type: String {
        switch self {
        case .url: "url"
        case .app: "app"
        }
    }
}

// MARK: - Le manifeste

public struct ManifestePlugin: Equatable, Sendable {
    public let schema: Int
    public let id: String
    public let nom: String
    public let version: String
    public let composant: ComposantPlugin
    public let formes: [FormePlugin]
    public let transport: TransportPlugin
    public let relectureSecondes: Int
    public let actionsAutorisees: [ActionAutorisee]
    /// Ce que la personne règle pour chaque exemplaire (contrat v2). Vide pour un manifeste de schéma 1.
    public let reglages: [ReglagePlugin]
    /// Les jetons que le plugin nomme (contrat v2, V1 §1.2) : la valeur vit au trousseau, jamais ici.
    public let secrets: [SecretPlugin]
    /// Les en-têtes de la requête d'un transport `http` (contrat v2) : nom → modèle de valeur, qui peut citer un jeton
    /// (`Bearer {secret.jeton}`) que l'hôte remplit au moment de la requête. Vide hors transport `http`.
    public let entetes: [String: String]
    /// Ce que le plugin peut faire faire au Dashboard sur le toucher de la personne (contrat v2, V1 §1.3) : des requêtes
    /// `POST` ou `PUT` écrites d'avance, que la réponse ne fait que citer par leur identifiant.
    public let commandes: [CommandePlugin]
    /// Les lectures qu'un module `wasm` demande par leur identifiant (contrat v2) : `GET`, ou `POST` au corps FIXE, écrites
    /// d'avance. Vide pour les autres transports.
    public let lectures: [LectureDeclareePlugin]
    /// Le temps réel (contrat v2, V1.7 bis) : un serveur que l'HÔTE écoute pour ce plugin, avec un jeton cité par son
    /// nom. `nil` : le plugin se relit à son rythme, comme avant. Couvert par l'approbation (empreinte du manifeste).
    public let abonnement: AbonnementPlugin?
    /// Les points d'extension que le plugin remplit, lit ou commande (contrat v2, V2 §2.4 : `musique.source@1`).
    /// Couverts par l'approbation. Vide pour un manifeste de schéma 1.
    public let points: PointsPlugin
    /// Les connecteurs dont le plugin a besoin (contrat v2, bibliothèque de connecteurs du 30/11) : des IDENTIFIANTS
    /// (`square`), jamais un secret. Le compte vit dans la bibliothèque du Dashboard, connecté et retiré à UN endroit pour
    /// tous les plugins qui le citent. Facultatif : un manifeste sans ce champ reste valable. Vide pour un schéma 1.
    public let connecteurs: [String]
    /// La chorégraphie de la musique pour SON widget (contrat v2, tâche #73) : quand ce plugin est la source de musique du
    /// mur, l'effet de la lecture et de la pause, choisis dans le catalogue du Dashboard (`EffetDecor`). Un plugin ne
    /// DESSINE rien (sécurité : il ne peut rien peindre sur le mur ; processeur : chaque effet est déjà mesuré). Facultative
    /// et lue sans jamais refuser le manifeste ; couverte par l'approbation (empreinte du manifeste). Vide pour un schéma 1.
    public let choregraphie: ChoregraphieDeclaree
    /// Le nom dans l'autre langue de la bibliothèque, s'il s'y dit autrement (contrat v2). La bibliothèque ne montre que des noms
    /// écrits dans le manifeste. `nil` : le même, ou un schéma 1.
    public let nomTraduit: String?

    /// Un manifeste lu sur disque ne dépasse pas 64 Ko : il se lit à l'écran d'approbation.
    public static let tailleMax = 65_536
    /// Le seul jeton de substitution du manifeste : en tête d'un élément de `argv` ou d'un `chemin`, il désigne
    /// le dossier du plugin (`{dossier}/bin/horloge`), pour qu'un plugin se déplace d'un Mac à l'autre sans
    /// réécrire son manifeste. Le chemin RÉSOLU est absolu, c'est lui que l'on empreinte et que l'on lance.
    public static let jetonDossier = "{dossier}"
    public static let relectureMin = 10
    public static let relectureMax = 86_400
    /// Relecture d'un manifeste qui n'en dit aucune.
    public static let relectureParDefaut = 300
    static let maxActionsAutorisees = 8

    public init(schema: Int = versionContratPlugin, id: String, nom: String, version: String,
                composant: ComposantPlugin, formes: [FormePlugin], transport: TransportPlugin,
                relectureSecondes: Int = ManifestePlugin.relectureParDefaut,
                actionsAutorisees: [ActionAutorisee] = [], reglages: [ReglagePlugin] = [],
                secrets: [SecretPlugin] = [], entetes: [String: String] = [:], commandes: [CommandePlugin] = [],
                abonnement: AbonnementPlugin? = nil, points: PointsPlugin = .aucun, connecteurs: [String] = [],
                choregraphie: ChoregraphieDeclaree = .vide, lectures: [LectureDeclareePlugin] = [], nomTraduit: String? = nil) {
        self.schema = schema; self.id = id; self.nom = nom; self.version = version
        self.composant = composant; self.formes = formes; self.transport = transport
        self.relectureSecondes = relectureSecondes
        self.actionsAutorisees = actionsAutorisees
        self.reglages = reglages
        self.secrets = secrets
        self.entetes = entetes
        self.commandes = commandes
        self.lectures = lectures
        self.abonnement = abonnement
        self.points = points
        self.connecteurs = connecteurs
        self.choregraphie = choregraphie
        self.nomTraduit = nomTraduit
    }

    // MARK: Lecture

    public static func depuis(json data: Data) throws(ErreurContrat) -> ManifestePlugin {
        guard let racine = JSONLu.objet(try JSONLu.parser(data, tailleMax: tailleMax)) else { throw ErreurContrat(.jsonIllisible) }
        return try depuis(objet: racine)
    }

    static func depuis(objet brut: ObjetJSON) throws(ErreurContrat) -> ManifestePlugin {
        // Un manifeste court ne dit pas sa version : c'est la première, celle qui n'ouvre aucun champ de la 2.
        let schema = try verifierSchema(brut, absent: versionContratPluginMin)
        let o = try EquivalencesPlugin.enFrancais(brut, EquivalencesPlugin.manifeste)

        guard let idBrut = JSONLu.chaine(o["id"]) else { throw ErreurContrat(.idManquant) }
        guard idValide(idBrut) else { throw ErreurContrat(.idInvalide, String(idBrut.prefix(60))) }

        let nom = TextePlugin.assainir(JSONLu.chaine(o["nom"]) ?? "", max: TextePlugin.Borne.nom)
        guard !nom.isEmpty else { throw ErreurContrat(.nomManquant) }
        var nomTraduit: String?
        if schema >= 2, let brutTraduit = o["nom_traduit"] {
            let t = TextePlugin.assainir(JSONLu.chaine(brutTraduit) ?? "", max: TextePlugin.Borne.nom)
            guard !t.isEmpty else { throw ErreurContrat(.nomManquant, "nom_traduit") }
            nomTraduit = t
        }
        let version = try lireVersion(o["version"])

        guard let composantBrut = JSONLu.chaine(o["composant"]), let composant = ComposantPlugin(rawValue: composantBrut) else {
            throw ErreurContrat(.composantInconnu, JSONLu.chaine(o["composant"]).map { String($0.prefix(40)) })
        }

        // Absentes : toutes celles du composant, la plus petite d'abord. Une liste vide, elle, reste une erreur de l'auteur.
        guard let formesBrutes = o["formes"] == nil ? composant.formesSupportees.map(\.rawValue) : JSONLu.tableau(o["formes"]),
              !formesBrutes.isEmpty else {
            throw ErreurContrat(.formesManquantes)
        }
        var formes: [FormePlugin] = []
        for brute in formesBrutes {
            guard let nomForme = JSONLu.chaine(brute), let forme = FormePlugin(rawValue: nomForme) else {
                throw ErreurContrat(.formeInconnue, JSONLu.chaine(brute).map { String($0.prefix(40)) })
            }
            guard composant.formesSupportees.contains(forme) else {
                throw ErreurContrat(.formeHorsComposant, "\(composant.rawValue) / \(forme.rawValue)")
            }
            if !formes.contains(forme) { formes.append(forme) }
        }

        // Contrat v2 : les réglages se lisent AVANT le transport, dont l'adresse peut les citer (`{reglage.cle}`).
        // Un manifeste de schéma 1 ne les ouvre pas : ses champs de la version 2 sont des champs inconnus.
        var reglages: [ReglagePlugin] = []
        if schema >= 2 { reglages = try ReglagePlugin.lire(o["reglages"]) }
        // Les jetons aussi : un jeton peut désigner un réglage de type adresse, et un en-tête peut citer un jeton.
        var secrets: [SecretPlugin] = []
        if schema >= 2 { secrets = try SecretPlugin.lire(o["secrets"], reglages: reglages) }
        let transport = try lireTransport(o["transport"], schema: schema, reglages: reglages)
        // Les en-têtes se lisent une fois l'adresse jugée (même ordre de refus que le SDK Rust).
        var entetes: [String: String] = [:]
        if schema >= 2, transport.porteDesEntetes {
            entetes = try SecretPlugin.lireEntetes(JSONLu.objet(o["transport"])?["entetes"], reglages: reglages, secrets: secrets)
        }

        var relecture = relectureParDefaut
        if let brute = o["relecture_s"] {
            guard let n = JSONLu.entier(brute) else { throw ErreurContrat(.relectureIllisible) }
            if n < relectureMin { throw ErreurContrat(.relectureTropCourte, "\(n)") }
            if n > relectureMax { throw ErreurContrat(.relectureTropLongue, "\(n)") }
            relecture = n
        }

        let actions = try lireActionsAutorisees(o["actions_autorisees"])

        // Les commandes se lisent en dernier : elles citent des réglages et des jetons déjà jugés.
        var commandes: [CommandePlugin] = []
        if schema >= 2 { commandes = try CommandePlugin.lire(o["commandes"], reglages: reglages, secrets: secrets) }
        // Les lectures déclarées dépendent du transport (ses sites) et citent réglages et jetons.
        var lectures: [LectureDeclareePlugin] = []
        if schema >= 2 { lectures = try LectureDeclareePlugin.lire(o["lectures"], transport: transport, reglages: reglages, secrets: secrets) }
        // L'abonnement cite lui aussi un jeton et un réglage d'adresse : il se lit après eux.
        var abonnement: AbonnementPlugin?
        if schema >= 2 { abonnement = try AbonnementPlugin.lire(o["abonnement"], reglages: reglages, secrets: secrets) }
        // Les points en dernier : `lit` dépend du transport.
        var points = PointsPlugin.aucun
        if schema >= 2 { points = try PointsPlugin.lire(o["points"], transport: transport) }
        var connecteurs: [String] = []
        if schema >= 2 { connecteurs = try lireConnecteurs(o["connecteurs"]) }
        // Jamais un refus : la chorégraphie se lit en dernier, sur un manifeste déjà jugé valable. Schéma 1 : champ inconnu,
        // ignoré, comme les autres champs de la version 2.
        let choregraphie = schema >= 2 ? ChoregraphieDeclaree.lire(o["choregraphie"], source: .plugin) : .vide

        return ManifestePlugin(schema: schema, id: idBrut, nom: nom, version: version, composant: composant,
                               formes: formes, transport: transport, relectureSecondes: relecture,
                               actionsAutorisees: actions, reglages: reglages, secrets: secrets, entetes: entetes,
                               commandes: commandes, abonnement: abonnement, points: points, connecteurs: connecteurs,
                               choregraphie: choregraphie, lectures: lectures, nomTraduit: nomTraduit)
    }

    /// Une adresse de ce manifeste cite-t-elle l'ORIGINE de ce réglage (`{reglage.cle.origine}`) ? Le protocole par défaut de ce
    /// réglage vaut alors aussi pour ses jetons (`JetonsPlugin.sites`).
    public func citeLOrigine(de cle: String) -> Bool {
        let gabarit = "\(ReglagePlugin.prefixeJeton)\(cle)\(ReglagePlugin.suffixeOrigine)}"
        var adresses = commandes.map(\.url) + lectures.map(\.url)
        if case .http(let url) = transport { adresses.append(url) }
        return adresses.contains { $0.hasPrefix(gabarit) }
    }

    /// Huit connecteurs au plus : un plugin qui en demanderait davantage ne se lirait plus à l'écran d'approbation.
    public static let maxConnecteurs = 8

    /// Le champ « connecteurs » : absent = aucun ; sinon une liste d'identifiants (même grammaire que celui d'un plugin),
    /// sans doublon. Un identifiant que CE Dashboard ne connaît pas reste valable au contrat (un Dashboard plus récent peut
    /// l'avoir) : la fiche le dit, et le plugin ne tourne pas tant que le connecteur n'est pas connecté.
    static func lireConnecteurs(_ brut: Any?) throws(ErreurContrat) -> [String] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw ErreurContrat(.connecteurInvalide, "« connecteurs » est une liste") }
        guard liste.count <= maxConnecteurs else { throw ErreurContrat(.connecteurInvalide, "\(liste.count) connecteurs") }
        var ids: [String] = []
        for element in liste {
            guard let id = JSONLu.chaine(element), idValide(id) else {
                throw ErreurContrat(.connecteurInvalide, JSONLu.chaine(element).map { String($0.prefix(60)) })
            }
            guard !ids.contains(id) else { throw ErreurContrat(.connecteurInvalide, "« \(id) » en double") }
            ids.append(id)
        }
        return ids
    }

    // MARK: Pièces

    /// Le champ « schema » : entier, présent, au plus la version que ce Dashboard comprend. Rend la version
    /// DÉCLARÉE : c'est elle qui ouvre (2) ou non (1) les champs de la version 2. `absent` : la version d'un document qui n'en
    /// dit aucune (nil : elle est obligatoire).
    @discardableResult
    static func verifierSchema(_ o: ObjetJSON, absent: Int? = nil) throws(ErreurContrat) -> Int {
        guard let brut = o["schema"] else {
            guard let absent else { throw ErreurContrat(.schemaManquant) }
            return absent
        }
        guard let n = JSONLu.entier(brut), n >= 1 else { throw ErreurContrat(.schemaIllisible) }
        if n > versionContratPlugin { throw ErreurContrat(.schemaTropRecent, "v\(n)") }
        return n
    }

    /// Minuscules, chiffres et tirets, 1 à 40 caractères, commence par une lettre ou un chiffre. L'identifiant
    /// nomme aussi le dossier du plugin : rien qui sorte du dossier ne passe.
    public static func idValide(_ id: String) -> Bool {
        let s = Array(id.unicodeScalars)
        guard (1...40).contains(s.count) else { return false }
        func minusculeOuChiffre(_ c: Unicode.Scalar) -> Bool {
            (c.value >= 0x61 && c.value <= 0x7A) || (c.value >= 0x30 && c.value <= 0x39)
        }
        guard minusculeOuChiffre(s[0]) else { return false }
        return s.allSatisfy { minusculeOuChiffre($0) || $0 == "-" }
    }

    /// La version de l'UNITÉ (jamais celle du contrat) : absente ou vide → `version_manquante` ; tout autre texte qui n'est
    /// pas du SemVer 2.0 strict, ou une valeur qui n'est pas un texte → `version_invalide`, dont le détail dit LA version
    /// lue et la correction. Jamais tronquée ni assainie : ce qui est approuvé et noté est ce que le plugin a écrit.
    static func lireVersion(_ brut: Any?) throws(ErreurContrat) -> String {
        guard let brut else { throw ErreurContrat(.versionManquante) }
        guard let version = JSONLu.chaine(brut) else {
            throw ErreurContrat(.versionInvalide, "la version s'écrit entre guillemets, comme \"0.1.0\"")
        }
        if version.isEmpty { throw ErreurContrat(.versionManquante) }
        do { _ = try VersionSemVer.lire(version) }
        catch { throw ErreurContrat(.versionInvalide, "« \(ReglagePlugin.extrait(version, 40)) » : \(error.phrase)") }
        return version
    }

    /// Les programmes qu'un plugin ne peut pas être (premier élément de `argv`) : les shells, et les deux
    /// lanceurs qui en refont un (`env sh -c …`, `sudo`).
    static let shellsRefuses: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "env", "sudo"]

    static func lireTransport(_ brut: Any?, schema: Int = 1, reglages: [ReglagePlugin] = []) throws(ErreurContrat) -> TransportPlugin {
        guard let t = JSONLu.objet(brut) else { throw ErreurContrat(.transportManquant) }
        guard let type = JSONLu.chaine(t["type"]) else { throw ErreurContrat(.transportInconnu) }
        // Des en-têtes sur un programme ou un fichier ne partiraient nulle part : mieux vaut le dire que les ignorer,
        // car l'auteur croirait son jeton envoyé. Un module wasm les DEMANDE par leur nom à chaque lecture.
        if schema >= 2, type != "http", type != "wasm", t["entetes"] != nil {
            throw ErreurContrat(.enteteInvalide, "« entetes » n'a de sens qu'avec les transports http et wasm")
        }
        switch type {
        case "exec":
            guard let liste = JSONLu.tableau(t["argv"]), (1...16).contains(liste.count) else {
                throw ErreurContrat(.argvInvalide)
            }
            var argv: [String] = []
            for element in liste {
                guard let s = JSONLu.chaine(element), s.unicodeScalars.count <= 1024,
                      !s.unicodeScalars.contains(where: { $0.value == 0 }) else {
                    throw ErreurContrat(.argvInvalide)
                }
                argv.append(s)
            }
            guard cheminAbsoluSain(argv[0], jetonAutorise: true) else {
                throw ErreurContrat(.argvRelatif, String(argv[0].prefix(80)))
            }
            let base = segments(argv[0]).last.map { String(String.UnicodeScalarView($0)) } ?? ""
            if shellsRefuses.contains(base) { throw ErreurContrat(.shellRefuse, base) }
            return .exec(argv: argv)
        case "http":
            guard let url = JSONLu.chaine(t["url"]), url.unicodeScalars.count <= TextePlugin.Borne.url else {
                throw ErreurContrat(.urlInvalide)
            }
            // Schéma 2 : l'adresse peut porter des gabarits `{reglage.cle}` ; l'analyseur strict juge sa forme sur
            // une copie où chacun est remplacé par un substitut valide. Schéma 1 : l'adresse se lit telle quelle.
            var analysable = url
            if schema >= 2 { analysable = try ReglagePlugin.substituerPourAnalyse(url, reglages: reglages) }
            guard let adresse = AdressePlugin.analyser(analysable) else { throw ErreurContrat(.urlInvalide, String(url.prefix(80))) }
            if CiblePlugin.contientUneRemontee(analysable) { throw ErreurContrat(.urlInvalide, "« .. » : \(url.prefix(80))") }
            guard adresse.schema == "http" || adresse.schema == "https" else {
                throw ErreurContrat(.urlSchemaRefuse, adresse.schema)
            }
            return .http(url: url)
        case "file":
            guard let chemin = JSONLu.chaine(t["chemin"]), cheminAbsoluSain(chemin, jetonAutorise: true) else {
                throw ErreurContrat(.cheminInvalide, JSONLu.chaine(t["chemin"]).map { String($0.prefix(80)) })
            }
            return .file(chemin: chemin)
        case "wasm":
            // La boîte n'existe que dans le contrat v2 : un manifeste de schéma 1 ne la connaît pas.
            guard schema >= 2 else { throw ErreurContrat(.transportInconnu, "wasm demande « schema »: 2") }
            guard let module = JSONLu.chaine(t["module"]), moduleValide(module) else {
                throw ErreurContrat(.moduleInvalide, JSONLu.chaine(t["module"]).map { ReglagePlugin.extrait($0, 60) })
            }
            return .wasm(module: module, hotes: try lireHotesWasm(t["hotes"]))
        default:
            throw ErreurContrat(.transportInconnu, String(type.prefix(40)))
        }
    }

    /// Le nom du module d'un plugin `wasm` : 64 caractères au plus.
    public static let moduleMax = 64
    /// Les sites qu'un module `wasm` déclare : huit au plus.
    public static let maxHotesWasm = 8

    /// Le nom du module dans le dossier du plugin : 6 à 64 caractères parmi `a-z 0-9 . _ -`, sans point initial, terminé
    /// par `.wasm`. Jamais un chemin (aucun `/`) : le module ne désigne que SON fichier du dossier, et le même nom se lit
    /// pareil sur un disque qui ignore la casse. Même règle que le SDK Rust (`module_valide`).
    static func moduleValide(_ m: String) -> Bool {
        let octets = Array(m.utf8)
        guard (6...moduleMax).contains(octets.count), octets.first != UInt8(ascii: "."), m.hasSuffix(".wasm") else { return false }
        return octets.allSatisfy { b in
            (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == UInt8(ascii: ".") || b == UInt8(ascii: "_")
                || b == UInt8(ascii: "-")
        }
    }

    /// Les sites qu'un module peut lire : absent = aucun (un module qui calcule sans lire, ou qui ne lit que le site choisi
    /// par la personne) ; sinon une liste de `site` ou `site:port` (huit au plus), même analyse que les sites d'un jeton,
    /// sans aucun blanc rogné. Normalisés et dédoublonnés, dans l'ordre écrit.
    static func lireHotesWasm(_ brut: Any?) throws(ErreurContrat) -> [String] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw ErreurContrat(.hoteInvalide, "« hotes » est une liste") }
        guard liste.count <= maxHotesWasm else { throw ErreurContrat(.hoteInvalide, "\(maxHotesWasm) sites au plus") }
        var hotes: [String] = []
        for h in liste {
            guard let s = JSONLu.chaine(h), s == s.trimmingCharacters(in: .whitespacesAndNewlines),
                  case .success(let a) = AdresseReglage.normaliser(s) else {
                throw ErreurContrat(.hoteInvalide, "« \(JSONLu.chaine(h).map { ReglagePlugin.extrait($0, 60) } ?? "") »")
            }
            if !hotes.contains(a.ecriture) { hotes.append(a.ecriture) }
        }
        return hotes
    }

    /// Absolu, sans NUL, sans segment « .. », sans longueur démesurée. Avec `jetonAutorise`, `{dossier}/…` compte
    /// pour absolu (le jeton est remplacé par un dossier absolu avant tout usage).
    static func cheminAbsoluSain(_ brut: String, jetonAutorise: Bool = false) -> Bool {
        let chemin = jetonAutorise && brut.hasPrefix(jetonDossier + "/") ? "/_" + brut.dropFirst(jetonDossier.count) : brut
        guard chemin.hasPrefix("/"), chemin.unicodeScalars.count <= 1024,
              !chemin.unicodeScalars.contains(where: { $0.value == 0 }) else { return false }
        // Le jeton n'a de sens qu'en tête : ailleurs il serait un dossier littéral nommé « {dossier} », que
        // personne ne veut et que la lecture du manifeste ne doit pas laisser passer pour une substitution.
        guard !chemin.contains(jetonDossier) else { return false }
        return !segments(chemin).contains { $0.elementsEqual([".", "."]) }
    }

    /// Les segments d'un chemin, comptés en SCALAIRES : une marque combinante collée à une barre oblique
    /// ferait, sur des `Character`, un segment que Rust ne voit pas.
    static func segments(_ chemin: String) -> [Substring.UnicodeScalarView] {
        chemin.unicodeScalars.split(separator: "/", omittingEmptySubsequences: true).map { $0 }
    }

    static func lireActionsAutorisees(_ brut: Any?) throws(ErreurContrat) -> [ActionAutorisee] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw ErreurContrat(.actionInvalide) }
        if liste.count > maxActionsAutorisees { throw ErreurContrat(.actionsTropNombreuses, "\(liste.count)") }
        var actions: [ActionAutorisee] = []
        for element in liste {
            guard let a = JSONLu.objet(element), let type = JSONLu.chaine(a["type"]) else {
                throw ErreurContrat(.actionInvalide)
            }
            switch type {
            case "url":
                guard let schemasBruts = JSONLu.tableau(a["schemas"]), !schemasBruts.isEmpty else {
                    throw ErreurContrat(.actionInvalide, "schemas")
                }
                var schemas: [String] = []
                for s in schemasBruts {
                    guard let nom = JSONLu.chaine(s).map(AdressePlugin.minusculesASCII), AdressePlugin.schemaValide(nom) else {
                        throw ErreurContrat(.actionInvalide, "schemas")
                    }
                    if AdressePlugin.schemasInterdits.contains(nom) { throw ErreurContrat(.schemaActionInterdit, nom) }
                    if !schemas.contains(nom) { schemas.append(nom) }
                }
                var hotes: [String] = []
                if let hotesBruts = a["hotes"] {
                    guard let liste = JSONLu.tableau(hotesBruts) else { throw ErreurContrat(.hoteInvalide) }
                    for h in liste {
                        guard let nom = JSONLu.chaine(h).map(AdressePlugin.minusculesASCII), AdressePlugin.motifHoteValide(nom) else {
                            throw ErreurContrat(.hoteInvalide, JSONLu.chaine(h).map { String($0.prefix(60)) })
                        }
                        if !hotes.contains(nom) { hotes.append(nom) }
                    }
                }
                if hotes.isEmpty { throw ErreurContrat(.hotesManquants) }
                actions.append(.url(schemas: schemas, hotes: hotes))
            case "app":
                guard let idsBruts = JSONLu.tableau(a["ids"]), !idsBruts.isEmpty else {
                    throw ErreurContrat(.appIdInvalide)
                }
                var ids: [String] = []
                for i in idsBruts {
                    guard let id = JSONLu.chaine(i), AdressePlugin.identifiantApplicationValide(id) else {
                        throw ErreurContrat(.appIdInvalide, JSONLu.chaine(i).map { String($0.prefix(60)) })
                    }
                    if !ids.contains(id) { ids.append(id) }
                }
                actions.append(.app(ids: ids))
            default:
                throw ErreurContrat(.actionTypeInconnu, String(type.prefix(40)))
            }
        }
        return actions
    }

    // MARK: Transport résolu

    /// Remplace le jeton `{dossier}` (en tête d'un élément) par le chemin du dossier du plugin.
    public static func resoudre(_ element: String, dossier: String) -> String {
        guard element.hasPrefix(jetonDossier + "/") else { return element }
        let base = dossier.hasSuffix("/") ? String(dossier.dropLast()) : dossier
        return base + element.dropFirst(jetonDossier.count)
    }

    /// Le transport tel qu'on le lance ou le lit : tous les `{dossier}` remplacés. Seul usage du jeton.
    public func transportResolu(dossier: String) -> TransportPlugin {
        switch transport {
        case .exec(let argv): .exec(argv: argv.map { Self.resoudre($0, dossier: dossier) })
        case .http: transport
        case .file(let chemin): .file(chemin: Self.resoudre(chemin, dossier: dossier))
        // Le module est un NOM de fichier du dossier, jamais un chemin : rien à résoudre (`cheminModule`).
        case .wasm: transport
        }
    }

    /// Le chemin du module d'un plugin `wasm` dans son dossier ; `nil` pour les autres transports.
    public func cheminModule(dossier: String) -> String? {
        guard case .wasm(let module, _) = transport else { return nil }
        return (dossier.hasSuffix("/") ? String(dossier.dropLast()) : dossier) + "/" + module
    }

    // MARK: Forme normalisée (vecteurs d'or)

    /// L'arbre JSON canonique du manifeste lu : tous les défauts posés. C'est ce que les vecteurs d'or
    /// comparent (le SDK Rust produit le même).
    public var normalise: [String: Any] {
        let transportJSON: [String: Any]
        switch transport {
        case .exec(let argv): transportJSON = ["type": "exec", "argv": argv]
        case .http(let url):
            var h: [String: Any] = ["type": "http", "url": url]
            if !entetes.isEmpty { h["entetes"] = entetes }
            transportJSON = h
        case .file(let chemin): transportJSON = ["type": "file", "chemin": chemin]
        case .wasm(let module, let hotes):
            var w: [String: Any] = ["type": "wasm", "module": module, "hotes": hotes]
            if !entetes.isEmpty { w["entetes"] = entetes }
            transportJSON = w
        }
        let actions: [[String: Any]] = actionsAutorisees.map {
            switch $0 {
            case .url(let schemas, let hotes): ["type": "url", "schemas": schemas, "hotes": hotes]
            case .app(let ids): ["type": "app", "ids": ids]
            }
        }
        var arbre: [String: Any] = ["schema": schema, "id": id, "nom": nom, "version": version,
                                    "composant": composant.rawValue, "formes": formes.map(\.rawValue),
                                    "transport": transportJSON, "relecture_s": relectureSecondes,
                                    "actions_autorisees": actions]
        // Les champs de la version 2 n'apparaissent que remplis : l'arbre d'un manifeste de schéma 1 ne change pas.
        if let nomTraduit { arbre["nom_traduit"] = nomTraduit }
        if !reglages.isEmpty { arbre["reglages"] = reglages.map(\.normalise) }
        if !secrets.isEmpty { arbre["secrets"] = secrets.map(\.normalise) }
        if !commandes.isEmpty { arbre["commandes"] = commandes.map(\.normalise) }
        if !lectures.isEmpty { arbre["lectures"] = lectures.map(\.normalise) }
        if let abonnement { arbre["abonnement"] = abonnement.normalise }
        if !points.estVide { arbre["points"] = points.normalise }
        if !connecteurs.isEmpty { arbre["connecteurs"] = connecteurs }
        // Les effets RETENUS de la chorégraphie (tâche #73), comme le SDK Rust : `{ moment: effet }`.
        if !choregraphie.effets.isEmpty {   // une chorégraphie toute ignorée n'a que des raisons : rien dans l'arbre
            arbre["choregraphie"] = Dictionary(uniqueKeysWithValues: choregraphie.effets.map { ($0.key.rawValue, $0.value.rawValue) })
        }
        return arbre
    }
}
