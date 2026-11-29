import Foundation

// RAR 2.0 and 2.6 compression (unpack versions 20 and 26). Ported from
// rardecode (github.com/nwaples/rardecode v2.4.6, BSD 2-clause, Nicholas
// Waples): `decode20.go`, `decode20_lz.go`, and `decode20_audio.go`.
//
// A member is a run of blocks, each Lempel-Ziv with Huffman codes or the
// "multimedia" mode that predicts sound samples. The stream holds no end
// marker for a member: it ends when the size its header declares is out.

// MARK: - Code lengths

/// Reads RAR 2.0's code-length table (rardecode's `readCodeLengthTable20`).
private enum RAR20CodeLengths {
    /// How many symbols the table of code lengths has.
    private static let lengthSymbolCount = 19

    /// Reads one code length for each of the first `count` elements of
    /// `lengths`. Each length read is added to the one already there,
    /// modulo 16; a block that starts afresh has zeroed them first.
    static func read(into lengths: inout [UInt8], count: Int, from reader: inout RARBitReader) throws {
        var lengthLengths = [UInt8](repeating: 0, count: lengthSymbolCount)
        for index in 0..<lengthSymbolCount {
            lengthLengths[index] = UInt8(truncatingIfNeeded: try reader.readBits(4))
        }
        let lengthTable = RARHuffman(codeLengths: lengthLengths[...])

        let end = min(count, lengths.count)
        var index = 0
        // Every pass reads a symbol, so the input bounds the loop.
        while index < end {
            let symbol = try lengthTable.readSymbol(&reader)
            if symbol < 16 {
                lengths[index] = (lengths[index] &+ UInt8(symbol)) & 0x0F
                index += 1
            } else if symbol == 16 {
                // Repeat the length before, 3 to 6 times.
                guard index > 0 else { throw RARError.damaged(.lengthTable) }
                let runEnd = min(index + (try reader.readBits(2)) + 3, end)
                let value = lengths[index - 1]
                while index < runEnd {
                    lengths[index] = value
                    index += 1
                }
            } else {
                // Zeros: 3 to 10 of them for 17, 11 to 138 for 18.
                let run = symbol == 17 ? try reader.readBits(3) + 3 : try reader.readBits(7) + 11
                let runEnd = min(index + run, end)
                while index < runEnd {
                    lengths[index] = 0
                    index += 1
                }
            }
        }
    }
}

// MARK: - Lempel-Ziv blocks

/// The Lempel-Ziv half of RAR 2.0 (rardecode's `lz20Decoder`).
private struct RAR20LZ {
    private static let mainSize = 298
    private static let offsetSize = 48
    private static let lengthSize = 28
    static let tableSize = mainSize + offsetSize + lengthSize

    private var mainTable = RARHuffman()
    private var offsetTable = RARHuffman()
    private var lengthTable = RARHuffman()
    /// The last four match distances, newest first, and the last length.
    private var distances = [0, 0, 0, 0]
    private var length = 0

    /// Reads a block's tables into the member's code lengths, and builds
    /// them (rardecode's `lz20Decoder.init`).
    mutating func start(_ reader: inout RARBitReader, codeLengths: inout [UInt8]) throws {
        try RAR20CodeLengths.read(into: &codeLengths, count: Self.tableSize, from: &reader)
        mainTable.build(codeLengths: codeLengths[0..<Self.mainSize])
        offsetTable.build(codeLengths: codeLengths[Self.mainSize..<Self.mainSize + Self.offsetSize])
        lengthTable.build(codeLengths: codeLengths[Self.mainSize + Self.offsetSize..<Self.tableSize])
    }

    /// Decodes into the window until it is full, `limit` bytes are
    /// written, or the block ends (rardecode's `lz20Decoder.fill`).
    /// Returns the bytes written, and whether the block ended.
    mutating func fill(
        _ window: inout RARWindow, _ reader: inout RARBitReader, limit: Int64
    ) throws -> (written: Int64, blockEnded: Bool) {
        typealias Tables = RARLegacyLZTables
        var written: Int64 = 0
        while written < limit, !window.isFull {
            let symbol = try mainTable.readSymbol(&reader)
            switch symbol {
            case ..<256:
                window.append(UInt8(truncatingIfNeeded: symbol))
                written += 1
                continue
            case 256:
                // The last match again.
                Tables.remember(distances[0], in: &distances)
            case 257...260:
                // One of the last four distances, with a new length that
                // grows with the distance.
                let distance = distances[symbol - 257]
                Tables.remember(distance, in: &distances)
                let lengthSymbol = try lengthTable.readSymbol(&reader)
                length = 2 + (try Tables.value(
                    lengthSymbol, base: Tables.lengthBase, extraBits: Tables.lengthExtraBits, from: &reader
                ))
                if distance >= 0x101 { length += 1 + Tables.farMatchBonus(distance) }
            case 261...268:
                // A match of two bytes, near by.
                let distance = 1 + (try Tables.value(
                    symbol - 261, base: Tables.shortOffsetBase, extraBits: Tables.shortOffsetExtraBits, from: &reader
                ))
                Tables.remember(distance, in: &distances)
                length = 2
            case 269:
                return (written, true)
            default:
                // A full match: its length, then its distance.
                length = 3 + (try Tables.value(
                    symbol - 270, base: Tables.lengthBase, extraBits: Tables.lengthExtraBits, from: &reader
                ))
                let slot = try offsetTable.readSymbol(&reader)
                let distance = 1 + (try Tables.value(
                    slot, base: Tables.offsetBase, extraBits: Tables.offsetExtraBits, from: &reader
                ))
                length += Tables.farMatchBonus(distance)
                Tables.remember(distance, in: &distances)
            }
            window.copy(length: length, distance: distances[0])
            written += Int64(length)
        }
        return (written, false)
    }
}

// MARK: - Sound blocks

/// The sound mode of RAR 2.0 (rardecode's `audio20Decoder`): up to four
/// interleaved channels, each byte coded as its difference from a
/// prediction that adapts every 32 bytes.
private struct RAR20Audio {
    /// The symbols of a channel's table: 256 differences and an end mark.
    static let tableSize = 257
    static let maxChannels = 4

    /// One channel's predictor (rardecode's `audioVar`).
    private struct Channel {
        var weights = [0, 0, 0, 0, 0]
        var deltas = [0, 0, 0, 0]
        var lastDelta = 0
        var errors = [Int](repeating: 0, count: 11)
        var byteCount = 0
        var lastByte = 0
    }

    private var channelCount = 1
    private var currentChannel = 0
    /// The last channel's last difference, which the next channel's
    /// prediction uses.
    private var channelDelta = 0
    private var tables = [RARHuffman](repeating: RARHuffman(), count: maxChannels)
    private var channels = [Channel](repeating: Channel(), count: maxChannels)

    /// Forgets every channel's history, for a member that starts afresh.
    mutating func reset() {
        self = RAR20Audio()
    }

    /// Reads a block's channel count and tables (rardecode's
    /// `audio20Decoder.init`).
    mutating func start(_ reader: inout RARBitReader, codeLengths: inout [UInt8]) throws {
        channelCount = try reader.readBits(2) + 1
        if currentChannel >= channelCount { currentChannel = 0 }
        try RAR20CodeLengths.read(into: &codeLengths, count: Self.tableSize * channelCount, from: &reader)
        for channel in 0..<channelCount {
            tables[channel].build(codeLengths: codeLengths[channel * Self.tableSize..<(channel + 1) * Self.tableSize])
        }
    }

    /// Decodes into the window until it is full, `limit` bytes are
    /// written, or the block ends (rardecode's `audio20Decoder.fill`).
    mutating func fill(
        _ window: inout RARWindow, _ reader: inout RARBitReader, limit: Int64
    ) throws -> (written: Int64, blockEnded: Bool) {
        var written: Int64 = 0
        while written < limit, !window.isFull {
            let symbol = try tables[currentChannel].readSymbol(&reader)
            if symbol == 256 { return (written, true) }
            window.append(decode(difference: symbol))
            written += 1
            currentChannel = (currentChannel + 1) % channelCount
        }
        return (written, false)
    }

    /// The byte a coded difference stands for in the current channel, and
    /// the predictor's update (rardecode's `audio20Decoder.decode`).
    private mutating func decode(difference: Int) -> UInt8 {
        var channel = channels[currentChannel]
        defer { channels[currentChannel] = channel }
        channel.byteCount += 1
        channel.deltas[3] = channel.deltas[2]
        channel.deltas[2] = channel.deltas[1]
        channel.deltas[1] = channel.lastDelta - channel.deltas[0]
        channel.deltas[0] = channel.lastDelta

        var predicted = 8 * channel.lastByte + channel.weights[4] * channelDelta
        for term in 0..<4 { predicted += channel.weights[term] * channel.deltas[term] }
        predicted = (predicted >> 3) & 0xFF
        let byte = predicted - difference

        // How well each change to a weight would have predicted.
        let scaled = Int(Int8(truncatingIfNeeded: difference)) << 3
        channel.errors[0] += abs(scaled)
        for term in 0..<5 {
            let delta = term < 4 ? channel.deltas[term] : channelDelta
            channel.errors[1 + 2 * term] += abs(scaled - delta)
            channel.errors[2 + 2 * term] += abs(scaled + delta)
        }

        channelDelta = Int(Int8(truncatingIfNeeded: byte - channel.lastByte))
        channel.lastDelta = channelDelta
        channel.lastByte = byte

        if channel.byteCount & 0x1F == 0 {
            // Make the one change that predicted best, if any beat no
            // change.
            var best = 0
            for candidate in 1..<channel.errors.count where channel.errors[candidate] < channel.errors[best] {
                best = candidate
            }
            for candidate in channel.errors.indices { channel.errors[candidate] = 0 }
            if best > 0 {
                let weight = (best - 1) / 2
                if (best - 1) % 2 == 0 {
                    if channel.weights[weight] >= -16 { channel.weights[weight] -= 1 }
                } else if channel.weights[weight] < 16 {
                    channel.weights[weight] += 1
                }
            }
        }
        return UInt8(truncatingIfNeeded: byte)
    }
}

// MARK: - The decoder

/// The decoder for RAR 2.0 and 2.6 members (rardecode's `decoder20`).
final class RAR20Decoder: RARDecoder {
    private var reader = RARBitReader([])
    /// The unpacked bytes the member still has to give.
    private var bytesLeft: Int64 = 0
    /// Whether the current block's header is read.
    private var isInBlock = false
    private var blockIsAudio = false
    /// The code lengths of every table, kept because a block may give its
    /// lengths as changes to the block's before.
    private var codeLengths = [UInt8](repeating: 0, count: RAR20Audio.tableSize * RAR20Audio.maxChannels)
    private var lz = RAR20LZ()
    private var audio = RAR20Audio()

    /// Starts a member (rardecode's `decoder20.init`). A member that
    /// continues a solid run keeps the tables and an unfinished block.
    func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        reader = RARBitReader(packed)
        // The stream has no end marker, so a member with no declared size
        // runs until its packed bytes do.
        bytesLeft = unpackedSize >= 0 ? unpackedSize : .max
        if reset {
            isInBlock = false
            blockIsAudio = false
            audio.reset()
            for index in codeLengths.indices { codeLengths[index] = 0 }
        }
    }

    /// Decodes into the window until it is full or the member's bytes are
    /// out (rardecode's `decoder20.fill`). Every pass of the loop reads
    /// input, so it ends.
    func fill(_ window: inout RARWindow) throws {
        while bytesLeft > 0, !window.isFull {
            if !isInBlock { try readBlockHeader() }
            let (written, blockEnded) = blockIsAudio
                ? try audio.fill(&window, &reader, limit: bytesLeft)
                : try lz.fill(&window, &reader, limit: bytesLeft)
            bytesLeft -= written
            if blockEnded { isInBlock = false }
        }
        if bytesLeft <= 0 { throw RARError.endOfInput }
    }

    /// Reads a block's two flag bits (sound or not, keep the old lengths
    /// or not) and its tables (rardecode's `readBlockHeader`).
    private func readBlockHeader() throws {
        blockIsAudio = try reader.readBits(1) > 0
        if try reader.readBits(1) == 0 {
            for index in codeLengths.indices { codeLengths[index] = 0 }
        }
        if blockIsAudio {
            try audio.start(&reader, codeLengths: &codeLengths)
        } else {
            try lz.start(&reader, codeLengths: &codeLengths)
        }
        isInBlock = true
    }
}
