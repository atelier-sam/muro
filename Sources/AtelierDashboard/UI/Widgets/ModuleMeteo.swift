import SwiftUI
import MonitorEngine

// L'unité météo (publique, d'office) telle que le mur la connaît (`ModuleUnite`, P1). Une carte du mur depuis
// le 23/12 (température, phrase de pluie, heures) ; quand elle n'y est pas, la pastille de l'en-tête la remplace. Depuis P3, son LIEU est un réglage (page « Lieu », `ReglagesMeteoVue`) : aucune ville
// en dur ; sans lieu, la pastille, la tuile et la carte le disent.

extension SousPageReglages {
    /// Sa page de réglages (P3). Identifiant `meteo` : un lien direct s'y fie.
    static let meteo = SousPageReglages(id: "meteo", titre: L("Lieu"),
                                        resume: L("La ville dont le mur montre la météo"),
                                        icone: .meteo, uniteId: "meteo")
}

/// Le géocodage FICTIF qu'une capture injecte dans la page « Lieu » (une recherche déjà faite, aucune requête).
extension InjectionsReglages {
    var rechercheLieu: RechercheLieuModele? { valeur(RechercheLieuModele.self) }
    /// La position FICTIVE (« Utiliser ma position » en cours, refusé…) : aucune capture ne touche CoreLocation.
    var positionLieu: PositionLieuModele? { valeur(PositionLieuModele.self) }
}

struct ModuleMeteo: ModuleUnite {
    var kind: WidgetKind { .weather }
    var idUnite: String { "meteo" }
    var titre: String { L("Météo") }
    var resume: String? { L("Le temps chez toi, heure par heure.") }
    var symbole: String { "cloud.sun" }
    var formes: [Forme] { [.medium, .small, .colonne, .tall] }
    var plafond: Etendue { Etendue(colonnes: 3, lignes: 2) }
    /// Hors du mur, mais la première à COMBLER une case vide : le produit public montre la musique, la météo et les rendez-vous
    /// parce que ce sont les cartes utiles à tout le monde, pas une liste de services vide.
    var poseParDefaut: PoseParDefaut? {
        PoseParDefaut(rang: 3, page: .masque, colonne: 0, ligne: 0, forme: .medium, comble: true)
    }
    /// Elle remplit sa case : ses heures sont posées en bas.
    func remplitSaCase(_ forme: Forme) -> Bool { true }
    /// Sans lieu choisi, elle n'a rien à dire : la pastille de l'en-tête propose d'en choisir un.
    var largeurMinimaleDeCarte: CGFloat { 640 }
    var largeurMinimaleDeCarteDebout: CGFloat { 560 }
    var presenceParDefaut: PresenceCarte { .siADire }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool { !d.weather.lieuManquant }
    /// Des prévisions, le bouton qui fait choisir un lieu, ou « Pas de réponse ».
    func aUnContenu(_ d: DisplayState) -> Bool {
        d.weather.lieuManquant || !d.weather.avis.isEmpty || !d.weather.hourly.isEmpty || !d.weather.daily.isEmpty
    }
    /// Un mur déjà rangé avant qu'elle existe ne bouge pas : elle attend dans la liste.
    var attendSurUnMurDejaRange: Bool { true }
    var page: PageUnite { .aucune(raison: "une tuile, une pastille de l'en-tête et leur carte") }
    /// La météo est relevée par `AppModel` (le fournisseur du produit, au lieu des réglages) dans `DisplayState.weather`.
    @MainActor var etat: EtatUnite { .aucun(raison: "relevée par AppModel dans DisplayState.weather, au lieu des réglages") }
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("un widget"),
                      pages: .pages([PageReglagesUnite(page: .meteo, rang: 6) { c in
                          AnyView(ReglagesMeteoVue(settings: c.settings, recherche: c.sources.injections.rechercheLieu,
                                                   position: c.sources.injections.positionLieu))
                      }]),
                      // Le prix (A4) : un lieu, celui de ce Mac (`PositionCoreLocation`) ou une ville tapée à la place.
                      demande: [.positionDuMac])
    }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        AnyView(WeatherView(p: c.p, w: c.d.weather, forme: forme))
    }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        .carte(titre: L("Météo"), defilement: .defile, contenu: AnyView(WeatherDetail(p: c.p, w: c.d.weather)))
    }
}
