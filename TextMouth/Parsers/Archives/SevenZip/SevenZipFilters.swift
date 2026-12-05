// 7z reading (FMT60): the filters that undo what a packer did to make
// machine code and sampled data compress better. Written for TextMouth after
// 7-Zip's LZMA SDK (Igor Pavlov, public domain): C/Bra86.c (BCJ, x86),
// C/Bra.c (ARM and ARM64), C/Delta.c, and C/Bcj2.c (BCJ2).

import Foundation

/// A filter over a stage's bytes that keeps their count: it rewrites as much
/// of a buffer as it can decide, and leaves a tail it needs more bytes for.
package protocol SevenZipFilter {
    /// Rewrites the start of `bytes` in place.
    /// - Returns: how many bytes are done; the rest are given again, with
    ///   more after them, or passed on as they are at the stream's end.
    mutating func convert(_ bytes: inout [UInt8]) -> Int
}

/// Undoes BCJ, the x86 filter: the address of each CALL and JMP (E8, E9)
/// was made absolute, and is made relative again (C/Bra86.c's
/// `x86_Convert`, decoding).
package struct SevenZipX86Filter: SevenZipFilter {
    /// For the last three bytes, whether each could have started an address
    /// (`prevMask`).
    private var mask = 0
    /// The position in the stream of the buffer's first byte.
    private var position: UInt32

    /// A filter for a stream whose first byte stands at `start`, which an
    /// xz block's filter properties may give (FMT61).
    package init(start: UInt32 = 0) {
        position = start
    }

    private static let maskIsAllowed: [Bool] = [true, true, true, false, true, false, false, false]
    private static let maskToBitNumber = [0, 1, 2, 2, 3, 3, 3, 3]

    /// Whether `byte` can be the top byte of an address that was converted.
    private static func isTopByte(_ byte: UInt8) -> Bool { byte == 0 || byte == 0xFF }

    package mutating func convert(_ bytes: inout [UInt8]) -> Int {
        guard bytes.count >= 5 else { return 0 }
        // The address after an instruction of five bytes at the buffer's start.
        let ip = position &+ 5
        let limit = bytes.count - 4
        var index = 0
        // Where the last E8 or E9 stood; one before the buffer at first.
        var lastOpcode = -1
        while true {
            while index < limit, bytes[index] & 0xFE != 0xE8 { index += 1 }
            guard index < limit else { break }
            let gap = index - lastOpcode
            if gap > 3 {
                mask = 0
            } else {
                mask = (mask << (gap - 1)) & 7
                if mask != 0 {
                    let byte = bytes[index + 4 - Self.maskToBitNumber[mask]]
                    if !Self.maskIsAllowed[mask] || Self.isTopByte(byte) {
                        lastOpcode = index
                        mask = (mask << 1) & 7 | 1
                        index += 1
                        continue
                    }
                }
            }
            lastOpcode = index
            guard Self.isTopByte(bytes[index + 4]) else {
                mask = (mask << 1) & 7 | 1
                index += 1
                continue
            }
            let address = ip &+ UInt32(truncatingIfNeeded: index)
            var destination = bytes.littleEndianWord32(at: index + 1) &- address
            if mask != 0 {
                // An address whose own bytes look like a top byte was
                // converted a second time by the packer: once more here, and
                // never more, so no data can keep this from ending.
                let shift = UInt32(Self.maskToBitNumber[mask] * 8)
                if Self.isTopByte(UInt8(truncatingIfNeeded: destination >> (24 - shift))) {
                    destination = (destination ^ ((1 << (32 - shift)) &- 1)) &- address
                }
            }
            // The top byte is all ones or all zeros, by bit 24.
            let topByte: UInt32 = destination & 0x0100_0000 != 0 ? 0xFF00_0000 : 0
            destination = destination & 0x00FF_FFFF | topByte
            bytes.setLittleEndianWord32(destination, at: index + 1)
            index += 5
        }
        let gap = index - lastOpcode
        mask = gap > 3 ? 0 : (mask << (gap - 1)) & 7
        position &+= UInt32(truncatingIfNeeded: index)
        return index
    }
}

/// Undoes the ARM filter: the target of each BL (top byte EB) was made
/// absolute (C/Bra.c's `ARM`, decoding).
package struct SevenZipARMFilter: SevenZipFilter {
    private var position: UInt32

    /// A filter for a stream whose first byte stands at `start`, as the
    /// ARM64 filter's (FMT61).
    package init(start: UInt32 = 0) {
        position = start
    }

    package mutating func convert(_ bytes: inout [UInt8]) -> Int {
        let done = bytes.count & ~3
        for index in stride(from: 0, to: done, by: 4) where bytes[index + 3] == 0xEB {
            let word = bytes.littleEndianWord32(at: index)
            // A branch counts in words from two instructions on.
            let target = (word << 2) &- (position &+ UInt32(index) &+ 8)
            bytes.setLittleEndianWord32(0xEB00_0000 | (target >> 2) & 0x00FF_FFFF, at: index)
        }
        position &+= UInt32(truncatingIfNeeded: done)
        return done
    }
}

/// Undoes the ARM64 filter: the targets of BL, and of ADRP within a
/// megabyte's reach, were made absolute (C/Bra.c's `ARM64`, decoding).
package struct SevenZipARM64Filter: SevenZipFilter {
    private var position: UInt32

    /// A filter for a stream whose first byte stands at `start`, which the
    /// coder's properties may give.
    package init(start: UInt32 = 0) {
        position = start
    }

    package mutating func convert(_ bytes: inout [UInt8]) -> Int {
        let done = bytes.count & ~3
        let flag: UInt32 = 1 << 20
        let mask: UInt32 = (1 << 24) - (flag << 1)
        for index in stride(from: 0, to: done, by: 4) {
            var word = bytes.littleEndianWord32(at: index)
            let pc = position &+ UInt32(index)
            if (word &- 0x9400_0000) & 0xFC00_0000 == 0 {
                // BL: 26 bits of words.
                bytes.setLittleEndianWord32((word &- (pc >> 2)) & 0x03FF_FFFF | 0x9400_0000, at: index)
                continue
            }
            word &-= 0x9000_0000
            guard word & 0x9F00_0000 == 0 else { continue }
            // ADRP: 21 bits of pages, the low two kept in bits 29 and 30.
            word &+= flag
            guard word & mask == 0 else { continue }
            var pages = (word & 0xFFFF_FFE0) | (word >> 26)
            pages &-= (pc >> 9) & ~7
            var made: UInt32 = word & 0x1F | 0x9000_0000
            made |= pages << 26
            let low: UInt32 = (pages & ((flag << 1) - 1)) &- flag
            made |= low & 0x00FF_FFE0
            bytes.setLittleEndianWord32(made, at: index)
        }
        position &+= UInt32(truncatingIfNeeded: done)
        return done
    }
}

/// Undoes the delta filter: each byte was stored as its difference from the
/// byte `distance` before it (C/Delta.c's `Delta_Decode`).
package struct SevenZipDeltaFilter: SevenZipFilter {
    /// The last `distance` bytes made, as a ring.
    private var history: [UInt8]
    private var index = 0

    /// A filter for the distance the coder's property byte gives, less one.
    package init(property: UInt8) {
        history = [UInt8](repeating: 0, count: Int(property) + 1)
    }

    package mutating func convert(_ bytes: inout [UInt8]) -> Int {
        for offset in bytes.indices {
            let byte = history[index] &+ bytes[offset]
            bytes[offset] = byte
            history[index] = byte
            index += 1
            if index == history.count { index = 0 }
        }
        return bytes.count
    }
}

/// A filter's output.
package final class SevenZipFilterStream: SevenZipStream {
    private let source: any SevenZipStream
    private var filter: any SevenZipFilter
    /// Bytes read and not yet passed on: a tail the filter could not decide.
    private var waiting: [UInt8] = []
    private var sourceEnded = false

    /// `source` with `filter` undone.
    package init(source: any SevenZipStream, filter: any SevenZipFilter) {
        self.source = source
        self.filter = filter
    }

    package func read() throws -> [UInt8] {
        while !sourceEnded {
            let piece = try source.read()
            if piece.isEmpty {
                sourceEnded = true
                break
            }
            waiting += piece
            let done = min(max(filter.convert(&waiting), 0), waiting.count)
            guard done > 0 else { continue }
            let made = Array(waiting[..<done])
            waiting.removeFirst(done)
            return made
        }
        // The tail too short to hold what the filter changes passes as it is.
        defer { waiting = [] }
        return waiting
    }
}

// MARK: - BCJ2

/// Undoes BCJ2, the x86 filter of four streams: the main stream, with the
/// addresses of CALLs and of jumps taken out into two streams of their own,
/// and a range-coded stream of bits that says which E8, E9, and 0F 8x were
/// converted (C/Bcj2.c's `Bcj2_Decode`).
package final class SevenZipBCJ2Stream: SevenZipStream {
    private var main: SevenZipByteReader
    private var calls: SevenZipByteReader
    private var jumps: SevenZipByteReader
    private var bits: SevenZipByteReader
    /// One probability for each byte before an E8, one for E9, and one for
    /// the conditional jumps.
    private var probabilities = [UInt16](repeating: 1024, count: 256 + 2)
    private var range: UInt32 = .max
    private var code: UInt32 = 0
    private var started = false
    private var previous: UInt8 = 0
    /// The bytes made so far, which an address is relative to.
    private var position: UInt32 = 0
    /// The bytes still to make.
    private var left: Int64

    /// The four streams joined into `unpackedSize` bytes.
    package init(
        main: any SevenZipStream, calls: any SevenZipStream, jumps: any SevenZipStream, bits: any SevenZipStream,
        unpackedSize: Int64
    ) {
        self.main = SevenZipByteReader(main)
        self.calls = SevenZipByteReader(calls)
        self.jumps = SevenZipByteReader(jumps)
        self.bits = SevenZipByteReader(bits)
        left = unpackedSize
    }

    /// The next byte of the range-coded stream; zeros past its end, which
    /// the last bits may reach for without meaning.
    private func rangeByte() throws -> UInt32 {
        UInt32(try bits.nextByte() ?? 0)
    }

    /// Decodes one bit with the probability at `index`, and adapts it.
    private func bit(_ index: Int) throws -> Bool {
        let probability = UInt32(probabilities[index])
        let bound = (range >> 11) &* probability
        let bit: Bool
        if code < bound {
            range = bound
            probabilities[index] = UInt16(truncatingIfNeeded: probability &+ ((2048 &- probability) >> 5))
            bit = false
        } else {
            range &-= bound
            code &-= bound
            probabilities[index] = UInt16(truncatingIfNeeded: probability &- (probability >> 5))
            bit = true
        }
        if range < 1 << 24 {
            range <<= 8
            code = code << 8 | (try rangeByte())
        }
        return bit
    }

    package func read() throws -> [UInt8] {
        if !started {
            for _ in 0..<5 { code = code << 8 | (try rangeByte()) }
            started = true
        }
        var made: [UInt8] = []
        made.reserveCapacity(sevenZipChunkSize + 4)
        while made.count < sevenZipChunkSize, Int64(made.count) < left {
            guard let byte = try main.nextByte() else { break }
            made.append(byte)
            let isJump = byte & 0xFE == 0xE8 || (previous == 0x0F && byte & 0xF0 == 0x80)
            guard isJump else {
                previous = byte
                continue
            }
            let index = byte == 0xE8 ? Int(previous) : (byte == 0xE9 ? 256 : 257)
            guard try bit(index) else {
                previous = byte
                continue
            }
            // The address, stored whole and big-endian, made relative to
            // the byte after its four.
            let stored = try (byte == 0xE8 ? calls.read(4) : jumps.read(4))
            let absolute = UInt32(stored[0]) << 24 | UInt32(stored[1]) << 16 | UInt32(stored[2]) << 8 | UInt32(stored[3])
            let relative = absolute &- (position &+ UInt32(truncatingIfNeeded: made.count) &+ 4)
            for shift in stride(from: 0, to: 32, by: 8) { made.append(UInt8(truncatingIfNeeded: relative >> UInt32(shift))) }
            previous = UInt8(truncatingIfNeeded: relative >> 24)
        }
        // An address cut by the declared size is cut here.
        if Int64(made.count) > left { made.removeLast(made.count - Int(left)) }
        position &+= UInt32(truncatingIfNeeded: made.count)
        left -= Int64(made.count)
        return made
    }
}
