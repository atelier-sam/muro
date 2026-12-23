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
    var presenceParDefaut: PresenceCarte { .siADire }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool { d.services.contains { $0.status != .ok } }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        forme == .small || forme == .colonne ? AnyView(PetiteFormeServices(p: c.p, services: c.d.services, aConfigurer: c.d.servicesAConfigurer))
                        : AnyView(ServicesView(p: c.p, services: c.d.services, aConfigurer: c.d.servicesAConfigurer,
                                               deuxRangees: forme.cases.1 >= 2))
    }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        .carte(titre: L("Services"), defilement: .defile,
               contenu: AnyView(ServicesDetail(p: c.p, services: c.d.services, flux: c.flux)))
    }
}

/// Petite case : le décompte « 4/4 » et un mot (en service, en panne, à voir).
private struct PetiteFormeServices: View {
    let p: Palette
    let services: [ServiceItem]
    /// Rien à surveiller (P4b) : « aucun », pas « à lire ».
    var aConfigurer = false

    var body: some View {
        FormePetite {
            let s = services
            let down = s.filter { $0.status == .down }.count
            let warn = s.filter { $0.status == .warn }.count
            TitrePetiteForme(L("Services"), p)
            if s.isEmpty {
                Text("—").font(Typo.number(44)).foregroundStyle(p.textDim)
                MotPetiteForme(aConfigurer ? L("aucun") : L("à lire"), p.textDim)
            } else {
                Text("\(s.count - down)/\(s.count)").font(Typo.number(44))
                    .foregroundStyle(down > 0 ? p.accent : (warn > 0 ? p.gold : p.moss))
                if down > 0 { MotPetiteForme(down == 1 ? "1 en panne" : "\(down) en panne", p.accent) }
                else if warn > 0 { MotPetiteForme(warn == 1 ? L("1 à voir") : L("\(warn) à voir"), p.gold) }
                else { MotPetiteForme("en service", p.moss) }
            }
        }
    }
}
