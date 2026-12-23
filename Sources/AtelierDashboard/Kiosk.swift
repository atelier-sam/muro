import Foundation
import IOKit.pwr_mgt

// Mode kiosque : empêche la mise en veille de l'écran (dashboard mural 24/7).
// SleepObserver côté watchdog reste informé du wake/sleep système ; ici on
// ne fait qu'éviter que la dalle Wokyis s'éteigne.
final class DisplayKeepAwake {
    private var assertionID: IOPMAssertionID = 0
    private var active = false

    func start() {
        guard !active else { return }
        let ok = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Atelier Dashboard — écran mural" as CFString,
            &assertionID)
        active = (ok == kIOReturnSuccess)
    }

    func stop() {
        if active { IOPMAssertionRelease(assertionID); active = false }
    }
}
