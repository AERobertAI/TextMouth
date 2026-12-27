import Foundation

/// The Kindle readers share a file's storage across records and fragments.
/// Every offset is relative to the current window, even inside a larger file.
package struct ByteWindow<Storage: RandomAccessCollection & ContiguousBytes & Sendable>: Sendable
where Storage.Element == UInt8, Storage.Index == Int {
    /// A child keeps its parent's byte order and checked range of file indices.
    private enum Order { case big, little }
    package let bytes: Storage
    package let range: Range<Int>
    private let order: Order

    /// How many bytes the window shows.
    package var count: Int { range.count }

    /// Reject a field outside this window before adding any untrusted sizes.
    package func require(_ offset: Int, _ length: Int, _ what: String) throws {
        guard offset >= 0, length >= 0, offset <= count, length <= count - offset else {
            throw MOBIError.damaged("\(what) lies outside the book's data")
        }
    }

    /// The byte at `offset`.
    package func uint8(_ offset: Int, _ what: String) throws -> Int {
        try require(offset, 1, what)
        return Int(bytes[range.lowerBound + offset])
    }

    /// The 16-bit number at `offset` in the book's byte order.
    package func uint16(_ offset: Int, _ what: String) throws -> Int {
        Int(try unsigned(offset, UInt16.self, what))
    }

    /// The 32-bit number at `offset` in the book's byte order.
    package func uint32(_ offset: Int, _ what: String) throws -> Int {
        Int(try unsigned(offset, UInt32.self, what))
    }

    /// Read one complete field. Its first byte can be at any alignment.
    private func unsigned<T: FixedWidthInteger & UnsignedInteger>(_ offset: Int, _ type: T.Type, _ what: String) throws -> T {
        try require(offset, MemoryLayout<T>.size, what)
        let start = range.lowerBound + offset
        let value = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: start, as: type) }
        return order == .big ? T(bigEndian: value) : T(littleEndian: value)
    }

    /// A window onto the `length` bytes from `offset`.
    package func window(_ offset: Int, _ length: Int, _ what: String) throws -> Self {
        try require(offset, length, what)
        let start = range.lowerBound + offset
        return Self(bytes: bytes, range: start..<(start + length), order: order)
    }

    /// Match a signature only when it fits entirely inside this window.
    package func hasPrefix(_ magic: some Collection<UInt8>, at offset: Int) -> Bool {
        let length = magic.count
        guard (try? require(offset, length, "")) != nil else { return false }
        let start = range.lowerBound + offset
        return bytes[start..<(start + length)].elementsEqual(magic)
    }
}

/// KFX fields are little-endian (KFX-FORMAT-NOTES-2026-11-05.md, part 4).
package typealias KFXView = ByteWindow<[UInt8]>

extension ByteWindow where Storage == [UInt8] {
    /// A window onto the whole KFX container.
    package init(_ bytes: [UInt8]) {
        self.init(bytes: bytes, range: bytes.indices, order: .little)
    }

    /// A 64-bit offset or length past Int.max cannot refer to a file.
    package func uint64(_ offset: Int, _ what: String) throws -> Int {
        let value = try unsigned(offset, UInt64.self, what)
        guard value <= UInt64(Int.max) else {
            throw MOBIError.damaged("\(what) is larger than any file")
        }
        return Int(value)
    }
}

extension ByteWindow where Storage == Data {
    /// MOBI records use big-endian fields. Keep a memory-mapped file intact,
    /// rebasing only a slice whose first index would not match a byte offset.
    package init(_ data: Data) {
        let whole = data.startIndex == 0 ? data : Data(data)
        self.init(bytes: whole, range: 0..<whole.count, order: .big)
    }
}
