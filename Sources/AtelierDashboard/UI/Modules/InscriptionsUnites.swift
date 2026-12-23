// InscriptionsUnites.swift
//
// Comment le cœur apprend QUELLES unités il porte (P2a, décision « unités en modules » du 30/11) : c'est l'EXÉCUTABLE qui
// les choisit (`Sources/AtelierDashboardApp/ModulesEnregistres.swift`, liste explicite, liaison statique), et non plus le cœur.
// Le cœur ne tient aucune liste : il lit celle du produit qui l'a lié.
//
// Le branchement : le cœur déclare `ListeDesUnites` et un type vide `ProduitDashboard` ; l'exécutable ajoute la conformité
// (`extension ProduitDashboard: ListeDesUnites`). Le cœur la trouve par un transtypage ordinaire de métatype, une fois,
// au premier accès au registre. Ce n'est PAS un chargement dynamique : la conformité est dans le même binaire, liée
// statiquement ; les épreuves l'ont parce qu'elles lient l'exécutable (`Package.swift`).
//
// Alternatives écartées :
//  - un appel explicite `RegistreUnites.enregistrer(…)` dans `main` : chaque épreuve qui touche au registre (le mur par
//    défaut, la grille, les captures, les Réglages, plus d'une centaine) devrait le refaire, et un oubli donnerait un mur
//    vide à l'exécution ; Swift Testing n'a pas de préparation globale.
//  - `@_silgen_name` (une fonction déclarée ici, définie par l'exécutable) : la même liaison, mais par un attribut
//    souligné et une ABI Swift écrite à la main.
//  - l'exécutable qui nomme directement les types des unités encore résidentes (par exemple le constructeur de la caisse) : chacun devrait passer
//    `package` avec TOUS ses témoins de protocole (une vingtaine de membres par unité), la moitié du cœur.
// Ce qui reste à l'exécution : un produit qui oublie la conformité s'arrête au premier accès, avec la phrase qui le dit
// (jamais un mur vide en silence).

/// Une unité que le produit lie, telle que l'exécutable la nomme (`.caisse`, `.echo`). Le contenu reste interne au cœur.
public struct InscriptionUnite: Sendable {
    let unite: any UniteDashboard
    /// Non nil quand l'unité a une tuile du mur (`ModuleUnite`) : elle entre aussi dans `RegistreModules`.
    let module: (any ModuleUnite)?

    /// `package` : un module séparé inscrit son unité par là (par exemple `.init(UnitePrivee())`).
    public init(_ unite: any UniteDashboard) {
        self.unite = unite
        // Une unité à tuile est TOUJOURS au registre du mur : on ne laisse pas l'appelant l'oublier.
        self.module = unite as? any ModuleUnite
    }
}

/// Ce que l'exécutable fournit : les unités qu'il lie, dans l'ordre du registre (l'ordre de l'ancienne énumération
/// `WidgetKind` pour celles du mur : les captures en dépendent).
public protocol ListeDesUnites {
    static var unites: [InscriptionUnite] { get }
}

/// Le type que l'exécutable étend de `ListeDesUnites`. Vide : il ne sert qu'à porter la conformité.
public enum ProduitDashboard {
    /// La liste du produit, lue une fois.
    static let inscriptions: [InscriptionUnite] = {
        guard let liste = (ProduitDashboard.self as Any.Type) as? any ListeDesUnites.Type else {
            preconditionFailure("Aucune liste d'unités : l'exécutable doit déclarer `extension ProduitDashboard: ListeDesUnites` "
                                + "(Sources/AtelierDashboardApp/ModulesEnregistres.swift), et une épreuve lier l'exécutable.")
        }
        return liste.unites
    }()
}

// MARK: - Les unités encore résidentes du cœur
//
// Elles vivent dans la bibliothèque `AtelierDashboard` jusqu'à leur propre cible (P2c et suivantes) ; chacune quitte cette
// liste avec ses fichiers, et sa ligne part avec elle dans son module (comme `.echo`, P2b ; `.caisse`, `.rdvSquare`, `.cookies`, P2c ;
// `.agents`, `.projets`, `.reprise`, P2d, dans le module privé des sessions ; la page du serveur et sa carte, P2e, dans
// le module privé du serveur ; la dernière unité privée encore ici en est partie au lot L6 de la publication).
// Il ne reste que des unités publiques.
extension InscriptionUnite {
    public static var musique: Self { .init(ModuleMusique()) }
    public static var services: Self { .init(ModuleServices()) }
    public static var rdv: Self { .init(ModuleRdv()) }
    public static var meteo: Self { .init(ModuleMeteo()) }
    public static var horloge: Self { .init(ModuleHorloge()) }
    public static var raccourcis: Self { .init(ModuleRaccourcis()) }

    public static var maison: Self { .init(UniteMaison()) }
}
