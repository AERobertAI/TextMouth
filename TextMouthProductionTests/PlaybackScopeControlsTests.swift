import SwiftUI
import XCTest
@testable import TextMouth

/// The controls of a place's own voice, speed, and pitch as the Mac draws them
/// (FR23), read and pressed as VoiceOver does, and the Reading List's sheet,
/// which holds nothing else. What each control shows and saves is tested as
/// plain values in `PlaybackScopeModelTests`.
@MainActor
final class PlaybackScopeControlsTests: XCTestCase {

    /// Preferences with a global speed of 180 words per minute.
    private func makeDefaults() -> UserDefaults {
        let defaults = makeSandboxedPreferences("PlaybackScopeControls")
        defaults.set(180, forKey: SettingsPolicy.wordsPerMinute.key)
        return defaults
    }

    /// Hosts the controls of the shelf's folder, once its two switches are
    /// drawn. The catalog lists no voice, so no test asks the speech service.
    private func withControls(of shelf: PlaybackScopeShelf, _ body: (NSView) throws -> Void) rethrows {
        let controls = PlaybackScopeControls(
            place: shelf.place, library: shelf.library, defaults: makeDefaults(), catalog: VoiceCatalog(listVoices: { [] })
        )
        try withHostedView(
            controls.frame(width: 460, height: 560, alignment: .topLeading), size: NSSize(width: 460, height: 560),
            until: { self.clientCheckboxes(in: $0).count == 2 }, body
        )
    }

    /// Whether `condition` comes to hold as the hosted view is laid out anew.
    private func comes(_ hosting: NSView, _ condition: () -> Bool) -> Bool {
        waitUntil(timeout: 10) {
            hosting.layoutSubtreeIfNeeded()
            return condition()
        }
    }

    /// Everything the hosted view says, whichever of an element's attributes
    /// holds the words.
    private func words(in hosting: NSView) -> [String] {
        clientElements(in: hosting).flatMap(\.spokenTexts)
    }

    /// The switch shows its settings while it is on: the voice, once the
    /// voices are listed, and the sliders, which say that the global setting
    /// counts until one is moved. Moving one saves it for the folder.
    func testTheSwitchShowsTheSettingsAndASliderSavesItsOwn() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope())
        try withControls(of: shelf) { hosting in
            let switches = clientCheckboxes(in: hosting)
            XCTAssertEqual(switches.map(\.label), [
                "This folder has its own voice, speed, and pitch", "This folder has its own audio speed and pitch",
            ])
            XCTAssertEqual(switches.map(\.state), [.off, .off])
            XCTAssertEqual(
                switches.first?.control.accessibilityHelp(),
                "They count for every book in this folder, and in the folders inside it, that has none of its own"
            )
            XCTAssertTrue(clientSliders(in: hosting).isEmpty, "a slider while the folder has no settings of its own")

            switches.first?.performClick(nil)
            XCTAssertTrue(
                comes(hosting) {
                    clientSliders(in: hosting).map(\.label) == ["Speed", "Pitch"]
                        && clientPopUps(in: hosting).map(\.label) == ["Voice language filter", "Voice"]
                },
                clientDump(in: hosting)
            )
            XCTAssertEqual(
                clientPopUps(in: hosting).last?.titleOfSelectedItem, "Use the global setting (the system's default voice)"
            )
            let speed = try XCTUnwrap(clientSliders(in: hosting).first)
            XCTAssertEqual(speed.doubleValue, 180)
            XCTAssertEqual(speed.control.accessibilityValueDescription(), "180 words per minute, the global setting")

            speed.doubleValue = 300
            XCTAssertTrue(
                comes(hosting) { shelf.library.playbackScope(of: shelf.place)?.speech == PlaybackChoices(speed: 300) },
                "\(String(describing: shelf.library.playbackScope(of: shelf.place)))"
            )
            XCTAssertTrue(
                comes(hosting) {
                    clientSliders(in: hosting).first?.control.accessibilityValueDescription() == "300 words per minute"
                },
                clientDump(in: hosting)
            )

            clientCheckboxes(in: hosting).first?.performClick(nil)
            XCTAssertTrue(comes(hosting) { clientSliders(in: hosting).isEmpty }, clientDump(in: hosting))
            XCTAssertNil(shelf.library.playbackScope(of: shelf.place))
        }
    }

    /// While a book keeps a speed of its own, a line counts it and a button
    /// offers to remove it; once no book does any more, both go.
    func testTheBooksThatKeepTheirOwnAreCountedWhileThereAreAny() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        shelf.library.updateLocalVoiceAndSpeed(bookID: shelf.book.id, voiceID: nil, wpm: 250, pitch: nil)
        withControls(of: shelf) { hosting in
            let line = "With settings of their own: 1 book"
            XCTAssertTrue(comes(hosting) { words(in: hosting).contains(line) }, clientDump(in: hosting))
            let remove = clientControls(in: hosting).first { $0.label == "Remove Their Own Settings…" }
            XCTAssertEqual(remove?.isEnabled, true, clientDump(in: hosting))

            XCTAssertEqual(shelf.library.removeOwnPlayback(ofBooks: [shelf.book.id]).count, 1)
            XCTAssertTrue(comes(hosting) { !words(in: hosting).contains(line) }, clientDump(in: hosting))
            XCTAssertFalse(clientControls(in: hosting).contains { $0.label == "Remove Their Own Settings…" })
        }
    }

    // MARK: - Reading List Settings

    /// The Mac's Reading List Settings has its heading and the list's own two
    /// switches, which save for the list; Return and Escape both press Done.
    func testReadingListSettingsHoldsTheListsSwitches() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope())
        var dones = 0
        let sheet = ReadingListSettingsSheet(library: shelf.library, defaults: makeDefaults(), onDone: { dones += 1 })
        try withHostedView(sheet, size: NSSize(width: 480, height: 420), until: {
            self.clientCheckboxes(in: $0).count == 2
        }) { hosting in
            XCTAssertTrue(words(in: hosting).contains("Reading List Settings"), clientDump(in: hosting))
            XCTAssertEqual(clientCheckboxes(in: hosting).map(\.label), [
                "The Reading List has its own voice, speed, and pitch", "The Reading List has its own audio speed and pitch",
            ])
            clientCheckboxes(in: hosting).last?.performClick(nil)
            XCTAssertTrue(
                comes(hosting) { shelf.library.readingList.playbackScope == PlaybackScope(audio: PlaybackChoices()) },
                "\(String(describing: shelf.library.readingList.playbackScope))"
            )

            guard pressKeyEquivalent(.escape, in: hosting) else {
                throw XCTSkip("This macOS hands an offscreen window no key equivalents")
            }
            XCTAssertEqual(dones, 1, "Escape did not press Done")
            XCTAssertTrue(pressKeyEquivalent(.return, in: hosting), "nothing took Return")
            XCTAssertEqual(dones, 2, "Return did not press Done")
        }
    }
}
