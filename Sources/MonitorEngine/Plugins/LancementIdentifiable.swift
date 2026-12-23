// LancementIdentifiable.swift
//
// « Quel CODE ce lancement fait-il tourner ? » La question que l'approbation doit pouvoir trancher AVANT d'accorder
// quoi que ce soit. Revue Codex du 09/11 (HIGH) : avec `["/usr/bin/python3", "script.py"]`, seul Python était
// empreint ; `script.py`, le vrai code, pouvait changer dans le dossier du plugin sans qu'aucune approbation ne
// soit redemandée (et le dossier du plugin est justement le répertoire de travail du processus).
//
// UNE GRAMMAIRE FERMÉE (revue indépendante du 12/11 de 5841944, HIGH 1 resté ouvert : cinq contournements reproduits).
// Jusque-là, une LISTE DE REFUS d'options (`-m`, `-M`, `-I`, `-e`…) : un jeu sans fin, que chaque relecture gagnait
// (`perl -eCODE` collé, `arch`/`xcrun`/`nohup` qui lancent un interpréteur, un dossier en guise de script, `env`
// sous un autre nom, l'interpréteur d'un shebang). On arrête. Une commande de plugin n'est approuvable que sous
// l'une de ces DEUX formes, et tout le reste est refusé avec une phrase :
//
//  (A) UN EXÉCUTABLE DU DOSSIER DU PLUGIN (Mach-O, ou script à shebang), empreint, suivi d'arguments LIBRES.
//      Son code est lui-même ; ses arguments sont ses arguments, aucun n'est empreint, copié ni réécrit (un mot
//      qui est aussi le nom d'un fichier, `check.sh disk`, reste un mot : revue, constat 6).
//  (B) UN INTERPRÈTE DE LA LISTE FERMÉE, jugé sur son REALPATH (jamais sur le nom écrit : un lien « runner » vers
//      python est python), suivi IMMÉDIATEMENT du script : le premier argument, un fichier ORDINAIRE du dossier du
//      plugin, empreint. AUCUNE option d'interpréteur avant le script, hors une petite liste blanche par famille,
//      inoffensive et sans valeur (`python3 -u`, `-B`…). Puis des arguments libres.
//
// La liste fermée (`Famille.reconnaitre`) : python3, perl, ruby, node, bash, sh, zsh, par leurs chemins RÉELS (système
// et Homebrew), pas par des noms. php, lua, osascript, deno, bun, java, pypy… n'y sont pas : refusés.
//
// Ce qui est refusé, et pourquoi :
//  - un Mach-O ou un script HORS du dossier du plugin qui n'est pas de la liste (`arch`, `xcrun`, `nohup`, `java`,
//    `python3.13t`, `pypy3`, `true`…) : « son code est lui-même » ne vaut que pour un code qu'on empreint ET qu'on
//    copie ; un lanceur système lance ce que ses arguments disent (`arch -arm64 python3 -m foo`) ;
//  - `env`, quel que soit son nom ou son lien (on juge le realpath) : il pose des variables (`PERL5OPT`,
//    `PYTHONSTARTUP`, `NODE_OPTIONS`) qui font charger du code non empreint. L'environnement du fils reste PATH + HOME ;
//  - une option d'interpréteur avant le script (`-c`, `-e`, `-m`, `-M`, `-I`, `-r`, `--`, et toute option collée ou
//    en grappe) : elle peut faire exécuter ou charger du code qu'aucune empreinte ne couvre. Le code en ligne et les
//    modules se lancent donc par un script du dossier ;
//  - un « script » qui est un dossier (`python3 pkg` lancerait `pkg/__main__.py`), un fichier absent, une adresse ;
//  - un script dont le realpath sort du dossier du plugin (même derrière un lien du dossier) : seuls les fichiers du
//    dossier sont empreints ET copiés. Un fichier d'ailleurs est refusé, il n'a plus de cas à part (constat 7) ;
//  - un lien `clang → /usr/bin/python3` : `/usr/bin/python3` est le shim d'Xcode, qui choisit son outil d'après le
//    NOM sous lequel on l'appelle (constaté : ce lien lance clang). Le nom écrit doit être `python3` ;
//  - un Python lancé depuis un ENVIRONNEMENT VIRTUEL (contre-revue de 270269e, N1) : un `pyvenv.cfg` à côté de l'exécutable
//    TEL QU'ON L'A APPELÉ (son dossier, ou celui du dessus), même derrière un lien vers un vrai Python de la liste. CPython lit
//    ce fichier puis exécute les `import` des `*.pth` du venv, MÊME sous -I et -E : du code qu'aucune empreinte ne couvre.
//    Le même refus vaut pour un exécutable natif du dossier (on ne sait pas, d'un binaire, s'il est CPython) et pour un
//    shebang. Les autres familles n'ont AUCUN fichier de démarrage implicite (sonde rejouée par un test) : rien d'autre à refuser ;
//  - un Python dont l'exécutable a, à côté de lui, un `<exécutable>._pth` ou un `pybuilddir.txt` (contre-revue de 4c174d4, N1bis) :
//    CPython 3.15 lit `<chemin écrit>._pth` même sous -I et -E et y prend sa bibliothèque standard. Même refus, même règle
//    (`demarragePythonAutour`), pour la forme (B), le shebang et l'exécutable natif du dossier.
//
// UNE COPIE D'INTERPRÉTEUR EST L'INTERPRÉTEUR (contre-revue de 270269e, N2). Un exécutable natif du dossier dont l'inode (lien en
// dur) ou les octets (même taille puis même sha256) sont ceux d'un interpréteur INSTALLÉ (`Famille.installes()`) est jugé par la
// forme (B), pas par la forme (A) : sinon `{dossier}/python3 -m foo` repassait en « son code est lui-même, arguments libres ».
//
// UN INTERPRÉTEUR SE LANCE PAR SON CHEMIN RÉEL, JAMAIS PAR CELUI QUE LE PLUGIN A ÉCRIT (contre-revue de 4c174d4, N1bis : la cause
// racine). Un Python de la liste lancé par un chemin différent de son realpath lit des fichiers VOISINS de ce chemin-là (`pyvenv.cfg`,
// `<chemin>._pth`) qu'aucune empreinte ne couvre : refuser les noms de fichiers connus est un jeu sans fin, on supprime la cause.
// Pour la forme (B), `FichierEnJeu.chemin` est le chemin réel de l'interpréteur INSTALLÉ (pour une copie ou un lien en dur du dossier,
// celui de l'installé dont c'est la copie : la copie n'est ni lancée ni empreinte), c'est la clé de l'empreinte, ce que l'instantané
// épingle, et `InstantanesPlugins.preparer` y réécrit `argv[0]`. Pour un shebang, le noyau lance le chemin ÉCRIT dans le script, qu'on
// ne peut pas réécrire (les octets du script sont l'empreinte) : si ce chemin n'est pas déjà le chemin réel, le lancement devient
// `[interpréteur réel] [option] script args…` (`FichierEnJeu.avantLeScript`), ce que le noyau aurait fait. Contrepartie dite dans
// `docs/plugins.md` : `sys.executable` d'un script Python est le chemin réel (un plugin qui s'y fie pour relancer Python continue
// de marcher ; un venv, lui, est refusé).
//
// SHEBANG : l'interpréteur d'un script (A) est jugé à son tour, par les mêmes deux formes, et EMPREINT avec le script
// (revue, constat 5 : `#!{dossier}/.venv/bin/python` n'était jamais empreint). Un interpréteur de la liste (`#!/bin/sh`)
// ne prend rien d'autre qu'une option de la liste blanche ; un exécutable natif du dossier ne prend rien. `#!/usr/bin/env
// python3` est REFUSÉ (choix tenu et documenté : `env` cherche dans le PATH, rien ne dit quel interpréteur tournerait ;
// écris le chemin de l'interpréteur). La ligne se lit comme le noyau la lit : `#!`, espaces ou tabulations, l'interpréteur,
// au plus UN argument, jusqu'au premier retour à la ligne dans les 512 premiers octets ; un `#`, un octet nul ou deux
// arguments sont ambigus d'un système à l'autre : refusés.
//
// Les shells et `env` comme programme sont déjà refusés par le manifeste (`ManifestePlugin.shellsRefuses`) ; les tenir ici
// aussi (un shell n'est de la liste que pour un shebang ou un lien) est une seconde ceinture.
//
// Limites assumées, dites dans `docs/plugins.md` :
//  - un exécutable natif DU DOSSIER est son propre code. Une copie EXACTE ou un lien en dur d'un interpréteur installé est
//    jugé comme lui (ci-dessus) ; reste une copie MODIFIÉE, une autre construction du même interpréteur, une tranche d'un
//    binaire universel : d'autres octets, donc un autre code, empreint comme tel sans juger ce qu'il fera de ses arguments.
//    Un binaire de plate-forme Apple copié est de toute façon tué par AMFI ;
//  - les dépendances d'un script Python se posent À CÔTÉ de lui (limite « un `import` voisin » ci-dessous) : un venv n'est pas
//    une manière de les ranger, il est refusé ;
//  - un fichier que le code lit SANS que son chemin soit empreint (un `import` voisin, un fichier de configuration ouvert par
//    le script, un module nommé dans le script, un argument libre) n'est pas couvert. La règle de l'écran d'approbation est :
//    on approuve un programme, son manifeste et les fichiers que celui-ci NOMME, pas tout ce qu'il ira lire ;
//  - un interpréteur hors de la liste (nvm, pyenv, conda, un Python d'un autre éditeur) n'est pas approuvable directement :
//    le plugin l'appelle depuis un script du dossier (forme A), qui est alors son propre code.

import Foundation

/// Un fichier que le lancement fait tourner ou nomme, et OÙ `argv` le nomme (pour que le lancement puisse être réécrit
/// vers une copie : `InstantanesPlugins`).
public struct FichierEnJeu: Equatable, Sendable {
    public enum Role: Equatable, Sendable {
        /// Un interpréteur (de la liste, ou un exécutable du dossier qui sert d'interpréteur à un shebang) : jamais
        /// copié, épinglé ; c'est son script qu'on copie.
        case interpreteur
        /// Tout le reste : un exécutable natif, un script, le script d'un interpréteur.
        case fichier
        /// Le module d'un plugin `wasm` : jamais lancé par le noyau, toujours copié, 16 Mo au plus
        /// (`EmpreintesPlugin.moduleMax`). Il n'a aucun emplacement dans un `argv`.
        case module
    }

    /// Une position de `argv` qui nomme ce fichier : `argv[index] == <le chemin écrit>`. `programme` : c'est le programme
    /// que le noyau lance. L'interpréteur d'un shebang n'a aucun emplacement : il n'est pas dans `argv`.
    public struct Emplacement: Equatable, Sendable {
        public let index: Int
        public let programme: Bool
    }

    /// Chemin ABSOLU, la clé de l'empreinte. Pour un interpréteur de la liste fermée, c'est son chemin RÉEL, celui de
    /// l'interpréteur INSTALLÉ qu'on lancera : jamais le chemin que le plugin a écrit (un lien du dossier, une copie), voir
    /// `LancementIdentifiable` (contre-revue de 4c174d4, N1bis).
    public let chemin: String
    public var role: Role
    public var emplacements: [Emplacement]
    /// Seulement pour l'interpréteur d'un SHEBANG qui ne peut pas être laissé au noyau, parce que le shebang l'écrit sous un
    /// autre chemin que son chemin réel (`#!/opt/homebrew/bin/python3`, un lien du dossier, une copie) : ce que le noyau
    /// aurait placé entre l'interpréteur et le script (au plus une option de la liste blanche). Le lancement devient alors
    /// `[chemin] + avantLeScript + argv`, exactement ce que fait le noyau, mais par le chemin réel de l'interpréteur.
    /// `nil` : le noyau lance le script tel qu'il est (un shebang qui écrit déjà le chemin réel, `#!/bin/sh`).
    public var avantLeScript: [String]? = nil
}

public enum LancementIdentifiable: Sendable {

    /// Les fichiers dont dépend l'identité du code, chemins absolus, dans l'ordre (le programme d'abord), sans
    /// doublon ; ou la phrase qui dit pourquoi ce lancement ne peut pas être approuvé.
    public static func fichiers(argv: [String], dossier: String) -> Result<[String], ErreurEmpreinte> {
        identifier(argv: argv, dossier: dossier).map { $0.map(\.chemin) }
    }

    /// Comme `fichiers`, et dit en plus le RÔLE de chaque fichier et les positions de `argv` qui le nomment : c'est
    /// ce dont l'instantané privé a besoin pour copier ce qui se copie et réécrire le lancement (revue Codex, HIGH
    /// TOCTOU). Un seul code juge un lancement : `fichiers` n'en est qu'une vue.
    public static func identifier(argv: [String], dossier: String) -> Result<[FichierEnJeu], ErreurEmpreinte> {
        identifier(argv: argv, dossier: dossier, installes: Famille.installes)
    }

    /// `installes` : les interpréteurs de la liste réellement installés sur ce Mac, demandés SEULEMENT si un exécutable
    /// natif du dossier est à comparer (une énumération de disque : jamais pour un script ou un interpréteur de la liste).
    /// C'est aussi la COUTURE D'ESSAI : un test y met un « interpréteur installé » qu'il peut lier en dur dans le dossier
    /// (un Homebrew n'est pas sur toutes les machines, et `/bin/sh` est sur un autre volume que le dossier temporaire).
    static func identifier(argv: [String], dossier: String,
                           installes: () -> [Famille.Installe]) -> Result<[FichierEnJeu], ErreurEmpreinte> {
        guard let programme = argv.first else { return refus("Le manifeste ne dit aucun programme à lancer.") }
        guard programme.hasPrefix("/") else {
            return refus("« \(nomDe(programme)) » n'est pas donné par un chemin absolu : rien ne dit quel programme tournerait.")
        }
        let racine = RacineDuPlugin(dossier)
        let args = Array(argv.dropFirst())
        let cle = racine.cle(programme) ?? programme
        let emplacement = FichierEnJeu.Emplacement(index: 0, programme: true)

        // Un programme absent n'est pas jugé ici : l'empreinte dit « introuvable », c'est sa phrase.
        guard let cible = cibleDe(programme) else {
            return .success([FichierEnJeu(chemin: cle, role: .fichier, emplacements: [emplacement])])
        }

        // (B) un interpréteur de la liste fermée, reconnu sur son REALPATH.
        if let reconnu = Famille.reconnaitre(realpath: cible) {
            return jugerInterpreteur(programme: programme, cle: cle, cible: cible, canonique: cible, reconnu: reconnu, args: args, racine: racine)
        }
        if nomDe(cible) == "env" || nomDe(programme) == "env" { return refus(phraseEnv(nomDe(programme))) }

        // (A) un exécutable du dossier du plugin.
        guard racine.contient(reel: cible) else {
            return refus("« \(nomDe(programme)) » n'est pas dans le dossier du plugin et n'est pas un interpréteur de la liste "
                + "fermée (\(Famille.listeEcrite)) : rien ne dit quel code il ferait tourner avec ces arguments. Mets dans le "
                + "dossier du plugin un exécutable ou un script (il est alors son propre code, empreint et copié), ou appelle "
                + "un interpréteur de la liste suivi du script du dossier.")
        }
        let moi = FichierEnJeu(chemin: cle, role: .fichier, emplacements: [emplacement])
        switch Genre(cible: cible) {
        case .natif:
            // Une COPIE (ou un lien en dur) d'un interpréteur de la liste est cet interpréteur : mêmes octets, même `-m`, mêmes
            // options (contre-revue de 270269e, N2 : la copie du python de Homebrew passait par ici, « son code est lui-même »,
            // et `-m foo` revenait). Jugée en forme (B) : script obligatoire, options de la liste blanche seulement. Et ce qui
            // se lance est l'interpréteur INSTALLÉ, jamais la copie (contre-revue de 4c174d4, N1bis : une copie lancée par son
            // chemin lit les fichiers voisins du dossier du plugin, `<copie>._pth`).
            if let installe = interpreteurInstalleIdentique(a: cible, parmi: installes()) {
                return jugerInterpreteur(programme: programme, cle: cle, cible: cible, canonique: installe.chemin,
                                         reconnu: installe.reconnu, args: args, racine: racine)
            }
            if let phrase = demarragePythonAutour([programme, cle, cible], nom: nomDe(programme)) { return refus(phrase) }
            return .success([moi])
        case .nonLisible:
            // `nonLisible` (dossier, droits) : l'empreinte dira pourquoi, c'est sa phrase.
            return .success([moi])
        case .script:
            switch jugerShebang(de: cible, nom: nomDe(programme), racine: racine, installes: installes) {
            case .failure(let e): return .failure(e)
            case .success(let interpreteur): return .success(fusionner([moi], interpreteur))
            }
        case .inconnu:
            return refus("« \(nomDe(programme)) » n'est ni un exécutable natif ni un script à shebang (#!) : le noyau ne saurait pas "
                + "le lancer, et rien ne dit quel code y tournerait. Donne un exécutable natif, un script à shebang, "
                + "ou un interpréteur de la liste et son script.")
        }
    }

    private static func refus(_ phrase: String) -> Result<[FichierEnJeu], ErreurEmpreinte> {
        .failure(.codeNonIdentifiable(phrase))
    }

    /// Ajoute `autres` à `liste` : un fichier déjà là (même chemin) reçoit seulement les positions de plus, et garde son rôle.
    private static func fusionner(_ liste: [FichierEnJeu], _ autres: [FichierEnJeu]) -> [FichierEnJeu] {
        var tous = liste
        for f in autres {
            if let i = tous.firstIndex(where: { $0.chemin == f.chemin }) {
                tous[i].emplacements += f.emplacements
            } else {
                tous.append(f)
            }
        }
        return tous
    }

    private static func phraseEnv(_ nom: String) -> String {
        "« env » (ici « \(nom) ») lance un autre programme et pose des variables d'environnement (PERL5OPT, PYTHONSTARTUP, "
            + "NODE_OPTIONS…) qui font charger du code qu'aucune empreinte ne couvre : refusé, quel que soit son nom ou son lien. "
            + "Le processus reçoit déjà PATH et HOME. Appelle l'interpréteur directement, suivi de son script."
    }

    // MARK: Un environnement virtuel Python (N1)

    /// Le `pyvenv.cfg` que CPython lirait pour un interpréteur lancé par l'un de ces chemins, ou `nil`.
    ///
    /// Un `pyvenv.cfg` à côté de l'exécutable fait de lui un ENVIRONNEMENT VIRTUEL : au démarrage, Python lit ce fichier (`home =`
    /// redirige sa bibliothèque) puis exécute les lignes `import` des `*.pth` du `site-packages` du venv, MÊME sous `-I` et `-E`.
    /// Ce code n'est dans aucune empreinte. Contre-revue de 270269e, N1 : `{dossier}/.venv/bin/python3`, un lien vers le Python de
    /// Homebrew, était reconnu par son REALPATH, donc jugé sans regarder ce qui l'entoure (même chose par `#!{dossier}/.venv/bin/python3`).
    ///
    /// CPython cherche le fichier dans le dossier de l'exécutable TEL QU'ON L'A APPELÉ (jamais son realpath), puis dans le dossier
    /// au-dessus, et pas plus haut. On le cherche donc à côté de chaque écriture du chemin (écrit, clé, realpath), avec `lstat` : un
    /// lien pendant nommé `pyvenv.cfg` compte aussi. Sa seule présence suffit : on ne juge pas ce que CPython en ferait.
    static func pyvenvAutour(_ chemins: [String]) -> String? {
        var vus: Set<String> = []
        for chemin in chemins {
            let dossier = (chemin as NSString).deletingLastPathComponent
            let dessus = (dossier as NSString).deletingLastPathComponent
            for candidat in [dossier, dessus] {
                let cfg = (candidat == "/" ? "" : candidat) + "/pyvenv.cfg"
                guard vus.insert(cfg).inserted else { continue }
                var etat = stat()
                if lstat(cfg, &etat) == 0 { return cfg }
            }
        }
        return nil
    }

    private static func phraseVenv(nom: String, cfg: String) -> String {
        "« \(nom) » est lancé depuis un environnement virtuel Python : un pyvenv.cfg (\(cfg)) est à côté de lui. Au démarrage, Python lit "
            + "ce fichier et exécute les lignes `import` des fichiers .pth du venv (même sous -I et -E) : du code qu'aucune empreinte ne "
            + "couvre. Refusé. Appelle l'interpréteur du système par son chemin réel (`/opt/homebrew/bin/python3`), suivi d'un script du "
            + "dossier du plugin ; les dépendances de ce script se posent à côté de lui."
    }

    // MARK: Les autres fichiers de démarrage de CPython (N1bis)

    /// Le fichier `<exécutable>._pth` que CPython (3.15 constaté sur macOS) lirait pour un interpréteur lancé par l'un de ces chemins,
    /// ou `nil`. Contre-revue de 4c174d4, N1bis : `{dossier}/bin/python3` (un lien vers le Python de Homebrew) et
    /// `{dossier}/bin/python3._pth` à côté de lui : CPython lit ce fichier AU NOM DU CHEMIN QU'ON A ÉCRIT (jamais celui du realpath,
    /// constaté : `python3.15._pth`, `python._pth` et `Python._pth` à côté d'un lien `python3` ne sont pas lus), même sous -I et -E,
    /// y prend sa bibliothèque standard, et en charge donc du code qu'aucune empreinte ne couvre (le témoin du relecteur : un
    /// `encodings/__init__.py` modifié, dans le dossier du plugin). `lstat` : un lien pendant compte.
    static func pthAutour(_ chemins: [String]) -> String? {
        var vus: Set<String> = []
        for chemin in chemins {
            let pth = chemin + "._pth"
            guard vus.insert(pth).inserted else { continue }
            var etat = stat()
            if lstat(pth, &etat) == 0 { return pth }
        }
        return nil
    }

    /// Le `pybuilddir.txt` voisin d'un exécutable : le marqueur d'un CPython compilé dans son arbre de sources, que CPython cherche dans
    /// le dossier de son exécutable pour y prendre sa bibliothèque. Aucun effet constaté sur le Python de Homebrew (sondé : fichier
    /// vide et `Lib/` au-dessus, rien ne change), mais c'est un fichier de démarrage de la même famille que les deux autres : refusé
    /// par prudence, il n'a aucun usage légitime à côté d'un exécutable de plugin. Le dossier de chaque écriture du chemin, `lstat`.
    static func pybuilddirAutour(_ chemins: [String]) -> String? {
        var vus: Set<String> = []
        for chemin in chemins {
            let dossier = (chemin as NSString).deletingLastPathComponent
            let fichier = (dossier == "/" ? "" : dossier) + "/pybuilddir.txt"
            guard vus.insert(fichier).inserted else { continue }
            var etat = stat()
            if lstat(fichier, &etat) == 0 { return fichier }
        }
        return nil
    }

    /// La phrase du refus si un fichier que CPython lit au démarrage (`pyvenv.cfg`, `<exécutable>._pth`, `pybuilddir.txt`) est à côté de
    /// l'exécutable, sous l'une de ses écritures (`chemins` : écrit, clé, realpath) ; `nil` sinon. UNE seule règle pour la forme (B)
    /// de Python, le shebang et l'exécutable natif du dossier : un binaire ne dit pas s'il est CPython, il est refusé comme s'il l'était.
    ///
    /// C'est une DEUXIÈME ceinture pour la forme (B) : le lancement ne passe plus par le chemin écrit (l'interpréteur INSTALLÉ est
    /// lancé par son realpath, `InstantanesPlugins.preparer`), donc ces fichiers ne seraient pas lus. Le refus dit à l'auteur du
    /// plugin pourquoi son montage ne sera jamais approuvé, et tient pour l'exécutable natif du dossier, lancé tel quel.
    static func demarragePythonAutour(_ chemins: [String], nom: String) -> String? {
        if let cfg = pyvenvAutour(chemins) { return phraseVenv(nom: nom, cfg: cfg) }
        if let pth = pthAutour(chemins) {
            return "« \(nom) » a un fichier \((pth as NSString).lastPathComponent) à côté de lui (\(pth)) : au démarrage, Python le lit au nom du "
                + "chemin qu'on a écrit (même sous -I et -E) et y prend sa bibliothèque standard, donc du code qu'aucune empreinte ne couvre. "
                + "Refusé. Appelle l'interpréteur du système par son chemin réel (`/opt/homebrew/bin/python3`), suivi d'un script du dossier."
        }
        if let build = pybuilddirAutour(chemins) {
            return "« \(nom) » a un pybuilddir.txt à côté de lui (\(build)) : c'est le marqueur d'un Python compilé dans son arbre de sources, "
                + "d'où il prend sa bibliothèque : du code qu'aucune empreinte ne couvre. Refusé. Appelle l'interpréteur du système par son "
                + "chemin réel (`/opt/homebrew/bin/python3`), suivi d'un script du dossier."
        }
        return nil
    }

    // MARK: Une copie d'un interpréteur installé (N2)

    /// Si le fichier natif `cible` (du dossier du plugin) est un interpréteur de la liste COPIÉ ou LIÉ EN DUR : l'interpréteur
    /// INSTALLÉ dont il est la copie (son chemin réel et sa famille). Même inode (un lien en dur), ou mêmes octets (taille
    /// d'abord, puis sha256 : on ne lit un fichier que s'il a la taille d'un interpréteur installé). Une copie MODIFIÉE (un octet
    /// change, une autre construction, une tranche d'un binaire universel) est un autre code : elle reste un exécutable du dossier,
    /// son propre code, limite dite dans `docs/plugins.md`. Le chemin rendu est celui qu'on LANCE à la place de la copie.
    static func interpreteurInstalleIdentique(a cible: String, parmi installes: [Famille.Installe]) -> Famille.Installe? {
        var moi = stat()
        guard stat(cible, &moi) == 0, (moi.st_mode & S_IFMT) == S_IFREG else { return nil }
        var monEmpreinte: String?                      // calculée une fois, et seulement si une taille correspond
        for installe in installes {
            var autre = stat()
            guard stat(installe.chemin, &autre) == 0, (autre.st_mode & S_IFMT) == S_IFREG else { continue }
            if autre.st_dev == moi.st_dev, autre.st_ino == moi.st_ino { return installe }
            guard autre.st_size == moi.st_size else { continue }
            if monEmpreinte == nil { monEmpreinte = try? EmpreintesPlugin.sha256(fichier: cible, plafond: EmpreintesPlugin.epingleMax) }
            // Illisible ou trop gros pour être empreint : pas reconnu ici, et l'empreinte (qui le lira aussi) dira pourquoi.
            guard let mienne = monEmpreinte else { return nil }
            if let sienne = try? EmpreintesPlugin.sha256(fichier: installe.chemin, plafond: EmpreintesPlugin.epingleMax),
               sienne == mienne { return installe }
        }
        return nil
    }

    // MARK: (B) un interpréteur de la liste

    /// `canonique` : le chemin RÉEL de l'interpréteur INSTALLÉ qu'on lancera (contre-revue de 4c174d4, N1bis). C'est `cible` quand
    /// le plugin nomme l'interpréteur (par son chemin ou par un lien), et l'interpréteur installé dont c'est la copie quand il
    /// nomme une copie du dossier (N2). Il est la clé de l'empreinte, ce que l'instantané épingle, et ce qui remplace `argv[0]` :
    /// l'interpréteur n'est JAMAIS lancé par le chemin que le plugin a écrit, car CPython lit des fichiers voisins de ce chemin-là
    /// (`pyvenv.cfg`, `<chemin>._pth`) qu'aucune empreinte ne couvre.
    private static func jugerInterpreteur(programme: String, cle: String, cible: String, canonique: String, reconnu: Famille.Reconnu,
                                          args: [String], racine: RacineDuPlugin) -> Result<[FichierEnJeu], ErreurEmpreinte> {
        let nom = nomDe(programme)
        if let exige = reconnu.nomObligatoire, nom != exige {
            return refus("« \(nom) » mène à \(cible), qui choisit l'outil à lancer d'après le nom sous lequel on l'appelle : "
                + "écris-le « \(exige) » (un lien de ce nom suffit).")
        }
        // Un venv n'est pas approuvable, AVANT toute autre règle : ni les options de la liste blanche ni le script ne le sauvent.
        if reconnu.famille == .python, let phrase = demarragePythonAutour([programme, cle, cible], nom: nom) { return refus(phrase) }
        let permises = reconnu.famille.optionsInoffensives
        var i = 0
        while i < args.count, permises.contains(args[i]) { i += 1 }
        guard i < args.count else {
            return refus("« \(nom) » est un interpréteur et le manifeste ne lui donne aucun script : le code qui tournerait "
                + "n'est dans rien d'approuvé. Nomme le script, un fichier du dossier du plugin, juste après l'interpréteur.")
        }
        let a = args[i]
        if a.hasPrefix("-") {
            return refus("« \(nom) \(a) » : une option d'interpréteur avant le script n'est pas approuvable (seules "
                + "\(permises.sorted().joined(separator: ", ")) passent) : elle peut faire exécuter ou charger du code qu'aucune "
                + "empreinte ne couvre (code en ligne, module, chemin de recherche). Le script doit être le premier argument ; "
                + "mets le code en ligne ou le chargement dans un script du dossier.")
        }
        guard let cleScript = racine.cle(a), fichierOrdinaire(cleScript) else {
            return refus("« \(nom) » est un interpréteur et son premier argument « \(a) » n'est pas un fichier ordinaire : aucun "
                + "script ne serait lancé (un dossier comme `pkg` lancerait son `__main__.py`, un fichier absent ou une adresse "
                + "n'est dans rien d'approuvé). Nomme le script, un fichier du dossier du plugin.")
        }
        guard let reelScript = cibleDe(cleScript), racine.contient(reel: reelScript) else {
            return refus("Le script « \(a) » n'est pas dans le dossier du plugin (son chemin réel en sort) : seuls les fichiers du "
                + "dossier sont empreints et copiés. Place le script dans le dossier du plugin.")
        }
        return .success([
            FichierEnJeu(chemin: canonique, role: .interpreteur, emplacements: [.init(index: 0, programme: true)]),
            FichierEnJeu(chemin: cleScript, role: .fichier, emplacements: [.init(index: 1 + i, programme: false)]),
        ])
    }

    // MARK: Le shebang d'un script du dossier

    /// L'interpréteur d'un script à shebang, jugé comme un programme : de la liste (avec au plus une option de la liste
    /// blanche) ou un exécutable natif du dossier (sans argument). Rend le fichier à empreindre (rôle interpréteur : épinglé,
    /// jamais copié, sans emplacement dans `argv`).
    private static func jugerShebang(de script: String, nom: String, racine: RacineDuPlugin,
                                     installes: () -> [Famille.Installe]) -> Result<[FichierEnJeu], ErreurEmpreinte> {
        let i: String, reste: [String]
        switch lireShebang(script) {
        case .malForme(let raison):
            return refus("Le shebang (#!) de « \(nom) » est inutilisable : \(raison). Écris `#!` suivi du chemin absolu de l'interpréteur.")
        case .interpreteur(let chemin, let suite): i = chemin; reste = suite
        }
        guard i.hasPrefix("/") else {
            return refus("Le shebang de « \(nom) » nomme « \(i) » sans chemin absolu : le noyau ne le chercherait pas dans le PATH comme "
                + "un shell. Écris le chemin absolu de l'interpréteur.")
        }
        let cle = racine.cle(i) ?? i
        let interpreteur = FichierEnJeu(chemin: cle, role: .interpreteur, emplacements: [])
        // Un interpréteur absent n'est pas jugé ici : l'empreinte dit « introuvable ».
        guard let cible = cibleDe(i) else { return .success([interpreteur]) }

        if nomDe(cible) == "env" || nomDe(i) == "env" {
            return refus("Le shebang de « \(nom) » passe par « env » : `env` cherche l'interpréteur dans le PATH, rien ne dit lequel "
                + "tournerait, et il pose des variables d'environnement. Écris le chemin absolu de l'interpréteur (`#!/usr/bin/python3`).")
        }
        // De la liste par son realpath, ou une copie / un lien en dur d'un interpréteur de la liste, dans le dossier (N2).
        var reconnuOuCopie = Famille.reconnaitre(realpath: cible)
        var canonique = cible                              // ce qui sera LANCÉ : l'interpréteur installé, jamais le chemin écrit
        if reconnuOuCopie == nil, racine.contient(reel: cible), Genre(cible: cible) == .natif,
           let installe = interpreteurInstalleIdentique(a: cible, parmi: installes()) {
            reconnuOuCopie = installe.reconnu
            canonique = installe.chemin
        }
        if let reconnu = reconnuOuCopie {
            if let exige = reconnu.nomObligatoire, nomDe(i) != exige {
                return refus("L'interpréteur « \(nomDe(i)) » du shebang de « \(nom) » mène à \(cible), qui choisit l'outil à lancer "
                    + "d'après le nom sous lequel on l'appelle : écris-le « \(exige) ».")
            }
            if reconnu.famille == .python, let phrase = demarragePythonAutour([i, cle, cible], nom: nomDe(i)) { return refus(phrase) }
            let permises = reconnu.famille.optionsInoffensives
            if let option = reste.first, !permises.contains(option) {
                return refus("Le shebang de « \(nom) » donne « \(option) » à l'interpréteur : seules \(permises.sorted().joined(separator: ", ")) "
                    + "passent, une autre option peut faire exécuter ou charger du code non empreint.")
            }
            // Un shebang qui écrit LITTÉRALEMENT le chemin réel (`#!/bin/sh`) reste au noyau. Tout autre (un lien,
            // `#!/opt/homebrew/bin/python3`, une copie du dossier, un `..`) est lancé EXPLICITEMENT par le chemin réel de l'interpréteur
            // installé : le noyau, lui, lancerait le chemin écrit, qui lit ses fichiers voisins (N1bis). `avantLeScript` : l'option que
            // le noyau aurait placée entre l'interpréteur et le script.
            return .success([FichierEnJeu(chemin: canonique, role: .interpreteur, emplacements: [],
                                          avantLeScript: canonique == i ? nil : reste)])
        }
        let pasApprouvable = "L'interpréteur « \(nomDe(i)) » du shebang de « \(nom) » n'est ni de la liste fermée (\(Famille.listeEcrite)) "
            + "ni un exécutable natif du dossier du plugin : rien ne dit quel code il ferait tourner."
        guard racine.contient(reel: cible) else { return refus(pasApprouvable) }
        // Un interpréteur du dossier (un venv, un binaire à soi) : son code est lui-même, et il ne prend aucun argument.
        switch Genre(cible: cible) {
        case .natif:
            if let phrase = demarragePythonAutour([i, cle, cible], nom: nomDe(i)) { return refus(phrase) }
            if let option = reste.first {
                return refus("Le shebang de « \(nom) » donne « \(option) » à son interpréteur du dossier : aucun argument n'y est approuvé.")
            }
            return .success([interpreteur])
        case .nonLisible:
            guard fichierOrdinaire(cle) else {
                return refus("L'interpréteur « \(nomDe(i)) » du shebang de « \(nom) » n'est pas un fichier ordinaire.")
            }
            return .success([interpreteur])   // illisible (droits) : l'empreinte dira pourquoi
        case .script:
            return refus("L'interpréteur « \(nomDe(i)) » du shebang de « \(nom) » est lui-même un script : le noyau ne lance pas un script "
                + "comme interpréteur d'un autre. Écris l'interpréteur réel.")
        case .inconnu:
            return refus("L'interpréteur « \(nomDe(i)) » du shebang de « \(nom) » n'est ni un exécutable natif ni un script : "
                + "le noyau ne saurait pas le lancer.")
        }
    }

    enum LigneShebang: Equatable {
        /// L'interpréteur et les arguments qui le suivent (au plus un : deux seraient découpés selon la version du système).
        case interpreteur(chemin: String, reste: [String])
        case malForme(raison: String)
    }

    /// Le noyau lit au plus 512 octets de la première ligne.
    static let tailleShebang = 512

    /// La première ligne de `cible`, lue comme le noyau la lit : `#!`, espaces ou tabulations, l'interpréteur, ses arguments,
    /// jusqu'au premier `\n` dans les 512 premiers octets (sans `\n` le noyau refuse : constaté). Un `#` (le noyau coupe la
    /// ligne à cet endroit : constaté), un octet nul ou plus d'un argument sont ambigus : refusés plutôt que devinés.
    static func lireShebang(_ cible: String) -> LigneShebang {
        let fd = open(cible, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .malForme(raison: "le fichier ne se lit pas") }
        defer { close(fd) }
        var tete = [UInt8](repeating: 0, count: tailleShebang)
        let lus = read(fd, &tete, tailleShebang)
        guard lus >= 2, tete[0] == 0x23, tete[1] == 0x21 else { return .malForme(raison: "le fichier ne commence pas par #!") }
        guard let fin = tete[2..<lus].firstIndex(of: 0x0A) else {
            return .malForme(raison: "aucune fin de ligne dans les \(tailleShebang) premiers octets, le noyau ne le lancerait pas")
        }
        let ligne = Array(tete[2..<fin])
        guard !ligne.contains(0x00), !ligne.contains(0x23) else {
            return .malForme(raison: "la ligne contient un # ou un octet nul : le noyau la coupe là, un autre système non")
        }
        let jetons = ligne.split(whereSeparator: { $0 == 0x20 || $0 == 0x09 }).map { String(decoding: $0, as: UTF8.self) }
        guard let interpreteur = jetons.first else { return .malForme(raison: "aucun interpréteur après #!") }
        guard jetons.count <= 2 else {
            return .malForme(raison: "plusieurs arguments pour l'interpréteur : le noyau les découpe ou non selon la version du système")
        }
        return .interpreteur(chemin: interpreteur, reste: Array(jetons.dropFirst()))
    }

    // MARK: Chemins

    /// Le dossier du plugin, sous ses deux écritures : celle qu'on nous a donnée (la clé des empreintes) et son realpath
    /// (`/var` et `/private/var` : le noyau ouvre le second, et c'est lui qui juge « dans le dossier »).
    private struct RacineDuPlugin {
        let dossier: String
        let reel: String

        init(_ dossier: String) {
            self.dossier = dossier
            self.reel = LancementIdentifiable.cibleDe(dossier) ?? dossier
        }

        /// La clé d'un chemin écrit (absolu, ou relatif au dossier : le répertoire de travail du lancement).
        func cle(_ c: String) -> String? { LancementIdentifiable.chemin(c, dans: dossier) }

        /// `reel` (le realpath d'un fichier) est-il dans le dossier ?
        func contient(reel chemin: String) -> Bool { chemin.hasPrefix(reel == "/" ? "/" : reel + "/") }
    }

    fileprivate static func fichierOrdinaire(_ chemin: String) -> Bool {
        var etat = stat()
        return stat(chemin, &etat) == 0 && (etat.st_mode & S_IFMT) == S_IFREG
    }

    /// La clé d'un chemin : son chemin absolu normalisé. Un `..` est résolu par le NOYAU (`realpath`), pas par
    /// le texte : `lien/../x` n'est pas `x` quand `lien` est un lien vers un autre dossier, et c'est le fichier
    /// que le noyau ouvrira qu'il faut empreinter. `nil` si ce chemin n'existe pas.
    static func chemin(_ c: String, dans dossier: String) -> String? {
        let brut = c.hasPrefix("/") ? c : dossier + "/" + c
        guard brut.split(separator: "/").contains("..") else { return resoudre(c, dans: c.hasPrefix("/") ? "/" : dossier) }
        guard let r = realpath(brut, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }

    /// `dossier/relatif` sans `.` ni `/` en double, PAR LE TEXTE (ni système de fichiers ni lien suivi : la clé
    /// de l'empreinte est un CHEMIN, et `URL.standardizedFileURL` retirerait un `/private` initial). Jamais
    /// appelée avec un `..` : `chemin(_:dans:)` les confie au noyau.
    private static func resoudre(_ relatif: String, dans dossier: String) -> String {
        let morceaux = (dossier + "/" + relatif).split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
        return "/" + morceaux.joined(separator: "/")
    }

    static func nomDe(_ programme: String) -> String { (programme as NSString).lastPathComponent }

    // MARK: Ce que le noyau lancera vraiment

    /// Le fichier que le noyau ouvrira pour `programme` : tous les liens suivis (`realpath`). `nil` si le chemin
    /// n'est pas absolu ou ne mène à rien : un programme absent n'a pas de cible, et l'empreinte le dira.
    static func cibleDe(_ programme: String) -> String? {
        guard programme.hasPrefix("/"), let r = realpath(programme, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }

    /// La nature d'un fichier, lue dans ses PREMIERS OCTETS (jamais dans son nom ni son extension).
    enum Genre: Equatable {
        /// Mach-O (mince ou universel) : un exécutable natif, son code est lui-même.
        case natif
        /// `#!` : un script, son code est lui-même (son interpréteur est celui du shebang, jugé à son tour).
        case script
        /// Un fichier lisible qui n'est ni l'un ni l'autre : le noyau ne saurait pas le lancer.
        case inconnu
        /// Pas un fichier ordinaire lisible (dossier, absent, droits) : l'empreinte dira pourquoi.
        case nonLisible

        /// Les quatre premiers octets d'un Mach-O : `MH_MAGIC[_64]` et `MH_CIGAM[_64]` (les deux ordres d'octets),
        /// `FAT_MAGIC[_64]` et `FAT_CIGAM[_64]` (binaires universels).
        private static let magiquesMachO: [[UInt8]] = [
            [0xFE, 0xED, 0xFA, 0xCE], [0xFE, 0xED, 0xFA, 0xCF], [0xCE, 0xFA, 0xED, 0xFE], [0xCF, 0xFA, 0xED, 0xFE],
            [0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA], [0xCA, 0xFE, 0xBA, 0xBF], [0xBF, 0xBA, 0xFE, 0xCA],
        ]

        init(cible: String) {
            // O_NONBLOCK : un tube nommé comme « programme » ne doit pas bloquer l'examen.
            let fd = open(cible, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { self = .nonLisible; return }
            defer { close(fd) }
            var etat = stat()
            guard fstat(fd, &etat) == 0, (etat.st_mode & S_IFMT) == S_IFREG else { self = .nonLisible; return }
            var tete = [UInt8](repeating: 0, count: 4)
            let lus = read(fd, &tete, 4)
            guard lus >= 2 else { self = .inconnu; return }
            if tete[0] == 0x23, tete[1] == 0x21 { self = .script; return }
            self = (lus == 4 && Self.magiquesMachO.contains(tete)) ? .natif : .inconnu
        }
    }

    // MARK: La liste fermée des interpréteurs

    /// Les familles d'interpréteurs approuvables en forme (B), et leur petite liste blanche d'options : des drapeaux
    /// EXACTS, sans valeur, qui ne chargent ni n'exécutent aucun code (jamais une grappe, jamais une option collée).
    enum Famille: Equatable, Sendable {
        case shell, python, perl, ruby, node

        /// Ce qu'on a reconnu : la famille, et le nom sous lequel il FAUT l'appeler quand l'outil dépend du nom écrit.
        struct Reconnu: Equatable, Sendable {
            let famille: Famille
            let nomObligatoire: String?
        }

        var optionsInoffensives: Set<String> {
            switch self {
            case .shell: ["-e", "-u", "-x", "-f"]
            case .python: ["-u", "-B", "-I", "-E", "-s", "-S"]
            case .perl: ["-w", "-T"]
            case .ruby: ["-w"]
            case .node: ["--no-warnings", "--no-deprecation"]
            }
        }

        static let listeEcrite = "python3, perl, ruby, node, bash, sh, zsh"

        /// La famille d'un REALPATH, ou `nil`. Des chemins réels, jamais des noms : `/usr/bin/python3` et les installations
        /// Homebrew, python.org, Command Line Tools et Xcode de Python ; `/usr/bin/perl`, `/usr/bin/ruby`, `/usr/local/bin/node`
        /// et les `Cellar` Homebrew de node, perl, ruby, bash, zsh ; `/bin/sh`, `/bin/bash`, `/bin/zsh`. Ni nvm, ni pyenv,
        /// ni conda, ni `python3.13t` (thread libre), ni pypy : refusés, un plugin les appelle depuis un script du dossier.
        static func reconnaitre(realpath r: String) -> Reconnu? {
            switch r {
            case "/bin/sh", "/bin/bash", "/bin/zsh": return Reconnu(famille: .shell, nomObligatoire: nil)
            // Le shim d'Xcode (`xcode-select`) lance l'outil que dit son NOM d'appel : `clang → /usr/bin/python3` lance clang.
            case "/usr/bin/python3": return Reconnu(famille: .python, nomObligatoire: "python3")
            case "/usr/bin/perl": return Reconnu(famille: .perl, nomObligatoire: nil)
            case "/usr/bin/ruby": return Reconnu(famille: .ruby, nomObligatoire: nil)
            case "/usr/local/bin/node": return Reconnu(famille: .node, nomObligatoire: nil)
            default: break
            }
            guard r.hasPrefix("/") else { return nil }
            let c = r.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard !c.contains(".."), !c.contains(".") else { return nil }

            if cadrePython(c, apres: ["Library", "Frameworks", "Python.framework"])
                || cadrePython(c, apres: ["Library", "Developer", "CommandLineTools", "Library", "Frameworks", "Python3.framework"])
                || cadrePython(c, apres: ["Applications", "Xcode.app", "Contents", "Developer", "Library", "Frameworks", "Python3.framework"]) {
                return Reconnu(famille: .python, nomObligatoire: nil)
            }
            for prefixe in [["opt", "homebrew", "Cellar"], ["usr", "local", "Cellar"]] where c.starts(with: prefixe) {
                if let f = homebrew(Array(c.dropFirst(prefixe.count))) { return Reconnu(famille: f, nomObligatoire: nil) }
            }
            return nil
        }

        /// Un interpréteur de la liste réellement INSTALLÉ sur ce Mac : son chemin réel et sa famille.
        struct Installe: Equatable, Sendable {
            let chemin: String
            let reconnu: Reconnu
        }

        /// Les interpréteurs de la liste fermée qui existent ICI : les chemins fixes du système, les `Cellar` de Homebrew
        /// (formules de la liste seulement), les trois Python à cadre (python.org, Command Line Tools, Xcode). Sert à reconnaître
        /// une COPIE ou un lien en dur d'un interpréteur dans le dossier d'un plugin (`interpreteurInstalleIdentique`). Chemins
        /// RÉELS, dédoublonnés, fichiers ordinaires ; l'exécutable que lance le lanceur `bin/python3` (`Python.app/Contents/MacOS/Python`,
        /// d'où `-m` marche aussi) y est avec la famille python. Un dossier absent ou illisible ne donne rien : jamais une erreur.
        static func installes() -> [Installe] {
            let fm = FileManager.default
            func contenu(_ dossier: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: dossier)) ?? []).sorted() }
            var candidats: [(chemin: String, famille: Reconnu?)] =
                ["/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/python3", "/usr/bin/perl", "/usr/bin/ruby", "/usr/local/bin/node"].map { ($0, nil) }
            /// `racine/bin/*`, et le lanceur Python d'un cadre (`Resources/Python.app/Contents/MacOS/Python`) si `cadre`.
            func ajouter(_ racine: String, cadre: Bool) {
                for exe in contenu(racine + "/bin") { candidats.append((racine + "/bin/" + exe, nil)) }
                if cadre { candidats.append((racine + "/Resources/Python.app/Contents/MacOS/Python", Reconnu(famille: .python, nomObligatoire: nil))) }
            }
            for prefixe in ["/opt/homebrew", "/usr/local"] {
                for formule in contenu(prefixe + "/Cellar") where
                    ["node", "perl", "ruby", "bash", "zsh"].contains(formule) || formule.hasPrefix("node@") || formule.hasPrefix("python@3.") {
                    for version in contenu("\(prefixe)/Cellar/\(formule)") {
                        let racine = "\(prefixe)/Cellar/\(formule)/\(version)"
                        ajouter(racine, cadre: false)
                        let cadres = racine + "/Frameworks/Python.framework/Versions"
                        for v in contenu(cadres) { ajouter(cadres + "/" + v, cadre: true) }
                    }
                }
            }
            for cadre in ["/Library/Frameworks/Python.framework", "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework",
                          "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework"] {
                for v in contenu(cadre + "/Versions") { ajouter(cadre + "/Versions/" + v, cadre: true) }
            }
            var vus: Set<String> = []
            var installes: [Installe] = []
            for (chemin, famille) in candidats {
                guard let reel = LancementIdentifiable.cibleDe(chemin), LancementIdentifiable.fichierOrdinaire(reel),
                      let reconnu = reconnaitre(realpath: reel) ?? famille, vus.insert(reel).inserted else { continue }
                installes.append(Installe(chemin: reel, reconnu: reconnu))
            }
            return installes
        }

        /// `reste` : ce qui suit `Cellar` : `<formule>/<version>/bin/<exécutable>`, ou, pour Python,
        /// `python@3.N/<version>/Frameworks/Python.framework/Versions/<v>/bin/<exécutable>`.
        private static func homebrew(_ reste: [String]) -> Famille? {
            guard reste.count >= 4, !reste[1].isEmpty else { return nil }
            let formule = reste[0]
            if reste.count == 4, reste[2] == "bin" {
                let exe = reste[3]
                if formule == "node" || chiffres(formule, apres: "node@") { return exe == "node" ? .node : nil }
                if formule == "perl" { return exe == "perl" ? .perl : nil }
                if formule == "ruby" { return exe == "ruby" ? .ruby : nil }
                if formule == "bash" { return exe == "bash" ? .shell : nil }
                if formule == "zsh" { return exe == "zsh" ? .shell : nil }
                if chiffres(formule, apres: "python@3.") { return exePython(exe) ? .python : nil }
                return nil
            }
            if chiffres(formule, apres: "python@3."), cadrePython(Array(reste.dropFirst(2)), apres: ["Frameworks", "Python.framework"]) {
                return .python
            }
            return nil
        }

        /// `c` == `prefixe` + `Versions/<v>/bin/<exécutable Python>`, rien d'autre.
        private static func cadrePython(_ c: [String], apres prefixe: [String]) -> Bool {
            guard c.count == prefixe.count + 4, c.starts(with: prefixe) else { return false }
            let fin = Array(c.dropFirst(prefixe.count))
            return fin[0] == "Versions" && version(fin[1]) && fin[2] == "bin" && exePython(fin[3])
        }

        /// `python3` ou `python3.<N>` : jamais `python3.13t` (thread libre) ni `pypy3`.
        private static func exePython(_ exe: String) -> Bool { exe == "python3" || chiffres(exe, apres: "python3.") }

        /// `3`, `3.12` : des chiffres et des points, pas vide.
        private static func version(_ v: String) -> Bool {
            !v.isEmpty && v.allSatisfy { $0 == "." || ($0.isASCII && $0.isNumber) } && v.first != "."
        }

        /// `s` == `prefixe` suivi d'au moins un chiffre ASCII, rien d'autre.
        private static func chiffres(_ s: String, apres prefixe: String) -> Bool {
            guard s.hasPrefix(prefixe) else { return false }
            let fin = s.dropFirst(prefixe.count)
            return !fin.isEmpty && fin.allSatisfy { $0.isASCII && $0.isNumber }
        }
    }
}
