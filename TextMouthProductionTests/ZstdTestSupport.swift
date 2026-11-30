import XCTest
@testable import TextMouth

// MARK: - Bytes Built by Hand

/// Builds Zstandard bytes by hand for the decoder's tests (phase 1 of
/// Zstandard support): bitstreams and table descriptions laid out as RFC 8878
/// describes them, for what Python's encoder never writes.
enum ZstdTestBytes {
    /// The bytes of a backward bitstream (RFC 8878 4.1) that a reader reads
    /// as `reads`, in order: each a value and its width in bits. A writer puts
    /// the last read lowest, so the bits go from the last read to the first,
    /// then the end mark, a 1 bit, then 0s to the byte's end.
    static func backwardStream(_ reads: [(value: Int, width: Int)]) -> [UInt8] {
        var bits: [Bool] = []
        for read in reads.reversed() {
            for bit in 0..<read.width { bits.append((read.value >> bit) & 1 == 1) }
        }
        bits.append(true)
        return packed(bits)
    }

    /// `bits`, the first in each byte's lowest bit, padded with 0s to a whole
    /// byte.
    static func packed(_ bits: [Bool]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { bytes[index / 8] |= 1 << (index % 8) }
        return bytes
    }

    /// A Huffman tree description with direct weights: the header 127 plus
    /// their count, then two weights to a byte, the first in the high half.
    static func directWeights(_ weights: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [UInt8(127 + weights.count)]
        for start in stride(from: 0, to: weights.count, by: 2) {
            let low = start + 1 < weights.count ? weights[start + 1] : 0
            bytes.append(weights[start] << 4 | low)
        }
        return bytes
    }

    /// An FSE table description (RFC 8878 4.1.1) of `counts` at
    /// `accuracyLog`, written as FSE_writeNCount writes it: each probability
    /// plus one, the smallest values in one bit fewer, and a run of zeros
    /// after a 0 as 2-bit counts.
    static func fseDescription(accuracyLog: Int, counts: [Int]) -> [UInt8] {
        var bits: [Bool] = []
        func write(_ value: Int, _ width: Int) {
            for bit in 0..<width { bits.append((value >> bit) & 1 == 1) }
        }
        write(accuracyLog - 5, 4)
        var remaining = 1 << accuracyLog
        var index = 0
        while remaining > 0 && index < counts.count {
            let value = counts[index] + 1
            let largest = remaining + 1
            let width = Int.bitWidth - largest.leadingZeroBitCount
            let lowMask = (1 << (width - 1)) - 1
            let threshold = (1 << width) - 1 - largest
            if value < threshold {
                write(value, width - 1)
            } else if value <= lowMask {
                write(value, width)
            } else {
                write(value + threshold, width)
            }
            remaining -= counts[index] < 0 ? 1 : counts[index]
            index += 1
            if counts[index - 1] == 0 {
                var zeros = 0
                while index < counts.count && counts[index] == 0 {
                    zeros += 1
                    index += 1
                }
                while zeros >= 3 {
                    write(3, 2)
                    zeros -= 3
                }
                write(zeros, 2)
            }
        }
        return packed(bits)
    }

    /// Checks that `work` throws `error`.
    static func assertThrows<Value>(
        _ error: ZstdError, _ work: @autoclosure () throws -> Value, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), message, file: file, line: line) {
            XCTAssertEqual($0 as? ZstdError, error, message, file: file, line: line)
        }
    }
}
