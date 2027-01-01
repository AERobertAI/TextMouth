import XCTest

/// A text book's window, its panels and sheets, and the questions about its password.
final class ReaderScreens: ScreenWalk {
    /// A short book with headings and pages.
    private static let book = "format-samples/epub2-pages/pagelist.epub"

    /// The password that the walk gives the book.
    private static let password = "harbor-9"

    override func walk() throws {
        try readText()
        try readLists()
        try readSheets()
        try readPassword()
    }

    /// The window in both ways of showing the text, and the fields under it that jump to a place.
    private func readText() throws {
        try readFrontWindow("Reader") { try openBook() }
        try readFrontWindow("Reader with the other text") {
            try openBook()
            key("r", [.option, .command])
        }
        try once("the first text again") { key("r", [.option, .command]) }
        try read("Jump to Percent", showing: "Jump") {
            try openBook()
            try press("% through the book", partly: true)
        }
        try read("Jump to Time", showing: "Jump") {
            try openBook()
            try press("remaining at current speed", partly: true, in: reader(of: app))
        }
        try read("Go to Page", showing: "Jump") {
            try openBook()
            key("g", [.option, .command])
        }
    }

    /// The panels that list the book's places, and the Sleep Timer.
    private func readLists() throws {
        try read("Headings", showing: "Headings") {
            try openBook()
            key("h", [.command, .shift])
        }
        try once("a bookmark") {
            try openBook()
            key("b", .command)
            pause(1)
        }
        try read("Bookmarks", showing: "Bookmarks") { try showBookmarks() }
        try read("Add Bookmark", showing: "Bookmark note", closing: .escape(2)) {
            try showBookmarks()
            try press("Add Bookmark")
        }
        try read("Edit Bookmark", showing: "Bookmark note", closing: .escape(2)) {
            try showBookmarks()
            try press("Edit note for bookmark 1")
        }
        try read("Sleep Timer", showing: "Custom minutes") {
            try openBook()
            key("t", [.command, .shift])
        }
        try read("Search in Book", showing: "Search results") {
            try openBook()
            key("f", .command)
            try enter("the", into: "Search text")
        }
    }

    /// Book Settings with its editor, and Export with every kind of file chosen.
    private func readSheets() throws {
        try read("Book Settings of an open book", showing: "Edit Details…") {
            try openBook()
            key("i", .command)
        }
        try read("Edit Details of an open book", showing: "Book title", closing: .escape(2)) {
            try openBook()
            key("i", .command)
            try press("Edit Details…")
        }
        try read("Export", showing: "Choose Folder…") {
            try openBook()
            try menu("File", "Export…")
            try checkEveryBox()
        }
    }

    /// The panels that set, change, ask for and remove a book's password.
    private func readPassword() throws {
        try read("Protect with Password", showing: "protect.warning") {
            try openBook()
            try menu("Book", "Protect with Password…")
        }
        try once("a password") {
            try openBook()
            try menu("Book", "Protect with Password…")
            for field in ["New password", "Repeat new password"] {
                try enter(Self.password, into: field)
            }
            key(.return)
            pause(5)
        }
        try read("Change Password", showing: "Current password") {
            try openBook()
            try menu("Book", "Change Password…")
        }
        try read("Remove Password", showing: "Remove the password from", partly: true) {
            try openBook()
            try menu("Book", "Remove Password…")
        }
        try read("Unlock a book", showing: "unlock.password") {
            // A book that was open stays unlocked until TextMouth quits.
            try restart()
            try openRow(add(Self.book))
        }
    }

    /// Has the book's window in front.
    private func openBook() throws { try showReader(of: Self.book) }

    /// Shows the list of bookmarks.
    private func showBookmarks() throws {
        try openBook()
        key("b", [.command, .shift])
    }
}
