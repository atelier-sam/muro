import Foundation
import MonitorEngine

// MARK: - Quelle unité du registre des versions est ce widget natif (PLAN §1.9, D-V2)
//
// `WidgetKind` vit dans l'app (il n'est pas visible de `MonitorEngine`, qui porte le registre des versions). Le pont est
// la déclaration de l'unité elle-même (`ModuleUnite.idUnite`, P1) : une unité ne s'enregistre pas sans dire quelle
// version elle porte (exigence sans défaut du protocole). `VersionsWidgetsTests` vérifie que chaque unité du registre des
// versions est soit un widget enregistré, soit une unité hors du mur qu'il nomme, et que le nom du registre est celui que
// le mur affiche.

enum VersionsWidgets {

    /// L'identifiant (dans `RegistreVersionsNatives`) de l'unité que dessine ce widget ; son propre identifiant pour un
    /// widget qu'aucune unité enregistrée ne porte (le registre des versions ne le connaîtra pas : aucun numéro inventé).
    static func idUnite(_ kind: WidgetKind) -> String { RegistreModules.module(kind)?.idUnite ?? kind.rawValue }

    /// L'unité du registre, ou nil si le registre est illisible (la garde le dit ; l'écran n'invente pas un numéro).
    static func unite(_ kind: WidgetKind) -> UniteNative? { RegistreVersionsNatives.unite(id: idUnite(kind)) }

    /// La version à montrer à côté d'un widget natif (« 1.0.0 »), nil si elle est inconnue.
    static func version(_ kind: WidgetKind) -> String? { unite(kind)?.version.texte }
}
