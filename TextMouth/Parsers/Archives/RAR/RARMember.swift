// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): archive.go's
// `fileBlockHeader` and reader.go's `FileHeader`, as what TextMouth needs of
// them, and the part of the two header readers that is the same in both.

import Foundation

/// How a member's bytes are packed.
package enum RARCompression: Equatable {
    /// Stored as they are.
    case stored
    /// Compressed, for the decoder of this version.
    case packed(RARDecoderVersion)
    /// Compressed by a version no decoder here knows; the associated value
    /// is the version the header names.
    case unknown(Int)
}

/// How a member's data is encrypted.
package enum RAREncryption: Equatable {
    /// RAR 3 and 4: AES-128, its key and IV derived from the password and
    /// this 8-byte salt.
    case rar3(salt: [UInt8])
    /// RAR 5: AES-256 with the header's IV, its key derived from the
    /// password, the salt, and 2^`exponent` rounds; `check` is the 8 password
    /// bytes of the record's check value when it holds a usable one
    /// (`RARKeys.usablePasswordCheck`), and `masksChecksum` says the member's
    /// checksum is stored under a MAC.
    case rar5(salt: [UInt8], exponent: Int, iv: [UInt8], check: [UInt8]?, masksChecksum: Bool)
}

/// One piece of a member's packed data: where it lies in one volume.
package struct RARDataBlock: Equatable {
    /// The index of the volume.
    package let volume: Int
    /// The offset of the data in that volume.
    package let offset: Int64
    /// The data's size in bytes.
    package let size: Int64
}

/// One member of an archive: a file, a folder, or a link.
package struct RARMember: Equatable {
    /// The member's path, with "/" between its parts.
    package var name: String
    /// Whether it is a folder, which has no data.
    package var isDirectory = false
    /// Whether it is a link or a reference to another member, which this
    /// reader never follows or unpacks.
    package var isLink = false
    /// The size its header declares for its unpacked bytes; nil when the
    /// header declares none.
    package var unpackedSize: Int64?
    /// Whether it continues the compression of the member before it.
    package var isSolid = false
    /// How its bytes are packed.
    package var compression = RARCompression.stored
    /// The dictionary its compression asks for, in bytes.
    package var dictionarySize: Int64 = 0
    /// The archive's record of its unpacked bytes.
    package var checksum = RARChecksum.none
    /// How its data is encrypted; nil when it is not.
    package var encryption: RAREncryption?
    /// Why it cannot be unpacked, when its header already says so.
    package var refusal: RARError?
    /// Where its packed data lies, in order.
    package var blocks: [RARDataBlock] = []

    /// The size of its packed data: the sum of its pieces, or the largest
    /// size when a hostile archive's sum overflows.
    package var packedSize: Int64 {
        blocks.reduce(0) { total, block in
            let (sum, overflowed) = total.addingReportingOverflow(block.size)
            return overflowed ? .max : sum
        }
    }

    /// Whether it is a file with bytes to unpack.
    package var isFile: Bool { !isDirectory && !isLink }
}

// MARK: - What a header reader returns

/// One file block as a header reader found it: the member's fields as this
/// block's header gives them, and where the block stands in the member.
package struct RARFileBlock {
    /// The member, as this block's header describes it, with no data blocks.
    package var member: RARMember
    /// Whether this is the member's first block.
    package var isFirst: Bool
    /// Whether this is the member's last block.
    package var isLast: Bool
    /// The size of the packed data that follows the header.
    package var dataSize: Int64
}

/// What a header reader found next in a volume.
package enum RARBlock {
    /// A file block; the cursor stands at its data.
    case file(RARFileBlock)
    /// The volume's end block; `continues` says another volume follows.
    case end(continues: Bool)
    /// The volume's bytes ran out with no end block, as RAR 1.5 to 4 allow.
    case endOfData
}

/// Reads the block headers of one archive format (rardecode's
/// `archiveBlockReader`): RAR 1.5 to 4, or RAR 5.
package protocol RARHeaderReader {
    /// Whether the archive is solid, known once a volume is opened.
    var isSolid: Bool { get }
    /// Whether the volumes after the first are named `.r00`, `.r01`, and so
    /// on, as archives before RAR 3 name them.
    var usesOldVolumeNames: Bool { get }
    /// Whether the archive's headers are encrypted.
    var headersAreEncrypted: Bool { get }

    /// Reads the headers that start a volume, with the cursor just past the
    /// signature.
    /// - Returns: the volume's number, when its header gives one.
    mutating func openVolume(_ cursor: inout RARVolumeCursor) throws -> Int?

    /// Reads on to the next file block or the volume's end, passing over
    /// every other block and its data.
    mutating func nextBlock(_ cursor: inout RARVolumeCursor) throws -> RARBlock
}

/// What is known of the password while encrypted headers are read. RAR 3
/// and 4 hold no check of the password, and RAR 5 may hold none: until one
/// encrypted header has read soundly, a header that does not is a wrong
/// password or damage, and the format cannot say which.
package struct RARPasswordProof {
    /// Whether the password is proven: by a check value, or by a header
    /// that decrypted to a sound one.
    package var isProven = false

    /// `error` as it is thrown on: a header's damage becomes
    /// `wrongPasswordOrDamaged` while `headersAreEncrypted` and the password
    /// is unproven.
    package func judged(_ error: RARError, headersAreEncrypted: Bool) -> RARError {
        guard headersAreEncrypted, !isProven else { return error }
        switch error {
        case .damaged, .truncated, .tooLarge: return .wrongPasswordOrDamaged
        default: return error
        }
    }
}

/// Reads a header's bytes from a volume: as they are, or, for an archive
/// with encrypted headers, a whole AES block at a time, decrypted (the use
/// both readers make of rardecode's `cipherBlockReader`).
package struct RARHeaderSource {
    /// The key and the IV, for an encrypted header.
    private var cipher: (key: [UInt8], iv: [UInt8])?
    /// Decrypted bytes not yet read.
    private var decrypted: ArraySlice<UInt8> = []

    /// A source of plain bytes, or with `key` and `iv` of decrypted ones.
    package init(key: [UInt8]? = nil, iv: [UInt8] = []) {
        cipher = key.map { ($0, iv) }
    }

    /// The next `count` bytes of the header at `cursor`.
    /// - Throws: `truncated` when the volume ends first.
    package mutating func read(_ count: Int, from cursor: inout RARVolumeCursor) throws -> [UInt8] {
        guard let (key, iv) = cipher else { return try cursor.read(count) }
        if decrypted.count < count {
            let blockSize = RARCrypto.blockSize
            let missing = count - decrypted.count
            let encrypted = try cursor.read((missing + blockSize - 1) / blockSize * blockSize)
            decrypted += try RARCrypto.decryptCBC(encrypted[...], key: key, iv: iv)
            // CBC chains on the encrypted bytes: the next piece's IV.
            cipher = (key, Array(encrypted.suffix(blockSize)))
        }
        defer { decrypted = decrypted.dropFirst(count) }
        return Array(decrypted.prefix(count))
    }
}
