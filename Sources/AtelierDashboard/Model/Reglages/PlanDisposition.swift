import Foundation
import MonitorEngine

// MARK: - La page Disposition : les phrases qui ne dépendent que des données (PLAN §1.10, D-R9)
//
// Pur et testé : ce qu'un onglet ou le titre d'une tuile dit ne se décide pas dans la vue. Les GESTES (forme, place, page) restent
// ceux d'`EditionMur`, la seule source ; ce plan ne décide d'aucun geste, il nomme.

enum PlanDisposition {

    /// L'intitulé d'un onglet de page. Le compte n'est dit que pour « Hors du mur » (la planche : « Hors du mur (2) ») : une page
    /// du mur se voit en l'ouvrant, ce qui est rangé hors du mur ne se voit nulle part ailleurs.
    static func titreOnglet(_ page: PageMur, nombre: Int) -> String {
        guard page == .masque, nombre > 0 else { return page.libelle }
        return "\(page.libelle) (\(nombre))"
    }

    /// La source et la version sous le titre de la tuile choisie (« Plugin officiel, version 1.1.0 »). Une unité de l'atelier le dit
    /// (« Plugin de l'atelier ») : la même règle que la liste des plugins, qui range l'atelier à part. `nil` quand la version est
    /// inconnue : l'écran n'invente pas un numéro.
    static func sourceNative(portee: PorteeUnite, version: String?) -> String? {
        guard let version, !version.isEmpty else { return nil }
        return portee == .atelier ? L("Plugin de l'atelier, version \(version)") : L("Plugin officiel, version \(version)")
    }

    /// Une case de la grille (colonne, ligne), à partir de 0.
    struct Case: Hashable, Sendable {
        let colonne: Int
        let ligne: Int
    }

    /// Les cases qu'aucune tuile ne couvre : la page vide du mur se voit, ses cases libres se dessinent en pointillé (la planche
    /// montre les cases libres). Une tuile couvre toutes les cases de sa forme, à partir de sa case d'origine ; une tuile qui
    /// déborde de la grille (jamais écrite par `EditionMur`, mais un fichier se lit) ne fait pas planter le calcul.
    static func casesLibres(_ placements: [Placement], geometrie: GeometrieGrille = .mur) -> [Case] {
        var prises = Set<Case>()
        for pl in placements {
            for dl in 0..<pl.forme.cases.lignes {
                for dc in 0..<pl.forme.cases.colonnes { prises.insert(Case(colonne: pl.colonne + dc, ligne: pl.ligne + dl)) }
            }
        }
        var libres: [Case] = []
        for l in 0..<geometrie.lignes {
            for c in 0..<geometrie.colonnes where !prises.contains(Case(colonne: c, ligne: l)) { libres.append(Case(colonne: c, ligne: l)) }
        }
        return libres
    }

    /// Même phrase pour un plugin du dossier : c'est la personne qui l'a ajouté.
    static func sourcePlugin(version: String?) -> String? {
        guard let version, !version.isEmpty else { return nil }
        return L("Plugin ajouté par toi, version \(TextePlugin.assainir(version, max: 64))")
    }
}
