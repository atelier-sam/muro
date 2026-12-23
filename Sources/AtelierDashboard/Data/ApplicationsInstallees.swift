// ApplicationsInstallees.swift
//
// Ce que les raccourcis demandent à macOS sur les applications : « où est-elle installée ? » et « quelle
// est son icône ? ». LaunchServices répond en quelques millisecondes, mais une tuile se redessine à chaque
// relevé : les réponses sont gardées (un trou de 30 s au plus entre une désinstallation et le gris de la
// tuile), l'icône, elle, ne change qu'à la mise à jour de l'application.
//
// Lecture seule : rien n'est ouvert ni écrit ici (voir `OuvreurRaccourci`).

import AppKit

@MainActor
final class ApplicationsInstallees {
    static let partage = ApplicationsInstallees()

    /// Où est l'application d'identifiant de paquet donné. Injectable : les tests et les captures
    /// fabriquent des Mac où le gestionnaire de secrets n'est pas installé.
    private let chercher: (String) -> URL?
    private let maintenant: () -> Date
    static let validite: TimeInterval = 30

    private var urls: [String: (url: URL?, lu: Date)] = [:]
    private var icones: [String: NSImage] = [:]

    init(chercher: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
         maintenant: @escaping () -> Date = Date.init) {
        self.chercher = chercher
        self.maintenant = maintenant
    }

    func url(_ bundleID: String) -> URL? {
        let now = maintenant()
        if let connu = urls[bundleID], now.timeIntervalSince(connu.lu) < Self.validite { return connu.url }
        let url = chercher(bundleID)
        urls[bundleID] = (url, now)
        if url == nil { icones[bundleID] = nil }   // désinstallée : plus d'icône à garder
        return url
    }

    func estInstallee(_ bundleID: String) -> Bool { url(bundleID) != nil }

    /// L'icône de l'application, ou `nil` si elle n'est pas installée. Gardée tant que l'application l'est.
    func icone(_ bundleID: String) -> NSImage? {
        guard let url = url(bundleID) else { return nil }
        if let connue = icones[bundleID] { return connue }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        icones[bundleID] = image
        return image
    }

    /// Les applications à proposer dans les Réglages : les `.app` de /Applications et ~/Applications (un
    /// niveau de plus pour /Applications/Utilities), triées par nom. Lu sur demande, jamais en tâche de fond.
    nonisolated static func lister(racines: [URL] = [URL(fileURLWithPath: "/Applications"),
                                         URL(fileURLWithPath: "/System/Applications"),
                                         FileManager.default.homeDirectoryForCurrentUser
                                            .appendingPathComponent("Applications")],
                       lecteurPaquet: ActionRaccourci.LecteurPaquet = ActionRaccourci.lecteurPaquetSysteme)
        -> [ApplicationProposee] {
        let fm = FileManager.default
        var trouvees: [ApplicationProposee] = []
        var vus = Set<String>()
        func parcourir(_ dossier: URL, profondeur: Int) {
            guard let contenu = try? fm.contentsOfDirectory(at: dossier, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles]) else { return }
            for url in contenu {
                if url.pathExtension.lowercased() == "app" {
                    if let id = lecteurPaquet(url), vus.insert(id).inserted {
                        trouvees.append(ApplicationProposee(bundleID: id, nom: url.deletingPathExtension().lastPathComponent))
                    }
                } else if profondeur > 0, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    parcourir(url, profondeur: profondeur - 1)
                }
            }
        }
        for racine in racines { parcourir(racine, profondeur: 1) }
        return trouvees.sorted { $0.nom.localizedStandardCompare($1.nom) == .orderedAscending }
    }
}

struct ApplicationProposee: Equatable, Hashable, Identifiable, Sendable {
    let bundleID: String
    let nom: String
    var id: String { bundleID }
}
