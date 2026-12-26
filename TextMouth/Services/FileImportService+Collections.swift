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

extension FileImportService {

    /// Compare exactly what attaching the caption would store, including word timings.
    /// A missing, damaged, truncated or stale transcript cannot prove a match.
    private static func holdsCaption(
        _ caption: TranscriptPairing.FoundFile, in verified: (package: URL, hash: String)?
    ) -> Bool {
        guard let verified, case .found(let transcript) = TranscriptStore.read(from: verified.package),
              transcript.files.count == 1, let track = transcript.files.first,
              track.fingerprint.digest == verified.hash,
              let document = try? TimedTextReader.read(fileAt: caption.url, as: caption.format),
              document.skippedCueCount == 0, document.cutCueCount == 0 else { return false }
        return track.sentences == document.sentences
    }

    /// A duplicate's checksum covers its own file alone. Its import would
    /// have taken these other files with it, so skipping it can leave the
    /// archive as their only copy (B284). Use the same lookups as staging
    /// and transcript pairing, before the extraction directory goes away.
    static func companionsLeftOut(
        beside skipped: [URL], takenBy imported: [URL], verified: [URL: (package: URL, hash: String)] = [:]
    ) -> [ZipImportFailure] {
        guard !skipped.isEmpty else { return [] }

        /// The companions of one file, spelled as they are on disk.
        func companions(of file: URL) -> [URL] {
            let format = BookFormat.format(forExtension: file.pathExtension.lowercased())
            guard format == .audio || format == .mobi else { return [] }
            var files: [URL] = []
            if format == .audio,
               let transcript = TranscriptPairing.besideFile(file).foundFile(forTrack: file.lastPathComponent),
               !holdsCaption(transcript, in: verified[file]) {
                files.append(file.deletingLastPathComponent().appendingPathComponent(transcript.name))
            }
            let other = format == .audio ? OwnAudioConverter.companion(of: file) : KindlePageFile.companion(of: file)
            if let other {
                let name = (try? other.resourceValues(forKeys: [.nameKey]))?.name ?? other.lastPathComponent
                files.append(other.deletingLastPathComponent().appendingPathComponent(name))
            }
            return files
        }

        // Talk.wav and Talk.mp3 in the same folder can share Talk.vtt.
        // The track that came in already attached it or reported why it couldn't.
        let candidates = skipped.flatMap { book in
            companions(of: book).map { (book: book, file: $0) }
        }
        guard !candidates.isEmpty else { return [] }
        var left = Set(candidates.map(\.file))
        for book in imported {
            if left.isEmpty { break }
            left.subtract(companions(of: book))
        }
        // Name each file once, in the order of its book in the batch.
        return candidates.compactMap { book, file in
            guard left.remove(file) != nil else { return nil }
            let name = file.lastPathComponent
            if TimedTextFormat.cueFileFormat(forExtension: file.pathExtension) != nil {
                return ZipImportFailure(fileName: name, message: TranscriptionWording.howToAttach())
            }
            return ZipImportFailure(fileName: book.lastPathComponent, message: ArchiveLeftoversWording.notImported([name]))
        }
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
