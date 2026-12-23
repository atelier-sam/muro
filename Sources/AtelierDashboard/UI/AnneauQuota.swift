import Foundation

public struct FenetreQuota: Sendable {
    public let nom: String
    public let pct: Double?

    public init(nom: String, pct: Double?) {
        self.nom = nom
        self.pct = pct
    }
}

public enum ClasseFenetre: Sendable {
    case court, longue, mois, autre

    init(duree: TimeInterval?) {
        guard let duree else { self = .autre; return }
        if duree <= 86_400 { self = .court }
        else if duree <= 10 * 86_400 { self = .longue }
        else { self = .mois }
    }
}

public struct AnneauQuotaPlan: Sendable {
    public struct Piste: Sendable {
        public let classe: ClasseFenetre
        public let fraction: Double
        public let rang: Int
    }

    public let pistes: [Piste]
    public let centre: String
    public let alerte: Bool
    let descriptionFenetres: String

    public static func duree(de nom: String) -> TimeInterval? {
        let texte = nom.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch texte {
        case "jour": return 86_400
        case "semaine": return 7 * 86_400
        case "mois": return 30 * 86_400
        default: break
        }
        // Une étiquette composite ne doit pas prendre la couleur de sa première durée.
        guard let match = texte.wholeMatch(of: /([0-9]+)\s*(heures?|h|jours?|j|semaines?|sem|mois)/),
              let nombre = Int(match.1), nombre > 0 else { return nil }
        let heures: Double
        switch match.2 {
        case "h", "heure", "heures": heures = 1
        case "j", "jour", "jours": heures = 24
        case "sem", "semaine", "semaines": heures = 7 * 24
        case "mois": heures = 30 * 24
        default: return nil
        }
        return Double(nombre) * heures * 3600
    }

    public init(fenetres: [FenetreQuota]) {
        let mesures = fenetres.compactMap { fenetre -> (nom: String, pct: Double, duree: TimeInterval?)? in
            guard let pct = fenetre.pct, pct.isFinite else { return nil }
            return (fenetre.nom, pct, Self.duree(de: fenetre.nom))
        }
        // Une quatrième fenêtre peut épuiser le forfait même sans piste visible.
        let maximum = mesures.map(\.pct).max()
        centre = maximum.map { String(Int(min(100, max(0, $0)).rounded())) } ?? "–"
        alerte = (maximum ?? 0) >= 90
        descriptionFenetres = mesures.isEmpty ? L("sans relevé") : mesures.map {
            "\($0.nom) \($0.pct.formatted(.number.locale(Traduction.locale))) %"
        }.joined(separator: ", ")
        pistes = mesures.sorted { ($0.duree ?? .infinity) < ($1.duree ?? .infinity) }
            .prefix(3).enumerated().map { rang, mesure in
                Piste(classe: ClasseFenetre(duree: mesure.duree),
                      fraction: mesure.pct > 0 ? min(1, max(0.02, mesure.pct / 100)) : 0,
                      rang: rang)
            }
    }

    public static func trait(taille: CGFloat) -> CGFloat { max(4, taille * 0.1) }

    public static func rayon(rang: Int, taille: CGFloat) -> CGFloat {
        let largeur = trait(taille: taille)
        return taille / 2 - largeur / 2 - CGFloat(rang) * (largeur + 1.5) - 1
    }
}

import SwiftUI
import MonitorEngine

public struct CouleursFenetres {
    public let court, longue, mois, autre: Color

    public init(court: Color, longue: Color, mois: Color, autre: Color) {
        self.court = court
        self.longue = longue
        self.mois = mois
        self.autre = autre
    }

    public init(palette: Palette) {
        // La palette n'a pas de bleu. Il identifie la durée courte, quel que soit le fournisseur.
        self.init(court: Color(hex: palette.estClair ? "#1F87C4" : "#3FA7E0"),
                  longue: palette.accent, mois: palette.moss, autre: palette.textMuted)
    }

    subscript(classe: ClasseFenetre) -> Color {
        switch classe {
        case .court: court
        case .longue: longue
        case .mois: mois
        case .autre: autre
        }
    }
}

public struct AnneauQuota: View {
    private let plan: AnneauQuotaPlan
    private let taille: CGFloat
    private let libelle: String
    private let palette: Palette
    private let couleurs: CouleursFenetres

    public init(fenetres: [FenetreQuota], taille: CGFloat, libelle: String, palette: Palette,
                 couleurs: CouleursFenetres? = nil) {
        plan = AnneauQuotaPlan(fenetres: fenetres)
        self.taille = taille
        self.libelle = libelle
        self.palette = palette
        self.couleurs = couleurs ?? CouleursFenetres(palette: palette)
    }

    public var body: some View {
        let vide = plan.pistes.isEmpty
        let largeur = AnneauQuotaPlan.trait(taille: taille)
        ZStack {
            ForEach(0..<max(1, plan.pistes.count), id: \.self) { rang in
                let diametre = max(0, 2 * AnneauQuotaPlan.rayon(rang: rang, taille: taille))
                ZStack {
                    Circle().stroke(palette.trait, lineWidth: largeur)
                    if !vide, plan.pistes[rang].fraction > 0 {
                        let piste = plan.pistes[rang]
                        Circle().trim(from: 0, to: piste.fraction)
                            .stroke(couleurs[piste.classe], style: StrokeStyle(lineWidth: largeur, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: diametre, height: diametre)
            }
            Text(plan.centre)
                .font(Typo.sans(taille * (plan.pistes.count >= 2 ? 0.29 : 0.32), weight: .bold))
                .monospacedDigit()
                .foregroundStyle(vide ? palette.textDim : (plan.alerte ? palette.danger : palette.text))
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .frame(width: max(0, 2 * AnneauQuotaPlan.rayon(rang: plan.pistes.last?.rang ?? 0, taille: taille) - largeur))
        }
        .frame(width: taille, height: taille)
        .opacity(vide ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(libelle) : \(plan.descriptionFenetres)"))
    }
}
