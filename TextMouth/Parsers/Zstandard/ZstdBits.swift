// Zstandard reading, phase 1: the backward bitstream that Huffman-coded
// literals, FSE-coded Huffman weights, and sequences are read from. Written
// for TextMouth from RFC 8878 sections 4.1 and 4.2.2 (zstd's
// doc/zstd_compression_format.md, "Huffman-coded Streams" and "Decoding
// Sequences"), after STREAM_read_bits and highest_set_bit in zstd's
// educational decoder (doc/educational_decoder/zstd_decompress.c; Meta
// Platforms, BSD: Vendor/package-licenses/zstd/LICENSE).
//
// The reader reaches the stream through an UnsafeBufferPointer, for speed.
// Its one subscript, `bytes[next]`, runs only after `next >= 0` is checked,
// and `next` starts at the buffer's own last index, so no read leaves the
// stream.

/// The little-endian number of the `count` bytes (8 at most) at `position` of
/// `bytes`, which the caller has checked are there: the frame's, block's, and
/// sections' header fields.
func zstdLittleEndian<Bytes: RandomAccessCollection>(_ bytes: Bytes, at position: Int, count: Int) -> UInt64
where Bytes.Element == UInt8, Bytes.Index == Int {
    var value: UInt64 = 0
    for index in 0..<count { value |= UInt64(bytes[position + index]) << (8 * UInt64(index)) }
    return value
}

/// A backward bitstream. Its bytes are one little-endian number whose last
/// byte holds a 1 bit, the end mark, just above the first bit to read;
/// reading takes the highest bits first and goes down to the stream's first
/// bit.
///
/// Bits asked for past the stream's start read as 0 and are counted, as the
/// format's decoders count them: a stream is sound only when its last read
/// ends exactly at its first bit (`isUsedExactly`).
struct ZstdBackwardBits {
    /// The stream's bytes.
    private let bytes: UnsafeBufferPointer<UInt8>
    /// The index of the next byte to load: bytes load from the end down, and
    /// -1 means every byte is loaded.
    private var next: Int
    /// Loaded bits; the unread ones are the low `count` bits.
    private var container: UInt64
    /// How many of `container`'s low bits are unread; negative once reads
    /// have passed the stream's start.
    private var count: Int

    /// A reader of `bytes`, whose last byte holds the end mark.
    /// - Throws: `damaged(damage)` for an empty stream or a last byte of 0,
    ///   which has no end mark.
    init(_ bytes: UnsafeBufferPointer<UInt8>, damage: ZstdError.Damage) throws {
        guard let last = bytes.last, last != 0 else { throw ZstdError.damaged(damage) }
        // The end mark is the last byte's highest 1 bit; the bits below it
        // are the first to read.
        let markBit = 7 - last.leadingZeroBitCount
        self.bytes = bytes
        container = UInt64(last) & ((1 << UInt64(markBit)) - 1)
        count = markBit
        next = bytes.count - 2
    }

    /// Whether reads have gone past the stream's start.
    var isOverrun: Bool { count < 0 }

    /// Whether every bit has been read, and none past the stream's start.
    var isUsedExactly: Bool { count == 0 && next < 0 }

    /// Loads whole bytes below those already loaded, until more than 56 bits
    /// are unread or no byte is left. Stale bits above the unread ones may
    /// stay in `container`; every read masks them off.
    @inline(__always)
    private mutating func refill() {
        while count <= 56, next >= 0 {
            container = container << 8 | UInt64(bytes[next])
            next -= 1
            count += 8
        }
    }

    /// Reads the next `width` bits (0 to 56), the highest first.
    /// - Returns: the bits as a number; past the stream's start, the bits
    ///   left fill its top and 0 fills the rest.
    @inline(__always)
    mutating func read(_ width: Int) -> Int {
        let value = peek(width)
        count -= width
        return value
    }

    /// The next `width` bits (0 to 56), as `read` gives them, without reading
    /// them.
    @inline(__always)
    mutating func peek(_ width: Int) -> Int {
        if count < width { refill() }
        let mask = (UInt64(1) << UInt64(width)) &- 1
        if count >= width {
            return Int(truncatingIfNeeded: (container >> UInt64(count - width)) & mask)
        }
        // Past the stream's start: what is left is the value's top.
        guard count > 0 else { return 0 }
        return Int(truncatingIfNeeded: (container << UInt64(width - count)) & mask)
    }

    /// Passes over `width` bits that `peek` showed.
    @inline(__always)
    mutating func skip(_ width: Int) {
        count -= width
    }
}
