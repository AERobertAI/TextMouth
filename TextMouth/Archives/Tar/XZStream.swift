// tar archives and compressed files (FMT61): the .xz container, written for
// TextMouth from the xz file format's description (xz-file-format.txt,
// version 1.2.1; Lasse Collin and Igor Pavlov, public domain). Its blocks'
// LZMA2 data and their BCJ and delta filters are decoded by the 7z reader's
// own stages (`LZMA2Stream`, `SevenZipFilterStream`; FMT60), so one LZMA2
// decoder serves both formats. CRC32 is zlib's, SHA-256 CommonCrypto's, and
// CRC64 is the format's own table (its section 6).

import CommonCrypto
import Foundation
import TextMouthBase

/// An .xz file, decoded: one stream or several, each a header, its blocks,
/// an index, and a footer, with zero padding between streams (xz file
/// format, 2). Every check is verified as it is reached: each block header's
/// CRC32, each block's check (none, CRC32, CRC64, or SHA-256) over its
/// bytes, the index's records against the blocks read and its CRC32, and the
/// footer against the header and the index. A block's dictionary is never
/// larger than the block can use (its declared size, when it declares one),
/// nor than the device's cap (`ArchiveReaderLimits.memory`).
package final class XZStream: CompressedStream {
    /// The six bytes every stream starts with, and the two it ends with.
    private static let footerMagic: [UInt8] = [0x59, 0x5A]
    /// The size of a stream's header, and of its footer.
    private static let streamHeaderSize = 12

    private var input: StreamInput
    private let limits: ArchiveReaderLimits

    /// Where the reading is.
    private enum Phase {
        /// Before a stream's header, or the stream padding and the file's
        /// end that may come instead; `first` for the file's first stream,
        /// which nothing may precede.
        case streamStart(first: Bool)
        /// Inside a stream, before a block's header or the index.
        case blockOrIndex
        /// Inside a block.
        case block(XZBlock)
        case ended
    }
    private var phase = Phase.streamStart(first: true)

    /// The stream being read: its flags, the kind of check its blocks
    /// keep, and the blocks read so far, with a digest of each one's sizes
    /// as its index must list them.
    private var streamFlags: [UInt8] = []
    private var check = XZCheck.Kind.none
    private var blockCount: UInt64 = 0
    private var blockSizes = XZSHA256()

    /// The .xz file that fills `volume`.
    package init(volume: any ArchiveVolume, limits: ArchiveReaderLimits) {
        input = StreamInput(volume: volume)
        self.limits = limits
    }

    package func read() throws -> [UInt8] {
        while true {
            switch phase {
            case .streamStart(let first):
                phase = try readStreamHeader(first: first) ? .blockOrIndex : .ended
            case .blockOrIndex:
                // A block may decode to nothing, so a stream of such blocks
                // gives its reader no piece, and no chance to stop: the
                // import's cancellation is asked here, once a block.
                try ImportCancellation.throwIfCancelled()
                try input.fill(1)
                guard let indicator = input.window.first else { throw TarError.damaged(.truncatedStream) }
                if indicator == 0 {
                    try readIndexAndFooter()
                    phase = .streamStart(first: false)
                } else {
                    phase = .block(try XZBlock(reading: &input, check: check, limits: limits))
                }
            case .block(let block):
                let piece = try block.read()
                if !piece.isEmpty { return piece }
                let sizes = try block.finish(&input)
                blockCount += 1
                blockSizes.update(sizes)
                phase = .blockOrIndex
            case .ended:
                return []
            }
        }
    }

    // MARK: Streams

    /// Reads the next stream's header, after any stream padding (2.2); false
    /// at the file's end, which may follow padding but not begin the file.
    /// - Throws: `damaged(.xz)` for padding that is not whole groups of four
    ///   zeros, or a header that is not one.
    private func readStreamHeader(first: Bool) throws -> Bool {
        while !first {
            try input.fill(4)
            if input.window.isEmpty { return false }
            guard input.window.count >= 4 else { throw TarError.damaged(.xz) }
            guard input.window.prefix(4).allSatisfy({ $0 == 0 }) else { break }
            input.take(4)
        }
        let header = try input.read(Self.streamHeaderSize, orElse: first ? .xz : .truncatedStream)
        guard header.starts(with: StreamCompression.xz.magic) else { throw TarError.damaged(.xz) }
        let flags = Array(header[6..<8])
        guard ArchiveCRC32.checksum(flags[...]) == header.littleEndianWord32(at: 8) else { throw TarError.damaged(.xz) }
        // The first byte is 0, and the second's high nibble reserved (2.1.1.2).
        guard flags[0] == 0, flags[1] & 0xF0 == 0, let kind = XZCheck.Kind(rawValue: flags[1]) else {
            // A reserved check kind under a sound CRC32 comes from a later
            // format no writer uses; it is refused as damage, as a field no
            // reader can trust.
            throw TarError.damaged(.xz)
        }
        streamFlags = flags
        check = kind
        blockCount = 0
        blockSizes = XZSHA256()
        return true
    }

    /// Reads the stream's index (4) and footer (2.1.2): the index must list
    /// the blocks read, each by the sizes read, and the footer must repeat
    /// the header's flags and give the index's size.
    private func readIndexAndFooter() throws {
        var index = XZIndexReader(input: input)
        guard try index.byte() == 0 else { throw TarError.damaged(.xz) }
        guard try index.number() == blockCount else { throw TarError.damaged(.xz) }
        var listed = XZSHA256()
        for _ in 0..<blockCount {
            let unpadded = try index.number()
            let uncompressed = try index.number()
            listed.update((unpadded, uncompressed))
        }
        guard listed.digest() == blockSizes.digest() else { throw TarError.damaged(.xz) }
        while index.count % 4 != 0 {
            guard try index.byte() == 0 else { throw TarError.damaged(.xz) }
        }
        let crc = index.crc
        let indexSize = index.count + 4
        input = index.input
        let stored = try input.read(4)
        guard stored.littleEndianWord32(at: 0) == crc else { throw TarError.damaged(.xz) }

        let footer = try input.read(Self.streamHeaderSize)
        guard ArchiveCRC32.checksum(footer[4..<10]) == footer.littleEndianWord32(at: 0),
              (Int64(footer.littleEndianWord32(at: 4)) + 1) * 4 == indexSize,
              Array(footer[8..<10]) == streamFlags,
              Array(footer[10..<12]) == Self.footerMagic else { throw TarError.damaged(.xz) }
    }
}

// MARK: - A Block

/// One block of an .xz stream (3): its header, read when it is opened, and
/// its bytes, decoded by the 7z reader's LZMA2 stage and filters as they
/// are asked for and checked against the block's own check at its end.
private final class XZBlock {
    /// The filters a block may name (5.3), by ID, with the name a refusal
    /// gives those that are not read.
    private static let lzma2: UInt64 = 0x21
    private static let unreadFilters: [UInt64: String] = [
        0x05: "PowerPC", 0x06: "IA-64", 0x08: "ARM-Thumb", 0x09: "SPARC", 0x0B: "RISC-V" // l10n: no (the filters' technical names)
    ]

    /// The block's decoded bytes: its last filter's output.
    private let output: any SevenZipStream
    /// The LZMA2 stage, which counts the compressed bytes it takes.
    private let lzma2Stage: LZMA2Stream
    /// Where the compressed data starts, and the header's size.
    private let dataStart: Int64
    private let headerSize: Int
    /// The sizes the header declares, if it does.
    private let compressedSize: Int64?
    private let uncompressedSize: Int64?
    /// The check over the decoded bytes, and how many have been decoded.
    private var check: XZCheck
    private var decoded: Int64 = 0

    /// Reads the block header at `input`'s place (3.1) and readies its
    /// filter chain over the data after it.
    /// - Throws: `damaged(.xz)` for a header whose CRC32, flags, sizes,
    ///   filters, or padding are wrong; `unsupported(.method)` for a filter
    ///   that is not read; `tooLarge(.dictionary)` past the device's cap.
    init(reading input: inout StreamInput, check kind: XZCheck.Kind, limits: ArchiveReaderLimits) throws {
        try input.fill(1)
        let sizeByte = Int(input.window.first ?? 0)
        headerSize = (sizeByte + 1) * 4
        let header = try input.read(headerSize)
        guard ArchiveCRC32.checksum(header[..<(headerSize - 4)]) == header.littleEndianWord32(at: headerSize - 4) else {
            throw TarError.damaged(.xz)
        }
        var fields = XZFields(header[2..<(headerSize - 4)])
        let flags = header[1]
        guard flags & 0x3C == 0 else { throw TarError.damaged(.xz) }
        compressedSize = flags & 0x40 != 0 ? try fields.size() : nil
        uncompressedSize = flags & 0x80 != 0 ? try fields.size() : nil
        if let compressedSize, compressedSize == 0 { throw TarError.damaged(.xz) }

        // The filters, the last LZMA2 and the others BCJ or delta (5.2).
        var filters: [any SevenZipFilter] = []
        var dictionary: UInt8?
        let count = Int(flags & 0x03) + 1
        for position in 0..<count {
            let id = try fields.number()
            let properties = try fields.bytes(Int(try fields.number()))
            let isLast = position == count - 1
            if id == Self.lzma2 {
                // One byte: a dictionary size of 0 to 40, its top two bits reserved.
                guard isLast, properties.count == 1, let byte = properties.first, byte <= 40 else { throw TarError.damaged(.xz) }
                dictionary = byte
            } else if let name = Self.unreadFilters[id] {
                throw TarError.unsupported(.method(name))
            } else {
                guard !isLast else { throw TarError.damaged(.xz) }
                filters.append(try Self.filter(id, properties: properties))
            }
        }
        // The header's padding is zeros (3.1.6).
        guard let dictionary, fields.rest.allSatisfy({ $0 == 0 }) else { throw TarError.damaged(.xz) }

        dataStart = input.offset
        let packed = SevenZipPackStream(
            volume: input.volume, offset: dataStart, size: compressedSize ?? max(input.volume.byteCount - dataStart, 0))
        do {
            lzma2Stage = try LZMA2Stream(
                source: packed, properties: [dictionary], unpackedSize: uncompressedSize ?? .max, memoryLimit: limits.memory)
        } catch let error as SevenZipError {
            throw Self.tarError(for: error)
        }
        // The first filter listed is the last undone.
        output = filters.reversed().reduce(lzma2Stage as any SevenZipStream) { SevenZipFilterStream(source: $0, filter: $1) }
        check = XZCheck(kind)
    }

    /// The BCJ or delta filter `id` names, with its properties: a delta
    /// filter's distance, and a BCJ filter's start offset, which must be a
    /// multiple of its instructions' alignment (5.3.2).
    /// - Throws: `damaged(.xz)` for an ID no xz writer uses, or properties
    ///   that are wrong for the filter.
    private static func filter(_ id: UInt64, properties: ArraySlice<UInt8>) throws -> any SevenZipFilter {
        if id == 0x03 {
            guard properties.count == 1, let distance = properties.first else { throw TarError.damaged(.xz) }
            return SevenZipDeltaFilter(property: distance)
        }
        guard properties.isEmpty || properties.count == 4 else { throw TarError.damaged(.xz) }
        let start = properties.isEmpty ? 0 : Array(properties).littleEndianWord32(at: 0)
        switch id {
        case 0x04:
            return SevenZipX86Filter(start: start)
        case 0x07 where start % 4 == 0:
            return SevenZipARMFilter(start: start)
        case 0x0A where start % 4 == 0:
            return SevenZipARM64Filter(start: start)
        default:
            throw TarError.damaged(.xz)
        }
    }

    /// The next decoded bytes, checked against the declared size as they
    /// come; none at the block's end.
    func read() throws -> [UInt8] {
        let piece: [UInt8]
        do {
            piece = try output.read()
        } catch let error as SevenZipError {
            throw Self.tarError(for: error)
        } catch {
            // The file could not be read.
            throw TarError.damaged(.truncatedStream)
        }
        decoded += Int64(piece.count)
        if let uncompressedSize, decoded > uncompressedSize { throw TarError.damaged(.xz) }
        check.update(piece[...])
        return piece
    }

    /// Ends the block once its bytes are all read: its sizes against the
    /// header's, its padding (3.3), and its check (3.4), leaving `input`
    /// after it.
    /// - Returns: the block's unpadded and uncompressed sizes, as the index
    ///   lists them (4.3).
    func finish(_ input: inout StreamInput) throws -> (unpadded: UInt64, uncompressed: UInt64) {
        let consumed = lzma2Stage.consumed
        guard consumed == (compressedSize ?? consumed), decoded == (uncompressedSize ?? decoded) else {
            throw TarError.damaged(.xz)
        }
        input.seek(to: dataStart + consumed)
        let padding = Int((4 - consumed % 4) % 4)
        guard try input.read(padding).allSatisfy({ $0 == 0 }) else { throw TarError.damaged(.xz) }
        guard try input.read(check.kind.size) == check.digest() else { throw TarError.damaged(.xzCheck) }
        return (UInt64(headerSize) + UInt64(consumed) + UInt64(check.kind.size), UInt64(decoded))
    }

    /// The `TarError` a 7z stage's error comes to here.
    private static func tarError(for error: SevenZipError) -> TarError {
        switch error {
        case .tooLarge: return .tooLarge(.dictionary)
        case .truncated: return .damaged(.truncatedStream)
        default: return .damaged(.lzma2)
        }
    }
}

// MARK: - Fields

/// The fields of a block header, read from its bytes: the format's
/// variable-length numbers (1.2) and runs of bytes, each read checking
/// what is left.
private struct XZFields {
    /// The bytes not yet read.
    private(set) var rest: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) {
        rest = bytes
    }

    /// The next variable-length number.
    /// - Throws: `damaged(.xz)` for one cut short, longer than nine bytes,
    ///   or with a needless zero byte (1.2's `decode`).
    mutating func number() throws -> UInt64 {
        var read = XZNumber()
        while true {
            guard let byte = rest.first else { throw TarError.damaged(.xz) }
            rest = rest.dropFirst()
            if let value = try read.add(byte) { return value }
        }
    }

    /// The next number as a size, which no size passes `Int64.max`.
    mutating func size() throws -> Int64 {
        guard let size = Int64(exactly: try number()) else { throw TarError.damaged(.xz) }
        return size
    }

    /// The next `count` bytes.
    mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= rest.count else { throw TarError.damaged(.xz) }
        defer { rest = rest.dropFirst(count) }
        return rest.prefix(count)
    }
}

/// One variable-length number of the format (1.2), built a byte at a time:
/// seven bits a byte, lowest first, every byte but the last with its high
/// bit set, at most nine bytes, and no zero byte after the first.
private struct XZNumber {
    private var value: UInt64 = 0
    private var count = 0

    /// Adds `byte`; the number once it is whole.
    /// - Throws: `damaged(.xz)` for a tenth byte or a needless zero.
    mutating func add(_ byte: UInt8) throws -> UInt64? {
        guard count < 9, count == 0 || byte != 0 else { throw TarError.damaged(.xz) }
        value |= UInt64(byte & 0x7F) << UInt64(7 * count)
        count += 1
        return byte & 0x80 == 0 ? value : nil
    }
}

/// The index of a stream, read a byte at a time from the file, counting its
/// bytes and their CRC32, which its last field records (4.5).
private struct XZIndexReader {
    /// The file, at the index's next byte.
    private(set) var input: StreamInput
    /// The index's bytes read so far, and their CRC32.
    private(set) var count = 0
    private var checksum = ArchiveCRC32()

    init(input: StreamInput) {
        self.input = input
    }

    /// The CRC32 of the bytes read.
    var crc: UInt32 { checksum.value }

    /// The next byte.
    mutating func byte() throws -> UInt8 {
        let byte = try input.read(1)
        checksum.update(byte[...])
        count += 1
        return byte[0]
    }

    /// The next variable-length number.
    mutating func number() throws -> UInt64 {
        var read = XZNumber()
        while true {
            if let value = try read.add(try byte()) { return value }
        }
    }
}

// MARK: - Checks

/// A block's check over its decoded bytes (3.4), of the kind its stream's
/// flags name (2.1.1.2).
package struct XZCheck {
    /// The kinds of check, by their IDs; the IDs the format reserves are
    /// not read.
    package enum Kind: UInt8 {
        case none = 0x00
        case crc32 = 0x01
        case crc64 = 0x04
        case sha256 = 0x0A

        /// The check's size in bytes.
        package var size: Int {
            switch self {
            case .none: return 0
            case .crc32: return 4
            case .crc64: return 8
            case .sha256: return 32
            }
        }
    }

    package let kind: Kind
    private var crc32 = ArchiveCRC32()
    private var crc64 = XZCRC64()
    private var sha256 = XZSHA256()

    package init(_ kind: Kind) {
        self.kind = kind
    }

    /// Adds `bytes`.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        switch kind {
        case .none: break
        case .crc32: crc32.update(bytes)
        case .crc64: crc64.update(bytes)
        case .sha256: sha256.update(bytes)
        }
    }

    /// The check of the bytes added, as the block stores it: CRC32 and
    /// CRC64 little-endian, SHA-256 as its digest.
    package mutating func digest() -> [UInt8] {
        switch kind {
        case .none: return []
        case .crc32: return (0..<4).map { UInt8(truncatingIfNeeded: crc32.value >> (8 * $0)) }
        case .crc64: return (0..<8).map { UInt8(truncatingIfNeeded: crc64.value >> UInt64(8 * $0)) }
        case .sha256: return sha256.digest()
        }
    }
}

/// The CRC64 the format uses (ECMA-182, reflected, as its section 6 gives).
package struct XZCRC64 {
    /// The table of the reflected polynomial 0xC96C5795D7870F42.
    private static let table: [UInt64] = (0..<256).map { index in
        (0..<8).reduce(UInt64(index)) { crc, _ in crc & 1 == 1 ? (crc >> 1) ^ 0xC96C_5795_D787_0F42 : crc >> 1 }
    }

    /// The checksum of the bytes so far.
    package private(set) var value: UInt64 = 0

    /// Adds `bytes`.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        var crc = ~value
        for byte in bytes {
            crc = Self.table[Int(UInt8(truncatingIfNeeded: crc) ^ byte)] ^ (crc >> 8)
        }
        value = ~crc
    }
}

/// SHA-256 taken over bytes as they arrive (CommonCrypto): an xz block's
/// check, and the digest of a stream's block sizes its index is compared by
/// (4.3's hint), which keeps the memory the same however many blocks there
/// are.
package struct XZSHA256 {
    private var context = CC_SHA256_CTX()

    package init() {
        CC_SHA256_Init(&context)
    }

    /// Adds `bytes`, in pieces CommonCrypto's 32-bit lengths can count.
    package mutating func update(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !rest.isEmpty {
            let piece = rest.prefix(1 << 30)
            piece.withUnsafeBytes { _ = CC_SHA256_Update(&context, $0.baseAddress, CC_LONG($0.count)) }
            rest = rest.dropFirst(piece.count)
        }
    }

    /// Adds one block's two sizes, as sixteen little-endian bytes.
    package mutating func update(_ sizes: (unpadded: UInt64, uncompressed: UInt64)) {
        let bytes = [sizes.unpadded, sizes.uncompressed].flatMap { value in
            (0..<8).map { UInt8(truncatingIfNeeded: value >> UInt64(8 * $0)) }
        }
        update(bytes[...])
    }

    /// The digest of the bytes added; this one is spent afterwards.
    package mutating func digest() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest
    }
}
