import AppKit
import MonitorEngine
import SwiftUI

// La fenêtre de la maquette : l'image à gauche (16:10), à droite le titre, les trois décors, deux interrupteurs et trois
// boutons.

struct PartageVue: View {
    @Bindable var modele: ModelePartage
    @Environment(\.jetonsReglages) private var j
    @State private var ancre = AncrePartage()

    static let taille = CGSize(width: 1104, height: 500)

    var body: some View {
        HStack(spacing: 0) {
            apercu.frame(width: 800, height: 500)
            colonne.frame(width: 304, height: 500)
        }
        .frame(width: Self.taille.width, height: Self.taille.height)
        .background(j.carte)
        .task(id: Demande(choix: modele.choix, ouverture: modele.ouverture)) { await modele.fabriquer() }
    }

    private struct Demande: Equatable {
        let choix: ModelePartage.Choix
        let ouverture: Int
    }

    private var apercu: some View {
        ZStack {
            Color(white: 0.07)
            if let rendu = modele.rendu {
                Image(decorative: rendu.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .id(rendu.choix)
                    .apparition(.echelle(1.035))
                    .onDrag {
                        guard let url = modele.fichierPourSortir() else { return NSItemProvider() }
                        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
                    }
                    .help(L("Fais glisser l'image vers une autre application"))
            } else {
                ProgressView().controlSize(.large).environment(\.colorScheme, .dark)
            }
        }
        .animationMouvement(.fondu, value: modele.rendu?.choix)
        .clipped()
    }

    private var colonne: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(L("Partager mon mur")).font(Typo.sans(19, weight: .semibold)).foregroundStyle(j.texte)
            HStack(alignment: .top, spacing: 10) {
                ForEach(modele.decors) { decor in
                    VignetteDecor(decor: decor, image: modele.vignettes[decor], choisie: modele.choix.decor == decor) {
                        modele.choix.decor = decor
                    }
                    .frame(width: 80)
                }
            }
            interrupteur(L("Cacher ce qui est à moi"),
                         sous: modele.choix.masque
                            ? L("Rendez-vous, ville, noms et montants sont remplacés par des exemples.") + " "
                                + L("Le morceau en cours reste visible.")
                            : L("Tes vrais rendez-vous et ta ville seront sur l'image. Regarde-la avant de l'envoyer."),
                         allume: $modele.choix.masque)
            interrupteur(L("Écrire « \(IdentiteProduit.courante.nomAffiche) » dans le coin"), sous: nil, allume: $modele.choix.nom)
            Spacer(minLength: 0)
            boutons
        }
        .padding(22)
    }

    private func interrupteur(_ nom: String, sous: String?, allume: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: nom).font(Typo.sans(14, weight: .semibold)).foregroundStyle(j.texte)
                if let sous {
                    Text(verbatim: sous).font(Typo.sans(12)).foregroundStyle(j.muet)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            InterrupteurReglage(estAllume: allume, libelle: nom)
        }
        .frame(minHeight: 44)
    }

    private var boutons: some View {
        VStack(spacing: 10) {
            Button { modele.copier() } label: {
                Text(modele.copiee ? L("Image copiée") : L("Copier l'image"))
                    .font(Typo.sans(15, weight: .semibold)).foregroundStyle(Color(hex: "1C0D06"))
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(j.accent, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
            }
            HStack(spacing: 10) {
                secondaire(L("Enregistrer")) { enregistrer() }
                secondaire(L("Partager…")) { partager() }
                    .background(AncreAppKit(ancre: ancre))
            }
        }
        .buttonStyle(.plain)
        .disabled(modele.image == nil)
        .opacity(modele.image == nil ? 0.5 : 1)
    }

    private func secondaire(_ titre: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: titre).font(Typo.sans(14, weight: .semibold)).foregroundStyle(j.texte)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(j.texte.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
    }

    private func enregistrer() {
        guard let png = modele.image.flatMap(ComposeurPartage.png), let fenetre = NSApp.keyWindow else { return }
        let panneau = NSSavePanel()
        panneau.allowedContentTypes = [.png]
        panneau.nameFieldStringValue = modele.nomDeFichier
        panneau.beginSheetModal(for: fenetre) { reponse in
            guard reponse == .OK, let url = panneau.url else { return }
            do { try png.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
    }

    private func partager() {
        guard let url = modele.fichierPourSortir(), let vue = ancre.vue else { return }
        NSSharingServicePicker(items: [url]).show(relativeTo: vue.bounds, of: vue, preferredEdge: .minY)
    }
}

private struct VignetteDecor: View {
    let decor: DecorPartage
    let image: CGImage?
    let choisie: Bool
    let action: () -> Void
    @Environment(\.jetonsReglages) private var j
    @State private var survolee = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Color(white: 0.07)
                    .frame(width: 80, height: 60)
                    .overlay {
                        if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    // L'anneau de la maquette : un liseré de la couleur de la carte, puis un anneau d'accent.
                    .padding(5)
                    .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(choisie ? j.accent : .clear, lineWidth: 2) }
                    .padding(-5)
                    .offset(y: survolee ? -3 : 0)
                Text(verbatim: decor.nom).font(Typo.sans(11, weight: choisie ? .semibold : .regular))
                    .foregroundStyle(j.texte).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(.plain)
        .onHover { survolee = $0 }
        .animationMouvement(.petit, value: survolee)
        .accessibilityAddTraits(choisie ? .isSelected : [])
    }
}

/// La vue AppKit sous « Partager… » : la feuille de partage du système veut s'accrocher à une vue.
@MainActor
final class AncrePartage {
    weak var vue: NSView?
}

private struct AncreAppKit: NSViewRepresentable {
    let ancre: AncrePartage

    func makeNSView(context: Context) -> NSView {
        let vue = NSView()
        ancre.vue = vue
        return vue
    }

    func updateNSView(_ vue: NSView, context: Context) { ancre.vue = vue }
}
