import Foundation
import XCUIAutomation

/// The record of a VoiceOver probe (TL50): each call made to Xcode 27's `XCUIVoiceOverService`, how long it took, and what
/// came back, VoiceOver's words or the error. Each line is written as soon as its call returns, beginning `VOPROBE` and the
/// probe's place ("iphone", "mac", or "mac-ui"), so a job's log keeps every line even when a later call never returns and
/// the test or program is stopped at its limit.
///
/// Three probes keep their record here, so that all walk VoiceOver the same way: the iPhone's interface test,
/// VoiceOverProbeUITests; the Mac's plain program, Scripts/agents/probes/voiceover-service-probe.swift, which
/// Scripts/agents/runner_voiceover_probe.py compiles with this file; and the Mac's UI-testing bundle,
/// Scripts/agents/probes/VoiceOverMacProbeUITests.swift, in a project of its own that the script generates. None runs
/// anywhere but on a GitHub runner.
@available(iOS 27.0, macOS 27.0, *)
@MainActor
final class VoiceOverProbeRecord {
    /// What begins every line, so that a log can be searched for the probe's lines.
    static let linePrefix = "VOPROBE"

    /// Where the probe runs, the second word of each line: "iphone" or "mac", "iphone-focus" for the iPhone's focus test, or
    /// "mac-ui" for the Mac's UI-testing bundle.
    let place: String

    /// The longest the probe goes on calling VoiceOver, in seconds from its start. Past it a call is not made, and its line
    /// says so, so that turning VoiceOver off and the report still fit in the time the runner allows the test or program.
    let budget: TimeInterval

    /// Every line written so far, in order, for an attachment.
    private(set) var lines: [String] = []

    /// Whether any call came back with words: an utterance that is not empty.
    private(set) var spoke = false

    /// When the probe began.
    private let began = Date()

    /// A record for the probe at `place`, which stops calling VoiceOver `budget` seconds after it began.
    init(place: String, budget: TimeInterval) {
        self.place = place
        self.budget = budget
    }

    /// The seconds left in which VoiceOver may still be called: none, or fewer, once the budget is spent.
    var secondsLeft: TimeInterval {
        budget - Date().timeIntervalSince(began)
    }

    /// The seconds since the probe began, as each line writes a time: two decimals.
    var elapsed: String {
        Self.seconds(Date().timeIntervalSince(began))
    }

    /// Writes `text` as one line of the report, at once and unbuffered (a buffered line would be lost if the process is
    /// stopped), and keeps it.
    func note(_ text: String) {
        let line = "\(Self.linePrefix) \(place) \(text)"
        lines.append(line)
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    /// The probe's walk, after VoiceOver is on: `forwardMoves` moves forward, then the current speech, one move backward,
    /// one move in, and one move out, each written with its time and VoiceOver's words or the error.
    func walk(_ service: XCUIVoiceOverService, forwardMoves: Int) {
        for move in 1...max(1, forwardMoves) {
            speech("moveForward \(move)") { try service.moveForward() }
        }
        speech("currentSpeech") { try service.currentSpeech() }
        speech("moveBackward") { try service.moveBackward() }
        speech("moveIn") { try service.moveIn() }
        speech("moveOut") { try service.moveOut() }
    }

    /// Moves VoiceOver forward, at most `limit` times, until its words begin with `prefix`, writing each move as `walk` does.
    /// Returns those words, or nil when VoiceOver never got there.
    func moveForward(_ service: XCUIVoiceOverService, untilWordsBegin prefix: String, limit: Int) -> String? {
        move("moveForward", untilWordsBegin: prefix, limit: limit) { try service.moveForward() }
    }

    /// Moves VoiceOver back as `moveForward(_:untilWordsBegin:limit:)` moves it forward.
    func moveBackward(_ service: XCUIVoiceOverService, untilWordsBegin prefix: String, limit: Int) -> String? {
        move("moveBackward", untilWordsBegin: prefix, limit: limit) { try service.moveBackward() }
    }

    /// Makes the move `name` (`step`), at most `limit` times, until VoiceOver's words begin with `prefix`.
    private func move(
        _ name: String, untilWordsBegin prefix: String, limit: Int, by step: () throws -> XCUIVoiceOverService.Output
    ) -> String? {
        for move in 1...max(1, limit) {
            if let words = speech("\(name) \(move)", step), words.hasPrefix(prefix) { return words }
        }
        return nil
    }

    /// Makes the call `name` (`body`), which returns VoiceOver's speech, unless the budget is spent, and writes its time and
    /// the words, quoted, or the error. Returns the words, or nil when the call threw or was not made.
    @discardableResult
    func speech(_ name: String, _ body: () throws -> XCUIVoiceOverService.Output) -> String? {
        let words = timed(name, body) { output in
            "spoke \"\(output.utterance)\"" + (output.utterance.isEmpty ? " (empty)" : "")
        }?.utterance
        if let words, !words.isEmpty {
            spoke = true
        }
        return words
    }

    /// Makes the call `name` (`body`), which returns nothing (turning VoiceOver on or off), unless the budget is spent, and
    /// writes its time or the error. Returns whether it was made and did not throw.
    @discardableResult
    func action(_ name: String, ignoringBudget: Bool = false, _ body: () throws -> Void) -> Bool {
        timed(name, ignoringBudget: ignoringBudget, body) { _ in "done" } != nil
    }

    /// The one place a call is timed and written: `describe` words its result. With `ignoringBudget` the call is made
    /// whatever the budget says (turning VoiceOver off must never be left out).
    private func timed<Result>(
        _ name: String,
        ignoringBudget: Bool = false,
        _ body: () throws -> Result,
        describe: (Result) -> String
    ) -> Result? {
        guard ignoringBudget || secondsLeft > 0 else {
            note("\(name): not called, the probe's \(Int(budget))-second budget was spent")
            return nil
        }
        let start = Date()
        do {
            let result = try body()
            note("\(name) \(Self.seconds(Date().timeIntervalSince(start))) s: \(describe(result))")
            return result
        } catch {
            note("\(name) \(Self.seconds(Date().timeIntervalSince(start))) s: \(Self.describe(error))")
            return nil
        }
    }

    /// `seconds` with two decimals.
    static func seconds(_ seconds: TimeInterval) -> String {
        String(format: "%.2f", seconds)
    }

    /// The names of XCUIVoiceOverService's error codes, as XCUIVoiceOverServiceError.h has them.
    static let errorNames = [1: "failedToStart", 2: "notRunning", 3: "noSpeech", 4: "failedToStop"]

    /// An error as it is written: "error noSpeech (3)" and Foundation's description for one of the service's own errors,
    /// else its domain and code and that description.
    static func describe(_ error: any Error) -> String {
        let error = error as NSError
        let name = error.domain == XCUIVoiceOverServiceErrorDomain ? errorNames[error.code] : nil
        let kind = name.map { "\($0) (\(error.code))" } ?? "\(error.domain) \(error.code)"
        return "error \(kind): \(error.localizedDescription)"
    }
}
