import Foundation
import MonitorEngine

/// « Ce qui joue gagne » (M3, `decision-musique.md` §2) : de l'état des deux sources et du réglage, la source que le mur
/// montre et son libellé. Pur, sans horloge ni processus : chaque règle est un test.
///
/// 27/11 : « il faut mieux gérer les deux [sources] ». 28/11 vers 1 h 45 : « le système de lecture en cours se
/// lance uniquement quand c'est quelque chose hors Spotify et qui n'a pas de widget dédié (une vidéo YouTube ou autre
/// chose) ». D'où, en Automatique, dans l'ordre :
///   1. Spotify qui joue gagne (il a les commandes complètes et les paroles ; un AUTRE appareil, téléphone ou enceinte,
///      n'est vu que par Spotify : il reste Spotify) ;
///   2. le Mac annonce Spotify lui-même → la source Spotify, jamais une lecture « du Mac » aux commandes réduites ;
///      SAUF Spotify en panne : la lecture vue par le Mac, libellé « Spotify ne répond pas » ;
///   3. le Mac joue autre chose → le repli, libellé = l'application (« Safari ») ;
///   4. rien ne joue → comme avant M3 (Spotify, en pause ou « Rien en lecture »), SAUF si le mur montrait déjà le Mac et
///      que le Mac a encore une lecture (une vidéo en pause) : elle reste, pour que « lecture » la reprenne au lieu de
///      relancer un Spotify que personne n'écoutait (tranché par la voie M3, 30/11).
enum ArbitreMusique {

    /// Ce qu'une source a dit à cette lecture.
    struct Etat: Equatable, Sendable {
        var lecture: LectureEnCours?
        var sante: SanteSource

        init(lecture: LectureEnCours? = nil, sante: SanteSource = .saine) { self.lecture = lecture; self.sante = sante }

        var joue: Bool { lecture?.enLecture == true }
    }

    struct Decision: Equatable, Sendable {
        /// La source dont le mur montre la lecture, et à laquelle partent les commandes.
        let source: IdentifiantSource
        /// Le nom qui suit « EN LECTURE · » quand la source ne dit pas d'appareil.
        let libelle: String
        /// Le repli montre une lecture de Spotify parce que Spotify ne répond pas.
        let spotifyEnPanne: Bool
    }

    static let libelleSpotifyEnPanne = L("Spotify ne répond pas")

    /// - Parameters:
    ///   - precedente: la source que le mur montrait à la lecture d'avant (règle 4).
    ///   - nomPlugin: le nom du manifeste quand le réglage force un plugin.
    static func decider(reglage: ChoixSourceMusique, spotify: Etat, mac: Etat, precedente: IdentifiantSource,
                        nomPlugin: String? = nil) -> Decision {
        if let forcee = reglage.forcee {
            let libelle = forcee == .macSysteme
                ? libelleMac(mac.lecture)
                : LibelleLecture.nomDeSource(forcee, nomPlugin: nomPlugin)
            return Decision(source: forcee, libelle: libelle, spotifyEnPanne: false)
        }
        let spotifyMuet = spotify.sante.estIndisponible
        let macEstSpotify = mac.lecture?.estSpotify == true
        // 1.
        if spotify.joue { return .spotify }
        // 2. et 3.
        if mac.joue {
            if !macEstSpotify { return Decision(source: .macSysteme, libelle: libelleMac(mac.lecture), spotifyEnPanne: false) }
            return spotifyMuet ? .spotifyParLeMac : .spotify
        }
        // 4.
        if precedente == .macSysteme, mac.lecture != nil {
            if !macEstSpotify { return Decision(source: .macSysteme, libelle: libelleMac(mac.lecture), spotifyEnPanne: false) }
            if spotifyMuet { return .spotifyParLeMac }
        }
        return .spotify
    }

    /// Le nom de l'application du Mac qui joue, sinon « Le Mac ». Jamais vide (constaté vide sur le mur le 27/11).
    static func libelleMac(_ l: LectureEnCours?) -> String {
        let nom = l?.nomApplication?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return nom.isEmpty ? LibelleLecture.nomDeSource(.macSysteme) : nom
    }
}

extension ArbitreMusique.Decision {
    static let spotify = ArbitreMusique.Decision(source: .spotify, libelle: LibelleLecture.nomDeSource(.spotify), spotifyEnPanne: false)
    static let spotifyParLeMac = ArbitreMusique.Decision(source: .macSysteme, libelle: ArbitreMusique.libelleSpotifyEnPanne,
                                                         spotifyEnPanne: true)
}
