import Foundation

// CE QUE JOUE LE MUR, TRANSMIS À UN PLUGIN QUI LIT `musique.source@1` (V2 §2.4e).
//
// Un plugin qui lit le point dessine son propre affichage de la musique sans jamais joindre le fournisseur ni voir un jeton :
// c'est l'hôte qui lit (Spotify, « ce qui joue sur le Mac », un plugin source) et lui passe ces six champs sur son entrée,
// sous `"musique": {"lecture": {…} | null}`. Deux champs de `LectureEnCours` ne passent PAS :
//   - la pochette : une adresse que l'hôte ne chargerait de toute façon que d'un site approuvé pour CE plugin (V2 §2.4d) ;
//   - l'identité du morceau : un identifiant de service (Spotify) qu'un plugin glisserait dans une URL.
// Le reste est assaini et borné comme la réponse d'une source (`TextePlugin.Borne.musiqueTexte`) : le plugin reçoit la même
// forme qu'il rendrait s'il était lui-même la source.

/// Un morceau tel qu'un plugin lecteur le reçoit. Valeur pure : l'instant du relevé voyage avec la position, l'entrée la
/// fait avancer jusqu'au lancement (`json(maintenant:)`), jamais une seconde horloge.
public struct LectureTransmise: Sendable, Equatable {
    public var titre: String
    public var artiste: String
    public var album: String
    public var enLecture: Bool
    /// Position au relevé, en secondes.
    public var positionSecondes: Double
    /// 0 = un flux (pas de borne à la position).
    public var dureeSecondes: Double
    /// L'instant où la position a été relevée.
    public var releveeA: Date

    public init(titre: String, artiste: String, album: String, enLecture: Bool,
                positionSecondes: Double, dureeSecondes: Double, releveeA: Date) {
        self.titre = titre; self.artiste = artiste; self.album = album; self.enLecture = enLecture
        self.positionSecondes = positionSecondes; self.dureeSecondes = dureeSecondes; self.releveeA = releveeA
    }

    /// Ce que joue le mur, relevé à `releveeA`. La pochette et l'identité du morceau restent dans l'application.
    public init(_ l: LectureEnCours, releveeA: Date) {
        self.init(titre: l.titre, artiste: l.artiste, album: l.album, enLecture: l.enLecture,
                  positionSecondes: l.positionSecondes, dureeSecondes: l.dureeSecondes, releveeA: releveeA)
    }

    /// La place que l'objet `musique` prend AU PLUS dans l'entrée, en octets : trois textes de 200 scalaires de 4 octets
    /// (les seuls caractères que le JSON écrit sur 2 octets, `"` et `\`, en coûtent moins), les clés et deux nombres
    /// (≈ 2 520 octets). Réservée d'avance pour un plugin qui lit le point : sa configuration tient AVEC la musique ou ne
    /// tient pas, quel que soit le morceau. Jamais un plugin qui ne se lance plus parce qu'un titre est long.
    public static let placeReservee = 2_600

    /// L'objet `lecture` à l'instant `maintenant` : la position avance depuis le relevé tant que ça joue (jamais en arrière
    /// pour une horloge qui recule), bornée à la durée quand elle est connue ; nombres finis de 0 à 10⁹ au dixième.
    public func json(maintenant: Date) -> [String: Any] {
        let duree = Self.borne(dureeSecondes)
        var position = Self.borne(positionSecondes)
        if enLecture {
            let ecoule = maintenant.timeIntervalSince(releveeA)
            if ecoule.isFinite, ecoule > 0 { position = Self.borne(position + ecoule) }
            if duree > 0 { position = min(position, duree) }
        }
        let borne = TextePlugin.Borne.musiqueTexte
        return [
            "titre": TextePlugin.assainir(titre, max: borne),
            "artiste": TextePlugin.assainir(artiste, max: borne),
            "album": TextePlugin.assainir(album, max: borne),
            "en_lecture": enLecture,
            "position_s": Self.auDixieme(position),
            "duree_s": Self.auDixieme(duree),
        ]
    }

    static func borne(_ x: Double) -> Double { x.isFinite ? min(max(x, 0), 1_000_000_000) : 0 }
    /// Au dixième : une entrée lisible (« 84.5 », jamais « 84.49999999 ») ; la précision d'un affichage de musique.
    static func auDixieme(_ x: Double) -> Double { (x * 10).rounded() / 10 }
}
