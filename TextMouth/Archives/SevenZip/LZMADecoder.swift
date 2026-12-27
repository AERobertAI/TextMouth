// 7z reading (FMT60): the LZMA and LZMA2 decoders, written for TextMouth
// from the LZMA specification in 7-Zip's LZMA SDK
// (DOC/lzma-specification.txt, and C/LzmaDec.c and C/Lzma2Dec.c for the
// chunks of LZMA2; Igor Pavlov, public domain).
//
// Every index into the probabilities is built from values the code itself
// bounds (a state under 12, a position state under 16, a tree symbol under
// its tree's size), and every distance is checked against the bytes the
// dictionary holds, so no stream can trap or read what it did not write.

import Foundation

/// Decodes LZMA: a sliding dictionary of earlier bytes, and a range decoder
/// whose every bit has an adaptive probability.
///
/// The dictionary is a ring of `windowSize` bytes that grows as it is
/// written, so a stream that declares a large dictionary and unpacks to
/// little costs little. `decode` returns the bytes it adds, a piece at a
/// time, so the caller never holds a member whole.
package struct LZMADecoder {
    // MARK: Layout of the probabilities

    private static let stateCount = 12
    private static let positionStateLimit = 16
    /// The lengths below this are coded by a low tree of 3 bits; the next 8
    /// by a middle tree of 3 bits; the rest by a high tree of 8 bits.
    private static let lowLengths = 8
    /// The size of one length coder: two choices, 16 low trees and 16 middle
    /// trees of 8, and a high tree of 256.
    private static let lengthCoderSize = 2 + 2 * positionStateLimit * lowLengths + 256
    /// The shortest match.
    private static let minimumMatch = 2
    /// The first position slot coded with direct bits.
    private static let endPositionModel = 14

    private static let isMatch = 0
    private static let isRep = isMatch + stateCount * positionStateLimit
    private static let isRepG0 = isRep + stateCount
    private static let isRepG1 = isRepG0 + stateCount
    private static let isRepG2 = isRepG1 + stateCount
    private static let isRep0Long = isRepG2 + stateCount
    private static let positionSlot = isRep0Long + stateCount * positionStateLimit
    private static let specialPosition = positionSlot + 4 * 64
    private static let align = specialPosition + 115
    private static let matchLength = align + 16
    private static let repLength = matchLength + lengthCoderSize
    private static let literal = repLength + lengthCoderSize

    /// A probability's starting value: a half, in 11 bits.
    private static let initialProbability: UInt16 = 1024
    /// Below this, the range takes in another byte.
    private static let topValue: UInt32 = 1 << 24

    // MARK: State

    /// The properties: literal context bits, and the masks of the literal
    /// position bits and the position bits.
    private var literalContextBits = 0
    private var literalPositionMask = 0
    private var positionMask = 0
    /// Every probability, the literals' last.
    private var probabilities: [UInt16] = []

    /// The dictionary, grown as it is written, up to `windowSize` bytes.
    private var window: [UInt8] = []
    /// The dictionary's size: the declared size, or the bytes the stream
    /// unpacks to if that is less.
    private let windowSize: Int
    /// The distances a stream may name: those under the declared dictionary
    /// size.
    private let dictionarySize: Int
    /// The index the next byte is written at.
    private var position = 0
    /// The bytes written since the dictionary was last reset, at most
    /// `windowSize`: a distance must be less.
    private var filled = 0
    /// The bytes written since the dictionary was last reset, which the
    /// position states count from.
    private var total = 0

    private var state = 0
    private var rep0 = 0
    private var rep1 = 0
    private var rep2 = 0
    private var rep3 = 0
    /// What is left of a match that reached the end of a piece.
    private var pendingLength = 0
    /// Whether a match waits to be finished, which no chunk may end with.
    package var hasPendingMatch: Bool { pendingLength > 0 }
    /// Whether the stream's end marker was read.
    package private(set) var reachedEndMarker = false

    private var range: UInt32 = 0
    private var code: UInt32 = 0

    // MARK: Setting up

    /// A decoder whose dictionary holds `windowSize` bytes, for a stream
    /// that declares `dictionarySize`. The caller bounds `windowSize`.
    package init(dictionarySize: Int, windowSize: Int) {
        self.dictionarySize = max(dictionarySize, 1)
        self.windowSize = max(min(windowSize, self.dictionarySize), 1)
    }

    /// Sets the properties from their byte, `(pb * 5 + lp) * 9 + lc`, and
    /// resets the probabilities and the state.
    /// - Parameter isLZMA2: whether LZMA2's rule, `lc + lp <= 4`, holds.
    /// - Throws: `damaged(.coderProperties)` for a byte no stream has.
    package mutating func setProperties(_ byte: UInt8, isLZMA2: Bool = false) throws {
        guard byte < 9 * 5 * 5 else { throw SevenZipError.damaged(.coderProperties) }
        let lc = Int(byte) % 9
        let lp = Int(byte) / 9 % 5
        let pb = Int(byte) / 45
        guard !isLZMA2 || lc + lp <= 4 else { throw SevenZipError.damaged(.coderProperties) }
        literalContextBits = lc
        literalPositionMask = (1 << lp) - 1
        positionMask = (1 << pb) - 1
        let count = Self.literal + (0x300 << (lc + lp))
        if probabilities.count != count { probabilities = [UInt16](repeating: Self.initialProbability, count: count) }
        resetState()
    }

    /// Resets the probabilities, the state, and the last distances.
    package mutating func resetState() {
        for index in probabilities.indices { probabilities[index] = Self.initialProbability }
        state = 0
        rep0 = 0
        rep1 = 0
        rep2 = 0
        rep3 = 0
        pendingLength = 0
    }

    /// Empties the dictionary: no earlier byte can be copied.
    package mutating func resetDictionary() {
        filled = 0
        total = 0
    }

    /// Starts the range decoder from the stream's first five bytes, the
    /// first of which is always 0.
    package mutating func startRange(from input: inout SevenZipByteReader) throws {
        guard try input.readByte() == 0 else { throw SevenZipError.damaged(.lzma) }
        code = 0
        range = .max
        for _ in 0..<4 { code = code << 8 | UInt32(try input.readByte()) }
        reachedEndMarker = false
    }

    // MARK: The dictionary

    /// Makes room for bytes up to index `end` of the dictionary.
    private mutating func grow(to end: Int) {
        // A zeroed array is made in one stroke, and appended in another;
        // `repeatElement` is appended a byte at a time.
        if window.count < end { window += [UInt8](repeating: 0, count: end - window.count) }
    }

    /// Counts `count` bytes written at `position`.
    private mutating func wrote(_ count: Int) {
        position += count
        filled = min(filled + count, windowSize)
        total += count
    }

    /// The piece written since `start`, and the ring turned when it is full.
    private mutating func piece(from start: Int) -> [UInt8] {
        let piece = Array(window[start..<position])
        if position == windowSize { position = 0 }
        return piece
    }

    /// Writes up to `limit` bytes of `input` into the dictionary as they
    /// are, as an uncompressed chunk of LZMA2 has them.
    /// - Returns: the bytes written; fewer than `limit` at the ring's end.
    package mutating func copyUncompressed(upTo limit: Int, from input: inout SevenZipByteReader) throws -> [UInt8] {
        let count = min(limit, windowSize - position)
        let bytes = try input.read(count)
        let start = position
        grow(to: start + count)
        window.replaceSubrange(start..<(start + count), with: bytes)
        wrote(count)
        if position == windowSize { position = 0 }
        // No match is carried through bytes that were never coded.
        pendingLength = 0
        return bytes
    }

    // MARK: The range decoder

    /// Takes in another byte when the range has narrowed.
    @inline(__always)
    private mutating func normalize(_ input: inout SevenZipByteReader) throws {
        if range < Self.topValue {
            range <<= 8
            code = code << 8 | UInt32(try input.readByte())
        }
    }

    /// Decodes one bit with the probability at `index`, and adapts it.
    @inline(__always)
    private mutating func bit(_ index: Int, _ input: inout SevenZipByteReader) throws -> Int {
        let bit = Self.decodeBit(&probabilities[index], range: &range, code: &code)
        try normalize(&input)
        return bit
    }

    /// LZMA and BCJ2 share the adaptive probability step. Each refills its
    /// own range afterwards because only BCJ2 can pad a short input with zeros.
    @inline(__always)
    static func decodeBit(_ estimate: inout UInt16, range: inout UInt32, code: inout UInt32) -> Int {
        let probability = UInt32(estimate)
        let bound = (range >> 11) &* probability
        if code < bound {
            range = bound
            estimate = UInt16(truncatingIfNeeded: probability &+ ((2048 &- probability) >> 5))
            return 0
        }
        range &-= bound
        code &-= bound
        estimate = UInt16(truncatingIfNeeded: probability &- (probability >> 5))
        return 1
    }

    /// Decodes `count` bits of a tree whose probabilities start at `base`,
    /// the highest bit first.
    @inline(__always)
    private mutating func tree(_ base: Int, bits count: Int, _ input: inout SevenZipByteReader) throws -> Int {
        var symbol = 1
        for _ in 0..<count { symbol = symbol << 1 | (try bit(base + symbol, &input)) }
        return symbol - (1 << count)
    }

    /// Decodes `count` bits of a tree whose probabilities start at `base`,
    /// the lowest bit first.
    private mutating func reverseTree(_ base: Int, bits count: Int, _ input: inout SevenZipByteReader) throws -> Int {
        var symbol = 1
        var value = 0
        for shift in 0..<count {
            let bit = try bit(base + symbol, &input)
            symbol = symbol << 1 | bit
            value |= bit << shift
        }
        return value
    }

    /// Decodes `count` bits that have no probability.
    private mutating func directBits(_ count: Int, _ input: inout SevenZipByteReader) throws -> Int {
        var value = 0
        for _ in 0..<count {
            range >>= 1
            let bit: Int
            if code >= range {
                code &-= range
                bit = 1
            } else {
                bit = 0
            }
            try normalize(&input)
            value = value << 1 | bit
        }
        return value
    }

    /// Decodes a length, less the shortest match, with the coder at `base`.
    private mutating func length(_ base: Int, positionState: Int, _ input: inout SevenZipByteReader) throws -> Int {
        if try bit(base, &input) == 0 {
            return try tree(base + 2 + positionState * Self.lowLengths, bits: 3, &input)
        }
        if try bit(base + 1, &input) == 0 {
            let middle = base + 2 + Self.positionStateLimit * Self.lowLengths
            return Self.lowLengths + (try tree(middle + positionState * Self.lowLengths, bits: 3, &input))
        }
        let high = base + 2 + 2 * Self.positionStateLimit * Self.lowLengths
        return 2 * Self.lowLengths + (try tree(high, bits: 8, &input))
    }

    /// Decodes the distance of a match of `length` (less the shortest), as
    /// the distance less one; `UInt32.max` is the end marker.
    private mutating func distance(forLength length: Int, _ input: inout SevenZipByteReader) throws -> UInt32 {
        let slot = try tree(Self.positionSlot + min(length, 3) * 64, bits: 6, &input)
        guard slot >= 4 else { return UInt32(slot) }
        let directBitCount = (slot >> 1) - 1
        var distance = UInt32(2 | (slot & 1)) << UInt32(directBitCount)
        if slot < Self.endPositionModel {
            distance += UInt32(try reverseTree(Self.specialPosition + Int(distance) - slot, bits: directBitCount, &input))
        } else {
            distance &+= UInt32(truncatingIfNeeded: try directBits(directBitCount - 4, &input)) << 4
            distance &+= UInt32(try reverseTree(Self.align, bits: 4, &input))
        }
        return distance
    }

    // MARK: Decoding

    /// The byte `distance + 1` bytes back in the dictionary; the caller has
    /// checked `distance < filled`.
    @inline(__always)
    private func byte(back distance: Int) -> UInt8 {
        let index = position - distance - 1
        return window[index < 0 ? index + windowSize : index]
    }

    /// Copies up to `length` bytes from `rep0 + 1` bytes back, a byte at a
    /// time, since a match may overlap its own output; what does not fit
    /// before `end` waits in `pendingLength`.
    private mutating func copyMatch(length: Int, end: Int) {
        // A waiting match's distance is checked again: the dictionary may
        // have been reset since.
        guard rep0 < filled else {
            pendingLength = 0
            return
        }
        let count = min(length, end - position)
        var source = position - rep0 - 1
        if source < 0 { source += windowSize }
        for _ in 0..<count {
            window[position] = window[source]
            position += 1
            source += 1
            if source == windowSize { source = 0 }
        }
        position -= count
        wrote(count)
        pendingLength = length - count
    }

    /// Decodes up to `limit` more bytes (at least one, unless the end
    /// marker comes first) and returns them; fewer than `limit` at the
    /// ring's end, or at the end marker, which sets `reachedEndMarker`.
    /// - Throws: `damaged(.lzma)` for a distance past what the dictionary
    ///   holds; `truncated` when the packed bytes run out.
    package mutating func decode(upTo limit: Int, from input: inout SevenZipByteReader) throws -> [UInt8] {
        let start = position
        let end = min(position + max(limit, 0), windowSize)
        grow(to: end)
        if pendingLength > 0 { copyMatch(length: pendingLength, end: end) }
        while position < end, !reachedEndMarker {
            let positionState = total & positionMask
            if try bit(Self.isMatch + state << 4 + positionState, &input) == 0 {
                try decodeLiteral(&input)
                continue
            }
            var length: Int
            if try bit(Self.isRep + state, &input) != 0 {
                // A repeated distance needs a byte to repeat.
                guard filled > 0 else { throw SevenZipError.damaged(.lzma) }
                if try bit(Self.isRepG0 + state, &input) == 0 {
                    if try bit(Self.isRep0Long + state << 4 + positionState, &input) == 0 {
                        // A short repeat: one byte from the last distance.
                        guard rep0 < filled else { throw SevenZipError.damaged(.lzma) }
                        state = state < 7 ? 9 : 11
                        window[position] = byte(back: rep0)
                        wrote(1)
                        continue
                    }
                } else {
                    let distance: Int
                    if try bit(Self.isRepG1 + state, &input) == 0 {
                        distance = rep1
                    } else {
                        if try bit(Self.isRepG2 + state, &input) == 0 {
                            distance = rep2
                        } else {
                            distance = rep3
                            rep3 = rep2
                        }
                        rep2 = rep1
                    }
                    rep1 = rep0
                    rep0 = distance
                }
                length = try self.length(Self.repLength, positionState: positionState, &input)
                state = state < 7 ? 8 : 11
            } else {
                rep3 = rep2
                rep2 = rep1
                rep1 = rep0
                length = try self.length(Self.matchLength, positionState: positionState, &input)
                state = state < 7 ? 7 : 10
                let distance = try distance(forLength: length, &input)
                if distance == .max {
                    reachedEndMarker = true
                    break
                }
                rep0 = Int(distance)
            }
            guard rep0 < filled, rep0 < dictionarySize else { throw SevenZipError.damaged(.lzma) }
            copyMatch(length: length + Self.minimumMatch, end: end)
        }
        return piece(from: start)
    }

    /// Decodes one literal byte and writes it.
    private mutating func decodeLiteral(_ input: inout SevenZipByteReader) throws {
        let previous = filled > 0 ? Int(byte(back: 0)) : 0
        let context = ((total & literalPositionMask) << literalContextBits) + (previous >> (8 - literalContextBits))
        let base = Self.literal + 0x300 * context
        var symbol = 1
        if state >= 7 {
            // After a match, the byte at the last distance guides the bits
            // until one differs from it.
            guard rep0 < filled else { throw SevenZipError.damaged(.lzma) }
            var matchByte = Int(byte(back: rep0))
            while symbol < 0x100 {
                let matchBit = (matchByte >> 7) & 1
                matchByte <<= 1
                let bit = try bit(base + ((1 + matchBit) << 8) + symbol, &input)
                symbol = symbol << 1 | bit
                if matchBit != bit { break }
            }
        }
        while symbol < 0x100 { symbol = symbol << 1 | (try bit(base + symbol, &input)) }
        window[position] = UInt8(truncatingIfNeeded: symbol)
        wrote(1)
        state = state < 4 ? 0 : (state < 10 ? state - 3 : state - 6)
    }
}

// MARK: - Stages

/// An LZMA coder's output: one stream of a known size, with no chunks.
package final class LZMAStream: SevenZipMemoryHolder {
    /// The most memory it may hold: its dictionary window.
    package let reservedMemory: Int64
    private var decoder: LZMADecoder
    private var input: SevenZipByteReader
    /// The bytes still to decode.
    private var left: Int64
    private var started = false

    /// `source` decoded to `unpackedSize` bytes.
    /// - Parameter properties: the coder's five bytes: the properties byte,
    ///   and the dictionary size.
    /// - Throws: `damaged(.coderProperties)`; `tooLarge(.dictionary)` for a
    ///   dictionary past `memoryLimit` that the stream is long enough to use.
    package init(source: any SevenZipStream, properties: [UInt8], unpackedSize: Int64, memoryLimit: Int64) throws {
        guard properties.count >= 5 else { throw SevenZipError.damaged(.coderProperties) }
        // A stream may name distances up to 4,096 whatever it declares (C/LzmaDec.c's LZMA_DIC_MIN).
        let declared = max(Int64(properties.littleEndianWord32(at: 1)), 1 << 12)
        let window = try Self.windowSize(dictionary: declared, unpackedSize: unpackedSize, memoryLimit: memoryLimit)
        decoder = LZMADecoder(dictionarySize: Int(declared), windowSize: window)
        reservedMemory = Int64(window)
        try decoder.setProperties(properties[0])
        input = SevenZipByteReader(source)
        left = unpackedSize
    }

    /// The ring a stream of `unpackedSize` bytes needs of a dictionary of
    /// `dictionary` bytes: never more than the bytes it can serve.
    /// - Throws: `tooLarge(.dictionary)` past `memoryLimit`.
    package static func windowSize(dictionary: Int64, unpackedSize: Int64, memoryLimit: Int64) throws -> Int {
        let size = min(dictionary, unpackedSize)
        guard size <= memoryLimit else { throw SevenZipError.tooLarge(.dictionary) }
        return Int(max(size, 1))
    }

    package func read() throws -> [UInt8] {
        guard left > 0 else { return [] }
        if !started {
            try decoder.startRange(from: &input)
            started = true
        }
        let piece = try decoder.decode(upTo: Int(min(left, Int64(sevenZipChunkSize))), from: &input)
        // An end marker before the declared size: the stream is short.
        guard !piece.isEmpty else { throw SevenZipError.damaged(.lzma) }
        left -= Int64(piece.count)
        return piece
    }
}

/// An LZMA2 coder's output: chunks, each uncompressed or LZMA, that may
/// reset the dictionary, the state, or the properties (C/Lzma2Dec.c).
package final class LZMA2Stream: SevenZipMemoryHolder {
    /// The most memory it may hold: its dictionary window.
    package let reservedMemory: Int64
    private var decoder: LZMADecoder
    private var input: SevenZipByteReader
    /// The bytes left in the chunk being read.
    private var chunkLeft = 0
    /// Where the chunk's packed bytes end, for an LZMA chunk.
    private var chunkPackedEnd: Int64?
    /// What the next chunk must do before it may be read.
    private var needsDictionaryReset = true
    private var needsProperties = true
    private var ended = false

    /// How many packed bytes the stage has taken from its source: where an
    /// xz block's LZMA2 data ends, which its header need not say (FMT61).
    package var consumed: Int64 { input.consumed }

    /// `source` decoded, for a stream of `unpackedSize` bytes.
    /// - Parameter properties: the coder's one byte, the dictionary size.
    package init(source: any SevenZipStream, properties: [UInt8], unpackedSize: Int64, memoryLimit: Int64) throws {
        guard let byte = properties.first, byte <= 40 else { throw SevenZipError.damaged(.coderProperties) }
        let declared: Int64 = byte == 40 ? Int64(UInt32.max) : Int64(2 | (byte & 1)) << Int64(byte / 2 + 11)
        let window = try LZMAStream.windowSize(dictionary: declared, unpackedSize: unpackedSize, memoryLimit: memoryLimit)
        decoder = LZMADecoder(dictionarySize: Int(declared), windowSize: window)
        reservedMemory = Int64(window)
        input = SevenZipByteReader(source)
    }

    package func read() throws -> [UInt8] {
        guard !ended else { return [] }
        if chunkLeft == 0 {
            try startChunk()
            if ended { return [] }
        }
        let limit = min(chunkLeft, sevenZipChunkSize)
        let piece: [UInt8]
        if let packedEnd = chunkPackedEnd {
            piece = try decoder.decode(upTo: limit, from: &input)
            // A chunk holds no end marker, and its packed bytes end with it.
            guard !piece.isEmpty else { throw SevenZipError.damaged(.lzma2) }
            if piece.count == chunkLeft, input.consumed != packedEnd || decoder.hasPendingMatch {
                throw SevenZipError.damaged(.lzma2)
            }
        } else {
            piece = try decoder.copyUncompressed(upTo: limit, from: &input)
        }
        chunkLeft -= piece.count
        return piece
    }

    /// Reads the next chunk's header: its control byte, sizes, and, when
    /// the control byte says so, new properties.
    private func startChunk() throws {
        let control = try input.readByte()
        if control == 0 {
            ended = true
            return
        }
        if control < 0x80 {
            // Uncompressed: 1 resets the dictionary, 2 does not.
            guard control <= 2 else { throw SevenZipError.damaged(.lzma2) }
            if control == 1 {
                decoder.resetDictionary()
                needsDictionaryReset = false
                // After a dictionary reset, the next LZMA chunk must set new
                // properties and reset the state (control 0xC0 or more), as
                // C/Lzma2Dec.c's `needInitLevel` and xz's lzma2_decoder ask.
                needsProperties = true
            }
            guard !needsDictionaryReset else { throw SevenZipError.damaged(.lzma2) }
            let size = try input.read(2)
            chunkLeft = (Int(size[0]) << 8 | Int(size[1])) + 1
            chunkPackedEnd = nil
            return
        }
        let sizes = try input.read(4)
        chunkLeft = (Int(control & 0x1F) << 16 | Int(sizes[0]) << 8 | Int(sizes[1])) + 1
        let packedSize = (Int(sizes[2]) << 8 | Int(sizes[3])) + 1
        // 0: nothing reset; 1: the state; 2: the state, with new
        // properties; 3: those and the dictionary.
        let reset = (control >> 5) & 3
        if reset == 3 {
            decoder.resetDictionary()
            needsDictionaryReset = false
        }
        guard !needsDictionaryReset else { throw SevenZipError.damaged(.lzma2) }
        if reset >= 2 {
            try decoder.setProperties(try input.readByte(), isLZMA2: true)
            needsProperties = false
        } else if reset == 1 {
            decoder.resetState()
        }
        guard !needsProperties else { throw SevenZipError.damaged(.lzma2) }
        let packedStart = input.consumed
        try decoder.startRange(from: &input)
        chunkPackedEnd = packedStart + Int64(packedSize)
    }
}
