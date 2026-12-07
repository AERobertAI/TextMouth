import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The book's text in a reader window (`ReaderBookContent`, FR78): the
/// switching command shows the other text in the same place and says which,
/// and an audiobook's text stays plain.
///
/// These tests make a real reader, which never plays. Until hosted tests
/// that make one are silenced for certain (B53), they run on GitHub only.
@MainActor
final class ReaderBookContentTests: XCTestCase {
    /// A reader of a loaded two-chapter book of `format`, on `settings`,
    /// hearing only a notification center of its own.
    private func makeReader(format: BookFormat, settings: SettingsViewModel) -> ReaderViewModel {
        let book = Book(
            title: "Book Content",
            format: format,
            filePath: "/tmp/\(UUID().uuidString)-book-content.txt",
            md5Hash: UUID().uuidString
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: settings,
            notificationCenter: NotificationCenter()
        )
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: [
            Chapter(title: "One", text: "First chapter. It has two sentences.\n\nAnd a second paragraph."),
            Chapter(title: "Two", text: "Second chapter."),
        ])
        reader.isLoading = false
        return reader
    }

    /// Settings of the test's own, on a sandboxed store.
    private func makeSettings() -> SettingsViewModel {
        SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("reader-book-content")
        )
    }

    /// The words announced since `count` announcements had been made.
    private func announced(since count: Int) -> [String] {
        VoiceOverAnnouncer.recordedAnnouncements.dropFirst(count).map(\.message)
    }

    /// Whether `view`'s window holds the formatted text's web view.
    private func showsWebView(_ view: NSView) -> Bool {
        !descendants(of: view, as: WKWebView.self).isEmpty
    }

    /// The command shows Formatted Text from Plain Text and from Hidden, and
    /// Plain Text from Formatted Text, each time in the text's own place and
    /// with its name announced.
    func testTheSwitchingCommandShowsTheOtherTextAndSaysWhich() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        let reader = makeReader(format: .txt, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.2)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertFalse(showsWebView(hosted.hostingView))

        var said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        XCTAssertEqual(announced(since: said), ["Formatted text"])
        XCTAssertTrue(showsWebView(hosted.hostingView), "the formatted text is not in the window")
        XCTAssertNotNil(reader.formattedText, "the reader does not know its formatted text")

        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .plain)
        XCTAssertEqual(announced(since: said), ["Plain text"])
        XCTAssertFalse(showsWebView(hosted.hostingView), "the formatted text stayed in the window")

        settings.bookContentMode = .hidden
        settle(hosted.hostingView, seconds: 0.2)
        said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.5)
        XCTAssertEqual(settings.bookContentMode, .formatted)
        XCTAssertEqual(announced(since: said), ["Formatted text"])
    }

    /// An audiobook shows the plain text area whatever the choice, and the
    /// command leaves the choice alone and says the text is plain.
    func testAnAudiobookStaysPlainAndTheCommandSaysSo() throws {
        try TestMachine.skipUnlessGitHubRunner("It makes a real reader, which hosted tests cannot yet be sure is silent (B53)")
        let settings = makeSettings()
        settings.bookContentMode = .formatted
        let reader = makeReader(format: .audio, settings: settings)
        let hosted = hostOffscreen(ReaderBookContent(viewModel: reader).frame(width: 700, height: 500), size: NSSize(width: 700, height: 500))
        defer { takeDown(hosted.window) }
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertFalse(showsWebView(hosted.hostingView), "an audiobook shows formatted text")

        let said = VoiceOverAnnouncer.recordedAnnouncements.count
        NotificationCenter.default.post(name: .switchBookContent, object: nil)
        settle(hosted.hostingView, seconds: 0.3)
        XCTAssertEqual(settings.bookContentMode, .formatted, "the command changed the choice from an audiobook")
        XCTAssertEqual(announced(since: said), ["Plain text"])
        XCTAssertFalse(showsWebView(hosted.hostingView))
    }
}
