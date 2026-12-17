import XCTest
@testable import TextMouth

/// Which Book Information the iPhone opens (FU62): the Library's command and
/// the reader's button both ask `PhoneBookInfoKind`, and an episode or article
/// in its feed gets the Mac's read-only details, with nothing to edit and no
/// switch that writes into its file, while a book of the listener's own keeps
/// its editor. The kind is plain and compiles on both apps, so both bundles
/// run this file; nothing here draws, plays, or speaks.
final class PhoneBookInfoKindTests: XCTestCase {
    // MARK: - Fixtures

    /// A link to an item of some feed.
    private var link: FeedBookLink { FeedBookLink(feedID: UUID(), itemID: "guid:368") }

    /// An episode in its feed, an audiobook in a package of its own.
    private var episode: Book {
        Book(title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb", feedLink: link)
    }

    /// An article in its feed, which may be an EPUB: the book whose editor offers
    /// to write the library's copy of the file.
    private var epubArticle: Book {
        Book(title: "Night trams", format: .epub, filePath: "/Night trams.epub", md5Hash: "", tmbDirectoryName: "Night trams.tmb", feedLink: link)
    }

    // MARK: - The Choice

    /// An episode or article in its feed gets the read-only details, whatever
    /// its format, and nothing in them is editable.
    func testAFeedItemGetsTheReadOnlyDetails() {
        for book in [episode, epubArticle] {
            let kind = PhoneBookInfoKind(of: book)
            XCTAssertEqual(kind, .readOnly, book.title)
            XCTAssertFalse(kind.offersEditing, "\(book.title) offers a change, and so a Save and the switch that writes its file")
        }
    }

    /// A book of the listener's own, of every format, gets the editor.
    func testABookOfTheListenersOwnGetsTheEditor() {
        let own: [Book] = [
            Book(title: "Field notes", format: .txt, filePath: "/notes.txt", md5Hash: ""),
            Book(title: "Dune", format: .epub, filePath: "/Dune.epub", md5Hash: "", tmbDirectoryName: "Dune.tmb"),
            Book(title: "Breakwater Soundings", format: .audio, filePath: "/Breakwater.m4a", md5Hash: "", tmbDirectoryName: "Breakwater.tmb"),
        ]
        for book in own {
            let kind = PhoneBookInfoKind(of: book)
            XCTAssertEqual(kind, .editable, book.title)
            XCTAssertTrue(kind.offersEditing, book.title)
        }
    }

    /// The choice is the Mac's own rule (`Book.hasReadOnlyBookInfo`), so the two
    /// apps never disagree.
    func testTheChoiceIsTheMacsRule() {
        let books = [episode, epubArticle, Book(title: "Field notes", format: .txt, filePath: "/notes.txt", md5Hash: "")]
        for book in books {
            XCTAssertEqual(PhoneBookInfoKind(of: book) == .readOnly, book.hasReadOnlyBookInfo, book.title)
        }
    }

    /// Move to Library… makes an episode a book of the listener's own, which
    /// clears its link: from then on its Book Information is the editor.
    func testAFeedItemMovedToTheLibraryGetsTheEditor() {
        var moved = episode
        XCTAssertEqual(PhoneBookInfoKind(of: moved), .readOnly)
        moved.feedLink = nil
        XCTAssertEqual(PhoneBookInfoKind(of: moved), .editable)
    }
}
