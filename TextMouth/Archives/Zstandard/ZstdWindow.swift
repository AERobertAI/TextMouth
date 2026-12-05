// Zstandard reading, phase 1: the window of decoded bytes that matches copy
// from. Written for TextMouth from RFC 8878 sections 3.1.1.1.2 (the window
// size), 3.1.1.2 (the block maximum), and 3.1.1.4 to 3.1.1.5 (sequence
// execution), after execute_match_copy in zstd's educational decoder
// (doc/educational_decoder/zstd_decompress.c; Meta Platforms, BSD:
// Vendor/package-licenses/zstd/LICENSE). The
// buffer holds the window and one block, and wraps to its start when a
// block would not fit, which is how zstd's own streaming decoder keeps its
// buffer (lib/decompress/zstd_decompress.c, the "outBuff" of
// ZSTD_decompressStream).
//
// The writer reaches the buffer through a pointer, for speed. Every method
// checks first that what it writes ends before the block's end, which is
// never past the buffer's count, and that what it copies from lies in bytes
// already written; only then does it touch memory.

/// The decoded bytes of one frame that a match may copy from: the frame's
/// window, or the whole frame when it is smaller, plus the block being
/// written.
///
/// The buffer grows as it is written (`ArchiveWindowGrowth`), so a frame
/// that declares a large window and decodes to little costs little, and no
/// growth holds two large copies of it at once. When the next block would run
/// past the buffer's capacity, the buffer starts again at index 0; the
/// stretch written before (`wrapEnd`) is still there for matches, since a
/// wrap happens only past the window's own size.
package struct ZstdWindow {
    /// The buffer: grown as needed, never past `capacity`.
    package private(set) var buffer: [UInt8] = []
    /// How far back a match may reach: the frame's window size.
    private var windowSize = 0
    /// The most bytes the buffer holds this frame.
    private var capacity = 0
    /// Whether the buffer may wrap: false when it holds the whole frame.
    private var wraps = false
    /// The index the next byte goes to.
    private var position = 0
    /// The end of the stretch written before the buffer last wrapped; 0
    /// before it has.
    private var wrapEnd = 0
    /// The bytes this frame has decoded.
    package private(set) var produced = 0

    /// Starts a frame whose matches reach `windowSize` bytes back, and whose
    /// buffer may hold `capacity` bytes. A capacity that holds the whole
    /// frame never wraps; one that does not must be the window plus a block.
    /// A buffer larger than the new capacity is let go.
    package mutating func startFrame(windowSize: Int, capacity: Int, holdsWholeFrame: Bool) {
        self.windowSize = windowSize
        self.capacity = capacity
        wraps = !holdsWholeFrame
        position = 0
        wrapEnd = 0
        produced = 0
        if buffer.count > capacity { buffer = [] }
    }

    /// Writes one block of at most `maximum` bytes through `body`.
    /// - Parameters:
    ///   - maximum: the most the block may decode to, which is never more
    ///     than the frame's block maximum.
    ///   - overflow: what writing past `maximum` is reported as.
    /// - Returns: where in `buffer` the block's bytes are.
    package mutating func writeBlock(
        maximum: Int, overflow: ZstdError.Damage, _ body: (inout ZstdWindowWriter) throws -> Void
    ) throws -> Range<Int> {
        // A wrap leaves the stretch before it in place: the position is past
        // capacity - maximum, which is the window's size, so every byte a
        // match may still reach is in it.
        if wraps && position + maximum > capacity {
            wrapEnd = position
            position = 0
        }
        let end = min(position + maximum, capacity)
        // Grown by the rule RAR's window keeps too: doubling, then the whole
        // capacity at once, so no growth holds two large copies of the buffer.
        ArchiveWindowGrowth.hold(end, in: &buffer, size: capacity)
        // The writer's settings are taken first, so nothing in the closure
        // reads `self` while the buffer is borrowed.
        let start = position
        let writerSettings = (wrapEnd: wrapEnd, windowSize: windowSize, reachBefore: min(windowSize, produced))
        let written = try buffer.withUnsafeMutableBufferPointer { storage in
            var writer = ZstdWindowWriter(
                base: storage.baseAddress, position: start, end: end, wrapEnd: writerSettings.wrapEnd,
                windowSize: writerSettings.windowSize, reachBefore: writerSettings.reachBefore, overflow: overflow
            )
            try body(&writer)
            return writer.position
        }
        position = written
        produced += written - start
        return start..<written
    }
}

/// Writes one block into a window's buffer. Each method checks its sizes
/// and offsets before it touches memory.
package struct ZstdWindowWriter {
    /// The buffer's first byte; nil only for a buffer of no bytes, which no
    /// method then touches.
    private let base: UnsafeMutablePointer<UInt8>?
    /// The index the next byte goes to.
    package private(set) var position: Int
    /// The index the block may not reach: never past the buffer's count.
    private let end: Int
    /// The end of the stretch written before the buffer wrapped, or 0.
    private let wrapEnd: Int
    /// How far back a match may reach.
    private let windowSize: Int
    /// How far back a match could reach when the block began: the window,
    /// or the bytes decoded before the block if fewer.
    private let reachBefore: Int
    /// The index the block began at.
    private let start: Int
    /// What writing past `end` is reported as.
    private let overflow: ZstdError.Damage

    /// A writer from `position` up to `end` of the buffer at `base`.
    package init(
        base: UnsafeMutablePointer<UInt8>?, position: Int, end: Int, wrapEnd: Int,
        windowSize: Int, reachBefore: Int, overflow: ZstdError.Damage
    ) {
        self.base = base
        self.position = position
        self.end = end
        self.wrapEnd = wrapEnd
        self.windowSize = windowSize
        self.reachBefore = reachBefore
        start = position
        self.overflow = overflow
    }

    /// Copies `bytes`: a raw block, or literals.
    /// - Throws: `damaged(overflow)` past the block's end.
    package mutating func copy(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        guard bytes.count <= end - position else { throw ZstdError.damaged(overflow) }
        guard let base, let source = bytes.baseAddress, !bytes.isEmpty else { return }
        (base + position).update(from: source, count: bytes.count)
        position += bytes.count
    }

    /// Writes `count` copies of `byte`: an RLE block, or RLE literals.
    /// - Throws: `damaged(overflow)` past the block's end.
    package mutating func fill(_ byte: UInt8, count: Int) throws {
        guard count <= end - position else { throw ZstdError.damaged(overflow) }
        guard let base, count > 0 else { return }
        (base + position).update(repeating: byte, count: count)
        position += count
    }

    /// Copies `length` bytes from `offset` bytes back: a match. A match
    /// closer than its length repeats its own first bytes, so it is copied in
    /// runs that double, each from bytes already written.
    /// - Throws: `damaged(.offset)` for an offset of 0, or past the window or
    ///   the bytes decoded so far; `damaged(overflow)` past the block's end.
    package mutating func copyMatch(offset: Int, length: Int) throws {
        guard offset >= 1, offset <= min(windowSize, reachBefore + (position - start)) else {
            throw ZstdError.damaged(.offset)
        }
        guard length <= end - position else { throw ZstdError.damaged(overflow) }
        guard let base, length > 0 else { return }
        var remaining = length
        if offset > position {
            // The match begins in the stretch written before the buffer
            // wrapped. That stretch ends past the window's size, so the bytes
            // are there; the check keeps every index inside it all the same.
            let back = offset - position
            guard back <= wrapEnd else { throw ZstdError.damaged(.offset) }
            let count = min(remaining, back)
            UnsafeMutableRawPointer(base + position).copyMemory(from: base + (wrapEnd - back), byteCount: count)
            position += count
            remaining -= count
        }
        // What is left copies from this stretch, which now holds at least
        // `offset` bytes before `position`.
        var run = offset
        let source = position - offset
        while remaining > 0 {
            let count = min(remaining, run)
            (base + position).update(from: base + source, count: count)
            position += count
            remaining -= count
            run += count
        }
    }
}
