// InstantanePlugin.swift
//
// « Les octets VÉRIFIÉS sont les octets LANCÉS. » Revue Codex, re-revue du 12/11 (HIGH, TOCTOU) : l'empreinte était
// calculée sur un fichier ouvert puis refermé ; le lancement partait ensuite sur un autre chemin, plus tard (file
// d'attente GCD, puis l'interpréteur ouvre lui-même son script, encore plus tard). Remplacer le script,
// l'exécutable ou la cible d'un lien dans ces intervalles faisait tourner des octets que personne n'avait approuvés.
//
// Ce qui est fait ici, au moment d'`ApprobationsPlugins.autoriser` (jeton en main) :
//
//  1. Chaque fichier que le lancement fait tourner ou nomme (`LancementIdentifiable.identifier`) est lu UNE fois, de
//     son descripteur, et ses octets sont écrits dans la même passe dans un INSTANTANÉ PRIVÉ : un dossier neuf, 0700,
//     par lancement, dans le dossier temporaire de la personne ; des fichiers en lecture seule (0500 pour un programme,
//     0400 pour le reste). L'empreinte est celle des octets ÉCRITS dans la copie : il n'y a plus deux lectures par
//     chemin entre lesquelles glisser un autre fichier.
//  2. `argv` est RÉÉCRIT pour que le programme et chaque argument-fichier désignent la copie : le processus ne rouvre
//     jamais le chemin d'origine (son répertoire de travail reste le dossier du plugin, voir plus bas).
//  3. Ce qui ne se copie pas est ÉPINGLÉ : l'identité du fichier (volume, inode, taille, dates de modification et de
//     changement) est relevée sur le descripteur qui a servi à le lire, et relue juste avant `posix_spawn`
//     (`ProcessusPlugin`). Le `ctime` ne se règle pas depuis un programme ordinaire : réécrire un fichier sur place ou
//     le remplacer change l'identité. Les copies sont épinglées de la même façon (un autre processus de la personne
//     qui les remplacerait entre la copie et le lancement est vu).
//
// Pas copiés, mais épinglés :
//  - les INTERPRÈTES connus (python, node, ruby…) : un interpréteur signé cherche sa bibliothèque à côté de son
//    chemin réel, et une copie ne tourne plus ; c'est le script qu'on lui donne qui est copié. Il est lancé par son
//    chemin RÉEL, celui de l'interpréteur installé, jamais par le chemin que le plugin a écrit (un lien du dossier, une
//    copie) : CPython lit les fichiers voisins du chemin ÉCRIT (`pyvenv.cfg`, `<chemin>._pth`), pas empreints (contre-revue
//    de 4c174d4, N1bis). Pour un shebang qui n'écrit pas ce chemin réel, le lancement est préfixé de l'interpréteur réel
//    (`FichierEnJeu.avantLeScript`) ;
//  - tout fichier que la personne ne peut modifier, ni lui ni aucun dossier qui le contient (`/bin/echo`, `/usr/bin/true`) :
//    personne n'a le droit de le remplacer, et une copie d'un binaire de plate-forme Apple est TUÉE par le système
//    (AMFI : constaté, code 137, sur `/bin/echo`, `/bin/ls`, `/bin/cat`). Un argument de ce genre est réécrit vers son
//    chemin RÉEL, pour qu'un lien du dossier du plugin qui le désigne ne puisse plus être redirigé.
//
// Disposition de la copie : un fichier du dossier du plugin garde son chemin relatif dans l'instantané
// (`run.sh`, `src/main.py`), et les AUTRES entrées de ces dossiers y sont reflétées par des liens vers les originaux :
// `$(dirname "$0")/donnees.txt`, `import voisin` ou un binaire qui lit un fichier à côté de lui continuent de marcher.
// Ces voisins restent HORS empreinte (la limite assumée de `docs/plugins.md`, inchangée). Un fichier d'AILLEURS n'est
// plus copié : la grammaire de `LancementIdentifiable` le refuse (revue du 12/11, constat 7 : le `.hors-dossier/<n>/`
// de jadis perdait ses voisins, un `$(dirname "$0")/lib.sh` cassait, et rien ne le disait). Les seuls fichiers copiés
// sont donc ceux du dossier du plugin, et seuls les fichiers que la grammaire DÉSIGNE (le programme, le script d'un
// interpréteur) sont réécrits : un argument libre reste le mot qu'il est (constat 6).
//
// Limites, dites dans `docs/plugins.md` :
//  - un interpréteur ou un binaire système épinglé garde une fenêtre de l'ordre de la microseconde entre la relecture
//    de son identité et l'exécution ;
//  - un binaire natif qui cherche ses bibliothèques à côté de lui par chemin relatif à l'exécutable (`@loader_path`)
//    et qui n'est pas dans le dossier du plugin ne les trouve pas dans l'instantané.
//
// Vie d'un instantané : créé par `autoriser`, détruit par `LancementAutorise.nettoyer` quand le lancement est fini
// (ou refusé), filet `deinit`. Un plantage du Dashboard en laisse : `balayer` retire, au démarrage du registre, les
// dossiers dont le numéro de processus n'existe plus.

import Darwin
import Foundation

// MARK: - Identité d'un fichier

/// Ce qui identifie un fichier à un instant : volume, inode, taille, et les deux dates qui changent quand il est
/// écrit ou remplacé. Deux relevés égaux = le même fichier, non modifié depuis (le `ctime` n'est pas réglable).
public struct IdentiteFichier: Equatable, Sendable {
    let volume: Int32
    let inode: UInt64
    let taille: Int64
    let modifieS: Int, modifieNs: Int
    let changeS: Int, changeNs: Int

    init(_ s: stat) {
        volume = s.st_dev; inode = UInt64(s.st_ino); taille = Int64(s.st_size)
        modifieS = s.st_mtimespec.tv_sec; modifieNs = s.st_mtimespec.tv_nsec
        changeS = s.st_ctimespec.tv_sec; changeNs = s.st_ctimespec.tv_nsec
    }

    /// L'identité du fichier que `chemin` désigne MAINTENANT (liens suivis), ou `nil` s'il n'est pas un fichier ordinaire.
    static func actuelle(de chemin: String) -> IdentiteFichier? {
        var s = stat()
        guard stat(chemin, &s) == 0, (s.st_mode & S_IFMT) == S_IFREG else { return nil }
        return IdentiteFichier(s)
    }
}

/// Un fichier dont l'identité est relevée à la vérification et relue juste avant le lancement.
public struct EpinglePlugin: Equatable, Sendable {
    public let chemin: String
    let identite: IdentiteFichier

    /// `nil` : c'est toujours le fichier vérifié. Sinon, la phrase du refus de lancer.
    func ecart() -> String? {
        let nom = (chemin as NSString).lastPathComponent
        guard let maintenant = IdentiteFichier.actuelle(de: chemin) else {
            return "« \(nom) » a disparu ou n'est plus un fichier ordinaire depuis la vérification (\(chemin)) : rien n'est lancé."
        }
        guard maintenant == identite else {
            return "« \(nom) » a été remplacé ou modifié entre la vérification et le lancement (\(chemin)) : rien n'est lancé."
        }
        return nil
    }
}

// MARK: - L'instantané

/// Ce que `InstantanesPlugins.preparer` rend : de quoi construire l'empreinte courante ET lancer exactement ces octets.
struct PreparationLancement {
    /// Chemin d'origine (la clé de l'empreinte) → sha256 des octets lus (et copiés, le cas échéant).
    let fichiers: [String: String]
    /// `argv` réécrit : le programme et les arguments-fichiers désignent la copie.
    let argv: [String]
    let epingles: [EpinglePlugin]
    /// Le dossier privé de ce lancement ; `nil` si rien n'a été copié.
    let dossierPrive: URL?
    /// Chemin d'origine → chemin de sa copie dans l'instantané (les fichiers copiés seulement). C'est par là que la boîte
    /// trouve le module d'un plugin wasm : la copie dont l'empreinte vient d'être jugée.
    var copies: [String: String] = [:]
}

enum InstantanesPlugins {

    /// Le dossier des instantanés : dans le dossier temporaire PROPRE à la personne (`/var/folders/…/T`, 0700), jamais
    /// dans le dossier du plugin ni dans un dossier partagé.
    static func racineParDefaut() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("atelier-dashboard-plugins", isDirectory: true)
    }

    /// Au-delà, les entrées d'un dossier ne sont plus reflétées : un dossier de plugin n'a pas plusieurs milliers de voisins.
    static let plafondMiroir = 4096

    private enum Mode { case copier, epingler }

    /// Lit chaque fichier en jeu une fois, copie ceux qui se copient, relève l'identité de tous, réécrit `argv`.
    /// Lève avec la phrase du fichier fautif (et ne laisse rien sur le disque).
    static func preparer(identification: [FichierEnJeu], argv: [String], dossier: String,
                         racine: URL) throws(ErreurEmpreinte) -> PreparationLancement {
        var nouvelArgv = argv
        var fichiers: [String: String] = [:]
        var epingles: [EpinglePlugin] = []
        var copies: [String: String] = [:]
        var dossierPrive: URL?
        var dossiersReels: Set<String> = []     // chemins relatifs au dossier du plugin, "" = le dossier lui-même

        func abandonner(_ e: ErreurEmpreinte) -> ErreurEmpreinte {
            if let dossierPrive { nettoyer(dossierPrive) }
            return e
        }

        for f in identification {
            let mode: Mode = estEpingle(f) ? .epingler : .copier
            switch mode {
            case .epingler:
                let lecture: EmpreintesPlugin.LectureFichier
                do { lecture = try EmpreintesPlugin.lire(fichier: f.chemin, plafond: EmpreintesPlugin.plafond(de: f)) } catch { throw abandonner(error) }
                fichiers[f.chemin] = lecture.sha256
                epingles.append(EpinglePlugin(chemin: f.chemin, identite: lecture.identite))
                // Un INTERPRÉTEUR est lancé par son chemin RÉEL (`f.chemin`, celui de l'interpréteur installé), jamais par le chemin
                // que le plugin a écrit : CPython lit les fichiers voisins du chemin ÉCRIT (`pyvenv.cfg`, `<chemin>._pth`), qu'un
                // lien ou une copie du dossier du plugin peut poser (contre-revue de 4c174d4, N1bis). Le chemin qu'on épingle et
                // qu'on lit est celui qu'on lance : plus de lien à suivre entre la lecture et le lancement.
                if f.role == .interpreteur {
                    for e in f.emplacements where e.programme { nouvelArgv[e.index] = f.chemin }
                }
                // Le SCRIPT épinglé d'un interpréteur est réécrit vers son chemin réel : un lien du dossier du plugin ne peut plus
                // le détourner.
                if f.role == .fichier, let reel = LancementIdentifiable.cibleDe(f.chemin) {
                    for e in f.emplacements where !e.programme { nouvelArgv[e.index] = reel }
                }

            case .copier:
                let racinePrivee: URL
                if let existant = dossierPrive {
                    racinePrivee = existant
                } else {
                    do { racinePrivee = try creerDossierPrive(racine: racine, pour: f.chemin) } catch { throw abandonner(error) }
                    dossierPrive = racinePrivee
                }
                // Un fichier copié est TOUJOURS du dossier du plugin (la grammaire refuse le reste) : on le vérifie ici aussi,
                // pour qu'un oubli de la grammaire ne fasse jamais sortir une copie de l'instantané.
                guard let relatif = relatifAuDossier(f.chemin, dossier: dossier) else {
                    throw abandonner(.illisible(f.chemin, "n'est pas dans le dossier du plugin : seuls ses fichiers sont copiés"))
                }
                var morceaux = relatif.split(separator: "/").map(String.init)
                morceaux.removeLast()
                for n in 0...morceaux.count { dossiersReels.insert(morceaux.prefix(n).joined(separator: "/")) }
                let destination = racinePrivee.appendingPathComponent(relatif)
                let estProgramme = f.emplacements.contains { $0.programme }
                let lecture: EmpreintesPlugin.LectureFichier
                let identiteCopie: IdentiteFichier
                do {
                    try creerDossiers(destination.deletingLastPathComponent())
                    // O_EXCL | O_NOFOLLOW : le nom est neuf, jamais un lien posé là avant nous.
                    let fd = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                    guard fd >= 0 else {
                        throw ErreurEmpreinte.illisible(f.chemin, "copie privée impossible : \(String(cString: strerror(errno)))")
                    }
                    defer { close(fd) }
                    lecture = try EmpreintesPlugin.lire(fichier: f.chemin, plafond: EmpreintesPlugin.plafond(de: f), copieVers: fd)
                    // Lecture seule ; le bit d'exécution seulement pour ce que le noyau lancera lui-même.
                    guard fchmod(fd, estProgramme ? 0o500 : 0o400) == 0 else {
                        throw ErreurEmpreinte.illisible(f.chemin, "copie privée impossible : \(String(cString: strerror(errno)))")
                    }
                    var s = stat()
                    guard fstat(fd, &s) == 0 else {
                        throw ErreurEmpreinte.illisible(f.chemin, "copie privée impossible : \(String(cString: strerror(errno)))")
                    }
                    identiteCopie = IdentiteFichier(s)
                } catch let e as ErreurEmpreinte {
                    throw abandonner(e)
                } catch {
                    throw abandonner(.illisible(f.chemin, "copie privée impossible : \(error.localizedDescription)"))
                }
                fichiers[f.chemin] = lecture.sha256
                copies[f.chemin] = destination.path
                epingles.append(EpinglePlugin(chemin: destination.path, identite: identiteCopie))
                for e in f.emplacements { nouvelArgv[e.index] = destination.path }
            }
        }

        // L'interpréteur d'un SHEBANG qui n'est pas écrit sous son chemin réel : le noyau lancerait le chemin écrit dans le script
        // (dont les octets sont l'empreinte, on ne les réécrit pas). On fait ce que le noyau ferait, par le chemin réel :
        // `interpréteur [option] script args…`. Le script (déjà réécrit vers sa copie) est alors un ARGUMENT, plus le programme.
        if let via = identification.first(where: { $0.avantLeScript != nil }), let avant = via.avantLeScript {
            nouvelArgv = [via.chemin] + avant + nouvelArgv
        }

        // Les voisins servent à un PROGRAMME qui lit à côté de lui ; la boîte ne lit que son module.
        if let dossierPrive, identification.contains(where: { $0.role != .module }) {
            refleterLesVoisins(dossiersReels, dossier: dossier, dans: dossierPrive)
        }
        return PreparationLancement(fichiers: fichiers, argv: nouvelArgv, epingles: epingles, dossierPrive: dossierPrive,
                                    copies: copies)
    }

    /// Le chemin de `chemin` RELATIF au dossier du plugin, ou `nil` s'il n'y est pas (ou si le résultat remonterait par un
    /// `..`). Par le texte d'abord (la clé d'empreinte est lexicale, relative au `dossier` qu'on nous donne) ; sinon par
    /// le realpath du DOSSIER qui le contient (`/private/var` écrit pour un dossier donné en `/var`) : le nom du fichier,
    /// lui, reste celui qu'on a écrit (un lien `outil` dans le dossier se copie sous le nom `outil`).
    static func relatifAuDossier(_ chemin: String, dossier: String) -> String? {
        func net(_ relatif: String) -> String? {
            let morceaux = relatif.split(separator: "/", omittingEmptySubsequences: true)
            return morceaux.isEmpty || morceaux.contains("..") ? nil : morceaux.joined(separator: "/")
        }
        if chemin.hasPrefix(dossier + "/") { return net(String(chemin.dropFirst(dossier.count + 1))) }
        guard let racine = LancementIdentifiable.cibleDe(dossier),
              let parent = LancementIdentifiable.cibleDe((chemin as NSString).deletingLastPathComponent),
              parent == racine || parent.hasPrefix(racine + "/") else { return nil }
        return net(String(parent.dropFirst(racine.count)) + "/" + (chemin as NSString).lastPathComponent)
    }

    // MARK: Copier ou épingler

    /// Ce fichier est-il ÉPINGLÉ (lu en place, jamais copié) ? Un interpréteur, ou un fichier que la personne ne peut pas
    /// remplacer. Sinon il est COPIÉ dans l'instantané. UNE règle, pour `preparer` ET pour l'empreinte courante
    /// (`EmpreintesPlugin.calculer`, via `plafond(de:)`) : le plafond de taille en dépend, et deux jugements d'un même
    /// fichier feraient approuver ce que le lancement refuse (contre-revue de 270269e, N3).
    static func estEpingle(_ f: FichierEnJeu) -> Bool {
        // Un module wasm est TOUJOURS copié : la boîte le lit par le chemin de la copie privée, jamais dans le dossier.
        if f.role == .module { return false }
        return f.role == .interpreteur || !modifiableParLUtilisateur(f.chemin)
    }

    /// La personne (ou un programme qui tourne sous son compte) peut-elle remplacer ce fichier ? Oui si le fichier,
    /// ou n'importe quel dossier qui le contient jusqu'à la racine, est modifiable : renommer un dossier parent
    /// suffit à substituer le contenu. Non pour `/bin/echo`, `/usr/bin/true` : épinglés, pas copiés.
    /// Un chemin qui ne mène à rien est « modifiable » : la lecture dira « introuvable ».
    static func modifiableParLUtilisateur(_ chemin: String) -> Bool {
        guard let reel = LancementIdentifiable.cibleDe(chemin) else { return true }
        if access(reel, W_OK) == 0 { return true }
        var dossier = (reel as NSString).deletingLastPathComponent
        while true {
            if access(dossier, W_OK) == 0 { return true }
            if dossier == "/" || dossier.isEmpty { return false }
            dossier = (dossier as NSString).deletingLastPathComponent
        }
    }

    // MARK: Les dossiers

    /// `racine` (0700, à nous) puis `<racine>/<pid>-<uuid>` (0700) : le numéro de processus dit à `balayer` à qui
    /// appartient le dossier.
    private static func creerDossierPrive(racine: URL, pour chemin: String) throws(ErreurEmpreinte) -> URL {
        do {
            try FileManager.default.createDirectory(at: racine, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Une racine qui n'est pas à nous (un lien, le dossier de quelqu'un d'autre) n'est pas un abri : on ne s'en
            // sert pas. Une racine à nous mais ouverte aux autres (un autre umask, un ancien Dashboard) est refermée.
            var s = stat()
            guard lstat(racine.path, &s) == 0, (s.st_mode & S_IFMT) == S_IFDIR, s.st_uid == getuid() else {
                throw ErreurEmpreinte.illisible(chemin, "le dossier des copies privées (\(racine.path)) n'est pas sûr : ce n'est pas un dossier à vous")
            }
            if s.st_mode & 0o077 != 0, chmod(racine.path, 0o700) != 0 {
                throw ErreurEmpreinte.illisible(chemin, "le dossier des copies privées (\(racine.path)) n'est pas sûr : il est ouvert aux autres et ne peut pas être refermé")
            }
            let prive = racine.appendingPathComponent("\(getpid())-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: prive, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            return prive
        } catch let e as ErreurEmpreinte {
            throw e
        } catch {
            throw ErreurEmpreinte.illisible(chemin, "copie privée impossible : \(error.localizedDescription)")
        }
    }

    private static func creerDossiers(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// Dans chaque dossier REEL de l'instantané (ceux qui portent une copie, et leurs parents jusqu'au dossier du
    /// plugin), un lien vers chaque autre entrée du dossier d'origine. Au mieux : un lien qui ne se crée pas fait
    /// seulement perdre un voisin, jamais un octet approuvé (les voisins sont hors empreinte, par règle).
    private static func refleterLesVoisins(_ dossiersReels: Set<String>, dossier: String, dans prive: URL) {
        for relatif in dossiersReels.sorted() {
            let origine = relatif.isEmpty ? dossier : dossier + "/" + relatif
            let copie = relatif.isEmpty ? prive.path : prive.path + "/" + relatif
            guard let noms = try? FileManager.default.contentsOfDirectory(atPath: origine) else { continue }
            for nom in noms.sorted().prefix(plafondMiroir) {
                let lien = copie + "/" + nom
                var s = stat()
                if lstat(lien, &s) == 0 { continue }    // déjà là : une copie, ou un dossier réel de l'instantané
                _ = symlink(origine + "/" + nom, lien)
            }
        }
    }

    // MARK: Fin de vie

    /// Retire un instantané. Un lien reflété est retiré LUI-MÊME : `removeItem` ne suit pas les liens, la cible
    /// (le voisin d'origine) n'est jamais touchée. Les dossiers rendus illisibles par le plugin sont rouverts d'abord.
    static func nettoyer(_ prive: URL) {
        rouvrir(prive.path)
        try? FileManager.default.removeItem(at: prive)
    }

    /// Un plugin qui a créé un dossier en lecture seule dans l'instantané empêcherait de le vider : on rend le droit
    /// d'écrire sur les vrais dossiers (jamais en suivant un lien).
    private static func rouvrir(_ chemin: String) {
        var s = stat()
        guard lstat(chemin, &s) == 0, (s.st_mode & S_IFMT) == S_IFDIR else { return }
        _ = chmod(chemin, 0o700)
        guard let noms = try? FileManager.default.contentsOfDirectory(atPath: chemin) else { return }
        for nom in noms { rouvrir(chemin + "/" + nom) }
    }

    /// Retire les instantanés d'un Dashboard mort (plantage, arrêt brutal) : un dossier `<pid>-<uuid>` dont le
    /// numéro de processus n'existe plus. Un dossier d'un processus vivant, le nôtre compris, n'est jamais touché.
    ///
    /// On ne supprime rien dans un endroit qui n'est pas SÛR (revue du 12/11, constat 11) : la racine doit être un
    /// dossier réel (jamais un lien : `removeItem` irait supprimer dans la cible), à nous (`uid`) et fermé aux autres
    /// (0700, comme `creerDossierPrive` la laisse). Chaque entrée aussi : un dossier réel à nous, jamais un lien ni le
    /// fichier d'un autre. `uid` est une couture d'épreuve (un autre propriétaire ne se fabrique pas sans être root).
    static func balayer(racine: URL, uid: uid_t = getuid()) {
        guard racineSure(racine.path, uid: uid),
              let noms = try? FileManager.default.contentsOfDirectory(atPath: racine.path) else { return }
        for nom in noms {
            guard let tiret = nom.firstIndex(of: "-"), let pid = pid_t(nom[..<tiret]), pid > 1 else { continue }
            if kill(pid, 0) == 0 || errno != ESRCH { continue }
            let entree = racine.appendingPathComponent(nom, isDirectory: true)
            guard entreeRetirable(entree.path, uid: uid) else { continue }
            nettoyer(entree)
        }
    }

    /// La racine des instantanés est un abri : un dossier RÉEL (lstat : un lien ne se suit pas, `removeItem` irait
    /// supprimer dans sa cible), à `uid`, fermé aux autres (0700). Séparée de `balayer` pour que chaque condition se joue
    /// seule : un autre propriétaire ne se fabrique pas sans être root, et le contrôle de l'entrée aurait masqué celui de la racine.
    static func racineSure(_ chemin: String, uid: uid_t) -> Bool {
        var s = stat()
        return lstat(chemin, &s) == 0 && (s.st_mode & S_IFMT) == S_IFDIR && s.st_uid == uid && s.st_mode & 0o077 == 0
    }

    /// Une entrée de la racine n'est retirable que si c'est un dossier RÉEL (jamais un lien) à `uid` : le fichier d'un
    /// autre, posé là sous un nom de processus mort, n'est pas à nous.
    static func entreeRetirable(_ chemin: String, uid: uid_t) -> Bool {
        var e = stat()
        return lstat(chemin, &e) == 0 && (e.st_mode & S_IFMT) == S_IFDIR && e.st_uid == uid
    }
}
