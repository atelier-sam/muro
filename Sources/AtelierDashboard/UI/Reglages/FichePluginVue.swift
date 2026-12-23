import SwiftUI
import MonitorEngine

// MARK: - La fiche d'une unité : plugin du dossier ou unité du registre (PLAN §1.10, D-R5 à D-R9)
//
// UNE fiche pour tout (demande : « les plugins livrés sont des plugins officiels comme les autres : même fiche, même version, mêmes
// réglages »). Ce que la fiche dit vient de `PlanPlugins.Fiche` (pur, testé) ; ce fichier le pose avec les primitives et branche
// les gestes sur les modèles qui existaient déjà : `ModelePlugins` (approuver, refuser, couper, oublier, relire) pour un plugin
// du dossier, `SettingsStore.ajouterUnite` / `retirerUnite` pour une unité facultative.
//
// L'ACCORD porte sur ce que la personne VOIT ici : le programme lancé, ses fichiers empreints, les actions qu'il pourra demander
// d'ouvrir, ses jetons et ses commandes (`PlanApprobationPlugin`). Rien de cela n'est replié : approuver est un geste qu'on fait
// en lisant. Seul le jargon de la garde (« Détails pour le développement ») est fermé.
//
// Tout texte qui vient d'un plugin passe par `TextePlugin.assainir` (déjà fait par les plans) et se pose en `Text(verbatim:)`.

struct FichePluginVue: View {
    let fiche: PlanPlugins.Fiche
    /// L'entrée du plugin du dossier (la première de ses exemplaires) ; `nil` pour une unité du registre.
    let entree: EntreePlugin?
    var modele: ModelePlugins
    @Bindable var settings: SettingsStore
    @Bindable var navigation: NavigationReglages
    /// Pour les captures : l'instant dont la fraîcheur est jugée.
    var maintenant: Date = Date()

    @State private var detailsOuverts = false
    /// La case « passer devant en cas de panne » de l'écran d'approbation : ÉTEINTE par défaut. Elle n'est enregistrée que par
    /// « Approuver », avec l'accord.
    @State private var alerteEchecDemandee = false
    /// V1.9 : la case « J'accepte une version plus ancienne », posée seulement quand la version proposée DESCEND. ÉTEINTE par
    /// défaut : le geste est explicite, et le modèle le refuse de toute façon sans elle.
    @State private var descenteAcceptee = false
    /// « Approuver » est parti et n'a pas encore répondu (le dossier est relu et haché d'abord : jusqu'à une seconde). Le
    /// bouton le dit (« Approbation… ») au lieu de rester inerte sous le doigt.
    @State private var approbationEnCours = false
    /// L'approbation vient de RÉUSSIR dans cette fiche : la confirmation (coche + suite) reste jusqu'à ce qu'on change de fiche.
    @State private var vientDetreApprouve = false
    @Environment(\.jetonsReglages) private var j
    /// Le mur, pour dire où le plugin approuvé est arrivé et y mener (« Placer sur le mur »).
    let mur: ModeleDispositionMur

    init(fiche: PlanPlugins.Fiche, entree: EntreePlugin?, modele: ModelePlugins, settings: SettingsStore,
         navigation: NavigationReglages, mur: ModeleDispositionMur = .partage, maintenant: Date = Date(),
         alerteEchecDemandee: Bool = false, descenteAcceptee: Bool = false, detailsOuverts: Bool = false,
         vientDetreApprouve: Bool = false) {
        self.fiche = fiche; self.entree = entree; self.modele = modele; self.settings = settings
        self.navigation = navigation; self.mur = mur; self.maintenant = maintenant
        _alerteEchecDemandee = State(initialValue: alerteEchecDemandee)
        _descenteAcceptee = State(initialValue: descenteAcceptee)
        _detailsOuverts = State(initialValue: detailsOuverts)
        _vientDetreApprouve = State(initialValue: vientDetreApprouve)
    }

    // MARK: Après « Approuver »

    /// Ce que la confirmation dit, selon où le widget du plugin est arrivé. PURE (`ConfirmationApprobationTests`).
    /// `page` : la page de sa pose principale ; `nil` = le plugin n'a rien posé sur le mur (pas de widget).
    static func suiteApprobation(page: PageMur?) -> (phrase: String, placer: Bool) {
        switch page {
        case .masque?: (L("Il attend hors du mur : choisis sa page et sa place."), true)
        case .premiere?, .seconde?: (L("Il reprend sa place sur la \(page!.libelle.lowercased())."), false)
        case nil: (L("Il tourne. Il n'a rien à montrer sur le mur."), false)
        }
    }

    private var refPrincipale: WidgetRef? {
        guard case .dossier(let pluginId) = fiche.genre else { return nil }
        return .pluginPrincipal(pluginId)
    }

    @ViewBuilder private var confirmation: some View {
        if vientDetreApprouve, let ref = refPrincipale {
            let suite = Self.suiteApprobation(page: mur.disposition.pose(ref)?.page)
            ConfirmationReglage(titre: L("Approuvé"), phrase: suite.phrase) {
                if suite.placer {
                    BoutonReglage(titre: L("Placer sur le mur"), style: .plein) { navigation.placerSurLeMur(ref) }
                        .reglage("plugins.placerSurLeMur")
                }
            }
            .apparition(.remontee())
        }
    }

    private var approbation: PlanApprobationPlugin? { entree.map { PlanApprobationPlugin.calculer($0) } }

    var body: some View {
        FicheReglage(titre: fiche.nom, origine: fiche.origine, version: fiche.version ?? L("refusé"),
                     versionTon: fiche.version == nil ? .refus : .normal,
                     legende: fiche.version == nil ? nil : fiche.legende) {
            confirmation
            if let avis = fiche.avis { AvisReglage(titre: avis.titre, phrase: avis.phrase).apparition(.fondu) }
            ForEach(Array(fiche.phrases.enumerated()), id: \.offset) { _, phrase in phraseAmbre(phrase) }
            if !fiche.duo.isEmpty {
                DuoReglage(lignes: fiche.duo.map { (libelle: $0.libelle, valeur: $0.valeur) })
            }
            if !fiche.connecteurs.isEmpty { utiliseConnecteurs }
            if let plan = approbation, let entree { corpsDuDossier(plan, entree) }
            if case .natif(_, let optionnelle, let ajoutee) = fiche.genre, optionnelle, !ajoutee {
                Text(verbatim: L("Livré avec l'app, mais pas installé d'office : l'ajouter lui rend sa place sur le mur, quand il en a une, et ses réglages."))
                    .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            }
            if !fiche.reglages.isEmpty { pagesDeReglages }
            if !fiche.details.isEmpty {
                DepliantReglage(titre: L("Détails pour le développement"), ouvert: $detailsOuverts) {
                    DuoReglage(lignes: fiche.details.map { (libelle: $0.libelle, valeur: $0.valeur) })
                }
            }
        } actions: {
            ForEach(Array(fiche.gestes.enumerated()), id: \.offset) { _, geste in
                let attend = Self.nomDuGeste(geste) == "approuver" && approbationEnCours
                BoutonReglage(titre: attend ? L("Approbation…") : geste.libelle, style: geste.estPrincipal ? .plein : .doux) { faire(geste) }
                    .disabled(attend || !possible(geste))
                    .reglage(ReglageId("plugins.geste.\(Self.nomDuGeste(geste))"))
            }
        }
        .porte(.reglagesBlocs, value: [detailsOuverts, descenteAcceptee, alerteEchecDemandee, approbationEnCours, vientDetreApprouve])
        // L'écran d'approbation qui cède à la fiche d'un plugin qui tourne (l'état change pendant que « Approuver » attend
        // encore sa réponse, dans une autre transaction que `vientDetreApprouve`) : il se replie au lieu de sauter.
        .porte(.reglagesBlocs, value: approbation?.etat)
    }

    // MARK: Les gestes

    static func nomDuGeste(_ g: PlanPlugins.Geste) -> String {
        switch g {
        case .approuver: "approuver"
        case .refuser: "refuser"
        case .desactiver: "desactiver"
        case .activer: "activer"
        case .revenirSurRefus: "revenirSurRefus"
        case .oublier: "oublier"
        case .relire: "relire"
        case .ajouter: "ajouter"
        case .retirer: "retirer"
        }
    }

    private func possible(_ geste: PlanPlugins.Geste) -> Bool {
        guard let plan = approbation else { return true }
        switch geste {
        case .approuver: return plan.peutApprouver && entree?.empreinte != nil && (plan.descente == nil || descenteAcceptee)
        case .refuser: return entree?.empreinte != nil
        case .relire: return plan.etat == .approuve
        default: return true
        }
    }

    private func faire(_ geste: PlanPlugins.Geste) {
        switch fiche.genre {
        case .natif(let id, _, _):
            switch geste {
            case .ajouter: settings.ajouterUnite(id)
            case .retirer: settings.retirerUnite(id, facultatives: RegistreUnites.versionsDuProduit.filter { !$0.dOffice }.map(\.id))
            default: break
            }
        case .dossier(let pluginId):
            switch geste {
            case .approuver:
                if let entree, let vue = entree.empreinte, let plan = approbation {
                    let alerte = alerteEchecDemandee, descente = plan.descente != nil && descenteAcceptee
                    approbationEnCours = true
                    Task {
                        let reussi = await modele.approuver(pluginId, vue: vue, alerteEchec: alerte, accepterDescente: descente)
                        approbationEnCours = false
                        // Un refus (le plugin a changé pendant la lecture…) se dit déjà par l'avertissement ambre de la page.
                        vientDetreApprouve = reussi
                    }
                }
            case .refuser: Task { await modele.refuser(pluginId) }
            case .desactiver: Task { await modele.regler(pluginId, actif: false) }
            case .activer: Task { await modele.regler(pluginId, actif: true) }
            case .revenirSurRefus, .oublier: Task { await modele.oublier(pluginId) }
            case .relire: Task { await modele.lire([pluginId]) }
            case .ajouter, .retirer: break
            }
        }
    }

    // MARK: Les pages de réglages que la fiche ouvre

    private var pagesDeReglages: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: L("Réglages")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            ForEach(fiche.reglages, id: \.id) { page in
                Button { navigation.sousPage = page } label: {
                    HStack(spacing: 12) {
                        IconeReglageVue(icone: page.icone).foregroundStyle(j.muet)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: page.titre).font(TypoReglages.nom).foregroundStyle(j.texte)
                            Text(verbatim: page.resume).font(TypoReglages.sous).foregroundStyle(j.muet)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Text(verbatim: "›").font(Typo.inter(16)).foregroundStyle(j.discret)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(j.rail, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: L("Réglages : \(page.titre)")))
                .reglage(ReglageId("plugins.page.\(page.id)"))
            }
        }
    }

    // MARK: Un plugin du dossier

    @ViewBuilder
    private func corpsDuDossier(_ plan: PlanApprobationPlugin, _ entree: EntreePlugin) -> some View {
        if plan.demandeAccord {
            approbationDetaillee(plan, entree)
        } else if plan.etat == .approuve || plan.etat == .desactive {
            fonctionnement(plan, entree)
        } else if plan.etat == .invalide {
            // L'avis dit le premier problème ; les autres suivent.
            ForEach(Array(plan.problemes.dropFirst().enumerated()), id: \.offset) { _, p in phraseAmbre(p) }
        }
    }

    /// L'écran d'approbation, dans la fiche : tout ce que le plugin fera, avant le bouton.
    private func approbationDetaillee(_ plan: PlanApprobationPlugin, _ entree: EntreePlugin) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // La boîte d'avis (en haut de la fiche) dit déjà ce qui a changé : la liste ne le redit que si l'avis manquait.
            if plan.etat == .suspendu, fiche.avis == nil {
                ForEach(Array(plan.changements.enumerated()), id: \.offset) { _, c in
                    Text(verbatim: c).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                }
            }
            // V5 : ce qui s'ajoute depuis l'accord, EN PREMIER et en rouge (décision 5) ; le reste suit, à relire en entier.
            if !plan.ajouts.isEmpty { blocAjouts(plan.ajouts) }
            bloc(L("Ce qu'il montre"), [plan.affichage, plan.place].compactMap { $0 })
            bloc(L("Ce qui est lancé ou lu"), plan.lancement)
            if let commande = plan.commande {
                Text(verbatim: commande).font(Typo.inter(11.5, chiffresAlignes: true)).foregroundStyle(j.texte)
                    .textSelection(.enabled).lineLimit(5)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            fichiers(plan)
            bloc(L("Ce qu'il pourra demander d'ouvrir"), plan.actions)
            if !plan.jetons.isEmpty { bloc(L("Les jetons qu'il utilisera"), plan.jetons) }
            if !plan.points.isEmpty { bloc(L("Ce qu'il fera avec la musique"), plan.points) }
            if !plan.commandes.isEmpty { bloc(L("Les commandes qu'il pourra envoyer"), plan.commandes) }
            ligneInterrupteur(titre: L("Passer devant le mur en cas de panne"), phrase: plan.alerteEchec,
                              estAllume: $alerteEchecDemandee, id: "plugins.alerteEchecDemandee")
            ForEach(Array(plan.problemes.enumerated()), id: \.offset) { _, p in phraseAmbre(p) }
            if let phrase = plan.phraseCaseDescente {
                ligneInterrupteur(titre: L("Une version plus ancienne que ton accord"), phrase: phrase,
                                  estAllume: $descenteAcceptee, id: "plugins.descenteAcceptee")
            }
        }
    }

    private func fichiers(_ plan: PlanApprobationPlugin) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: L("Fichiers empreints (SHA-256)")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            Text(verbatim: L("Si l'un d'eux change, le plugin est suspendu et tu dois le réapprouver."))
                .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            if let m = plan.empreinteManifeste { ligneFichier(nom: "plugin.json", empreinte: m) }
            ForEach(plan.fichiers, id: \.chemin) { f in ligneFichier(nom: f.nom, empreinte: f.empreinte) }
            if plan.fichiers.isEmpty, plan.commande != nil { phraseAmbre(L("Aucun programme n'a pu être empreint.")) }
        }
    }

    private func ligneFichier(nom: String, empreinte: String) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: empreinte).font(Typo.inter(11.5, chiffresAlignes: true)).foregroundStyle(j.muet)
            Text(verbatim: nom).font(TypoReglages.puce).foregroundStyle(j.texte).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    /// Un plugin approuvé ou coupé : ce qu'il vient de répondre, ce qu'il peut demander, et la case d'alerte.
    private func fonctionnement(_ plan: PlanApprobationPlugin, _ entree: EntreePlugin) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Un plugin à réglages : l'état de lecture est celui de CHAQUE exemplaire, dans sa page. Sans réglages, c'est ici.
            if fiche.reglages.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: etatDeLecture(entree)).font(TypoReglages.corps)
                        .foregroundStyle(etatDeLectureEstBon(entree) ? j.muet : j.ambre)
                        .fixedSize(horizontal: false, vertical: true)
                    if let derniere = entree.lecture.echec {
                        Text(verbatim: derniere).font(TypoReglages.sous).foregroundStyle(j.ambre)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            bloc(L("Ce qu'il peut demander d'ouvrir"), plan.actions)
            if !plan.jetons.isEmpty { bloc(L("Les jetons qu'il utilise"), plan.jetons) }
            if !plan.points.isEmpty { bloc(L("Ce qu'il fait avec la musique"), plan.points) }
            if !plan.commandes.isEmpty { bloc(L("Les commandes qu'il peut envoyer"), plan.commandes) }
            ligneInterrupteur(
                titre: L("Passer devant le mur en cas de panne"), phrase: plan.alerteEchec,
                estAllume: Binding(get: { entree.alerteEchec },
                                   set: { v in Task { await modele.regler(entree.pluginId, alerteEchec: v) } }),
                id: "plugins.alerteEchec", actif: plan.etat == .approuve)
            actionsDemandees(entree)
        }
    }

    @ViewBuilder private func actionsDemandees(_ entree: EntreePlugin) -> some View {
        let lues = PlanApprobationPlugin.actionsDemandees(entree)
        if !lues.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: L("Demandées par sa dernière réponse")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
                ForEach(Array(lues.enumerated()), id: \.offset) { _, a in
                    if a.accordee {
                        Text(verbatim: L("« \(a.libelle) » : accordée")).font(TypoReglages.corps).foregroundStyle(j.texte)
                    } else {
                        phraseAmbre(L("« \(a.libelle) » : refusée. \(a.phraseRefus ?? "")"))
                    }
                }
            }
        }
    }

    // MARK: L'état de lecture (celui de l'ancienne carte)

    private func presentation(_ e: EntreePlugin) -> PresentationPlugin? { e.presentation(maintenant: maintenant) }

    private func etatDeLectureEstBon(_ e: EntreePlugin) -> Bool {
        if case .donnees? = presentation(e)?.affichage { return true }
        return false
    }

    private func etatDeLecture(_ e: EntreePlugin) -> String {
        guard e.approbation == .approuve else { return L("Coupé : aucune lecture.") }
        guard let p = presentation(e) else { return L("Première lecture en cours…") }
        switch p.affichage {
        case .enAttente:
            return L("Première lecture en cours…")
        case .donnees:
            let age = p.epoch.map { max(0, Int(maintenant.timeIntervalSince1970) - $0) } ?? 0
            return L("Répond : dernière réponse il y a \(FraicheurPlugin.dureeEnPhrase(age)).")
        case .muet(let phrase, _):
            return phrase + L(" : il est grisé sur le mur.")
        }
    }

    // MARK: Les connecteurs qu'il utilise

    /// « Utilise : Square (connecté) › » : chaque connecteur mène à sa fiche dans Connexions (où le reconnecter ou le retirer).
    private var utiliseConnecteurs: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: L("Utilise")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(fiche.connecteurs.enumerated()), id: \.offset) { _, lien in
                    if let id = lien.id {
                        Button { navigation.aller(CibleReglages(.connexions, fiche: ReglagesConnexionsVue.idFiche(id))) } label: {
                            Text(verbatim: "\(lien.libelle) ›").font(TypoReglages.valeurMot).foregroundStyle(j.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: L("Utilise \(lien.libelle), ouvrir sa fiche dans Connexions")))
                        .reglage(ReglageId("plugins.connecteur.\(id.rawValue)"))
                    } else {
                        Text(verbatim: lien.libelle).font(TypoReglages.valeurMot).foregroundStyle(j.texte)
                    }
                }
            }
        }
    }

    // MARK: Petits blocs

    private func bloc(_ titre: String, _ lignes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                Text(verbatim: l).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Ce qui s'ajoute depuis l'accord : le titre et chaque capacité en rouge, précédée d'un « + » (la couleur seule ne se lit
    /// pas par tout le monde).
    private func blocAjouts(_ lignes: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: L("Ce qui s'ajoute depuis ton accord")).font(TypoReglages.etiquette).foregroundStyle(j.danger)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                Text(verbatim: "+ \(l)").font(TypoReglages.corps).foregroundStyle(j.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plugins.ajoutsDepuisAccord")
    }

    /// Un problème : le point ambre et la phrase, jamais un fond (le fond d'ambre est celui de l'avis, une fois par fiche).
    private func phraseAmbre(_ phrase: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            PointAmbre()
            Text(verbatim: phrase).font(TypoReglages.corps).foregroundStyle(j.ambre).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ligneInterrupteur(titre: String, phrase: String, estAllume: Binding<Bool>, id: String, actif: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: titre).font(TypoReglages.nom).foregroundStyle(j.texte)
                Text(verbatim: phrase).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            InterrupteurReglage(estAllume: estAllume, libelle: titre)
        }
        .opacity(actif ? 1 : 0.55).disabled(!actif)
        .reglage(ReglageId(id))
    }
}
