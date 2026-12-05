// Zstandard reading, phase 1: FSE decoding tables, the one builder that the
// literal lengths, offsets, match lengths, and Huffman weights all use.
// Written for TextMouth from RFC 8878 section 4.1 (zstd's
// doc/zstd_compression_format.md, "FSE Table Description" and "From
// normalized distribution to decoding tables", format 0.4.3), after
// FSE_decode_header and FSE_init_dtable in zstd's educational decoder
// (doc/educational_decoder/zstd_decompress.c; Meta Platforms, BSD:
// Vendor/package-licenses/zstd/LICENSE). The
// default distributions are the format's "Default Distributions".
//
// A table is at most 512 states (accuracy log 9): every description is read
// against the largest accuracy log and symbol its caller allows, and its
// probabilities must sum exactly to the table's size before it is built.

/// An FSE decoding table: for each state, the symbol it stands for, and the
/// bits to read and the base to add them to for the next state.
package struct ZstdFSETable {
    /// One state's row.
    package struct Entry {
        /// The symbol this state decodes to.
        package let symbol: UInt8
        /// How many bits the next state reads.
        package let bits: UInt8
        /// What those bits are added to, for the next state.
        package let base: UInt16
    }

    /// The log2 of the table's size: an initial state reads this many bits.
    package let accuracyLog: Int
    /// The rows, one per state; a state is always below `entries.count`.
    package let entries: [Entry]

    /// The table of RLE mode: one state that always decodes to `symbol` and
    /// reads no bits.
    package init(repeating symbol: UInt8) {
        accuracyLog = 0
        entries = [Entry(symbol: symbol, bits: 0, base: 0)]
    }

    /// The table of a normalized distribution, after FSE_init_dtable. A count
    /// of -1 ("less than 1") takes one state from the table's end; the other
    /// symbols, in order, are spread over the rest with the format's step;
    /// and each state's bits and base follow from its rank among its
    /// symbol's states.
    /// - Parameter counts: each symbol's probability, from symbol 0 on; with
    ///   -1 counting as 1, they must sum to `1 << accuracyLog`.
    /// - Throws: `damaged(.fseTable)` when they do not.
    package init(counts: [Int16], accuracyLog: Int) throws {
        let size = 1 << accuracyLog
        var symbols = [UInt8](repeating: 0, count: size)
        // Each symbol's next rank: it starts at the symbol's count, and a
        // state's width follows from it.
        var rank = [Int](repeating: 0, count: counts.count)
        var high = size
        for (symbol, count) in counts.enumerated() where count == -1 {
            guard high > 0 else { throw ZstdError.damaged(.fseTable) }
            high -= 1
            symbols[high] = UInt8(truncatingIfNeeded: symbol)
            rank[symbol] = 1
        }
        // The step is odd and the size a power of 2, so the walk visits every
        // state; those taken by -1 counts are passed over.
        let step = (size >> 1) + (size >> 3) + 3
        var position = 0
        var placed = 0
        for (symbol, count) in counts.enumerated() where count > 0 {
            placed += Int(count)
            guard placed <= high else { throw ZstdError.damaged(.fseTable) }
            rank[symbol] = Int(count)
            for _ in 0..<Int(count) {
                symbols[position] = UInt8(truncatingIfNeeded: symbol)
                repeat { position = (position + step) & (size - 1) } while position >= high
            }
        }
        guard placed == high else { throw ZstdError.damaged(.fseTable) }
        // A symbol of count c has states ranked c to 2c - 1, in state order;
        // a rank r reads accuracyLog - floor(log2(r)) bits, so the lower
        // ranks read one bit more.
        var entries: [Entry] = []
        entries.reserveCapacity(size)
        for symbol in symbols {
            let next = rank[Int(symbol)]
            rank[Int(symbol)] = next + 1
            let bits = accuracyLog - (Int.bitWidth - 1 - next.leadingZeroBitCount)
            entries.append(Entry(symbol: symbol, bits: UInt8(bits), base: UInt16((next << bits) - size)))
        }
        self.accuracyLog = accuracyLog
        self.entries = entries
    }

    /// Reads a table description (RFC 8878 4.1.1) from `bytes` at `position`,
    /// before `end`, after FSE_decode_header, and builds its table.
    /// - Parameters:
    ///   - maxSymbol: the highest symbol the description may give a
    ///     probability, or a run of zeros reach.
    ///   - maxAccuracyLog: the highest accuracy log it may have.
    /// - Returns: the table; `position` moves past the description's last
    ///   byte.
    /// - Throws: `damaged(.fseTable)` for an accuracy log or symbol past its
    ///   limit, probabilities that do not sum to the table's size, or a
    ///   description that runs past `end`.
    package static func read(
        _ bytes: UnsafeBufferPointer<UInt8>, at position: inout Int, end: Int, maxSymbol: Int, maxAccuracyLog: Int
    ) throws -> ZstdFSETable {
        var bits = ForwardBits(bytes: bytes, bit: position * 8, end: min(end, bytes.count))
        let accuracyLog = 5 + (try bits.read(4))
        guard accuracyLog <= maxAccuracyLog else { throw ZstdError.damaged(.fseTable) }
        var remaining = 1 << accuracyLog
        var counts: [Int16] = []
        while remaining > 0 {
            guard counts.count <= maxSymbol else { throw ZstdError.damaged(.fseTable) }
            // A value runs from 0 to remaining + 1, in `width` bits, but the
            // smallest values, below `threshold`, take one bit fewer.
            let largest = remaining + 1
            let width = Int.bitWidth - largest.leadingZeroBitCount
            let lowMask = (1 << (width - 1)) - 1
            let threshold = (1 << width) - 1 - largest
            let peeked = bits.peek(width)
            let value: Int
            if peeked & lowMask < threshold {
                value = peeked & lowMask
                try bits.skip(width - 1)
            } else {
                value = peeked > lowMask ? peeked - threshold : peeked
                try bits.skip(width)
            }
            // A value is the probability plus one; probability -1 is "less
            // than 1", and counts as 1 toward the sum.
            let probability = value - 1
            remaining -= probability < 0 ? 1 : probability
            counts.append(Int16(probability))
            guard probability == 0 else { continue }
            // A probability of 0 is followed by 2-bit counts of further zeros;
            // a count of 3 says another follows.
            while true {
                let zeros = try bits.read(2)
                guard counts.count + zeros <= maxSymbol + 1 else { throw ZstdError.damaged(.fseTable) }
                counts.append(contentsOf: repeatElement(0, count: zeros))
                if zeros < 3 { break }
            }
        }
        position = bits.byteEnd
        return try ZstdFSETable(counts: counts, accuracyLog: accuracyLog)
    }

    // MARK: Default distributions

    /// The predefined table for literal lengths (accuracy log 6).
    package static let predefinedLiteralLengths = try? ZstdFSETable(counts: [
        4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1,
        2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1,
        -1, -1, -1, -1
    ], accuracyLog: 6)

    /// The predefined table for match lengths (accuracy log 6).
    package static let predefinedMatchLengths = try? ZstdFSETable(counts: [
        1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1,
        1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
        1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1,
        -1, -1, -1, -1, -1
    ], accuracyLog: 6)

    /// The predefined table for offset codes (accuracy log 5).
    package static let predefinedOffsets = try? ZstdFSETable(counts: [
        1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1,
        1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1
    ], accuracyLog: 5)
}

/// Reads bits forward, each byte's lowest bit first: a table description's
/// order. Bits past `end` peek as 0, as the reference decoder pads them, but
/// reading past `end` is damage. The bytes are read by the archive readers'
/// one little-endian reader (`littleEndian(at:count:)`).
private struct ForwardBits {
    /// The bytes read; `end` is never past their count.
    let bytes: UnsafeBufferPointer<UInt8>
    /// The position of the next bit, counted from the first byte's lowest.
    var bit: Int
    /// The index of the byte just past the description's room.
    let end: Int

    /// The index of the byte after the last one a read reached.
    var byteEnd: Int { (bit + 7) >> 3 }

    /// The next `width` bits (25 at most; a description reads 10 at most)
    /// as a little-endian number, without reading them: from the four bytes
    /// that hold them, less any past `end`.
    func peek(_ width: Int) -> Int {
        let index = bit >> 3
        let loaded = bytes.littleEndian(at: index, count: max(0, min(4, end - index)))
        return Int(truncatingIfNeeded: loaded >> UInt64(bit & 7)) & ((1 << width) - 1)
    }

    /// Passes over `width` bits.
    /// - Throws: `damaged(.fseTable)` when that passes `end`.
    mutating func skip(_ width: Int) throws {
        bit += width
        guard bit <= end * 8 else { throw ZstdError.damaged(.fseTable) }
    }

    /// Reads the next `width` bits as a little-endian number.
    mutating func read(_ width: Int) throws -> Int {
        let value = peek(width)
        try skip(width)
        return value
    }
}
