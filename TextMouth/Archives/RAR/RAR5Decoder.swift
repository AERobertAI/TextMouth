// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): decode50.go.

import Foundation
import TextMouthBase

/// The decompressor of RAR 5 and RAR 7 members (rardecode's `decoder50`).
///
/// The packed data is a run of blocks. Each starts with a small header: the
/// block's length in bits, whether it is the last, and whether new Huffman
/// tables follow. The symbols after it are literals, matches (a length and
/// a distance back), repeats of one of the last four distances, and
/// filters.
package final class RAR5Decoder: RARDecoder {
    /// The symbols of the main table: 256 literals, the filter and repeat
    /// marks, four recent distances, and 44 length slots.
    private static let mainSymbolCount = 306
    /// The symbols of the distance table in RAR 5.
    private static let offsetSymbolCount5 = 64
    /// The symbols of the distance table in RAR 7, whose dictionaries are
    /// larger.
    private static let offsetSymbolCount7 = 80
    /// The symbols of the table of a distance's low four bits.
    private static let lowOffsetSymbolCount = 16
    /// The symbols of the length table.
    private static let lengthSymbolCount = 44
    /// What stands for "the block has ended" among the main table's symbols.
    private static let blockEnd = -1
    /// The longest stretch a filter may cover: 4 MB, the cap libarchive's
    /// RAR 5 reader holds a filter's block to (BSD; "Invalid filter
    /// encountered" past 0x400000). A filter's stretch is held whole beside
    /// the window, and a delta filter makes a second copy of it, so without
    /// this cap a stream that names one filter as long as its window would
    /// hold three times the memory the window's own limit allows.
    package static let maxFilterLength = 0x40_0000

    /// The member's packed bytes.
    private var bits = RARBitReader([])
    /// How many symbols the distance table has for this member's version.
    private var offsetSymbolCount = RAR5Decoder.offsetSymbolCount5
    /// Whether the block being read is the member's last.
    private var isLastBlock = false
    /// The table of literals, marks, and match starts.
    private var mainTable = RARHuffman()
    /// The table of distance slots.
    private var offsetTable = RARHuffman()
    /// The table of the low four bits of long distances.
    private var lowOffsetTable = RARHuffman()
    /// The table of length slots, for a match at a recent distance.
    private var lengthTable = RARHuffman()
    /// The last four distances, most recent first.
    private var offsets = [Int](repeating: 0, count: 4)
    /// The length of the last match.
    private var lastLength = 0

    package func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        try begin(input: RARPackedInput(bytes: packed), reset: reset, unpackedSize: unpackedSize, version: version)
    }

    /// Starts a member, reading its packed bytes a piece at a time as the
    /// symbols need them: a RAR 5 member is never held whole.
    package func begin(input: RARPackedInput, reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        bits = RARBitReader(input: input)
        // No block is open: the first symbol read finds its header.
        bits.setBitLimit(0)
        isLastBlock = false
        offsetSymbolCount = version == .v70 ? Self.offsetSymbolCount7 : Self.offsetSymbolCount5
        if reset {
            offsets = [Int](repeating: 0, count: 4)
            lastLength = 0
        }
    }

    package func fill(_ window: inout RARWindow) throws {
        // The reader is worked on as a local value, and put back on every exit.
        var reader = bits
        defer { bits = reader }
        while !window.isFull {
            let symbol: Int
            do {
                symbol = try mainTable.readSymbol(&reader)
            } catch RARError.endOfInput {
                // The block's bits are used up: the member's end, after
                // its last block.
                if isLastBlock { throw RARError.endOfInput }
                symbol = Self.blockEnd
            }
            // Past here, bits that run out are a member cut short, not its
            // end (rardecode's `ErrDecoderOutOfData`).
            do {
                switch symbol {
                case Self.blockEnd:
                    try readBlockHeader(&reader)
                case ..<256:
                    window.append(UInt8(truncatingIfNeeded: symbol))
                case 256:
                    try readFilter(&reader, into: &window)
                case 257:
                    window.copy(length: lastLength, distance: offsets[0])
                case 258..<262:
                    try copyAtRecentOffset(symbol - 258, &reader, into: &window)
                default:
                    try copyAtNewOffset(lengthSlot: symbol - 262, &reader, into: &window)
                }
            } catch RARError.endOfInput {
                throw RARError.truncated
            }
        }
    }

    /// Reads a block's header, and the Huffman tables after it when it has
    /// new ones (rardecode's `readBlockHeader`).
    private func readBlockHeader(_ reader: inout RARBitReader) throws {
        // A block may decode to no byte at all, so a stream of such blocks
        // gives the unpacker nothing to pass on, and its sink no chance to
        // stop: the import's cancellation is asked here, once a block.
        try ImportCancellation.throwIfCancelled()
        let flags = try reader.readByte()
        // Bits 3 and 4: how many bytes hold the block's size, less one.
        let sizeByteCount = Int(flags >> 3 & 3) + 1
        guard sizeByteCount < 4 else { throw RARError.damaged(.blockHeader) }
        let storedCheck = try reader.readByte()
        var check: UInt8 = 0x5A ^ flags
        var byteCount = 0
        for index in 0..<sizeByteCount {
            let byte = try reader.readByte()
            check ^= byte
            byteCount |= Int(byte) << (8 * index)
        }
        guard check == storedCheck else { throw RARError.damaged(.blockHeader) }
        // Bits 0 to 2: how many bits of the block's last byte count, less one.
        reader.setBitLimit(Int(flags & 0x07) + 1 + (byteCount - 1) * 8)
        isLastBlock = flags & 0x40 != 0

        guard flags & 0x80 != 0 else { return }
        let counts = [Self.mainSymbolCount, offsetSymbolCount, Self.lowOffsetSymbolCount, Self.lengthSymbolCount]
        var lengths = [UInt8](repeating: 0, count: counts.reduce(0, +))
        try RARCodeLengths.read(into: &lengths, from: &reader, addingToOld: false)
        var rest = lengths[...]
        /// The next `count` lengths, as the table they make.
        func nextTable(_ count: Int) -> RARHuffman {
            defer { rest = rest.dropFirst(count) }
            return RARHuffman(codeLengths: rest.prefix(count))
        }
        mainTable = nextTable(counts[0])
        offsetTable = nextTable(counts[1])
        lowOffsetTable = nextTable(counts[2])
        lengthTable = nextTable(counts[3])
    }

    /// A match length from its slot (rardecode's `slotToLength`): slots
    /// below 8 are lengths 2 to 9, and each four slots after them double the
    /// range, with extra bits for the place in it.
    private func length(forSlot slot: Int, _ reader: inout RARBitReader) throws -> Int {
        guard slot >= 8 else { return slot + 2 }
        let extraBits = slot / 4 - 1
        let place = try reader.readBits(extraBits)
        return ((4 | slot & 3) << extraBits | place) + 2
    }

    /// Reads a filter and queues it (rardecode's `readFilter`).
    private func readFilter(_ reader: inout RARBitReader, into window: inout RARWindow) throws {
        let offset = try filterNumber(&reader)
        let length = try filterNumber(&reader)
        guard length <= Self.maxFilterLength else { throw RARError.damaged(.filter) }
        let apply: RARFilter
        switch try reader.readBits(3) {
        case 0:
            let channels = try reader.readBits(5) + 1
            apply = { bytes, _ in RARFilters.delta(channels: channels, &bytes) }
        case 1:
            apply = { bytes, position in RARFilters.x86(alsoJumps: false, wrapsPosition: true, &bytes, position: position) }
        case 2:
            apply = { bytes, position in RARFilters.x86(alsoJumps: true, wrapsPosition: true, &bytes, position: position) }
        case 3:
            apply = { bytes, position in RARFilters.arm(&bytes, position: position) }
        default:
            throw RARError.unsupported(.filter)
        }
        try window.queueFilter(offset: offset, length: length, apply: apply)
    }

    /// A filter's offset or length: one to four bytes, lowest first, after
    /// two bits that count them (rardecode's `readFilter5Data`).
    private func filterNumber(_ reader: inout RARBitReader) throws -> Int {
        let byteCount = try reader.readBits(2) + 1
        var number = 0
        for index in 0..<byteCount {
            number |= try reader.readBits(8) << (8 * index)
        }
        return number
    }

    /// A match at one of the last four distances, which becomes the most
    /// recent (rardecode's `decodeLength`).
    private func copyAtRecentOffset(_ index: Int, _ reader: inout RARBitReader, into window: inout RARWindow) throws {
        let offset = offsets.remove(at: index)
        offsets.insert(offset, at: 0)
        lastLength = try length(forSlot: try lengthTable.readSymbol(&reader), &reader)
        window.copy(length: lastLength, distance: offset)
    }

    /// A match at a new distance (rardecode's `decodeOffset`). Distance
    /// slots below 4 are the distances 1 to 4; each two slots after them
    /// double the range, with extra bits, the lowest four of which have a
    /// table of their own for long distances. A longer distance adds to the
    /// length.
    private func copyAtNewOffset(lengthSlot: Int, _ reader: inout RARBitReader, into window: inout RARWindow) throws {
        var length = try self.length(forSlot: lengthSlot, &reader)
        var offset = 1
        let slot = try offsetTable.readSymbol(&reader)
        if slot < 4 {
            offset += slot
        } else {
            let extraBits = slot / 2 - 1
            offset += (2 | slot & 1) << extraBits
            if extraBits >= 4 {
                if extraBits > 4 { offset += try reader.readBits(extraBits - 4) << 4 }
                offset += try lowOffsetTable.readSymbol(&reader)
            } else {
                offset += try reader.readBits(extraBits)
            }
        }
        if offset > 0x100 { length += 1 }
        if offset > 0x2000 { length += 1 }
        if offset > 0x40000 { length += 1 }
        offsets.removeLast()
        offsets.insert(offset, at: 0)
        lastLength = length
        window.copy(length: length, distance: offset)
    }
}
