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
    let name = Array(member.utf8)
    // Each header: its signature, where its name's length is kept, where the
    // name starts, and where the field is kept, as the ZIP format lays them out.
    let headers: [(signature: [UInt8], nameLength: Int, nameStart: Int, field: Int)] = [
        ([0x50, 0x4B, 0x01, 0x02], 28, 46, offsets.central),
        ([0x50, 0x4B, 0x03, 0x04], 26, 30, offsets.local)
    ]
    var rewritten = 0
    for header in headers {
        for start in 0..<max(0, bytes.count - header.nameStart) where bytes[start..<start + 4].elementsEqual(header.signature) {
            let length = Int(bytes[start + header.nameLength]) | Int(bytes[start + header.nameLength + 1]) << 8
            let nameEnd = start + header.nameStart + length
            guard nameEnd <= bytes.count, bytes[(start + header.nameStart)..<nameEnd].elementsEqual(name) else { continue }
            for byte in 0..<4 {
                bytes[start + header.field + byte] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(byte)))
            }
            rewritten += 1
        }
    }
    guard rewritten == 2 else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "No headers name \(member) in \(url.path)"])
    }
    try Data(bytes).write(to: url)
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

/// Where `member`'s data starts in the ZIP `bytes`: just past its local
/// file header, which is the signature "PK\3\4", 26 bytes of fields
/// (the name's length at offset 26, the extra field's at 28), the name,
/// and the extra field. ZIPFoundation keeps this offset internal.
private func zipDataOffset(of member: String, in bytes: [UInt8]) -> Int? {
    let signature: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    let name = Array(member.utf8)
    /// The little-endian 16-bit field at `offset` in the header at `header`.
    func field(_ header: Int, _ offset: Int) -> Int {
        Int(bytes[header + offset]) | Int(bytes[header + offset + 1]) << 8
    }
    for header in 0..<max(0, bytes.count - 30) where bytes[header..<header + 4].elementsEqual(signature) {
        let nameStart = header + 30
        let nameEnd = nameStart + field(header, 26)
        guard nameEnd <= bytes.count, bytes[nameStart..<nameEnd].elementsEqual(name) else { continue }
        return nameEnd + field(header, 28)
    }
    return nil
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
    /// The 8 bytes of `value`, least significant first.
    func littleEndian(_ value: UInt64) -> [UInt8] { (0..<8).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) } }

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
                header.replaceSubrange(30..<32, with: [UInt8(truncatingIfNeeded: extraLength + zip64.count), UInt8(truncatingIfNeeded: (extraLength + zip64.count) >> 8)])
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
    endRecord.replaceSubrange(12..<16, with: (0..<4).map { UInt8(truncatingIfNeeded: directory.count >> (8 * $0)) })
    try Data(Array(bytes[..<directoryStart]) + directory + endRecord).write(to: url)
}
