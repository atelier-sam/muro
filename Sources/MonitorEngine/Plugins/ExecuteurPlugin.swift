// ExecuteurPlugin.swift
//
// L'entrée UNIQUE pour lancer un plugin `exec` : deux lancements simultanés au plus pour tout le Dashboard
// (un plugin lent ne doit pas affamer les autres, ni cent plugins saturer le Mac au même instant).
//
// ⚠ L'ORDRE est la règle (revue Codex du 09/11, HIGH 2) : le jeton d'abord, l'approbation ENSUITE. Un contrôle
// fait avant l'attente ne vaut rien pour ce qui part après : pendant que le plugin faisait la queue, la personne a pu
// le désactiver, le refuser, ou son programme a pu être remplacé. `ApprobationsPlugins.autoriser` (empreintes
// recalculées) est donc appelé quand le jeton est EN MAIN, juste avant `posix_spawn`, et la preuve qu'il fabrique
// (`LancementAutorise`) ne sort jamais de ce fichier. Une attente est annulable : annulée, elle quitte la file et ne
// lance rien.
//
// Cette preuve porte aussi l'INSTANTANÉ PRIVÉ des fichiers vérifiés (revue Codex, re-revue, HIGH TOCTOU : les octets
// vérifiés sont les octets lancés, voir `InstantanePlugin.swift`) : elle est nettoyée ici, dès que le lancement est fini.

import Foundation

/// Un sémaphore à jetons, équitable (premier arrivé, premier servi), pour borner les lancements simultanés.
public actor LimiteurExecutions {
    public nonisolated let maximum: Int
    private var enCours = 0
    private var prochainNumero: UInt64 = 0
    private var attente: [(numero: UInt64, suite: CheckedContinuation<Bool, Never>)] = []
    /// Le plus grand nombre de lancements vus en même temps (preuve, pour les tests).
    public private(set) var recordSimultanes = 0

    public init(maximum: Int) { self.maximum = max(1, maximum) }

    /// Attend un jeton. `true` : il est à l'appelant, qui DOIT le `relacher`. `false` : la tâche a été annulée
    /// (avant ou pendant l'attente), aucun jeton n'est tenu et l'appelant a quitté la file.
    public func acquerir() async -> Bool {
        if Task.isCancelled { return false }
        if enCours < maximum {
            enCours += 1
            recordSimultanes = max(recordSimultanes, enCours)
            return true
        }
        let numero = prochainNumero
        prochainNumero += 1
        let obtenu = await withTaskCancellationHandler {
            await withCheckedContinuation { (suite: CheckedContinuation<Bool, Never>) in
                attente.append((numero, suite))
            }
        } onCancel: {
            // Ce handler peut tourner avant que la file ait reçu cette attente : la tâche ci-dessous ne passe
            // qu'APRÈS que `acquerir` a rendu l'acteur en se suspendant, donc après l'ajout.
            Task { await self.quitter(numero) }
        }
        // Un jeton passé tel quel par `relacher` : `enCours` n'a pas bougé.
        if obtenu { recordSimultanes = max(recordSimultanes, enCours) }
        return obtenu
    }

    public func relacher() {
        if attente.isEmpty { enCours -= 1 } else { attente.removeFirst().suite.resume(returning: true) }
    }

    /// L'attente `numero` est annulée : elle sort de la file. Sans effet si elle a déjà reçu son jeton (l'appelant
    /// le rendra lui-même).
    private func quitter(_ numero: UInt64) {
        guard let i = attente.firstIndex(where: { $0.numero == numero }) else { return }
        attente.remove(at: i).suite.resume(returning: false)
    }

    /// Pour les tests : les jetons tenus et les attentes en file.
    public var instantane: (tenus: Int, enFile: Int) { (enCours, attente.count) }
}

public enum ExecuteurPlugin {
    /// Deux au plus, pour tous les plugins (PLAN §5).
    public static let simultanesMax = 2
    public static let limiteurCommun = LimiteurExecutions(maximum: simultanesMax)

    /// Le résultat d'un lancement qui n'a pas eu lieu parce que la tâche a été annulée.
    private static let annule = ResultatProcessusPlugin(fin: .annule, stdout: Data(), stderr: Data(), stderrTronque: false,
                                                        duree: 0, pid: nil)

    /// LE chemin pour lancer un plugin approuvé : attend un jeton, PUIS recalcule l'approbation et les empreintes
    /// (`autoriser`), PUIS lance, PUIS rend le jeton. Un refus est rendu sans rien lancer. Annulable : annulée dans la
    /// file, la tâche en sort sans lancer ; annulée en cours de route, elle tue le groupe du plugin.
    /// `entree` : la configuration de l'exemplaire (V1 §1.1), ce que le plugin lira sur son entrée standard ; `nil`
    /// pour un plugin de schéma 1 (/dev/null). Elle n'est ajoutée qu'APRÈS l'autorisation : le refus ne dépend pas d'elle.
    public static func executer(_ plugin: PluginDecouvert, approbations: ApprobationsPlugins, home: String,
                                delai: TimeInterval = ParametresProcessusPlugin.delaiParDefaut,
                                limiteur: LimiteurExecutions = limiteurCommun,
                                entree: Data? = nil) async -> Result<ResultatProcessusPlugin, RefusLancement> {
        guard await limiteur.acquerir() else { return .success(annule) }
        let sortie: Result<ResultatProcessusPlugin, RefusLancement>
        if Task.isCancelled {
            sortie = .success(annule)
        } else {
            switch approbations.autoriser(plugin, home: home, delai: delai) {
            case .failure(let refus): sortie = .failure(refus)
            case .success(let autorisation):
                var parametres = autorisation.parametres
                parametres.entree = entree
                sortie = .success(await lancer(parametres))
                // Le lancement est fini (ou annulé, ou refusé au spawn) : l'instantané privé n'a plus de raison d'être.
                autorisation.nettoyer()
            }
        }
        await limiteur.relacher()
        return sortie
    }

    /// Pour les tests qui lancent un faux plugin sans passer par une approbation. Interne : hors de ce module, aucune
    /// voie ne contourne `autoriser`.
    static func executer(parametres: ParametresProcessusPlugin,
                         limiteur: LimiteurExecutions = limiteurCommun) async -> ResultatProcessusPlugin {
        guard await limiteur.acquerir() else { return annule }
        let resultat = Task.isCancelled ? annule : await lancer(parametres)
        await limiteur.relacher()
        return resultat
    }

    /// Le jeton est en main. Hors du pool coopératif : `ProcessusPlugin.lancer` bloque son fil jusqu'à la fin.
    ///
    /// Un fil À LUI, jamais `DispatchQueue.global()` : ce travail tient son fil pendant TOUTE la vie du plugin (jusqu'à
    /// `delai + grace + 1 s`). Sur la file globale, partagée par toute l'app, il y affamait les autres blocs, et il n'y
    /// démarrait lui-même qu'à son tour : mesuré le 26/11 dans la suite complète, un plugin ne démarrait qu'à +2 397 ms
    /// quand d'autres appels bloquants tenaient la file (cf `ProcessusBorne`, `EcheancesSansFileGlobaleTests`).
    ///
    /// BORNE du nombre de fils : un par plugin VIVANT, jamais un par appel. `lancer` n'est atteint qu'avec un jeton de
    /// `limiteur` en main (`acquerir`, rendu APRÈS la fin du lancement) : au plus `limiteur.maximum` fils en même temps
    /// (`simultanesMax` = 2 pour `limiteurCommun`), et chaque fil meurt avec son plugin. Une attente en file, annulée ou
    /// non, ne crée aucun fil.
    private static func lancer(_ parametres: ParametresProcessusPlugin) async -> ResultatProcessusPlugin {
        let annulation = AnnulationPlugin()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { suite in
                let fil = Thread {
                    suite.resume(returning: ProcessusPlugin.lancer(parametres, annulation: annulation))
                }
                fil.name = "plugin.exec"
                fil.qualityOfService = .utility
                fil.start()
            }
        } onCancel: {
            annulation.annuler()
        }
    }
}
