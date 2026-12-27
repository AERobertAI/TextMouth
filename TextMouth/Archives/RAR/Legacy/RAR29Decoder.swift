import Foundation
import TextMouthBase

// RAR 2.9 compression (RAR 3 and 4, unpack version 29). Ported from
// rardecode (github.com/nwaples/rardecode v2.4.6, BSD 2-clause, Nicholas
// Waples): `decode29.go`, `decode29_lz.go`, and `decode29_ppm.go`.
//
// A member is a run of blocks. Each block is either Lempel-Ziv with
// Huffman codes or PPMd, and either kind may carry filter programs for
// the stretch of output that follows.

// MARK: - What a block reader stops for

/// Why a block's reader stopped before the window was full.
private enum RAR29Stop {
    /// The window is full; there is more of the block to read.
    case windowFull
    /// A filter's data, to parse and queue.
    case filter([UInt8])
    /// The block ended; another block follows in this member.
    case endOfBlock
    /// The member ended; the block carries on in the next solid member.
    case endOfFile
    /// The block and the member both ended.
    case endOfBlockAndFile
}

// MARK: - Tables shared with RAR 2.0

/// The length and distance tables of RAR 2.0 and 2.9 (rardecode's
/// `lengthBase`, `offsetBase`, and the rest in `decode29_lz.go`). RAR 2.0
/// uses the first 48 distance slots.
package enum RARLegacyLZTables {
    package static let lengthBase = [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224
    ]
    package static let lengthExtraBits = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5
    ]
    package static let offsetBase = [
        0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048, 3072,
        4096, 6144, 8192, 12288, 16384, 24576, 32768, 49152, 65536, 98304, 131072, 196608, 262144, 327680,
        393216, 458752, 524288, 589824, 655360, 720896, 786432, 851968, 917504, 983040, 1048576, 1310720,
        1572864, 1835008, 2097152, 2359296, 2621440, 2883584, 3145728, 3407872, 3670016, 3932160
    ]
    package static let offsetExtraBits = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14,
        15, 15, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18,
        18, 18
    ]
    package static let shortOffsetBase = [0, 4, 8, 16, 32, 64, 128, 192]
    package static let shortOffsetExtraBits = [2, 2, 3, 4, 5, 6, 6, 6]

    /// A table's base value for `symbol` plus the extra bits it calls for,
    /// read from `reader`. A symbol outside the table is damage.
    package static func value(
        _ symbol: Int, base: [Int], extraBits: [Int], from reader: inout RARBitReader
    ) throws -> Int {
        guard symbol >= 0, symbol < base.count else { throw RARError.damaged(.compressedData) }
        let bits = extraBits[symbol]
        return base[symbol] + (bits > 0 ? try reader.readBits(bits) : 0)
    }

    /// Moves a history of four distances down one place and puts
    /// `distance` first.
    package static func remember(_ distance: Int, in history: inout [Int]) {
        history.removeLast()
        history.insert(distance, at: 0)
    }

    /// The extra length a far match carries in both versions: one byte
    /// past 8 KB, and another past 256 KB.
    package static func farMatchBonus(_ distance: Int) -> Int {
        distance >= 0x40000 ? 2 : (distance >= 0x2000 ? 1 : 0)
    }

    /// Whether a member that ends by its declared size (RAR 1.5 and 2.0,
    /// which have no end marker) is wholly written, so its decoder may say
    /// so with `endOfInput`. A last match that reached the window's end
    /// leaves its rest to be written after the window wraps, and RAR 1.5
    /// may owe zeros the same way; while the window is full, the decoder
    /// returns instead, so the unpacker wraps it and asks again.
    package static func memberHasEnded(bytesLeft: Int64, window: RARWindow) -> Bool {
        bytesLeft <= 0 && !window.isFull
    }

    /// Reads the length that prefixes a filter's data (the same in LZ and
    /// PPMd blocks): the low three bits of `flags`, or the byte or two
    /// that `next` supplies when those bits say so.
    package static func filterDataLength(flags: UInt8, next: () throws -> UInt8) rethrows -> Int {
        let short = Int(flags & 7) + 1
        switch short {
        case 7:
            return Int(try next()) + 7
        case 8:
            let high = Int(try next())
            return high << 8 | Int(try next())
        default:
            return short
        }
    }
}

// MARK: - Lempel-Ziv blocks

/// The Lempel-Ziv half of RAR 2.9 (rardecode's `lz29Decoder`).
private struct RAR29LZ {
    private static let mainSize = 299
    private static let offsetSize = 60
    private static let lowOffsetSize = 17
    private static let lengthSize = 28
    private static let tableSize = mainSize + offsetSize + lowOffsetSize + lengthSize

    /// The code lengths of the four tables, kept because a block may give
    /// its lengths as changes to the block's before.
    private var codeLengths = [UInt8](repeating: 0, count: tableSize)
    private var mainTable = RARHuffman()
    private var offsetTable = RARHuffman()
    private var lowOffsetTable = RARHuffman()
    private var lengthTable = RARHuffman()

    /// The last four match distances, newest first, and the last length.
    private var distances = [0, 0, 0, 0]
    private var length = 0
    /// The last low four bits of a far distance, and how many more
    /// matches reuse them.
    private var lowOffset = 0
    private var lowOffsetRepeats = 0

    /// Forgets the history, for a member that starts afresh.
    mutating func reset() {
        distances = [0, 0, 0, 0]
        length = 0
        for index in codeLengths.indices { codeLengths[index] = 0 }
    }

    /// Reads a block's tables (rardecode's `lz29Decoder.init`).
    mutating func start(_ reader: inout RARBitReader) throws {
        lowOffset = 0
        lowOffsetRepeats = 0
        let keepsOldTable = try reader.readBits(1) > 0
        try RARCodeLengths.read(into: &codeLengths, from: &reader, addingToOld: keepsOldTable)

        var start = 0
        /// The next `count` code lengths.
        func next(_ count: Int) -> ArraySlice<UInt8> {
            defer { start += count }
            return codeLengths[start..<start + count]
        }
        mainTable.build(codeLengths: next(Self.mainSize))
        offsetTable.build(codeLengths: next(Self.offsetSize))
        lowOffsetTable.build(codeLengths: next(Self.lowOffsetSize))
        lengthTable.build(codeLengths: next(Self.lengthSize))
    }

    /// Decodes into the window until it is full or the block has something
    /// else to say (rardecode's `lz29Decoder.fill`).
    mutating func fill(_ window: inout RARWindow, _ reader: inout RARBitReader) throws -> RAR29Stop {
        typealias Tables = RARLegacyLZTables
        while !window.isFull {
            let symbol = try mainTable.readSymbol(&reader)
            switch symbol {
            case ..<256:
                window.append(UInt8(truncatingIfNeeded: symbol))
                continue
            case 256:
                return try readEndOfBlock(&reader)
            case 257:
                return .filter(try readFilterData(&reader))
            case 258:
                // The last match again.
                break
            case 259...262:
                // One of the last four distances, with a new length.
                let index = symbol - 259
                let distance = distances.remove(at: index)
                distances.insert(distance, at: 0)
                let lengthSymbol = try lengthTable.readSymbol(&reader)
                length = 2 + (try Tables.value(
                    lengthSymbol, base: Tables.lengthBase, extraBits: Tables.lengthExtraBits, from: &reader
                ))
            case 263...270:
                // A match of two bytes, near by.
                let distance = 1 + (try Tables.value(
                    symbol - 263, base: Tables.shortOffsetBase, extraBits: Tables.shortOffsetExtraBits, from: &reader
                ))
                Tables.remember(distance, in: &distances)
                length = 2
            default:
                try readMatch(lengthSymbol: symbol - 271, &reader)
            }
            window.copy(length: length, distance: distances[0])
        }
        return .windowFull
    }

    /// Reads a full match: its length from the main symbol, then its
    /// distance (rardecode's `decodeOffset`).
    private mutating func readMatch(lengthSymbol: Int, _ reader: inout RARBitReader) throws {
        typealias Tables = RARLegacyLZTables
        length = 3 + (try Tables.value(
            lengthSymbol, base: Tables.lengthBase, extraBits: Tables.lengthExtraBits, from: &reader
        ))

        let slot = try offsetTable.readSymbol(&reader)
        guard slot < Tables.offsetBase.count else { throw RARError.damaged(.compressedData) }
        var distance = Tables.offsetBase[slot] + 1
        let bits = Tables.offsetExtraBits[slot]
        if bits >= 4 {
            // The high extra bits are plain; the low four have a table of
            // their own, and may repeat.
            if bits > 4 { distance += try reader.readBits(bits - 4) << 4 }
            if lowOffsetRepeats > 0 {
                lowOffsetRepeats -= 1
                distance += lowOffset
            } else {
                let low = try lowOffsetTable.readSymbol(&reader)
                if low == 16 {
                    lowOffsetRepeats = 15
                    distance += lowOffset
                } else {
                    distance += low
                    lowOffset = low
                }
            }
        } else if bits > 0 {
            distance += try reader.readBits(bits)
        }

        length += Tables.farMatchBonus(distance)
        Tables.remember(distance, in: &distances)
    }

    /// Reads what follows the end marker (rardecode's `readEndOfBlock`).
    private func readEndOfBlock(_ reader: inout RARBitReader) throws -> RAR29Stop {
        if try reader.readBits(1) > 0 { return .endOfBlock }
        return try reader.readBits(1) > 0 ? .endOfBlockAndFile : .endOfFile
    }

    /// Reads a filter's data: a flags byte, then the bytes it counts
    /// (rardecode's `lz29Decoder.readFilterData`).
    private func readFilterData(_ reader: inout RARBitReader) throws -> [UInt8] {
        let flags = UInt8(truncatingIfNeeded: try reader.readBits(8))
        let count = try RARLegacyLZTables.filterDataLength(flags: flags) {
            UInt8(truncatingIfNeeded: try reader.readBits(8))
        }
        var data = [flags]
        data += try reader.readBytes(count)
        return data
    }
}

// MARK: - PPMd blocks

/// The PPMd half of RAR 2.9 (rardecode's `ppm29Decoder`): the model's
/// bytes, with an escape byte that marks matches, filters, and the end.
private struct RAR29PPM {
    private var model: PPMdModel<RARRangeDecoder>
    /// The byte that says "a command follows", until a block names another.
    private var escape: UInt8 = 2

    /// A reader whose model accepts streams that declare up to
    /// `memoryLimitMegabytes` of memory.
    init(memoryLimitMegabytes: Int) {
        model = PPMdModel(memoryLimitMegabytes: memoryLimitMegabytes)
    }

    /// Goes back to the first escape byte, for a member that starts afresh.
    mutating func reset() {
        escape = 2
    }

    /// Reads a block's header and starts the model on it (rardecode's
    /// `ppm29Decoder.init`). The seven bits hold the order and two flags.
    mutating func start(_ reader: inout RARBitReader) throws {
        let flags = try reader.readBits(7)
        let resetsModel = flags & 0x20 != 0
        var megabytes = 0
        if resetsModel { megabytes = Int(try reader.readByte()) + 1 }
        if flags & 0x40 != 0 { escape = try reader.readByte() }
        var order = (flags & 0x1F) + 1
        if order > 16 { order = 16 + (order - 16) * 3 }
        try model.start(from: &reader, reset: resetsModel, maxOrder: order, megabytes: megabytes)
    }

    /// Decodes into the window until it is full or the block has something
    /// else to say (rardecode's `ppm29Decoder.fill`).
    mutating func fill(_ window: inout RARWindow, _ reader: inout RARBitReader) throws -> RAR29Stop {
        while !window.isFull {
            let byte = try model.decodeByte(from: &reader)
            guard byte == escape else {
                window.append(byte)
                continue
            }
            switch try model.decodeByte(from: &reader) {
            case 0:
                return .endOfBlock
            case 2:
                return .endOfBlockAndFile
            case 3:
                return .filter(try readFilterData(&reader))
            case 4:
                // A match: three bytes of distance, one of length.
                var distance = 0
                for _ in 0..<3 { distance = distance << 8 | Int(try model.decodeByte(from: &reader)) }
                let length = Int(try model.decodeByte(from: &reader))
                window.copy(length: length + 32, distance: distance + 2)
            case 5:
                // A run of the last byte.
                let length = Int(try model.decodeByte(from: &reader))
                window.copy(length: length + 4, distance: 1)
            default:
                // The escape byte itself.
                window.append(escape)
            }
        }
        return .windowFull
    }

    /// Reads a filter's data through the model (rardecode's
    /// `ppm29Decoder.readFilterData`).
    private mutating func readFilterData(_ reader: inout RARBitReader) throws -> [UInt8] {
        let flags = try model.decodeByte(from: &reader)
        let count = try RARLegacyLZTables.filterDataLength(flags: flags) {
            try model.decodeByte(from: &reader)
        }
        var data = [flags]
        data.reserveCapacity(count + 1)
        for _ in 0..<count { data.append(try model.decodeByte(from: &reader)) }
        return data
    }
}

// MARK: - The decoder

/// The decoder for RAR 2.9 members (rardecode's `decoder29`).
package final class RAR29Decoder: RARDecoder {
    /// The longest filter program (rardecode's `maxCodeSize`).
    private static let maxProgramSize = 0x10000
    /// The most programs one stream may define (rardecode's
    /// `maxUniqueFilters`).
    private static let maxPrograms = 1024
    /// The most code the stream's programs may hold at once: four of the
    /// longest. RAR's six standard programs, 1,025 of them, fit with room
    /// to spare; a program for the machine parses to a command of about
    /// 40 bytes for every 6 bits of its code, so without this cap 1,025
    /// long ones, which PPMd can code in a few kilobytes, would hold
    /// gigabytes. RAR itself never wrote a program of its own.
    package static let maxHeldProgramCode = 4 * maxProgramSize

    private var reader = RARBitReader([])
    /// Whether the current block's header is read.
    private var isInBlock = false
    private var blockIsPPM = false
    /// Whether the member's end marker has been read.
    private var memberEnded = false

    /// The programs the stream has defined, the one in use, and the
    /// stretch length each last ran over.
    private var filters: [RAR3Filter] = []
    private var filterNumber = 0
    private var filterLengths: [Int] = []
    /// The bytes of code the programs in `filters` hold together, and with
    /// them the machine's programs forgotten since the run began
    /// (`machineProgramCode`).
    private var heldProgramCode = 0
    /// The bytes of code of every program for the machine defined since the
    /// run began. A filter waiting in the window's queue keeps its program,
    /// parsed, after the stream has forgotten it, so forgetting gives none
    /// of this back: without it a stream that forgets its programs before
    /// each new one could keep 8,192 of the longest waiting, gigabytes of
    /// parsed commands. RAR's standard programs hold no commands and are
    /// not counted here, so a stream RAR wrote may forget and define them
    /// for as long as it likes.
    private var machineProgramCode = 0
    /// The machine commands the programs may still run: the archive's
    /// budget, shared by every decoder it makes (`RARVMBudget`).
    private let budget: RARVMBudget
    /// How many commands that is, for the tests.
    package var commandsLeft: Int { budget.commandsLeft }

    private var lz = RAR29LZ()
    private var ppm: RAR29PPM
    /// Whether RAR's six standard programs run as Swift, not in the machine.
    private let recognizesStandardFilters: Bool

    /// Only corpus tests supply a list to record definitions. An archive
    /// can keep defining programs long after it has forgotten earlier ones.
    package var definedFilters: [RAR3Filter.Standard?]?

    /// A decoder.
    ///
    /// - Parameters:
    ///   - ppmMemoryLimitMegabytes: the most model memory a PPMd block may
    ///     declare; a block that declares more is refused before any of it
    ///     is allocated.
    ///   - recognizesStandardFilters: false runs every filter program in
    ///     the machine, for the tests.
    ///   - budget: the machine commands its programs may run, which the
    ///     archive shares among its decoders; a new one by default.
    package init(
        ppmMemoryLimitMegabytes: Int = PPMd.memoryLimitMegabytes,
        recognizesStandardFilters: Bool = true,
        budget: RARVMBudget = RARVMBudget()
    ) {
        ppm = RAR29PPM(memoryLimitMegabytes: ppmMemoryLimitMegabytes)
        self.recognizesStandardFilters = recognizesStandardFilters
        self.budget = budget
    }

    /// Starts a member (rardecode's `decoder29.init`). A member that
    /// continues a solid run keeps the tables, the model, the programs,
    /// and even an unfinished block. A member starts with no machine
    /// commands of its own: its programs draw on the budget, which its
    /// bytes earn more of as they are decoded (`fill`).
    package func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        reader = RARBitReader(packed)
        memberEnded = false
        if reset {
            // The window drops its queue with the run, and the queue's
            // filters their programs.
            machineProgramCode = 0
            forgetFilters()
            lz.reset()
            ppm.reset()
            isInBlock = false
        }
    }

    /// Decodes into the window (rardecode's `decoder29.fill`). Every pass
    /// of the loop reads input or fills the window, so it ends. The bytes
    /// it decodes earn the programs their commands, however the call ends.
    package func fill(_ window: inout RARWindow) throws {
        guard !memberEnded else { throw RARError.endOfInput }
        let written = window.writeIndex
        defer { budget.earn(forBytes: window.writeIndex - written) }
        while !window.isFull {
            if !isInBlock { try readBlockHeader() }
            let stop = blockIsPPM ? try ppm.fill(&window, &reader) : try lz.fill(&window, &reader)
            switch stop {
            case .windowFull:
                return
            case .filter(let data):
                try queueFilter(data, in: &window)
            case .endOfBlock:
                isInBlock = false
            case .endOfFile:
                memberEnded = true
                throw RARError.endOfInput
            case .endOfBlockAndFile:
                memberEnded = true
                isInBlock = false
                throw RARError.endOfInput
            }
        }
    }

    /// Reads a block's first bit, which names its kind, and the header of
    /// that kind (rardecode's `readBlockHeader`).
    private func readBlockHeader() throws {
        // A block may decode to no byte at all, so a stream of such blocks
        // gives the unpacker nothing to pass on, and its sink no chance to
        // stop: the import's cancellation is asked here, once a block.
        try ImportCancellation.throwIfCancelled()
        reader.alignToByte()
        blockIsPPM = try reader.readBits(1) > 0
        if blockIsPPM {
            try ppm.start(&reader)
        } else {
            try lz.start(&reader)
        }
        isInBlock = true
    }

    /// Drops every program, as a stream may ask. The machine's programs
    /// still count: a waiting filter may hold each of them yet
    /// (`machineProgramCode`).
    private func forgetFilters() {
        filters = []
        filterNumber = 0
        filterLengths = []
        heldProgramCode = machineProgramCode
    }

    /// Parses a filter's data and queues the filter over the output to
    /// come (rardecode's `parseVMFilter`). The data is hostile: whatever
    /// it lacks or overstates is `damaged(.filter)`, never the member's
    /// end, and programs past `maxHeldProgramCode` are `tooLarge(.filters)`.
    private func queueFilter(_ data: [UInt8], in window: inout RARWindow) throws {
        guard let flags = data.first else { throw RARError.damaged(.filter) }
        var bits = RARBitReader(Array(data.dropFirst()))
        do {
            // Which program: a number one past the last defines a new one.
            if flags & 0x80 != 0 {
                let number = Int(try bits.readRAR3UInt32())
                if number == 0 {
                    forgetFilters()
                } else {
                    guard number - 1 <= Self.maxPrograms, number - 1 <= filters.count else {
                        throw RARError.damaged(.filter)
                    }
                }
                filterNumber = max(number - 1, 0)
            }

            // Where the stretch starts, counted from the write index.
            var offset = try bits.readRAR3UInt32()
            if flags & 0x40 != 0 { offset &+= 258 }

            // How long it is: given, or as this program's last. (The
            // lengths list runs one ahead of the programs, as rardecode's
            // does, so a new program starts with the length of the one
            // defined before it.)
            if filterNumber == filterLengths.count { filterLengths.append(0) }
            guard filterNumber < filterLengths.count else { throw RARError.damaged(.filter) }
            if flags & 0x20 != 0 { filterLengths[filterNumber] = Int(try bits.readRAR3UInt32()) }
            let length = filterLengths[filterNumber]

            // The registers the stream sets, by a mask of seven bits.
            var registers = [UInt32?](repeating: nil, count: 7)
            if flags & 0x10 != 0 {
                let mask = try bits.readBits(7)
                for index in 0..<7 where mask & (1 << index) != 0 {
                    registers[index] = try bits.readRAR3UInt32()
                }
            }

            // A new program's code.
            if filterNumber == filters.count {
                let code = try Self.readProgramCode(&bits)
                heldProgramCode += code.count
                guard heldProgramCode <= Self.maxHeldProgramCode else { throw RARError.tooLarge(.filters) }
                let filter = try RAR3Filter(code: code, recognizingStandard: recognizesStandardFilters)
                if filter.standard == nil { machineProgramCode += code.count }
                filters.append(filter)
                definedFilters?.append(filter.standard)
                filterLengths.append(length)
            }

            // Only the machine uses a run's global data. A standard
            // filter still has to read it to detect a short record.
            let filter = filters[filterNumber]
            var global: [UInt8] = []
            if flags & 0x08 != 0 {
                let count = Int(try bits.readRAR3UInt32())
                guard count <= RARVM.globalSize - RARVM.fixedGlobalSize else { throw RARError.damaged(.filter) }
                let supplied = try bits.readBytes(count)
                if filter.standard == nil { global = supplied }
            }

            try window.queueFilter(offset: Int(offset), length: length, globalBytes: global.count) { [budget] bytes, position in
                try filter.apply(registers: registers, global: global, to: &bytes, position: position, budget: budget)
            }
        } catch RARError.endOfInput {
            throw RARError.damaged(.filter)
        }
    }

    /// Reads a program's code and verifies its checksum byte, the XOR of
    /// the rest (rardecode's `readVMCode`).
    private static func readProgramCode(_ bits: inout RARBitReader) throws -> [UInt8] {
        let count = Int(try bits.readRAR3UInt32())
        guard count > 0, count <= maxProgramSize else { throw RARError.damaged(.filter) }
        let code = try bits.readBytes(count)
        var checksum: UInt8 = 0
        for byte in code.dropFirst() { checksum ^= byte }
        guard checksum == code[0] else { throw RARError.damaged(.filter) }
        return code
    }
}
