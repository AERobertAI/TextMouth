import XCTest

/// The Library's window with books, folders and a reading list, the sheets that open from it, and the windows of their own
/// that need no open book.
final class LibraryScreens: ScreenWalk {
    /// The folder that the walk makes, with one of the two books in it.
    private static let folder = "Harbor Shelf"

    /// The button that leaves a folder, which shows only in one.
    private static let wayOut = "Up One Level"

    override func walk() throws {
        try readFrontWindow("Library without books")
        let stays = try add("format-samples/azw3/quay-almanac.epub")
        let moves = try add("format-samples/epub3-pages/pagebreaks-only.epub")
        try readFrontWindow("Library")
        try readFolders(stays: stays, moves: moves)
        try readViews(of: stays)
        try readWaysToAdd()
        try readWindows()
    }

    /// The sheets that make, name, move, fill and delete a folder, and the folder itself.
    private func readFolders(stays: String, moves: String) throws {
        try read("New Folder", showing: "Parent folder") { key("n", [.command, .shift]) }
        try once("a folder with a book") {
            key("n", [.command, .shift])
            try enter(Self.folder, into: "Folder name")
            key(.return)
            pause(2)
            try select(moves)
            key("m", [.command, .shift])
            try found(app.popUpButtons["Destination folder"], "Destination folder").click()
            try found(app.menuItems[Self.folder].firstMatch, "\(Self.folder) among the destinations").click()
            try press("Move")
            pause(2)
        }
        try read("Move to Folder", showing: "Destination folder") {
            try select(stays)
            key("m", [.command, .shift])
        }
        try read("Move to Folder, with a new folder", showing: "Cancel New Folder", closing: .escape(2)) {
            try select(stays)
            key("m", [.command, .shift])
            try press("New Folder...")
        }
        try read("Rename Folder", showing: "New folder name") { try contextMenu(of: Self.folder, "Rename Folder...") }
        try read("Move Folder", showing: "Destination parent folder") { try contextMenu(of: Self.folder, "Move Folder...") }
        try read("Delete Folder", showing: "Move Contents Out") { try contextMenu(of: Self.folder, "Delete Folder...") }
        try read("Move Contents Out", showing: "Destination for folder contents") {
            try contextMenu(of: Self.folder, "Delete Folder...")
            try press("Move Contents Out")
        }
        try read("Library, in a folder", showing: Self.wayOut, closing: .button(Self.wayOut)) { try openRow(Self.folder) }
        try read("Folder Settings", showing: "Done") {
            try openRow(Self.folder)
            try found(library.buttons[Self.wayOut].firstMatch, "open folder")
            try menu("Library", "Folder or Feed Settings")
        }
        try once("the way out of the folder") { try press(Self.wayOut) }
    }

    /// The Library's views, the reading list with a book, and the rows with their check marks in Edit Mode.
    private func readViews(of book: String) throws {
        try once("a reading list") {
            try select(book)
            try menu("Library", "Add to Reading List")
            pause(1)
        }
        try read("Reading List Settings", showing: "Done") {
            try menu("Library", "Go to View", "Reading List")
            pause(2)
            try menu("Library", "Folder or Feed Settings")
        }
        var shown = ""
        for number in 1...9 {
            key("\(number)", .command)
            pause(1)
            // A number without a view changes nothing.
            let title = try found(library, "Library").title
            if title == shown { break }
            shown = title
            try readFrontWindow("Library view \(number)")
        }
        key("1", .command)
        try read("Edit Mode", showing: "Select all", partly: true, closing: .stays) { key("e", .command) }
        try once("an end of Edit Mode") { key("e", .command) }
        try read("Book Settings", showing: "Edit Details…") {
            try select(book)
            key("i", .command)
        }
        try read("Edit Details", showing: "Book title", closing: .escape(2)) { try editDetails(of: book) }
        try read("Edit Details, with a second author", showing: "Move Up: Author, 2 of 2", closing: .escape(2)) {
            try editDetails(of: book)
            try press("Add Author")
        }
    }

    /// Opens Edit Details of the Library's row of `book`, out of its Book Settings.
    private func editDetails(of book: String) throws {
        try select(book)
        key("i", .command)
        try press("Edit Details…")
    }

    /// The sheets that add a book, and the questions that an import asks.
    private func readWaysToAdd() throws {
        try read("Add to Library", showing: "New from Text…", partly: true) { try press("Add to Library") }
        try read("Add from URL", showing: "Web address") { try menu("Library", "Add from URL…") }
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
        try read("About TextMouth", showing: "Version", partly: true, closing: .closeWindow) {
            // The item has the name of the build that the tests run in.
            try menu("TextMouth", "About TextMouth Test")
        }
        try read("Search Library", showing: " matches in ", partly: true, closing: .closeWindow) {
            key("f", [.option, .command])
            try enter("the", into: "Search the library")
        }
        try read("New Recording", showing: "Microphone", closing: .closeWindow) { key("n", [.option, .command]) }
    }
}
