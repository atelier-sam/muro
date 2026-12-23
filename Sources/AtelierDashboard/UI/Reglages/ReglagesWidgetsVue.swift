import SwiftUI
import MonitorEngine

// MARK: - Réglages › Disposition : arranger le mur avec le MÊME éditeur que le mur (#72, A3)
//
// La liste à boutons (déplacer ← → ↑ ↓, puces de forme, de page) a disparu : on ne savait ni où la carte allait ni sa taille.
// L'éditeur est celui du mur (`MurReglagesVue` → `ArrangerMurVue`) : on glisse une carte, on tire son coin, ✕ la range au bac,
// une carte du bac se glisse sur la grille. Il montre le RANGEMENT (`disposition`) ; aucun geste n'est décidé ici, tous passent
// par la session puis le modèle (`EditionMur`), et un refus est dit au bandeau de l'éditeur par la phrase du modèle.
// Restent ce qui n'a pas d'équivalent dans l'éditeur : « Rétablir le mur par défaut », la source et la version de la carte
// choisie, la phrase d'une réparation (`avertissement`) ou d'une écriture ratée. Les alertes se regardent À PART : « Voir une
// alerte » remplace l'éditeur par l'aperçu d'une situation fictive, jamais sous les cartes qu'on déplace.

struct ReglagesWidgetsVue: View {
    var mur: ModeleDispositionMur
    /// Les plugins dont l'aperçu montre une carte ; `nil` = ceux de ce Mac (jamais lus quand `modulesImposes` est donné).
    var plugins: ModelePlugins? = nil
    /// Les widgets de l'aperçu ; `nil` = ceux du mur.
    var modulesImposes: [any WidgetModule]? = nil
    /// L'heure de l'aperçu (injectée : une capture est reproductible).
    var maintenant: Date = Date()

    /// La session de CETTE page (onglet, carte choisie, glisser en cours) : jamais celle du mur.
    @State private var session: SessionArranger
    /// La situation fictive de « Voir une alerte » (nom lu par `SelecteurSituationTests`).
    @State private var scenarioNom: String
    /// L'aperçu d'une alerte est ouvert à la place de l'éditeur.
    @State private var voirAlerte: Bool
    @Environment(\.jetonsReglages) private var j
    private let scenarios = ScenariosDemo.apercu()

    /// `scenarioInitial` : une situation AVEC alerte ouvre la page sur son aperçu (une capture, un lien) ; sans alerte (le
    /// défaut, « musique »), la page s'ouvre sur l'éditeur. `session` : une session déjà préparée (les captures d'un glisser
    /// en cours) ; elle doit être celle des Réglages (`surface: .reglages`) et porter le même modèle.
    init(mur: ModeleDispositionMur = .partage, plugins: ModelePlugins? = nil, modulesImposes: [any WidgetModule]? = nil,
         scenarioInitial: String = "musique", pageInitiale: PageMur = .premiere,
         selectionInitiale: WidgetRef? = nil, maintenant: Date = Date(), session: SessionArranger? = nil) {
        self.mur = mur
        self.plugins = plugins
        self.modulesImposes = modulesImposes
        self.maintenant = maintenant
        assert(session.map { $0.surface == .reglages && $0.mur === mur } ?? true,
                     "la session des Réglages est la leur, sur le même mur")
        _session = State(initialValue: session ?? SessionArranger(mur: mur, choisie: selectionInitiale, onglet: pageInitiale,
                                                                  surface: .reglages, fenetre: { nil }))
        // Jamais un nom que le sélecteur ne propose pas : il resterait vide pendant que l'aperçu montre le premier scénario.
        let nom = ScenariosDemo.nomPropose(scenarioInitial)
        _scenarioNom = State(initialValue: nom)
        let etat = ScenariosDemo.apercu().first { $0.nom == nom }?.etat
        _voirAlerte = State(initialValue: etat.map { !Alertes.detecter($0, now: maintenant).isEmpty } ?? false)
    }

    private var modules: [any WidgetModule] {
        modulesImposes ?? RegistreWidgets.apercus(plugins: (plugins ?? .partage).entrees)
    }
    private var scenario: ScenariosDemo.Scenario { scenarios.first { $0.nom == scenarioNom } ?? scenarios[0] }
    /// Ce que montrent les cartes de l'éditeur : une situation FICTIVE et calme (cette fenêtre se capture, aucune donnée de la
    /// personne n'y passe), la même quelle que soit l'alerte regardée à part.
    private var etatEditeur: DisplayState { (scenarios.first { $0.nom == "musique" } ?? scenarios[0]).etat }

    var body: some View {
        PageReglages(titre: L("Disposition"), sousTitre: L("Ce que montre le mur, et où.")) {
            HStack(spacing: 10) {
                // Mur par priorité : les situations (alertes comprises) sont DANS l'arrangeur, sous l'aperçu de la page.
                if !mur.enModeRangement {
                    BoutonReglage(titre: voirAlerte ? L("Revenir au rangement") : L("Voir une alerte")) { basculerAlerte() }
                        .help(voirAlerte ? L("Revenir à l'éditeur du mur")
                                         : L("Ce que les alertes déplaceraient, dans une situation fictive"))
                        .reglage("disposition.situation")
                }
                BoutonReglage(titre: L("Rétablir le mur par défaut")) { session.retablir() }
                    .disabled(!mur.enModeRangement && mur.disposition == EditionMur.retablir(mur.declarations))
                    .reglage("disposition.retablir")
            }
        } contenu: {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if mur.enModeRangement {
                        // Le MÊME arrangeur que le mur (liste, formes, verrou, présence, pages), sur une situation FICTIVE :
                        // cette fenêtre se capture, aucune donnée de la personne n'y passe.
                        CarteReglages(etire: true) {
                            RangementReglagesVue(p: j.palette, d: etatEditeur, modules: modules, mur: mur)
                                .padding(12)
                        }
                        .apparition(.fondu)
                    } else if voirAlerte {
                        carteAlerte.apparition(.fondu)
                    } else {
                        // Dans une carte, comme l'aperçu d'une alerte : le mur se lit comme un ÉCRAN posé sur la page (sans
                        // elle, son fond se confondait avec celui de la fenêtre, en sombre surtout).
                        CarteReglages(etire: true) {
                            MurReglagesVue(p: j.palette, d: etatEditeur, modules: modules, session: session)
                                .padding(12)
                        }
                        .apparition(.fondu)
                    }
                }
                // L'éditeur cède à l'aperçu d'une alerte en fondu (audit H5) : la porte est sur le `Group`, au-dessus du `if`.
                .porte(.reglagesBlocs, value: voirAlerte)
                if !voirAlerte || mur.enModeRangement { pied }
            }
        }
    }

    // MARK: Sous l'éditeur : ce qu'il ne dit pas

    /// La source et la version de la carte choisie ; la phrase d'une écriture ratée ou d'une réparation (le refus d'un geste,
    /// lui, est au bandeau de l'éditeur : il n'est pas répété ici).
    private var pied: some View {
        let phrase = mur.erreurEcriture ?? mur.avertissement
        return VStack(alignment: .leading, spacing: 8) {
            if let ref = session.choisie {
                Text(verbatim: [TitresWidgets.titre(ref), source(ref)].compactMap { $0 }.joined(separator: " · "))
                    .font(TypoReglages.sous).foregroundStyle(j.muet)
                    .fixedSize(horizontal: false, vertical: true)
                    .apparition(.fondu)
            }
            if let phrase { ProblemeReglage(texte: phrase).apparition(.fondu) }
        }
        // La carte choisie, une écriture ratée ou une réparation arrivent et repartent en fondu, sans pousser le mur (audit H5).
        .porte(.reglagesBlocs, value: [session.choisie?.cle, phrase])
    }

    /// La source et la version d'une carte (« Plugin officiel, version 1.0.0 »). Un plugin dont le manifeste n'est pas lisible
    /// n'a pas de version à dire ; un natif dont le registre est illisible non plus (la garde le dit, l'écran n'invente rien).
    private func source(_ ref: WidgetRef) -> String? {
        switch ref {
        case .natif(let kind):
            return PlanDisposition.sourceNative(portee: VersionsWidgets.unite(kind)?.portee ?? .publique, version: VersionsWidgets.version(kind))
        case .plugin(let id, _):
            return PlanDisposition.sourcePlugin(version: plugins?.entree(id)?.manifeste?.version)
        }
    }

    // MARK: « Voir une alerte » : à part de l'éditeur

    /// Ouvre l'aperçu sur une situation QUI a une alerte (la situation choisie si elle en a, sinon la première qui en a) ;
    /// referme sur l'éditeur.
    private func basculerAlerte() {
        if !voirAlerte, Alertes.detecter(scenario.etat, now: maintenant).isEmpty,
           let avecAlerte = scenarios.first(where: { !Alertes.detecter($0.etat, now: maintenant).isEmpty }) {
            scenarioNom = avecAlerte.nom
        }
        voirAlerte.toggle()
    }

    /// La situation fictive, le mur tel que les alertes l'afficheraient (page 1, celle où elles prennent la grande case), et
    /// la phrase de ce qui a bougé.
    private var carteAlerte: some View {
        let alertes = Alertes.detecter(scenario.etat, now: maintenant)
        let resultat = Alertes.appliquer(alertes, a: mur.disposition, mur.declarations)
        let phrases = resultat.phrases(titre: TitresWidgets.titre)
        return CarteReglages(etire: true) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(verbatim: L("Situation fictive")).font(TypoReglages.sous).foregroundStyle(j.discret).fixedSize()
                    Spacer(minLength: 8)
                    MenuReglage(options: scenarios.map { (id: $0.nom, titre: $0.titre) }, choix: $scenarioNom,
                                libelle: L("Situation fictive"))
                }
                ApercuAlerteMurVue(d: scenario.etat, placements: resultat.disposition.placements(page: .premiere),
                                   modules: modules)
                Text(verbatim: phrases.isEmpty ? L("Aucune alerte dans cette situation : le mur est comme tu l'as rangé.")
                                               : phrases.joined(separator: " "))
                    .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: L("L'alerte passée, chaque carte reprend la place où tu l'as rangée."))
                    .font(TypoReglages.sous).foregroundStyle(j.discret).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

extension Result where Failure == EditionMur.Refus {
    /// Le refus, ou `nil` si le geste est permis.
    var refus: EditionMur.Refus? {
        if case .failure(let r) = self { return r }
        return nil
    }
}
