import Foundation

// SOURCE DE MUSIQUE INTERCHANGEABLE (V1 §1.5).
//
// Le mur affichait Spotify et rien d'autre : le lecteur était écrit en dur dans `AppModel`. Une personne qui écoute
// Apple Music, un navigateur ou un lecteur de fichiers voyait « Rien en lecture ». Ce protocole est le contrat
// minimal entre le mur et ce qui joue : UNE lecture (ou rien), QUATRE commandes, UNE santé. Le reste (volume,
// barre de progression, aléatoire, file d'attente, playlist) est propre à Spotify et reste dans l'application.
//
// Règles du contrat :
//   - Une source ne lance JAMAIS de lecture d'elle-même : `commander` agit sur un geste de la personne.
//   - `lecture()` rend nil quand rien ne joue OU quand la source ne répond pas ; c'est `sante()` qui dit LEQUEL,
//     pour que le mur ne confonde jamais « silence » et « source morte » (un bloc muet qui a l'air d'un silence).
//   - Aucune source ne rend d'identifiant de service qu'on glisserait dans une URL sans le vérifier : l'identité
//     du morceau (`cle`) sert à détecter un changement, `identifiantSpotify` ne sert qu'aux paroles Spotify.

/// Les sources que le mur sait lire. Le nom stocké (`rawValue`) est celui des réglages : ne jamais le renommer.
///
/// V2 §2.4d : un plugin qui REMPLIT `musique.source@1` est une source comme les autres, désignée par la clé de son
/// exemplaire (`plugin#exemplaire`) et stockée « plugin:<clé> ». Le plugin peut disparaître (retiré, suspendu, modifié) :
/// la source reste choisie et le DIT (`CauseSource.pluginAbsent`), elle ne retombe pas en silence sur une autre.
public enum IdentifiantSource: Sendable, Hashable, RawRepresentable {
    case spotify
    case macSysteme
    case plugin(String)

    /// Les sources livrées avec le Dashboard, dans l'ordre des Réglages. Un plugin n'y est jamais : il vient du dossier
    /// des plugins, qui seul sait lesquels remplissent le point.
    public static let integrees: [IdentifiantSource] = [.spotify, .macSysteme]

    /// L'identifiant de paquet de l'application Spotify. Quand « ce qui joue sur le Mac » annonce CE paquet, c'est Spotify
    /// qui joue, et le mur le montre par la source Spotify (commandes complètes), jamais comme une lecture « du Mac »
    /// (M3, 28/11 : le repli ne montre que ce qu'aucune source dédiée ne couvre).
    public static let paquetSpotify = "com.spotify.client"

    static let prefixePlugin = "plugin:"
    /// Longueur d'une clé d'exemplaire stockée (identifiant de plugin et d'exemplaire, bornés bien en deçà).
    public static let borneClePlugin = 200

    public var rawValue: String {
        switch self {
        case .spotify: "spotify"
        case .macSysteme: "mac"
        case .plugin(let cle): Self.prefixePlugin + cle
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case "spotify": self = .spotify
        case "mac": self = .macSysteme
        default:
            guard rawValue.hasPrefix(Self.prefixePlugin) else { return nil }
            let cle = String(rawValue.dropFirst(Self.prefixePlugin.count))
            guard Self.clePluginValable(cle) else { return nil }
            self = .plugin(cle)
        }
    }

    /// `plugin#exemplaire` : deux parties non vides autour d'un SEUL `#`, ASCII imprimable sans espace, 200 octets au
    /// plus. Une clé abîmée (fichier de réglages édité à la main) n'est pas une source : le réglage retombe sur Spotify.
    public static func clePluginValable(_ cle: String) -> Bool {
        let o = Array(cle.utf8)
        guard !o.isEmpty, o.count <= borneClePlugin, o.allSatisfy({ (0x21...0x7E).contains($0) }) else { return false }
        let parties = o.split(separator: UInt8(ascii: "#"), omittingEmptySubsequences: false)
        return parties.count == 2 && !parties[0].isEmpty && !parties[1].isEmpty
    }

    /// La clé d'exemplaire d'une source plugin, nil pour une source intégrée.
    public var clePlugin: String? { if case .plugin(let c) = self { c } else { nil } }

    /// Le nom d'un plugin dont le manifeste n'est plus lisible : l'identifiant de son dossier, et l'exemplaire s'il n'est
    /// pas le principal (« radio », « radio · salon »). Jamais la clé brute `radio#principal` sous les yeux de la personne.
    public static func nomDeRepli(cle: String) -> String {
        let parts = cle.split(separator: "#", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return cle }
        return parts[1] == "principal" ? parts[0] : "\(parts[0]) · \(parts[1])"
    }

    /// Le nom que la personne lit (Réglages, phrases d'échec). Le nom d'un plugin vient de son manifeste : les phrases le
    /// reçoivent à part (`PhraseSourceMusique.phrase(…, nom:)`), ce libellé n'est que le repli.
    public var libelle: String {
        switch self {
        case .spotify: "Spotify"
        case .macSysteme: "ce qui joue sur le Mac"
        case .plugin: "le plugin choisi"
        }
    }

    /// L'autre source : celle qu'on propose quand celle-ci ne répond plus. Pour un plugin, Spotify (le comportement
    /// d'avant les sources).
    public var autre: IdentifiantSource {
        switch self {
        case .spotify: .macSysteme
        case .macSysteme, .plugin: .spotify
        }
    }

    /// Cette source passe-t-elle TOUS les gestes (volume absolu, position, aléatoire, répétition) ? Seul Spotify :
    /// les autres n'acceptent que les quatre de `CommandeMusique`. UNE règle, lue par la commande (`AppModel.control`)
    /// ET par l'écran : le mur ne dessine que ce qui partira, jamais un curseur de volume qui ne règle rien.
    public var accepteTousLesGestes: Bool { self == .spotify }

    /// Lecture tolérante d'un réglage stocké : une valeur inconnue (réglage d'une version future, fichier abîmé)
    /// retombe sur Spotify, le comportement d'avant cette option.
    public static func depuisReglage(_ brut: String?) -> IdentifiantSource {
        brut.flatMap(IdentifiantSource.init(rawValue:)) ?? .spotify
    }
}

/// Un instant de lecture : ce que n'importe quelle source sait dire d'un morceau.
public struct LectureEnCours: Sendable, Equatable {
    public var titre: String
    public var artiste: String
    public var album: String
    public var enLecture: Bool
    /// Position de lecture à l'instant de l'échantillon, en secondes, jamais négative.
    public var positionSecondes: Double
    /// 0 = durée inconnue (un flux).
    public var dureeSecondes: Double
    public var urlPochette: String?
    /// Identité du morceau : change quand le morceau change. Sert à relancer la recherche de paroles.
    public var cle: String
    /// Id Spotify (sans « spotify:track: »), VIDE pour toute autre source : il part dans une URL de paroles.
    public var identifiantSpotify: String
    /// nil = la source ne le dit pas (le curseur de volume n'a alors rien à régler).
    public var volume: Int?
    public var aleatoire: Bool
    public var repetition: Bool
    /// Identifiant de paquet de l'application qui joue, quand la source le sait.
    public var application: String?
    /// Le nom de l'application qui joue, tel que macOS l'affiche (« Safari », « Musique »), quand la source le sait. Il
    /// suit « EN LECTURE · » quand le mur montre ce qui joue sur le Mac.
    public var nomApplication: String?

    public init(titre: String, artiste: String, album: String, enLecture: Bool,
                positionSecondes: Double, dureeSecondes: Double, urlPochette: String? = nil,
                cle: String, identifiantSpotify: String = "", volume: Int? = nil,
                aleatoire: Bool = false, repetition: Bool = false, application: String? = nil,
                nomApplication: String? = nil) {
        self.titre = titre; self.artiste = artiste; self.album = album; self.enLecture = enLecture
        self.positionSecondes = positionSecondes; self.dureeSecondes = dureeSecondes
        self.urlPochette = urlPochette; self.cle = cle; self.identifiantSpotify = identifiantSpotify
        self.volume = volume; self.aleatoire = aleatoire; self.repetition = repetition
        self.application = application; self.nomApplication = nomApplication
    }

    /// Cette lecture est-elle celle de Spotify ? Vrai seulement quand le paquet est CONNU et est celui de Spotify : une
    /// application inconnue n'est jamais prise pour Spotify.
    public var estSpotify: Bool { application == IdentifiantSource.paquetSpotify }

    /// Les paroles se cherchent-elles pour ce que joue le Mac ? Seulement quand l'application est un LECTEUR DE MUSIQUE :
    /// son titre et son artiste sont ceux d'un morceau édité. Un navigateur (une vidéo YouTube, « Artiste - Titre
    /// (Official Video) », chaîne en guise d'artiste) ramènerait les paroles d'un autre morceau : c'est la raison de la
    /// décision M3, qui tient pour tout le reste. Une application inconnue n'en a pas. 02/12 : Apple Music jouait,
    /// le mur ne montrait aucune parole « alors que ça pourrait ».
    public var parolesCherchables: Bool { application.map(Self.lecteursDeMusique.contains) ?? false }

    /// Les paquets lus sur un vrai Mac (`bundleIdentifier` de MediaRemote). Un lecteur ne s'ajoute qu'après avoir lu SON
    /// identifiant, jamais deviné.
    public static let lecteursDeMusique: Set<String> = [IdentifiantSource.paquetSpotify, "com.apple.Music"]
}

extension LectureEnCours {
    /// 0 à 1 ; 0 quand la durée est inconnue (un flux n'a pas de barre qui avance).
    public var progression: Double { dureeSecondes > 0 ? min(1, positionSecondes / dureeSecondes) : 0 }
    public var positionTexte: String { Self.minutesSecondes(positionSecondes) }
    public var dureeTexte: String { Self.minutesSecondes(dureeSecondes) }

    /// « 1:24 » : minutes sans zéro devant, secondes sur deux chiffres, tronqué (jamais arrondi : 59,9 s dit 0:59).
    /// Un nombre qui n'en est pas un (NaN, infini, négatif) dit « 0:00 » au lieu de faire tomber l'application.
    public static func minutesSecondes(_ secondes: Double) -> String {
        guard secondes.isFinite, secondes >= 0, secondes < 1_000_000_000 else { return "0:00" }
        let s = Int(secondes)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Les quatre gestes communs à toutes les sources.
public enum CommandeMusique: Sendable, Equatable, CaseIterable {
    case lecture, pause, suivant, precedent
}

/// Pourquoi une source ne répond pas. Une cause, jamais un texte : la phrase se compose à part, testée.
public enum CauseSource: Sendable, Equatable {
    /// L'adaptateur n'est pas livré dans cette version de l'application.
    case adaptateurAbsent
    /// La sonde a rendu un code de sortie non nul : macOS a probablement fermé l'accès.
    case sonde(code: Int32)
    /// L'adaptateur ou l'application n'a pas répondu dans le délai.
    case delai
    /// Une réponse que le décodeur ne reconnaît pas.
    case illisible
    /// Le processus n'a pas pu être lancé (exécutable absent, droits).
    case lancement
    /// Le plugin choisi n'est plus une source : retiré, suspendu, refusé, modifié depuis son approbation, à régler, ou
    /// son manifeste approuvé ne remplit plus `musique.source@1` (V2 §2.4d).
    case pluginAbsent
}

public enum SanteSource: Sendable, Equatable {
    /// Pas encore sondée.
    case inconnue
    case saine
    case indisponible(CauseSource)

    public var estIndisponible: Bool { if case .indisponible = self { true } else { false } }
}

public protocol SourceMusique: Sendable {
    var identifiant: IdentifiantSource { get }
    /// Ce qui joue, ou nil (rien ne joue, ou la source est muette : voir `sante()`).
    func lecture() async -> LectureEnCours?
    /// `true` si la source a pris la commande.
    func commander(_ commande: CommandeMusique) async -> Bool
    func sante() async -> SanteSource
    /// Les gestes communs que la source prend MAINTENANT : le mur ne dessine que ceux-là (une radio de plugin qui ne
    /// sait pas sauter un morceau n'a pas de bouton « suivant »). Par défaut les quatre.
    func gestes() async -> Set<CommandeMusique>
    /// Le nom de la source quand elle n'est pas intégrée (celui du manifeste d'un plugin), pour ses phrases ; nil sinon.
    func nom() async -> String?
    /// Le mur ne lit plus cette source (le réglage en force une autre) : elle relâche ce qu'elle tient ouvert (le flux de
    /// l'adaptateur du Mac). La prochaine `lecture()` la relance. Par défaut rien à relâcher.
    func mettreAuRepos() async
}

extension SourceMusique {
    public func gestes() async -> Set<CommandeMusique> { Set(CommandeMusique.allCases) }
    public func nom() async -> String? { nil }
    public func mettreAuRepos() async {}
}
