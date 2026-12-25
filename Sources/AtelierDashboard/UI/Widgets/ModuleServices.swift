import SwiftUI
import MonitorEngine

// L'unité services (publique, d'office) telle que le mur la connaît (`ModuleUnite`, P1). Hors du mur par défaut : la
// pastille de l'en-tête dit déjà leur état ; une panne la fait revenir (alerte). Sauf sur un mur qui aurait une case
// blanche (le produit public, sans caisse) : elle la comble (`PoseParDefaut.comble`, P4b).

extension SousPageReglages {
    /// Sa page de réglages (P1d : déclarée par l'unité).
    static let services = SousPageReglages(id: "services", titre: L("Services"), resume: L("Quels services ce Mac surveille"),
                                           icone: .services, uniteId: "services")
}

extension CibleReglages {
    /// Le bouton Services du popover (lien direct d'avant la refonte) : les services que ce Mac surveille, dans la fiche de
    /// leur unité.
    static let services = CibleReglages.page(SousPageReglages.services)
}

struct ModuleServices: ModuleUnite {
    var kind: WidgetKind { .services }
    var idUnite: String { "services" }
    var titre: String { L("Services") }
    var resume: String? { L("Tes sites et tes serveurs : ce qui marche, ce qui ne marche plus.") }
    var symbole: String { "checklist" }
    // `colonne` et `tall` (mur par priorité, 14/12) EN DERNIER : la forme préférée et le mur posé à la case ne changent pas.
    var formes: [Forme] { [.medium, .small, .large, .colonne, .tall] }
    var page: PageUnite { .aucune(raison: "une tuile, une pastille de l'en-tête et leur carte") }
    /// Les services sont le flux du moteur, lu et réconcilié par `AppModel` (`DisplayState.services`) : P3.
    @MainActor var etat: EtatUnite { .aucun(raison: "le flux du moteur, lu par AppModel dans DisplayState.services (P3)") }
    /// Quels services ce Mac surveille ; les alertes passent par Telegram.
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("un widget, des sondes, les alertes"),
                      pages: .pages([PageReglagesUnite(page: .services, rang: 1) { c in
                          AnyView(ReglagesServicesVue(modele: c.sources.modeleServices()))
                      }]),
                      // Le prix (A4) : un `services.yaml` dans le dossier d'état (les Réglages cochent, ils n'ajoutent pas) ;
                      // Telegram n'envoie que les alertes, la carte vit sans.
                      besoins: [BesoinConnecteur(.telegram, usage: L("les alertes, un message par problème"), facultatif: true)],
                      demande: [.fichier("services")])
    }
    /// Hors du mur, mais elle COMBLE une case que la build laisse vide (P4b) : ce Mac surveille ses services sans aucun compte.
    var poseParDefaut: PoseParDefaut? {
        PoseParDefaut(rang: 4, page: .masque, colonne: 0, ligne: 0, forme: .medium, comble: true)
    }

    func alertes(_ d: DisplayState, now: Date) -> [AlerteMur] {
        d.services.contains(where: { $0.status == .down }) ? [AlerteMur(ref: .natif(kind), cause: .panneDeService)] : []
    }

    /// Mur par priorité (14/12) : la carte vient quand un service est tombé ou chancelle (premier échec, pas encore alerté).
    /// Tout va bien : la pastille de l'en-tête le dit déjà.
    var largeurMinimaleDeCarte: CGFloat { 640 }
    var largeurMinimaleDeCarteDebout: CGFloat { 560 }
    var presenceParDefaut: PresenceCarte { .siADire }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool { d.services.contains { $0.status != .ok } }
    /// Des services, ou la phrase qui dit comment en ajouter un.
    func aUnContenu(_ d: DisplayState) -> Bool { !d.services.isEmpty || d.servicesAConfigurer }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        forme == .small ? AnyView(PetiteFormeServices(p: c.p, services: c.d.services, aConfigurer: c.d.servicesAConfigurer))
                        : AnyView(ServicesView(p: c.p, services: c.d.services, aConfigurer: c.d.servicesAConfigurer,
                                               hauteurIdeale: forme.taille().height - 2 * forme.margeTuile))
    }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        .carte(titre: L("Services"), defilement: .defile,
               contenu: AnyView(ServicesDetail(p: c.p, services: c.d.services, flux: c.flux,
                                               aConfigurer: c.d.servicesAConfigurer)))
    }
}
