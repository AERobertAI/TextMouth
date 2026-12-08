import Foundation

// RAR 1.5 compression (unpack version 15), which rardecode does not read.
//
// This file is a Swift port of the RAR 1.5 decoder in rars
// (github.com/bitplane/rars, `crates/rars/src/codec/rar13.rs`, the
// `Reader15State` type), changed: rewritten in Swift over TextMouth's own
// bit reader and window, without rars' salvage and streaming paths.
//
// rars is licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License. You may
// obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
// WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
// License for the specific language governing permissions and limitations
// under the License. The apps carry the License as Licenses/rars/COPYING.
//
// The format: a member is a run of steps, each a literal byte or a match,
// chosen by flag bits. Literals, flags, and far distances are coded by
// their place in a table that moves the values in use toward its front;
// lengths and places are coded by fixed prefix codes. The stream holds no
// end marker: a member ends when the size its header declares is out.

// MARK: - Fixed codes

/// One of RAR 1.5's fixed prefix codes: the left-aligned 16-bit value
/// below which each code length ends, and the number its first code of
/// each length stands for (rars' `DEC_…` and `POS_…` tables).
private struct RAR15Code {
    /// The length of the shortest code.
    let shortestLength: Int
    let limits: [Int]
    let firstValues: [Int]

    static let length1 = RAR15Code(
        shortestLength: 2,
        limits: [0x8000, 0xA000, 0xC000, 0xD000, 0xE000, 0xEA00, 0xEE00, 0xF000, 0xF200, 0xF200, 0xFFFF],
        firstValues: [0, 0, 0, 2, 3, 5, 7, 11, 16, 20, 24, 32, 32]
    )
    static let length2 = RAR15Code(
        shortestLength: 3,
        limits: [0xA000, 0xC000, 0xD000, 0xE000, 0xEA00, 0xEE00, 0xF000, 0xF200, 0xF240, 0xFFFF],
        firstValues: [0, 0, 0, 0, 5, 7, 9, 13, 18, 22, 26, 34, 36]
    )
    static let place0 = RAR15Code(
        shortestLength: 4,
        limits: [0x8000, 0xC000, 0xE000, 0xF200, 0xF200, 0xF200, 0xF200, 0xF200, 0xFFFF],
        firstValues: [0, 0, 0, 0, 0, 8, 16, 24, 33, 33, 33, 33, 33]
    )
    static let place1 = RAR15Code(
        shortestLength: 5,
        limits: [0x2000, 0xC000, 0xE000, 0xF000, 0xF200, 0xF200, 0xF7E0, 0xFFFF],
        firstValues: [0, 0, 0, 0, 0, 0, 4, 44, 60, 76, 80, 80, 127]
    )
    static let place2 = RAR15Code(
        shortestLength: 5,
        limits: [0x1000, 0x2400, 0x8000, 0xC000, 0xFA00, 0xFFFF, 0xFFFF, 0xFFFF],
        firstValues: [0, 0, 0, 0, 0, 0, 2, 7, 53, 117, 233, 0, 0]
    )
    static let place3 = RAR15Code(
        shortestLength: 6,
        limits: [0x0800, 0x2400, 0xEE00, 0xFE80, 0xFFFF, 0xFFFF, 0xFFFF],
        firstValues: [0, 0, 0, 0, 0, 0, 0, 2, 16, 218, 251, 0, 0]
    )
    static let place4 = RAR15Code(
        shortestLength: 8,
        limits: [0xFF00, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF],
        firstValues: [0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 0, 0, 0]
    )
}

/// A table of 256 values ordered by use: each entry's high byte is the
/// value and its low byte counts its uses, and a value moves forward as
/// its count grows (rars' `ch_set` and `n_to_pl` pairs).
private struct RAR15PlaceTable {
    var entries = [Int](repeating: 0, count: 256)
    /// For each use count, the place where entries of that count start.
    var firstPlaces = [Int](repeating: 0, count: 256)

    /// Starts every count again in eight ranks of 32 (rars' `corr_huff`).
    mutating func renumber() {
        for place in 0..<256 {
            entries[place] = (entries[place] & ~0xFF) | (7 - place / 32)
        }
        for index in firstPlaces.indices { firstPlaces[index] = 0 }
        for rank in 0...6 { firstPlaces[rank] = (7 - rank) * 32 }
    }

    /// Counts a use of the entry at `place`, moves it forward past the
    /// entries with fewer uses, and returns its value. An entry already
    /// used `maxCount` times has the table renumbered first, after which
    /// every count is under 8, so the second pass always ends the loop.
    mutating func use(place: Int, maxCount: Int) -> Int {
        let place = place & 0xFF
        var entry = 0
        var newPlace = 0
        for _ in 0..<2 {
            entry = entries[place]
            newPlace = firstPlaces[entry & 0xFF]
            firstPlaces[entry & 0xFF] = (newPlace + 1) & 0xFF
            guard entry & 0xFF >= maxCount else { break }
            renumber()
        }
        entries[place] = entries[newPlace]
        entries[newPlace] = entry + 1
        return entry >> 8
    }
}

// MARK: - The decoder

/// The decoder for RAR 1.5 members (rars' `Reader15State`).
package final class RAR15Decoder: RARDecoder {
    /// A distance that names no byte: the history's value before any
    /// match. A copy from it writes zeros.
    private static let noDistance = Int(UInt32.max)
    /// The farthest a match may reach back.
    private static let windowReach = 0x10000
    /// Zero bytes added after the packed bytes, so a step that starts on
    /// real bits may read on past them, as the format expects.
    private static let padding = 16

    private static let shortLengths1 = [1, 3, 4, 4, 5, 6, 7, 8, 8, 4, 4, 5, 6, 6, 4, 0]
    private static let shortPrefixes1 = [
        0x00, 0xA0, 0xD0, 0xE0, 0xF0, 0xF8, 0xFC, 0xFE, 0xFF, 0xC0, 0x80, 0x90, 0x98, 0x9C, 0xB0
    ]
    private static let shortLengths2 = [2, 3, 3, 3, 4, 4, 5, 6, 6, 4, 4, 5, 6, 6, 4, 0]
    private static let shortPrefixes2 = [
        0x00, 0x40, 0x60, 0xA0, 0xD0, 0xE0, 0xF0, 0xF8, 0xFC, 0xC0, 0x80, 0x90, 0x98, 0x9C, 0xB0
    ]

    private var reader = RARBitReader([])
    /// The packed bits not yet read, without the padding.
    private var bitsLeft = 0
    /// The unpacked bytes the member still has to give.
    private var bytesLeft: Int64 = 0
    /// Zeros owed to the window, which was full when they were due.
    private var owedZeros = 0

    /// The literals, the near distances, the far distances' high bytes,
    /// and the flag bytes, each ordered by use.
    private var literals = RAR15PlaceTable()
    private var nearDistances = [Int](repeating: 0, count: 256)
    private var farDistances = RAR15PlaceTable()
    private var flagBytes = RAR15PlaceTable()

    /// Running averages that choose among the fixed codes.
    private var averagePlace = 0
    private var averagePlaceFar = 0
    private var averageLength1 = 0
    private var averageLength2 = 0
    private var averageLength3 = 0
    /// The distance from which a match counts as far.
    private var farThreshold = 0
    /// How literals and matches have balanced lately.
    private var literalWeight = 0
    private var matchWeight = 0
    /// Literals in a row, which lead into the literal run mode.
    private var literalRun = 0
    /// Flips the length of one short-match code.
    private var shortCodeToggle = 0
    /// Whether a run of literals is being read without flag bits.
    private var inLiteralRun = false
    /// Repeats of the last match in a row.
    private var repeatCount = 0
    /// The current flag byte, shifted as its bits are used, and how many
    /// are left; -2 before a member's first.
    private var flagBuffer = 0
    private var flagsLeft = -2
    /// The last four match distances, as a ring, and the last match.
    private var oldDistances = [Int](repeating: RAR15Decoder.noDistance, count: 4)
    private var oldDistanceIndex = 0
    private var lastDistance = RAR15Decoder.noDistance
    private var lastLength = 0

    package init() {
        resetTables()
    }

    /// Starts a member (rars' `init_member`). A member that continues a
    /// solid run keeps the tables and averages.
    package func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        reader = RARBitReader(packed + [UInt8](repeating: 0, count: Self.padding))
        bitsLeft = packed.count * 8
        bytesLeft = unpackedSize >= 0 ? unpackedSize : .max
        owedZeros = 0
        flagsLeft = -2
        flagBuffer = 0
        inLiteralRun = false
        repeatCount = 0
        if reset { resetTables() }
    }

    /// Decodes into the window until it is full, the member's bytes are
    /// out, or its packed bits are (rars' `decode_loop_until`). Every step
    /// reads at least one bit, so the loop ends.
    package func fill(_ window: inout RARWindow) throws {
        writeOwedZeros(&window)
        while bytesLeft > 0, !window.isFull {
            // A step may read on into the padding, but not start in it.
            guard bitsLeft > 0 else { throw RARError.endOfInput }
            try step(&window)
        }
        if RARLegacyLZTables.memberHasEnded(bytesLeft: bytesLeft, window: window) { throw RARError.endOfInput }
    }

    /// Puts every table and average back to its start (rars'
    /// `reset_non_solid` and `init_huff`).
    private func resetTables() {
        averagePlaceFar = 0
        averageLength1 = 0
        averageLength2 = 0
        averageLength3 = 0
        literalRun = 0
        shortCodeToggle = 0
        averagePlace = 0x3500
        farThreshold = 0x2001
        literalWeight = 0x80
        matchWeight = 0x80
        oldDistances = [Int](repeating: Self.noDistance, count: 4)
        oldDistanceIndex = 0
        lastDistance = Self.noDistance
        lastLength = 0

        literals = RAR15PlaceTable()
        farDistances = RAR15PlaceTable()
        flagBytes = RAR15PlaceTable()
        for value in 0..<256 {
            literals.entries[value] = value << 8
            farDistances.entries[value] = value << 8
            nearDistances[value] = value
            flagBytes.entries[value] = ((256 - value) & 0xFF) << 8
        }
        farDistances.renumber()
    }

    // MARK: Bits

    /// The next 16 bits, left where they are.
    private func peek() throws -> Int {
        let bits = try reader.readBits(16)
        reader.unreadBits(16)
        return bits
    }

    /// Passes over `count` bits.
    private func skip(_ count: Int) throws {
        _ = try reader.readBits(count)
        bitsLeft -= count
    }

    /// Reads a number in one of the fixed codes (rars' `decode_num`).
    private func readNumber(_ code: RAR15Code) throws -> Int {
        let bits = try peek() & 0xFFF0
        var index = 0
        while index < code.limits.count, code.limits[index] <= bits { index += 1 }
        let length = code.shortestLength + index
        guard length <= 16, length < code.firstValues.count else { throw RARError.damaged(.compressedData) }
        try skip(length)
        let base = index > 0 ? code.limits[index - 1] : 0
        return ((bits - base) >> (16 - length)) + code.firstValues[length]
    }

    // MARK: Output

    /// Writes the zeros owed from before the window was last full.
    private func writeOwedZeros(_ window: inout RARWindow) {
        while owedZeros > 0, !window.isFull {
            window.append(0)
            owedZeros -= 1
        }
    }

    /// Writes one literal.
    private func write(_ byte: UInt8, to window: inout RARWindow) {
        window.append(byte)
        bytesLeft -= 1
    }

    /// Writes a match (rars' `copy_string`). A distance that names no
    /// byte gives zeros; one that reaches before the member's first byte
    /// reads the window's zeros.
    private func copy(distance: Int, length: Int, to window: inout RARWindow) {
        if distance <= 0 || distance > Self.windowReach {
            owedZeros += length
            writeOwedZeros(&window)
        } else {
            window.copy(length: length, distance: distance)
        }
        bytesLeft -= Int64(length)
    }

    /// Notes a match for the codes that repeat one (rars'
    /// `remember_match`).
    private func remember(distance: Int, length: Int) {
        oldDistances[oldDistanceIndex] = distance
        oldDistanceIndex = (oldDistanceIndex + 1) & 3
        lastLength = length
        lastDistance = distance
    }

    // MARK: Steps

    /// Whether the next flag bit is set; a new flag byte is read when the
    /// current one is used up.
    private func nextFlag() throws -> Bool {
        flagsLeft -= 1
        if flagsLeft < 0 {
            try readFlagByte()
            flagsLeft = 7
        }
        let isSet = flagBuffer & 0x80 != 0
        flagBuffer = (flagBuffer << 1) & 0xFF
        return isSet
    }

    /// Decodes one literal or match (rars' `decode_step`). Two flag bits
    /// choose among a literal, a long match, and a short match; which of
    /// the first two a set bit means follows the recent balance.
    private func step(_ window: inout RARWindow) throws {
        if flagsLeft == -2 {
            try readFlagByte()
            flagsLeft = 8
        }
        if inLiteralRun {
            try readLiteral(&window)
        } else if try nextFlag() {
            if matchWeight > literalWeight {
                try readLongMatch(&window)
            } else {
                try readLiteral(&window)
            }
        } else if try nextFlag() {
            if matchWeight > literalWeight {
                try readLiteral(&window)
            } else {
                try readLongMatch(&window)
            }
        } else {
            try readShortMatch(&window)
        }
    }

    /// Reads the next byte of flags (rars' `get_flags_buf`).
    private func readFlagByte() throws {
        let place = try readNumber(.place2)
        guard place < 256 else { return }
        flagBuffer = flagBytes.use(place: place, maxCount: 0xFF)
    }

    /// Reads a short match, or one of the codes that repeat an earlier
    /// match (rars' `short_lz`).
    private func readShortMatch(_ window: inout RARWindow) throws {
        literalRun = 0
        var bits = try peek()
        if repeatCount == 2 {
            // After two repeats, one bit says whether a third follows.
            try skip(1)
            if bits >= 0x8000 {
                copy(distance: lastDistance, length: lastLength, to: &window)
                return
            }
            bits = (bits << 1) & 0xFFFF
            repeatCount = 0
        }

        // Find the code the top byte starts with. Two code sets exist,
        // chosen by the average length; one code's length toggles.
        let usesFirstSet = averageLength1 < 37
        let lengths = usesFirstSet ? Self.shortLengths1 : Self.shortLengths2
        let prefixes = usesFirstSet ? Self.shortPrefixes1 : Self.shortPrefixes2
        let toggledCode = usesFirstSet ? 1 : 3
        let topByte = bits >> 8
        var code = 0
        var codeLength = 0
        while true {
            guard code < prefixes.count else { throw RARError.damaged(.compressedData) }
            codeLength = code == toggledCode ? shortCodeToggle + 3 : lengths[code]
            let mask = ~(0xFF >> codeLength) & 0xFF
            if (topByte ^ prefixes[code]) & mask == 0 { break }
            code += 1
        }
        try skip(codeLength)

        switch code {
        case 9:
            // The last match again.
            repeatCount += 1
            copy(distance: lastDistance, length: lastLength, to: &window)
        case 14:
            // A longer match from the far half of the window.
            repeatCount = 0
            let length = try readNumber(.length2) + 5
            let distance = (try peek() >> 1) | 0x8000
            try skip(15)
            lastLength = length
            lastDistance = distance
            copy(distance: distance, length: length, to: &window)
        case 10...13:
            // One of the last four distances, with a new length.
            repeatCount = 0
            let distance = oldDistances[(oldDistanceIndex - (code - 9)) & 3]
            var length = try readNumber(.length1) + 2
            if length == 0x101, code == 10 {
                // Not a match at all: the toggle for the short code.
                shortCodeToggle ^= 1
                return
            }
            if distance > 256 { length += 1 }
            if distance >= farThreshold { length += 1 }
            remember(distance: distance, length: length)
            copy(distance: distance, length: length, to: &window)
        default:
            // A match of 2 to 10 bytes at a near distance, coded by the
            // distance's place among those used lately.
            repeatCount = 0
            averageLength1 += code
            averageLength1 -= averageLength1 >> 4
            let place = try readNumber(.place2) & 0xFF
            let distance = nearDistances[place] + 1
            if place > 0 { nearDistances.swapAt(place, place - 1) }
            remember(distance: distance, length: code + 2)
            copy(distance: distance, length: code + 2, to: &window)
        }
    }

    /// Reads a long match: its length, then its distance as a place in the
    /// far table and seven plain bits (rars' `long_lz`).
    private func readLongMatch(_ window: inout RARWindow) throws {
        literalRun = 0
        matchWeight += 16
        if matchWeight > 0xFF {
            matchWeight = 0x90
            literalWeight >>= 1
        }
        let oldAverageLength2 = averageLength2

        var length = 0
        if averageLength2 >= 122 {
            length = try readNumber(.length2)
        } else if averageLength2 >= 64 {
            length = try readNumber(.length1)
        } else {
            let bits = try peek()
            if bits < 0x100 {
                length = bits
                try skip(16)
            } else {
                // A run of zero bits ended by a one.
                while (bits << length) & 0x8000 == 0 { length += 1 }
                try skip(length + 1)
            }
        }
        averageLength2 += length
        averageLength2 -= averageLength2 >> 5

        let place: Int
        if averagePlaceFar > 0x28FF {
            place = try readNumber(.place2)
        } else if averagePlaceFar > 0x06FF {
            place = try readNumber(.place1)
        } else {
            place = try readNumber(.place0)
        }
        averagePlaceFar += place
        averagePlaceFar -= averagePlaceFar >> 8

        let highByte = farDistances.use(place: place, maxCount: 0xFF)
        let distance = (highByte << 8 | (try peek() >> 8)) >> 1
        try skip(7)

        let oldAverageLength3 = averageLength3
        if length != 1, length != 4 {
            if length == 0, distance <= farThreshold {
                averageLength3 += 1
                averageLength3 -= averageLength3 >> 8
            } else if averageLength3 > 0 {
                averageLength3 -= 1
            }
        }
        length += 3
        if distance >= farThreshold { length += 1 }
        if distance <= 256 { length += 8 }
        let farIsCommon = oldAverageLength3 > 0xB0 || (averagePlace >= 0x2A00 && oldAverageLength2 < 0x40)
        farThreshold = farIsCommon ? 0x7F00 : 0x2001

        remember(distance: distance, length: length)
        copy(distance: distance, length: length, to: &window)
    }

    /// Reads a literal by its place in the literal table; in a literal run
    /// the first place instead leads to a short match or the run's end
    /// (rars' `huff_decode`).
    private func readLiteral(_ window: inout RARWindow) throws {
        let bits = try peek()
        var place: Int
        if averagePlace > 0x75FF {
            place = try readNumber(.place4)
        } else if averagePlace > 0x5DFF {
            place = try readNumber(.place3)
        } else if averagePlace > 0x35FF {
            place = try readNumber(.place2)
        } else if averagePlace > 0x0DFF {
            place = try readNumber(.place1)
        } else {
            place = try readNumber(.place0)
        }
        place &= 0xFF

        if inLiteralRun {
            if place == 0, bits > 0x0FFF { place = 0x100 }
            if place == 0 {
                let next = try peek()
                try skip(1)
                if next & 0x8000 != 0 {
                    // The run ends.
                    literalRun = 0
                    inLiteralRun = false
                    return
                }
                // A match of three or four bytes inside the run.
                let length = next & 0x4000 != 0 ? 4 : 3
                try skip(1)
                var distance = try readNumber(.place2)
                distance = (distance << 5) | (try peek() >> 11)
                try skip(5)
                copy(distance: distance, length: length, to: &window)
                return
            }
            place -= 1
        } else {
            if literalRun >= 16, flagsLeft == 0 { inLiteralRun = true }
            literalRun += 1
        }

        averagePlace += place
        averagePlace -= averagePlace >> 8
        literalWeight += 16
        if literalWeight > 0xFF {
            literalWeight = 0x90
            matchWeight >>= 1
        }

        write(UInt8(truncatingIfNeeded: literals.use(place: place, maxCount: 0xA1)), to: &window)
    }
}
