// RaccourcisCarte.swift
//
// La carte plein écran des raccourcis, ouverte par le bouton « … » de la rangée de l'en-tête : TOUS les
// raccourcis, trois colonnes, paginés par boutons ‹ › (aucun défilement : sur le mur la molette change de page, cf
// RdvCarte). Rien sous 22 pt. Toucher un raccourci l'ouvre ; une application absente ou un échec se dit en
// phrase dans la barre du bas, huit secondes, sans rien déplacer.

import SwiftUI
import MonitorEngine

struct RaccourcisCarte: View {
    let p: Palette
    let raccourcis: [Raccourci]
    var applications: ApplicationsInstallees = .partage
    var ouvreur: OuvreurRaccourci = .systeme
    /// Page ou carte du Dashboard : le mur ferme cette carte d'abord (`RootView.ouvrirPage`).
    var onPage: (PageInterne, OrigineCarte) -> Void = { _, _ in }
    /// Capture seulement : page affichée au départ, phrase d'échec sans cliquer.
    var pageInitiale = 0
    var erreurInitiale: String? = nil

    @State private var page: Int?
    /// La phrase d'échec (arrive, repart et s'efface par le même geste animé : `PhraseEchec`, audit I3).
    @State private var echec = PhraseEchec()
    @State private var initialise = false

    var body: some View {
        GeometryReader { geo in
            // Une seule page, aussi haute que nécessaire, qui défile (19/12) : plus de ‹ n/N › à cliquer.
            let pages = RaccourcisCartePlan.pages(raccourcis, disponible: .greatestFiniteMagnitude)
            let nb = max(1, pages.count)
            let courante = min(max(0, page ?? pageInitiale), nb - 1)

            VStack(alignment: .leading, spacing: RaccourcisCartePlan.ecartBlocs) {
                Group {
                    if raccourcis.isEmpty {
                        Text(L("Aucun raccourci. Ajoute-les dans Réglages > Raccourcis."))
                            .font(Typo.sans(RaccourcisCartePlan.policeLibelle)).foregroundStyle(p.textMuted)
                    } else {
                        DragScroll { grille(pages[courante], largeur: geo.size.width).padding(.bottom, 2) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(courante)
                .apparition(.remontee())
                barre(total: raccourcis.count, page: courante, nbPages: nb)
                    .frame(height: RaccourcisCartePlan.hauteurBarre)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animationMouvement(.carte, value: courante)
        }
        .onAppear {
            guard !initialise else { return }
            initialise = true
            if let erreurInitiale { echec.poser(erreurInitiale) }
        }
    }

    // MARK: Grille

    private func grille(_ raccourcis: [Raccourci], largeur: CGFloat) -> some View {
        let n = RaccourcisCartePlan.colonnes
        let ecart = RaccourcisCartePlan.ecart
        let cellule = (largeur - CGFloat(n - 1) * ecart) / CGFloat(n)
        let rangees = stride(from: 0, to: raccourcis.count, by: n).map { Array(raccourcis[$0..<min($0 + n, raccourcis.count)]) }
        return VStack(alignment: .leading, spacing: ecart) {
            ForEach(Array(rangees.enumerated()), id: \.offset) { _, rangee in
                HStack(spacing: ecart) {
                    ForEach(rangee) { r in ligne(r, largeur: cellule) }
                    if rangee.count < n { Spacer(minLength: 0) }
                }
            }
        }
    }

    private func ligne(_ r: Raccourci, largeur: CGFloat) -> some View {
        let absente = r.applicationRequise.map { !applications.estInstallee($0) } ?? false
        let police = RaccourcisCartePlan.policeLibelle
        let place = largeur - RaccourcisCartePlan.icone - 14 - 36
        let l = LibelleRaccourcis.ajuster(r.libelle, largeur: place, lignesMax: 2) {
            LibelleRaccourci.largeur($0, taille: police)
        }
        return HStack(spacing: 14) {
            IconeRaccourciVue(p: p, icone: r.icone, cote: RaccourcisCartePlan.icone, absente: absente,
                              applications: applications)
            VStack(alignment: .leading, spacing: 2) {
                // Une ligne = un Text, jamais réduit (rien sous 22 pt) : un mot plus large que la place est
                // tronqué au milieu, le reste est plié aux mots entiers par le plan.
                ForEach(Array(l.lignes.enumerated()), id: \.offset) { _, ligne in
                    Text(ligne)
                        .font(Typo.sans(police, weight: .medium))
                        .foregroundStyle(absente ? p.textMuted : p.text)
                        .lineLimit(1).truncationMode(.middle)
                }
                if absente {
                    Text(L("plus installé")).font(Typo.sans(police)).foregroundStyle(p.gold).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(width: largeur, height: RaccourcisCartePlan.hauteurCellule, alignment: .leading)
        .background(p.surface, in: RoundedRectangle(cornerRadius: Radius.inner))
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named("canvas")) { toucher(r, $0) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(absente ? L("\(r.libelle), plus installé") : r.libelle)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Barre du bas

    private func barre(total: Int, page courante: Int, nbPages: Int) -> some View {
        HStack(spacing: 14) {
            if let erreur = echec.phrase {
                Text(erreur).font(Typo.sans(RaccourcisCartePlan.policeBarre, weight: .medium)).foregroundStyle(p.gold)
                    .lineLimit(1).minimumScaleFactor(0.8).apparition(.fondu)
            } else if total > 0 {
                Text(total == 1 ? L("1 raccourci") : L("\(total) raccourcis"))
                    .font(Typo.sans(RaccourcisCartePlan.policeBarre)).foregroundStyle(p.textMuted)
            }
            Spacer(minLength: 8)
            if nbPages > 1 {
                BoutonPage(p: p, symbole: "chevron.left", libelle: L("Page précédente"), actif: courante > 0,
                           hauteur: RaccourcisCartePlan.hauteurBarre) {
                    Mouvement.changer(.carte) { page = courante - 1 }
                }
                Text("\(courante + 1) / \(nbPages)").font(Typo.sans(RaccourcisCartePlan.policeBarre, weight: .semibold))
                    .foregroundStyle(p.text).frame(minWidth: 64)
                BoutonPage(p: p, symbole: "chevron.right", libelle: L("Page suivante"), actif: courante < nbPages - 1,
                           hauteur: RaccourcisCartePlan.hauteurBarre) {
                    Mouvement.changer(.carte) { page = courante + 1 }
                }
            }
        }
    }

    // MARK: Gestes

    private func toucher(_ r: Raccourci, _ point: CGPoint) {
        echec.effacer()   // en fondu : une retouche avant l'échéance ne fait pas disparaître la phrase à sec
        // La carte qui s'ouvre part d'une carte DÉJÀ ouverte : aucune source du mur, elle prend la place de celle-ci.
        if case .page(let destination) = r.action { onPage(destination, OrigineCarte(id: .uneCarte, point: point)); return }
        ouvreur.ouvrir(r) { echec.dire($0) }
    }
}
