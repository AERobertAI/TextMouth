import Foundation
import TextMouthBase

/// What a command can ask of the TextMouth that runs (FR132). A request is
/// named after what it asks, not after the command, so that another command
/// can ask it too. `AppChannel.version` goes up when any of these change.
enum AppRequest: Codable, Equatable, Sendable {
    /// The books that each of these names stands for: a title, or an ID.
    case findBooks([String])
    /// What the removal of the book in this way would do. It changes nothing.
    case offerRemoval(of: FoundBook, RemovalMode)
    /// The removal, which the listener agreed to in exactly these terms.
    case removeBook(RemovalOffer)
    /// The import of a file or folder, in its turn.
    case importItem(ImportOrder)
    /// The reader of the book with this ID. TextMouth stays where it is among
    /// the other apps.
    case openBook(UUID)

    /// Whether the app does something once it has this. If its answer is
    /// lost then, nobody knows whether it did. To open a book twice does no
    /// more than once.
    var changesLibrary: Bool {
        switch self {
        case .removeBook, .importItem: true
        case .findBooks, .offerRemoval, .openBook: false
        }
    }
}

/// What the app answers.
enum AppAnswer: Codable, Equatable, Sendable {
    /// For each name asked for, in the same order, every book it fits.
    case found([[FoundBook]])
    /// What the removal would do.
    case offered(RemovalOffer)
    /// The book is out of the library and the disk agrees: what became of
    /// its files, and the report in the app's words.
    case removed(RemovalMode, report: String)
    /// The import begins, or waits for its turn. `ImportNews` follows.
    case importing
    /// The book's reader opens, or comes before the app's other windows.
    case opened
    /// Nothing was done, and why.
    case refused(AppRefusal)
    /// Nothing was done, since the app can't answer yet: ask again.
    case notYet
}

/// A book as a command knows it, with all that must still be true of it when
/// it is removed.
struct FoundBook: Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    /// The authors in one line (`Book.creditedAuthors`).
    let author: String?
    /// The folder and the name of its package in the library.
    let package: String

    /// `book` as the library has it now.
    /// - Parameter isDataless: Whether an item lies only in the cloud; a test
    ///   gives its own.
    init(_ book: Book, isDataless: (URL) -> Bool = DatalessFiles.isDataless) {
        let row = Self.hidesAuthors(of: book, isDataless) ? book.withoutPrivateDetails() : book
        id = row.id
        title = row.title
        author = row.creditedAuthors
        package = row.folderPath + "/" + row.tmbDirectoryName
    }

    /// Whether `book` names its first author alone, as one with a password
    /// does. Its row can still list those of the plain file before it, so the
    /// file decides. One that lies only in the cloud can't tell, and counts
    /// as protected, as it does for `tmouth list` (B405).
    private static func hidesAuthors(of book: Book, _ isDataless: (URL) -> Bool) -> Bool {
        guard !book.format.isAudio, book.details.authors != nil else { return false }
        // The folder comes first: a look into one in the cloud waits for it.
        return isDataless(book.tmbDirectory) || isDataless(book.bookFileURL)
            || book.isPasswordProtected || book.isProtectedForDisplay
    }

    /// The title and the author on one line, as `tmouth list` prints them.
    var titleAndAuthor: String {
        Self.credit(title: title, author: author)
    }

    /// Format a listing without changing the exact name a pending removal
    /// compares with the current library row before it can proceed.
    static func credit(title: String, author: String?) -> String {
        [title, author].compactMap { $0 }.joined(separator: ", ")
    }
}

extension Book {
    /// The authors as the Library's rows name them, two and how many more
    /// there are, so that books which differ only in a later author can be
    /// told apart (B410). Nil where nothing names one.
    var creditedAuthors: String? {
        Self.isUnknownAuthor(author) ? nil : briefAuthor
    }
}

/// The terms of a removal: the command shows them, and sends them back when
/// the listener agrees. The app goes ahead only while they are still the
/// same to the letter, so nothing else than what was shown can be removed.
struct RemovalOffer: Codable, Equatable, Sendable {
    let book: FoundBook
    let way: RemovalMode
    /// The app's own question about it, with what becomes of the files, here
    /// and on other devices.
    let question: String
}

/// Why the app, or an import, did nothing, or not all of it.
struct AppRefusal: Error, Codable, Equatable, Sendable {
    /// What a script goes by. The names stay as they are.
    enum Code: String, Codable, Sendable {
        /// It is open in a reader.
        case open
        /// It is being edited, transcribed, exported or otherwise worked on.
        case busy
        /// An episode or article, which belongs to its feed.
        case feedItem = "feed-item"
        /// It is no longer what the command found.
        case changed
        /// The library is away, being moved or repaired, or can't be saved.
        case unavailable
        /// The library's list couldn't be saved. The files of a removed book
        /// have gone where they should. An imported one isn't in the library.
        case notSaved = "not-saved"
        /// The files couldn't be moved or deleted, or weren't seen where they
        /// should be afterwards, and the book is still in the library. Or a
        /// file couldn't be imported.
        case failed
        /// The library has no folder of that name.
        case noFolder = "no-folder"
        /// The library has the book already.
        case inLibrary = "in-library"
        /// The import's question got no answer.
        case declined
        /// The import was cancelled, here or in the app.
        case cancelled
        /// The book came in, but not all that its file holds.
        case incomplete
    }

    let code: Code
    /// The whole line for the listener, with the title if it is about a book.
    let words: String
}
