import SwiftUI
import MonitorEngine

// MARK: - « Où est-elle ? » : l'adresse et la clé, essayées avant d'être écrites
//
// Les champs viennent du manifeste, la carte et la réponse de l'essai sont à côté. Un essai part d'un bouton (ou de Entrée), jamais
// d'une frappe. Rien n'est écrit : un échec laisse la saisie en place.

struct ConnecterPluginVue: View {
    @Environment(\.jetonsReglages) private var j
    let ajout: ModeleAjoutPlugin
    let sujet: ModeleAjoutPlugin.Sujet
    let espace: Namespace.ID

    var body: some View {
        CadreAjout(retour: sujet.nom, revenir: { ajout.retour() }, pas: ajout.parcours?.pas) {
            HStack(alignment: .top, spacing: 30) {
                ScrollView(.vertical) { formulaire.padding(.bottom, 8) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                droite.frame(width: 330)
            }
        } pied: {
            PhrasePied(texte: ajout.champsJetons.isEmpty ? "" : L("Ta clé va dans le trousseau du Mac."))
            if ajout.peutGarderQuandMeme {
                BoutonReglage(titre: L("Garder quand même"), style: .discret) { ajout.garderQuandMeme() }
            }
            BoutonReglage(titre: ajout.issue == nil ? L("Essayer") : L("Réessayer"),
                          style: ajout.peutPlacer ? .doux : .plein) { essayer() }
                .disabled(ajout.travail != nil || ajout.retire)
            BoutonReglage(titre: L("Placer sur le mur"), style: ajout.peutPlacer ? .plein : .doux) { ajout.placerSurLeMur() }
                .disabled(!ajout.peutPlacer)
        }
    }

    private func essayer() { Task { await ajout.essayer() } }

    private var formulaire: some View {
        VStack(alignment: .leading, spacing: 16) {
            TitreAjout(texte: L("Connecte \(sujet.nom)"))
            ForEach(ajout.champs) { champ in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: champ.libelle + (champ.requis ? " *" : "")).font(TypoReglages.nom).foregroundStyle(j.texte)
                    saisie(champ)
                    // Une adresse fautive se dit ; une adresse juste n'a rien à ajouter ici (« Gérer » dit ce qu'elle autorise).
                    if let apercu = champ.apercu, !apercu.valide {
                        PhraseAmbre(texte: apercu.phrase)
                    }
                    if let refus = champ.refus {
                        PhraseAmbre(texte: refus)
                    } else if let phrase = champ.aideVisible {
                        aide(phrase)
                    } else if champ.type == .adresse, champ.apercu?.valide != false {
                        aide(L("Celle que tu ouvres dans ton navigateur."))
                    }
                }
            }
            ForEach(ajout.champsJetons) { jeton in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: jeton.libelle + (jeton.obligatoire ? " *" : "")).font(TypoReglages.nom).foregroundStyle(j.texte)
                    if let c = jeton.connexion { connexion(jeton, c) } else { champJeton(jeton) }
                    // L'erreur ou l'aide au plus près du champ ; ce que l'app garantit (où part la clé) vient après, à part.
                    if let phrase = jeton.refus ?? jeton.demande { PhraseAmbre(texte: phrase) }
                    if let phrase = jeton.aideVisible { aide(phrase) }
                    ForEach(Self.lignes(jeton), id: \.self) { ligne in
                        Text(verbatim: ligne).font(TypoReglages.sous)
                            .foregroundStyle(jeton.ambre && ligne == jeton.phrase ? j.ambre : j.muet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let phrase = jeton.sansAdresse ?? jeton.enClair { PhraseAmbre(texte: phrase) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .monteEnArrivant()
    }

    private func aide(_ texte: String) -> some View {
        Text(verbatim: texte).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
    }

    /// Sous CHAQUE clé : vers quels sites elle partira, et où en est sa connexion. Une connexion en attente ou ratée ne dit que cela ; sa
    /// destination reste écrite à côté.
    static func lignes(_ jeton: ChampJeton) -> [String] {
        switch jeton.connexion?.etat {
        case .attente, .echec: [jeton.phrase, jeton.destination]
        case .aEnregistrer, .aFaire, .connectee, nil: [jeton.phrase]
        }
    }

    private func liaison(_ cle: String) -> Binding<String> {
        Binding(get: { ajout.brouillon?.saisies[cle] ?? "" }, set: { ajout.saisir(cle, $0) })
    }

    @ViewBuilder private func saisie(_ champ: ChampFormulaire) -> some View {
        switch champ.type {
        case .booleen:
            InterrupteurReglage(estAllume: Binding(get: { champ.valeur.isEmpty ? champ.indication == "true" : champ.valeur == "true" },
                                                   set: { ajout.saisir(champ.cle, $0 ? "true" : "false") }),
                                libelle: champ.libelle)
        case .choix:
            MenuReglage(options: [(id: "", titre: champ.indication.isEmpty ? L("Choisir…") : L("\(champ.indication) (défaut)"))]
                            + champ.choix.map { (id: $0, titre: $0) },
                        choix: liaison(champ.cle), libelle: champ.libelle)
        case .texte, .nombre, .adresse:
            ChampReglage(indication: champ.indication, texte: liaison(champ.cle), chasseFixe: champ.type == .adresse,
                         validation: essayer)
                .accessibilityLabel(Text(verbatim: champ.libelle))
        }
    }

    /// Un jeton : masqué, jamais rempli d'avance.
    private func champJeton(_ jeton: ChampJeton) -> some View {
        ChampSecretReglage(indication: jeton.indication,
                           texte: liaison(jeton.cle), validation: essayer)
            .accessibilityLabel(Text(verbatim: jeton.libelle))
    }

    @ViewBuilder private func connexion(_ jeton: ChampJeton, _ c: ConnexionChamp) -> some View {
        switch c.etat {
        case .aEnregistrer:
            EmptyView()
        case .aFaire, .echec:
            BoutonReglage(titre: L("Se connecter")) { ajout.seConnecter(jeton.nom) }
        case .attente:
            BoutonReglage(titre: L("Annuler la connexion")) { ajout.annulerLaConnexion(jeton.nom) }
        case .connectee:
            Text(verbatim: L("✓ Connecté")).font(TypoReglages.corps).foregroundStyle(j.mousse)
        }
    }

    private var droite: some View {
        VStack(alignment: .leading, spacing: 12) {
            ApercuPluginVue(contenu: .plugin(manifeste: sujet.manifeste, reponse: ajout.reponseMontree, nom: sujet.nom))
                .glisse(id: "apercu:plugin:\(sujet.id)", dans: espace)
                .frame(height: 200)
            etat
        }
        // Le résultat de l'essai s'annonce à VoiceOver sans qu'on le cherche.
        .onChange(of: ajout.annonce) { _, phrase in
            if let phrase { AccessibilityNotification.Announcement(phrase).post() }
        }
    }

    @ViewBuilder private var etat: some View {
        VStack(alignment: .leading, spacing: 8) {
            if ajout.retire {
                PhraseAmbre(texte: ModeleAjoutPlugin.phraseRetire)
            } else if ajout.travail == .essai {
                Text(verbatim: L("Je demande à ta maison…")).font(TypoReglages.corps).foregroundStyle(j.muet)
            } else if let trouvaille = ajout.issue?.trouvaille {
                Text(verbatim: "✓ \(trouvaille.titre)").font(TypoReglages.nom).foregroundStyle(j.mousse)
                FlowReglage(espacement: 6) {
                    ForEach(Array(trouvaille.details.enumerated()), id: \.offset) { _, d in
                        Text(verbatim: d).font(TypoReglages.puce).foregroundStyle(j.texte)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(j.rail, in: Capsule())
                    }
                }
            } else if let issue = ajout.issue {
                PhraseAmbre(texte: issue.phrase)
            }
            if let message = ajout.message { PhraseAmbre(texte: message) }
        }
    }
}
