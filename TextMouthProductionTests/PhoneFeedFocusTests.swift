import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// `PhoneFeedFocusRequest` (FR53): where VoiceOver's focus goes once a feed
/// command has taken its row away, and when. A command confirmed in a sheet,
/// Move to Library…, changes the list under its sheet, where focus can't be
/// sent; so its request waits until the sheet has closed, and a cancelled
/// sheet forgets it. Plain values only, so the iPhone's unit bundle shares
/// this file and runs it in the iPhone app.
final class PhoneFeedFocusTests: XCTestCase {
    // MARK: - Fixtures

    /// The feed whose item the commands are run for.
    private let feedID = UUID()
    /// The item's name in its feed.
    private let itemID = "guid:ep-1"
    /// The row of the item's downloaded book, which the commands are run from.
    private let book = PhoneRowID.book(UUID())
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
}
