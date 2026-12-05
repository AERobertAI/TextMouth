// Zstandard reading, phase 1: the Huffman decoder of literals. Written for
// TextMouth from RFC 8878 section 4.2 (zstd's doc/zstd_compression_format.md,
// "Huffman Tree Description" and "Huffman-coded Streams", format 0.4.3),
// after decode_huf_table, fse_decode_hufweights, FSE_decompress_interleaved2,
// HUF_init_dtable_usingweights, HUF_init_dtable, and HUF_decompress_1stream
// in zstd's educational decoder (doc/educational_decoder/zstd_decompress.c;
// Meta Platforms, BSD: Vendor/package-licenses/zstd/LICENSE). Two checks
// are the reference decoder's of version
// 1.5.7, as decompressor_permissive.md describes them: a weight stream too
// short for its two first states is damage, and so is a tree with no two
// symbols of weight 1.
//
// A table is at most 2,048 entries: the format limits a code to 11 bits, and
// a description whose weights need more is refused. `decode` reaches the
// table and the output through buffer pointers, for speed: a table index is
// `peek(maxBits)`, always below the table's 2^maxBits entries, and the
// output index runs below the output's own count.

/// A Huffman decoding table for literals, indexed by the next `maxBits` bits
/// of a stream.
package struct ZstdHuffmanTable {
    /// The longest code the format allows, in bits.
    package static let maxCodeLength = 11

    /// The longest code's length: the table's index width.
    package let maxBits: Int
    /// For each window of `maxBits` bits, its symbol (the high byte) and the
    /// length of the code it begins with (the low byte).
    private let entries: [UInt16]

    /// Reads a tree description (RFC 8878 4.2.1) from `bytes` at `position`,
    /// before `end`, and builds its table.
    /// - Returns: the table; `position` moves past the description.
    /// - Throws: `damaged(.huffmanTable)` for a description that runs past
    ///   `end` or whose weights make no code of 11 bits or fewer;
    ///   `damaged(.fseTable)` for FSE-coded weights whose table is damaged.
    package static func read(_ bytes: UnsafeBufferPointer<UInt8>, at position: inout Int, end: Int) throws -> ZstdHuffmanTable {
        let end = min(end, bytes.count)
        guard position < end else { throw ZstdError.damaged(.huffmanTable) }
        let header = Int(bytes[position])
        position += 1
        var weights: [UInt8]
        if header >= 128 {
            // Direct: header - 127 weights of 4 bits, the first in a byte's
            // high half.
            let count = header - 127
            let byteCount = (count + 1) / 2
            guard byteCount <= end - position else { throw ZstdError.damaged(.huffmanTable) }
            weights = (0..<count).map { index in
                let byte = bytes[position + index / 2]
                return index % 2 == 0 ? byte >> 4 : byte & 0x0F
            }
            position += byteCount
        } else {
            // FSE-coded: the header is the coded weights' length.
            guard header > 0, header <= end - position else { throw ZstdError.damaged(.huffmanTable) }
            weights = try fseWeights(bytes, from: position, end: position + header)
            position += header
        }
        return try ZstdHuffmanTable(weights: weights)
    }

    /// Decodes FSE-coded weights, after fse_decode_hufweights and
    /// FSE_decompress_interleaved2: a table description (accuracy log 6 at
    /// most), then one backward stream that two states read in turn, until
    /// an update needs bits the stream no longer has; the other state's
    /// symbol is then the last weight.
    /// - Throws: `damaged(.huffmanTable)` for a stream too short for both
    ///   first states, or one that would give more than 255 weights.
    private static func fseWeights(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, end: Int) throws -> [UInt8] {
        var position = start
        let table = try ZstdFSETable.read(bytes, at: &position, end: end, maxSymbol: maxCodeLength, maxAccuracyLog: 6)
        guard position < end else { throw ZstdError.damaged(.huffmanTable) }
        var bits = try ZstdBackwardBits(UnsafeBufferPointer(rebasing: bytes[position..<end]), damage: .huffmanTable)
        var states = [bits.read(table.accuracyLog), bits.read(table.accuracyLog)]
        guard !bits.isOverrun else { throw ZstdError.damaged(.huffmanTable) }
        var weights: [UInt8] = []
        var turn = 0
        while weights.count < 256 {
            let entry = table.entries[states[turn]]
            weights.append(entry.symbol)
            states[turn] = Int(entry.base) + bits.read(Int(entry.bits))
            if bits.isOverrun {
                weights.append(table.entries[states[1 - turn]].symbol)
                guard weights.count <= 255 else { break }
                return weights
            }
            turn = 1 - turn
        }
        throw ZstdError.damaged(.huffmanTable)
    }

    /// The table of `weights`, after HUF_init_dtable_usingweights and
    /// HUF_init_dtable. The weights are those of symbols 0 on; the next
    /// symbol's weight is the one that completes the sum of 2^(weight - 1) to
    /// a power of 2, which gives the longest code. Codes go out from the
    /// lowest weight (the longest code) up, and within a weight in symbol
    /// order, so a code's entries are one run of the table.
    /// - Throws: `damaged(.huffmanTable)` for no weight, a weight over 11, a
    ///   code longer than 11 bits, a sum no single weight completes, or
    ///   fewer than two symbols of weight 1.
    package init(weights given: [UInt8]) throws {
        guard given.count <= 255 else { throw ZstdError.damaged(.huffmanTable) }
        var sum = 0
        for weight in given where weight > 0 {
            guard Int(weight) <= Self.maxCodeLength else { throw ZstdError.damaged(.huffmanTable) }
            sum += 1 << (Int(weight) - 1)
        }
        guard sum > 0 else { throw ZstdError.damaged(.huffmanTable) }
        let maxBits = Int.bitWidth - sum.leadingZeroBitCount
        guard maxBits <= Self.maxCodeLength else { throw ZstdError.damaged(.huffmanTable) }
        let leftOver = (1 << maxBits) - sum
        guard leftOver & (leftOver - 1) == 0 else { throw ZstdError.damaged(.huffmanTable) }
        let weights = given + [UInt8(Int.bitWidth - leftOver.leadingZeroBitCount)]
        guard weights.lazy.filter({ $0 == 1 }).count >= 2 else { throw ZstdError.damaged(.huffmanTable) }
        // A weight w gives a code of maxBits + 1 - w bits, and its code covers
        // 2^(w - 1) entries; each length's codes start where the longer ones'
        // end. The sum check makes the runs fill the table exactly.
        var countOfLength = [Int](repeating: 0, count: maxBits + 1)
        for weight in weights where weight > 0 { countOfLength[maxBits + 1 - Int(weight)] += 1 }
        var nextEntry = [Int](repeating: 0, count: maxBits + 1)
        var start = 0
        for length in stride(from: maxBits, through: 1, by: -1) {
            nextEntry[length] = start
            start += countOfLength[length] << (maxBits - length)
        }
        var entries = [UInt16](repeating: 0, count: 1 << maxBits)
        for (symbol, weight) in weights.enumerated() where weight > 0 {
            let length = maxBits + 1 - Int(weight)
            let first = nextEntry[length]
            let span = 1 << (maxBits - length)
            for index in first..<(first + span) { entries[index] = UInt16(symbol) << 8 | UInt16(length) }
            nextEntry[length] = first + span
        }
        self.maxBits = maxBits
        self.entries = entries
    }

    /// Decodes one Huffman-coded stream into `output`: exactly
    /// `output.count` literals, after HUF_decompress_1stream.
    /// - Throws: `damaged(.huffmanStream)` for an empty stream, one with no
    ///   end mark, or one not used exactly by those literals.
    package func decode(_ stream: UnsafeBufferPointer<UInt8>, into output: UnsafeMutableBufferPointer<UInt8>) throws {
        var bits = try ZstdBackwardBits(stream, damage: .huffmanStream)
        let width = maxBits
        entries.withUnsafeBufferPointer { table in
            for index in 0..<output.count {
                let entry = table[bits.peek(width)]
                output[index] = UInt8(truncatingIfNeeded: entry >> 8)
                bits.skip(Int(entry & 0xFF))
            }
        }
        guard bits.isUsedExactly else { throw ZstdError.damaged(.huffmanStream) }
    }
}
