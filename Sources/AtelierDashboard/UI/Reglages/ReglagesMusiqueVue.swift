import SwiftUI
import AppKit
import MonitorEngine

// Réglages d'un plugin > Musique : d'où le mur lit ce qui joue, et comment il le dispose.
//
// FOURNISSEURS (V1 §1.5, présentés comme des plugins en V1.7) : Spotify (le comportement d'avant), ou « ce qui joue sur le
// Mac » (Apple Music, un navigateur, un lecteur de fichiers : ce que macOS annonce). Chacun est un plugin livré avec le
// Dashboard : rien à approuver, mais la même ligne (un nom, ce qu'il sait faire). La source qui ne répond pas le dit ici
// comme sur le mur, et propose l'autre en un geste.
//
// GABARIT (V1.7 étape 4) : la composition des blocs du Dashboard sur la tuile et sur l'ambient. Celui du Dashboard est
// toujours là ; ceux d'un plugin sont des fichiers du dossier des gabarits. Un gabarit refusé est listé avec sa phrase, un
// gabarit qui ne peut pas servir laisse le Dashboard et le dit.
//
// Refonte (PLAN §1.10) : deux cartes de lignes, le choix d'un fournisseur est une ligne CHOISIE (terracotta), jamais un rond
// système. La logique (`MusiquePlan`, `PlanReglagesGabarits`) n'a pas bougé.

struct ReglagesMusiqueVue: View {
    @Bindable var settings: SettingsStore
    /// La santé de chaque source, lue sur le mur ; imposée par les captures (état FICTIF).
    var etat: EtatMusique = .partage
    /// L'adaptateur de « ce qui joue sur le Mac » est-il livré ? `nil` = on regarde dans l'application.
    var adaptateurLivre: Bool? = nil
    var macOS: String = PhraseSourceMusique.versionDeCeMac()
    /// V2 §2.4d : les plugins qui sont des sources ; nil = ceux du modèle des plugins du processus. Imposés par les captures.
    var sourcesPlugins: [MusiquePlan.SourcePluginProposee]? = nil
    @Environment(\.jetonsReglages) private var j

    private var livre: Bool { adaptateurLivre ?? (AdaptateurMediaRemote.chercher(ressources: Bundle.main.resourceURL) != nil) }

    private var plugins: [MusiquePlan.SourcePluginProposee] { sourcesPlugins ?? ModelePlugins.partage.sourcesMusiqueProposees }

    private var plan: MusiquePlan {
        let choix = settings.choixMusique
        let nom = choix.forcee?.clePlugin.flatMap { cle in plugins.first { $0.cle == cle }?.nom }
        return MusiquePlan.calculer(choix: choix, sante: { etat.sante(de: $0) }, adaptateurLivre: livre, macOS: macOS, nom: nom)
    }

    private var planGabarits: PlanReglagesGabarits {
        PlanReglagesGabarits.calculer(selection: settings.gabaritMusique, liste: settings.gabarits, resolution: settings.resolutionGabarit)
    }

    var body: some View {
        let plan = plan
        let gabarits = planGabarits
        VStack(spacing: 18) {
            fournisseurs(plan)
            paroles
            gabaritCarte(gabarits)
        }
        .porte(.reglagesBlocs, value: [gabarits.phrase != nil, gabarits.dossierVide, gabarits.ignores > 0, plan.proposition != nil])
        .task { settings.rechargerGabarits() }
    }

    // MARK: Le fournisseur

    private func fournisseurs(_ plan: MusiquePlan) -> some View {
        let liste = MusiquePlan.fournisseurs(choix: settings.choixMusique, adaptateurLivre: livre,
                                             santeMac: etat.sante(de: .macSysteme), macOS: macOS, plugins: plugins)
        return CarteReglages {
            EtiquetteReglage(titre: L("Fournisseur de la musique"))
            LignesReglage(elements: liste, choisi: { $0.enService }) { f, premiere, apresChoisie in
                Button { settings.choixMusique = f.choix } label: {
                    LigneReglage(gabarit: .liste, premiere: premiere, choisie: f.enService, apresChoisie: apresChoisie) {
                        NomSousReglage(nom: f.nom, sous: [f.capacites, f.mention].compactMap { $0 }.joined(separator: " · "),
                                       ambre: f.mention != nil, point: f.mention != nil)
                    } droite: {
                        Text(verbatim: f.choix == .automatique ? L("Par défaut") : (f.integre ? L("Plugin intégré") : L("Plugin")))
                            .font(TypoReglages.sous).foregroundStyle(j.muet)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(f.enService ? .isSelected : [])
                .reglage("musique.fournisseur")
            }
            if plan.enPanne { ProblemeReglage(texte: plan.etat, dansCarte: true) }
            else { NoteReglage(texte: plan.etat, dansCarte: true) }
            if let autre = plan.proposition {
                HStack {
                    BoutonReglage(titre: L("Passer sur « \(autre.forcee?.libelle ?? L("Automatique")) »")) { settings.choixMusique = autre }
                        .reglage("musique.passerSurAutre")
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.bottom, 10)
            }
            NoteReglage(texte: L("« Ce qui joue sur le Mac » passe par un adaptateur tiers (mediaremote-adapter) qui lit ce que macOS ")
                        + L("annonce par un chemin que macOS peut fermer à une mise à jour. L'app le vérifie à l'ouverture, ")
                        + L("puis toutes les 10 minutes tant que rien n'y joue, et le dit ici s'il ne répond plus."), dansCarte: true)
                .padding(.bottom, 6)
        }
    }

    // MARK: Les paroles

    private var paroles: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Paroles"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Chercher les paroles"),
                               sous: L("À chaque morceau, son titre et son artiste sont envoyés à LRCLIB. Pour Spotify, son identifiant sert aussi à chercher dans la base AMLL, sur GitHub. Coupé, rien n'est envoyé."))
            } droite: {
                InterrupteurReglage(estAllume: $settings.chercherLesParoles, libelle: L("Chercher les paroles"))
            }
            .reglage("musique.paroles")
        }
    }

    // MARK: Le gabarit

    private func gabaritCarte(_ gabarits: PlanReglagesGabarits) -> some View {
        var options = gabarits.choix.map { c in (id: c.id, titre: c.detail.map { d in "\(c.libelle) (\(d))" } ?? c.libelle) }
        if !gabarits.choixPropose {
            options.append((id: settings.gabaritMusique, titre: L("« \(settings.gabaritMusique) » (indisponible)")))
        }
        return CarteReglages {
            EtiquetteReglage(titre: L("Gabarit de la tuile et de l'ambient"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Gabarit"), sous: L("La composition des blocs de l'app sur la tuile et sur l'ambient."))
            } droite: {
                MenuReglage(options: options, choix: $settings.gabaritMusique, libelle: L("Gabarit"))
            }
            .reglage("musique.gabarit")
            if let phrase = gabarits.phrase { ProblemeReglage(texte: phrase, dansCarte: true).apparition(.fondu) }
            ForEach(gabarits.refuses) { r in
                LigneReglage {
                    NomSousReglage(nom: r.fichier, sous: r.phrase, ambre: true, point: true)
                } droite: { EmptyView() }
            }
            if gabarits.ignores > 0 {
                let n = gabarits.ignores
                let limite = DossierGabarits.maxFichiers
                ProblemeReglage(texte: n > 1 ? L("\(n) fichiers de plus dans le dossier n'ont pas été lus : la limite est de \(limite).")
                                    : L("\(n) fichier de plus dans le dossier n'a pas été lu : la limite est de \(limite)."), dansCarte: true)
            }
            if gabarits.dossierVide {
                NoteReglage(texte: L("Aucun gabarit dans le dossier. Un gabarit est un fichier « nom.gabarit.json » posé par toi ou par un plugin."), dansCarte: true)
            }
            HStack(spacing: 8) {
                BoutonReglage(titre: L("Relire le dossier")) { settings.rechargerGabarits() }.reglage("musique.relireDossier")
                BoutonReglage(titre: L("Ouvrir le dossier")) { ouvrirDossier() }.reglage("musique.ouvrirDossier")
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            NoteReglage(texte: L("Un gabarit dispose les blocs de l'app (pochette, titre, artiste, paroles, onde, contrôles, progression, néon) : ")
                        + L("où ils se posent, leur taille, quelques réglages. Jamais du dessin ni du code. S'il ne peut pas servir, l'app garde le sien et le dit ici."),
                        dansCarte: true)
                .padding(.bottom, 6)
        }
    }

    private func ouvrirDossier() {
        try? FileManager.default.createDirectory(at: settings.dossierGabarits, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.dossierGabarits)
    }
}
