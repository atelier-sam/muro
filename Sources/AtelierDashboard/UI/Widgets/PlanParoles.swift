import Foundation

/// Quand les paroles doivent se redessiner. Une fonction pure, testée.
///
/// Pourquoi (23/11, CPU à 19 % en musique, budget 6 %) : les paroles tournaient sous
/// `TimelineView(.animation(minimumInterval: 0.1))`. Le plafond ne bornait que le redessin du contenu ; le
/// calendrier `.animation` garde, lui, un lien d'affichage ouvert, et SwiftUI faisait une passe complète du
/// graphe et un envoi Core Animation à CHAQUE image de l'écran. Mesuré à l'Instruments SwiftUI : 2 359 passes
/// du filtre de l'horloge en 16,5 s (≈ 143/s), alors que la ligne active ne change que quelques fois par
/// minute.
///
/// Ici, l'écran ne bouge qu'aux instants où une ligne COMMENCE : on les calcule d'avance depuis la position
/// connue, et l'horloge ne se réveille qu'à ces dates-là (`TimelineView(.explicit)`). Un battement lent
/// (`relecture`) s'y ajoute : sans lui, un saut dans le morceau fait ailleurs (Spotify sur le téléphone) ne
/// recalerait les paroles qu'au prochain changement de ligne prévu, qui peut ne jamais venir.
enum PlanParoles {
    /// Marge après le début d'une ligne : l'horloge se réveille juste APRÈS, quand `index(at:)` la voit déjà
    /// (un réveil pile à l'instant, arrondi par le système, pourrait encore lire la ligne d'avant).
    static let marge: TimeInterval = 0.02
    /// Battement de recalage. 2 s : un saut de position se voit en 2 s au pire, pour 0,5 réveil par seconde.
    static let relecture: TimeInterval = 2
    /// Horizon du calendrier. Le corps de la vue est réévalué bien avant (l'état du lecteur est relu toutes
    /// les 3 s) ; l'horizon borne seulement la taille du tableau.
    static let horizon: TimeInterval = 60

    /// Les instants où les paroles doivent se redessiner, triés, à partir de `maintenant` où la position
    /// est `position` (secondes dans le morceau). Toujours au moins un battement : jamais un calendrier vide,
    /// qui figerait les paroles pour toujours.
    static func reveils(_ paroles: Lyrics, position: Double, maintenant: Date) -> [Date] {
        var dates: [Date] = []
        for ligne in paroles.lines where ligne.start > position {
            let dans = ligne.start - position + marge
            // `continue`, pas `break` : rien ne garantit que les lignes arrivent triées.
            if dans <= horizon { dates.append(maintenant.addingTimeInterval(dans)) }
        }
        var t = relecture
        while t <= horizon {
            dates.append(maintenant.addingTimeInterval(t))
            t += relecture
        }
        return dates.sorted()
    }
}
