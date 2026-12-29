import CommonCrypto
import CryptoKit
import Foundation
import TextMouthBase
import ZIPFoundation

// MARK: - Opening a ZIP With a Password

/// Turns a password-protected ZIP archive into the plain ZIP archive it
/// would have been without the password, in memory (FR41, phase 1), or in
/// a file for the import of a protected collection (FR65).
///
/// Both schemes in use are read: PKWARE's traditional encryption
/// ("ZipCrypto", APPNOTE 6.1) and WinZip AES (AE-1 and AE-2, method 99, with
/// the extra field 0x9901). Decrypting changes no compressed byte, so no
/// entry is recompressed: the plain archive keeps each entry's deflate data
/// and gets its real method, its checksum, and its sizes back. Every reader
/// of a ZIP (EPUB, DOCX, ODT, comic books, and the rest) then works on the
/// plain bytes unchanged, and the same bytes are what Remove Password
/// writes to the book's own file.
///
/// PKWARE's strong encryption (flag bit 6) and an encrypted central
/// directory (bit 13) are used by almost nothing and are refused.
package enum ZipDecryptor {

    /// Why an archive could not be made plain.
    package enum Failure: Error, Equatable, SelfDescribingCase {
        /// No encoding of the password opens the first encrypted entry.
        case wrongPassword
        /// The archive uses a scheme or a size this reader does not (strong
        /// encryption, an unknown compression method, ZIP64 sizes).
        case unsupported
        /// The book or collection exceeds a byte limit. Its data and
        /// password have not been judged.
        case tooLarge
        /// The archive's bytes do not hold together.
        case damaged
    }

    /// The largest archive held in memory for decrypting: the documents
    /// TextMouth reads are far smaller, and a comic book archive that large
    /// is refused rather than held whole.
    package static let largestArchive = 512_000_000

    // MARK: Entry Point

    /// The plain archive made from the archive at `url`, in memory.
    /// - Parameter password: tried in each encoding the schemes allow
    ///   (`PasswordEncoding`) against the first encrypted entry, before it
    ///   is called wrong.
    /// - Throws: `Failure`.
    package static func decrypt(archiveAt url: URL, password: Secret) throws -> Data {
        let data = try archiveData(at: url, limit: Int64(largestArchive))
        guard let records = ZipCentralDirectory.records(ofFileAt: url) else { throw Failure.damaged }
        return try decrypt(archive: data, records: records, password: password)
    }

    /// Refuse by size before mapping even a sparse file or the target of
    /// a link. Check again for a file that grew during the look.
    private static func archiveData(at url: URL, limit: Int64) throws -> Data {
        let target = url.resolvingSymlinksInPath()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: target.path),
              let size = attributes[.size] as? NSNumber else { throw Failure.damaged }
        guard size.uint64Value <= limit else { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: target, options: .mappedIfSafe) else { throw Failure.damaged }
        guard data.count <= limit else { throw Failure.tooLarge }
        return data
    }

    /// The most bytes a plain archive written to a file may hold: the
    /// writer makes no ZIP64, as a RAR archive's stand-in does not
    /// (`ArchiveStandIn.largestArchive`).
    package static let largestFileArchive: Int64 = 0xFFFF_0000

    /// Writes the plain archive made from the protected archive at `url` to
    /// a new file at `file`, an entry at a time, for an import of the
    /// collection it holds (FR65): only one entry is in memory at once, so
    /// the whole may pass what a book held in memory may
    /// (`largestFileArchive` in place of `largestArchive`), and each entry
    /// may hold as much as an audio track (`ArchiveEntryLimits.audio`).
    /// - Parameter isCancelled: asked before each entry, so an import's
    ///   Cancel stops a copy of gigabytes between two entries.
    /// - Throws: `Failure`, `.damaged` among them for an archive that holds a
    ///   file it does not count, which the copy would be made without (B114);
    ///   `ImportCancelled` once `isCancelled` says so; the file system's error
    ///   when the file cannot be written. A file left by a failure is the
    ///   caller's to remove.
    package static func writePlainArchive(
        ofFileAt url: URL, password: Secret, to file: URL, isCancelled: ImportCancellationCheck = { false }
    ) throws {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let records = try ZipCentralDirectory.records(
                  ofFileAt: url, checkingCancellation: {}, onUncounted: { throw Failure.damaged }
              ) else { throw Failure.damaged }
        let entryLimit = ArchiveEntryLimits.current.audio
        var output = try FileArchiveOutput(creatingFileAt: file)
        defer { output.close() }
        try decrypt(
            archive: data, records: records, password: password,
            limits: Admission(entry: { _ in entryLimit }, total: largestFileArchive),
            into: &output, isCancelled: isCancelled)
    }

    /// Checks `password` against the protected archive at `url` without
    /// making it plain: the first encrypted file is opened, in each encoding
    /// of the password, and its bytes checked, as the first step of making
    /// the archive plain checks them. A collection's password is checked so
    /// before its plain copy, which may take minutes, is written (FR65).
    /// - Throws: `Failure.wrongPassword` when no encoding opens it;
    ///   `.tooLarge`, `.unsupported` or `.damaged` as making it plain would.
    package static func check(password: Secret, forArchiveAt url: URL) throws {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let records = ZipCentralDirectory.records(ofFileAt: url) else { throw Failure.damaged }
        guard let record = records.first(where: { $0.isEncrypted && !$0.isFolder }) else { return }
        guard record.flags & 0x0040 == 0, record.flags & 0x2000 == 0 else { throw Failure.unsupported }
        guard record.uncompressedSize <= UInt64(max(0, ArchiveEntryLimits.current.audio)) else { throw Failure.tooLarge }
        let stored = try data.subdata(in: storedRange(of: record, in: data))
        let scheme: PasswordEncoding.Scheme = record.method == 99 ? .utf8 : .zipCrypto
        for candidate in PasswordEncoding.candidates(for: password, scheme: scheme)
        where try open(record, stored: stored, password: candidate) != nil {
            return
        }
        throw Failure.wrongPassword
    }

    /// PBKDF2-HMAC-SHA1 is shared by WinZip AES and OpenDocument. Check
    /// all sizes before allocating the key or narrowing the round count.
    /// Two AES-256 keys and a two-byte verifier are the longest result.
    package static func derivedKey(_ password: [UInt8], salt: [UInt8], rounds: Int, length: Int) throws -> [UInt8] {
        guard (1...66).contains(length), (1...1_000_000).contains(rounds), (1...1024).contains(salt.count) else {
            throw Failure.unsupported
        }
        var key = [UInt8](repeating: 0, count: length)
        let status = key.withUnsafeMutableBufferPointer { out in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2), password.map { Int8(bitPattern: $0) }, password.count,
                salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), UInt32(rounds), out.baseAddress, out.count
            )
        }
        guard status == kCCSuccess else { throw Failure.damaged }
        return key
    }

    /// The ZIP archive at `url` written anew, entry by entry, as `entry` makes
    /// each one from its record and stored bytes: for a format whose entries
    /// are encrypted by its own means and not the ZIP's (OpenDocument).
    /// Require a complete directory and a matching CRC for every member,
    /// even one the document reader won't use. Write the type entry first.
    /// - Throws: `Failure`, and what `entry` throws.
    package static func rewrite(
        archiveAt url: URL, limit: Int64, first: String, entry: (ZipDirectoryRecord, Data) throws -> PlainEntry
    ) throws -> Data {
        let data = try archiveData(at: url, limit: limit)
        guard var records = try ZipCentralDirectory.records(
            ofFileAt: url, checkingCancellation: {}, listingFollows: false, onUncounted: { throw Failure.damaged }
        ), let index = records.firstIndex(where: { $0.name == first }) else { throw Failure.damaged }
        let type = records.remove(at: index)
        records.insert(type, at: 0)
        let limits = Admission(entry: Admission.inMemory.entry, total: limit)
        let ranges = try admittedRanges(of: records, in: data, within: limits, checkingHeaders: true)
        var names: Set<String> = []
        var remaining = UInt64(max(0, limit))
        var output = MemoryArchiveOutput()
        var writer = PlainZipWriter()
        for (record, range) in zip(records, ranges) {
            guard !record.isEncrypted, names.insert(record.name.lowercased()).inserted else { throw Failure.damaged }
            let stored = data.subdata(in: range)
            guard try checkedChecksum(of: stored, method: record.method, size: record.uncompressedSize) == record.checksum else {
                throw Failure.damaged
            }
            let plain = try entry(record, stored)
            guard plain.record.uncompressedSize <= remaining else { throw Failure.tooLarge }
            remaining -= plain.record.uncompressedSize
            try writer.append(plain, to: &output)
        }
        try writer.finish(into: &output)
        guard output.count <= limit else { throw Failure.tooLarge }
        return output.data
    }

    /// Reads and validates every entry of an unencrypted ZIP file at `url`
    /// against archive limits, non-overlapping headers, unique names, and
    /// exact CRC-32 checksums, passing each entry's record and stored bytes to
    /// `visit`. Used to read the outer wrapper of a wholesome-encrypted
    /// OpenDocument package.
    package static func inspectPlainEntries(
        archiveAt url: URL, limit: Int64, visit: (ZipDirectoryRecord, Data) throws -> Void
    ) throws {
        let data = try archiveData(at: url, limit: limit)
        guard let records = try ZipCentralDirectory.records(
            ofFileAt: url, checkingCancellation: ImportCancellation.throwIfCancelled,
            listingFollows: false, onUncounted: { throw Failure.damaged }
        ) else { throw Failure.damaged }
        try inspectPlainEntries(in: data, records: records, limit: limit, rejectEncryptedAsUnsupported: false, visit: visit)
    }

    /// Validates an in-memory ZIP archive against the same limits, local
    /// headers, unique names, non-encryption, and CRC-32 checks that apply to
    /// other archives, passing each entry's record and stored bytes to `visit`.
    /// Throws `Failure.unsupported` if any entry is ZIP-encrypted.
    package static func validatePlainArchive(
        _ data: Data, limit: Int64, visit: (ZipDirectoryRecord, Data) throws -> Void
    ) throws {
        guard data.count <= limit else { throw Failure.tooLarge }
        guard let records = try ZipCentralDirectory.records(
            of: data, checkingCancellation: ImportCancellation.throwIfCancelled,
            listingFollows: false, onUncounted: { throw Failure.damaged }
        ), !records.isEmpty else { throw Failure.damaged }
        try inspectPlainEntries(in: data, records: records, limit: limit, rejectEncryptedAsUnsupported: true, visit: visit)
    }

    /// Shared entry-by-entry validation for an archive whose records have been read.
    private static func inspectPlainEntries(
        in data: Data,
        records: [ZipDirectoryRecord],
        limit: Int64,
        rejectEncryptedAsUnsupported: Bool,
        visit: (ZipDirectoryRecord, Data) throws -> Void
    ) throws {
        if rejectEncryptedAsUnsupported, records.contains(where: \.isEncrypted) {
            throw Failure.unsupported
        }
        let limits = Admission(entry: Admission.inMemory.entry, total: limit)
        let ranges = try admittedRanges(of: records, in: data, within: limits, checkingHeaders: true)
        var names: Set<String> = []
        for (record, range) in zip(records, ranges) {
            try ImportCancellation.throwIfCancelled()
            guard !record.isEncrypted else { throw Failure.damaged }
            guard names.insert(record.name.lowercased()).inserted else { throw Failure.damaged }
            let stored = data.subdata(in: range)
            guard try checkedChecksum(of: stored, method: record.method, size: record.uncompressedSize) == record.checksum else {
                throw Failure.damaged
            }
            try visit(record, stored)
        }
    }

    /// The most entries an archive may hold to be made plain.
    package static let largestEntryCount = 10_000

    /// The most bytes of names, in UTF-8, one entry may have: a name's length
    /// is kept in 16 bits in the plain archive.
    package static let longestName = 0xFFFF

    /// What an archive may hold to be made plain: the most bytes of each
    /// entry, by its path, and of all of them.
    private struct Admission {
        /// The most bytes the entry at a path may hold.
        let entry: (String) -> Int64
        /// The most bytes all the entries may hold.
        let total: Int64

        /// The limits of an archive made plain in memory, for a reader: the
        /// document limit for each entry (256 MB for audio), and
        /// `largestArchive` for the whole.
        static var inMemory: Admission {
            let limits = ArchiveEntryLimits.current
            return Admission(entry: { limits.limit(forEntryAt: $0) }, total: Int64(largestArchive))
        }
    }

    /// Refuses a hostile archive before any of it is decrypted: too many
    /// entries, an entry or a total past `limits`, a name too long to
    /// write, and entries whose data overlap each other (one set of bytes
    /// standing for two files). Keep a size refusal distinct from damage.
    private static func admittedRanges(
        of records: [ZipDirectoryRecord], in archive: Data, within limits: Admission, checkingHeaders: Bool = false
    ) throws -> [Range<Int>] {
        guard records.count <= largestEntryCount else { throw Failure.unsupported }
        var total: UInt64 = 0
        for record in records {
            guard record.name.utf8.count <= longestName else { throw Failure.unsupported }
            let limit = UInt64(max(0, limits.entry(record.name)))
            guard record.uncompressedSize <= limit else { throw Failure.tooLarge }
            total += record.uncompressedSize
            guard total <= UInt64(max(0, limits.total)) else { throw Failure.tooLarge }
        }
        // A local header includes a variable-length name and extra field.
        // Include both when proving that the next header starts beyond it.
        let ranges = try records.map { try storedRange(of: $0, in: archive, checkingHeader: checkingHeaders) }
        var end: UInt64 = 0
        for index in records.indices.sorted(by: { records[$0].localHeaderOffset < records[$1].localHeaderOffset }) {
            guard records[index].localHeaderOffset >= end else { throw Failure.damaged }
            end = UInt64(ranges[index].upperBound - archive.startIndex)
        }
        return ranges
    }

    /// The plain archive made from `archive`, whose central directory holds
    /// `records`, in memory.
    package static func decrypt(archive: Data, records: [ZipDirectoryRecord], password: Secret) throws -> Data {
        var output = MemoryArchiveOutput()
        try decrypt(archive: archive, records: records, password: password, limits: .inMemory, into: &output)
        return output.data
    }

    /// Writes the plain archive made from `archive`, whose central directory
    /// holds `records`, to `output`, an entry at a time, within `limits`,
    /// asking `isCancelled` before each entry.
    private static func decrypt<Output: ArchiveOutput>(
        archive: Data, records: [ZipDirectoryRecord], password: Secret, limits: Admission, into output: inout Output,
        isCancelled: ImportCancellationCheck = { false }
    ) throws {
        let ranges = try admittedRanges(of: records, in: archive, within: limits)
        // The password bytes that opened the first encrypted entry serve the rest.
        var chosen: [UInt8]?
        var writer = PlainZipWriter()
        for (record, range) in zip(records, ranges) {
            if isCancelled() { throw ImportCancelled() }
            let stored = archive.subdata(in: range)
            guard record.isEncrypted else {
                try writer.append(PlainEntry(record: record, method: record.method, checksum: record.checksum, data: stored), to: &output)
                continue
            }
            // A folder holds nothing to decrypt (a writer may flag one anyway).
            guard !record.isFolder else {
                try writer.append(PlainEntry(record: record, method: 0, checksum: 0, data: Data()), to: &output)
                continue
            }
            // Strong encryption and a masked directory are not read.
            guard record.flags & 0x0040 == 0, record.flags & 0x2000 == 0 else { throw Failure.unsupported }
            let isAES = record.method == 99
            let scheme: PasswordEncoding.Scheme = isAES ? .utf8 : .zipCrypto
            let candidates = chosen.map { [$0] } ?? PasswordEncoding.candidates(for: password, scheme: scheme)
            var opened: PlainEntry?
            for candidate in candidates {
                if let entry = try open(record, stored: stored, password: candidate) {
                    opened = entry
                    chosen = candidate
                    break
                }
            }
            guard let opened else { throw Failure.wrongPassword }
            try writer.append(opened, to: &output)
        }
        try writer.finish(into: &output)
    }

    // MARK: One Entry

    /// An entry as the plain archive holds it.
    package struct PlainEntry {
        /// The central directory's record of the entry, as it was.
        package var record: ZipDirectoryRecord
        /// The compression method of `data`.
        package var method: UInt16
        /// The CRC-32 of the entry's plain bytes.
        package var checksum: UInt32
        /// The entry's compressed (or stored) bytes.
        package var data: Data

        /// Lets the OpenDocument reader supply a decrypted part from the parsers module.
        package init(record: ZipDirectoryRecord, method: UInt16, checksum: UInt32, data: Data) {
            self.record = record
            self.method = method
            self.checksum = checksum
            self.data = data
        }
    }

    /// The bytes `record` holds in `archive`: after its local header, name, and extra field.
    private static func storedRange(of record: ZipDirectoryRecord, in archive: Data, checkingHeader: Bool = false) throws -> Range<Int> {
        let start = Int(clamping: record.localHeaderOffset)
        guard record.compressedSize <= UInt64(archive.count), start >= 0, start <= archive.count - 30 else { throw Failure.damaged }
        let header = [UInt8](archive[(archive.startIndex + start)..<(archive.startIndex + start + 30)])
        guard header.littleEndianWord32(at: 0) == 0x0403_4B50 else { throw Failure.damaged }
        let nameStart = archive.startIndex + start + 30
        let nameEnd = nameStart + Int(header.littleEndianWord16(at: 26))
        let dataStart = nameEnd + Int(header.littleEndianWord16(at: 28))
        // A ZIP64 size may be anything up to UInt64.max. Bound it before
        // conversion above and before adding it to the offset here.
        guard dataStart <= archive.endIndex, Int(record.compressedSize) <= archive.endIndex - dataStart else { throw Failure.damaged }
        if checkingHeader {
            // Rewriting an OpenDocument would otherwise silently choose
            // one of two names for a part the manifest refers to by name.
            let name = ZipCentralDirectory.name(
                from: archive.subdata(in: nameStart..<nameEnd), isMarkedUTF8: record.flags & ZipDirectoryRecord.utf8Bit != 0,
                extra: archive.subdata(in: nameEnd..<dataStart)
            )
            guard header.littleEndianWord16(at: 6) == record.flags, header.littleEndianWord16(at: 8) == record.method,
                  !name.isEmpty, name == record.name else { throw Failure.damaged }
        }
        return dataStart..<(dataStart + Int(record.compressedSize))
    }

    /// `record` opened with `password`, or nil when the password does not fit.
    private static func open(_ record: ZipDirectoryRecord, stored: Data, password: [UInt8]) throws -> PlainEntry? {
        if record.method == 99 { return try openAES(record, stored: stored, password: password) }
        return try openZipCrypto(record, stored: stored, password: password)
    }

    // MARK: ZipCrypto

    /// The three-key stream cipher of PKWARE's traditional encryption.
    private struct ZipCryptoKeys {
        var key0: UInt32 = 0x1234_5678
        var key1: UInt32 = 0x2345_6789
        var key2: UInt32 = 0x3456_7890

        /// The CRC-32 table the cipher updates its keys with.
        static let table: [UInt32] = (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
            return value
        }

        /// One CRC-32 step of `byte` into `crc`.
        private static func step(_ crc: UInt32, _ byte: UInt8) -> UInt32 {
            table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }

        /// Mixes the plain `byte` into the keys.
        mutating func update(_ byte: UInt8) {
            key0 = Self.step(key0, byte)
            key1 = (key1 &+ (key0 & 0xFF)) &* 134_775_813 &+ 1
            key2 = Self.step(key2, UInt8(truncatingIfNeeded: key1 >> 24))
        }

        /// Keys made from the password.
        init(password: [UInt8]) {
            password.forEach { update($0) }
        }

        /// Decrypts one byte, and mixes the plain byte in.
        mutating func decrypt(_ byte: UInt8) -> UInt8 {
            let temp = UInt16(truncatingIfNeeded: key2 | 2)
            let plain = byte ^ UInt8(truncatingIfNeeded: (temp &* (temp ^ 1)) >> 8)
            update(plain)
            return plain
        }
    }

    /// A ZipCrypto entry opened, or nil when the check byte or the checksum disagrees.
    private static func openZipCrypto(_ record: ZipDirectoryRecord, stored: Data, password: [UInt8]) throws -> PlainEntry? {
        guard stored.count >= 12 else { throw Failure.damaged }
        var keys = ZipCryptoKeys(password: password)
        // The 12-byte header alone first: its last byte is a check, the
        // checksum's high byte, or the time's when a data descriptor holds
        // the checksum. It turns away nearly every wrong password before the
        // whole entry, which may be large, is decrypted (FU10).
        let header = stored.prefix(12).map { keys.decrypt($0) }
        let expected = record.flags & 0x0008 != 0 ? UInt8(record.modTime >> 8) : UInt8(record.checksum >> 24)
        guard header[11] == expected else { return nil }
        var body = Data(count: stored.count - 12)
        body.withUnsafeMutableBytes { (plain: UnsafeMutableRawBufferPointer) in
            for (index, byte) in stored.dropFirst(12).enumerated() { plain[index] = keys.decrypt(byte) }
        }
        // One byte in 256 passes the check by chance: the checksum settles it.
        switch checksum(of: body, method: record.method, expectedSize: record.uncompressedSize) {
        case .value(let crc) where crc != record.checksum: return nil
        case .undecodable: return nil
        case .unchecked:
            // A method that cannot be inflated here cannot be checked: the
            // one byte above would let a wrong password through (and Remove
            // Password write garbage), so it is refused.
            throw Failure.unsupported
        default: break
        }
        return PlainEntry(record: record, method: record.method, checksum: record.checksum, data: body)
    }

    // MARK: WinZip AES

    /// A WinZip AES entry opened, or nil when its password check disagrees.
    /// The layout (WinZip's AE-x specification): salt, a two-byte password
    /// verifier, the encrypted bytes, and a ten-byte HMAC-SHA1 of them. The
    /// keys come from PBKDF2-HMAC-SHA1 at 1000 rounds, and the cipher is AES
    /// in counter mode with a little-endian counter starting at 1.
    private static func openAES(_ record: ZipDirectoryRecord, stored: Data, password: [UInt8]) throws -> PlainEntry? {
        guard let field = ZipCentralDirectory.extraField(0x9901, in: record.extra), field.count >= 7 else { throw Failure.damaged }
        let vendorVersion = field.littleEndianWord16(at: 0)
        guard vendorVersion == 1 || vendorVersion == 2 else { throw Failure.unsupported }
        let strength = Int(field[4])
        guard (1...3).contains(strength) else { throw Failure.unsupported }
        let saltLength = [8, 12, 16][strength - 1]
        let keyLength = [16, 24, 32][strength - 1]
        let realMethod = field.littleEndianWord16(at: 5)
        guard stored.count >= saltLength + 2 + 10 else { throw Failure.damaged }

        let bytes = [UInt8](stored)
        let salt = Array(bytes[0..<saltLength])
        let verifier = Array(bytes[saltLength..<(saltLength + 2)])
        let cipherText = Array(bytes[(saltLength + 2)..<(bytes.count - 10)])
        let authentication = Array(bytes[(bytes.count - 10)...])

        // Two keys and the two verifier bytes, in one derivation.
        var derived = try derivedKey(password, salt: salt, rounds: 1000, length: 2 * keyLength + 2)
        let encryptionKey = Array(derived[0..<keyLength])
        let authenticationKey = Array(derived[keyLength..<(2 * keyLength)])
        guard Array(derived[(2 * keyLength)...]) == verifier else { return nil }
        derived.removeAll()

        // The HMAC of the encrypted bytes, first ten bytes.
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: cipherText, using: SymmetricKey(data: authenticationKey))
        // The password's check passed, so a failed authentication is damage to
        // the entry, not a wrong password.
        guard Array(mac.prefix(10)) == authentication else { throw Failure.damaged }

        let plain = try counterModeLittleEndian(cipherText, key: encryptionKey)
        let body = Data(plain)
        // AE-2 stores a checksum of zero, so it is made here for the plain archive.
        switch checksum(of: body, method: realMethod, expectedSize: record.uncompressedSize) {
        case .value(let computed):
            // The HMAC vouched for the bytes, so a checksum that disagrees is damage.
            if vendorVersion == 1, computed != record.checksum { throw Failure.damaged }
            return PlainEntry(record: record, method: realMethod, checksum: computed, data: body)
        case .undecodable:
            throw Failure.damaged
        case .unchecked:
            // A method this reader cannot inflate: keep what the record says.
            return PlainEntry(record: record, method: realMethod, checksum: record.checksum, data: body)
        }
    }

    /// `input` run through AES in counter mode with WinZip's little-endian
    /// counter (starting at 1). CommonCrypto's counter mode is big-endian
    /// only, so the key stream is made by encrypting the counter blocks in
    /// ECB mode, a chunk at a time, and XORed in.
    private static func counterModeLittleEndian(_ input: [UInt8], key: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: input.count)
        var counter: UInt64 = 1
        let blocksPerChunk = 4096
        var offset = 0
        while offset < input.count {
            let chunkLength = min(blocksPerChunk * 16, input.count - offset)
            let blocks = (chunkLength + 15) / 16
            // Counter blocks: the counter as 16 little-endian bytes.
            var counters = [UInt8](repeating: 0, count: blocks * 16)
            for block in 0..<blocks {
                var value = counter
                for byte in 0..<8 {
                    counters[block * 16 + byte] = UInt8(truncatingIfNeeded: value)
                    value >>= 8
                }
                counter += 1
            }
            var keyStream = [UInt8](repeating: 0, count: counters.count + kCCBlockSizeAES128)
            var produced = 0
            let status = CCCrypt(
                CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                key, key.count, nil, counters, counters.count, &keyStream, keyStream.count, &produced
            )
            guard status == kCCSuccess, produced >= chunkLength else { throw Failure.damaged }
            for index in 0..<chunkLength { output[offset + index] = input[offset + index] ^ keyStream[index] }
            offset += chunkLength
        }
        return output
    }

    // MARK: Checksums

    /// What the plain bytes of an entry came to.
    private enum PlainChecksum: Equatable {
        /// The CRC-32 of the plain bytes.
        case value(CRC32)
        /// The bytes do not inflate (or inflate past the size recorded), as
        /// bytes decrypted with the wrong key do not.
        case undecodable
        /// A compression method this reader does not inflate.
        case unchecked
    }

    /// Before rewriting a document, verify even the plain parts, including
    /// those its reader never opens. They must inflate to the exact size.
    package static func checkedChecksum(of body: Data, method: UInt16, size: UInt64) throws -> UInt32 {
        guard case .value(let crc) = checksum(of: body, method: method, expectedSize: size, exact: true) else {
            throw Failure.damaged
        }
        return crc
    }

    /// The CRC-32 of `body` once it is plain: of the bytes themselves for a
    /// stored entry, of the inflated bytes for a deflated one (held to
    /// `expectedSize`, so a lying entry cannot swell).
    private static func checksum(of body: Data, method: UInt16, expectedSize: UInt64, exact: Bool = false) -> PlainChecksum {
        switch method {
        case 0:
            if exact && body.count != expectedSize { return .undecodable }
            return .value(body.crc32(checksum: 0))
        case 8:
            if exact && body.isEmpty { return .undecodable }
            var produced: UInt64 = 0
            do {
                let crc = try Data.decompress(
                    size: Int64(body.count), bufferSize: 65_536, skipCRC32: false,
                    provider: { position, size in
                        body.subdata(in: Int(position)..<min(Int(position) + size, body.count))
                    },
                    consumer: { chunk in
                        produced += UInt64(chunk.count)
                        guard produced <= expectedSize else { throw Failure.damaged }
                    }
                )
                if exact && produced != expectedSize { return .undecodable }
                return .value(crc)
            } catch {
                return .undecodable
            }
        default:
            return .unchecked
        }
    }
}

// MARK: - Writing the Plain Archive

/// Writes a ZIP archive from entries whose compressed bytes are already
/// made, with no compression of its own, no ZIP64, and no extra fields: an
/// entry at a time to an `ArchiveOutput`, keeping only the central
/// directory, which `finish(into:)` writes at the end.
package struct PlainZipWriter {
    /// The central directory of the entries written so far.
    private var central = Data()
    /// How many entries have been written.
    private var entryCount = 0

    /// Writes `entry` to `output`, after the entries before it.
    /// - Throws: `ZipDecryptor.Failure.unsupported` for a size past 4 GB or
    ///   more entries than 16 bits count; the output's own error.
    package mutating func append<Output: ArchiveOutput>(_ entry: ZipDecryptor.PlainEntry, to output: inout Output) throws {
        let record = entry.record
        let name = Array(record.name.utf8)
        // Nothing may pass 4 GB, headers included, or fill more than 16 bits.
        guard name.count <= ZipDecryptor.longestName, record.uncompressedSize < 0xFFFF_FFFF, entryCount < 0xFFFF,
              output.count + Int64(central.count) + Int64(entry.data.count) + Int64(2 * name.count) + 120 < 0xFFFF_FFFF else {
            throw ZipDecryptor.Failure.unsupported
        }
        // Encryption's flags and the data descriptor go; UTF-8 names stay marked.
        let flags: UInt16 = record.flags & ~0x2049 | 0x0800
        let offset = UInt32(output.count)
        var header = Data()
        header.appendLE(UInt32(0x0403_4B50))
        header.appendLE(UInt16(20))
        header.appendLE(flags)
        header.appendLE(entry.method)
        header.appendLE(record.modTime)
        header.appendLE(record.modDate)
        header.appendLE(entry.checksum)
        header.appendLE(UInt32(entry.data.count))
        header.appendLE(UInt32(record.uncompressedSize))
        header.appendLE(UInt16(name.count))
        header.appendLE(UInt16(0))
        header.append(contentsOf: name)
        try output.append(header)
        try output.append(entry.data)

        central.appendLE(UInt32(0x0201_4B50))
        central.appendLE(record.versionMadeBy)
        central.appendLE(UInt16(20))
        central.appendLE(flags)
        central.appendLE(entry.method)
        central.appendLE(record.modTime)
        central.appendLE(record.modDate)
        central.appendLE(entry.checksum)
        central.appendLE(UInt32(entry.data.count))
        central.appendLE(UInt32(record.uncompressedSize))
        central.appendLE(UInt16(name.count))
        central.appendLE(UInt16(0))
        central.appendLE(UInt16(0))
        central.appendLE(UInt16(0))
        central.appendLE(UInt16(0))
        central.appendLE(record.externalAttributes)
        central.appendLE(offset)
        central.append(contentsOf: name)
        entryCount += 1
    }

    /// Writes the central directory and the record that ends the archive.
    /// - Throws: `ZipDecryptor.Failure.unsupported` past 4 GB; the output's own error.
    package func finish<Output: ArchiveOutput>(into output: inout Output) throws {
        guard output.count + Int64(central.count) + 22 < 0xFFFF_FFFF else { throw ZipDecryptor.Failure.unsupported }
        let directoryOffset = UInt32(output.count)
        var end = central
        end.appendLE(UInt32(0x0605_4B50))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(entryCount))
        end.appendLE(UInt16(entryCount))
        end.appendLE(UInt32(central.count))
        end.appendLE(directoryOffset)
        end.appendLE(UInt16(0))
        try output.append(end)
    }
}

extension Data {
    /// Appends `value` as two little-endian bytes.
    package mutating func appendLE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    /// Appends `value` as four little-endian bytes.
    package mutating func appendLE(_ value: UInt32) {
        appendLE(UInt16(truncatingIfNeeded: value))
        appendLE(UInt16(truncatingIfNeeded: value >> 16))
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension ZipDecryptor.Failure {
    package var description: String {
        switch self {
        case .wrongPassword: return "wrongPassword"  // l10n: no (log text)
        case .unsupported: return "unsupported"  // l10n: no (log text)
        case .tooLarge: return "tooLarge"  // l10n: no (log text)
        case .damaged: return "damaged"  // l10n: no (log text)
        }
    }
}
