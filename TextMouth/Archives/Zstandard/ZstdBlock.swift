// Zstandard reading, phase 1: compressed blocks, their literals section and
// their sequences section. Written for TextMouth from RFC 8878 sections
// 3.1.1.3 to 3.1.1.5 (zstd's doc/zstd_compression_format.md, format 0.4.3),
// after decode_literals, decode_literals_simple, decode_literals_compressed,
// HUF_decompress_4stream, decode_sequences, decode_seq_table,
// decode_sequence, execute_sequences, and compute_offset in zstd's
// educational decoder (doc/educational_decoder/zstd_decompress.c; Meta
// Platforms, BSD: Vendor/package-licenses/zstd/LICENSE). Where the reference
// decoder of version 1.5.7 is stricter than the educational one, this
// follows the reference (lib/decompress/zstd_decompress_block.c and
// huf_decompress.c): four Huffman streams need six literals or more, bytes
// after "0 sequences" are damage, and so are the modes byte's reserved bits.
//
// Sequences are carried out as they are read, so no list of them is kept.
// The literals and the stream are reached through buffer pointers whose
// ranges are checked against the block before they are taken.

/// The state one frame's compressed blocks share (RFC 8878 3.1.1.3.1 and
/// 3.1.1.5): the last Huffman table, the last FSE table of each sequence
/// code, and the three repeated offsets; and the literals of the block being
/// decoded.
package struct ZstdBlockDecoder {
    /// The last Huffman table, which a treeless literals section reuses.
    private var huffman: ZstdHuffmanTable?
    /// The last table of each code, which repeat mode reuses.
    private var literalLengths: ZstdFSETable?
    private var offsets: ZstdFSETable?
    private var matchLengths: ZstdFSETable?
    /// The three most recent offsets, the most recent first.
    private var repeatedOffsets = (1, 4, 8)
    /// The block's literals, in its first bytes; at most the frame's block
    /// maximum.
    private var literals: [UInt8] = []

    /// The bytes the decoder holds between blocks.
    package var memoryInUse: Int { literals.count }

    /// Forgets the frame before: every frame starts with no table and the
    /// format's first repeated offsets.
    package mutating func startFrame() {
        huffman = nil
        literalLengths = nil
        offsets = nil
        matchLengths = nil
        repeatedOffsets = (1, 4, 8)
    }

    /// Decodes a compressed block's content into `writer`.
    /// - Parameter blockMaximum: the frame's block maximum, which bounds the
    ///   literals.
    /// - Throws: `ZstdError.damaged` for whatever part of the block is.
    package mutating func decode(_ block: UnsafeBufferPointer<UInt8>, blockMaximum: Int, into writer: inout ZstdWindowWriter) throws {
        let (size, literalCount) = try decodeLiterals(block, blockMaximum: blockMaximum)
        try decodeSequences(UnsafeBufferPointer(rebasing: block[size...]), literalCount: literalCount, into: &writer)
    }

    // MARK: Literals

    /// Decodes the literals section at the start of `block` into `literals`
    /// (RFC 8878 3.1.1.3.1): raw, RLE, or Huffman-coded in one stream or
    /// four, with a new tree or the last one.
    /// - Returns: the section's size, and the number of literals.
    private mutating func decodeLiterals(_ block: UnsafeBufferPointer<UInt8>, blockMaximum: Int) throws -> (size: Int, count: Int) {
        guard let first = block.first else { throw ZstdError.damaged(.literals) }
        let type = first & 3
        let sizeFormat = Int(first >> 2) & 3
        if type < 2 {
            // Raw or RLE: a header of 1, 2, or 3 bytes, whose size format
            // takes one bit when it is 0 or 2.
            let headerSize = [1, 2, 1, 3][sizeFormat]
            guard block.count >= headerSize else { throw ZstdError.damaged(.literals) }
            let header = Int(block.littleEndian(at: 0, count: headerSize))
            let count = headerSize == 1 ? header >> 3 : header >> 4
            guard count <= blockMaximum else { throw ZstdError.damaged(.literals) }
            reserveLiterals(count, blockMaximum: blockMaximum)
            if type == 0 {
                guard count <= block.count - headerSize else { throw ZstdError.damaged(.literals) }
                literals.withUnsafeMutableBufferPointer { output in
                    _ = UnsafeMutableBufferPointer(rebasing: output[0..<count])
                        .update(fromContentsOf: UnsafeBufferPointer(rebasing: block[headerSize..<(headerSize + count)]))
                }
                return (headerSize + count, count)
            }
            guard block.count > headerSize else { throw ZstdError.damaged(.literals) }
            let byte = block[headerSize]
            literals.withUnsafeMutableBufferPointer { output in
                UnsafeMutableBufferPointer(rebasing: output[0..<count]).update(repeating: byte)
            }
            return (headerSize + 1, count)
        }
        // Huffman-coded: a header of 3, 4, or 5 bytes holds the literals'
        // count and their coded size, in fields of 10, 14, or 18 bits.
        let headerSize = [3, 3, 4, 5][sizeFormat]
        let fieldBits = [10, 10, 14, 18][sizeFormat]
        guard block.count >= headerSize else { throw ZstdError.damaged(.literals) }
        let fields = Int(block.littleEndian(at: 0, count: headerSize)) >> 4
        let count = fields & ((1 << fieldBits) - 1)
        let codedSize = fields >> fieldBits
        let streamCount = sizeFormat == 0 ? 1 : 4
        guard count <= blockMaximum, codedSize <= block.count - headerSize, streamCount == 1 || count >= 6 else {
            throw ZstdError.damaged(.literals)
        }
        let end = headerSize + codedSize
        var position = headerSize
        if type == 2 { huffman = try ZstdHuffmanTable.read(block, at: &position, end: end) }
        // A treeless section reuses the last tree, which must exist.
        guard let table = huffman else { throw ZstdError.damaged(.literals) }
        reserveLiterals(count, blockMaximum: blockMaximum)
        let streams = UnsafeBufferPointer(rebasing: block[position..<end])
        try literals.withUnsafeMutableBufferPointer { output in
            try Self.decodeStreams(streams, count: streamCount, table: table, into: UnsafeMutableBufferPointer(rebasing: output[0..<count]))
        }
        return (end, count)
    }

    /// Decodes Huffman-coded literals from one stream, or from four after a
    /// jump table of three 2-byte stream sizes (RFC 8878 3.1.1.3.1.6), after
    /// HUF_decompress_4stream: the first three streams decode a quarter of
    /// the literals each, rounded up, and the fourth the rest.
    /// - Throws: `damaged(.literals)` for a jump table that leaves the fourth
    ///   stream empty; `damaged(.huffmanStream)` for a stream that is.
    private static func decodeStreams(
        _ streams: UnsafeBufferPointer<UInt8>, count: Int, table: ZstdHuffmanTable, into output: UnsafeMutableBufferPointer<UInt8>
    ) throws {
        guard count == 4 else {
            try table.decode(streams, into: output)
            return
        }
        guard streams.count >= 6 else { throw ZstdError.damaged(.literals) }
        let sizes = (0..<3).map { Int(streams.littleEndian(at: $0 * 2, count: 2)) }
        let firstThree = sizes.reduce(0, +)
        guard firstThree + 6 < streams.count else { throw ZstdError.damaged(.literals) }
        let segment = (output.count + 3) / 4
        var streamStart = 6
        for (index, size) in (sizes + [streams.count - 6 - firstThree]).enumerated() {
            let outputStart = index * segment
            let outputEnd = index == 3 ? output.count : outputStart + segment
            try table.decode(
                UnsafeBufferPointer(rebasing: streams[streamStart..<(streamStart + size)]),
                into: UnsafeMutableBufferPointer(rebasing: output[outputStart..<outputEnd])
            )
            streamStart += size
        }
    }

    /// Makes room for `count` literals; the buffer, once grown, holds a
    /// whole block's.
    private mutating func reserveLiterals(_ count: Int, blockMaximum: Int) {
        if literals.count < count { literals = [UInt8](repeating: 0, count: max(count, blockMaximum)) }
    }

    // MARK: Sequences

    /// The three codes of a sequence, each with the limits of its table
    /// (RFC 8878 3.1.1.3.2.2).
    private enum Code {
        case literalLength, offset, matchLength

        /// The highest code the format defines; for offsets, the highest this
        /// decoder reads, as the reference decoder does (31).
        var maxSymbol: Int {
            switch self {
            case .literalLength: 35
            case .offset: 31
            case .matchLength: 52
            }
        }

        /// The highest accuracy log an FSE description may have.
        var maxAccuracyLog: Int { self == .offset ? 8 : 9 }

        /// The table of predefined mode.
        var predefined: ZstdFSETable? {
            switch self {
            case .literalLength: ZstdFSETable.predefinedLiteralLengths
            case .offset: ZstdFSETable.predefinedOffsets
            case .matchLength: ZstdFSETable.predefinedMatchLengths
            }
        }
    }

    /// Each literal length code's base, and the extra bits added to it.
    private static let literalLengthBase: [Int] = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128, 256, 512, 1024, 2048, 4096,
        8192, 16384, 32768, 65536
    ]
    private static let literalLengthBits: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12,
        13, 14, 15, 16
    ]

    /// Each match length code's base, and the extra bits added to it.
    private static let matchLengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
        19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34,
        35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051,
        4099, 8195, 16387, 32771, 65539
    ]
    private static let matchLengthBits: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11,
        12, 13, 14, 15, 16
    ]

    /// Decodes the sequences section `section` (RFC 8878 3.1.1.3.2) and
    /// carries out its sequences into `writer`.
    /// - Throws: `damaged(.sequences)` for a header or mode the format does
    ///   not allow, or bytes after "0 sequences"; `damaged(.fseTable)` for a
    ///   table description that is damaged.
    private mutating func decodeSequences(
        _ section: UnsafeBufferPointer<UInt8>, literalCount: Int, into writer: inout ZstdWindowWriter
    ) throws {
        // The count takes 1, 2, or 3 bytes, by its first.
        guard let first = section.first else { throw ZstdError.damaged(.sequences) }
        var position = 1
        var count = Int(first)
        if first == 255 {
            guard section.count >= 3 else { throw ZstdError.damaged(.sequences) }
            count = Int(section[1]) + (Int(section[2]) << 8) + 0x7F00
            position = 3
        } else if first >= 128 {
            guard section.count >= 2 else { throw ZstdError.damaged(.sequences) }
            count = ((Int(first) - 128) << 8) + Int(section[1])
            position = 2
        }
        if count == 0 {
            // No sequences: the section ends here, and the block is its
            // literals. The tables of repeat mode stay as they were.
            guard position == section.count else { throw ZstdError.damaged(.sequences) }
            try literals.withUnsafeBufferPointer { try writer.copy(UnsafeBufferPointer(rebasing: $0[0..<literalCount])) }
            return
        }
        guard position < section.count, section[position] & 3 == 0 else { throw ZstdError.damaged(.sequences) }
        let modes = section[position]
        position += 1
        // The tables' descriptions follow in this order.
        let literalLengthTable = try Self.table(.literalLength, mode: modes >> 6, previous: literalLengths, section, at: &position)
        let offsetTable = try Self.table(.offset, mode: (modes >> 4) & 3, previous: offsets, section, at: &position)
        let matchLengthTable = try Self.table(.matchLength, mode: (modes >> 2) & 3, previous: matchLengths, section, at: &position)
        literalLengths = literalLengthTable
        offsets = offsetTable
        matchLengths = matchLengthTable
        let stream = UnsafeBufferPointer(rebasing: section[position...])
        var repeated = repeatedOffsets
        try literals.withUnsafeBufferPointer { buffer in
            try Self.execute(
                count, from: stream, tables: (literalLengthTable, offsetTable, matchLengthTable),
                literals: UnsafeBufferPointer(rebasing: buffer[0..<literalCount]), repeated: &repeated, into: &writer
            )
        }
        repeatedOffsets = repeated
    }

    /// The table of one code for this block: the predefined one, an RLE
    /// symbol's, one read from `section` at `position`, or the last block's.
    /// - Throws: `damaged(.sequences)` for an RLE symbol past the code's
    ///   highest, or repeat mode before any table; `damaged(.fseTable)` for a
    ///   description that is damaged.
    private static func table(
        _ code: Code, mode: UInt8, previous: ZstdFSETable?, _ section: UnsafeBufferPointer<UInt8>, at position: inout Int
    ) throws -> ZstdFSETable {
        switch mode {
        case 0:
            guard let table = code.predefined else { throw ZstdError.damaged(.fseTable) }
            return table
        case 1:
            guard position < section.count, Int(section[position]) <= code.maxSymbol else { throw ZstdError.damaged(.sequences) }
            let symbol = section[position]
            position += 1
            return ZstdFSETable(repeating: symbol)
        case 2:
            return try ZstdFSETable.read(
                section, at: &position, end: section.count, maxSymbol: code.maxSymbol, maxAccuracyLog: code.maxAccuracyLog
            )
        default:
            guard let previous else { throw ZstdError.damaged(.sequences) }
            return previous
        }
    }

    /// Reads `count` sequences from `stream` and carries out each as it is
    /// read: its literals, then its match; then the literals left over. The
    /// three states start in the order literal length, offset, match length;
    /// each sequence's extra bits come offset first, then match length, then
    /// literal length; and the states move on (except after the last) in the
    /// order literal length, match length, offset.
    /// - Throws: `damaged(.sequences)` for a literal length past the
    ///   literals, or a stream not used exactly; the writer's errors for an
    ///   offset or a size it refuses.
    private static func execute(
        _ count: Int, from stream: UnsafeBufferPointer<UInt8>,
        tables: (literalLength: ZstdFSETable, offset: ZstdFSETable, matchLength: ZstdFSETable),
        literals: UnsafeBufferPointer<UInt8>, repeated: inout (Int, Int, Int), into writer: inout ZstdWindowWriter
    ) throws {
        let (literalLengthBase, literalLengthBits) = (Self.literalLengthBase, Self.literalLengthBits)
        let (matchLengthBase, matchLengthBits) = (Self.matchLengthBase, Self.matchLengthBits)
        var bits = try ZstdBackwardBits(stream, damage: .sequences)
        var literalState = bits.read(tables.literalLength.accuracyLog)
        var offsetState = bits.read(tables.offset.accuracyLog)
        var matchState = bits.read(tables.matchLength.accuracyLog)
        var literalStart = 0
        for index in 0..<count {
            // Every state is below its table's size: a first state reads the
            // table's accuracy log in bits, and a next one adds its row's
            // bits to its row's base, which the builder keeps in the table.
            let literalEntry = tables.literalLength.entries[literalState]
            let offsetEntry = tables.offset.entries[offsetState]
            let matchEntry = tables.matchLength.entries[matchState]
            let offsetCode = Int(offsetEntry.symbol)
            let offsetValue = (1 << offsetCode) + bits.read(offsetCode)
            let matchCode = Int(matchEntry.symbol)
            let matchLength = matchLengthBase[matchCode] + bits.read(matchLengthBits[matchCode])
            let literalCode = Int(literalEntry.symbol)
            let literalLength = literalLengthBase[literalCode] + bits.read(literalLengthBits[literalCode])
            if index + 1 < count {
                literalState = Int(literalEntry.base) + bits.read(Int(literalEntry.bits))
                matchState = Int(matchEntry.base) + bits.read(Int(matchEntry.bits))
                offsetState = Int(offsetEntry.base) + bits.read(Int(offsetEntry.bits))
            }
            guard !bits.isOverrun, literalLength <= literals.count - literalStart else {
                throw ZstdError.damaged(.sequences)
            }
            try writer.copy(UnsafeBufferPointer(rebasing: literals[literalStart..<(literalStart + literalLength)]))
            literalStart += literalLength
            let offset = try resolveOffset(offsetValue, literalLength: literalLength, &repeated)
            try writer.copyMatch(offset: offset, length: matchLength)
        }
        guard bits.isUsedExactly else { throw ZstdError.damaged(.sequences) }
        try writer.copy(UnsafeBufferPointer(rebasing: literals[literalStart...]))
    }

    /// The offset that `value` names, with the repeated offsets brought up to
    /// date (RFC 8878 3.1.1.5), after compute_offset. Values over 3 are an
    /// offset plus 3; 1 to 3 name a repeated offset, shifted by one when the
    /// literal length is 0, where the last choice is the most recent offset
    /// less one.
    /// - Throws: `damaged(.offset)` when that choice comes to 0.
    package static func resolveOffset(_ value: Int, literalLength: Int, _ repeated: inout (Int, Int, Int)) throws -> Int {
        if value > 3 {
            repeated = (value - 3, repeated.0, repeated.1)
            return value - 3
        }
        switch value - 1 + (literalLength == 0 ? 1 : 0) {
        case 0:
            break
        case 1:
            repeated = (repeated.1, repeated.0, repeated.2)
        case 2:
            repeated = (repeated.2, repeated.0, repeated.1)
        default:
            guard repeated.0 > 1 else { throw ZstdError.damaged(.offset) }
            repeated = (repeated.0 - 1, repeated.0, repeated.1)
        }
        return repeated.0
    }
}
