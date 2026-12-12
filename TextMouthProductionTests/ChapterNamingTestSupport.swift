import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - Stand-ins for Naming a Talking Book's Chapters (FMT63)

// Shared by the Mac's naming tests (DAISYChapterNamingTests, which import
// whole books) and the tests both platforms run (ChapterNamingStepTests, in
// the iPhone's unit bundle too, D4). Nothing here loads a speech model,
// opens an audio file, plays, or records.

/// What a stand-in transcriber was asked, in order, from whatever thread it
/// was asked on.
final class HeardLog: Sendable {
    /// The lines so far, guarded by its lock.
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// Every line so far, in order.
    var entries: [String] { lines.withLock { $0 } }

    /// Adds one line.
    func note(_ line: String) { lines.withLock { $0.append(line) } }
}

/// The steps an import began, in order.
final class StepLog: Sendable {
    /// The steps so far, guarded by its lock.
    private let seen = OSAllocatedUnfairLock(initialState: [ImportStep]())

    /// Every step so far, in order.
    var steps: [ImportStep] { seen.withLock { $0 } }

    /// An import's step observer that records each step it is told.
    var observer: ImportStepObserver {
        { step, _ in self.seen.withLock { $0.append(step) } }
    }
}

/// A transcriber that hears nothing: it says what a script gives for each
/// stretch it is asked to hear, by the file's name and the second the
/// stretch starts at ("a.wav@12"), and records each question. It loads no
/// speech model and opens no audio file.
struct ScriptedChapterNames: ChapterNameTranscriber {
    /// What is heard, by stretch.
    var script: [String: [TranscriptSentence]]
    /// The two-letter codes of the languages whose model is "installed".
    var installedLanguages: Set<String> = ["en"]
    /// The stretches it fails to hear.
    var refused: Set<String> = []
    /// The stretches it is stuck on: it answers each 20 seconds late,
    /// whatever cancels it, as a recognizer that hangs would.
    var stalled: Set<String> = []
    /// The stretches it is slow to hear: it answers each 20 seconds late
    /// unless its task is cancelled first, when it throws at once, as the
    /// system's recognizer stops when its task is cancelled.
    var slow: Set<String> = []
    /// How long the naming waits for an answer.
    var timeLimit: Duration = AsyncBridge.audioTagsTimeLimit
    /// Told each stretch it is asked to hear, as it hears it.
    var whenHeard: @Sendable (String) -> Void = { _ in }
    /// Every question, in order.
    let heard = HeardLog()

    init(
        script: [String: [TranscriptSentence]],
        installedLanguages: Set<String> = ["en"],
        refused: Set<String> = [],
        stalled: Set<String> = [],
        slow: Set<String> = [],
        whenHeard: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.script = script
        self.installedLanguages = installedLanguages
        self.refused = refused
        self.stalled = stalled
        self.slow = slow
        self.whenHeard = whenHeard
    }

    func installedLocale(forLanguage language: Locale) async -> Locale? {
        heard.note("installed \(language.identifier(.bcp47))")
        guard let code = language.language.languageCode?.identifier, installedLanguages.contains(code) else { return nil }
        return language
    }

    func sentences(
        inFileAt url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        locale: Locale
    ) async throws -> [TranscriptSentence] {
        let key = "\(url.lastPathComponent)@\(Int(start))"
        heard.note("hear \(url.lastPathComponent) \(start) \(duration) \(locale.identifier(.bcp47))")
        whenHeard(key)
        if refused.contains(key) { throw TranscriptionError.recognitionFailed("the speech recognizer is busy") }
        if stalled.contains(key) {
            // A continuation that no cancellation resumes.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 20) { continuation.resume() }
            }
        }
        if slow.contains(key) {
            // Throws CancellationError at once when the task is cancelled.
            try await Task.sleep(for: .seconds(20))
        }
        return script[key] ?? []
    }
}

/// The talking book most naming tests name: its chapters' names, what the
/// stand-in hears at their starts, and, for the tests that write no audio,
/// its manifest built in memory.
enum ChapterNamingFixtures {
    /// The four chapters most tests use: two numbered ones, a named one, and
    /// a numbered one whose audio says no more than its number.
    static let titles = ["Track 01", "The Winter Fleet", "Track 03", "Chapter 4"]

    /// What the stand-in hears at the start of the first, third, and fourth
    /// chapters: two names, and a number said as words.
    static let script: [String: [TranscriptSentence]] = [
        "a.wav@0": [TranscriptFixtures.sentence("Ferry schedules.", from: 0, to: 1500)],
        "a.wav@12": [TranscriptFixtures.sentence("Salt pans.", from: 0, to: 1200)],
        "a.wav@18": [TranscriptFixtures.sentence("Chapter four.", from: 0, to: 1200)]
    ]

    /// A talking book's manifest of one section for each of `titles`, as
    /// the DAISY converter makes one: six seconds each in one file, "a.wav",
    /// whose first two seconds speak its name (its name clip). The file is
    /// never written: the stand-in transcriber opens none.
    static func manifest(titles: [String] = titles) throws -> AudioManifest {
        let segments = try titles.enumerated().map { number, title in
            let start = Double(number * 6)
            let nameClip = AudioClip(file: "a.wav", startTime: start, endTime: start + 2)
            let section = AudioClip(file: "a.wav", startTime: start, endTime: start + 6)
            return try XCTUnwrap(AudioSegment(title: title, clips: [section], nameClip: nameClip))
        }
        return AudioManifest(segments: segments)
    }
}
