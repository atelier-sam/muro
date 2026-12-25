// CommandePlugin.swift
//
// Les COMMANDES déclarées d'un plugin (contrat v2, V1 §1.3) : ce qu'un plugin peut FAIRE faire au Dashboard, sur le
// toucher de la personne, vers un serveur qu'elle connaît (allumer une lampe, relancer un service). Même contrat que
// `plugin-sdk/crates/dashboard-plugin/src/commande.rs` : mêmes vecteurs d'or (`manifestes-v2.json`,
// `filtre-actions.json`, `reponses.json`), mêmes codes.
//
// Un plugin LIT ; il n'agit jamais de lui-même. Une commande est une requête `POST` ou `PUT` que le MANIFESTE écrit
// d'avance (c'est ce que la personne approuve) et que la réponse du plugin ne peut que CITER, par son identifiant
// (`{"type": "commande", "id": "basculer"}`) : jamais une adresse, un corps ou un en-tête venu de la réponse, et pas
// même le texte du bouton (c'est le `libelle` du manifeste). L'hôte l'exécute au toucher (`ExecutionCommandePlugin`).
//
// Ce fichier juge la FORME :
//  - douze commandes au plus ; un identifiant (même alphabet qu'une clé de réglage, unique), un libellé de bouton
//    (24 caractères), une méthode `POST` ou `PUT` (jamais une lecture ni une suppression) ;
//  - une adresse jugée comme celle d'un transport `http` : gabarits `{reglage.cle}` dans le chemin et la requête
//    (valeur encodée), ou comme TOUT le site (un réglage de type adresse, choisi par la personne) ;
//  - un corps JSON facultatif, objet ou liste : 64 valeurs au plus, 4 niveaux, des ENTIERS seulement (une valeur
//    réglée se cite par gabarit), des chaînes de 256 caractères au plus dont les seuls gabarits sont `{reglage.cle}` ;
//  - des en-têtes comme ceux d'un transport `http` (un jeton s'y cite : `Authorization: Bearer {secret.jeton}`), sans
//    `Content-Type` : l'hôte pose `application/json` quand il y a un corps ;
//  - (V1.7) UN paramètre au plus, `parametres: {nom: {type, min, max, pas}}`, que le corps cite par `{valeur.nom}` : la
//    valeur d'un geste (glisser sur une lampe), bornée et arrondie au pas par l'hôte (`ParametrePlugin`). Une chaîne du
//    corps qui n'est QUE ce gabarit prend le type de la valeur (un nombre) ; mêlée à du texte, elle devient du texte.
//    Un paramètre que le corps ne cite pas est refusé, comme une citation sans paramètre déclaré ou hors du corps.
//
//  - `domaines` : la commande pilote l'élément TOUCHÉ, que le corps cite par `{element.entite}` (`DomainePlugin`). L'un ne va
//    pas sans l'autre.
//
// Rien d'autre venu de la réponse du plugin n'entre dans une commande : les autres gabarits ne lisent que ce que la personne a
// saisi ou fait (réglages, geste).

import Foundation

public enum MethodeCommande: String, Equatable, Sendable {
    case post = "POST"
    case put = "PUT"
}

/// Le corps JSON d'une commande, tel que le manifeste l'écrit. Un type FERMÉ plutôt qu'un `Any` : ce qui peut s'y
/// trouver est exactement ce que le contrat permet, et deux corps se comparent.
public indirect enum CorpsCommande: Equatable, Sendable {
    case nul
    case booleen(Bool)
    case entier(Int)
    case texte(String)
    case liste([CorpsCommande])
    case objet([TexteExact: CorpsCommande])

    /// L'arbre JSON natif (celui que `LecteurJSON` produit) : ce que les vecteurs d'or comparent.
    public var normalise: Any {
        switch self {
        case .nul: NSNull()
        case .booleen(let b): b
        case .entier(let n): n
        case .texte(let s): s
        case .liste(let l): l.map(\.normalise)
        case .objet(let o): o.mapValues(\.normalise).pourFoundation
        }
    }
}

public struct CommandePlugin: Equatable, Sendable {
    public let id: String
    /// Le texte du bouton : celui du manifeste, jamais celui d'une réponse.
    public let libelle: String
    public let methode: MethodeCommande
    /// L'adresse, avec ses gabarits `{reglage.cle}` éventuels.
    public let url: String
    public let corps: CorpsCommande?
    /// La valeur d'un geste (V1.7) : un paramètre au plus, que le corps cite par `{valeur.nom}`. Vide = un bouton.
    public let parametres: [String: ParametrePlugin]
    /// Les familles d'appareils que la commande pilote : le corps cite alors `{element.entite}`, l'entité de l'élément que la
    /// personne touche. Vide = une commande dont tout est écrit d'avance.
    public let domaines: [DomaineCommande]
    /// nom → modèle de valeur, comme les en-têtes d'un transport `http`.
    public let entetes: [String: String]

    public init(id: String, libelle: String, methode: MethodeCommande, url: String,
                corps: CorpsCommande? = nil, parametres: [String: ParametrePlugin] = [:],
                domaines: [DomaineCommande] = [], entetes: [String: String] = [:]) {
        self.id = id; self.libelle = libelle; self.methode = methode; self.url = url
        self.corps = corps; self.parametres = parametres; self.domaines = domaines; self.entetes = entetes
    }

    /// Le paramètre de cette commande à valeur (le nom que le corps cite, et sa forme), ou `nil` pour un bouton.
    public var parametre: (nom: String, forme: ParametrePlugin)? {
        parametres.first.map { (nom: $0.key, forme: $0.value) }
    }

    /// Commandes permises dans un manifeste.
    public static let max = 12
    /// Valeurs (conteneurs compris) permises dans le corps d'une commande.
    public static let maxNoeudsCorps = 64
    /// Niveaux d'imbrication permis dans un corps (le corps lui-même est le niveau 1).
    public static let profondeurCorps = 4
    /// Longueur d'une chaîne du corps (gabarits compris), en scalaires.
    public static let borneTexteCorps = 256
    /// Longueur d'un nom de champ du corps, en scalaires.
    public static let borneCleCorps = 64
    /// Le plus grand entier écrit dans un corps : 2^53 - 1, ce que tout lecteur JSON garde exactement.
    public static let entierMaxCorps = 9_007_199_254_740_991

    /// L'arbre canonique des vecteurs d'or.
    var normalise: [String: Any] {
        var o: [String: Any] = ["id": id, "libelle": libelle, "methode": methode.rawValue, "url": url]
        if let corps { o["corps"] = corps.normalise }
        if !parametres.isEmpty { o["parametres"] = parametres.mapValues(\.normalise) }
        if !domaines.isEmpty { o["domaines"] = domaines.map(\.rawValue) }
        if !entetes.isEmpty { o["entetes"] = entetes }
        return o
    }

    /// Les noms des jetons que les en-têtes de cette commande citent (ordre d'apparition, sans doublon).
    public var nomsDeJetons: [String] { SecretPlugin.nomsCites(dansEntetes: entetes) }

    /// Les noms des en-têtes dont la valeur porte un jeton (triés) : ce que l'écran d'approbation nomme.
    public var entetesPortantUnJeton: [String] {
        entetes.keys.sorted().filter { nom in
            guard case .success(let morceaux) = SecretPlugin.decouper(entetes[nom] ?? "") else { return false }
            return morceaux.contains { if case .secret = $0 { true } else { false } }
        }
    }

    /// Le corps tel que le manifeste l'écrit, gabarits compris, sous sa forme canonique : ce que l'écran d'approbation montre et
    /// ce dont la capacité porte l'empreinte. `nil` : pas de corps.
    public var corpsEcrit: String? { corps.map { JSONCanonique.ecrire($0) } }

    /// Le SHA-256 de `corpsEcrit` : un corps qui change est une capacité qui change.
    public var empreinteDuCorps: String? { corpsEcrit.map { EmpreintesPlugin.sha256(Data($0.utf8)) } }

    // MARK: Lecture

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.commandeInvalide, detail) }

    /// Le tableau `commandes` d'un manifeste de schéma 2 (absent = aucune commande).
    static func lire(_ brut: Any?, reglages: [ReglagePlugin],
                     secrets: [SecretPlugin]) throws(ErreurContrat) -> [CommandePlugin] {
        guard let brut else { return [] }
        guard let liste = JSONLu.tableau(brut) else { throw refus("commandes") }
        if liste.count > max { throw ErreurContrat(.commandesTropNombreuses, "\(liste.count)") }
        var commandes: [CommandePlugin] = []
        for element in liste {
            let c = try lireUne(element, reglages: reglages, secrets: secrets)
            if commandes.contains(where: { $0.id == c.id }) { throw refus("id en double : \(c.id)") }
            commandes.append(c)
        }
        return commandes
    }

    private static func lireUne(_ element: Any, reglages: [ReglagePlugin],
                                secrets: [SecretPlugin]) throws(ErreurContrat) -> CommandePlugin {
        guard let o = JSONLu.objet(element) else { throw refus("une commande doit être un objet") }
        guard let id = JSONLu.chaine(o["id"]), ReglagePlugin.cleValide(id) else {
            throw refus("id : \(JSONLu.chaine(o["id"]).map { ReglagePlugin.extrait($0, 40) } ?? "")")
        }
        let libelle = TextePlugin.assainir(JSONLu.chaine(o["libelle"]) ?? "", max: TextePlugin.Borne.actionLabel)
        if libelle.isEmpty { throw refus("\(id) : libelle") }
        // Le jeton d'une commande se cite dans un en-tête, comme celui d'une lecture : un champ « secret » qui ne
        // ferait rien laisserait croire que le jeton part.
        if o["secret"] != nil {
            throw refus("\(id) : « secret » n'existe pas ; cite le jeton dans « entetes » (\"Authorization\": \"Bearer {secret.nom}\")")
        }
        guard let methodeBrute = JSONLu.chaine(o["methode"]), let methode = MethodeCommande(rawValue: methodeBrute) else {
            throw refus("\(id) : methode (POST ou PUT)")
        }

        guard let url = JSONLu.chaine(o["url"]), url.unicodeScalars.count <= TextePlugin.Borne.url else {
            throw refus("\(id) : url")
        }
        // Même jugement que l'adresse d'un transport `http` : gabarits remplacés par un substitut valide, puis analyseur
        // strict. Un gabarit refusé est dit comme un défaut de COMMANDE (même code que le SDK Rust).
        let analysable: String
        do { analysable = try ReglagePlugin.substituerPourAnalyse(url, reglages: reglages) }
        catch { throw refus("\(id) : url : gabarit \(error.detail ?? "")") }
        guard let adresse = AdressePlugin.analyser(analysable) else {
            throw refus("\(id) : url : \(ReglagePlugin.extrait(url, 80))")
        }
        guard adresse.schema == "http" || adresse.schema == "https" else { throw refus("\(id) : url : schéma \(adresse.schema)") }
        if CiblePlugin.contientUneRemontee(analysable) { throw refus("\(id) : url : « .. » : \(ReglagePlugin.extrait(url, 80))") }

        // Les paramètres se lisent AVANT le corps : le corps cite `{valeur.nom}`, qui doit être déclaré.
        let parametres = try ParametrePlugin.lireTous(id: id, o["parametres"])
        // Les domaines aussi : `{element.entite}` n'est permis que s'il y en a.
        let domaines: [DomaineCommande]
        switch DomaineCommande.lire(o["domaines"]) {
        case .success(let d): domaines = d
        case .failure(let raison): throw refus("\(id) : \(raison.phrase)")
        }
        var corps: CorpsCommande?
        if let brutCorps = o["corps"] {
            corps = try lireCorps(id: id, brutCorps, Citables(reglages: reglages, parametres: parametres, domaines: domaines))
        }
        // « Pilote tes lampes » n'est vrai que si la requête ne peut viser qu'une lampe : celle qu'on touche (`CiblePlugin`).
        if !domaines.isEmpty {
            if let r = CiblePlugin.verifierUneSeuleCible(corps) { throw refus("\(id) : domaines : \(r.phrase)") }
            guard CiblePlugin.viseUneFamille(url, domaines) else {
                throw refus("\(id) : domaines : l'adresse doit être /api/services/<famille>/<service>, d'une famille déclarée (un script : turn_on, turn_off ou toggle ; jamais reload)")
            }
        }
        // Un paramètre que le corps ne cite pas ne ferait rien : le geste de la personne partirait sans sa valeur.
        for nom in parametres.keys.sorted() {
            guard corps?.cite(.valeur(nom)) == true else {
                throw refus("\(id) : parametres : « \(nom) » n'est cité par aucun {valeur.\(nom)} du corps")
            }
        }

        let entetes: [String: String]
        do { entetes = try SecretPlugin.lireEntetes(o["entetes"], reglages: reglages, secrets: secrets) }
        catch { throw ErreurContrat(error.code, "\(id) : \(error.detail ?? "")") }
        // L'hôte pose `Content-Type: application/json` quand il y a un corps : un plugin ne le redit pas.
        if entetes.keys.contains(where: { AdressePlugin.minusculesASCII($0) == "content-type" }) {
            throw ErreurContrat(.enteteInvalide, "\(id) : « Content-Type » est posé par l'app")
        }
        return CommandePlugin(id: id, libelle: libelle, methode: methode, url: url, corps: corps,
                              parametres: parametres, domaines: domaines, entetes: entetes)
    }

    // MARK: Le corps

    /// Ce que le corps d'une commande peut citer.
    private struct Citables {
        let reglages: [ReglagePlugin]
        let parametres: [String: ParametrePlugin]
        let domaines: [DomaineCommande]
    }

    /// Un objet ou une liste, borné, dont seules les chaînes portent des gabarits.
    private static func lireCorps(id: String, _ brut: Any, _ citables: Citables) throws(ErreurContrat) -> CorpsCommande {
        func mauvais(_ raison: String) -> ErreurContrat { refus("\(id) : corps : \(raison)") }
        guard brut is ObjetJSON || brut is [Any] else { throw mauvais("un objet ou une liste") }
        var noeuds = 0
        return try parcourir(brut, profondeur: 1, noeuds: &noeuds, citables: citables, mauvais: mauvais)
    }

    private static func parcourir(_ v: Any, profondeur: Int, noeuds: inout Int, citables: Citables,
                                  mauvais: (String) -> ErreurContrat) throws(ErreurContrat) -> CorpsCommande {
        noeuds += 1
        if noeuds > maxNoeudsCorps { throw mauvais("\(maxNoeudsCorps) valeurs au plus") }
        switch v {
        case is NSNull:
            return .nul
        case let b as Bool:
            return .booleen(b)
        case let n as Int:
            guard (-entierMaxCorps...entierMaxCorps).contains(n) else {
                throw mauvais("un nombre du corps est un entier de 15 chiffres au plus (une valeur réglée se cite par gabarit)")
            }
            return .entier(n)
        case is Double:
            throw mauvais("un nombre du corps est un entier de 15 chiffres au plus (une valeur réglée se cite par gabarit)")
        case let s as String:
            guard s.unicodeScalars.count <= borneTexteCorps else { throw mauvais("une chaîne dépasse \(borneTexteCorps) caractères") }
            try verifierGabarits(s, citables, mauvais: mauvais)
            return .texte(s)
        case let liste as [Any]:
            guard profondeur <= profondeurCorps else { throw mauvais("\(profondeurCorps) niveaux au plus") }
            var sortie: [CorpsCommande] = []
            for e in liste {
                sortie.append(try parcourir(e, profondeur: profondeur + 1, noeuds: &noeuds, citables: citables, mauvais: mauvais))
            }
            return .liste(sortie)
        case let champs as ObjetJSON:
            guard profondeur <= profondeurCorps else { throw mauvais("\(profondeurCorps) niveaux au plus") }
            var sortie: [TexteExact: CorpsCommande] = [:]
            for (cle, valeur) in champs {
                let nom = cle.texte
                let n = nom.unicodeScalars.count
                // « Contrôle » au sens de la catégorie Cc, comme `char::is_control` du SDK Rust.
                if !(1...borneCleCorps).contains(n)
                    || nom.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0 == "{" || $0 == "}" }) {
                    throw mauvais("nom de champ : \(ReglagePlugin.extrait(nom, 40))")
                }
                sortie[cle] = try parcourir(valeur, profondeur: profondeur + 1, noeuds: &noeuds, citables: citables, mauvais: mauvais)
            }
            return .objet(sortie)
        default:
            throw mauvais("valeur inconnue")
        }
    }

    /// Les gabarits d'une chaîne du corps : `{reglage.cle}` d'un réglage déclaré qui n'est pas une adresse, et
    /// `{valeur.nom}` d'un paramètre déclaré de la commande. Un jeton ne se cite que dans un en-tête, jamais dans un corps.
    /// `{element.entite}` demande des `domaines`, et doit être TOUT le texte (« {element.entite}_2 » désignerait une autre
    /// entité que celle que la personne touche).
    private static func verifierGabarits(_ texte: String, _ citables: Citables,
                                         mauvais: (String) -> ErreurContrat) throws(ErreurContrat) {
        let morceaux: [SecretPlugin.MorceauModele]
        switch SecretPlugin.decouper(texte) {
        case .success(let m): morceaux = m
        case .failure(.accoladeSeule): throw mauvais("accolade fermante seule")
        case .failure(.nonFerme): throw mauvais("gabarit non fermé")
        case .failure(.inconnu(let j)): throw mauvais("gabarit inconnu : \(j)")
        }
        for m in morceaux {
            switch m {
            case .texte: break
            case .secret: throw mauvais("un jeton ne se cite que dans un en-tête, jamais dans le corps")
            case .valeur(let cle):
                guard citables.parametres[cle] != nil else {
                    throw mauvais("« \(ReglagePlugin.extrait(cle, 40)) » n'est pas un paramètre déclaré")
                }
            case .element:
                guard !citables.domaines.isEmpty else {
                    throw mauvais("« \(DomaineCommande.gabarit) » demande que la commande déclare « domaines »")
                }
                guard morceaux.count == 1 else { throw mauvais("« \(DomaineCommande.gabarit) » est tout le texte, rien devant ni derrière") }
            case .reglage(let cle):
                guard let r = citables.reglages.first(where: { $0.cle == cle }) else {
                    throw mauvais("« \(ReglagePlugin.extrait(cle, 40)) » n'est pas un réglage déclaré")
                }
                if r.type == .adresse { throw mauvais("une adresse ne se cite pas dans le corps") }
            }
        }
    }
}

// MARK: - Remplir le corps

extension CorpsCommande {

    /// Une chaîne de ce corps cite-t-elle ce gabarit ? (Ils sont déjà jugés : on découpe, on ne réanalyse pas.)
    func cite(_ gabarit: SecretPlugin.MorceauModele) -> Bool {
        switch self {
        case .nul, .booleen, .entier: return false
        case .texte(let s):
            guard case .success(let morceaux) = SecretPlugin.decouper(s) else { return false }
            return morceaux.contains(gabarit)
        case .liste(let l): return l.contains { $0.cite(gabarit) }
        case .objet(let o): return o.values.contains { $0.cite(gabarit) }
        }
    }

    /// Remplace les gabarits d'une chaîne par les valeurs de l'exemplaire. Une chaîne qui n'est QUE un gabarit prend le
    /// TYPE de la valeur (un réglage « nombre » devient un nombre, un « booléen » un booléen : `{"luminosite":
    /// "{reglage.niveau}"}` envoie `{"luminosite": 128}`). Une chaîne qui mêle texte et gabarits reste une chaîne.
    /// `{valeur.nom}` (V1.7) suit la même règle : seul, il devient le NOMBRE du geste ; mêlé à du texte, il s'y écrit.
    /// `element` : l'entité de l'élément touché, DÉJÀ jugée par l'appelant (`ExecutionCommandePlugin.preparer`), `nil` pour une
    /// commande ordinaire. C'est tout ce qui peut venir d'une réponse de plugin.
    func remplir(reglages: [ReglagePlugin], valeurs: [String: ValeurCommande] = [:], element: String? = nil,
                 valeur: (ReglagePlugin) -> ValeurReglage?) -> Result<Any, EchecCommande> {
        switch self {
        case .nul: return .success(NSNull())
        case .booleen(let b): return .success(b)
        case .entier(let n): return .success(n)
        case .texte(let s): return Self.remplirTexte(s, reglages: reglages, valeurs: valeurs, element: element, valeur: valeur)
        case .liste(let l):
            var sortie: [Any] = []
            for e in l {
                switch e.remplir(reglages: reglages, valeurs: valeurs, element: element, valeur: valeur) {
                case .success(let v): sortie.append(v)
                case .failure(let f): return .failure(f)
                }
            }
            return .success(sortie)
        case .objet(let o):
            var sortie: ObjetJSON = [:]
            for (nom, e) in o {
                switch e.remplir(reglages: reglages, valeurs: valeurs, element: element, valeur: valeur) {
                case .success(let v): sortie[nom] = v
                case .failure(let f): return .failure(f)
                }
            }
            return .success(sortie)
        }
    }

    private static func remplirTexte(_ s: String, reglages: [ReglagePlugin], valeurs: [String: ValeurCommande], element: String?,
                                     valeur: (ReglagePlugin) -> ValeurReglage?) -> Result<Any, EchecCommande> {
        guard case .success(let morceaux) = SecretPlugin.decouper(s) else { return .failure(.corpsIllisible) }
        func valeurDe(_ cle: String) -> Result<(ReglagePlugin, ValeurReglage), EchecCommande> {
            guard let r = reglages.first(where: { $0.cle == cle }), r.type != .adresse else { return .failure(.corpsIllisible) }
            guard let v = valeur(r) else { return .failure(.reglageManquant(r.libelle)) }
            return .success((r, v))
        }
        // Un gabarit seul : la valeur garde son type.
        if morceaux.count == 1, case .reglage(let cle) = morceaux[0] {
            switch valeurDe(cle) {
            case .success(let (_, v)): return .success(v.json)
            case .failure(let f): return .failure(f)
            }
        }
        if morceaux.count == 1, case .valeur(let cle) = morceaux[0] {
            guard let v = valeurs[cle] else { return .failure(.valeurManquante) }
            return .success(v.json)
        }
        if morceaux == [.element] {
            guard let element else { return .failure(.elementManquant) }
            return .success(element)
        }
        var sortie = ""
        for m in morceaux {
            switch m {
            case .texte(let t): sortie += t
            case .secret, .element: return .failure(.corpsIllisible)
            case .valeur(let cle):
                guard let v = valeurs[cle] else { return .failure(.valeurManquante) }
                sortie += v.enTexte
            case .reglage(let cle):
                switch valeurDe(cle) {
                case .success(let (_, v)): sortie += v.enTexte
                case .failure(let f): return .failure(f)
                }
            }
        }
        return .success(sortie)
    }
}
