// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): archive50.go, without its
// time and owner records, which no reader here uses. The file hash record,
// which rardecode leaves unread, follows RARLAB's public technical note.

import Foundation

/// Reads the block headers of RAR 5 archives (rardecode's `archive50`).
package struct RARHeaders5: RARHeaderReader {
    // Block types.
    private static let archiveBlock: UInt64 = 1
    private static let fileBlock: UInt64 = 2
    private static let encryptionBlock: UInt64 = 4
    private static let endBlock: UInt64 = 5

    /// The longest header (rardecode's `maxHeaderSize`, from the technical
    /// note).
    package static let maxHeaderSize = 0x20_0000
    /// The largest dictionary the format can name, 64 GB (rardecode's
    /// `maxDictSize`).
    package static let maxDictionarySize: Int64 = 0x10_0000_0000
    /// The longest salt PBKDF2 is given (rardecode's `maxPbkdf2Salt`); a
    /// record holds 16 bytes.
    private static let saltSize = 16
    /// The size of an AES block, and so of an IV.
    private static let ivSize = 16

    /// One block header (rardecode's `blockHeader50`).
    private struct Header {
        /// The block's type.
        var type: UInt64
        /// The block's flags.
        var flags: UInt64
        /// The header's own fields.
        var fields: RARBytes
        /// The extra records after them, each a type and its data.
        var extras: [(type: UInt64, data: RARBytes)]
        /// The size of the data after the header.
        var dataSize: Int64
    }

    /// The archive's keys.
    private let keys: RARKeys
    package private(set) var isSolid = false
    package let usesOldVolumeNames = false
    /// The key every header after the encryption block is encrypted with.
    private var headerKey: [UInt8]?
    /// Whether the archive has more than one volume.
    package private(set) var isMultiVolume = false
    /// Whether the check value, or a header that decrypted to a sound one,
    /// has proven the password yet.
    private var proof = RARPasswordProof()

    package var headersAreEncrypted: Bool { headerKey != nil }

    /// A reader that decrypts with `keys`.
    package init(keys: RARKeys) {
        self.keys = keys
    }

    package mutating func openVolume(_ cursor: inout RARVolumeCursor) throws -> Int? {
        // Each volume starts with its own encryption block, if any.
        headerKey = nil
        var header = try readHeader(&cursor)
        if header.type == Self.encryptionBlock {
            try readEncryptionBlock(&header.fields)
            let reader = self
            header = try provingPassword { try reader.readHeader(&cursor) }
        }
        guard header.type == Self.archiveBlock else { throw RARError.damaged(.header) }
        let flags = header.fields.uvarint()
        isMultiVolume = flags & 0x0001 != 0
        isSolid = flags & 0x0004 != 0
        // RAR 5 omits the number only on a first or sole volume.
        // Returning nil would allow either to continue another archive.
        guard flags & 0x0002 != 0 else { return 0 }
        guard isMultiVolume else { throw RARError.missingVolume }
        return Int(clamping: header.fields.uvarint())
    }

    package mutating func nextBlock(_ cursor: inout RARVolumeCursor) throws -> RARBlock {
        let reader = self
        return try provingPassword { try reader.nextCheckedBlock(&cursor) }
    }

    /// `nextBlock`, without its judgement of the password (rardecode's
    /// `nextBlock`).
    private func nextCheckedBlock(_ cursor: inout RARVolumeCursor) throws -> RARBlock {
        while true {
            var header = try readHeader(&cursor)
            switch header.type {
            case Self.fileBlock:
                return .file(try fileBlock(from: &header))
            case Self.endBlock:
                return .end(continues: header.fields.uvarint() & 0x0001 != 0 && isMultiVolume)
            default:
                // A service block (a comment, a recovery record) or an
                // unknown one: its data is passed over.
                try cursor.skip(header.dataSize)
            }
        }
    }

    /// Runs `read`, which reads encrypted headers, and counts its success as
    /// proof of the password, or judges its error by what is proven so far.
    private mutating func provingPassword<Result>(_ read: () throws -> Result) throws -> Result {
        do {
            let result = try read()
            proof.isProven = true
            return result
        } catch let error as RARError {
            throw proof.judged(error, headersAreEncrypted: headersAreEncrypted)
        }
    }

    /// Reads the archive encryption block (rardecode's
    /// `parseEncryptionBlock`) and derives the key of the headers after it.
    private mutating func readEncryptionBlock(_ fields: inout RARBytes) throws {
        guard keys.hasPassword else { throw RARError.passwordRequired }
        guard fields.uvarint() == 0 else { throw RARError.unsupported(.encryption) }
        let flags = fields.uvarint()
        var record = RARBytes(fields.rest, shortError: .damaged(.encryptionRecord))
        let exponent = Int(try record.byte())
        let salt = Array(try record.bytes(Self.saltSize))
        if flags & 0x0001 != 0, let check = RARKeys.usablePasswordCheck(try record.bytes(RARKeys.checkValueSize)) {
            try keys.checkRAR5Password(against: check, salt: salt, exponent: exponent)
            proof.isProven = true
        }
        headerKey = try keys.rar5Key(.cipher, salt: salt, exponent: exponent)
    }

    /// Reads one block header (rardecode's `readBlockHeader`): a CRC32, the
    /// header's size, its type and flags, the sizes of its extra records and
    /// of its data, its own fields, and its extra records.
    private func readHeader(_ cursor: inout RARVolumeCursor) throws -> Header {
        var source = RARHeaderSource()
        if let headerKey {
            // Each encrypted header has an IV of its own before it.
            source = RARHeaderSource(key: headerKey, iv: try cursor.read(Self.ivSize))
        }
        // The checksum, and the three bytes the size's number can take.
        let start = try source.read(7, from: &cursor)
        var sizeField = RARBytes(start.dropFirst(4))
        let size = sizeField.uvarint()
        guard size <= UInt64(Self.maxHeaderSize) else { throw RARError.tooLarge(.header) }
        // What the checksum covers: the size's own bytes and the header.
        let sizeLength = 3 - sizeField.count
        let coveredCount = sizeLength + Int(size)
        guard coveredCount >= 4 else { throw RARError.damaged(.header) }
        let rest = try source.read(coveredCount - 3, from: &cursor)
        let covered = start[4...] + rest
        guard ArchiveCRC32.checksum(covered) == UInt32(truncatingIfNeeded: RARBytes.littleEndian(start.prefix(4))) else {
            throw RARError.damaged(.headerChecksum)
        }

        var fields = RARBytes(covered.dropFirst(sizeLength))
        let type = fields.uvarint()
        let flags = fields.uvarint()
        let extraSize = try flags & 0x0001 != 0 ? fields.uvarintSize() : 0
        let dataSize = flags & 0x0002 != 0 ? fields.uvarint() : 0
        guard extraSize <= fields.count, let dataSize = Int64(exactly: dataSize) else {
            throw RARError.damaged(.header)
        }
        var extraArea = RARBytes(fields.rest.suffix(extraSize))
        fields = RARBytes(fields.rest.dropLast(extraSize), shortError: .damaged(.fileHeader))
        var extras: [(type: UInt64, data: RARBytes)] = []
        // A record longer than what is left ends the records, and is not
        // damage: WinRAR up to 5.21 wrote a service header's last record one
        // byte short, which leaves a byte that reads as such a record.
        while extraArea.count > 0, let size = try? extraArea.uvarintSize(), let bytes = try? extraArea.bytes(size) {
            var record = RARBytes(bytes, shortError: .damaged(.fileHeader))
            extras.append((record.uvarint(), record))
        }
        return Header(type: type, flags: flags, fields: fields, extras: extras, dataSize: dataSize)
    }

    /// Reads a file header's fields (rardecode's `parseFileHeader`).
    private func fileBlock(from header: inout Header) throws -> RARFileBlock {
        let isFirst = header.flags & 0x0008 == 0
        var member = RARMember(name: "")
        let fileFlags = header.fields.uvarint()
        member.isDirectory = fileFlags & 0x0001 != 0
        let unpackedSize = header.fields.uvarint()
        // Flag 0x0008 says the size was not known when the header was written.
        member.unpackedSize = fileFlags & 0x0008 != 0 ? nil : Int64(exactly: unpackedSize)
        _ = header.fields.uvarint() // The host system's attributes.
        if fileFlags & 0x0002 != 0 { _ = try header.fields.uint32() } // The modification time.
        if fileFlags & 0x0004 != 0 { member.checksum = .crc32(try header.fields.uint32()) }

        let compression = header.fields.uvarint()
        member.isSolid = compression & 0x0040 != 0
        // Bits 7 to 9 are the method, 0 for a stored member.
        if isFirst, compression & 0x0380 != 0 {
            // Bits 10 to 14 size the dictionary: 128 KB shifted left.
            var dictionary: Int64 = 0x20000 << Int64((compression & 0x7C00) >> 10)
            switch compression & 0x3F {
            case 0:
                member.compression = .packed(.v50)
            case 1:
                // RAR 7: bit 20 marks a member RAR 5 can still unpack, and
                // bits 15 to 19 add 32nds of the size to the dictionary.
                member.compression = .packed(compression & 0x10_0000 != 0 ? .v50 : .v70)
                dictionary += dictionary / 32 * Int64((compression & 0xF_8000) >> 15)
            default:
                member.compression = .unknown(Int(compression & 0x3F))
            }
            member.dictionarySize = dictionary
        }
        _ = header.fields.uvarint() // The host system.
        member.name = String(decoding: try header.fields.bytes(try header.fields.uvarintSize()), as: UTF8.self)

        for (type, var data) in header.extras {
            switch type {
            case 1:
                Self.readEncryptionRecord(&data, into: &member)
            case 2:
                // The file hash record: type 0 is a 32-byte BLAKE2sp digest.
                if data.uvarint() == 0, let digest = try? data.bytes(32) { member.checksum = .blake2sp(Array(digest)) }
            case 5:
                // A link, or a copy of another member: never followed.
                member.isLink = true
            default:
                break
            }
        }
        return RARFileBlock(member: member, isFirst: isFirst, isLast: header.flags & 0x0010 == 0, dataSize: header.dataSize)
    }

    /// Reads a file encryption record (rardecode's
    /// `parseFileEncryptionRecord`) into `member`. A record this reader
    /// cannot use refuses the member, not the archive.
    private static func readEncryptionRecord(_ record: inout RARBytes, into member: inout RARMember) {
        guard record.uvarint() == 0 else {
            member.refusal = .unsupported(.encryption)
            return
        }
        let flags = record.uvarint()
        // The check value is there only with flag 0x0001.
        guard let exponent = try? record.byte(),
              let salt = try? record.bytes(saltSize),
              let iv = try? record.bytes(ivSize),
              let check = try? record.bytes(flags & 0x0001 != 0 ? RARKeys.checkValueSize : 0) else {
            member.refusal = .damaged(.encryptionRecord)
            return
        }
        member.encryption = .rar5(
            salt: Array(salt), exponent: Int(exponent), iv: Array(iv),
            check: RARKeys.usablePasswordCheck(check), masksChecksum: flags & 0x0002 != 0)
    }
}
