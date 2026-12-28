import Foundation
import TextMouthBase
import TextMouthParsers

/// Reads and writes a book's picture descriptions, descriptions.json in its
/// package (`PictureDescriptionRecord`), as `TranscriptStore` reads and
/// writes a transcript.
///
/// The file is written whole and replaced atomically, compact with sorted
/// keys, so one record is always written as the same bytes. It syncs with
/// the package, so a book described on one device shows its descriptions on
/// another, and a read never downloads it: one only in the cloud is left
/// there (`Lookup.inCloud`). A file that cannot be read or decoded, or
/// holds a record that fails validation, is preserved beside itself
/// (`SavedFile.preserveUnusable`) and ignored, with one DESCRIPTIONS_FILE
/// line in the debug log; the book then reads without its descriptions
/// until its pictures are described again, which replaces the file.
enum PictureDescriptionStore {
    /// What one read of a package's descriptions found.
    enum Lookup: Equatable {
        /// The package holds no descriptions.
        case missing
        /// The descriptions are only in the cloud, so they were not read:
        /// reading them would have downloaded them first.
        case inCloud
        /// The record, decoded and valid.
        case found(PictureDescriptionRecord)
        /// A record of a layout this TextMouth does not read, as a later
        /// version on another device can write: it is left as it is,
        /// neither preserved nor read.
        case unsupportedVersion(Int)
        /// A record that cannot be used, for the reason given; it was
        /// preserved beside itself.
        case unusable(String)

        /// The record, when one was found.
        var record: PictureDescriptionRecord? {
            if case .found(let record) = self { return record }
            return nil
        }
    }

    /// The tag of the debug log's line about descriptions that cannot be
    /// used, as TRANSCRIPT_FILE is for a transcript's.
    static let logTag = "DESCRIPTIONS_FILE"

    /// How descriptions.json is written: compact, with sorted keys, so one
    /// record is always written as the same bytes, and with ISO 8601 dates,
    /// as transcript.json writes its own.
    private static let encoder = StoredJSON.encoder([.sortedKeys, .withoutEscapingSlashes], isoDates: true)

    /// How descriptions.json is read.
    private static let decoder = StoredJSON.decoder(isoDates: true)

    // MARK: Reading

    /// The descriptions in the package at `tmbDir`, read through `reader`:
    /// the app's leaves files only in the cloud there
    /// (`SavedFile.readWithoutDownloading`), and tests pass one that
    /// refuses as such a file does.
    static func read(
        from tmbDir: URL,
        using reader: SavedFile.Reader = SavedFile.readWithoutDownloading
    ) -> Lookup {
        let url = TextMouthPaths.pictureDescriptionsPath(in: tmbDir)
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

    /// What the bytes `bytes`, read from the descriptions at `url`, hold: a
    /// record of the supported layout that passes validation, a record of
    /// another layout, or, preserved first, an unusable one.
    private static func lookup(decoding bytes: Data, at url: URL) -> Lookup {
        // The layout is read on its own first, so a record a later
        // TextMouth wrote is recognized however the rest of it is laid out.
        if let version = try? decoder.decode(LayoutProbe.self, from: bytes).version,
           version != PictureDescriptionRecord.currentVersion {
            guard version > 0 else {
                let reason = "version \(version) is not a layout any TextMouth writes" // l10n: no (a damage reason for the debug log)
                preserveUnusable(url, bytes: bytes, because: reason)
                return .unusable(reason)
            }
            return .unsupportedVersion(version)
        }
        let record: PictureDescriptionRecord
        do {
            record = try decoded(bytes)
        } catch {
            // The reason names the kind of damage and where, never what the
            // file holds there, which may be the book's words.
            let reason = TranscriptStore.describe(error)
            preserveUnusable(url, bytes: bytes, because: reason)
            return .unusable(reason)
        }
        if let reason = record.validationFailure() {
            preserveUnusable(url, bytes: bytes, because: reason)
            return .unusable(reason)
        }
        return .found(record)
    }

    /// The layout version alone, which every layout of descriptions.json
    /// keeps under the same key.
    private struct LayoutProbe: Decodable {
        let version: Int
    }

    /// The record `bytes` hold, as descriptions.json writes it.
    /// - Throws: the decoding error when they hold none.
    static func decoded(_ bytes: Data) throws -> PictureDescriptionRecord {
        try decoder.decode(PictureDescriptionRecord.self, from: bytes)
    }

    /// The digests of the pictures that Describe Pictures found nothing to
    /// say of, from the descriptions kept in the package at `tmbDir`. None
    /// when they can't be read: who asks changes nothing in a package, so a
    /// damaged file is left for the reader to deal with (`read(from:using:)`).
    static func wordlessPictures(in tmbDir: URL) -> Set<String> {
        guard let bytes = try? SavedFile.readWithoutDownloading(TextMouthPaths.pictureDescriptionsPath(in: tmbDir)),
              let record = try? decoded(bytes) else { return [] }
        return Set(record.pictures.filter(\.text.isEmpty).map(\.digest))
    }

    // MARK: Writing

    /// The bytes descriptions.json holds for `record`.
    static func encoded(_ record: PictureDescriptionRecord) throws -> Data {
        try encoder.encode(record)
    }

    /// Writes `record` as the descriptions.json of the package at `tmbDir`,
    /// replacing any there atomically, and returns the bytes written. The
    /// caller runs it as storage work (`StorageBoundary`).
    ///
    /// With `keepingPrevious`, the bytes of the file it replaces are first
    /// written beside it as descriptions.json.before-describing, replacing
    /// an earlier copy, so describing a book again can be undone, as a
    /// transcript's cleanup keeps transcript.json.before-cleanup. A file
    /// only in the cloud is not downloaded for that copy.
    @discardableResult
    static func write(
        _ record: PictureDescriptionRecord, into tmbDir: URL, keepingPrevious: Bool = false
    ) throws -> Data {
        try writeReportingCopy(record, into: tmbDir, keepingPrevious: keepingPrevious).bytes
    }

    /// Report whether this write actually kept a copy. A caller cannot
    /// infer that from the record it read at the start of a long run.
    static func writeReportingCopy(
        _ record: PictureDescriptionRecord, into tmbDir: URL, keepingPrevious: Bool
    ) throws -> (bytes: Data, keptPrevious: Bool) {
        let bytes = try encoded(record)
        let url = TextMouthPaths.pictureDescriptionsPath(in: tmbDir)
        var keptPrevious = false
        if keepingPrevious, case .contents(let previous) = SavedFile.read(url, using: SavedFile.readWithoutDownloading),
           previous != bytes {
            try SavedFile.write(previous, to: TextMouthPaths.pictureDescriptionsBeforeDescribingPath(in: tmbDir))
            keptPrevious = true
        }
        try SavedFile.write(bytes, to: url)
        return (bytes, keptPrevious)
    }

    // MARK: Damage

    /// Keeps a copy of the unusable descriptions at `url`, holding `bytes`
    /// when they could be read, and writes the one DESCRIPTIONS_FILE line
    /// that says so.
    private static func preserveUnusable(_ url: URL, bytes: Data?, because reason: String) {
        SavedFile.preserveUnusable(
            url,
            bytes: bytes,
            because: reason,
            logging: logTag,
            in: .storage,
            standIn: "the book reads without its picture descriptions until its pictures are described again" // l10n: no (written to the debug log)
        )
    }
}
