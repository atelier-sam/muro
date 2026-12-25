import Foundation
import MonitorEngine

// MARK: - La page Plugins : ce qu'on peut ajouter, ce qui est déjà là (pur, testé)
//
// Une seule liste pour trois provenances : la bibliothèque, le dossier de la personne, les unités livrées avec l'app. Chaque plugin y est
// UNE fois, dans une seule section :
//  - « Déjà sur ton mur » : tout ce que le mur porte, d'où que ça vienne ;
//  - « À ajouter » : les plugins qui n'y sont pas, publiés ou déjà dans le dossier (jamais acceptés, ou rangés sans être montrés) ;
//  - « Livré avec Muro » : les unités de l'app qui n'y sont pas.
//
// La recherche est celle de la bibliothèque (`RecherchePlugins`), sur des textes pliés d'avance : `ListePlugins` se garde, il ne se refait
// que quand l'index, le dossier ou le mur change, jamais à chaque lettre.

struct ListePlugins: Sendable {
    enum IdSection: String, CaseIterable, Sendable {
        case aAjouter, surLeMur, livres

        var titre: String {
            switch self {
            case .aAjouter: L("À ajouter")
            case .surLeMur: L("Déjà sur ton mur")
            case .livres: L("Livré avec Muro")
            }
        }
    }

    enum Etat: Equatable, Sendable {
        case nouveau
        /// Dans le dossier, jamais accepté, refusé, ou changé depuis l'accord.
        case attendAccord
        /// Accepté, hors du mur.
        case range
        case surLeMur
        /// La bibliothèque a une version plus récente. `surLeMur` : où il est.
        case miseAJour(surLeMur: Bool)
        /// La bibliothèque l'a retiré : arrêté.
        case retire

        /// L'étiquette de la carte.
        var mot: String {
            switch self {
            case .nouveau: L("Voir")
            case .attendAccord: L("À relire")
            case .range: L("Pas affiché")
            case .surLeMur: L("Ajouté")
            case .miseAJour: L("Mise à jour")
            case .retire: L("Retiré de la bibliothèque")
            }
        }
    }

    struct Element: Equatable, Sendable, Identifiable {
        /// `plugin:<id>` ou `natif:<widget>` : un plugin peut porter le nom d'une unité.
        let id: String
        /// L'identifiant à donner à `ModeleAjoutPlugin.ouvrir` ; `nil` : une unité livrée.
        let pluginId: String?
        /// Sa place sur le mur, pour une unité livrée.
        let natif: WidgetKind?
        let nom: String
        let description: String
        let etat: Etat
        let section: IdSection
    }

    struct Section: Equatable, Sendable, Identifiable {
        let id: IdSection
        let elements: [Element]
        var titre: String { id.titre }
    }

    /// Une unité livrée avec l'app, telle que la liste la montre.
    struct Livree: Sendable {
        let kind: WidgetKind
        let nom: String
        let description: String
        let surLeMur: Bool
    }

    /// Un plugin du dossier.
    struct DuDossier: Sendable {
        let id: String
        let nom: String
        let approbation: EtatApprobation
        let surLeMur: Bool
        /// Les mots de la fiche publiée valent-ils pour lui (`ModeleCatalogue.ficheQuiParle`) ?
        var ficheParle = true
    }

    let elements: [Element]
    private let parId: [String: Element]
    private let recherche: RecherchePlugins.Preparee

    /// `propositions` : ce que la bibliothèque propose pour chaque fiche (`PropositionCatalogue`).
    init(fiches: [FicheCatalogue], propositions: [String: PropositionCatalogue], dossier: [DuDossier], livrees: [Livree]) {
        var tous: [Element] = [], cherchables: [PluginCherchable] = []
        let ici = Dictionary(dossier.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let publies = Set(fiches.map(\.id))
        let anglais = Traduction.langue == .anglais

        for f in fiches {
            let local = ici[f.id], id = "plugin:\(f.id)"
            // Le nom d'un plugin du dossier est celui que la personne connaît.
            let nom = local?.nom ?? PlanCatalogue.assainir(f.nom.enService, max: 80)
            let description = local?.ficheParle == false ? L("Dans ton dossier") : PlanCatalogue.assainir(f.description.enService)
            let etat = Self.etat(local, proposition: propositions[f.id])
            tous.append(Element(id: id, pluginId: f.id, natif: nil, nom: nom, description: description, etat: etat,
                                section: local?.surLeMur == true ? .surLeMur : .aAjouter))
            cherchables.append(PluginCherchable(id: id, nom: nom, auteur: f.auteur, descriptions: [description],
                                                motsCles: anglais ? f.motsCles.en : f.motsCles.fr, installe: local != nil, publie: true))
        }
        for d in dossier where !publies.contains(d.id) {
            let id = "plugin:\(d.id)"
            tous.append(Element(id: id, pluginId: d.id, natif: nil, nom: d.nom, description: L("Dans ton dossier"),
                                etat: Self.etat(d, proposition: nil), section: d.surLeMur ? .surLeMur : .aAjouter))
            cherchables.append(PluginCherchable(id: id, nom: d.nom, installe: true, publie: false))
        }
        for l in livrees {
            let id = "natif:\(l.kind.rawValue)"
            tous.append(Element(id: id, pluginId: nil, natif: l.kind, nom: l.nom, description: l.description, etat: l.surLeMur ? .surLeMur : .nouveau,
                                section: l.surLeMur ? .surLeMur : .livres))
            cherchables.append(PluginCherchable(id: id, nom: l.nom, descriptions: [l.description], installe: true, publie: false))
        }
        parId = Dictionary(tous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        recherche = RecherchePlugins.Preparee(cherchables)
        elements = tous
    }

    private static func etat(_ d: DuDossier?, proposition: PropositionCatalogue?) -> Etat {
        guard let d else { return .nouveau }
        if case .retire = d.approbation { return .retire }
        if case .miseAJour? = proposition { return .miseAJour(surLeMur: d.surLeMur) }
        switch d.approbation {
        case .nonApprouve, .refuse, .suspendu, .desactive, .retire: return .attendAccord
        case .approuve: return d.surLeMur ? .surLeMur : .range
        }
    }

    /// Les sections pour ce qui est tapé, sans les vides. Rien de tapé : tout, par nom.
    func sections(_ question: String = "") -> [Section] {
        let trouves = recherche.chercher(question).compactMap { parId[$0.id] }
        return IdSection.allCases.compactMap { s in
            let e = trouves.filter { $0.section == s }
            return e.isEmpty ? nil : Section(id: s, elements: e)
        }
    }

    /// Le compte de l'onglet « Sur mon mur ».
    var nombreSurLeMur: Int { elements.count { $0.section == .surLeMur } }
}

extension ListePlugins {
    /// La liste d'aujourd'hui, prise sur les modèles vivants.
    @MainActor
    init(catalogue: ModeleCatalogue, plugins: ModelePlugins, mur: ModeleDispositionMur) {
        let fiches: [FicheCatalogue] = if case .lu(let index)? = catalogue.resultat?.etat { index.fiches } else { [] }
        self.init(
            fiches: fiches,
            propositions: Dictionary(fiches.map { ($0.id, PropositionCatalogue.proposer($0, installe: catalogue.installes[$0.id])) },
                                     uniquingKeysWith: { a, _ in a }),
            dossier: plugins.groupes.compactMap { g in
                g.first.map { e in
                    DuDossier(id: e.pluginId, nom: PlanCatalogue.assainir(e.nom, max: 80), approbation: e.approbation,
                              surLeMur: g.contains { mur.aSaPlace($0.ref) }, ficheParle: catalogue.ficheQuiParle(de: e.pluginId) != nil)
                }
            },
            // Une unité sans tuile ne se pose pas sur le mur : elle n'est pas dans cette liste.
            livrees: RegistreModules.tous.filter { !$0.formes.isEmpty }.map {
                Livree(kind: $0.kind, nom: $0.titre, description: $0.resume ?? $0.reglages.apporte, surLeMur: mur.estAuMur(.natif($0.kind)))
            })
    }
}
