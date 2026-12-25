import Foundation
import MonitorEngine

// MARK: - Le fichier du mur : `~/Library/Application Support/AtelierDashboard/mur.json`
//
// Le JSON est la SOURCE, comme `raccourcis.json` : la personne, un agent ou les Réglages l'écrivent, le mur le lit.
//
//   { "version": 2,
//     "poses": [ { "ref": "natif.spotify", "page": "1", "colonne": 0, "ligne": 0, "forme": "large" },
//                { "ref": "plugin.ha#salon", "page": "1", "colonne": 2, "ligne": 0, "forme": "small" }, … ] }
//
// La version 1 écrivait un plugin `plugin.<id>` : elle est lue (« principal »), puis réécrite en version 2 avec une
// copie de l'ancien fichier à côté (`mur.json.v1`).
//
// `version_posee` (V1.9, `NoteVersionPosee`) : chaque place PEUT porter, à côté de ses champs, la version de l'unité (widget
// natif, plugin) installée quand la personne l'a rangée. Elle n'est pas un champ de la pose (la disposition reste pure) : lue par
// `sonder()`, réécrite par `ecrire(_:versionsPosees:)`. Jamais baissée par une écriture ; renouvelée par un geste sur CETTE place ;
// plus récente que l'installée, la place est lue telle quelle et une phrase dit les deux numéros. Le fichier reste en version 2 :
// un Dashboard d'avant ignore la clé (et la perd à sa première écriture : il ne la connaît pas).
//
// `compose` (#72, A6, l'accueil) : à la RACINE, à côté de `poses`, comme `version_posee` est à côté d'une pose (la disposition
// reste pure). `false` = un mur que personne n'a encore composé : écrit au premier lancement (fichier absent), toutes les cartes
// hors du mur, et l'accueil s'ouvre au lancement tant qu'il le reste. Lu par `sonder()`, réécrit par chaque `ecrire` du modèle.
// ABSENT = composé : un fichier d'avant l'accueil (le mur existant) n'ouvre jamais l'accueil, et il n'est pas réécrit pour
// autant (le champ apparaît à sa prochaine écriture normale). Un état du MUR, pas du lancement : supprimer `mur.json` à la main
// rouvre l'accueil. Alternative écartée : UserDefaults (le mur et son état « composé » se sépareraient).
//
// Mêmes garanties que le fichier des raccourcis :
//  - écriture ATOMIQUE ;
//  - une version de schéma : un fichier plus récent que ce Dashboard n'est pas deviné, il est dit illisible ;
//  - un fichier illisible ne plante rien : le mur reprend sa disposition par défaut EN MÉMOIRE, la raison est
//    DITE, et l'ancien fichier est conservé à côté (`mur.json.illisible`) AVANT la première écriture qui
//    l'écraserait ;
//  - une pose qu'on ne comprend pas est laissée de côté et dite, elle ne défait pas les autres.
//
// Le Dashboard n'écrit aucun autre fichier de cette famille.

struct MagasinDispositionMur: Sendable {
    let fichier: URL
    /// Épreuves seulement (H1, revue AVAL #72) : appelé APRÈS que les octets ont été lus et AVANT leur décodage, pour remplacer
    /// le fichier au pire moment. Nil dans l'app.
    var apresLecture: (@Sendable () -> Void)?
    /// Épreuves seulement (R1, re-revue Codex #72) : appelé quand le temporaire est écrit, juste AVANT le contrôle de la signature
    /// et le renommage, pour qu'un autre écrivain passe au pire moment. Nil dans l'app.
    var avantRemplacement: (@Sendable () -> Void)?

    init(fichier: URL, apresLecture: (@Sendable () -> Void)? = nil, avantRemplacement: (@Sendable () -> Void)? = nil) {
        self.fichier = fichier
        self.apresLecture = apresLecture
        self.avantRemplacement = avantRemplacement
    }

    /// Ce que l'écriture attend du fichier en place (R1, compare-and-swap) : `indifferent` (les épreuves, un outil), ou la signature
    /// que l'écrivain a lue (nil = il l'a lu absent). Différente au moment de remplacer : rien n'est écrit (`ChangeDehors`).
    enum Attendu: Sendable, Equatable {
        case indifferent
        case signature(String?)
    }

    /// Le fichier a changé depuis la lecture de l'écrivain : l'écriture n'a PAS eu lieu, le fichier du dehors est intact.
    struct ChangeDehors: Error {}

    static var parDefaut: MagasinDispositionMur {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return MagasinDispositionMur(fichier: base.appendingPathComponent("\(IdentiteProduit.courante.nomCourt)/mur.json"))
    }

    /// Où est mis de côté un fichier qu'on ne sait pas relire.
    var fichierIllisible: URL { fichier.appendingPathExtension("illisible") }
    /// Où est copié un fichier lu avec des réserves (poses laissées de côté, réparé) avant d'être réécrit.
    var fichierAvantReparation: URL { fichier.appendingPathExtension("avant-reparation") }
    /// Où est gardée la version du dehors quand un geste ne s'y applique plus (`ModificationExterne`).
    var fichierExterne: URL { fichier.appendingPathExtension("externe") }
    /// Où est copié un fichier de version 1 (`plugin.<id>` sans exemplaire) avant d'être réécrit en version 2.
    var fichierV1: URL { fichier.appendingPathExtension("v1") }

    /// Ce que le fichier dit de lui-même, sans le décoder : sa version, et s'il porte encore des places de plugin
    /// à l'ancienne clé (`plugin.<id>`, sans exemplaire) qu'il faut réécrire.
    struct Sonde: Equatable, Sendable {
        var version: Int?
        var clesDePluginSansExemplaire: Bool
        /// Les notes `version_posee` du fichier (V1.9), par clé de place (`natif.spotify`, `plugin.ha#salon`) : la version de
        /// l'unité installée quand la personne a rangé la place (`NoteVersionPosee`). Lues TELLES QUELLES, lisibles ou non : le
        /// jugement (SemVer, plus récente que l'installée) est celui du modèle, qui connaît ce qui est installé.
        var versionsPosees: [String: String] = [:]
        /// Le champ `compose` de la racine (#72, A6), tel quel : nil quand il manque OU n'est pas un booléen. Le modèle lit nil
        /// comme « composé » (`Sonde.estCompose`) : dans le doute, l'accueil ne s'ouvre pas sur un mur rangé.
        var compose: Bool? = nil
        /// Le `rangement` de la racine (version 3, mur par priorité), lu carte par carte (une carte illisible est laissée de côté,
        /// pas tout le rangement). Nil quand le champ manque ou n'est pas une liste : le modèle le refait depuis les poses.
        var rangement: [CarteRangee]? = nil
        /// Les pages du carrousel rangées (version 3, `PageRangee`) ; nil quand le champ manque ou est illisible.
        var pages: [PageRangee]? = nil
        /// Un fichier de version 1 : la première écriture en garde une copie à côté.
        var estVersion1: Bool { version == 1 }
        /// Le mur est-il composé ? Seul un `compose: false` ÉCRIT dit non : un fichier sans le champ (d'avant l'accueil, celui de
        /// la personne) l'est.
        var estCompose: Bool { compose ?? true }
    }

    func sonder() -> Sonde { lireTout().sonde }

    /// Ce que disent des octets DÉJÀ lus (`lireTout`) : jamais une seconde lecture du fichier.
    static func sonder(_ donnees: Data?) -> Sonde {
        guard let donnees,
              let racine = (try? JSONSerialization.jsonObject(with: donnees)) as? [String: Any] else {
            return Sonde(version: nil, clesDePluginSansExemplaire: false)
        }
        let poses = (racine["poses"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let anciennes = poses.contains { pose in
            guard let ref = pose["ref"] as? String else { return false }
            return WidgetRef.estCleDePluginSansExemplaire(ref)
        }
        // Un vrai booléen JSON seulement (`NSNumber` booléen) : `"compose": 0` ou `"false"` ne fermeraient pas un mur rangé.
        let compose = (racine[Self.cleCompose] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil }
        return Sonde(version: racine["version"] as? Int, clesDePluginSansExemplaire: anciennes,
                     versionsPosees: notesDesPosesRetenues(donnees), compose: compose,
                     rangement: (try? JSONDecoder().decode(RangementLu.self, from: donnees))?.cartes,
                     pages: (try? JSONDecoder().decode(PagesLues.self, from: donnees))?.pages)
    }

    /// La clé de la racine qui porte les pages rangées (version 3).
    static let clePages = "pages"

    private struct PagesLues: Decodable {
        var pages: [PageRangee]?
        private enum Cles: String, CodingKey { case pages }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Cles.self)
            guard c.contains(.pages) else { pages = nil; return }
            var liste = try c.nestedUnkeyedContainer(forKey: .pages)
            pages = FichierRaccourcis.lireTolerant(PageRangee.self, dans: &liste, collecteur: nil) { $0 }
        }
    }

    /// La clé de la racine qui porte le rangement (version 3).
    static let cleRangement = "rangement"

    /// Le rangement lu carte par carte, par le même lecteur tolérant que les poses (`FichierRaccourcis.lireTolerant`).
    private struct RangementLu: Decodable {
        var cartes: [CarteRangee]?

        private struct Cle: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Cle.self)
            let cle = Cle(stringValue: MagasinDispositionMur.cleRangement)
            guard c.contains(cle) else { cartes = nil; return }
            var liste = try c.nestedUnkeyedContainer(forKey: cle)
            cartes = FichierRaccourcis.lireTolerant(CarteRangee.self, dans: &liste, collecteur: nil) { $0 }
        }
    }

    /// La clé de la racine qui porte l'état « composé » (#72, A6).
    static let cleCompose = "compose"

    /// Les notes `version_posee`, une par place RETENUE, rangées sous la clé CANONIQUE de la place.
    ///
    /// Une note se lit AVEC sa pose, par le même décodage que `lire()` : une pose rejetée (page invalide, forme inconnue,
    /// clé illisible) n'a pas de note. Sinon sa note passerait sous la clé d'une autre : `plugin.caisse` (page invalide,
    /// notée 1.0.0) devient `plugin.caisse#principal` à la canonicalisation, et masquait l'avertissement de la pose
    /// `plugin.caisse#principal` valide, notée 2.0.0 (re-revue Codex du 26/11/2026, #14). La clé canonique reste ce qui
    /// fait suivre sa note à une place de version 1 (`plugin.caisse` → `plugin.caisse#principal`, revue du 25/11).
    /// Deux poses pour la même place : la PREMIÈRE est celle que la réparation garde (`DispositionMur.reparee`), seule sa
    /// note compte, même si elle n'en porte pas.
    private static func notesDesPosesRetenues(_ donnees: Data) -> [String: String] {
        guard let fichier = try? JSONDecoder().decode(PosesNotees.self, from: donnees) else { return [:] }
        var retenues = Set<String>()
        var notes: [String: String] = [:]
        for lue in fichier.poses {
            let cle = lue.pose.ref.cle
            guard retenues.insert(cle).inserted else { continue }
            if let note = lue.note { notes[cle] = note }
        }
        return notes
    }

    /// Le fichier lu pour ses notes : les poses, décodées une à une comme le fait `DispositionMur.init(from:)`
    /// (`FichierRaccourcis.lireTolerant`), chacune avec sa note.
    private struct PosesNotees: Decodable {
        var poses: [PoseNotee]

        private enum Cles: String, CodingKey { case poses }

        init(from decoder: Decoder) throws {
            var liste = try decoder.container(keyedBy: Cles.self).nestedUnkeyedContainer(forKey: .poses)
            poses = FichierRaccourcis.lireTolerant(PoseNotee.self, dans: &liste, collecteur: nil) { $0 }
        }
    }

    private struct PoseNotee: Decodable {
        var pose: PoseWidget
        /// Lue telle quelle, lisible ou non : le jugement (SemVer, plus récente que l'installée) est celui du modèle.
        var note: String?

        private enum Cles: String, CodingKey { case versionPosee = "version_posee" }

        init(from decoder: Decoder) throws {
            pose = try PoseWidget(from: decoder)
            note = try? decoder.container(keyedBy: Cles.self).decodeIfPresent(String.self, forKey: .versionPosee)
        }
    }

    /// Garde une copie du fichier de version 1 à côté (`mur.json.v1`), UNE SEULE FOIS : une copie déjà là est la plus
    /// ancienne, donc la seule qui montre ce que la version 1 avait écrit ; elle n'est jamais remplacée.
    func garderLaVersion1() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fichier.path), !fm.fileExists(atPath: fichierV1.path) else { return }
        try? fm.copyItem(at: fichier, to: fichierV1)
    }

    /// Où est copié le mur posé à la case (version 2) avant sa migration en rangement (version 3).
    var fichierAvantRangement: URL { fichier.appendingPathExtension("avant-rangement") }

    /// Garde une copie du mur posé à la case (`mur.json.avant-rangement`), UNE SEULE FOIS, comme `garderLaVersion1` : la plus
    /// ancienne est la seule qui montre le mur d'avant le rangement. Rend vrai si la copie est là après coup.
    @discardableResult
    func garderAvantRangement() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fichier.path) else { return false }
        if !fm.fileExists(atPath: fichierAvantRangement.path) { try? fm.copyItem(at: fichier, to: fichierAvantRangement) }
        return fm.fileExists(atPath: fichierAvantRangement.path)
    }

    enum Lecture: Equatable, Sendable {
        /// Pas de fichier : premier lancement (ou fichier supprimé à la main).
        case absent
        /// Lu. `avertissements` : ce qui a été laissé de côté, en phrases.
        case lu(DispositionMur, avertissements: [String])
        case illisible(raison: String)
    }

    func lire() -> Lecture { lireTout().lecture }

    /// UNE lecture du fichier (H1, revue AVAL #72) : la disposition, la sonde (version, notes, `compose`) et la signature viennent
    /// des MÊMES octets. Avant, `lire()`, `sonder()` puis `signature()` ouvraient trois fois le fichier : une réécriture du dehors
    /// tombée entre la lecture et la signature passait pour déjà lue, et la déclaration suivante d'un plugin l'écrasait.
    ///
    /// La signature est prise par `fstat` sur le descripteur qui a servi à lire, AVANT la lecture : c'est celle du fichier dont
    /// on a les octets. Une écriture atomique du dehors (renommage) crée un autre inode, une écriture en place change la date :
    /// dans les deux cas la signature du chemin diffère ensuite, et le fichier est relu. Écartés (stack pre-flight) : un verrou de
    /// fichier (les agents qui éditent `mur.json` n'en prennent pas) ; la date seule par le chemin (c'était la course).
    struct LectureComplete: Sendable {
        let lecture: Lecture
        let sonde: Sonde
        /// Nil quand le fichier n'existe pas.
        let signature: String?
    }

    func lireTout() -> LectureComplete {
        let fd = open(fichier.path, O_RDONLY)
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT {
                return LectureComplete(lecture: .absent, sonde: Self.sonder(nil), signature: nil)
            }
            return LectureComplete(lecture: .illisible(raison: L("lecture impossible (\(String(cString: strerror(code))))")),
                                   sonde: Self.sonder(nil), signature: signature())
        }
        defer { close(fd) }
        var etat = stat()
        let signatureLue = fstat(fd, &etat) == 0 ? Self.signature(etat) : nil
        let donnees: Data
        do {
            donnees = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
        } catch {
            return LectureComplete(lecture: .illisible(raison: L("lecture impossible (\(error.localizedDescription))")),
                                   sonde: Self.sonder(nil), signature: signatureLue)
        }
        apresLecture?()
        return LectureComplete(lecture: Self.decoder(donnees), sonde: Self.sonder(donnees), signature: signatureLue)
    }

    /// Les octets lus en disposition (pose par pose, les incomprises dites).
    private static func decoder(_ donnees: Data) -> Lecture {
        let collecteur = FichierRaccourcis.Collecteur()   // le même collecteur de phrases que les raccourcis
        let decodeur = JSONDecoder()
        decodeur.userInfo[FichierRaccourcis.cleCollecteur] = collecteur
        do {
            let disposition = try decodeur.decode(DispositionMur.self, from: donnees)
            return .lu(disposition, avertissements: collecteur.phrases)
        } catch DispositionMur.ErreurFichier.versionIncompatible(let v) {
            return .illisible(raison: L("version \(v) du fichier, cette app lit la version \(DispositionMur.versionsLues.upperBound)"))
        } catch {
            return .illisible(raison: FichierRaccourcis.raison(error))
        }
    }

    /// Écrit le fichier, atomiquement ; `copierAvant` : où copier l'ancien fichier avant de l'écraser. `versionsPosees` : la note
    /// `version_posee` de chaque place (clé de place → note), écrite À CÔTÉ de la pose (V1.9) ; une place sans note n'en porte pas.
    /// `compose` (#72, A6) : écrit à la racine ; nil = le champ n'est pas écrit (lu ensuite comme composé). Le modèle le passe
    /// TOUJOURS : aucune de ses réécritures (plugin déclaré, réparation, geste) ne le perd.
    /// `rangement` (mur par priorité) : écrit à la racine, et le fichier passe en version 3 ; nil = version 2, sans le champ.
    func ecrire(_ disposition: DispositionMur, versionsPosees: [String: String] = [:], compose: Bool? = nil,
                rangement: [CarteRangee]? = nil, pages: [PageRangee]? = nil, copierAvant: URL? = nil) throws {
        try ecrireSigne(disposition, versionsPosees: versionsPosees, compose: compose, rangement: rangement, pages: pages,
                        copierAvant: copierAvant)
    }

    /// `ecrire`, qui rend la signature du fichier ÉCRIT (H1) : prise par `fstat` sur le fichier temporaire avant son renommage
    /// (le renommage ne change ni l'inode, ni la date, ni la taille). Une écriture du dehors tombée juste après la nôtre n'est
    /// donc jamais prise pour la nôtre : sa signature diffère, elle sera relue.
    ///
    /// `attendu` (R1, re-revue Codex #72) : un compare-and-swap. La signature du chemin est relue au DERNIER moment (temporaire
    /// prêt, juste avant le `rename`) ; différente de celle que l'écrivain a lue, rien n'est écrit et `ChangeDehors` est levée.
    /// Il reste une fenêtre de quelques microsecondes entre ce contrôle et le `rename` (aucun verrou n'est partagé avec les agents
    /// qui éditent le fichier) : elle remplace celle, longue, entre la lecture et l'écriture.
    @discardableResult
    func ecrireSigne(_ disposition: DispositionMur, versionsPosees: [String: String] = [:], compose: Bool? = nil,
                     rangement: [CarteRangee]? = nil, pages: [PageRangee]? = nil, copierAvant: URL? = nil,
                     attendu: Attendu = .indifferent) throws -> String? {
        let fm = FileManager.default
        let dossier = fichier.deletingLastPathComponent()
        try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
        if case .signature(let lue) = attendu, signature() != lue { throw ChangeDehors() }
        if let copie = copierAvant, fm.fileExists(atPath: fichier.path) {
            try? fm.removeItem(at: copie)
            try fm.copyItem(at: fichier, to: copie)
        }
        let encodeur = JSONEncoder()
        encodeur.userInfo[PoseWidget.cleVersionsPosees] = versionsPosees
        if rangement != nil { encodeur.userInfo[DispositionMur.cleVersionEcrite] = DispositionMur.versionRangement }
        encodeur.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let donnees = try encodeur.encode(FichierEcrit(disposition: disposition, compose: compose, rangement: rangement,
                                                       pages: rangement == nil ? nil : pages))
        // Écriture atomique à la main (comme `.atomic`) : un temporaire du même dossier, puis `rename`.
        let temporaire = dossier.appendingPathComponent(".\(fichier.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temporaire.path, contents: donnees) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: fichier.path])
        }
        var signatureEcrite: String?
        let fd = open(temporaire.path, O_RDONLY)
        if fd >= 0 {
            var etat = stat()
            if fstat(fd, &etat) == 0 { signatureEcrite = Self.signature(etat) }
            close(fd)
        }
        avantRemplacement?()
        if case .signature(let lue) = attendu, signature() != lue {
            try? fm.removeItem(at: temporaire)
            throw ChangeDehors()
        }
        guard rename(temporaire.path, fichier.path) == 0 else {
            let code = errno
            try? fm.removeItem(at: temporaire)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: fichier.path,
                                                           NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)])
        }
        return signatureEcrite
    }

    /// Ce que `ecrire` encode : la disposition (sa version, ses poses) puis, à la MÊME racine, `compose`. La disposition s'encode
    /// elle-même (aucune clé recopiée ici) ; le second conteneur à clés d'un même encodeur ajoute au même objet JSON.
    private struct FichierEcrit: Encodable {
        let disposition: DispositionMur
        let compose: Bool?
        let rangement: [CarteRangee]?
        let pages: [PageRangee]?

        private struct Cle: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        func encode(to encoder: Encoder) throws {
            try disposition.encode(to: encoder)
            var c = encoder.container(keyedBy: Cle.self)
            try c.encodeIfPresent(compose, forKey: Cle(stringValue: MagasinDispositionMur.cleCompose))
            try c.encodeIfPresent(rangement, forKey: Cle(stringValue: MagasinDispositionMur.cleRangement))
            try c.encodeIfPresent(pages, forKey: Cle(stringValue: MagasinDispositionMur.clePages))
        }
    }

    /// Signature du fichier (appareil, inode, date de modification à la nanoseconde, taille) pour savoir s'il a changé, sans le
    /// relire. Un `stat`. La MÊME forme que celle de `lireTout` (prise sur le descripteur lu) : elles se comparent.
    func signature() -> String? {
        var etat = stat()
        guard stat(fichier.path, &etat) == 0 else { return nil }
        return Self.signature(etat)
    }

    private static func signature(_ e: stat) -> String {
        "\(e.st_dev)/\(e.st_ino)/\(e.st_mtimespec.tv_sec).\(e.st_mtimespec.tv_nsec)/\(e.st_size)"
    }
}

// MARK: - La migration depuis P3 : un widget « Masqué » le reste, tout le reste prend le mur par défaut

/// Les préférences de P3 (UserDefaults, `preferencesWidgets`) rangeaient chaque widget dans un NIVEAU
/// (Masqué, Discret, Normal, Prioritaire), une épingle et une forme préférée, au service d'un classement par
/// importance qui n'existe plus. Seul « Masqué » a un sens dans un mur rangé à la main : il est repris. Le reste
/// n'a plus de sens (pas de score, donc pas de « plus important ») et le widget reprend sa place par défaut.
enum MigrationDispositionMur {
    /// La clé UserDefaults de P3. Jamais écrite ni supprimée par R2 : un retour à P3 retrouve ses réglages.
    static let clePreferencesP3 = "preferencesWidgets"

    /// Les widgets que P3 avait masqués. Illisible ou vide : personne (rien n'est masqué en cas de doute).
    static func masquesDepuisPreferencesP3(_ donnees: Data?) -> Set<WidgetRef> {
        guard let donnees,
              let racine = try? JSONSerialization.jsonObject(with: donnees) as? [String: Any],
              let widgets = racine["widgets"] as? [String: Any] else { return [] }
        var masques = Set<WidgetRef>()
        for (cle, valeur) in widgets {
            guard (valeur as? [String: Any])?["niveau"] as? String == "masque", let ref = WidgetRef(cle: cle) else { continue }
            masques.insert(ref)
        }
        return masques
    }

    /// Le mur par défaut de R2 (09/11 matin) : services et agents en PAGE 2. Un fichier qui le contient
    /// exactement n'a pas été rangé par la personne : il a été écrit au premier lancement. Il passe au défaut actuel
    /// (services et agents hors du mur), sans quoi la page 2 que la personne trouvait « pas très pratique » resterait.
    ///
    /// Écrit par ses CLÉS de fichier (P1) : ce sont celles que le Dashboard du 09/11 a écrites dans `mur.json`, figées dans
    /// ce fichier-là, pas les identités des unités d'aujourd'hui. Une build sans l'une de ces unités ne reconnaît donc
    /// jamais ce fichier comme l'ancien défaut, et le laisse tel quel (il n'a pu être écrit que par la version qui incluait toutes ces unités).
    static let defautR2: [PoseWidget] = [
        PoseWidget(ref: .natif(WidgetKind(id: "spotify")), page: .premiere, colonne: 0, ligne: 0, forme: .large),
        PoseWidget(ref: .natif(WidgetKind(id: "sales")), page: .premiere, colonne: 3, ligne: 0, forme: .medium),
        PoseWidget(ref: .natif(WidgetKind(id: "rdv")), page: .premiere, colonne: 3, ligne: 1, forme: .medium),
        PoseWidget(ref: .natif(WidgetKind(id: "services")), page: .seconde, colonne: 0, ligne: 0, forme: .medium),
        PoseWidget(ref: .natif(WidgetKind(id: "agents")), page: .seconde, colonne: 2, ligne: 0, forme: .medium),
    ]

    /// Le mur à mettre à la place d'un fichier qui tient EXACTEMENT l'ancien défaut (l'ordre des poses ne compte
    /// pas) ; nil sinon : un mur rangé par la personne, même d'une seule case, n'est jamais touché.
    static func depuisAncienDefaut(_ lue: DispositionMur, masques: Set<WidgetRef>,
                                   declarations: FormesDeclarees) -> DispositionMur? {
        let trier: ([PoseWidget]) -> [PoseWidget] = { $0.sorted { $0.ref.cle < $1.ref.cle } }
        guard trier(lue.poses) == trier(defautR2) else { return nil }
        return disposition(masques: masques, declarations: declarations)
    }

    /// Le mur NEUF que l'accueil compose (#72, A6) : chaque carte déclarée est là, HORS DU MUR (`.masque`, le bac), dans la
    /// forme que le mur par défaut lui donne (celle qu'elle reprendra quand on la posera). Aucune n'est sur le mur : l'accueil
    /// n'en pose une qu'après un « oui » abouti.
    static func aComposer(declarations: FormesDeclarees, geometrie: GeometrieGrille = .mur) -> DispositionMur {
        var d = DispositionMur.parDefaut(declarations, geometrie: geometrie)
        for i in d.poses.indices { d.poses[i].page = .masque }
        return d
    }

    /// Le mur par défaut, où les widgets masqués de P3 le restent.
    static func disposition(masques: Set<WidgetRef>, declarations: FormesDeclarees,
                            geometrie: GeometrieGrille = .mur) -> DispositionMur {
        var d = DispositionMur.parDefaut(declarations, geometrie: geometrie)
        for i in d.poses.indices where masques.contains(d.poses[i].ref) { d.poses[i].page = .masque }
        return d
    }
}
