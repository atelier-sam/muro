// CartePlugin.swift
//
// La CARTE DÉTAILLÉE d'un plugin (contrat v2, tâche #82, 15/12) : ce que le Dashboard ouvre en plein écran quand la
// personne touche la tuile. Jumeau du module `carte` du SDK Rust : mêmes règles, mêmes bornes, mêmes vecteurs d'or
// (`plugin-sdk/vecteurs/cartes.json`).
//
// Des PIÈCES FERMÉES que le Dashboard dessine (places, liste, phrase, frise, barres, chiffres), jamais un document libre
// (HTML, Markdown, SVG) : un document libre est une surface d'attaque (liens, images distantes, texte qui imite
// l'interface) et se dessine hors de la charte du mur. Quatre zones facultatives : `phrase` (en-tête), `frise` (une
// échelle de temps), `colonnes` (trois au plus) et `pied` (trois pièces au plus).
//
//  - `carte` n'existe qu'à partir du schéma 2 ; absente, `null` ou d'un autre type que l'objet : pas de carte (la tuile
//    ne s'ouvre pas), jamais un refus de la réponse ;
//  - une pièce MAL ÉCRITE est écartée seule et notée dans `ecartees`, que la carte dit en phrase ; un élément mal écrit
//    écarte TOUTE sa pièce (une rangée qui perdrait une place dirait un faux nombre de places) ;
//  - un `type` inconnu est écarté de même, noté inconnu ; un champ inconnu est ignoré ; un texte trop long est coupé ;
//  - au-delà des plafonds, le surplus est ignoré ; les lignes d'une liste au-delà de cinquante s'ajoutent à `autres` ;
//  - une carte où rien ne se lit ni ne s'écarte n'existe pas ;
//  - `details` (une place, une ligne : 1 à 6 paires libellé/valeur montrées au toucher) se lit comme `cle` : mal écrit, il
//    tombe SEUL (une paire mal écrite tombe seule), jamais un refus de la pièce ;
//  - (17/12) des `barres` (1 à 24, pour une rangée des vingt-quatre heures) peuvent porter `details` : une liste
//    [details | null] par barre, montrée au survol et au toucher. Lue avec la même tolérance : les entrées en trop sont
//    ignorées, celles qui manquent ou mal écrites sont des barres sans détail, aucune paire lue = aucun détail.

import Foundation

public enum EtatPlaceCarte: String, CaseIterable, Equatable, Sendable {
    /// Personne ne la tient.
    case libre
    /// Tenue, rien à signaler.
    case prise
    /// Tenue, à regarder (une détention longue).
    case surveiller
    /// Tenue par quelque chose qui ne répond plus.
    case panne
    /// Tenue par quelque chose de suspendu : ne bloque pas.
    case suspendue
    /// On ne sait pas : jamais dessinée comme libre.
    case inconnue
}

public enum NaturePlageCarte: String, CaseIterable, Equatable, Sendable {
    /// Une pause certaine.
    case pause
    /// Peut-être prolongée : dessinée plus pâle.
    case incertaine
}

public enum EtiquetteCarte: String, CaseIterable, Equatable, Sendable {
    case priorite, court, suspendu, longue, aVide = "a_vide", pret, equite
}

public struct PhraseCarte: Equatable, Sendable {
    public let texte: String
    public let accent: String?
    public let suite: String?
    /// Seulement pour une phrase simple (colonne, pied), jamais pour l'en-tête.
    public let statut: StatutPlugin?

    public init(texte: String, accent: String? = nil, suite: String? = nil, statut: StatutPlugin? = nil) {
        self.texte = texte; self.accent = accent; self.suite = suite; self.statut = statut
    }
}

public struct PlageCarte: Equatable, Sendable {
    public let debut: Int
    public let fin: Int
    public let nature: NaturePlageCarte
    public let libelle: String?

    public init(debut: Int, fin: Int, nature: NaturePlageCarte = .pause, libelle: String? = nil) {
        self.debut = debut; self.fin = fin; self.nature = nature; self.libelle = libelle
    }
}

public struct RailCarte: Equatable, Sendable {
    public let libelle: String?
    public let plages: [PlageCarte]

    public init(libelle: String? = nil, plages: [PlageCarte]) { self.libelle = libelle; self.plages = plages }
}

public struct FriseCarte: Equatable, Sendable {
    public let debut: Int
    public let fin: Int
    public let maintenant: Int?
    public let rails: [RailCarte]

    public init(debut: Int, fin: Int, maintenant: Int? = nil, rails: [RailCarte]) {
        self.debut = debut; self.fin = fin; self.maintenant = maintenant; self.rails = rails
    }
}

/// Une paire du DÉTAIL d'une place ou d'une ligne (« projet : Karn ») : ce que le Dashboard montre dans un petit panneau
/// quand la personne touche l'élément. Jumeau de `carte::Detail` du SDK Rust.
public struct DetailCarte: Equatable, Sendable {
    public let libelle: String
    public let valeur: String

    public init(libelle: String, valeur: String) { self.libelle = libelle; self.valeur = valeur }
}

public struct PlaceCarte: Equatable, Sendable {
    /// Son identité d'une relecture à l'autre (facultative, 64 caractères au plus) : l'hôte la suit pour faire glisser,
    /// arriver ou partir CETTE place, jamais celle qui prend son rang. Jumeau de `Place::cle` du SDK Rust.
    public let cle: String?
    public let etat: EtatPlaceCarte
    public let titre: String?
    public let precision: String?
    public let duree: String?
    public let icone: String?
    public let courte: Bool
    /// Ce que le panneau de détail montre au toucher (0 à 6 paires) ; vide : la place ne se touche pas.
    public let details: [DetailCarte]

    public init(cle: String? = nil, etat: EtatPlaceCarte, titre: String? = nil, precision: String? = nil,
                duree: String? = nil, icone: String? = nil, courte: Bool = false, details: [DetailCarte] = []) {
        self.cle = cle; self.etat = etat; self.titre = titre; self.precision = precision; self.duree = duree
        self.icone = icone; self.courte = courte; self.details = details
    }

    /// La même place sous une autre clé (la lecture retire celle d'un doublon).
    func avec(cle: String?) -> PlaceCarte {
        PlaceCarte(cle: cle, etat: etat, titre: titre, precision: precision, duree: duree, icone: icone, courte: courte,
                   details: details)
    }
}

public struct LigneCarte: Equatable, Sendable {
    /// Son identité d'une relecture à l'autre (facultative, 64 caractères au plus), comme `PlaceCarte.cle`.
    public let cle: String?
    public let rang: Int?
    public let icone: String?
    public let titre: String
    public let precision: String?
    public let etiquettes: [EtiquetteCarte]
    public let duree: String?
    public let statut: StatutPlugin?
    /// Ce que le panneau de détail montre au toucher (0 à 6 paires) ; vide : la ligne ne se touche pas.
    public let details: [DetailCarte]

    public init(cle: String? = nil, rang: Int? = nil, icone: String? = nil, titre: String, precision: String? = nil,
                etiquettes: [EtiquetteCarte] = [], duree: String? = nil, statut: StatutPlugin? = nil,
                details: [DetailCarte] = []) {
        self.cle = cle; self.rang = rang; self.icone = icone; self.titre = titre; self.precision = precision
        self.etiquettes = etiquettes; self.duree = duree; self.statut = statut; self.details = details
    }

    /// La même ligne sous une autre clé (la lecture retire celle d'un doublon).
    func avec(cle: String?) -> LigneCarte {
        LigneCarte(cle: cle, rang: rang, icone: icone, titre: titre, precision: precision, etiquettes: etiquettes,
                   duree: duree, statut: statut, details: details)
    }
}

public struct ChiffreCarte: Equatable, Sendable {
    public let valeur: String
    public let libelle: String

    public init(valeur: String, libelle: String) { self.valeur = valeur; self.libelle = libelle }
}

public enum PieceCarte: Equatable, Sendable {
    case places(titre: String?, places: [PlaceCarte])
    case liste(titre: String?, lignes: [LigneCarte], autres: Int, pied: String?)
    case phrase(PhraseCarte)
    /// `nil` = non mesuré, jamais dessiné comme zéro.
    /// `details` (17/12) : vide = aucune barre n'en porte ; sinon une entrée par valeur, vide pour une barre sans détail.
    case barres(valeurs: [Double?], libelles: [String]?, surlignee: Int?, legende: String?, details: [[DetailCarte]] = [])
    case chiffres([ChiffreCarte])

    public var type: String {
        switch self {
        case .places: "places"
        case .liste: "liste"
        case .phrase: "phrase"
        case .barres: "barres"
        case .chiffres: "chiffres"
        }
    }
}

public struct ColonneCarte: Equatable, Sendable {
    public let titre: String
    public let sousTitre: String?
    public let icone: String?
    public let pieces: [PieceCarte]

    public init(titre: String, sousTitre: String? = nil, icone: String? = nil, pieces: [PieceCarte]) {
        self.titre = titre; self.sousTitre = sousTitre; self.icone = icone; self.pieces = pieces
    }
}

/// Une pièce écartée : sa zone, son nom, inconnue ou mal écrite.
public struct EcarteeCarte: Equatable, Sendable {
    public let zone: String
    public let piece: String
    public let inconnue: Bool

    public init(zone: String, piece: String, inconnue: Bool) { self.zone = zone; self.piece = piece; self.inconnue = inconnue }

    /// La phrase dite à la personne, au pied de la carte (la même que le SDK Rust).
    public var phrase: String {
        inconnue
            ? "Une pièce « \(piece) » est inconnue de cette app : elle n'est pas dessinée."
            : "Une pièce « \(piece) » est mal écrite par le plugin : elle est écartée."
    }
}

public struct CartePlugin: Equatable, Sendable {
    public let phrase: PhraseCarte?
    public let frise: FriseCarte?
    public let colonnes: [ColonneCarte]
    public let pied: [PieceCarte]
    public let ecartees: [EcarteeCarte]

    public init(phrase: PhraseCarte? = nil, frise: FriseCarte? = nil, colonnes: [ColonneCarte] = [],
                pied: [PieceCarte] = [], ecartees: [EcarteeCarte] = []) {
        self.phrase = phrase; self.frise = frise; self.colonnes = colonnes; self.pied = pied; self.ecartees = ecartees
    }

    /// Bornes, en scalaires Unicode pour les textes : les mêmes que `carte::borne` du SDK Rust.
    public enum Borne {
        public static let phrase = 120, accent = 24, suite = 60, titre = 24, sousTitre = 48, precisionPlace = 24
        public static let cle = 64, ligne = 40, duree = 12, pied = 60, libelleBarre = 6, valeurChiffre = 12, libelleChiffre = 32
        public static let libelleRail = 16, libellePlage = 24, pieceInconnue = 24
        public static let colonnes = 3, piecesColonne = 6, piecesPied = 3, places = 8, lignes = 50, etiquettes = 3
        public static let barres = 24, chiffres = 4, rails = 2, plages = 6, ecartees = 8
        public static let friseSecondes = 172_800, rangMax = 9_999, autresMax = 1_000_000
        public static let details = 6, libelleDetail = 16, valeurDetail = 40
    }

    /// Les icônes permises (SF Symbols), liste FERMÉE : la même que `carte::ICONES` (le vecteur la compare des deux
    /// côtés). Un autre nom n'est pas une faute : l'élément se dessine sans icône.
    public static let icones: [String] = [
        "desktopcomputer", "server.rack", "laptopcomputer", "externaldrive.fill", "cpu", "memorychip", "clock",
        "hourglass", "bolt.fill", "shippingbox.fill", "hammer.fill", "testtube.2", "terminal.fill", "gearshape.fill",
        "cube.fill", "folder.fill", "network", "pause.circle.fill", "moon.fill", "photo.fill",
    ]

    // MARK: - Lecture

    /// Lit le champ `carte` d'une réponse de schéma 2. Voir les règles en tête du fichier.
    public static func lire(_ brut: Any?) -> CartePlugin? {
        guard let o = JSONLu.objet(brut) else { return nil }
        var phrase: PhraseCarte?
        var frise: FriseCarte?
        var colonnes: [ColonneCarte] = []
        var pied: [PieceCarte] = []
        var ecartees: [EcarteeCarte] = []
        func ecarter(_ zone: String, _ piece: String, inconnue: Bool = false) {
            if ecartees.count < Borne.ecartees { ecartees.append(EcarteeCarte(zone: zone, piece: piece, inconnue: inconnue)) }
        }

        if let v = o["phrase"], !(v is NSNull) {
            if let p = JSONLu.objet(v).flatMap({ lirePhrase($0, avecStatut: false) }) { phrase = p } else { ecarter("phrase", "phrase") }
        }
        if let v = o["frise"], !(v is NSNull) {
            if let f = JSONLu.objet(v).flatMap(lireFrise) { frise = f } else { ecarter("frise", "frise") }
        }
        if let liste = JSONLu.tableau(o["colonnes"]) {
            for brute in liste.prefix(Borne.colonnes) {
                guard let c = JSONLu.objet(brute),
                      let titre = texteRequis(c, "titre", Borne.titre),
                      let sousTitre = texteFacultatif(c, "sous_titre", Borne.sousTitre),
                      let icone = lireIcone(c),
                      let pieces = JSONLu.tableau(c["pieces"]) else { ecarter("colonne", "colonne"); continue }
                var gardees: [PieceCarte] = []
                for p in pieces.prefix(Borne.piecesColonne) {
                    switch lirePiece(p) {
                    case .piece(let piece):
                        switch piece {
                        case .places, .liste, .phrase: gardees.append(piece)
                        // Des barres ou des chiffres dans une colonne : hors de leur zone, écartés.
                        case .barres, .chiffres: ecarter("colonne", piece.type)
                        }
                    case .malEcrite(let t): ecarter("colonne", nomDePiece(t))
                    case .inconnue(let t): ecarter("colonne", t, inconnue: true)
                    }
                }
                colonnes.append(ColonneCarte(titre: titre, sousTitre: sousTitre, icone: icone, pieces: gardees))
            }
        }
        if let liste = JSONLu.tableau(o["pied"]) {
            for p in liste.prefix(Borne.piecesPied) {
                switch lirePiece(p) {
                case .piece(let piece):
                    switch piece {
                    case .barres, .chiffres, .phrase: pied.append(piece)
                    case .places, .liste: ecarter("pied", piece.type)
                    }
                case .malEcrite(let t): ecarter("pied", nomDePiece(t))
                case .inconnue(let t): ecarter("pied", t, inconnue: true)
                }
            }
        }
        if phrase == nil, frise == nil, colonnes.isEmpty, pied.isEmpty, ecartees.isEmpty { return nil }
        return CartePlugin(phrase: phrase, frise: frise, colonnes: colonnes, pied: pied, ecartees: ecartees)
    }

    // Les petits lecteurs suivent la convention de `RichePlugin` : `.some(nil)` = absent (ou vide une fois assaini),
    // `nil` = mal écrit (la pièce est écartée).

    private static func texteFacultatif(_ o: [String: Any], _ cle: String, _ max: Int) -> String?? {
        guard let brut = o[cle], !(brut is NSNull) else { return .some(nil) }
        guard let s = JSONLu.chaine(brut) else { return nil }
        let propre = TextePlugin.assainir(s, max: max)
        return .some(propre.isEmpty ? nil : propre)
    }

    private static func texteRequis(_ o: [String: Any], _ cle: String, _ max: Int) -> String? {
        guard let t = texteFacultatif(o, cle, max) else { return nil }
        return t
    }

    private static func ferme<T: RawRepresentable>(_ o: [String: Any], _ cle: String, _: T.Type) -> T?? where T.RawValue == String {
        guard let brut = o[cle], !(brut is NSNull) else { return .some(nil) }
        guard let s = JSONLu.chaine(brut), let v = T(rawValue: s) else { return nil }
        return .some(v)
    }

    private static func lireIcone(_ o: [String: Any]) -> String?? {
        guard let brut = o["icone"], !(brut is NSNull) else { return .some(nil) }
        guard let s = JSONLu.chaine(brut) else { return nil }
        return .some(icones.contains(s) ? s : nil)
    }

    /// La clé d'une place ou d'une ligne : une chaîne de 64 caractères au plus (assainie). Absente, mal typée, vide ou
    /// TROP LONGUE, elle est écartée SEULE : la pièce reste, l'hôte calcule une identité de repli. Jamais tronquée : deux
    /// clés longues qui ne diffèrent qu'après la borne se confondraient. Jumeau de `cle` du SDK Rust.
    private static func lireCle(_ o: [String: Any]) -> String? {
        guard let s = JSONLu.chaine(o["cle"]), s.unicodeScalars.count <= Borne.cle else { return nil }
        let propre = TextePlugin.assainir(s, max: Borne.cle)
        return propre.isEmpty ? nil : propre
    }

    /// Une même clé deux fois dans une pièce : les suivantes perdent la leur (jamais deux éléments de même identité, qui
    /// feraient glisser l'un pour l'autre ou planter l'identité de SwiftUI).
    private static func sansDoublons(_ cles: [String?]) -> [String?] {
        var vues = Set<String>()
        return cles.map { c in
            guard let c else { return nil }
            return vues.insert(c).inserted ? c : nil
        }
    }

    /// Le détail d'une place ou d'une ligne, lu comme `cle` : absent, `null` ou d'un autre type que la liste = aucun ; une
    /// paire mal écrite (pas un objet, libellé ou valeur absent, mal typé ou vide une fois assaini) tombe SEULE ; six paires
    /// au plus. Jamais un refus de la pièce : un détail est un supplément. Jumeau de `details` du SDK Rust.
    private static func lireDetails(_ o: [String: Any]) -> [DetailCarte] { lirePaires(o["details"]) }

    /// Une liste de paires de détail (voir `lireDetails`) : autre chose qu'une liste = aucune paire.
    private static func lirePaires(_ brut: Any?) -> [DetailCarte] {
        guard let liste = JSONLu.tableau(brut) else { return [] }
        var lus: [DetailCarte] = []
        for brut in liste where lus.count < Borne.details {
            guard let p = JSONLu.objet(brut), let libelle = texteRequis(p, "libelle", Borne.libelleDetail),
                  let valeur = texteRequis(p, "valeur", Borne.valeurDetail) else { continue }
            lus.append(DetailCarte(libelle: libelle, valeur: valeur))
        }
        return lus
    }

    private static func booleen(_ o: [String: Any], _ cle: String) -> Bool? {
        guard let brut = o[cle], !(brut is NSNull) else { return false }
        return brut as? Bool
    }

    /// Un instant : un entier positif ou nul (jamais `1000.5`, jamais un booléen).
    private static func instant(_ v: Any?) -> Int? {
        guard let n = JSONLu.entier(v), n >= 0 else { return nil }
        return n
    }

    private static func lirePhrase(_ o: [String: Any], avecStatut: Bool) -> PhraseCarte? {
        var statut: StatutPlugin?
        if avecStatut {
            guard let s = ferme(o, "statut", StatutPlugin.self) else { return nil }
            statut = s
        }
        guard let texte = texteRequis(o, "texte", Borne.phrase),
              let accent = texteFacultatif(o, "accent", Borne.accent),
              let suite = texteFacultatif(o, "suite", Borne.suite) else { return nil }
        return PhraseCarte(texte: texte, accent: accent, suite: suite, statut: statut)
    }

    private static func lireFrise(_ o: [String: Any]) -> FriseCarte? {
        guard let debut = instant(o["debut"]), let fin = instant(o["fin"]), fin > debut,
              fin - debut <= Borne.friseSecondes else { return nil }
        var maintenant: Int?
        if let v = o["maintenant"], !(v is NSNull) {
            guard let m = instant(v) else { return nil }
            maintenant = m
        }
        guard let liste = JSONLu.tableau(o["rails"]), (1...Borne.rails).contains(liste.count) else { return nil }
        var rails: [RailCarte] = []
        for brut in liste {
            guard let r = JSONLu.objet(brut), let brutes = JSONLu.tableau(r["plages"]), brutes.count <= Borne.plages,
                  let libelle = texteFacultatif(r, "libelle", Borne.libelleRail) else { return nil }
            var plages: [PlageCarte] = []
            for b in brutes {
                guard let p = JSONLu.objet(b), let d = instant(p["debut"]), let f = instant(p["fin"]), f > d,
                      let nature = ferme(p, "nature", NaturePlageCarte.self),
                      let libelle = texteFacultatif(p, "libelle", Borne.libellePlage) else { return nil }
                plages.append(PlageCarte(debut: d, fin: f, nature: nature ?? .pause, libelle: libelle))
            }
            rails.append(RailCarte(libelle: libelle, plages: plages))
        }
        return FriseCarte(debut: debut, fin: fin, maintenant: maintenant, rails: rails)
    }

    private static func lirePlace(_ v: Any) -> PlaceCarte? {
        guard let o = JSONLu.objet(v), let s = JSONLu.chaine(o["etat"]), let etat = EtatPlaceCarte(rawValue: s),
              let titre = texteFacultatif(o, "titre", Borne.titre),
              let precision = texteFacultatif(o, "precision", Borne.precisionPlace),
              let duree = texteFacultatif(o, "duree", Borne.duree),
              let icone = lireIcone(o), let courte = booleen(o, "courte") else { return nil }
        return PlaceCarte(cle: lireCle(o), etat: etat, titre: titre, precision: precision, duree: duree, icone: icone, courte: courte,
                          details: lireDetails(o))
    }

    private static func lireLigne(_ v: Any) -> LigneCarte? {
        guard let o = JSONLu.objet(v) else { return nil }
        var rang: Int?
        if let r = o["rang"], !(r is NSNull) {
            guard let n = JSONLu.entier(r), (1...Borne.rangMax).contains(n) else { return nil }
            rang = n
        }
        var etiquettes: [EtiquetteCarte] = []
        if let brut = o["etiquettes"], !(brut is NSNull) {
            guard let liste = JSONLu.tableau(brut) else { return nil }
            for e in liste {
                guard let s = JSONLu.chaine(e) else { return nil }
                // Une étiquette d'un autre nom : une version future du contrat, ignorée.
                if let x = EtiquetteCarte(rawValue: s), !etiquettes.contains(x), etiquettes.count < Borne.etiquettes {
                    etiquettes.append(x)
                }
            }
        }
        guard let icone = lireIcone(o), let titre = texteRequis(o, "titre", Borne.ligne),
              let precision = texteFacultatif(o, "precision", Borne.ligne),
              let duree = texteFacultatif(o, "duree", Borne.duree),
              let statut = ferme(o, "statut", StatutPlugin.self) else { return nil }
        return LigneCarte(cle: lireCle(o), rang: rang, icone: icone, titre: titre, precision: precision, etiquettes: etiquettes,
                          duree: duree, statut: statut, details: lireDetails(o))
    }

    private enum Lue {
        case piece(PieceCarte)
        case malEcrite(String)
        case inconnue(String)
    }

    private static func nomDePiece(_ brut: String) -> String {
        let n = TextePlugin.assainir(brut, max: Borne.pieceInconnue)
        return n.isEmpty ? "?" : n
    }

    private static func lirePiece(_ v: Any) -> Lue {
        guard let o = JSONLu.objet(v), let type = JSONLu.chaine(o["type"]) else { return .malEcrite("?") }
        let lue: PieceCarte?
        switch type {
        case "places": lue = lirePlaces(o)
        case "liste": lue = lireListe(o)
        case "phrase": lue = lirePhrase(o, avecStatut: true).map(PieceCarte.phrase)
        case "barres": lue = lireBarres(o)
        case "chiffres": lue = lireChiffres(o)
        default: return .inconnue(nomDePiece(type))
        }
        return lue.map(Lue.piece) ?? .malEcrite(type)
    }

    private static func lirePlaces(_ o: [String: Any]) -> PieceCarte? {
        guard let liste = JSONLu.tableau(o["places"]), !liste.isEmpty,
              let titre = texteFacultatif(o, "titre", Borne.titre) else { return nil }
        var places: [PlaceCarte] = []
        for p in liste.prefix(Borne.places) {
            guard let place = lirePlace(p) else { return nil }
            places.append(place)
        }
        let cles = sansDoublons(places.map(\.cle))
        places = zip(places, cles).map { $0.cle == $1 ? $0 : $0.avec(cle: $1) }
        return .places(titre: titre, places: places)
    }

    private static func lireListe(_ o: [String: Any]) -> PieceCarte? {
        guard let liste = JSONLu.tableau(o["lignes"]) else { return nil }
        var lignes: [LigneCarte] = []
        for l in liste.prefix(Borne.lignes) {
            guard let ligne = lireLigne(l) else { return nil }
            lignes.append(ligne)
        }
        let cles = sansDoublons(lignes.map(\.cle))
        lignes = zip(lignes, cles).map { $0.cle == $1 ? $0 : $0.avec(cle: $1) }
        var autresEcrits = 0
        if let a = o["autres"], !(a is NSNull) {
            guard let n = JSONLu.entier(a), (0...Borne.autresMax).contains(n) else { return nil }
            autresEcrits = n
        }
        guard let titre = texteFacultatif(o, "titre", Borne.titre),
              let pied = texteFacultatif(o, "pied", Borne.pied) else { return nil }
        // Les lignes au-delà de cinquante ne sont pas dessinées, mais elles existent : « + N autres » les compte.
        let auDela = max(0, liste.count - Borne.lignes)
        return .liste(titre: titre, lignes: lignes, autres: min(autresEcrits + auDela, Borne.autresMax), pied: pied)
    }

    private static func lireBarres(_ o: [String: Any]) -> PieceCarte? {
        guard let liste = JSONLu.tableau(o["valeurs"]), (1...Borne.barres).contains(liste.count) else { return nil }
        var valeurs: [Double?] = []
        for v in liste {
            if v is NSNull { valeurs.append(nil); continue }
            guard let n = JSONLu.nombre(v), n.isFinite, n >= 0 else { return nil }
            valeurs.append(n)
        }
        var libelles: [String]?
        if let brut = o["libelles"], !(brut is NSNull) {
            guard let l = JSONLu.tableau(brut), l.count == valeurs.count else { return nil }
            var lus: [String] = []
            for x in l {
                guard let s = JSONLu.chaine(x) else { return nil }
                lus.append(TextePlugin.assainir(s, max: Borne.libelleBarre))
            }
            libelles = lus
        }
        var surlignee: Int?
        if let brut = o["surlignee"], !(brut is NSNull) {
            guard let i = JSONLu.entier(brut), i >= 0, i < valeurs.count else { return nil }
            surlignee = i
        }
        guard let legende = texteFacultatif(o, "legende", Borne.pied) else { return nil }
        return .barres(valeurs: valeurs, libelles: libelles, surlignee: surlignee, legende: legende,
                       details: lireDetailsBarres(o["details"], nombre: valeurs.count))
    }

    /// Le détail des barres (17/12), jumeau de `details_barres` du SDK Rust : jamais un refus de la pièce. Une liste
    /// parallèle aux valeurs, une entrée de paires par barre (`null`, autre type ou mal écrite = cette barre sans détail) ;
    /// les entrées en trop sont ignorées, celles qui manquent sont des barres sans détail ; aucune paire lue = aucun détail.
    private static func lireDetailsBarres(_ brut: Any?, nombre: Int) -> [[DetailCarte]] {
        guard let liste = JSONLu.tableau(brut) else { return [] }
        var lus = liste.prefix(nombre).map { lirePaires($0) }
        guard lus.contains(where: { !$0.isEmpty }) else { return [] }
        lus += Array(repeating: [], count: nombre - lus.count)
        return lus
    }

    private static func lireChiffres(_ o: [String: Any]) -> PieceCarte? {
        guard let liste = JSONLu.tableau(o["chiffres"]), (1...Borne.chiffres).contains(liste.count) else { return nil }
        var chiffres: [ChiffreCarte] = []
        for brut in liste {
            guard let c = JSONLu.objet(brut), let valeur = texteRequis(c, "valeur", Borne.valeurChiffre),
                  let libelle = texteRequis(c, "libelle", Borne.libelleChiffre) else { return nil }
            chiffres.append(ChiffreCarte(valeur: valeur, libelle: libelle))
        }
        return .chiffres(chiffres)
    }

    // MARK: - Arbre canonique

    /// L'arbre canonique, comparé aux vecteurs d'or (même forme que `Carte::en_json` du SDK Rust).
    public var normalise: [String: Any] {
        var o: [String: Any] = [:]
        if let phrase { o["phrase"] = Self.phraseJSON(phrase, piece: false) }
        if let frise { o["frise"] = Self.friseJSON(frise) }
        o["colonnes"] = colonnes.map { c in
            Self.sans(["titre": c.titre, "sous_titre": c.sousTitre, "icone": c.icone, "pieces": c.pieces.map(Self.pieceJSON)])
        }
        o["pied"] = pied.map(Self.pieceJSON)
        o["ecartees"] = ecartees.map { ["zone": $0.zone, "piece": $0.piece, "inconnue": $0.inconnue] as [String: Any] }
        return o
    }

    /// Ce qu'un PLUGIN écrit : la forme canonique sans `ecartees` ni valeurs par défaut (comme `en_json_ecrit`).
    public var normaliseEcrit: [String: Any] {
        var o = normalise
        o["ecartees"] = nil
        if colonnes.isEmpty { o["colonnes"] = nil }
        if pied.isEmpty { o["pied"] = nil }
        if !colonnes.isEmpty {
            o["colonnes"] = colonnes.map { c in
                Self.sans(["titre": c.titre, "sous_titre": c.sousTitre, "icone": c.icone,
                           "pieces": c.pieces.map { Self.pieceEcrite(Self.pieceJSON($0)) }])
            }
        }
        if !pied.isEmpty { o["pied"] = pied.map { Self.pieceEcrite(Self.pieceJSON($0)) } }
        return o
    }

    private static func sans(_ d: [String: Any?]) -> [String: Any] { d.compactMapValues { $0 } }

    private static func phraseJSON(_ p: PhraseCarte, piece: Bool) -> [String: Any] {
        sans(["type": piece ? "phrase" : nil, "texte": p.texte, "accent": p.accent, "suite": p.suite,
              "statut": p.statut?.rawValue])
    }

    private static func friseJSON(_ f: FriseCarte) -> [String: Any] {
        sans(["debut": f.debut, "fin": f.fin, "maintenant": f.maintenant, "rails": f.rails.map { r in
            sans(["libelle": r.libelle, "plages": r.plages.map { p in
                sans(["debut": p.debut, "fin": p.fin, "nature": p.nature.rawValue, "libelle": p.libelle])
            }])
        }])
    }

    private static func pieceJSON(_ p: PieceCarte) -> [String: Any] {
        switch p {
        case .phrase(let ph):
            return phraseJSON(ph, piece: true)
        case .places(let titre, let places):
            return sans(["type": "places", "titre": titre, "places": places.map { pl in
                sans(["cle": pl.cle, "etat": pl.etat.rawValue, "titre": pl.titre, "precision": pl.precision, "duree": pl.duree,
                      "icone": pl.icone, "courte": pl.courte, "details": detailsJSON(pl.details)])
            }])
        case .liste(let titre, let lignes, let autres, let pied):
            return sans(["type": "liste", "titre": titre, "autres": autres, "pied": pied, "lignes": lignes.map { l in
                sans(["cle": l.cle, "rang": l.rang, "icone": l.icone, "titre": l.titre, "precision": l.precision,
                      "etiquettes": l.etiquettes.map(\.rawValue), "duree": l.duree, "statut": l.statut?.rawValue,
                      "details": detailsJSON(l.details)])
            }])
        case .barres(let valeurs, let libelles, let surlignee, let legende, let details):
            let v: [Any] = valeurs.map { $0.map { $0 as Any } ?? NSNull() }
            // Écrit seulement si une barre en porte (forme canonique d'avant le champ inchangée) ; une barre sans détail : `null`.
            let d: [Any]? = details.contains(where: { !$0.isEmpty })
                ? details.map { detailsJSON($0).map { $0 as Any } ?? NSNull() } : nil
            return sans(["type": "barres", "valeurs": v, "libelles": libelles, "surlignee": surlignee, "legende": legende,
                         "details": d])
        case .chiffres(let chiffres):
            return ["type": "chiffres", "chiffres": chiffres.map { ["valeur": $0.valeur, "libelle": $0.libelle] }]
        }
    }

    /// `details` n'est écrit que s'il a des paires : une carte d'avant le champ garde exactement sa forme canonique.
    private static func detailsJSON(_ d: [DetailCarte]) -> [[String: String]]? {
        d.isEmpty ? nil : d.map { ["libelle": $0.libelle, "valeur": $0.valeur] }
    }

    private static func pieceEcrite(_ p: [String: Any]) -> [String: Any] {
        var o = p
        if (o["autres"] as? Int) == 0 { o["autres"] = nil }
        for cle in ["places", "lignes"] {
            guard let elements = o[cle] as? [[String: Any]] else { continue }
            o[cle] = elements.map { e in
                var x = e
                if (x["courte"] as? Bool) == false { x["courte"] = nil }
                if (x["etiquettes"] as? [String])?.isEmpty == true { x["etiquettes"] = nil }
                return x
            }
        }
        return o
    }
}
