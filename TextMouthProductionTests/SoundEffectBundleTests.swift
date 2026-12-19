import XCTest
@testable import TextMouth

/// Check the shipped PCM, including in the simulator where the Mac's sound
/// directory can disguise an iPhone lookup bug. Nothing here plays a file.
final class SoundEffectBundleTests: XCTestCase {
    /// One expected pitch per equal-length note, in order. Ascending pairs
    /// reversed or a tap replaced with a sustained tone must fail the test.
    private let scores = [
        "twoUp": [480, 720], "twoDown": [720, 480],
        "threeUp": [640, 800, 960], "threeDown": [960, 800, 640],
        "highUp": [960, 1280], "highDown": [1280, 960],
        "lowTone": [400], "highTone": [1200],
        "doubleTap": [560, 560], "tripleTap": [1040, 1040, 1040],
        "peak": [600, 1000, 600], "dip": [900, 450, 900],
    ]

    /// Read the app's resources independently of the service's list.
    func testEveryCueFitsAndItsSamplesMatchTheScore() throws {
        var bytes = 0
        for (name, pitches) in scores {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "tm-" + name, withExtension: "wav"), name)
            let data = try Data(contentsOf: url)
            bytes += data.count
            // RIFF PCM, one channel, 16 kHz, two bytes per frame, 16 bits.
            XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
            XCTAssertEqual(String(decoding: data.dropFirst(8).prefix(8), as: UTF8.self), "WAVEfmt ")
            XCTAssertEqual(Array(data.dropFirst(20).prefix(16)), [1, 0, 1, 0, 128, 62, 0, 0, 0, 125, 0, 0, 2, 0, 16, 0])
            XCTAssertEqual(String(decoding: data.dropFirst(36).prefix(4), as: UTF8.self), "data")
            let samples = data.dropFirst(44).withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count - 1, by: 2).map { offset in
                    Double(bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)) / 32768
                }
            }
            XCTAssertTrue((1600...6400).contains(samples.count), name)
            let peak = try XCTUnwrap(samples.map(abs).max())
            XCTAssertTrue((0.15...0.5).contains(peak), name)
            let length = samples.count / pitches.count
            for (i, hz) in pitches.enumerated() {
                let note = samples.dropFirst(i * length).prefix(length)
                XCTAssertEqual(note.first, 0, name)
                XCTAssertEqual(note.last, 0, name)
                XCTAssertGreaterThan(note.prefix(80).map(abs).max() ?? 0, 0.1, name)
                XCTAssertLessThan(note.suffix(16).map(abs).max() ?? 1, 0.01, name)
                // Count positive crossings. One partial cycle may be lost.
                let cycles = zip(note, note.dropFirst()).filter { $0.0 <= 0 && $0.1 > 0 }.count
                XCTAssertEqual(Double(cycles), Double(hz * length) / 16000, accuracy: 1, name)
                // Narrow-band A-weighted RMS from the actual samples, using
                // rounded response corrections in dB at the tested pitches.
                let correction = try XCTUnwrap(Self.aWeight[hz])
                let power = note.reduce(0.0) { $0 + $1 * $1 } / Double(max(length, 1))
                XCTAssertEqual(10 * log10(power) + correction, -18, accuracy: 0.3, name)
            }
        }
        XCTAssertLessThan(bytes, 250000)
    }

    /// A-weighting relative to 1 kHz for the sine tones in the score.
    private static let aWeight = [
        400: -4.8, 450: -3.9, 480: -3.5, 560: -2.5, 600: -2.2, 640: -1.8,
        720: -1.2, 800: -0.8, 900: -0.3, 960: -0.1, 1000: 0, 1040: 0.1, 1200: 0.5, 1280: 0.6,
    ]
}
