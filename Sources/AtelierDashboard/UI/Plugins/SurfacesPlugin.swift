import Foundation
import SwiftUI
import MonitorEngine

// La GARDE du mouvement des cartes de plugin : chaque TYPE de donnée que le contrat sait envoyer a sa surface animée.
//
// POURQUOI (17/12 : « pourquoi le loading des tâches lourdes n'est pas animé ? ») : le moteur de rendu des cartes
// n'employait jamais le système de mouvement ; un type de pièce neuf se dessinait donc sec, sans que rien ne le dise. Les
// deux `switch` ci-dessous sont EXHAUSTIFS, sans `default` : ajouter un composant de tuile (`DonneesPlugin`) ou une pièce de
// carte (`PieceCarte`) au contrat NE COMPILE PLUS tant qu'on n'a pas dit quelle surface du registre (`SurfacesAnimees`) l'anime.
// `SurfacesAnimeesTests` monte ensuite chaque type sur la vraie vue, change sa valeur, et lit dans le journal que CETTE
// surface a joué : une surface nommée ici dont la vue ne pose pas la porte rougit.

/// Où une pièce se pose dans la carte détaillée (la même pièce `phrase` se lit en colonne ou au pied).
enum ZonePieceCarte: Equatable {
    case colonne
    case pied
}

enum SurfacesPlugin {

    /// La surface qui anime ce que la TUILE montre pour ce composant (jauge, chiffre, liste, état, texte).
    static func surface(donnees: DonneesPlugin) -> SurfaceId {
        switch donnees {
        case .stat, .gauge, .status, .list, .text: .pluginTuile
        }
    }

    /// La surface qui anime cette pièce de la carte détaillée : le corps (places, lignes, phrases) ou le pied (barres, chiffres).
    static func surface(piece: PieceCarte, zone: ZonePieceCarte) -> SurfaceId {
        switch piece {
        case .places, .liste: .pluginDetail
        case .phrase: zone == .pied ? .pluginDetailPied : .pluginDetail
        case .barres, .chiffres: .pluginDetailPied
        }
    }

    /// La surface du PANNEAU DE DÉTAIL d'un élément de cette pièce (17/12), `nil` : la pièce n'a pas d'élément qui porte un
    /// détail. Une pièce neuve qui en porterait doit dire ici que son panneau s'anime. Les places et les lignes (`details`),
    /// le « + N autres » d'une liste, une phrase coupée (son texte entier) et les barres (`details`, au survol et au toucher)
    /// ouvrent le même panneau.
    static func surfacePanneau(piece: PieceCarte) -> SurfaceId? {
        switch piece {
        case .places, .liste, .phrase, .barres: .pluginDetailPanneau
        case .chiffres: nil
        }
    }
}

// MARK: - Ce que les portes regardent

/// La valeur que la porte de la TUILE surveille : ce qui se VOIT, jamais la date de la réponse (`generated_at_epoch` change à
/// chaque relecture même quand les données sont les mêmes : animer sur elle jouerait une porte à vide toutes les 15 s).
enum ValeurTuileAnimee: Equatable {
    case donnees(DonneesPlugin, StatutPlugin)
    case enAttente
    case muet(phrase: String, raison: String?)
}

extension AffichagePlugin {
    var valeurAnimee: ValeurTuileAnimee {
        switch self {
        case .donnees(let r): .donnees(r.donnees, r.statut)
        case .enAttente: .enAttente
        case .muet(let phrase, let raison): .muet(phrase: phrase, raison: raison)
        }
    }
}

extension View {
    /// Un texte qui change EN PLACE se fond (`.contentTransition(.opacity)`, jeton `fondu`), comme les titres de la musique.
    /// À poser sur le `Text` lui-même, avec en `valeur` ce qui le fait changer. Sous « Réduire » le jeton est déjà un fondu court.
    func texteQuiChange<V: Equatable>(_ valeur: V) -> some View {
        contentTransition(.opacity).animationMouvement(.fondu, value: valeur)
    }
}

/// La valeur que la porte du CORPS de la carte détaillée surveille : tout sauf le pied (qui a sa porte). Le pied exclu, un
/// chiffre qui change au pied ne joue pas le ressort des places.
struct ValeurCorpsCarte: Equatable {
    let phrase: PhraseCarte?
    let frise: FriseCarte?
    let colonnes: [ColonneCarte]
    let ecartees: [EcarteeCarte]
}

extension CartePlugin {
    var valeurCorps: ValeurCorpsCarte {
        ValeurCorpsCarte(phrase: phrase, frise: frise, colonnes: colonnes, ecartees: ecartees)
    }
}

extension PlanCarteDetailPlugin.PlanPiece {
    /// Le genre de la pièce, pour son identité dans la colonne (`IdentiteCarte.pieces`).
    var genre: String {
        switch self {
        case .places, .groupePlaces: "places"
        case .liste: "liste"
        case .phrase: "phrase"
        }
    }
}
