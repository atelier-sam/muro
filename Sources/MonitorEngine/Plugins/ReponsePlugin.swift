// ReponsePlugin.swift
//
// Ce qu'un plugin RÉPOND à chaque lecture. Une réponse est lue, jamais exécutée : chaque champ est typé, borné
// et assaini (`TextePlugin`) avant d'atteindre une vue. Règles de tolérance (partagées avec le SDK Rust) :
//
//  - un champ INCONNU est ignoré (le contrat grandit sans casser les plugins d'hier) ;
//  - une version majeure SUPÉRIEURE est refusée avec sa phrase ;
//  - un champ OBLIGATOIRE absent ou mal typé refuse la réponse entière : la fraîcheur (`generated_at_epoch`),
//    le statut, les données du composant ;
//  - un ÉLÉMENT de liste mal écrit (une ligne, une action) est ÉCARTÉ seul : un plugin qui se
//    trompe sur une ligne ne perd pas les onze autres ;
//  - la réponse ne dit PAS où elle se place ni combien elle compte (plus d'`importance`, décision D7 du 09/11) :
//    c'est la personne qui range le mur ; le plugin dit seulement ce qu'il montre et son `status`. Un
//    ancien plugin qui écrit encore `importance` n'est pas refusé : le champ est inconnu, donc ignoré.

import Foundation

// MARK: - Ce qu'une réponse peut demander

/// Une action demandée par la réponse. Elle n'est que SYNTAXIQUEMENT valide ici : c'est `FiltreActionsPlugin`
/// qui la confronte au manifeste et à l'approbation.
public enum ActionDemandee: Equatable, Sendable {
    case url(label: String, url: String)
    case app(label: String, id: String)
    /// Lancer une commande que le manifeste déclare (contrat v2, V1 §1.3). La réponse ne dit ni l'adresse, ni le corps,
    /// ni le texte du bouton : tout cela est écrit dans le manifeste, que la personne a approuvé.
    case commande(id: String)
    /// Demander un geste à la musique en cours, quelle que soit sa source (contrat v2, V2 §2.4 : le manifeste COMMANDE
    /// `musique.source@1`). Au toucher de la personne seulement ; le bouton porte le nom du geste, écrit par le Dashboard.
    case musique(geste: CommandeMusique)

    /// Le texte du bouton que la RÉPONSE écrit. Une commande n'en a pas : son bouton porte le libellé du manifeste
    /// (`ManifestePlugin.commandes`), jamais un texte que le plugin choisirait à chaque lecture. Un geste de musique non
    /// plus : son bouton porte le nom du geste.
    public var label: String? {
        switch self {
        case .url(let l, _), .app(let l, _): l
        case .commande, .musique: nil
        }
    }
}

extension CommandeMusique {
    /// Le nom du geste dans le contrat des plugins, qui est aussi l'identifiant de la commande d'une source plugin.
    public var nomContrat: String {
        switch self {
        case .lecture: "lecture"
        case .pause: "pause"
        case .suivant: "suivant"
        case .precedent: "precedent"
        }
    }

    public static func depuis(nomContrat s: String) -> CommandeMusique? { allCases.first { $0.nomContrat == s } }
}

// MARK: - Ce qu'une source de musique rend (point `musique.source@1`)

/// Un instant de lecture rendu par une source plugin. Le Dashboard fait avancer la position entre deux lectures.
public struct LectureMusiquePlugin: Equatable, Sendable {
    public let titre: String
    /// Vide s'il n'est pas dit.
    public let artiste: String
    public let album: String
    public let enLecture: Bool
    /// À l'instant de la réponse, en secondes (0 s'il n'est pas dit).
    public let positionSecondes: Double
    /// 0 = inconnue (un flux).
    public let dureeSecondes: Double
    /// https lue par l'analyseur strict ; l'HÔTE vérifie encore son site contre ceux du plugin avant de la charger.
    public let pochette: String?
    /// L'identité du morceau ; nil : l'hôte la tire du titre, de l'artiste et de l'album.
    public let cle: String?

    public init(titre: String, artiste: String = "", album: String = "", enLecture: Bool,
                positionSecondes: Double = 0, dureeSecondes: Double = 0, pochette: String? = nil, cle: String? = nil) {
        self.titre = titre; self.artiste = artiste; self.album = album; self.enLecture = enLecture
        self.positionSecondes = positionSecondes; self.dureeSecondes = dureeSecondes
        self.pochette = pochette; self.cle = cle
    }

    /// Une position ou une durée ne dépasse pas un milliard de secondes.
    static let borneSecondes = 1_000_000_000.0
}

/// Le champ `musique` d'une source : ce qui joue, ou nil quand rien ne joue (`{"lecture": null}`).
public struct MusiquePlugin: Equatable, Sendable {
    public let lecture: LectureMusiquePlugin?

    public init(lecture: LectureMusiquePlugin?) { self.lecture = lecture }

    private static func refus(_ detail: String) -> ErreurContrat { ErreurContrat(.musiqueInvalide, detail) }

    /// Règles, dans l'ordre (les mêmes que `lire_musique` du SDK Rust) : un objet ; `lecture` présente, `null` ou un
    /// objet ; `titre` texte non vide une fois assaini ; `artiste` et `album` textes ou absents ; `en_lecture` booléen ;
    /// `position_s` et `duree_s` nombres de 0 à 10⁹ ou absents ; `pochette` gardée seulement en https ; `cle` texte.
    static func lire(_ brut: Any) throws(ErreurContrat) -> MusiquePlugin {
        guard let m = JSONLu.objet(brut) else { throw refus("musique") }
        guard let l = m["lecture"] else { throw refus("musique.lecture manque") }
        if l is NSNull { return MusiquePlugin(lecture: nil) }
        guard let o = JSONLu.objet(l) else { throw refus("musique.lecture") }
        typealias B = TextePlugin.Borne
        func texte(_ cle: String, requis: Bool, max: Int) throws(ErreurContrat) -> String {
            guard let brut = o[cle], !(brut is NSNull) else {
                if requis { throw refus(cle) }
                return ""
            }
            guard let s = JSONLu.chaine(brut) else { throw refus(cle) }
            let propre = TextePlugin.assainir(s, max: max)
            if propre.isEmpty && requis { throw refus(cle) }
            return propre
        }
        func secondes(_ cle: String) throws(ErreurContrat) -> Double {
            guard let brut = o[cle], !(brut is NSNull) else { return 0 }
            guard let n = JSONLu.nombre(brut), n.isFinite, n >= 0, n <= LectureMusiquePlugin.borneSecondes else {
                throw refus(cle)
            }
            return n
        }
        let titre = try texte("titre", requis: true, max: B.musiqueTexte)
        let artiste = try texte("artiste", requis: false, max: B.musiqueTexte)
        let album = try texte("album", requis: false, max: B.musiqueTexte)
        guard let enLecture = o["en_lecture"] as? Bool else { throw refus("en_lecture") }
        let position = try secondes("position_s")
        let duree = try secondes("duree_s")
        let pochette = JSONLu.chaine(o["pochette"]).flatMap { u in AdressePlugin.analyser(u)?.schema == "https" ? u : nil }
        let cle = try texte("cle", requis: false, max: B.musiqueCle)
        return MusiquePlugin(lecture: LectureMusiquePlugin(
            titre: titre, artiste: artiste, album: album, enLecture: enLecture, positionSecondes: position,
            dureeSecondes: duree, pochette: pochette, cle: cle.isEmpty ? nil : cle))
    }

    var normalise: [String: Any] {
        guard let l = lecture else { return ["lecture": NSNull()] }
        var n: [String: Any] = ["titre": l.titre, "artiste": l.artiste, "album": l.album, "en_lecture": l.enLecture,
                                "position_s": l.positionSecondes, "duree_s": l.dureeSecondes]
        if let p = l.pochette { n["pochette"] = p }
        if let c = l.cle { n["cle"] = c }
        return ["lecture": n]
    }
}

// MARK: - Les données, par composant

public struct DonneesStat: Equatable, Sendable {
    public let valeur: String
    public let unite: String?
    public let libelle: String?
    public let detail: String?
    public let tendance: TendancePlugin?
}

public struct DonneesJauge: Equatable, Sendable {
    /// Déjà ramenée entre `min` et `max`.
    public let valeur: Double
    public let min: Double
    public let max: Double
    public let libelle: String?
    public let unite: String?
    public let texte: String?

    /// La part remplie, de 0 à 1. Jamais NaN ni infinie, même avec des bornes extrêmes (`min: -1e308, max: 1e308`) :
    /// une vue qui reçoit NaN comme dimension plante.
    public var fraction: Double {
        guard max > min else { return 0 }
        let f = (valeur - min) / (max - min)
        return f.isFinite ? Swift.min(Swift.max(f, 0), 1) : 0
    }
}

public struct DonneesEtat: Equatable, Sendable {
    public let titre: String
    public let message: String?
}

public struct DonneesTexte: Equatable, Sendable {
    public let titre: String?
    public let texte: String
}

public struct LignePlugin: Equatable, Sendable {
    public let texte: String
    public let valeur: String?
    public let statut: StatutPlugin?
    /// (Schéma 2, tâche #82) Des places dessinées en ronds entre le texte et la valeur (« Mac ●○■ libre »). Huit au plus ;
    /// mal écrites, elles sont absentes et la ligne reste (comme une valeur mal typée). Jumeau de `Ligne::places` du SDK.
    public var places: [PlaceLignePlugin] = []
}

/// Une place d'une ligne de liste : son état (le vocabulaire des places de la carte) et si elle est courte (un carré).
public struct PlaceLignePlugin: Equatable, Sendable {
    public let etat: EtatPlaceCarte
    public let courte: Bool

    public init(etat: EtatPlaceCarte, courte: Bool = false) { self.etat = etat; self.courte = courte }

    /// Les places d'une ligne : une à huit places bien écrites, sinon aucune. Au-delà de huit, le surplus est ignoré.
    static func lire(_ brut: Any?) -> [PlaceLignePlugin] {
        guard let liste = JSONLu.tableau(brut) else { return [] }
        var places: [PlaceLignePlugin] = []
        for element in liste.prefix(CartePlugin.Borne.places) {
            guard let o = JSONLu.objet(element), let s = JSONLu.chaine(o["etat"]),
                  let etat = EtatPlaceCarte(rawValue: s) else { return [] }
            var courte = false
            if let c = o["courte"], !(c is NSNull) {
                guard let b = c as? Bool else { return [] }
                courte = b
            }
            places.append(PlaceLignePlugin(etat: etat, courte: courte))
        }
        return places
    }
}

public struct DonneesListe: Equatable, Sendable {
    public let titre: String?
    public let lignes: [LignePlugin]
}

public enum DonneesPlugin: Equatable, Sendable {
    case stat(DonneesStat)
    case list(DonneesListe)
    case status(DonneesEtat)
    case gauge(DonneesJauge)
    case text(DonneesTexte)

    public var composant: ComposantPlugin {
        switch self {
        case .stat: .stat
        case .list: .list
        case .status: .status
        case .gauge: .gauge
        case .text: .text
        }
    }
}

// MARK: - L'en-tête d'une réponse

/// Ce qu'un check d'alerte (`json`) lit d'une réponse : sa date, son statut, et le message que le plugin
/// y joint (`donnees.message`, `donnees.titre` ou `donnees.detail`). Les MÊMES règles que `ReponsePlugin`
/// (schéma, date, statut) : une réponse que l'une accepte, l'autre l'accepte.
public struct EnteteReponsePlugin: Equatable, Sendable {
    public let generatedAtEpoch: Int
    public let statut: StatutPlugin
    public let message: String?

    public static func depuis(json data: Data) throws(ErreurContrat) -> EnteteReponsePlugin {
        guard let brut = JSONLu.objet(try JSONLu.parser(data, tailleMax: ReponsePlugin.tailleMax)) else {
            throw ErreurContrat(.jsonIllisible)
        }
        _ = try ManifestePlugin.verifierSchema(brut)
        let o = try EquivalencesPlugin.enFrancais(brut, EquivalencesPlugin.reponse)
        let epoch = try lireEpoch(o)
        let statut = try lireStatut(o)
        var message: String?
        if let d = JSONLu.objet(o["donnees"]) {
            for cle in ["message", "titre", "detail"] {
                if let s = JSONLu.chaine(d[cle]) {
                    let propre = TextePlugin.assainir(s, max: TextePlugin.Borne.message)
                    if !propre.isEmpty { message = propre; break }
                }
            }
        }
        return EnteteReponsePlugin(generatedAtEpoch: epoch, statut: statut, message: message)
    }

    /// `absent` : la date d'une réponse qui n'en porte pas (nil : elle est obligatoire).
    static func lireEpoch(_ o: ObjetJSON, absent: Int? = nil) throws(ErreurContrat) -> Int {
        guard let brut = o["generated_at_epoch"] else {
            guard let absent else { throw ErreurContrat(.epochManquant) }
            return absent
        }
        guard let epoch = JSONLu.entier(brut), epoch >= 0 else { throw ErreurContrat(.epochIllisible) }
        return epoch
    }

    static func lireStatut(_ o: ObjetJSON) throws(ErreurContrat) -> StatutPlugin {
        guard let brut = o["status"] else { throw ErreurContrat(.statutManquant) }
        guard let texte = JSONLu.chaine(brut), let statut = StatutPlugin(rawValue: texte) else {
            throw ErreurContrat(.statutInconnu, JSONLu.chaine(brut).map { String($0.prefix(40)) })
        }
        return statut
    }
}

// MARK: - La réponse

public struct ReponsePlugin: Equatable, Sendable {
    public let schema: Int
    /// Secondes depuis 1970, telles que le plugin les écrit. Sert à la fraîcheur (`FraicheurPlugin`).
    public let generatedAtEpoch: Int
    public let statut: StatutPlugin
    public let donnees: DonneesPlugin
    public let actions: [ActionDemandee]
    /// (V1.7, schéma 2) Les objets que la réponse décrit et que le Dashboard dessine : lampes réglables, interrupteurs,
    /// scènes, thermostats, volets. Lus tels que le plugin les écrit ; `depuis(json:manifeste:)` les confronte aux
    /// commandes du manifeste. `donnees` reste obligatoire : c'est la carte de repli.
    public let commandesRiches: [ElementRiche]
    /// (V2 §2.4, schéma 2) La lecture d'une SOURCE de musique (`musique.source@1`). nil : le champ n'est pas écrit.
    public let musique: MusiquePlugin?
    /// (Tâche #82, schéma 2) La carte détaillée que le Dashboard ouvre au toucher de la tuile (`CartePlugin`). nil : pas
    /// de carte, la tuile ne s'ouvre pas.
    public let carte: CartePlugin?

    public init(schema: Int, generatedAtEpoch: Int, statut: StatutPlugin, donnees: DonneesPlugin,
                actions: [ActionDemandee], commandesRiches: [ElementRiche], musique: MusiquePlugin? = nil,
                carte: CartePlugin? = nil) {
        self.schema = schema; self.generatedAtEpoch = generatedAtEpoch; self.statut = statut; self.donnees = donnees
        self.actions = actions; self.commandesRiches = commandesRiches; self.musique = musique; self.carte = carte
    }

    /// Plafond d'une réponse, le même que celui que l'exécuteur impose au flux (256 Ko) : un fichier ou une
    /// réponse http plus grosse est refusée avant d'être lue.
    public static let tailleMax = 262_144

    /// - `composant` vient du manifeste de CE plugin.
    public static func depuis(json data: Data, composant: ComposantPlugin) throws(ErreurContrat) -> ReponsePlugin {
        try lire(data, composant: composant, epochAbsent: nil)
    }

    /// La réponse d'exemple d'une fiche de la bibliothèque, déjà lue comme un objet : datée, comme le contrat le demande à tout
    /// plugin qui n'est pas un programme.
    static func depuis(objet: ObjetJSON, manifeste: ManifestePlugin) throws(ErreurContrat) -> ReponsePlugin {
        try lire(objet: objet, composant: manifeste.composant, epochAbsent: nil).resoudreRiches(commandes: manifeste.commandes)
    }

    private static func lire(_ data: Data, composant: ComposantPlugin, epochAbsent: Int?) throws(ErreurContrat) -> ReponsePlugin {
        guard let brut = JSONLu.objet(try JSONLu.parser(data, tailleMax: tailleMax)) else { throw ErreurContrat(.jsonIllisible) }
        return try lire(objet: brut, composant: composant, epochAbsent: epochAbsent)
    }

    private static func lire(objet brut: ObjetJSON, composant: ComposantPlugin, epochAbsent: Int?) throws(ErreurContrat) -> ReponsePlugin {
        // La version DÉCLARÉE par la réponse : un plugin de schéma 1 reste lu comme tel (arbre normalisé inchangé).
        let schema = try ManifestePlugin.verifierSchema(brut)
        let o = try EquivalencesPlugin.enFrancais(brut, EquivalencesPlugin.reponse)

        let epoch = try EnteteReponsePlugin.lireEpoch(o, absent: epochAbsent)
        let statut = try EnteteReponsePlugin.lireStatut(o)

        guard let brutes = o["donnees"] else { throw ErreurContrat(.donneesManquantes) }
        guard let d = JSONLu.objet(brutes) else { throw ErreurContrat(.donneesInvalides, "donnees") }
        let donnees = try lireDonnees(d, composant: composant, schema: schema)

        var actions: [ActionDemandee] = []
        if let liste = JSONLu.tableau(o["actions"]) {
            for element in liste {
                guard actions.count < TextePlugin.Borne.actions else { break }
                if let a = lireAction(element) { actions.append(a) }
            }
        }
        // Les objets riches n'existent qu'à partir du schéma 2 : un plugin qui déclare 1 et en écrit quand même les voit
        // ignorés, comme tout champ inconnu de sa version.
        let riches = schema >= versionContratPlugin ? RichePlugin.lire(o["commandes_riches"]) : []
        // La musique aussi ; écrite et mal formée (`null` compris), elle refuse la réponse : une source qui se trompe
        // ne doit pas passer pour un silence.
        var musique: MusiquePlugin?
        if schema >= versionContratPlugin, let brut = o["musique"] { musique = try MusiquePlugin.lire(brut) }
        // La carte, elle, ne refuse jamais la réponse : mal écrite, elle s'écarte pièce par pièce (la tuile reste).
        let carte = schema >= versionContratPlugin ? CartePlugin.lire(o["carte"]) : nil
        return ReponsePlugin(schema: schema, generatedAtEpoch: epoch, statut: statut,
                             donnees: donnees, actions: actions, commandesRiches: riches, musique: musique, carte: carte)
    }

    /// Lit la réponse puis confronte ses objets riches aux commandes du manifeste de CE plugin (`RichePlugin.resoudre`).
    ///
    /// `lueA` (secondes depuis 1970) : l'instant de la lecture. Un programme (`exec`) vient d'être lancé : sa réponse sans date
    /// est de maintenant. Un fichier ou une adresse peut servir une vieille réponse : sans date elle est refusée, sinon une
    /// valeur d'hier passerait pour neuve.
    public static func depuis(json data: Data, manifeste: ManifestePlugin,
                              lueA: Int = Int(Date().timeIntervalSince1970)) throws(ErreurContrat) -> ReponsePlugin {
        var absent: Int?
        if case .exec = manifeste.transport { absent = lueA }
        let lue = try lire(data, composant: manifeste.composant, epochAbsent: absent)
        return lue.resoudreRiches(commandes: manifeste.commandes)
    }

    /// La même réponse, ses objets riches confrontés aux commandes données.
    public func resoudreRiches(commandes: [CommandePlugin]) -> ReponsePlugin {
        ReponsePlugin(schema: schema, generatedAtEpoch: generatedAtEpoch, statut: statut, donnees: donnees,
                      actions: actions, commandesRiches: RichePlugin.resoudre(commandesRiches, commandes: commandes),
                      musique: musique, carte: carte)
    }

    // MARK: Champs texte

    /// Un texte OPTIONNEL : absent ou `null` = `nil` ; mal typé = refus ; vide une fois assaini = `nil`.
    private static func texteOptionnel(_ o: ObjetJSON, _ cle: String, max: Int,
                                       multiligne: Bool = false) throws(ErreurContrat) -> String? {
        guard let brut = o[cle], !(brut is NSNull) else { return nil }
        guard let s = JSONLu.chaine(brut) else { throw ErreurContrat(.donneesInvalides, cle) }
        let propre = TextePlugin.assainir(s, max: max, multiligne: multiligne)
        return propre.isEmpty ? nil : propre
    }

    /// Un texte OBLIGATOIRE : absent, mal typé ou vide une fois assaini = refus.
    private static func texteRequis(_ o: ObjetJSON, _ cle: String, max: Int,
                                    multiligne: Bool = false) throws(ErreurContrat) -> String {
        guard let t = try texteOptionnel(o, cle, max: max, multiligne: multiligne) else {
            throw ErreurContrat(.donneesInvalides, cle)
        }
        return t
    }

    // MARK: Données

    private static func lireDonnees(_ d: ObjetJSON, composant: ComposantPlugin, schema: Int) throws(ErreurContrat) -> DonneesPlugin {
        typealias B = TextePlugin.Borne
        switch composant {
        case .stat:
            var tendance: TendancePlugin?
            if let brute = d["tendance"], !(brute is NSNull) {
                guard let s = JSONLu.chaine(brute), let t = TendancePlugin(rawValue: s) else {
                    throw ErreurContrat(.donneesInvalides, "tendance")
                }
                tendance = t
            }
            return .stat(DonneesStat(valeur: try texteRequis(d, "valeur", max: B.valeur),
                                     unite: try texteOptionnel(d, "unite", max: B.unite),
                                     libelle: try texteOptionnel(d, "libelle", max: B.libelle),
                                     detail: try texteOptionnel(d, "detail", max: B.detail),
                                     tendance: tendance))
        case .gauge:
            guard let valeurBrute = JSONLu.nombre(d["valeur"]) else { throw ErreurContrat(.donneesInvalides, "valeur") }
            var mini = 0.0, maxi = 100.0
            if let brut = d["min"], !(brut is NSNull) {
                guard let n = JSONLu.nombre(brut) else { throw ErreurContrat(.donneesInvalides, "min") }
                mini = n
            }
            if let brut = d["max"], !(brut is NSNull) {
                guard let n = JSONLu.nombre(brut) else { throw ErreurContrat(.donneesInvalides, "max") }
                maxi = n
            }
            guard maxi > mini else { throw ErreurContrat(.donneesInvalides, "max") }
            return .gauge(DonneesJauge(valeur: min(max(valeurBrute, mini), maxi), min: mini, max: maxi,
                                       libelle: try texteOptionnel(d, "libelle", max: B.libelle),
                                       unite: try texteOptionnel(d, "unite", max: B.unite),
                                       texte: try texteOptionnel(d, "texte", max: B.ligneValeur)))
        case .status:
            return .status(DonneesEtat(titre: try texteRequis(d, "titre", max: B.titre),
                                       message: try texteOptionnel(d, "message", max: B.message)))
        case .text:
            return .text(DonneesTexte(titre: try texteOptionnel(d, "titre", max: B.titre),
                                      texte: try texteRequis(d, "texte", max: B.texte, multiligne: true)))
        case .list:
            guard let liste = JSONLu.tableau(d["lignes"]) else { throw ErreurContrat(.donneesInvalides, "lignes") }
            var lignes: [LignePlugin] = []
            for element in liste {
                guard lignes.count < B.lignes else { break }
                guard let l = JSONLu.objet(element),
                      let texte = try? texteRequis(l, "texte", max: B.ligneTexte) else { continue }
                let valeur = (try? texteOptionnel(l, "valeur", max: B.ligneValeur)) ?? nil
                var statut: StatutPlugin?
                if let brut = l["statut"], !(brut is NSNull) {
                    guard let s = JSONLu.chaine(brut), let st = StatutPlugin(rawValue: s) else { continue }
                    statut = st
                }
                let places = schema >= versionContratPlugin ? PlaceLignePlugin.lire(l["places"]) : []
                lignes.append(LignePlugin(texte: texte, valeur: valeur, statut: statut, places: places))
            }
            return .list(DonneesListe(titre: try texteOptionnel(d, "titre", max: B.titre), lignes: lignes))
        }
    }

    /// Une action SYNTAXIQUEMENT valide, ou `nil` (écartée). Le libellé est dans l'action.
    private static func lireAction(_ brut: Any?) -> ActionDemandee? {
        guard let a = JSONLu.objet(brut), let type = JSONLu.chaine(a["type"]) else { return nil }
        // Une commande ne porte que son identifiant : le texte du bouton est celui du manifeste, jamais celui de la
        // réponse (un « label » écrit ici est un champ inconnu, ignoré).
        if type == "commande" {
            guard let id = JSONLu.chaine(a["id"]), ReglagePlugin.cleValide(id) else { return nil }
            return .commande(id: id)
        }
        // Un geste de musique ne porte que le geste : le bouton est nommé par le Dashboard.
        if type == "musique" {
            guard let g = JSONLu.chaine(a["geste"]).flatMap(CommandeMusique.depuis(nomContrat:)) else { return nil }
            return .musique(geste: g)
        }
        guard let l = JSONLu.chaine(a["label"]) else { return nil }
        let libelle = TextePlugin.assainir(l, max: TextePlugin.Borne.actionLabel)
        guard !libelle.isEmpty else { return nil }
        switch type {
        case "url":
            guard let url = JSONLu.chaine(a["url"]), AdressePlugin.analyser(url) != nil else { return nil }
            return .url(label: libelle, url: url)
        case "app":
            guard let id = JSONLu.chaine(a["id"]), AdressePlugin.identifiantApplicationValide(id) else { return nil }
            return .app(label: libelle, id: id)
        default:
            return nil
        }
    }

    // MARK: Forme normalisée (vecteurs d'or)

    public var normalise: [String: Any] {
        func sans(_ o: [String: Any?]) -> [String: Any] { o.compactMapValues { $0 } }
        let donneesJSON: [String: Any]
        switch donnees {
        case .stat(let d):
            donneesJSON = sans(["valeur": d.valeur, "unite": d.unite, "libelle": d.libelle, "detail": d.detail,
                                "tendance": d.tendance?.rawValue])
        case .gauge(let d):
            donneesJSON = sans(["valeur": d.valeur, "min": d.min, "max": d.max, "libelle": d.libelle,
                                "unite": d.unite, "texte": d.texte])
        case .status(let d):
            donneesJSON = sans(["titre": d.titre, "message": d.message])
        case .text(let d):
            donneesJSON = sans(["titre": d.titre, "texte": d.texte])
        case .list(let d):
            donneesJSON = sans(["titre": d.titre, "lignes": d.lignes.map {
                sans(["texte": $0.texte, "valeur": $0.valeur, "statut": $0.statut?.rawValue,
                      // Comme le SDK : absentes quand il n'y en a pas ; `courte` seulement quand elle est vraie.
                      "places": $0.places.isEmpty ? nil : $0.places.map { pl -> [String: Any] in
                          pl.courte ? ["etat": pl.etat.rawValue, "courte": true] : ["etat": pl.etat.rawValue] }]) }])
        }
        var arbre: [String: Any] = ["schema": schema, "generated_at_epoch": generatedAtEpoch, "status": statut.rawValue,
                                    "donnees": donneesJSON, "actions": actions.map(Self.actionJSON)]
        // Comme le SDK Rust : absent quand il n'y en a pas, et sous la forme qu'un plugin ÉCRIT.
        if !commandesRiches.isEmpty { arbre["commandes_riches"] = commandesRiches.map(\.normaliseEcrit) }
        if let musique { arbre["musique"] = musique.normalise }
        if let carte { arbre["carte"] = carte.normaliseEcrit }
        return arbre
    }

    private static func actionJSON(_ a: ActionDemandee) -> [String: Any] {
        switch a {
        case .url(let l, let url): ["type": "url", "url": url, "label": l]
        case .app(let l, let id): ["type": "app", "id": id, "label": l]
        case .commande(let id): ["type": "commande", "id": id]
        case .musique(let g): ["type": "musique", "geste": g.nomContrat]
        }
    }
}
