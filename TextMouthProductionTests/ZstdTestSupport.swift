import CryptoKit
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

// MARK: - Bytes Built by Hand

/// Builds Zstandard bytes by hand for the decoder's tests (phase 1 of
/// Zstandard support): frames, blocks, sections, and bitstreams laid out as
/// RFC 8878 describes them, for what Python's encoder never writes.
enum ZstdTestBytes {
    /// The two caps the apps will pass: 1 GB on the Mac, 256 MB on the iPhone.
    static let macWindowLimit = 1 << 30
    static let phoneWindowLimit = 256 << 20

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

    /// The little-endian bytes of the low `count` bytes of `value`.
    static func littleEndian(_ value: UInt64, count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }
    }

    /// A frame's magic number and header (RFC 8878 3.1.1.1). A single-segment
    /// frame's window is its content size; otherwise the window descriptor
    /// gives 2^`windowLog`, plus eighths of it by `windowMantissa`. A content
    /// size takes the shortest field that holds it, and a dictionary ID 4
    /// bytes. `descriptorBits` are set in the descriptor besides: 0x08, the
    /// reserved bit, or 0x10, the unused one.
    static func frameHeader(
        windowLog: Int = 17, windowMantissa: Int = 0, contentSize: UInt64? = nil, singleSegment: Bool = false,
        checksum: Bool = false, dictionaryID: UInt32? = nil, descriptorBits: Int = 0
    ) -> [UInt8] {
        var contentField: [UInt8] = []
        var contentFlag = 0
        if let contentSize {
            if singleSegment && contentSize < 256 {
                contentField = [UInt8(contentSize)]
            } else if contentSize >= 256 && contentSize <= 65_791 {
                (contentFlag, contentField) = (1, littleEndian(contentSize - 256, count: 2))
            } else if contentSize <= UInt64(UInt32.max) {
                (contentFlag, contentField) = (2, littleEndian(contentSize, count: 4))
            } else {
                (contentFlag, contentField) = (3, littleEndian(contentSize, count: 8))
            }
        }
        var descriptor = contentFlag << 6 | (singleSegment ? 0x20 : 0) | (checksum ? 0x04 : 0) | descriptorBits
        if dictionaryID != nil { descriptor |= 3 }
        var bytes: [UInt8] = [0x28, 0xB5, 0x2F, 0xFD, UInt8(descriptor)]
        if !singleSegment { bytes.append(UInt8((windowLog - 10) << 3 | windowMantissa)) }
        if let dictionaryID { bytes += littleEndian(UInt64(dictionaryID), count: 4) }
        bytes += contentField
        return bytes
    }

    /// A block (RFC 8878 3.1.1.2): its 3-byte header, then `content`. `size`
    /// is the header's size field (for an RLE block, its count), by default
    /// the content's length.
    static func block(type: Int, last: Bool, _ content: [UInt8], size: Int? = nil) -> [UInt8] {
        let field = (last ? 1 : 0) | type << 1 | (size ?? content.count) << 3
        var bytes = littleEndian(UInt64(field), count: 3)
        bytes += content
        return bytes
    }

    /// A raw (type 0) or RLE (type 1) literals section's header for `count`
    /// literals: 1, 2, or 3 bytes by the count.
    static func simpleLiteralsHeader(type: Int, count: Int) -> [UInt8] {
        if count < 32 { return [UInt8(type | count << 3)] }
        if count < 4_096 { return littleEndian(UInt64(type | 0b0100 | count << 4), count: 2) }
        return littleEndian(UInt64(type | 0b1100 | count << 4), count: 3)
    }

    /// A raw literals section.
    static func rawLiterals(_ literals: [UInt8]) -> [UInt8] {
        var bytes = simpleLiteralsHeader(type: 0, count: literals.count)
        bytes += literals
        return bytes
    }

    /// A Huffman-coded literals section's header: `type` 2 sends a tree, 3
    /// reuses the last; `sizeFormat` 0 is one stream with 10-bit fields, and
    /// 1, 2, and 3 four streams with fields of 10, 14, and 18 bits.
    static func huffmanLiteralsHeader(type: Int, sizeFormat: Int, count: Int, codedSize: Int) -> [UInt8] {
        let fieldBits = [10, 10, 14, 18][sizeFormat]
        let value = UInt64(type | sizeFormat << 2 | count << 4) | UInt64(codedSize) << UInt64(4 + fieldBits)
        return littleEndian(value, count: [3, 3, 4, 5][sizeFormat])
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

    /// A sequences section's header: the count in 1, 2, or 3 bytes, then the
    /// modes byte (0 predefined, 1 RLE, 2 FSE, 3 repeat).
    static func sequencesHeader(count: Int, literalLength: Int, offset: Int, matchLength: Int) -> [UInt8] {
        var bytes: [UInt8]
        if count < 128 {
            bytes = [UInt8(count)]
        } else if count < 0x7F00 {
            bytes = [UInt8(128 + (count >> 8)), UInt8(count & 0xFF)]
        } else {
            bytes = [255, UInt8((count - 0x7F00) & 0xFF), UInt8((count - 0x7F00) >> 8)]
        }
        bytes.append(UInt8(literalLength << 6 | offset << 4 | matchLength << 2))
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

    /// The literals section of Huffman-coded literals in one stream, with
    /// the tree `tree` (nil reuses the last one), whose stream is `stream`.
    static func huffmanLiterals(count: Int, tree: [UInt8]?, stream: [UInt8]) -> [UInt8] {
        let description = tree ?? []
        var bytes = huffmanLiteralsHeader(type: tree == nil ? 3 : 2, sizeFormat: 0, count: count, codedSize: description.count + stream.count)
        bytes += description
        bytes += stream
        return bytes
    }

    /// One frame of a stream, found from its headers alone.
    struct FrameLayout {
        /// The frame's header; nil for a skippable frame.
        let header: ZstdFrameHeader?
        /// Where the frame's header ends, and where each of its blocks ends.
        let places: [Int]
        /// Where the frame ends, after its checksum if it has one.
        let end: Int
    }

    /// The frames of the stream `bytes`, found from the frame and block
    /// headers without decoding a block.
    static func layout(of bytes: [UInt8]) throws -> [FrameLayout] {
        var frames: [FrameLayout] = []
        var position = 0
        while position < bytes.count {
            if bytes.littleEndian(at: position, count: 4) & 0xFFFF_FFF0 == 0x184D_2A50 {
                let end = position + 8 + Int(bytes.littleEndian(at: position + 4, count: 4))
                frames.append(FrameLayout(header: nil, places: [], end: end))
                position = end
                continue
            }
            let header = try XCTUnwrap(ZstdFrameHeader.parse(bytes[(position + 4)...]), "a frame header at \(position)")
            position += 4 + header.length
            var places = [position]
            var last = false
            while !last {
                let field = Int(bytes.littleEndian(at: position, count: 3))
                last = field & 1 == 1
                // An RLE block's content is one byte; the others', their size.
                position += 3 + ((field >> 1) & 3 == 1 ? 1 : field >> 3)
                places.append(position)
            }
            if header.hasChecksum { position += 4 }
            frames.append(FrameLayout(header: header, places: places, end: position))
        }
        return frames
    }

    /// Decodes `bytes` whole, within `windowLimit` and 64 MB of output.
    static func decode(_ bytes: [UInt8], windowLimit: Int = macWindowLimit) throws -> [UInt8] {
        try ZstdDecoder.decode(bytes, windowLimit: windowLimit, outputLimit: 64 << 20)
    }

    /// Decodes `bytes` given `pieceSize` bytes at a time through the pulling
    /// form, and checks that no piece out is larger than a block.
    static func decodeInPieces(
        _ bytes: [UInt8], pieceSize: Int, windowLimit: Int = macWindowLimit,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> (output: [UInt8], largestWindow: Int) {
        var decoder = ZstdDecoder(windowLimit: windowLimit)
        var output: [UInt8] = []
        var offset = 0
        var largestWindow = 0
        while true {
            let piece = try decoder.read {
                let end = min(offset + pieceSize, bytes.count)
                defer { offset = end }
                return Array(bytes[offset..<end])
            }
            largestWindow = max(largestWindow, decoder.windowBytes)
            XCTAssertLessThanOrEqual(piece.count, ZstdDecoder.maxBlockSize, "a piece out is a block at most", file: file, line: line)
            if piece.isEmpty { return (output, largestWindow) }
            output += piece
        }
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

// MARK: - Samples

/// The Zstandard samples of `TestData/format-samples/zstd`: zstd's own golden
/// files, and frames Python's compression.zstd wrote
/// (`Scripts/make-zstd-samples.py`); `streams.tsv` gives what each decodes
/// to, or the refusal it meets.
enum ZstdSamples {
    /// One row of `streams.tsv`.
    struct Row {
        /// The sample's file name.
        let name: String
        /// "decodes", or the refusal: "damaged:offset", "needsDictionary",
        /// "tooLarge:window", and the like.
        let expect: String
        /// What the sample decodes to (for a refused sample with a known
        /// content, what it would decode to): its size and SHA-256.
        let size: Int?
        let sha256: String?
    }

    /// The bytes of the sample named `name`.
    static func bytes(_ name: String) throws -> [UInt8] {
        Array(try Data(contentsOf: requireFile("format-samples/zstd/\(name)")))
    }

    /// Every row of `streams.tsv`.
    static func rows() throws -> [Row] {
        let table = try String(contentsOf: requireFile("format-samples/zstd/streams.tsv"), encoding: .utf8)
        return try table.split(separator: "\n").dropFirst().map { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4 else { throw TestError.fileNotFound("a line of zstd/streams.tsv: \(line)") }
            return Row(name: fields[0], expect: fields[1], size: Int(fields[2]), sha256: fields[3].isEmpty ? nil : fields[3])
        }
    }

    /// The refusal a row names, as the error the decoder throws.
    static func error(named expect: String) -> ZstdError? {
        let parts = expect.split(separator: ":").map(String.init)
        switch parts.first {
        case "damaged": return parts.count == 2 ? ZstdError.Damage(rawValue: parts[1]).map(ZstdError.damaged) : nil
        case "needsDictionary": return .needsDictionary
        case "tooLarge": return parts.last == "window" ? .tooLarge(.window) : .tooLarge(.output)
        default: return nil
        }
    }

    /// The SHA-256 of `bytes`, in hex.
    static func sha256(_ bytes: [UInt8]) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
