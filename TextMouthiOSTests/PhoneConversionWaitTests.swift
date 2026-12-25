import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// A Play that waits for its book's audio to be converted (FU81), when the
/// iPhone's audio is taken away meanwhile, as by a phone call: the book must
/// not begin to speak by itself. `ReaderConversionWaitTests`, on the Mac, has
/// everything else that keeps it from starting.
///
/// Nothing is converted, decoded, or heard: the book's file is a movie header
/// that says it holds Opus, the conversion is a stand-in that waits for the
/// test, and the reader's audio session is never made active.
@MainActor
final class PhoneConversionWaitTests: XCTestCase {
    /// A reader whose Play waits for a conversion, and what lets that end.
    private struct Scene {
        let reader: ReaderViewModel
        let library: LibraryViewModel
        /// Has the conversion end, with the book converted.
        let finish: () -> Void
    }

    /// Opens "Slipway", an audiobook being converted, and presses Play, which
    /// waits.
    private func makeWaitingScene() throws -> Scene {
        let file = try makeSandboxDirectory("phone-conversion-wait").appendingPathComponent("Slipway.m4a")
        try Data(MPEG4TestFile.header(MPEG4TestFile.opus())).write(to: file)
        let book = Book(title: "Slipway", format: .audio, filePath: file.path, md5Hash: UUID().uuidString)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])

        let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        let conversion = library.oggConversion
        conversion.enqueue(bookID: book.id) {
            conversion.begin(bookID: book.id, title: book.title, tracks: 1)
            for await _ in gate { break }
            conversion.end(bookID: book.id, isConverted: true)
            return .converted(tracks: 1)
        }

        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: SettingsViewModel(initializeServices: false)
        )
        reader.content = DocumentContent(
            title: book.title, author: book.author, chapters: [Chapter(title: "Slipway", text: "The whole of the sound.", headings: [])]
        )
        reader.isLoading = false
        // As the app attaches each reader it opens, so the system's events reach it.
        PhoneAudioSession.shared.attach(reader)
        reader.phoneHooks.audioMayStart = { true }
        addTeardownBlock { @MainActor in
            opener.finish()
            reader.close()
        }
        reader.play()
        XCTAssertTrue(reader.isWaitingForConversion, "Play did not wait")
        XCTAssertTrue(reader.isCurrentlyPlaying)
        return Scene(reader: reader, library: library, finish: { opener.finish() })
    }

    /// Has the system say what it says as an interruption begins or ends.
    private func postInterruption(_ type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions = []) {
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: [
            AVAudioSessionInterruptionTypeKey: type.rawValue, AVAudioSessionInterruptionOptionKey: options.rawValue,
        ])
    }

    /// Waits until the conversion has ended, and checks that the book is
    /// paused at its place, with nothing given to the player.
    private func checkTheBookStaysPaused(_ scene: Scene, line: UInt = #line) async {
        let ended = await eventually(timeout: 10) { !scene.library.oggConversion.isConverting(scene.reader.book.id) }
        XCTAssertTrue(ended, "The conversion never ended", line: line)
        XCTAssertFalse(scene.reader.isWaitingForConversion, line: line)
        XCTAssertFalse(scene.reader.isPlaybackUnderWay, line: line)
        XCTAssertFalse(scene.reader.isCurrentlyPlaying, line: line)
        XCTAssertNil(scene.reader.audioPlaybackService.loadedURL, "The book started unasked", line: line)
        XCTAssertNil(scene.reader.errorMessage, line: line)
    }

    /// A phone call pauses the book that waits. Neither the call's end, which
    /// plays on a book that was heard, nor the conversion's starts it.
    func testACallDuringTheWaitLeavesTheBookPaused() async throws {
        let scene = try makeWaitingScene()

        postInterruption(.began)
        let isPaused = await eventually(timeout: 10) { !scene.reader.isWaitingForConversion }
        XCTAssertTrue(isPaused, "The call did not pause the book that waits")
        postInterruption(.ended, options: .shouldResume)
        let isOver = await eventually(timeout: 10) { !PhoneAudioSession.shared.isInterrupted }
        XCTAssertTrue(isOver)
        XCTAssertFalse(scene.reader.isPlaybackUnderWay, "The call's end started the book")

        scene.finish()
        await checkTheBookStaysPaused(scene)
    }

    /// Audio the system refuses as the conversion ends, as during a call that
    /// began before Play, leaves the book paused, ready for the next Play.
    func testAudioRefusedAtTheEndLeavesTheBookPaused() async throws {
        let scene = try makeWaitingScene()

        scene.reader.phoneHooks.audioMayStart = { false }
        scene.finish()

        await checkTheBookStaysPaused(scene)
    }
}
