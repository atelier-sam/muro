// RangeeRaccourcis.swift
//
// Les raccourcis dans l'EN-TÊTE du mur (phase R1, D3') : une rangée de boutons ronds, comme le bouton clé de
// l'application de gestion des secrets (06/11, demande d'un gros bouton pour l'ouvrir), premier de la rangée. Elle remplace le
// bouton clé seul sur les trois pages (Dashboard, Agents, Serveur) : même place, même rond de la hauteur
// de l'en-tête, clé terracotta sur fond teinté, aucun libellé (un rond de 44 pt ne porte pas de texte de
// 22 pt) — le libellé est dans l'aide au survol et dans la carte « … ».
//
// Trois règles héritées du bouton du gestionnaire de secrets :
//  - un échec (application absente, refus de macOS) se dit en phrase SOUS la rangée, en surimpression,
//    huit secondes : l'en-tête ne bouge pas pendant ce temps (une ligne de plus le ferait sauter) ;
//  - tout passe par `OuvreurRaccourci` (NSWorkspace, jamais un shell) ;
//  - une application désinstallée est grisée et marquée d'un triangle, jamais un bouton qui ne fait rien.
//
// Combien de boutons tiennent est décidé par `RangeeRaccourcisPlan` (pur, mesuré sur les vrais en-têtes).

import SwiftUI
import MonitorEngine

/// Ce que chaque en-tête reçoit du carrousel pour sa rangée : la liste, et où mènent une page ou le « … ».
/// Par défaut le gestionnaire de secrets seul (le bouton clé d'avant R1) : une scène sans carrousel (capture, test) garde sa clé.
/// `package` depuis P2d : la page Agents (module privé des sessions) le reçoit du carrousel et le passe à sa rangée.
public struct EnteteRaccourcis {
    public func aller(_ page: PageInterne) {
        // Une page n'ouvre aucune carte et n'a donc pas de point de départ à animer.
        onPage(page, OrigineCarte(id: .uneCarte, point: .zero))
    }

    var raccourcis: [Raccourci] = RegistreUnites.rangeeDeDepart(fixe: true)
    /// Imposé seulement par le banc de mesure, qui lève la limite pour voir où chaque en-tête déborde ; sinon
    /// chaque page prend les emplacements MESURÉS pour elle (`RangeeRaccourcisPlan.PageEntete`).
    var emplacementsForces: Int? = nil
    var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    var onPlus: (OrigineCarte) -> Void = { _ in }
    /// L'engrenage : ouvre les Réglages sous le pointeur. nil (capture, test) = pas d'engrenage.
    var onReglages: (@MainActor () -> Void)? = nil

    /// La valeur par défaut, pour une page d'un module qui n'a pas reçu de carrousel (capture, test). Un membre plutôt
    /// qu'un `package init()` : celui-ci ferait double emploi avec l'initialiseur membre à membre, qui reste interne.
    public static var parDefaut: EnteteRaccourcis { EnteteRaccourcis() }
}

/// `package` depuis P2d (le type, `body` et l'initialiseur d'un en-tête) : la page Agents pose sa rangée.
public struct RangeeRaccourcis: View {
    let p: Palette
    let raccourcis: [Raccourci]
    /// Diamètre des boutons : la hauteur de l'en-tête qui les accueille (44 au Dashboard et sur la page Serveur, 54 aux
    /// Agents).
    var diametre: CGFloat = RangeeRaccourcisPlan.diametre
    /// Police de la phrase d'échec.
    var police: CGFloat = 20
    /// Les places de la rangée (« … » compris) : celles de l'en-tête qui l'accueille.
    var emplacements: Int = RangeeRaccourcisPlan.emplacements
    var applications: ApplicationsInstallees = .partage
    var ouvreur: OuvreurRaccourci = .systeme
    /// Un raccourci mène à une page ou une carte du Dashboard (`RootView.ouvrirPage`).
    var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    /// Le bouton « … » : la carte de tous les raccourcis.
    var onPlus: (OrigineCarte) -> Void = { _ in }
    /// Capture seulement : l'état « échec » sans cliquer.
    var erreurInitiale: String? = nil
    /// L'engrenage des Réglages, en dernier, là où il tient (`RangeeRaccourcisPlan.reglagesTient`).
    var onReglages: (@MainActor () -> Void)? = nil

    /// La phrase d'échec (arrive, repart et s'efface par le même geste animé : `PhraseEchec`, audit I2).
    @State private var echec = PhraseEchec()
    @State private var dejaInitialise = false

    static let largeurErreur: CGFloat = 460

    private var avecReglages: Bool {
        onReglages != nil && RangeeRaccourcisPlan.reglagesTient(emplacements: emplacements, raccourcis: raccourcis.count)
    }

    private var repartition: RangeeRaccourcisPlan.Repartition {
        RangeeRaccourcisPlan.repartir(raccourcis, emplacements: emplacements - (avecReglages ? 1 : 0))
    }

    public var body: some View {
        HStack(spacing: RangeeRaccourcisPlan.ecart) {
            ForEach(repartition.visibles) { r in
                BoutonRaccourci(p: p, raccourci: r, diametre: diametre,
                                absent: r.applicationRequise.map { !applications.estInstallee($0) } ?? false,
                                applications: applications) { toucher(r, $0) }
                    .apparition(.fondu)
            }
            if repartition.avecPlus {
                BoutonPlus(p: p, caches: repartition.caches, diametre: diametre) {
                    onPlus(OrigineCarte(id: .plusRaccourcis, point: $0))
                }
                .apparition(.fondu)
            }
            if avecReglages, let onReglages {
                BoutonReglages(p: p, diametre: diametre, action: onReglages)
            }
        }
        .fixedSize()
        // Un bouton qui arrive ou part (édition des raccourcis, « Tout relancer » posé d'office) se fond et la rangée se
        // recale en glissant au lieu de sauter (audit I1). La porte est sur la rangée, au-dessus du `ForEach` et du `if`.
        .porte(.raccourcisRangee, value: ContenuRangee(boutons: repartition.visibles.map(\.id), avecPlus: repartition.avecPlus))
        .overlay(alignment: .topTrailing) {
            if let erreur = echec.phrase {
                Text(erreur)
                    .font(Typo.sans(police, weight: .medium)).foregroundStyle(p.text)
                    .lineLimit(2).multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.gold.opacity(0.6), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    // Largeur PROPOSÉE (la phrase s'y plie à sa taille), alignée à droite sous la rangée :
                    // sans elle, la surimpression hériterait de la largeur de la rangée et se plierait en colonne.
                    .frame(width: Self.largeurErreur, alignment: .trailing)
                    .offset(y: diametre + 8)
                    .apparition(.fondu)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .zIndex(1)
        .onAppear {
            guard !dejaInitialise else { return }
            dejaInitialise = true
            if let erreurInitiale { echec.poser(erreurInitiale) }
        }
    }

    private func toucher(_ r: Raccourci, _ point: CGPoint) {
        echec.effacer()   // en fondu : une retouche avant l'échéance ne fait pas disparaître la phrase à sec
        if case .page(let page) = r.action { onPage(page, OrigineCarte(id: .raccourci(r.id), point: point)); return }
        ouvreur.ouvrir(r) { echec.dire($0) }
    }
}

/// Ce que la rangée montre : quels boutons, et le « … » ou non. La valeur de la porte `raccourcisRangee`.
private struct ContenuRangee: Equatable {
    let boutons: [UUID]
    let avecPlus: Bool
}

extension RangeeRaccourcis {
    /// La rangée d'un en-tête : la liste et les gestes que le carrousel lui a donnés. Dans une extension pour
    /// garder l'initialiseur membre à membre (les Réglages et les captures passent la liste telle quelle).
    ///
    /// `capsuleDeFlux` : la pastille des services du Dashboard porte la capsule d'un flux douteux, plus large que
    /// son compte (`PageEntete.emplacements(capsuleDeFlux:)`).
    public init(p: Palette, entete: EnteteRaccourcis, page: RangeeRaccourcisPlan.PageEntete,
                 ouvreur: OuvreurRaccourci = .systeme, capsuleDeFlux: Bool = false) {
        self.init(p: p, raccourcis: entete.raccourcis, diametre: page.diametre, police: page.police,
                  emplacements: entete.emplacementsForces ?? page.emplacements(capsuleDeFlux: capsuleDeFlux), ouvreur: ouvreur,
                  onPage: entete.onPage, onPlus: entete.onPlus, onReglages: entete.onReglages)
    }
}

/// L'engrenage des Réglages : un rond plein, encre sur fond sombre, pour qu'on le distingue des raccourcis teintés.
/// Toucher ouvre la fenêtre des Réglages sous le pointeur (l'écran où l'on regarde), jamais sur le petit écran.
struct BoutonReglages: View {
    let p: Palette
    var diametre: CGFloat = RangeeRaccourcisPlan.diametre
    var action: @MainActor () -> Void

    @State private var survol = false

    var body: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: diametre * 0.46, weight: .semibold))
            .foregroundStyle(p.bg)
            .frame(width: diametre, height: diametre)
            .background(p.text.opacity(survol ? 0.8 : 1), in: Circle())
            .contentShape(Circle())
            .onHover { survol = $0 }
            .onTapGesture { action() }
            .help(L("Réglages"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Réglages"))
            .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Un bouton rond

/// Un raccourci : un rond de la couleur du bouton clé, son pictogramme au centre.
struct BoutonRaccourci: View {
    let p: Palette
    let raccourci: Raccourci
    var diametre: CGFloat = RangeeRaccourcisPlan.diametre
    /// L'application que le raccourci ouvre n'est plus installée.
    var absent = false
    var applications: ApplicationsInstallees = .partage
    var action: (CGPoint) -> Void

    @State private var survol = false

    var body: some View {
        pictogramme
            .frame(width: diametre, height: diametre)
            .background((survol ? p.accent.opacity(0.24) : p.accent.opacity(0.14)), in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if absent {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: diametre * 0.3)).foregroundStyle(p.gold)
                        .offset(x: 2, y: 2)
                }
            }
            .contentShape(Circle())
            .sourceDeCarte(.raccourci(raccourci.id))   // rond : la carte d'un raccourci part de son cadre et y revient
            .onHover { survol = $0 }
            .onTapGesture(coordinateSpace: .named("canvas")) { action($0) }
            .help(absent ? L("\(raccourci.libelle) (plus installé)") : raccourci.libelle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(absent ? L("\(raccourci.libelle), plus installé") : raccourci.libelle)
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var pictogramme: some View {
        switch raccourci.icone {
        case .symbole(let nom):
            // Le bouton clé de toujours : le symbole, terracotta, à 0,42 du diamètre.
            Image(systemName: nom)
                .font(.system(size: diametre * 0.42, weight: .semibold))
                .foregroundStyle(p.accent)
                .saturation(absent ? 0 : 1).opacity(absent ? 0.45 : 1)
        case .app(let id):
            if let image = applications.icone(id) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: diametre * 0.64, height: diametre * 0.64)
            } else {
                Image(systemName: "questionmark.app.dashed")
                    .font(.system(size: diametre * 0.42, weight: .semibold)).foregroundStyle(p.textMuted)
            }
        }
    }
}

/// Le bouton « … » : la carte des raccourcis qui ne tiennent pas dans la rangée.
struct BoutonPlus: View {
    let p: Palette
    let caches: Int
    var diametre: CGFloat = RangeeRaccourcisPlan.diametre
    var action: (CGPoint) -> Void

    @State private var survol = false

    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: diametre * 0.42, weight: .bold))
            .foregroundStyle(p.accent)
            .frame(width: diametre, height: diametre)
            .background((survol ? p.accent.opacity(0.24) : p.accent.opacity(0.14)), in: Circle())
            .contentShape(Circle())
            .sourceDeCarte(.plusRaccourcis)
            .onHover { survol = $0 }
            .onTapGesture(coordinateSpace: .named("canvas")) { action($0) }
            .help(caches == 1 ? L("1 autre raccourci") : L("\(caches) autres raccourcis"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(caches == 1 ? L("1 autre raccourci") : L("\(caches) autres raccourcis"))
            .accessibilityAddTraits(.isButton)
    }
}
