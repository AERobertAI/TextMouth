// RAR reading (FMT58), ported from rardecode v2.4.6 (Nicholas Waples,
// BSD 2-clause; see Licenses/rardecode/LICENSE): archive.go's `readBuf`, and
// the part of bufio.go and volume.go that reads one volume's bytes.

import Foundation

// MARK: - A volume's bytes

/// One volume of an archive: a file, or bytes in memory. Headers are read
/// from it a few bytes at a time and members' data by offset, so an archive
/// is never read whole.
protocol ArchiveVolume {
    /// The volume's size in bytes.
    var byteCount: Int64 { get }

    /// Up to `count` bytes starting at `offset`: fewer only where the volume
    /// ends, and none past its end.
    func bytes(at offset: Int64, count: Int) throws -> [UInt8]

    /// Lets go of what the volume holds open while it is not read; the next
    /// read takes it again. An archive of a thousand volumes would otherwise
    /// hold a thousand files open, past what an app may.
    func releaseHandle()
}

extension ArchiveVolume {
    func releaseHandle() {}
}

/// A volume held in memory, for tests and for bytes already read.
struct ArchiveMemoryVolume: ArchiveVolume {
    /// The volume's bytes.
    let data: [UInt8]

    var byteCount: Int64 { Int64(data.count) }

    func bytes(at offset: Int64, count: Int) throws -> [UInt8] {
        guard offset >= 0, offset < byteCount, count > 0 else { return [] }
        let start = Int(offset)
        return Array(data[start..<min(data.count, start + min(count, data.count))])
    }
}

/// A volume read from a file, by offset, through one descriptor, opened
/// when the volume is read and closed when it is released.
final class ArchiveFileVolume: ArchiveVolume {
    /// The file.
    private let url: URL
    /// The file, while it is open.
    private var handle: FileHandle?
    let byteCount: Int64

    /// Opens the file at `url` for reading, and sizes it.
    /// - Throws: the file system's error when it cannot be opened or sized.
    init(url: URL) throws {
        self.url = url
        let handle = try FileHandle(forReadingFrom: url)
        byteCount = Int64(clamping: try handle.seekToEnd())
        self.handle = handle
    }

    deinit {
        releaseHandle()
    }

    /// Whether the file is open now, for tests.
    var isOpen: Bool { handle != nil }

    func releaseHandle() {
        try? handle?.close()
        handle = nil
    }

    func bytes(at offset: Int64, count: Int) throws -> [UInt8] {
        guard offset >= 0, offset < byteCount, count > 0 else { return [] }
        let handle = try handle ?? FileHandle(forReadingFrom: url)
        self.handle = handle
        let wanted = Int(min(Int64(count), byteCount - offset))
        var result = [UInt8](repeating: 0, count: wanted)
        var filled = 0
        // `pread` keeps no position, so reads by offset never disturb each other.
        while filled < wanted {
            let got = result.withUnsafeMutableBytes { buffer in
                pread(handle.fileDescriptor, buffer.baseAddress.map { $0 + filled }, wanted - filled, off_t(offset) + off_t(filled))
            }
            if got < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            // The file was cut short since it was sized.
            guard got > 0 else { break }
            filled += got
        }
        result.removeLast(wanted - filled)
        return result
    }
}

/// A place in a volume, moved forward as headers are read and data skipped.
struct RARVolumeCursor {
    /// The volume read.
    let volume: any ArchiveVolume
    /// The offset of the next byte.
    private(set) var offset: Int64

    /// A cursor at `offset` in `volume`.
    init(volume: any ArchiveVolume, offset: Int64 = 0) {
        self.volume = volume
        self.offset = offset
    }

    /// The bytes from the cursor to the volume's end.
    var remaining: Int64 { max(0, volume.byteCount - offset) }

    /// The next `count` bytes.
    /// - Throws: `RARError.truncated` when the volume ends before them.
    mutating func read(_ count: Int) throws -> [UInt8] {
        guard count >= 0, Int64(count) <= remaining else { throw RARError.truncated }
        let bytes = try volume.bytes(at: offset, count: count)
        guard bytes.count == count else { throw RARError.truncated }
        offset += Int64(count)
        return bytes
    }

    /// Passes over `count` bytes of data (rardecode's `Discard`).
    /// - Throws: `RARError.truncated` when the volume ends before them.
    mutating func skip(_ count: Int64) throws {
        guard count >= 0, count <= remaining else { throw RARError.truncated }
        offset += count
    }
}

// MARK: - A header's fields

/// The bytes of one header, read field by field (rardecode's `readBuf`).
/// Every read checks what is left and throws instead of trapping.
struct RARBytes {
    /// The bytes not yet read.
    private(set) var rest: ArraySlice<UInt8>
    /// What a read past the end throws: each header kind has its own.
    private let shortError: RARError

    /// A reader over `bytes`, whose short reads throw `shortError`.
    init(_ bytes: ArraySlice<UInt8>, shortError: RARError = .damaged(.header)) {
        rest = bytes
        self.shortError = shortError
    }

    /// How many bytes are left.
    var count: Int { rest.count }

    /// The next `count` bytes.
    mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= rest.count else { throw shortError }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }

    /// The next `count` bytes as a little-endian number; `count` is 1 to 8.
    private mutating func littleEndian(_ count: Int) throws -> UInt64 {
        try RARBytes.littleEndian(bytes(count))
    }

    /// `bytes`, at most eight, as a little-endian number.
    static func littleEndian(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.littleEndian(at: bytes.startIndex, count: min(bytes.count, 8))
    }

    /// The next byte.
    mutating func byte() throws -> UInt8 { UInt8(truncatingIfNeeded: try littleEndian(1)) }
    /// The next two bytes as a number.
    mutating func uint16() throws -> UInt16 { UInt16(truncatingIfNeeded: try littleEndian(2)) }
    /// The next four bytes as a number.
    mutating func uint32() throws -> UInt32 { UInt32(truncatingIfNeeded: try littleEndian(4)) }
    /// The next eight bytes as a number.
    mutating func uint64() throws -> UInt64 { try littleEndian(8) }

    /// RAR 5's variable-length number: seven bits a byte, lowest first, the
    /// high bit set on every byte but the last (rardecode's `uvarint`). As
    /// there, a number cut short by the header's end, or one past 64 bits,
    /// reads as 0 and takes the bytes it used; the length checks that follow
    /// every such number refuse the header.
    mutating func uvarint() -> UInt64 {
        var value: UInt64 = 0
        for (index, byte) in rest.prefix(11).enumerated() {
            // An eleventh byte: the number is past 64 bits.
            if index == 10 {
                rest = rest.dropFirst(11)
                return 0
            }
            if byte < 0x80 {
                rest = rest.dropFirst(index + 1)
                // The tenth byte may carry only the 64th bit.
                return index == 9 && byte > 1 ? 0 : value | UInt64(byte) << UInt64(7 * index)
            }
            value |= UInt64(byte & 0x7F) << UInt64(7 * index)
        }
        // Cut short by the header's end.
        rest = rest.dropFirst(rest.count)
        return 0
    }

    /// `uvarint()` as a size that fits `Int`.
    /// - Throws: the header's error for a number past `Int.max`.
    mutating func uvarintSize() throws -> Int {
        guard let size = Int(exactly: uvarint()) else { throw shortError }
        return size
    }
}

// MARK: - Little-endian words in a buffer

extension Array where Element == UInt8 {
    /// The little-endian 32-bit word at `index`: the one reader of such
    /// words in a filter's stretch or in the RAR 3 virtual machine's memory
    /// (Go's `binary.LittleEndian.Uint32`, as rardecode calls it). The
    /// caller keeps four bytes at `index`.
    func littleEndianWord32(at index: Int) -> UInt32 {
        UInt32(self[index]) | UInt32(self[index + 1]) << 8 | UInt32(self[index + 2]) << 16 | UInt32(self[index + 3]) << 24
    }

    /// Stores `value` as four little-endian bytes at `index` (Go's
    /// `binary.LittleEndian.PutUint32`). The caller keeps four bytes there.
    mutating func setLittleEndianWord32(_ value: UInt32, at index: Int) {
        self[index] = UInt8(truncatingIfNeeded: value)
        self[index + 1] = UInt8(truncatingIfNeeded: value >> 8)
        self[index + 2] = UInt8(truncatingIfNeeded: value >> 16)
        self[index + 3] = UInt8(truncatingIfNeeded: value >> 24)
    }
}

// MARK: - Little-endian numbers of any width

extension RandomAccessCollection where Element == UInt8, Index == Int {
    /// The little-endian number of the `count` bytes (eight at most) at
    /// `position`, which the caller keeps: the one reader of such fields in
    /// RAR's and 7z's headers and in Zstandard's frames, blocks, and table
    /// descriptions (FMT62), over an array, a slice, or a buffer alike. A
    /// slice's `position` is its own index, as its subscript takes.
    func littleEndian(at position: Int, count: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<count { value |= UInt64(self[position + index]) << (8 * UInt64(index)) }
        return value
    }
}
