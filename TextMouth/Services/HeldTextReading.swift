import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

// MARK: - A Reading the Listener Decides About (B225, FU98)

/// A new reading of a scan, made beside the text its book has and not yet
/// written: a scanned PDF, a picture, or a comic whose pages text recognition
/// read again.
///
/// Redo Text Extraction leaves a scan some of whose pages came back with less
/// text as it was, and its new reading waits as a file of this device
/// (`HeldTextReadings`) until the listener says which text the book is to have.
/// Reading the pages again would take minutes, and could give another answer,
/// so the wait outlasts a quit. Nothing in the book's package tells of it.
struct HeldTextReading: Codable, Equatable, Sendable {
    /// The two texts to choose from.
    enum Text: Sendable {
        /// The new text, but for the pages that have less of it, which keep the text they had.
        case betterPages
        /// The new text of every page.
        case whole
    }

    /// The formats whose pages text recognition reads.
    static let formats: Set<BookFormat> = [.pdf, .picture, .comic]

    /// Why a reading was not written: since it was made, the book has another file or another text.
    struct Outdated: Error, LogDescribing {
        var logDescription: String { "its file or its text has changed since it was read" } // l10n: no (debug log)
    }

    /// The book.
    let bookID: UUID
    /// The digest of the file that was read.
    let sourceDigest: String
    /// The digest of the content.md that the pages were compared with.
    let textDigest: String
    /// How many pages came back with less text, of `pageCount`.
    let pagesWithLess: Int
    let pageCount: Int
    /// `Text.whole`, as content.md is to hold it.
    let whole: String
    /// `Text.betterPages`, as content.md is to hold it.
    let better: String

    /// The Markdown of `text`.
    func markdown(_ text: Text) -> String {
        text == .whole ? whole : better
    }
}

// MARK: - Keeping Them

/// The readings that wait for the listener, a file for each book in
/// `MachineLocalPaths.heldTextReadings`. A later reading of a book takes the
/// place of the one before it.
enum HeldTextReadings {
    /// Where the reading of the book `bookID` is kept.
    static func file(of bookID: UUID, home: LibraryHome = .shared) -> URL {
        home.localFolder(MachineLocalPaths.heldTextReadings).appendingPathComponent("\(bookID.uuidString).json", isDirectory: false)
    }

    /// Keeps `reading` until its book is answered for.
    /// - Throws: why it could not be written, as on a full disk; the book then has nothing to be asked about.
    static func keep(_ reading: HeldTextReading, home: LibraryHome = .shared) throws {
        let url = file(of: reading.bookID, home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SavedFile.write(JSONEncoder().encode(reading), to: url)
    }

    /// The reading of the book `bookID` that waits; nil without one.
    static func reading(of bookID: UUID, home: LibraryHome = .shared) -> HeldTextReading? {
        guard let data = try? Data(contentsOf: file(of: bookID, home: home)) else { return nil }
        return try? JSONDecoder().decode(HeldTextReading.self, from: data)
    }

    /// Forgets the reading of the book `bookID`, if one waits.
    static func remove(_ bookID: UUID, home: LibraryHome = .shared) {
        try? FileManager.default.removeItem(at: file(of: bookID, home: home))
    }

    /// Forgets the readings of books that aren't among `books`, the whole
    /// library: one taken out of it with its package kept, or as its reading
    /// was being written, left its own behind.
    static func removeAll(but books: [Book]) {
        for name in names.subtracting(books.map { file(of: $0.id).lastPathComponent }) {
            try? FileManager.default.removeItem(at: MachineLocalPaths.heldTextReadings.appendingPathComponent(name, isDirectory: false))
        }
    }

    /// The names of the files kept; none before the first is.
    private static var names: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.heldTextReadings.path)) ?? [])
    }

    /// Whether `reading` is of the file, and was made beside the text, that
    /// `book` has now. A book whose files can't be checked is taken to be as
    /// it was: the answer is written only over that very text.
    private static func isStillToChoose(_ reading: HeldTextReading, for book: Book, access: MaintenanceFileAccess) -> Bool {
        guard let found = try? BookTextEditSessions.textCacheVerification(of: book, access: access) else { return true }
        guard case .current(let files) = found else { return false }
        return files.source.digest == reading.sourceDigest && files.cache.digest == reading.textDigest
    }

    /// What to ask about those of `books` a reading waits for; nil when none
    /// does. A reading with nothing left to choose is removed.
    static func question(about books: [Book], access: MaintenanceFileAccess) -> PoorerPagesQuestion? {
        guard let home = books.first?.home else { return nil }
        let names = home == .shared ? Self.names : nil
        guard names?.isEmpty != true else { return nil }
        let asked = books.compactMap { book -> PoorerPagesQuestion.Scan? in
            let url = file(of: book.id, home: book.home)
            guard book.home == home, names?.contains(url.lastPathComponent) != false, let before = ContentFileIdentity(of: url),
                  let reading = reading(of: book.id, home: home), reading.bookID == book.id else { return nil }
            // A redo can replace the file while the question is being made, even with the same page count.
            let scan = PoorerPagesQuestion.Scan(bookID: book.id, title: book.title, pagesWithLess: reading.pagesWithLess, home: home)
            guard scan.identity == before else { return nil }
            guard isStillToChoose(reading, for: book, access: access) else {
                if scan.stillWaits { remove(book.id, home: home) }
                return nil
            }
            return scan
        }
        return asked.isEmpty ? nil : PoorerPagesQuestion(scans: asked)
    }
}

// MARK: - The Questions

/// What a reader asks as it opens a scan.
enum ScanQuestion: Equatable, Sendable {
    /// An older reading made its text: whether to read its pages again (FU98).
    case readAgain
    /// Its pages were read again, and some came back with less text (B225).
    case lessText(PoorerPagesQuestion)
}

/// What the listener is asked when a scan was read again and some of its pages
/// came back with less text: to take the new text, only its better pages, or
/// neither (B225). One question for all the scans of a Redo Text Extraction.
struct PoorerPagesQuestion: Equatable, Sendable {
    /// One scan asked about.
    struct Scan: Equatable, Sendable {
        let bookID: UUID
        let title: String
        /// How many of its pages came back with less text.
        let pagesWithLess: Int
        /// The atomic write that supplied this choice, without keeping either text in memory.
        fileprivate let identity: ContentFileIdentity?
        let home: LibraryHome

        /// Capture the file while building the question off the main thread.
        init(bookID: UUID, title: String, pagesWithLess: Int, home: LibraryHome = .shared) {
            self.bookID = bookID
            self.title = title
            self.pagesWithLess = pagesWithLess
            self.home = home
            identity = ContentFileIdentity(of: HeldTextReadings.file(of: bookID, home: home))
        }

        /// Another window may have answered the question or made another reading since.
        var stillWaits: Bool {
            identity != nil && identity == ContentFileIdentity(of: HeldTextReadings.file(of: bookID, home: home))
        }
    }

    /// The scans, at least one.
    let scans: [Scan]

    /// How many pages of all of them came back with less text.
    var pagesWithLess: Int { scans.reduce(0) { $0 + $1.pagesWithLess } }
}
