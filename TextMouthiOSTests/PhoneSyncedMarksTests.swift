import UIKit
import XCTest
@testable import TextMouth

/// The iPhone's Bookmarks sheet while a sync brings what another device did (B214).
@MainActor
final class PhoneSyncedMarksTests: XCTestCase {
    /// The most seconds the sheet may take to show a change, on a busy simulator too.
    private static let patience: TimeInterval = 30

    /// A bookmark added on another device is listed at its place in the book, and one deleted there leaves the list. The row
    /// after both, where VoiceOver may be, stays the same element. The sheet once kept the rows it had opened with.
    func testTheListFollowsAnotherDevice() throws {
        let reader = makeLongBookReader(openAt: 3, bookmarks: 5)
        defer { reader.close() }
        let window = try phoneWindow(showing: PhoneBookmarksSheet(reader: reader, farewell: PhoneSheetFarewell()) {})
        defer { window.isHidden = true }
        XCTAssertTrue(eventually(within: Self.patience) { rows(in: window) == 5 }, "The sheet opened with \(rows(in: window)) rows")
        let fourth = try XCTUnwrap(cell(at: 3, in: window))

        let marks = reader.bookmarks
        let added = Bookmark(number: 6, chapterIndex: 0, characterOffset: 0)
        // The new one lies first in the book; then the one after it is deleted.
        for (merged, place) in [([added] + marks, 4), ([added] + marks.dropFirst(), 3)] {
            reader.libraryViewModel.updateBook(id: reader.book.id) { $0.bookmarks = merged }
            let state = try XCTUnwrap(reader.libraryViewModel.bookByID(reader.book.id)).readingState
            reader.libraryViewModel.syncedReadingStates.send(SyncedReadingState(bookID: reader.book.id, state: state, device: "Mac"))
            XCTAssertTrue(eventually(within: Self.patience) { rows(in: window) == merged.count }, "\(rows(in: window)) rows of \(merged.count)")
            XCTAssertTrue(eventually(within: Self.patience) { cell(at: place, in: window) === fourth }, "The fourth bookmark has a new element")
        }
    }

    /// How many bookmarks the list in `window` holds.
    private func rows(in window: UIWindow) -> Int {
        guard let list = collection(in: window), list.numberOfSections > 0 else { return 0 }
        return list.numberOfItems(inSection: 0)
    }

    /// The list's row numbered `index`, from 0, if it is made.
    private func cell(at index: Int, in window: UIWindow) -> UICollectionViewCell? {
        collection(in: window)?.cellForItem(at: IndexPath(item: index, section: 0))
    }
}
