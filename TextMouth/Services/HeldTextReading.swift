import Foundation
import TextMouthBase
import TextMouthParsers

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
    private static func file(of bookID: UUID) -> URL {
        MachineLocalPaths.heldTextReadings.appendingPathComponent("\(bookID.uuidString).json", isDirectory: false)
    }

    /// Keeps `reading` until its book is answered for.
    /// - Throws: why it could not be written, as on a full disk; the book then has nothing to be asked about.
    static func keep(_ reading: HeldTextReading) throws {
        try FileManager.default.createDirectory(at: MachineLocalPaths.heldTextReadings, withIntermediateDirectories: true)
        try JSONEncoder().encode(reading).write(to: file(of: reading.bookID), options: .atomic)
    }

    /// The reading of the book `bookID` that waits; nil without one.
    static func reading(of bookID: UUID) -> HeldTextReading? {
        guard let data = try? Data(contentsOf: file(of: bookID)) else { return nil }
        return try? JSONDecoder().decode(HeldTextReading.self, from: data)
    }

    /// Forgets the reading of the book `bookID`, if one waits.
    static func remove(_ bookID: UUID) {
        try? FileManager.default.removeItem(at: file(of: bookID))
    }

    /// What to ask about those of `books` a reading waits for; nil when none
    /// does. A reading of another file, or made beside another text, than its
    /// book's record tells of is removed: there is nothing left to choose.
    static func question(about books: [Book], access: MaintenanceFileAccess) -> PoorerPagesQuestion? {
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.heldTextReadings.path)) ?? [])
        guard !names.isEmpty else { return nil }
        let asked = books.compactMap { book -> PoorerPagesQuestion.Scan? in
            guard names.contains(file(of: book.id).lastPathComponent), let reading = reading(of: book.id) else { return nil }
            if let recorded = BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: access),
               recorded.source.digest != reading.sourceDigest || recorded.cache.digest != reading.textDigest {
                remove(book.id)
                return nil
            }
            return PoorerPagesQuestion.Scan(bookID: book.id, title: book.title, pagesWithLess: reading.pagesWithLess)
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
    }

    /// The scans, at least one.
    let scans: [Scan]

    /// How many pages of all of them came back with less text.
    var pagesWithLess: Int { scans.reduce(0) { $0 + $1.pagesWithLess } }
}
