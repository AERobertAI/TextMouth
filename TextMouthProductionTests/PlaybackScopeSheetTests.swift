import ApplicationServices
import SwiftUI
import XCTest
@testable import TextMouth

/// Book Settings (FR112) where a place around the book has a voice, speed, or
/// pitch of its own (FR23), read and pressed as VoiceOver does: whose settings
/// it changes, and the switch that lets the book keep its own.
@MainActor
final class PlaybackScopeSheetTests: XCTestCase {
    private typealias Shelf = PlaybackScopeShelf

    /// Hosts the Mac's sheet of `reader`'s book, once its controls are drawn.
    private func withSheet(of reader: ReaderViewModel, _ body: (NSView) throws -> Void) rethrows {
        try withHostedView(
            ReaderBookSettingsSheet(viewModel: reader), size: NSSize(width: 480, height: 600),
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
    /// book's; turned off, they are the folder's again. The voice, where
    /// VoiceOver lands below that line, says whose they are too.
    func testTheSheetSaysWhoseSettingsItChangesAndLetsTheBookKeepItsOwn() throws {
        let shelf = try Shelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let reader = shelf.open()
        try withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Changes here are for the folder Fiction", in: hosting), clientDump(in: hosting))
            XCTAssertEqual(try voiceHint(in: hosting), "Changes here are for the folder Fiction")
            let own = try XCTUnwrap(clientCheckboxes(in: hosting).first, clientDump(in: hosting))
            XCTAssertEqual(own.label, "This book has its own voice, speed, and pitch")
            XCTAssertEqual(own.state, .off)
            XCTAssertEqual(
                own.control.accessibilityHelp(), "While it is off, the book follows its feed, its folder, or the Reading List"
            )
            assertNoReset(in: hosting)

            own.performClick(nil)
            XCTAssertTrue(says("Changes here are for this book only", in: hosting), "\(words(in: hosting))")
            XCTAssertTrue(waitUntil(timeout: 10) { (try? self.voiceHint(in: hosting)) == "Changes here are for this book only" })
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
        withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Changes here are for the folder Fiction", in: hosting), clientDump(in: hosting))
            XCTAssertEqual(clientCheckboxes(in: hosting).map(\.label), ["This book has its own audio speed and pitch"])
            let speed = clientSliders(in: hosting).first { $0.label == "Audio speed" }
            XCTAssertEqual(
                speed?.control.text(kAXHelpAttribute),
                "Changes here are for the folder Fiction. Changes the speed in steps of 0.05 times", "VoiceOver lands here, below the line"
            )
            assertNoReset(in: hosting, isAudioBook: true)
        }
    }

    /// Where no place around the book has settings of its own there is no line
    /// and no switch, and Reset has the switch's place.
    func testWithNoSuchPlaceTheSheetHasResetAndNoSwitch() throws {
        // The folder's settings are for audiobooks alone, and this is none.
        let shelf = try Shelf(self, scope: PlaybackScope(audio: PlaybackChoices(speed: 1.5)))
        let reader = shelf.open()
        reader.stepSpeed(forward: true)
        withSheet(of: reader) { hosting in
            XCTAssertTrue(says("Voice and Speed", in: hosting), clientDump(in: hosting))
            XCTAssertEqual(clientCheckboxes(in: hosting).map(\.label), [])
            XCTAssertFalse(words(in: hosting).contains { $0.hasPrefix("Changes here") }, "\(words(in: hosting))")
            let reset = BookSettingsWording.resetLabel(isAudioBook: false)
            XCTAssertTrue(clientControls(in: hosting).contains { $0.label == reset }, clientDump(in: hosting))
        }
    }

    /// What VoiceOver says after the voice: whose settings it changes.
    private func voiceHint(in hosting: NSView) throws -> String? {
        let voice = clientElements(in: hosting).first { $0.role == "AXPopUpButton" && $0.label == ReaderViewWording.selectVoiceLabel }
        return try XCTUnwrap(voice, clientDump(in: hosting)).text(kAXHelpAttribute)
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
