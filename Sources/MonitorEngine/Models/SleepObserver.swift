// SleepObserver.swift
//
// Détecte sleep/wake macOS via NSWorkspace. Pendant le sleep, le poll
// backend doit se mettre en pause (sinon il accumule des "down" parce
// que le DNS / réseau dort aussi). Au wake, on resume + on force un poll
// immédiat pour redonner du frais.
//
// Mirror de _SleepObserver dans menubar_watchdog.py.

import AppKit
import Foundation

/// Observer thread-safe pour les events sleep/wake du Mac.
@MainActor
final class SleepObserver {

    /// True quand le Mac est officiellement asleep (entre willSleep et didWake).
    private(set) var isAsleep: Bool = false

    /// Callback appelé au wake — typiquement pour forcer un poll immédiat.
    var onWake: (() -> Void)?

    /// Callback appelé au sleep — pour pause polls éventuellement.
    var onSleep: (() -> Void)?

    private var observers: [NSObjectProtocol] = []

    func start() {
        let nc = NSWorkspace.shared.notificationCenter

        let sleepObs = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isAsleep = true
                self?.onSleep?()
            }
        }

        let wakeObs = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isAsleep = false
                self?.onWake?()
            }
        }

        observers = [sleepObs, wakeObs]
    }

    func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        for o in observers { nc.removeObserver(o) }
        observers.removeAll()
    }

    deinit {
        // observers seront released par l'OS — sur deinit, on log juste.
    }
}
