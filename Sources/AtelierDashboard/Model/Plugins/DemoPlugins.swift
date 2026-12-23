import Foundation
import MonitorEngine

// MARK: - Le mode démo des plugins : FICTIF de bout en bout
//
// `--demo-plugins` (ou `ATELIER_PLUGINS_DEMO=1`) monte, dans un dossier jetable du processus, de VRAIS plugins
// au format du contrat (un `plugin.json`, un registre d'approbations, des fichiers de données) dont tout le
// contenu est inventé : les cinq composants, un plugin muet, un plugin à approuver, un plugin modifié depuis
// son approbation, et un plugin lancé pour de bon (un script du dossier du plugin, qui fait écrire sa réponse par
// `/bin/date` : la grammaire fermée des lancements n'approuve plus un binaire système tel quel). Le modèle les découvre, les juge
// et les lit par le MÊME chemin que les vrais : seul le dossier change. Ni les plugins de la personne, ni son
// registre ne sont lus ni écrits ; les captures et les essais à l'écran n'exposent donc jamais rien d'elle.

enum DemoPlugins {

    static func demandee() -> Bool {
        CommandLine.arguments.contains("--demo-plugins") || ProcessInfo.processInfo.environment["ATELIER_PLUGINS_DEMO"] == "1"
    }

    /// Un dossier par processus : deux démos en même temps ne se marchent pas dessus.
    static func racineDuProcessus() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("AtelierDashboard-demo-plugins-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }

    // MARK: Le catalogue fictif

    enum Fiche: String, CaseIterable {
        case horloge = "horloge-atelier"
        case commandes = "commandes-fictives"
        case disque = "disque-fictif"
        case sauvegarde = "sauvegarde-fictive"
        case livraisons = "livraisons-fictives"
        case motDuJour = "mot-du-jour"
        case muet = "compteur-muet"
        case aApprouver = "nouvelle-sonde"
        case modifie = "sonde-modifiee"
    }

    /// Installe le jeu fictif dans `racine` et rend le dossier des plugins et le fichier du registre.
    @discardableResult
    static func installer(dans racine: URL, maintenant: Date = Date()) throws -> (plugins: URL, registre: URL) {
        let fm = FileManager.default
        let plugins = racine.appendingPathComponent("plugins", isDirectory: true)
        let registre = racine.appendingPathComponent("plugins-approbations.json")
        try? fm.removeItem(at: racine)
        try fm.createDirectory(at: plugins, withIntermediateDirectories: true)
        for fiche in Fiche.allCases {
            let dossier = plugins.appendingPathComponent(fiche.rawValue, isDirectory: true)
            try fm.createDirectory(at: dossier, withIntermediateDirectories: true)
            try ecrire(manifeste(fiche), vers: dossier.appendingPathComponent("plugin.json"))
            if fiche == .horloge { try ecrireScriptHorloge(dans: dossier) }
        }
        try rafraichirDonnees(plugins: plugins, maintenant: maintenant)

        // Approuve ceux qui doivent l'être : sur l'empreinte de leur manifeste d'AUJOURD'HUI…
        let approbations = ApprobationsPlugins(url: registre)
        let decouverts = DecouvertePlugins.decouvrir(dans: plugins)
        for fiche in Fiche.allCases where fiche != .aApprouver {
            guard let d = decouverts.first(where: { $0.id == fiche.rawValue }),
                  let empreinte = approbations.etat(de: d).empreinte else { continue }
            try approbations.approuver(id: fiche.rawValue, empreinte: empreinte, leEpoch: Int(maintenant.timeIntervalSince1970) - 3600,
                                       version: d.manifeste?.version, capacites: d.manifeste.map(CapacitesPlugin.init(manifeste:)))
        }
        // …puis modifie le manifeste de `sonde-modifiee` : il revient à l'écran d'approbation, avec ce qui a changé.
        var m = manifeste(.modifie)
        m["version"] = "2.0.0"
        m["relecture_s"] = 30
        try ecrire(m, vers: plugins.appendingPathComponent("\(Fiche.modifie.rawValue)/plugin.json"))
        return (plugins, registre)
    }

    /// Réécrit les fichiers de données avec l'heure d'AUJOURD'HUI, sauf celui du plugin muet (c'est tout son
    /// sens : un programme qui a cessé d'écrire).
    static func rafraichirDonnees(plugins: URL, maintenant: Date) throws {
        let epoch = Int(maintenant.timeIntervalSince1970)
        for fiche in Fiche.allCases {
            guard let donnees = reponse(fiche, epoch: fiche == .muet ? epoch - 25 * 60 : epoch) else { continue }
            try ecrire(donnees, vers: plugins.appendingPathComponent("\(fiche.rawValue)/etat.json"))
        }
    }

    @MainActor
    static func modele(maintenant: Date = Date()) -> ModelePlugins {
        let racine = racineDuProcessus()
        guard let chemins = try? installer(dans: racine, maintenant: maintenant) else {
            return ModelePlugins(dossier: racine.appendingPathComponent("plugins"), registre: racine.appendingPathComponent("r.json"))
        }
        let m = ModelePlugins(dossier: chemins.plugins, registre: chemins.registre)
        // Les données fictives se renouvellent comme celles d'un vrai programme qui écrit.
        m.entretien = { try? rafraichirDonnees(plugins: chemins.plugins, maintenant: Date()) }
        return m
    }

    // MARK: Manifestes et réponses

    /// Le programme de l'horloge : un script du dossier du plugin (forme A de la grammaire des lancements : un exécutable
    /// du dossier, empreint, son interpréteur de shebang `/bin/sh` aussi). `date` formate lui-même la réponse JSON
    /// (`%s` = l'epoch). Les guillemets du JSON sont échappés dans une chaîne à guillemets doubles : le libellé a une apostrophe.
    static let scriptHorloge = #"""
    #!/bin/sh
    exec /bin/date "+{\"schema\":1,\"generated_at_epoch\":%s,\"status\":\"ok\",\"donnees\":{\"valeur\":\"%H:%M\",\"libelle\":\"Heure de l'atelier\",\"detail\":\"Écrit par /bin/date\"}}"
    """#

    private static func ecrireScriptHorloge(dans dossier: URL) throws {
        let script = dossier.appendingPathComponent("horloge.sh")
        try (scriptHorloge + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    private static func ecrire(_ objet: [String: Any], vers url: URL) throws {
        try JSONSerialization.data(withJSONObject: objet, options: [.sortedKeys, .prettyPrinted]).write(to: url, options: .atomic)
    }

    static func manifeste(_ f: Fiche) -> [String: Any] {
        func base(_ nom: String, _ composant: String, formes: [String],
                  transport: [String: Any]? = nil, actions: [[String: Any]] = []) -> [String: Any] {
            ["schema": 1, "id": f.rawValue, "nom": nom, "version": "1.0.0", "composant": composant, "formes": formes,
             "transport": transport ?? ["type": "file", "chemin": "{dossier}/etat.json"], "relecture_s": 60,
             "actions_autorisees": actions]
        }
        switch f {
        case .horloge:
            // Un VRAI programme, lancé sans shell : le script du dossier (`scriptHorloge`), dont `date` écrit la réponse JSON.
            return base("Horloge", "stat", formes: ["small", "medium", "wide"],
                        transport: ["type": "exec", "argv": ["{dossier}/horloge.sh"]])
        case .commandes:
            return base("Commandes", "stat", formes: ["small", "medium", "wide", "tall"],
                        actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr"]]])
        case .disque:
            return base("Disque", "gauge", formes: ["small", "medium", "wide", "tall"])
        case .sauvegarde:
            return base("Sauvegarde", "status", formes: ["small", "medium", "wide"])
        case .livraisons:
            return base("Livraisons du jour", "list", formes: ["medium", "tall", "large"],
                        actions: [["type": "url", "schemas": ["https"], "hotes": ["exemple.fr"]],
                                  ["type": "app", "ids": ["com.apple.Notes"]]])
        case .motDuJour:
            return base("Mot de l'atelier", "text", formes: ["medium", "wide", "tall"])
        case .muet:
            return base("Compteur de passage", "stat", formes: ["small", "medium"])
        case .aApprouver:
            return base("Nouvelle sonde", "status", formes: ["small", "medium"],
                        actions: [["type": "url", "schemas": ["https"], "hotes": ["sonde.exemple.fr"]]])
        case .modifie:
            return base("Sonde d'humidité", "gauge", formes: ["small", "medium"])
        }
    }

    static func reponse(_ f: Fiche, epoch: Int) -> [String: Any]? {
        func r(_ statut: String, _ donnees: [String: Any], actions: [[String: Any]] = []) -> [String: Any] {
            ["schema": 1, "generated_at_epoch": epoch, "status": statut, "donnees": donnees, "actions": actions]
        }
        switch f {
        case .horloge: return nil   // le script du dossier fait répondre /bin/date lui-même
        case .commandes:
            return r("ok", ["valeur": "12", "libelle": "À préparer", "detail": "3 partent aujourd'hui", "tendance": "hausse"],
                     actions: [["type": "url", "label": "Ouvrir le suivi", "url": "https://exemple.fr/suivi"]])
        case .disque:
            return r("warn", ["valeur": 73, "min": 0, "max": 100, "unite": "%", "libelle": "Volume des projets", "texte": "270 Go libres"])
        case .sauvegarde:
            return r("ok", ["titre": "Terminée", "message": "À 02:10, 48 Go copiés"])
        case .livraisons:
            return r("ok", ["titre": "Aujourd'hui", "lignes": [
                ["texte": "Colis de l'atelier nord", "valeur": "09:30", "statut": "ok"],
                ["texte": "Palette de cartons", "valeur": "11:00", "statut": "ok"],
                ["texte": "Écrans de rechange", "valeur": "14:15", "statut": "warn"],
                ["texte": "Retour fournisseur", "valeur": "retard", "statut": "fail"],
                ["texte": "Courrier recommandé", "valeur": "16:40", "statut": "unknown"],
            ]], actions: [
                ["type": "url", "label": "Suivi des colis", "url": "https://exemple.fr/colis"],
                ["type": "app", "label": "Notes", "id": "com.apple.Notes"],
                // Hors du manifeste : refusée, et dite comme telle dans les Réglages (jamais ouverte).
                ["type": "url", "label": "Hors liste", "url": "https://hors-liste.example.org/x"],
            ])
        case .motDuJour:
            return r("ok", ["titre": "À ne pas oublier",
                                            "texte": "Penser à vérifier le stock de nappes avant vendredi. La livraison du fournisseur est annoncée entre 9 h et 11 h ; prévoir de la place sur l'étagère du fond."])
        case .muet:
            return r("ok", ["valeur": "148", "libelle": "Passages", "detail": "depuis ce matin"])
        case .aApprouver:
            return r("ok", ["titre": "Sonde en attente", "message": "Rien n'est lu avant ton accord"])
        case .modifie:
            return r("ok", ["valeur": 41, "min": 0, "max": 100, "unite": "%", "libelle": "Humidité"])
        }
    }
}
