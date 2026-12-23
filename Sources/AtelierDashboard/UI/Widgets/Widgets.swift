import SwiftUI
import AppKit
import MonitorEngine

// MARK: - Services (incident enrichi auto + rows)

/// Ce que la carte Services peut montrer sur deux rangées, de la plus riche à la plus courte (pur, testé). La vue prend la
/// première qui tient. Nommer TOUTES les pannes passe avant le détail de la première : son journal est dans la carte ouverte.
enum PlanServices {
    struct Version: Hashable {
        /// La première panne a sa carte (journal, « Copier en prompt IA ») ; sinon une ligne comme les autres.
        var detail: Bool
        /// Problèmes montrés, la carte détaillée comprise.
        var problemes: Int
        /// Services en service nommés en plus.
        var enService: Int
    }

    /// Plus de lignes que ça ne tiendra jamais sur le mur : inutile d'en mesurer davantage.
    static let problemesMax = 8, enServiceMax = 4

    static func versions(problemes: Int, enPanne: Int, enService: Int) -> [Version] {
        let nommes = min(enService, enServiceMax)
        var v: [Version] = []
        if problemes <= problemesMax {
            if enPanne > 0 { v += (0...nommes).reversed().map { Version(detail: true, problemes: problemes, enService: $0) } }
            v += (0...nommes).reversed().map { Version(detail: false, problemes: problemes, enService: $0) }
        }
        v += (0..<min(problemes, problemesMax + 1)).reversed().map { Version(detail: false, problemes: $0, enService: 0) }
        return v
    }

    /// Ce qui n'est pas nommé, les problèmes d'abord : un problème caché se dit toujours. nil = tout est nommé.
    static func reste(_ v: Version, problemes: Int, enService: Int) -> String? {
        let caches = problemes - v.problemes, ok = enService - v.enService
        var mots: [String] = []
        if caches > 0 { mots.append(L("+\(caches) à voir")) }
        if ok > 0 { mots.append("\(v.enService > 0 ? "+" : "")\(ok) en service") }
        return mots.isEmpty ? nil : mots.joined(separator: " · ")
    }
}

struct ServicesView: View {
    let p: Palette
    let services: [ServiceItem]
    /// Rien à surveiller (`DisplayState.servicesAConfigurer`, P4b) : la tuile dit comment ajouter un service.
    var aConfigurer = false
    /// Sur deux rangées (haute, large) la carte détaille ; sur une seule (moyenne), une ligne sous le chiffre.
    var deuxRangees = true
    @State private var copied = false

    // Down avec les CRITIQUES en tête → la carte héros (et son halo) pointe l'incident
    // qui bloque réellement l'Ambient, pas un conteneur mineur.
    private var down: [ServiceItem] {
        services.filter { $0.status == .down }.sorted { ($0.critical ? 0 : 1) < ($1.critical ? 0 : 1) }
    }
    private var warn: [ServiceItem] { services.filter { $0.status == .warn } }
    private var okCount: Int { services.filter { $0.status == .ok }.count }
    private var total: Int { services.count }
    private var allGood: Bool { down.isEmpty && warn.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(p: p, title: L("Services"))

            if services.isEmpty, aConfigurer {
                InvitationABrancher(p: p, texte: .services, cible: .services)
                    .padding(.top, 6)
                Spacer(minLength: 0)
            } else if services.isEmpty {
                // Pas encore chargé → placeholder neutre (jamais de fausse info).
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("Connexion aux services…")).font(Typo.sans(16)).foregroundStyle(p.textDim)
                }.padding(.top, 4)
                Spacer(minLength: 0)
            } else {
                // NOMBRE mis en valeur (gros chiffre).
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(allGood ? "\(total)/\(total)" : "\(upCount)/\(total)")
                        .font(Typo.number(48)).foregroundStyle(allGood ? p.moss : p.text)
                        .chiffreAnime(upCount)
                    Text(statusWord)
                        .font(Typo.sans(18, weight: .medium))
                        .foregroundStyle(allGood ? p.moss : (down.isEmpty ? p.gold : p.accent))
                        .contentTransition(.opacity).animationMouvement(.fondu, value: statusWord)
                    Spacer(minLength: 0)
                }
                if deuxRangees {
                    // La première version qui tient dans la place RÉELLE : jamais une carte plus haute que sa case, quel que soit
                    // le nombre de pannes (15/12 : six services tombés d'un coup, la carte montait sur « Bonjour »).
                    ViewThatFits(in: .vertical) {
                        ForEach(PlanServices.versions(problemes: problemes.count, enPanne: down.count, enService: okCount),
                                id: \.self) { liste($0) }
                    }
                } else if let premier = problemes.first {
                    uneLigne(premier)
                }
            }
        }
    }

    /// Tout ce qui ne va pas, les pannes (critiques en tête) avant ce qui chancelle.
    private var problemes: [ServiceItem] { down + warn }

    /// Sur deux rangées : l'incident détaillé ou sa simple ligne, les autres problèmes, puis des services en service, puis le reste.
    private func liste(_ v: PlanServices.Version) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if v.detail, let inc = down.first { incidentCard(inc) }
            ForEach(Array(problemes.prefix(v.problemes).dropFirst(v.detail ? 1 : 0))) { problemRow($0) }
            ForEach(Array(services.filter { $0.status == .ok }.sorted { $0.name < $1.name }.prefix(v.enService))) { problemRow($0) }
            if let reste = PlanServices.reste(v, problemes: problemes.count, enService: okCount) {
                Text(reste).font(Typo.sans(14)).foregroundStyle(p.textDim).lineLimit(1)
            }
        }
    }

    /// Sur une rangée, il reste UNE ligne sous le chiffre : le problème le plus grave, et combien d'autres.
    private func uneLigne(_ s: ServiceItem) -> some View {
        HStack(spacing: 10) {
            Circle().fill(s.status.color(p)).frame(width: 9, height: 9)
            Text(s.name).font(Typo.sans(16)).foregroundStyle(p.text).lineLimit(1)
            if problemes.count > 1 {
                Text("+\(problemes.count - 1)").font(Typo.sans(16, weight: .semibold)).foregroundStyle(p.textDim).fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    /// Copie un prompt de diagnostic prêt à coller dans une IA (presse-papier).
    private func copyPrompt(_ inc: ServiceItem) {
        var prompt = L("Le service « \(inc.name) » de mon infra est en erreur (statut : \(inc.meta)).")
        if let log = inc.log, !log.isEmpty {
            prompt += "\n\n" + L("Derniers logs :") + "\n\(log)"
        }
        let others = down.dropFirst().map(\.name)
        if !others.isEmpty { let autres = others.joined(separator: ", "); prompt += "\n\n" + L("Autres services down : \(autres).") }
        prompt += "\n\n" + L("Diagnostique la cause probable et propose des commandes concrètes pour le remettre en ligne.")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        Mouvement.changer(.petit) { copied = true }
        Task { try? await Task.sleep(for: .seconds(2)); await MainActor.run { Mouvement.changer(.petit) { copied = false } } }
    }

    private var upCount: Int { total - down.count }   // cohérent avec la pastille d'en-tête
    private var statusWord: String {
        if allGood { return "en service" }
        if down.isEmpty { return L("\(warn.count) à surveiller") }
        return "\(down.count) incident\(down.count > 1 ? "s" : "")"
    }
    private var summary: String {
        allGood ? "\(total)/\(total) OK"
                : "\(upCount)/\(total) · \(down.count) incident\(down.count > 1 ? "s" : "")"
    }

    private func incidentCard(_ inc: ServiceItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Circle().fill(p.accent).frame(width: 11, height: 11)
                Text("\(inc.name) — \(inc.meta)").font(Typo.sans(18, weight: .semibold))
                    .foregroundStyle(p.accent).lineLimit(1)
            }
            if let log = inc.log {
                Text(log).font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(p.textMuted).lineLimit(1)
                    .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surfaceDeep, in: RoundedRectangle(cornerRadius: 9))
            }
            Button { copyPrompt(inc) } label: {
                Text(copied ? L("✓ Copié") : L("⧉ Copier en prompt IA"))
                    .font(Typo.sans(14, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(p.accent, in: RoundedRectangle(cornerRadius: 9))
                    .contentTransition(.opacity)
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(p.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.inner))
        // Halo respirant si l'incident est CRITIQUE (= celui qui retient l'Ambient).
        .breathingGlow(p.accent, active: inc.critical)
    }

    private func problemRow(_ s: ServiceItem) -> some View {
        HStack(spacing: 10) {
            Circle().fill(s.status.color(p)).frame(width: 9, height: 9)
            Text(s.name).font(Typo.sans(16)).lineLimit(1)
            Spacer()
            Text(s.meta).font(Typo.sans(13)).foregroundStyle(p.textDim).lineLimit(1)
        }
        .foregroundStyle(p.text)
    }
}

// MARK: - RDV (contracté / liste)

struct RdvView: View {
    let p: Palette
    let appointments: [Appointment]
    var hero: Bool = false
    /// L'agenda n'a pas encore été lu (`DisplayState.attenteAgenda`) : la phrase du vide dit « Chargement… ».
    var attente: Bool = false
    /// Le connecteur que la personne a RETIRÉ (`DisplayState.retraitAgenda`) : dit à la place de « Aucun rendez-vous ».
    var retire: IdConnecteur? = nil
    /// Aucune source de rendez-vous configurée ni connecteur retiré (`DisplayState.agendaABrancher`, P4b) : la tuile dit
    /// comment brancher un agenda.
    var sansAgenda: Bool = false
    /// Le calendrier du Mac comme source (`DisplayState.calendrierMac`, A5) : ses phrases du vide.
    var calendrier: EtatCalendrierMur = .nonChoisi
    /// Hauteur MESURÉE du haut du héros (en-tête, heure, titre, lieu) : le titre et le lieu passent sur une ou deux lignes, la
    /// règle (`RdvTuilePlan.suivants`) ne peut donc pas la deviner. `nil` tant que rien n'est mesuré : aucune ligne « À SUIVRE ».
    @State private var hautHeros: CGFloat?

    var body: some View {
        // La hauteur que la carte LAISSE, mesurée (`GeometryReader` : exactement la proposition de la carte, jamais la hauteur du
        // contenu). La tuile ne dépasse jamais cet emplacement : la règle pure compte les lignes qui y tiennent, le texte garde
        // sa taille. La carte (`cardBorne` / `cardFill`) coupe en dernier recours ce que la règle n'aurait pas prévu.
        GeometryReader { geo in
            if hero, let next = appointments.first {
                heroDetail(next, disponible: geo.size.height)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            } else {
                list(disponible: geo.size.height)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    // Mode héros : le RDV imminent en grand (heure, « dans N min », client, lieu+adresse).
    private func heroDetail(_ a: Appointment, disponible: CGFloat) -> some View {
        let atHome = a.place.hasPrefix(L("À domicile"))
        let suivants = hautHeros.map { RdvTuilePlan.suivants(total: appointments.count, disponible: disponible, reserve: $0) } ?? 0
        return VStack(alignment: .leading, spacing: RdvTuilePlan.ecartHeros) {
            // Le haut du héros à sa hauteur IDÉALE (`fixedSize`), mesurée : elle ne dépend ni du nombre de lignes « À SUIVRE »
            // ni de la place, donc la mesure ne boucle pas avec la règle qui la lit.
            VStack(alignment: .leading, spacing: RdvTuilePlan.ecartHeros) {
                SectionLabel(p: p, title: L("Prochain RDV"))
                // Compte à rebours piloté par une HORLOGE (tick 60 s) : sinon il ne lit que
                // `appointments` (stable) et reste FIGÉ sur la valeur du dernier rendu (bug
                // « dans 66 min » alors qu'il en restait 46). Là il décompte vraiment.
                // `HorlogeVivante` : le même tic de 60 s, mais arrêté hors de la page regardée et app occultée. Elle porte
                // une DONNÉE (le décompte), pas un décor : `decor: false`, elle continue sous « Réduire ».
                HorlogeVivante(intervalle: 60, decor: false) { date in
                    let mins = Int(a.start.timeIntervalSince(date) / 60)
                    if mins >= 0 && mins <= 120 {
                        Text(mins < 1 ? L("Maintenant") : L("Dans \(mins) min"))
                            .font(Typo.sans(20, weight: .semibold)).foregroundStyle(p.accent)
                            .chiffreAnime(mins)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(a.time.isEmpty ? a.day : a.time).font(Typo.number(56)).foregroundStyle(p.text)
                    Text(a.day).font(Typo.sans(18)).foregroundStyle(p.textMuted)
                }
                Text(a.title).font(Typo.serif(30)).foregroundStyle(p.text).lineLimit(2)
                HStack(spacing: 8) {
                    Image(systemName: atHome ? "house.fill" : "building.2.fill").foregroundStyle(p.accent)
                    Text(a.place).font(Typo.sans(16)).foregroundStyle(p.textMuted).lineLimit(2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { haut in
                // Sans animation : les lignes « À SUIVRE » se posent d'un coup, elles ne glissent pas à l'ouverture.
                Mouvement.sec(raison: "hauteur mesurée du haut du héros RDV") { hautHeros = haut }
            }
            Spacer(minLength: 0)
            if suivants > 0 {
                Divider().background(p.surfaceDeep).padding(.vertical, 2)
                Text(L("À SUIVRE")).font(Typo.sans(RdvTuilePlan.policeSuivre, weight: .semibold)).tracking(1).foregroundStyle(p.textDim)
                ForEach(appointments.dropFirst().prefix(suivants)) { n in
                    RdvSuivantTuile(p: p, n: n)
                }
            }
        }
    }

    /// La liste dans `disponible` points de haut : autant de lignes que la règle (`RdvTuilePlan.liste`) en compte, jamais plus,
    /// et « + N autres » pour ce qui ne tient pas quand la phrase a sa place (l'en-tête dit toujours le total). Chaque bloc a la hauteur que la règle lui prête (`frame(height:)`).
    private func list(disponible: CGFloat) -> some View {
        let plan = RdvTuilePlan.liste(total: appointments.count, disponible: disponible, sansAgenda: sansAgenda)
        return VStack(alignment: .leading, spacing: RdvTuilePlan.ecart) {
            if plan.enTete {
                SectionLabel(p: p, title: L("Prochains RDV"), trailing: appointments.isEmpty ? nil : L("\(appointments.count) à venir"))
                    .frame(height: RdvTuilePlan.hauteurEnTete, alignment: .top)
            }
            if appointments.isEmpty {
                if plan.enTete {
                    // La phrase du vide tient sur UNE ligne de la même hauteur : le plan de la tuile n'en change pas.
                    // Sans agenda (P4b), la phrase et le geste prennent deux lignes : le plan le compte (`hauteurSansAgenda`).
                    let vide = RdvTuilePlan.vide(attente: attente, sansAgenda: sansAgenda, calendrier: calendrier)
                    Group {
                        if let c = retire.flatMap(RegistreConnecteurs.connecteur) {
                            ConnexionRetireeVue(p: p, connecteur: c, taille: RdvTuilePlan.policeVide)
                        } else if vide == .sansAgenda {
                            InvitationABrancher(p: p, texte: .agenda, cible: .sourcesRendezVous)
                        } else {
                            Text(RdvTuilePlan.phrase(vide, calendrier: calendrier))
                                .font(Typo.sans(RdvTuilePlan.policeVide)).foregroundStyle(p.textDim)
                        }
                    }
                    .frame(height: vide == .sansAgenda ? RdvTuilePlan.hauteurSansAgenda : RdvTuilePlan.hauteurVide, alignment: .top)
                }
            } else {
                ForEach(Array(appointments.prefix(plan.lignes).enumerated()), id: \.element.id) { i, a in
                    RdvLigneTuile(p: p, a: a)
                        // le PROCHAIN légèrement souligné, les suivants bien lisibles aussi
                        .opacity(i == 0 ? 1 : 0.92)
                }
                if let reste = plan.reste {
                    Text(reste).font(Typo.sans(RdvTuilePlan.policeReste)).foregroundStyle(p.textDim)
                        .frame(height: RdvTuilePlan.hauteurReste, alignment: .top)
                }
            }
        }
    }

}

/// Une ligne de la liste des rendez-vous (forme moyenne). `hauteur` nil = sa hauteur naturelle, que la règle ne prête jamais
/// (`RdvTuilePlan.hauteurLigne`) : seul le test des mesures la lit ainsi, pour prouver que la hauteur fixée est la bonne.
struct RdvLigneTuile: View {
    let p: Palette
    let a: Appointment
    var hauteur: CGFloat? = RdvTuilePlan.hauteurLigne

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // pastille de la catégorie que la source apporte (atelier : accent ; perso : mousse)
            Circle().fill(a.categorie.accent ? p.accent : p.moss)
                .frame(width: 7, height: 7).padding(.top, 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(a.day).font(Typo.sans(12, weight: .semibold)).foregroundStyle(p.accent).lineLimit(1)
                if !a.time.isEmpty {
                    Text(a.time).font(Typo.number(20)).foregroundStyle(p.text)
                }
            }
            .frame(width: 80, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.title).font(Typo.sans(16, weight: .medium)).foregroundStyle(p.text).lineLimit(1)
                if !a.place.isEmpty {
                    Text(a.place).font(Typo.sans(13)).foregroundStyle(p.textMuted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: hauteur, alignment: .top)
    }
}

/// Une ligne « À SUIVRE » du héros. Même convention que `RdvLigneTuile` pour `hauteur`.
struct RdvSuivantTuile: View {
    let p: Palette
    let n: Appointment
    var hauteur: CGFloat? = RdvTuilePlan.hauteurSuivant

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(n.categorie.accent ? p.accent : p.moss).frame(width: 7, height: 7)
            Text(n.time.isEmpty ? n.day : "\(n.day) · \(n.time)")
                .font(Typo.number(15)).foregroundStyle(p.accent)
                .frame(width: 118, alignment: .leading)
            Text(n.title).font(Typo.sans(15)).foregroundStyle(p.text).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: hauteur)
    }
}

