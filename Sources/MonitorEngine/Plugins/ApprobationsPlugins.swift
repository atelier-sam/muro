// ApprobationsPlugins.swift
//
// Le registre des décisions de la personne sur les plugins : approuvé (avec les empreintes de ce qui a été
// approuvé), refusé, actif ou non. Trois règles tenues ICI et nulle part ailleurs :
//
//  1. Un plugin jamais approuvé n'est JAMAIS lancé, pas même pour un essai : `LancementAutorise` ne se fabrique
//     que dans `autoriser`, après un recalcul des empreintes et un verdict `.approuve`, et `autoriser` n'est
//     appelé que par `ExecuteurPlugin.executer`, UNE FOIS LE JETON DU LIMITEUR EN MAIN (un contrôle fait avant la
//     file d'attente ne vaut rien pour ce qui part après : revue Codex du 09/11). Ni l'un ni l'autre n'est visible
//     hors du module : il n'existe pas de chemin « lancer quand même ».
//  2. Un changement du manifeste OU de l'un des fichiers empreints suspend le plugin : l'écran d'approbation
//     revient, avec la liste de ce qui a changé. Aucune approbation n'est « mise à jour en silence » ; seul le FORMAT dans
//     lequel elle note les capacités d'un plugin inchangé se relève (`releverLeFormat`).
//  3. Un registre illisible ne vaut jamais approbation : il est mis de côté (`.illisible`) et tout redemande.
//  4. (V1.9) L'approbation lie (id, version, SHA-256). La version est NOTÉE, jamais ce qui autorise : seule l'empreinte
//     suspend. Une version plus ancienne que celle approuvée ne s'approuve que par un geste explicite
//     (`accepterDescente`), refusé ICI par `ErreurApprobation.versionDescend`. Cf `PolitiqueVersionPlugin`.
//
// Le fichier du registre n'est pas signé : un programme qui tourne avec les droits de la personne peut l'écrire.
// Il protège d'un plugin qui CHANGE (mise à jour, dépôt compromis) et d'un lancement par accident, pas d'un
// logiciel malveillant déjà installé — qui peut tout faire sans passer par ici.

import Foundation
import os

// MARK: - L'enregistrement

public struct EnregistrementPlugin: Codable, Equatable, Sendable {
    public enum Decision: String, Codable, Sendable { case approuve, refuse }

    public var decision: Decision
    /// Approuvé : tout ce qui a été empreint. Refusé : le manifeste seul (un manifeste modifié redemande).
    public var empreinte: EmpreintePlugin
    /// Secondes depuis 1970 (pas de `Date` : le format JSON de `Date` varie selon l'encodeur).
    public var leEpoch: Int
    /// L'interrupteur par plugin, indépendant de l'approbation.
    public var actif: Bool
    /// D7 (09/11) : la personne a-t-elle PERMIS à ce plugin de passer devant le reste du mur quand il répond
    /// `fail` ? Éteint par défaut, et c'est le seul moyen : ni le manifeste ni la réponse ne le demandent. Le
    /// plugin ne choisit jamais sa place (le mur est rangé par la personne) ; ce droit est le seul pouvoir de
    /// déplacement qu'on peut lui donner, et il se donne à l'écran d'approbation, en connaissance de cause.
    public var alerteEchec: Bool
    /// V1.9 (D-V5) : la VERSION du plugin quand la personne l'a approuvé (SemVer, telle que `plugin.json` l'écrit). L'approbation
    /// lie (id, version, SHA-256) ; l'empreinte reste ce qui autorise ou suspend, la version dit CE QUI a changé et permet
    /// de refuser une descente. `nil` : une approbation écrite avant la V1.9, ou par un appelant qui ne la connaît pas : elle
    /// n'est jamais devinée, ni inscrite après coup.
    public var version: String?
    /// V1.9 (D-V5) : ce que le plugin pouvait faire quand la personne l'a approuvé (`CapacitesPlugin.elements`). Sert au futur
    /// catalogue (V5) à dire « mise à jour à capacités égales ». `nil` : non noté.
    public var capacites: [String]?
    /// V5 : le format de `capacites` (`CapacitesPlugin.formatCourant` à l'écriture). Absent du fichier = 1 (une approbation
    /// d'avant la V5, qui ne notait ni points, ni connecteurs, ni connexions). Relevé en silence dans UN cas : le plugin est
    /// inchangé à l'octet depuis l'accord, et seuls les corps de ses commandes manquaient à la liste
    /// (`ApprobationsPlugins.releverLeFormat`).
    public var formatCapacites: Int
    /// Qui publiait ce plugin, et les textes qu'il demandait de saisir, à l'accord. `nil` : il ne venait pas de la bibliothèque.
    public var publication: PublicationApprouvee?

    public init(decision: Decision, empreinte: EmpreintePlugin, leEpoch: Int, actif: Bool = true,
                alerteEchec: Bool = false, version: String? = nil, capacites: [String]? = nil,
                formatCapacites: Int = CapacitesPlugin.formatCourant, publication: PublicationApprouvee? = nil) {
        self.publication = publication
        self.decision = decision; self.empreinte = empreinte; self.leEpoch = leEpoch; self.actif = actif
        self.alerteEchec = alerteEchec; self.version = version; self.capacites = capacites
        self.formatCapacites = formatCapacites
    }

    // Un registre écrit avant D7 n'a pas ce champ : absent = éteint (jamais un droit donné par omission). Avant la V1.9,
    // ni la version ni les capacités : absentes = non notées (jamais inventées).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Cles.self)
        decision = try c.decode(Decision.self, forKey: .decision)
        empreinte = try c.decode(EmpreintePlugin.self, forKey: .empreinte)
        leEpoch = try c.decode(Int.self, forKey: .leEpoch)
        actif = try c.decode(Bool.self, forKey: .actif)
        alerteEchec = try c.decodeIfPresent(Bool.self, forKey: .alerteEchec) ?? false
        version = try c.decodeIfPresent(String.self, forKey: .version)
        capacites = try c.decodeIfPresent([String].self, forKey: .capacites)
        formatCapacites = try c.decodeIfPresent(Int.self, forKey: .formatCapacites) ?? 1
        // Écrite dans un autre format, elle vaut « non notée » : la mise à jour suivante se relit en entier. La refuser rendrait tout
        // le registre illisible, et chaque plugin redemanderait.
        publication = try? c.decodeIfPresent(PublicationApprouvee.self, forKey: .publication)
    }

    private enum Cles: String, CodingKey { case decision, empreinte, leEpoch, actif, alerteEchec, version, capacites, formatCapacites, publication }
}

// MARK: - Le verdict

public enum EtatApprobation: Equatable, Sendable {
    /// Jamais vu, ou refusé avec un autre manifeste : l'écran d'approbation s'ouvre.
    case nonApprouve
    /// Approuvé, empreintes identiques, interrupteur allumé : lançable.
    case approuve
    /// Approuvé, empreintes identiques, interrupteur coupé.
    case desactive
    /// Approuvé jadis, mais quelque chose a changé : l'écran d'approbation revient, avec ces changements.
    case suspendu([ChangementPlugin])
    /// Refusé, manifeste inchangé : ignoré sans bruit.
    case refuse
    /// La bibliothèque a retiré cette version : arrêté, jamais approuvable, avec la raison (`RetraitsInstalles.swift`).
    case retire(ArretPlugin)

    public var lancable: Bool { self == .approuve }
}

public enum EvaluationApprobation: Sendable {
    /// Pur. `courante` : l'empreinte recalculée à l'instant ; `nil` si elle est incalculable (programme
    /// introuvable) — alors un plugin approuvé est suspendu pour cette raison, un autre reste non approuvé.
    /// `version` : la version du manifeste d'aujourd'hui (V1.9). Elle ne décide de RIEN : seule l'empreinte suspend ou
    /// autorise. Elle sert à dire, parmi les changements d'un plugin suspendu, que la version a monté ou DESCENDU (la phrase
    /// nomme les deux numéros), et rend la descente reconnaissable pour l'écran d'approbation.
    /// `arret` : le retrait noté pour ce plugin. Il passe avant tout accord, sauf si la version a changé depuis (elle redemande
    /// alors un accord par son empreinte) ou si la personne avait déjà refusé le plugin.
    ///
    /// `lecturesDeclarees` : le manifeste d'aujourd'hui porte-t-il des `lectures` ? Un accord donné par une app qui ignorait ce
    /// champ ne vaut pas pour elles, même à empreinte identique : la personne ne les a jamais vues.
    public static func evaluer(_ enregistrement: EnregistrementPlugin?, courante: EmpreintePlugin?,
                               incalculable: ErreurEmpreinte? = nil, version: String? = nil,
                               lecturesDeclarees: Bool = false, arret: ArretPlugin? = nil) -> EtatApprobation {
        let etat = sansRetrait(enregistrement, courante: courante, incalculable: incalculable, version: version,
                               lecturesDeclarees: lecturesDeclarees)
        if let arret, arret.version == version, etat != .refuse { return .retire(arret) }
        return etat
    }

    private static func sansRetrait(_ enregistrement: EnregistrementPlugin?, courante: EmpreintePlugin?,
                                    incalculable: ErreurEmpreinte?, version: String?,
                                    lecturesDeclarees: Bool) -> EtatApprobation {
        guard let e = enregistrement else { return .nonApprouve }
        switch e.decision {
        case .refuse:
            // Refusé ne vaut que pour CE manifeste ; il change, on redemande.
            return courante?.manifeste == e.empreinte.manifeste ? .refuse : .nonApprouve
        case .approuve:
            guard let courante else {
                let raison = incalculable?.phrase ?? "L'empreinte du plugin est incalculable."
                return .suspendu([.incalculable(raison)])
            }
            var diff = EmpreintesPlugin.changements(approuvee: e.empreinte, courante: courante)
            if !diff.isEmpty {
                // La version d'abord : c'est ce que la personne lit en premier (« de 1.0.0 à 1.1.0 »), le détail suit.
                if let notee = e.version, let v = version, notee != v {
                    switch PolitiqueVersionPlugin.sens(approuvee: notee, courante: v) {
                    case .descend: diff.insert(.versionDescend(de: notee, a: v), at: 0)
                    case .monte, .identique: diff.insert(.versionChangee(de: notee, a: v), at: 0)
                    case .inconnu: break
                    }
                }
                return .suspendu(diff)
            }
            if lecturesDeclarees, e.formatCapacites < CapacitesPlugin.formatDesLectures { return .suspendu([.lecturesJamaisMontrees]) }
            return e.actif ? .approuve : .desactive
        }
    }
}

// MARK: - Le droit de lancer

/// La preuve qu'un lancement a été autorisé. Interne au module : seul `ApprobationsPlugins.autoriser` en fabrique,
/// après avoir recalculé les empreintes, et seul `ExecuteurPlugin` la consomme, jeton en main.
///
/// Elle PORTE l'instantané privé dont les octets ont été vérifiés (`InstantanesPlugins`) : `parametres.argv` désigne
/// cette copie. Celui qui la consomme la `nettoie` quand le lancement est fini ; le `deinit` est le filet.
final class LancementAutorise: @unchecked Sendable {
    let id: String
    let parametres: ParametresProcessusPlugin
    private let dossierPrive: URL?
    private let nettoye = OSAllocatedUnfairLock(initialState: false)

    fileprivate init(id: String, parametres: ParametresProcessusPlugin, dossierPrive: URL?) {
        self.id = id; self.parametres = parametres; self.dossierPrive = dossierPrive
    }

    /// Retire l'instantané privé (une fois ; sans effet s'il n'y en a pas). Sans danger si appelée deux fois.
    func nettoyer() {
        guard let dossierPrive, nettoye.withLock({ d in defer { d = true }; return !d }) else { return }
        InstantanesPlugins.nettoyer(dossierPrive)
    }

    deinit { nettoyer() }
}

/// La preuve qu'un module `wasm` peut être rendu : la COPIE privée dont l'empreinte vient d'être jugée, et ce sha256, que la
/// boîte revérifie sur les octets qu'elle compile. Seul `ApprobationsPlugins.autoriserModule` en fabrique ; le lecteur la
/// `nettoie` quand le rendu est fini, le `deinit` est le filet.
final class ModuleAutorise: @unchecked Sendable {
    let id: String
    /// Le chemin de la copie privée (jamais le fichier du dossier de l'auteur).
    let module: String
    let sha256: String
    /// Le manifeste RELU par le verdict (ses `hotes` et ses `entetes` jugent les lectures du rendu), jamais celui de la
    /// découverte.
    let manifeste: ManifestePlugin
    private let dossierPrive: URL?
    private let nettoye = OSAllocatedUnfairLock(initialState: false)

    fileprivate init(id: String, module: String, sha256: String, manifeste: ManifestePlugin, dossierPrive: URL?) {
        self.id = id; self.module = module; self.sha256 = sha256; self.manifeste = manifeste
        self.dossierPrive = dossierPrive
    }

    /// Retire l'instantané privé (une fois). Sans danger si appelée deux fois.
    func nettoyer() {
        guard let dossierPrive, nettoye.withLock({ d in defer { d = true }; return !d }) else { return }
        InstantanesPlugins.nettoyer(dossierPrive)
    }

    deinit { nettoyer() }
}

public enum RefusLancement: Error, Equatable, Sendable {
    case etat(EtatApprobation)
    case empreinte(ErreurEmpreinte)
    case transportNonExec
    case transportNonWasm

    public var phrase: String {
        switch self {
        case .etat(.nonApprouve): "Ce plugin n'a pas été approuvé."
        case .etat(.desactive): "Ce plugin est désactivé."
        case .etat(.refuse): "Ce plugin a été refusé."
        case .etat(.suspendu(let c)): "Ce plugin est suspendu : \(c.map(\.phrase).joined(separator: " "))"
        case .etat(.retire(let a)): a.phrase
        case .etat(.approuve): "Lancement autorisé."
        case .empreinte(let e): e.phrase
        case .transportNonExec: "Ce plugin ne se lance pas comme un programme (transport http, file ou wasm)."
        case .transportNonWasm: "Ce plugin n'est pas un module WebAssembly : il ne se rend pas dans la boîte."
        }
    }
}

// MARK: - Le registre

public final class ApprobationsPlugins: @unchecked Sendable {
    struct Fichier: Codable {
        var version = 1
        var plugins: [String: EnregistrementPlugin] = [:]
        /// Les plugins arrêtés par la bibliothèque, à part des décisions de la personne : « Oublier » n'efface pas un retrait.
        /// Optionnel : un registre d'avant les retraits n'a pas ce champ, et reste lisible.
        var retraits: [String: ArretPlugin]?
        /// Les empreintes de modules retirées, présentes ici ou non : un module donné plus tard, hors ligne, s'arrête aussi.
        var modulesRetires: ModulesRetires?
    }

    private let url: URL
    /// Où `autoriser` pose les instantanés privés des lancements (`InstantanesPlugins`).
    private let racineInstantanes: URL
    private let verrou = NSLock()
    /// COUTURE D'ESSAI, nil en production : jouée dans `autoriser` entre le premier verdict (par chemin) et la copie
    /// privée. C'est l'interstice que le second verdict (celui des octets COPIÉS) ferme ; un test y remplace un
    /// fichier pour prouver que ce second verdict juge, et pas seulement le premier. Sans elle, remplacer le second
    /// verdict par le premier ne ferait rougir aucun test.
    var apresLePremierVerdict: (() -> Void)?
    private var contenu = Fichier()
    /// Non nil si le registre existait mais n'a pas pu être lu : mis de côté, tout redemande.
    public private(set) var erreurLecture: String?

    public convenience init(url: URL) {
        self.init(url: url, racineInstantanes: InstantanesPlugins.racineParDefaut())
    }

    /// `racineInstantanes` : le dossier des copies privées des lancements. Un Dashboard qui s'est arrêté net en a laissé :
    /// l'ouverture du registre retire celles dont le processus n'existe plus.
    init(url: URL, racineInstantanes: URL) {
        self.url = url
        self.racineInstantanes = racineInstantanes
        InstantanesPlugins.balayer(racine: racineInstantanes)
        guard let data = try? Data(contentsOf: url) else { return }   // absent : registre vide
        do {
            let f = try JSONDecoder().decode(Fichier.self, from: data)
            guard f.version == 1 else { throw CocoaError(.coderReadCorrupt) }
            contenu = f
        } catch {
            erreurLecture = "Le registre des approbations est illisible : toutes les approbations sont redemandées."
            let ecarte = url.appendingPathExtension("illisible")
            try? FileManager.default.removeItem(at: ecarte)
            try? FileManager.default.moveItem(at: url, to: ecarte)
        }
    }

    public func enregistrement(_ id: String) -> EnregistrementPlugin? {
        verrou.withLock { contenu.plugins[id] }
    }

    public func tous() -> [String: EnregistrementPlugin] { verrou.withLock { contenu.plugins } }

    /// Les plugins arrêtés par un retrait de la bibliothèque.
    public func arrets() -> [String: ArretPlugin] { verrou.withLock { contenu.retraits ?? [:] } }

    /// Les empreintes de modules que la bibliothèque a retirées.
    public func modulesRetires() -> ModulesRetires? { verrou.withLock { contenu.modulesRetires } }

    /// Le verdict sur ce plugin, avec tout ce que le registre en sait. Un module retiré l'est sous n'importe quel nom ; un programme
    /// `exec` n'est jamais un module.
    private func juger(_ id: String, courante: EmpreintePlugin?, incalculable: ErreurEmpreinte? = nil,
                       manifeste: ManifestePlugin) -> EtatApprobation {
        let (accord, note, retires) = verrou.withLock { (contenu.plugins[id], contenu.retraits?[id], contenu.modulesRetires) }
        var arret = note?.version == manifeste.version ? note : nil
        if arret == nil, let courante, case .wasm = manifeste.transport { arret = retires?.arret(courante, version: manifeste.version) }
        return EvaluationApprobation.evaluer(accord, courante: courante, incalculable: incalculable, version: manifeste.version,
                                            lecturesDeclarees: !manifeste.lectures.isEmpty, arret: arret)
    }

    /// L'état d'un plugin découvert, empreintes recalculées à l'instant.
    public func etat(de plugin: PluginDecouvert) -> (etat: EtatApprobation, empreinte: EmpreintePlugin?, probleme: ErreurEmpreinte?) {
        guard case .valide(let manifeste, let octets) = plugin.lecture else { return (.nonApprouve, nil, nil) }
        do {
            let courante = try EmpreintesPlugin.calculer(
                octetsManifeste: octets, transportResolu: manifeste.transportResolu(dossier: plugin.dossier.path),
                dossier: plugin.dossier.path)
            return (juger(plugin.id, courante: courante, manifeste: manifeste), courante, nil)
        } catch {
            return (juger(plugin.id, courante: nil, incalculable: error, manifeste: manifeste), nil, error)
        }
    }

    /// Le droit de lancer un plugin `exec`, ou le refus. Recalcule les empreintes MAINTENANT : c'est la dernière
    /// vérification avant `posix_spawn` : `ExecuteurPlugin` l'appelle jeton en main, jamais avant la file d'attente.
    ///
    /// Le manifeste est RELU sur le disque ici (revue Codex du 09/11, MED) : `plugin.lecture` garde les octets de la
    /// découverte, et le lancement a pu attendre son jeton longtemps depuis. Juger ces octets-là laissait partir
    /// l'ancienne commande approuvée alors que plugin.json avait déjà changé. Le verdict ET la commande lancée
    /// viennent donc des octets d'ICI, jamais de la découverte : un manifeste modifié, supprimé ou devenu illisible
    /// suspend le lancement (`.manifeste`), sans attendre la prochaine découverte.
    ///
    /// Les OCTETS vérifiés sont les octets lancés (revue Codex, re-revue, HIGH TOCTOU) : un verdict favorable par
    /// chemin ne suffit pas, car entre ce contrôle et le spawn (puis l'ouverture du script par l'interpréteur) le fichier
    /// pouvait être remplacé. Pour un plugin qui passe ce premier contrôle, les fichiers sont donc copiés dans un
    /// instantané privé (`InstantanesPlugins`) et c'est l'empreinte des octets copiés qui juge, une seconde fois et
    /// pour de bon : ce qu'elle approuve est ce que le lancement exécutera, `argv` désignant la copie. Le premier
    /// contrôle sert à ne rien copier pour un plugin refusé, désactivé ou suspendu.
    func autoriser(_ plugin: PluginDecouvert, home: String,
                   delai: TimeInterval = ParametresProcessusPlugin.delaiParDefaut) -> Result<LancementAutorise, RefusLancement> {
        let relu: Relu
        switch premierVerdict(plugin) {
        case .failure(let refus): return .failure(refus)
        case .success(let r): relu = r
        }
        let (plugin, manifeste, octets) = (relu.plugin, relu.manifeste, relu.octets)
        guard case .exec(let argv) = manifeste.transportResolu(dossier: plugin.dossier.path) else {
            return .failure(.transportNonExec)
        }

        apresLePremierVerdict?()
        // Le verdict qui compte : celui des octets de l'instantané.
        let preparation: PreparationLancement
        switch LancementIdentifiable.identifier(argv: argv, dossier: plugin.dossier.path) {
        case .failure(let probleme):
            return .failure(refusIncalculable(plugin.id, probleme))
        case .success(let identification):
            do {
                preparation = try InstantanesPlugins.preparer(identification: identification, argv: argv,
                                                              dossier: plugin.dossier.path, racine: racineInstantanes)
            } catch {
                return .failure(refusIncalculable(plugin.id, error))
            }
        }
        let courante = EmpreintePlugin(manifeste: EmpreintesPlugin.sha256(octets), fichiers: preparation.fichiers)
        let etat = juger(plugin.id, courante: courante, manifeste: manifeste)
        guard etat.lancable else {
            if let d = preparation.dossierPrive { InstantanesPlugins.nettoyer(d) }
            return .failure(.etat(etat))
        }
        let parametres = ParametresProcessusPlugin(
            argv: preparation.argv, dossier: plugin.dossier.path,
            environnement: ProcessusBorne.environnementFixe(home: home), delai: delai,
            epingles: preparation.epingles)
        return .success(LancementAutorise(id: plugin.id, parametres: parametres, dossierPrive: preparation.dossierPrive))
    }

    /// Ce que le premier verdict a relu : le manifeste des octets d'ICI (jamais ceux de la découverte).
    private struct Relu {
        let plugin: PluginDecouvert
        let manifeste: ManifestePlugin
        let octets: Data
    }

    /// Le premier verdict, commun à un lancement `exec` et à un rendu `wasm` : manifeste RELU sur le disque, état jugé par
    /// chemin. Il sert à ne rien copier pour un plugin refusé, désactivé ou suspendu ; le second verdict, celui des octets
    /// COPIÉS, reste à faire par l'appelant.
    private func premierVerdict(_ plugin: PluginDecouvert) -> Result<Relu, RefusLancement> {
        guard case .valide = plugin.lecture else { return .failure(.etat(.nonApprouve)) }
        let plugin = PluginDecouvert(id: plugin.id, dossier: plugin.dossier,
                                     lecture: DecouvertePlugins.lireManifeste(dossier: plugin.dossier, id: plugin.id))
        guard case .valide(let manifeste, let octets) = plugin.lecture else {
            // Approuvé jadis et plus lisible aujourd'hui : « suspendu », comme tout changement du manifeste. Jamais
            // approuvé : il n'y a rien à suspendre.
            return .failure(.etat(enregistrement(plugin.id)?.decision == .approuve ? .suspendu([.manifeste]) : .nonApprouve))
        }
        let verdict = etat(de: plugin)
        guard verdict.etat.lancable else {
            if let p = verdict.probleme, verdict.etat == .nonApprouve { return .failure(.empreinte(p)) }
            return .failure(.etat(verdict.etat))
        }
        return .success(Relu(plugin: plugin, manifeste: manifeste, octets: octets))
    }

    /// Le droit de rendre un plugin `wasm`, ou le refus : mêmes deux verdicts que `autoriser`. Le module est copié dans
    /// un instantané privé et c'est l'empreinte des octets COPIÉS qui juge ; la boîte reçoit le chemin de cette copie et
    /// son sha256, qu'elle revérifie sur les octets qu'elle compile (un remplacement de la copie entre ce verdict et la
    /// compilation est refusé là-bas). `LecteurPlugin` l'appelle jeton en main, juste avant le rendu.
    func autoriserModule(_ plugin: PluginDecouvert) -> Result<ModuleAutorise, RefusLancement> {
        let relu: Relu
        switch premierVerdict(plugin) {
        case .failure(let refus): return .failure(refus)
        case .success(let r): relu = r
        }
        let dossier = relu.plugin.dossier.path
        guard let original = relu.manifeste.cheminModule(dossier: dossier) else { return .failure(.transportNonWasm) }

        apresLePremierVerdict?()
        let preparation: PreparationLancement
        do {
            preparation = try InstantanesPlugins.preparer(
                identification: [FichierEnJeu(chemin: original, role: .module, emplacements: [])], argv: [],
                dossier: dossier, racine: racineInstantanes)
        } catch {
            return .failure(refusIncalculable(relu.plugin.id, error))
        }
        func abandonner(_ refus: RefusLancement) -> Result<ModuleAutorise, RefusLancement> {
            if let d = preparation.dossierPrive { InstantanesPlugins.nettoyer(d) }
            return .failure(refus)
        }
        let courante = EmpreintePlugin(manifeste: EmpreintesPlugin.sha256(relu.octets), fichiers: preparation.fichiers)
        let etat = juger(relu.plugin.id, courante: courante, manifeste: relu.manifeste)
        guard etat.lancable else { return abandonner(.etat(etat)) }
        guard let copie = preparation.copies[original], let sha256 = preparation.fichiers[original] else {
            return abandonner(.empreinte(.illisible(original, "la copie privée du module manque")))
        }
        return .success(ModuleAutorise(id: relu.plugin.id, module: copie, sha256: sha256, manifeste: relu.manifeste,
                                       dossierPrive: preparation.dossierPrive))
    }

    /// Le refus quand l'empreinte du lancement ne peut pas être calculée : un plugin approuvé est SUSPENDU pour cette
    /// raison, un autre reste non approuvé et la phrase du fichier fautif est rendue telle quelle (même règle que
    /// `etat(de:)`).
    private func refusIncalculable(_ id: String, _ probleme: ErreurEmpreinte) -> RefusLancement {
        let etat = EvaluationApprobation.evaluer(enregistrement(id), courante: nil, incalculable: probleme)
        return etat == .nonApprouve ? .empreinte(probleme) : .etat(etat)
    }

    // MARK: Décisions

    /// Approuve CE qui a été vu. `version` et `capacites` : ceux du manifeste approuvé, notés à côté de l'empreinte (D-V5).
    ///
    /// Une version PLUS ANCIENNE que la dernière approuvée de ce plugin lève `ErreurApprobation.versionDescend` et n'écrit rien,
    /// sauf `accepterDescente` : le geste explicite à part (case de l'écran). La règle vit ICI, pas dans la vue : tout appelant
    /// la subit, et une vue qui oublierait la case ne l'ouvrirait pas. Sans `version` (un appelant qui ne la connaît pas), la
    /// descente ne se juge pas et rien n'est noté.
    ///
    /// Une version retirée par la bibliothèque ne s'approuve pas, par aucun geste (`ErreurApprobation.versionRetiree`).
    public func approuver(id: String, empreinte: EmpreintePlugin, leEpoch: Int, actif: Bool = true,
                          alerteEchec: Bool = false, version: String? = nil, capacites: CapacitesPlugin? = nil,
                          publication: PublicationApprouvee? = nil, accepterDescente: Bool = false) throws {
        try modifier { contenu in
            if let arret = contenu.retraits?[id], version == nil || version == arret.version {
                throw ErreurApprobation.versionRetiree(arret)
            }
            if Self.estUnModule(capacites?.elements), let arret = contenu.modulesRetires?.arret(empreinte, version: version ?? "") {
                throw ErreurApprobation.versionRetiree(arret)
            }
            if let ancien = contenu.plugins[id], ancien.decision == .approuve, !accepterDescente,
               let notee = ancien.version, let nouvelle = version,
               PolitiqueVersionPlugin.sens(approuvee: notee, courante: nouvelle) == .descend {
                throw ErreurApprobation.versionDescend(approuvee: notee, courante: nouvelle)
            }
            contenu.plugins[id] = EnregistrementPlugin(decision: .approuve, empreinte: empreinte, leEpoch: leEpoch,
                                                       actif: actif, alerteEchec: alerteEchec, version: version,
                                                       capacites: capacites?.elements, publication: publication)
        }
    }

    /// Un accord porte-t-il sur un module ? Ses capacités le disent ; sans elles, on le suppose, un retrait ne se rate pas.
    private static func estUnModule(_ capacites: [String]?) -> Bool { capacites?.contains { $0.hasPrefix("boite:") } ?? true }

    /// Relève le format des capacités d'un accord en service, sans rien demander : le plugin est resté, à l'octet près, celui que la
    /// personne a approuvé (`verdict` le dit), seule la façon de NOTER ce qu'il peut faire a changé. Sans cela, la première mise
    /// à jour du catalogue après celle de l'app demanderait de tout relire à tort ; et sans la condition, une mise à jour au
    /// corps changé passerait pour la même. Rien n'est écrit si l'accord a bougé entre-temps : la décision de la personne prime.
    public func releverLeFormat(de plugin: PluginDecouvert, verdict: EtatApprobation) {
        guard verdict == .approuve || verdict == .desactive, let m = plugin.manifeste, let vu = enregistrement(plugin.id),
              let capacites = CapacitesPlugin.releve(vu.capacites, format: vu.formatCapacites, manifeste: m) else { return }
        // Une écriture ratée se retente à la découverte suivante : d'ici là, l'accord vaut toujours, au format d'avant.
        try? modifier { contenu in
            guard contenu.plugins[plugin.id] == vu else { return }
            contenu.plugins[plugin.id]?.capacites = capacites
            contenu.plugins[plugin.id]?.formatCapacites = CapacitesPlugin.formatCourant
        }
    }

    public func refuser(id: String, manifeste: String, leEpoch: Int) throws {
        try modifier {
            $0.plugins[id] = EnregistrementPlugin(decision: .refuse, empreinte: EmpreintePlugin(manifeste: manifeste),
                                                  leEpoch: leEpoch, actif: false)
        }
    }

    public func regler(id: String, actif: Bool) throws {
        try modifier { $0.plugins[id]?.actif = actif }
    }

    /// Donne ou retire le droit de passer devant sur un échec. Sans effet pour un plugin refusé ou inconnu : le
    /// droit n'existe que sur une approbation.
    public func regler(id: String, alerteEchec: Bool) throws {
        try modifier { if $0.plugins[id]?.decision == .approuve { $0.plugins[id]?.alerteEchec = alerteEchec } }
    }

    /// Les plugins dont la personne a permis l'alerte d'échec ET qui sont lançables (approuvés, actifs). C'est
    /// ce que le mur reçoit comme `echecsAutorises` : jamais plus.
    public func echecsAutorises() -> Set<String> {
        verrou.withLock {
            Set(contenu.plugins.compactMap { $0.value.decision == .approuve && $0.value.actif && $0.value.alerteEchec ? $0.key : nil })
        }
    }

    public func oublier(id: String) throws {
        try modifier { $0.plugins[id] = nil }
    }

    /// Note les arrêts demandés par la bibliothèque et lève ceux qu'elle a levés. Une version dont le retrait est levé reste
    /// ÉTEINTE : la personne la rallume. Un disque plein n'empêche pas l'arrêt : il vaut alors jusqu'à la fin du processus.
    public func appliquer(_ c: ChangementsRetraits) throws {
        func poser(_ f: inout Fichier) {
            var retraits = f.retraits ?? [:]
            for id in c.leves {
                // L'accord d'une autre version a été donné depuis l'arrêt : l'éteindre déferait le geste de la personne. Un accord qui
                // ne dit pas sa version peut être celui de la version arrêtée : il s'éteint.
                guard let note = retraits.removeValue(forKey: id), let accord = f.plugins[id],
                      accord.version == nil || accord.version == note.version else { continue }
                f.plugins[id]?.actif = false
            }
            retraits.merge(c.arrets) { _, nouveau in nouveau }
            f.retraits = retraits
            if let neufs = c.modules {
                // Un module libéré reste éteint lui aussi, sous chaque nom où la personne l'avait accepté.
                let liberes = Set((f.modulesRetires?.par ?? [:]).keys).subtracting(neufs.par.keys)
                for (id, accord) in f.plugins
                where Self.estUnModule(accord.capacites) && !liberes.isDisjoint(with: accord.empreinte.fichiers.values) {
                    f.plugins[id]?.actif = false
                }
                f.modulesRetires = neufs
            }
        }
        do { try modifier(poser) } catch {
            verrou.withLock { poser(&contenu) }
            throw error
        }
    }

    private func modifier(_ changement: (inout Fichier) throws -> Void) throws {
        try verrou.withLock {
            var copie = contenu
            try changement(&copie)
            let dossier = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encodeur = JSONEncoder()
            encodeur.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encodeur.encode(copie).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            contenu = copie
        }
    }
}
