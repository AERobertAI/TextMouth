// RAR reading (FMT58). CRC32 is zlib's. BLAKE2sp, which rardecode does not
// check, is written from the BLAKE2 specification (RFC 7693, and the BLAKE2
// paper's section on BLAKE2sp; both public, the reference code CC0), and
// tested against vectors made with another implementation.

import Foundation
import zlib

/// The record an archive keeps of a member's unpacked bytes.
package enum RARChecksum: Equatable {
    /// No record: nothing can be checked.
    case none
    /// A CRC32 (RAR 1.5 to 4, and RAR 5 by default).
    case crc32(UInt32)
    /// A 32-byte BLAKE2sp digest (RAR 5 with the BLAKE2 option).
    case blake2sp([UInt8])
}

/// A CRC32 taken over bytes as they arrive.
package struct ArchiveCRC32 {
    /// The checksum of the bytes so far.
    package private(set) var value: UInt32 = 0

    /// Adds `bytes`. zlib counts lengths in 32 bits, so a longer run goes in
    /// pieces.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            let piece = rest.prefix(1 << 30)
            value = piece.withUnsafeBytes { buffer in
                UInt32(truncatingIfNeeded: crc32(uLong(value), buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count)))
            }
            rest = rest.dropFirst(piece.count)
        }
    }

    /// The CRC32 of `bytes`.
    package static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var crc = ArchiveCRC32()
        crc.update(bytes)
        return crc.value
    }
}

/// A member's checksum, of whichever kind its record is, taken over its
/// unpacked bytes as they arrive and compared at the end.
package struct RARChecksumCheck {
    /// The record to match.
    private let expected: RARChecksum
    /// With RAR 5's MAC flag, the key the record was masked with.
    private let maskKey: [UInt8]?
    /// The running CRC32, for a CRC32 record.
    private var crc = ArchiveCRC32()
    /// The running BLAKE2sp, for a BLAKE2sp record.
    private var blake: RARBlake2sp?

    /// A check against `expected`, masked with `maskKey` when given.
    package init(expected: RARChecksum, maskKey: [UInt8]? = nil) {
        self.expected = expected
        self.maskKey = maskKey
        if case .blake2sp = expected { blake = RARBlake2sp() }
    }

    /// The CRC32 of the bytes so far, whatever the record's kind.
    package var crc32: UInt32 { crc.value }

    /// Adds `bytes`.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        crc.update(bytes)
        blake?.update(bytes)
    }

    /// Whether the bytes match the record; true when there is none.
    package mutating func matches() -> Bool {
        let plain: [UInt8]
        let recorded: [UInt8]
        switch expected {
        case .none:
            return true
        case .crc32(let value):
            // Both as the four little-endian bytes the MAC is taken over.
            plain = (0..<4).map { UInt8(truncatingIfNeeded: crc.value >> (8 * $0)) }
            recorded = (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
        case .blake2sp(let digest):
            plain = blake?.finalize() ?? []
            recorded = digest
        }
        return recorded == (maskKey.map { RARCrypto.maskedChecksum(plain, key: $0) } ?? plain)
    }
}

// MARK: - BLAKE2 Shared Schedule

/// Constants shared by BLAKE2s (RAR5) and BLAKE2b (Argon2id).
package enum Blake2 {
    /// Which message word each step of each round takes (RFC 7693, §2.7).
    package static let sigmaRows: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]
}

// MARK: - BLAKE2s

/// One BLAKE2s hash (RFC 7693) with the tree parameters BLAKE2sp sets.
private struct Blake2s {
    /// The initialization vector: SHA-256's.
    private static let iv: [UInt32] = [
        0x6A09_E667, 0xBB67_AE85, 0x3C6E_F372, 0xA54F_F53A, 0x510E_527F, 0x9B05_688C, 0x1F83_D9AB, 0x5BE0_CD19
    ]
    /// Ten rounds of sixteen as one flat table.
    private static let sigma: [Int] = Array(Blake2.sigmaRows.joined())
    /// The block size in bytes.
    static let blockSize = 64
    /// The digest size in bytes.
    static let digestSize = 32

    /// The chaining value.
    private var state: [UInt32]
    /// How many bytes have been compressed.
    private var byteCount: UInt64 = 0
    /// The bytes waiting for a block: the last block is kept back until
    /// `finalize`, which marks it.
    private var buffer: [UInt8] = []
    /// The message words and the working state of `compress`, kept so that
    /// no block allocates.
    private var message = [UInt32](repeating: 0, count: 16)
    private var work = [UInt32](repeating: 0, count: 16)
    /// Whether this node is the last of its layer of the tree.
    private let isLastNode: Bool

    /// A node of BLAKE2sp's tree: leaf `nodeOffset` at depth 0, or the root
    /// at depth 1. Fan-out 8, tree depth 2, and 32-byte inner digests.
    init(nodeOffset: UInt32, nodeDepth: UInt32, isLastNode: Bool) {
        self.isLastNode = isLastNode
        buffer.reserveCapacity(Self.blockSize)
        state = Self.iv
        // The parameter block's words (RFC 7693, 2.5, and the tree fields).
        state[0] ^= UInt32(Self.digestSize) | 8 << 16 | 2 << 24
        state[2] ^= nodeOffset
        state[3] ^= nodeDepth << 16 | UInt32(Self.digestSize) << 24
    }

    /// Adds `bytes`, a block's worth at a time.
    mutating func update(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            // A full block is compressed only once more bytes follow it.
            if buffer.count == Self.blockSize { compress(isLastBlock: false) }
            let piece = rest.prefix(Self.blockSize - buffer.count)
            buffer.append(contentsOf: piece)
            rest = rest.dropFirst(piece.count)
        }
    }

    /// The digest. The hash is not used again.
    mutating func finalize() -> [UInt8] {
        compress(isLastBlock: true)
        return state.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
    }

    /// Compresses the buffered block, padded with zeros, into the state.
    private mutating func compress(isLastBlock: Bool) {
        byteCount &+= UInt64(buffer.count)
        for index in 0..<16 { message[index] = 0 }
        for (index, byte) in buffer.enumerated() {
            message[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        buffer.removeAll(keepingCapacity: true)

        for index in 0..<8 {
            work[index] = state[index]
            work[index + 8] = Self.iv[index]
        }
        work[12] ^= UInt32(truncatingIfNeeded: byteCount)
        work[13] ^= UInt32(truncatingIfNeeded: byteCount >> 32)
        if isLastBlock {
            work[14] = ~work[14]
            if isLastNode { work[15] = ~work[15] }
        }
        for round in stride(from: 0, to: Self.sigma.count, by: 16) {
            /// The message word the round's step `step` takes.
            func word(_ step: Int) -> UInt32 { message[Self.sigma[round + step]] }
            Self.mix(&work, 0, 4, 8, 12, word(0), word(1))
            Self.mix(&work, 1, 5, 9, 13, word(2), word(3))
            Self.mix(&work, 2, 6, 10, 14, word(4), word(5))
            Self.mix(&work, 3, 7, 11, 15, word(6), word(7))
            Self.mix(&work, 0, 5, 10, 15, word(8), word(9))
            Self.mix(&work, 1, 6, 11, 12, word(10), word(11))
            Self.mix(&work, 2, 7, 8, 13, word(12), word(13))
            Self.mix(&work, 3, 4, 9, 14, word(14), word(15))
        }
        for index in 0..<8 {
            state[index] ^= work[index] ^ work[index + 8]
        }
    }

    /// The mixing function G over four words of `work` and two message words.
    private static func mix(_ work: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
        work[a] = work[a] &+ work[b] &+ x
        work[d] = rotated(work[d] ^ work[a], by: 16)
        work[c] = work[c] &+ work[d]
        work[b] = rotated(work[b] ^ work[c], by: 12)
        work[a] = work[a] &+ work[b] &+ y
        work[d] = rotated(work[d] ^ work[a], by: 8)
        work[c] = work[c] &+ work[d]
        work[b] = rotated(work[b] ^ work[c], by: 7)
    }

    /// `word` rotated right by `count` bits.
    private static func rotated(_ word: UInt32, by count: UInt32) -> UInt32 {
        word >> count | word << (32 - count)
    }
}

// MARK: - BLAKE2sp

/// BLAKE2sp: eight BLAKE2s leaves that take the input's 64-byte blocks in
/// turn, and a root that hashes their eight digests.
package struct RARBlake2sp {
    /// How many leaves the tree has.
    private static let leafCount = 8

    /// The leaves, the last one marked as its layer's last node.
    private var leaves: [Blake2s] = (0..<8).map { Blake2s(nodeOffset: UInt32($0), nodeDepth: 0, isLastNode: $0 == 7) }
    /// How many bytes have been added, which says whose turn a byte is.
    private var byteCount = 0

    /// A hash of no bytes yet.
    package init() {}

    /// Adds `bytes`.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            // Up to the end of the current 64-byte block, to its leaf.
            let leaf = byteCount / Blake2s.blockSize % Self.leafCount
            let piece = rest.prefix(Blake2s.blockSize - byteCount % Blake2s.blockSize)
            leaves[leaf].update(piece)
            byteCount += piece.count
            rest = rest.dropFirst(piece.count)
        }
    }

    /// The 32-byte digest. The hash is not used again.
    package mutating func finalize() -> [UInt8] {
        var root = Blake2s(nodeOffset: 0, nodeDepth: 1, isLastNode: true)
        for index in leaves.indices {
            root.update(leaves[index].finalize()[...])
        }
        return root.finalize()
    }

    /// The BLAKE2sp digest of `bytes`.
    package static func digest(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        var hash = RARBlake2sp()
        hash.update(bytes)
        return hash.finalize()
    }
}
