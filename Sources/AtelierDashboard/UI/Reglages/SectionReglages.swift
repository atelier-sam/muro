import Foundation
import MonitorEngine

// MARK: - Les sections de la fenêtre de Réglages (pur, testé ; PLAN §1.10, D-R4)
//
// UNE fenêtre, SEPT entrées, trois groupes (la planche de référence) :
//
//   Le mur             Général · Disposition · Thèmes
//   Ce qui le nourrit  Plugins · Connexions
//   Le Mac             Notifications · Avancé
//
// Avant la refonte il y en avait treize, à plat. Musique, Services, Raccourcis, Cookies et Autorisations sont devenus les
// réglages de LEUR plugin (`SousPageReglages`, ouverts depuis sa fiche) ; Versions est dans chaque fiche ; Widgets s'appelle
// Disposition et Apparence, Thèmes. Un lien direct d'avant (le voyant des cookies, le bouton Services du popover) passe par
// `CibleReglages` : il ouvre la fiche concernée, pas une page qui n'existe plus.
//
// Le slug (`rawValue`) est stable : une ouverture directe s'y fie.

enum SectionReglages: String, CaseIterable, Identifiable, Hashable, Sendable {
    case general
    case disposition
    case themes
    case plugins
    case connexions
    case notifications
    case avance

    var id: String { rawValue }

    var titre: String {
        switch self {
        case .general: L("Général")
        case .disposition: L("Disposition")
        case .themes: L("Thèmes")
        case .plugins: L("Plugins")
        case .connexions: L("Connexions")
        case .notifications: L("Notifications")
        case .avance: L("Avancé")
        }
    }

    var icone: IconeReglage {
        switch self {
        case .general: .general
        case .disposition: .disposition
        case .themes: .apparence
        case .plugins: .plugins
        case .connexions: .connexions
        case .notifications: .notifications
        case .avance: .avance
        }
    }

    /// La phrase sous le titre de la page (la planche, mot pour mot quand elle l'a dessinée), aussi lue par VoiceOver.
    var resume: String {
        switch self {
        case .general: L("Le mur, son écran et ses habitudes.")
        case .disposition: L("Ce que montre le mur, et où.")
        case .themes: L("Les couleurs du mur, en clair et en sombre.")
        case .plugins: L("Ce qui nourrit le mur : livré avec l'app, ou ajouté par toi.")
        case .connexions: L("Un compte se connecte une fois, et tous les plugins qui en ont besoin s'en servent. Les secrets restent dans le trousseau du Mac.")
        case .notifications: L("Ce qui te prévient quand un service tombe : sur ce Mac et sur Telegram.")
        case .avance: L("Ce qui tourne en coulisse.")
        }
    }

    /// Les trois groupes du rail, dans l'ordre de la planche.
    static let groupes: [(titre: String, sections: [SectionReglages])] = [
        (L("Le mur"), [.general, .disposition, .themes]),
        (L("Ce qui le nourrit"), [.plugins, .connexions]),
        (L("Le Mac"), [.notifications, .avance]),
    ]
}

/// OÙ ouvrir la fenêtre : une section, et dans Plugins la fiche choisie et la page de réglages d'un plugin. Les appelants
/// d'avant la refonte (`.cookies`, `.services`) ont ici leur équivalent, sans que la section disparue ne revive.
/// `package` depuis P2c : le voyant d'une unité d'un module séparé (les cookies) ouvre les Réglages sur SA page.
public struct CibleReglages: Equatable, Sendable {
    var section: SectionReglages
    /// L'identifiant de la fiche (`natif:services`, `plugin:lampe`) : Plugins, ou Thèmes pour un thème (`theme:Nom`).
    var fiche: String?
    /// La page de réglages d'un plugin ouverte par-dessus sa fiche.
    var sousPage: SousPageReglages?

    init(_ section: SectionReglages, fiche: String? = nil, sousPage: SousPageReglages? = nil) {
        self.section = section; self.fiche = fiche; self.sousPage = sousPage
    }

    public static let general = CibleReglages(.general)

    /// Ouvre la page de réglages d'un plugin : sa fiche dessous, la page dessus. (Les liens directs d'avant la refonte, `.cookies`
    /// et `.services`, sont dans `DeclarationsUnites.swift` : seul ce fichier-là nomme les unités.)
    public static func page(_ p: SousPageReglages) -> CibleReglages {
        CibleReglages(.plugins, fiche: p.idFiche, sousPage: p)
    }
}
