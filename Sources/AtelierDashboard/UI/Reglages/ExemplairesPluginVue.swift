import SwiftUI
import MonitorEngine

// MARK: - Réglages d'un plugin > Exemplaires : les exemplaires d'un plugin et le formulaire « Ajouter un exemplaire » (V1 §1.1)
//
// Un plugin de schéma 2 déclare des RÉGLAGES (une adresse, une entité, un seuil…) : la personne en fait des
// exemplaires, chacun avec ses valeurs et sa place sur le mur (deux lampes = deux exemplaires du même plugin).
// La vue ne connaît aucun plugin : le formulaire est généré depuis le schéma (`PlanFormulaireExemplaire`, pur et testé).
//
// Une ADRESSE saisie ici est le seul site que cet exemplaire pourra joindre en plus de ceux que le manifeste nomme :
// l'aperçu sous le champ le dit AVANT l'ajout (« Ce plugin pourra joindre « nas.local:8123 »… »).
//
// Tout texte du plugin (libellés, valeurs par défaut) est assaini par le plan puis posé en `Text(verbatim:)`.
//
// Refonte (PLAN §1.10) : une carte de lignes, le formulaire dans une seconde carte ; les champs, interrupteurs et menus sont ceux
// de la fenêtre. Le plan et le modèle n'ont pas bougé.

struct ExemplairesPluginVue: View {
    let plugin: String
    let manifeste: ManifestePlugin
    let entrees: [EntreePlugin]
    var modele: ModelePlugins
    var formulaires: FormulairesExemplaire
    var maintenant: Date = Date()
    @Environment(\.jetonsReglages) private var j

    var body: some View {
        VStack(spacing: 18) {
            CarteReglages {
                EtiquetteReglage(titre: L("Exemplaires"), nombre: entrees.count)
                LignesReglage(elements: entrees) { e, premiere, _ in ligne(e, premiere: premiere) }
                if formulaires.brouillon(plugin) == nil, entrees.count < ExemplairePlugin.maxParPlugin {
                    HStack {
                        BoutonReglage(titre: L("Ajouter un exemplaire")) { formulaires.ouvrir(plugin: plugin) }
                            .reglage("exemplaires.ajouter")
                        Spacer()
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .apparition(.fondu)
                }
            }
            if let brouillon = formulaires.brouillon(plugin) {
                formulaire(brouillon).apparition(.remontee())
            }
        }
        // Le formulaire qui s'ouvre ou se ferme et un exemplaire qui arrive ou part (audit V1a) : au-dessus des `if`.
        .porte(.pluginsExemplaires, value: [formulaires.estOuvert(plugin) ? 1 : 0, entrees.count])
    }

    // MARK: Une ligne par exemplaire

    private func ligne(_ e: EntreePlugin, premiere: Bool) -> some View {
        let stocke = modele.exemplaires.de(plugin: plugin).contains { $0.id == e.exemplaire.id }
        let bon = etatEstBon(e)
        let sous = [phraseEtat(e), e.lecture.echec].compactMap { $0 }.joined(separator: " · ")
        return LigneReglage(premiere: premiere) {
            NomSousReglage(nom: e.exemplaire.nomAffiche, sous: sous, ambre: !bon, point: !bon)
        } droite: {
            HStack(spacing: 8) {
                selecteurVariante(e)
                // Fermé quand une version plus récente du plugin a écrit ces réglages : on ne retouche pas ce qu'on ne connaît pas
                // (V1.9). Le modèle refuse aussi (`modifierExemplaire`) ; ce bouton absent n'est que la politesse de la vue.
                if case .plusRecent = e.etatExemplaire {} else {
                    BoutonReglage(titre: L("Régler")) {
                        formulaires.ouvrir(retouche: e.exemplaire, sites: modele.sitesDesJetons(plugin: plugin, id: e.exemplaire.id))
                    }
                        .reglage("exemplaires.regler")
                }
                if stocke {
                    BoutonReglage(titre: L("Retirer"), style: .lien) {
                        _ = modele.retirerExemplaire(plugin: plugin, id: e.exemplaire.id)
                        modele.variantesMaison.oublier(e.id)
                    }
                    .help(L("Retire cet exemplaire et ses réglages ; sa place sur le mur reste réservée"))
                    .reglage("exemplaires.retirer")
                }
            }
        }
        .reglage("exemplaires.exemplaire")
    }

    /// Les variantes de lampe que la dernière réponse de cet exemplaire propose (l'union de ce que chaque lampe accepte), dans
    /// l'ordre des variantes ; vide si l'exemplaire ne décrit aucune lampe (pas de sélecteur, rien à choisir).
    static func variantesProposees(_ elements: [ElementRiche]) -> [VarianteRiche] {
        var acceptees: Set<VarianteRiche> = []
        for element in elements {
            if case .variateur(let variantes, _, _, _) = element.genre { acceptees.formUnion(variantes) }
        }
        return VarianteRiche.allCases.filter { acceptees.contains($0) }
    }

    /// « Lampes : Automatique / Remplissage / Détaillée / Interrupteur » : la variante de CET exemplaire, comme la taille de sa
    /// carte. « Automatique » = la première que le plugin accepte et qui tient dans la tuile.
    @ViewBuilder
    private func selecteurVariante(_ e: EntreePlugin) -> some View {
        if case .donnees(let reponse)? = e.presentation(maintenant: maintenant)?.affichage {
            let proposees = Self.variantesProposees(reponse.commandesRiches)
            if !proposees.isEmpty {
                let choix = Binding<VarianteRiche?>(get: { modele.variantesMaison.preferee(pour: e.id) },
                                                    set: { modele.variantesMaison.choisir($0, pour: e.id) })
                MenuReglage(options: [(id: VarianteRiche?.none, titre: L("Lampes : automatique"))]
                                + proposees.map { (id: VarianteRiche?.some($0), titre: L("Lampes : \($0.libelle.lowercased())")) },
                            choix: choix, libelle: L("Lampes"))
                    .help(L("La forme des lampes de cet exemplaire sur le mur"))
                    .reglage("exemplaires.variante")
            }
        }
    }

    private func etatEstBon(_ e: EntreePlugin) -> Bool {
        guard e.etatExemplaire.estPret else { return false }
        if case .donnees? = e.presentation(maintenant: maintenant)?.affichage { return true }
        return false
    }

    private func phraseEtat(_ e: EntreePlugin) -> String {
        if case .aRegler(let manques) = e.etatExemplaire {
            return L("À régler : ") + manques.joined(separator: ", ") + L(". Rien n'est lancé.")
        }
        if let phrase = e.etatExemplaire.phraseDeVersion(nomExemplaire: e.exemplaire.nomAffiche) { return phrase }
        guard e.approbation == .approuve else { return L("Coupé : aucune lecture.") }
        guard let p = e.presentation(maintenant: maintenant) else { return L("Première lecture en cours…") }
        switch p.affichage {
        case .enAttente: return L("Première lecture en cours…")
        case .donnees:
            let age = p.epoch.map { max(0, Int(maintenant.timeIntervalSince1970) - $0) } ?? 0
            return L("Répond : dernière réponse il y a \(FraicheurPlugin.dureeEnPhrase(age)).")
        case .muet(let phrase, _): return phrase
        }
    }

    // MARK: Le formulaire

    private func formulaire(_ brouillon: BrouillonExemplaire) -> some View {
        let champs = PlanFormulaireExemplaire.champs(manifeste: manifeste, brouillon: brouillon)
        let sites = PlanFormulaireExemplaire.sitesJoignables(manifeste: manifeste, brouillon: brouillon)
        // Ce que le trousseau détient : lu sur l'entrée de l'exemplaire (observable), pas redemandé au trousseau à chaque frappe.
        let retouche = entrees.first { $0.exemplaire.id == brouillon.modifie }
        let poses = retouche?.jetonsPoses ?? []
        let jetons = PlanFormulaireExemplaire.champsJetons(
            manifeste: manifeste, brouillon: brouillon, poses: poses,
            connexions: retouche.map { modele.connexionsExemplaires.etats(de: $0.exemplaire) } ?? [:])
        return CarteReglages {
            EtiquetteReglage(titre: brouillon.modifie == nil ? L("Nouvel exemplaire") : L("Régler cet exemplaire"))
            LigneReglage(premiere: true) {
                NomSousReglage(nom: L("Nom"))
            } droite: {
                ChampReglage(indication: L("Salon"), texte: Binding(get: { formulaires.brouillon(plugin)?.nom ?? "" },
                                                                 set: { formulaires.nommer(plugin, $0) }), largeur: 260)
            }
            .reglage("exemplaires.nom")
            ForEach(PlanFormulaireExemplaire.refusGeneral(brouillon), id: \.self) { phrase in
                ProblemeReglage(texte: phrase, dansCarte: true)
            }
            ForEach(champs) { champ in
                LigneReglage {
                    NomSousReglage(nom: champ.libelle + (champ.requis ? " *" : ""), sous: champ.apercu?.phrase,
                                   ambre: champ.apercu.map { !$0.valide } ?? false)
                } droite: { saisie(champ) }
                .reglage(ReglageId("exemplaires.champ"))
                if let refus = champ.refus { ProblemeReglage(texte: refus, dansCarte: true) }
                if let aide = champ.aideVisible { NoteReglage(texte: aide, dansCarte: true) }
            }
            ForEach(jetons) { jeton in
                LigneReglage {
                    NomSousReglage(nom: jeton.libelle + (jeton.obligatoire ? " *" : ""), sous: jeton.phrase,
                                   ambre: jeton.ambre)
                } droite: {
                    if let c = jeton.connexion { connexion(jeton, c, brouillon: brouillon) } else { champJeton(jeton, brouillon: brouillon) }
                }
                .reglage(ReglageId("exemplaires.jeton"))
                if let phrase = jeton.refus ?? jeton.demande { ProblemeReglage(texte: phrase, dansCarte: true, erreur: jeton.refusDAdresse) }
                if let aide = jeton.aideVisible { NoteReglage(texte: aide, dansCarte: true) }
                if let phrase = jeton.sansAdresse { ProblemeReglage(texte: phrase, dansCarte: true) }
                if let phrase = jeton.enClair { ProblemeReglage(texte: phrase, dansCarte: true) }
            }
            if !sites.isEmpty {
                NoteReglage(texte: L("Sites joignables en plus de ceux du plugin : ") + sites.joined(separator: ", "), dansCarte: true)
            }
            HStack(spacing: 8) {
                Spacer()
                BoutonReglage(titre: L("Annuler")) { formulaires.fermer(plugin: plugin) }.reglage("exemplaires.annuler")
                BoutonReglage(titre: brouillon.modifie == nil ? L("Ajouter") : L("Enregistrer"), style: .plein) { enregistrer(brouillon) }
                    .disabled(!PlanFormulaireExemplaire.peutEnregistrer(brouillon))
                    .reglage("exemplaires.enregistrer")
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func saisie(_ champ: ChampFormulaire) -> some View {
        let lien = Binding(get: { formulaires.brouillon(plugin)?.saisies[champ.cle] ?? "" },
                           set: { formulaires.saisir(plugin, cle: champ.cle, $0) })
        switch champ.type {
        case .booleen:
            InterrupteurReglage(estAllume: Binding(get: { champ.valeur.isEmpty ? champ.indication == "true" : champ.valeur == "true" },
                                                   set: { lien.wrappedValue = $0 ? "true" : "false" }),
                                libelle: champ.libelle)
        case .choix:
            MenuReglage(options: [(id: "", titre: champ.indication.isEmpty ? L("Choisir…") : L("\(champ.indication) (défaut)"))]
                            + champ.choix.map { (id: $0, titre: $0) },
                        choix: lien, libelle: champ.libelle)
        case .texte, .nombre, .adresse:
            ChampReglage(indication: champ.indication, texte: lien, chasseFixe: champ.type == .adresse, largeur: 260)
        }
    }

    /// Un jeton : un champ MASQUÉ qui ne montre jamais la valeur (ni celle du trousseau, ni celle qu'on vient de taper).
    /// Posé : le champ vide GARDE le jeton, un jeton tapé le remplace, « Effacer » le retire du trousseau.
    @ViewBuilder
    private func champJeton(_ jeton: ChampJeton, brouillon: BrouillonExemplaire) -> some View {
        HStack(spacing: 8) {
            ChampSecretReglage(indication: jeton.indication,
                               texte: Binding(get: { formulaires.brouillon(plugin)?.saisies[jeton.cle] ?? "" },
                                              set: { formulaires.saisir(plugin, cle: jeton.cle, $0) }), largeur: 220, rappels: jeton.rappels)
            if jeton.pose, let id = brouillon.modifie {
                BoutonReglage(titre: L("Effacer"), style: .lien) { modele.effacerJeton(plugin: plugin, id: id, nom: jeton.nom) }
                    .help(L("Retire ce jeton du trousseau ; l'exemplaire ne sera plus lu tant qu'il n'est pas reposé"))
                    .reglage("exemplaires.effacerJeton")
            }
        }
    }

    /// Une connexion OAuth (V2 §2.4f) : rien à coller. Les trois boutons (« Se connecter », « Annuler la connexion »,
    /// « Déconnecter ») portent les mêmes noms que ceux de Réglages › Connexions pour Spotify : une même chose a le même
    /// visage. « Annuler » seul se confondait avec le bouton du formulaire, juste dessous, qui ferme sans enregistrer.
    @ViewBuilder
    private func connexion(_ jeton: ChampJeton, _ c: ConnexionChamp, brouillon: BrouillonExemplaire) -> some View {
        if let id = brouillon.modifie {
            switch c.etat {
            case .aEnregistrer:
                EmptyView()
            case .aFaire, .echec:
                BoutonReglage(titre: L("Se connecter")) { modele.connecter(plugin: plugin, id: id, nom: jeton.nom) }
                    .reglage("exemplaires.seConnecter")
            case .attente:
                BoutonReglage(titre: L("Annuler la connexion")) { modele.annulerConnexion(plugin: plugin, id: id, nom: jeton.nom) }
                    .reglage("exemplaires.annulerConnexion")
            case .connectee:
                BoutonReglage(titre: L("Déconnecter")) { Task { await modele.deconnecter(plugin: plugin, id: id, nom: jeton.nom) } }
                    .help(L("Retire les jetons de ce compte du trousseau ; l'exemplaire ne sera plus lu tant que tu ne te reconnectes pas"))
                    .reglage("exemplaires.deconnecter")
            }
        }
    }

    private func enregistrer(_ brouillon: BrouillonExemplaire) {
        let verdict: VerdictSaisie
        if let id = brouillon.modifie {
            verdict = modele.modifierExemplaire(plugin: plugin, id: id, nom: brouillon.nom, saisies: brouillon.saisies)
        } else {
            verdict = modele.ajouterExemplaire(plugin: plugin, nom: brouillon.nom, saisies: brouillon.saisies)
        }
        switch verdict {
        case .accepte: formulaires.fermer(plugin: plugin)
        case .refuse(let refus): formulaires.refuser(plugin, refus)
        }
    }
}
