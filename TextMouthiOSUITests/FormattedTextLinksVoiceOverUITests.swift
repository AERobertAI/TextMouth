import XCTest

/// VoiceOver on a web link in the iPhone's formatted text (FR78's phase 4): the question that a double tap asks, and where
/// Cancel leaves VoiceOver (FU46).
///
/// **It turns VoiceOver on**, by the rule of `FormattedTextVoiceOverUITests`: it skips unless a run sent by hand asks for
/// the probe. Every call is written on a line that begins `VOPROBE formatted-links` (`VoiceOverProbeRecord`).
final class FormattedTextLinksVoiceOverUITests: TextMouthUITestCase {
    /// The links test's book, its file's name without the extension.
    static let linksTitle = "VoiceOver Links Sample"

    /// The words of the links book's one link, which name it for VoiceOver.
    static let linkWords = "the harbour site"

    /// The links test's book: a Markdown file whose second paragraph holds one web link, to example.com, between words of
    /// its own, so the log shows how VoiceOver reads the paragraph around the link.
    static let linksText = """
    Links sample opens here.

    Read [\(linkWords)](https://example.com/harbour) before you sail.

    Links sample ends here.

    """

    /// The question the link's press asks: the alert's title (`BookContentWording.openLinkQuestion`).
    static let linkQuestion = "Open example.com in your browser?"

    /// The question's Cancel, the one button the test presses.
    static let cancelTitle = "Cancel"

    /// The most moves the links test makes to reach the link: the reader's controls above the text, then a few stops.
    static let linkMoves = 30

    /// FR78 phase 4's "to try", on GitHub: VoiceOver walks to the web link in a book's formatted text, a double tap on the
    /// link asks the question, and Cancel closes it with nothing opened and VoiceOver back on the link (FU46). The run
    /// shows how VoiceOver reads the link, and what it says for the question and its buttons. The book is never played.
    ///
    /// The service has no press of its own, so the link and Cancel are pressed by the element's `doubleTap()`, which with
    /// VoiceOver on should be VoiceOver's double tap: unproven before this test's first run. A double tap presses what
    /// VoiceOver is on, wherever it lands, so Cancel is double-tapped only while VoiceOver's last words name it, and Open,
    /// which would leave TextMouth for the browser, is never pressed.
    func testADoubleTapOnALinkAsksUnderVoiceOver() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "formatted-links", budget: VoiceOverProbeUITests.budget)
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        let book = try writeFileToSend(named: "\(Self.linksTitle).md", data: Data(Self.linksText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try press(try showTextAsButton(in: app), expecting: "Formatted text", in: app)
        let link = app.webViews.firstMatch.links[Self.linkWords]
        XCTAssertTrue(link.waitForExistence(timeout: Self.patience), "The formatted text holds no link:\n\(app.debugDescription)")
        turnVoiceOverOffAtTheEnd(service, record: record)
        guard record.action("enable", { try service.enable() }) else {
            throw FormattedTextVoiceOverUITests.VoiceOverDidNotStart(lines: record.lines)
        }
        let lines = { record.lines.joined(separator: "\n") }

        // To the link, every move's words written.
        guard record.moveForward(service, untilWordsBegin: Self.linkWords, limit: Self.linkMoves) != nil else {
            XCTFail("VoiceOver never reached the link:\n\(lines())")
            return
        }

        // The press, and the question: what VoiceOver says for it, then for each of its parts up to Cancel.
        record.action("doubleTap the link") { link.doubleTap() }
        let alert = app.alerts.firstMatch
        let asked = alert.waitForExistence(timeout: 10)
        record.note("question shown \(asked), titled \"\(asked ? alert.label : "")\"")
        guard asked else {
            XCTFail("A double tap on the link asked nothing:\n\(lines())")
            return
        }
        XCTAssertEqual(alert.label, Self.linkQuestion)
        var words = record.speech("currentSpeech at the question") { try service.currentSpeech() }
        if words?.hasPrefix(Self.cancelTitle) != true {
            words = record.moveForward(service, untilWordsBegin: Self.cancelTitle, limit: 4)
        }
        guard words?.hasPrefix(Self.cancelTitle) == true else {
            XCTFail("VoiceOver never reached the question's Cancel, so nothing was pressed:\n\(lines())")
            return
        }

        // Cancel: the question goes, nothing opens, and VoiceOver's place is written.
        record.action("doubleTap Cancel") { alert.buttons[Self.cancelTitle].doubleTap() }
        let closed = alert.waitForNonExistence(timeout: 10)
        record.note("question closed \(closed), TextMouth in front \(app.state == .runningForeground)")
        XCTAssertTrue(closed, "Cancel left the question open:\n\(lines())")
        XCTAssertEqual(app.state, .runningForeground, "Something opened outside TextMouth:\n\(lines())")
        let heard = listen(service, record: record, after: "Cancel", for: 3)
        XCTAssertTrue(heard.contains { $0.contains(Self.linkWords) }, "After Cancel, VoiceOver never said the link:\n\(lines())")
        // Back on the link that asked, not on the word before it (FU46).
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        let place = record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
        XCTAssertTrue(
            place?.contains(Self.linkWords) == true,
            "After Cancel, VoiceOver isn't on the link but on \"\(place ?? "nothing")\":\n\(lines())"
        )
    }
}
