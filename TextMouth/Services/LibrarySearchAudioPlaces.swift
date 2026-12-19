import Foundation
import os
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

// MARK: - Why a Match Gets No Time

/// Why Search Library gives the matches of a transcribed audiobook no audio
/// chapter and no time (DR04, DR05). Such a match reads as it did before:
/// its transcript chapter's title and no time, never a time that was
/// guessed. Opening it still goes through the reader, which loads the book
/// and judges its transcript itself.
enum LibrarySearchAudioPlacesWithheld: Error, Equatable, Sendable {
    /// The package has no contentIndex.json on this device, or it cannot be
    /// read or decoded, or the book names no audio.
    case noIndex
    /// The index has no transcript text layer.
    case noTranscript
    /// The layer is of an older version or is damaged
    /// (`BookContentTranscriptIndex.validationFailure(against:)`).
    case indexNotTrusted
    /// transcript.json or content.md is not what the layer was made from,
    /// by the reader's own check of the two
    /// (`TextCacheFingerprint.verify`), or content.md changed while the
    /// search read it.
    case textChanged
    /// An audio file is not the one that was transcribed: missing, another
    /// size, or another date. A date alone is not settled by reading the
    /// whole file, as opening the book does (and then records the new
    /// date, so the times come back): a search only looks.
    case audioChanged
}

// MARK: - What a Stored Index Says

/// Where and when the matches in one transcribed audiobook's transcript are
/// heard, as its stored content index says, read without loading the book
/// (DR04, DR05): the times through Search in Book's own timing
/// (`BookSearchTiming`), and the audio chapters' titles by Search in Book's
/// own naming rule (`BookSearchEngine.locationTitles`).
struct LibrarySearchAudioPlaces: Sendable {
    /// When a place in a transcript chapter's text is heard.
    let timing: BookSearchTiming
    /// The audio chapters' titles, in order.
    let chapterTitles: [String]
    /// Each transcript chapter's length in UTF-16 units, which a match must
    /// lie within to be given a time.
    let chapterLengths: [Int]
    /// transcript.json and content.md as they were when the layer was made.
    let text: TextCacheFingerprint
    /// The audio files the transcript describes, as they were then.
    let audioFiles: [TranscriptAudioFile]
    /// The audio files the book plays, by their paths in its audio folder;
    /// nil for a book of one file.
    let audioPaths: [String]?

    /// What `index`, a book's stored content index, says of its transcript,
    /// or why it can say nothing a search may trust.
    static func reading(_ index: BookContentIndex) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        guard let layer = index.transcript else { return .failure(.noTranscript) }
        // A current text layer can be attached to an obsolete or damaged
        // audio index. Check the chapter offsets, paths and lengths too.
        guard index.kind == .audio, index.validationFailure(for: index.format, audioBaseURL: nil) == nil,
              layer.validationFailure(against: index) == nil else { return .failure(.indexNotTrusted) }
        return .success(LibrarySearchAudioPlaces(
            timing: BookSearchTiming(
                // The times come from the layer alone; the chapters' texts
                // are the search's own.
                transcript: TranscriptText(chapters: [], index: layer),
                chapterStarts: BookSearchTiming.chapterStarts(textLengths: index.chapters.map(\.characterCount))
            ),
            chapterTitles: index.chapters.map(\.title),
            chapterLengths: layer.chapters.map(\.text.characterCount),
            text: layer.textCacheFingerprint,
            audioFiles: layer.audioFiles,
            audioPaths: index.audioFilesInPlayingOrder
        ))
    }

    /// Why transcript.json and content.md are no longer what the layer was
    /// made from, or nil when they are: the reader's own check of a text
    /// cache (`TextCacheFingerprint.verify`), so a search trusts exactly the
    /// texts opening the book trusts. A file with its recorded size and date
    /// is not read; one whose date alone moved is read for its digest
    /// (both are text, and small); a transcript.json only in the cloud, or
    /// missing, is no change, and a content.md that cannot be examined is.
    func textStaleness(
        transcriptAt transcriptURL: URL,
        transcript: FileStamp?,
        transcriptIsInCloud: Bool,
        content: FileStamp?,
        contentDigest: () throws -> String
    ) -> LibrarySearchAudioPlacesWithheld? {
        let verified = try? text.verify(
            sourceURL: transcriptURL,
            sourceStamp: transcript,
            cacheStamp: content,
            cacheDigest: contentDigest,
            hasher: .md5,
            sourceIsDataless: transcriptIsInCloud
        )
        if case .current? = verified { return nil }
        return .textChanged
    }

    /// Why the audio is no longer the audio transcribed, or nil when it is:
    /// the book must play exactly the files the transcript describes, and
    /// each, `audioStamp` giving its size and date now and whether it is
    /// only in the cloud, must have the size and date recorded. One only in
    /// the cloud is taken on trust, as opening the book takes it
    /// (`TranscriptTextLoader.audioCheck`): with iCloud Drive keeping audio
    /// in the cloud, a rule that asked for the file would give no time at
    /// all. One whose date alone moved is not trusted here, where opening
    /// the book reads it whole to settle it and records the new date.
    func audioStaleness(
        audioAt audioURL: URL,
        audioStamp: (URL) -> (stamp: FileStamp?, isInCloud: Bool)
    ) -> LibrarySearchAudioPlacesWithheld? {
        let locations = TranscriptionPlan.audioFileLocations(ofBookFileAt: audioURL, paths: audioPaths)
        // Every distinct playing path needs exactly one fingerprint.
        guard !locations.isEmpty, locations.count == audioFiles.count else { return .audioChanged }
        var urls = Dictionary(locations.map { ($0.path, $0.url) }) { first, _ in first }
        for file in audioFiles {
            guard let url = urls.removeValue(forKey: file.path) else { return .audioChanged }
            let now = audioStamp(url)
            switch file.fingerprint.comparison(with: now.stamp, isDataless: now.isInCloud) {
            case .same, .dataless:
                continue
            case .redated, .resized, .unexamined:
                return .audioChanged
            }
        }
        return nil
    }

    /// `matches`, a transcript's matches in reading order, each naming its
    /// audio chapter and saying when it is heard, exactly as Search in Book
    /// names and times the same match (`BookSearchTiming.time`): the start
    /// of the sentence holding it, and for a match in a chapter's heading
    /// or between two sentences the start of the sentence after it, which
    /// is where opening the match lands. A match outside the chapters and
    /// lengths the index records is left as it was, without a time.
    func placing(_ matches: [BookSearchResult], bookTitle: String) -> [BookSearchResult] {
        let titles = BookSearchEngine.locationTitles(
            of: matches.map { (chapterIndex: $0.chapterIndex, characterOffset: $0.characterOffset) },
            headings: [],
            chapterTitles: chapterTitles,
            bookTitle: bookTitle
        )
        return zip(matches, titles).map { match, title in
            guard chapterLengths.indices.contains(match.chapterIndex),
                  match.characterOffset >= 0,
                  match.characterOffset <= chapterLengths[match.chapterIndex] else { return match }
            var placed = match
            placed.locationTitle = title
            placed.time = timing.time(chapterIndex: match.chapterIndex, characterOffset: match.characterOffset)
            return placed
        }
    }
}

// MARK: - Reading the Stored Indexes

/// Reads the stored indexes of the transcribed audiobooks a search found
/// matches in, and places their matches (DR04, DR05). It only reads: it
/// never loads a book, hashes its audio, or writes a file, as
/// `TranscriptTextLoader.load` does for the reader. A decoded index is kept
/// while its file is the same one, so a search run again reads no index
/// twice; the files it describes are looked at anew each time.
final class LibrarySearchAudioPlaceReader: Sendable {
    /// The app's reader.
    static let shared = LibrarySearchAudioPlaceReader()

    /// How many books' indexes are kept; past it, all are let go.
    static let keptIndexes = 64

    /// What an index file said, and the file it was.
    private struct Kept: Sendable {
        let file: ContentFileIdentity
        let read: Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld>
    }

    /// The indexes read, by book.
    private let kept = OSAllocatedUnfairLock<[UUID: Kept]>(initialState: [:])

    /// `result` with its matches placed, when its book is an audiobook
    /// whose stored index can be trusted with its files as they are now;
    /// otherwise `result` as it was. `fileAccess` reaches the files, never
    /// downloading one.
    func placing(
        _ result: LibrarySearchBookResult,
        searched: ContentFileIdentity,
        fileAccess: any LibrarySearchFileAccess = LibrarySearchFiles.live
    ) -> LibrarySearchBookResult {
        guard case .success(let places) = places(for: result.book, searched: searched, fileAccess: fileAccess) else { return result }
        return result.with(matches: places.placing(result.matches, bookTitle: result.book.title))
    }

    /// What `book`'s stored index says of its transcript, when the book's
    /// files are still the ones it describes, or why its matches get no
    /// time.
    func places(
        for book: LibrarySearchBook,
        searched: ContentFileIdentity? = nil,
        fileAccess: any LibrarySearchFileAccess
    ) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        guard book.isAudiobook, let package = book.packageURL, let audioURL = book.audioURL else {
            return .failure(.noIndex)
        }
        // Even a metadata lookup can cross a folder just evicted by
        // iCloud. Keep the no-download policy over the entire inspection.
        return DatalessFiles.withoutDownloading {
            let url = TextMouthPaths.contentIndexPath(in: package)
            guard !fileAccess.isInCloud(package), !fileAccess.isInCloud(url),
                  let file = ContentFileIdentity(of: url) else { return .failure(.noIndex) }
            let read = index(of: book.id, at: url, file: file, fileAccess: fileAccess)
            guard case .success(let places) = read else { return read }
            // The very content.md the search read (`searched`), still on
            // this device: its offsets are the ones the index times.
            guard !fileAccess.isInCloud(book.contentURL),
                  let content = ContentFileIdentity(of: book.contentURL),
                  searched == nil || searched == content else { return .failure(.textChanged) }
            let transcriptURL = TextMouthPaths.transcriptPath(in: package)
            let transcriptIsInCloud = fileAccess.isInCloud(transcriptURL)
            let stale = places.textStaleness(
                transcriptAt: transcriptURL,
                transcript: transcriptIsInCloud ? nil : FileStamp(of: transcriptURL),
                transcriptIsInCloud: transcriptIsInCloud,
                content: content.stamp,
                contentDigest: {
                    try fileAccess.read(book.contentURL) { try FingerprintHasher.md5.digestOfFile(book.contentURL) }
                }
            ) ?? places.audioStaleness(audioAt: audioURL) { url in
                let isInCloud = fileAccess.isInCloud(url)
                return (stamp: isInCloud ? nil : FileStamp(of: url), isInCloud: isInCloud)
            }
            if let stale { return .failure(stale) }
            // Neither file was replaced while it was looked at.
            guard ContentFileIdentity(of: url) == file,
                  ContentFileIdentity(of: book.contentURL) == content else { return .failure(.textChanged) }
            return read
        }
    }

    /// What the index file at `url` says, read once for each file it is.
    private func index(
        of bookID: UUID,
        at url: URL,
        file: ContentFileIdentity,
        fileAccess: any LibrarySearchFileAccess
    ) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        if let known = kept.withLock({ $0[bookID] }), known.file == file {
            return known.read
        }
        let read = Self.readIndex(at: url, fileAccess: fileAccess)
        kept.withLock { kept in
            if kept.count >= Self.keptIndexes { kept.removeAll() }
            kept[bookID] = Kept(file: file, read: read)
        }
        return read
    }

    /// Reads and decodes the index file at `url`.
    private static func readIndex(
        at url: URL,
        fileAccess: any LibrarySearchFileAccess
    ) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        let decoder = JSONDecoder()
        // As the index is written (`BookInfo`).
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? fileAccess.read(url, { try Data(contentsOf: url) }),
              let index = try? decoder.decode(BookContentIndex.self, from: data) else {
            return .failure(.noIndex)
        }
        return LibrarySearchAudioPlaces.reading(index)
    }
}

private extension ContentFileIdentity {
    /// The size and date of the same stat result the identity was taken
    /// from, for the fingerprint: a second lookup could see another file.
    var stamp: FileStamp {
        FileStamp(byteCount: byteCount, modificationTimeNanoseconds: modificationTimeNanoseconds)
    }
}
