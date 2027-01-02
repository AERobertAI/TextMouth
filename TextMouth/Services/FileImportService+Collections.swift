import Foundation
import TextMouthBase
import TextMouthParsers
import UniformTypeIdentifiers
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

/// The files in an archive that belong beside its books, and those of them that the library has now: what an imported book
/// took along, and a transcript that the library's copy of a recording has already (B284). The others keep the archive.
struct ArchiveCompanions {
    /// Every one that the search of the archive found, spelled as on the disk.
    private let files: [URL]
    /// The paths of those that the library has.
    private var inLibrary: Set<String> = []

    /// Begins with `files`, none of which the library has yet.
    init(files: [URL]) { self.files = files }

    /// Two files of one folder have the same stem when only their endings and capitals differ.
    private static func stem(_ file: URL) -> String {
        CompanionFiles.caseFolded(file.deletingPathExtension().path)
    }

    /// Notes what the library has of the files beside `file`, a book of the archive: all that its import takes when it
    /// `cameIn`, by the lookups of the import itself, and otherwise the transcript that `copy`, the library's own, has too.
    mutating func note(beside file: URL, cameIn: Bool, copy: Book? = nil) {
        // An archive without any costs no look at the disk.
        guard !files.isEmpty else { return }
        let folder = file.deletingLastPathComponent()
        let format = BookFormat.format(forExtension: file.pathExtension.lowercased())
        if format == .audio, let caption = TranscriptPairing.besideFile(file).foundFile(forTrack: file.lastPathComponent),
           cameIn || Self.holds(caption, in: copy) {
            noteInLibrary(folder.appendingPathComponent(caption.name))
        }
        guard cameIn, let other = format == .audio ? OwnAudioConverter.companion(of: file)
            : format == .mobi ? KindlePageFile.companion(of: file) : nil else { return }
        noteInLibrary(other)
    }

    /// Notes that the library has the companion `found`. A lookup on a disk that doesn't tell capitals apart can have found it
    /// under other ones, of a Kindle book's .sdr folder too. Where a disk does, each file is found at its own path.
    private mutating func noteInLibrary(_ found: URL) {
        let folded = CompanionFiles.caseFolded(found.path)
        let file = files.first { $0.path == found.path } ?? files.first { CompanionFiles.caseFolded($0.path) == folded }
        inLibrary.insert((file ?? found).path)
    }

    /// The files that are only in the archive. One that a book refused has a notice of its own.
    var leftOut: [ZipImportFailure] {
        files.filter { !inLibrary.contains($0.path) }.map { ZipImportFailure.companion($0.lastPathComponent) }
            .sortedStably { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    /// Those of `extras`, the files that are no book TextMouth imports, that a batch must not lose, found beside `books`. It
    /// imports each book by itself, so none takes the collection's cover, playlists, cue sheets or chapter list (B289). They count by
    /// their usual names, or by a book's own. So does a book in a format that TextMouth can only refuse, as Audible's.
    /// Anything else, such as a readme or a system file, goes with the archive.
    static func recognized(among extras: [URL], beside books: [URL]) -> [URL] {
        guard !extras.isEmpty else { return [] }
        let audio = Set(BookFormat.audio.fileExtensions)
        let recordings = Set(books.filter { audio.contains($0.pathExtension.lowercased()) }.map(stem))
        let titles = Set(books.map(stem))
        let covers = ["cover", "front", "folder"]
        let chapterFiles = [AudioManifest.fileName, PackageFileNames.podcastChaptersFileName.lowercased(),
                            PackageFileNames.transcriptFileName, "chapters.json"]
        return extras.filter { file in
            let name = file.lastPathComponent.lowercased()
            let ending = file.pathExtension.lowercased()
            if ending == "json" {
                return !recordings.isEmpty && (chapterFiles.contains(name) || name.hasSuffix(".chapters.json")
                    || name.hasSuffix(".transcript.json") || recordings.contains(stem(file)))
            }
            if UTType(filenameExtension: ending)?.conforms(to: .image) == true {
                return covers.contains((name as NSString).deletingPathExtension) || titles.contains(stem(file))
            }
            return ending == KindlePageFile.fileExtension || ending == OwnAudioFormat.wavPack.companionExtension
                || CueSheet.isCueSheet(file) || M3UPlaylist.isPlaylist(file) || RefusedFormatAdvice.advice(forExtension: ending) != nil
        }
    }

    /// Compare exactly what attaching the caption would store, including word timings.
    /// A missing, damaged, truncated or stale transcript cannot prove a match.
    private static func holds(_ caption: TranscriptPairing.FoundFile, in copy: Book?) -> Bool {
        guard let copy, case .found(let transcript) = TranscriptStore.read(from: copy.tmbDirectory),
              transcript.files.count == 1, let track = transcript.files.first,
              track.fingerprint.digest == copy.md5Hash,
              let document = try? TimedTextReader.read(fileAt: caption.url, as: caption.format),
              document.skippedCueCount == 0, document.cutCueCount == 0 else { return false }
        return track.sentences == document.sentences
    }

    /// Compare the inputs the importer actually uses, before the archive
    /// is discarded. The converted sound and a listener's edited transcript
    /// cannot tell us whether the files that supplied them changed.
    static func origin(for file: URL, web: WebImportOrigin, checksum: String?) throws -> WebImportOrigin {
        let format = BookFormat.detect(from: file)
        var next = web
        let sameCompanions: Bool
        if format == .mobi || format == .audio {
            let pages = format == .mobi ? KindlePageFile.companion(of: file) : nil
            let caption = format == .audio ? TranscriptPairing.besideFile(file).foundFile(forTrack: file.lastPathComponent) : nil
            var correction = format == .audio ? OwnAudioConverter.companion(of: file) : nil
            // WavPackDecoder reads a hybrid track with an empty correction
            // as lossy, just as it does when the correction is absent.
            if let side = correction, FileStamp(of: side)?.byteCount == 0 { correction = nil }
            var digests: [String: String] = [:]
            for url in [pages, caption?.url, correction].compactMap({ $0 }) {
                do {
                    digests[url.lastPathComponent] = try FileDigest.sha256(of: url)
                } catch {
                    // Add still reads what it can. A reload cannot accept
                    // the archive's new validators on an uncertain match.
                    if web.isReload { throw error }
                    return web
                }
            }
            next.source.companionDigests = digests
            guard let held = web.heldBook else { return next }
            if let previous = held.webSource?.companionDigests {
                // A new caption format can replace an old one. A missing
                // companion cannot take its pages, words or sound away.
                for name in previous.keys.sorted() {
                    let ext = (name as NSString).pathExtension.lowercased()
                    if ext == KindlePageFile.fileExtension, pages == nil { throw missing(name) }
                    if ext == OwnAudioFormat.wavPack.companionExtension, correction == nil { throw missing(name) }
                    if TimedTextFormat.cueFileFormat(forExtension: ext) != nil, caption == nil { throw missing(name) }
                }
                sameCompanions = digests == previous
            } else {
                sameCompanions = try matchesOlderCopy(held, pages: pages, caption: caption, correction: correction)
            }
        } else {
            next.source.companionDigests = nil
            sameCompanions = true
        }
        // A DAISY or BARD package can be known by names and sizes alone.
        // Only a checksum of the file's own bytes can settle a reload.
        guard let held = web.heldBook, let checksum, checksum == held.audioTrackSourceHash,
              checksum == (try? FileImportService.contentChecksum(of: file, format: format)) else { return next }
        // New page numbers or captions alone are not worth the listener's
        // own edit of the text or the sound, which a whole new copy of the
        // same book would put aside.
        let isEdited = held.editedText != nil || held.audioTrackSourceHash != held.md5Hash
        guard sameCompanions || isEdited else { return next }
        if !sameCompanions {
            DiagnosticLog.event(.storage, "\(LibraryViewModel.webReloadKeptLogTag): \(held.diagnosticTitle): only its companion files changed, and it is edited")
        }
        throw UnchangedArchiveBook()
    }

    /// Older copies kept pages and timed words, but a correction may have
    /// been used up in conversion. Take that one once to learn its digest.
    private static func matchesOlderCopy(
        _ held: Book, pages: URL?, caption: TranscriptPairing.FoundFile?, correction: URL?
    ) throws -> Bool {
        if held.format == .mobi {
            guard let old = KindlePageFile.companion(of: held.bookFileURL) else { return pages == nil }
            guard let pages else { throw missing(old.lastPathComponent) }
            let limit = KindlePageFile.maximumFileBytes
            guard let installed = try SmallTextFile.data(at: old, byteLimit: limit) else { return false }
            return try installed == SmallTextFile.data(at: pages, byteLimit: limit)
        }
        if caption == nil, let source = TranscriptStore.provenance(in: held.tmbDirectory)?.source,
           source.knownOrigin == .imported, let name = source.fileName { throw missing(name) }
        return correction == nil && (caption.map { holds($0, in: held) } ?? true)
    }

    /// Reuse the archive's damage notice, naming the file that fell out.
    private static func missing(_ name: String) -> LibraryEditFailure {
        let reason = "this file accompanied the previous copy and is now missing" // l10n: no (a parser's damage reason)
        return LibraryEditFailure(message: PackageDamage.message(file: name, reason: reason, container: .archive))
    }
}

/// Ends a reload when only the other books in the archive changed.
struct UnchangedArchiveBook: Error {}

extension FileImportService {
    /// Read one book again, using the same archive checks, nesting limits
    /// and recognition as Add from URL. A reload may run unattended, so a
    /// protected archive is refused without a password prompt. A talking
    /// book's chapters are named by `chapterNames`, as when it was added.
    /// - Throws: `UnchangedArchiveBook` when the book's own file is the same;
    ///   otherwise why the book can't be read from the archive.
    static func reloadArchive(
        at url: URL, web: WebImportOrigin, toFolder folder: String, observer: ImportStepObserver?,
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) throws -> Book {
        guard web.source.archiveMember != nil else { throw LibraryEditFailure(message: WebSourceWording.missingArchiveBook) }
        let observers = CollectionImportObservers(book: { observer })
        switch try importArchiveUnasked(at: url, toFolder: folder, observers: observers, chapterNames: chapterNames, web: web) {
        case .book(let one):
            return one.book
        case .batch(let result):
            if result.cancellation != nil { throw ImportCancelled() }
            guard let book = result.books.first else { throw LibraryEditFailure(message: WebSourceWording.missingArchiveBook) }
            return book
        }
    }

    /// Imports the archive at `url` with nobody there to ask: a protected one is refused without a password prompt, a large one
    /// is imported as its contents suggest, and what the library holds is not looked at.
    /// - Throws: `ImportCancelled`, or why the archive can't be read.
    static func importArchiveUnasked(
        at url: URL, toFolder folder: String = "", observers: CollectionImportObservers,
        chapterNames: (any ChapterNameTranscriber)?, web: WebImportOrigin? = nil
    ) throws -> CollectionImport {
        // Check before even opening the archive and carry the same queue
        // cancellation to work that may leave the importing thread.
        try ImportCancellation.throwIfCancelled()
        let cancelled: ImportCancellationCheck = { [current = ImportCancellation.current] in current?.isCancelled == true }
        let collection = try CollectionArchive(of: url, questions: nil, isCancelled: cancelled)
        defer { collection.remove() }
        return try importCollection(
            collection, chosen: url, toFolder: folder, observers: observers,
            existingBooks: { ([], []) }, isCancelled: cancelled, chapterNames: chapterNames, web: web
        )
    }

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
    ///   - web: an archive added by address or fetched again for one of
    ///     its books. An empty member path means the archive is the book.
    /// - Throws: what each import throws.
    static func importCollection(
        _ collection: CollectionArchive,
        chosen url: URL,
        toFolder folderPath: String,
        observers: CollectionImportObservers,
        existingBooks: () -> (hashes: Set<String>, ids: Set<UUID>),
        match: @escaping (String) -> LibraryChecksumMatch = { _ in .held },
        isCancelled: @escaping ImportCancellationCheck,
        chapterNames: (any ChapterNameTranscriber)? = nil,
        web: WebImportOrigin? = nil
    ) throws -> CollectionImport {
        // Check that the listing or stand-in still describes the files after any questions.
        try collection.sourceStamp?.checkUnchanged(at: url)
        try ArchiveExtractor.checkLaterVolumes(collection.laterFileStamps)
        switch collection.form {
        case .largeArchive(let archive, .oneAudiobook):
            return .book(try importLargeArchiveTracks(
                archive, from: url, toFolder: folderPath,
                observer: observers.book(), extraction: observers.extraction(), isCancelled: isCancelled,
                web: web?.inArchive(at: [])))
        case .largeArchive(let archive, .separateBooks):
            let existing = existingBooks()
            return .batch(try importLargeArchive(
                archive, from: url, toFolder: folderPath,
                existingHashes: existing.hashes, existingBookIDs: existing.ids, match: match,
                progress: observers.batch, isCancelled: isCancelled, web: web))
        case .zip(let archiveURL):
            let original = collection.original
            if DAISYParser.isDAISYZip(url: archiveURL) {
                let observer = observers.book()
                if let archive = Archive.openedForReading(at: archiveURL),
                   DAISYAudioConverter.hasAudio(in: ArchiveFileProvider(archive: archive)) {
                    return .book(try importDAISYAudioZipWithReport(
                        from: archiveURL, standingInFor: original, toFolder: folderPath, observer: observer,
                        chapterNames: chapterNames, web: web?.inArchive(at: [])))
                }
                return .book(try importFileWithReport(
                    from: archiveURL, checksum: nil, standingInFor: original, toFolder: folderPath, observer: observer,
                    web: web?.inArchive(at: [])))
            }
            if LibraryViewModel.isAudioZip(url: archiveURL) {
                // Its extraction's items and bytes show on its line while it
                // is extracted (FR10).
                return .book(try importAudioZipWithReport(
                    from: archiveURL, standingInFor: original, toFolder: folderPath,
                    observer: observers.book(), extraction: observers.extraction(), web: web?.inArchive(at: [])))
            }
            let existing = existingBooks()
            return .batch(try importZip(
                from: archiveURL, standingInFor: original, toFolder: folderPath,
                existingHashes: existing.hashes, existingBookIDs: existing.ids, match: match,
                progress: observers.batch, isCancelled: isCancelled, web: web))
        }
    }
}
