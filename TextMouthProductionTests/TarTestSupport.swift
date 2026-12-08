import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

// MARK: - Samples

/// The tar samples of `TestData/format-samples/tar` (FMT61): libarchive's
/// own test archives, which other tar writers made, and archives and
/// compressed files Python's standard library wrote
/// (`Scripts/make-tar-samples.py`).
enum TarSamples {
    /// The file of the sample named `name`.
    static func url(_ name: String) throws -> URL {
        try requireFile("format-samples/tar/\(name)")
    }

    /// The bytes of the sample named `name`.
    static func bytes(_ name: String) throws -> [UInt8] {
        Array(try Data(contentsOf: url(name)))
    }

    /// The sample `name`, opened from its file.
    static func open(_ name: String) throws -> TarArchive {
        try TarArchive(fileAt: url(name))
    }

    /// The archive that `bytes` hold, opened from memory as a file named
    /// `name`, whose name says whether a compressed one holds one file.
    static func open(
        bytes: [UInt8], named name: String = "sample.tar", limits: ArchiveReaderLimits = .standard,
        streamLimit: Int64 = TarArchive.largestStream, nameLimit: Int = TarArchive.largestNames
    ) throws -> TarArchive {
        try TarArchive(
            volume: ArchiveMemoryVolume(data: bytes), name: name, limits: limits, streamLimit: streamLimit, nameLimit: nameLimit)
    }

    /// Every file member of `archive`, unpacked, by name. Each one's size
    /// is compared with the size its listing gave, and in a compressed
    /// archive its CRC32 with the one its listing took (`unpack` checks it
    /// too), so a passing test has read every file whole.
    static func contents(of archive: TarArchive, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [UInt8]] {
        var contents: [String: [UInt8]] = [:]
        for (index, member) in archive.members.enumerated() where member.kind == .file {
            var bytes: [UInt8] = []
            try archive.unpack(memberAt: index, limit: 1 << 24) { bytes += $0 }
            XCTAssertEqual(member.size, Int64(bytes.count), "the size of \(member.name)", file: file, line: line)
            if let checksum = member.checksum {
                XCTAssertEqual(checksum, ArchiveCRC32.checksum(bytes[...]), "the CRC32 of \(member.name)", file: file, line: line)
            }
            contents[member.name] = bytes
        }
        return contents
    }

    /// The decoded bytes of the compressed stream `bytes` hold, read
    /// through the seam to its end (`CompressedStream`), with the size of
    /// each piece it gave.
    static func decoded(_ bytes: [UInt8], limits: ArchiveReaderLimits = .standard) throws -> (bytes: [UInt8], pieces: [Int]) {
        let start = Array(bytes.prefix(StreamCompression.signatureLength))
        guard let compression = StreamCompression(start: start) else { throw TestError.assertionFailed("no compression's start") }
        let stream = compression.decoder(of: ArchiveMemoryVolume(data: bytes), limits: limits)
        var decoded: [UInt8] = []
        var pieces: [Int] = []
        while true {
            let piece = try stream.read()
            if piece.isEmpty { break }
            pieces.append(piece.count)
            decoded += piece
        }
        return (decoded, pieces)
    }
}

// MARK: - Changing a Header

/// Changes to a tar archive's bytes, each made where a header's field
/// lies and its checksum written anew, so that only the change is tested.
enum TarHeaderEdits {
    /// The offsets of the blocks whose name field starts with `name`.
    static func headerOffsets(named name: String, in bytes: [UInt8]) -> [Int] {
        let wanted = Array(name.utf8)
        guard wanted.count <= 100 else { return [] }
        return stride(from: 0, to: bytes.count - 511, by: 512).filter { bytes[$0..<($0 + wanted.count)].elementsEqual(wanted) }
    }

    /// The offset of the first header whose name field starts with `name`.
    static func headerOffset(named name: String, in bytes: [UInt8]) throws -> Int {
        guard let offset = headerOffsets(named: name, in: bytes).first else { throw TestError.assertionFailed("no header named \(name)") }
        return offset
    }

    /// `bytes` with the header at `offset` changed by `change` (given the
    /// header's 512 bytes), and its checksum field written for the change.
    static func rewritingHeader(at offset: Int, of bytes: [UInt8], _ change: (inout [UInt8]) -> Void) throws -> [UInt8] {
        guard offset >= 0, offset + 512 <= bytes.count else { throw TestError.assertionFailed("no header at \(offset)") }
        var header = Array(bytes[offset..<(offset + 512)])
        change(&header)
        guard header.count == 512 else { throw TestError.assertionFailed("a header is 512 bytes") }
        header.replaceSubrange(148..<156, with: [UInt8](repeating: 0x20, count: 8))
        let sum = header.reduce(0) { $0 + Int($1) }
        header.replaceSubrange(148..<156, with: octal(Int64(sum), digits: 6) + [0, 0x20])
        var changed = bytes
        changed.replaceSubrange(offset..<(offset + 512), with: header)
        return changed
    }

    /// `value` in octal, as `digits` digits with leading zeros.
    static func octal(_ value: Int64, digits: Int) -> [UInt8] {
        let text = String(value, radix: 8)
        return Array((String(repeating: "0", count: max(0, digits - text.count)) + text).utf8)
    }

    /// The twelve bytes of an octal size field of `value`.
    static func octalField(_ value: Int64) -> [UInt8] {
        octal(value, digits: 11) + [0]
    }

    /// The twelve bytes of a base-256 size field of `value`, as GNU tar
    /// writes a size past 8 GB.
    static func base256Field(_ value: Int64) -> [UInt8] {
        var field: [UInt8] = [0x80]
        field += (0..<11).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * Int64($0))) }
        return field
    }
}

// MARK: - Refusals

extension XCTestCase {
    /// Asserts that `work` throws `expected`.
    func assertTarError<Value>(
        _ expected: TarError, _ work: @autoclosure () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try work(), file: file, line: line) { error in
            XCTAssertEqual(error as? TarError, expected, "\(error)", file: file, line: line)
        }
    }
}

// MARK: - Importing an Archive of Books

extension XCTestCase {
    /// Imports `collection`, made from `url`, as the library does, and gives
    /// the batch it brought, each book removed when the test ends; nil, and a
    /// failure, when it was one book. A batch with a failure fails the test.
    /// The tar, 7z, and Zstandard imports' tests share it.
    func importedBatch(
        _ collection: CollectionArchive, chosen url: URL, file: StaticString = #filePath, line: UInt = #line
    ) throws -> ZipImportResult? {
        let imported = try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })
        guard case .batch(let result) = imported else {
            XCTFail("one book, not a batch", file: file, line: line)
            return nil
        }
        for book in result.books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)", file: file, line: line)
        return result
    }
}
