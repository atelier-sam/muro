import Foundation
import Observation
import MonitorEngine

// MARK: - « Utiliser ma position » : le lieu de la météo pris là où est le Mac (1/12 : « pouvoir aussi le faire via la
//         localisation »)
//
// Une demande UNIQUE, jamais un suivi : le Mac du mur ne bouge pas, et une position relue en continu coûterait de l'énergie et
// garderait la flèche de localisation allumée dans la barre des menus pour rien. Une précision au kilomètre suffit à la météo.
//
// La position vient d'une PORTE (`FournisseurPosition`) : l'app y branche CoreLocation (`PositionCoreLocation`), les épreuves et
// les captures un double. Rien ici ne touche CoreLocation, CLGeocoder ni le réseau : ce fichier se prouve sans permission.
//
// Ce qu'on garde (`PositionMeteo.lieu`, pur) :
//  - les coordonnées ARRONDIES à 2 décimales (≈ 1 km) : assez pour la météo, et les préférences de l'app (un fichier en clair)
//    ne gardent pas l'adresse du mur au mètre près ;
//  - le nom de la VILLE que le repère inverse donne ; s'il manque (pas de réseau, lieu isolé), « Ma position » : la position reste
//    bonne, seul son nom manque, ce n'est pas un échec ;
//  - le fuseau du repère s'il est donné, sinon celui du Mac (le Mac est là où il est : son fuseau est le bon par défaut).
//
// Tous les états se disent en phrase : en cours, refusé (avec le chemin du réglage qui le lève), service coupé, échec.

/// Ce que la porte a lu : la position brute et, si le repère inverse a répondu, le nom de la ville et son fuseau.
public struct ReperePosition: Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    /// La ville (`CLPlacemark.locality`), nil si le repère inverse n'a rien rendu.
    public let ville: String?
    /// L'identifiant IANA du fuseau du repère, nil s'il n'est pas donné.
    public let fuseau: String?

    public init(latitude: Double, longitude: Double, ville: String?, fuseau: String?) {
        self.latitude = latitude; self.longitude = longitude; self.ville = ville; self.fuseau = fuseau
    }
}

/// Ce qu'une demande de position rend.
public enum IssuePosition: Equatable, Sendable {
    case trouvee(ReperePosition)
    /// La personne a refusé (ou n'a pas encore accordé) la localisation à l'app.
    case refusee
    /// Le service de localisation est coupé pour tout le Mac.
    case serviceCoupe
    /// La demande n'a pas abouti : la phrase dit pourquoi.
    case echec(String)
}

/// La porte de la position. Une seule demande à la fois ; rendre est obligatoire (jamais une attente sans fin : la porte réelle
/// borne la sienne).
@MainActor
public protocol FournisseurPosition: AnyObject {
    func positionUnique() async -> IssuePosition
}

/// La règle pure : d'un repère au lieu gardé.
enum PositionMeteo {
    /// Le nom quand la ville manque.
    static let nomDeRepli = L("Ma position")

    /// Deux décimales (≈ 1,1 km en latitude) : la précision de la météo, pas celle d'une adresse.
    static func arrondir(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// Le lieu à garder, nil si les coordonnées ne veulent rien dire.
    static func lieu(_ r: ReperePosition, fuseauDuMac: TimeZone = .current) -> LieuMeteo? {
        let ville = r.ville?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fuseau = r.fuseau.flatMap { TimeZone(identifier: $0) }?.identifier ?? fuseauDuMac.identifier
        let lieu = LieuMeteo(nom: ville.isEmpty ? nomDeRepli : ville, latitude: arrondir(r.latitude),
                             longitude: arrondir(r.longitude), fuseau: fuseau)
        return lieu.estValable ? lieu : nil
    }

    /// Le chemin du réglage système qui lève un refus (macOS 13 et plus : « Confidentialité et sécurité »).
    static let cheminReglage = L("Réglages Système › Confidentialité et sécurité › Service de localisation")
}

// MARK: - Le modèle du bouton

@MainActor
@Observable
public final class PositionLieuModele {
    public enum Etat: Equatable, Sendable {
        case repos
        case enCours
        /// Le lieu a été pris de la position (et écrit par l'appelant).
        case trouvee(LieuMeteo)
        case refusee
        case serviceCoupe
        case echec(String)
    }

    public private(set) var etat: Etat = .repos

    @ObservationIgnored private let fournisseur: any FournisseurPosition
    @ObservationIgnored private let fuseauDuMac: TimeZone
    @ObservationIgnored private var tache: Task<Void, Never>?

    /// - `fournisseur` : imposé par les épreuves et les captures (un double) ; nil = CoreLocation, qui n'est créé qu'au premier
    ///   toucher du bouton (ouvrir la page ne demande rien au système).
    public init(fournisseur: (any FournisseurPosition)? = nil, fuseauDuMac: TimeZone = .current) {
        self.fournisseur = fournisseur ?? PositionCoreLocation()
        self.fuseauDuMac = fuseauDuMac
    }

    /// Touche « Utiliser ma position ». Le lieu trouvé est passé à `choisir` (qui l'écrit dans les réglages). Une demande déjà en
    /// cours n'en lance pas une seconde.
    public func demander(choisir: @escaping @MainActor (LieuMeteo) -> Void) {
        guard etat != .enCours else { return }
        etat = .enCours
        let fournisseur = self.fournisseur, fuseau = fuseauDuMac
        tache = Task { [weak self] in
            let issue = await fournisseur.positionUnique()
            guard let self else { return }
            switch issue {
            case .trouvee(let repere):
                if let lieu = PositionMeteo.lieu(repere, fuseauDuMac: fuseau) {
                    choisir(lieu)
                    self.etat = .trouvee(lieu)
                } else {
                    self.etat = .echec(L("La position lue n'a pas de sens (coordonnées hors limites)."))
                }
            case .refusee: self.etat = .refusee
            case .serviceCoupe: self.etat = .serviceCoupe
            case .echec(let phrase): self.etat = .echec(phrase)
            }
        }
    }

    /// Un lieu a été choisi autrement (par son nom) : la phrase de la dernière demande ne dit plus rien de vrai. Une demande en
    /// cours, elle, continue de se dire (sa réponse écrira le lieu).
    public func oublier() {
        guard etat != .enCours else { return }
        etat = .repos
    }

    /// Les épreuves attendent la fin de la demande en vol (jamais une boucle d'attente).
    func attendre() async { await tache?.value }

    /// Le bouton se grise pendant une demande.
    public var occupe: Bool { etat == .enCours }

    /// La phrase sous le lieu, nil = rien à dire.
    public var phrase: String? {
        switch etat {
        case .repos: nil
        case .enCours: L("Recherche de la position du Mac…")
        case .trouvee(let l):
            l.nom == PositionMeteo.nomDeRepli
                ? L("Lieu pris de la position du Mac (le nom de la ville n'a pas pu être lu).")
                : L("Lieu pris de la position du Mac : \(l.nom).")
        case .refusee: L("La localisation est refusée à l'app. Autorise-la dans \(PositionMeteo.cheminReglage).")
        case .serviceCoupe: L("Le service de localisation est coupé sur ce Mac. Active-le dans \(PositionMeteo.cheminReglage).")
        case .echec(let p): p
        }
    }

    /// La phrase dit un problème (pour sa teinte).
    public var phraseEstUnEchec: Bool {
        switch etat {
        case .refusee, .serviceCoupe, .echec: true
        case .repos, .enCours, .trouvee: false
        }
    }
}
