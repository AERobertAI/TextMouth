import Foundation
import ZIPFoundation

/// Write a ZIP archive holding `entries` (path inside the archive → bytes) to
/// a new file in the temporary directory whose name starts with `prefix`.
/// Entries are raw bytes, so a test can store text that is deliberately not
/// valid in its declared encoding. Entries are stored uncompressed unless
/// `compressionMethod` says otherwise. Callers remove the returned file.
func makeTemporaryZip(
    prefix: String,
    entries: [String: Data],
    compressionMethod: CompressionMethod = .none
) throws -> URL {
    try makeTemporaryZip(
        prefix: prefix,
        orderedEntries: entries.map { TestZIPEntry($0.key, $0.value) },
        compressionMethod: compressionMethod
    )
}

/// One entry of a test archive: its path inside the archive, its kind, and
/// its bytes. A link's bytes are the path it points to; a folder has none.
struct TestZIPEntry {
    var path: String
    var type: Entry.EntryType
    var data: Data

    /// A file entry at `path` holding `data`.
    init(_ path: String, _ data: Data) {
        self.init(path, type: .file, data: data)
    }

    /// An entry of `type` at `path` holding `data`.
    init(_ path: String, type: Entry.EntryType, data: Data = Data()) {
        self.path = path
        self.type = type
        self.data = data
    }

    /// A symbolic link at `path` pointing to `target`.
    static func link(_ path: String, to target: String) -> TestZIPEntry {
        TestZIPEntry(path, type: .symlink, data: Data(target.utf8))
    }

    /// A folder entry at `path`.
    static func folder(_ path: String) -> TestZIPEntry {
        TestZIPEntry(path, type: .directory)
    }
}

/// Write a ZIP archive holding `entries` in the order given to a new file in
/// the temporary directory whose name starts with `prefix`. ZIPFoundation's
/// own writer stores each path exactly as given, so a test can make paths
/// that lead outside the archive. Files are stored uncompressed unless
/// `compressionMethod` says otherwise. Callers remove the returned file.
func makeTemporaryZip(
    prefix: String,
    orderedEntries entries: [TestZIPEntry],
    compressionMethod: CompressionMethod = .none
) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString).zip")
    let archive = try Archive(url: url, accessMode: .create)

    for entry in entries {
        let data = entry.data
        try archive.addEntry(
            with: entry.path,
            type: entry.type,
            uncompressedSize: Int64(data.count),
            // Only files are compressed; links and folders are stored.
            compressionMethod: entry.type == .file ? compressionMethod : .none,
            provider: { position, size in
                // ZIPFoundation reads the entry in chunks from `position` on.
                let start = Int(position)
                let end = min(start + size, data.count)
                return data[start..<end]
            }
        )
    }

    return url
}

/// Rewrites the uncompressed size the ZIP archive at `url` records for
/// `member`, in its central directory and its local header, to `size`,
/// leaving its data alone: an archive whose sizes lie, as a damaged or
/// deliberately crafted one can. ZIPFoundation reads sizes from the central
/// directory and never compares the two copies.
func setRecordedSize(of member: String, in url: URL, to size: UInt32) throws {
    try rewriteRecordedField(at: (central: 24, local: 22), of: member, in: url, to: size)
}

/// Rewrites the checksum the ZIP archive at `url` records for `member`, in
/// its central directory and its local header, to `checksum`, leaving its
/// data alone, as damage to the data leaves it no longer matching.
func setRecordedChecksum(of member: String, in url: URL, to checksum: UInt32) throws {
    try rewriteRecordedField(at: (central: 16, local: 14), of: member, in: url, to: checksum)
}

/// The two headers a ZIP archive keeps for each member, as the ZIP format
/// lays them out: the local file header just before the member's data, and
/// the member's record in the central directory.
enum ZIPHeaderKind {
    case local
    case central

    /// The header's signature: "PK\3\4" for a local file header, "PK\1\2"
    /// for a central directory record.
    var signature: [UInt8] { self == .local ? [0x50, 0x4B, 0x03, 0x04] : [0x50, 0x4B, 0x01, 0x02] }
    /// Where the header keeps its 16-bit general purpose flags.
    var flagsField: Int { self == .local ? 6 : 8 }
    /// Where the header keeps the 16-bit length of its name, with that of
    /// its extra field just after it.
    var nameLengthField: Int { self == .local ? 26 : 28 }
    /// Where the header's name starts, just past its fixed fields.
    var nameStart: Int { self == .local ? 30 : 46 }
}

/// Where each `kind` header that names `member` starts in the ZIP `bytes`,
/// in the order they come; found as they are asked for, so a caller that
/// wants only the first stops there.
private func headerStarts(of kind: ZIPHeaderKind, naming member: String, in bytes: [UInt8]) -> LazyFilterSequence<Range<Int>> {
    let name = Array(member.utf8)
    let signature = kind.signature
    return (0..<max(0, bytes.count - kind.nameStart)).lazy.filter { start in
        guard bytes[start..<start + 4].elementsEqual(signature) else { return false }
        let length = Int(bytes[start + kind.nameLengthField]) | Int(bytes[start + kind.nameLengthField + 1]) << 8
        let nameEnd = start + kind.nameStart + length
        return nameEnd <= bytes.count && bytes[(start + kind.nameStart)..<nameEnd].elementsEqual(name)
    }
}

/// Rewrites the 32-bit little-endian field that sits `offsets.central`
/// bytes into `member`'s central directory header and `offsets.local` bytes
/// into its local header, in the ZIP archive at `url`, to `value`.
/// - Throws: when the archive has not exactly one of each header for `member`.
private func rewriteRecordedField(
    at offsets: (central: Int, local: Int),
    of member: String,
    in url: URL,
    to value: UInt32
) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    // Where the field sits in each header that names the member.
    var fields: [Int] = []
    fields += headerStarts(of: .central, naming: member, in: bytes).map { $0 + offsets.central }
    fields += headerStarts(of: .local, naming: member, in: bytes).map { $0 + offsets.local }
    guard fields.count == 2 else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "No headers name \(member) in \(url.path)"])
    }
    for field in fields {
        bytes.replaceSubrange(field..<field + 4, with: littleEndian(UInt64(value), count: 4))
    }
    try Data(bytes).write(to: url)
}

/// The `count` low bytes of `value`, least significant first, as a ZIP
/// archive keeps its numbers.
private func littleEndian(_ value: UInt64, count: Int = 8) -> [UInt8] {
    (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
}

/// The little-endian number of `count` bytes at `offset` in `bytes`.
private func number(at offset: Int, count: Int, in bytes: [UInt8]) -> UInt64 {
    guard offset >= 0, (1...8).contains(count), offset <= bytes.count - count else { return 0 }
    return (0..<count).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) }
}

/// Where the end record starts in the ZIP `bytes` of the archive at `url`:
/// their last 22, in an archive with no comment and nothing after it.
/// - Throws: when no end record starts there.
private func endRecordStart(in bytes: [UInt8], of url: URL) throws -> Int {
    let end = bytes.count - 22
    guard end >= 0, bytes[end..<end + 4].elementsEqual([0x50, 0x4B, 0x05, 0x06]) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "No end record in \(url.lastPathComponent)"])
    }
    return end
}

/// Overwrite the first bytes of `member`'s data in the ZIP at `url` with
/// 0xFF, as a failing disk or an interrupted copy can: compressed data
/// then cannot be decoded, and stored data no longer matches its checksum.
func damageData(of member: String, in url: URL, byteCount: Int = 8) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    guard let start = zipDataOffset(of: member, in: bytes), start + byteCount <= bytes.count else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "No local file header names \(member) in \(url.path)"])
    }
    bytes.replaceSubrange(start..<start + byteCount, with: repeatElement(0xFF, count: byteCount))
    try Data(bytes).write(to: url)
}

/// Overwrite the signature of `member`'s `kind` header in the ZIP at `url`
/// with zeros, as a damaged copy can leave it. ZIPFoundation then cannot
/// read the member, so its listing of the archive ends there and says
/// nothing of the members after it (B65). A damaged local header leaves the
/// member's record in the central directory whole; a damaged record leaves
/// the central directory unreadable from there on.
/// - Throws: when no `kind` header names `member`.
func damageHeader(_ kind: ZIPHeaderKind, of member: String, in url: URL) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    guard let start = headerStarts(of: kind, naming: member, in: bytes).first else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "No \(kind) header names \(member) in \(url.path)"])
    }
    bytes.replaceSubrange(start..<start + 4, with: [0, 0, 0, 0])
    try Data(bytes).write(to: url)
}

/// Where `member`'s data starts in the ZIP `bytes`: just past its local
/// file header, which is the signature "PK\3\4", 26 bytes of fields
/// (the name's length at offset 26, the extra field's at 28), the name,
/// and the extra field. ZIPFoundation keeps this offset internal.
private func zipDataOffset(of member: String, in bytes: [UInt8]) -> Int? {
    let local = ZIPHeaderKind.local
    guard let header = headerStarts(of: local, naming: member, in: bytes).first else { return nil }
    /// The little-endian 16-bit field at `offset` in the header.
    func field(_ offset: Int) -> Int {
        Int(bytes[header + offset]) | Int(bytes[header + offset + 1]) << 8
    }
    // The fixed fields, the name, then the extra field, whose length is
    // kept just after the name's.
    return header + local.nameStart + field(local.nameLengthField) + field(local.nameLengthField + 2)
}

/// Makes the ZIP archive at `url` declare ZIP64 values for its members, as a
/// crafted archive does: `sizes` gives the uncompressed size to declare for
/// each member it names (by its path inside the archive), and `compressed`
/// the compressed size; a member named in only one of them keeps its real
/// other size. In the member's central directory header, both size fields
/// are 0xFFFFFFFF and the figures follow in a ZIP64 extra field (the
/// uncompressed size, then the compressed size, 8 bytes each), with the
/// version needed to extract raised to 45, which marks the entry as ZIP64.
/// `offsets` gives the offset of a member's local header the same way (the
/// header's offset field is 0xFFFFFFFF and the figure ends the extra field),
/// and a member may be named in all three. `dataDescriptors` names members
/// whose central directory header also says a data descriptor follows their
/// data (general purpose flag bit 3), which ZIPFoundation then looks for at
/// the end of the data the sizes say, wherever that is.
/// The data and the local headers are left alone, so the archive lies about
/// its sizes and offsets. Values of 2^63 and more are what an `Int64` cannot
/// hold, which a reader that converts one without care traps on.
/// - Throws: when the archive is not one `makeTemporaryZip` writes (no
///   comment, its central directory just before its end record).
func setRecordedZIP64Values(
    sizes: [String: UInt64] = [:],
    compressed: [String: UInt64] = [:],
    offsets: [String: UInt64] = [:],
    dataDescriptors: Set<String> = [],
    in url: URL
) throws {
    let named = Set(sizes.keys).union(compressed.keys).union(offsets.keys).union(dataDescriptors)
    let bytes = [UInt8](try Data(contentsOf: url))
    /// An error that names what in the archive is not as the helper needs it.
    func unexpected(_ what: String) -> Error {
        CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "\(what) in \(url.lastPathComponent)"])
    }
    /// The little-endian 16-bit and 32-bit numbers at `offset` in `bytes`.
    func word16(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
    func word32(_ offset: Int) -> Int { word16(offset) | word16(offset + 2) << 16 }

    // The end record, 22 bytes with no comment, says where the directory is.
    let end = bytes.count - 22
    guard end >= 0, Array(bytes[end..<end + 4]) == [0x50, 0x4B, 0x05, 0x06] else { throw unexpected("no end record") }
    let directoryStart = word32(end + 16)
    guard directoryStart + word32(end + 12) == end else { throw unexpected("the central directory does not end at the end record") }

    // Each central directory header is copied, the members named raised to ZIP64.
    var directory: [UInt8] = []
    var position = directoryStart
    var raised = 0
    while position < end {
        guard Array(bytes[position..<position + 4]) == [0x50, 0x4B, 0x01, 0x02] else { throw unexpected("no central directory header") }
        let nameLength = word16(position + 28), extraLength = word16(position + 30), commentLength = word16(position + 32)
        var header = Array(bytes[position..<position + 46 + nameLength + extraLength + commentLength])
        let name = String(decoding: header[46..<46 + nameLength], as: UTF8.self)
        if named.contains(name) {
            // The ZIP64 field's data, in the order the format gives: the sizes, then the offset.
            var zip64Data: [UInt8] = []
            // The sizes to declare: those asked for, the real ones otherwise.
            if sizes[name] != nil || compressed[name] != nil {
                let size = sizes[name] ?? UInt64(word32(position + 24))
                let compressedSize = compressed[name] ?? UInt64(word32(position + 20))
                for field in [20, 24] { header.replaceSubrange(field..<field + 4, with: [0xFF, 0xFF, 0xFF, 0xFF]) }
                zip64Data += littleEndian(size) + littleEndian(compressedSize)
            }
            if let offset = offsets[name] {
                header.replaceSubrange(42..<46, with: [0xFF, 0xFF, 0xFF, 0xFF])
                zip64Data += littleEndian(offset)
            }
            if dataDescriptors.contains(name) { header[8] |= 0x08 } // general purpose flag bit 3
            if !zip64Data.isEmpty {
                header[6] = 45 // the version needed to extract: ZIP64
                // The ZIP64 field: id 1 and the size of its data, after the extra fields there are.
                let zip64: [UInt8] = [0x01, 0x00, UInt8(zip64Data.count), 0x00] + zip64Data
                header.replaceSubrange(30..<32, with: littleEndian(UInt64(extraLength + zip64.count), count: 2))
                header.insert(contentsOf: zip64, at: 46 + nameLength + extraLength)
            }
            raised += 1
        }
        directory += header
        position += 46 + nameLength + extraLength + commentLength
    }
    guard raised == named.count else { throw unexpected("not every member named has a central directory header") }

    // The end record's size of the directory grows with the headers.
    var endRecord = Array(bytes[end...])
    endRecord.replaceSubrange(12..<16, with: littleEndian(UInt64(directory.count), count: 4))
    try Data(Array(bytes[..<directoryStart]) + directory + endRecord).write(to: url)
}

/// Makes the end record of the ZIP archive at `url` state `size` as the
/// size of its central directory, leaving the directory alone, as a damaged
/// or crafted archive can. A size the end record's 32-bit field cannot hold
/// goes in a ZIP64 end record and its locator, written just before the end
/// record, whose own field then says 0xFFFFFFFF, as the format has it.
/// - Throws: when the archive is not one `makeTemporaryZip` writes (no
///   comment, no ZIP64 end record).
func setRecordedDirectorySize(_ size: UInt64, in url: URL) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    let end = try endRecordStart(in: bytes, of: url)
    bytes.replaceSubrange(end + 12..<end + 16, with: littleEndian(min(size, 0xFFFF_FFFF), count: 4))
    if size >= 0xFFFF_FFFF {
        bytes.insert(contentsOf: zip64Records(directorySize: size, beforeEndRecordAt: end, in: bytes), at: end)
    }
    try Data(bytes).write(to: url)
}

/// A ZIP64 end record and its locator, to go just before the end record at
/// `end` in `bytes`, whose count and directory offset they repeat, stating
/// `directorySize` as the directory's size.
private func zip64Records(directorySize: UInt64, beforeEndRecordAt end: Int, in bytes: [UInt8], total: UInt64? = nil) -> [UInt8] {
    let entries = total ?? number(at: end + 10, count: 2, in: bytes)
    let directoryOffset = number(at: end + 16, count: 4, in: bytes)
    // The ZIP64 end record: its signature, the size of the rest of it (44),
    // the versions that made it and that reading it needs (4.5), this disk
    // and the directory's (0), the entries on this disk and in all, the
    // directory's size, and where the directory starts.
    var record: [UInt8] = [0x50, 0x4B, 0x06, 0x06]
    record += littleEndian(44) + littleEndian(45, count: 2) + littleEndian(45, count: 2)
    record += littleEndian(0, count: 4) + littleEndian(0, count: 4)
    record += joinedBytes(littleEndian(entries), littleEndian(entries), littleEndian(directorySize), littleEndian(directoryOffset))
    // Its locator: its signature, the disk the record is on, where the
    // record starts (where the end record started), and the disks in all.
    let locator: [UInt8] = [0x50, 0x4B, 0x06, 0x07]
    return joinedBytes(record, locator, littleEndian(0, count: 4), littleEndian(UInt64(end)), littleEndian(1, count: 4))
}

/// Changes both 16-bit counts without changing the directory or its size.
func setRecordedEntryCount(_ count: UInt16, in url: URL) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    let end = try endRecordStart(in: bytes, of: url)
    let field = littleEndian(UInt64(count), count: 2)
    bytes.replaceSubrange(end + 8..<end + 12, with: field + field)
    try Data(bytes).write(to: url)
}

// MARK: - Sound Archives of Unusual Forms (B76)

/// What a writer or a download can leave in a sound ZIP archive that a check
/// of its listing could take for damage. An archive in each form still holds
/// every entry whole, and ZIPFoundation lists them all.
enum SoundZIPForm: String, CaseIterable {
    /// The longest comment the format allows, 65,535 bytes.
    case longestComment
    /// A program in front, as a self-extracting archive has, with every
    /// offset moved past it.
    case bytesInFront
    /// A line break after the end record.
    case bytesAfter
    /// So many bytes after the end record that it is not among the last
    /// 65,557, where the format puts it.
    case manyBytesAfter
    /// The ZIP64 records of a large archive in a small one.
    case zip64Records
    /// An end record that counts 65,535 entries.
    case countTooHigh
    /// An end record that gives the directory no size.
    case noDirectorySize
    /// The directory's digital signature, between it and the end record.
    case directorySignature
    /// Each entry as a writer that cannot go back in its output leaves it,
    /// as Finder's Compress does: its checksum and sizes come after its data,
    /// and its local header has none.
    case streamed
}

/// Rewrites the ZIP archive at `url` in `form`.
/// - Throws: when the archive already has a comment or bytes after it.
func rewriteArchive(at url: URL, as form: SoundZIPForm) throws {
    var bytes = [UInt8](try Data(contentsOf: url))
    let end = try endRecordStart(in: bytes, of: url)
    switch form {
    case .longestComment:
        bytes.replaceSubrange(end + 20..<end + 22, with: [0xFF, 0xFF])
        bytes += [UInt8](repeating: 0x2E, count: 65_535)
    case .bytesInFront:
        let program = Array("#!/bin/sh\nunzip -q \"$0\"\nexit\n".utf8)
        // Each directory record keeps the offset of its entry 42 bytes in, and the end record the directory's.
        for offset in try directoryRecords(in: bytes, before: end).map({ $0.lowerBound + 42 }) + [end + 16] {
            let moved = number(at: offset, count: 4, in: bytes) + UInt64(program.count)
            bytes.replaceSubrange(offset..<offset + 4, with: littleEndian(moved, count: 4))
        }
        bytes.insert(contentsOf: program, at: 0)
    case .bytesAfter:
        bytes += [0x0D, 0x0A]
    case .manyBytesAfter:
        bytes += [UInt8](repeating: 0, count: 70_000)
    case .zip64Records:
        let size = number(at: end + 12, count: 4, in: bytes)
        bytes.insert(contentsOf: zip64Records(directorySize: size, beforeEndRecordAt: end, in: bytes), at: end)
    case .countTooHigh:
        bytes.replaceSubrange(end + 8..<end + 12, with: [0xFF, 0xFF, 0xFF, 0xFF])
    case .noDirectorySize:
        bytes.replaceSubrange(end + 12..<end + 16, with: [0, 0, 0, 0])
    case .directorySignature:
        bytes.insert(contentsOf: [0x50, 0x4B, 0x05, 0x05, 4, 0] + Array("sign".utf8), at: end)
    case .streamed:
        bytes = try rewritingHeaders(in: bytes, before: end) { local, listed in
            // Bit 3 of the flags says so in both headers; the checksum and both sizes lie together, 12 bytes.
            local[6] |= 0x08
            local.replaceSubrange(14..<26, with: repeatElement(0, count: 12))
            listed[8] |= 0x08
            return [0x50, 0x4B, 0x07, 0x08] + listed[16..<28]
        }
    }
    try Data(bytes).write(to: url)
}

/// The ZIP `bytes`, whose end record starts at `end`, with the two headers of
/// each entry changed by `change`, which may give them another length. It
/// returns what comes after the entry's data.
/// - Throws: when an entry's data runs past the end record.
private func rewritingHeaders(
    in bytes: [UInt8],
    before end: Int,
    _ change: (_ local: inout [UInt8], _ listed: inout [UInt8]) throws -> [UInt8]
) throws -> [UInt8] {
    var entries: [UInt8] = []
    var directory: [UInt8] = []
    for record in try directoryRecords(in: bytes, before: end) {
        var listed = Array(bytes[record])
        let start = Int(number(at: 42, count: 4, in: listed))
        // The data follows the local header's fixed fields, its name, and its extra field.
        let data = start + 30 + [26, 28].map { Int(number(at: start + $0, count: 2, in: bytes)) }.reduce(0, +)
        let dataEnd = data + Int(number(at: 20, count: 4, in: listed))
        guard dataEnd <= end else { throw CocoaError(.fileReadCorruptFile) }
        var local = Array(bytes[start..<data])
        let after = try change(&local, &listed)
        listed.replaceSubrange(42..<46, with: littleEndian(UInt64(entries.count), count: 4))
        entries += local + bytes[data..<dataEnd] + after
        directory += listed
    }
    // The end record keeps the directory's size and where it starts.
    var endRecord = Array(bytes[end...])
    endRecord.replaceSubrange(12..<16, with: littleEndian(UInt64(directory.count), count: 4))
    endRecord.replaceSubrange(16..<20, with: littleEndian(UInt64(entries.count), count: 4))
    return entries + directory + endRecord
}

// MARK: - Names as Other Writers Store Them (B188)

/// What a ZIP writer stores for the name of an entry.
struct StoredZIPName {
    /// The name's bytes.
    var bytes: [UInt8]
    /// Whether general purpose bit 11 says that they are UTF-8.
    var isMarkedUTF8 = false
    /// The entry's extra fields.
    var extra: [UInt8] = []

    /// `name` in the DOS encoding, code page 437.
    /// - Throws: when it has a letter the encoding lacks.
    static func dos(_ name: String) throws -> StoredZIPName {
        let encoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue))
        guard let bytes = name.data(using: String.Encoding(rawValue: encoding)) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        return StoredZIPName(bytes: Array(bytes))
    }

    /// `stored`, with an Info-ZIP Unicode path field (0x7075) that gives `name`:
    /// its version, the checksum of the stored name it goes with, and the name
    /// in UTF-8. `other` stands in for `stored` in the checksum, as a tool that
    /// renamed the entry and left the field leaves it.
    static func unicodePath(_ name: String, besides stored: String, version: UInt8 = 1, checksumOf other: String? = nil) -> StoredZIPName {
        let checksum = Data((other ?? stored).utf8).crc32(checksum: 0)
        let field = [version] + littleEndian(UInt64(checksum), count: 4) + Array(name.utf8)
        return StoredZIPName(
            bytes: Array(stored.utf8), extra: [0x75, 0x70] + littleEndian(UInt64(field.count), count: 2) + field)
    }
}

/// How a ZIP writer stores a name with accents when it doesn't mark it as
/// UTF-8, which ZIPFoundation and most other writers do.
enum ZIPNaming: String, CaseIterable {
    /// As the Mac's `zip` does: in UTF-8 all the same. The accented letters
    /// here are one character each.
    case zip
    /// As `ditto -c -k` does, which Finder's Compress uses: in UTF-8, here with
    /// each accent a character of its own, as Mac apps name files, and with
    /// each file's checksum and sizes after its data.
    case ditto
    /// In the DOS encoding, which the format gives a name that is not marked.
    case dos
    /// With "#U00e9" for each letter that is not ASCII, and the name itself in
    /// a Unicode path field.
    case unicodePath

    /// Rewrites the ZIP archive at `url`, made by `makeTemporaryZip`, so that
    /// its names are stored this way.
    func repack(_ url: URL) throws {
        try rewriteNames(in: url) { name in
            switch self {
            case .zip: StoredZIPName(bytes: Array(name.precomposedStringWithCanonicalMapping.utf8))
            case .ditto: StoredZIPName(bytes: Array(name.decomposedStringWithCanonicalMapping.utf8))
            case .dos: try .dos(name)
            case .unicodePath:
                .unicodePath(name, besides: name.unicodeScalars.map { $0.isASCII ? String($0) : String(format: "#U%04x", $0.value) }.joined())
            }
        }
        if self == .ditto { try rewriteArchive(at: url, as: .streamed) }
    }
}

/// Rewrites the ZIP archive at `url`, made by `makeTemporaryZip`, with each
/// entry's name stored as `stored` says, in both of its headers.
func rewriteNames(in url: URL, as stored: (String) throws -> StoredZIPName) throws {
    let bytes = [UInt8](try Data(contentsOf: url))
    let rewritten = try rewritingHeaders(in: bytes, before: endRecordStart(in: bytes, of: url)) { local, listed in
        let length = Int(number(at: ZIPHeaderKind.central.nameLengthField, count: 2, in: listed))
        let name = try stored(String(decoding: listed[46..<46 + length], as: UTF8.self))
        store(name, in: &local, of: .local)
        store(name, in: &listed, of: .central)
        return []
    }
    try Data(rewritten).write(to: url)
}

/// Puts `name` in the place of the name and the extra fields of `header`.
private func store(_ name: StoredZIPName, in header: inout [UInt8], of kind: ZIPHeaderKind) {
    let lengths = kind.nameLengthField..<kind.nameLengthField + 4
    let old = [0, 2].map { Int(number(at: lengths.lowerBound + $0, count: 2, in: header)) }.reduce(0, +)
    header.replaceSubrange(kind.nameStart..<kind.nameStart + old, with: name.bytes + name.extra)
    header.replaceSubrange(
        lengths, with: littleEndian(UInt64(name.bytes.count), count: 2) + littleEndian(UInt64(name.extra.count), count: 2))
    // Bit 11 is the fourth of the flags' second byte.
    let flags = header[kind.flagsField + 1]
    header[kind.flagsField + 1] = name.isMarkedUTF8 ? flags | 0x08 : flags & ~0x08
}

/// Where each record of the central directory lies in the ZIP `bytes`, whose
/// end record starts at `end`.
/// - Throws: when the records do not lead to the end record.
private func directoryRecords(in bytes: [UInt8], before end: Int) throws -> [Range<Int>] {
    var records: [Range<Int>] = []
    var start = Int(number(at: end + 16, count: 4, in: bytes))
    while start < end {
        guard end - start >= ZIPHeaderKind.central.nameStart,
              bytes[start..<start + 4].elementsEqual(ZIPHeaderKind.central.signature) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Its name, extra field, and comment follow its fixed fields.
        let next = start + 46 + [28, 30, 32].map { Int(number(at: start + $0, count: 2, in: bytes)) }.reduce(0, +)
        guard next <= end else { throw CocoaError(.fileReadCorruptFile) }
        records.append(start..<next)
        start = next
    }
    guard start == end else { throw CocoaError(.fileReadCorruptFile) }
    return records
}

/// Writes a ZIP archive of `count` empty files, as a writer without ZIP64
/// does: its end record keeps only the low 16 bits of the count, so 65,541
/// files are counted as 5. Its bytes are written here, since ZIPFoundation
/// writes the ZIP64 records. Callers remove the returned file.
func makeCrowdedZip(count: Int, zip64: Bool = false) throws -> URL {
    guard (0...99_999).contains(count) else { throw CocoaError(.fileWriteInvalidFileName) }
    // Both headers of a file are the same for each but for its name, five digits, and its offset.
    var local = ZIPHeaderKind.local.signature + [UInt8](repeating: 0, count: 26)
    var central = ZIPHeaderKind.central.signature + [UInt8](repeating: 0, count: 42)
    guard local.indices.contains(ZIPHeaderKind.local.nameLengthField),
          central.indices.contains(ZIPHeaderKind.central.nameLengthField), central.count >= 46 else {
        throw CocoaError(.fileReadCorruptFile)
    }
    local[ZIPHeaderKind.local.nameLengthField] = 5
    central[ZIPHeaderKind.central.nameLengthField] = 5
    var files: [UInt8] = []
    var directory: [UInt8] = []
    for index in 0..<count {
        let name = Array(String(format: "%05d", index).utf8)
        central.replaceSubrange(42..<46, with: littleEndian(UInt64(files.count), count: 4))
        directory += central + name
        files += local + name
    }
    let recorded = littleEndian(UInt64(count), count: 2)
    var end: [UInt8] = [0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0] + recorded + recorded
    end += littleEndian(UInt64(directory.count), count: 4) + littleEndian(UInt64(files.count), count: 4) + [0, 0]
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("CrowdedZip-\(UUID().uuidString).zip")
    var bytes = files + directory + end
    if zip64 {
        // The legacy fields saturate and the ZIP64 record gives the real count.
        let offset = try endRecordStart(in: bytes, of: url)
        bytes.replaceSubrange(offset + 8..<offset + 12, with: [0xFF, 0xFF, 0xFF, 0xFF])
        let records = zip64Records(directorySize: UInt64(directory.count), beforeEndRecordAt: offset, in: bytes, total: UInt64(count))
        bytes.insert(contentsOf: records, at: offset)
    }
    try Data(bytes).write(to: url)
    return url
}
