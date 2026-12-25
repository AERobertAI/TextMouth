import XCTest

/// VoiceOver in the iPhone's Headings, on GitHub's simulator. It turns VoiceOver on, so it follows the probe's rule
/// (`VoiceOverProbeUITests`) and skips unless a run sent by hand asks for it.
final class PhoneHeadingsVoiceOverUITests: TextMouthUITestCase {
    /// Control-C, the key of Current Heading, brings VoiceOver back to the heading being read (FR119, FR120), though Control by
    /// itself pauses VoiceOver. A second Control-C, given on that very heading, has its name said once more: VoiceOver says
    /// nothing of a move to where it is, and the key would seem dead.
    func testControlCSaysTheHeadingBeingReadEachTime() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "headings")
        let book = try writeFileToSend(named: "Three Ferries.md", data: Data(Self.text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        _ = try openReaderSheet("Headings", titled: "Headings", waitingFor: "Back to Book", in: app)
        try turnOn(service, record: record)

        /// Presses Control-C and returns the last words said within five seconds.
        func pressControlC(_ press: String) -> String {
            app.typeKey("c", modifierFlags: .control)
            return listen(service, record: record, after: press, for: 5).last ?? ""
        }
        // From wherever VoiceOver began to the heading, and one row on.
        _ = pressControlC("Control-C as VoiceOver starts")
        let next = record.speech("moveForward off the heading") { try service.moveForward() } ?? ""
        XCTAssertFalse(next.contains(Self.mark), "VoiceOver never left the heading being read: \(next)")

        let landing = pressControlC("Control-C from the next heading")
        XCTAssertTrue(landing.contains(Self.mark), "Control-C left VoiceOver on \(landing)")
        // As it lands, VoiceOver begins with the row's state. What the app has it say is the name alone.
        XCTAssertTrue(landing.lowercased().hasPrefix("selected"), "Not the words of a landing: \(landing)")
        let again = pressControlC("Control-C on the heading being read")
        XCTAssertTrue(again.contains(Self.mark), "A second Control-C said \(again)")
        XCTAssertFalse(again.lowercased().hasPrefix("selected"), "The name was not said again: \(again)")
    }

    /// What the row of the heading being read has in its name.
    private static let mark = "(current heading)"

    /// A book of three short chapters, which `ScreenOpeningUITests` reads too.
    static let text = ["Pier", "Deck", "Quay"].map { "# \($0)\n\nThe ferry left at noon, as the notice said.\n" }
        .joined(separator: "\n")
}
