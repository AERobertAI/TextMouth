import XCTest

/// Why a test that turns VoiceOver on stops when VoiceOver does not start, or a press never takes: thrown, so the test
/// fails with the record's lines.
struct VoiceOverTestStopped: Error, CustomStringConvertible {
    /// What did not happen.
    let what: String
    /// The record's lines so far.
    let lines: [String]

    var description: String {
        "\(what):\n" + lines.joined(separator: "\n")
    }
}

/// What the interface tests that turn VoiceOver on share: how it is turned on, how a control is pressed under it, and how it
/// is listened to. Every such test follows the probe's rule to the letter (`VoiceOverProbeUITests`).
@available(iOS 27.0, *)
extension TextMouthUITestCase {
    /// VoiceOver's service and the record of what it says, under `place`, unless the run may not turn VoiceOver on. The
    /// test's end turns VoiceOver off, whether or not the test turned it on.
    func voiceOver(place: String) throws -> (XCUIVoiceOverService, VoiceOverProbeRecord) {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        let record = VoiceOverProbeRecord(place: place, budget: VoiceOverProbeUITests.budget)
        turnVoiceOverOffAtTheEnd(service, record: record)
        return (service, record)
    }

    /// Turns VoiceOver on, or stops the test with the record's lines. A test that turned it off may turn it on again.
    ///
    /// The test's end turns it off before anything that the test set up earlier is put back, such as the reader's Plain text
    /// (`showTextAsButton`): under VoiceOver a tap presses nothing, and the next test would find what this one chose.
    func turnOn(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) throws {
        addTeardownBlock { @MainActor in
            guard service.isEnabled else { return }
            record.action("disable before the test's own ends", ignoringBudget: true) { try service.disable() }
        }
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverTestStopped(what: "VoiceOver did not start", lines: record.lines)
        }
    }

    /// Presses `element` as a VoiceOver user does: a tap, which with VoiceOver on moves VoiceOver to it, then a double
    /// tap, which presses what VoiceOver is on; waits for `isDone`. A tap that pressed the element by itself is written,
    /// and no double tap follows it, which would press whatever took its place.
    func pressUnderVoiceOver(
        _ element: XCUIElement,
        called name: String,
        until isDone: () -> Bool,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord
    ) throws {
        record.action("tap \(name)") { element.tap() }
        record.speech("currentSpeech after the tap on \(name)") { try service.currentSpeech() }
        if wait(1, until: isDone) {
            record.note("the tap on \(name) pressed it by itself")
            return
        }
        try doubleTapUnderVoiceOver(element, called: name, until: isDone, record: record)
    }

    /// Presses `element`, which VoiceOver is on, with a double tap, and waits for `isDone`.
    func doubleTapUnderVoiceOver(
        _ element: XCUIElement, called name: String, until isDone: () -> Bool, record: VoiceOverProbeRecord
    ) throws {
        record.action("doubleTap \(name)") { element.doubleTap() }
        guard wait(10, until: isDone) else {
            throw VoiceOverTestStopped(what: "The press on \(name) never took", lines: record.lines)
        }
    }

    /// Waits at most `seconds` for `isDone`, asking every tenth of a second; returns whether it came.
    private func wait(_ seconds: TimeInterval, until isDone: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !isDone() {
            guard Date() < end else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }

    /// What VoiceOver says by itself for `seconds` after `what`, asked every `interval`: each answer, in order.
    /// `currentSpeech` gives the last thing VoiceOver said, so an answer may repeat the one before it. Each line of the
    /// record names the seconds since the listening began, so a log shows the pause between two sentences.
    func listen(
        _ service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord,
        after what: String,
        for seconds: TimeInterval,
        every interval: TimeInterval = 0.25
    ) -> [String] {
        var heard: [String] = []
        let start = Date()
        while Date().timeIntervalSince(start) < seconds {
            RunLoop.current.run(until: Date().addingTimeInterval(interval))
            let passed = String(format: "%.1f", Date().timeIntervalSince(start))
            if let words = record.speech("currentSpeech \(passed) s after \(what)", { try service.currentSpeech() }) {
                heard.append(words)
            }
        }
        return heard
    }

    /// What VoiceOver says by itself for `seconds`, asked every `interval`, as phrases: `currentSpeech` gives VoiceOver's last
    /// words again at every call, and VoiceOver says nothing for it, so equal answers in a row are one phrase. **Whether
    /// VoiceOver said the same words twice they can't tell**; its landings can, in the app's log.
    func phrases(
        _ service: XCUIVoiceOverService, record: VoiceOverProbeRecord, for seconds: TimeInterval, every interval: TimeInterval
    ) -> [VoiceOverPhrase] {
        var phrases: [VoiceOverPhrase] = []
        let end = Date().addingTimeInterval(min(seconds, record.secondsLeft))
        while Date() < end {
            if let words = try? service.currentSpeech().utterance, !words.isEmpty {
                if phrases.last?.words == words {
                    phrases[phrases.count - 1].answers += 1
                } else {
                    phrases.append(VoiceOverPhrase(words: words, heard: Date()))
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(interval))
        }
        return phrases
    }
}

/// One thing VoiceOver said while a test listened (`phrases(_:record:for:every:)`).
struct VoiceOverPhrase {
    /// VoiceOver's words.
    let words: String
    /// When the first answer with them came.
    let heard: Date
    /// How many answers in a row had them, which says how long they were VoiceOver's last words and not how often it said them.
    var answers = 1
}
