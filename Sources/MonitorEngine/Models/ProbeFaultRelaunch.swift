// ProbeFaultRelaunch.swift
//
// Relance automatique BORNÉE quand le Mac ne peut plus ouvrir de connexion réseau.
//
// POURQUOI : le 04/11/2026, après ~41 h de vie, le processus ne pouvait plus ouvrir aucun flux
// (ENOMEM). Rien dans le processus ne répare cela : seule une relance rend des flux. Le mur disait
// pourtant « tout est en panne » pendant des heures. Désormais il le dit juste (défaut de sonde),
// ET l'app se relance d'elle-même — mais jamais en boucle :
//
//   • 3 cycles de suite où TOUTES les sondes à session réseau sont en défaut (`Backend.doitSeRelancer`),
//   • et pas de sortie par ce chemin depuis plus de 6 h (l'horodatage vit dans un fichier à nous :
//     `state.json` appartient au watchdog, jamais écrit d'ici),
//   • et le réglage n'est pas coupé, et la relance par launchd n'est pas en pause.
//
// La relance elle-même est faite par `dashboard-relaunch.sh` (launchd, toutes les 30 s) : l'app ne
// fait que sortir proprement. Si la pause de ce script est posée (`~/.atelier-dashboard-nowatch`,
// utilisée en dev), sortir tuerait l'app pour de bon : on ne sort donc pas.
//
// Désactiver (défaut : actif) :
//   defaults write '<identifiant-du-paquet>' watchdog.probe_fault.auto_relaunch -bool false

import Foundation

enum ProbeFaultRelaunch {

    /// Clé UserDefaults du réglage. Absente = actif. (Le schéma de config est hors de ce chantier :
    /// un réglage de défense du processus n'a pas besoin de transiter par services.yaml.)
    static let cleReglage = "watchdog.probe_fault.auto_relaunch"

    static func actif(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: cleReglage) as? Bool ?? true
    }

    static let dossier: URL = IdentiteProduit.courante.dossierEtat

    /// Dernière sortie PROVOQUÉE PAR CE CHEMIN (epoch en secondes, texte brut).
    static let fichierHorodatage: URL = dossier.appending(path: "probe-fault-relaunch.ts")

    /// Pause volontaire de la relance par launchd (cf `Scripts/dashboard-relaunch.sh`).
    static let sentinellePause: URL = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".atelier-dashboard-nowatch")

    /// Instant de la dernière sortie, nil si jamais ou illisible.
    ///
    /// Illisible = absent : un fichier abîmé ne doit pas interdire la relance pour toujours, et
    /// l'écriture d'un horodatage VALIDE précède chaque sortie, donc la boucle reste impossible.
    static func derniereSortie(fichier: URL = fichierHorodatage) -> Date? {
        guard let brut = try? String(contentsOf: fichier, encoding: .utf8),
              let epoch = Double(brut.trimmingCharacters(in: .whitespacesAndNewlines)),
              epoch.isFinite, epoch > 0
        else { return nil }
        return Date(timeIntervalSince1970: epoch)
    }

    /// Écrit l'horodatage (atomiquement). false = non écrit : l'appelant NE sort PAS, car sans
    /// horodatage le garde-fou des 6 h ne tiendrait plus au démarrage suivant (boucle possible).
    @discardableResult
    static func ecrireSortie(_ date: Date, fichier: URL = fichierHorodatage) -> Bool {
        do {
            try FileManager.default.createDirectory(at: fichier.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try String(date.timeIntervalSince1970).write(to: fichier, atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }

    /// La relance est-elle PERMISE ici ? (réglage actif ET launchd pas en pause.) Pure.
    static func permise(reglageActif: Bool, pauseLaunchd: Bool) -> Bool {
        reglageActif && !pauseLaunchd
    }

    /// Pourquoi l'app se relancera, ou ne se relancera PAS, si le défaut dure. Écrit tel quel dans
    /// `services.json` (`system.probe_fault_relaunch`) : le mur affiche cette raison, il ne la DÉDUIT
    /// jamais (il ne voit ni le réglage, ni la sentinelle launchd, ni l'horodatage de la dernière sortie).
    /// Les valeurs brutes sont un CONTRAT avec le mur : épinglées des deux côtés par des littéraux.
    enum Raison: String, Sendable, Equatable, CaseIterable {
        /// La relance partira si le défaut continue : réglage actif, pas de pause, dernière sortie > 6 h.
        case prevue
        /// Le réglage `watchdog.probe_fault.auto_relaunch` est coupé.
        case coupee
        /// La relance par launchd est en pause (`~/.atelier-dashboard-nowatch`) : sortir tuerait l'app.
        case enPause = "en_pause"
        /// Une relance par ce chemin a eu lieu il y a moins de 6 h (ou l'horodatage est dans le futur).
        case tropRecente = "trop_recente"
        /// Le défaut n'est pas TOTAL (des sondes à session réseau mesurent encore) : il n'arme pas la relance.
        case partielle
    }
}
