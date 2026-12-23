import Foundation

// MARK: - Les pictogrammes qu'on peut donner à un raccourci
//
// Une liste FERMÉE de symboles SF, choisie pour ce qu'un tableau de bord d'atelier ouvre : une adresse, une
// page, un outil. Fermée parce qu'un nom de symbole libre, mal écrit, dessinerait un trou sur le mur ; la
// liste est vérifiée contre le système (`CatalogueIconesTests`) à chaque lancement des tests.

enum CatalogueIcones {
    static let symboles: [String] = [
        "link", "globe", "safari", "envelope", "phone", "message", "bubble.left.and.bubble.right",
        "calendar", "clock", "bell", "map", "location", "house", "building.2", "cart",
        "creditcard", "eurosign.circle", "chart.bar", "chart.line.uptrend.xyaxis", "doc.text", "folder", "tray.full",
        "key.fill", "lock", "shield", "person", "person.2", "gearshape", "wrench.and.screwdriver", "hammer",
        "terminal", "externaldrive", "server.rack", "network", "wifi", "bolt", "cpu", "printer",
        "camera", "photo", "music.note", "play.rectangle", "book", "bookmark", "star", "heart",
    ]

    /// Un nom hors liste (écrit à la main dans le JSON) reste affiché tel quel ; seul le CHOIX est fermé.
    static func estProposee(_ nom: String) -> Bool { symboles.contains(nom) }
}
