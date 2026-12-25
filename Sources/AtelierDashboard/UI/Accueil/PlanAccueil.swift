import Foundation
import MonitorEngine

// MARK: - L'accueil du premier démarrage (#72, PLAN.md A6) : ce qui se décide SANS vue
//
// 03/12 : « Je ne veux pas que la personne ait à activer et à aller dans les paramètres par elle-même. Il faut que ce
// soit le système qui lui propose directement. » Au premier lancement (un mur jamais composé, `ModeleDispositionMur.compose`),
// une fenêtre s'ouvre sur l'écran du Mac et propose, UNE chose à la fois, ce que le Mac sait déjà afficher : la musique (Spotify
// demande ses deux autorisations après le oui, M16), la météo (la position du Mac, ou une ville tapée), les rendez-vous (l'app Calendrier). Quand il faut une
// permission, c'est la vraie invite de macOS qui la demande, au geste de la personne. Puis un récapitulatif et « Arranger le mur ».
//
// Ce fichier est PUR : l'ordre des étapes de CE produit, leur numéro, le récapitulatif et les phrases du mur. Le modèle
// (`ModeleAccueil`) n'y ajoute que les portes (position, calendrier, mur) ; la vue (`AccueilVue`) ne décide rien.
//
// Home Assistant (l'étape 4 de la maquette) est HORS de ce lot : il attend le site public du produit (son `client_id`).

/// Une étape de l'accueil, dans l'ordre où elle vient.
enum EtapeAccueil: Equatable, Hashable, Sendable {
    case musique
    case meteo
    case rendezVous
    case fin

    /// L'unité qu'elle propose : son widget.
    var kind: WidgetKind? {
        switch self {
        case .musique: .spotify
        case .meteo: .weather
        case .rendezVous: .rdv
        case .fin: nil
        }
    }

    /// Son nom dans le récapitulatif.
    var titre: String {
        switch self {
        case .musique: L("Musique")
        case .meteo: L("Météo")
        case .rendezVous: L("Rendez-vous")
        case .fin: ""
        }
    }
}

/// Ce que la personne a répondu à une étape.
enum IssueAccueil: Equatable, Sendable {
    /// Le « oui » a abouti : la carte est sur le mur (la météo : le lieu est réglé, la pastille de l'en-tête la montre).
    case retenue
    /// « Pas besoin », « Plus tard », un refus de macOS : la carte attend dans le bac (la météo : aucun lieu pour l'instant).
    case repoussee
}

enum PlanAccueil {
    /// Les étapes de CE produit : celles dont l'unité est au registre (une build sans rendez-vous n'en propose pas), dans
    /// l'ordre de la maquette ; la fin, toujours.
    static func etapes(presentes: (WidgetKind) -> Bool) -> [EtapeAccueil] {
        [EtapeAccueil.musique, .meteo, .rendezVous].filter { $0.kind.map(presentes) ?? false } + [.fin]
    }

    /// « 1 sur 3 » : le rang parmi les étapes qui proposent quelque chose ; la fin n'a pas de numéro.
    static func numero(_ etape: EtapeAccueil, dans etapes: [EtapeAccueil]) -> String? {
        let proposantes = etapes.filter { $0 != .fin }
        guard let i = proposantes.firstIndex(of: etape) else { return nil }
        return L("\(i + 1) sur \(proposantes.count)")
    }

    /// L'étape qui suit `etape` ; la fin reste la fin.
    static func suivante(_ etape: EtapeAccueil, dans etapes: [EtapeAccueil]) -> EtapeAccueil {
        guard let i = etapes.firstIndex(of: etape), i + 1 < etapes.count else { return .fin }
        return etapes[i + 1]
    }

    /// Une ligne du récapitulatif : le nom, puis où la chose est.
    struct LigneRecap: Equatable, Sendable {
        let titre: String
        let ou: String
    }

    static let surLeMur = L("sur le mur")
    static let dansLeBac = L("dans le bac, pour plus tard")
    static let sansLieu = L("sans lieu pour l'instant")
    /// Rien n'a été retenu ni repoussé (l'accueil revu et fermé d'emblée) : le mur montre l'heure.
    static let rienPourLInstant = LigneRecap(titre: L("Rien pour l'instant"), ou: L("le mur montre l'heure"))

    /// Le récapitulatif, dans l'ordre des étapes. La météo retenue est « sur le mur » avec son lieu (sa carte,
    /// ou la pastille de l'en-tête quand la place manque) ; repoussée, elle n'attend dans aucun bac, elle est sans lieu.
    static func recapitulatif(_ issues: [EtapeAccueil: IssueAccueil], etapes: [EtapeAccueil],
                              lieu: String? = nil) -> [LigneRecap] {
        let lignes: [LigneRecap] = etapes.compactMap { e in
            guard let issue = issues[e] else { return nil }
            switch (e, issue) {
            case (.meteo, .retenue): return LigneRecap(titre: lieu.map { L("Météo, \($0)") } ?? e.titre, ou: surLeMur)
            case (.meteo, .repoussee): return LigneRecap(titre: e.titre, ou: sansLieu)
            case (_, .retenue): return LigneRecap(titre: e.titre, ou: surLeMur)
            case (_, .repoussee): return LigneRecap(titre: e.titre, ou: dansLeBac)
            }
        }
        return lignes.isEmpty ? [rienPourLInstant] : lignes
    }

    // MARK: Le mur sans carte

    /// Pendant l'accueil : le petit mur ne demande rien, il dit où regarder.
    static let phraseMurPendantAccueil = L("Je te propose quelques cartes sur l'écran du Mac.")
    /// Après : un mur sans aucune carte dit comment en mettre (jamais un vide muet).
    static let phraseMurSansCarte = L("Appui long pour arranger le mur.")

    static func phraseMurSansCarte(accueilOuvert: Bool) -> String {
        accueilOuvert ? phraseMurPendantAccueil : phraseMurSansCarte
    }

    // MARK: La hauteur de la fenêtre (L5, revue AVAL #72)

    /// La hauteur de la fenêtre pour une étape de hauteur naturelle `etape` : l'étape et ses marges, jamais plus que la plus
    /// grande (`AccueilVue.taille`, six suggestions de ville), jamais moins qu'une hauteur où le titre et deux boutons tiennent.
    static func hauteurFenetre(etape: CGFloat) -> CGFloat {
        guard etape.isFinite, etape > 0 else { return AccueilVue.taille.height }
        let voulue = (etape + AccueilVue.margeHaut + AccueilVue.margeBas).rounded(.up)
        return min(AccueilVue.taille.height, max(hauteurMinimale, voulue))
    }

    static let hauteurMinimale: CGFloat = 260

    // MARK: Aucune invite avant un choix (M16, revue AVAL #72)

    /// Le lecteur de musique peut-il être interrogé ? Lire Spotify passe par des Apple Events (`osascript`) : au premier appel,
    /// macOS demande à la personne d'autoriser l'app à piloter Spotify ; la capture du son (`AudioTap`) demande l'enregistrement
    /// audio. Ni l'un ni l'autre ne part tant que la personne n'a pas choisi : la musique acceptée à l'accueil (sa carte posée),
    /// ou le mur composé (l'accueil fini, fermé, ou un geste d'arrangement écrit). Sinon l'invite tombait au lancement, avant
    /// même l'étape 1 qui disait « Rien à autoriser ».
    ///
    /// Resserrée (R5, re-revue Codex #72) : tant que le mur n'est pas composé, RIEN (même la musique acceptée à l'étape 1 attend la
    /// fin de l'accueil) ; composé, seulement si la carte Musique est sur le mur. « Pas besoin » la laisse au bac : jamais lue,
    /// ni Apple Event ni capture du son, tant que la personne ne l'a pas posée à la main. L'accepter à l'accueil, c'est la poser :
    /// « acceptée » et « sur le mur » ne font qu'un. L'Ambient (plein cadre musique) suit : rien lu, rien ne joue.
    static func lireLeLecteur(compose: Bool, musiqueSurLeMur: Bool) -> Bool { compose && musiqueSurLeMur }

    /// L'étape Musique dit ce qui sera demandé (vrai dans les deux produits : tous deux lisent Spotify par Apple Events et
    /// captent son son pour le fond animé). Rien pour « Musique » ou une vidéo du navigateur (lus par l'adaptateur du Mac, sans
    /// autorisation).
    static let phraseAutorisationsMusique = L("Si Spotify est ouvert, macOS te demandera de me laisser le lire et écouter son son.")
}
