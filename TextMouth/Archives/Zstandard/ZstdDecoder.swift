// Zstandard reading, phase 1: the streaming decoder. Written for TextMouth
// from RFC 8878 sections 3.1 (frames, and skippable frames) and 3.1.1.2
// (blocks), as zstd's doc/zstd_compression_format.md (format 0.4.3) gives
// them, after decode_frame, decode_data_frame, and decompress_data in zstd's
// educational decoder (doc/educational_decoder/zstd_decompress.c; Meta
// Platforms, BSD: Vendor/package-licenses/zstd/LICENSE). Like
// ZSTD_decompressStream in zstd's lib/decompress/zstd_decompress.c, it
// decodes a block as soon as the whole block is there and checks a frame's
// checksum at its end. The old magic numbers are those of zstd's versions
// 0.1 to 0.7, which the reference library reads only when built with its
// legacy support.
//
// The input waits in one array until a whole block is there. The block's
// bytes reach the block decoder as a buffer pointer over a range that is
// checked against the array first.
import TextMouthBase

/// Decodes a Zstandard stream (RFC 8878): one or more frames, and skippable
/// frames, which are passed over.
///
/// Input comes in pieces of any size (`feed`), and what it decodes to comes
/// back a block at a time, 128 KB at most (`next`); `read(from:)` does both
/// for a caller that pulls its input. Memory is the frame's window and one
/// block (`ZstdWindow`), the block's literals, the tables, and the input not
/// yet decoded: a frame whose window is over `windowLimit` is refused before
/// anything is allocated for it.
///
/// After an error the decoder is in no state to go on; the caller stops,
/// and shows nothing of the frame that failed.
package struct ZstdDecoder {
    /// A Zstandard frame's magic number.
    private static let frameMagic: UInt32 = 0xFD2F_B528
    /// A skippable frame's magic number, less its low 4 bits, which are free.
    private static let skippableMagic: UInt32 = 0x184D_2A50
    /// The magic numbers of Zstandard 0.1 to 0.7.
    private static let oldMagics: Set<UInt32> = [
        0x1EB5_2FFD, 0xFD2F_B522, 0xFD2F_B523, 0xFD2F_B524, 0xFD2F_B525, 0xFD2F_B526, 0xFD2F_B527
    ]
    /// The largest block the format allows: 128 KB.
    package static let maxBlockSize = 1 << 17

    /// Where the decoder is in the stream.
    private enum Stage {
        /// Before a frame's magic number, or at the input's sound end.
        case frameStart
        /// Inside a skippable frame, with this many bytes of it left.
        case skipping(Int)
        /// Before a block's header.
        case blockHeader
        /// Before a block's content.
        case block(last: Bool, type: Int, size: Int)
        /// Before a frame's checksum.
        case checksum
    }

    /// The largest window, or single-segment frame's content, a frame may
    /// have: the caller's memory cap.
    package let windowLimit: Int
    /// The size the whole stream decodes to, when the caller knows it: a 7z
    /// coder's declared size (FMT62). No frame then needs a window larger
    /// than it, a stream that decodes past it is damaged, and the stream
    /// ends with the frame that decodes its last byte (`hasReachedKnownEnd`).
    package let decodedSize: Int?

    /// The bytes the stream has decoded, all its frames', counted only
    /// while `decodedSize` holds it, so the count never passes that size.
    private var decoded = 0
    /// The input; the bytes before `inputStart` are decoded.
    private var input: [UInt8] = []
    private var inputStart = 0
    private var stage = Stage.frameStart
    /// Whether a frame, skippable or not, has begun: bytes that begin no
    /// frame are then trailing data, not a file of another kind.
    private var sawFrame = false
    /// The frame being decoded.
    private var header: ZstdFrameHeader?
    /// The frame's block maximum: its window size, or 128 KB if smaller.
    private var blockMaximum = 0
    private var window = ZstdWindow()
    private var blocks = ZstdBlockDecoder()
    private var checksum = ZstdXXHash64()

    /// A decoder that refuses a frame whose window, or single-segment
    /// content, is over `windowLimit` bytes: 1 GB on the Mac and 256 MB on
    /// the iPhone, as the archive readers cap their dictionaries.
    ///
    /// The limit is kept a block below `Int.max`, so the buffer's size, a
    /// window plus a block, is a sum that cannot overflow: a caller that
    /// passes `Int.max` for "no limit" is safe from a single-segment frame
    /// that declares a content size next to 2^63.
    ///
    /// - Parameter decodedSize: the size the stream decodes to, when the
    ///   caller knows it (a 7z coder's); nil for a file read alone, whose
    ///   reader bounds what it takes itself (a tar archive's stream limit).
    package init(windowLimit: Int, decodedSize: Int? = nil) {
        self.windowLimit = min(max(windowLimit, 0), Int.max - Self.maxBlockSize)
        self.decodedSize = decodedSize.map { max($0, 0) }
    }

    /// Whether `magic`, a stream's first four bytes read little-endian,
    /// begins a Zstandard stream (FMT62): a frame, a skippable frame, or a
    /// frame of Zstandard 0.1 to 0.7, which the decoder refuses in words of
    /// its own (`oldFormat`) rather than as a file of another kind.
    package static func startsStream(_ magic: UInt32) -> Bool {
        magic == frameMagic || magic & 0xFFFF_FFF0 == skippableMagic || oldMagics.contains(magic)
    }

    /// The bytes the window's buffer holds now.
    package var windowBytes: Int { window.buffer.count }

    /// The bytes the decoder holds now: the window, the literals, and the
    /// input not yet decoded.
    package var memoryInUse: Int { window.buffer.count + blocks.memoryInUse + available }

    /// How many bytes of input wait to be decoded.
    private var available: Int { input.count - inputStart }

    /// Whether a stream of known size has ended: every byte of
    /// `decodedSize` is decoded, and the frame that held the last of them
    /// has ended, its sizes and checksum checked. What follows that frame is
    /// not the stream's and is never read: an encrypted 7z folder's AES
    /// stage hands on the zeros that pad its last block, which every coder
    /// after it leaves by its own size. Always false for a stream of no
    /// known size, which ends where its input does.
    package var hasReachedKnownEnd: Bool {
        guard let decodedSize, decoded == decodedSize, header != nil, case .frameStart = stage else { return false }
        return true
    }

    // MARK: Pieces in, blocks out

    /// Gives the decoder the next piece of the stream. Feed a piece when
    /// `next` returns nil, so what waits stays under one block and a piece.
    package mutating func feed(_ bytes: [UInt8]) {
        // Decoded bytes are let go once they are as many as those waiting,
        // so each byte is moved at most once more.
        if inputStart > 0 && inputStart >= available {
            input.removeSubrange(0..<inputStart)
            inputStart = 0
        }
        input.append(contentsOf: bytes)
    }

    /// The bytes of the next block that decodes to any, or nil when the
    /// decoder needs more input to go on.
    /// - Throws: `ZstdError` for a stream it refuses.
    package mutating func next() throws -> [UInt8]? {
        while true {
            switch stage {
            case .frameStart:
                // A stream of known size reads no frame after its end.
                guard !hasReachedKnownEnd, available >= 4 else { return nil }
                let magic = UInt32(truncatingIfNeeded: input.littleEndian(at: inputStart, count: 4))
                if magic == Self.frameMagic {
                    guard let header = try ZstdFrameHeader.parse(input[(inputStart + 4)...]) else { return nil }
                    try start(header)
                    inputStart += 4 + header.length
                    stage = .blockHeader
                } else if magic & 0xFFFF_FFF0 == Self.skippableMagic {
                    guard available >= 8 else { return nil }
                    let size = Int(input.littleEndian(at: inputStart + 4, count: 4))
                    inputStart += 8
                    sawFrame = true
                    stage = .skipping(size)
                } else if Self.oldMagics.contains(magic) {
                    throw ZstdError.oldFormat
                } else {
                    throw sawFrame ? ZstdError.damaged(.trailingData) : ZstdError.notZstandard
                }
            case .skipping(let left):
                // A skippable frame's data is let go as it comes, however long.
                let taken = min(left, available)
                inputStart += taken
                guard taken == left else {
                    stage = .skipping(left - taken)
                    return nil
                }
                stage = .frameStart
            case .blockHeader:
                guard available >= 3 else { return nil }
                let field = Int(input.littleEndian(at: inputStart, count: 3))
                let type = (field >> 1) & 3
                let size = field >> 3
                // Type 3 is reserved; a size is a block's whole content for a
                // raw or compressed block, and its decoded size for RLE.
                guard type != 3, size <= blockMaximum else { throw ZstdError.damaged(.blockHeader) }
                inputStart += 3
                stage = .block(last: field & 1 == 1, type: type, size: size)
            case let .block(last, type, size):
                let contentLength = type == 1 ? 1 : size
                guard available >= contentLength else { return nil }
                let output = try decodeBlock(type: type, size: size, contentLength: contentLength)
                // A stream of known size may not pass it: it is refused at
                // the first block that does, before that block is given.
                if let decodedSize {
                    guard output.count <= decodedSize - decoded else { throw ZstdError.damaged(.contentSize) }
                    decoded += output.count
                }
                inputStart += contentLength
                if last {
                    try endBlocks()
                } else {
                    stage = .blockHeader
                }
                if !output.isEmpty { return output }
            case .checksum:
                guard available >= 4 else { return nil }
                let stored = UInt32(truncatingIfNeeded: input.littleEndian(at: inputStart, count: 4))
                inputStart += 4
                guard stored == UInt32(truncatingIfNeeded: checksum.digest()) else { throw ZstdError.checksumMismatch }
                stage = .frameStart
            }
        }
    }

    /// Says the input has ended. Call it once `next` has returned nil after
    /// the last piece.
    /// - Throws: `truncated` when the input ended inside a frame, or held no
    ///   frame at all. Bytes left over are a frame cut short too, except
    ///   after the end of a stream of known size, where they are not its own.
    package mutating func finish() throws {
        guard case .frameStart = stage, available == 0 || hasReachedKnownEnd, sawFrame else { throw ZstdError.truncated }
    }

    /// The next decoded bytes, a block's at most, taking input from `source`
    /// as it is needed; an empty array once the stream has ended soundly:
    /// at the input's end, or at the end of a stream of known size, past
    /// which `source` is not asked for more.
    /// - Parameter source: gives the next piece of input, and an empty piece
    ///   at the input's end.
    /// - Throws: `ZstdError` for a stream it refuses; `source`'s errors;
    ///   `ImportCancelled` when the import running here is cancelled.
    package mutating func read(from source: () throws -> [UInt8]) throws -> [UInt8] {
        while true {
            if let piece = try next() { return piece }
            if hasReachedKnownEnd { return [] }
            // Empty blocks and skippable frames decode to nothing, so a
            // stream of them gives its reader no piece, and no chance to
            // stop: the import's cancellation is asked before each piece of
            // input is taken.
            try ImportCancellation.throwIfCancelled()
            let more = try source()
            guard !more.isEmpty else {
                try finish()
                return []
            }
            feed(more)
        }
    }

    /// Decodes a whole stream held in memory.
    /// - Parameters:
    ///   - windowLimit: the largest window a frame may have.
    ///   - outputLimit: the most bytes the stream may decode to.
    /// - Throws: `ZstdError`, among them `tooLarge(.output)` past
    ///   `outputLimit`.
    package static func decode(_ bytes: [UInt8], windowLimit: Int, outputLimit: Int) throws -> [UInt8] {
        var decoder = ZstdDecoder(windowLimit: windowLimit)
        decoder.feed(bytes)
        var output: [UInt8] = []
        while let piece = try decoder.next() {
            guard piece.count <= outputLimit - output.count else { throw ZstdError.tooLarge(.output) }
            output += piece
        }
        try decoder.finish()
        return output
    }

    // MARK: Frames and blocks

    /// Starts a frame: checks its header against what this decoder reads and
    /// allows, and sets the window and the block decoder up for it.
    /// - Throws: `needsDictionary`; `tooLarge(.window)` for a window, or a
    ///   single segment's content, over `windowLimit`, before anything is
    ///   allocated.
    private mutating func start(_ header: ZstdFrameHeader) throws {
        guard header.dictionaryID == 0 else { throw ZstdError.needsDictionary }
        // No match reaches past the frame's first byte, so a window larger
        // than the frame's declared size, or the stream's known size, is
        // never needed whole. A buffer sized by the known size never wraps:
        // the stream is refused at the block that passes that size, before
        // a wrap could let go of a byte a match may reach.
        let knownSize = decodedSize.map { UInt64($0) } ?? .max
        let history = min(header.windowSize, header.contentSize ?? .max, knownSize)
        guard history <= UInt64(windowLimit) else { throw ZstdError.tooLarge(.window) }
        blockMaximum = Int(min(header.windowSize, UInt64(Self.maxBlockSize)))
        // The buffer holds the window and a block, or the whole frame if that
        // is no more; only then does it never wrap.
        let span = Int(history) + blockMaximum
        let holdsWholeFrame = header.contentSize.map { $0 <= UInt64(span) } ?? false
        window.startFrame(
            windowSize: Int(min(header.windowSize, UInt64(Int.max))),
            capacity: holdsWholeFrame ? Int(header.contentSize ?? 0) : span,
            holdsWholeFrame: holdsWholeFrame
        )
        blocks.startFrame()
        checksum = ZstdXXHash64()
        self.header = header
        sawFrame = true
    }

    /// Decodes the block whose content is the next `contentLength` bytes of
    /// the input.
    /// - Returns: the bytes the block decoded to.
    /// - Throws: `damaged(.blockSize)` for a block that decodes to more than
    ///   the block maximum; `damaged(.contentSize)` for one that passes the
    ///   frame's declared size; the block decoder's errors.
    private mutating func decodeBlock(type: Int, size: Int, contentLength: Int) throws -> [UInt8] {
        // A frame of declared size may not decode past it: the block's room is
        // the smaller of the block maximum and what that size leaves.
        var maximum = blockMaximum
        var overflow = ZstdError.Damage.blockSize
        if let contentSize = header?.contentSize {
            let produced = UInt64(window.produced)
            guard produced <= contentSize else { throw ZstdError.damaged(.contentSize) }
            if contentSize - produced < UInt64(maximum) {
                maximum = Int(contentSize - produced)
                overflow = .contentSize
            }
        }
        // A raw or RLE block's size is the size it decodes to.
        guard type == 2 || size <= maximum else { throw ZstdError.damaged(overflow) }
        let start = inputStart
        let blockMaximum = blockMaximum
        let range = try input.withUnsafeBufferPointer { all in
            let content = UnsafeBufferPointer(rebasing: all[start..<(start + contentLength)])
            return try window.writeBlock(maximum: maximum, overflow: overflow) { writer in
                switch type {
                case 0: try writer.copy(content)
                case 1: try writer.fill(content[0], count: size)
                default: try blocks.decode(content, blockMaximum: blockMaximum, into: &writer)
                }
            }
        }
        let output = Array(window.buffer[range])
        if header?.hasChecksum == true { output.withUnsafeBytes { checksum.update($0) } }
        return output
    }

    /// Ends a frame's blocks: what it decoded to must be the size its header
    /// declares, and its checksum may follow.
    /// - Throws: `damaged(.contentSize)` when the sizes differ.
    private mutating func endBlocks() throws {
        if let contentSize = header?.contentSize, UInt64(window.produced) != contentSize {
            throw ZstdError.damaged(.contentSize)
        }
        stage = header?.hasChecksum == true ? .checksum : .frameStart
    }
}
