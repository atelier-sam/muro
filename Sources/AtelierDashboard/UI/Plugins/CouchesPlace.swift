import Foundation
import MonitorEngine

// Le DESSIN d'une place par COUCHES, pour que changer d'état se voie (prise → libre, libre → à surveiller…).
//
// POURQUOI des couches et pas un `switch` d'états qui rend une forme chacun : un `switch` qui change de branche DÉMONTE
// une vue et en monte une autre (un fondu croisé au mieux, un saut au pire sous une porte sans transition), alors que la
// place est la MÊME. Ici chaque place dessine TOUJOURS les mêmes couches, et seul leur OPACITÉ dépend de l'état : une opacité
// est animable, le jeton de la porte la fait glisser d'une valeur à l'autre (contour pointillé qui s'efface pendant que le
// fond se remplit). Les formules sont PURES (testées sans fenêtre) : une photo ne voit pas un fondu de 0,15 s.
//
// Les couleurs, elles, restent celles de la palette (jamais choisies par un plugin) ; seule la table état → opacités est ici.

/// Les opacités des couches d'une place de la carte détaillée (rectangle arrondi), de 0 (absente) à 1.
struct CouchesPlaceDetail: Equatable {
    /// Fond `surfaceDeep` : prise, en panne (plein), suspendue (à moitié).
    var fondProfond: Double
    /// Fond terracotta léger : à surveiller.
    var fondAccent: Double
    /// Fond gris léger : je ne sais pas.
    var fondInconnu: Double
    /// Contour plein terracotta : à surveiller.
    var traitAccent: Double
    /// Contour plein gris fin : je ne sais pas.
    var traitInconnu: Double
    /// Contour pointillé neutre : libre, « rien dedans ».
    var pointilleLibre: Double
    /// Contour pointillé terracotta : en panne.
    var pointillePanne: Double

    static func de(_ etat: EtatPlaceCarte) -> CouchesPlaceDetail {
        var c = CouchesPlaceDetail(fondProfond: 0, fondAccent: 0, fondInconnu: 0, traitAccent: 0, traitInconnu: 0,
                                   pointilleLibre: 0, pointillePanne: 0)
        switch etat {
        case .libre: c.pointilleLibre = 1
        case .prise: c.fondProfond = 1
        case .surveiller: c.fondAccent = 0.14; c.traitAccent = 1
        case .panne: c.fondProfond = 1; c.pointillePanne = 1
        case .suspendue: c.fondProfond = 0.5
        case .inconnue: c.fondInconnu = 0.14; c.traitInconnu = 0.5
        }
        return c
    }
}

/// Les opacités des couches d'un rond d'une ligne de tuile (rond, ou carré arrondi pour une place courte).
struct CouchesRond: Equatable {
    /// Plein `text` : prise.
    var pleinTexte: Double
    /// Plein terracotta : à surveiller.
    var pleinAccent: Double
    /// Plein gris : suspendue (0,45) ou je ne sais pas (0,18).
    var pleinGris: Double
    /// Contour plein gris : libre (0,7, trait de 2) ou je ne sais pas (0,5, trait de 1).
    var traitGris: Double
    /// Épaisseur du contour gris (2 pour libre, 1 pour je ne sais pas) : animable elle aussi.
    var epaisseurTrait: Double
    /// Contour pointillé terracotta : en panne.
    var pointillePanne: Double

    static func de(_ etat: EtatPlaceCarte) -> CouchesRond {
        var c = CouchesRond(pleinTexte: 0, pleinAccent: 0, pleinGris: 0, traitGris: 0, epaisseurTrait: 2, pointillePanne: 0)
        switch etat {
        case .libre: c.traitGris = 0.7
        case .prise: c.pleinTexte = 1
        case .surveiller: c.pleinAccent = 1
        case .panne: c.pointillePanne = 1
        case .suspendue: c.pleinGris = 0.45
        case .inconnue: c.pleinGris = 0.18; c.traitGris = 0.5; c.epaisseurTrait = 1
        }
        return c
    }
}
