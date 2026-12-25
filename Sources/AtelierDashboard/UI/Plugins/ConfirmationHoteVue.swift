import SwiftUI
import MonitorEngine

/// La question de l'hôte avant une commande qu'il ne prouve pas sans danger (`ModelePlugins.confirmation`), dans une feuille de la
/// fenêtre du mur. Une vue vide posée derrière le mur : la feuille s'ouvre sur la fenêtre, le mur ne se redessine pas.
///
/// Pas la boîte de dialogue du système : elle n'a qu'un titre et une phrase, et les faits doivent se lire un par ligne.
struct ConfirmationHoteVue: View {
    let modele: ModelePlugins

    var body: some View {
        // Seuls les deux boutons répondent. La fermeture de la feuille n'est pas une réponse : elle arrive APRÈS, et la question suivante,
        // déjà posée, la prendrait pour elle.
        Color.clear.sheet(item: Binding(get: { modele.confirmation }, set: { _ in })) { c in
            QuestionHoteVue(demande: c) { accord, nePlusDemander in modele.repondre(c.id, accord: accord, nePlusDemander: nePlusDemander) }
                .id(c.id)
                .jetonsReglages()
                .interactiveDismissDisabled()
        }
    }
}

/// La question elle-même : le verbe, les faits de l'app, puis les mots du plugin, plus petits et à part.
struct QuestionHoteVue: View {
    let demande: DemandeConfirmation
    let repondre: (_ accord: Bool, _ nePlusDemander: Bool) -> Void
    @State private var nePlusDemander = false
    @Environment(\.jetonsReglages) private var j

    /// Tient dans un mur tenu debout (480 de large) comme dans un mur couché.
    static let largeur: CGFloat = 440

    init(demande: DemandeConfirmation, nePlusDemander: Bool = false, repondre: @escaping (_ accord: Bool, _ nePlusDemander: Bool) -> Void) {
        self.demande = demande
        self.repondre = repondre
        _nePlusDemander = State(initialValue: nePlusDemander)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbole).font(.system(size: 20, weight: .semibold)).foregroundStyle(j.accent).accessibilityHidden(true)
                Text(verbatim: demande.titre).font(Typo.inter(24, graisse: .semibold)).foregroundStyle(j.texte)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(demande.faits.enumerated()), id: \.offset) { i, f in ligne(f, premiere: i == 0) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(j.rail, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let doute = demande.doute {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).accessibilityHidden(true)
                    Text(verbatim: doute).font(Typo.inter(14, graisse: .medium)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(j.ambre)
            }
            Text(verbatim: demande.plugin).font(Typo.inter(13)).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            if let texte = demande.caseNePlusDemander { caseACocher(texte) }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                bouton(L("Annuler"), fond: j.rail, texte: j.texte) { repondre(false, false) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("confirmation.annuler")
                // Sans raccourci : la touche Entrée n'ouvre pas une porte.
                bouton(demande.bouton, fond: j.accent, texte: j.surAccent) { repondre(true, nePlusDemander) }
                    .accessibilityIdentifier("confirmation.envoyer")
            }
        }
        .padding(22)
        .frame(width: Self.largeur)
        .fixedSize(horizontal: false, vertical: true)
        .background(j.carte)
    }

    private var symbole: String {
        switch demande.genre {
        case .serrure: demande.ouvre ? "lock.open.fill" : "lock.fill"
        case .alarme: "shield.fill"
        case .ouvrant: demande.ouvre ? "door.garage.open" : "door.garage.closed"
        case .autre: "questionmark.circle.fill"
        }
    }

    private func ligne(_ f: DemandeConfirmation.Fait, premiere: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: f.titre).font(Typo.inter(12.5)).foregroundStyle(j.muet).frame(width: 78, alignment: .leading)
            // Rien n'est coupé : un texte long passe à la ligne, et une longue liste d'appareils se fait défiler au lieu de pousser les
            // boutons, ou l'adresse, hors de l'écran.
            if f.valeur.count > 200 {
                ScrollView(.vertical) { valeur(f, premiere) }.frame(height: 96).scrollIndicators(.visible)
            } else {
                valeur(f, premiere)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func valeur(_ f: DemandeConfirmation.Fait, _ premiere: Bool) -> some View {
        Text(verbatim: f.valeur).font(Typo.inter(14.5, graisse: premiere ? .semibold : .regular)).foregroundStyle(j.texte)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private func caseACocher(_ texte: String) -> some View {
        Button { nePlusDemander.toggle() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: nePlusDemander ? "checkmark.square.fill" : "square").font(.system(size: 16))
                    .foregroundStyle(nePlusDemander ? j.accent : j.muet)
                Text(verbatim: texte).font(Typo.inter(14)).foregroundStyle(j.texte).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(nePlusDemander ? L("activé") : L("désactivé"))
        .accessibilityIdentifier("confirmation.nePlusDemander")
    }

    /// Plus grand que `BoutonReglage` : il se touche du doigt, sur un écran de 5 pouces.
    private func bouton(_ titre: String, fond: Color, texte: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: titre).font(Typo.inter(15, graisse: .semibold)).foregroundStyle(texte)
                .padding(.horizontal, 20).padding(.vertical, 11)
                .background(fond, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
