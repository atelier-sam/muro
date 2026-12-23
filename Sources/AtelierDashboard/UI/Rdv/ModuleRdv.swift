import SwiftUI
import MonitorEngine

// L'unité rendez-vous (publique, d'office) telle que le mur la connaît (`ModuleUnite`, P1).

extension CibleReglages {
    /// Où mène l'invitation d'une tuile (ou d'une carte) des rendez-vous sans agenda : la page Sources d'A5, qui propose
    /// d'abord le Calendrier du Mac (aucune adresse à aller chercher), puis l'adresse iCal (#72, A6). Une seule cible pour
    /// la tuile et la carte plein écran.
    static let sourcesRendezVous = CibleReglages.page(.agenda)
}

struct ModuleRdv: ModuleUnite {
    var kind: WidgetKind { .rdv }
    var idUnite: String { "rdv" }
    var titre: String { L("Rendez-vous") }
    var symbole: String { "calendar" }
    // `colonne` et `tall` (mur par priorité, 14/12) EN DERNIER : la forme préférée et le mur posé à la case ne changent pas.
    var formes: [Forme] { [.medium, .small, .large, .colonne, .tall] }
    var page: PageUnite { .aucune(raison: "une tuile et sa carte paginée") }
    /// Les rendez-vous (iCal et Square) sont relevés et fusionnés par `AppModel` dans `DisplayState.appointments`.
    @MainActor var etat: EtatUnite { .aucun(raison: "relevés et fusionnés par AppModel dans DisplayState.appointments") }
    /// Sa page « Sources » (A5) : le calendrier du Mac et l'adresse iCal. Le prix : le calendrier de ce Mac ; l'adresse iCal
    /// est l'autre chemin, facultatif.
    var reglages: ReglagesUnite {
        ReglagesUnite(apporte: L("un widget"),
                      pages: .pages([PageReglagesUnite(page: .agenda, rang: 7) { c in
                          let injecte = c.sources.injections.calendrier
                          return AnyView(ReglagesAgendaVue(choix: injecte?.choix ?? .partage, fournisseur: injecte?.fournisseur,
                                                           icalPose: c.sources.poses?[.icalURL] ?? c.settings.isSet(.icalURL)))
                      }]),
                      besoins: [BesoinConnecteur(.agenda, usage: L("les rendez-vous perso"), facultatif: true)],
                      demande: [.calendrier])
    }
    var poseParDefaut: PoseParDefaut? { PoseParDefaut(rang: 2, page: .premiere, colonne: 3, ligne: 1, forme: .medium) }

    /// La liste des rendez-vous dans la forme moyenne grandit avec les RDV à venir, la case, non (correctif du 28/11).
    /// La haute (2 × 2, mur par priorité) remplit ses deux rangées (`ModuleNatif.hauteur`) : sa liste compte les lignes
    /// qui y tiennent (`RdvView`, mesurée).
    func borneeParLaBande(_ forme: Forme) -> Bool { forme == .medium }

    func alertes(_ d: DisplayState, now: Date) -> [AlerteMur] {
        guard let prochain = d.appointments.map(\.start).filter({ $0 > now }).min(),
              prochain.timeIntervalSince(now) <= Alertes.delaiRendezVous else { return [] }
        return [AlerteMur(ref: .natif(kind), cause: .rendezVousImminent)]
    }

    /// Mur par priorité (14/12) : la carte vient quand il reste un rendez-vous AUJOURD'HUI (à venir ou en cours).
    var presenceParDefaut: PresenceCarte { .siADire }
    func aQuelqueChoseADire(_ d: DisplayState, now: Date) -> Bool {
        d.appointments.contains { $0.end > now && Calendar.current.isDate($0.start, inSameDayAs: now) }
    }

    @MainActor func tuile(forme: Forme, contexte c: ContexteWidget) -> AnyView {
        forme == .small || forme == .colonne ? AnyView(PetiteFormeRdv(p: c.p, prochain: c.d.appointments.first, sansAgenda: c.d.agendaABrancher,
                                                 calendrier: c.d.calendrierMac))
                        : AnyView(RdvView(p: c.p, appointments: c.d.appointments, hero: forme.rendHeros,
                                          attente: c.d.attenteAgenda, retire: c.d.retraitAgenda, sansAgenda: c.d.agendaABrancher,
                                          calendrier: c.d.calendrierMac))
    }

    @MainActor func carte(_ c: ContexteCarte) -> DetailUnite {
        // Paginée par boutons ‹ ›, jamais défilante (AGENTS.md, « Rendez-vous »).
        .carte(titre: L("Rendez-vous"), defilement: .zonesPropres,
               contenu: AnyView(RdvCarte(p: c.p, rdv: c.d.appointments, attente: c.d.attenteAgenda,
                                         sansAgenda: c.d.agendaABrancher, calendrier: c.d.calendrierMac)))
    }
}

/// Petite case : l'heure du prochain rendez-vous et son titre.
private struct PetiteFormeRdv: View {
    let p: Palette
    let prochain: Appointment?
    /// Aucun agenda branché (P4b) : le mot le dit, plutôt que « Rien à venir ».
    var sansAgenda = false
    /// Le calendrier du Mac choisi mais pas autorisé (A5) : le mot le dit, jamais « Rien à venir » sans lecture.
    var calendrier: EtatCalendrierMur = .nonChoisi

    var body: some View {
        FormePetite {
            if let a = prochain {
                Text(a.day).font(Typo.sans(Compacte.corpsMini, weight: .semibold)).foregroundStyle(p.accent).lineLimit(1)
                Text(a.time.isEmpty ? "—" : a.time).font(Typo.number(40)).foregroundStyle(p.text).lineLimit(1)
                Text(a.title).font(Typo.sans(Compacte.corpsMini, weight: .medium)).foregroundStyle(p.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else {
                TitrePetiteForme(L("RDV"), p)
                MotPetiteForme(sansAgenda && calendrier == .nonChoisi ? L("Aucun agenda")
                               : calendrier == .aAutoriser ? L("À autoriser") : L("Rien à venir"), p.textDim)
            }
        }
    }
}
