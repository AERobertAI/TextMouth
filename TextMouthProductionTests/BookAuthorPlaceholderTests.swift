import XCTest
import TextMouthBase
@testable import TextMouth
@testable import TextMouthParsers

/// The one placeholder for an author nothing named, `Book.unknownAuthor`,
/// and the one test of whether a book's author is still it.
final class BookAuthorPlaceholderTests: XCTestCase {
    /// A book made without an author is listed under the placeholder, the
    /// word every import, parser, and recording has always written.
    func testABookMadeWithoutAnAuthorIsListedUnderThePlaceholder() {
        let book = Book(title: "Loose Pages", format: .txt, filePath: "/tmp/loose-pages.txt", md5Hash: "hash")

        XCTAssertEqual(book.author, Book.unknownAuthor)
        XCTAssertEqual(Book.unknownAuthor, "Unknown")
    }

    /// The placeholder and an empty author both count as no author; a name,
    /// or any other word, does not.
    func testThePlaceholderAndAnEmptyAuthorCountAsNoAuthor() {
        XCTAssertTrue(Book.isUnknownAuthor(""))
        XCTAssertTrue(Book.isUnknownAuthor(Book.unknownAuthor))
        XCTAssertFalse(Book.isUnknownAuthor("Ottoline Pryce-Mbeki"))
        XCTAssertFalse(Book.isUnknownAuthor("Anonymous"))
    }

    /// The placeholder is stored in English. What a listener hears of a book without an author, in Recently Deleted, Find
    /// Duplicate Books and Book Settings, is the interface language's own word.
    @MainActor
    func testABookWithoutAnAuthorIsDescribedInTheInterfaceLanguage() {
        let book = Book(title: "Loose Pages", format: .txt, filePath: "/tmp/loose-pages.txt", md5Hash: "hash")
        let record = RecentlyDeleted.Record(book: book, folderID: nil, relativePath: "loose-pages.txt", removed: .now)
        InterfaceLanguage.withScope(language: "de", region: "DE") {
            let word = Book.displayAuthor(Book.unknownAuthor)
            XCTAssertNotEqual(word, Book.unknownAuthor)
            for words in [
                RecentlyDeletedWording.row(RecentlyDeleted.Entry(id: UUID(), record: record), at: .now),
                DuplicateFinderWording.bookLabel(book, isTranscribed: false),
                BookSettingsLayout(of: book, info: .simple).facts.map(\.value).joined(separator: "; "),
            ] {
                XCTAssertTrue(words.contains(word), words)
                XCTAssertFalse(words.contains(Book.unknownAuthor), words)
            }
        }
    }
}
