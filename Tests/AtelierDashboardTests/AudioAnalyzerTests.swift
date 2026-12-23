import XCTest
@testable import AtelierDashboard

final class AudioAnalyzerTests: XCTestCase {

    // Bloc de sinus à fréquence f (Hz) et amplitude amp, à sr échantillons/s.
    private func tone(_ f: Double, amp: Float, sr: Double = 48_000, count: Int = 4_096) -> [Float32] {
        (0..<count).map { Float(Double(amp) * sin(2 * .pi * f * Double($0) / sr)) }
    }

    func testSilenceStaysZero() {
        let a = AudioAnalyzer()
        for _ in 0..<10 { a.feed([Float32](repeating: 0, count: 2_048)) }
        XCTAssertEqual(a.levels.level, 0, accuracy: 1e-6)
        XCTAssertEqual(a.levels.bass, 0, accuracy: 1e-6)
    }

    func testLoudSignalRaisesLevel() {
        let a = AudioAnalyzer()
        let loud = tone(120, amp: 0.8)            // basse fréquence, fort
        for _ in 0..<30 { a.feed(loud) }
        XCTAssertGreaterThan(a.levels.level, 0.3, "le niveau global doit monter sur un signal fort")
        XCTAssertGreaterThan(a.levels.bass, 0.3, "les basses doivent monter sur 120 Hz")
        XCTAssertLessThanOrEqual(a.levels.level, 1.0)
        XCTAssertLessThanOrEqual(a.levels.bass, 1.0)
    }

    func testBassFavorsLowFrequencies() {
        let low = AudioAnalyzer(), high = AudioAnalyzer()
        let bassTone = tone(80, amp: 0.6)         // sous la coupure ~200 Hz
        let trebleTone = tone(8_000, amp: 0.6)    // très au-dessus
        for _ in 0..<40 { low.feed(bassTone); high.feed(trebleTone) }
        // Le lowpass doit laisser passer les 80 Hz et écraser les 8 kHz.
        XCTAssertGreaterThan(low.levels.bass, high.levels.bass + 0.2,
                             "le canal basses doit réagir bien plus aux graves qu'aux aigus")
    }

    func testEnvelopeDecaysOnSilence() {
        let a = AudioAnalyzer()
        for _ in 0..<30 { a.feed(tone(120, amp: 0.8)) }
        let peak = a.levels.bass
        for _ in 0..<60 { a.feed([Float32](repeating: 0, count: 2_048)) }
        XCTAssertLessThan(a.levels.bass, peak * 0.5, "l'enveloppe doit retomber après le silence")
    }

    func testResetClears() {
        let a = AudioAnalyzer()
        for _ in 0..<20 { a.feed(tone(120, amp: 0.8)) }
        a.reset()
        XCTAssertEqual(a.levels, .zero)
    }
}
