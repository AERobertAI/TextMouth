import Foundation

/// Reads a big-endian whole number out of bytes already read from a file:
/// the one helper the readers that walk a file's own chunks or boxes by hand
/// share (`NeroChapterReader`, `FLACCueSheetReader`, `CAFMarkerReader`),
/// each of which checks the bounds first.
package enum BigEndianBytes {
    /// The 16-bit value whose bytes start at `offset`; the caller has
    /// checked that `offset + 2` is within `bytes`.
    package static func uint16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        value(bytes, at: offset)
    }

    /// The 32-bit value whose bytes start at `offset`; the caller has
    /// checked that `offset + 4` is within `bytes`.
    package static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        value(bytes, at: offset)
    }

    /// The 64-bit value whose bytes start at `offset`; the caller has
    /// checked that `offset + 8` is within `bytes`.
    package static func uint64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        value(bytes, at: offset)
    }

    /// The `Value` whose `Value.bitWidth / 8` bytes start at `offset`, most
    /// significant first.
    private static func value<Value: FixedWidthInteger & UnsignedInteger>(_ bytes: [UInt8], at offset: Int) -> Value {
        bytes[offset..<(offset + Value.bitWidth / 8)].reduce(0) { $0 << 8 | Value($1) }
    }
}
