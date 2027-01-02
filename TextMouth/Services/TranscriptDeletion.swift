import Foundation
import TextMouthBase

/// What deleting a book's transcript did (`TranscriptStore.delete(for:)`).
struct TranscriptDeletion: Sendable {
    /// The book as its record holds it now, its audio index without the
    /// transcript's layer; nil when the record could not take the index, as
    /// when it is only in the cloud. The next open of the book then drops
    /// the layer itself, finding no transcript.json.
    let recordedBook: Book?

    /// Even a failed cleanup leaves a book without a transcript once the
    /// primary file has gone. The reader and the Library must reflect that.
    struct Incomplete: Error {
        let cause: Error
    }

    /// The files the question covered. A stat checks a cloud placeholder
    /// without downloading it, and notices another file with the same date
    /// and size. The status time is left out: the link kept of a transcript
    /// that can't be read changes that alone, and so does a cloud's mark.
    struct Review: Equatable, Sendable {
        private var files: [String: OriginalFileStamp] = [:]

        /// Take the stamps before reading the transcript for the question.
        /// Keep only names, since the library can move meanwhile.
        init(in folder: URL) {
            for url in [TextMouthPaths.transcriptPath(in: folder)] + Self.companions(in: folder) {
                files[url.lastPathComponent] = OriginalFileStamp(of: url)
            }
        }

        /// The files that go only after transcript.json has gone.
        static func companions(in folder: URL) -> [URL] {
            [TextMouthPaths.transcriptBeforeCleanupPath(in: folder), TextMouthPaths.contentMarkdownPath(in: folder)]
        }

        /// An item already gone needs no deletion. A new item, including
        /// a directory in a file's place, needs another confirmation.
        func check(_ url: URL) throws {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            guard let before = files[url.lastPathComponent], OriginalFileStamp(of: url) == before else {
                throw OutsideTranscriptError.changedMeanwhile
            }
        }
    }
}

extension TranscriptStore {
    /// Deletes `book`'s transcript (FR05): transcript.json, the transcript
    /// kept before its last cleanup, the content.md written from it, the
    /// transcript's layer of the book's audio index, saved through the
    /// book's record (which drops bookInfo.json's note of it), and the
    /// reading text this Mac kept for the book. The audio, the reading
    /// position, the bookmarks, and the book's settings stay as they are:
    /// they count time, which a transcript does not change.
    ///
    /// transcript.json goes first, so a deletion cut short leaves no
    /// transcript for the next open to show: it then drops the rest itself.
    /// A file only in the cloud is removed without being downloaded. Copies
    /// TextMouth kept beside the files, of an edit it could not take or of
    /// an unusable transcript, are the user's, and stay.
    ///
    /// Runs as storage work (`StorageBoundary`), which a data-directory move
    /// waits for, and blocks while it writes; call it off the main thread.
    /// - Throws: A refusal before the primary goes, or an Incomplete
    ///   deletion for any failure after it goes.
    @discardableResult
    static func delete(
        for book: Book, reviewed: TranscriptDeletion.Review? = nil,
        remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) throws -> TranscriptDeletion {
        guard book.format.isAudio else { throw TranscriptionError.notAnAudiobook }
        let boundary = StorageBoundary.shared
        return try boundary.perform(.textExtraction) { _ in
            let book = boundary.rebasedToCurrent(book)
            let folder = book.tmbDirectory
            let others = TranscriptDeletion.Review.companions(in: folder)
            // Refuse a changed edit or backup before touching the primary.
            for url in others { try reviewed?.check(url) }

            /// Check again at removal. Only a file actually gone should
            /// disappear from the listener's other devices on the next sync.
            func discard(_ url: URL) throws {
                try reviewed?.check(url)
                do {
                    try remove(url)
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    // Already gone.
                }
                if url != TextMouthPaths.contentMarkdownPath(in: folder) {
                    StoreFetch.noteDeleted([url.lastPathComponent], in: folder)
                }
            }

            try discard(TextMouthPaths.transcriptPath(in: folder))
            // A failure here cannot undo the deletion. Finish each
            // independent step and keep the first reason for the notice.
            var failure: Error?
            for url in others {
                do { try discard(url) }
                catch { failure = failure ?? error }
            }
            book.home.readingTexts().remove(bookID: book.id)
            let recorded: Book?
            do {
                var index = try BookContentAnalysisService.load(book: book).index
                index.transcript = nil
                recorded = try LibraryPersistenceService.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil)
            } catch {
                throw TranscriptDeletion.Incomplete(cause: failure ?? error)
            }
            if let failure { throw TranscriptDeletion.Incomplete(cause: failure) }
            return TranscriptDeletion(recordedBook: recorded)
        }
    }
}
