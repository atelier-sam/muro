import SwiftUI
import MonitorEngine

// MARK: - Les blocs d'une fiche technique
//
// Partagés par « Le détail technique » de l'ajout et par la fiche d'un plugin déjà là : la même chose se lit de la même façon.
// Chaque texte d'un plugin passe par `Text(verbatim:)` ; un texte long défile, il n'est jamais coupé.

/// Un intertitre et ses lignes.
struct BlocTexte: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    let lignes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                Text(verbatim: l).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Ce qui s'ajoute depuis l'accord : le titre et chaque capacité en rouge, précédée d'un « + » (la couleur seule ne se lit pas par
/// tout le monde).
struct BlocAjouts: View {
    @Environment(\.jetonsReglages) private var j
    let lignes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: L("Ce qui s'ajoute depuis ton accord")).font(TypoReglages.etiquette).foregroundStyle(j.danger)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                Text(verbatim: "+ \(l)").font(TypoReglages.corps).foregroundStyle(j.danger).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plugins.ajoutsDepuisAccord")
    }
}

/// Un problème : le point ambre et la phrase, jamais un fond.
struct PhraseAmbre: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            PointAmbre()
            Text(verbatim: texte).font(TypoReglages.corps).foregroundStyle(j.ambre).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Des requêtes écrites d'avance (lectures, commandes) : la phrase, puis la requête et son contenu exacts, entiers. La personne
/// approuve ce qu'elle peut lire.
struct BlocRequetes: View {
    @Environment(\.jetonsReglages) private var j
    let titre: String
    let requetes: [PlanApprobationPlugin.RequeteMontree]
    let identifiant: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: titre).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            ForEach(Array(requetes.enumerated()), id: \.offset) { _, r in
                Text(verbatim: r.phrase).font(TypoReglages.corps).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                if let depart = r.depart {
                    Text(verbatim: depart).font(TypoReglages.nom).foregroundStyle(j.texte).fixedSize(horizontal: false, vertical: true)
                }
                if let requete = r.requete { CadreDefilant(texte: requete, libelle: L("Requête envoyée")) }
                if let contenu = r.contenu { CadreDefilant(texte: contenu, libelle: L("Contenu envoyé")) }
                ForEach(r.defauts, id: \.self) { d in
                    Text(verbatim: d).font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityIdentifier(identifiant)
    }
}

private struct CadreDefilant: View {
    @Environment(\.jetonsReglages) private var j
    let texte: String
    let libelle: String

    var body: some View {
        ScrollView(.vertical) {
            Text(verbatim: texte).font(Typo.inter(11.5, chiffresAlignes: true)).foregroundStyle(j.texte)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10)
        }
        .frame(maxHeight: 140).fixedSize(horizontal: false, vertical: true)
        .background(j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityLabel(Text(verbatim: libelle))
    }
}

/// Les empreintes de ce que la personne approuve.
struct BlocFichiers: View {
    @Environment(\.jetonsReglages) private var j
    let plan: PlanApprobationPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: L("Fichiers empreints (SHA-256)")).font(TypoReglages.etiquette).foregroundStyle(j.muet)
            Text(verbatim: L("Si l'un d'eux change, le plugin est suspendu et tu dois le réapprouver."))
                .font(TypoReglages.sous).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
            if let m = plan.empreinteManifeste { ligne(nom: "plugin.json", empreinte: m) }
            ForEach(plan.fichiers, id: \.chemin) { f in ligne(nom: f.nom, empreinte: f.empreinte) }
            if plan.fichiers.isEmpty, plan.commande != nil { PhraseAmbre(texte: L("Aucun programme n'a pu être empreint.")) }
        }
    }

    private func ligne(nom: String, empreinte: String) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: empreinte).font(Typo.inter(11.5, chiffresAlignes: true)).foregroundStyle(j.muet)
            Text(verbatim: nom).font(TypoReglages.puce).foregroundStyle(j.texte).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }
}

/// « Le détail technique » : la fiche d'approbation en entier.
struct DetailTechniqueVue: View {
    @Environment(\.jetonsReglages) private var j
    let plan: PlanApprobationPlugin

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BlocTexte(titre: L("Ce qu'il montre"), lignes: [plan.affichage, plan.place].compactMap { $0 })
            BlocTexte(titre: L("Ce qui est lancé ou lu"), lignes: plan.lancement)
            if let commande = plan.commande {
                Text(verbatim: commande).font(Typo.inter(11.5, chiffresAlignes: true)).foregroundStyle(j.texte)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(j.rail, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if !plan.lectures.isEmpty { BlocRequetes(titre: L("Les lectures qu'il demandera"), requetes: plan.lectures, identifiant: "plugins.lectures") }
            BlocFichiers(plan: plan)
            BlocTexte(titre: L("Ce qu'il pourra demander d'ouvrir"), lignes: plan.actions)
            if !plan.jetons.isEmpty { BlocTexte(titre: L("Les jetons qu'il utilisera"), lignes: plan.jetons) }
            if !plan.points.isEmpty { BlocTexte(titre: L("Ce qu'il fera avec la musique"), lignes: plan.points) }
            if !plan.commandes.isEmpty { BlocRequetes(titre: L("Les commandes qu'il pourra envoyer"), requetes: plan.commandes, identifiant: "plugins.commandes") }
            if !plan.utilise.isEmpty { BlocTexte(titre: L("Utilise"), lignes: plan.utilise) }
            ForEach(Array(plan.problemes.enumerated()), id: \.offset) { _, p in PhraseAmbre(texte: p) }
        }
    }
}
