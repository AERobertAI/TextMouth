import Foundation
import TextMouthBase
import ZIPFoundation

// MARK: - Limits

/// How much one ZIP import may extract to disk (TODO I05). An archive is
/// inspected before anything is written, and refused when it exceeds any of
/// these; archives a batch finds inside it count toward the same totals.
///
/// - `audioArchiveExpansion`, 8 GB, for an import whose archives hold audio
///   or other archives (which may hold audio). The longest commercial
///   audiobooks run 50 to 60 hours: 2.9 to 3.5 GB as 128 kbps MP3, under
///   7 GB even at 256 kbps; a 12-hour book as CD-quality WAVE is about
///   7.6 GB. Every real single audiobook fits, with room to spare.
/// - `otherArchiveExpansion`, 2 GB, for archives of books without audio.
///   An EPUB is typically 1 to 5 MB, so a batch of 400 books is about
///   1.2 GB, and even books heavy with images fit by the dozen. A text
///   archive past 2 GB is a whole library export, better imported in parts.
/// - `maximumEntries`, 10,000 files, folders, and links. The largest DAISY
///   2.02 audio books hold a few thousand files (a SMIL file and an audio
///   file per section, and the text), and a 1,000-book library export holds
///   about 3,000 (a book, a cover, and metadata each); an archive of
///   hundreds of thousands of tiny entries, a common archive bomb, is
///   refused before it creates any.
/// - `maximumNestingDepth`, 1: a batch unpacks archives found inside the
///   archive, but not archives inside those, since an archive can hold
///   itself. This was already the batch's behavior; it is now explicit.
/// - `freeSpaceReserve`, 1 GB: what an import leaves free on the disk it
///   extracts to, for the system's swap and logs and for the library's own
///   writes (each book's text cache and record, and the library index).
///   On this project's development Mac, a 245 GB volume with about 13 GB
///   free, that still lets an 8 GB audiobook in while stopping an import
///   that would fill the disk.
package struct ArchiveLimits: Sendable {
    /// The most an import of archives holding audio or other archives may
    /// extract, in bytes.
    package var audioArchiveExpansion: Int64
    /// The most an import of archives of books without audio may extract,
    /// in bytes.
    package var otherArchiveExpansion: Int64
    /// The most entries an import may extract.
    package var maximumEntries: Int
    /// How many levels of archives inside the archive a batch unpacks.
    package var maximumNestingDepth: Int
    /// The bytes an import leaves free on the disk it extracts to.
    package var freeSpaceReserve: Int64
    /// The free bytes on the volume holding a location, or nil when the
    /// system cannot tell; tests supply their own figure.
    package var freeSpace: @Sendable (URL) -> Int64?
    /// Whether copying the file at the first location to the second costs
    /// almost no space, because the volume clones the file (APFS shares its
    /// blocks until one side is changed). Imports that copy files whole
    /// (`FileImportService.requireRoom(forCopying:onVolumeOf:)`) count such
    /// a file as empty. A copy that is not known to be a clone counts in
    /// full, so tests that need a full copy supply `false`.
    package var copyIsClone: @Sendable (URL, URL) -> Bool = { _, _ in false }

    /// The documented limits every import uses.
    package static let standard = ArchiveLimits(
        audioArchiveExpansion: 8_000_000_000,
        otherArchiveExpansion: 2_000_000_000,
        maximumEntries: 10_000,
        maximumNestingDepth: 1,
        freeSpaceReserve: 1_000_000_000,
        freeSpace: { ArchiveLimits.volumeFreeSpace(at: $0) },
        copyIsClone: { ArchiveLimits.volumeClonesCopy(from: $0, to: $1) }
    )

    /// The limits imports use: `standard`, unless a test binds smaller ones
    /// with `ArchiveLimits.$current.withValue(_:operation:)`, which changes
    /// only the imports that operation runs on its own thread.
    @TaskLocal package static var current = ArchiveLimits.standard

    /// The free space on the volume holding `location`, or on the volume of
    /// its nearest existing folder when it does not exist yet: the capacity
    /// the system reports for important use, which counts the purgeable
    /// space it frees on demand, as Apple recommends for work the user asked
    /// for; or the plain available capacity where that is not reported.
    /// Nil when the system reports neither.
    package static func volumeFreeSpace(at location: URL) -> Int64? {
        var existing = location.standardizedFileURL
        while !FileManager.default.fileExists(atPath: existing.path) {
            let parent = existing.deletingLastPathComponent()
            guard parent.path != existing.path else { return nil }
            existing = parent
        }
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? existing.resourceValues(forKeys: keys) else { return nil }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return values.volumeAvailableCapacity.map(Int64.init)
    }

    /// Whether `FileManager.copyItem` of the file at `source` into the
    /// folder at `destination` clones it: both are on one volume, and that
    /// volume supports cloning (APFS does; HFS+ and exFAT copy every byte).
    /// False when either volume cannot be told, or when the file is still in
    /// the cloud (a copy downloads it in full), so a doubtful copy counts
    /// in full.
    package static func volumeClonesCopy(from source: URL, to destination: URL) -> Bool {
        guard !DatalessFiles.isDataless(source),
              VolumeIdentity.areOnSameVolume(source, destination) else { return false }
        let values = try? destination.resourceValues(forKeys: [.volumeSupportsFileCloningKey])
        return values?.volumeSupportsFileCloning == true
    }
}

// MARK: - Inspection

/// What an archive declares about itself in its central directory, read
/// without extracting anything.
package struct ArchiveInspection: Equatable, Sendable {
    /// How many entries (files, folders, and links) it holds.
    package var entryCount: Int
    /// The total size its entries declare once extracted, in bytes.
    package var declaredSize: Int64
    /// Whether it holds an audio file, or another archive, which may.
    package var holdsAudioOrArchives: Bool

    /// An inspection with exactly these figures.
    package init(entryCount: Int, declaredSize: Int64, holdsAudioOrArchives: Bool) {
        self.entryCount = entryCount
        self.declaredSize = declaredSize
        self.holdsAudioOrArchives = holdsAudioOrArchives
    }

    /// Inspects `archive`. Sizes past what 64 bits can count are counted as
    /// the most they can, which no limit allows.
    package init(of archive: Archive) {
        var entryCount = 0
        var declaredSize: Int64 = 0
        var holdsAudioOrArchives = false
        for entry in archive {
            entryCount += 1
            declaredSize = Self.saturatingSum(declaredSize, Int64(clamping: entry.uncompressedSize))
            if !holdsAudioOrArchives, entry.type == .file {
                holdsAudioOrArchives = Self.holdsAudioOrArchive(atPath: entry.path)
            }
        }
        self.init(entryCount: entryCount, declaredSize: declaredSize, holdsAudioOrArchives: holdsAudioOrArchives)
    }

    /// Inspects the RAR or 7z archive `archive` from its headers: every
    /// member counts as an entry, and its files' declared sizes as the size
    /// (FMT58, FMT60). A file that declares no size counts as none here; its
    /// unpacking is held to the budget as it is written.
    package init<Source: OwnArchive>(of archive: Source) {
        let files = archive.members.filter(\.isFile)
        self.init(
            entryCount: archive.members.count,
            declaredSize: files.reduce(Int64(0)) { Self.saturatingSum($0, $1.unpackedSize ?? 0) },
            holdsAudioOrArchives: files.contains { Self.holdsAudioOrArchive(atPath: $0.name) }
        )
    }

    /// The extensions of the archives a batch unpacks when it finds them
    /// inside an archive: ZIP, RAR (FMT58), 7z (FMT60), and tar, plain or
    /// compressed whole (FMT61), Zstandard's .tzst too (FMT62).
    package static let archiveExtensions: Set<String> = ["zip", "rar", "7z", "tar", "tgz", "tbz2", "tbz", "txz", "tzst"]

    /// Whether the file named `name` is an archive of books, which an import
    /// unpacks as a collection: by `archiveExtensions`, or a compressed file
    /// whose name before its compression's extension is one's
    /// ("books.tar.gz", "books.zip.xz"; FMT61).
    package static func isArchive(named name: String) -> Bool {
        let fileExtension = (name as NSString).pathExtension.lowercased()
        if archiveExtensions.contains(fileExtension) { return true }
        guard TarArchive.compressionExtensions.contains(fileExtension) else { return false }
        return archiveExtensions.contains(((name as NSString).deletingPathExtension as NSString).pathExtension.lowercased())
    }

    /// Whether a batch unpacks the file named `name` when it finds it inside
    /// an archive: an archive of books, or a compressed file of one book
    /// ("book.epub.gz"), whose one file is unpacked as an archive's are.
    package static func isArchiveOrCompressedFile(named name: String) -> Bool {
        isArchive(named: name) || TarArchive.compressionExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// The name of the archive at `url` less its extension: both of a
    /// compressed archive's ("Talks" of "Talks.tar.gz", "Shelf" of
    /// "Shelf.zip.xz"; FMT61), as a stand-in, or an audiobook of tracks, is
    /// named for it.
    package static func baseName(ofArchive url: URL) -> String {
        let name = url.deletingPathExtension()
        guard TarArchive.compressionExtensions.contains(url.pathExtension.lowercased()),
              archiveExtensions.contains(name.pathExtension.lowercased()) else { return name.lastPathComponent }
        return name.deletingPathExtension().lastPathComponent
    }

    /// Whether the file at `path` inside an archive is an audio file, or
    /// another archive or a compressed file, which may hold some: either
    /// gives its archive the larger expansion limit.
    package static func holdsAudioOrArchive(atPath path: String) -> Bool {
        ArchiveEntryLimits.isAudio(path) || isArchiveOrCompressedFile(named: (path as NSString).lastPathComponent)
    }

    /// `first` plus `second`, or the largest size when the sum overflows.
    package static func saturatingSum(_ first: Int64, _ second: Int64) -> Int64 {
        let (sum, overflowed) = first.addingReportingOverflow(second)
        return overflowed ? .max : sum
    }
}

// MARK: - Refusals

/// Why an import's archives were refused or stopped (TODO I05). Each
/// description states the figures and the limit, in words VoiceOver reads
/// as numbers with their units; an import failure puts it after "Extracting
/// the archive failed: ".
package enum ArchiveBudgetError: LocalizedError, Equatable {
    /// The archives' declared total, `declared` bytes, exceeds `limit`, the
    /// limit for archives that do or do not hold audio or other archives.
    /// `withNestedArchives` when the total counts archives found inside.
    case expandsPastLimit(declared: Int64, limit: Int64, holdsAudioOrArchives: Bool, withNestedArchives: Bool)
    /// The archives hold `count` entries, more than `limit`.
    case tooManyEntries(count: Int, limit: Int, withNestedArchives: Bool)
    /// The archive (or `nestedArchive`, found inside it) declares `needed`
    /// bytes, but the disk it extracts to has only `available` free, and
    /// `reserve` must stay free.
    case notEnoughSpace(nestedArchive: String?, needed: Int64, available: Int64, reserve: Int64)
    /// Extraction wrote more than `declared`, the total the archives
    /// declare, so it stopped: only a damaged or crafted archive does that.
    case extractedPastDeclaredSize(declared: Int64)

    package var errorDescription: String? {
        let size = ArchiveFigures.size
        switch self {
        case let .expandsPastLimit(declared, limit, holdsAudioOrArchives, withNestedArchives):
            // Four whole sentences: the archive alone or with those inside it, and the kind of archive.
            switch (withNestedArchives, holdsAudioOrArchives) {
            case (false, true):
                // Translators: Why an import's archive was refused. %1$@ is the size the archive expands to, such as "2 GB"; %2$@ is the limit for archives that hold audio or other archives.
                return InterfaceText.line("archiveBudgetError.expandsPastLimit.holding", "The archive expands to \(size(declared)), more than the \(size(limit)) TextMouth extracts from archives holding audio or other archives.")
            case (false, false):
                // Translators: Why an import's archive was refused. %1$@ is the size the archive expands to, such as "2 GB"; %2$@ is the limit for archives that hold no audio.
                return InterfaceText.line("archiveBudgetError.expandsPastLimit.without", "The archive expands to \(size(declared)), more than the \(size(limit)) TextMouth extracts from archives without audio.")
            case (true, true):
                // Translators: Why an import's archive was refused when it holds other archives. %1$@ is the total size they expand to, such as "2 GB"; %2$@ is the limit for archives that hold audio or other archives.
                return InterfaceText.line("archiveBudgetError.expandsPastLimit.innerHolding", "Together with the archives inside it, the archive expands to \(size(declared)), more than the \(size(limit)) TextMouth extracts from archives holding audio or other archives.")
            case (true, false):
                // Translators: Why an import's archive was refused when it holds other archives. %1$@ is the total size they expand to, such as "2 GB"; %2$@ is the limit for archives that hold no audio.
                return InterfaceText.line("archiveBudgetError.expandsPastLimit.innerWithout", "Together with the archives inside it, the archive expands to \(size(declared)), more than the \(size(limit)) TextMouth extracts from archives without audio.")
            }
        case let .tooManyEntries(count, limit, withNestedArchives):
            return withNestedArchives
                // Translators: Why an import's archive was refused when it holds other archives. %1$@ is how many files and folders they hold in all, already formatted; %2$@ is the limit, already formatted.
                ? InterfaceText.line("archiveBudgetError.tooManyEntries.together", "Together with the archives inside it, the archive holds \(ArchiveFigures.count(count)) files and folders, more than the \(ArchiveFigures.count(limit)) TextMouth extracts in one import.")
                // Translators: Why an import's archive was refused: it holds too many files and folders. %1$@ is how many it holds, already formatted; %2$@ is the limit, already formatted.
                : InterfaceText.line("archiveBudgetError.tooManyEntries.extracts", "The archive holds \(ArchiveFigures.count(count)) files and folders, more than the \(ArchiveFigures.count(limit)) TextMouth extracts in one import.")
        case let .notEnoughSpace(nestedArchive, needed, available, reserve):
            // The last sentence's "it" is the archive, which the first sentence names.
            // Translators: Last sentence of why an import's archive was refused for want of disk space: what to do. "It" is the archive.
            let advice = InterfaceText.line("archiveBudgetError.notEnoughSpace.import", "Free up space, then import it again.")
            let sentence = nestedArchive.map {
                // Translators: First sentence of why an import's archive was refused for want of disk space, when the archive is inside another. %1$@ is the inner archive's name; %2$@ is the size it expands to; %3$@ is the free space; %4$@ is the space TextMouth keeps free.
                InterfaceText.line("archiveBudgetError.notEnoughSpace.inside", "The archive “\($0)” inside it expands to \(size(needed)), but the disk holding the TextMouth library has only \(size(available)) free, and TextMouth keeps \(size(reserve)) of it free.")
            // Translators: First sentence of why an import's archive was refused for want of disk space. %1$@ is the size the archive expands to; %2$@ is the free space; %3$@ is the space TextMouth keeps free.
            } ?? InterfaceText.line("archiveBudgetError.notEnoughSpace.expands", "The archive expands to \(size(needed)), but the disk holding the TextMouth library has only \(size(available)) free, and TextMouth keeps \(size(reserve)) of it free.")
            return SentenceWording.joined([sentence, advice])
        case let .extractedPastDeclaredSize(declared):
            return SentenceWording.joined([
                // Translators: First sentence of why an import's archive stopped extracting: it holds more than it declares. %@ is the size it declares, such as "2 GB".
                InterfaceText.line("archiveBudgetError.pastDeclaredSize", "The archive holds more than the \(size(declared)) it declares, so extraction stopped."),
                // Translators: Last sentence of why an import's archive stopped extracting: what to do.
                InterfaceText.line("archiveBudgetError.pastDeclaredSizeFix", "Get a fresh copy of the archive, then import it again."),
            ])
        }
    }

}

// MARK: - Budget

/// The running account of one import's archives against `ArchiveLimits`
/// (TODO I05). Each archive is admitted before anything of it is written;
/// what extraction writes is then charged against what the admitted
/// archives declared, so an archive whose sizes lie is stopped too. A batch
/// shares one budget among its archive and the archives found inside it.
///
/// Not thread-safe: an import uses its budget on its own thread.
package final class ArchiveBudget {
    /// The limits this import is held to.
    package let limits: ArchiveLimits
    /// The bytes the admitted archives declare: the most extraction may write.
    package private(set) var declaredTotal: Int64 = 0
    /// The entries the admitted archives hold.
    package private(set) var entryTotal = 0
    /// The bytes extraction has written so far.
    package private(set) var extractedTotal: Int64 = 0
    /// Whether any admitted archive holds audio or other archives, which
    /// raises the expansion limit to the audio one.
    package private(set) var holdsAudioOrArchives = false
    /// How many archives have been admitted.
    package private(set) var admittedArchives = 0
    /// The first refusal raised while entries were read, kept for a caller
    /// whose reader sets read errors aside and carries on, as the DAISY audio
    /// converter does for each audio file it cannot copy.
    package private(set) var violation: Error?

    /// A budget holding an import to `limits`: by default the current ones.
    package init(limits: ArchiveLimits = .current) {
        self.limits = limits
    }

    /// Admits the archive `inspection` describes, to be extracted into
    /// `destination`, after checking, in this order, that the import's
    /// entries stay within the entry limit, that its declared total stays
    /// within the expansion limit (the audio one once any admitted archive
    /// holds audio or other archives), and that the disk holding
    /// `destination` keeps the reserve free once this archive is out.
    /// `nestedArchive` names an archive found inside the one imported.
    /// - Throws: `ArchiveBudgetError` naming the figures and the limit; the
    ///   budget is then unchanged.
    package func admit(_ inspection: ArchiveInspection, extractingInto destination: URL, nestedArchive: String? = nil) throws {
        let withNestedArchives = admittedArchives > 0
        let entries = entryTotal.addingReportingOverflow(inspection.entryCount)
        let entryCount = entries.overflow ? Int.max : entries.partialValue
        guard entryCount <= limits.maximumEntries else {
            throw ArchiveBudgetError.tooManyEntries(
                count: entryCount, limit: limits.maximumEntries, withNestedArchives: withNestedArchives
            )
        }

        let holdsAudio = holdsAudioOrArchives || inspection.holdsAudioOrArchives
        let limit = holdsAudio ? limits.audioArchiveExpansion : limits.otherArchiveExpansion
        let declared = ArchiveInspection.saturatingSum(declaredTotal, inspection.declaredSize)
        guard declared <= limit else {
            throw ArchiveBudgetError.expandsPastLimit(
                declared: declared, limit: limit, holdsAudioOrArchives: holdsAudio, withNestedArchives: withNestedArchives
            )
        }

        // The disk is asked now, so space the import's earlier archives took
        // is already gone from the answer; only this archive is still to come.
        if let available = limits.freeSpace(destination),
           available - limits.freeSpaceReserve < inspection.declaredSize {
            throw ArchiveBudgetError.notEnoughSpace(
                nestedArchive: nestedArchive,
                needed: inspection.declaredSize,
                available: available,
                reserve: limits.freeSpaceReserve
            )
        }

        entryTotal = entryCount
        declaredTotal = declared
        holdsAudioOrArchives = holdsAudio
        admittedArchives += 1
    }

    /// Charges `bytes` just written to the import.
    /// - Throws: `ArchiveBudgetError.extractedPastDeclaredSize`, recorded as
    ///   the budget's violation, once the import has written more than its
    ///   admitted archives declare.
    package func charge(_ bytes: Int64) throws {
        extractedTotal = ArchiveInspection.saturatingSum(extractedTotal, bytes)
        guard extractedTotal <= declaredTotal else {
            throw record(ArchiveBudgetError.extractedPastDeclaredSize(declared: declaredTotal))
        }
    }

    /// Keeps `error` as the budget's violation unless one is already kept,
    /// and returns it, for the caller to throw.
    @discardableResult
    package func record(_ error: Error) -> Error {
        if violation == nil {
            violation = error
        }
        return error
    }
}
