import Foundation
import MonitorEngine

// MARK: - Une unité facultative RETIRÉE n'est plus sur le mur (pur, testé)
//
// Réglages > Plugins propose « Retirer » sur toute unité qui n'est pas d'office (`PlanPlugins.estAjoutee`, `SettingsStore.unitesAjoutees`).
// Ce geste était enregistré mais le mur ne le lisait pas (30/11 : « la plupart des options dans les réglages ne fonctionnent pas »).
// Ce fichier est la seule règle qui relie le geste au mur ; trois décisions :
//
//  1. QUELLES unités sont retirées : `retirees` (`nil` = jamais choisi = tout est ajouté, le Dashboard existant ne change pas d'un pouce).
//  2. QUELS widgets natifs elles emportent : le lien est celui du registre des versions, `VersionsWidgets.idUnite` (un `switch` exhaustif :
//     un widget neuf ne compile pas sans dire de quelle unité il est). Aucune liste d'identifiants recopiée ici.
//  3. QUELS plugins du dossier relèvent de Maison : ceux dont la dernière réponse valable décrit des commandes riches, la page que
//     `ModulePlugin` dessine avec `MaisonVue`. Maison n'est pas un `WidgetKind` : c'est le rendu d'un plugin, pas une tuile à elle.
//
// Retirer ne PERD RIEN : la pose reste dans le fichier (`ModeleDispositionMur.posesReservees`), « Ajouter » la ramène à sa place.

enum UnitesDuMur {

    /// L'unité du registre qui dessine les plugins à commandes riches (`ModulePlugin`). Un seul endroit la nomme.
    static let idUnitePagesDePlugin = "maison"

    /// Les identifiants des unités du registre que la personne a retirées. Une unité d'office n'est jamais retirée ; `ajoutees == nil`
    /// (jamais choisi) ne retire rien.
    static func retirees(unites: [UniteNative], ajoutees: Set<String>?) -> Set<String> {
        Set(unites.filter { !PlanPlugins.estAjoutee($0, ajoutees) }.map(\.id))
    }

    /// Idem, sur le registre livré (`RegistreVersionsNatives.unites`) : ce que le mur et sa vue lisent.
    static func retirees(ajoutees: Set<String>?) -> Set<String> {
        retirees(unites: RegistreUnites.versionsDuProduit, ajoutees: ajoutees)
    }

    /// Cette place est-elle celle d'un widget natif dont l'unité est retirée ?
    static func estRetire(_ ref: WidgetRef, retirees: Set<String>) -> Bool {
        guard case .natif(let kind) = ref else { return false }
        return retirees.contains(VersionsWidgets.idUnite(kind))
    }

    /// Les formes que les natifs déclarent, sans celles des unités retirées : ce que le mur peut encore poser.
    static func servies(_ natifs: FormesDeclarees, retirees: Set<String>) -> FormesDeclarees {
        retirees.isEmpty ? natifs : natifs.filter { !estRetire($0.key, retirees: retirees) }
    }

    /// Maison est-elle retirée ? (Alors les plugins qui la dessinent quittent le mur.)
    static func maisonRetiree(_ retirees: Set<String>) -> Bool { retirees.contains(idUnitePagesDePlugin) }
}

extension EntreePlugin {
    /// Cet exemplaire est-il une page Maison (lampes, volets, scènes…) ? Sa dernière réponse VALABLE décrit des commandes riches.
    /// La réponse gardée (même périmée) et non la fraîche : un plugin muet un instant ne change pas d'unité, donc ne fait pas
    /// clignoter le mur. Avant la toute première lecture après le lancement on ne le sait pas encore : il est alors traité comme
    /// une carte ordinaire, jusqu'à sa première réponse.
    var estPageMaison: Bool { lecture.reponse?.commandesRiches.isEmpty == false }
}

extension ModelePlugins {
    /// `declarations`, sans les pages Maison quand l'unité Maison est retirée.
    func declarations(maisonAjoutee: Bool) -> FormesDeclarees {
        Dictionary(entrees.filter { estDeclarable($0) && (maisonAjoutee || !$0.estPageMaison) }.map { ($0.ref, $0.formes) },
                   uniquingKeysWith: { premier, _ in premier })
    }
}
