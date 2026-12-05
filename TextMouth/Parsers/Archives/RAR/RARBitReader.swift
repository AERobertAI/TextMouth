// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): bit_reader.go's
// `rarBitReader` and `rar5BitReader`, as one reader.

import Foundation

/// Reads bits, most significant first, from one member's packed bytes.
///
/// Every RAR decoder reads through this one reader. It has two modes, which
/// differ only in where the input ends:
/// - with no bit limit (RAR 1.5 to 4, rardecode's `rarBitReader`), the input
///   ends with the bytes, and reading past them throws `RARError.endOfInput`;
/// - with a bit limit (RAR 5, rardecode's `rar5BitReader`), a block ends when
///   the limit is used up (`endOfInput`), and bytes that run out before the
///   limit are a truncated member (`RARError.truncated`).
///
/// The bytes come whole (`init(_:)`), or a piece at a time from a
/// `RARPackedInput` (`init(input:)`), so that a large member's packed data
/// is never held whole.
///
/// No call traps, whatever the bytes or the arguments.
package struct RARBitReader {
    /// The most bits one `readBits` call returns: the cache is 64 bits wide
    /// and may hold 7 bits left over from an earlier read.
    package static let maxBitsPerRead = 56

    /// The packed bytes in hand: all of them, or the input's latest piece.
    private var bytes: [UInt8]
    /// The index in `bytes` of the next byte to load into the cache.
    private var position = 0
    /// Where the pieces after `bytes` come from; nil when `bytes` is all.
    private let input: RARPackedInput?
    /// The bits loaded and not yet read are the low `cachedBits` of `cache`.
    private var cache: UInt64 = 0
    /// How many bits of `cache` are unread.
    private var cachedBits = 0
    /// Whether a bit limit is in force (RAR 5's blocks).
    private var isLimited = false
    /// With a limit in force, the bits that may still be loaded from `bytes`.
    private var bitsLeft = 0

    /// A reader at the start of `bytes`, with no bit limit.
    package init(_ bytes: [UInt8]) {
        self.bytes = bytes
        input = nil
    }

    /// A reader at the start of the bytes `input` gives, with no bit limit.
    package init(input: RARPackedInput) {
        bytes = []
        self.input = input
    }

    /// The bytes not yet loaded into the cache.
    package var unloadedByteCount: Int { bytes.count - position + Int(clamping: input?.remaining ?? 0) }

    /// Whether a byte is in hand at `position`, taking the input's next
    /// piece once the ones in hand are used up; false at the input's end.
    private mutating func hasByte() throws -> Bool {
        if position < bytes.count { return true }
        guard let piece = try input?.next() else { return false }
        bytes = piece
        position = 0
        return true
    }

    /// Starts a block of `bitCount` bits (rardecode's `setLimit`): bits left
    /// in the cache are dropped, and reads end with `endOfInput` once the
    /// block's bits are used. A count below zero is an empty block.
    package mutating func setBitLimit(_ bitCount: Int) {
        isLimited = true
        bitsLeft = max(bitCount, 0)
        cachedBits = 0
    }

    /// The next `count` bits as an integer, the first bit read being the most
    /// significant (rardecode's `readBits`). `count` is 0 to `maxBitsPerRead`.
    ///
    /// - Throws: `endOfInput` when the bytes, or the block's bits, run out;
    ///   `truncated` when a limit is in force and the bytes run out first;
    ///   `damaged(.compressedData)` for a count outside the range.
    package mutating func readBits(_ count: Int) throws -> Int {
        guard count >= 0, count <= Self.maxBitsPerRead else {
            throw RARError.damaged(.compressedData)
        }
        while count > cachedBits {
            if isLimited, bitsLeft == 0 { throw RARError.endOfInput }
            guard try hasByte() else {
                throw isLimited ? RARError.truncated : RARError.endOfInput
            }
            cache = cache << 8 | UInt64(bytes[position])
            position += 1
            cachedBits += 8
            guard isLimited else { continue }
            bitsLeft -= 8
            if bitsLeft < 0 {
                // The block ends inside this byte: drop the bits past its end.
                let extra = -bitsLeft
                bitsLeft = 0
                cache >>= UInt64(extra)
                cachedBits -= extra
            }
        }
        cachedBits -= count
        return Int(truncatingIfNeeded: (cache >> UInt64(cachedBits)) & ((1 << UInt64(count)) - 1))
    }

    /// Puts the last `count` bits read back, to be read again (rardecode's
    /// `unreadBits`). Only bits of the latest `readBits` call may go back.
    package mutating func unreadBits(_ count: Int) {
        // Clamped first, so no count can overflow the sum.
        let width = UInt64.bitWidth
        cachedBits = min(cachedBits + min(max(count, 0), width), width)
    }

    /// Skips to the next byte boundary (rardecode's `alignByte`).
    package mutating func alignToByte() {
        cachedBits -= cachedBits % 8
    }

    /// The next byte (rardecode's `ReadByte`). With the cache empty it comes
    /// straight from the bytes, outside any bit limit, which is how RAR 5
    /// reads the header between two blocks.
    package mutating func readByte() throws -> UInt8 {
        guard cachedBits == 0 else { return UInt8(truncatingIfNeeded: try readBits(8)) }
        guard try hasByte() else { throw RARError.endOfInput }
        defer { position += 1 }
        return bytes[position]
    }

    /// The next `count` bytes (rardecode's `Read` under `io.ReadFull`).
    /// Nothing is allocated for a count the input cannot hold.
    package mutating func readBytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= unloadedByteCount + cachedBits / 8 else {
            throw RARError.endOfInput
        }
        var result: [UInt8] = []
        result.reserveCapacity(count)
        for _ in 0..<count { result.append(try readByte()) }
        return result
    }

    /// A 32-bit number in RAR 3's variable-length form (rardecode's
    /// `readUint32`), which its filters' numbers use.
    package mutating func readRAR3UInt32() throws -> UInt32 {
        let form = try readBits(2)
        guard form == 1 else {
            // Forms 0, 2, and 3 are 4, 16, and 32 bits.
            return UInt32(truncatingIfNeeded: try readBits(4 << form))
        }
        let high = try readBits(4)
        if high == 0 {
            // A negative byte: the low 8 bits under 24 set bits.
            return 0xFFFF_FF00 | UInt32(truncatingIfNeeded: try readBits(8))
        }
        let low = try readBits(4)
        return UInt32(truncatingIfNeeded: high << 4 | low)
    }
}

// MARK: - Packed bytes a piece at a time

/// A member's packed bytes, handed out a piece at a time as a decoder reads
/// them: read from the archive's volumes and decrypted on the way, so that
/// a member is never held whole only to be decoded (FMT58). A decoder that
/// needs them whole asks for `whole()`, within the limit the archive set.
package final class RARPackedInput {
    /// The next piece, or nil once there is none.
    private let nextPiece: () throws -> [UInt8]?
    /// The most bytes `whole()` gathers.
    private let wholeLimit: Int64
    /// The bytes not yet handed out, as the member's records give them (an
    /// encrypted member's last part of an AES block is counted until the
    /// end, where it is dropped).
    package private(set) var remaining: Int64

    /// The pieces `nextPiece` gives, `count` bytes in all, of which `whole()`
    /// gathers no more than `wholeLimit`.
    package init(count: Int64, wholeLimit: Int64, nextPiece: @escaping () throws -> [UInt8]?) {
        remaining = max(0, count)
        self.wholeLimit = wholeLimit
        self.nextPiece = nextPiece
    }

    /// `bytes`, as one piece.
    package convenience init(bytes: [UInt8]) {
        var pending: [UInt8]? = bytes
        self.init(count: Int64(bytes.count), wholeLimit: .max) {
            defer { pending = nil }
            return pending
        }
    }

    /// The next piece, never empty, or nil at the end.
    package func next() throws -> [UInt8]? {
        while let piece = try nextPiece() {
            guard !piece.isEmpty else { continue }
            remaining = max(0, remaining - Int64(piece.count))
            return piece
        }
        remaining = 0
        return nil
    }

    /// Every byte not yet handed out, as one array, for a decoder that reads
    /// its member whole.
    /// - Throws: `tooLarge(.member)` when they are more than the limit, before
    ///   any is read.
    package func whole() throws -> [UInt8] {
        guard remaining <= wholeLimit else { throw RARError.tooLarge(.member) }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(Int(remaining))
        while let piece = try next() {
            guard Int64(bytes.count) + Int64(piece.count) <= wholeLimit else { throw RARError.tooLarge(.member) }
            bytes += piece
        }
        return bytes
    }
}
