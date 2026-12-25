// RdvCarte.swift
//
// Carte plein écran « Rendez-vous », ouverte en touchant la tuile RDV du mur (avant : « Détail bientôt
// disponible. »). Tous les RDV à venir (iCal perso + Square atelier, déjà fusionnés par AppModel),
// groupés par jour, une colonne, paginés par boutons ‹ › (aucun défilement, cf RdvCartePlan).
//
// Par RDV : l'heure (ou « Journée »), le titre, le lieu, la source en mot (« atelier » / « perso »),
// et « en cours » quand il a commencé. L'horloge avance toute seule (HorlogeVivante, 60 s) : un RDV
// terminé quitte la carte sans attendre le prochain relevé.

import SwiftUI
import MonitorEngine

struct RdvCarte: View {
    let p: Palette
    let rdv: [Appointment]
    /// L'agenda n'a pas encore été lu (`DisplayState.attenteAgenda`) : la carte vide dit « Chargement… ».
    var attente: Bool = false
    /// Aucun agenda branché (`DisplayState.agendaABrancher`, P4b) : la carte dit comment en brancher un.
    var sansAgenda: Bool = false
    /// Le calendrier du Mac comme source (`DisplayState.calendrierMac`, A5) : ses phrases du vide.
    var calendrier: EtatCalendrierMur = .nonChoisi
    /// Horloge injectable : « en cours » et « Aujourd'hui » doivent être reproductibles en capture.
    var maintenant: Date? = nil

    @State private var page = 0
    /// En hauteur, le rendez-vous montré en grand ; `nil` = le prochain.
    @State private var choisi: Appointment.ID?

    @Environment(\.planCanevas) private var plan

    var body: some View {
        if let maintenant {
            contenu(maintenant)
        } else {
            // Arrêtée app occultée (`HorlogeVivante`, cf `PresenceApp`) : une carte restée ouverte ne tient pas d'horloge.
            HorlogeVivante(intervalle: 60, decor: false) { date in contenu(date) }
        }
    }

    @ViewBuilder private func contenu(_ now: Date) -> some View {
        GeometryReader { geo in
            let avenir = rdv.filter { !$0.ended(now) }
            let jours = RdvCartePlan.jours(avenir, maintenant: now)
            // Une seule page, aussi haute que nécessaire, qui défile (19/12) : plus de ‹ n/N › ni de « · suite ».
            let pages = RdvCartePlan.pages(jours, disponible: .greatestFiniteMagnitude)
            let nb = max(1, pages.count)
            let courante = min(max(0, page), nb - 1)

            VStack(alignment: .leading, spacing: RdvCartePlan.ecartBlocs) {
                Group {
                    if avenir.isEmpty {
                        vide
                    } else {
                        DragScroll {
                            VStack(alignment: .leading, spacing: RdvCartePlan.ecartBlocs) {
                                // En hauteur (23/12, `docs/mockups/muro-formats.html`) : le rendez-vous en grand, les suivants dessous.
                                if plan.enHauteur, let a = avenir.first(where: { $0.id == choisi }) ?? avenir.first {
                                    enGrand(a, jour: jours.first { $0.rdv.contains { $0.id == a.id } }?.titre ?? "", maintenant: now)
                                }
                                liste(pages[courante], maintenant: now)
                            }
                            .padding(.bottom, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                // Autre page : les lignes n'ont pas d'équivalent avant/après → remontée + fondu.
                .id(courante)
                .apparition(.remontee())
                barre(total: avenir.count, page: courante, nbPages: nb)
                    .frame(height: RdvCartePlan.hauteurBarre)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animationMouvement(.carte, value: courante)
        }
    }

    // MARK: Liste

    private func liste(_ lignes: [LigneRdv], maintenant: Date) -> some View {
        VStack(alignment: .leading, spacing: RdvCartePlan.ecart) {
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                switch l {
                case .jour(let titre, let suite):
                    Text(suite ? L("\(titre) · suite") : titre)
                        .font(Typo.sans(RdvCartePlan.policeJour, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .frame(height: RdvCartePlan.hauteurJour, alignment: .bottomLeading)
                case .rdv(let a):
                    ligne(a, enCours: a.inProgress(maintenant))
                        // Debout, toucher une ligne la montre en grand.
                        .contentShape(Rectangle())
                        .onTapGesture { if plan.enHauteur { Mouvement.changer(.carte) { choisi = a.id } } }
                }
            }
        }
    }

    private func enGrand(_ a: Appointment, jour: String, maintenant: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(a.inProgress(maintenant) ? "\(jour) · \(L("en cours"))" : jour)
                    .font(Typo.sans(RdvCartePlan.policeJour, weight: .semibold)).foregroundStyle(p.textMuted).lineLimit(1)
                Spacer(minLength: 8)
                pastille(a)
            }
            Text(a.time.isEmpty ? L("Journée") : a.time)
                .font(Typo.number(84)).foregroundStyle(p.text).lineLimit(1).minimumScaleFactor(0.9)
            Text(a.title).font(Typo.sans(30, weight: .semibold)).foregroundStyle(p.text).lineLimit(3)
            if !a.place.isEmpty {
                Text(a.place).font(Typo.sans(RdvCartePlan.policeLieu)).foregroundStyle(p.textMuted).lineLimit(2)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.surface, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .combine)
        // Un autre rendez-vous : un autre contenu, il remonte en fondu.
        .id(a.id)
        .apparition(.remontee())
    }

    private func ligne(_ a: Appointment, enCours: Bool) -> some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.time.isEmpty ? L("Journée") : a.time)
                    .font(Typo.sans(a.time.isEmpty ? RdvCartePlan.policeLieu : RdvCartePlan.policeHeure, weight: .semibold))
                    .foregroundStyle(p.text)
                    .monospacedDigit()
                if enCours {
                    Text(L("en cours")).font(Typo.sans(RdvCartePlan.policeLieu, weight: .medium)).foregroundStyle(p.accent)
                }
            }
            .frame(width: 110, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(Typo.sans(RdvCartePlan.policeTitre, weight: .medium)).foregroundStyle(p.text)
                    .lineLimit(1).truncationMode(.tail)
                if !a.place.isEmpty {
                    Text(a.place).font(Typo.sans(RdvCartePlan.policeLieu)).foregroundStyle(p.textMuted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Debout, la ligne est étroite : la source devient un point, sinon le titre se coupe.
            if plan.enHauteur {
                Circle().fill(a.categorie.accent ? p.accent : p.moss).frame(width: 12, height: 12)
                    .accessibilityLabel(Text(RdvCartePlan.motSource(a)))
            } else {
                pastille(a)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: RdvCartePlan.hauteurRdv)
        .background(enCours ? p.accent.opacity(0.12) : p.surface, in: RoundedRectangle(cornerRadius: Radius.inner))
        .accessibilityElement(children: .combine)
    }

    private func pastille(_ a: Appointment) -> some View {
        let couleur = a.categorie.accent ? p.accent : p.moss
        return HStack(spacing: 8) {
            Circle().fill(couleur).frame(width: 10, height: 10)
            Text(RdvCartePlan.motSource(a)).font(Typo.sans(RdvCartePlan.policeLieu, weight: .medium)).foregroundStyle(p.text)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(couleur.opacity(0.12), in: Capsule())
        .fixedSize()
    }

    // MARK: Barre du bas

    private func barre(total: Int, page courante: Int, nbPages: Int) -> some View {
        HStack(spacing: 14) {
            // Carte vide : la phrase du milieu le dit déjà, « 0 rendez-vous » le répéterait.
            if total > 0 {
                Text(total == 1 ? L("1 rendez-vous") : L("\(total) rendez-vous"))
                    .font(Typo.sans(RdvCartePlan.policeBarre)).foregroundStyle(p.textMuted)
            }
            Spacer(minLength: 8)
            if nbPages > 1 {
                BoutonPage(p: p, symbole: "chevron.left", libelle: L("Page précédente"), actif: courante > 0,
                           hauteur: RdvCartePlan.hauteurBarre) {
                    Mouvement.changer(.carte) { page = courante - 1 }
                }
                Text("\(courante + 1) / \(nbPages)").font(Typo.sans(RdvCartePlan.policeBarre, weight: .semibold))
                    .foregroundStyle(p.text).frame(minWidth: 64)
                BoutonPage(p: p, symbole: "chevron.right", libelle: L("Page suivante"), actif: courante < nbPages - 1,
                           hauteur: RdvCartePlan.hauteurBarre) {
                    Mouvement.changer(.carte) { page = courante + 1 }
                }
            }
        }
    }

    // MARK: Vide

    private var vide: some View {
        VStack(spacing: 12) {
            switch RdvTuilePlan.vide(attente: attente, sansAgenda: sansAgenda, calendrier: calendrier) {
            case .sansAgenda:
                // La même invitation que la tuile, au gabarit héros : la carte a la place d'une pochette.
                InvitationABrancher(p: p, texte: .agenda, cible: .sourcesRendezVous, gabarit: .heros)
            case .chargement, .aucunAVenir, .calendrierAAutoriser:
                let v = RdvTuilePlan.vide(attente: attente, sansAgenda: sansAgenda, calendrier: calendrier)
                Image(systemName: "calendar").font(.system(size: 40)).foregroundStyle(p.textDim)
                Text(RdvTuilePlan.phrase(v, calendrier: calendrier)).font(Typo.serif(30)).foregroundStyle(p.text)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
