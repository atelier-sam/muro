// RefreshWatcher.swift
//
// Watch un fichier sentinel : `refresh.request` dans le dossier d'état du moteur. Si
// présent → on déclenche un poll immédiat puis on supprime le fichier.
//
// Pattern simple : poll polling (check toutes les 0.5s). DispatchSource sur
// fichier inexistant ne marche pas en macOS, donc on reste sur le polling
// classique du fichier, exactement comme le watcher Python.

import Foundation

@MainActor
final class RefreshWatcher {

    private let url: URL = IdentiteProduit.courante.dossierEtat.appending(path: "refresh.request")

    /// Callback quand le fichier est détecté. Appelé sur le main actor.
    var onRefresh: (() -> Void)?

    private var timer: Timer?

    func start(checkInterval: TimeInterval = 0.5) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        try? fm.removeItem(at: url)
        onRefresh?()
    }
}
