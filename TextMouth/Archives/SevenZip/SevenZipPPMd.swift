// 7z reading (FMT60): 7z's PPMd coder. Its model is PPMd variant H, the one
// RAR 3 and 4 use, so the model is the RAR reader's (`PPMdModel`); only
// the range decoder is 7z's own, written for TextMouth after 7-Zip's LZMA
// SDK (C/Ppmd7Dec.c's `Ppmd7z_RangeDec`; Igor Pavlov, public domain).

import Foundation

/// 7z's range decoder for PPMd (C/Ppmd7Dec.c): a 32-bit range with no low
/// bound kept, which takes in a byte whenever the range falls under 2^24.
package struct SevenZipPPMdRangeDecoder: PPMdRangeDecoder {
    private static let topValue: UInt32 = 1 << 24
    private var range: UInt32 = .max
    private var code: UInt32 = 0

    /// Unprimed until the stream's first read.
    package init() {}

    /// A decoder primed with the stream's first five bytes, the first of
    /// which is always 0.
    /// - Throws: `damaged(.ppmd)` for a start no stream has.
    package init<Source: PPMdByteSource>(from source: inout Source) throws {
        guard try source.readByte() == 0 else { throw SevenZipError.damaged(.ppmd) }
        for _ in 0..<4 { code = code << 8 | UInt32(try source.readByte()) }
        guard code != .max else { throw SevenZipError.damaged(.ppmd) }
    }

    package mutating func currentCount(scale: UInt32) throws -> UInt32 {
        guard scale > 0 else { throw SevenZipError.damaged(.ppmd) }
        range /= scale
        guard range > 0 else { throw SevenZipError.damaged(.ppmd) }
        return code / range
    }

    /// Takes in bytes until the range is wide again: twice at most, since
    /// each widens it 256 times.
    private mutating func normalize<Source: PPMdByteSource>(from source: inout Source) throws {
        for _ in 0..<2 where range < Self.topValue {
            code = code << 8 | UInt32(try source.readByte())
            range <<= 8
        }
    }

    package mutating func decode<Source: PPMdByteSource>(low: UInt32, high: UInt32, from source: inout Source) throws {
        code = code &- low &* range
        range = range &* (high &- low)
        try normalize(from: &source)
    }

    package mutating func decodeZeroBit<Source: PPMdByteSource>(
        zeroCount: UInt32, scale: UInt32, from source: inout Source
    ) throws -> Bool {
        guard scale > 0 else { throw SevenZipError.damaged(.ppmd) }
        let bound = (range / scale) &* zeroCount
        let isZero = code < bound
        if isZero {
            range = bound
        } else {
            code &-= bound
            range &-= bound
        }
        try normalize(from: &source)
        return isZero
    }
}

/// A PPMd coder's output.
package final class SevenZipPPMdStream: SevenZipMemoryHolder {
    /// The most memory it may hold: its model's memory.
    package let reservedMemory: Int64
    private var model = PPMdModel<SevenZipPPMdRangeDecoder>()
    private var input: SevenZipByteReader
    /// The model's longest context, and its memory in bytes.
    private let order: Int
    private let memoryBytes: Int
    /// The bytes still to decode.
    private var left: Int64
    private var started = false

    /// `source` decoded to `unpackedSize` bytes.
    /// - Parameter properties: the coder's five bytes: the order, and the
    ///   model's memory in bytes.
    /// - Throws: `damaged(.coderProperties)` for an order or a memory no
    ///   stream has; `tooLarge(.dictionary)` for a memory past `memoryLimit`.
    package init(source: any SevenZipStream, properties: [UInt8], unpackedSize: Int64, memoryLimit: Int64) throws {
        guard properties.count >= 5 else { throw SevenZipError.damaged(.coderProperties) }
        order = Int(properties[0])
        let memory = Int64(properties.littleEndianWord32(at: 1))
        // 7-Zip's `PPMD7_MIN_ORDER` and `PPMD7_MAX_ORDER`.
        guard (2...64).contains(order), memory >= Int64(PPMdAllocator.byteRange.lowerBound) else {
            throw SevenZipError.damaged(.coderProperties)
        }
        guard memory <= min(memoryLimit, Int64(PPMdAllocator.byteRange.upperBound)) else {
            throw SevenZipError.tooLarge(.dictionary)
        }
        memoryBytes = Int(memory)
        reservedMemory = memory
        input = SevenZipByteReader(source)
        left = unpackedSize
    }

    package func read() throws -> [UInt8] {
        guard left > 0 else { return [] }
        do {
            if !started {
                try model.start(coder: SevenZipPPMdRangeDecoder(from: &input), maxOrder: order, memoryBytes: memoryBytes)
                started = true
            }
            let count = Int(min(left, Int64(sevenZipChunkSize)))
            var made = [UInt8]()
            made.reserveCapacity(count)
            for _ in 0..<count { made.append(try model.decodeByte(from: &input)) }
            left -= Int64(count)
            return made
        } catch let error as RARError {
            // The shared model reports in the RAR reader's terms.
            throw error == .tooLarge(.dictionary) ? SevenZipError.tooLarge(.dictionary) : SevenZipError.damaged(.ppmd)
        }
    }
}
