import Foundation
import TextMouthArchives

/// Reads a big-endian whole number out of bytes already read from a file:
/// the one helper the readers that walk a file's own chunks or boxes by hand
/// share (`MPEG4Boxes`, `FLACCueSheetReader`, `CAFMarkerReader`), each of
/// which checks the bounds first. The last two read those bytes with
/// `FileHandle.exactBytes(at:count:)`, below.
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

    /// Read an already checked field, which can start between word boundaries.
    fileprivate static func value<T: FixedWidthInteger & UnsignedInteger>(_ bytes: [UInt8], at offset: Int) -> T {
        bytes[offset..<(offset + MemoryLayout<T>.size)].withUnsafeBytes { T(bigEndian: $0.loadUnaligned(as: T.self)) }
    }
}

extension Array where Element == UInt8 {
    /// Match a file signature byte for byte, without copying or adding its
    /// length to an unchecked offset. An empty signature fits at the end.
    package func holds(_ text: String, at offset: Int = 0) -> Bool {
        offset >= 0 && offset <= count && self[offset...].starts(with: text.utf8)
    }

    /// An unsigned field, most significant byte first. Subtract the fixed
    /// width so the last possible start is computed once in a loop and an
    /// offset of Int.max is rejected without overflowing.
    func bigEndian<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type, at offset: Int) -> T? {
        guard offset >= 0, offset <= count - MemoryLayout<T>.size else { return nil }
        return BigEndianBytes.value(self, at: offset)
    }

    /// The same field with its least significant byte first.
    func littleEndian<T: FixedWidthInteger & UnsignedInteger>(_ type: T.Type, at offset: Int) -> T? {
        bigEndian(type, at: offset)?.byteSwapped
    }

    /// Appends `value` as two little-endian bytes.
    package mutating func appendLittleEndian(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    /// Appends `value` as four little-endian bytes.
    package mutating func appendLittleEndian(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }

    /// Stores `value` as two little-endian bytes at `index`; the caller keeps two bytes there.
    package mutating func setLittleEndian(_ value: UInt16, at index: Int) {
        self[index] = UInt8(truncatingIfNeeded: value)
        self[index + 1] = UInt8(truncatingIfNeeded: value >> 8)
    }

    /// Stores `value` as four little-endian bytes at `index`; the caller keeps four bytes there.
    package mutating func setLittleEndian(_ value: UInt32, at index: Int) {
        setLittleEndianWord32(value, at: index)
    }
}

// MARK: - Reading the Bytes

extension FileHandle {
    /// Exactly `count` bytes of the file at `offset`, or nil when it gives
    /// fewer or cannot be read: the one read the readers that walk a file's
    /// own chunks or boxes by hand make (`BigEndianBytes`' readers).
    package func exactBytes(at offset: UInt64, count: Int) -> [UInt8]? {
        guard count >= 0, (try? seek(toOffset: offset)) != nil,
              let data = try? read(upToCount: count), data.count == count else { return nil }
        return [UInt8](data)
    }
}
