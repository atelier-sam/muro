import Foundation

// MARK: - Le lieu de la météo : un RÉGLAGE, plus une ville en dur (P3, décision « unités en modules » du 30/11)
//
// Jusqu'à P3, `WeatherClient` portait les coordonnées de la ville de l'atelier en dur : une build publique aurait montré la
// météo de l'atelier à tout le monde. Le lieu est désormais un réglage de l'unité météo (Réglages › Plugins › Météo › Lieu),
// choisi par le géocodage d'Open-Meteo (`GeocodageMeteo`, même fournisseur que les prévisions, sans clé), rangé dans le
// magasin des réglages existant (`SettingsStore`, préférences de l'app, clé `lieuMeteo`).
//
// On garde ce dont les prévisions ont besoin, et rien d'autre : le NOM affiché, la latitude et la longitude, le FUSEAU (la
// bande horaire « prochaines 24 h » part de l'heure du lieu, pas de celle du Mac).
//
// MIGRATION : une installation qui n'a jamais choisi de lieu reçoit le lieu DE DÉPART du produit, une fois, écrit dans ses
// préférences (le mur de l'atelier ne change pas d'un pixel). Ce lieu de départ est fourni par l'EXÉCUTABLE (même branchement
// que la liste des unités, `InscriptionsUnites.swift`) : le cœur n'en connaît aucun. Une build publique n'en déclare pas : elle
// part SANS lieu, et la météo le dit (« Choisis un lieu dans les Réglages »), jamais une météo inventée.
//
// Alternatives écartées :
//  - le lieu de départ comme valeur par défaut d'une unité (`ReglagesUnite.defauts`) : il faudrait qu'une unité de l'atelier
//    déclare un réglage de l'unité météo, publique ; le lien serait arbitraire et invisible ;
//  - un défaut relu à chaque lancement (sans écriture) : le jour où le produit changerait de lieu de départ, le mur d'une
//    installation existante changerait de ville sans que personne l'ait choisi. Écrit une fois, le choix appartient à la
//    personne.

/// Un lieu de météo : ce que les prévisions demandent et ce que le mur affiche.
public struct LieuMeteo: Codable, Equatable, Hashable, Sendable {
    /// Le nom affiché sous la température (« Lyon »).
    public let nom: String
    public let latitude: Double
    public let longitude: Double
    /// L'identifiant IANA du fuseau (« Europe/Paris ») ; vide = celui que le fournisseur déduit des coordonnées.
    public let fuseau: String

    public init(nom: String, latitude: Double, longitude: Double, fuseau: String) {
        self.nom = nom; self.latitude = latitude; self.longitude = longitude; self.fuseau = fuseau
    }

    /// La clé du réglage dans les préférences de l'app.
    static let cle = "lieuMeteo"

    /// Le fuseau du lieu, nil = inconnu (on retombe alors sur celui du Mac).
    var fuseauHoraire: TimeZone? { fuseau.isEmpty ? nil : TimeZone(identifier: fuseau) }

    /// L'empreinte qui désigne la source des prévisions (`Relecture.cle`) : un autre lieu se relit aussitôt.
    var empreinte: Int? {
        Relecture.empreinte(nom, String(latitude), String(longitude), fuseau)
    }

    /// Des coordonnées qui veulent dire quelque chose (un fichier de préférences retouché à la main peut mentir).
    var estValable: Bool {
        !nom.trimmingCharacters(in: .whitespaces).isEmpty && latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    // MARK: Lecture et écriture dans les préférences

    /// Le lieu écrit dans les préférences ; nil pour une donnée absente, illisible ou absurde (jamais un lieu deviné).
    static func lire(_ donnee: Data?) -> LieuMeteo? {
        guard let donnee, let lieu = try? JSONDecoder().decode(LieuMeteo.self, from: donnee), lieu.estValable else { return nil }
        return lieu
    }

    /// La donnée à écrire (clés triées : un fichier de préférences relu à la main reste stable).
    func donnee() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try? e.encode(self)
    }
}

/// La migration du lieu, pure : ce qu'on lit et ce qu'on écrit, une fois.
enum MigrationLieuMeteo {
    struct Issue: Equatable {
        /// Le lieu en service (nil = aucun : la météo le dit).
        let lieu: LieuMeteo?
        /// Ce qu'il faut écrire dans les préférences (nil = rien).
        let aEcrire: LieuMeteo?
    }

    /// - `cleEcrite` : la clé existe dans les préférences (même illisible) : la personne (ou une migration passée) a déjà
    ///   décidé, on n'y touche pas. Une donnée illisible donne « aucun lieu », jamais le lieu de départ par-dessus.
    /// - sinon le lieu de départ du produit, écrit une fois ; un produit qui n'en a pas (build publique) : aucun lieu.
    static func jouer(cleEcrite: Bool, donnee: Data?, depart: LieuMeteo?) -> Issue {
        if cleEcrite { return Issue(lieu: LieuMeteo.lire(donnee), aEcrire: nil) }
        guard let depart, depart.estValable else { return Issue(lieu: nil, aEcrire: nil) }
        return Issue(lieu: depart, aEcrire: depart)
    }
}

// MARK: - Le lieu de départ que l'exécutable fournit

/// Ce qu'un PRODUIT déclare comme lieu de départ de la météo (l'exécutable privé de l'atelier : sa ville). Même branchement
/// que `ListeDesUnites` : l'exécutable étend `ProduitDashboard`, le cœur la trouve par un transtypage de métatype.
public protocol LieuMeteoDuProduit {
    static var lieuMeteoDeDepart: LieuMeteo { get }
}

extension ProduitDashboard {
    /// Le lieu de départ du produit qui a lié ce cœur, nil = aucun (une build publique part sans lieu).
    /// (Un autre nom que l'exigence du protocole : l'exécutable déclare la sienne sur ce même type.)
    static var lieuDeDepartDuProduit: LieuMeteo? {
        ((ProduitDashboard.self as Any.Type) as? any LieuMeteoDuProduit.Type)?.lieuMeteoDeDepart
    }
}
