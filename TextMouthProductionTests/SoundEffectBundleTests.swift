import os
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

    /// Resolve every offered and default name, including any accidentally
    /// added outside our score. A URL into the simulator host fails here.
    func testChoicesAndDefaultsBelongToThisDevice() throws {
        let offered = SoundEffectService.availableSounds()
        let defaults = SoundEffectService.defaultAssignments
        let bundled = Set(scores.keys.map { "tm-" + $0 })
        XCTAssertEqual(Set(offered).count, offered.count)
        XCTAssertTrue(bundled.isSubset(of: offered))
        XCTAssertEqual(Set(defaults.keys), Set(SoundEvent.allCases))
        XCTAssertTrue(Set(defaults.values).isSubset(of: offered))
        XCTAssertNil(SoundEffectService.soundFile(named: SoundEffectService.noSound))
        XCTAssertNil(SoundEffectService.soundFile(named: "../Sounds/Tink"))
        #if os(iOS)
        XCTAssertEqual(Set(offered), bundled.union(["None"]))
        XCTAssertEqual(defaults, [
            .play: "tm-twoUp", .pause: "tm-twoDown", .skipForward: "tm-threeUp",
            .skipBackward: "tm-threeDown", .whereAmIStart: "tm-highUp", .whereAmIEnd: "tm-highDown",
        ])
        XCTAssertNil(SoundEffectService.soundFile(named: "Tink"))
        #else
        XCTAssertEqual(defaults, [
            .play: "Pop", .pause: "Tink", .skipForward: "Tink",
            .skipBackward: "Tink", .whereAmIStart: "Glass", .whereAmIEnd: "Submarine",
        ])
        #endif
        let root = Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/"
        for name in Set(offered + Array(defaults.values)) where name != "None" {
            let file = try XCTUnwrap(SoundEffectService.soundFile(named: name), name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            #if os(macOS)
            if !bundled.contains(name) { continue }
            #endif
            XCTAssertTrue(file.resolvingSymlinksInPath().path.hasPrefix(root), file.path)
            let title = SoundEffectService.title(ofSound: name)
            XCTAssertNotEqual(title, name)
            XCTAssertFalse(title.localizedCaseInsensitiveContains("tap"), "\(name) title collides with VoiceOver gesture: \(title)")
        }
    }

    /// Exercise the same lookup the picker and playback use, through the
    /// config parser and a sandboxed store. No system player is constructed.
    @MainActor
    func testForeignChoicesFallBackButNoneAndMissingEntriesStayQuiet() {
        let store = makeSandboxedPreferences("foreign-sounds")
        let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())
        let file = Dictionary(uniqueKeysWithValues: SoundEvent.allCases.map { ($0.rawValue, "Unavailable") })
        sounds.assignments = SettingsPolicy.soundEffectAssignments.requestedValues(fromConfig: file)
        for event in SoundEvent.allCases {
            XCTAssertEqual(sounds.chosenSound(for: event), SoundEffectService.defaultAssignments[event])
        }
        XCTAssertEqual(SoundEffectService.assignmentsPreference.read(from: store)[.pause], "Unavailable")
        sounds.assignments = SettingsPolicy.soundEffectAssignments.requestedValues(
            fromConfig: ["Play": "none", "Skip Forward": "TM-DIP"]
        )
        XCTAssertEqual(sounds.chosenSound(for: .play), "None")
        XCTAssertEqual(sounds.chosenSound(for: .pause), "None")
        XCTAssertEqual(sounds.chosenSound(for: .skipForward), "tm-dip")
    }

    /// A stop includes the asynchronous part of each handler, not just
    /// its submission. A hold stays closed after the stop has completed.
    @MainActor
    func testRecordingDropsPendingAndStopsActiveEffects() async throws {
        let access = SoundEffectAccess()
        let stopCount = OSAllocatedUnfairLock(initialState: 0)
        let token = access.registerStopHandler {
            await Task.yield()
            stopCount.withLock { $0 += 1 }
        }
        defer { access.unregisterStopHandler(token) }
        let pending = try XCTUnwrap(access.permission())
        access.setHeld(true)
        let stopped = access.stopSounding()
        XCTAssertFalse(pending())
        XCTAssertNil(access.permission())
        await stopped.value
        XCTAssertEqual(stopCount.withLock { $0 }, 1)
        XCTAssertNil(access.permission())
        access.setHeld(false)
        XCTAssertFalse(pending())
        let fresh = try XCTUnwrap(access.permission())
        XCTAssertTrue(fresh())

        let idle = access.stopSounding()
        XCTAssertFalse(fresh(), "an idle exit must cancel queued starts too")
        await idle.value
        XCTAssertEqual(stopCount.withLock { $0 }, 2)
        XCTAssertNotNil(access.permission())
    }

    /// Choosing a cue updates the same preferences the book reads. Only a
    /// phone choice previews automatically, never a disabled row or None.
    @MainActor
    func testChoosingASoundPreviewsOnlyOnThePhone() async throws {
        let store = makeSandboxedPreferences("sound-menu")
        let spy = CueSpy()
        let sounds = SoundEffectService(preferences: store, player: spy)
        sounds.volume = 0.25
        sounds.soundsEnabled = false
        sounds.choose("tm-dip", for: .play)
        XCTAssertEqual(sounds.chosenSound(for: .play), SoundEffectService.defaultAssignments[.play])
        XCTAssertFalse(sounds.isPlayUnderWay)
        sounds.soundsEnabled = true
        sounds.choose("None", for: .play)
        XCTAssertFalse(sounds.isPlayUnderWay)
        XCTAssertEqual(sounds.chosenSound(for: .play), "None")
        sounds.choose("tm-peak", for: .play)
        XCTAssertEqual(SoundEffectService.assignmentsPreference.read(from: store)[.play], "tm-peak")
        let deadline = ContinuousClock.now + .seconds(5)
        while sounds.isPlayUnderWay && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(sounds.isPlayUnderWay)
        let requests = await spy.requests
        #if os(iOS)
        XCTAssertEqual(requests.map(\.url), [try XCTUnwrap(SoundEffectService.soundFile(named: "tm-peak"))])
        XCTAssertEqual(requests.map(\.volume), [0.25])
        #else
        XCTAssertTrue(requests.isEmpty)
        #endif
    }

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

/// Collect menu previews without starting any audio.
private actor CueSpy: SoundEffectPlaying {
    private(set) var requests: [(url: URL, volume: Float)] = []

    /// Record what the sound queue received, respecting the recording hold.
    func play(contentsOf url: URL, volume: Float, allowed: @Sendable () -> Bool) {
        if allowed() { requests.append((url, volume)) }
    }
}
