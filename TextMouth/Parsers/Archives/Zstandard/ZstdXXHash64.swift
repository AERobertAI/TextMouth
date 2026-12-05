// Zstandard reading, phase 1: the content checksum, XXH64 with seed 0.
// Written for TextMouth from the xxHash specification (Yann Collet,
// doc/xxhash_spec.md of xxHash 0.8.3, BSD 2-clause), "XXH64 Algorithm
// Description", steps 1 to 7.
//
// Lanes are read with loadUnaligned, at offsets the loops keep 8 (or 4)
// bytes or more before the buffer's end.

/// XXH64 with seed 0 of bytes given in pieces: a frame's content checksum is
/// its low 32 bits (RFC 8878 3.1.1).
package struct ZstdXXHash64 {
    private static let prime1: UInt64 = 0x9E37_79B1_85EB_CA87
    private static let prime2: UInt64 = 0xC2B2_AE3D_27D4_EB4F
    private static let prime3: UInt64 = 0x1656_67B1_9E37_79F9
    private static let prime4: UInt64 = 0x85EB_CA77_C2B2_AE63
    private static let prime5: UInt64 = 0x27D4_EB2F_1656_67C5

    /// The four accumulators of the stripes so far, from their seed-0 start
    /// (step 1).
    private var accumulators: (UInt64, UInt64, UInt64, UInt64) = (
        ZstdXXHash64.prime1 &+ ZstdXXHash64.prime2, ZstdXXHash64.prime2, 0, 0 &- ZstdXXHash64.prime1
    )
    /// The bytes after the last whole stripe: fewer than 32.
    private var pending: [UInt8] = []
    /// How many bytes have been hashed.
    private var length: UInt64 = 0

    /// Hashes `bytes` after those before: whole 32-byte stripes now, and what
    /// is left when the next piece or `digest` completes it.
    package mutating func update(_ bytes: UnsafeRawBufferPointer) {
        length &+= UInt64(bytes.count)
        var index = 0
        if !pending.isEmpty {
            index = min(32 - pending.count, bytes.count)
            pending.append(contentsOf: bytes[..<index])
            guard pending.count == 32 else { return }
            let stripe = pending
            pending = []
            stripe.withUnsafeBytes { Self.mix(&accumulators, $0, at: 0) }
        }
        while bytes.count - index >= 32 {
            Self.mix(&accumulators, bytes, at: index)
            index += 32
        }
        pending.append(contentsOf: bytes[index...])
    }

    /// The hash of every byte given so far (steps 3 to 7).
    package func digest() -> UInt64 {
        var hash: UInt64
        if length >= 32 {
            let (first, second, third, fourth) = accumulators
            hash = Self.rotate(first, 1) &+ Self.rotate(second, 7) &+ Self.rotate(third, 12) &+ Self.rotate(fourth, 18)
            for accumulator in [first, second, third, fourth] {
                hash = (hash ^ Self.round(0, accumulator)) &* Self.prime1 &+ Self.prime4
            }
        } else {
            hash = Self.prime5
        }
        hash &+= length
        pending.withUnsafeBytes { tail in
            var index = 0
            while tail.count - index >= 8 {
                hash = Self.rotate(hash ^ Self.round(0, Self.lane(tail, at: index)), 27) &* Self.prime1 &+ Self.prime4
                index += 8
            }
            if tail.count - index >= 4 {
                let word = UInt64(UInt32(littleEndian: tail.loadUnaligned(fromByteOffset: index, as: UInt32.self)))
                hash = Self.rotate(hash ^ (word &* Self.prime1), 23) &* Self.prime2 &+ Self.prime3
                index += 4
            }
            while index < tail.count {
                hash = Self.rotate(hash ^ (UInt64(tail[index]) &* Self.prime5), 11) &* Self.prime1
                index += 1
            }
        }
        // The final mix: every input bit reaches every output bit.
        hash ^= hash >> 33
        hash &*= Self.prime2
        hash ^= hash >> 29
        hash &*= Self.prime3
        hash ^= hash >> 32
        return hash
    }

    /// Mixes the stripe of 32 bytes at `offset` of `bytes` into the
    /// accumulators, a lane of 8 bytes to each (step 2).
    private static func mix(_ accumulators: inout (UInt64, UInt64, UInt64, UInt64), _ bytes: UnsafeRawBufferPointer, at offset: Int) {
        accumulators.0 = round(accumulators.0, lane(bytes, at: offset))
        accumulators.1 = round(accumulators.1, lane(bytes, at: offset + 8))
        accumulators.2 = round(accumulators.2, lane(bytes, at: offset + 16))
        accumulators.3 = round(accumulators.3, lane(bytes, at: offset + 24))
    }

    /// One lane's round: the lane, scaled, added to the accumulator, which
    /// is rotated and scaled.
    private static func round(_ accumulator: UInt64, _ lane: UInt64) -> UInt64 {
        rotate(accumulator &+ lane &* prime2, 31) &* prime1
    }

    /// The little-endian 8 bytes at `offset` of `bytes`.
    private static func lane(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> UInt64 {
        UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
    }

    /// `value` rotated left by `count` bits (1 to 63).
    private static func rotate(_ value: UInt64, _ count: UInt64) -> UInt64 {
        value << count | value >> (64 - count)
    }
}
