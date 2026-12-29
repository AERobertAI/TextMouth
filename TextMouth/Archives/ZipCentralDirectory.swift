import Foundation
import ZIPFoundation

// MARK: - A Record of the Central Directory

/// One entry of a ZIP archive as its central directory records it: what
/// TextMouth needs to tell whether the entry is encrypted, and how, without
/// ZIPFoundation, which hides an encrypted entry altogether (`Entry.init?`
/// returns nil for one, and its iterator stops there; B27).
package struct ZipDirectoryRecord: Equatable, Sendable {
    /// The entry's path inside the archive (`ZipCentralDirectory.name(from:isMarkedUTF8:extra:)`).
    package var name: String
    /// The version that made the entry, whose high byte says which system
    /// wrote its `externalAttributes` (3 is Unix, where they hold the mode).
    package var versionMadeBy: UInt16
    /// The entry's modification time and date, in MS-DOS form. A ZipCrypto
    /// entry's password check byte is the time's high byte when the entry
    /// has a data descriptor.
    package var modTime: UInt16
    package var modDate: UInt16
    /// The file attributes of the system that wrote the entry.
    package var externalAttributes: UInt32
    /// The general purpose bit flag. Bit 0 says the entry is encrypted, bit 6
    /// that it uses PKWARE's strong encryption, bit 11 that its name is in
    /// UTF-8, bit 13 that the central directory itself is masked.
    package var flags: UInt16
    /// The compression method; 99 is WinZip AES, whose real method is in the
    /// 0x9901 extra field.
    package var method: UInt16
    /// The CRC-32 of the plain bytes (zero for a WinZip AE-2 entry).
    package var checksum: UInt32
    /// The bytes the entry holds in the archive, encryption's added bytes included.
    package var compressedSize: UInt64
    /// The bytes the entry holds once decrypted and inflated.
    package var uncompressedSize: UInt64
    /// Where the entry's local header starts.
    package var localHeaderOffset: UInt64
    /// The central directory's extra field for the entry, as stored.
    package var extra: Data

    /// Whether the entry's data is encrypted (general purpose bit 0).
    package var isEncrypted: Bool { flags & Self.encryptedBit != 0 }

    /// Whether the entry is a folder, which holds no data and so is never encrypted in a way that matters.
    package var isFolder: Bool { name.hasSuffix("/") }

    /// General purpose bit 0.
    package static let encryptedBit: UInt16 = 0x0001
    /// General purpose bit 11.
    package static let utf8Bit: UInt16 = 0x0800
}

// MARK: - What a Listing Left Out

/// What ZIPFoundation's listing of an archive (`for entry in archive`) left
/// out of it (`ZipCentralDirectory.shortfall(ofListing:of:lookingPastCount:)`, B76).
package enum ListingShortfall: Equatable, Sendable {
    /// The listing stopped at this entry, which the directory records.
    case leftOut(ZipDirectoryRecord)
    /// The listing stopped where the directory itself breaks off, so the
    /// entry it stopped at has no name.
    case brokenDirectory
    /// The listing went as far as the archive's count, and the directory
    /// holds `total` entries. A writer without ZIP64 keeps only the count's
    /// low 16 bits, so 65,541 entries are counted as 5.
    case uncounted(total: Int)
}

// MARK: - Reading the Central Directory

/// Reads a ZIP archive's central directory straight from its file, as the
/// ZIP format lays it out (PKWARE's APPNOTE, sections 4.3.12, 4.3.16, and
/// 4.3.14 to 4.3.15 for ZIP64), bounded against hostile files: it never
/// reads more than `largestDirectory` bytes of directory, trusts no count
/// beyond what those bytes can hold, and never traps on a short or lying file.
package enum ZipCentralDirectory {

    /// The most bytes of central directory the reader takes: 64 MB holds
    /// about 700,000 entries with ordinary names.
    package static let largestDirectory: UInt64 = 64_000_000

    /// The end-of-central-directory record's signature, "PK\5\6".
    private static let endSignature: UInt32 = 0x0605_4B50
    /// The ZIP64 end record's locator's signature, "PK\6\7".
    private static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    /// The ZIP64 end record's signature, "PK\6\6".
    private static let zip64EndSignature: UInt32 = 0x0606_4B50
    /// A central directory header's signature, "PK\1\2".
    private static let headerSignature: UInt32 = 0x0201_4B50
    /// The signature of the central directory's own digital signature, "PK\5\5".
    private static let directorySignatureSignature: UInt32 = 0x0505_4B50
    /// The bytes of a header before its name, the least an entry takes.
    private static let headerSize = 46

    /// The records of the ZIP archive at `url`, in the order its central
    /// directory lists them, or nil when the file is not a ZIP archive that
    /// can be read this way: too short, no end record, a directory that
    /// reaches outside the file, or a header that does not fit.
    package static func records(ofFileAt url: URL) -> [ZipDirectoryRecord]? {
        records(ofFileAt: url, checkingCancellation: {}, onUncounted: {})
    }

    /// Whether replacing this ZIP with a `PlainZipWriter` copy would keep
    /// all its metadata. A reader can ignore a ZIP comment, an extra field
    /// or a signature over the directory. Remove Password must leave it alone.
    /// The caller checks for signatures kept as files inside the document.
    package static func canRewritePlain(_ url: URL, allowing allows: (ZipDirectoryRecord) -> Bool) -> Bool {
        guard let source = Source(fileAt: url),
              let end = endRecord(in: source, anywhere: false, checkingCancellation: {}),
              !end.isZip64, source.size - end.position == 22, end.count <= ZipDecryptor.largestEntryCount,
              let directory = directory(before: end, in: source) else { return false }
        var position = 0
        for _ in 0..<end.count {
            let start = position
            // The local extra field can differ from the directory's. A
            // complete record guarantees the comment and attribute offsets.
            guard let item = record(in: directory, at: &position), allows(item), item.extra.isEmpty,
                  directory.littleEndianWord16(at: start + 32) == 0,
                  directory.littleEndianWord16(at: start + 36) == 0,
                  let local = source.read(at: item.localHeaderOffset, count: 30),
                  local.littleEndianWord16(at: 28) == 0 else { return false }
        }
        // directory(before:in:) includes the first four bytes of the end
        // record. Any other trailing bytes might be a digital signature.
        return position + 4 == directory.count
    }

    /// The import's password check can stop a large directory scan. Other
    /// callers need a complete answer even outside an import, for instance
    /// when remembering whether a file needs a password.
    ///
    /// Only a file that begins as a ZIP does is searched for an end record
    /// far from its end: any book can be asked about here, and a comic in a
    /// RAR archive must not be read whole to learn that it is no ZIP.
    /// - Parameter listingFollows: A subsequent listing checks a wrapped
    ///   count against the actual directory. Import Locked skips that
    ///   listing, so it needs both checks now.
    package static func records(
        ofFileAt url: URL, checkingCancellation check: () throws -> Void,
        listingFollows: Bool = true,
        onUncounted: () throws -> Void
    ) rethrows -> [ZipDirectoryRecord]? {
        guard let source = Source(fileAt: url) else { return nil }
        return try records(in: source, checkingCancellation: check, listingFollows: listingFollows, onUncounted: onUncounted)
    }

    /// The records of a ZIP archive held in memory (`data`), using the same
    /// central-directory checks and limits as `records(ofFileAt:...)`.
    package static func records(
        of data: Data, checkingCancellation check: () throws -> Void = {},
        listingFollows: Bool = false,
        onUncounted: () throws -> Void = {}
    ) rethrows -> [ZipDirectoryRecord]? {
        try records(in: Source(data), checkingCancellation: check, listingFollows: listingFollows, onUncounted: onUncounted)
    }

    /// Shared central-directory reader for a file or an in-memory archive.
    private static func records(
        in source: Source, checkingCancellation check: () throws -> Void,
        listingFollows: Bool,
        onUncounted: () throws -> Void
    ) rethrows -> [ZipDirectoryRecord]? {
        guard let end = try endRecord(
            in: source, anywhere: source.read(at: 0, count: 2) == [0x50, 0x4B], checkingCancellation: check
        ),
              end.directorySize <= largestDirectory,
              let directory = listingFollows
                  ? source.read(at: end.directoryOffset, count: Int(end.directorySize))
                  : Self.directory(before: end, in: source) else { return nil }
        return try parse(directory, end: end, checkingCancellation: check, listingFollows: listingFollows, onUncounted: onUncounted)
    }

    /// Whether the file at `url` has an end record where the format puts one,
    /// in its last 65,557 bytes, which a rewrite of the file needs (B65).
    package static func hasEndRecord(inFileAt url: URL) -> Bool {
        Source(fileAt: url).flatMap { endRecord(in: $0, anywhere: false, checkingCancellation: {}) } != nil
    }

    /// What ZIPFoundation's listing of `archive`, `listed` entries long, left
    /// out, or nil when nothing says that it left anything out: it is as long
    /// as the archive's own count, or only the count is wrong.
    ///
    /// For a whole listing the end record alone answers, so a large archive's
    /// directory is not read again. It is read, once, for a listing shorter
    /// than the count, and when the directory has room for 65,536 entries
    /// more than were listed, which a count of 16 bits cannot say.
    /// - Parameter lookingPastCount: Whether the directory is read for a
    ///   whole listing too, to find an entry the count leaves out. The
    ///   password scan finds one as it reads the directory
    ///   (`records(ofFileAt:checkingCancellation:onUncounted:)`), so this is
    ///   for an archive that has had no such scan (B114).
    package static func shortfall(
        ofListing listed: Int, of archive: Archive, lookingPastCount: Bool = false
    ) -> ListingShortfall? {
        guard let (source, end) = endRecord(of: archive) else { return nil }
        let isShort = UInt64(listed) < end.count
        guard isShort || lookingPastCount || end.mayHaveWrapped else { return nil }
        guard let directory = directory(before: end, in: source) else { return isShort ? .brokenDirectory : nil }

        var position = 0
        var total = 0
        var next: ZipDirectoryRecord?
        while let record = record(in: directory, at: &position) {
            if total == listed { next = record }
            total += 1
        }
        if !isShort, total - listed >= 0x1_0000 { return .uncounted(total: total) }
        if let next { return .leftOut(next) }
        guard isShort else { return nil }
        // Every entry the directory holds was listed, and only the count is wrong.
        let isWhole = total == listed && position + 4 <= directory.count
            && [endSignature, zip64EndSignature, directorySignatureSignature].contains(directory.littleEndianWord32(at: position))
        return isWhole ? nil : .brokenDirectory
    }

    /// The bytes of `archive`, which is open, and its end record, found as
    /// ZIPFoundation finds it; nil when there is none.
    private static func endRecord(of archive: Archive) -> (source: Source, end: EndRecord)? {
        guard let source = archive.data.map({ Source($0) }) ?? Source(fileAt: archive.url),
              let end = endRecord(in: source, anywhere: true, checkingCancellation: {}) else { return nil }
        return (source, end)
    }

    /// The directory that ends at `end`, and the four bytes after it, which
    /// say whether it ends there; nil when it cannot be read or is past
    /// `largestDirectory`. It lies between its start and the end record. The
    /// size the record states can be wrong in an archive that reads soundly
    /// (B65).
    private static func directory(before end: EndRecord, in source: Source) -> [UInt8]? {
        let reach = end.position >= end.directoryOffset ? end.position - end.directoryOffset : 0
        guard reach <= largestDirectory else { return nil }
        return source.read(at: end.directoryOffset, count: Int(reach) + 4)
    }

    /// The bytes of an archive: its file's, or those of one held in memory.
    private struct Source {
        /// How many bytes there are.
        let size: UInt64
        /// The open file, closed when the last copy of this goes.
        private let file: FileHandle?
        /// The bytes of an archive in memory.
        private let data: Data

        /// The bytes of the file at `url`, or nil when it cannot be read.
        init?(fileAt url: URL) {
            guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd() else { return nil }
            self.file = file
            self.size = size
            data = Data()
        }

        /// The bytes of `data`.
        init(_ data: Data) {
            self.data = data
            size = UInt64(data.count)
            file = nil
        }

        /// The `count` bytes at `offset`, or nil when they are not all there.
        /// What the file handle allocated is freed before this returns: a
        /// search for an end record may read a large file through here.
        func read(at offset: UInt64, count: Int) -> [UInt8]? {
            guard offset <= size, UInt64(count) <= size - offset else { return nil }
            guard let file else { return [UInt8](data.dropFirst(Int(offset)).prefix(count)) }
            return autoreleasepool {
                guard (try? file.seek(toOffset: offset)) != nil,
                      let bytes = try? file.read(upToCount: count), bytes.count == count else { return count == 0 ? [] : nil }
                return [UInt8](bytes)
            }
        }
    }

    /// What an end record says of its central directory.
    private struct EndRecord {
        /// Where the end record starts, after the directory.
        var position: UInt64
        /// How many entries the directory holds.
        var count: UInt64
        /// How many bytes the directory takes.
        var directorySize: UInt64
        /// Where the directory starts.
        var directoryOffset: UInt64
        /// Whether these are the figures of a ZIP64 end record, whose count
        /// holds any number of entries.
        var isZip64 = false

        /// Only the narrow count can wrap. Its maximum is 65,535, so the
        /// minimum space calculation always fits.
        var mayHaveWrapped: Bool {
            !isZip64 && position >= directoryOffset
                && position - directoryOffset >= (count + 0x1_0000) * UInt64(headerSize)
        }
    }

    /// The end record of the archive in `source`, read as ZIPFoundation reads
    /// it: the figures are the ZIP64 end record's when the archive has one,
    /// and the end record's own otherwise, even at their maximum, since
    /// 65,535 entries need no ZIP64 record from every writer.
    /// - Parameters:
    ///   - anywhere: Whether the end record is looked for beyond the last
    ///     65,557 bytes, where the format puts it, back to the start of the
    ///     file, as ZIPFoundation looks for it: an archive may have more
    ///     bytes after its end than a comment can hold (B114).
    ///   - check: Asked before each further megabyte is read.
    /// - Returns: The last end record there, or nil when there is none.
    private static func endRecord(
        in source: Source, anywhere: Bool, checkingCancellation check: () throws -> Void
    ) rethrows -> EndRecord? {
        // The end record is the last 22 bytes plus a comment of up to 65,535.
        var length = min(source.size, 22 + 65_535)
        var start = source.size - length
        while let bytes = source.read(at: start, count: Int(length)) {
            if let offset = findEndRecord(in: bytes, followedBy: Int(source.size - start - length)) {
                let position = start + UInt64(offset)
                return zip64EndRecord(before: position, in: source) ?? EndRecord(
                    position: position,
                    count: UInt64(bytes.littleEndianWord16(at: offset + 10)),
                    directorySize: UInt64(bytes.littleEndianWord32(at: offset + 12)),
                    directoryOffset: UInt64(bytes.littleEndianWord32(at: offset + 16))
                )
            }
            guard anywhere, start > 0 else { return nil }
            try check()
            // The 21 bytes after `start` are read again, for a record that
            // begins just before it.
            let end = start + 21
            length = min(end, 1 << 20)
            start = end - length
        }
        return nil
    }

    /// The ZIP64 end record of an archive whose end record starts at
    /// `position`, or nil for an archive without one. Its locator, 20 bytes,
    /// comes just before the end record, and the record itself, 56 bytes,
    /// just before that, where ZIPFoundation looks for it; a longer one is
    /// where the locator says.
    private static func zip64EndRecord(before position: UInt64, in source: Source) -> EndRecord? {
        guard position >= 76, let bytes = source.read(at: position - 76, count: 76),
              bytes.littleEndianWord32(at: 56) == zip64LocatorSignature else { return nil }
        let candidates = [Array(bytes.prefix(56)), source.read(at: bytes.littleEndianWord64(at: 64), count: 56)]
        guard let record = candidates.compactMap({ $0 }).first(where: { $0.littleEndianWord32(at: 0) == zip64EndSignature }) else { return nil }
        return EndRecord(
            position: position, count: record.littleEndianWord64(at: 32), directorySize: record.littleEndianWord64(at: 40),
            directoryOffset: record.littleEndianWord64(at: 48), isZip64: true
        )
    }

    /// The offset in `bytes` of the last end-of-central-directory record
    /// whose comment fits in them and the `following` bytes after them, or
    /// nil. Bytes after the comment are allowed (a downloader's padding, a
    /// signature), as archive tools allow.
    private static func findEndRecord(in bytes: [UInt8], followedBy following: Int) -> Int? {
        var offset = bytes.count - 22
        while offset >= 0 {
            if bytes.littleEndianWord32(at: offset) == endSignature,
               offset + 22 + Int(bytes.littleEndianWord16(at: offset + 20)) <= bytes.count + following {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    /// The records counted in `end`, or nil when a header does not fit.
    /// The password scan already has the directory in hand, so check for
    /// an uncounted header here without a second pass over a sound ZIP.
    private static func parse(
        _ directory: [UInt8], end: EndRecord, checkingCancellation check: () throws -> Void,
        listingFollows: Bool, onUncounted: () throws -> Void
    ) rethrows -> [ZipDirectoryRecord]? {
        var records: [ZipDirectoryRecord] = []
        var position = 0
        // Count bytes so long names and extra fields cannot delay the next
        // check. Even a directory of tiny records checks every few thousand.
        let interval = 256 * 1_024
        var nextCheck = interval
        // Every record takes at least 46 bytes, so the bytes bound the count.
        while UInt64(records.count) < end.count {
            guard let record = record(in: directory, at: &position) else { return nil }
            records.append(record)
            if position >= nextCheck {
                try check()
                nextCheck = position + interval
            }
        }
        // A wrapped count gets the exact total and the budget's refusal
        // in shortfall. A signature or padding is not an extra file.
        if !listingFollows || !end.mayHaveWrapped, record(in: directory, at: &position) != nil {
            try onUncounted()
        }
        return records
    }

    /// The record at `position` in `directory`, with `position` moved past
    /// it, or nil when no whole header lies there.
    private static func record(in directory: [UInt8], at position: inout Int) -> ZipDirectoryRecord? {
        let start = position
        guard start + headerSize <= directory.count, directory.littleEndianWord32(at: start) == headerSignature else { return nil }
        let nameEnd = start + headerSize + Int(directory.littleEndianWord16(at: start + 28))
        let extraEnd = nameEnd + Int(directory.littleEndianWord16(at: start + 30))
        let end = extraEnd + Int(directory.littleEndianWord16(at: start + 32))
        guard end <= directory.count else { return nil }
        let flags = directory.littleEndianWord16(at: start + 8)
        let extra = Data(directory[nameEnd..<extraEnd])
        var record = ZipDirectoryRecord(
            name: name(
                from: Data(directory[(start + headerSize)..<nameEnd]),
                isMarkedUTF8: flags & ZipDirectoryRecord.utf8Bit != 0, extra: extra
            ),
            versionMadeBy: directory.littleEndianWord16(at: start + 4),
            modTime: directory.littleEndianWord16(at: start + 12),
            modDate: directory.littleEndianWord16(at: start + 14),
            externalAttributes: directory.littleEndianWord32(at: start + 38),
            flags: flags,
            method: directory.littleEndianWord16(at: start + 10),
            checksum: directory.littleEndianWord32(at: start + 16),
            compressedSize: UInt64(directory.littleEndianWord32(at: start + 20)),
            uncompressedSize: UInt64(directory.littleEndianWord32(at: start + 24)),
            localHeaderOffset: UInt64(directory.littleEndianWord32(at: start + 42)),
            extra: extra
        )
        applyZip64Extra(to: &record)
        position = end
        return record
    }

    /// Replaces the sizes and offset of `record` that sit at their maximum
    /// with the values of its ZIP64 extra field (id 0x0001), which holds
    /// only the ones that overflowed, in the order uncompressed size,
    /// compressed size, offset.
    private static func applyZip64Extra(to record: inout ZipDirectoryRecord) {
        guard let field = extraField(0x0001, in: record.extra) else { return }
        var cursor = 0
        func next() -> UInt64? {
            guard cursor + 8 <= field.count else { return nil }
            defer { cursor += 8 }
            return field.littleEndianWord64(at: cursor)
        }
        if record.uncompressedSize == 0xFFFF_FFFF, let value = next() { record.uncompressedSize = value }
        if record.compressedSize == 0xFFFF_FFFF, let value = next() { record.compressedSize = value }
        if record.localHeaderOffset == 0xFFFF_FFFF, let value = next() { record.localHeaderOffset = value }
    }

    /// The data of the extra field with `identifier` in `extra`, or nil.
    package static func extraField(_ identifier: UInt16, in extra: Data) -> [UInt8]? {
        let bytes = [UInt8](extra)
        var position = 0
        while position + 4 <= bytes.count {
            let id = bytes.littleEndianWord16(at: position)
            let length = Int(bytes.littleEndianWord16(at: position + 2))
            guard position + 4 + length <= bytes.count else { return nil }
            if id == identifier { return Array(bytes[(position + 4)..<(position + 4 + length)]) }
            position += 4 + length
        }
        return nil
    }

    // MARK: Names

    /// An entry's name, from the bytes its header stores for it: the one
    /// rule for every name TextMouth takes from a ZIP archive (B188). The
    /// first of these that holds:
    ///
    /// - UTF-8, when general purpose bit 11 says that it is (`isMarkedUTF8`).
    /// - What the entry's Unicode path field in `extra` says (`unicodePath`).
    /// - UTF-8 all the same, when the bytes are valid UTF-8. The Mac's `zip`
    ///   and `ditto` write it without setting the bit. Accented DOS names are
    ///   not valid UTF-8, but for combinations no name has.
    /// - DOS code page 437, which the format gives a name without the bit.
    package static func name(from stored: Data, isMarkedUTF8: Bool, extra: Data) -> String {
        let utf8 = String(data: stored, encoding: .utf8)
        return (isMarkedUTF8 ? utf8 : nil)
            ?? unicodePath(replacing: stored, in: extra)
            ?? utf8
            ?? String(data: stored, encoding: .dosLatinUS)
            ?? ""
    }

    /// What TextMouth can have read before B188 for an entry named `name`: its
    /// UTF-8, composed or decomposed, taken for DOS code page 437.
    package static func misreadings(of name: String) -> [String] {
        [name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping].compactMap {
            String(data: Data($0.utf8), encoding: .dosLatinUS)
        }
    }

    /// The name in the Info-ZIP Unicode path field (id 0x7075) of `extra`, or
    /// nil when there is none. A writer adds one when the name it stores is
    /// in its system's own encoding, or has lost letters to it. The field is
    /// a version (1), the CRC-32 of the stored name that it goes with, and
    /// the name in UTF-8. A tool that renamed the entry and did not know the
    /// field left it behind, so one that does not go with `stored` is passed
    /// over, as the format asks (APPNOTE 4.6.9).
    private static func unicodePath(replacing stored: Data, in extra: Data) -> String? {
        guard let field = extraField(0x7075, in: extra), field.count > 5, field[0] == 1,
              field.littleEndianWord32(at: 1) == stored.crc32(checksum: 0) else { return nil }
        return String(bytes: field.dropFirst(5), encoding: .utf8)
    }

    /// The names of the entries of `archive`, in the order its directory lists
    /// them, which is the order ZIPFoundation lists them in
    /// (`Archive.entries`), as far as the directory can be read.
    static func names(in archive: Archive) -> [String] {
        guard let (source, end) = endRecord(of: archive), let directory = directory(before: end, in: source) else { return [] }
        var names: [String] = []
        var position = 0
        while let record = record(in: directory, at: &position) { names.append(record.name) }
        return names
    }
}

extension String.Encoding {
    /// DOS Latin US (code page 437), as Foundation names it.
    static let dosLatinUS = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
    )
}
