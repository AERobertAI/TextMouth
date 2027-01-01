import Foundation
import TextMouthBase
import TextMouthParsers

/// Reads and writes a transcribed audiobook's transcript, transcript.json
/// in its package (FR05, `Transcript`).
///
/// The file is written whole and replaced atomically, as a package's other
/// records are, compact with sorted keys, so one transcript is always
/// written as the same bytes. It syncs with the package, so another Mac
/// sharing the library reads it too, and a read never downloads it: one
/// only in the cloud is left there (`Lookup.inCloud`). A file that cannot
/// be read or decoded, or holds a transcript that fails validation, as a
/// write cut short on another Mac or a hand edit can leave it, is preserved
/// beside itself (`SavedFile.preserveUnusable`) and ignored, with one
/// TRANSCRIPT_FILE line in the debug log; the book then shows no transcript
/// text until it is transcribed again, which replaces the file.
enum TranscriptStore {
    /// What one read of a package's transcript found.
    enum Lookup: Equatable {
        /// The package holds no transcript.
        case missing
        /// The transcript is only in the cloud, so it was not read: reading
        /// it would have downloaded it first.
        case inCloud
        /// The transcript, decoded and valid.
        case found(Transcript)
        /// A transcript of a layout this TextMouth does not read, as a later
        /// version on another Mac can write: it is left as it is, neither
        /// preserved nor read.
        case unsupportedVersion(Int)
        /// A transcript that cannot be used, for the reason given; it was
        /// preserved beside itself.
        case unusable(String)
    }

    /// The books whose transcript the app is rewriting or deleting now, from
    /// the listener's command until the files are written. Each command holds
    /// its book (Clean Up, Undo Cleanup, Delete Transcript), so the feeds'
    /// automatic removal of an episode waits for it (B293). Attach Transcript
    /// keeps a record of its own (`TranscriptAttachments`).
    @MainActor static var rewriting = BookHolds()

    /// The tag of the debug log's line about a transcript that cannot be
    /// used, as READING_STATS_FILE and SUBSTITUTIONS_FILE are for theirs.
    static let logTag = "TRANSCRIPT_FILE"

    /// How transcript.json is written: compact, since a long book's
    /// transcript runs to megabytes and only TextMouth reads it, with sorted
    /// keys, so one transcript is always written as the same bytes, and
    /// with ISO 8601 dates, as bookInfo.json writes its own.
    private static let encoder = StoredJSON.encoder([.sortedKeys, .withoutEscapingSlashes], isoDates: true)

    /// How transcript.json is read.
    private static let decoder = StoredJSON.decoder(isoDates: true)

    // MARK: Reading

    /// What a listener saw before agreeing to replace a transcript. Dates and
    /// sizes can survive an edit, even one that changes every word. Keep only
    /// the digest while the recognizer works, not a second copy of the book.
    enum Revision: Equatable, Sendable {
        case missing
        case saved(String)

        /// Identify the same bytes the sheet read or the install will displace.
        init(_ bytes: Data?) {
            self = bytes.map { .saved(FingerprintHasher.md5.digestOfData($0)) } ?? .missing
        }

        /// A replacement needs the same transcript, including an unreadable
        /// later layout. An empty place can always be filled: nobody's words
        /// go, and the new ones may have taken hours to recognize.
        func requireUnchanged(_ bytes: Data?) throws {
            guard let bytes, self != Revision(bytes) else { return }
            throw refusal
        }

        /// Why other bytes than these are kept: a transcript where there was
        /// none, or a change to the one that was there.
        var refusal: OutsideTranscriptError {
            self == .missing ? .alreadyTranscribed : .changedMeanwhile
        }
    }

    /// Read once. A second read for the digest could approve a different
    /// transcript from the one the listener was told about.
    static func review(
        from directory: URL, using reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> (lookup: Lookup, revision: Revision) {
        var revision = Revision.missing
        let lookup = read(from: directory) { url in
            let bytes = try reader(url)
            revision = Revision(bytes)
            return bytes
        }
        return (lookup, revision)
    }

    /// The transcript in the package at `tmbDir`, read through `reader`:
    /// the app's leaves files only in the cloud there
    /// (`SavedFile.readWithoutDownloading`), and tests pass one that
    /// refuses as such a file does.
    static func read(
        from tmbDir: URL,
        using reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> Lookup {
        let url = TextMouthPaths.transcriptPath(in: tmbDir)
        switch SavedFile.read(url, using: reader) {
        case .missing:
            return .missing
        case .inCloud:
            return .inCloud
        case .unreadable(let reason):
            preserveUnusable(url, bytes: nil, because: reason)
            return .unusable(reason)
        case .contents(let bytes):
            return lookup(decoding: bytes, at: url)
        }
    }

    /// What the bytes `bytes`, read from the transcript at `url`, hold:
    /// a transcript of the supported layout that passes validation, a
    /// transcript of another layout, or, preserved first, an unusable one.
    private static func lookup(decoding bytes: Data, at url: URL) -> Lookup {
        // The layout is read on its own first, so a transcript a later
        // TextMouth wrote is recognized however the rest of it is laid out.
        if let version = try? decoder.decode(LayoutProbe.self, from: bytes).version,
           version != Transcript.currentVersion {
            guard version > 0 else {
                let reason = "version \(version) is not a layout any TextMouth writes"  // l10n: no (a damage reason for the debug log, English by question 3)
                preserveUnusable(url, bytes: bytes, because: reason)
                return .unusable(reason)
            }
            return .unsupportedVersion(version)
        }
        let transcript: Transcript
        do {
            transcript = try decoded(bytes)
        } catch {
            let reason = describe(error)
            preserveUnusable(url, bytes: bytes, because: reason)
            return .unusable(reason)
        }
        if let reason = transcript.validationFailure() {
            preserveUnusable(url, bytes: bytes, because: reason)
            return .unusable(reason)
        }
        return .found(transcript)
    }

    /// The layout version alone, which every layout of transcript.json
    /// keeps under the same key.
    private struct LayoutProbe: Decodable {
        let version: Int
    }

    /// The transcript `bytes` hold, as transcript.json writes it.
    /// - Throws: the decoding error when they hold none.
    static func decoded(_ bytes: Data) throws -> Transcript {
        try decoder.decode(Transcript.self, from: bytes)
    }

    // MARK: Book Settings

    /// The line Book Settings' Transcript detail shows for `book`, or nil
    /// when it shows none: a book that is not an audiobook, one without a
    /// package of its own, and one without a transcript the sheet could name
    /// (`TranscriptionWording.bookInfoLine(for:)`).
    ///
    /// The transcript is read on a background queue, as a long book's runs to
    /// tens of megabytes, and never downloaded: one only in iCloud is told as
    /// such. Book Settings calls it as it appears and shows the detail once it
    /// answers.
    static func bookInfoLine(for book: Book) async -> String? {
        guard book.format.isAudio, !book.tmbDirectoryName.isEmpty else { return nil }
        // The package's place is found here, on the caller's actor, so only
        // a URL crosses to the background queue.
        let directory = book.tmbDirectory
        return await OffMainWork.run {
            TranscriptionWording.bookInfoLine(for: read(from: directory))
        }
    }

    // MARK: Writing

    /// The bytes transcript.json holds for `transcript`.
    static func encoded(_ transcript: Transcript) throws -> Data {
        try encoder.encode(transcript)
    }

    /// Writes `transcript` as the transcript.json of the package at
    /// `tmbDir`, replacing any there atomically, and returns the bytes
    /// written. The caller runs it as storage work (`StorageBoundary`).
    @discardableResult
    static func write(_ transcript: Transcript, into tmbDir: URL) throws -> Data {
        let bytes = try encoded(transcript)
        try SavedFile.write(bytes, to: TextMouthPaths.transcriptPath(in: tmbDir))
        return bytes
    }

    // MARK: Damage

    /// Keeps a copy of the unusable transcript at `url`, holding `bytes`
    /// when they could be read, and writes the one TRANSCRIPT_FILE line
    /// that says so.
    private static func preserveUnusable(_ url: URL, bytes: Data?, because reason: String) {
        SavedFile.preserveUnusable(
            url,
            bytes: bytes,
            because: reason,
            logging: logTag,
            in: .storage,
            standIn: "the book shows no transcript text until it is transcribed again"  // l10n: no (written to the debug log)
        )
    }

    /// `error`, from decoding a transcript, described by its kind and where
    /// in the file it happened. A decoder's own description can quote what
    /// it found there, which may be the book's text, and no log line may
    /// hold book text (`DiagnosticLog`), so it is never used.
    static func describe(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return "it could not be decoded"  // l10n: no (a damage reason for the debug log, English by question 3)
        }
        switch decodingError {
        case .typeMismatch(_, let context):
            return "a value at \(spelled(context.codingPath)) has the wrong type"  // l10n: no (a damage reason for the debug log, English by question 3)
        case .valueNotFound(_, let context):
            return "a value at \(spelled(context.codingPath)) is missing"  // l10n: no (a damage reason for the debug log, English by question 3)
        case .keyNotFound(let key, let context):
            return "\(spelled(context.codingPath + [key])) is missing"  // l10n: no (a damage reason for the debug log, English by question 3)
        case .dataCorrupted(let context):
            return context.codingPath.isEmpty
                ? "it is not valid JSON"  // l10n: no (a damage reason for the debug log, English by question 3)
                : "the value at \(spelled(context.codingPath)) is not usable"  // l10n: no (a damage reason for the debug log, English by question 3)
        @unknown default:
            return "it could not be decoded"  // l10n: no (a damage reason for the debug log, English by question 3)
        }
    }

    /// `path`, the way to a value in a file, as the file's fields spell it
    /// ("files[2].sentences"); "the top" for an empty path.
    static func spelled(_ path: [any CodingKey]) -> String {
        guard !path.isEmpty else { return "the top" }  // l10n: no (a damage reason for the debug log, English by question 3)
        return path.reduce("") { text, key in
            if let index = key.intValue {
                return text + "[\(index)]"
            }
            return text.isEmpty ? key.stringValue : text + "." + key.stringValue
        }
    }
}
