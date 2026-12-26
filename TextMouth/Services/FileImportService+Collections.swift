import Foundation
import TextMouthBase
import TextMouthParsers
import ZIPFoundation

// MARK: - Importing a Collection (FR65, FR66)

/// What the import of one archive brought: one book (a DAISY book, an
/// audiobook's tracks), or a batch of books.
enum CollectionImport {
    case book(ImportedBook)
    case batch(ZipImportResult)
}

/// Who hears how the import of one archive moves, for the import overlay
/// (FR10): each is asked for only by the kind of import that tells it.
struct CollectionImportObservers {
    /// The observer of an archive that holds one book, made when the
    /// archive is found to hold one (it names the book in the overlay).
    var book: () -> ImportStepObserver? = { nil }
    /// Told how far the extraction of an audiobook's tracks has got.
    var extraction: () -> ((ArchiveExtractionProgress) -> Void)? = { nil }
    /// Told how a batch of books moves.
    var batch: ((ZipImportProgress) -> Void)?
}

/// The recording whose bytes the import verified. Never trust a library
/// row alone, or a transcript in a package that is no longer listed.
struct ArchiveRecording: Equatable, Sendable {
    let id: UUID
    let package: URL
    let hash: String

    /// Keep only what the caption comparison and the final insertion need.
    init(_ book: Book) {
        id = book.id
        package = book.tmbDirectory
        hash = book.md5Hash
    }
}

/// An extracted file may belong to several recordings. Only one needs to
/// join the library. Keep their IDs until insertion, never an extraction URL.
struct PendingArchiveCompanion {
    let name: String
    let owners: Set<UUID>
}

/// What the imported books took or reported themselves, and what a
/// skipped duplicate left behind, in either order (B284).
struct ArchiveCompanions {
    private var files: [URL] = []
    private var owners: [String: Set<UUID>] = [:]
    private let stems: Set<String>?

    /// Start with the files discovery actually saw. A lookup alone can
    /// miss a differently spelled correction file or Kindle page file.
    init(files: [URL]? = nil) {
        stems = files.map { Set($0.map(Self.stem)) }
        for file in files ?? [] { note(file, takenBy: nil) }
    }

    /// Match within one folder. Only disk lookups, below, settle the actual case.
    private static func stem(_ file: URL) -> String {
        CompanionFiles.caseFolded(file.deletingPathExtension().path)
    }

    /// URL bases may differ between enumeration and lookup. Use the stored path.
    private mutating func note(_ file: URL, takenBy id: UUID?) {
        let path = file.path
        if owners[path] == nil {
            files.append(file)
            owners[path] = []
        }
        if let id { owners[path]?.insert(id) }
    }

    /// Use the same lookups as staging. Keep the spelling on disk, even
    /// when the volume found the file under another capitalization.
    mutating func record(beside file: URL, takenBy id: UUID? = nil, verified: ArchiveRecording? = nil) {
        // No extra filesystem lookups for a batch of tracks alone.
        if let stems, stems.isEmpty || !stems.contains(Self.stem(file)) { return }
        let format = BookFormat.format(forExtension: file.pathExtension.lowercased())
        guard format == .audio || format == .mobi else { return }
        let folder = file.deletingLastPathComponent()
        if format == .audio,
           let caption = TranscriptPairing.besideFile(file).foundFile(forTrack: file.lastPathComponent) {
            let owner = id ?? (Self.holdsCaption(caption, in: verified) ? verified?.id : nil)
            note(folder.appendingPathComponent(caption.name), takenBy: owner)
        }
        if let other = format == .audio ? OwnAudioConverter.companion(of: file) : KindlePageFile.companion(of: file) {
            let name = (try? other.resourceValues(forKeys: [.nameKey]))?.name ?? other.lastPathComponent
            note(folder.appendingPathComponent(name), takenBy: id)
        }
    }

    /// Files no imported book took. A failed attachment already has its own notice.
    var leftOut: [ZipImportFailure] {
        let unused = files.filter { owners[$0.path]?.isEmpty == true }
        return unused.map { ZipImportFailure.companion($0.lastPathComponent) }
            .sortedStably { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    /// A duplicate found at insertion can still leave one of these files behind.
    var pending: [PendingArchiveCompanion] {
        files.compactMap { file in
            guard let ids = owners[file.path], !ids.isEmpty else { return nil }
            return PendingArchiveCompanion(name: file.lastPathComponent, owners: ids)
        }
    }

    /// A mixed archive imports each book separately. No such import takes
    /// the collection's cover, cue sheets, or chapter list (B289). Only
    /// count conventional names or a picture or JSON named for its book.
    static func recognized(among extras: [URL], beside books: [URL]) -> [URL] {
        guard !extras.isEmpty, !books.isEmpty else { return [] }

        let audio = Set(BookFormat.audio.fileExtensions)
        let recordings = Set(books.filter { audio.contains($0.pathExtension.lowercased()) }.map(stem))
        let titles = Set(books.map(stem))
        let covers = ["cover", "front", "folder"]
        let chapterFiles = [AudioManifest.fileName, PackageFileNames.podcastChaptersFileName.lowercased(),
                            PackageFileNames.transcriptFileName, "chapters.json"]
        return extras.compactMap { file in
            let name = file.lastPathComponent
            let ending = file.pathExtension.lowercased()
            if ending == KindlePageFile.fileExtension || ending == OwnAudioFormat.wavPack.companionExtension {
                return file
            }
            if BookFormat.picture.fileExtensions.contains(ending) {
                guard covers.contains(file.deletingPathExtension().lastPathComponent.lowercased())
                        || titles.contains(stem(file)) else { return nil }
            } else if ending == "json", !recordings.isEmpty {
                let lower = name.lowercased()
                guard chapterFiles.contains(lower) || lower.hasSuffix(".chapters.json")
                        || lower.hasSuffix(".transcript.json") || recordings.contains(stem(file)) else { return nil }
            } else if !CueSheet.isCueSheet(file) {
                return nil
            }
            return file
        }
    }

    /// Compare exactly what attaching the caption would store, including word timings.
    /// A missing, damaged, truncated or stale transcript cannot prove a match.
    private static func holdsCaption(
        _ caption: TranscriptPairing.FoundFile, in verified: ArchiveRecording?
    ) -> Bool {
        guard let verified, case .found(let transcript) = TranscriptStore.read(from: verified.package),
              transcript.files.count == 1, let track = transcript.files.first,
              track.fingerprint.digest == verified.hash,
              let document = try? TimedTextReader.read(fileAt: caption.url, as: caption.format),
              document.skippedCueCount == 0, document.cutCueCount == 0 else { return false }
        return track.sentences == document.sentences
    }
}

extension FileImportService {
    /// Imports the archive `url` the person chose, a ZIP or RAR archive of
    /// one book or of many, made ready as `collection` (`CollectionArchive`:
    /// read as it is, its stand-in, or its plain copy), so that a protected
    /// archive and a RAR one are detected and extracted as a plain ZIP
    /// archive is:
    ///
    /// - one holding a DAISY book is that book, with its audio when it has some;
    /// - one holding only an audiobook's tracks is that audiobook;
    /// - any other is a batch of books, each imported on its own.
    ///
    /// A RAR archive too large for a stand-in is extracted straight to disk
    /// (FR66), as separate books or as one audiobook, as the person chose.
    /// - Parameters:
    ///   - existingBooks: the checksums and IDs of the books the library
    ///     holds, asked for only by a batch, which skips them.
    ///   - match: what the library's books hold of a checksum among those
    ///     (`importSupportedFiles`).
    ///   - chapterNames: what hears a DAISY talking book's audio to name the
    ///     chapters its book names only with numbers (FMT63); nil names none.
    /// - Throws: what each import throws.
    static func importCollection(
        _ collection: CollectionArchive,
        chosen url: URL,
        toFolder folderPath: String,
        observers: CollectionImportObservers,
        existingBooks: () -> (hashes: Set<String>, ids: Set<UUID>),
        match: @escaping (String) -> LibraryChecksumMatch = { _ in .held },
        isCancelled: @escaping ImportCancellationCheck,
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) throws -> CollectionImport {
        switch collection.form {
        case .largeArchive(let archive, .oneAudiobook):
            return .book(try importLargeArchiveTracks(
                archive, from: url, toFolder: folderPath,
                observer: observers.book(), extraction: observers.extraction(), isCancelled: isCancelled))
        case .largeArchive(let archive, .separateBooks):
            let existing = existingBooks()
            return .batch(try importLargeArchive(
                archive, from: url, toFolder: folderPath,
                existingHashes: existing.hashes, existingBookIDs: existing.ids, match: match,
                progress: observers.batch, isCancelled: isCancelled))
        case .zip(let archiveURL):
            let original = collection.original
            if DAISYParser.isDAISYZip(url: archiveURL) {
                let observer = observers.book()
                if let archive = Archive.openedForReading(at: archiveURL),
                   DAISYAudioConverter.hasAudio(in: ArchiveFileProvider(archive: archive)) {
                    return .book(try importDAISYAudioZipWithReport(
                        from: archiveURL, standingInFor: original, toFolder: folderPath, observer: observer,
                        chapterNames: chapterNames))
                }
                return .book(try importFileWithReport(
                    from: archiveURL, checksum: nil, standingInFor: original, toFolder: folderPath, observer: observer))
            }
            if LibraryViewModel.isAudioZip(url: archiveURL) {
                // Its extraction's items and bytes show on its line while it
                // is extracted (FR10).
                return .book(try importAudioZipWithReport(
                    from: archiveURL, standingInFor: original, toFolder: folderPath,
                    observer: observers.book(), extraction: observers.extraction()))
            }
            let existing = existingBooks()
            return .batch(try importZip(
                from: archiveURL, standingInFor: original, toFolder: folderPath,
                existingHashes: existing.hashes, existingBookIDs: existing.ids, match: match,
                progress: observers.batch, isCancelled: isCancelled))
        }
    }
}
