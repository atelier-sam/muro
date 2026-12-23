// TableFuseau.swift
//
// Le fuseau du Mac, tel que l'application le donne à la boîte WebAssembly : une TABLE des changements de décalage de
// part et d'autre de l'instant du rendu, jamais un décalage unique. Un module qui range les ventes d'un jour dans le
// jour de la pendule, ou qui cherche le vrai minuit d'un mois commencé avant un changement d'heure, a besoin du
// décalage de CE jour-là (`instant.decalage-minutes` d'aujourd'hui rangeait une vente de 0 h 30 du 1er avril au 31 mars
// quand on la lisait en novembre).
//
// La table : le décalage au début de la fenêtre (rendu − 400 jours), puis chaque changement (instant, nouveau décalage)
// jusqu'à rendu + 400 jours, soixante-quatre au plus. L'hôte (`plugin-sdk/crates/dashboard-plugin-hote/src/fuseau.rs`)
// valide la table à la réception et sert `decalage-a` depuis elle ; hors fenêtre, c'est le décalage de la borne la plus
// proche. La FORME SUR LE FIL est documentée dans `protocole.rs` et `ProtocoleBoite.swift`.
//
// Pur, sans état : `construire(autourDe:decalageA:)` reçoit sa source de décalages en paramètre (le test la fabrique),
// `construire(autourDe:zone:)` la branche sur `TimeZone` — la zone est un PARAMÈTRE, jamais `TimeZone.current` lu ici.
//
// La source de la liste des changements est le décalage lui-même, sondé à l'heure puis resserré à la seconde : pas
// `nextDaylightSavingTimeTransition` (qui ne voit que l'heure d'été : un pays qui change de fuseau légal sans heure d'été
// serait ignoré).

import Foundation

public struct TableFuseau: Equatable, Sendable {

    /// Un changement de décalage : l'instant (secondes depuis 1970, UTC) où `decalageMin` commence.
    public struct Changement: Equatable, Sendable {
        public let epoqueS: Int64
        public let decalageMin: Int

        public init(epoqueS: Int64, decalageMin: Int) {
            self.epoqueS = epoqueS; self.decalageMin = decalageMin
        }
    }

    /// La demi-fenêtre : 400 jours (`fuseau::FENETRE_S` côté hôte).
    public static let demiFenetreS: Int64 = 400 * 86_400
    /// Les changements qu'une table porte (`fuseau::MAX_CHANGEMENTS`). Un fuseau réel en a deux ou trois par an.
    public static let changementsMax = 64
    /// Le plus grand décalage, en minutes (`fuseau::DECALAGE_MAX_MIN`) : au-delà de tous les fuseaux (UTC−12 à UTC+14).
    public static let decalageMaxMin = 1_080
    /// Le pas du balayage : une heure. Aucun fuseau réel ne change deux fois en moins d'une heure.
    static let pasS: Int64 = 3_600

    /// Le début de la fenêtre, en secondes depuis 1970.
    public let debutS: Int64
    /// La fin de la fenêtre. Plus tôt que rendu + 400 jours quand la source a plus de soixante-quatre changements.
    public let finS: Int64
    /// Le décalage au début de la fenêtre, en minutes.
    public let decalageDebutMin: Int
    /// Les changements, strictement croissants, dans `]debutS, finS]`.
    public let changements: [Changement]

    public init(debutS: Int64, finS: Int64, decalageDebutMin: Int, changements: [Changement]) {
        self.debutS = debutS; self.finS = finS
        self.decalageDebutMin = decalageDebutMin; self.changements = changements
    }

    // MARK: Lecture

    /// Le décalage à `epoqueS`, comme l'hôte le sert (`Fuseau::decalage_a`) : celui du dernier changement qui a eu lieu
    /// (à la seconde du changement, le nouveau), le décalage du début de fenêtre avant le premier ; hors fenêtre, la borne
    /// la plus proche — ce que cette recherche donne d'elle-même.
    public func decalage(a epoqueS: Int64) -> Int {
        changements.last(where: { $0.epoqueS <= epoqueS })?.decalageMin ?? decalageDebutMin
    }

    /// La table sur le fil (clés de `protocole.rs`) ; `ProtocoleBoite.rendre` la sérialise, clés triées.
    var objet: [String: Any] {
        ["debut_s": debutS, "fin_s": finS, "decalage_debut_min": decalageDebutMin,
         "changements": changements.map { ["epoque_s": $0.epoqueS, "decalage_min": $0.decalageMin] as [String: Any] }]
    }

    // MARK: Construction

    /// La table du fuseau `zone` pour un rendu à `rendu`.
    public static func construire(autourDe rendu: Date, zone: TimeZone) -> TableFuseau {
        let epoque = Int64(rendu.timeIntervalSince1970.rounded(.down))
        return construire(autourDe: epoque) { t in
            minutes(secondes: zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(t))))
        }
    }

    /// La table d'une source de décalages `decalageA(t)` (minutes), pour un rendu à `rendu` (secondes depuis 1970). Pure :
    /// l'essai la nourrit d'une source fabriquée. Soixante-quatre changements au plus : au-delà, la fenêtre se referme
    /// juste avant le soixante-cinquième (au-delà, l'hôte sert le décalage de la borne, jamais un changement inventé).
    public static func construire(autourDe rendu: Int64, decalageA source: (Int64) -> Int) -> TableFuseau {
        let debut = rendu - demiFenetreS
        var fin = rendu + demiFenetreS
        let decalageDebut = borne(source(debut))
        var courant = decalageDebut
        var changements: [Changement] = []
        var t = debut
        while t < fin {
            let suivant = min(t + pasS, fin)
            if borne(source(suivant)) == courant {
                t = suivant
                continue
            }
            // Un changement dans ]t, suivant] : sa seconde exacte. `t` porte `courant`, `suivant` un autre décalage.
            var sans = t, avec = suivant
            while avec - sans > 1 {
                let milieu = sans + (avec - sans) / 2
                if borne(source(milieu)) == courant { sans = milieu } else { avec = milieu }
            }
            if changements.count == changementsMax {
                fin = avec - 1
                break
            }
            courant = borne(source(avec))
            changements.append(Changement(epoqueS: avec, decalageMin: courant))
            // On reprend À l'instant du changement : deux changements dans le même pas ne se perdent pas.
            t = avec
        }
        return TableFuseau(debutS: debut, finS: fin, decalageDebutMin: decalageDebut, changements: changements)
    }

    /// Des secondes d'écart en minutes, à la minute près (les anciens écarts en secondes, d'avant 1900, sont arrondis).
    static func minutes(secondes: Int) -> Int {
        Int((Double(secondes) / 60).rounded(.toNearestOrAwayFromZero))
    }

    /// Un décalage ramené dans les bornes que l'hôte accepte : un fuseau réel n'en sort jamais ; une source folle ne doit
    /// pas faire refuser toute la table (aucun rendu n'aurait lieu).
    private static func borne(_ minutes: Int) -> Int {
        max(-decalageMaxMin, min(decalageMaxMin, minutes))
    }
}
