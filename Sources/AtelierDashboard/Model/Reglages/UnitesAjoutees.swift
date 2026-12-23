import Foundation

// MARK: - « Ajouter » : quelles unités facultatives la personne a ajoutées (PLAN §1.10, D-R10 ; pur, testé)
//
// Une unité PUBLIQUE qui n'est pas d'office (Maison) montre « Ajouter » dans sa fiche tant qu'elle n'est pas ajoutée, et ses
// réglages ensuite. Le mur le lit aussi (`UnitesDuMur`) : une unité retirée n'y est plus, sa pose est gardée et revient avec
// elle. Un Dashboard publié amorcera l'ensemble avec les unités d'office au premier lancement (V4).
//
// `nil` = rien n'a jamais été choisi = tout ce qui est livré compte comme ajouté : le Dashboard existant ne change pas d'un
// pouce. Dès qu'une personne retire une unité, l'ensemble devient explicite (toutes les facultatives sauf celle-là).

enum UnitesAjoutees {

    /// La clé des préférences : `SettingsStore` l'écrit, le mur (`ModeleDispositionMur.partage`) la lit au lancement.
    static let cle = "unitesAjoutees"

    /// Ajoute `id` ; sur `nil` (tout est déjà ajouté) l'ensemble reste `nil`.
    static func ajouter(_ id: String, a courant: Set<String>?) -> Set<String>? {
        guard var ensemble = courant else { return nil }
        ensemble.insert(id)
        return ensemble
    }

    /// Retire `id` ; sur `nil`, l'ensemble devient explicite : toutes les facultatives sauf celle-là.
    static func retirer(_ id: String, de courant: Set<String>?, facultatives: [String]) -> Set<String> {
        var ensemble = courant ?? Set(facultatives)
        ensemble.remove(id)
        return ensemble
    }

    /// Ce que le fichier de préférences lit : une liste de chaînes, ou rien. Tout autre type se relit comme « jamais choisi »
    /// (un fichier abîmé ne retire aucune unité en silence).
    static func lire(_ brut: Any?) -> Set<String>? {
        guard let liste = brut as? [String] else { return nil }
        return Set(liste)
    }
}
