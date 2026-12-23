import SwiftUI
import os
import MonitorEngine

// Le thème que le mur peint : UN seul, pour tout le processus (`Palette.day`, `Palette.night` et `Typo` le lisent).
//
// POURQUOI UN ÉTAT GLOBAL et non un passage par l'environnement SwiftUI : ~40 fichiers lisent `Palette.day/.night` et
// `Typo.*`, y compris des couches AppKit/Core Animation (`MorphInstantane`) qui ne voient pas l'environnement. Les passer
// toutes à un paramètre était une réécriture du Dashboard pour un réglage qui change une fois par mois. L'état est donc
// global mais ÉTROIT : un seul écrivain (`activer`, appelé par `SettingsStore`), des lectures sous verrou, des palettes
// construites UNE fois à l'activation (jamais à chaque lecture d'un `body`).
//
// Un thème ne s'active que s'il a PASSÉ `ThemeJetons.lire` (couleurs, polices embarquées, contrastes) : `activer` ne
// reçoit pas d'octets, il reçoit un thème déjà vérifié. L'Atelier est l'état initial et le repli de tout.

enum ThemeActif {
    /// Ce qui est actif, d'un bloc : jamais un thème d'un côté et les palettes d'un autre.
    struct Etat: Sendable {
        let theme: ThemeJetons
        let clair: Palette
        let sombre: Palette

        init(_ theme: ThemeJetons) {
            self.theme = theme
            clair = Palette(theme, .clair)
            sombre = Palette(theme, .sombre)
        }
    }

    private static let etat = OSAllocatedUnfairLock(initialState: Etat(.atelier))

    static var theme: ThemeJetons { etat.withLock { $0.theme } }
    static var clair: Palette { etat.withLock { $0.clair } }
    static var sombre: Palette { etat.withLock { $0.sombre } }
    /// La famille des titres et celle du corps, lues par `Typo`.
    static var titres: String { etat.withLock { $0.theme.titres } }
    static var corps: String { etat.withLock { $0.theme.corps } }

    /// Met un thème (déjà lu et vérifié) en service. Les palettes sont construites avant de prendre le verrou.
    static func activer(_ theme: ThemeJetons) {
        let neuf = Etat(theme)
        etat.withLock { $0 = neuf }
    }

    /// Retour à l'Atelier.
    static func reinitialiser() { activer(.atelier) }
}
