import XCTest

/// The Library's window with books, folders and a reading list, the sheets that open from it, and the windows of their own
/// that need no open book.
final class LibraryScreens: ScreenWalk {
    /// The folder that the walk makes, with one of the two books in it.
    private static let folder = "Harbor Shelf"

    override func walk() throws {
        try readFrontWindow("Library without books")
        let stays = add("format-samples/azw3/quay-almanac.epub")
        let moves = add("format-samples/epub3-pages/pagebreaks-only.epub")
        try readFrontWindow("Library")
        try readFolders(stays: stays, moves: moves)
        try readViews(of: stays)
        try readWaysToAdd()
        try readWindows()
    }

    /// The sheets that make, name, move, fill and delete a folder, and the folder itself.
    private func readFolders(stays: String, moves: String) throws {
        try read("New Folder", showing: "Parent folder") { key("n", [.command, .shift]) }
        once("a folder with a book") {
            key("n", [.command, .shift])
            enter(Self.folder, into: "Folder name")
            key(.return)
            pause(2)
            row(moves).click()
            key("m", [.command, .shift])
            app.popUpButtons["Destination folder"].click()
            app.menuItems[Self.folder].firstMatch.click()
            press("Move")
            pause(2)
        }
        try read("Move to Folder", showing: "Destination folder") {
            row(stays).click()
            key("m", [.command, .shift])
        }
        try read("Move to Folder, with a new folder", showing: "Cancel New Folder", closing: .escape(2)) {
            row(stays).click()
            key("m", [.command, .shift])
            press("New Folder...")
        }
        try read("Rename Folder", showing: "New folder name") { contextMenu(of: row(Self.folder), "Rename Folder...") }
        try read("Move Folder", showing: "Destination parent folder") { contextMenu(of: row(Self.folder), "Move Folder...") }
        try read("Delete Folder", showing: "Move Contents Out") { contextMenu(of: row(Self.folder), "Delete Folder...") }
        try read("Move Contents Out", showing: "Destination for folder contents") {
            contextMenu(of: row(Self.folder), "Delete Folder...")
            press("Move Contents Out")
        }
        try read("Folder Settings", showing: "Done") {
            row(Self.folder).doubleClick()
            pause(2)
            menu("Library", "Folder or Feed Settings")
        }
        try readFrontWindow("Library, in a folder")
        once("the way out of the folder") { press("Go up one folder level") }
    }

    /// The Library's views, the reading list with a book, and the rows with their check marks in Edit Mode.
    private func readViews(of book: String) throws {
        once("a reading list") {
            row(book).click()
            menu("Library", "Add to Reading List")
            pause(1)
        }
        try read("Reading List Settings", showing: "Done") {
            menu("Library", "Go to View", "Reading List")
            pause(2)
            menu("Library", "Folder or Feed Settings")
        }
        var shown = ""
        for number in 1...9 {
            key("\(number)", .command)
            pause(1)
            // A number without a view changes nothing.
            if library.title == shown { break }
            shown = library.title
            try readFrontWindow("Library view \(number)")
        }
        key("1", .command)
        try read("Edit Mode", showing: "Select all", partly: true, closing: .stays) { key("e", .command) }
        once("an end of Edit Mode") { key("e", .command) }
        try read("Book Settings", showing: "Edit Details…") {
            row(book).click()
            key("i", .command)
        }
        try read("Edit Details", showing: "Book title", closing: .escape(2)) {
            row(book).click()
            key("i", .command)
            press("Edit Details…")
        }
    }

    /// The sheets that add a book, and the questions that an import asks.
    private func readWaysToAdd() throws {
        try read("Add to Library", showing: "New from Text…", partly: true) { press("Add to Library") }
        try read("Add from URL", showing: "Web address") { menu("Library", "Add from URL…") }
        try read("New from Text", showing: "Text content") { key("t", [.command, .shift]) }
        try read("Duplicate Book Found", showing: "Keep Both") {
            app.open(Self.sample("format-samples/azw3/quay-almanac.epub"))
        }
        try read("Password of a book to add", showing: "unlock.password") {
            app.open(Self.sample("format-samples/protected/libreoffice-aes-sha256.odt"))
        }
        try read("Create Folder for Imported Books", showing: "Create Folder") {
            app.open(URL(fileURLWithPath: try fixture("SeveralBooks.zip")))
        }
    }

    /// The windows that stand beside the Library's.
    private func readWindows() throws {
        try read("Search Library", showing: " matches in ", partly: true, closing: .closeWindow) {
            key("f", [.option, .command])
            enter("the", into: "Search the library")
        }
        try read("New Recording", showing: "Microphone", closing: .closeWindow) { key("n", [.option, .command]) }
        try read("About TextMouth", showing: "Version", partly: true, closing: .closeWindow) { menu("TextMouth", "About TextMouth") }
    }
}
