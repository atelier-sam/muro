// RdvTuile.swift
//
// La tuile « Rendez-vous » dans toutes ses formes. Une seule vue : la place laissée décide de la disposition
// (`RdvTuilePlan.disposition`), les règles qui se calculent sont dans `RdvTuilePlan` (pures, testées). Toucher la tuile ouvre la
// carte plein écran (`RdvCarte`), qui montre tout.

import SwiftUI
import AppKit
import MonitorEngine

struct RdvView: View {
    let p: Palette
    let appointments: [Appointment]
    /// La forme demandée ; la disposition suit la place mesurée.
    var forme: Forme = .medium
    /// L'agenda n'a pas encore été lu (`DisplayState.attenteAgenda`) : la phrase du vide dit « Chargement… ».
    var attente: Bool = false
    /// Le connecteur que la personne a RETIRÉ (`DisplayState.retraitAgenda`).
    var retire: IdConnecteur? = nil
    /// Aucune source de rendez-vous configurée ni connecteur retiré (`DisplayState.agendaABrancher`, P4b).
    var sansAgenda: Bool = false
    /// Le calendrier du Mac comme source (`DisplayState.calendrierMac`, A5).
    var calendrier: EtatCalendrierMur = .nonChoisi

    /// Le prochain qui devient une ligne (et l'inverse) glisse de l'un à l'autre.
    @Namespace private var espace

    var body: some View {
        GeometryReader { geo in
            // Une horloge à la minute : « dans 25 min », la barre « en cours » et les rendez-vous finis suivent sans relevé.
            // Elle porte une DONNÉE, pas un décor (`decor: false`), et s'arrête hors de la page regardée.
            HorlogeVivante(intervalle: 60, decor: false) { maintenant in
                contenu(maintenant, taille: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    // MARK: Le contenu

    @ViewBuilder private func contenu(_ maintenant: Date, taille: CGSize) -> some View {
        let disposition = RdvTuilePlan.disposition(largeur: taille.width, hauteur: taille.height)
        let avenir = RdvTuilePlan.aVenir(appointments, maintenant: maintenant)
        let ids = RdvTuilePlan.identites(avenir)
        Group {
            if avenir.isEmpty {
                vide(disposition)
            } else {
                switch disposition {
                case .petite: petite(avenir, ids: ids, maintenant: maintenant, taille: taille)
                case .colonne: colonne(avenir, ids: ids, maintenant: maintenant, taille: taille)
                case .deux: deux(avenir, ids: ids, maintenant: maintenant, taille: taille)
                case .haute: haute(avenir, ids: ids, maintenant: maintenant, taille: taille)
                case .large: large(avenir, ids: ids, maintenant: maintenant, taille: taille)
                }
            }
        }
        .animationMouvement(.fondu, value: ids)
    }

    private func petite(_ rdv: [Appointment], ids: [String], maintenant: Date, taille: CGSize) -> some View {
        let t = RdvTuilePlan.tete(rdv)
        return bloc(t.tete, ids: ids, maintenant: maintenant, largeur: taille.width, style: .petite)
    }

    // Jamais de lignes écartées ni centrées pour remplir la hauteur : tout reste groupé en haut, et quand TOUT tient au grand
    // corps (peu de rendez-vous), le texte grandit.

    private func colonne(_ rdv: [Appointment], ids: [String], maintenant: Date, taille: CGSize) -> some View {
        let t = RdvTuilePlan.tete(rdv)
        let lignes = lignes(t, ids: ids, maintenant: maintenant)
        func compte(_ style: StyleTete, _ rang: Rang) -> Int {
            let place = taille.height - hauteurBloc(t.tete, maintenant: maintenant, largeur: taille.width, style: style) - espaceListe
            return RdvTuilePlan.tient(lignes.map { hauteurLigne($0, deuxRangs: true, rang: rang) }, disponible: place,
                                      ecart: ecartLignes, reste: hauteurReste)
        }
        let ample = compte(.colonneAmple, .ample) == lignes.count && Self.aucuneCoupeDePlus(lignes, place: { _ in taille.width })
        let style: StyleTete = ample ? .colonneAmple : .colonne
        let rang: Rang = ample ? .ample : .normal
        let n = compte(style, rang)
        let cachees = lignes.count - n
        return VStack(alignment: .leading, spacing: 0) {
            bloc(t.tete, ids: ids, maintenant: maintenant, largeur: taille.width, style: style)
            if !lignes.isEmpty {
                VStack(alignment: .leading, spacing: ecartLignes) {
                    ForEach(lignes.prefix(n)) { l in
                        ligne(l, deuxRangs: true, rang: rang, largeur: taille.width, maintenant: maintenant)
                    }
                    if cachees > 0 { reste(cachees) }
                }
                .padding(.top, espaceListe)
            }
        }
    }

    private func deux(_ rdv: [Appointment], ids: [String], maintenant: Date, taille: CGSize) -> some View {
        let t = RdvTuilePlan.tete(rdv)
        let place = taille.height - RdvTuilePlan.hauteurEnTete - espaceEnTete
        // La gauche s'élargit quand elle écrit « dans 25 min » ou « jusqu'à » à côté de l'heure.
        let part: CGFloat = switch t.tete.first.map({ RdvTuilePlan.instant($0, maintenant: maintenant) }) {
        case .bientot: 0.57
        case .enCours: 0.52
        default: 0.45
        }
        let largeurGauche = t.suite.isEmpty ? taille.width : (taille.width * part).rounded(.down)
        let largeurDroite = taille.width - largeurGauche - gouttiereColonnes
        let lignes = lignes(t, ids: ids, maintenant: maintenant).prefix(2)
        let n = RdvTuilePlan.tient(lignes.map { hauteurLigne($0, deuxRangs: false) }, disponible: place, ecart: ecartLignes, reste: 0)
        let cachees = t.suite.count - n
        let rangs = rangsDeTitre(Array(lignes.prefix(n)), rang: .normal, serree: true, largeur: largeurDroite,
                                 disponible: place, maintenant: maintenant)
        return VStack(alignment: .leading, spacing: espaceEnTete) {
            enTete(cachees: cachees)
            HStack(alignment: .top, spacing: 0) {
                bloc(t.tete, ids: ids, maintenant: maintenant, largeur: largeurGauche, style: .deux, hauteurMax: place)
                    .frame(width: largeurGauche, alignment: .topLeading)
                if !t.suite.isEmpty {
                    Rectangle().fill(p.trait).frame(width: 1, height: place)
                        .padding(.horizontal, (gouttiereColonnes - 1) / 2)
                    VStack(alignment: .leading, spacing: ecartLignes) {
                        ForEach(lignes.prefix(n)) { l in
                            ligne(l, deuxRangs: false, serree: true, lignesTitre: rangs[l.id] ?? 1, largeur: largeurDroite,
                                  maintenant: maintenant)
                        }
                    }
                    .frame(width: largeurDroite, alignment: .topLeading)
                }
            }
        }
    }

    private func haute(_ rdv: [Appointment], ids: [String], maintenant: Date, taille: CGSize) -> some View {
        let t = RdvTuilePlan.tete(rdv)
        let lignes = lignes(t, ids: ids, maintenant: maintenant)
        func compte(_ style: StyleTete, _ rang: Rang) -> Int {
            let place = taille.height - RdvTuilePlan.hauteurEnTete - espaceEnTete - hauteurTrait
                - hauteurBloc(t.tete, maintenant: maintenant, largeur: taille.width, style: style)
            return RdvTuilePlan.tient(lignes.map { hauteurLigne($0, deuxRangs: false, rang: rang) }, disponible: place,
                                      ecart: ecartLignes, reste: 0)
        }
        let ample = compte(.hauteAmple, .ample) == lignes.count
            && Self.aucuneCoupeDePlus(lignes, place: { taille.width - 13 - $0.colonneHeure - 7 })
        let style: StyleTete = ample ? .hauteAmple : .haute
        let rang: Rang = ample ? .ample : .normal
        let n = compte(style, rang)
        return VStack(alignment: .leading, spacing: 0) {
            enTete(cachees: lignes.count - n)
            bloc(t.tete, ids: ids, maintenant: maintenant, largeur: taille.width, style: style)
                .padding(.top, espaceEnTete)
            if n > 0 {
                Rectangle().fill(p.trait).frame(height: 1).padding(.vertical, (hauteurTrait - 1) / 2)
                VStack(alignment: .leading, spacing: ecartLignes) {
                    ForEach(lignes.prefix(n)) { l in
                        ligne(l, deuxRangs: false, rang: rang, largeur: taille.width, maintenant: maintenant)
                    }
                }
            }
        }
    }

    private func large(_ rdv: [Appointment], ids: [String], maintenant: Date, taille: CGSize) -> some View {
        let t = RdvTuilePlan.tete(rdv)
        let lignes = lignes(t, ids: ids, maintenant: maintenant)
        let place = taille.height - RdvTuilePlan.hauteurEnTete - espaceEnTete
        func compte(_ rang: Rang) -> Int {
            RdvTuilePlan.tient(lignes.map { hauteurLigne($0, deuxRangs: false, rang: rang) }, disponible: place,
                               ecart: ecartLignes, reste: 0)
        }
        // La gauche s'élargit quand elle écrit un grand chiffre ET « dans 25 min » ou « jusqu'à » à côté.
        func gauche(_ ample: Bool) -> CGFloat {
            let part: CGFloat = switch t.tete.first.map({ RdvTuilePlan.instant($0, maintenant: maintenant) }) {
            case .bientot, .enCours: ample ? 0.54 : 0.48
            default: 0.46
            }
            return lignes.isEmpty ? taille.width : (taille.width * part).rounded(.down)
        }
        func droite(_ ample: Bool) -> CGFloat { taille.width - gauche(ample) - 2 * gouttiereColonnes }
        let ample = compte(.ample) == lignes.count
            && Self.aucuneCoupeDePlus(lignes, place: { droite($0.police == Rang.ample.police) - 13 - $0.colonneHeure - 7 })
        let rang: Rang = ample ? .ample : .normal
        let style: StyleTete = ample ? .largeAmple : .large
        let n = compte(rang)
        let largeurGauche = gauche(ample)
        let largeurDroite = droite(ample)
        let rangs = rangsDeTitre(Array(lignes.prefix(n)), rang: rang, serree: false, largeur: largeurDroite,
                                 disponible: place, maintenant: maintenant)
        return VStack(alignment: .leading, spacing: espaceEnTete) {
            enTete(cachees: lignes.count - n)
            HStack(alignment: .top, spacing: 0) {
                bloc(t.tete, ids: ids, maintenant: maintenant, largeur: largeurGauche, style: style, hauteurMax: place)
                    .frame(width: largeurGauche, alignment: .topLeading)
                if !lignes.isEmpty {
                    Rectangle().fill(p.trait).frame(width: 1, height: place)
                        .padding(.horizontal, gouttiereColonnes - 0.5)
                    VStack(alignment: .leading, spacing: ecartLignes) {
                        ForEach(lignes.prefix(n)) { l in
                            ligne(l, deuxRangs: false, rang: rang, lignesTitre: rangs[l.id] ?? 1, largeur: largeurDroite,
                                  maintenant: maintenant)
                        }
                    }
                    .frame(width: largeurDroite, alignment: .topLeading)
                }
            }
        }
    }

    // MARK: Le vide

    @ViewBuilder private func vide(_ disposition: RdvTuilePlan.Disposition) -> some View {
        let cas = RdvTuilePlan.vide(attente: attente, sansAgenda: sansAgenda, calendrier: calendrier)
        if disposition == .petite || disposition == .colonne {
            VStack(alignment: .leading, spacing: 2) {
                TitrePetiteForme(L("RDV"), p)
                MotPetiteForme(cas == .sansAgenda ? L("Aucun agenda")
                               : cas == .calendrierAAutoriser ? L("À autoriser")
                               : cas == .chargement ? L("Chargement…") : RdvTuilePlan.phraseRienDePrevu, p.textDim)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: RdvTuilePlan.ecartVide) {
                SectionLabel(p: p, title: L("Prochains RDV")).frame(height: RdvTuilePlan.hauteurEnTete, alignment: .top)
                Group {
                    if let c = retire.flatMap(RegistreConnecteurs.connecteur) {
                        ConnexionRetireeVue(p: p, connecteur: c, taille: RdvTuilePlan.policeVide)
                    } else if cas == .sansAgenda {
                        InvitationABrancher(p: p, texte: .agenda, cible: .sourcesRendezVous)
                    } else {
                        Text(cas == .aucunAVenir ? RdvTuilePlan.phraseRienDePrevu
                             : RdvTuilePlan.phrase(cas, calendrier: calendrier))
                            .font(Typo.sans(RdvTuilePlan.policeVide)).foregroundStyle(p.textDim)
                    }
                }
                .frame(height: cas == .sansAgenda ? RdvTuilePlan.hauteurSansAgenda : RdvTuilePlan.hauteurVide, alignment: .top)
            }
        }
    }

    // MARK: Les morceaux

    private var espaceEnTete: CGFloat { 6 }
    private var espaceListe: CGFloat { 10 }
    private var ecartLignes: CGFloat { 6 }
    private var gouttiereColonnes: CGFloat { 17 }
    private var hauteurTrait: CGFloat { 17 }
    private var hauteurReste: CGFloat { 18 }

    private func enTete(cachees: Int) -> some View {
        SectionLabel(p: p, title: L("Prochains RDV"), trailing: cachees > 0 ? "+ \(cachees)" : nil)
            .frame(height: RdvTuilePlan.hauteurEnTete, alignment: .top)
    }

    private func reste(_ n: Int) -> some View {
        Text("+ \(n)").font(Typo.sans(14, weight: .semibold)).foregroundStyle(p.accent)
            .chiffreAnime(n)
            .frame(height: hauteurReste, alignment: .leading)
    }

    private func lignes(_ t: (tete: [Appointment], suite: [Appointment]), ids: [String], maintenant: Date) -> [RdvTuilePlan.Ligne] {
        RdvTuilePlan.lignes(t.suite, ids: Array(ids.dropFirst(t.tete.count)),
                            apres: t.tete.first.flatMap { RdvTuilePlan.jour($0, maintenant: maintenant) }, maintenant: maintenant)
    }

    // MARK: Le bloc du prochain

    /// Les cotes du bloc selon la place : une hauteur fixe par élément, lue par la vue et par le compte.
    struct StyleTete {
        /// Le grand chiffre.
        let heure: CGFloat
        let hauteurHeure: CGFloat
        /// Le titre : corps, hauteur d'une ligne, lignes au plus.
        let titre: CGFloat
        let ligneTitre: CGFloat
        let lignesTitre: Int
        /// Le titre d'une journée entière, devenu le grand texte.
        let grandTitre: CGFloat
        let ligneGrandTitre: CGFloat
        let lignesGrandTitre: Int
        /// « dans 25 min » à côté de l'heure ; sinon dessous.
        let aCote: Bool
        /// La durée avec le lieu (formes hautes seulement).
        let detail: Bool

        static let petite = StyleTete(heure: 38, hauteurHeure: 50, titre: 16, ligneTitre: 20, lignesTitre: 2,
                                      grandTitre: 30, ligneGrandTitre: 38, lignesGrandTitre: 3, aCote: false, detail: false)
        static let colonne = StyleTete(heure: 36, hauteurHeure: 48, titre: 16, ligneTitre: 20, lignesTitre: 3,
                                       grandTitre: 26, ligneGrandTitre: 33, lignesGrandTitre: 4, aCote: false, detail: false)
        static let deux = StyleTete(heure: 32, hauteurHeure: 43, titre: 16, ligneTitre: 20, lignesTitre: 2,
                                    grandTitre: 32, ligneGrandTitre: 41, lignesGrandTitre: 2, aCote: true, detail: false)
        static let haute = StyleTete(heure: 46, hauteurHeure: 60, titre: 20, ligneTitre: 26, lignesTitre: 2,
                                     grandTitre: 40, ligneGrandTitre: 51, lignesGrandTitre: 3, aCote: true, detail: true)
        static let colonneAmple = StyleTete(heure: 44, hauteurHeure: 58, titre: 19, ligneTitre: 24, lignesTitre: 4,
                                            grandTitre: 30, ligneGrandTitre: 38, lignesGrandTitre: 4, aCote: false, detail: false)
        static let hauteAmple = StyleTete(heure: 64, hauteurHeure: 80, titre: 26, ligneTitre: 33, lignesTitre: 3,
                                          grandTitre: 48, ligneGrandTitre: 60, lignesGrandTitre: 3, aCote: true, detail: true)
        static let largeAmple = StyleTete(heure: 60, hauteurHeure: 76, titre: 26, ligneTitre: 33, lignesTitre: 3,
                                          grandTitre: 46, ligneGrandTitre: 58, lignesGrandTitre: 4, aCote: true, detail: true)
        static let large = StyleTete(heure: 52, hauteurHeure: 68, titre: 22, ligneTitre: 28, lignesTitre: 3,
                                     grandTitre: 40, ligneGrandTitre: 51, lignesGrandTitre: 4, aCote: true, detail: true)
    }

    /// Les cotes d'une ligne de la liste.
    struct Rang {
        let police: CGFloat
        /// La hauteur d'un rang de texte.
        let hauteur: CGFloat
        /// La place de l'heure quand elle précède le titre.
        let colonneHeure: CGFloat

        static let normal = Rang(police: 15, hauteur: 22, colonneHeure: 58)
        static let ample = Rang(police: 18, hauteur: 28, colonneHeure: 70)
    }

    private static let hauteurMention: CGFloat = 18
    private static let hauteurBarre: CGFloat = 10
    private static let ecartTitres: CGFloat = 4
    private static let retraitPastille: CGFloat = 13

    /// Ce que le bloc contient, à sa hauteur : la vue et le compte lisent la MÊME liste.
    private struct Bloc {
        var jour: String? = nil
        /// « Toute la journée » ou « jusqu'à » (petite forme), au-dessus du grand texte.
        var mention: String? = nil
        var heure: String? = nil
        var jusqua = false
        var decompte: String? = nil
        var minutes: Int? = nil
        var barre: Double? = nil
        var titres: [(texte: String, lignes: Int, accent: Bool)] = []
        var grandTitre = false
        var detail: String? = nil
        var lieu: String? = nil
        /// Lignes du détail ou du lieu (un seul des deux existe) : deux quand la place le permet.
        var lignesLieu = 1
    }

    private func composer(_ tete: [Appointment], maintenant: Date, largeur: CGFloat, style: StyleTete,
                          hauteurMax: CGFloat) -> Bloc {
        var b = Bloc()
        guard let a = tete.first else { return b }
        let instant = RdvTuilePlan.instant(a, maintenant: maintenant)
        b.jour = RdvTuilePlan.jour(a, maintenant: maintenant)
        switch instant {
        case .journee:
            b.grandTitre = true
            b.mention = L("Toute la journée")
        case .enCours(let fraction):
            if RdvTuilePlan.finConnue(a) {
                b.jusqua = true
                b.heure = Self.heure(a.end)
                b.barre = fraction
                b.jour = nil
            } else {
                b.heure = a.time
            }
        case .bientot(let m):
            b.heure = a.time
            b.minutes = m
            b.decompte = m < 1 ? L("Maintenant") : L("dans \(m) min")
        case .plusTard:
            b.heure = a.time
        }

        // Les titres : deux lignes chacun quand deux rendez-vous partagent l'heure et que la place le permet, sinon une.
        let taille = b.grandTitre ? style.grandTitre : style.titre
        let max = b.grandTitre ? style.lignesGrandTitre : (tete.count > 1 ? 2 : style.lignesTitre)
        let mesure = Self.mesure(taille, gras: b.grandTitre)
        let retrait: CGFloat = tete.count > 1 ? Self.retraitPastille : 0
        func titres(_ lignes: Int) -> [(texte: String, lignes: Int, accent: Bool)] {
            tete.map { r in
                let c = RdvTuilePlan.coupe(r.title, lignes: lignes, largeur: (largeur - retrait) * 0.96, mesure: mesure)
                return (c.texte, Swift.max(1, c.lignes), r.categorie.accent)
            }
        }
        b.titres = titres(max)

        if tete.count == 1 {
            let lieu = a.place.isEmpty ? nil : a.place
            if style.detail {
                let parties = [RdvTuilePlan.duree(a), lieu].compactMap { $0 }
                b.detail = parties.isEmpty ? nil : Self.uneLigne(parties.joined(separator: " · "), largeur: largeur - 22)
            } else {
                b.lieu = lieu.map { Self.uneLigne($0, largeur: largeur) }
            }
        }
        // Ce qui ne tient pas dans la place donnée : le lieu d'abord, puis les lignes de titre.
        if hauteur(b, style: style) > hauteurMax { b.lieu = nil; b.detail = nil }
        if hauteur(b, style: style) > hauteurMax { b.titres = titres(1) }
        // Une hauteur donnée qui n'est pas pleine : titre et lieu s'y déroulent au lieu d'être coupés. Sans hauteur
        // donnée (`hauteurBloc`), les cotes du style valent : c'est elles que le compte de la liste retranche.
        guard hauteurMax.isFinite else { return b }
        for lignes in stride(from: max + 3, to: max, by: -1) {
            var essai = b
            essai.titres = titres(lignes)
            if hauteur(essai, style: style) <= hauteurMax { b = essai; break }
        }
        if let lieu = a.place.isEmpty ? nil : a.place, b.lieu != nil || b.detail != nil {
            let entier = b.detail != nil ? [RdvTuilePlan.duree(a), lieu].compactMap { $0 }.joined(separator: " · ") : lieu
            let c = RdvTuilePlan.coupe(entier, lignes: 2, largeur: (largeur - (b.detail != nil ? 22 : 0)) * 0.95,
                                       mesure: Self.mesure(14, gras: false))
            var essai = b
            essai.lignesLieu = c.lignes
            if essai.detail != nil { essai.detail = c.texte } else { essai.lieu = c.texte }
            if c.lignes > 1, hauteur(essai, style: style) <= hauteurMax { b = essai }
        }
        return b
    }

    private func hauteur(_ b: Bloc, style: StyleTete) -> CGFloat {
        var h: CGFloat = 0
        if b.jour != nil { h += Self.hauteurMention }
        if b.mention != nil { h += Self.hauteurMention }
        if b.jusqua, !style.aCote { h += Self.hauteurMention }
        if b.heure != nil { h += style.hauteurHeure }
        if b.decompte != nil, !style.aCote { h += Self.hauteurMention }
        if b.barre != nil { h += Self.hauteurBarre }
        let ligne = b.grandTitre ? style.ligneGrandTitre : style.ligneTitre
        h += b.titres.reduce(0) { $0 + CGFloat($1.lignes) * ligne }
        h += CGFloat(max(0, b.titres.count - 1)) * Self.ecartTitres
        if b.detail != nil { h += CGFloat(b.lignesLieu) * Self.hauteurMention + 4 }
        if b.lieu != nil { h += CGFloat(b.lignesLieu) * Self.hauteurMention }
        return h
    }

    private func hauteurBloc(_ tete: [Appointment], maintenant: Date, largeur: CGFloat, style: StyleTete) -> CGFloat {
        hauteur(composer(tete, maintenant: maintenant, largeur: largeur, style: style, hauteurMax: .infinity), style: style)
    }

    @ViewBuilder private func bloc(_ tete: [Appointment], ids: [String], maintenant: Date, largeur: CGFloat, style: StyleTete,
                                   hauteurMax: CGFloat = .infinity) -> some View {
        let b = composer(tete, maintenant: maintenant, largeur: largeur, style: style, hauteurMax: hauteurMax)
        let lieuMaison = tete.first?.place.hasPrefix(L("À domicile")) ?? false
        VStack(alignment: .leading, spacing: 0) {
            if let jour = b.jour { mention(jour, couleur: p.accent) }
            if let m = b.mention { mention(m, couleur: p.textMuted) }
            if b.jusqua, !style.aCote { mention(L("jusqu'à"), couleur: p.textMuted) }
            if let heure = b.heure {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if b.jusqua, style.aCote {
                        Text(L("jusqu'à")).font(Typo.sans(14, weight: .medium)).foregroundStyle(p.textMuted)
                    }
                    Text(heure).font(Typo.number(style.heure)).foregroundStyle(p.text).lineLimit(1)
                        .chiffreAnime(heure)
                    if style.aCote, let d = b.decompte { decompte(d, b.minutes) }
                }
                .minimumScaleFactor(0.9)
                .frame(height: style.hauteurHeure, alignment: .leading)
            }
            if !style.aCote, let d = b.decompte { decompte(d, b.minutes).frame(height: Self.hauteurMention, alignment: .leading) }
            if let f = b.barre { barre(f, largeur: min(largeur, 220)) }
            // Deux rendez-vous à la même heure : une pastille chacun, pour qu'ils ne se lisent pas comme un seul titre.
            let plusieurs = b.titres.count > 1
            VStack(alignment: .leading, spacing: Self.ecartTitres) {
                ForEach(Array(b.titres.enumerated()), id: \.offset) { i, t in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        if plusieurs {
                            Circle().fill(t.accent ? p.accent : p.moss).frame(width: 6, height: 6)
                                .frame(width: Self.retraitPastille, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                        }
                        Text(t.texte)
                            .font(b.grandTitre ? Typo.number(style.grandTitre) : Typo.sans(style.titre, weight: .medium))
                            .foregroundStyle(p.text)
                            .lineLimit(t.lignes)
                            .minimumScaleFactor(0.9)
                            .multilineTextAlignment(.leading)
                            // Sa hauteur réelle : l'estimation ne sert qu'au compte, jamais à laisser un trou sous le titre.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: largeur - (plusieurs ? Self.retraitPastille : 0), alignment: .topLeading)
                    }
                    .glisse(id: i < ids.count ? ids[i] : "tete-\(i)", dans: espace)
                }
            }
            if let d = b.detail {
                HStack(spacing: 6) {
                    if tete.first?.place.isEmpty == false {
                        Image(systemName: lieuMaison ? "house.fill" : "building.2.fill")
                            .font(.system(size: 13)).foregroundStyle(p.accent)
                    }
                    Text(d).font(Typo.sans(14)).foregroundStyle(p.textMuted).lineLimit(b.lignesLieu)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(height: CGFloat(b.lignesLieu) * Self.hauteurMention + 4, alignment: .bottomLeading)
            }
            if let lieu = b.lieu {
                Text(lieu).font(Typo.sans(14)).foregroundStyle(p.textMuted).lineLimit(b.lignesLieu)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: CGFloat(b.lignesLieu) * Self.hauteurMention, alignment: .leading)
            }
        }
        .frame(width: largeur, alignment: .leading)
        .id(ids.first ?? "")
        .apparition(.remontee())
    }

    private func mention(_ texte: String, couleur: Color) -> some View {
        Text(texte).font(Typo.sans(14, weight: .semibold)).foregroundStyle(couleur).lineLimit(1)
            .frame(height: Self.hauteurMention, alignment: .leading)
    }

    private func decompte(_ texte: String, _ minutes: Int?) -> some View {
        Text(texte).font(Typo.sans(15, weight: .semibold)).foregroundStyle(p.accent).lineLimit(1)
            .chiffreAnime(minutes ?? 0)
    }

    /// Où en est le rendez-vous en cours : elle avance à la minute, avec l'horloge, sans animation continue.
    private func barre(_ fraction: Double, largeur: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(p.surfaceDeep)
            Capsule().fill(p.accent).frame(width: max(4, largeur * min(1, max(0, fraction))))
        }
        .frame(width: largeur, height: 4)
        .frame(height: Self.hauteurBarre)
        .animationMouvement(.fondu, value: fraction)
    }

    // MARK: Les lignes de la liste

    private func hauteurLigne(_ l: RdvTuilePlan.Ligne, deuxRangs: Bool, rang: Rang = .normal) -> CGFloat {
        (l.enTeteJour == nil ? 0 : Self.hauteurMention) + (deuxRangs ? 2 * (rang.hauteur - 3) : rang.hauteur)
    }

    /// La place de l'heure d'une ligne et celle qu'elle laisse au titre : la vue et le compte lisent la même.
    private func colonnes(_ a: Appointment, serree: Bool, rang: Rang, largeur: CGFloat, maintenant: Date)
        -> (heure: CGFloat, titre: CGFloat) {
        let enCours: Bool = { if case .enCours = RdvTuilePlan.instant(a, maintenant: maintenant) { true } else { false } }()
        let heure: CGFloat = a.time.isEmpty && serree ? 0 : serree ? (enCours ? 54 : 42) : rang.colonneHeure
        let ecart: CGFloat = serree ? 6 : 7
        return (heure, largeur - 6 - ecart - (heure > 0 ? heure + ecart : 0))
    }

    /// La place laissée sous la liste revient aux titres coupés, du plus proche au plus lointain : un second rang chacun.
    private func rangsDeTitre(_ lignes: [RdvTuilePlan.Ligne], rang: Rang, serree: Bool, largeur: CGFloat,
                              disponible: CGFloat, maintenant: Date) -> [String: Int] {
        var reste = disponible - lignes.map { hauteurLigne($0, deuxRangs: false, rang: rang) }.reduce(0, +)
            - ecartLignes * CGFloat(max(0, lignes.count - 1))
        var rangs: [String: Int] = [:]
        for l in lignes where reste >= rang.hauteur {
            let place = colonnes(l.rdv, serree: serree, rang: rang, largeur: largeur, maintenant: maintenant).titre
            if Self.uneLigne(l.rdv.title, largeur: place, taille: rang.police) != l.rdv.title {
                rangs[l.id] = 2
                reste -= rang.hauteur
            }
        }
        return rangs
    }

    /// `serree` : la colonne de droite du 2 × 1, où l'heure prend juste sa place.
    private func ligne(_ l: RdvTuilePlan.Ligne, deuxRangs: Bool, serree: Bool = false, rang: Rang = .normal,
                       lignesTitre: Int = 1, largeur: CGFloat, maintenant: Date) -> some View {
        let a = l.rdv
        // Une journée entière n'a pas d'heure : son mot prend la place, jamais « 00:00 » ; dans la colonne serrée, le titre
        // prend toute la ligne.
        let enCours: Bool = { if case .enCours = RdvTuilePlan.instant(a, maintenant: maintenant) { true } else { false } }()
        let journee = a.time.isEmpty
        let heure = journee ? L("Journée") : enCours && RdvTuilePlan.finConnue(a) ? "→ \(Self.heure(a.end))" : a.time
        let places = colonnes(a, serree: serree, rang: rang, largeur: largeur, maintenant: maintenant)
        let colonneHeure = places.heure
        let pastille = Circle().fill(a.categorie.accent ? p.accent : p.moss).frame(width: 6, height: 6)
        let texteHeure = Text(heure).font(journee ? Typo.sans(rang.police - 1, weight: .semibold) : Typo.number(rang.police))
            .foregroundStyle(p.accent).lineLimit(1).minimumScaleFactor(0.9)
        let titre = { (place: CGFloat) -> Text in
            Text(Self.uneLigne(a.title, largeur: place, taille: rang.police)).font(Typo.sans(rang.police))
                .foregroundStyle(p.text)
        }
        return VStack(alignment: .leading, spacing: 0) {
            if let j = l.enTeteJour { mention(j, couleur: p.textMuted) }
            if deuxRangs {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) { pastille; texteHeure }.frame(height: rang.hauteur - 3)
                    titre(largeur).lineLimit(1).frame(height: rang.hauteur - 3)
                }
            } else if lignesTitre > 1 {
                HStack(alignment: .firstTextBaseline, spacing: serree ? 6 : 7) {
                    pastille.alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                    if colonneHeure > 0 { texteHeure.frame(width: colonneHeure, alignment: .leading) }
                    Text(RdvTuilePlan.coupe(a.title, lignes: lignesTitre, largeur: places.titre * 0.95,
                                            mesure: Self.mesure(rang.police, gras: false)).texte)
                        .font(Typo.sans(rang.police)).foregroundStyle(p.text)
                        .lineLimit(lignesTitre).fixedSize(horizontal: false, vertical: true)
                        .frame(width: places.titre, alignment: .leading)
                }
                .padding(.top, 2)
                .frame(height: CGFloat(lignesTitre) * rang.hauteur, alignment: .topLeading)
            } else {
                HStack(spacing: serree ? 6 : 7) {
                    pastille
                    if colonneHeure > 0 { texteHeure.frame(width: colonneHeure, alignment: .leading) }
                    titre(places.titre).lineLimit(1)
                }
                .frame(height: rang.hauteur)
            }
        }
        .frame(width: largeur, alignment: .leading)
        .glisse(id: l.id, dans: espace)
        .apparition(.remontee())
    }

    // MARK: Mesures

    /// Le grand corps ne coûte aucun titre : chacun de ceux qui tiennent entiers au corps normal tient aussi au grand.
    private static func aucuneCoupeDePlus(_ lignes: [RdvTuilePlan.Ligne], place: (Rang) -> CGFloat) -> Bool {
        func entier(_ titre: String, _ rang: Rang) -> Bool {
            uneLigne(titre, largeur: place(rang), taille: rang.police) == titre
        }
        return lignes.allSatisfy { entier($0.rdv.title, .ample) || !entier($0.rdv.title, .normal) }
    }

    /// Un texte d'UNE ligne, coupé en fin de mot.
    private static func uneLigne(_ texte: String, largeur: CGFloat, taille: CGFloat = 14) -> String {
        RdvTuilePlan.coupe(texte, lignes: 1, largeur: largeur * 0.95, mesure: mesure(taille, gras: false)).texte
    }

    private static func heure(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Traduction.locale; f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    /// La largeur d'un texte sur une ligne, dans la police de la tuile (celle du thème).
    private static func mesure(_ taille: CGFloat, gras: Bool) -> (String) -> CGFloat {
        let police = police(taille, gras: gras)
        return { ($0 as NSString).size(withAttributes: [.font: police]).width }
    }

    /// Les polices de mesure, gardées : chercher une famille dans le catalogue du système à chaque mesure, à chaque image d'un
    /// glissement de tuile, faisait perdre des images (`GrilleEchangeBancTests`).
    nonisolated(unsafe) private static let polices = NSCache<NSString, NSFont>()

    private static func police(_ taille: CGFloat, gras: Bool) -> NSFont {
        let famille = gras ? ThemeActif.titres : ThemeActif.corps
        let cle = "\(famille)|\(taille)|\(gras)|\(Fonts.registered)" as NSString
        if let police = polices.object(forKey: cle) { return police }
        let descripteur = NSFontDescriptor(fontAttributes: [
            .family: famille,
            .traits: [NSFontDescriptor.TraitKey.weight: gras ? NSFont.Weight.bold : NSFont.Weight.medium],
        ])
        let police = (Fonts.registered ? NSFont(descriptor: descripteur, size: taille) : nil)
            ?? NSFont.systemFont(ofSize: taille, weight: gras ? .bold : .medium)
        polices.setObject(police, forKey: cle)
        return police
    }
}
