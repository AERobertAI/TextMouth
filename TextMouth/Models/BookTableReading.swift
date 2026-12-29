import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Tables of Every Other Book

/// How the tables of a book that is no spreadsheet are read (FR25): with a
/// column's name before each cell, where the book's file declares a header,
/// or with the cells alone.
///
/// "Say column names before cells" chooses it, as it does for spreadsheets
/// (`TableReading`, FR58). They are followed apart: a library has few
/// spreadsheets and all of them are read again, while most of its other books
/// have no such table, so each is asked for one first (`mayChange(_:access:)`).
struct BookTableReading: FollowedReading {
    /// The reading.
    let tables: TableReading

    static var switches: [StoredPreference<Bool>] { TableReading.switches }

    /// How far this device's library has followed the switch with these books.
    /// A library that TextMouth 0.6.17 or older followed it with has none, so
    /// where the switch is on already, the first launch reads them.
    static let progress: StoredPreference<ReadingProgress<BookTableReading>> = .readingProgress(
        "bookColumnNamesProgress", readingKey: "names",
        read: { BookTableReading(tables: $0 as? Bool == true ? .columnNames : .commas) },
        write: { $0.tables == .columnNames }
    )

    static func chosen(in preferences: UserDefaults) -> Self { Self(tables: .chosen(in: preferences)) }

    static func concerns(_ format: BookFormat) -> Bool { format.mayNameColumns && !format.isSpreadsheet }

    static func present(in book: Book) -> Self { Self(tables: .present(in: book)) }

    func applyingChanges(since previous: Self, to reading: Self, of book: Book) -> Self { self }

    func record(in book: inout Book) { tables.record(in: &book) }

    func choice(for book: Book) -> TextRereadChoice { tables.choice(for: book) }

    /// Names can be taken out of every text that has them, and be put only
    /// where the book's file may declare a table's header.
    func mayChange(_ book: Book, access: MaintenanceFileAccess) -> Bool? {
        // A file with a password can't be looked into; the book is told of as one that stays.
        guard tables == .columnNames, !book.isPasswordProtected else { return true }
        // Of a file in the cloud, only the book's own record may tell that it has a table.
        if access.fileInCloud(of: book, reading: .content) != nil { return book.tableReading == .commas ? true : nil }
        let file = book.bookFileURL
        guard !access.isGone(file) else { return false }
        return (try? access.read(file) { TableHeaderSearch.mayFindHeader(in: file, format: book.format) }) ?? true
    }

    func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        var sentences: [String] = []
        if changed > 0 {
            sentences.append(tables == .columnNames
                // Translators: Said after the switch "Say column names before cells" was turned on and the library's other books with tables (not the spreadsheets) were read again. %lld is how many.
                ? InterfaceText.line("tableSettings.nowNamed", "\(number: changed) books now say their tables' column names.")
                // Translators: Said after the switch "Say column names before cells" was turned off and the library's other books with tables (not the spreadsheets) were read again. %lld is how many.
                : InterfaceText.line("tableSettings.noLongerNamed", "\(number: changed) books no longer say their tables' column names."))
        }
        if kept > 0 {
            // Translators: Said after the switch "Say column names before cells" changed: books with tables (not spreadsheets) that are still read as before. %lld is how many.
            sentences.append(InterfaceText.line("tableSettings.kept", "\(number: kept) books stay as they were, because you edited their text or they have a password."))
        }
        if waiting > 0 {
            // Translators: Said after the switch "Say column names before cells" changed: books with tables (not spreadsheets) that couldn't be read now, such as those only in the cloud. %lld is how many.
            sentences.append(InterfaceText.line("tableSettings.waiting", "\(number: waiting) books couldn't be read now. The next time TextMouth opens, it will try again."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
