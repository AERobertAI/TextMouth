import XCTest
@testable import TextMouth

/// Exercise the iPhone's actual list and command inputs on both platforms.
@MainActor
final class PhoneLibraryEditTests: XCTestCase {
    /// Only a book can start checked. Taps select and deselect, and the
    /// first escape consumes Edit Mode without clearing a folder's search.
    func testEntryTapsAndEscape() throws {
        let folder = BookFolder(name: "Travel")
        let book = PhoneLibraryFixture.book("Venice", in: folder.fullPath)
        let library = PhoneLibraryFixture.model(books: [book], folders: [folder])
        let location = LibraryLocation(category: .folders, folderPath: folder.fullPath)
        let rows = PhoneLibraryFixture.rows(of: library, at: location)
        rows.search(for: "Ven")
        XCTAssertFalse(rows.toggleCheck(book.id))
        rows.toggleEditing(selecting: folder.id)
        XCTAssertNil(rows.editBar)
        rows.toggleEditing(selecting: book.id)
        XCTAssertEqual(rows.editBar?.count, "Edit mode, 1 of 1 book selected")
        XCTAssertTrue(rows.toggleCheck(book.id))
        XCTAssertEqual(rows.editSelection, [])
        XCTAssertTrue(rows.toggleCheck(book.id))
        XCTAssertEqual(rows.editSelection, [book.id])
        XCTAssertTrue(rows.endEditing())
        XCTAssertNil(rows.editBar)
        XCTAssertEqual(rows.searchText, "Ven")
        XCTAssertEqual(rows.location, location)
        XCTAssertFalse(rows.endEditing())
    }

    /// A sort refresh keeps checks. Narrowing search drops hidden books for
    /// good, and changing view clears even a book the new view also lists.
    func testSelectAllSortSearchAndViewChanges() throws {
        let a = PhoneLibraryFixture.book("Almanac")
        let b = PhoneLibraryFixture.book("Venice")
        let folder = BookFolder(name: "Travel")
        let library = PhoneLibraryFixture.model(books: [b, a], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.toggleEditing()
        let bar = try XCTUnwrap(rows.editBar)
        XCTAssertEqual(bar.count, "Edit mode, 0 of 2 books selected")
        XCTAssertEqual(bar.selectAllLabel, "Select all 2 books")
        rows.selectAll(bar)
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [a.id, b.id])
        library.library.folderSortSettings[""] = FolderSortSetting(sortField: .title, sortAscending: false)
        rows.show(rows.location)
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [b.id, a.id])
        XCTAssertEqual(rows.editBar?.selectAllLabel, "Deselect all books")
        rows.selectAll(try XCTUnwrap(rows.editBar))
        XCTAssertEqual(rows.editSelection, [])
        rows.selectAll(bar)
        rows.search(for: "Venice")
        rows.search(for: "")
        XCTAssertEqual(rows.editSelection, [b.id])
        rows.show(LibraryLocation(category: .allItems, folderPath: ""))
        XCTAssertEqual(rows.editSelection, [])
        rows.search(for: "no such book")
        XCTAssertEqual(rows.editBar?.listed, [])
        XCTAssertEqual(rows.editBar?.deselects, false)
    }

    /// A reading list with books selected in reverse order still acts in
    /// list order. Its empty selection suggests Remove, except in search.
    func testReadingListUsesTheDisplayedOrderAndMembership() throws {
        let a = PhoneLibraryFixture.book("Atlas")
        let b = PhoneLibraryFixture.book("Venice")
        let c = PhoneLibraryFixture.book("Songs")
        let library = PhoneLibraryFixture.model(books: [a, b, c], readingList: [b.id, a.id])
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertNil(rows.editBar)
        rows.toggleEditing()
        XCTAssertEqual(rows.editBar?.readingList.first?.kind, .remove)
        XCTAssertTrue(rows.toggleCheck(a.id))
        XCTAssertTrue(rows.toggleCheck(b.id))
        XCTAssertEqual(rows.editBar?.selected.map(\.id), [b.id, a.id])
        rows.search(for: "Halvorsen")
        rows.selectAll(try XCTUnwrap(rows.editBar))
        let commands = try XCTUnwrap(rows.editBar?.readingList)
        XCTAssertEqual(commands.map(\.kind), [.add, .remove])
        XCTAssertEqual(commands.map { $0.books.map(\.id) }, [[c.id], [a.id, b.id]])
        rows.selectAll(try XCTUnwrap(rows.editBar))
        XCTAssertEqual(rows.editBar?.readingList.first?.kind, .add)
    }
}
