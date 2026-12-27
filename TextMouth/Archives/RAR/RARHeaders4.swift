// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): archive15.go.

import Foundation

/// Reads the block headers of RAR 1.5 to 4 archives (rardecode's
/// `archive15`).
package struct RARHeaders4: RARHeaderReader {
    // Block types.
    private static let archiveBlock: UInt8 = 0x73
    private static let fileBlock: UInt8 = 0x74
    private static let commentBlock: UInt8 = 0x75
    private static let authenticityBlock: UInt8 = 0x76
    private static let oldServiceBlock: UInt8 = 0x77
    private static let signBlock: UInt8 = 0x79
    private static let serviceBlock: UInt8 = 0x7A
    private static let endBlock: UInt8 = 0x7B

    /// The flag of any block that says data follows its header.
    private static let blockHasData: UInt16 = 0x8000
    /// The size of a header's fixed start: checksum, type, flags, and size.
    private static let fixedSize = 7
    /// The size of the salt of an encrypted header or member.
    private static let saltSize = 8

    /// One block header (rardecode's `blockHeader15`).
    private struct Header {
        /// The block's type.
        var type: UInt8
        /// The block's flags.
        var flags: UInt16
        /// The low 16 bits of the CRC32 the header stores of itself.
        var checksum: UInt16
        /// The header's bytes the checksum always covers.
        var checkedStart: [UInt8]
        /// The header's bytes after its fixed start and data size.
        var data: [UInt8]
        /// The size of the data after the header.
        var dataSize: UInt64

        /// Checks the header's own checksum (rardecode's `checkCRC`), which
        /// covers less of some old block types and nothing of a few.
        func check() throws {
            var covered = data[...]
            switch type {
            case RARHeaders4.commentBlock:
                guard data.count >= 6 else { throw RARError.damaged(.header) }
                covered = data.prefix(6)
            case RARHeaders4.oldServiceBlock:
                // A Unix owner record (subtype 0x101) is not checked.
                if RARBytes.littleEndian(data.prefix(2)) == 0x101, data.count >= 2 { return }
                covered = data.dropFirst(2)
            case RARHeaders4.authenticityBlock, RARHeaders4.signBlock:
                return
            default:
                break
            }
            guard UInt16(truncatingIfNeeded: ArchiveCRC32.checksum(checkedStart + covered)) == checksum else {
                throw RARError.damaged(.headerChecksum)
            }
        }
    }

    /// The archive's keys.
    private let keys: RARKeys
    package private(set) var isSolid = false
    package private(set) var usesOldVolumeNames = false
    package private(set) var headersAreEncrypted = false
    /// Whether the archive has more than one volume.
    package private(set) var isMultiVolume = false
    /// Whether a volume has been opened.
    private var hasOpenedVolume = false
    /// Whether a member's first block has been read, in any volume.
    private var hasReadFile = false
    /// Whether a header has decrypted to a sound one yet.
    private var proof = RARPasswordProof()

    /// A reader that decrypts with `keys`.
    package init(keys: RARKeys) {
        self.keys = keys
    }

    package mutating func openVolume(_ cursor: inout RARVolumeCursor) throws -> Int? {
        // Each volume says for itself whether its headers are encrypted.
        headersAreEncrypted = false
        guard let header = try readHeader(&cursor), header.type == Self.archiveBlock else {
            throw RARError.damaged(.header)
        }
        try header.check()
        headersAreEncrypted = header.flags & 0x0080 != 0
        isMultiVolume = header.flags & 0x0001 != 0
        usesOldVolumeNames = header.flags & 0x0010 == 0
        isSolid = header.flags & 0x0008 != 0
        // RAR 3, which brought the newer volume names, marks a first volume.
        // Without its first, a later one that begins with a whole member
        // would pass for an archive, with all before that left out (B281).
        let isMarkedFirst = header.flags & 0x0100 != 0
        if hasOpenedVolume {
            // A matching name may belong to a whole archive or a different set.
            guard isMultiVolume, !isMarkedFirst else { throw RARError.missingVolume }
        } else if isMultiVolume, !usesOldVolumeNames, !isMarkedFirst {
            throw RARError.missingVolume
        }
        hasOpenedVolume = true
        if headersAreEncrypted, !keys.hasPassword { throw RARError.passwordRequired }
        return nil
    }

    package mutating func nextBlock(_ cursor: inout RARVolumeCursor) throws -> RARBlock {
        do {
            let block = try nextCheckedBlock(&cursor)
            proof.isProven = true
            return block
        } catch let error as RARError {
            throw proof.judged(error, headersAreEncrypted: headersAreEncrypted)
        }
    }

    /// `nextBlock`, without its judgement of the password (rardecode's
    /// `nextBlock`).
    private mutating func nextCheckedBlock(_ cursor: inout RARVolumeCursor) throws -> RARBlock {
        while true {
            guard var header = try readHeader(&cursor) else {
                // A single archive can omit the end block too. Its neighbour
                // is never a volume, even if its name has the next number.
                return isMultiVolume ? .endOfData : .end(continues: false)
            }
            switch header.type {
            case Self.fileBlock:
                return .file(try fileBlock(from: &header))
            case Self.serviceBlock:
                // Read as a file's, for its checksum and its full data size.
                _ = try fileBlock(from: &header)
            case Self.endBlock:
                try header.check()
                return .end(continues: header.flags & 0x0001 != 0 && isMultiVolume)
            default:
                try header.check()
            }
            guard let size = Int64(exactly: header.dataSize) else { throw RARError.damaged(.header) }
            try cursor.skip(size)
        }
    }

    /// Reads one block header (rardecode's `readBlockHeader`), or nil when
    /// the volume ends exactly where a header would start.
    private mutating func readHeader(_ cursor: inout RARVolumeCursor) throws -> Header? {
        guard cursor.remaining > 0 else { return nil }
        var source = RARHeaderSource()
        if headersAreEncrypted {
            // Each encrypted header has a salt of its own before it.
            let (key, iv) = try keys.rar3KeyAndIV(salt: try cursor.read(Self.saltSize))
            source = RARHeaderSource(key: key, iv: iv)
        }
        let start = try source.read(Self.fixedSize, from: &cursor)
        var fields = RARBytes(start[...])
        let checksum = try fields.uint16()
        let type = try fields.byte()
        let flags = try fields.uint16()
        var size = Int(try fields.uint16())
        if type == Self.archiveBlock, flags & 0x0002 != 0 {
            // An old archive comment follows inside the block: only the
            // archive header's own 13 bytes are read as its header.
            guard size >= 13 else { throw RARError.damaged(.header) }
            size = 13
        }
        guard size >= Self.fixedSize else { throw RARError.damaged(.header) }

        var data = try source.read(size - Self.fixedSize, from: &cursor)
        var checkedStart = Array(start.dropFirst(2))
        var dataSize: UInt64 = 0
        if flags & Self.blockHasData != 0 {
            guard data.count >= 4 else { throw RARError.damaged(.header) }
            dataSize = RARBytes.littleEndian(data.prefix(4))
            checkedStart += data.prefix(4)
            data.removeFirst(4)
        }
        return Header(type: type, flags: flags, checksum: checksum, checkedStart: checkedStart, data: data, dataSize: dataSize)
    }

    /// Reads a file header's fields (rardecode's `parseFileHeader`), and
    /// adds the high half of a large member's data size to `header`.
    private mutating func fileBlock(from header: inout Header) throws -> RARFileBlock {
        let flags = header.flags
        let isFirstFile = !hasReadFile
        // A service block is read as a file block too, and is no member.
        if header.type == Self.fileBlock, flags & 0x0001 == 0 { hasReadFile = true }
        var fields = RARBytes(header.data[...], shortError: .damaged(.fileHeader))
        var member = RARMember(name: "")
        member.isSolid = flags & 0x0010 != 0
        // The dictionary size's three bits, all set, mark a folder.
        let dictionaryBits = (flags & 0x00E0) >> 5
        member.isDirectory = dictionaryBits == 7
        if !member.isDirectory { member.dictionarySize = 0x10000 << Int64(dictionaryBits) }

        var unpackedSize = UInt64(try fields.uint32())
        let hostSystem = try fields.byte()
        member.checksum = .crc32(try fields.uint32())
        _ = try fields.uint32() // The modification time, which no reader here uses.
        let unpackVersion = Int(try fields.byte())
        // RAR 1.5 has no solid flag of a file's own: every member after an
        // archive's first continues the one before, when the archive is solid.
        if unpackVersion < 20 { member.isSolid = isSolid && !isFirstFile }
        let method = try fields.byte()
        let nameSize = Int(try fields.uint16())
        let attributes = try fields.uint32()
        if flags & 0x0100 != 0 {
            // Sizes past 4 GB: the high halves of both.
            header.dataSize |= UInt64(try fields.uint32()) << 32
            unpackedSize |= UInt64(try fields.uint32()) << 32
            member.unpackedSize = Int64(exactly: unpackedSize)
        } else if unpackedSize != UInt64(UInt32.max) {
            member.unpackedSize = Int64(unpackedSize)
        }
        let nameBytes = try fields.bytes(nameSize)
        member.name = flags & 0x0200 != 0 ? Self.unicodeName(nameBytes) : String(decoding: nameBytes, as: UTF8.self)
        member.name = member.name.replacingOccurrences(of: "\\", with: "/")
        if flags & 0x0800 != 0, let versionMark = member.name.lastIndex(of: ";"), versionMark > member.name.startIndex,
           Int(member.name[member.name.index(after: versionMark)...]).map({ $0 >= 0 }) == true {
            // A kept version of a file is named with ";n" after its name.
            member.name = String(member.name[..<versionMark])
        }
        // A Unix host's symbolic link is marked in its mode.
        member.isLink = hostSystem == 3 && attributes & 0xF000 == 0xA000

        var salt: [UInt8]?
        if flags & 0x0400 != 0 { salt = Array(try fields.bytes(Self.saltSize)) }
        if flags & 0x1000 != 0 { Self.skipExtendedTimes(&fields) }
        if flags & 0x0008 != 0 {
            // An old file comment follows: the checksum stops before it.
            header.data.removeLast(fields.count)
        }
        try header.check()

        let isFirst = flags & 0x0001 == 0
        guard let dataSize = Int64(exactly: header.dataSize) else { throw RARError.damaged(.fileHeader) }
        if isFirst {
            if flags & 0x0004 != 0 {
                // Without a salt the member has RAR 2's or 1.5's own cipher.
                if let salt { member.encryption = .rar3(salt: salt) } else { member.refusal = .unsupported(.encryption) }
            }
            // The method is "0" (0x30) for a stored member.
            if method != 0x30 {
                switch unpackVersion {
                case 15: member.compression = .packed(.v15)
                case 20, 26: member.compression = .packed(.v20)
                case 29: member.compression = .packed(.v29)
                default: member.compression = .unknown(unpackVersion)
                }
            }
        }
        return RARFileBlock(member: member, isFirst: isFirst, isLast: flags & 0x0002 == 0, dataSize: dataSize)
    }

    /// Passes over the extended times of a file header: a flags word, then
    /// for each of four times a DOS time (but for the first) and up to three
    /// bytes of fractions, as its four flag bits say. A record cut short is
    /// left where it ends.
    private static func skipExtendedTimes(_ fields: inout RARBytes) {
        guard let flags = try? fields.uint16() else { return }
        for index in 0..<4 {
            let bits = flags >> UInt16((3 - index) * 4)
            guard bits & 0x8 != 0 else { continue }
            let size = (index == 0 ? 0 : 4) + Int(bits & 0x3)
            guard (try? fields.bytes(size)) != nil else { return }
        }
    }

    /// A file name in RAR's compact Unicode form (rardecode's `decodeName`):
    /// the name in one byte a character, a zero, and a stream of two-bit
    /// commands that say where each UTF-16 unit comes from. Without the
    /// zero, the bytes are UTF-8.
    private static func unicodeName(_ bytes: ArraySlice<UInt8>) -> String {
        guard let zero = bytes.firstIndex(of: 0) else { return String(decoding: bytes, as: UTF8.self) }
        let plain = Array(bytes[..<zero])
        var encoded = RARBytes(bytes[(zero + 1)...])
        guard let highByte = (try? encoded.byte()).map({ UInt16($0) << 8 }) else { return "" }
        var units: [UInt16] = []
        var flags: UInt8 = 0
        var flagBits = 0
        // Any read past the encoded bytes ends the name where it stands.
        decoding: while units.count < plain.count, encoded.count > 0 {
            if flagBits == 0 {
                guard let next = try? encoded.byte(), encoded.count > 0 else { break }
                flags = next
                flagBits = 8
            }
            switch flags >> 6 {
            case 0:
                guard let low = try? encoded.byte() else { break decoding }
                units.append(UInt16(low))
            case 1:
                guard let low = try? encoded.byte() else { break decoding }
                units.append(UInt16(low) | highByte)
            case 2:
                guard let unit = try? encoded.uint16() else { break decoding }
                units.append(unit)
            default:
                // A run copied from the plain name, with or without a
                // correction added to each byte and the high byte above it.
                guard let run = try? encoded.byte() else { break decoding }
                let source = plain[units.count...].prefix(Int(run & 0x7F) + 2)
                if run & 0x80 != 0 {
                    guard let correction = try? encoded.byte() else { break decoding }
                    units += source.map { UInt16($0 &+ correction) | highByte }
                } else {
                    units += source.map { UInt16($0) }
                }
            }
            flags <<= 2
            flagBits -= 2
        }
        return String(decoding: units, as: UTF16.self)
    }
}
