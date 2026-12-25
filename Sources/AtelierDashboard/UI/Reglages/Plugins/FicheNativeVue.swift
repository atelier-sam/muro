import SwiftUI
import MonitorEngine

// MARK: - La fiche d'une fonction livrée avec l'app : la voir, la poser, l'enlever

struct FicheNativeVue: View {
    @Environment(\.jetonsReglages) private var j
    let kind: WidgetKind
    let nom: String
    let description: String
    let surLeMur: Bool
    let espace: Namespace.ID
    let revenir: () -> Void
    let placer: () -> Void
    let retirer: () -> Void
    let gerer: () -> Void

    var body: some View {
        CadreAjout(retour: L("Tous les plugins"), revenir: revenir) {
            HStack(alignment: .top, spacing: 30) {
                ApercuPluginVue(contenu: .natif(kind, nom: nom))
                    .glisse(id: "apercu:" + "natif:\(kind.rawValue)", dans: espace)
                    .frame(width: 372, height: 232)
                VStack(alignment: .leading, spacing: 6) {
                    TitreAjout(texte: nom)
                    Text(verbatim: L("Livré avec Muro")).font(TypoReglages.sous).foregroundStyle(j.muet)
                    Text(verbatim: description).font(TypoReglages.corps).foregroundStyle(j.muet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .monteEnArrivant()
            }
        } pied: {
            PhrasePied(texte: surLeMur ? L("Il est déjà sur ton mur.") : L("Tu peux le retirer quand tu veux. Tes réglages du mur ne changent pas."))
            BoutonReglage(titre: L("Gérer"), style: .discret, action: gerer)
            if surLeMur {
                BoutonReglage(titre: L("Retirer du mur"), action: retirer)
            } else {
                BoutonReglage(titre: L("Placer sur le mur"), style: .plein, action: placer)
            }
        }
    }
}
