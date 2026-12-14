import Combine
import Foundation

// MARK: - Book Information's Re-read Rows, for Both Apps (FR33, FR89)

/// Book Information's three re-read rows for one book, on the Mac and the
/// iPhone alike: the Braille Code pop-up (FMT21), the Braille File Characters
/// pop-up (braillecodes), and the Text Encoding pop-up (encodingchoice), each
/// with its own model, and what the sheet around them needs of all three
/// together: which rows the book has, in the sheet's order (`rows`); whether
/// any of them is reading the book again, which keeps the sheet open
/// (`isReadingAgain`); and the one refusal the sheet shows, that of the row
/// used last (`failureMessage`).
///
/// One model for both sheets, so the Mac's `LibraryBookInfoSheet` and the
/// iPhone's `PhoneBookInfoSheet` show the same rows for the same books and
/// take every later change together. Each sheet draws the rows its own way:
/// the Mac as pop-up buttons (`BookRereadPopUp`), the iPhone as rows that
/// open a list of choices (`PhoneBookRereadRow`).
///
/// The three models are made for every book, cheaply, whatever rows it has:
/// nothing is read until `load()`, which reads only for the rows shown.
@MainActor
final class BookInfoRereadModel: ObservableObject {
    /// One of the rows, named by what it shows.
    enum Row: Hashable, Sendable {
        /// The Braille Code row that reads a braille book again with another
        /// braille code (`Book.offersBrailleTableChoice`).
        case brailleCode
        /// The plain Braille Code row of a braille book that is offered no
        /// choice, a feed's item (`Book.bookInfoBrailleCodeRow`).
        case plainBrailleCode
        /// The Braille File Characters row of a BRF or BRL book
        /// (`Book.offersBrailleFileCodeChoice`).
        case brailleFileCharacters
        /// The Text Encoding row of a text book from the listener's own file
        /// (`Book.offersTextEncodingChoice`).
        case textEncoding
    }

    /// The book, as the sheet opened with it.
    let book: Book
    /// The Braille Code row's choices and re-read.
    let brailleCode: BrailleCodeChoiceModel
    /// The Braille File Characters row's choices and re-read.
    let fileCode: BrailleFileCodeChoiceModel
    /// The Text Encoding row's choices and re-read.
    let encoding: TextEncodingChoiceModel
    /// Forwards the three models' changes to this model's observers, so a
    /// sheet that observes this one redraws when any row changes.
    private var changes: Set<AnyCancellable> = []

    /// The rows of `book`, in `library`, whose files are reached through
    /// `access`: the app's, unless a test passes one that pretends files are
    /// in the cloud.
    init(book: Book, library: LibraryViewModel, access: MaintenanceFileAccess = .live) {
        self.book = book
        brailleCode = BrailleCodeChoiceModel(book: book, library: library, access: access)
        fileCode = BrailleFileCodeChoiceModel(book: book, library: library, access: access)
        encoding = TextEncodingChoiceModel(book: book, library: library, access: access)
        let forward: () -> Void = { [weak self] in self?.objectWillChange.send() }
        brailleCode.objectWillChange.sink { _ in forward() }.store(in: &changes)
        fileCode.objectWillChange.sink { _ in forward() }.store(in: &changes)
        encoding.objectWillChange.sink { _ in forward() }.store(in: &changes)
    }

    // MARK: Which Rows

    /// The re-read rows Book Information shows for `book`, in the sheet's
    /// order: Braille Code, Braille File Characters, Text Encoding. A book
    /// has the braille rows or the encoding's, never both, and most books
    /// have none. A braille book that is offered no choice (a feed's item)
    /// keeps the plain Braille Code row.
    nonisolated static func rows(for book: Book) -> [Row] {
        var rows: [Row] = []
        if book.offersBrailleTableChoice {
            rows.append(.brailleCode)
        } else if book.bookInfoBrailleCodeRow != nil {
            rows.append(.plainBrailleCode)
        }
        if book.offersBrailleFileCodeChoice {
            rows.append(.brailleFileCharacters)
        }
        if book.offersTextEncodingChoice {
            rows.append(.textEncoding)
        }
        return rows
    }

    /// The rows of this model's book (`rows(for:)`), as the sheet opened.
    var rows: [Row] {
        Self.rows(for: book)
    }

    // MARK: What the Sheet Shows of All Three

    /// Whether the book is being read again from any row, which shows the
    /// work indicator and keeps the sheet open until it ends.
    var isReadingAgain: Bool {
        encoding.isWorking || fileCode.isWorking || brailleCode.isWorking
    }

    /// The message the sheet's one line for a refusal shows: that of the
    /// row used last, if it left one (`RereadFailureOrder`), so a message of
    /// an earlier choice in another row never stays beside a newer one's.
    var failureMessage: String? {
        RereadFailureOrder.latest(among: [
            (encoding.failureMessage, encoding.failureStamp),
            (fileCode.failureMessage, fileCode.failureStamp),
            (brailleCode.failureMessage, brailleCode.failureStamp),
        ])
    }

    // MARK: Loading

    /// Reads what each row shown needs, off the main actor, so the sheet
    /// never waits on a large file: what the file is read in; the braille
    /// file characters the book's record keeps, which stand over a row that
    /// lags behind a re-read; and the braille tables this device offers.
    /// Nothing is read for a row the book does not have.
    func load() async {
        let rows = rows
        if rows.contains(.textEncoding) {
            await encoding.load()
        }
        if rows.contains(.brailleFileCharacters) {
            await fileCode.load()
        }
        if rows.contains(.brailleCode) {
            await brailleCode.load()
        }
    }
}
