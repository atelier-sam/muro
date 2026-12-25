import MonitorEngine
import SwiftUI

// Les écrans qui ne sont que dans un produit VENDU (`ServicesDuProduit`) : la météo en millimètres à toutes ses tailles, une
// météo qui date, la question des paroles, le choix d'une ville. Données inventées, préférences jetables.

extension CaptureBanc {
    /// Vide pour un produit qui ne demande rien avant de chercher des paroles : l'atelier.
    static func planchesDesServices(sombre: Bool, taille: CGSize) -> [(String, AnyView, CGSize)] {
        guard ProduitDashboard.parolesSurChoix else { return [] }
        let p: Palette = sombre ? .night : .day
        let datee = { var d = journee; d.weather.avis = LecteurMET.avis(figee, maintenant: figee + 12 * 3600); return d }()
        let muette = { var d = journee; d.weather = WeatherInfo(icon: "icloud.slash", temp: "—", place: journee.weather.place, avis: L("Pas de réponse")); return d }()
        var planches: [(String, AnyView, CGSize)] = [
            ("musique-question", AnyView(poser(QuestionDemo(p: p, d: journee), taille: taille, sombre: sombre)), taille)]
        guard taille == tailleMur else { return planches }
        planches += [("meteo-tailles", journee), ("meteo-datee", datee), ("meteo-muette", muette)].map { nom, d in
            (nom, AnyView(poser(TaillesMeteo(p: p, w: d.weather), taille: taille, sombre: sombre)), taille)
        }
        guard !sombre else { return planches }
        let cadre = CGSize(width: FenetreReglages.Dimensions.largeur, height: FenetreReglages.Dimensions.hauteur)
        func page(_ cible: CibleReglages, _ recherche: RechercheLieuModele? = nil) -> AnyView {
            var sources = SourcesReglages.reelles
            if let recherche { sources.injections.poser(recherche) }
            return AnyView(ReglagesHoteVue(navigation: NavigationReglages(cible: cible), settings: jetables(), sources: sources,
                                           maintenant: figee, feuxDessines: true)
                .frame(width: cadre.width, height: cadre.height).environment(\.colorScheme, .light))
        }
        for (nom, saisie) in [("reglages-meteo", ""), ("reglages-meteo-recherche", "Londres"), ("reglages-meteo-rien", "Zzzqx")] {
            let r = RechercheLieuModele()
            r.saisir(saisie)
            planches.append((nom, page(.page(.meteo), r), cadre))
        }
        planches.append(("reglages-musique", page(.page(.musique)), cadre))
        let accueil = ModeleAccueil(mur: murNeuf(journee, rangement: true), reglerLieu: { _ in }, parolesAChoisir: true)
        accueil.musique(true)
        let fenetre = CGSize(width: AccueilVue.taille.width, height: 300)
        planches.append(("accueil-paroles", AnyView(AccueilVue(modele: accueil).jetonsReglages(versionTheme: 0)
            .frame(width: fenetre.width, height: fenetre.height, alignment: .top).clipped().environment(\.colorScheme, .light)), fenetre))
        return planches
    }

    private static let figee = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// Des réglages jamais écrits dans les préférences de la personne, avec une ville choisie.
    private static func jetables() -> SettingsStore {
        let nom = "capture-banc-services"
        let ud = UserDefaults(suiteName: nom)!
        ud.removePersistentDomain(forName: nom)
        let s = SettingsStore(defaults: ud)
        s.lieuMeteo = LieuMeteo(nom: "Lyon", latitude: 45.75, longitude: 4.85, fuseau: "Europe/Paris")
        return s
    }

    private struct QuestionDemo: View {
        @Namespace private var ns
        let p: Palette
        let d: DisplayState
        var body: some View {
            PagedDashboard(p: p, d: d, ns: ns, pages: [.ambient], initial: .ambient, autoTarget: nil,
                           coverColors: CaptureBanc.couleursDeDemo, coverDark: true, levels: { AudioLevels(level: 0.55, bass: 0.7) },
                           questionParoles: QuestionParoles { _ in }, injections: [])
                .environment(\.sceneMusicale, SceneMusicale(phase: .lecture, passage: nil))
        }
    }

    /// Les quatre tailles de la carte, aux dimensions exactes de leurs cases.
    private struct TaillesMeteo: View {
        let p: Palette
        let w: WeatherInfo
        var body: some View {
            HStack(alignment: .top, spacing: GeometrieGrille.mur.gouttiere) {
                carte(.tall, 2, 2)
                carte(.colonne, 1, 2)
                VStack(alignment: .leading, spacing: GeometrieGrille.mur.gouttiere) {
                    carte(.medium, 2, 1)
                    carte(.small, 1, 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.bg)
        }
        private func carte(_ forme: Forme, _ c: Int, _ l: Int) -> some View {
            let t = GeometrieGrille.mur.taille(colonnes: c, lignes: l)
            return WeatherView(p: p, w: w, forme: forme).padding(18).frame(width: t.width, height: t.height)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}
