import SwiftUI
import AppKit

// MARK: - Les icônes du rail (PLAN §1.10, D-R1)
//
// Les glyphes de la planche, tels que la personne les a validés : un SVG de 16 × 16, trait de 1,4, extrémités rondes. Les données
// (`d`, `circle`, `rect`) sont celles de la planche, recopiées une fois ici ; le dessin passe par `NSImage(data:)`, en image
// MODÈLE (`isTemplate`) : la couleur vient du texte qui l'entoure, donc du thème en service et de l'état de l'entrée (muet,
// ou accent sur l'entrée choisie). `currentColor` du SVG est remplacé par du noir, que l'image modèle remplace à son tour.

public enum IconeReglage: String, CaseIterable, Sendable {
    case general, apparence, disposition, plugins, connexions, notifications, avance, licence, aide
    case musique, services, raccourcis, autorisations, cookies
    /// Le lieu de la météo (P3) : une épingle, même trait que la planche.
    case meteo

    /// Le corps du SVG (sans l'enveloppe), `currentColor` pour la teinte.
    var corps: String {
        switch self {
        case .general:
            return #"<circle cx="8" cy="8" r="2.4" fill="none" stroke="currentColor" stroke-width="1.4"/><path d="M8 1.5v2M8 12.5v2M1.5 8h2M12.5 8h2M3.4 3.4l1.4 1.4M11.2 11.2l1.4 1.4M3.4 12.6l1.4-1.4M11.2 4.8l1.4-1.4" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>"#
        case .apparence:
            return #"<path d="M8 1.8a6.2 6.2 0 1 0 0 12.4c1 0 1.4-.6 1.1-1.4-.4-1 .2-1.9 1.3-1.9h1.4a2.4 2.4 0 0 0 2.4-2.4A6.6 6.6 0 0 0 8 1.8Z" fill="none" stroke="currentColor" stroke-width="1.4"/><circle cx="5" cy="7" r="1" fill="currentColor"/><circle cx="8" cy="5" r="1" fill="currentColor"/><circle cx="11" cy="7" r="1" fill="currentColor"/>"#
        case .disposition:
            return #"<rect x="1.8" y="1.8" width="7.4" height="12.4" rx="2" fill="none" stroke="currentColor" stroke-width="1.4"/><rect x="10.8" y="1.8" width="3.4" height="5.4" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.4"/><rect x="10.8" y="8.8" width="3.4" height="5.4" rx="1.4" fill="none" stroke="currentColor" stroke-width="1.4"/>"#
        case .plugins:
            return #"<path d="M6 2v3M10 2v3M4 5h8v3a4 4 0 0 1-8 0V5ZM8 12v2.5" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>"#
        case .connexions:
            return #"<path d="M6.6 9.4l2.8-2.8M7 4.6l1.4-1.4a2.8 2.8 0 0 1 4 4L11 8.6M9 11.4l-1.4 1.4a2.8 2.8 0 0 1-4-4L5 7.4" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>"#
        case .notifications:
            return #"<path d="M4 11V7.2a4 4 0 0 1 8 0V11l1.2 1.4H2.8L4 11ZM6.6 14a1.6 1.6 0 0 0 2.8 0" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/>"#
        case .avance:
            return #"<path d="M3 4h6M12 4h1M3 8h1M7 8h6M3 12h6M12 12h1" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><circle cx="10.5" cy="4" r="1.5" fill="none" stroke="currentColor" stroke-width="1.4"/><circle cx="5.5" cy="8" r="1.5" fill="none" stroke="currentColor" stroke-width="1.4"/><circle cx="10.5" cy="12" r="1.5" fill="none" stroke="currentColor" stroke-width="1.4"/>"#
        case .licence:
            return #"<circle cx="5.2" cy="10.8" r="3.2" fill="none" stroke="currentColor" stroke-width="1.4"/><path d="M7.5 8.5 13.4 2.6M11 5l2 2" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/>"#
        case .aide:
            return #"<circle cx="8" cy="8" r="6.2" fill="none" stroke="currentColor" stroke-width="1.4"/><path d="M6.2 6.2a1.8 1.8 0 1 1 2.7 1.6c-.6.3-.9.7-.9 1.4" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><circle cx="8" cy="11.3" r=".9" fill="currentColor"/>"#
        case .musique:
            return #"<path d="M6 12.2V3l7-1.2v9" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><circle cx="4.2" cy="12.2" r="1.8" fill="none" stroke="currentColor" stroke-width="1.4"/><circle cx="11.2" cy="10.8" r="1.8" fill="none" stroke="currentColor" stroke-width="1.4"/>"#
        case .services:
            return #"<rect x="2" y="2.5" width="12" height="4.5" rx="1.5" fill="none" stroke="currentColor" stroke-width="1.4"/><rect x="2" y="9" width="12" height="4.5" rx="1.5" fill="none" stroke="currentColor" stroke-width="1.4"/><circle cx="4.8" cy="4.75" r=".9" fill="currentColor"/><circle cx="4.8" cy="11.25" r=".9" fill="currentColor"/>"#
        case .raccourcis:
            return #"<path d="M9.2 1.8 3.6 9h4l-1 5.2L12.4 7H8.4l.8-5.2Z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/>"#
        case .autorisations:
            return #"<path d="M8 1.8 13 3.6v4c0 3-2.2 5.2-5 6.6-2.8-1.4-5-3.6-5-6.6v-4L8 1.8Z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><path d="m5.8 8 1.6 1.6 3-3" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/>"#
        case .cookies:
            return #"<path d="M13.8 8.6A5.9 5.9 0 1 1 7.4 2.2a2.3 2.3 0 0 0 3 2.6 2.3 2.3 0 0 0 3.4 3.8Z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><circle cx="6" cy="7" r=".9" fill="currentColor"/><circle cx="9" cy="10.5" r=".9" fill="currentColor"/><circle cx="5.8" cy="10.8" r=".9" fill="currentColor"/>"#
        case .meteo:
            return #"<path d="M8 14.2s4.6-4.1 4.6-7.6a4.6 4.6 0 0 0-9.2 0c0 3.5 4.6 7.6 4.6 7.6Z" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><circle cx="8" cy="6.6" r="1.7" fill="none" stroke="currentColor" stroke-width="1.4"/>"#
        }
    }

    /// Le document SVG complet, en noir (l'image modèle le remplace par la teinte demandée).
    var svg: String {
        let noir = corps.replacingOccurrences(of: "currentColor", with: "#000000")
        return #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" width="16" height="16">"# + noir + "</svg>"
    }

    /// L'image modèle de 16 × 16, ou `nil` si le système ne sait pas lire le SVG (alors l'entrée n'a pas d'icône, jamais un plantage).
    @MainActor var image: NSImage? {
        if let c = Self.cache[self] { return c }
        guard let data = svg.data(using: .utf8), let img = NSImage(data: data) else { return nil }
        img.size = NSSize(width: 16, height: 16)
        img.isTemplate = true
        Self.cache[self] = img
        return img
    }

    @MainActor private static var cache: [IconeReglage: NSImage] = [:]
}

/// L'icône d'une entrée, teintée par la couleur de premier plan.
struct IconeReglageVue: View {
    let icone: IconeReglage
    var body: some View {
        Group {
            if let image = icone.image {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
