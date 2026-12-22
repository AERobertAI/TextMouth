import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// `PhoneFeedFocusRequest` (FR53): where VoiceOver's focus goes once a feed
/// command has taken its row away, and when. A command confirmed in a sheet,
/// Move to Library…, changes the list under its sheet, where focus can't be
/// sent; so its request waits until the sheet has closed, and a cancelled
/// sheet forgets it. The Library's row to return to from the reader is such a
/// request too. Plain values only, so the iPhone's unit bundle shares this
/// file and runs it in the iPhone app.
final class PhoneFeedFocusTests: XCTestCase {
    // MARK: - Fixtures

    /// The feed whose item the commands are run for.
    private let feedID = UUID()
    /// The item's name in its feed.
    private let itemID = "guid:ep-1"
    /// The item's downloaded book, and its row, which the commands are run from.
    private let bookID = UUID()
    private var book: PhoneRowID { .book(bookID) }
    /// The rows before and after it.
    private let before = PhoneRowID.book(UUID())
    private let after = PhoneRowID.book(UUID())

    /// The item's own row, which takes the book row's place once the download is deleted or moved.
    private var itemRow: PhoneRowID { .feedItem(feedID: feedID, itemID: itemID) }
    /// The list when a command is run.
    private var rows: [PhoneRowID] { [before, book, after] }

    /// The request `command` makes when run from the book's row.
    private func request(_ command: FeedItemCommand) -> PhoneFeedFocusRequest? {
        PhoneFeedFocusRequest.following(command, feedID: feedID, itemID: itemID, from: book, among: rows)
    }

    // MARK: - Which Commands Ask

    /// A command that takes its row away asks that focus follow it: Delete Download and Move to Library… to the item's
    /// own row, which takes the book row's place, Delete Episode… to a neighbor; any other command leaves its row, and
    /// asks for nothing. Only Move to Library…, which is confirmed in a sheet, waits for one.
    func testFocusFollowsARowACommandTakesAway() {
        XCTAssertEqual(request(.moveToLibrary), PhoneFeedFocusRequest(row: book, successor: itemRow, oldRows: rows, awaitsSheet: true))
        XCTAssertEqual(request(.deleteDownload), PhoneFeedFocusRequest(row: book, successor: itemRow, oldRows: rows))
        XCTAssertEqual(request(.deleteItem), PhoneFeedFocusRequest(row: book, successor: nil, oldRows: rows))
        XCTAssertEqual(request(.deleteDownload)?.awaitsSheet, false)
        XCTAssertEqual(request(.deleteItem)?.awaitsSheet, false)
        for command: FeedItemCommand in [.open, .download, .cancelDownload, .markPlayed, .markUnplayed, .showDescription, .showInFinder] {
            XCTAssertNil(request(command), "\(command)")
        }
    }

    // MARK: - A Command With No Sheet

    /// With no sheet to wait for, a row still listed waits, and a row that has gone gives focus at once: to the row
    /// that took its identity, else the row after it, else the row before it, else none.
    func testARequestWithNoSheetResolvesAsSoonAsItsRowHasGone() throws {
        let deleteDownload = try XCTUnwrap(request(.deleteDownload))
        XCTAssertEqual(deleteDownload.resolution(in: rows), .waiting, "focus moved with the row still listed")
        XCTAssertEqual(deleteDownload.resolution(in: [before, itemRow, after]), .focus(itemRow))

        let deleteItem = try XCTUnwrap(request(.deleteItem))
        XCTAssertEqual(deleteItem.resolution(in: [before, after]), .focus(after))
        XCTAssertEqual(deleteItem.resolution(in: [before]), .focus(before))
        XCTAssertEqual(deleteItem.resolution(in: []), .focus(nil), "an emptied list still holds the request")
        // A sheet's closing is nothing to a request that waits for none.
        XCTAssertEqual(deleteItem.afterSheetClosed(moved: false), deleteItem)
        XCTAssertEqual(deleteItem.afterSheetClosed(moved: true), deleteItem)
    }

    // MARK: - The Removal's Key

    /// Command-Delete asks for the focus the row's own Delete Download asks for: the episode's own row (B162). It asks for
    /// none from a row that doesn't offer that command, as the same book's in the Reading List, whose row offers the
    /// removal itself, and none for a book of no feed.
    func testTheRemovalsKeyAsksForTheFocusOfDeleteDownload() {
        let link = FeedBookLink(feedID: feedID, itemID: itemID)
        let episode = Book(id: bookID, title: "A map you can touch", format: .audio, filePath: "", md5Hash: "map", feedLink: link)
        let ordinary = Book(id: bookID, title: "Field Notes", format: .txt, filePath: "", md5Hash: "notes")
        /// The request once `removed` is deleted from a row offering `action`.
        func following(removalOf removed: Book, offering action: PhoneLibraryOffer.Action) -> PhoneFeedFocusRequest? {
            let commands = [PhoneLibraryOffer.Command(action: action, title: "Delete Download")]
            let row = PhoneRowValue(id: book, label: removed.title, title: removed.title, detail: nil, commands: commands)
            return PhoneFeedFocusRequest.following(removalOf: removed, from: row, among: rows)
        }

        XCTAssertEqual(
            following(removalOf: episode, offering: .feedItem(.deleteDownload)),
            PhoneFeedFocusRequest(row: book, successor: itemRow, oldRows: rows)
        )
        XCTAssertNil(following(removalOf: episode, offering: .remove))
        XCTAssertNil(following(removalOf: ordinary, offering: .feedItem(.deleteDownload)))
    }

    // MARK: - Move to Library…, Confirmed in a Sheet

    /// While Move to Library…'s sheet has yet to close, the request waits, though the move has already turned the book's
    /// row into the item's under the sheet: focus asked for then would be lost. Once the sheet has closed after a
    /// move, focus goes to the item's row.
    func testMoveToLibraryWaitsForItsSheetToClose() throws {
        let asked = try XCTUnwrap(request(.moveToLibrary))
        let moved = [before, itemRow, after]

        XCTAssertEqual(asked.resolution(in: rows), .waiting)
        XCTAssertEqual(asked.resolution(in: moved), .waiting, "focus was asked for under the sheet")

        let freed = try XCTUnwrap(asked.afterSheetClosed(moved: true), "a move forgot its request")
        XCTAssertFalse(freed.awaitsSheet)
        XCTAssertEqual(freed.resolution(in: moved), .focus(itemRow))
        // A list that follows the move a moment late still gets the request, as its rows change.
        XCTAssertEqual(freed.resolution(in: rows), .waiting)
        // An item that left the list with its book (a feed that lists only its newest) gives a neighbor.
        XCTAssertEqual(freed.resolution(in: [before, after]), .focus(after))
    }

    /// A cancelled sheet forgets the request, so a later change of the list, the download deleted by its feed's rule,
    /// say, never moves focus for a command that was not run.
    func testACancelledSheetForgetsTheRequest() throws {
        let asked = try XCTUnwrap(request(.moveToLibrary))

        XCTAssertNil(asked.afterSheetClosed(moved: false))
    }

    // MARK: - Back from the Reader

    /// The request the Library keeps while the item's book is open in the reader, from a list whose rows were `rows`.
    private func returning(_ rows: [PhoneRowID]) -> PhoneFeedFocusRequest? {
        PhoneFeedFocusRequest.returning(toBook: bookID, itemRow: itemRow, among: rows)
    }

    /// Back from a downloaded episode goes to its row: its book's while the download is here, and the item's own once the
    /// book was moved into the library from the reader (FR101) or a rule of the feed deleted the download, never to the
    /// episode after it. An episode that left the feed's list altogether gives the one after it.
    func testBackFromADownloadedEpisodeFollowsItsRow() throws {
        let left = try XCTUnwrap(returning(rows))

        XCTAssertEqual(left.rowOnReturn(in: rows), book)
        XCTAssertEqual(left.rowOnReturn(in: [before, itemRow, after]), itemRow, "Back left the episode that was open")
        XCTAssertEqual(left.rowOnReturn(in: [before, after]), after)
        XCTAssertNil(left.rowOnReturn(in: []), "a row was made up for an empty list")
    }

    /// The download of an episode heard to its end goes just after its reader is left (B206). VoiceOver, on the episode's
    /// row by then, stays with the episode as the row becomes the item's own. It is sent nowhere while the row is still
    /// listed, nor to another episode once this one has left the list.
    func testVoiceOverStaysWithAnEpisodeWhoseDownloadGoesAfterTheReturn() throws {
        let left = try XCTUnwrap(returning(rows))

        XCTAssertNil(left.heir(in: rows))
        XCTAssertEqual(left.heir(in: [before, itemRow, after]), itemRow)
        XCTAssertNil(left.heir(in: [before, after]))

        // An episode opened as "Not Downloaded" was left by the item's own row, which is listed again once the download has
        // gone. So the Library follows the row it returns to, by a request made then, and lands by the older one.
        let opened = try XCTUnwrap(returning([before, itemRow, after]))
        XCTAssertNil(opened.heir(in: [before, itemRow, after]))
        XCTAssertEqual(opened.rowOnReturn(in: [before, itemRow, after]), itemRow)
    }

    /// Back from an episode opened by the item's own row goes to that row while the list shows it, as for a book in the
    /// library, and to the book's row once the episode was downloaded to open it.
    func testBackFromAnItemOpenedByItsOwnRowFollowsIt() throws {
        let left = try XCTUnwrap(returning([before, itemRow, after]))

        XCTAssertEqual(left.rowOnReturn(in: [before, itemRow, after]), itemRow)
        XCTAssertEqual(left.rowOnReturn(in: rows), book, "Back left the episode that was downloaded and opened")
    }

    /// A book of no feed has its own row alone: once that has gone, the next row takes focus. And a list that shows the
    /// book by no row, as when a download from another folder opens over it, keeps nothing to return to, so focus is
    /// left where VoiceOver has it.
    func testBackFromABookWithNoRowHereAsksForNothing() throws {
        let ordinary = try XCTUnwrap(PhoneFeedFocusRequest.returning(toBook: bookID, itemRow: nil, among: rows))
        XCTAssertEqual(ordinary.rowOnReturn(in: rows), book)
        XCTAssertEqual(ordinary.rowOnReturn(in: [before, itemRow, after]), after)

        XCTAssertNil(returning([before, after]))
        XCTAssertNil(PhoneFeedFocusRequest.returning(toBook: bookID, itemRow: nil, among: [before, itemRow, after]))
    }
}
