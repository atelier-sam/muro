import SwiftUI
import MonitorEngine

// MARK: - Réglages > Licence (un produit vendu seulement)
//
// Une carte, quatre visages : l'essai, l'essai terminé, la licence active, et la clé dont toutes les places sont prises. Un lien venu de la page
// de paiement remplit le champ ; l'activation attend toujours le toucher « Activer ».

struct ReglagesLicenceVue: View {
    @Environment(\.jetonsReglages) private var j
    @Bindable var modele: ModeleLicence
    /// « Libérer » a été touché une fois : ce Mac perd sa licence, le geste se confirme.
    @State private var aConfirmer = false

    var body: some View {
        PageReglages(titre: SectionReglages.licence.titre, sousTitre: SectionReglages.licence.resume) {
            CarteReglages {
                VStack(alignment: .leading, spacing: 0) { visage }
                    .padding(24)
            }
            .frame(width: 460)
        }
        .porte(.reglagesBlocs, value: Montre(etat: modele.etat, complete: modele.complete, avis: modele.avis, retiree: modele.retiree,
                                             enCours: modele.enCours, aConfirmer: aConfirmer))
        .onChange(of: modele.etat) { aConfirmer = false }
    }

    private struct Montre: Equatable {
        let etat: ModeleLicence.Etat
        let complete: ClePleine?
        let avis: ModeleLicence.Avis?
        let retiree, enCours, aConfirmer: Bool
    }

    @ViewBuilder private var visage: some View {
        if let pleine = modele.complete {
            dejaPleine(pleine).apparition(.fondu)
        } else {
            switch modele.etat {
            case .inconnu: phrase(L("Lecture de ta licence…"))
            case .essai(let restants):
                aAcheter(titre: PhrasesVente.titreEssai(restants: restants),
                         sous: L("Tout est ouvert. Ensuite, \(nom) coûte \(PhrasesVente.prix(modele.vente.prix)), une seule fois."),
                         comptes: CompteEssai.duree - restants)
            // Qui a déjà payé n'apprend pas que « l'essai est terminé » : la page dit ce qui manque, et sa clé passe avant l'achat.
            case .termine where modele.dUnAutreMac:
                aAcheter(titre: PhrasesVente.titreMacInconnu, sous: PhrasesVente.phraseMacInconnu, comptes: nil)
            case .termine where modele.retiree:
                aAcheter(titre: L("La licence de ce Mac n'est plus valable"),
                         sous: L("Si c'est une erreur, écris-moi. Tes cartes et tes réglages sont gardés."), comptes: nil)
            case .termine:
                aAcheter(titre: L("L'essai est terminé"),
                         sous: L("Tes cartes et tes réglages sont gardés, exactement comme tu les as laissés."), comptes: CompteEssai.duree)
            case .active(let fin, let le, let places): active(fin: fin, le: le, places: places).apparition(.fondu)
            }
        }
    }

    private var nom: String { IdentiteProduit.courante.nomAffiche }

    // MARK: L'essai

    /// `comptes` : les jours d'essai passés ; nil quand la page parle d'une licence, pas de l'essai.
    @ViewBuilder private func aAcheter(titre t: String, sous: String, comptes: Int?) -> some View {
        titre(t)
        phrase(sous)
        if let comptes {
            if modele.dUnAutreMac { avis(L("Ta licence ne reconnaît pas ce Mac. Entre ta clé ici.")) }
            if modele.retiree { avis(L("La licence de ce Mac n'est plus valable.")) }
            HStack(spacing: 5) {
                ForEach(0..<CompteEssai.duree, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5).fill(i < comptes ? j.accent : j.rail).frame(height: 10)
                }
            }
            .padding(.top, 18).padding(.bottom, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: L("\(comptes) jours sur \(CompteEssai.duree)")))
        }
        if comptes == nil, modele.dUnAutreMac {
            saisie
            achat(plein: false).padding(.top, 16)
        } else {
            achat(plein: true).padding(.top, 10)
            saisie
        }
    }

    private func achat(plein: Bool) -> some View {
        Button(L("Acheter \(nom), \(PhrasesVente.prix(modele.vente.prix))")) { modele.acheter() }
            .buttonStyle(StyleBoutonVente(p: j.palette, plein: plein, police: 16))
            .reglage("licence.acheter")
    }

    @ViewBuilder private var saisie: some View {
        HStack(spacing: 8) {
            ChampDeCle(indication: CleLicence.prefixe, texte: $modele.cle) { activer() }
                .accessibilityLabel(Text(L("Clé de licence")))
                .disabled(modele.enCours)
            BoutonDeCle(titre: modele.enCours ? L("Activation…") : Self.activer) { activer() }.disabled(modele.enCours)
        }
        .padding(.top, 16)
        .reglage("licence.activer")
        if let a = modele.avis { avis(Self.phrase(a)) }
        if modele.doitEcrire {
            BoutonDeCle(titre: L("M'écrire")) { modele.ecrire() }.padding(.top, 12).reglage("licence.ecrire").apparition(.fondu)
        }
    }

    /// « Activer » se dit « Turn on » pour un plugin : la table n'a qu'un anglais par phrase.
    private static var activer: String { Traduction.langue == .francais ? L("Activer") : "Activate" }

    private func activer() { Task { await modele.activer() } }

    // MARK: La licence

    @ViewBuilder private func active(fin: String, le: Date?, places: Int) -> some View {
        titre(L("\(nom) est à toi"))
        phrase(L("Clé qui finit par \(fin). Merci."))
        ligneMac(L("Ce Mac"), le: le) {
            if !aConfirmer {
                BoutonReglage(titre: L("Libérer"), style: .lien) { aConfirmer = true }.reglage("licence.liberer")
            }
        }
        .padding(.top, 16)
        if aConfirmer {
            VStack(alignment: .leading, spacing: 10) {
                phrase(L("Ce Mac n'aura plus de licence. Garde ta clé pour l'activer ailleurs."))
                HStack(spacing: 14) {
                    BoutonReglage(titre: L("Libérer ce Mac")) { Task { await modele.liberer(); aConfirmer = false } }
                    BoutonReglage(titre: L("Annuler"), style: .discret) { aConfirmer = false }
                }
                .disabled(modele.enCours)
            }
            .padding(.bottom, 12)
            .apparition(.fondu)
        }
        if let a = modele.avis { avis(Self.phrase(a)) }
        phrase(PhrasesVente.placesDeLaCle(places)).padding(.top, 8)
    }

    @ViewBuilder private func dejaPleine(_ cle: ClePleine) -> some View {
        titre(PhrasesVente.titrePlein(places: cle.places))
        phrase(cle.places == 1 ? L("Ouvre \(nom) sur ce Mac, puis Réglages, Licence, Libérer.") : L("Ouvre \(nom) sur l'un d'eux, puis Réglages, Licence, Libérer."))
        VStack(spacing: 0) {
            ForEach(Array(cle.macs.enumerated()), id: \.offset) { _, m in ligneMac(m.nom, le: m.le) { EmptyView() } }
        }
        .padding(.top, 16)
        phrase(L("Plus accès à ces Mac ? Écris-moi, je libère une place.")).padding(.top, 8)
        HStack(spacing: 14) {
            BoutonDeCle(titre: L("M'écrire")) { modele.ecrire() }
            BoutonReglage(titre: L("Entrer une autre clé"), style: .discret) { modele.autreCle() }
        }
        .padding(.top, 12)
        .reglage("licence.ecrire")
    }

    private func ligneMac(_ nom: String, le: Date?, @ViewBuilder droite: () -> some View) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(j.trait).frame(height: 1)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: nom).font(Typo.inter(15)).foregroundStyle(j.texte).lineLimit(1)
                    if let le { Text(L("activé le \(PhrasesVente.jour(le))")).font(Typo.inter(12.5)).foregroundStyle(j.muet) }
                }
                Spacer(minLength: 12)
                droite()
            }
            .padding(.vertical, 12)
        }
    }

    // MARK: Les phrases

    private func titre(_ t: String) -> some View {
        Text(verbatim: t).font(Typo.inter(20, graisse: .semibold)).foregroundStyle(j.texte).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func phrase(_ t: String) -> some View {
        Text(verbatim: t).font(Typo.inter(14)).lineSpacing(3).foregroundStyle(j.muet).fixedSize(horizontal: false, vertical: true)
    }

    private func avis(_ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            PointAmbre()
            Text(verbatim: t).font(Typo.inter(13)).foregroundStyle(j.ambre).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 10)
        .apparition(.fondu)
    }

    static func phrase(_ a: ModeleLicence.Avis) -> String {
        switch a {
        case .cleMalFormee: L("Cette clé n'est pas complète. Elle commence par MURO-, suivi de quatre groupes de cinq caractères.")
        case .inconnue: L("Cette clé n'existe pas. Vérifie-la sur ta facture.")
        case .coupee: L("Cette clé n'est plus valable.")
        case .trop: L("Cette clé a été activée sur trop de Mac ce mois-ci. Écris-moi.")
        case .injoignable: L("Le service des licences ne répond pas. Réessaie dans un moment.")
        case .liberationImpossible: L("Le service des licences ne répond pas : ce Mac garde sa licence. Réessaie dans un moment.")
        case .appareilIllisible: L("macOS ne donne pas l'identifiant de ce Mac : la clé ne peut pas être activée ici.")
        }
    }
}

/// Le champ de la clé et son bouton : la hauteur du bouton d'achat au-dessus, 40 pt, et une chasse fixe pour relire la clé.
private struct ChampDeCle: View {
    static let hauteur: CGFloat = 40

    @Environment(\.jetonsReglages) private var j
    @FocusState private var enFocus: Bool
    let indication: String
    @Binding var texte: String
    let validation: () -> Void

    var body: some View {
        let forme = RoundedRectangle(cornerRadius: 12, style: .continuous)
        TextField("", text: $texte, prompt: Text(verbatim: indication).foregroundStyle(j.discret))
            .textFieldStyle(.plain).font(.system(size: 14, weight: .medium, design: .monospaced)).foregroundStyle(j.texte)
            .focused($enFocus).onSubmit(validation)
            .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: Self.hauteur)
            .background(forme.fill(j.rail))
            .overlay(forme.strokeBorder(enFocus ? j.accent : .clear, lineWidth: 1.5))
    }
}

/// `echelle` : la carte de fin le montre sur la dalle, où tout est plus grand que dans les Réglages.
struct BoutonDeCle: View {
    @Environment(\.jetonsReglages) private var j
    @Environment(\.isEnabled) private var actif
    let titre: String
    var echelle: CGFloat = 1
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: titre).font(Typo.inter(14 * echelle, graisse: .semibold)).foregroundStyle(j.texte).lineLimit(1).fixedSize()
                .padding(.horizontal, 16 * echelle).frame(height: ChampDeCle.hauteur * echelle)
                .background(RoundedRectangle(cornerRadius: 12 * echelle, style: .continuous).fill(j.rail))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(actif ? 1 : 0.5)
    }
}
