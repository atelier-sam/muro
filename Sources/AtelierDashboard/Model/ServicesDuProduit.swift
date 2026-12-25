// ServicesDuProduit.swift
//
// Les services en ligne dont les conditions dépendent de qui distribue l'app. Certains sont gratuits pour soi et interdits dans
// une app vendue : le cœur n'en nomme aucun, il ne connaît que ces portes, et chaque exécutable fournit les siennes (même
// branchement que `VenteDuProduit`). Ce qu'un produit ne fournit pas n'existe pas : ni requête, ni réglage, ni bouton.

import Foundation
import MonitorEngine

/// D'où viennent les prévisions et la recherche d'une ville.
public struct FournisseurMeteo: Sendable {
    /// Un crédit que la licence du service demande, et ses liens, ouverts dans le navigateur.
    public struct Credit: Sendable, Identifiable {
        public struct Lien: Sendable {
            let titre: String
            let adresse: URL
            public init(titre: String, adresse: URL) { self.titre = titre; self.adresse = adresse }
        }
        public var id: String { phrase }
        let phrase: String
        let liens: [Lien]
        public init(phrase: String, liens: [Lien]) { self.phrase = phrase; self.liens = liens }
    }

    /// La météo d'un lieu ; nil = rien de neuf, le mur garde la dernière.
    let lire: @Sendable (LieuMeteo) async -> WeatherInfo?
    /// Le temps entre deux appels de `lire`, en secondes.
    let periode: TimeInterval
    /// La pluie est donnée en millimètres, sinon en probabilité. Lu par les seules images de démonstration.
    let pluieEnMillimetres: Bool
    let geocodage: GeocodageMeteo
    let credits: [Credit]
    /// Ce que la licence des prévisions demande d'écrire sur une image qui les montre et qui quitte ce Mac.
    let mentionImage: String?

    public init(lire: @escaping @Sendable (LieuMeteo) async -> WeatherInfo?, periode: TimeInterval, pluieEnMillimetres: Bool,
                geocodage: GeocodageMeteo, credits: [Credit] = [], mentionImage: String? = nil) {
        self.lire = lire; self.periode = periode; self.pluieEnMillimetres = pluieEnMillimetres
        self.geocodage = geocodage; self.credits = credits; self.mentionImage = mentionImage
    }
}

/// À déclarer sur `ProduitDashboard`, dans l'exécutable.
public protocol MeteoDuProduit {
    static var fournisseurMeteo: FournisseurMeteo { get }
}

/// Ce que la plateforme en ligne de Spotify ajoute à l'app Spotify du Mac : la playlist, la file d'attente, l'appareil.
public struct PlateformeSpotify: Sendable {
    let lireAVenir: @Sendable () async -> PlanAVenir.Lecture?
    let compteBranche: @Sendable () async -> Bool
    /// Les connexions que l'app mène elle-même, par identifiant de connecteur.
    let connexions: [String: ConnexionOAuthApp]
    /// Ce que dit la carte Musique quand aucun compte n'est branché.
    let invitation: InvitationTexte

    public init(lireAVenir: @escaping @Sendable () async -> PlanAVenir.Lecture?, compteBranche: @escaping @Sendable () async -> Bool,
                connexions: [String: ConnexionOAuthApp], invitation: InvitationTexte) {
        self.lireAVenir = lireAVenir; self.compteBranche = compteBranche; self.connexions = connexions; self.invitation = invitation
    }
}

/// Les connexions que l'application porte elle-même, par identifiant de connecteur (`Connecteur.autorisationApp`).
enum ConnexionsApp {
    static let toutes: [String: ConnexionOAuthApp] = ProduitDashboard.spotify?.connexions ?? [:]
}

public protocol SpotifyDuProduit {
    static var plateformeSpotify: PlateformeSpotify { get }
}

/// Un produit qui DEMANDE avant de chercher des paroles : elles sont éteintes tant que la personne n'a pas répondu.
public protocol ParolesSurChoix {}

extension ProduitDashboard {
    static let meteo: FournisseurMeteo = ((ProduitDashboard.self as Any.Type) as? any MeteoDuProduit.Type)?.fournisseurMeteo
        ?? FournisseurMeteo(lire: { _ in nil }, periode: 600, pluieEnMillimetres: true, geocodage: .villesEmbarquees)

    /// nil = ce produit ne parle pas à la plateforme de Spotify.
    static let spotify: PlateformeSpotify? = ((ProduitDashboard.self as Any.Type) as? any SpotifyDuProduit.Type)?.plateformeSpotify

    static let parolesSurChoix = (ProduitDashboard.self as Any.Type) is any ParolesSurChoix.Type
}
