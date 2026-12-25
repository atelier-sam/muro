// EmpreintesPlugin.swift
//
// Ce que la personne approuve, c'est un MANIFESTE et un PROGRAMME précis : on en enregistre l'empreinte sha256
// à l'approbation, on la recalcule avant chaque lancement, et la moindre différence suspend le plugin.
//
// Quoi empreinter pour un plugin `exec` : les octets du manifeste, ceux du programme (`argv[0]`), et ceux du
// SCRIPT quand le programme est un interpréteur (`/usr/bin/python3 script.py` ferait sinon approuver Python et
// laisserait le script — le vrai code — changer sans que personne ne le voie : revue Codex du 09/11, HIGH), et celui
// de l'interpréteur d'un shebang. Un lancement dont le code ne peut pas être identifié n'est pas approuvable :
// `LancementIdentifiable` tient la grammaire fermée (un exécutable du dossier + arguments libres, ou un interpréteur de
// la liste + son script du dossier ; tout le reste est refusé avec sa phrase). Pour `http` et `file`, le manifeste
// seul (l'adresse ou le chemin y sont écrits).
//
// Limite assumée : un fichier que le programme lit sans que son chemin soit désigné par la grammaire (un `import`
// voisin, un fichier de configuration ouvert par le plugin, un argument libre, même s'il porte le nom d'un fichier)
// n'est pas couvert. Il l'est par la RÈGLE de l'écran d'approbation : on approuve un programme et ses fichiers
// désignés, pas tout ce qu'il ira lire.

import CryptoKit
import Foundation

// MARK: - Les empreintes

public struct EmpreintePlugin: Codable, Equatable, Sendable {
    /// sha256 (hexadécimal) des octets de `plugin.json`.
    public var manifeste: String
    /// Chemin absolu → sha256 du fichier (programme et arguments-fichiers). Vide hors `exec`.
    public var fichiers: [String: String]

    public init(manifeste: String, fichiers: [String: String] = [:]) {
        self.manifeste = manifeste; self.fichiers = fichiers
    }
}

public enum ErreurEmpreinte: Error, Equatable, Sendable {
    case introuvable(String)
    case illisible(String, String)
    /// Le plafond qui a joué est dit avec le fichier : un fichier copié a 64 Mo, un fichier épinglé en a davantage
    /// (`EmpreintesPlugin.epingleMax`), et la phrase doit nommer le bon.
    case tropGros(String, plafondMo: Int)
    case pasUnFichier(String)
    /// Le lancement ne montre pas le code qu'il ferait tourner (interpréteur sans script, module, `env` sans chemin
    /// absolu…) : il n'est pas approuvable. La phrase, déjà entière, dit pourquoi (`LancementIdentifiable`).
    case codeNonIdentifiable(String)

    public var phrase: String {
        switch self {
        case .introuvable(let c): "Le programme « \(Self.nom(c)) » est introuvable (\(c))."
        case .illisible(let c, let r): "« \(Self.nom(c)) » est illisible : \(r) (\(c))."
        case .tropGros(let c, let mo): "« \(Self.nom(c)) » dépasse \(mo) Mo : il n'est pas empreint (\(c))."
        case .pasUnFichier(let c): "« \(Self.nom(c)) » n'est pas un fichier ordinaire (\(c))."
        case .codeNonIdentifiable(let phrase): phrase
        }
    }

    fileprivate static func nom(_ chemin: String) -> String { (chemin as NSString).lastPathComponent }
}

/// Ce qui a changé depuis l'approbation, dit à la personne sur l'écran d'approbation.
public enum ChangementPlugin: Equatable, Sendable {
    case manifeste
    case fichierModifie(String)
    case fichierAjoute(String)
    case fichierRetire(String)
    case fichierIllisible(String, String)
    /// L'empreinte courante n'a pas pu être calculée (programme introuvable) : la phrase dit pourquoi.
    case incalculable(String)
    /// V1.9 : la version du manifeste a monté (ou seule sa construction `+x` a changé) depuis l'approbation. Ne suspend pas
    /// à elle seule (le manifeste empreint, lui, suspend) : elle dit CE qui a changé, avec les deux numéros.
    case versionChangee(de: String, a: String)
    /// V1.9 : la version est PLUS ANCIENNE que celle approuvée. Le registre refuse de l'approuver sans le geste explicite.
    case versionDescend(de: String, a: String)
    /// Rien n'a changé dans le plugin : il déclarait DÉJÀ des lectures (`lectures`) que l'app d'alors ignorait, donc que l'écran
    /// d'approbation n'a jamais montrées (`CapacitesPlugin.formatDesLectures`).
    case lecturesJamaisMontrees

    public var estUneDescente: Bool {
        if case .versionDescend = self { return true }
        return false
    }

    public var phrase: String {
        func nom(_ c: String) -> String { (c as NSString).lastPathComponent }
        switch self {
        case .versionChangee(let de, let a): return L("La version est passée de \(de) à \(a).")
        case .versionDescend(let de, let a):
            return L("Version plus ancienne que celle que tu avais approuvée (\(de) → \(a)). L'approuver demande un geste à part.")
        case .manifeste: return L("Sa description technique a changé.")
        case .fichierModifie(let c): return L("« \(nom(c)) » a changé depuis l'approbation (\(c)).")
        case .fichierAjoute(let c): return L("« \(nom(c)) » est maintenant lu par le plugin (\(c)).")
        case .fichierRetire(let c): return L("« \(nom(c)) » n'est plus lu par le plugin (\(c)).")
        case .fichierIllisible(let c, let r): return L("« \(nom(c)) » ne peut plus être lu : \(r) (\(c)).")
        case .incalculable(let phrase): return phrase
        case .lecturesJamaisMontrees:
            return L("Ce plugin demande des lectures que l'app ne savait pas montrer quand tu l'as approuvé : relis-les.")
        }
    }
}

// MARK: - Calcul

public enum EmpreintesPlugin {
    /// Au-delà, un fichier COPIÉ (un script, un programme du dossier du plugin : il part dans l'instantané privé, octet
    /// pour octet, à chaque lancement) n'est pas empreint, et le plugin n'est pas approuvable : copier 64 Mo avant chaque
    /// lancement coûterait trop pour un gain nul.
    public static let fichierMax = 64 * 1024 * 1024

    /// Le plafond d'un fichier ÉPINGLÉ (lu en place, jamais copié : un interpréteur de la liste ou du dossier, un fichier que
    /// la personne ne peut pas remplacer). Il se hache, il ne se copie pas : le coût est une lecture, pas une écriture.
    /// Contre-revue de 270269e, N3 : `/usr/local/bin/node` (74 Mo, un interpréteur de la liste fermée) était IDENTIFIÉ puis
    /// refusé à l'empreinte par le plafond de la copie ; deux décisions pour un même fichier. 256 Mo : plus du double du plus
    /// gros interpréteur vu (node de nodejs.org, ~110 Mo), pour qu'une version qui grossit passe, et une lecture d'au plus
    /// ~0,2 s à chaque lancement, jamais plus.
    public static let epingleMax = 256 * 1024 * 1024

    /// Le plafond qui vaut pour ce fichier en jeu : UNE règle, celle de l'instantané (`InstantanesPlugins.estEpingle`), pour
    /// l'empreinte COURANTE comme pour la préparation du lancement. Deux plafonds différents pour un même fichier
    /// feraient approuver ce que le lancement refuse, ou l'inverse.
    static func plafond(de f: FichierEnJeu) -> Int {
        if f.role == .module { return moduleMax }
        return InstantanesPlugins.estEpingle(f) ? epingleMax : fichierMax
    }

    /// Le plafond du module d'un plugin `wasm` : celui de la boîte (`dashboard-plugin-hote`, `bornes::MODULE`), pour que la
    /// personne lise le refus à l'approbation plutôt qu'à chaque lecture. Un module de 16 Mo est déjà énorme.
    public static let moduleMax = 16 * 1024 * 1024

    public static func sha256(_ octets: Data) -> String {
        SHA256.hash(data: octets).map { String(format: "%02x", $0) }.joined()
    }

    /// sha256 d'un fichier, lu par blocs. Suit les liens symboliques : c'est le contenu qu'on lancera.
    public static func sha256(fichier chemin: String) throws(ErreurEmpreinte) -> String {
        try lire(fichier: chemin).sha256
    }

    /// Comme `sha256(fichier:)`, sous un plafond qu'on choisit (`plafond(de:)`).
    static func sha256(fichier chemin: String, plafond: Int) throws(ErreurEmpreinte) -> String {
        try lire(fichier: chemin, plafond: plafond).sha256
    }

    /// Ce que `lire` rend : l'empreinte des octets lus, et l'identité du fichier d'où ils viennent.
    struct LectureFichier: Sendable {
        let sha256: String
        let identite: IdentiteFichier
    }

    /// Ouvre le fichier UNE fois et lit TOUT de ce descripteur : l'empreinte et l'identité (`fstat`) décrivent donc
    /// les mêmes octets, jamais deux ouvertures par chemin entre lesquelles un fichier a pu être remplacé (revue
    /// Codex, re-revue, HIGH TOCTOU : l'empreinte était calculée sur un fichier, le lancement partait d'un autre).
    ///
    /// `copieVers` : un descripteur ouvert en écriture qui reçoit, bloc après bloc, les octets MÊMES qui entrent dans
    /// le hachage. C'est ce qui rend l'instantané privé fidèle à l'empreinte (`InstantanesPlugins`) : copier un
    /// fichier puis le hacher à part laisserait entre les deux le même interstice.
    ///
    /// Le fichier est relu en `fstat` à la fin : s'il a changé PENDANT la lecture (taille ou `ctime`), les octets
    /// lus peuvent être un mélange des deux versions, et la lecture est refusée plutôt que d'empreinter un fichier
    /// qui n'a jamais existé.
    ///
    /// `apresChaqueBloc` : COUTURE D'ESSAI, nil en production. Un fichier qui change « pendant » une lecture de
    /// quelques microsecondes ne se fabrique pas à coup sûr depuis un test ; ce rappel, joué entre deux blocs, le
    /// rend déterministe. Sans lui, retirer le contrôle d'identité de la fin de lecture ne ferait rougir aucun test.
    static func lire(fichier chemin: String, plafond: Int = fichierMax, copieVers destination: Int32? = nil,
                     apresChaqueBloc: (() -> Void)? = nil) throws(ErreurEmpreinte) -> LectureFichier {
        let plafondMo = plafond / (1024 * 1024)
        // O_NONBLOCK : un tube nommé ne doit pas bloquer l'ouverture (il sera refusé plus bas, pas un fichier ordinaire).
        let fd = open(chemin, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT || errno == ENOTDIR { throw ErreurEmpreinte.introuvable(chemin) }
            throw ErreurEmpreinte.illisible(chemin, String(cString: strerror(errno)))
        }
        defer { close(fd) }
        var avant = stat()
        guard fstat(fd, &avant) == 0 else { throw ErreurEmpreinte.illisible(chemin, String(cString: strerror(errno))) }
        guard (avant.st_mode & S_IFMT) == S_IFREG else { throw ErreurEmpreinte.pasUnFichier(chemin) }
        guard avant.st_size <= plafond else { throw ErreurEmpreinte.tropGros(chemin, plafondMo: plafondMo) }
        var h = SHA256()
        var lus = 0
        var tampon = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let n = tampon.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                throw ErreurEmpreinte.illisible(chemin, String(cString: strerror(errno)))
            }
            if n == 0 { break }
            lus += n
            // Un fichier qui grossit pendant la lecture ne passe pas le plafond par la fenêtre.
            guard lus <= plafond else { throw ErreurEmpreinte.tropGros(chemin, plafondMo: plafondMo) }
            tampon.withUnsafeBytes { h.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
            if let destination {
                var ecrits = 0
                while ecrits < n {
                    let w = tampon.withUnsafeBytes { write(destination, $0.baseAddress! + ecrits, n - ecrits) }
                    if w < 0 {
                        if errno == EINTR { continue }
                        throw ErreurEmpreinte.illisible(chemin, "copie privée impossible : \(String(cString: strerror(errno)))")
                    }
                    ecrits += w
                }
            }
            apresChaqueBloc?()
        }
        var apres = stat()
        guard fstat(fd, &apres) == 0, IdentiteFichier(apres) == IdentiteFichier(avant), lus == Int(avant.st_size) else {
            throw ErreurEmpreinte.illisible(chemin, "le fichier a changé pendant sa lecture")
        }
        return LectureFichier(sha256: h.finalize().map { String(format: "%02x", $0) }.joined(), identite: IdentiteFichier(avant))
    }

    /// Les fichiers qu'un transport `exec` met en jeu, chemins absolus : le programme (qui DOIT exister), le script
    /// d'un interpréteur, l'interpréteur d'un shebang (`LancementIdentifiable`). Lève si le code que le lancement
    /// ferait tourner ne peut pas être identifié. `argv` est déjà résolu (`{dossier}` remplacé).
    public static func fichiersEnJeu(_ transport: TransportPlugin, dossier: String) throws(ErreurEmpreinte) -> [String] {
        try identifier(transport, dossier: dossier).map(\.chemin)
    }

    /// Les mêmes fichiers avec leur RÔLE (interpréteur épinglé, ou fichier copié) : c'est le rôle qui décide du plafond.
    private static func identifier(_ transport: TransportPlugin, dossier: String) throws(ErreurEmpreinte) -> [FichierEnJeu] {
        // Le module d'un plugin wasm : son seul fichier en jeu, toujours copié dans l'instantané (`.module`). Son nom a
        // été jugé par le contrat (aucun `/`, aucun point initial) : il ne peut désigner qu'un fichier du dossier.
        if case .wasm(let module, _) = transport {
            let base = dossier.hasSuffix("/") ? String(dossier.dropLast()) : dossier
            return [FichierEnJeu(chemin: base + "/" + module, role: .module, emplacements: [])]
        }
        guard case .exec(let argv) = transport else { return [] }
        switch LancementIdentifiable.identifier(argv: argv, dossier: dossier) {
        case .success(let fichiers): return fichiers
        case .failure(let e): throw e
        }
    }

    /// L'empreinte COURANTE d'un plugin : manifeste + fichiers en jeu. Lève si le programme est introuvable ou
    /// illisible, ou si son code n'est pas identifiable : un plugin dont on ne peut pas empreindre le code n'est
    /// ni approuvable ni lançable. Chaque fichier est lu sous le plafond que l'instantané lui applique (`plafond(de:)`).
    public static func calculer(octetsManifeste: Data, transportResolu: TransportPlugin,
                                dossier: String) throws(ErreurEmpreinte) -> EmpreintePlugin {
        var fichiers: [String: String] = [:]
        for f in try identifier(transportResolu, dossier: dossier) {
            fichiers[f.chemin] = try sha256(fichier: f.chemin, plafond: plafond(de: f))
        }
        return EmpreintePlugin(manifeste: sha256(octetsManifeste), fichiers: fichiers)
    }

    /// Ce qui diffère entre l'empreinte approuvée et la courante, dans un ordre stable.
    public static func changements(approuvee: EmpreintePlugin, courante: EmpreintePlugin) -> [ChangementPlugin] {
        var liste: [ChangementPlugin] = []
        if approuvee.manifeste != courante.manifeste { liste.append(.manifeste) }
        for chemin in Set(approuvee.fichiers.keys).union(courante.fichiers.keys).sorted() {
            switch (approuvee.fichiers[chemin], courante.fichiers[chemin]) {
            case let (a?, c?) where a != c: liste.append(.fichierModifie(chemin))
            case (nil, _?): liste.append(.fichierAjoute(chemin))
            case (_?, nil): liste.append(.fichierRetire(chemin))
            default: break
            }
        }
        return liste
    }
}
