import Foundation

/// Which Book Information the iPhone opens for a book (FU62): the editor, or
/// the read-only details of a feed's episode or article.
///
/// The Library's Book Info command and the reader's Book Info button both open
/// the same sheet (`PhoneBookInfoSheet`), which asks this once, so the two
/// can never disagree. The rule is the Mac's (`Book.hasReadOnlyBookInfo`): an
/// episode's or article's details come from its feed, so none can be changed
/// until Move to Library… makes it a book of the listener's own.
///
/// A plain type that compiles on both apps, so the tests of both bundles
/// check the choice.
enum PhoneBookInfoKind: Equatable, Sendable {
    /// The details of a feed's episode or article, shown and never edited:
    /// no field takes typing, there is no Save, and no switch writes into the
    /// book's file.
    case readOnly
    /// The editor of a book of the listener's own, with its Save and, for an
    /// EPUB, its switch that also writes the library's copy of the file.
    case editable

    /// The kind of Book Information for `book`.
    init(of book: Book) {
        self = book.hasReadOnlyBookInfo ? .readOnly : .editable
    }

    /// Whether the sheet offers anything to change, and so a Save and, for an
    /// EPUB, the switch that writes the library's copy of the file.
    var offersEditing: Bool {
        self == .editable
    }
}
