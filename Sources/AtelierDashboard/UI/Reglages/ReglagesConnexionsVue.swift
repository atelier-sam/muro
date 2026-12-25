import SwiftUI
import MonitorEngine
import AppKit

// MARK: - Réglages › Connexions : la bibliothèque de connecteurs (décision du 30/11, maquette de l'orchestrateur)
//
// Une liste à gauche (« Connectés », dont ceux à reconnecter, puis « Disponibles »), la fiche du connecteur choisi à droite :
// son état, par quoi il s'ouvre, où est son secret (jamais le secret), ce qu'il permet, les plugins qui s'en servent (un
// lien vers leur fiche), et ses gestes. « Retirer X ? » se confirme DANS la fiche ; un geste réussi le dit en vert
// (`ConfirmationReglage`). Ce que la page montre vient de `PlanBibliotheque` (pur, testé), les gestes de
// `ModeleBibliotheque`. Les jetons propres à un plugin du dossier (pas des connecteurs) restent listés à part, avec
// « Ouvrir le plugin ».
//
// Les animations passent par les portes du `Mouvement` (`.porte(.reglagesBlocs, …)`, `apparition`, `glisse`) : une ligne
// retirée GLISSE de « Connectés » à « Disponibles », l'avis et la confirmation arrivent en remontée.

struct ReglagesConnexionsVue: View {
    @Bindable var navigation: NavigationReglages
    @Bindable var settings: SettingsStore
    let plan: PlanBibliotheque
    let bibliotheque: ModeleBibliotheque
    /// `nil` = l'état réel (trousseau, environnement, source de secrets). Les captures imposent un état FICTIF.
    var poses: [SecretKey: Bool]? = nil

    /// La fiche demande « Retirer X ? » : le connecteur dont la confirmation est ouverte.
    @State private var aRetirer: IdConnecteur?
    /// Les champs de « Connecter » sont dépliés pour ce connecteur.
    @State private var formulaire: IdConnecteur?
    @State private var brouillons: [SecretKey: String] = [:]
    @Namespace private var espaceLignes
    @Environment(\.jetonsReglages) private var j

    /// - Parameters: `aRetirerInitial`, `formulaireInitial` : posés par les captures (la confirmation, les champs ouverts).
    init(navigation: NavigationReglages, settings: SettingsStore, plan: PlanBibliotheque, bibliotheque: ModeleBibliotheque,
         poses: [SecretKey: Bool]? = nil, aRetirerInitial: IdConnecteur? = nil, formulaireInitial: IdConnecteur? = nil) {
        self.navigation = navigation; self.settings = settings; self.plan = plan; self.bibliotheque = bibliotheque
        self.poses = poses
        _aRetirer = State(initialValue: aRetirerInitial)
        _formulaire = State(initialValue: formulaireInitial)
    }

    static func idFiche(_ id: IdConnecteur) -> String { "connecteur:\(id.rawValue)" }

    /// La fiche choisie ; à défaut, la première de la liste.
    private var choisi: IdConnecteur? {
        if let f = navigation.fiche, f.hasPrefix("connecteur:") {
            let id = IdConnecteur(String(f.dropFirst("connecteur:".count)))
            if plan.fiches[id] != nil { return id }
        }
        return plan.lignes.first?.id
    }

    var body: some View {
        PageReglages(titre: SectionReglages.connexions.titre, sousTitre: SectionReglages.connexions.resume, defile: false) {
            BoutonReglage(titre: L("Ajouter un connecteur")) {
                if let premier = plan.disponibles.first { choisir(premier.id) }
            }
            .disabled(plan.disponibles.isEmpty)
            .reglage("connexions.ajouter")
        } contenu: {
            HStack(alignment: .top, spacing: 18) {
                DefilementReglages(ancre: choisi.map { Self.idFiche($0) }, colonne: true) { liste }
                DefilementReglages(colonne: true) { fiche }.frame(width: 330)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        // Une ligne qui passe de « Connectés » à « Disponibles » glisse ; l'avis, la confirmation et les champs arrivent en
        // fondu (au-dessus des `if`).
        .porte(.reglagesBlocs, value: [plan.connectes.map(\.id), plan.disponibles.map(\.id)])
        .porte(.reglagesBlocs, value: [aRetirer, formulaire])
        .porte(.reglagesBlocs, value: bibliotheque.confirmation)
        .task(id: [bibliotheque.retires.map(\.rawValue).sorted(), [String(describing: bibliotheque.confirmation)]]) {
            // Le trousseau se lit hors du fil de l'interface, après chaque geste ; une capture impose son état et ne lit rien.
            guard poses == nil else { return }
            for c in RegistreConnecteurs.livres { for k in c.cles { await settings.rafraichirPose(k) } }
            await bibliotheque.connexionsApp.relire()
        }
    }

    private func choisir(_ id: IdConnecteur) {
        navigation.fiche = Self.idFiche(id)
        aRetirer = nil
        formulaire = nil
        brouillons = [:]
        bibliotheque.oublierConfirmation()
    }

    // MARK: La liste

    private var liste: some View {
        CarteReglages(etire: true) {
            EtiquetteReglage(titre: L("Connectés"), nombre: plan.connectes.count)
            if plan.connectes.isEmpty { phraseVide(L("Aucun compte connecté.")) }
            LignesReglage(elements: plan.connectes, choisi: { $0.id == choisi }) { l, premiere, apres in
                ligne(l, premiere: premiere, apresChoisie: apres)
            }
            EtiquetteReglage(titre: L("Disponibles"), nombre: plan.disponibles.count).padding(.top, 10)
            if plan.disponibles.isEmpty { phraseVide(L("Tout est connecté.")) }
            LignesReglage(elements: plan.disponibles, choisi: { $0.id == choisi }) { l, premiere, apres in
                ligne(l, premiere: premiere, apresChoisie: apres)
            }
            if !plan.jetons.isEmpty {
                EtiquetteReglage(titre: L("Jetons propres aux plugins"), nombre: plan.jetons.count).padding(.top, 10)
                LignesReglage(elements: plan.jetons) { jeton, premiere, _ in
                    LigneReglage(gabarit: .liste, premiere: premiere) {
                        NomSousReglage(nom: jeton.nom, sous: jeton.probleme ?? jeton.sous, ambre: !jeton.pose, point: !jeton.pose)
                    } droite: {
                        BoutonReglage(titre: L("Ouvrir le plugin")) {
                            navigation.aller(CibleReglages(.plugins, fiche: "plugin:\(jeton.pluginId)",
                                                           sousPage: .exemplaires(pluginId: jeton.pluginId)))
                        }
                    }
                    .reglage(ReglageId("connexions.\(jeton.id)"))
                }
            }
            Spacer(minLength: 8)
        }
    }

    private func phraseVide(_ phrase: String) -> some View {
        Text(verbatim: phrase).font(TypoReglages.sous).foregroundStyle(j.muet).padding(.horizontal, 18).padding(.vertical, 6)
    }

    private func ligne(_ l: PlanBibliotheque.Ligne, premiere: Bool, apresChoisie: Bool) -> some View {
        let estChoisie = l.id == choisi
        return Button { choisir(l.id) } label: {
            LigneReglage(gabarit: .liste, premiere: premiere, choisie: estChoisie, apresChoisie: apresChoisie) {
                HStack(spacing: 12) {
                    PastilleConnecteur(lettre: l.lettre, couleur: l.couleur)
                    NomSousReglage(nom: l.nom, sous: l.sous)
                }
            } droite: {
                EtatConnecteurVue(etat: l.etat)
            }
        }
        .buttonStyle(.plain)
        .glisse(id: l.id, dans: espaceLignes)
        .id(Self.idFiche(l.id))
        .accessibilityLabel(Text(verbatim: "\(l.nom), \(l.etat.libelle), \(l.sous)"))
        .accessibilityAddTraits(estChoisie ? .isSelected : [])
        // L'identifiant d'avant la refonte (`connexions.compte:spotify`) : la ligne du compte mène toujours à ses gestes.
        .reglage(ReglageId("connexions.compte:\(l.id.rawValue)"))
    }

    // MARK: La fiche

    @ViewBuilder private var fiche: some View {
        if let id = choisi, let f = plan.fiche(id) {
            FicheReglage(titre: f.nom, origine: f.origine) {
                DuoReglage(lignes: [
                    (libelle: L("État"), valeur: f.etat.libelle),
                    (libelle: L("Par"), valeur: f.par),
                    (libelle: L("Secret"), valeur: f.secret),
                ])
                avis(f)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: L("Ce qu'il permet")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
                    Text(verbatim: f.permet).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                }
                usagers(f)
                if formulaire == f.id, f.mode == .formulaire || f.etat.branche { champs(f) }
            } actions: {
                gestes(f)
            }
            .id(f.id)
        }
    }

    /// L'avis de la fiche, un seul à la fois, dans l'ordre où il prime : la confirmation du retrait, ce qui vient de se
    /// passer, l'échec d'un geste, le problème du compte, l'attente du navigateur.
    @ViewBuilder private func avis(_ f: PlanBibliotheque.Fiche) -> some View {
        let noms = PlanBibliotheque.enumeration(f.usagers.map(\.nom))
        if aRetirer == f.id {
            VStack(alignment: .leading, spacing: 10) {
                AvisReglage(titre: L("Retirer \(f.nom) ?"), phrase: noms.isEmpty
                            ? L("Le secret est effacé du trousseau.")
                            : L("\(noms) s'arrêtent tout de suite et diront « connexion retirée ». Le secret est effacé du trousseau."))
                HStack(spacing: 8) {
                    BoutonReglage(titre: L("Annuler")) { aRetirer = nil }.reglage("connexions.annulerRetrait")
                    BoutonReglage(titre: L("Retirer \(f.nom)"), style: .plein) {
                        let id = f.id
                        aRetirer = nil
                        formulaire = nil
                        Task { await bibliotheque.retirer(id) }
                    }
                    .reglage("connexions.confirmerRetrait")
                }
            }
            .apparition(.remontee())
        } else if let c = bibliotheque.confirmation, c.id == f.id {
            switch c {
            case .connecte:
                ConfirmationReglage(titre: L("Connecté"), phrase: noms.isEmpty ? L("Le compte est prêt.") : L("\(noms) repartent.")) { EmptyView() }
                    .apparition(.remontee())
            case .retire:
                AvisReglage(titre: L("Retiré"), phrase: noms.isEmpty ? L("Le secret est effacé.")
                            : L("Le secret est effacé. \(noms) attendent une nouvelle connexion."))
                    .apparition(.remontee())
            case .navigateur:
                ConfirmationReglage(titre: L("Navigateur ouvert"), phrase: L("Termine l'autorisation dans le navigateur.")) { EmptyView() }
                    .apparition(.remontee())
            }
        } else if let echec = bibliotheque.echecs[f.id] {
            AvisReglage(titre: L("Pas connecté"), phrase: echec).apparition(.fondu)
        } else if let probleme = f.probleme {
            AvisReglage(titre: f.etat == .aReconnecter ? L("À reconnecter") : L("La connexion a échoué"), phrase: probleme)
                .apparition(.fondu)
        } else if f.attente {
            AvisReglage(titre: L("En attente du navigateur"), phrase: PlanBibliotheque.phraseAttente).apparition(.fondu)
        }
    }

    @ViewBuilder private func usagers(_ f: PlanBibliotheque.Fiche) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: L("Les plugins qui s'en servent")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            if f.usagers.isEmpty {
                Text(verbatim: PlanBibliotheque.phraseAucunUsager).font(TypoReglages.corps).foregroundStyle(j.muet)
            }
            ForEach(f.usagers) { u in
                Button { navigation.aller(CibleReglages(.plugins, fiche: u.id)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        // Le nom ne se coupe jamais (« Rendez-vous Square ») : c'est l'usage qui passe à la ligne.
                        Text(verbatim: u.nom).font(TypoReglages.nom).foregroundStyle(j.texte).lineLimit(1).fixedSize()
                        Spacer(minLength: 4)
                        Text(verbatim: u.usage).font(TypoReglages.sous).foregroundStyle(j.muet)
                            .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: L("\(u.nom), \(u.usage), ouvrir sa fiche")))
                .reglage("connexions.usager")
            }
        }
    }

    // MARK: Connecter : les champs, dans la fiche

    private func champs(_ f: PlanBibliotheque.Fiche) -> some View {
        let rien = f.champs.allSatisfy { (brouillons[$0.cle] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(f.champs) { c in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: c.libelle).font(TypoReglages.sous).foregroundStyle(j.muet)
                    if c.secret {
                        ChampSecretReglage(indication: estPose(c.cle) ? L("posé · coller pour remplacer") : c.indication,
                                           texte: brouillon(c.cle)) { enregistrer(f) }
                    } else {
                        ChampReglage(indication: c.indication, texte: brouillon(c.cle)) { enregistrer(f) }
                    }
                }
                .reglage(ReglageId("connexions.champ.\(c.cle.rawValue)"))
            }
            HStack(spacing: 8) {
                BoutonReglage(titre: L("Annuler")) { formulaire = nil; brouillons = [:] }
                BoutonReglage(titre: L("Enregistrer"), style: .plein) { enregistrer(f) }.disabled(rien)
                    .reglage("connexions.enregistrer")
            }
            if let note = f.note {
                Text(verbatim: note).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            }
            if let adresse = f.adresseRetour, f.mode != .formulaire || f.champs.contains(where: { !$0.secret }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: L("Adresse de retour à inscrire chez le service :")).font(TypoReglages.sous).foregroundStyle(j.muet)
                    Text(verbatim: adresse).font(TypoReglages.corps).foregroundStyle(j.texte)
                        .lineLimit(1).fixedSize().textSelection(.enabled)
                }
            }
        }
        .apparition(.fondu)
    }

    private func brouillon(_ k: SecretKey) -> Binding<String> {
        Binding(get: { brouillons[k] ?? "" }, set: { brouillons[k] = $0 })
    }

    private func estPose(_ k: SecretKey) -> Bool { poses?[k] ?? settings.isSet(k) }

    private func enregistrer(_ f: PlanBibliotheque.Fiche) {
        if bibliotheque.enregistrer(f.id, valeurs: brouillons, dejaPose: { estPose($0) }) {
            brouillons = [:]
            formulaire = nil
        }
    }

    // MARK: Les gestes

    @ViewBuilder private func gestes(_ f: PlanBibliotheque.Fiche) -> some View {
        // Les champs ouverts portent déjà « Enregistrer » et « Annuler » : le geste qui les a ouverts ne se répète pas dessous.
        ForEach(Array(f.gestes.enumerated()), id: \.offset) { _, g in
            if formulaire == f.id, g == .connecter || g == .reconnecter { EmptyView() } else { bouton(g, f) }
        }
        // Sous un compte qu'on connecte dans le navigateur, on peut encore coller ce qu'il faut (l'identifiant d'application).
        if case .navigateur = f.mode, formulaire != f.id, !f.attente {
            BoutonReglage(titre: L("Coller un identifiant"), style: .discret) { bibliotheque.oublierConfirmation(); formulaire = f.id }
                .reglage("connexions.coller")
        }
    }

    private func bouton(_ g: PlanBibliotheque.Geste, _ f: PlanBibliotheque.Fiche) -> some View {
        Group {
            switch g {
            case .connecter:
                BoutonReglage(titre: f.mode == .formulaire ? L("Connecter \(f.nom)") : L("Se connecter à \(f.nom)"),
                              style: f.principal == .connecter ? .plein : .doux) { connecter(f) }
                    .reglage("connexions.connecter")
            case .reconnecter:
                BoutonReglage(titre: L("Reconnecter"), style: f.principal == .reconnecter ? .plein : .doux) { connecter(f) }
                    .reglage("connexions.reconnecter")
            case .retirer:
                BoutonReglage(titre: L("Retirer"), style: .lien) { aRetirer = f.id; formulaire = nil }
                    .reglage("connexions.retirer")
            case .annulerConnexion:
                BoutonReglage(titre: L("Annuler la connexion")) { bibliotheque.annulerConnexion(f.id) }
                    .reglage("connexions.annulerConnexion")
            case .reautoriserPar(let nom):
                BoutonReglage(titre: L("Ré-autoriser par \(nom)")) { Task { await bibliotheque.reautoriser(f.id) } }
                    .reglage("connexions.reautoriser")
            }
        }
    }

    private func connecter(_ f: PlanBibliotheque.Fiche) {
        aRetirer = nil
        bibliotheque.oublierConfirmation()
        switch f.mode {
        case .formulaire: formulaire = formulaire == f.id ? nil : f.id; brouillons = [:]
        case .navigateur: bibliotheque.connecterParLApplication(f.id)
        }
    }
}

// MARK: - Petites pièces

/// La pastille d'un connecteur : sa lettre sur la couleur du service (une seule source, `Connecteur.lettre/couleur`).
struct PastilleConnecteur: View {
    let lettre: String
    let couleur: UInt32
    var taille: CGFloat = 34

    var body: some View {
        RoundedRectangle(cornerRadius: taille * 0.26, style: .continuous)
            .fill(Color(rgb: couleur))
            .frame(width: taille, height: taille)
            .overlay {
                Text(verbatim: lettre).font(Typo.inter(taille * 0.41, graisse: .bold)).foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// « ● Connecté » (mousse), « ● À reconnecter » (ambre), « ● Disponible » (muet).
struct EtatConnecteurVue: View {
    @Environment(\.jetonsReglages) private var j
    let etat: PlanBibliotheque.Etat

    var body: some View {
        let couleur: Color = switch etat {
        case .connecte: j.mousse
        case .aReconnecter: j.ambre
        case .disponible: j.muet
        }
        HStack(spacing: 6) {
            Circle().fill(etat == .disponible ? j.discret : couleur).frame(width: 7, height: 7)
            Text(verbatim: etat.libelle).font(Typo.inter(11.5, graisse: .semibold)).foregroundStyle(couleur)
        }
        .fixedSize()
    }
}

extension Color {
    /// Une couleur 0xRRGGBB (la marque d'un service, pas un jeton du thème).
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
