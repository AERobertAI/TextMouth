// Zstandard reading, phase 1: frame headers. Written for TextMouth from
// RFC 8878 section 3.1.1.1 (zstd's doc/zstd_compression_format.md,
// "Frame_Header", format 0.4.3), after parse_frame_header in zstd's
// educational decoder (doc/educational_decoder/zstd_decompress.c; Meta
// Platforms, BSD: Vendor/package-licenses/zstd/LICENSE).

/// A Zstandard frame's header: what the decoder needs before the first
/// block.
package struct ZstdFrameHeader: Equatable {
    /// How far back a match may reach: the window descriptor's size, or a
    /// single-segment frame's content size. Up to 3.75 TB for the first, and
    /// any 64-bit size for the second: the decoder checks it against its
    /// limit before it allocates anything.
    package let windowSize: UInt64
    /// The decoded size the header declares, if it declares one.
    package let contentSize: UInt64?
    /// Whether a 4-byte checksum follows the last block.
    package let hasChecksum: Bool
    /// The dictionary the frame names; 0 names none.
    package let dictionaryID: UInt32
    /// The header's length in bytes, after the magic number.
    package let length: Int

    /// The header at the start of `bytes`, which follow a frame's magic
    /// number, or nil when `bytes` end before the header does. The first byte
    /// says which fields follow: a window descriptor unless the frame is a
    /// single segment, a dictionary ID of 0 to 4 bytes, and a content size of
    /// 0 to 8 bytes (2 bytes count from 256).
    /// - Throws: `damaged(.frameHeader)` when the reserved bit is set.
    package static func parse(_ bytes: ArraySlice<UInt8>) throws -> ZstdFrameHeader? {
        guard let descriptor = bytes.first else { return nil }
        guard descriptor & 0x08 == 0 else { throw ZstdError.damaged(.frameHeader) }
        let singleSegment = descriptor & 0x20 != 0
        let dictionaryIDSize = [0, 1, 2, 4][Int(descriptor & 3)]
        let contentSizeSize = [singleSegment ? 1 : 0, 2, 4, 8][Int(descriptor >> 6)]
        let length = 1 + (singleSegment ? 0 : 1) + dictionaryIDSize + contentSizeSize
        guard bytes.count >= length else { return nil }
        var position = bytes.startIndex + 1
        var windowSize: UInt64 = 0
        if !singleSegment {
            // The window is 2^(10 + exponent), plus eighths of it.
            let windowDescriptor = bytes[position]
            position += 1
            let base = UInt64(1) << (10 + UInt64(windowDescriptor >> 3))
            windowSize = base + base / 8 * UInt64(windowDescriptor & 7)
        }
        let dictionaryID = UInt32(truncatingIfNeeded: bytes.littleEndian(at: position, count: dictionaryIDSize))
        position += dictionaryIDSize
        var contentSize: UInt64?
        if contentSizeSize > 0 {
            contentSize = bytes.littleEndian(at: position, count: contentSizeSize) + (contentSizeSize == 2 ? 256 : 0)
        }
        if singleSegment { windowSize = contentSize ?? 0 }
        return ZstdFrameHeader(
            windowSize: windowSize, contentSize: contentSize, hasChecksum: descriptor & 0x04 != 0,
            dictionaryID: dictionaryID, length: length
        )
    }
}
