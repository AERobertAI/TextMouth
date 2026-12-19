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
    /// content.md is not the text the layer was made with: edited, or
    /// written again, since.
    case textChanged
    /// An audio file is not the one that was transcribed: missing, another
    /// size, or another date. A date alone is not settled by reading the
    /// whole file, as opening the book does: a search only looks.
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
    /// Each audio chapter's duration in seconds, which a sentence must
    /// lie within to be given a time.
    let chapterDurations: [TimeInterval]
    /// content.md as it was when the layer was made.
    let text: FileFingerprint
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
            chapterDurations: index.chapters.map { $0.audio?.duration ?? 0 },
            text: layer.textCacheFingerprint.cache,
            audioFiles: layer.audioFiles,
            audioPaths: index.audioFilesInPlayingOrder
        ))
    }

    /// Why the files are no longer the ones the index describes, or nil
    /// when they are. content.md must have the size and date recorded, or,
    /// when only its date moved, the recorded digest (`textDigest`, asked
    /// only then; content.md is text, and small). Each audio file,
    /// `audioStamp` giving its size and date now and whether it is only in
    /// the cloud, must have the size and date recorded; one only in the
    /// cloud is taken on trust, as opening the book takes it.
    func staleness(
        text current: FileStamp?,
        textDigest: () -> String?,
        audioAt audioURL: URL,
        audioStamp: (URL) -> (stamp: FileStamp?, isInCloud: Bool)
    ) -> LibrarySearchAudioPlacesWithheld? {
        switch text.comparison(with: current) {
        case .same:
            break
        case .redated:
            guard textDigest() == text.digest else { return .textChanged }
        case .resized, .unexamined, .dataless:
            return .textChanged
        }
        let locations = TranscriptionPlan.audioFileLocations(ofBookFileAt: audioURL, paths: audioPaths)
        guard Set(locations.map(\.path)) == Set(audioFiles.map(\.path)) else { return .audioChanged }
        let urls = Dictionary(locations.map { ($0.path, $0.url) }) { first, _ in first }
        for file in audioFiles {
            guard let url = urls[file.path] else { return .audioChanged }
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
    /// audio chapter and saying when it is heard, as Search in Book names
    /// and times them. A match outside the chapters and lengths the index
    /// records is left as it was, without a time.
    func placing(_ matches: [BookSearchResult], bookTitle: String) -> [BookSearchResult] {
        let titles = BookSearchEngine.locationTitles(
            of: matches.map { (chapterIndex: $0.chapterIndex, characterOffset: $0.characterOffset) },
            headings: [],
            chapterTitles: chapterTitles,
            bookTitle: bookTitle
        )
        return zip(matches, titles).map { match, title in
            // Chapter headings and gaps are searchable too, but no one
            // spoke them. Never borrow the next sentence's time.
            guard chapterDurations.indices.contains(match.chapterIndex),
                  let sentence = timing.transcript.sentence(
                      containingTextOffset: match.characterOffset, inChapter: match.chapterIndex
                  ),
                  Transcript.seconds(sentence.startMilliseconds) < chapterDurations[match.chapterIndex] else { return match }
            var placed = match
            placed.locationTitle = title
            placed.time = timing.chapterStarts[match.chapterIndex] + Transcript.seconds(sentence.startMilliseconds)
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
        fileAccess: any LibrarySearchFileAccess = LibrarySearchFiles.live
    ) -> LibrarySearchBookResult {
        guard case .success(let places) = places(for: result.book, fileAccess: fileAccess) else { return result }
        return result.with(matches: places.placing(result.matches, bookTitle: result.book.title))
    }

    /// What `book`'s stored index says of its transcript, when the book's
    /// files are still the ones it describes, or why its matches get no
    /// time.
    func places(
        for book: LibrarySearchBook,
        fileAccess: any LibrarySearchFileAccess
    ) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        guard book.isAudiobook, let package = book.packageURL, let audioURL = book.audioURL else {
            return .failure(.noIndex)
        }
        let read = index(of: book.id, at: TextMouthPaths.contentIndexPath(in: package), fileAccess: fileAccess)
        guard case .success(let places) = read else { return read }
        let stale = places.staleness(
            text: fileAccess.isInCloud(book.contentURL) ? nil : FileStamp(of: book.contentURL),
            textDigest: {
                try? fileAccess.read(book.contentURL) { try FingerprintHasher.md5.digestOfFile(book.contentURL) }
            },
            audioAt: audioURL,
            audioStamp: { url in
                let isInCloud = fileAccess.isInCloud(url)
                return (stamp: isInCloud ? nil : FileStamp(of: url), isInCloud: isInCloud)
            }
        )
        if let stale { return .failure(stale) }
        return read
    }

    /// What the index file at `url` says, read once for each file it is.
    private func index(
        of bookID: UUID,
        at url: URL,
        fileAccess: any LibrarySearchFileAccess
    ) -> Result<LibrarySearchAudioPlaces, LibrarySearchAudioPlacesWithheld> {
        guard !fileAccess.isInCloud(url), let file = ContentFileIdentity(of: url) else { return .failure(.noIndex) }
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
