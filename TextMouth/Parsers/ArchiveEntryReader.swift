import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Overflow

/// An archive entry that holds more bytes than it may: more than a reader
/// takes from one entry, or more than the archive records for it, which only
/// a damaged or deliberately crafted archive does. Each reader names the
/// entry in its own damage sentence with `reason`; on its own, the error
/// describes the entry as a file in "this archive".
package enum ArchiveEntryOverflow: LocalizedError, LogDescribing, Equatable {
    /// The entry at `path` holds more than `limit`, the most a reader takes
    /// from one entry.
    case pastLimit(path: String, limit: Int64)
    /// The entry at `path` holds more than `declared`, the size the archive
    /// records for it.
    case pastDeclaredSize(path: String, declared: Int64)

    /// The entry's path inside the archive.
    package var path: String {
        switch self {
        case .pastLimit(let path, _), .pastDeclaredSize(let path, _):
            return path
        }
    }

    /// The words that complete "The file “…” in this book is damaged or
    /// incomplete: …", as every format's damage sentence ends.
    package var reason: String {
        switch self {
        case .pastLimit(_, let limit):
            return "it holds more than \(ArchiveFigures.size(limit)), the most TextMouth reads from one file" // l10n: no (a parser's damage reason)
        case .pastDeclaredSize(_, let declared):
            return "it holds more than the \(ArchiveFigures.size(declared)) the archive records for it" // l10n: no (a parser's damage reason)
        }
    }

    package var errorDescription: String? {
        if case .pastLimit(let file, let limit) = self {
            return ArchiveEntryWording.tooLarge(file, limit: limit)
        }
        return PackageDamage.message(file: path, reason: reason, container: .archive)
    }

    /// The error in English for the debug log (FR34).
    package var logDescription: String {
        if case .pastLimit(let file, let limit) = self {
            return "“\(file)” is too large. TextMouth reads up to \(limit) bytes per file." // l10n: no (debug log)
        }
        return PackageDamage.logMessage(file: path, reason: reason, container: .archive)
    }
}

/// Why an entry cannot be read even in an intact copy of an archive.
enum ArchiveEntryWording {
    /// Names the destination both entries would need inside the archive.
    static func nameTaken(_ name: String) -> String {
        // Translators: An archive import stopped because two items would overwrite each other. %@ is their file name.
        InterfaceText.line("archiveEntry.nameTaken", "Two items in the archive have the same name, “\(name)”.")
    }

    /// Names the entry and the limit for its kind.
    static func tooLarge(_ file: String, limit: Int64) -> String {
        // Translators: A file inside a book is too large to read. %1$@ is its path, %2$@ is the size limit with its unit, such as 64 MB.
        InterfaceText.line("archiveEntry.tooLarge", "“\(file)” is too large. TextMouth reads up to \(ArchiveFigures.size(limit)) per file.")
    }
}

// MARK: - Opening

extension Archive {
    /// The ZIP archive at `url`, opened for reading, or nil when it cannot
    /// be opened: nothing is there, it cannot be read, or it is not a ZIP
    /// archive. For callers that only ask whether a file is an archive they
    /// can read; a caller that reports why an archive did not open uses the
    /// throwing initializer itself.
    ///
    /// This is exactly what ZIPFoundation's deprecated failable initializer,
    /// `init?(url:accessMode:preferredEncoding:)`, does (TODO Q06). Naming
    /// `pathEncoding` selects the throwing initializer that replaces it:
    /// given only a URL and an access mode, `try?` resolves to the
    /// deprecated one.
    package static func openedForReading(at url: URL) -> Archive? {
        UnlockedSources.archiveOpenedForReading(at: url)
    }
}

// MARK: - Finding Entries

/// The same lookup for a ZIP member and a file in an unpacked book.
/// Keep the first value for each spelling. Only files are candidates
/// when the reference has to be matched without regard to case.
struct PackagePathIndex<Value> {
    private(set) var exact: [String: Value] = [:]
    private var firstFile: [String: Value] = [:]

    /// Register one entry in listing order.
    mutating func add(_ value: Value, at path: String, isFile: Bool) {
        if exact[path] == nil { exact[path] = value }
        guard isFile else { return }
        let folded = path.lowercased()
        if firstFile[folded] == nil { firstFile[folded] = value }
    }

    /// The first file in any case, including an exact match.
    func matchingCaseInsensitively(_ path: String) -> Value? {
        firstFile[path.lowercased()]
    }

    /// Prefer an exact spelling, even if another case came first.
    func file(_ path: String) -> Value? {
        exact[path] ?? matchingCaseInsensitively(path)
    }
}

/// An archive with its entries indexed by path, read from its central
/// directory once.
///
/// ZIPFoundation finds an entry by path (`archive[path]`) by reading the
/// central directory from its start, a record and a local header at a time,
/// until a path matches. A reader that looks up every member of a book so
/// reads records in proportion to its members times its entries: 2.1
/// million for one EPUB of 2,204 entries, two thirds of the time it took to
/// prepare (PERF20). Readers that look up more than a member or two read
/// the entries once into this index instead; one that looks up only a
/// member or two, such as reading an EPUB's metadata, is quicker without.
///
/// Lookups go by each entry's name (`ArchiveEntry.path`), compared as Swift
/// compares strings: a name whose accents are marks of their own, as the Mac's
/// file names are written, matches one with accented letters. The first entry
/// at a path wins.
package struct IndexedArchive {
    /// The archive itself, which reads the entries' bytes.
    package let archive: Archive
    /// Every entry, in the order the archive's central directory lists them.
    package let entries: [ArchiveEntry]
    /// Every entry by path and every file by its case-insensitive path.
    private let paths: PackagePathIndex<ArchiveEntry>
    /// The first entry at each path that TextMouth read wrong before B188.
    private let entriesByFormerPath: [String: ArchiveEntry]

    /// `archive` with its entries read into the index, each by its name, or
    /// by the one TextMouth read before B188 when `byFormerPaths` says so.
    package init(_ archive: Archive, byFormerPaths: Bool = false) {
        var entries: [ArchiveEntry] = []
        var paths = PackagePathIndex<ArchiveEntry>()
        var entriesByFormerPath: [String: ArchiveEntry] = [:]
        for listed in archive.entries {
            let entry = byFormerPaths ? ArchiveEntry(listed.entry, path: listed.formerPath) : listed
            entries.append(entry)
            let path = entry.path
            paths.add(entry, at: path, isFile: entry.type == .file)
            let formerPath = entry.formerPath
            if formerPath != path, entriesByFormerPath[formerPath] == nil {
                entriesByFormerPath[formerPath] = entry
            }
        }
        self.archive = archive
        self.entries = entries
        self.paths = paths
        self.entriesByFormerPath = entriesByFormerPath
    }

    /// The first entry at exactly `path`.
    package subscript(path: String) -> ArchiveEntry? {
        paths.exact[path]
    }

    /// The first file entry whose path matches `path` without regard to
    /// case, as `entries.first { $0.type == .file && $0.path.lowercased()
    /// == path.lowercased() }` finds it.
    package func file(matchingCaseInsensitively path: String) -> ArchiveEntry? {
        paths.matchingCaseInsensitively(path)
    }

    /// The entry at exactly `path`, or else the first file entry whose path
    /// matches it without regard to case (ST09): a badly made book may name a
    /// member in another case than its ZIP spells it, and a reader that
    /// looked only for the exact spelling would lose that member. Last, the
    /// entry that TextMouth read as `path` before B188: a book whose maker
    /// misread its names the same way refers to them so, and opened.
    package func file(at path: String) -> ArchiveEntry? {
        paths.file(path) ?? entriesByFormerPath[path]
    }
}

extension Archive {
    /// The entry that `IndexedArchive.file(at:)` finds at `path`, for a reader
    /// that looks up only a member or two. ZIPFoundation's own lookup stops at
    /// the entry it is asked for, and the whole archive is read only when it
    /// finds none, as for a name it misreads (`ArchiveEntry`).
    package func file(at path: String) -> ArchiveEntry? {
        self[path].map { ArchiveEntry($0, path: $0.path) } ?? IndexedArchive(self).file(at: path)
    }
}

// MARK: - Listings That End Early

/// Holds ZIPFoundation's listing of an archive to the archive's own count of
/// its entries, before an import takes the listing for the whole archive
/// (B76) and before anything rewrites the archive from it (B65).
///
/// The listing (`for entry in archive`) ends at the first entry ZIPFoundation
/// cannot read, and says nothing of those after it: an entry whose local
/// header is not where the central directory puts it, or lies past what a
/// file can hold (ZIPFoundation 0.9.20 trapped on an offset of 2^63 or more,
/// and 0.9.21 ends the listing there), or one that is encrypted. A reader
/// meets the entries after it as missing, so an import took part of a book
/// without a word. A rewrite loses them for good: `Archive.remove`, which
/// Edit Book Info's save into an EPUB ends in, copies only the entries listed
/// and writes a directory of only those, so the saved file would hold
/// nothing from that entry on.
///
/// Any entry left out refuses an import, even a picture no one hears, since
/// the entries after it are lost with it, and most readers take a part that
/// is not there (a slide, the styles) for one the document never had. An
/// EPUB alone imports without the check: its own report names each chapter
/// that is missing (`ExtractionReport`).
package enum ArchiveListing {

    /// The words that complete "The file “…” in this book is damaged or
    /// incomplete: …" for the first entry a listing leaves out.
    package static let leftOutReason = "the archive records it, but it could not be read" // l10n: no (a parser's damage reason)

    /// Whether a listing that ended early refuses the archive. False only
    /// while a book already in the library is opened with no text of it kept
    /// here (`BookContentAnalysisService.load`): it is read as far as its
    /// archive goes, since such a book must never become unreadable.
    @TaskLocal package static var isEnforced = true

    /// Refuses `archive` when its listing left out an entry it holds
    /// (`ZipCentralDirectory.shortfall(ofListing:of:lookingPastCount:)`). The
    /// caller counts the entries as it reads them, so the archive is not
    /// listed again.
    /// - Parameters:
    ///   - listed: How many entries the listing held, folders and links
    ///     among them.
    ///   - lookingPastCount: Whether an entry that the archive's own count
    ///     leaves out is looked for here. `UnlockedSources.refuseIfLocked`
    ///     looks for one in every archive it scans for a password, so only
    ///     an archive it is not asked about needs this (B114).
    ///   - damage: The caller's own error for a damaged file of its format,
    ///     given the path of the first entry the listing left out, as
    ///     TextMouth's own reading of the central directory names it, and
    ///     `leftOutReason`.
    /// - Throws: What `damage` makes; `EncryptedArchiveError` when that entry
    ///   is encrypted; `FileImportError.unreadableArchive` when it has no
    ///   name, because the central directory itself does not hold together;
    ///   and `ArchiveBudgetError.tooManyEntries` for an archive of more
    ///   entries than its count can say.
    package static func refuseShortListing(
        holding listed: Int,
        of archive: Archive,
        lookingPastCount: Bool = false,
        damage: (_ file: String, _ reason: String) -> Error
    ) throws {
        guard isEnforced else { return }
        switch ZipCentralDirectory.shortfall(ofListing: listed, of: archive, lookingPastCount: lookingPastCount) {
        case nil:
            return
        case .leftOut(let entry):
            throw entry.isEncrypted ? EncryptedArchiveError(names: [entry.name]) : damage(entry.name, leftOutReason)
        case .brokenDirectory:
            throw FileImportError.unreadableArchive
        case .uncounted(let total):
            throw ArchiveBudgetError.tooManyEntries(
                count: total, limit: ArchiveLimits.current.maximumEntries, withNestedArchives: false
            )
        }
    }

    /// Refuses `archive`, opened from the file at `url`, which is about to be
    /// rewritten from its listing (B65), as the check above does, and also
    /// with `FileImportError.unreadableArchive` when the file has no end
    /// record to hold the listing to.
    package static func refuseShortListing(
        of archive: Archive,
        inFileAt url: URL,
        damage: (_ file: String, _ reason: String) -> Error
    ) throws {
        guard ZipCentralDirectory.hasEndRecord(inFileAt: url) else { throw FileImportError.unreadableArchive }
        try refuseShortListing(holding: archive.reduce(0) { count, _ in count + 1 }, of: archive, damage: damage)
    }
}

// MARK: - Sizes ZIPFoundation Cannot Read

extension ArchiveEntry {
    /// Whether a size the archive records for the entry is past what an
    /// `Int64` holds, which only a crafted ZIP64 entry can be (B61).
    /// ZIPFoundation 0.9.20 turned the recorded size into an `Int64` to read
    /// an entry (`Archive.readCompressed`, `readUncompressed`), behind a
    /// guard, `size <= .max`, that compared with `UInt64.max` and so never
    /// refused: such an entry trapped it. ZIPFoundation 0.9.21 (B65) refuses
    /// it with `Archive.ArchiveError.invalidEntrySize` instead, and both
    /// sizes are the central directory's, which it reads by. No entry that
    /// answers true is handed to `Archive.extract` all the same
    /// (`ArchiveEntryReader`, `KFXPackage`): the guard here throws the same
    /// error before ZIPFoundation is asked, and refuses an uncompressed size
    /// past an `Int64` too, which ZIPFoundation's reads leave alone.
    package var recordsSizePastInt64: Bool {
        let largest = UInt64(Int64.max)
        return compressedSize > largest || uncompressedSize > largest
    }
}

// MARK: - Checksums

extension ArchiveEntry {
    /// Whether `checksum`, of the bytes read from the entry, is the one the
    /// archive stores for it.
    ///
    /// ZIPFoundation's `extract` returns the checksum of what it read without
    /// comparing the two, so a reader that does not ask takes damaged bytes
    /// for sound ones: text reads garbled, and audio plays as noise. A stored
    /// 0 cannot judge the bytes, and passes: a writer that never filled the
    /// checksum in leaves 0. (Empty data's own checksum is 0 as well, and it
    /// has nothing to verify.) A reader refuses bytes that fail with
    /// `Archive.ArchiveError.invalidCRC32`, which
    /// `ArchiveEntryReader.unreadableReason` puts into words.
    package func matches(_ checksum: CRC32) -> Bool {
        self.checksum == 0 || checksum == self.checksum
    }
}

// MARK: - Reading

/// The one way TextMouth takes an entry's bytes out of a ZIP archive,
/// whether into memory for a reader or onto disk for an import (TODO I05).
///
/// ZIPFoundation inflates a compressed entry until its compressed bytes run
/// out, however small a size the archive records for it, so every read here
/// counts the bytes as they come out and stops at the first chunk past the
/// most the entry may hold, before anything is done with that chunk.
package enum ArchiveEntryReader {

    /// Why the data of `entry` could not be read, in the words that complete
    /// "The file “…” in this book is damaged or incomplete: …" (`PackageDamage`),
    /// for a reader to put in its own damage error when `read` or `stream`
    /// threw `error`, ZIPFoundation's, rather than an overflow. The reader
    /// tells the listener the file is damaged and to get a fresh copy; this
    /// keeps what went wrong, ZIPFoundation's own error, in the debug log as
    /// one import event that begins with `tag`.
    package static func unreadableReason(of entry: ArchiveEntry, error: Error, tag: String) -> String {
        // The entry's path is its place inside the archive, a package-relative
        // name and no absolute path, which the log policy allows.
        let member = entry.path
        DiagnosticLog.event(.import, "\(tag): \(member): \(String(describing: error))")
        if case Archive.ArchiveError.invalidCRC32 = error {
            return "its contents do not match the checksum stored with them" // l10n: no (a parser's damage reason)
        }
        return entry.isCompressed ? "its compressed data could not be decoded" : "its data could not be read" // l10n: no (a parser's damage reason)
    }

    /// A document's text can still parse with changed words. Hold the
    /// import to the ZIP's checksum, but leave an older book readable to
    /// the same extent as when its listing ends early.
    static func readDocumentPart(
        _ entry: ArchiveEntry, in archive: Archive, limit: Int64? = nil, holdingToDeclaredSize: Bool = false
    ) throws -> Data {
        let part = try read(entry, in: archive, limit: limit, holdingToDeclaredSize: holdingToDeclaredSize)
        if ArchiveListing.isEnforced, !entry.matches(part.checksum) { throw Archive.ArchiveError.invalidCRC32 }
        return part.data
    }

    /// Reads `entry` of `archive` wholly into memory and returns its bytes
    /// with the checksum of the bytes read, which the caller may hold to
    /// the one the archive stores (`ArchiveEntry.matches(_:)`).
    /// - Parameters:
    ///   - limit: The most bytes the entry may hold; by default the limit
    ///     `ArchiveEntryLimits.current` sets for its path. An entry that
    ///     declares more is refused before any of it is read.
    ///   - holdingToDeclaredSize: Whether an entry that holds more than the
    ///     archive records for it is refused as well, as an import that
    ///     budgets by the sizes an archive declares needs.
    /// - Throws: `ArchiveEntryOverflow` when the entry holds too much, or
    ///   ZIPFoundation's own error when its data cannot be read.
    package static func read(
        _ entry: ArchiveEntry,
        in archive: Archive,
        limit: Int64? = nil,
        holdingToDeclaredSize: Bool = false
    ) throws -> (data: Data, checksum: CRC32) {
        let limit = limit ?? ArchiveEntryLimits.current.limit(forEntryAt: entry.path)
        let declared = Int64(clamping: entry.uncompressedSize)
        guard declared <= limit else {
            throw ArchiveEntryOverflow.pastLimit(path: entry.path, limit: limit)
        }
        // Within the limit, an import holds the entry to the smaller bound,
        // the size the archive declares; a reader holds it to the limit.
        let maximumBytes = holdingToDeclaredSize ? declared : limit
        let overflow: ArchiveEntryOverflow = holdingToDeclaredSize
            ? .pastDeclaredSize(path: entry.path, declared: declared)
            : .pastLimit(path: entry.path, limit: limit)
        var data = Data()
        let checksum = try stream(entry, in: archive, maximumBytes: maximumBytes, overflow: overflow) { chunk in
            // ZIPFoundation reuses each chunk's buffer, so its bytes are
            // copied here rather than the chunk kept.
            data.append(chunk)
        }
        return (data, checksum)
    }

    /// Streams `entry`'s bytes to `consume` as they come out of `archive`,
    /// holding the entry to the size the archive records for it, and
    /// returns the checksum of the bytes read: for a caller that writes an
    /// entry out rather than holding it whole, and whose budget admitted that
    /// size (`ArchiveBudget`). `consume` must copy or write each chunk before
    /// it returns: ZIPFoundation reuses its buffer.
    /// - Throws: `ArchiveEntryOverflow.pastDeclaredSize` at the first chunk
    ///   past the recorded size, any error `consume` throws, or
    ///   ZIPFoundation's own error when the entry's data cannot be read.
    package static func stream(_ entry: ArchiveEntry, in archive: Archive, consume: (Data) throws -> Void) throws -> CRC32 {
        let declared = Int64(clamping: entry.uncompressedSize)
        return try stream(
            entry,
            in: archive,
            maximumBytes: declared,
            overflow: .pastDeclaredSize(path: entry.path, declared: declared),
            consume: consume
        )
    }

    /// Streams `entry`'s bytes to `consume`, throwing `overflow` instead of
    /// passing on the chunk that takes the entry past `maximumBytes`.
    /// - Throws: also `Archive.ArchiveError.invalidEntrySize`, before any
    ///   byte is read, for an entry that records a size past what an `Int64`
    ///   holds (`ArchiveEntry.recordsSizePastInt64`): the error ZIPFoundation 0.9.21's
    ///   own guard throws, which each caller meets as it meets any entry
    ///   ZIPFoundation cannot read.
    private static func stream(
        _ entry: ArchiveEntry,
        in archive: Archive,
        maximumBytes: Int64,
        overflow: ArchiveEntryOverflow,
        consume: (Data) throws -> Void
    ) throws -> CRC32 {
        guard !entry.recordsSizePastInt64 else { throw Archive.ArchiveError.invalidEntrySize }
        var produced: Int64 = 0
        return try archive.extract(entry.entry, skipCRC32: false) { chunk in
            produced += Int64(chunk.count)
            guard produced <= maximumBytes else { throw overflow }
            try consume(chunk)
        }
    }
}
