// ReglagePlugin.swift
//
// Les RÉGLAGES d'un plugin (contrat v2, V1 §1.1) et les gabarits `{reglage.cle}` de son adresse. Même contrat que
// `plugin-sdk/crates/dashboard-plugin/src/reglage.rs` : mêmes vecteurs d'or (`manifestes-v2.json`), mêmes codes.
//
// Un plugin déclare ce que la personne peut régler POUR CHAQUE EXEMPLAIRE (deux serveurs, deux comptes…) : un
// texte, un nombre, un oui/non, un choix, ou une ADRESSE (un site et un port éventuel). Le manifeste ne dit que la
// forme du formulaire ; les valeurs sont celles que la personne saisit, exemplaire par exemplaire.
//
// Deux règles de sûreté vivent ici :
//  - une adresse n'a JAMAIS de valeur par défaut dans le manifeste : le serveur auquel un exemplaire parle est choisi
//    par la personne, jamais désigné par le plugin seul ;
//  - un gabarit `{reglage.cle}` ne se glisse dans une adresse que dans son chemin ou sa requête (la valeur y est
//    ENCODÉE), ou comme TOUT le site, et alors seulement si le réglage est une adresse. Aucun autre endroit, aucun
//    autre jeton : un manifeste qui s'y essaie est refusé à la lecture.

import Foundation

/// Ce que la personne saisit pour un réglage.
public enum TypeReglagePlugin: String, CaseIterable, Sendable {
    case texte, nombre, booleen, choix, adresse
}

/// Une valeur saisie (ou proposée par défaut) pour un réglage. Jamais un secret : ce fichier-là se lit, se copie
/// et se sauvegarde ; les secrets vont au trousseau (§1.2).
public enum ValeurReglage: Equatable, Sendable, Codable {
    case texte(String)
    case nombre(Double)
    case booleen(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Bool d'abord : `Double` ne décode pas un booléen JSON, mais l'ordre rend l'intention lisible.
        if let b = try? c.decode(Bool.self) { self = .booleen(b); return }
        if let n = try? c.decode(Double.self) { self = .nombre(n); return }
        self = .texte(try c.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .texte(let s): try c.encode(s)
        case .nombre(let n): try c.encode(n)
        case .booleen(let b): try c.encode(b)
        }
    }

    /// L'écriture de la valeur dans un gabarit d'adresse ou dans l'entrée d'un plugin (avant tout encodage).
    public var enTexte: String {
        switch self {
        case .texte(let s): s
        case .nombre(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .booleen(let b): b ? "true" : "false"
        }
    }

    /// L'arbre JSON de la valeur (le nombre entier reste un entier : `8123`, pas `8123.0`).
    public var json: Any {
        switch self {
        case .texte(let s): s
        case .nombre(let n): n == n.rounded() && abs(n) < 1e15 ? Int(n) : n
        case .booleen(let b): b
        }
    }
}

/// Un réglage déclaré : la forme d'un champ du formulaire « Ajouter un exemplaire ».
public struct ReglagePlugin: Equatable, Sendable {
    public let cle: String
    public let type: TypeReglagePlugin
    public let libelle: String
    /// Jamais pour une adresse.
    public let defaut: ValeurReglage?
    /// Les valeurs permises (réglage « choix » seulement).
    public let choix: [String]
    /// Un exemplaire ne se lance pas tant qu'un réglage requis n'a ni valeur ni défaut.
    public let requis: Bool

    public init(cle: String, type: TypeReglagePlugin, libelle: String, defaut: ValeurReglage? = nil,
                choix: [String] = [], requis: Bool = false) {
        self.cle = cle; self.type = type; self.libelle = libelle
        self.defaut = defaut; self.choix = choix; self.requis = requis
    }

    /// Réglages permis dans un manifeste.
    public static let max = 12
    /// Valeurs permises d'un réglage « choix », et leur longueur (scalaires).
    public static let maxChoix = 16, borneChoix = 40
    /// Longueur d'un texte, par défaut ou saisi (scalaires).
    public static let borneTexte = 200
    /// Longueur de la clé (scalaires).
    public static let borneCle = 32
    /// Le jeton d'un réglage dans un gabarit : `{reglage.cle}`.
    public static let prefixeJeton = "{reglage."

    /// `^[a-z][a-z0-9_]{0,31}$`
    public static func cleValide(_ cle: String) -> Bool {
        let s = Array(cle.unicodeScalars)
        guard (1...borneCle).contains(s.count), let premier = s.first else { return false }
        func minuscule(_ c: Unicode.Scalar) -> Bool { c.value >= 0x61 && c.value <= 0x7A }
        func chiffre(_ c: Unicode.Scalar) -> Bool { c.value >= 0x30 && c.value <= 0x39 }
        guard minuscule(premier) else { return false }
        return s.dropFirst().allSatisfy { minuscule($0) || chiffre($0) || $0 == "_" }
    }

    /// L'arbre JSON du réglage, pour la forme normalisée des vecteurs d'or.
    var normalise: [String: Any] {
        var o: [String: Any] = ["cle": cle, "type": type.rawValue, "libelle": libelle, "requis": requis]
        if let defaut { o["defaut"] = defaut.json }
        if !choix.isEmpty { o["choix"] = choix }
        return o
    }

    // MARK: Lecture

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.reglageInvalide, detail) }

    /// Les `n` premiers scalaires, pour un détail d'erreur (jamais un secret : c'est ce que le plugin a écrit).
    static func extrait(_ s: some StringProtocol, _ n: Int) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s.unicodeScalars.prefix(n))
        return String(v)
    }

    /// Le tableau `reglages` d'un manifeste de schéma 2 (absent = aucun réglage).
    static func lire(_ brut: Any?) throws(ErreurContrat) -> [ReglagePlugin] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw refus("reglages") }
        if liste.count > max { throw ErreurContrat(.reglagesTropNombreux, "\(liste.count)") }
        var reglages: [ReglagePlugin] = []
        for element in liste {
            let r = try lireUn(element)
            if reglages.contains(where: { $0.cle == r.cle }) { throw refus("cle en double : \(r.cle)") }
            reglages.append(r)
        }
        return reglages
    }

    private static func lireUn(_ element: Any) throws(ErreurContrat) -> ReglagePlugin {
        guard let o = JSONLu.objet(element) else { throw refus("un réglage doit être un objet") }

        guard let cle = JSONLu.chaine(o["cle"]), cleValide(cle) else {
            throw refus("cle : \(JSONLu.chaine(o["cle"]).map { extrait($0, 40) } ?? "")")
        }
        guard let type = JSONLu.chaine(o["type"]).flatMap(TypeReglagePlugin.init(rawValue:)) else {
            throw refus("\(cle) : type")
        }
        let libelle = TextePlugin.assainir(JSONLu.chaine(o["libelle"]) ?? "", max: TextePlugin.Borne.libelle)
        if libelle.isEmpty { throw refus("\(cle) : libelle") }
        var requis = false
        if let brut = o["requis"] {
            guard let b = brut as? Bool else { throw refus("\(cle) : requis") }
            requis = b
        }

        // Les valeurs d'un choix : exactes (jamais tronquées en silence : ce sont des identifiants), distinctes.
        var choix: [String] = []
        if type == .choix {
            guard let liste = JSONLu.tableau(o["choix"]), (1...maxChoix).contains(liste.count) else {
                throw refus("\(cle) : choix")
            }
            for v in liste {
                guard let s = JSONLu.chaine(v), !s.isEmpty, s.unicodeScalars.count <= borneChoix,
                      TextePlugin.assainir(s, max: borneChoix) == s, !choix.contains(s) else {
                    throw refus("\(cle) : choix")
                }
                choix.append(s)
            }
        } else if o["choix"] != nil {
            throw refus("\(cle) : « choix » n'a de sens que pour un réglage « choix »")
        }

        let defaut = try lireDefaut(cle: cle, type: type, brut: o["defaut"], choix: choix)
        return ReglagePlugin(cle: cle, type: type, libelle: libelle, defaut: defaut, choix: choix, requis: requis)
    }

    private static func lireDefaut(cle: String, type: TypeReglagePlugin, brut: Any?,
                                   choix: [String]) throws(ErreurContrat) -> ValeurReglage? {
        guard let brut else { return nil }
        let invalide = refus("\(cle) : defaut")
        switch type {
        case .texte:
            guard let s = JSONLu.chaine(brut) else { throw invalide }
            return .texte(TextePlugin.assainir(s, max: borneTexte))
        case .nombre:
            guard let n = JSONLu.nombre(brut) else { throw invalide }
            return .nombre(n)
        case .booleen:
            guard let b = brut as? Bool else { throw invalide }
            return .booleen(b)
        case .choix:
            guard let s = JSONLu.chaine(brut), choix.contains(s) else { throw invalide }
            return .texte(s)
        case .adresse:
            // Le serveur est choisi par la personne, jamais désigné par le plugin seul.
            throw refus("\(cle) : une adresse n'a pas de valeur par défaut")
        }
    }

    // MARK: Gabarits d'adresse

    /// Remplace chaque jeton `{reglage.cle}` d'une adresse de transport par un substitut VALIDE, pour que l'analyseur
    /// d'adresses strict (`AdressePlugin.analyser`) juge la forme de l'adresse sans connaître les valeurs. Les règles :
    ///  - le jeton ne cite qu'un réglage DÉCLARÉ ;
    ///  - dans le site, le jeton est TOUT le site (rien devant, rien derrière) et le réglage est une adresse ;
    ///  - dans le chemin ou la requête, le réglage n'est pas une adresse ;
    ///  - jamais dans le fragment (`#…`), qui ne part pas au serveur ;
    ///  - jamais avant `://` ; toute autre accolade est refusée.
    static func substituerPourAnalyse(_ url: String, reglages: [ReglagePlugin]) throws(ErreurContrat) -> String {
        func refusGabarit(_ detail: String) -> ErreurContrat { ErreurContrat(.gabaritInvalide, detail) }

        let u = Array(url.unicodeScalars)
        let prefixe = Array(prefixeJeton.unicodeScalars)
        func reste(_ i: Int) -> String { extrait(String(String.UnicodeScalarView(u[i...])), 40) }

        var debutSite: Int?
        if u.count >= 3 {
            for i in 0...(u.count - 3) where u[i] == ":" && u[i + 1] == "/" && u[i + 2] == "/" { debutSite = i + 3; break }
        }
        var finSite: Int?
        if let d = debutSite {
            finSite = u[d...].firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? u.count
        }
        // Le fragment ne part jamais au serveur : un réglage écrit là se déclarerait utile sans jamais rien changer à la
        // requête (revue Codex du 25/11/2026). Aucune clé ne porte « # » : le premier est bien le début du fragment.
        let debutFragment = u.firstIndex(of: "#")

        var sortie = String.UnicodeScalarView()
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == "{" {
                guard i + prefixe.count <= u.count, Array(u[i..<(i + prefixe.count)]) == prefixe else {
                    throw refusGabarit(reste(i))
                }
                let debutCle = i + prefixe.count
                guard let fermeture = u[debutCle...].firstIndex(of: "}") else { throw refusGabarit(reste(i)) }
                let cle = String(String.UnicodeScalarView(u[debutCle..<fermeture]))
                guard cleValide(cle), let reglage = reglages.first(where: { $0.cle == cle }) else {
                    throw refusGabarit(extrait(cle, 40))
                }
                let finJeton = fermeture + 1
                if let df = debutFragment, i > df { throw refusGabarit(cle) }
                if let d = debutSite, let f = finSite, i >= d, i < f {
                    // Dans le site : le jeton EST le site, et ce réglage est une adresse.
                    if reglage.type != .adresse || i != d || finJeton != f { throw refusGabarit(cle) }
                    sortie.append(contentsOf: "exemple.test".unicodeScalars)
                } else if let d = debutSite, i >= d {
                    if reglage.type == .adresse { throw refusGabarit(cle) }
                    sortie.append("x")
                } else {
                    // Avant `://` (le schéma), ou pas de `://` du tout : l'analyseur dira le reste, mais un jeton
                    // n'a rien à faire là.
                    throw refusGabarit(cle)
                }
                i = finJeton
            } else if c == "}" {
                throw refusGabarit(reste(i))
            } else {
                sortie.append(c)
                i += 1
            }
        }
        return String(sortie)
    }
}
