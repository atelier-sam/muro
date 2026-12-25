import SwiftUI
import AppKit
import CoreText
import MonitorEngine

// Bloc musique — une seule vue pour deux emplacements : le héros du Dashboard (`large == false`) et le grand
// lecteur d'Ambient (`large == true`). Les deux pages du carrousel restent construites côte à côte et GLISSENT
// (`PagedDashboard`) : il n'y a plus de `matchedGeometryEffect` du bloc entre elles (il faisait voler les widgets
// d'une page à l'autre ; `ns` n'est conservé que pour la signature). Seules la bascule paroles ↔ lecteur et les
// changements de titre, d'artiste ou de lecture s'animent ici.

struct MusicBlock: View {
    let p: Palette
    let now: NowPlaying
    let ns: Namespace.ID
    var large: Bool   // true = ambient (grand), false = héros dashboard
    var compact: Bool = false   // true = tuile secondaire (une ligne)
    var lyrics: Lyrics? = nil
    var position: () -> Double = { 0 }
    var showLyrics: Bool = false
    /// Recherche des paroles d'un nouveau morceau en vol, l'ancien en avait (`AppModel.parolesEnAttente`).
    var parolesEnAttente: Bool = false
    var onToggleLyrics: () -> Void = {}
    var lyricsOffset: Double = 0
    var onNudgeLyrics: (Double) -> Void = { _ in }
    var onControl: (SpotifyAction) -> Void = { _ in }
    /// L'onde d'un gabarit d'ambient lit les mêmes niveaux que le fond de la scène.
    var levels: () -> AudioLevels = { .zero }
    var dynamism: Double = 0.6

    /// Le gabarit en vigueur (V1.7 étape 4) : celui du Dashboard tant que personne n'en a choisi un d'un plugin, ou quand
    /// le choisi n'a pas pu servir (la phrase dit pourquoi). Le dessin d'avant reste intact dans ces deux cas.
    @Environment(\.gabaritMusique) private var gabarit
    /// L'écran en hauteur change la place des rôles de l'Ambient (`PlanDispositionMusique.debout`), pas les rôles.
    @Environment(\.planCanevas) private var plan
    private var debout: Bool { plan.enHauteur }

    var body: some View {
        Group {
            if large {
                if case .plugin(_, let placements) = gabarit.ambient {
                    // Une hauteur FIXE, celle sur laquelle le gabarit a été jugé (`PlanGabaritMusique.tailleAmbient`).
                    MusiqueGabaritVue(p: p, now: now, surface: .ambient, placements: placements,
                                      lyrics: showLyrics ? lyrics : nil, position: position, levels: levels,
                                      dynamism: dynamism, onControl: onControl)
                        .frame(height: PlanGabaritMusique.tailleAmbient.height)
                } else { ambient }
            } else if compact {
                compactRow
            } else if case .plugin(_, let placements) = gabarit.tuile {
                MusiqueGabaritVue(p: p, now: now, surface: .tuile, placements: placements, onControl: onControl)
            } else {
                hero
            }
        }
    }

    // --- Compact : une ligne (mini pochette + titre + play) ---
    private var compactRow: some View {
        HStack(spacing: 11) {
            CoverArt(url: now.artURL, corner: 10).frame(width: 44, height: 44)
                .effetPochette(now, arrondi: 10)
            VStack(alignment: .leading, spacing: 1) {
                // Le libellé vient de `LibelleLecture` (une seule formule pour la tuile, ses formes compactes et l'Ambient).
                Text(LibelleLecture.etiquette(.aLEcoute, now: now, avecProvenance: false))
                    .font(Typo.sans(10, weight: .semibold)).tracking(0.8).foregroundStyle(p.accent)
                Text(now.titreAffiche).font(Typo.serif(17)).foregroundStyle(p.text).lineLimit(1)
            }
            Spacer(minLength: 0)
            // Les commandes natives communes (`CommandesLecture.swift`), à l'échelle de la ligne.
            HStack(spacing: 14) {
                GlypheTransport(sens: .precedent, encre: EncreTransport.theme(p), corps: 13) { onControl(.previous) }
                    .seulementSi(now.peut(.precedent))
                BoutonLectureVerre(accent: p.accent, encre: EncreTransport.theme(p), support: .uni,
                                   enLecture: now.isPlaying, diametre: 32, corps: 12) {
                    onControl(now.isPlaying ? .pause : .play)
                }.seulementSi(now.peutBasculer)
                GlypheTransport(sens: .suivant, encre: EncreTransport.theme(p), corps: 13) { onControl(.next) }
                    .seulementSi(now.peut(.suivant))
            }
        }
    }

    /// La question des paroles, tant qu'elle attend sa réponse ET qu'un morceau est là : sans morceau, elle n'aurait pas de sens.
    @Environment(\.questionParoles) private var questionPosee
    private var question: QuestionParoles? { now.title.isEmpty || now.sourceEnPanne ? nil : questionPosee }

    private var lyricsMode: Bool {
        question != nil || DispositionAmbient.choisir(demandees: showLyrics, presentes: lyrics != nil, enAttente: parolesEnAttente) == .paroles
    }

    private var badgeText: some View {
        Text(LibelleLecture.etiquette(.enLecture, now: now))
            .font(Typo.sans(14, weight: .medium)).tracking(1.2).foregroundStyle(p.textMuted)
            .contentTransition(.opacity).animationMouvement(.fondu, value: now.isPlaying)
    }

    // Barre transport SOBRE (encre) : ⏮ ⏯ ⏭ + bascule paroles + (sync) + volume.
    private var transportRow: some View {
        HStack(spacing: debout ? 18 : 22) {
            // Les commandes natives communes (`CommandesLecture.swift`). L'Ambient pose la musique sur le fond tiré de la
            // pochette (`GlowBackground`) : le verre y est celui d'une pochette, le glyphe à l'encre de sa palette lisible.
            GlypheTransport(sens: .precedent, encre: EncreTransport.theme(p), corps: 22) { onControl(.previous) }
                .seulementSi(now.peut(.precedent))
            BoutonLectureVerre(accent: p.accent, encre: EncreTransport.theme(p), support: .pochette,
                               enLecture: now.isPlaying, diametre: 54, corps: 20) {
                onControl(now.isPlaying ? .pause : .play)
            }.seulementSi(now.peutBasculer)
            GlypheTransport(sens: .suivant, encre: EncreTransport.theme(p), corps: 22) { onControl(.next) }
                .seulementSi(now.peut(.suivant))
            if lyrics != nil {
                Button(action: onToggleLyrics) {
                    Image(systemName: "quote.bubble\(showLyrics ? ".fill" : "")")
                        .font(.system(size: 18)).foregroundStyle(showLyrics ? p.text : p.textMuted)
                }.buttonStyle(.plain)
                .apparition(.fondu)
            }
            if lyricsMode, question == nil { syncStepper.apparition(.fondu) }
            Spacer(minLength: 14)
            if now.gestesComplets { volumeSlider }   // une source qui ne règle pas le volume n'en montre pas le curseur
        }
    }

    /// Ce qui change quand le morceau change : titre, artiste, album, paroles arrivées. Toute la disposition le suit en
    /// fondu (`.fondu`) : les textes se relaient, et ce qui est autour glisse vers sa nouvelle place au lieu d'y sauter.
    private struct ContenuMusique: Equatable {
        let titre: String, artiste: String, album: String, paroles: String?
    }

    @Environment(\.mouvementReduit) private var reduit

    // --- Ambient : la transformation paroles ↔ lecteur ---
    /// 24/11 : « ça saute de partout, alors qu'on devrait avoir une animation dédiée à cette transformation ». UNE
    /// disposition (`DispositionMusique`) dont l'avancement est animé : chaque rôle voyage de sa place « lecteur » à sa
    /// place « paroles » (`PlanDispositionMusique` dit le chemin et le vérifie sans collision). Avant, deux branches `if` se
    /// remplaçaient et des `matchedGeometryEffect` recollaient les morceaux : les textes se croisaient chacun à son corps et
    /// le bloc changeait de hauteur (l'horloge sautait). Sous « Réduire », rien ne voyage : les deux dispositions, figées,
    /// se fondent l'une dans l'autre.
    private var ambient: some View {
        let cible: Double = lyricsMode ? 1 : 0
        return ZStack(alignment: .topLeading) {
            if reduit {
                disposition(p: cible).id(lyricsMode).apparition(.fondu)
            } else {
                disposition(p: cible)
            }
        }
        // La porte au plus près : quand le mode et le contenu changent ensemble (les paroles d'un morceau qui n'en avait pas
        // arrivent), c'est la transformation qui donne son ressort à tout.
        .porte(.ambientParoles, value: lyricsMode)
        .animationMouvement(.fondu, value: ContenuMusique(titre: now.title, artiste: now.artist, album: now.album,
                                                          paroles: lyrics?.trackID))
    }

    /// Les rôles, du dessous au-dessus : l'identité passe SOUS la pochette (dessinée en dernier) en allant d'une place à
    /// l'autre.
    private func disposition(p cible: Double) -> some View {
        // Sans album (l'image partagée le retire), pas de tiret en l'air après l'artiste.
        let artisteLecteur = now.sourceEnPanne ? now.artist
            : [now.artist, now.album].filter { !$0.isEmpty }.joined(separator: " — ")
        return DispositionMusique(p: cible, debout: debout) {
            colonneParoles.roleMusique(.paroles, p: cible, debout: debout)
            progression.roleMusique(.progression, p: cible, debout: debout)
            if now.playlist != nil || !now.upNext.isEmpty {
                playlistLine.roleMusique(.playlist, p: cible, debout: debout)
            }
            transportRow.roleMusique(.commandes, p: cible, debout: debout)
            badgeText.roleMusique(.badge, p: cible, debout: debout)
            relais(now.title) {
                Text(now.titreAffiche).font(Typo.serif(PlanDispositionMusique.corpsTitreLecteur)).foregroundStyle(p.text)
                    .lineLimit(2).minimumScaleFactor(0.5)
            }
            .roleMusique(.titreLecteur, p: cible, debout: debout)
            relais(now.title) {
                Text(now.titreAffiche).font(Typo.serif(PlanDispositionMusique.corpsTitreParoles)).foregroundStyle(p.text)
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
            .roleMusique(.titreParoles, p: cible, debout: debout)
            relais(artisteLecteur) {
                // La phrase d'une source muette tient en entier (elle propose l'autre source) et n'a pas d'album.
                Text(artisteLecteur).font(Typo.sans(PlanDispositionMusique.corpsArtisteLecteur)).foregroundStyle(p.textMuted)
                    .lineLimit(now.sourceEnPanne ? 4 : 1)
                    .fixedSize(horizontal: false, vertical: now.sourceEnPanne)
            }
            .roleMusique(.artisteLecteur, p: cible, debout: debout)
            relais(now.artist) {
                Text(now.artist).font(Typo.sans(PlanDispositionMusique.corpsArtisteParoles)).foregroundStyle(p.textMuted)
                    .lineLimit(1)
            }
            .roleMusique(.artisteParoles, p: cible, debout: debout)
            // Deux lignes de titre au corps des paroles, jamais montrées : la place que l'identité réserve sous la pochette.
            Text(verbatim: "Ag\nAg").font(Typo.serif(PlanDispositionMusique.corpsTitreParoles)).lineLimit(2)
                .hidden().accessibilityHidden(true)
                .roleMusique(.reserveTitre, p: cible, debout: debout)
            CoverArt(url: now.artURL, corner: lyricsMode ? 22 : 24)
                .shadow(color: .black.opacity(lyricsMode ? 0.38 : 0.4), radius: lyricsMode ? 22 : 26, y: lyricsMode ? 10 : 12)
                .effetPochette(now, arrondi: lyricsMode ? 22 : 24)
                .roleMusique(.pochette, p: cible, debout: debout)
        }
    }

    /// Un texte qui en remplace un autre à la même place (`apparition(.relais)`) : jamais deux titres lisibles l'un sur
    /// l'autre, et le partant ne pèse plus sur la mise en page.
    private func relais<Contenu: View>(_ cle: String, @ViewBuilder _ contenu: () -> Contenu) -> some View {
        ZStack(alignment: .topLeading) {
            contenu().id(cle).apparition(.relais)
        }
    }

    /// Une pile de paroles PAR morceau (`id`) : les hauteurs mesurées et la ligne active de l'ancien ne servent jamais au
    /// nouveau. L'ancienne se fige et s'efface, la nouvelle paraît (relais) ; entre les deux (recherche en vol) la colonne
    /// reste vide, à sa place. Hors de la disposition des paroles, aucune pile : son horloge ne tourne pas pour rien.
    private var colonneParoles: some View {
        ZStack(alignment: .topLeading) {
            if let question {
                questionDesParoles(question).apparition(.relais)
            } else if lyricsMode, let ly = lyrics {
                LyricsView(p: p, lyrics: ly, position: position)
                    .id(ly.trackID)
                    .apparition(.relais)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Au milieu de la colonne, là où les paroles seraient. Les boutons ont la taille d'un doigt : le mur se touche.
    private func questionDesParoles(_ q: QuestionParoles) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: QuestionParoles.titre).font(Typo.serif(debout ? 34 : 38)).foregroundStyle(p.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: QuestionParoles.explication).font(Typo.sans(17)).foregroundStyle(p.textMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { q.repondre(true) } label: {
                    // Ici l'accent EST l'encre, claire ou sombre selon la pochette (`legibleOver`) : seul le fond s'y lit toujours.
                    Text(verbatim: QuestionParoles.oui).font(Typo.sans(17, weight: .semibold)).foregroundStyle(p.bg)
                        .padding(.horizontal, 30).frame(minHeight: 48).background(p.accent, in: Capsule()).contentShape(Capsule())
                }
                Button { q.repondre(false) } label: {
                    Text(verbatim: QuestionParoles.non).font(Typo.sans(17, weight: .medium)).foregroundStyle(p.text)
                        .padding(.horizontal, 22).frame(minHeight: 48).background(p.text.opacity(0.10), in: Capsule()).contentShape(Capsule())
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// La barre de progression et ses temps : n'existe que dans le lecteur.
    private var progression: some View {
        VStack(spacing: 6) {
            scrubBar(value: now.progress, height: 7) { frac in
                onControl(.seek(frac * max(1, now.durationSeconds)))
            }
            tempsEcoule(taille: 13)
        }
        .seulementAvecMorceau(now)
    }

    // Réglage de décalage des paroles (−/+ 0,3 s) — corrige une source mal calée.
    private var syncStepper: some View {
        HStack(spacing: 6) {
            Button { onNudgeLyrics(-0.3) } label: { Image(systemName: "minus") }.buttonStyle(.plain)
            Text(String(format: "%+.1fs", lyricsOffset)).font(Typo.number(12)).foregroundStyle(p.textMuted)
                .frame(width: 38)
            Button { onNudgeLyrics(0.3) } label: { Image(systemName: "plus") }.buttonStyle(.plain)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(p.textMuted)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(p.surfaceDeep, in: Capsule())
    }

    // Slider de volume actif : icône + barre cliquable/glissable (0–100).
    private var volumeSlider: some View {
        HStack(spacing: 12) {
            Image(systemName: now.volume == 0 ? "speaker.slash.fill"
                  : now.volume < 50 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                .font(.system(size: 16)).foregroundStyle(p.textMuted).frame(width: 22)
            scrubBar(value: Double(now.volume) / 100, height: 6) { frac in
                onControl(.setVolume(Int((frac * 100).rounded())))
            }
            .frame(width: debout ? 110 : 150)
        }
    }

    // Barre interactive générique : remplissage + poignée ; clic ou glissé = scrub.
    private func scrubBar(value: Double, height: CGFloat, onScrub: @escaping (Double) -> Void) -> some View {
        // Le dessin vit dans `BarreScrub`, partagé avec les gabarits de plugin (V1.7 étape 4).
        BarreScrub(p: p, valeur: value, hauteur: height, actif: now.gestesComplets, onScrub: onScrub)
    }

    /// « 1:23 ——— 3:45 » sous la barre. Le temps ÉCOULÉ est le seul chiffre qui change toutes les 3 s : il roule par Core
    /// Animation (`ChiffresRoulants`, `ChiffresCA.swift`), jamais par `numericText` en SwiftUI, dont chaque image de
    /// 0,45 s repassait tout le mur (ablation du 23/11 : avec les paroles, la cause des 13-15 % de processeur). La durée
    /// du morceau ne change que d'un morceau à l'autre : elle garde `chiffreAnime`, posé sur le nombre seul et non sur la
    /// rangée (`drawingGroup` rastérise tout ce qu'il enveloppe, `Spacer` compris, ≈ 340 pt pour deux nombres de 30 pt).
    /// Captures (instant figé) et « Réduire les animations » : la forme SwiftUI, `ChiffresRoulants` la choisit.
    @ViewBuilder private func tempsEcoule(taille: CGFloat) -> some View {
        HStack {
            ChiffresRoulants(texte: now.elapsed, taille: taille, couleur: p.textDim)
            Spacer()
            Text(now.duration).chiffreAnime(now.duration)
        }
        .font(Typo.sans(taille)).foregroundStyle(p.textDim)
    }

    // Une seule ligne discrète : contexte (playlist) + file d'attente.
    @ViewBuilder private var playlistLine: some View {
        HStack(spacing: 9) {
            if let pl = now.playlist {
                Text(L("Depuis · \(pl)")).font(Typo.sans(16, weight: .semibold)).foregroundStyle(p.accent).lineLimit(1)
            }
            if now.playlist != nil && !now.upNext.isEmpty {
                Circle().fill(p.textDim).frame(width: 3, height: 3)
            }
            if !now.upNext.isEmpty {
                Text(L("À suivre · \(now.upNext.prefix(3).map { $0.components(separatedBy: " — ").first ?? $0 }.joined(separator: " · "))"))
                    .font(Typo.sans(16)).foregroundStyle(p.textMuted).lineLimit(1).truncationMode(.tail)
            }
        }
        .contentTransition(.opacity)
        .animationMouvement(.fondu, value: (now.playlist ?? "") + now.upNext.joined())
    }

    // --- Héros dashboard : « Retenu, groupé » (maquette décidée le 1/12) ---
    private var hero: some View {
        TuileHerosMusique(p: p, now: now, phrase: gabarit.phrase, onControl: onControl)
    }
}

/// La tuile héros de la musique (30/11 : « je trouve le widget de musique Spotify pas très élégant… améliorer
/// l'agencement pour que ça puisse être plus joli » ; 1/12 : la version chargée « trop lourde », l'allégée séparait trop
/// le haut des commandes). La grille vient de `PlanTuileMusique` (la maquette « Retenu, groupé », en points) : la pochette
/// et, face à elle, UN bloc centré : source, titre, artiste, barre, heures, commandes réparties sur la largeur de la barre.
///
/// Le fond : la pochette elle-même, agrandie, floutée, sous un voile sombre UNIFORME dont l'épaisseur se CALCULE sur la
/// pochette (`FondPochette`) ; toute l'encre passe en blanc (`EncreTuile.surPochette`), la même dans les deux thèmes, et
/// le disque de lecture reste la seule couleur d'accent. Sans pochette (absente, pas encore lue, illisible) : la carte
/// normale à l'encre du thème, jamais un fond inventé.
///
/// L'album, le volume et « Ensuite » ne sont plus ici : la carte « Lecture » (`MusicDetail`) et le plein cadre les portent.
/// Ce qui ne change pas : un bouton qui ne partirait pas n'est pas dessiné (`peut`), les restants gardent leur place
/// (bord, centre, bord) ; la phrase d'une source en panne garde sa place (elle tient à la place de l'artiste, la barre
/// d'un morceau qu'on n'a pas se retire) ; la phrase d'un gabarit de plugin qui n'a pas pu servir se dit sous les
/// commandes.
struct TuileHerosMusique: View {
    let p: Palette
    let now: NowPlaying
    /// Le gabarit choisi n'a pas pu servir : la tuile le dit en une phrase, jamais un repli muet.
    let phrase: String?
    var onControl: (SpotifyAction) -> Void = { _ in }
    @Environment(\.planCanevas) private var plan

    /// Le fond de la pochette : sa fabrication, sa lecture et sa peinture vivent dans `FondMusique`, la pièce que le bandeau et
    /// la petite case emploient aussi (16/12).
    private let fond: FondMusique

    private typealias G = PlanTuileMusique

    /// La carte sur laquelle le fond et son voile se calculent : la case héros du mur.
    static let carteReference = Forme.large.taille(grille: .mur)

    init(p: Palette, now: NowPlaying, phrase: String?, onControl: @escaping (SpotifyAction) -> Void = { _ in }) {
        self.p = p; self.now = now; self.phrase = phrase; self.onControl = onControl
        // Née avec son fond quand la pochette est déjà floutée ou déjà décodée (cf `FondMusique.init`).
        self.fond = FondMusique(url: now.artURL, forme: .large)
    }

    /// Le fond à peindre pour CE morceau (jamais celui d'une autre pochette, même pendant qu'on floute la nouvelle).
    private var fondCourant: FondPochette.Fond? { fond.courant(pour: now.artURL) }
    /// L'encre de la tuile : blanche sur la pochette, celle du thème sur la carte normale.
    private var e: EncreTuile { fond.encre(p, pour: now.artURL) }

    /// Ce que la carte ajoute à sa marge (16, `Forme.margeTuile`) pour arriver à celle de la maquette (36).
    private var retrait: CGFloat { max(0, G.marge - Forme.large.margeTuile) }

    var body: some View {
        GeometryReader { g in
            let cote = G.cotePochette(interieur: g.size)
            let bloc = max(0, g.size.width - cote - G.ecartColonne)
            // Une rangée centrée verticalement : la pochette, puis le bloc centré face à elle.
            HStack(alignment: .center, spacing: G.ecartColonne) {
                pochette(cote)
                self.bloc(largeur: bloc).frame(width: bloc)
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .leading)
        }
        .padding(retrait)
        // Le fond couvre TOUTE la carte (marge comprise) et la déborde : il se coupe à l'arrondi de la carte, rien ne sort de
        // la carte. Sa fabrication et sa peinture : `FondMusique` (une seule pièce pour les quatre formes de la musique).
        .surFondDeMusique(fond, now: now, p: p, marge: Forme.large.margeTuile)
    }

    // MARK: Pochette et identité

    /// L'ombre tombe SOUS la pochette (décalée vers le bas, noire), jamais un halo symétrique qui salirait la carte.
    private func pochette(_ cote: CGFloat) -> some View {
        CoverArt(url: now.artURL, corner: G.rayonPochette)
            .frame(width: cote, height: cote)
            .shadow(color: .black.opacity(fondCourant == nil ? (p.estClair ? 0.18 : 0.4) : G.opaciteOmbre),
                    radius: G.flouOmbre, y: G.decalageOmbre)
            .effetPochette(now, arrondi: G.rayonPochette)
    }

    /// Le bloc face à la pochette, de haut en bas : la ligne source, le titre, l'artiste (l'album est dans le plein cadre
    /// et la carte), la barre et ses heures, les commandes ; la phrase d'un gabarit qui n'a pas pu servir en dernier.
    private func bloc(largeur: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ligneSource
            titre(largeur: largeur).padding(.top, G.ecartTitre)
            Text(now.artist)
                .font(Typo.sans(G.corpsArtiste))
                .foregroundStyle(e.seconde)
                // La phrase d'une source muette tient en entier (elle propose l'autre source), comme avant.
                .lineLimit(now.sourceEnPanne ? 4 : 1)
                .fixedSize(horizontal: false, vertical: now.sourceEnPanne)
                .contentTransition(.opacity).animationMouvement(.fondu, value: now.artist)
                .padding(.top, G.ecartArtiste)
            // Une source en panne n'a pas de morceau : pas de barre, les commandes restent.
            if !now.sourceEnPanne { progression.padding(.top, G.ecartProgres) }
            commandes(groupees: plan.grille != .mur && largeur > 360)
                .padding(.top, now.sourceEnPanne ? G.ecartProgres : G.ecartCommandes)
            if let phrase {
                Text(phrase).font(Typo.sans(11)).foregroundStyle(e.tierce).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, G.ecartCommandes)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// « Sur Spotify, depuis Nuit » : une phrase sans pastille, sans capitales espacées ni point médian
    /// (`LibelleLecture.ligneSource`).
    private var ligneSource: some View {
        Text(LibelleLecture.ligneSource(now: now)).font(Typo.sans(G.corpsSource)).foregroundStyle(e.source)
            .lineLimit(1).truncationMode(.tail)
            .contentTransition(.opacity)
            .animationMouvement(.fondu, value: LibelleLecture.ligneSource(now: now))
    }

    /// Le titre dans la police de TITRE du thème (`Typo.serif`, Inter semi-gras sous l'Atelier ; DESIGN.md : l'italique
    /// Playfair n'est une exception que pour la page Maison) : le plus grand corps qui le tient en deux lignes sans couper
    /// un mot (`PlanTuileMusique.corpsTitre`, mesuré par CoreText), au plancher sinon. Si la mesure s'est trompée de peu,
    /// SwiftUI réduit encore un peu (`minimumScaleFactor`) avant de couper : la coupe en fin de ligne n'est que le dernier
    /// filet de sécurité.
    private func titre(largeur: CGFloat) -> some View {
        let corps = MesureTitreMusique.corps(now.title, largeur: largeur * G.margeMesureTitre)
        return Text(now.title)
            .font(Typo.serif(corps))
            .foregroundStyle(e.texte)
            .lineLimit(2).minimumScaleFactor(0.75).truncationMode(.tail)
            .contentTransition(.opacity).animationMouvement(.fondu, value: now.title)
    }

    // MARK: Progression et commandes

    /// La barre sur toute la largeur du bloc (3 pt, sans pastille ; 6 pendant qu'on la glisse, quand la source le
    /// permet), puis le temps écoulé à gauche et le RESTANT à droite (ils roulent par Core Animation, `ChiffresRoulants`).
    private var progression: some View {
        VStack(spacing: G.ecartHeures) {
            BarreScrub(p: e.barre, valeur: now.progress, hauteur: G.barre, actif: now.gestesComplets,
                       remplissage: e.fil, poignee: 0, glissee: G.barreGlissee) { frac in
                onControl(.seek(frac * max(1, now.durationSeconds)))
            }
            HStack {
                ChiffresRoulants(texte: now.elapsed, taille: G.corpsTemps, couleur: e.temps)
                Spacer(minLength: 0)
                if let reste = LibelleLecture.tempsRestant(now: now) {
                    ChiffresRoulants(texte: reste, taille: G.corpsTemps, couleur: e.temps)
                }
            }
        }
        .seulementAvecMorceau(now)
    }

    /// Précédent au bord gauche, le disque de lecture au centre, suivant au bord droit, sur la largeur de la barre (retrait
    /// de 6). Les commandes natives communes (`GlypheTransport`, `BoutonLectureVerre` : SF Symbols semi-gras, disque à
    /// l'accent sous un verre clair) : zone de toucher de 44, appui à 0,92, pause ↔ lecture remplacés, rien en continu. Un
    /// geste que la source ne permet pas n'est pas dessiné ; sa place reste vide, pour que les autres ne bougent pas.
    ///
    /// `groupees` (bloc très large, hors référence) : trois boutons écartés d'un bout à l'autre de l'écran ne se lisent plus
    /// comme un lecteur ; ils se serrent à gauche, sous le titre.
    private func commandes(groupees: Bool) -> some View {
        let ecart: CGFloat = groupees ? 28 : .infinity
        return HStack(spacing: 0) {
            if now.peut(.precedent) {
                GlypheTransport(sens: .precedent, encre: e.icone, corps: G.corpsIcone, place: G.icone) { onControl(.previous) }
            } else { placeBouton }
            Spacer(minLength: 0).frame(maxWidth: ecart)
            if now.peutBasculer {
                // Sur la pochette floutée : le verre clair, glyphe blanc ; sans pochette, la carte du thème (surface unie).
                BoutonLectureVerre(accent: p.accent, encre: e.icone, support: fondCourant == nil ? .uni : .pochette,
                                   enLecture: now.isPlaying, diametre: G.disque, corps: G.iconeDisque) {
                    onControl(now.isPlaying ? .pause : .play)
                }
            } else {
                Color.clear.frame(width: G.disque, height: G.disque)
            }
            Spacer(minLength: 0).frame(maxWidth: ecart)
            if now.peut(.suivant) {
                GlypheTransport(sens: .suivant, encre: e.icone, corps: G.corpsIcone, place: G.icone) { onControl(.next) }
            } else { placeBouton }
        }
        .padding(.horizontal, G.retraitCommandes)
        .frame(height: G.disque)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// La place d'un bouton que la source ne permet pas : vide, de la même largeur que son dessin.
    private var placeBouton: some View { Color.clear.frame(width: G.icone, height: G.icone) }
}

/// L'encre de la tuile héros. Sur la pochette floutée : du BLANC à des opacités fixes (la maquette « Retenu, groupé »),
/// le même dans les deux thèmes, le voile garantissant le contraste. Sur la carte normale (pas de pochette) : l'encre du
/// thème, mêmes rôles.
struct EncreTuile {
    /// Le titre.
    let texte: Color
    /// La ligne source (72 %).
    let source: Color
    /// L'artiste, ou la phrase d'une source en panne (82 %).
    let seconde: Color
    /// La phrase d'un gabarit qui n'a pas pu servir.
    let tierce: Color
    /// Précédent et suivant (`EncreTransport` : l'encre de la surface à 92 %, la maquette native du 1/12).
    let icone: Color
    /// Le rempli de la barre (blanc plein).
    let fil: Color
    /// Le temps restant (66 %).
    let temps: Color
    /// La palette passée à `BarreScrub` : sa piste (`surfaceDeep`) est le blanc à 24 % sur la pochette.
    let barre: Palette

    static func surPochette(_ p: Palette) -> EncreTuile {
        let blanc = Color.white
        return EncreTuile(texte: blanc, source: blanc.opacity(0.72), seconde: blanc.opacity(0.82),
                          tierce: blanc.opacity(0.66), icone: EncreTransport.surPochette, fil: blanc,
                          temps: blanc.opacity(0.66), barre: p.avecPiste(blanc.opacity(0.24)))
    }

    static func carte(_ p: Palette) -> EncreTuile {
        EncreTuile(texte: p.text, source: p.textMuted, seconde: p.textMuted, tierce: p.textDim, icone: EncreTransport.theme(p),
                   fil: p.text, temps: p.textMuted, barre: p)
    }
}

private extension Palette {
    /// La même palette, piste de barre (`surfaceDeep`) remplacée.
    func avecPiste(_ piste: Color) -> Palette {
        Palette(bg: bg, surface: surface, surfaceDeep: piste, text: text, textMuted: textMuted, textDim: textDim,
                accent: accent, moss: moss, gold: gold, danger: danger, trait: trait, ombre: ombre, estClair: estClair)
    }
}

/// Une `CGImage` passée à une tâche détachée : immuable une fois rendue, elle ne se partage qu'en lecture.
struct UncheckedImage: @unchecked Sendable { let image: CGImage }

extension FondPochette.Couleur {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
}

/// La mesure du titre par CoreText, à la police de TITRE du thème (`ThemeActif.titres`, semi-gras : ce que `Typo.serif`
/// dessine). Une mesure par (police, titre, largeur) : la tuile se redessine toutes les 3 s avec la progression, le titre
/// ne se remesure pas ; un changement de thème, si.
@MainActor
enum MesureTitreMusique {
    private static var derniere: (police: String, titre: String, largeur: CGFloat, corps: CGFloat)?

    static func corps(_ titre: String, largeur: CGFloat) -> CGFloat {
        let famille = ThemeActif.titres
        if let d = derniere, d.police == famille, d.titre == titre, abs(d.largeur - largeur) < 0.5 { return d.corps }
        let c = PlanTuileMusique.corpsTitre(largeur: largeur) { mesurer(titre, famille: famille, corps: $0, largeur: largeur) }
        derniere = (famille, titre, largeur, c)
        return c
    }

    /// Le nombre de lignes du titre à ce corps, et si un mot est à lui seul plus large que la colonne (il serait coupé).
    /// Sans la police embarquée (une capture sans `Fonts.register`), la mesure dit « tient » : le texte garde son corps et
    /// la coupe en fin de ligne fait le reste.
    private static func mesurer(_ titre: String, famille: String, corps: CGFloat,
                                largeur: CGFloat) -> PlanTuileMusique.MesureTitre {
        // Le nom du thème est celui que `Font.custom` reçoit : un nom PostScript ou une famille.
        let parFamille = NSFontDescriptor(fontAttributes: [
            .family: famille, .traits: [NSFontDescriptor.TraitKey.weight: NSFont.Weight.semibold.rawValue]])
        guard Fonts.registered, let base = NSFont(name: famille, size: corps) ?? NSFont(descriptor: parFamille, size: corps)
        else {
            return PlanTuileMusique.MesureTitre(lignes: 1, motTropLarge: false)
        }
        // La graisse 600 de la police variable (axe « wght »), celle que SwiftUI dessine.
        let wght = 0x7767_6874 as NSNumber
        let desc = base.fontDescriptor.addingAttributes([.variation: [wght: 600]])
        let police = NSFont(descriptor: desc, size: corps) ?? base
        let attrs: [NSAttributedString.Key: Any] = [.font: police]
        let mot = titre.split(whereSeparator: \.isWhitespace).map { NSAttributedString(string: String($0), attributes: attrs).size().width }
            .max() ?? 0
        let chaine = NSAttributedString(string: titre, attributes: attrs) as CFAttributedString
        let cadre = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(chaine), CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: largeur, height: 10_000), transform: nil), nil)
        let lignes = CFArrayGetCount(CTFrameGetLines(cadre))
        return PlanTuileMusique.MesureTitre(lignes: lignes, motTropLarge: mot > largeur)
    }
}

extension NSImage {
    /// L'image en `CGImage`, pour en flouter le fond (`FondPochette.preparer`).
    var cgImagePochette: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
