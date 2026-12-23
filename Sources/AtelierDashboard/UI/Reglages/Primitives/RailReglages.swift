import SwiftUI
import MonitorEngine

// MARK: - Le rail de gauche (PLAN §1.10, D-R4 : sept entrées, trois groupes)
//
// Un rail sur le rail du thème (`surfaceDeep`), la marque en Playfair, des intitulés de groupe en discret, des entrées de
// 16 pt d'icône. L'entrée choisie passe sur la carte, avec l'ombre chaude et l'icône d'accent (jamais un liseré, jamais un
// fond coloré). Un badge ambre dit CE QUI ATTEND une décision (le compte des plugins à régler).
//
// Le rail est pur : il reçoit des groupes et des identifiants, il ne connaît ni les sections ni leur contenu. La fenêtre le
// nourrit avec `SectionReglages`.

struct EntreeRail<ID: Hashable>: Identifiable {
    let id: ID
    let titre: String
    let icone: IconeReglage
    /// Le compte ambre à droite, `nil` ou 0 : rien.
    var badge: Int? = nil
}

struct GroupeRail<ID: Hashable>: Identifiable {
    /// L'intitulé du groupe (« Le mur »).
    let titre: String
    let entrees: [EntreeRail<ID>]
    var id: String { titre }
}

struct RailReglages<ID: Hashable>: View {
    @Environment(\.jetonsReglages) private var j
    let groupes: [GroupeRail<ID>]
    @Binding var choix: ID
    /// Dessine les trois pastilles de la fenêtre (CAPTURES seulement : dans la vraie fenêtre, ce sont celles du système, qui
    /// flottent à cet endroit ; on ne laisse alors que leur place).
    var feuxDessines = false

    var body: some View {
        let (grande, fine) = (j.ombres[0], j.ombres[1])
        VStack(alignment: .leading, spacing: 2) {
            feux
            marque
            ForEach(groupes) { g in
                Text(verbatim: g.titre).font(TypoReglages.groupeRail).foregroundStyle(j.discret)
                    .padding(.leading, 10).padding(.trailing, 10).padding(.top, 12).padding(.bottom, 4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(g.entrees) { e in
                    let actif = e.id == choix
                    Button { choix = e.id } label: {
                        HStack(spacing: 10) {
                            IconeReglageVue(icone: e.icone).foregroundStyle(actif ? j.accent : j.muet)
                            Text(verbatim: e.titre).font(TypoReglages.nom).foregroundStyle(j.texte).lineLimit(1)
                            Spacer(minLength: 0)
                            if let n = e.badge, n > 0 {
                                Text(verbatim: "\(n)").font(TypoReglages.badge).foregroundStyle(j.ambre)
                                    .padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(Capsule().fill(j.ambreDoux))
                                    .accessibilityLabel(Text(verbatim: L("\(n) à régler")))
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background {
                            if actif {
                                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(j.carte)
                                    .shadow(color: grande.couleur, radius: grande.rayon, x: 0, y: grande.y)
                                    .shadow(color: fine.couleur, radius: fine.rayon, x: 0, y: fine.y)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(actif ? [.isButton, .isSelected] : .isButton)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 12).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(j.rail)
        .animationMouvement(.petit, value: choix)
    }

    /// Les trois pastilles : 12 pt, 8 pt entre elles. Réservées (invisibles) dans la vraie fenêtre.
    private var feux: some View {
        HStack(spacing: 8) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(feuxDessines ? [Color(hex: "#e0584f"), Color(hex: "#e3b33a"), Color(hex: "#5fb556")][i] : .clear)
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 18)
        .accessibilityHidden(true)
    }

    private var marque: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: L("Réglages")).font(TypoReglages.marque).foregroundStyle(j.texte)
            Text(verbatim: IdentiteProduit.courante.nomAffiche).font(Typo.inter(11)).foregroundStyle(j.muet) // le nom du produit (P4)
        }
        .padding(.horizontal, 10).padding(.top, 2).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }
}
