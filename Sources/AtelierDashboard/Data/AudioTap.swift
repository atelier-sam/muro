import Foundation
import CoreAudio
import AudioToolbox
import AppKit
import MonitorEngine

// Niveaux audio temps réel (0–1), lissés. `level` = RMS global, `bass` = énergie
// des basses (one-pole lowpass) → c'est `bass` qui fait pulser le glow.
struct AudioLevels: Sendable, Equatable {
    var level: Double = 0
    var bass: Double = 0
    static let zero = AudioLevels()
}

// MARK: - Analyse (math pure, testable)
//
// RMS global + basses (one-pole lowpass), enveloppe asymétrique (attaque rapide,
// relâchement lent → pulsation nette). Isolé de Core Audio pour être testé avec
// des buffers synthétiques. État touché par le SEUL thread audio.
final class AudioAnalyzer {
    private var lp = 0.0
    var lpAlpha = 0.026          // ~200 Hz @ 48 kHz ; recalé sur le vrai SR
    private var envLevel = 0.0
    private var envBass = 0.0
    private(set) var levels = AudioLevels.zero

    func feed(_ samples: UnsafePointer<Float32>, count: Int) {
        guard count > 0 else { return }
        var sumSq = 0.0, sumSqLow = 0.0
        for i in 0..<count {
            let x = Double(samples[i])
            lp += lpAlpha * (x - lp)
            sumSq += x * x
            sumSqLow += lp * lp
        }
        let rms = (sumSq / Double(count)).squareRoot()
        let rmsLow = (sumSqLow / Double(count)).squareRoot()
        let targetLevel = min(1, rms * 3.5)
        let targetBass = min(1, rmsLow * 6.0)
        envLevel = targetLevel > envLevel ? envLevel + (targetLevel - envLevel) * 0.6
                                          : envLevel + (targetLevel - envLevel) * 0.10
        envBass  = targetBass  > envBass  ? envBass  + (targetBass  - envBass)  * 0.6
                                          : envBass  + (targetBass  - envBass)  * 0.08
        levels = AudioLevels(level: envLevel, bass: envBass)
    }

    /// Variante test : alimente depuis un tableau Swift.
    func feed(_ a: [Float32]) { a.withUnsafeBufferPointer { feed($0.baseAddress!, count: $0.count) } }

    func reset() { lp = 0; envLevel = 0; envBass = 0; levels = .zero }
}

// MARK: - Process tap Spotify (macOS 14.4+, sans driver virtuel)
//
// Capte UNIQUEMENT l'audio du process Spotify via un Core Audio process tap +
// device agrégé privé. Le calcul (RMS + basses) tourne sur le thread audio temps
// réel, sans allocation ni saut MainActor ; le résultat lissé est lu sous verrou.
//
// ROBUSTESSE : toute défaillance (permission refusée, Spotify fermé, API absente)
// laisse `levels` à zéro et `start()` est idempotent → le glow retombe simplement
// sur son mouvement procédural. Jamais de crash, jamais de blocage UI.
final class AudioTap: @unchecked Sendable {
    private let lock = NSLock()
    private var _levels = AudioLevels.zero
    /// Dernier niveau lissé (lecture non bloquante depuis l'UI).
    var levels: AudioLevels { lock.lock(); defer { lock.unlock() }; return _levels }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var running = false

    // Diagnostic opt-in (ATELIER_AUDIO_DEBUG=1) — où en est la chaîne de capture.
    private let debug = ProcessInfo.processInfo.environment["ATELIER_AUDIO_DEBUG"] != nil
    private func log(_ s: String) { if debug { FileHandle.standardError.write(Data("[audiotap] \(s)\n".utf8)) } }

    // Analyse (thread audio uniquement).
    private let analyzer = AudioAnalyzer()

    func start() {
        guard !running else { return }
        guard #available(macOS 14.2, *) else { log("macOS < 14.2"); return }
        guard let object = processObject(bundleID: "com.spotify.client") else {
            log("process audio Spotify introuvable (Spotify lancé ?)"); return
        }
        log("objet audio Spotify=\(object)")

        // 1) Tap mono-mixdown du process Spotify (privé, non muté).
        let desc = CATapDescription(stereoMixdownOfProcesses: [object])
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(desc, &tap)
        guard tapStatus == noErr, tap != kAudioObjectUnknown else {
            log("AudioHardwareCreateProcessTap échec status=\(tapStatus)"); return
        }
        tapID = tap
        log("tap créé id=\(tap)")

        // Format réel du tap → cale le lowpass sur le vrai sample rate.
        if let asbd = tapFormat(tap), asbd.mSampleRate > 0 {
            analyzer.lpAlpha = 1 - exp(-2.0 * .pi * 200.0 / asbd.mSampleRate)
        }
        guard let tapUID = tapUID(tap) else { stop(); return }

        // 2) Device agrégé privé contenant ce tap (auto-start).
        let aggDesc: [String: Any] = [
            // Nom et UID du PRODUIT (P4) : deux produits sur un même Mac n'ont jamais le même appareil agrégé.
            kAudioAggregateDeviceNameKey: "\(IdentiteProduit.courante.nomCourt)Tap",
            kAudioAggregateDeviceUIDKey: "\(IdentiteProduit.courante.identifiantPaquet).tap",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUID,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &agg)
        guard aggStatus == noErr, agg != kAudioObjectUnknown else {
            log("AudioHardwareCreateAggregateDevice échec status=\(aggStatus)"); stop(); return
        }
        aggregateID = agg
        log("device agrégé créé id=\(agg)")

        // 3) IOProc temps réel : analyse les buffers d'entrée (l'audio du tap).
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil) {
            [weak self] _, inInputData, _, _, _ in
            self?.process(inInputData)
        }
        guard status == noErr, let proc else { stop(); return }
        procID = proc

        let startStatus = AudioDeviceStart(agg, proc)
        guard startStatus == noErr else { log("AudioDeviceStart échec status=\(startStatus)"); stop(); return }
        running = true
        log("capture démarrée ✓")
    }

    func stop() {
        if let proc = procID, aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, proc)
            AudioDeviceDestroyIOProcID(aggregateID, proc)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = kAudioObjectUnknown
        if #available(macOS 14.2, *), tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = kAudioObjectUnknown
        running = false
        analyzer.reset()
        lock.lock(); _levels = .zero; lock.unlock()
    }

    // MARK: Analyse (thread audio)

    private func process(_ list: UnsafePointer<AudioBufferList>) {
        // Itération SÛRE de l'AudioBufferList (ne pas faire échapper un pointeur
        // vers .mBuffers d'une closure → dangling).
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        for buf in buffers {
            guard let data = buf.mData else { continue }
            let count = Int(buf.mDataByteSize) / MemoryLayout<Float32>.size
            analyzer.feed(data.assumingMemoryBound(to: Float32.self), count: count)
        }
        let lv = analyzer.levels
        lock.lock(); _levels = lv; lock.unlock()
        // Diagnostic opt-in : niveau capté ~1×/s (vérifie que le son arrive).
        if debug { dbgCount += 1; if dbgCount % 80 == 0 {
            log(String(format: "levels lvl=%.3f bass=%.3f", lv.level, lv.bass)) } }
    }
    private var dbgCount = 0

    // MARK: Helpers Core Audio

    /// Cherche l'objet audio Core Audio du process dont le bundle id correspond.
    /// Énumère kAudioHardwarePropertyProcessObjectList (indépendant de NSWorkspace).
    @available(macOS 14.2, *)
    private func processObject(bundleID: String) -> AudioObjectID? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &listAddr, 0, nil, &size) == noErr, size > 0 else { return nil }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &listAddr, 0, nil, &size, &objs) == noErr else { return nil }

        var bidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        for o in objs {
            var cf: CFString? = nil
            var bsize = UInt32(MemoryLayout<CFString?>.size)
            let st = withUnsafeMutablePointer(to: &cf) {
                AudioObjectGetPropertyData(o, &bidAddr, 0, nil, &bsize, $0)
            }
            if st == noErr, (cf as String?) == bundleID { return o }
        }
        return nil
    }

    @available(macOS 14.2, *)
    private func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let st = AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, &asbd)
        return st == noErr ? asbd : nil
    }

    @available(macOS 14.2, *)
    private func tapUID(_ tap: AudioObjectID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cf: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        let st = withUnsafeMutablePointer(to: &cf) {
            AudioObjectGetPropertyData(tap, &addr, 0, nil, &size, $0)
        }
        return st == noErr ? cf as String? : nil
    }
}
