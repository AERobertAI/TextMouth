// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): huffman.go.

import Foundation

/// One canonical Huffman table, as every RAR version from 2.0 on uses for
/// its symbols (rardecode's `huffmanDecoder`).
///
/// A table is built from one code length (0 to 15 bits) for each symbol; a
/// length of 0 leaves the symbol out. Codes are compared left-aligned in 15
/// bits. A table built from hostile lengths (too many codes, or too few) is
/// still safe to read with: a code no symbol answers throws.
package struct RARHuffman {
    /// The longest code, in bits.
    package static let maxCodeLength = 15
    /// The widest prefix the quick table answers.
    private static let maxQuickBits = 10

    /// For each length, the first left-aligned code past that length's codes.
    private var limit = [UInt16](repeating: 0, count: RARHuffman.maxCodeLength + 1)
    /// For each length, the index in `symbols` of its first code's symbol.
    private var firstIndex = [UInt16](repeating: 0, count: RARHuffman.maxCodeLength + 1)
    /// The symbols, ordered by code length and then by value.
    private var symbols: [UInt16] = []
    /// The shortest length in use, or 0 for an empty table.
    private var minLength = 0
    /// How many leading bits index the quick tables.
    private var quickBits = 0
    /// For each `quickBits`-bit prefix, the length of the code it starts.
    private var quickLength = [UInt8](repeating: 0, count: 1 << RARHuffman.maxQuickBits)
    /// For each `quickBits`-bit prefix, the symbol of the code it starts.
    private var quickSymbol = [UInt16](repeating: 0, count: 1 << RARHuffman.maxQuickBits)

    /// An empty table: every read from it throws until `build` is called.
    package init() {}

    /// A table built from `codeLengths`.
    package init(codeLengths: ArraySlice<UInt8>) {
        build(codeLengths: codeLengths)
    }

    /// Rebuilds the table from one code length per symbol (rardecode's
    /// `init`). Only the low four bits of a length count, as the format
    /// stores no more. The arithmetic wraps in 16 bits as rardecode's does,
    /// so that a hostile table reads the same in both.
    package mutating func build(codeLengths: ArraySlice<UInt8>) {
        let maxLength = Self.maxCodeLength
        var count = [UInt16](repeating: 0, count: maxLength + 1)
        for length in codeLengths where length & 0x0F != 0 {
            count[Int(length & 0x0F)] &+= 1
        }

        limit[0] = 0
        firstIndex[0] = 0
        minLength = 0
        for length in 1...maxLength {
            limit[length] = limit[length - 1] &+ (count[length] << UInt16(maxLength - length))
            firstIndex[length] = firstIndex[length - 1] &+ count[length - 1]
            if minLength == 0, limit[length] > 0 { minLength = length }
        }

        // Place each symbol at the next free index of its length.
        symbols = [UInt16](repeating: 0, count: codeLengths.count)
        var next = firstIndex
        for (symbol, length) in codeLengths.enumerated() where length & 0x0F != 0 {
            let slot = Int(next[Int(length & 0x0F)])
            if slot < symbols.count { symbols[slot] = UInt16(truncatingIfNeeded: symbol) }
            next[Int(length & 0x0F)] &+= 1
        }

        // The quick tables answer any code no longer than `quickBits` with
        // one lookup. Large alphabets get the wider table.
        quickBits = codeLengths.count >= 298 ? Self.maxQuickBits : Self.maxQuickBits - 3
        var length = 1
        for prefix in 0..<(1 << quickBits) {
            let code = UInt16(truncatingIfNeeded: prefix << (maxLength - quickBits))
            while code >= limit[length], length < maxLength { length += 1 }
            quickLength[prefix] = UInt8(length)
            let index = symbolIndex(code: code, length: length)
            quickSymbol[prefix] = index < symbols.count ? symbols[index] : 0
        }
    }

    /// The index in `symbols` of the left-aligned `code` of `length` bits.
    private func symbolIndex(code: UInt16, length: Int) -> Int {
        let offset = (code &- limit[length - 1]) >> UInt16(Self.maxCodeLength - length)
        return Int(firstIndex[length]) + Int(offset)
    }

    /// Reads one symbol (rardecode's `readSym`).
    ///
    /// - Throws: `damaged(.huffmanCode)` when no symbol has the code read;
    ///   the reader's own errors when the bits run out inside a code.
    package func readSymbol(_ reader: inout RARBitReader) throws -> Int {
        let maxLength = Self.maxCodeLength
        var code: UInt16 = 0
        var length = 0
        do {
            code = UInt16(truncatingIfNeeded: try reader.readBits(maxLength))
        } catch RARError.endOfInput {
            // Fewer than 15 bits are left: read the code a bit at a time. A
            // code the remaining bits do not finish rethrows `endOfInput`.
            length = 1
            while length <= maxLength {
                code |= UInt16(truncatingIfNeeded: try reader.readBits(1)) << UInt16(maxLength - length)
                if code < limit[length] { break }
                length += 1
            }
            guard length <= maxLength else { throw RARError.damaged(.huffmanCode) }
            return try symbol(code: code, length: length)
        }

        if code < limit[quickBits] {
            let prefix = Int(code >> UInt16(maxLength - quickBits))
            reader.unreadBits(maxLength - Int(quickLength[prefix]))
            return Int(quickSymbol[prefix])
        }
        length = max(minLength, 1)
        while length < maxLength, code >= limit[length] { length += 1 }
        reader.unreadBits(maxLength - length)
        return try symbol(code: code, length: length)
    }

    /// The symbol of the left-aligned `code` of `length` bits, or
    /// `damaged(.huffmanCode)` when the table has none.
    private func symbol(code: UInt16, length: Int) throws -> Int {
        let index = symbolIndex(code: code, length: length)
        guard index < symbols.count else { throw RARError.damaged(.huffmanCode) }
        return Int(symbols[index])
    }
}

// MARK: - Code-length tables

/// The lengths of a RAR block's main Huffman tables, themselves Huffman coded.
package enum RARCodeLengths {
    /// RAR 2.0 gives 19 plain lengths (rardecode's `readCodeLengthTable20`).
    /// It adds to the old table and changes only the part this block uses.
    static func read20(into lengths: inout [UInt8], count: Int, from reader: inout RARBitReader) throws {
        var codes = [UInt8](repeating: 0, count: 19)
        for index in codes.indices { codes[index] = UInt8(truncatingIfNeeded: try reader.readBits(4)) }
        try expand(codes, into: &lengths, from: &reader, addingToOld: true, rar20Count: count)
    }

    /// Reads one code length for each element of `lengths` (rardecode's
    /// `readCodeLengthTable`).
    ///
    /// - Parameter addingToOld: RAR 3's "keep the old table" form, in which
    ///   each length read is added to the one already there, modulo 16.
    /// - Throws: `damaged(.lengthTable)` for a repeat with nothing before
    ///   it; the reader's and the Huffman table's own errors.
    package static func read(into lengths: inout [UInt8], from reader: inout RARBitReader, addingToOld: Bool) throws {
        // The 20 lengths of the length table itself: 4 bits each, where 15
        // followed by a count above 0 is a run of zeros.
        var codes = [UInt8](repeating: 0, count: 20)
        var index = 0
        while index < codes.count {
            let length = try reader.readBits(4)
            if length == 0x0F {
                let zeros = try reader.readBits(4)
                if zeros > 0 {
                    index += zeros + 2
                    continue
                }
            }
            codes[index] = UInt8(length)
            index += 1
        }
        try expand(codes, into: &lengths, from: &reader, addingToOld: addingToOld)
    }

    /// Expand literals and runs, clipping the last run to the active table.
    /// RAR 2.0 has one repeat code, so its two zero codes start one earlier.
    private static func expand(
        _ codes: [UInt8], into lengths: inout [UInt8], from reader: inout RARBitReader,
        addingToOld: Bool, rar20Count: Int? = nil
    ) throws {
        let lengthTable = RARHuffman(codeLengths: codes[...])
        let limit = min(rar20Count ?? lengths.count, lengths.count)
        let firstZero = rar20Count == nil ? 18 : 17
        var index = 0
        while index < limit {
            let symbol = try lengthTable.readSymbol(&reader)
            if symbol < 16 {
                lengths[index] = addingToOld ? (lengths[index] &+ UInt8(symbol)) & 0x0F : UInt8(symbol)
                index += 1
                continue
            }
            let run: Int
            if rar20Count != nil, symbol == 16 {
                // RAR 2.0 refuses a leading repeat before reading its two
                // count bits. Later formats read the count first.
                guard index > 0 else { throw RARError.damaged(.lengthTable) }
                run = try reader.readBits(2) + 3
            } else {
                let short = symbol == 16 || symbol == firstZero
                run = try short ? reader.readBits(3) + 3 : reader.readBits(7) + 11
                guard symbol >= firstZero || index > 0 else { throw RARError.damaged(.lengthTable) }
            }
            let value = symbol < firstZero ? lengths[index - 1] : 0
            let end = min(index + run, limit)
            while index < end {
                lengths[index] = value
                index += 1
            }
        }
    }
}
