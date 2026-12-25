import SwiftUI
import AppKit
import MonitorEngine

// MARK: - La carte « Services » : « est-ce que tout marche, et sinon, quoi ? »
//
// La tuile répond dans cet ordre : le compte, puis l'incident (détaillé, en tête), puis ce qui chancelle, puis les sains. Une
// carte calme ne crie pas : pas de rangée de « OK ». Un état n'est jamais dit par la couleur seule : symbole ou mot avec.
// Ce qui tient (colonnes, détail de l'incident, « + N ») est calculé d'avance par `PlanServices`, pur et testé : la vue ne
// devine rien. Elle mesure seulement la place réelle que la case lui laisse.

/// Ce que la carte montre dans la place mesurée (pur, testé).
enum PlanServices {
    /// Le détail de la première panne, du plus riche au plus court ; `aucun` : elle est une ligne comme les autres.
    enum Detail: CaseIterable, Sendable {
        case complet, sansJournal, compact, court, aucun

        /// Sa hauteur, en points : marges du bloc comprises (voir `BlocIncident`).
        var hauteur: CGFloat {
            switch self {
            case .complet: 159
            case .sansJournal: 129
            case .compact: 105
            case .court: 59
            case .aucun: 0
            }
        }
        var bouton: Bool { self == .complet || self == .sansJournal || self == .compact }
    }

    struct Dessin: Equatable, Sendable {
        /// Deux-par-un avec un problème : le compte à gauche, ce qui ne va pas à droite.
        var aCote: Bool
        /// Deux-par-un quand tout va bien : le compte sur une ligne, les noms dessous sur deux colonnes.
        var bandeau: Bool
        var detail: Detail
        var colonnes: Int
        /// Services nommés dans la liste (le détaillé non compris).
        var nommes: Int
        /// Pannes et autres problèmes (lents, pas vérifiés) qui ne sont pas nommés, puis les sains non nommés.
        var pannesCachees: Int
        var autresCaches: Int
        var sainsCaches: Int
        /// Des sains sont nommés au-dessus : ceux qui restent sont « en plus ».
        var sainsNommes: Int
        var hauteurLigne: CGFloat
        /// Peu de lignes dans une carte large : les noms s'écrivent plus gros. Elles restent groupées sous le compte.
        var grand: Bool
        var aPied: Bool { pannesCachees + autresCaches + sainsCaches > 0 }
    }

    static let ligne: CGFloat = 24, ecart: CGFloat = 6, ligneGrande: CGFloat = 34, ligneAeree: CGFloat = 28
    /// Au-dessous de cette largeur, une ligne ne porte que le nom (pas de latence) et le bouton dit « Copier ».
    static let largeurEtroite: CGFloat = 220
    static let largeurDeuxColonnes: CGFloat = 270
    /// La colonne du compte en 2 × 1.
    static let largeurCompte: CGFloat = 100
    /// Titre, compte et mot sur une seule ligne (deux-par-un quand tout va bien).
    static let enTeteBandeau: CGFloat = 48

    /// `lignes` : les lignes qui tiennent dans `hauteur`.
    static func lignes(_ hauteur: CGFloat, haute: CGFloat = ligne) -> Int { max(0, Int((hauteur + ecart) / (haute + ecart))) }

    /// - Parameters:
    ///   - largeur/hauteur: la place intérieure de la tuile.
    ///   - pannes: services en panne ; `autres` : lents ou pas vérifiés ; `sains` : le reste.
    ///   - journal: la première panne a un journal à montrer.
    static func dessin(largeur: CGFloat, hauteur: CGFloat, pannes: Int, autres: Int, sains: Int, journal: Bool,
                       nomLong: Bool = false) -> Dessin {
        let court = hauteur < 200 && largeur >= 260
        let aCote = court && pannes + autres > 0
        let bandeau = court && !aCote
        let largeurListe = aCote ? largeur - largeurCompte - 12 : largeur
        // Le titre et le gros compte au-dessus de la liste, hors 2 × 1.
        let enTete: CGFloat = aCote ? 0 : (bandeau ? enTeteBandeau : (largeur < largeurEtroite ? 82 : 92))
        let place = max(0, hauteur - enTete)

        // Plusieurs pannes, ou la colonne de droite d'un 2 × 1 (« ce qui ne va pas ») : les sains se disent en une ligne.
        let nommerSains = pannes < 2 && !aCote
        func besoin(_ colonnes: Int, apresDetail: Bool) -> (rangees: Int, items: Int) {
            let items = (apresDetail ? max(0, pannes - 1) : pannes) + autres + (nommerSains ? sains : 0)
            let pied = !nommerSains && sains > 0 ? 1 : 0
            return ((items + colonnes - 1) / colonnes + pied, items)
        }
        // Deux colonnes au-delà de ce qu'une seule tient (huit au plus) : en 2 × 1 et 2 × 2.
        func colonnes(_ items: Int, _ rangees: Int) -> Int {
            if bandeau { return items > 1 ? 2 : 1 }
            return largeurListe >= largeurDeuxColonnes && items > min(rangees, 8) ? 2 : 1
        }
        // Étroite et haute (1 × 2), un nom long prend une seconde ligne plutôt que de se couper.
        let ligneDeNom: CGFloat = nomLong && !court && largeurListe < largeurEtroite ? 22 : 0
        func rangeesSous(_ detail: Detail) -> Int {
            lignes(detail == .aucun ? place : place - detail.hauteur - ligneDeNom - 8)
        }

        // Étroite, le journal coupé à dix caractères n'apprend rien.
        let journal = journal && largeurListe >= largeurEtroite
        var detail = Detail.aucun
        if pannes > 0 {
            var candidats: [Detail] = journal ? [.complet, .sansJournal, .compact, .court] : [.sansJournal, .compact, .court]
            candidats = candidats.filter { $0.hauteur + ligneDeNom <= place }
            let toutTient = candidats.first { d in
                let r = rangeesSous(d), items = besoin(1, apresDetail: true).items
                return besoin(colonnes(items, r), apresDetail: true).rangees <= r
            }
            // Sinon le détail qui garde le bouton et au moins la ligne « + N » ; à défaut le plus court.
            let resteAdire = besoin(1, apresDetail: true).rangees > 0
            let avecPied = candidats.first { $0.bouton && $0 != .complet && (!resteAdire || rangeesSous($0) >= 1) }
            detail = toutTient ?? avecPied ?? candidats.last ?? .aucun
        }

        let apres = detail != .aucun
        let rangees = rangeesSous(detail)
        let items = besoin(1, apresDetail: apres).items
        let cols = colonnes(items, rangees)
        let sainsEnLigne = !nommerSains && sains > 0
        var nommes = items
        var grilleRangees = (items + cols - 1) / cols
        if grilleRangees + (sainsEnLigne ? 1 : 0) > rangees {
            grilleRangees = max(0, rangees - 1)
            nommes = min(items, grilleRangees * cols)
        }
        // Qui est caché : la liste va des pannes aux sains.
        let pannesListe = max(0, pannes - (apres ? 1 : 0))
        let pannesCachees = max(0, pannesListe - nommes)
        let autresCaches = max(0, autres - max(0, nommes - pannesListe))
        let sainsNommes = nommerSains ? max(0, nommes - pannesListe - autres) : 0
        let sainsCaches = sains - sainsNommes

        // Peu de lignes, rien de caché, une colonne : le texte grandit ; les lignes ne s'écartent jamais pour combler la hauteur.
        var hauteurLigne = ligne
        var grand = false
        if !court, !apres, cols == 1, nommes > 0, pannesCachees + autresCaches + sainsCaches == 0 {
            let haute = largeurListe < largeurEtroite ? ligneAeree : ligneGrande
            if lignes(place, haute: haute) >= nommes {
                hauteurLigne = haute
                grand = haute == ligneGrande
            }
        }
        return Dessin(aCote: aCote, bandeau: bandeau, detail: detail, colonnes: cols, nommes: nommes, pannesCachees: pannesCachees,
                      autresCaches: autresCaches, sainsCaches: sainsCaches, sainsNommes: sainsNommes,
                      hauteurLigne: hauteurLigne, grand: grand)
    }

    /// La ligne « + N » : ce qui n'est pas nommé, les problèmes d'abord. nil = tout est nommé.
    static func reste(_ d: Dessin) -> String? {
        var mots: [String] = []
        if d.pannesCachees > 0 { mots.append(L("+\(d.pannesCachees) en panne")) }
        if d.autresCaches > 0 { mots.append(L("+\(d.autresCaches) à voir")) }
        if d.sainsCaches > 0 {
            // « + 12 » seulement quand des sains sont nommés au-dessus.
            let plus = d.sainsNommes > 0 ? "+" : ""
            mots.append("\(plus)\(d.sainsCaches) " + L("en service"))
        }
        return mots.isEmpty ? nil : mots.joined(separator: " · ")
    }

    /// Les coupes d'un texte trop long, de la plus longue à la plus courte, toujours en fin de mot.
    static func coupes(_ texte: String) -> [String] {
        let mots = texte.split(separator: " ")
        guard mots.count > 1 else { return [texte] }
        let courtes = stride(from: mots.count - 1, through: 1, by: -1).prefix(24)
            .map { mots.prefix($0).joined(separator: " ") + "…" }
        return [texte] + courtes
    }

    /// « depuis 12 min ». nil quand la date manque ou est dans le futur (horloge du Mac reculée).
    static func depuis(_ debut: Date?, _ maintenant: Date) -> String? {
        guard let debut else { return nil }
        let s = maintenant.timeIntervalSince(debut)
        guard s >= 0 else { return nil }
        let m = Int(s / 60)
        if m < 1 { return L("depuis moins d'une minute") }
        if m < 60 { return L("depuis \(m) min") }
        if m < 1440 { return L("depuis \(m / 60) h") }
        return L("depuis \(m / 1440) j")
    }

    /// L'âge seul (« 12 min »), quand la phrase entière ne tient pas à côté du nom.
    static func age(_ date: Date, _ maintenant: Date) -> String {
        let m = max(0, Int(maintenant.timeIntervalSince(date) / 60))
        return m < 60 ? "\(m) min" : (m < 1440 ? "\(m / 60) h" : L("\(m / 1440) j"))
    }

    /// Un service qu'on n'a pas mesuré ne se dit jamais en service : « vu il y a 12 min » ou « pas encore vérifié ».
    static func nonVerifie(vu: Date?, _ maintenant: Date) -> String {
        guard let vu else { return L("pas encore vérifié") }
        let m = max(0, Int(maintenant.timeIntervalSince(vu) / 60))
        if m < 60 { return L("vu il y a \(m) min") }
        if m < 1440 { return L("vu il y a \(m / 60) h") }
        return L("vu il y a \(m / 1440) j")
    }
}

/// Les services rangés pour la carte : pannes (critiques en tête), lents puis pas vérifiés, sains par nom.
struct TriServices {
    let pannes: [ServiceItem]
    let lents: [ServiceItem]
    let nonVerifies: [ServiceItem]
    let sains: [ServiceItem]

    init(_ services: [ServiceItem]) {
        pannes = services.filter { $0.status == .down }.sorted { ($0.critical ? 0 : 1) < ($1.critical ? 0 : 1) }
        lents = services.filter { $0.status == .warn && !$0.nonVerifie }
        nonVerifies = services.filter { $0.status != .down && $0.nonVerifie }
        sains = services.filter { $0.status == .ok && !$0.nonVerifie }.sorted { $0.name < $1.name }
    }

    var total: Int { pannes.count + lents.count + nonVerifies.count + sains.count }
    var autres: [ServiceItem] { lents + nonVerifies }

    /// Le gros chiffre : ce qui répond, sur ce qu'on surveille. Un service pas vérifié ne compte pas comme répondant.
    var compte: Int { total - pannes.count - nonVerifies.count }

    var mot: String {
        if !pannes.isEmpty { return pannes.count > 1 ? L("\(pannes.count) incidents") : L("1 incident") }
        if !lents.isEmpty { return L("\(lents.count) à surveiller") }
        if !nonVerifies.isEmpty { return L("\(nonVerifies.count) à vérifier") }
        return L("en service")
    }

    func teinte(_ p: Palette) -> Color {
        if !pannes.isEmpty { return p.accent }
        if !lents.isEmpty { return p.gold }
        return nonVerifies.isEmpty ? p.moss : p.textMuted
    }
}

/// Le symbole d'un service : sa FORME dit l'état, la couleur le répète.
struct SigneService: View {
    let s: ServiceItem
    let p: Palette
    var corps: CGFloat = 11

    var body: some View {
        let (nom, teinte): (String, Color) = if s.status == .down { ("exclamationmark.triangle.fill", p.accent) }
            else if s.nonVerifie { ("circle", p.textMuted) }
            else if s.status == .warn { ("exclamationmark.circle.fill", p.gold) }
            else { ("circle.fill", p.moss) }
        Image(systemName: nom).font(.system(size: s.status == .ok && !s.nonVerifie ? corps - 2 : corps, weight: .semibold))
            .foregroundStyle(teinte).frame(width: corps + 3)
    }
}

/// Une ligne de texte coupée en fin de mot.
struct TexteEnMots: View {
    let texte: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(PlanServices.coupes(texte), id: \.self) { Text($0).lineLimit(1).fixedSize(horizontal: true, vertical: false) }
            // Un seul mot plus long que la place : réduit à 90 % au plus, puis il faut bien le couper.
            Text(texte).lineLimit(1).minimumScaleFactor(0.9).truncationMode(.tail)
        }
    }
}

struct ServicesView: View {
    let p: Palette
    let services: [ServiceItem]
    /// Rien à surveiller (`DisplayState.servicesAConfigurer`, P4b) : la tuile dit comment ajouter un service.
    var aConfigurer = false
    /// La hauteur que la tuile aimerait avoir quand rien ne la lui impose (bande, rail).
    var hauteurIdeale: CGFloat = 138
    @State private var copie = false

    var body: some View {
        Group {
            if services.isEmpty, aConfigurer {
                vide {
                    // La colonne (1 × 2) est trop étroite pour l'invitation commune, qui débordait de sa case.
                    ViewThatFits(in: .horizontal) {
                        InvitationABrancher(p: p, texte: .services, cible: .services).frame(minWidth: 260)
                        invitationEtroite
                    }
                    .padding(.top, 6)
                }
            } else if services.isEmpty {
                // Pas encore chargé → placeholder neutre (jamais de fausse info).
                vide {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(L("Connexion aux services…")).font(Typo.sans(16)).foregroundStyle(p.textDim)
                    }.padding(.top, 4)
                }
            } else {
                GeometryReader { geo in
                    // `HorlogeVivante` : « depuis 12 min » avance. C'est une DONNÉE, pas un décor.
                    HorlogeVivante(intervalle: 60, decor: false) { maintenant in
                        tableau(TriServices(services), taille: geo.size, maintenant: maintenant)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                            .clipped()
                    }
                }
                .frame(minHeight: 0, idealHeight: hauteurIdeale, maxHeight: .infinity)
            }
        }
    }

    private var invitationEtroite: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(InvitationTexte.services.titre).font(Typo.sans(16, weight: .semibold)).foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
            Button { ClicDock.ouvrirReglagesA?(.services) } label: {
                Text(InvitationTexte.services.bouton).font(Typo.sans(14, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).padding(.horizontal, 14).frame(height: 44)
                    .background(Capsule().fill(p.accent)).contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func vide(@ViewBuilder _ contenu: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(p: p, title: L("Services"))
            contenu()
            Spacer(minLength: 0)
        }
    }

    // MARK: - La disposition

    @ViewBuilder private func tableau(_ t: TriServices, taille: CGSize, maintenant: Date) -> some View {
        let plan = PlanServices.dessin(largeur: taille.width, hauteur: taille.height, pannes: t.pannes.count,
                                       autres: t.autres.count, sains: t.sains.count,
                                       journal: t.pannes.first.map { journal($0) != nil } ?? false,
                                       nomLong: t.pannes.first.map(nomLong) ?? false)
        let ids = services.map { "\($0.name)\($0.status)\($0.nonVerifie)" }
        Group {
            if plan.aCote {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        SectionLabel(p: p, title: L("Services"))
                        chiffre(t, corps: 44)
                        Text(t.mot).font(Typo.sans(16, weight: .medium)).foregroundStyle(t.teinte(p))
                            .lineLimit(2).minimumScaleFactor(0.9).fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity).animationMouvement(.fondu, value: t.mot)
                    }
                    .frame(width: PlanServices.largeurCompte, alignment: .leading)
                    liste(t, plan, largeur: taille.width - PlanServices.largeurCompte - 12, maintenant: maintenant)
                        .frame(maxHeight: .infinity, alignment: t.pannes.isEmpty ? .center : .top)
                }
            } else if plan.bandeau {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(L("Services").uppercased()).font(Typo.sans(14, weight: .semibold)).tracking(1.2)
                            .foregroundStyle(p.textDim).lineLimit(1)
                        Spacer(minLength: 8)
                        chiffre(t, corps: 36)
                        Text(t.mot).font(Typo.sans(16, weight: .medium)).foregroundStyle(t.teinte(p)).lineLimit(1)
                    }
                    .frame(height: PlanServices.enTeteBandeau - 8)
                    liste(t, plan, largeur: taille.width, maintenant: maintenant)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
            } else {
                let etroit = taille.width < PlanServices.largeurEtroite
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(p: p, title: L("Services"))
                    enTete(t, etroit: etroit)
                    liste(t, plan, largeur: taille.width, maintenant: maintenant)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .animationMouvement(.petit, value: ids)
    }

    private func chiffre(_ t: TriServices, corps: CGFloat) -> some View {
        ChiffresRubanAjustes(texte: "\(t.compte)/\(t.total)", taille: corps, minimum: 0.6)
            .foregroundStyle(t.pannes.isEmpty ? t.teinte(p) : p.text)
    }

    @ViewBuilder private func enTete(_ t: TriServices, etroit: Bool) -> some View {
        let mot = Text(t.mot).font(Typo.sans(etroit ? 16 : 18, weight: .medium)).foregroundStyle(t.teinte(p))
            .lineLimit(1).minimumScaleFactor(0.9)
            .contentTransition(.opacity).animationMouvement(.fondu, value: t.mot)
        if etroit {
            VStack(alignment: .leading, spacing: 0) { chiffre(t, corps: 38); mot }.frame(height: 56, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) { chiffre(t, corps: 48); mot; Spacer(minLength: 0) }
                .frame(height: 58)
        }
    }

    // MARK: - La liste

    private struct Rang: Identifiable { let id: String; let s: ServiceItem }

    private func rangs(_ t: TriServices, _ plan: PlanServices.Dessin) -> [Rang] {
        let sains = t.pannes.count < 2 && !plan.aCote ? t.sains : []
        let tous = Array(t.pannes.dropFirst(plan.detail == .aucun ? 0 : 1)) + t.autres + sains
        var vus: [String: Int] = [:]
        // Deux services de même nom gardent chacun leur ligne.
        return tous.prefix(plan.nommes).map { s in
            let n = vus[s.name, default: 0]
            vus[s.name] = n + 1
            return Rang(id: "\(s.name)#\(n)", s: s)
        }
    }

    /// Plus long que ce qu'une ligne de colonne étroite porte à 16 pt.
    private func nomLong(_ s: ServiceItem) -> Bool { s.name.count > 11 }

    private func liste(_ t: TriServices, _ plan: PlanServices.Dessin, largeur: CGFloat, maintenant: Date) -> some View {
        let lignes = rangs(t, plan)
        let parColonne = (lignes.count + plan.colonnes - 1) / max(1, plan.colonnes)
        return VStack(alignment: .leading, spacing: 8) {
            if plan.detail != .aucun, let premiere = t.pannes.first {
                bloc(premiere, plan.detail, autres: Array(t.pannes.dropFirst()), largeur: largeur, maintenant: maintenant,
                     deuxLignes: !plan.aCote && !plan.bandeau && largeur < PlanServices.largeurEtroite && nomLong(premiere))
                    .apparition(.remontee())
            }
            VStack(alignment: .leading, spacing: PlanServices.ecart) {
                if !lignes.isEmpty {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(0..<plan.colonnes, id: \.self) { c in
                            VStack(alignment: .leading, spacing: PlanServices.ecart) {
                                ForEach(lignes.dropFirst(c * parColonne).prefix(parColonne)) { r in
                                    rang(r.s, hauteur: plan.hauteurLigne, grand: plan.grand, maintenant: maintenant)
                                        .apparition(.remontee())
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                if let reste = PlanServices.reste(plan) {
                    // À l'étroit, les problèmes cachés seuls : le gros chiffre dit déjà combien répondent.
                    ViewThatFits(in: .horizontal) {
                        Text(reste).lineLimit(1).fixedSize()
                        Text(reste.components(separatedBy: " · ").first ?? reste).lineLimit(1).minimumScaleFactor(0.9)
                    }
                    .font(Typo.sans(14, weight: .medium)).foregroundStyle(p.textDim)
                        .frame(maxWidth: .infinity, minHeight: PlanServices.ligne, maxHeight: PlanServices.ligne, alignment: .leading)
                        .contentTransition(.opacity).animationMouvement(.fondu, value: reste)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Ce qu'on dit à droite d'un nom, de la forme la plus longue à la plus courte : la latence, la raison, « vu il y a… ».
    /// Un « OK » ne se répète pas : le point suffit.
    private func mesures(_ s: ServiceItem, maintenant: Date) -> [String] {
        if s.nonVerifie {
            let long = PlanServices.nonVerifie(vu: s.vu, maintenant)
            return s.vu.map { [long, PlanServices.age($0, maintenant)] } ?? [long]
        }
        return s.meta == "OK" || s.meta.isEmpty ? [] : PlanServices.coupes(s.meta).filter { $0 == s.meta || $0.count >= 9 }
    }

    /// Le NOM d'abord, en entier : la mesure se raccourcit, puis s'efface, avant qu'un nom ne soit coupé.
    private func rang(_ s: ServiceItem, hauteur: CGFloat, grand: Bool, maintenant: Date) -> some View {
        let teinte = s.status == .warn && !s.nonVerifie ? p.gold : p.textDim
        let encre = s.nonVerifie ? p.textMuted : p.text
        let nom: CGFloat = grand ? 20 : 16
        return HStack(spacing: 8) {
            SigneService(s: s, p: p, corps: grand ? 13 : 11)
            ViewThatFits(in: .horizontal) {
                ForEach(mesures(s, maintenant: maintenant), id: \.self) { droite in
                    HStack(spacing: 8) {
                        Text(s.name).font(Typo.sans(nom)).foregroundStyle(encre).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                        Text(droite).font(Typo.sans(grand ? 16 : 14)).foregroundStyle(teinte).lineLimit(1).fixedSize()
                    }
                }
                TexteEnMots(texte: s.name).font(Typo.sans(nom)).foregroundStyle(encre)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: hauteur)
    }

    // MARK: - L'incident

    /// La dernière ligne du journal, quand elle dit autre chose que la raison affichée.
    private func journal(_ s: ServiceItem) -> String? {
        guard let derniere = s.log?.split(separator: "\n").last.map(String.init), derniere != s.meta else { return nil }
        return derniere
    }

    private func bloc(_ inc: ServiceItem, _ detail: PlanServices.Detail, autres: [ServiceItem], largeur: CGFloat,
                      maintenant: Date, deuxLignes: Bool) -> some View {
        let depuis = PlanServices.depuis(inc.depuis, maintenant)
        let cause = inc.meta.isEmpty || inc.meta == "OK" ? L("hors-ligne") : inc.meta
        let etroit = largeur < PlanServices.largeurEtroite
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SigneService(s: inc, p: p, corps: etroit ? 12 : 14)
                if deuxLignes {
                    Text(inc.name).font(Typo.sans(16, weight: .semibold)).foregroundStyle(p.accent)
                        .lineLimit(2).minimumScaleFactor(0.9).truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    TexteEnMots(texte: inc.name).font(Typo.sans(etroit ? 16 : 18, weight: .semibold)).foregroundStyle(p.accent)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 22)
            if detail == .complet || detail == .sansJournal {
                if let depuis {
                    TexteEnMots(texte: depuis).font(Typo.sans(14, weight: .medium)).foregroundStyle(p.text).frame(height: 17)
                }
                TexteEnMots(texte: cause).font(Typo.sans(14)).foregroundStyle(p.textMuted).frame(height: 18)
            } else {
                TexteEnMots(texte: [depuis, cause].compactMap { $0 }.joined(separator: " · "))
                    .font(Typo.sans(14)).foregroundStyle(p.textMuted).frame(height: 17)
            }
            if detail == .complet, let log = journal(inc) {
                // La boîte épouse sa ligne : jamais deux fois plus large que ce qu'elle dit.
                Text(log).font(.system(size: 14, design: .monospaced)).foregroundStyle(p.textMuted)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(p.surfaceDeep, in: RoundedRectangle(cornerRadius: 8))
            }
            if detail.bouton {
                Button { copier(inc, autres: autres) } label: {
                    Text(copie ? L("✓ Copié") : (etroit ? L("⧉ Copier") : L("⧉ Copier en prompt IA")))
                        .font(Typo.sans(14, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(p.accent, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                        .contentTransition(.opacity)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, etroit ? 8 : 12).padding(.vertical, detail == .compact ? 7 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.inner))
        // Halo respirant si l'incident est CRITIQUE (= celui qui retient l'Ambient).
        .breathingGlow(p.accent, active: inc.critical)
    }

    /// Copie un prompt de diagnostic prêt à coller dans une IA (presse-papier).
    private func copier(_ inc: ServiceItem, autres: [ServiceItem]) {
        var prompt = L("Le service « \(inc.name) » de mon infra est en erreur (statut : \(inc.meta)).")
        if let log = inc.log, !log.isEmpty {
            prompt += "\n\n" + L("Derniers logs :") + "\n\(log)"
        }
        let noms = autres.map(\.name)
        if !noms.isEmpty { let liste = noms.joined(separator: ", "); prompt += "\n\n" + L("Autres services down : \(liste).") }
        prompt += "\n\n" + L("Diagnostique la cause probable et propose des commandes concrètes pour le remettre en ligne.")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        Mouvement.changer(.petit) { copie = true }
        Task { try? await Task.sleep(for: .seconds(2)); await MainActor.run { Mouvement.changer(.petit) { copie = false } } }
    }
}

/// Petite case (1 × 1) : le compte et un mot ; en panne, le NOM du service, pas le compte. Rien sous 22 pt.
struct PetiteFormeServices: View {
    let p: Palette
    let services: [ServiceItem]
    /// Rien à surveiller (P4b) : « aucun », pas « à lire ».
    var aConfigurer = false

    var body: some View {
        FormePetite {
            let t = TriServices(services)
            TitrePetiteForme(L("Services"), p)
            if services.isEmpty {
                Image(systemName: "circle.dashed").font(.system(size: 30)).foregroundStyle(p.textDim).padding(.vertical, 8)
                MotPetiteForme(aConfigurer ? L("aucun") : L("à lire"), p.textDim)
            } else if let premier = t.pannes.first {
                SigneService(s: premier, p: p, corps: 26).padding(.vertical, 4)
                MotPetiteForme(premier.name, p.accent)
                MotPetiteForme(t.pannes.count > 1 ? L("+\(t.pannes.count - 1) en panne") : L("en panne"), p.textDim)
            } else {
                Text("\(t.compte)/\(t.total)").font(Typo.number(44)).foregroundStyle(t.teinte(p))
                    .lineLimit(1).minimumScaleFactor(0.6).chiffreAnime(t.compte)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let s = t.autres.first { SigneService(s: s, p: p, corps: 17) }
                    MotPetiteForme(t.mot, t.teinte(p))
                }
            }
        }
    }
}
