import SwiftUI
import AppKit
import MonitorEngine

// Réglages d'un plugin › Rendez-vous › Sources (#72, PLAN.md A5) : d'où viennent les rendez-vous du mur.
//
// Deux sources, actives ensemble ou seules : le CALENDRIER DU MAC (EventKit, tout ce que le Mac connaît, lecture seule) et
// l'ADRESSE iCAL (le connecteur Google Agenda, réglé dans Connexions). Un rendez-vous présent dans les deux ne s'affiche
// qu'une fois (`PlanCalendrierMac.fusionner`).
//
// L'accès au calendrier se dit en trois états : pas encore demandé (le bouton « Autoriser l'accès au calendrier », SEUL geste
// qui ouvre l'invite du système), refusé (la phrase et le bouton qui ouvre Réglages Système › Confidentialité › Calendriers),
// accordé (les calendriers, une case chacun ; anniversaires et jours fériés décochés par défaut).
//
// Rien de l'accès n'est lu tant que la source n'est pas choisie : la page d'un Mac qui lit l'iCal seul ne touche pas EventKit.
// Les captures injectent un fournisseur FACTICE (`InjectionCalendrier`) : aucune ne touche EventKit.

/// Ce qu'une capture injecte dans la page (un fournisseur factice, un choix sur une suite jetable).
public struct InjectionCalendrier {
    let fournisseur: any FournisseurCalendrier
    let choix: ChoixCalendrierMac
    public init(fournisseur: any FournisseurCalendrier, choix: ChoixCalendrierMac) {
        self.fournisseur = fournisseur; self.choix = choix
    }
}

extension InjectionsReglages {
    var calendrier: InjectionCalendrier? { valeur(InjectionCalendrier.self) }
}

extension SousPageReglages {
    /// Sa page de réglages (A5). Identifiant `agenda` : un lien direct s'y fie.
    static let agenda = SousPageReglages(id: "agenda", titre: L("Sources"),
                                         resume: L("D'où viennent les rendez-vous du mur"),
                                         icone: .connexions, uniteId: "rdv")
}

/// L'état de l'accès et la liste des calendriers, relus à l'ouverture et après chaque geste.
@MainActor
@Observable
final class ModeleAgendaReglages {
    @ObservationIgnored private var fournisseurInjecte: (any FournisseurCalendrier)?
    /// Le fournisseur réel n'est pris qu'au premier besoin (la source choisie) : jamais EventKit pour rien.
    private var fournisseur: any FournisseurCalendrier { fournisseurInjecte ?? SourceCalendrierMac.partage }
    private(set) var acces: AccesCalendrier?
    private(set) var calendriers: [CalendrierDuMac] = []
    private(set) var demandeEnCours = false

    init(fournisseur: (any FournisseurCalendrier)?) { fournisseurInjecte = fournisseur }

    func relire() async {
        acces = fournisseur.acces
        calendriers = acces == .accorde ? await fournisseur.calendriers() : []
    }

    /// Le geste de la personne : ouvre l'invite du système (si personne n'a répondu), puis relit.
    func autoriser() async {
        demandeEnCours = true
        _ = await fournisseur.demanderAcces()
        demandeEnCours = false
        await relire()
    }
}

struct ReglagesAgendaVue: View {
    @Bindable var choix: ChoixCalendrierMac
    @State private var modele: ModeleAgendaReglages
    /// L'adresse iCal est-elle collée (Connexions) ; imposé par les captures.
    let icalPose: Bool
    @Environment(\.jetonsReglages) private var j

    init(choix: ChoixCalendrierMac, fournisseur: (any FournisseurCalendrier)?, icalPose: Bool) {
        self.choix = choix
        self.icalPose = icalPose
        _modele = State(initialValue: ModeleAgendaReglages(fournisseur: fournisseur))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            CarteReglages {
                EtiquetteReglage(titre: L("D'où viennent les rendez-vous"))
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Calendrier du Mac"),
                                   sous: L("Tout ce que ce Mac connaît (iCloud, Google, Exchange…). Lecture seule."))
                } droite: {
                    InterrupteurReglage(estAllume: $choix.actif, libelle: L("Calendrier du Mac"))
                }
                .reglage("agenda.calendrierMac")
                LigneReglage {
                    NomSousReglage(nom: L("Adresse iCal"),
                                   sous: icalPose ? L("Collée dans Connexions › Google Agenda.") : L("Aucune adresse collée."))
                } droite: {
                    BoutonReglage(titre: icalPose ? L("Ouvrir Connexions") : L("Coller une adresse")) {
                        ClicDock.ouvrirReglagesA?(CibleReglages(.connexions, fiche: ReglagesConnexionsVue.idFiche(.agenda)))
                    }
                }
                .reglage("agenda.adresseIcal")
                NoteReglage(texte: L("Les deux peuvent servir ensemble : un rendez-vous présent dans les deux ne s'affiche qu'une fois."),
                            dansCarte: true)
            }
            if choix.actif {
                acces
                if modele.acces == .accorde { calendriers }
            }
        }
        // Relu à l'ouverture, quand la source est choisie, et quand on revient sur la fenêtre (après Réglages Système).
        .task(id: choix.actif) { if choix.actif { await modele.relire() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard choix.actif else { return }
            Task { await modele.relire() }
        }
    }

    @ViewBuilder private var acces: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Accès au calendrier"))
            switch modele.acces {
            case nil:
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Lecture de l'accès…"))
                } droite: { EmptyView() }
            case .nonDemande?:
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Pas encore autorisé"), sous: L("Le Mac te demandera ton accord une seule fois."),
                                   ambre: true, point: true)
                } droite: {
                    BoutonReglage(titre: modele.demandeEnCours ? L("En attente du Mac…") : L("Autoriser l'accès au calendrier"),
                                  style: .plein) {
                        Task { await modele.autoriser() }
                    }
                    .disabled(modele.demandeEnCours)
                    .reglage("agenda.autoriser")
                }
            case .refuse?:
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Accès refusé"),
                                   sous: L("Rouvre-le dans Réglages Système › Confidentialité et sécurité › Calendriers."),
                                   ambre: true, point: true)
                } droite: {
                    BoutonReglage(titre: L("Ouvrir Réglages Système")) {
                        NSWorkspace.shared.open(PlanCalendrierMac.adresseConfidentialite)
                    }
                    .reglage("agenda.ouvrirConfidentialite")
                }
            case .restreint?:
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Accès bloqué"),
                                   sous: L("Un profil de gestion ou le contrôle parental bloque le calendrier sur ce Mac."),
                                   ambre: true, point: true)
                } droite: { EmptyView() }
            case .accorde?:
                LigneReglage(premiere: true) {
                    NomSousReglage(nom: L("Accès accordé"), sous: L("Lecture seule : rien n'est jamais écrit dans ton calendrier."))
                } droite: { EmptyView() }
            }
        }
    }

    private var calendriers: some View {
        CarteReglages {
            EtiquetteReglage(titre: L("Calendriers montrés"),
                             nombre: modele.calendriers.filter { PlanCalendrierMac.estMontre($0, choix: choix.choix) }.count)
            if modele.calendriers.isEmpty {
                NoteReglage(texte: L("Aucun calendrier sur ce Mac : ajoute un compte dans Réglages Système › Comptes Internet."),
                            dansCarte: true)
            }
            ForEach(Array(modele.calendriers.enumerated()), id: \.element.id) { i, c in
                LigneReglage(premiere: i == 0) {
                    NomSousReglage(nom: c.titre, sous: sous(c))
                } droite: {
                    InterrupteurReglage(estAllume: Binding(get: { PlanCalendrierMac.estMontre(c, choix: choix.choix) },
                                                           set: { choix.montrer(c.id, $0) }),
                                        libelle: c.titre)
                }
                .reglage("agenda.calendrier")
            }
        }
    }

    private func sous(_ c: CalendrierDuMac) -> String {
        let defaut: String? = switch c.nature {
        case .ordinaire: nil
        case .anniversaires: L("anniversaires, caché par défaut")
        case .joursFeries: L("jours fériés, caché par défaut")
        }
        return [c.compte.isEmpty ? nil : c.compte, defaut].compactMap { $0 }.joined(separator: " · ")
    }
}
