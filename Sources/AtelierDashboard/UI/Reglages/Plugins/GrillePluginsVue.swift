import SwiftUI
import MonitorEngine

// MARK: - La page Plugins : la grille de ce qu'on peut ajouter et de ce qui est déjà là
//
// `ListePlugins` est donnée toute faite (elle ne se refait pas à chaque lettre : la recherche ne relit que cette vue). La grille est
// PARESSEUSE : une carte hors de l'écran n'est pas dessinée, même à mille entrées.

struct GrillePluginsVue: View {
    @Environment(\.jetonsReglages) private var j
    let liste: ListePlugins
    @Bindable var etat: EtatBibliotheque
    let espace: Namespace.ID
    /// Ce qui empêche, à dire en haut : la bibliothèque illisible ou trop vieille, un lien en cours. Des phrases du modèle.
    var avis: [String] = []
    var information: String? = nil
    /// Un lien arrivé pendant un ajout : le nom du plugin qu'il montre, et le geste qui le suit.
    var lien: (nom: String, voir: () -> Void)? = nil
    let contenu: (ListePlugins.Element) -> ApercuPluginVue.Contenu
    let ouvrir: (ListePlugins.Element) -> Void
    let relire: () -> Void
    let ouvrirDossier: () -> Void
    let gerer: () -> Void
    /// Le chemin du dossier des plugins, au survol de « Ajouter depuis un dossier ».
    let dossier: String
    /// Un aperçu vient d'être dessiné (les essais : rien hors de l'écran).
    var apercuDessine: (String) -> Void = { _ in }

    static let colonnes = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)

    var body: some View {
        PageReglages(titre: SectionReglages.plugins.titre, sousTitre: L("Choisis ce que ton mur sait montrer."), defile: false) {
            OngletsReglage(options: [(id: EtatBibliotheque.Onglet.decouvrir, titre: L("Découvrir")),
                                     (id: .surLeMur, titre: L("Sur mon mur · \(String(liste.nombreSurLeMur))"))],
                           choix: $etat.onglet)
        } contenu: {
            VStack(alignment: .leading, spacing: 14) {
                ChampReglage(indication: L("Chercher : lampes, actualités, météo…"), texte: $etat.recherche)
                if let information { Text(verbatim: information).font(TypoReglages.corps).foregroundStyle(j.texte) }
                if let lien {
                    HStack(spacing: 12) {
                        Text(verbatim: L("Un lien veut te montrer « \(lien.nom) ».")).font(TypoReglages.corps).foregroundStyle(j.texte)
                        BoutonReglage(titre: L("Voir"), action: lien.voir)
                            .accessibilityLabel(Text(verbatim: L("Voir « \(lien.nom) »")))
                    }
                    .apparition(.fondu)
                }
                ForEach(avis, id: \.self) { ProblemeReglage(texte: $0).apparition(.fondu) }
                // Le pied suit la grille, hors de la pile paresseuse : il est toujours construit.
                DefilementReglages(ancre: nil) {
                    VStack(alignment: .leading, spacing: 18) {
                        resultats
                        pied
                    }
                }
            }
            .porte(.reglagesBlocs, value: avis + [lien?.nom].compactMap { $0 })
        }
    }

    @ViewBuilder private var resultats: some View {
        let sections = liste.sections(etat.recherche).filter { etat.onglet == .decouvrir || $0.id == .surLeMur }
        LazyVStack(alignment: .leading, spacing: 10) {
            if etat.onglet == .decouvrir, !sections.contains(where: { $0.id == .aAjouter }) {
                titreDeSection(etat.recherche.isEmpty ? L("Tu as tout ajouté") : L("Rien à ajouter sous ce nom"))
            }
            ForEach(sections) { section in
                titreDeSection(section.titre)
                LazyVGrid(columns: Self.colonnes, alignment: .leading, spacing: 16) {
                    ForEach(section.elements) { e in carte(e) }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(.bottom, 6)
    }

    private func titreDeSection(_ texte: String) -> some View {
        Text(verbatim: texte).font(Typo.inter(15, graisse: .semibold)).foregroundStyle(j.texte)
            .accessibilityAddTraits(.isHeader)
    }

    private func carte(_ e: ListePlugins.Element) -> some View {
        CarteReglages(rayon: 18) {
            VStack(alignment: .leading, spacing: 6) {
                ApercuPluginVue(contenu: contenu(e))
                    .glisse(id: "apercu:\(e.id)", dans: espace)
                    .frame(height: 128)
                    .onAppear { apercuDessine(e.id) }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: e.nom).font(Typo.inter(15, graisse: .semibold)).foregroundStyle(j.texte).lineLimit(1)
                        Text(verbatim: e.description).font(Typo.inter(12.5)).foregroundStyle(j.muet)
                            .lineLimit(2).frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                    }
                    BoutonReglage(titre: e.etat == .surLeMur ? "✓ \(e.etat.mot)" : e.etat.mot,
                                  style: e.etat == .surLeMur ? .discret : .doux) { ouvrir(e) }
                        .fixedSize()
                        .accessibilityLabel(Text(verbatim: "\(e.etat.mot), \(e.nom)"))
                        .reglage("plugins.liste")
                }
                .padding(.horizontal, 6).padding(.top, 4)
            }
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 12)
        }
        .contentShape(Rectangle())
        .onTapGesture { ouvrir(e) }
    }

    private var pied: some View {
        HStack(spacing: 14) {
            Text(verbatim: L("Tu as écrit le tien, ou reçu un fichier ?")).font(TypoReglages.sous).foregroundStyle(j.muet)
            BoutonReglage(titre: L("Ajouter depuis un dossier"), style: .lien, action: ouvrirDossier)
                .help(dossier)
                .reglage("plugins.ouvrirDossier")
            Spacer(minLength: 0)
            BoutonReglage(titre: L("Relire le dossier"), style: .discret, action: relire).reglage("plugins.relire")
            BoutonReglage(titre: L("Gérer"), style: .discret, action: gerer)
                .accessibilityLabel(Text(verbatim: L("Gérer les plugins et les fonctions livrées")))
        }
        .padding(.bottom, 8)
    }
}
