import CoreGraphics
import MonitorEngine

/// Les six formes qu'un widget peut prendre sur le mur : un CONTRAT PUBLIC (BRIEF 2026-11-09, D5).
/// Un widget, natif ou plugin, déclare celles qu'il sait remplir ; la PERSONNE choisit celle qu'il prend et la case
/// où il se pose (`DispositionMur`, R2) : ni score ni moteur qui classe. Seules les alertes déplacent
/// (`Alertes`).
///
/// Elles se comptent en cases d'une grille de 5 colonnes sur 2 lignes (`GeometrieGrille`) : la zone de
/// contenu du mur (912 × 364 pt) en est remplie exactement, sans reste.
///
/// | forme    | cases | taille (pt)  | aujourd'hui                                              |
/// |----------|-------|--------------|----------------------------------------------------------|
/// | `small`  | 1 × 1 | 170 × 174    | caisse, rendez-vous, services, agents (`FormesCompactes`) |
/// | `medium` | 2 × 1 | 355 × 174    | les tuiles (caisse, rendez-vous, services, agents), la musique déplacée |
/// | `wide`   | 3 × 1 | 541 × 174    | la musique en bandeau                                    |
/// | `tall`   | 2 × 2 | 355 × 364    | (aucun natif)                                            |
/// | `large`  | 3 × 2 | 541 × 364    | le héros : la musique, ou ce qu'une alerte y place       |
/// | `full`   | 5 × 2 | 912 × 364    | (aucun natif)                                            |
/// | `colonne`| 1 × 2 | 170 × 364    | rendez-vous, caisse, services, agents (mur par priorité)  |
///
/// `colonne` (14/12, BRIEF « mur par priorité » §2) : sans elle, la grille de 5 colonnes garde un trou dès qu'il reste une
/// colonne seule (la musique 3 × 2 et une carte 1 × 1 laissent toujours une case vide). Elle est À L'HÔTE seulement : le
/// contrat des plugins (`ContratPlugin.FormeTuile`) ne la connaît pas, `FormesPlugin` ne la produit donc jamais. Ajoutée EN
/// DERNIER : l'ordre des six autres (et des fichiers écrits) ne change pas.
public enum Forme: String, Codable, Sendable, CaseIterable {
    case small, medium, wide, tall, large, full, colonne

    /// Cases occupées, en colonnes puis en lignes.
    var cases: (colonnes: Int, lignes: Int) {
        switch self {
        case .small:  return (1, 1)
        case .medium: return (2, 1)
        case .wide:   return (3, 1)
        case .tall:   return (2, 2)
        case .large:  return (3, 2)
        case .full:   return (5, 2)
        case .colonne: return (1, 2)
        }
    }

    /// Nombre de cases : la plus grande forme d'abord quand un ordre est nécessaire (`Grille.bandes`, éditeur).
    var aire: Int { cases.colonnes * cases.lignes }

    /// Rendu HÉROS (la carte REMPLIT sa case, contenu détaillé) pour `large` et `full` ; rendu RAIL (la
    /// carte garde sa hauteur NATURELLE, alignée en haut) pour les autres. Un widget écrit par forme (la petite
    /// forme et le bandeau de la musique, `FormesCompactes`) a un rendu PROPRE et remplit sa case.
    public var rendHeros: Bool { self == .large || self == .full }

    /// La marge intérieure d'une tuile de cette forme, native OU plugin : une seule règle, pour que deux tuiles d'une
    /// même colonne alignent leurs textes. La carte d'un plugin prenait 14 pt partout : sous une tuile native à 18,
    /// « CAISSE SQUARE » débordait de 4 pt à gauche de « PROCHAINS RDV » (captures V3, 25/11). La petite forme garde 12
    /// (145 pt de large pour le texte), le bandeau et le héros 16, les autres 18 (la `card` des natifs).
    var margeTuile: CGFloat {
        switch self {
        case .small, .colonne: 12   // la colonne a la largeur de la petite case : même marge, même texte
        case .wide: 16
        case .medium, .tall, .large, .full: rendHeros ? 16 : 18
        }
    }

    /// Taille de la forme sur une grille donnée.
    func taille(grille: GeometrieGrille = .mur) -> CGSize {
        grille.taille(colonnes: cases.colonnes, lignes: cases.lignes)
    }
}

extension Forme {
    /// Le nom que la personne lit (Réglages). `wide` est un bandeau ; `large` est la grande case du héros.
    var libelle: String {
        switch self {
        case .small: L("Petite")
        case .medium: L("Moyenne")
        case .wide: L("Bandeau")
        case .tall: L("Haute")
        case .large: L("Large")
        case .full: L("Plein mur")
        case .colonne: L("Colonne")
        }
    }

    /// Le nom avec ses cases : « Large (3 × 2) ».
    var libelleAvecCases: String { "\(libelle) (\(cases.colonnes) × \(cases.lignes))" }
}
