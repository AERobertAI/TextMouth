import XCTest
@testable import TextMouth

/// `PhoneFolderVocabulary`: each word of the iPhone's folder sheets is read
/// from the Mac's own sheet, where it sits inline, so the two apps can't drift
/// apart. Each check builds the Mac's line from the phone's word, so a change
/// on either side fails it.
final class PhoneFolderVocabularyTests: XCTestCase {
    /// The Mac's folder sheets, `Views/Library/LibrarySheetViews.swift`.
    private static let sheetsPath = "Views/Library/LibrarySheetViews.swift"

    /// Checks one word: the phone's word is the Mac's static, and the Mac's
    /// source shows that static in the line `shown`, so a change on either
    /// side fails (FR34: the sheets say each word through a localized static).
    private func assertWord(_ phone: String, _ mac: String, shownIn source: String, as shown: String, line: UInt = #line) {
        XCTAssertEqual(phone, mac, shown, line: line)
        XCTAssertTrue(source.contains(shown), "The Mac no longer says \(shown)", line: line)
    }

    /// New Folder's words are the Mac's `NewFolderSheet`'s.
    func testNewFolderSaysWhatTheMacsSheetSays() throws {
        let mac = try Self.source(Self.sheetsPath)

        assertWord(PhoneFolderVocabulary.newFolderTitle, LibrarySheetWording.newFolderTitle, shownIn: mac,
                   as: "Text(LibrarySheetWording.newFolderTitle)")
        XCTAssertTrue(mac.contains(".navigationTitle(LibrarySheetWording.newFolderTitle)"))
        assertWord(PhoneFolderVocabulary.folderName, LibrarySheetWording.folderNameField, shownIn: mac,
                   as: "TextField(LibrarySheetWording.folderNameField, text: $folderName)")
        XCTAssertTrue(mac.contains(".accessibilityLabel(LibrarySheetWording.folderNameField)"))
        assertWord(PhoneFolderVocabulary.parentFolder, LibrarySheetWording.parentFolder, shownIn: mac,
                   as: "Picker(LibrarySheetWording.parentFolder, selection: $parentPath)")
        XCTAssertTrue(mac.contains(".accessibilityLabel(LibrarySheetWording.parentFolder)"))
        XCTAssertTrue(mac.contains("Button(CommonWording.cancel, action: onCancel)"))
        assertWord(PhoneFolderVocabulary.create, LibrarySheetWording.create, shownIn: mac,
                   as: "Button(LibrarySheetWording.create) {")
    }

    /// Rename Folder's words are the Mac's `RenameFolderSheet`'s.
    func testRenameFolderSaysWhatTheMacsSheetSays() throws {
        let mac = try Self.source(Self.sheetsPath)

        assertWord(PhoneFolderVocabulary.renameFolderTitle, LibrarySheetWording.renameFolderTitle, shownIn: mac,
                   as: "Text(LibrarySheetWording.renameFolderTitle)")
        XCTAssertTrue(mac.contains("TextField(LibrarySheetWording.folderNameField, text: $newName)"))
        assertWord(PhoneFolderVocabulary.newFolderName, LibrarySheetWording.newFolderNameLabel, shownIn: mac,
                   as: ".accessibilityLabel(LibrarySheetWording.newFolderNameLabel)")
        assertWord(PhoneFolderVocabulary.renamingFolder, LibrarySheetWording.renamingTheFolder, shownIn: mac,
                   as: "SheetWorkIndicator(label: LibrarySheetWording.renamingTheFolder)")
        let phone = try Self.source("Phone/PhoneFolderSheetModel.swift")
        XCTAssertTrue(phone.contains("case .renameFolder: return CommonWording.rename"))
        XCTAssertTrue(mac.contains("Button(CommonWording.rename) {"))
    }

    /// Each control uses the first word for Move Contents and the second for Move Folder.
    private func assertDestinationControls(_ mac: String) {
        XCTAssertTrue(mac.contains("private typealias Wording = LibrarySheetWording"))
        XCTAssertTrue(mac.contains("Text(contentsOnly ? Wording.moveContentsTitle(folder.name) : Wording.moveTitle(folderName: folder.name))"))
        XCTAssertTrue(mac.contains("Picker(contentsOnly ? Wording.moveContentsTo : Wording.newParentFolder, selection: $destination)"))
        XCTAssertTrue(mac.contains(".accessibilityLabel(contentsOnly ? Wording.destinationForContents : Wording.destinationParentFolder)"))
        XCTAssertTrue(mac.contains("SheetWorkIndicator(label: contentsOnly ? Wording.movingTheFoldersContents : Wording.movingTheFolder)"))
        XCTAssertTrue(mac.contains("Button(contentsOnly ? Wording.moveContentsAndDelete : Wording.move) {"))
    }

    /// Move Folder's words are the Mac's `MoveFolderToParentSheet`'s, its
    /// heading naming the folder as the Mac's does.
    func testMoveFolderSaysWhatTheMacsSheetSays() throws {
        let mac = try Self.source(Self.sheetsPath)
        assertDestinationControls(mac)
        XCTAssertTrue(mac.contains("contentsOnly: false, onConfirm: onMove, onCancel: onCancel"))

        XCTAssertEqual(LibrarySheetWording.moveTitle(folderName: "Fiction"), "Move \"Fiction\"")
        XCTAssertEqual(PhoneFolderVocabulary.moveFolderTitle(folderName: "Fiction"), LibrarySheetWording.moveTitle(folderName: "Fiction"))
        XCTAssertEqual(PhoneFolderVocabulary.newParentFolder, LibrarySheetWording.newParentFolder)
        XCTAssertEqual(PhoneFolderVocabulary.destinationParentFolder, LibrarySheetWording.destinationParentFolder)
        XCTAssertEqual(PhoneFolderVocabulary.movingFolder, LibrarySheetWording.movingTheFolder)
        XCTAssertEqual(PhoneFolderVocabulary.move, LibrarySheetWording.move)
    }

    /// Move to Folder's words are the Mac's `MoveFolderSheet`'s: its heading
    /// names one book and counts several, and its work says how many move.
    func testMoveToFolderSaysWhatTheMacsSheetSays() throws {
        let mac = try Self.source(Self.sheetsPath)

        XCTAssertTrue(mac.contains("return LibrarySheetWording.moveTitle(bookTitle: book.title)"))
        XCTAssertTrue(mac.contains("return LibrarySheetWording.moveTitle(count: books.count)"))
        XCTAssertEqual(PhoneFolderVocabulary.moveBooksTitle(titles: ["Dune"]), "Move \"Dune\"")
        XCTAssertEqual(PhoneFolderVocabulary.moveBooksTitle(titles: ["Dune", "Emma", "Kim"]), "Move 3 Books")
        XCTAssertEqual(LibrarySheetWording.moveTitle(bookTitle: "Dune"), "Move \"Dune\"")
        XCTAssertEqual(LibrarySheetWording.moveTitle(count: 3), "Move 3 Books")
        assertWord(PhoneFolderVocabulary.destination, LibrarySheetWording.destinationCaption, shownIn: mac,
                   as: "caption: LibrarySheetWording.destinationCaption,")
        assertWord(PhoneFolderVocabulary.destinationFolder, LibrarySheetWording.destinationFolderLabel, shownIn: mac,
                   as: "accessibilityLabel: LibrarySheetWording.destinationFolderLabel,")
        XCTAssertTrue(mac.contains("SheetWorkIndicator(label: LibrarySheetWording.movingBooks(count: books.count))"))
        XCTAssertEqual(PhoneFolderVocabulary.movingBooks(count: 1), "Moving 1 book...")
        XCTAssertEqual(PhoneFolderVocabulary.movingBooks(count: 3), "Moving 3 books...")
        XCTAssertEqual(LibrarySheetWording.movingBooks(count: 1), "Moving 1 book...")
        XCTAssertEqual(LibrarySheetWording.movingBooks(count: 3), "Moving 3 books...")
    }

    /// Move to Folder's New Folder... has the Mac's folder picker's words.
    func testMoveToFoldersNewFolderSaysWhatTheMacsPickerSays() throws {
        let mac = try Self.source(Self.sheetsPath)

        assertWord(PhoneFolderVocabulary.newFolderButton, LibrarySheetWording.newFolderButton, shownIn: mac,
                   as: "Button(LibrarySheetWording.newFolderButton) {")
        XCTAssertTrue(mac.contains("GroupBox(LibrarySheetWording.newFolderTitle) {"))
        XCTAssertTrue(mac.contains("TextField(LibrarySheetWording.folderNameField, text: $newFolderName)"))
        assertWord(PhoneFolderVocabulary.newFolderName, LibrarySheetWording.newFolderNameLabel, shownIn: mac,
                   as: ".accessibilityLabel(LibrarySheetWording.newFolderNameLabel)")
        XCTAssertTrue(mac.contains("Picker(LibrarySheetWording.parentFolder, selection: $newFolderParent)"))
        assertWord(PhoneFolderVocabulary.parentFolderForNewFolder, LibrarySheetWording.parentFolderForNewFolder, shownIn: mac,
                   as: ".accessibilityLabel(LibrarySheetWording.parentFolderForNewFolder)")
    }

    /// Only a Move sheet still open can confirm the folder just made in
    /// its New Folder sheet. Closing it never cancels creation itself.
    @MainActor
    func testDestinationConfirmationBelongsToTheMoveSheetThatAsked() async {
        let library = LibraryViewModel(initializeServices: false)
        var operations = PhoneFolderOperations.calling(library)
        operations.createFolder = { _, _ in .success(nil) }
        let move = PhoneFolderSheetModel(task: .moveBooks([]), library: library, operations: operations)
        let screen = SheetConfirmations()
        let poster = VoiceOverAnnouncer.poster
        let results = VoiceOverAnnouncer.results
        defer {
            VoiceOverAnnouncer.poster = poster
            VoiceOverAnnouncer.results = results
        }
        var heard: [String] = []
        VoiceOverAnnouncer.poster = { line, _ in heard.append(line.message) }
        VoiceOverAnnouncer.results = AnnouncementResults(reports: { false }, playing: { false })

        // The first sheet closes even before its answer returns. A second
        // visit to the same screen must not revive that first reply.
        let old = move.newFolderModel(confirmingIn: screen)
        old.name = "Invoices"
        screen.close()
        let made = await old.confirm()
        XCTAssertEqual(made, .createdFolder(path: "Invoices"))
        let current = move.newFolderModel(confirmingIn: screen)
        current.name = "Receipts"
        let next = await current.confirm()
        XCTAssertEqual(next, .createdFolder(path: "Receipts"))
        let delivered = await eventually(timeout: 5) { heard.contains { $0.contains("Receipts") } }
        XCTAssertTrue(delivered)
        XCTAssertEqual(heard, ["Folder Receipts created. Destination folder: Receipts."])
    }

    /// Delete Folder's question has the Mac's title and Move Contents Out, in
    /// the Library window, where the Mac asks it.
    func testDeleteFolderAsksWhatTheMacAsks() throws {
        let mac = try Self.source("Views/Library/LibraryView.swift")

        XCTAssertEqual(PhoneFolderVocabulary.deleteFolderTitle, LibraryListWording.deleteFolderQuestion)
        XCTAssertTrue(mac.contains("LibraryListWording.deleteFolderQuestion,\n            isPresented: $folderQuestion.asksWhatBecomes"))
        assertWord(PhoneFolderVocabulary.moveContentsOut, LibraryListWording.moveContentsOut, shownIn: mac,
                   as: "Button(LibraryListWording.moveContentsOut) {")
        XCTAssertTrue(mac.contains("Button(CommonWording.cancel, role: .cancel) {\n                folderQuestion.end()"))
    }

    /// The Move Contents screen's words are the Mac's
    /// `DeleteFolderMoveContentsSheet`'s, each naming the folder as the Mac's do.
    func testMoveContentsSaysWhatTheMacsSheetSays() throws {
        let mac = try Self.source(Self.sheetsPath)
        assertDestinationControls(mac)
        XCTAssertTrue(mac.contains("contentsOnly: true, onConfirm: onConfirm, onCancel: onCancel"))

        XCTAssertEqual(PhoneFolderVocabulary.moveContentsTitle(folderName: "Fiction"), LibrarySheetWording.moveContentsTitle("Fiction"))
        XCTAssertEqual(LibrarySheetWording.moveContentsTitle("Fiction"), "Move Contents of \"Fiction\"")
        XCTAssertTrue(mac.contains("Text(Wording.moveContentsExplanation(folder.name))"))
        XCTAssertEqual(
            PhoneFolderVocabulary.moveContentsExplanation(folderName: "Fiction"),
            LibrarySheetWording.moveContentsExplanation("Fiction")
        )
        XCTAssertEqual(
            LibrarySheetWording.moveContentsExplanation("Fiction"),
            "Choose where to move the books and subfolders before deleting \"Fiction\"."
        )
        XCTAssertEqual(PhoneFolderVocabulary.moveContentsTo, LibrarySheetWording.moveContentsTo)
        XCTAssertEqual(PhoneFolderVocabulary.destinationForContents, LibrarySheetWording.destinationForContents)
        XCTAssertEqual(PhoneFolderVocabulary.movingContents, LibrarySheetWording.movingTheFoldersContents)
        XCTAssertEqual(PhoneFolderVocabulary.moveContentsAndDelete, LibrarySheetWording.moveContentsAndDelete)
    }

    /// The text of the source file at `path` in the app's source folder.
    private static func source(_ path: String) throws -> String {
        try String(contentsOf: AppSourceFile.folder.appendingPathComponent(path), encoding: .utf8)
    }
}
