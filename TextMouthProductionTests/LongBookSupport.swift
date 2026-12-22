import Foundation
import TextMouthParsers
import XCTest
@testable import TextMouth

/// A book with very many headings and bookmarks, for the tests of both apps' long lists (B221). The iPhone's tests compile this
/// file too.
extension XCTestCase {
    /// A reader of a made-up book of `parts` parts, each a chapter with a heading of level 1 and 99 pages with one of level 3,
    /// open at the heading numbered `place` from 0, with bookmarks at its first `bookmarks` headings. The book has no file, so
    /// nothing plays.
    @MainActor
    func makeLongBookReader(parts: Int = 30, openAt place: Int = 0, bookmarks: Int = 0) -> ReaderViewModel {
        let chapters = (1...parts).map { part in
            var (text, headings) = ("", [Heading]())
            for page in 0..<100 {
                let name = page == 0 ? "Part \(part)" : "Page \(page) of part \(part)"
                headings.append(Heading(level: page == 0 ? 1 : 3, text: name, characterOffset: text.utf16.count))
                text += "\(name)\nA few words stand on this page.\n"
            }
            return Chapter(title: "Part \(part)", text: text, headings: headings)
        }
        /// Three characters into the heading numbered `index`.
        func position(_ index: Int) -> (chapter: Int, offset: Int) {
            (index / 100, chapters[index / 100].headings[index % 100].characterOffset + 3)
        }
        let start = position(place)
        let book = Book(
            title: "Many Pages",
            format: .txt,
            filePath: TextMouthPaths.root.appendingPathComponent("missing-\(UUID().uuidString).txt").path,
            md5Hash: UUID().uuidString,
            readingPosition: ReadingPosition(chapterIndex: start.chapter, characterOffset: start.offset),
            bookmarks: (0..<bookmarks).map {
                Bookmark(number: $0 + 1, chapterIndex: position($0).chapter, characterOffset: position($0).offset)
            }
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("long-list")
        )
        settings.autoPlayOnNavigate = false
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings, notificationCenter: NotificationCenter()
        )
        // Nothing here plays, but a test that calls this may.
        reader.silenceSpeechForTesting()
        // The load finds no file; the book's words are given after it.
        _ = eventually(within: 10) { !reader.isLoading }
        reader.content = DocumentContent(title: "Many Pages", author: "Tester", chapters: chapters)
        // A load shows the reading place once the words are there, and the sheets open at the place shown.
        reader.refreshPlaybackUI()
        return reader
    }
}
