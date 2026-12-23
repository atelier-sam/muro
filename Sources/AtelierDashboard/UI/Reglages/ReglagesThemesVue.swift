import SwiftUI
import AppKit
import MonitorEngine

// Réglages > Thèmes : le thème du mur (l'Atelier ou un fichier JSON de la personne), clair ou sombre, le fond de l'ambiance, et
// l'aperçu du mur dans les deux modes. (Ex-« Apparence », PLAN §1.10, D-R8.)
//
// Un thème est une DONNÉE : un fichier `*.theme.json` que la personne dépose dans son dossier de thèmes, lu et vérifié par
// `ThemeJetons.lire` (couleurs, polices embarquées, contrastes) avant de servir. Rien de ce dossier ne s'exécute, n'ouvre le
// réseau ou ne charge une police. Choisir un thème le met en service tout de suite ; l'Atelier est toujours là pour revenir.
// Le thème livré est un POINT DE DÉPART : « Dupliquer pour modifier » en écrit une copie dans le dossier, sous un nom libre.
// L'aperçu montre le VRAI mur sur des données FICTIVES (`ScenariosDemo`) : cette fenêtre se capture.

struct ReglagesThemesVue: View {
    @Bindable var settings: SettingsStore
    /// Les cases du mur de la personne (positions seulement ; les données de l'aperçu sont fictives).
    var mur: ModeleDispositionMur = .partage
    /// Les plugins dont l'aperçu montre une carte ; `nil` = ceux de ce Mac (jamais lus quand `modulesImposes` est donné).
    var plugins: ModelePlugins? = nil
    var modulesImposes: [any WidgetModule]? = nil
    @State private var scenarioNom: String
    @State private var detailsOuverts = false
    /// La phrase du dernier « Dupliquer pour modifier » : ce qui a été écrit, ou pourquoi rien ne l'a été.
    @State private var phraseCopie: (texte: String, echec: Bool)?
    @Environment(\.jetonsReglages) private var j
    private let scenarios = ScenariosDemo.apercu()

    /// L'aperçu tient deux murs côte à côte dans la carte : 0,38 de la zone du mur (912 × 364 pt).
    static let echelleApercu: CGFloat = 0.38

    init(settings: SettingsStore, mur: ModeleDispositionMur = .partage, plugins: ModelePlugins? = nil,
         modulesImposes: [any WidgetModule]? = nil, scenarioInitial: String = "musique") {
        self.settings = settings
        self.mur = mur
        self.plugins = plugins
        self.modulesImposes = modulesImposes
        _scenarioNom = State(initialValue: ScenariosDemo.nomPropose(scenarioInitial))
    }

    private var modules: [any WidgetModule] {
        modulesImposes ?? RegistreWidgets.apercus(plugins: (plugins ?? .partage).entrees)
    }
    private var scenario: ScenariosDemo.Scenario { scenarios.first { $0.nom == scenarioNom } ?? scenarios[0] }

    private var lignes: [LigneTheme] { ApparencePlan.lignes(themes: settings.themes, choisi: settings.themeId) }
    /// Ce que le mur peint en ce moment : le thème choisi s'il se lit, sinon l'Atelier (la fiche le dit).
    private var enService: LigneTheme { lignes.first { $0.choisi && $0.choisissable } ?? lignes[0] }

    var body: some View {
        // Lire `versionTheme` : l'aperçu se redessine aussi quand le fichier choisi est relu sans changer de nom.
        let _ = settings.versionTheme
        PageReglages(titre: SectionReglages.themes.titre, sousTitre: SectionReglages.themes.resume) {
            VStack(spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    listeDesThemes
                    fiche.frame(width: 330)
                }
                .fixedSize(horizontal: false, vertical: true)
                // L'une sous l'autre, pleine largeur : côte à côte, la phrase de chaque ligne (longue) se tassait en une colonne de
                // quatre mots contre son contrôle.
                modeCarte
                fondCarte
                apercuCarte
            }
        }
        .porte(.reglagesBlocs, value: [phraseCopie != nil, detailsOuverts])
        .onAppear { settings.rechargerThemes() }
    }

    // MARK: La liste

    private var listeDesThemes: some View {
        CarteReglages(etire: true) {
            EtiquetteReglage(titre: L("Les thèmes"), nombre: lignes.count)
            LignesReglage(elements: lignes, choisi: { $0.choisi }) { l, premiere, apresChoisie in
                Button { if l.choisissable { settings.themeId = l.id } } label: {
                    LigneReglage(gabarit: .liste, premiere: premiere, choisie: l.choisi, apresChoisie: apresChoisie) {
                        NomSousReglage(nom: l.titre, sous: l.refus ?? l.detail, ambre: l.refus != nil, point: l.refus != nil)
                    } droite: {
                        if l.choisissable {
                            HStack(spacing: 10) {
                                PastillesTeintes(hex: l.teintesClair, cote: 12)
                                PastillesTeintes(hex: l.teintesSombre, cote: 12)
                                VersionReglage(texte: l.version ?? L("non versionné"), ton: l.version == nil ? .discret : .normal)
                                    .frame(minWidth: 64, alignment: .trailing)
                            }
                        } else {
                            VersionReglage(texte: L("refusé"), ton: .refus)
                        }
                    }
                }
                .buttonStyle(.plain)
                .allowsHitTesting(l.choisissable)
                .accessibilityLabel(l.refus == nil ? l.titre : L("\(l.titre), refusé"))
                .accessibilityAddTraits(l.choisi ? .isSelected : [])
                .reglage("themes.choix")
            }
            if let pied = ApparencePlan.pied(themes: settings.themes) {
                Text(verbatim: pied).font(TypoReglages.sous).foregroundStyle(j.muet).padding(.horizontal, 18).padding(.top, 8)
            }
            Spacer(minLength: 8)
        }
    }

    // MARK: La fiche du thème en service

    private var fiche: some View {
        let l = enService
        return FicheReglage(titre: l.titre,
                            origine: l.livre ? L("Thème livré avec l'app, un point de départ") : L("Thème de ton dossier des thèmes"),
                            version: l.version ?? L("non versionné"), versionTon: l.version == nil ? .discret : .normal,
                            legende: l.livre ? L("livré") : L("installé")) {
            if let refus = settings.refusThemeChoisi {
                AvisReglage(titre: L("Le thème choisi ne sert pas"), phrase: refus)
            }
            DuoReglage(lignes: [
                (L("Polices"), l.polices),
                (L("Fichier"), l.fichier ?? L("intégré à l'app")),
            ])
            VStack(alignment: .leading, spacing: 8) {
                ForEach([(L("Clair"), l.teintesClair), (L("Sombre"), l.teintesSombre)], id: \.0) { nom, hex in
                    HStack(spacing: 10) {
                        Text(verbatim: nom).font(TypoReglages.sous).foregroundStyle(j.muet).lineLimit(1)
                            .frame(width: 52, alignment: .leading)
                        PastillesTeintes(hex: hex, cote: 22)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let phrase = phraseCopie {
                if phrase.echec { AvisReglage(titre: L("Copie non écrite"), phrase: phrase.texte) }
                else { Text(verbatim: phrase.texte).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true).apparition(.fondu) }
            }
            DepliantReglage(titre: L("Détails pour le développement"), ouvert: $detailsOuverts) {
                DuoReglage(lignes: [
                    (L("Format"), L("thème v\(ThemeJetons.versionTheme), jetons DTCG")),
                    (L("Dossier"), settings.dossierThemes.path),
                ])
            }
        } actions: {
            BoutonReglage(titre: L("Dupliquer pour modifier"), style: .plein) { dupliquer() }.reglage("themes.dupliquer")
            BoutonReglage(titre: L("Ouvrir le dossier")) { ouvrirDossier() }.reglage("themes.ouvrirDossier")
            BoutonReglage(titre: L("Relire le dossier")) { settings.rechargerThemes() }.reglage("themes.relire")
        }
    }

    // MARK: Clair ou sombre, fond de l'ambiance

    private var modeCarte: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Clair ou sombre"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Mode"), sous: L("Auto = clair en journée (7 h–20 h), sombre la nuit."))
            } droite: {
                OngletsReglage(options: ThemeMode.allCases.map { (id: $0, titre: $0.label) }, choix: $settings.themeMode)
            }
            .reglage("themes.mode")
        }
    }

    private var fondCarte: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Fond de l'ambiance"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Le fond bat avec la musique"),
                               sous: L("En plein cadre, les couleurs de la pochette pulsent sur les basses. À 0 %, le fond reste calme et rien n'est écouté. macOS peut demander l'accès à l'audio."))
            } droite: {
                HStack(spacing: 10) {
                    CurseurReglage(valeur: $settings.glowDynamism, libelle: L("Le fond bat avec la musique")).frame(width: 110)
                    Text(verbatim: "\(Int(settings.glowDynamism * 100)) %").font(TypoReglages.valeur).foregroundStyle(j.texte)
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }
            .reglage("themes.dynamisme")
        }
    }

    // MARK: L'aperçu

    private var apercuCarte: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Aperçu"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Situation"), sous: L("Le vrai mur, sur des données fictives, dans les deux modes."))
            } droite: {
                MenuReglage(options: scenarios.map { (id: $0.nom, titre: $0.titre) }, choix: $scenarioNom, libelle: L("Situation"))
            }
            .reglage("themes.situation")
            HStack(alignment: .top, spacing: 14) {
                apercu(L("Clair"), Palette.day)
                apercu(L("Sombre"), Palette.night)
            }
            .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 18)
        }
    }

    private func apercu(_ titre: String, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            ApercuMurVue(p: p, d: scenario.etat, placements: mur.disposition.placements(page: .premiere),
                         modules: modules, echelle: Self.echelleApercu)
        }
    }

    // MARK: Les gestes

    /// Crée le dossier au premier geste (il n'existe pas tant que personne n'a posé de thème) puis l'ouvre dans le Finder.
    private func ouvrirDossier() {
        try? FileManager.default.createDirectory(at: settings.dossierThemes, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.dossierThemes)
    }

    /// Copie le thème en service dans le dossier, le choisit, et montre le fichier dans le Finder (c'est là qu'on le retouche).
    private func dupliquer() {
        let l = enService
        let source = l.livre ? ThemeJetons.atelier : settings.themes.entree(l.id)?.theme
        guard let source else {
            phraseCopie = (ErreurDuplicationTheme.refuse.phrase, true)
            return
        }
        switch settings.dupliquerTheme(source) {
        case .success(let id):
            let fichier = settings.dossierThemes.appendingPathComponent(id + DossierThemes.suffixe)
            phraseCopie = (L("Copie écrite : \(id + DossierThemes.suffixe). Elle est choisie ; retouche-la dans ton éditeur, puis « Relire le dossier »."), false)
            NSWorkspace.shared.activateFileViewerSelecting([fichier])
        case .failure(let erreur):
            phraseCopie = (erreur.phrase, true)
        }
    }
}

/// Quatre pastilles de couleur (fond, surface, texte, accent) pour reconnaître un thème d'un coup d'œil. Les couleurs sont celles
/// du THÈME décrit, pas celles des Réglages : c'est ce qu'il montre.
struct PastillesTeintes: View {
    @Environment(\.jetonsReglages) private var j
    let hex: [String]
    var cote: CGFloat = 14

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(hex.enumerated()), id: \.offset) { _, h in
                RoundedRectangle(cornerRadius: cote * 0.3, style: .continuous).fill(Color(hex: h))
                    .frame(width: cote, height: cote)
                    .overlay(RoundedRectangle(cornerRadius: cote * 0.3, style: .continuous).strokeBorder(j.trait, lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}
