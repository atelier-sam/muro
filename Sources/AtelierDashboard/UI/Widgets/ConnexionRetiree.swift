import SwiftUI
import MonitorEngine

// La tuile d'une unité dont le connecteur a été RETIRÉ (Réglages › Connexions, 30/11) : « Connexion à Square retirée ·
// Reconnecter ». Jamais une panne (pas de rouge, pas d'alerte) : un choix de la personne, dit en gris, avec le chemin du
// retour. « Reconnecter » ouvre la fiche du connecteur dans les Réglages (`ClicDock.ouvrirReglagesA`).

public struct ConnexionRetireeVue: View {
    let p: Palette
    let connecteur: Connecteur
    var taille: CGFloat = 13

    /// `package` depuis P2c : la tuile d'une unité d'un module séparé (la caisse) le dit. Même signature que l'initialiseur
    /// membre à membre qu'il remplace (les tuiles du cœur l'appellent sans changement).
    public init(p: Palette, connecteur: Connecteur, taille: CGFloat = 13) {
        self.p = p; self.connecteur = connecteur; self.taille = taille
    }

    public var body: some View {
        // Une ligne, jamais coupée au milieu d'un mot : la phrase entière si elle tient, sinon la courte.
        ViewThatFits(in: .horizontal) {
            ligne(PlanBibliotheque.phraseRetire(connecteur))
            ligne(L("Connexion retirée"))
        }
        .accessibilityElement(children: .combine)
    }

    private func ligne(_ phrase: String) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: phrase).foregroundStyle(p.textDim)
            Text(verbatim: "·").foregroundStyle(p.textDim)
            Button { Self.reconnecter(connecteur.id) } label: {
                Text(verbatim: L("Reconnecter")).foregroundStyle(p.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: L("Reconnecter \(connecteur.nom), dans les Réglages")))
        }
        .font(Typo.sans(taille))
        .lineLimit(1)
        .fixedSize()
    }

    /// Ouvre Réglages › Connexions sur la fiche du connecteur. Rien pour les ouvrir (barre des menus pas encore apparue) :
    /// le geste ne fait rien plutôt que d'ouvrir autre chose.
    @MainActor static func reconnecter(_ id: IdConnecteur) {
        ClicDock.ouvrirReglagesA?(CibleReglages(.connexions, fiche: ReglagesConnexionsVue.idFiche(id)))
    }
}

// MARK: - Rien à brancher encore (P4b, redessiné le 01/12)

/// Ce que dit une tuile sans source (P4b) : ce qui manque, ce que la tuile montrera une fois branchée, et le bouton qui
/// ouvre la page des Réglages où cela se fait. UNE déclaration par tuile, lue par la tuile ET par sa carte plein écran.
public struct InvitationTexte: Equatable, Sendable {
    /// SF Symbol de l'emblème (jamais un logo de marque).
    let symbole: String
    /// Ce qui manque, en mots : la vérité de l'état (« Aucun agenda branché »), jamais une promesse à la place.
    let titre: String
    /// Ce que la tuile montrera une fois branchée : la raison de faire le geste. Au gabarit héros (trois lignes au plus).
    let promesse: String
    /// La même, sur UNE ligne, pour le gabarit tuile : une tuile de colonne n'a pas la hauteur de deux lignes et d'un
    /// bouton (essai du 01/12 : le bouton des rendez-vous sortait de la carte, la promesse finissait en « … »).
    let promesseCourte: String
    /// Le geste, nommé par ce qu'il fait ; vide = rien à faire dans les Réglages, donc pas de bouton.
    let bouton: String

    public init(symbole: String, titre: String, promesse: String, promesseCourte: String, bouton: String) {
        self.symbole = symbole; self.titre = titre; self.promesse = promesse; self.promesseCourte = promesseCourte
        self.bouton = bouton
    }

    /// Un compte à brancher quand le produit en propose un ; sinon il suffit de lancer un morceau.
    static let musique = ProduitDashboard.spotify?.invitation ?? rienNeJoue
    static let rienNeJoue = InvitationTexte(
        symbole: "music.note", titre: L("Rien ne joue"),
        promesse: L("Lance un morceau dans Spotify, Musique ou ton navigateur : il s'affiche ici."),
        promesseCourte: L("Lance un morceau, il s'affiche ici."), bouton: "")
    /// Les Réglages cochent les services d'un `services.yaml`, ils n'en créent pas : le bouton promet le chemin, pas un ajout.
    static let services = InvitationTexte(
        symbole: "waveform.path.ecg", titre: L("Aucun service surveillé"),
        promesse: L("Décris tes sites et serveurs dans services.yaml : le mur dit dès que l'un tombe."),
        promesseCourte: L("Le mur dira dès qu'un site tombe."),
        bouton: L("Voir comment"))
    /// Le Calendrier du Mac d'abord (#72, A6) : il connaît déjà Google, iCloud ou Exchange, rien à aller chercher ; l'adresse
    /// iCal reste l'autre chemin, sur la même page (Réglages › Rendez-vous › Sources, `CibleReglages.sourcesRendezVous`).
    static let agenda = InvitationTexte(
        symbole: "calendar", titre: L("Aucun agenda branché"),
        promesse: L("Montre les rendez-vous de l'app Calendrier de ce Mac (ou colle une adresse iCal) : ils s'afficheront ici."),
        promesseCourte: L("Tes rendez-vous s'afficheront ici."),
        bouton: L("Choisir mon calendrier"))
    static let meteo = InvitationTexte(
        symbole: "cloud.sun", titre: L("Aucun lieu choisi"),
        promesse: L("Le temps des prochaines heures s'affichera ici."),
        promesseCourte: L("Le temps des prochaines heures s'affichera ici."),
        bouton: L("Choisir un lieu"))
}

/// Mesures de l'invitation, pures : la tuile des rendez-vous les COMPTE dans son plan (`RdvTuilePlan.hauteurSansAgenda`).
enum InvitationPlan {
    // Gabarit tuile (Services, Rendez-vous) : emblème à gauche du titre et de la promesse, bouton dessous.
    static let emblemeTuile: CGFloat = 46
    static let symboleTuile: CGFloat = 20
    static let policeTitreTuile: CGFloat = 20
    static let policePromesseTuile: CGFloat = 14
    static let policeBoutonTuile: CGFloat = 14
    static let hauteurBoutonTuile: CGFloat = 32
    // Gabarit héros (la musique au rang héros, la carte plein écran) : l'emblème a la taille d'une pochette.
    static let emblemeHeros: CGFloat = 176
    static let symboleHeros: CGFloat = 60
    static let policeTitreHeros: CGFloat = 30
    static let policePromesseHeros: CGFloat = 17
    static let policeBoutonHeros: CGFloat = 16
    static let hauteurBoutonHeros: CGFloat = 42

    static let ecartTitre: CGFloat = 3
    static let ecartBouton: CGFloat = 12
    /// La ligne du haut (emblème | titre + promesse d'une ligne) puis le bouton : la hauteur que le gabarit tuile demande,
    /// toujours (interligne d'Inter ≈ 1,21 de la taille, arrondi au-dessus).
    static var hauteurTuile: CGFloat {
        let texte = ceil(policeTitreTuile * 1.25) + ecartTitre + ceil(policePromesseTuile * 1.25)
        return max(emblemeTuile, texte) + ecartBouton + hauteurBoutonTuile
    }
}

/// La tuile d'une unité sans source (aucun Spotify, aucun service, aucun agenda) : un emblème, ce qui manque, ce que la tuile
/// montrera, et un VRAI bouton (le mur se touche : une ligne de texte terracotta était une cible trop petite et se lisait
/// comme une note). Même famille que « … retirée · Reconnecter » : jamais une panne (pas de rouge), jamais une donnée
/// inventée, jamais un « Chargement… » qui ne finirait pas (installation neuve du produit public).
struct InvitationABrancher: View {
    enum Gabarit { case heros, tuile }

    let p: Palette
    let texte: InvitationTexte
    let cible: CibleReglages
    var gabarit: Gabarit = .tuile

    var body: some View {
        switch gabarit {
        case .heros: heros
        case .tuile: tuile
        }
    }

    private var tuile: some View {
        let ecart: CGFloat = 14
        return VStack(alignment: .leading, spacing: InvitationPlan.ecartBouton) {
            HStack(alignment: .center, spacing: ecart) {
                embleme(cote: InvitationPlan.emblemeTuile, symbole: InvitationPlan.symboleTuile, rayon: 13)
                VStack(alignment: .leading, spacing: InvitationPlan.ecartTitre) {
                    Text(verbatim: texte.titre).font(Typo.serif(InvitationPlan.policeTitreTuile)).foregroundStyle(p.text)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Text(verbatim: texte.promesseCourte).font(Typo.sans(InvitationPlan.policePromesseTuile))
                        .foregroundStyle(p.textMuted).lineLimit(1).minimumScaleFactor(0.9)
                }
            }
            // Le bouton s'aligne sur le texte, pas sur l'emblème : une seule colonne de lecture.
            if !texte.bouton.isEmpty {
                bouton(police: InvitationPlan.policeBoutonTuile, hauteur: InvitationPlan.hauteurBoutonTuile)
                    .padding(.leading, InvitationPlan.emblemeTuile + ecart)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var heros: some View {
        HStack(alignment: .center, spacing: 36) {
            embleme(cote: InvitationPlan.emblemeHeros, symbole: InvitationPlan.symboleHeros, rayon: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: texte.titre).font(Typo.serif(InvitationPlan.policeTitreHeros)).foregroundStyle(p.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: texte.promesse).font(Typo.sans(InvitationPlan.policePromesseHeros)).foregroundStyle(p.textMuted)
                    .lineLimit(3).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                if !texte.bouton.isEmpty {
                    bouton(police: InvitationPlan.policeBoutonHeros, hauteur: InvitationPlan.hauteurBoutonHeros)
                        .padding(.top, 22)
                }
            }
            .frame(maxWidth: 380, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    /// L'emblème : la place de ce qui viendra (au rang héros, la taille d'une pochette), teinté de l'accent, sans relief.
    private func embleme(cote: CGFloat, symbole: CGFloat, rayon: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: rayon, style: .continuous)
            .fill(p.accent.opacity(p.estClair ? 0.09 : 0.16))
            .overlay(
                RoundedRectangle(cornerRadius: rayon, style: .continuous)
                    .strokeBorder(p.accent.opacity(p.estClair ? 0.14 : 0.22), lineWidth: 1)
            )
            .overlay(
                Image(systemName: texte.symbole).font(.system(size: symbole, weight: .medium)).foregroundStyle(p.accent)
            )
            .frame(width: cote, height: cote)
            .accessibilityHidden(true)
    }

    private func bouton(police: CGFloat, hauteur: CGFloat) -> some View {
        Button { ClicDock.ouvrirReglagesA?(cible) } label: {
            Text(verbatim: texte.bouton).font(Typo.sans(police, weight: .semibold)).foregroundStyle(Color.white)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, hauteur * 0.5)
                .frame(height: hauteur)
                .background(Capsule().fill(p.accent))
                .contentShape(Capsule())
        }
        .buttonStyle(BoutonInvitationStyle())
        .accessibilityLabel(Text(verbatim: L("\(texte.bouton), dans les Réglages")))
    }
}

/// Le bouton s'enfonce un peu sous le doigt : la réponse au geste, rien de plus.
private struct BoutonInvitationStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
