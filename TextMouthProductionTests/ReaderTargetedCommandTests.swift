import AppKit
import XCTest
@testable import TextMouth

/// The reader's window commands (Play / Pause, skips, headings, bookmarks,
/// Where Am I?, Speak Info, and the rest) are each taken only by the reader
/// they are for (`ReaderViewModel.onTargetedCommand`, R96): a key carries the
/// window it was pressed in, and a command for another window does nothing
/// here. Nothing is spoken aloud: announcements are captured
/// (`AnnouncementCapture`), and only the silent commands are sent to the
/// window that should take them.
@MainActor
final class ReaderTargetedCommandTests: XCTestCase {

    /// Every window command a reader takes through `onTargetedCommand`:
    /// 23 names; the Where Am I? and Speak Info pairs each share one
    /// subscription, so they are 21 calls.
    private static let windowCommands: [Notification.Name] = [
        .togglePlayback, .releaseMediaControls, .skipForward, .skipBackward,
        .cycleForwardNavigationUnit, .cycleBackwardNavigationUnit, .increaseSpeed, .decreaseSpeed,
        .nextHeading, .previousHeading, .goToPage, .nextInReadingList, .previousInReadingList,
        .nextInFolder, .previousInFolder, .addBookmark, .nextBookmark, .previousBookmark,
        .whereAmI, .whereAmIFull, .speakInfo, .speakFullInfo, .copyReadingPosition,
    ]

    // MARK: - Routing

    /// A command whose window is no reader's reaches neither reader: nothing
    /// moves, nothing is said, nothing plays, Where Am I? does not begin, no
    /// bookmark is made, and the speed stays. Sent for every window command,
    /// Where Am I? and Speak Info each under both of their names, and checked
    /// after each one, so a command one reader took is named, and two
    /// opposite commands taken (Next and Previous Heading, Faster and Slower)
    /// cannot undo each other before the check.
    ///
    /// Each reader waits where every one of these commands, taken, changes
    /// what is compared (`putEveryCommandInReach(of:)`). From the start of a
    /// book with no bookmarks, Skip Back, Previous Heading, and the bookmark
    /// jumps had nowhere to go, and Play / Pause and Where Am I? changed
    /// nothing compared, so a reader that took one of them passed unseen.
    func testACommandForAnotherWindowDoesNothingInEitherReader() throws {
        let world = try makeIntegrationWorld("Targeted Command Stranger")
        // Captured from the start, so that the bookmarks the readers are
        // given below are not announced to VoiceOver.
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let first = try addReader(to: world, named: "First Book")
        let second = try addReader(to: world, named: "Second Book")
        try putEveryCommandInReach(of: first.reader)
        try putEveryCommandInReach(of: second.reader)
        let stranger = makeShortcutWindow(.library)

        for name in Self.windowCommands {
            let before = [State(of: first.reader), State(of: second.reader)]
            let spokenBefore = announcements.messages.count
            world.notifications.post(name: name, object: nil, userInfo: ["sourceWindow": stranger])
            XCTAssertEqual(
                [State(of: first.reader), State(of: second.reader)], before,
                "a reader took \(name.rawValue), sent for another window"
            )
            XCTAssertEqual(
                Array(announcements.messages.dropFirst(spokenBefore)), [],
                "a reader spoke for \(name.rawValue), sent for another window"
            )
        }
    }

    /// A command for one reader's window is taken by that reader and by no
    /// other: Next Heading moves the reader it was sent to, and both Speak
    /// Info names (one merged subscription) speak in it, the full one saying
    /// more than the brief one.
    func testACommandForOneWindowIsTakenByThatReaderAlone() throws {
        let world = try makeIntegrationWorld("Targeted Command Own Window")
        let first = try addReader(to: world, named: "First Book")
        let second = try addReader(to: world, named: "Second Book")
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let secondBefore = State(of: second.reader)
        let firstStart = State(of: first.reader).place

        world.notifications.post(name: .nextHeading, object: nil, userInfo: ["sourceWindow": first.window])
        XCTAssertNotEqual(State(of: first.reader).place, firstStart, "Next Heading did not move the reader it was for")
        XCTAssertEqual(first.reader.lastAnnouncement, "Heading: Second Part")

        world.notifications.post(name: .speakInfo, object: nil, userInfo: ["sourceWindow": first.window])
        let brief = try XCTUnwrap(first.reader.lastAnnouncement)
        XCTAssertTrue(brief.hasPrefix("First Book. "), brief)
        world.notifications.post(name: .speakFullInfo, object: nil, userInfo: ["sourceWindow": first.window])
        let full = try XCTUnwrap(first.reader.lastAnnouncement)
        XCTAssertTrue(full.hasPrefix(String(brief.dropLast())), "the full information begins with the brief: \(full)")
        XCTAssertGreaterThan(full.count, brief.count)

        XCTAssertEqual(State(of: second.reader), secondBefore, "the other reader took a command that was not its own")
    }

    // MARK: - Fixtures

    /// What a command could change in a reader, for comparing before and
    /// after. Each is read where the command changes it at once: playback
    /// from the speech service (`isPlaybackUnderWay`), as
    /// `isCurrentlyPlaying` follows it only on the main queue's next turn,
    /// and the bookmarks from the reader's own list, as the book's copy
    /// (`book.bookmarks`) does not change when the reader adds one.
    private struct State: Equatable {
        /// Where the reader is, as "chapter:offset".
        let place: String
        let lastAnnouncement: String?
        let isPlaybackUnderWay: Bool
        let isWhereAmISpeaking: Bool
        let bookmarkCount: Int
        let wordsPerMinute: Double

        @MainActor
        init(of reader: ReaderViewModel) {
            place = "\(reader.currentChapterIndex):\(reader.currentCharacterOffset)"
            lastAnnouncement = reader.lastAnnouncement
            isPlaybackUnderWay = reader.isPlaybackUnderWay
            isWhereAmISpeaking = reader.isWhereAmISpeaking
            bookmarkCount = reader.bookmarks.count
            wordsPerMinute = reader.speechService.wordsPerMinute
        }
    }

    /// A reader, its book, and the window it belongs to.
    private struct Fixture {
        let reader: ReaderViewModel
        let window: NSWindow
    }

    /// Imports a Markdown book titled `name` with two headings into `world`,
    /// opens a loaded reader on it, and gives the reader a reader-kind window
    /// as its host.
    private func addReader(to world: IntegrationWorld, named name: String) throws -> Fixture {
        let source = try makeSandboxDirectory("Targeted Command Source \(name)").appendingPathComponent("\(name).md")
        try Data("# \(name)\n\nOne two three four five.\n\n# Second Part\n\nSix seven eight nine ten.\n".utf8).write(to: source)
        let book = try world.importBook(from: source)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let window = makeShortcutWindow(.reader)
        reader.hostWindow = window
        return Fixture(reader: reader, window: window)
    }

    /// Leaves `reader` on "three", in its first heading's part, with a
    /// bookmark before it, on "One", and one after it, on "Six": from there
    /// both skips, both heading jumps, and both bookmark jumps have somewhere
    /// to go, so every window command, taken, changes its `State`.
    private func putEveryCommandInReach(of reader: ReaderViewModel) throws {
        let text = try XCTUnwrap(reader.content?.chapters.first?.text) as NSString
        // Where `word` begins in the book's text, in UTF-16 units, as the
        // reader counts its place.
        func place(of word: String) throws -> Int {
            let location = text.range(of: word).location
            return try XCTUnwrap(location == NSNotFound ? nil : location, "the book has no \"\(word)\"")
        }
        for word in ["One", "Six"] {
            reader.navigateTo(chapterIndex: 0, characterOffset: try place(of: word))
            reader.addBookmarkAtCurrentPosition()
        }
        reader.navigateTo(chapterIndex: 0, characterOffset: try place(of: "three"))
        XCTAssertEqual(reader.bookmarks.count, 2, "the reader was not given its two bookmarks")
        XCTAssertEqual(reader.currentCharacterOffset, try place(of: "three"), "the reader is not on \"three\"")
    }
}
