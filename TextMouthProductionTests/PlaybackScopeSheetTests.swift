import ApplicationServices
import SwiftUI
import XCTest
@testable import TextMouth

/// The sheet with a book's voice, speed, and pitch where a place around the
/// book has settings of its own (FR23), read and pressed as VoiceOver does:
/// whose settings it changes, and the switch that lets the book keep its own.
@MainActor
final class PlaybackScopeSheetTests: XCTestCase {
    private typealias Shelf = PlaybackScopeShelf

    /// Hosts the Mac's sheet of `reader`'s book, once its controls are drawn.
    private func withSheet(of reader: ReaderViewModel, _ body: (NSView) throws -> Void) rethrows {
        try withHostedView(
            BookVoicePickerView(viewModel: reader), size: NSSize(width: 450, height: 660),
            until: { !self.clientControls(in: $0).isEmpty }, body
        )
    }

    /// Everything the sheet says, headings and lines among it, whichever of
    /// an element's attributes holds the words.
    private func words(in hosting: NSView) -> [String] {
        clientElements(in: hosting).flatMap(\.spokenTexts)
    }

    /// Whether the sheet comes to say `line`.
    private func says(_ line: String, in hosting: NSView) -> Bool {
        waitUntil(timeout: 10) {
            hosting.layoutSubtreeIfNeeded()
            return words(in: hosting).contains(line)
        }
    }

    /// The sheet of a book that follows its folder begins by saying so, and
    /// has a switch, off, in place of Reset. Turned on, the changes are the
    /// book's; turned off, they are the folder's again. Nothing the sheet
    /// shows is cut off at the bottom.
    func testTheSheetSaysWhoseSettingsItChangesAndLetsTheBookKeepItsOwn() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let reader = shelf.open()
        try withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Changes here are for the folder Fiction", in: hosting), clientDump(in: hosting))
            XCTAssertTrue(says("Voice & Speed", in: hosting), "the heading names no book: \(words(in: hosting))")
            let own = try XCTUnwrap(clientCheckboxes(in: hosting).first, clientDump(in: hosting))
            XCTAssertEqual(own.label, "This book has its own voice, speed, and pitch")
            XCTAssertEqual(own.state, .off)
            XCTAssertEqual(
                own.control.accessibilityHelp(), "While it is off, the book follows its feed, its folder, or the Reading List"
            )
            assertNoReset(in: hosting)
            let window = try XCTUnwrap(clientElements(in: hosting).first { $0.role == "AXWindow" }).frame
            for control in clientControls(in: hosting) {
                XCTAssertLessThanOrEqual(control.frame.maxY, window.maxY, "\(control.label) is cut off")
            }

            own.performClick(nil)
            XCTAssertTrue(says("Changes here are for this book only", in: hosting), "\(words(in: hosting))")
            XCTAssertTrue(says("Voice & Speed for This Book", in: hosting), "\(words(in: hosting))")
            XCTAssertTrue(reader.keepsOwnPlayback)
            XCTAssertEqual(reader.book.localVoiceSettings.speed, 300, "what plays is what the book keeps")
            assertNoReset(in: hosting)

            try XCTUnwrap(clientCheckboxes(in: hosting).first).performClick(nil)
            XCTAssertTrue(says("Changes here are for the folder Fiction", in: hosting), "\(words(in: hosting))")
            XCTAssertFalse(reader.keepsOwnPlayback)
        }
    }

    /// The speed set in the sheet of a book that follows its folder is the
    /// folder's, as the sheet says.
    func testTheSheetsSpeedIsTheFolders() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let reader = shelf.open()
        try withSheet(of: reader) { hosting in
            let speed = try XCTUnwrap(clientSliders(in: hosting).first { $0.label == "Speed" }, clientDump(in: hosting))
            speed.doubleValue = 350
            XCTAssertTrue(
                waitUntil { shelf.library.playbackScope(of: shelf.place)?.speech?.speed == 350 },
                "\(String(describing: shelf.library.playbackScope(of: shelf.place)))"
            )
            XCTAssertFalse(reader.keepsOwnPlayback)
        }
    }

    /// An audiobook's sheet has the same line and switch, in the words of its
    /// own two settings.
    func testAnAudiobooksSheetNamesItsSpeedAndPitch() throws {
        let shelf = try Shelf(self, .audio, scope: PlaybackScope(audio: PlaybackChoices(speed: 1.5)))
        let reader = shelf.open()
        try withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Changes here are for the folder Fiction", in: hosting), clientDump(in: hosting))
            XCTAssertEqual(clientCheckboxes(in: hosting).map(\.label), ["This book has its own audio speed and pitch"])
            XCTAssertTrue(says("Audio Settings", in: hosting), "\(words(in: hosting))")
            assertNoReset(in: hosting, isAudioBook: true)
        }
    }

    /// Where no place around the book has settings of its own, the sheet is
    /// as it was: no line, no switch, and Reset for a book that has its own.
    func testWithNoSuchPlaceTheSheetIsAsItWas() throws {
        // The folder's settings are for audiobooks alone, and this is none.
        let shelf = try Shelf(self, scope: PlaybackScope(audio: PlaybackChoices(speed: 1.5)))
        let reader = shelf.open()
        reader.stepSpeed(forward: true)
        try withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Voice & Speed for This Book", in: hosting), clientDump(in: hosting))
            XCTAssertEqual(clientCheckboxes(in: hosting).map(\.label), [])
            XCTAssertFalse(words(in: hosting).contains { $0.hasPrefix("Changes here") }, "\(words(in: hosting))")
            let reset = BookSettingsWording.resetLabel(isAudioBook: false)
            XCTAssertTrue(clientControls(in: hosting).contains { $0.label == reset }, clientDump(in: hosting))
        }
    }

    /// Fails if the sheet has a Reset button: the switch does what it did.
    private func assertNoReset(
        in hosting: NSView, isAudioBook: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) {
        let reset = BookSettingsWording.resetLabel(isAudioBook: isAudioBook, audioDefault: 1.2, pitchDefault: 0.9)
        XCTAssertFalse(
            clientControls(in: hosting).contains { $0.label == reset }, "Reset stands beside the switch", file: file, line: line
        )
    }
}
