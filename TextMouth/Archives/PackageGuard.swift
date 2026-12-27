import Foundation
import TextMouthBase
import ZIPFoundation

// MARK: - Limits

/// What one book's ZIP package may hold (FU44): an EPUB, an eBraille `.ebrl`
/// file, or any other book kept in a ZIP archive that is opened and read
/// from the archive itself, never unpacked to disk (`ArchiveBudget` holds an
/// import that unpacks to the larger limits it needs).
///
/// Both figures were measured on December 9, 2026, over every EPUB, Word,
/// PowerPoint, Excel, and OpenDocument file in `TestData/` and in the live
/// library (769 EPUBs there), and each is set at least nine times above the
/// largest measured:
/// - `maximumEntries`, 20,000. The most entries in one package measured is
///   2,204 (an EPUB); the test data's largest holds 48 (a deck). A hostile
///   archive can declare millions, so every lookup in it would cost more
///   than the book is worth.
/// - `maximumInflatedBytes`, 2 GB, the limit for an archive of books
///   without audio (`ArchiveLimits.otherArchiveExpansion`), taken from it.
///   The most one package measured, once unpacked, is 103 MB (an EPUB of
///   2,204 entries); the test data's largest is 0.8 MB. Hashing a package at
///   that limit inflates and digests 2 GB, which takes seconds, never minutes.
package struct PackageLimits: Equatable, Sendable {
    /// The most entries (files, folders, and links) a package may hold.
    package var maximumEntries: Int
    /// The most bytes a package may hold once every entry is unpacked.
    package var maximumInflatedBytes: Int64

    /// A limit of `maximumEntries` entries and `maximumInflatedBytes` bytes.
    package init(maximumEntries: Int, maximumInflatedBytes: Int64) {
        self.maximumEntries = maximumEntries
        self.maximumInflatedBytes = maximumInflatedBytes
    }

    /// The documented limits every package is held to.
    package static let standard = PackageLimits(
        maximumEntries: 20_000,
        maximumInflatedBytes: ArchiveLimits.standard.otherArchiveExpansion
    )

    /// The limits packages are held to: `standard`, unless a test binds
    /// smaller ones with `PackageLimits.$current.withValue(_:operation:)`,
    /// which changes only the reading that operation does on its own thread.
    @TaskLocal package static var current = PackageLimits.standard
}

// MARK: - The Guard

/// The one check of a book's ZIP package before anything is read from it,
/// shared by every reader that opens one (the EPUB reader and the eBraille
/// reader open theirs through `EPUBParser.openArchive(at:)`) and by the
/// checksum of a packed folder (`PublicationFolder.contentHash(ofPackedFileAt:)`).
package enum PackageGuard {

    /// Admits `archive`, or refuses it when it holds more entries, or declares
    /// more once unpacked, than `limits` allow. This walk reads the central
    /// directory only as far as the first entry past a limit, and inflates
    /// nothing. It counts what the entries declare, so an entry that lies
    /// about its size is held by what reads it: the EPUB reader (its text
    /// and pictures), the eBraille reader, and the checksum of a packed
    /// folder each hold every file they read to the size it declares
    /// (`ArchiveEntryReader`), so none inflates more than was admitted here.
    /// - Throws: `PackageGuardRefusal`.
    package static func admit(_ archive: Archive, limits: PackageLimits = .current) throws {
        // A raw entry gives the size without reading the rest of the
        // directory for names, so the first excess entry still stops us.
        var totals = ArchiveInspection()
        for entry in archive {
            try admitEntry(ofSize: entry.uncompressedSize, counting: &totals, limits: limits)
        }
    }

    /// Admit one ZIP entry or a regular file that would become one.
    package static func admitEntry(ofSize size: UInt64, counting totals: inout ArchiveInspection, limits: PackageLimits = .current) throws {
        totals.countEntry(ofSize: size)
        guard totals.entryCount <= limits.maximumEntries else {
            throw PackageGuardRefusal.tooManyEntries(limit: limits.maximumEntries)
        }
        guard totals.declaredSize <= limits.maximumInflatedBytes else {
            throw PackageGuardRefusal.expandsPastLimit(limit: limits.maximumInflatedBytes)
        }
    }
}

// MARK: - Refusals

/// Why a book's package was refused before it was read (FU44), in words that
/// say what is wrong with it and name no format, so one sentence serves an
/// EPUB and an eBraille book alike.
package enum PackageGuardRefusal: LocalizedError, LogDescribing, Equatable {
    /// The package holds more than `limit` entries.
    case tooManyEntries(limit: Int)
    /// The package holds more than `limit` bytes once unpacked.
    case expandsPastLimit(limit: Int64)

    package var errorDescription: String? {
        switch self {
        case let .tooManyEntries(limit): return PackageGuardWording.tooManyEntries(limit: limit)
        case let .expandsPastLimit(limit): return PackageGuardWording.expandsPastLimit(limit: limit)
        }
    }

    /// The refusal in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case let .tooManyEntries(limit):
            return "The book's package holds more than \(limit) files, more than TextMouth reads from one book." // l10n: no (debug log)
        case let .expandsPastLimit(limit):
            return "The book's package is more than \(limit) bytes once unpacked, more than TextMouth reads from one book." // l10n: no (debug log)
        }
    }
}

/// The words a package's refusals say (`PackageGuardRefusal`), kept in one
/// place so a test pins each.
package enum PackageGuardWording {
    /// The refusal of a package that holds too many files, naming the most
    /// TextMouth reads from one book, and what to do.
    package static func tooManyEntries(limit: Int) -> String {
        // Translators: Why a book could not be imported: its file holds far too many files inside it (a book is a ZIP archive of files), which only a damaged or deliberately made book does. %@ is the most files TextMouth reads from one book, already formatted with digit grouping, such as "20,000".
        let refusal = InterfaceText.line("packageGuard.tooManyEntries", "The book holds more than \(ArchiveFigures.count(limit)) files, which is more than TextMouth reads from one book.")
        return SentenceWording.joined([refusal, freshCopy])
    }

    /// The refusal of a package that holds too much once unpacked, naming the
    /// most TextMouth reads from one book, and what to do.
    package static func expandsPastLimit(limit: Int64) -> String {
        // Translators: Why a book could not be imported: its file holds far more than any book does once unpacked (a book is a ZIP archive of compressed files), which only a damaged or deliberately made book does. %@ is the most TextMouth reads from one book, as a size such as "2 GB".
        let refusal = InterfaceText.line("packageGuard.expandsPastLimit", "The book is more than \(ArchiveFigures.size(limit)) once unpacked, which is more than TextMouth reads from one book.")
        return SentenceWording.joined([refusal, freshCopy])
    }

    /// What to do about a refused package, the last sentence of each
    /// refusal: only a damaged or deliberately made book passes a limit.
    private static var freshCopy: String {
        // Translators: Last sentence of why a book could not be imported because its file holds far too many files, or far too much once unpacked, which only a damaged or deliberately made book does: what to do.
        InterfaceText.line("packageGuard.freshCopy", "Get a fresh copy of the book, then import it again.")
    }
}
