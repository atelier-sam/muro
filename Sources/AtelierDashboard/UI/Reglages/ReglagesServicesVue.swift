import SwiftUI
import MonitorEngine

// MARK: - Réglages d'un plugin > Services : quels services CE Mac surveille
//
// Cocher ou décocher un service = ajouter ou retirer « mac » de son `monitored_by` dans le services.yaml que le
// moteur lit. Ce n'est donc PAS un simple masquage : un service décoché n'est plus sondé par ce Mac, donc
// plus affiché ni alerté (Telegram compris). Le pied de page le dit. Avant P3 cet écran passait par un script
// Python hors du dépôt (pyyaml requis) qui réécrivait tout le fichier ; il passe maintenant par
// `DepotVisibiliteServices` (édition ligne à ligne, vérifiée, sauvegardée).
//
// Refonte (PLAN §1.10) : une carte de lignes avec l'interrupteur à droite, les trois boutons du popover en puces. La logique
// (`ModeleVisibiliteServices`) n'a pas bougé.

struct ReglagesServicesVue: View {
    @State private var modele: ModeleVisibiliteServices
    @State private var recherche = ""
    @State private var filtre: ModeleVisibiliteServices.Filtre = .tous
    @State private var seulementSurveilles = false
    @Environment(\.jetonsReglages) private var j
    private let boutons = ButtonVisibilityStore.shared

    /// La sauvegarde à côté de la copie que lit le PRODUIT (P4) : dans le produit privé, `cache/` sous le dossier d'état du moteur, dans le
    /// produit public son dossier d'état. Celle du produit et non celle du dépôt de la vue : une capture qui injecte un
    /// dossier jetable montre le chemin de l'app, pas celui du banc.
    static var cheminSauvegarde: String {
        let url = DepotVisibiliteServices.sauvegarde(de: RegistreMoteur.produit.source.copieLocale)
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    init(modele: ModeleVisibiliteServices = ModeleVisibiliteServices()) {
        _modele = State(initialValue: modele)
    }

    private var affiches: [VisibiliteServices.Ligne] {
        ModeleVisibiliteServices.filtrer(modele.lignes, recherche: recherche, filtre: filtre,
                                         seulementSurveilles: seulementSurveilles)
    }

    var body: some View {
        VStack(spacing: 18) {
            filtres
            liste
        }
        // « Lecture de services.yaml… » cède à la liste (ou à « Aucun service lu ») en fondu, et les phrases arrivent et repartent
        // de même (audit H5) : la porte est sur la colonne, au-dessus des `if`.
        .porte(.reglagesBlocs, value: [modele.charge, modele.lignes.isEmpty, modele.phrase != nil, modele.echec != nil])
        .task { await modele.charger() }
    }

    // MARK: Les filtres

    private var filtres: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Services surveillés par ce Mac"))
            LigneReglage(premiere: true) {
                ChampReglage(indication: L("Filtrer par nom, identifiant, conteneur…"), texte: $recherche)
                    .reglage("services.recherche")
            } droite: {
                BoutonReglage(titre: L("Relire")) { Task { await modele.charger() } }
                    .help(L("Relire services.yaml \(RegistreMoteur.produit.source.ouVitLeFichier)"))
                    .reglage("services.relire")
            }
            .reglage("services.filtre")
            LigneReglage {
                OngletsReglage(options: [(id: ModeleVisibiliteServices.Filtre.tous, titre: L("Tous")),
                                         (id: .manuels, titre: L("Manuels")), (id: .npm, titre: "NPM"), (id: .docker, titre: "Docker")],
                               choix: $filtre)
            } droite: {
                HStack(spacing: 10) {
                    Text(verbatim: L("Surveillés seulement")).font(TypoReglages.nom).foregroundStyle(j.texte)
                    InterrupteurReglage(estAllume: $seulementSurveilles, libelle: L("Surveillés seulement"))
                }
            }
            .reglage("services.seulementSurveilles")
        }
    }

    // MARK: La liste

    private var liste: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Services"), nombre: modele.charge ? modele.lignes.count : nil)
            if !modele.charge {
                NoteReglage(texte: L("Lecture de services.yaml \(RegistreMoteur.produit.source.ouVitLeFichier)…"), dansCarte: true)
                    .apparition(.fondu)
            } else if modele.lignes.isEmpty {
                ProblemeReglage(texte: L("Aucun service lu. ") + (modele.phrase ?? L("services.yaml ne contient aucun service.")), dansCarte: true)
                    .apparition(.fondu)
                HStack {
                    BoutonReglage(titre: L("Réessayer")) { Task { await modele.charger() } }.reglage("services.reessayer")
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.bottom, 12)
            } else {
                if let phrase = modele.phrase { ProblemeReglage(texte: phrase, dansCarte: true).apparition(.fondu) }
                if let echec = modele.echec { ProblemeReglage(texte: echec, dansCarte: true).apparition(.fondu) }
                LignesReglage(elements: affiches) { l, premiere, _ in ligne(l, premiere: premiere) }
                pied
            }
        }
    }

    private func ligne(_ l: VisibiliteServices.Ligne, premiere: Bool) -> some View {
        LigneReglage(gabarit: .liste, premiere: premiere) {
            NomSousReglage(nom: l.nom, sous: detail(l))
        } droite: {
            HStack(spacing: 6) {
                // Boutons du popover (Ouvrir / Journal / Relancer) : seulement ceux qui ont un sens pour ce service.
                boutonDuPopover(l, .open, L("Ouvrir"), L("Ouvrir sa page web"), actif: l.url != nil)
                boutonDuPopover(l, .logs, L("Journal"), L("Journal du conteneur"), actif: l.container != nil)
                boutonDuPopover(l, .restart, L("Relancer"), L("Relancer le conteneur"), actif: l.container != nil)
                if modele.enCours.contains(l.id) {
                    ProgressView().controlSize(.small).frame(width: 38)
                } else {
                    InterrupteurReglage(estAllume: Binding(
                        get: { l.visibleMac },
                        set: { nouveau in Task { await modele.basculer(l.id, visible: nouveau) } }), libelle: l.nom)
                        .disabled(modele.depuisLaCopieLocale)
                        .help(l.visibleMac ? L("Ne plus surveiller sur ce Mac") : L("Surveiller sur ce Mac"))
                        .padding(.leading, 6)
                }
            }
        }
        .reglage("services.surveille")
    }

    private func boutonDuPopover(_ l: VisibiliteServices.Ligne, _ genre: ButtonKind, _ titre: String,
                                 _ aide: String, actif: Bool) -> some View {
        let _ = boutons.version   // se redessine quand un bouton change
        let allume = boutons.isVisible(genre, for: l.id)
        // Sans objet pour ce service (pas d'adresse, pas de conteneur) : la puce garde sa place, pour que les colonnes restent
        // alignées de ligne en ligne, mais ne se montre pas. Trois puces barrées par ligne (capture du 23/11) faisaient une page
        // de ratures.
        return PuceReglage(titre: titre, choisie: allume && actif) { boutons.setVisible(genre, for: l.id, !allume) }
            .disabled(!actif)
            .opacity(actif ? 1 : 0)
            .accessibilityHidden(!actif)
            .help(!actif ? "" : allume ? L("Masquer « \(aide) » sur la ligne du popover") : L("Afficher « \(aide) » sur la ligne du popover"))
            .reglage("services.boutonPopover")
    }

    private func detail(_ l: VisibiliteServices.Ligne) -> String? {
        if let u = l.url, !u.isEmpty { return u }
        if let c = l.container { return L("conteneur : \(c)") }
        return nil
    }

    // MARK: Pied

    private var pied: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoteReglage(texte: L("\(modele.nombreSurveilles) surveillés sur \(modele.lignes.count)"), dansCarte: true)
            NoteReglage(texte: L("Décocher un service l'enlève de la surveillance de ce Mac : plus de sonde, plus d'alerte Telegram. ")
                        + L("Le moteur relit la liste à son prochain relevé (moins d'une minute). ")
                        + L("La version d'avant est gardée dans \(Self.cheminSauvegarde)."),
                        dansCarte: true)
        }
    }
}
