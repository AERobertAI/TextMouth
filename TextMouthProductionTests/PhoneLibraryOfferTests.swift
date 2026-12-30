import XCTest
@testable import TextMouth
@testable import TextMouthExport

/// `PhoneLibraryOffer`: which commands a Library row has, in the spec's order,
/// under the Mac's names.
@MainActor
final class PhoneLibraryOfferTests: XCTestCase {
    /// A book outside the reading list, in no arranged order, offers Book
    /// Settings, Add to Reading List, Move to Folder..., Export..., and the
    /// removal, in that order, each by the Mac's name.
    func testABooksCommandsInOrder() {
        let commands = PhoneLibraryOffer.bookCommands(
            for: PhoneLibraryFixture.book("Dune"),
            isInReadingList: false,
            moves: nil,
            removal: PhoneLibraryFixture.phoneRemoval
        )

        XCTAssertEqual(commands.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .setPassword, .remove])
        XCTAssertEqual(
            commands.map(\.title),
            ["Book Settings", "Add to Reading List", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."]
        )
    }

    /// A book in the reading list offers Remove from Reading List instead,
    /// and Move Up and Move Down come before the removal where it can move.
    func testReadingListAndMoves() {
        let commands = PhoneLibraryOffer.bookCommands(
            for: PhoneLibraryFixture.book("Dune"),
            isInReadingList: true,
            moves: LibraryManualMoves(canMoveUp: true, canMoveDown: true),
            removal: PhoneLibraryFixture.phoneRemoval
        )

        XCTAssertEqual(
            commands.map(\.title),
            ["Book Settings", "Remove from Reading List", "Move to Folder...", "Export…", "Protect with Password…", "Move Up", "Move Down", "Remove from Library..."]
        )
    }

    /// With Confirm before removing a book off, the action is Remove.
    func testRemovalWithoutAskingSaysWhatItDoes() {
        let commands = PhoneLibraryOffer.bookCommands(
            for: PhoneLibraryFixture.book("Dune"),
            isInReadingList: false,
            moves: LibraryManualMoves(canMoveUp: false, canMoveDown: true),
            removal: RemovalPreferences(confirmsFirst: false, movesToTrash: false)
        )

        XCTAssertEqual(commands.last?.title, "Remove")
        XCTAssertEqual(commands.filter { $0.action == .moveUp }.count, 0)
        XCTAssertEqual(commands.filter { $0.action == .moveDown }.count, 1)
    }

    /// A folder offers its settings, Rename, Move, and Delete where the Mac offers Delete; the Export command comes with books in it.
    func testAFoldersCommands() {
        XCTAssertEqual(
            PhoneLibraryOffer.folderCommands(offersDelete: true).map(\.action),
            [.folderSettings, .renameFolder, .moveFolder, .deleteFolder]
        )
        XCTAssertEqual(
            PhoneLibraryOffer.folderCommands(offersDelete: false).map(\.title),
            ["Folder Settings", "Rename Folder...", "Move Folder..."]
        )
    }

    /// A feed folder in search results needs its feed's controls instead.
    func testFeedFolderOffersOnlyFeedSettings() {
        let commands = PhoneLibraryOffer.folderCommands(offersDelete: false, holdsFeed: true)
        XCTAssertEqual(commands.filter { $0.action == .folderSettings }.map(\.title), ["Feed Settings"])
        XCTAssertFalse(commands.contains { $0.title == "Folder Settings" })
    }

    /// A folder that holds books offers the Mac's Export command for them, after Move Folder... and before Delete
    /// Folder..., named by how many there are: "Export…" for one, "Export 12 Books…" for several (FR31, phase 3). A folder
    /// of no books offers none.
    func testAFolderOfBooksOffersExportInTheMacsWords() throws {
        let folder = BookFolder(name: "Minutes")
        /// Make the same offer the row passes on for each count.
        func commands(_ count: Int, delete: Bool = false) -> [PhoneLibraryOffer.Command] {
            PhoneLibraryOffer.folderCommands(offersDelete: delete, export: LibraryFolderExport.Offer(folder, count: count))
        }
        let offer = try XCTUnwrap(LibraryFolderExport.Offer(folder, count: 12))
        let dozen = commands(12, delete: true)
        XCTAssertEqual(
            dozen.map(\.action),
            [.folderSettings, .renameFolder, .moveFolder, .exportFolder(offer), .deleteFolder]
        )
        XCTAssertEqual(
            dozen.map(\.title),
            ["Folder Settings", "Rename Folder...", "Move Folder...", "Export 12 Books…", "Delete Folder..."]
        )
        XCTAssertEqual(commands(1).last?.title, "Export…")
        XCTAssertEqual(commands(0, delete: true).map(\.action), [.folderSettings, .renameFolder, .moveFolder, .deleteFolder])
        // The title is the Mac's own, for the count.
        XCTAssertEqual(commands(3).last?.title, BookExportWording.commandTitle(count: 3))
        // A command left in the rotor must never export unchecked books
        // after the listener enters Edit Mode.
        XCTAssertFalse(PhoneLibraryOffer.Action.exportFolder(offer).availableWhileEditing)
    }

    /// Commands are stored for every book. Their actions need to stay
    /// smaller than the folder offer, regardless of the device's word size.
    func testBookActionsDoNotReserveRoomForAFolderOffer() {
        XCTAssertLessThan(MemoryLayout<PhoneLibraryOffer.Action>.stride, MemoryLayout<LibraryFolderExport.Offer>.stride)
    }

    /// Each command is offered once, so its action identifies it.
    func testNoCommandTwice() {
        let commands = PhoneLibraryOffer.bookCommands(
            for: PhoneLibraryFixture.book("Dune"),
            isInReadingList: false,
            moves: LibraryManualMoves(canMoveUp: true, canMoveDown: true),
            removal: PhoneLibraryFixture.phoneRemoval
        )
        XCTAssertEqual(Set(commands.map(\.id)).count, commands.count)
    }

    /// The Library's one alert says the removal question about a book in the words the removal's own alert said, and
    /// a refusal of Remove Download (FR46) in the words the command gave: both through one alert, so the Library
    /// holds no more presentations under the screens pushed over it than it did.
    func testTheLibrarysOneAlertSaysEachOfItsTwoThings() {
        let book = PhoneLibraryFixture.book("Dune")
        let library = PhoneLibraryFixture.model(books: [book])
        let removal = PhoneLibraryAlert.removal(book)
        XCTAssertEqual(removal.title, PhoneRowWording.removalTitle(for: book))
        // The question follows sync, which takes the book out of the other devices' libraries too.
        for syncIsOn in [false, true] {
            XCTAssertEqual(removal.message(syncIsOn: syncIsOn, in: library), PhoneRowWording.removalMessage(syncIsOn: syncIsOn))
        }
        XCTAssertNotEqual(removal.message(syncIsOn: true, in: library), removal.message(syncIsOn: false, in: library))

        let refusal = LibraryCloudRefusal(title: "Download Kept", message: "The book is in use, so its download can't be removed.")
        let refused = PhoneLibraryAlert.removeDownloadRefused(refusal)
        XCTAssertEqual(refused.title, refusal.title)
        XCTAssertEqual(refused.message(syncIsOn: true, in: library), refusal.message)
        XCTAssertNotEqual(removal, refused)
    }
}
