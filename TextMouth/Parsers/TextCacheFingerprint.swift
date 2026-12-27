import CryptoKit
import Foundation
import TextMouthBase

// What a book's text cache was written from and what was written, recorded
// so a load can tell when either has changed since (TODO T07). Unlike
// `ContentFingerprint`, which proves that a copy holds its original's bytes,
// these fingerprints also keep each file's modification time: comparing
// sizes and times needs no file to be read, so an unchanged book is checked
// without hashing anything.

// MARK: - File Stamp

/// How a file's stamp now compares with the one its fingerprint recorded.
package enum FileStampComparison: Equatable {
    /// The same size and modification time, the time to the microsecond: the
    /// recorded bytes, taken on trust.
    case same
    /// The same size with another modification time, now `stamp`. The file
    /// was rewritten or touched; only its digest can tell whether its bytes
    /// changed.
    case redated(FileStamp)
    /// Another size: the bytes changed, which needs no digest to prove.
    case resized
    /// The file is missing, is not a regular file, or cannot be examined.
    case unexamined
    /// The file is dataless (FR02): only its metadata is on this Mac, and
    /// its content is in the cloud. The size and date it reports describe
    /// nothing a check can trust (an evicted iCloud Drive file can report 0
    /// bytes), and reading it for its digest would download it, so it is
    /// judged neither changed nor unchanged.
    case dataless
}

// MARK: - File Fingerprint

/// One file's stamp together with the digest of the bytes it held when the
/// stamp was taken.
package struct FileFingerprint: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The file's size in bytes.
    package var byteCount: Int64
    /// When the file's content last changed, in nanoseconds since 1970 (see
    /// `FileStamp.modificationTimeNanoseconds`).
    package var modificationTimeNanoseconds: Int64
    /// The digest of the file's bytes, from `FingerprintHasher`.
    package var digest: String
    /// A transcript can also recognise an MP3 with corrected tags (FU108).
    /// Older versions still compare the whole file and keep this key.
    package var mp3PlaybackDigest: String?
    /// The keys of the stored fingerprint that this TextMouth does not know
    /// (V04), written back as they were. A fingerprint taken here has none:
    /// what a later TextMouth noted of the file as it was would not
    /// describe the file as it is.
    package var unknownKeys = UnknownKeys()

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case byteCount, modificationTimeNanoseconds, digest, mp3PlaybackDigest
    }

    /// The names of a fingerprint's keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored fingerprint holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    package static let keySchema = StoredKeySchema(names: knownKeyNames)

    /// Only the original three fields are required. Keep unknown keys (V04).
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        byteCount = try container.decode(Int64.self, forKey: .byteCount)
        modificationTimeNanoseconds = try container.decode(Int64.self, forKey: .modificationTimeNanoseconds)
        digest = try container.decode(String.self, forKey: .digest)
        mp3PlaybackDigest = try? container.decode(String.self, forKey: .mp3PlaybackDigest)
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the fingerprint as the synthesized encoder wrote it, after
    /// the keys this version does not know (V04).
    package func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(byteCount, forKey: .byteCount)
        try container.encode(modificationTimeNanoseconds, forKey: .modificationTimeNanoseconds)
        try container.encode(digest, forKey: .digest)
        try container.encodeIfPresent(mp3PlaybackDigest, forKey: .mp3PlaybackDigest)
    }

    package init(stamp: FileStamp, digest: String) {
        byteCount = stamp.byteCount
        modificationTimeNanoseconds = stamp.modificationTimeNanoseconds
        self.digest = digest
    }

    /// Stamps the regular file at `url` and then reads it for its digest, so
    /// a file that changes while it is read differs from the stamp next
    /// time. Nil when the file cannot be stamped or read.
    package init?(of url: URL, hasher: FingerprintHasher, forTranscript: Bool = false) {
        guard let stamp = FileStamp(of: url) else { return nil }
        if forTranscript, url.pathExtension.lowercased() == "mp3", let read = hasher.mp3Digests {
            guard let (whole, playback) = try? read(url) else { return nil }
            self.init(stamp: stamp, digest: whole)
            mp3PlaybackDigest = playback
        } else {
            guard let digest = try? hasher.digestOfFile(url) else { return nil }
            self.init(stamp: stamp, digest: digest)
        }
    }

    /// A new digest of the sound and its timing must match a recorded one.
    /// Two missing digests can never establish that a replacement fits.
    package func fitsTranscript(of saved: FileFingerprint) -> Bool {
        byteCount == saved.byteCount &&
            (digest == saved.digest || (mp3PlaybackDigest != nil && mp3PlaybackDigest == saved.mp3PlaybackDigest))
    }

    /// The fingerprint of no file, which every file differs from, by its size: a text kept while the book's own file was gone
    /// (B79), so that the file, once it is back, is a changed source and is read; or text that is in no file yet.
    package static let ofNoFile = FileFingerprint(stamp: FileStamp(byteCount: -1, modificationTimeNanoseconds: 0), digest: "")

    /// The size and modification time this fingerprint recorded.
    package var stamp: FileStamp {
        FileStamp(byteCount: byteCount, modificationTimeNanoseconds: modificationTimeNanoseconds)
    }

    /// How `current`, the file's stamp now (nil when it could not be taken),
    /// compares with the stamp recorded here, the times to the microsecond
    /// (`FileStamp.hasSameModificationTime(as:)`).
    package func comparison(with current: FileStamp?) -> FileStampComparison {
        guard let current else { return .unexamined }
        if current.byteCount != byteCount { return .resized }
        if !current.hasSameModificationTime(as: stamp) { return .redated(current) }
        return .same
    }

    /// How the file compares with the stamp recorded here: `.dataless` when
    /// `isDataless` says it is (FR02), whatever its stamp, and otherwise as
    /// `comparison(with:)` has it.
    package func comparison(with current: FileStamp?, isDataless: Bool) -> FileStampComparison {
        isDataless ? .dataless : comparison(with: current)
    }
}

// MARK: - Text Cache Fingerprint

/// The fingerprints of a text book's cache, recorded when content.md is
/// written: its source file as extraction read it, and content.md as it was
/// written. Book records keep it with the cache's format version, as an
/// analysis-owned field, and the content index carries it, so every path that
/// saves an analysis saves its fingerprint too.
package struct TextCacheFingerprint: Codable, Hashable, Sendable, KeepsUnknownKeys {
    /// The book's own file, which the cache was extracted from.
    package var source: FileFingerprint
    /// The content.md that extraction wrote.
    package var cache: FileFingerprint
    /// The keys of the stored fingerprints that this TextMouth does not
    /// know (V04), written back as they were; none in fingerprints taken
    /// here.
    package var unknownKeys = UnknownKeys()

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(source: FileFingerprint, cache: FileFingerprint, unknownKeys: UnknownKeys = UnknownKeys()) {
        self.source = source
        self.cache = cache
        self.unknownKeys = unknownKeys
    }
}

// The coding is in an extension, so the struct keeps its memberwise
// initializer.
extension TextCacheFingerprint {
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case source, cache
    }

    /// The names of the keys that this version knows.
    private static let knownKeyNames = CodingKeys.names

    /// What a stored pair of fingerprints holds, for the scan that says whether a file
    /// can hold unknown keys (`StoredKeyScan`).
    package static let keySchema = StoredKeySchema(
        names: knownKeyNames,
        objects: ["source": FileFingerprint.keySchema, "cache": FileFingerprint.keySchema]
    )

    /// Reads the fingerprints as the synthesized decoder read them, both
    /// required, and keeps every other key as it is (V04).
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(FileFingerprint.self, forKey: .source)
        cache = try container.decode(FileFingerprint.self, forKey: .cache)
        unknownKeys = UnknownKeys(from: decoder, besides: Self.knownKeyNames)
    }

    /// Writes the fingerprints as the synthesized encoder wrote them, after
    /// the keys this version does not know (V04).
    package func encode(to encoder: Encoder) throws {
        try unknownKeys.write(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encode(cache, forKey: .cache)
    }
}

/// Why a text cache no longer describes what it was written from. The raw
/// value is the wording of the `CACHE_STALE` log line.
package enum TextCacheStaleness: String, Equatable, Sendable {
    /// The source holds other bytes than the cache was extracted from.
    case sourceChanged = "source changed"
    /// content.md holds other bytes than were written.
    case cacheChanged = "content.md changed"
}

/// What checking a text cache's files against its fingerprint found.
package enum TextCacheVerification: Equatable {
    /// The files hold the recorded bytes. The fingerprint is the one to
    /// record from now on: the recorded one, or the same digests with the
    /// new stamps of a file that was rewritten without changing.
    case current(TextCacheFingerprint)
    /// The cache no longer describes what it was written from.
    case stale(TextCacheStaleness)
}

extension TextCacheFingerprint {
    /// Checks the files of the cache this fingerprint describes, as stamped
    /// now: `sourceStamp` for the book's file at `sourceURL`, and
    /// `cacheStamp` for its content.md.
    ///
    /// Only stamps are compared for a file whose stamp is unchanged, so an
    /// unchanged book is checked without reading either file. A file with
    /// another size has changed. A file with the recorded size but another
    /// modification time is read for its digest: the same digest means it
    /// was rewritten or touched without changing, and the result carries its
    /// new stamp. `cacheDigest` supplies content.md's digest when one is
    /// needed, so a caller that has its bytes in hand need not read it again.
    ///
    /// A source that cannot be examined, or cannot be read for its digest,
    /// is not a change: nothing could be extracted from it again, so the
    /// cache, now the only copy of the book's text, is kept as it is. A
    /// content.md that cannot be examined has changed.
    ///
    /// A dataless file (FR02), as `sourceIsDataless` and `cacheIsDataless`
    /// say, is never read for its digest and never judged by the size and
    /// date it reports: a dataless source is kept as one that cannot be
    /// examined, and a dataless content.md is not stale.
    package func verify(
        sourceURL: URL,
        sourceStamp: FileStamp?,
        cacheStamp: FileStamp?,
        cacheDigest: () throws -> String,
        hasher: FingerprintHasher,
        sourceIsDataless: Bool = false,
        cacheIsDataless: Bool = false
    ) rethrows -> TextCacheVerification {
        var verified = self
        switch source.comparison(with: sourceStamp, isDataless: sourceIsDataless) {
        case .resized:
            return .stale(.sourceChanged)
        case .redated(let stamp):
            if let digest = try? hasher.digestOfFile(sourceURL) {
                guard digest == source.digest else { return .stale(.sourceChanged) }
                verified.source = FileFingerprint(stamp: stamp, digest: digest)
            }
        case .same, .unexamined, .dataless:
            break
        }
        switch cache.comparison(with: cacheStamp, isDataless: cacheIsDataless) {
        case .resized, .unexamined:
            return .stale(.cacheChanged)
        case .redated(let stamp):
            guard try cacheDigest() == cache.digest else { return .stale(.cacheChanged) }
            verified.cache = FileFingerprint(stamp: stamp, digest: cache.digest)
        case .same, .dataless:
            break
        }
        return .current(verified)
    }

    /// Whether the source or content.md, stamped now, has another size than
    /// recorded: a change that needs no digest to prove, so this can be
    /// asked of every book at startup. A source that cannot be examined has
    /// not been resized (see `verify`); a content.md that cannot be has. A
    /// dataless file has not been resized, whatever size it reports (FR02):
    /// an evicted iCloud Drive file reports 0 bytes.
    package func hasResizedFile(
        sourceStamp: FileStamp?,
        cacheStamp: FileStamp?,
        sourceIsDataless: Bool = false,
        cacheIsDataless: Bool = false
    ) -> Bool {
        if source.comparison(with: sourceStamp, isDataless: sourceIsDataless) == .resized { return true }
        switch cache.comparison(with: cacheStamp, isDataless: cacheIsDataless) {
        case .resized, .unexamined:
            return true
        case .same, .redated, .dataless:
            return false
        }
    }
}

// MARK: - Hashing

/// Computes the digests that fingerprints record. Production uses MD5, the
/// digest duplicate detection already records for every source
/// (`ContentChecksum.md5Hash(of:)`), which this M3 computes at about 700 MB
/// a second: a few milliseconds for a typical EPUB. Tests substitute a hasher
/// that counts its calls, to prove which checks read files.
package struct FingerprintHasher: Sendable {
    /// The digest of the regular file at a URL, read in full; for an RTFD
    /// folder, its checksum.
    package let digestOfFile: @Sendable (URL) throws -> String
    /// The digest of bytes already in memory, such as a content.md just
    /// written or read; the same digest `digestOfFile` gives the same bytes.
    package let digestOfData: @Sendable (Data) -> String
    /// Only the production hasher reads tagged MP3s for both digests.
    fileprivate let mp3Digests: (@Sendable (URL) throws -> (String, String?))?

    package init(
        digestOfFile: @escaping @Sendable (URL) throws -> String,
        digestOfData: @escaping @Sendable (Data) -> String,
        mp3Digests: (@Sendable (URL) throws -> (String, String?))? = nil
    ) {
        self.digestOfFile = digestOfFile
        self.digestOfData = digestOfData
        self.mp3Digests = mp3Digests
    }

    /// Lowercase hexadecimal MD5 digests, as `ContentChecksum.md5Hash(of:)`
    /// spells them.
    package static let md5 = FingerprintHasher(
        digestOfFile: { url in
            // An RTFD is a folder whose digest is its checksum, the one its
            // import recorded, from the same walk of its files.
            if FolderContents.isRTFDFolder(url) {
                return try ContentChecksum.contentChecksum(of: url, format: .rtfd)
            }
            // FileHandle raises an Objective-C exception, which Swift cannot
            // catch, when it reads a folder: refuse anything but a file first.
            guard FileStamp(of: url) != nil else { throw ContentFingerprintError.notARegularFile }
            return try ContentChecksum.md5Hash(of: url)
        },
        digestOfData: { data in
            Insecure.MD5.hash(data: data).lowercaseHex
        },
        mp3Digests: { url in
            // One pass even over a book hours long. Only the first read
            // needs room for a whole ID3 tag and two MPEG frame headers.
            var first = true
            var playback: SHA256?
            var tail = Data()
            let whole = try FileDigest.hex(of: url, using: Insecure.MD5.self) { handle in
                let limit = first ? OwnAudioTagReader.maximumTagBytes + AudioContentSniffer.frameSearchLength : FileDigest.chunkSize
                guard let chunk = try handle.read(upToCount: limit) else { return nil }
                if first {
                    first = false
                    if let stripped = OwnAudioTagReader.mp3ForTranscript(chunk) {
                        playback = SHA256()
                        tail = stripped
                    }
                } else if playback != nil {
                    // Keep the end and its preceding frames together even
                    // if the last read held just part of a trailing tag.
                    let window = AudioContentSniffer.frameSearchLength + OwnAudioTagReader.id3v1Length
                    let keep = max(0, window - chunk.count)
                    playback?.update(data: tail.dropLast(keep))
                    tail = keep == 0 ? chunk : Data(tail.suffix(keep)) + chunk
                }
                return chunk
            }
            let skip = AudioContentSniffer.endsWithMP3Tag(tail) ? OwnAudioTagReader.id3v1Length : 0
            playback?.update(data: tail.dropLast(skip))
            return (whole, playback?.finalize().lowercaseHex)
        }
    )
}
