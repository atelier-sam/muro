import Foundation

// « Depuis · À suivre » : ce que le mur dit de la playlist et de la file d'attente, et POUR QUEL morceau.
//
// Pourquoi ce plan (diagnostic du 27/11) : la file n'était relue que toutes les 10 s, et pas au changement de morceau.
// Pendant ces secondes, la ligne « À suivre » nommait le morceau qui JOUE (la file du morceau d'avant, dont la tête est
// celui qui vient de commencer). Pire : quand la relecture ne rendait rien (jeton, réseau), l'ancienne ligne restait,
// celle d'un morceau qui n'est plus le bon, sans limite de temps.
//
// Règles (pures, sans réseau ni horloge) :
//   1. une lecture réussie remplace tout, et la file ne nomme JAMAIS le morceau en cours ;
//   2. une lecture qui ne rend rien garde la ligne tant qu'elle a été LUE pour ce morceau (un raté de réseau n'efface pas
//      une ligne juste) et l'efface sinon (une ligne du morceau d'avant est fausse, pas vieillie) ;
//   3. au changement de morceau, la file de l'ancien est retirée sans attendre la relecture ; la playlist reste à l'écran
//      (le contexte est le plus souvent le même) mais NON confirmée : si la relecture ne rend rien, elle s'efface aussi.
public enum PlanAVenir {

    /// Ce que la plateforme de Spotify a rendu pour le morceau en cours (`PlateformeSpotify`).
    public struct Lecture: Equatable, Sendable {
        public var playlist: String?
        /// « Titre — Artiste », dans l'ordre de la file.
        public var aVenir: [String]
        /// Le nom de l'appareil qui joue (« Salon », « Mac mini… »), quand l'API le donne.
        public var appareil: String?

        public init(playlist: String? = nil, aVenir: [String] = [], appareil: String? = nil) {
            self.playlist = playlist; self.aVenir = aVenir; self.appareil = appareil
        }
    }

    /// Ce que le mur affiche, avec la clé du morceau POUR LEQUEL la ligne a été lue.
    struct Affiche: Equatable, Sendable {
        var cle: String
        var playlist: String?
        var aVenir: [String]
        /// Lue pour CE morceau (une relecture a répondu), et non reprise du morceau d'avant.
        var confirmee: Bool
    }

    /// Le résultat d'une relecture, appliqué à ce qui est affiché.
    /// - Parameters:
    ///   - affiche: ce que le mur montre déjà (nil : rien encore).
    ///   - lue: la relecture, nil si elle n'a rien rendu.
    ///   - cle/titre/artiste: le morceau EN COURS au moment où la relecture est appliquée.
    static func apres(affiche: Affiche?, lue: Lecture?, cle: String, titre: String, artiste: String) -> Affiche {
        if let lue {
            return Affiche(cle: cle, playlist: lue.playlist,
                           aVenir: sansLeMorceauEnCours(lue.aVenir, titre: titre, artiste: artiste), confirmee: true)
        }
        if let affiche, affiche.cle == cle, affiche.confirmee {
            return Affiche(cle: cle, playlist: affiche.playlist,
                           aVenir: sansLeMorceauEnCours(affiche.aVenir, titre: titre, artiste: artiste), confirmee: true)
        }
        return Affiche(cle: cle, playlist: nil, aVenir: [], confirmee: false)
    }

    /// Le morceau vient de changer : la file de l'ancien n'est plus celle-ci. La playlist reste (même contexte, le plus
    /// souvent) jusqu'à la relecture qui suit aussitôt, non confirmée.
    static func auChangementDeMorceau(affiche: Affiche?, cle: String) -> Affiche {
        if let affiche, affiche.cle == cle { return affiche }   // même morceau : rien n'a changé
        return Affiche(cle: cle, playlist: affiche?.playlist, aVenir: [], confirmee: false)
    }

    /// La file sans les lignes qui nomment le morceau en cours. Une file lue juste avant le changement de morceau a pour
    /// tête celui qui joue maintenant (la file de Spotify ne le contient plus quelques secondes plus tard).
    static func sansLeMorceauEnCours(_ file: [String], titre: String, artiste: String) -> [String] {
        file.filter { !nomme($0, titre: titre, artiste: artiste) }
    }

    /// La ligne « Titre — Artiste » nomme-t-elle ce morceau ? Le titre doit être le même (casse et accents ignorés) ;
    /// l'artiste, quand les deux sont connus, doit se recouper (le lecteur dit « A, B » là où la file ne dit que « A »).
    static func nomme(_ ligne: String, titre: String, artiste: String) -> Bool {
        let t = replier(titre)
        guard !t.isEmpty else { return false }
        let titreLigne: String, artisteLigne: String
        if let coupe = ligne.range(of: " — ", options: .backwards) {
            titreLigne = replier(String(ligne[..<coupe.lowerBound]))
            artisteLigne = replier(String(ligne[coupe.upperBound...]))
        } else {
            titreLigne = replier(ligne); artisteLigne = ""
        }
        guard titreLigne == t else { return false }
        let a = replier(artiste)
        if a.isEmpty || artisteLigne.isEmpty { return true }
        return a.contains(artisteLigne) || artisteLigne.contains(a)
    }

    private static func replier(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
