import CommonCrypto
import CryptoKit
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

// MARK: - Samples

/// The 7z samples of `TestData/format-samples/7z` (FMT60): libarchive's own
/// test archives, which 7-Zip wrote; archives macOS's tar wrote; and raw
/// LZMA and LZMA2 streams from Python's lzma module
/// (`Scripts/make-7z-samples.py`).
enum SevenZipSamples {
    /// The file of the sample named `name`.
    static func url(_ name: String) throws -> URL {
        try requireFile("format-samples/7z/\(name)")
    }

    /// The bytes of the sample named `name`.
    static func bytes(_ name: String) throws -> [UInt8] {
        Array(try Data(contentsOf: url(name)))
    }

    /// The sample `name`, opened from its file.
    static func open(_ name: String, password: String? = nil) throws -> SevenZipArchive {
        try SevenZipArchive(fileAt: url(name), password: password)
    }

    /// The archive that `bytes` hold, opened from memory.
    static func open(bytes: [UInt8], password: String? = nil, limits: ArchiveReaderLimits = .standard) throws -> SevenZipArchive {
        try SevenZipArchive(volume: ArchiveMemoryVolume(data: bytes), password: password, limits: limits)
    }

    /// Every file member of `archive`, unpacked and checked against the
    /// archive's own CRC32, by name, with each one's size compared with the
    /// size its header declares. A sample with no CRC32 for a file with
    /// bytes fails here, so a passing test has checked every file.
    static func contents(of archive: SevenZipArchive, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [UInt8]] {
        var contents: [String: [UInt8]] = [:]
        for (index, member) in archive.members.enumerated() where !member.isDirectory {
            var bytes: [UInt8] = []
            try archive.unpack(memberAt: index, limit: 1 << 24) { bytes += $0 }
            XCTAssertEqual(member.size, Int64(bytes.count), "the declared size of \(member.name)", file: file, line: line)
            if !bytes.isEmpty {
                XCTAssertEqual(member.checksum, ArchiveCRC32.checksum(bytes[...]), "the CRC32 of \(member.name)", file: file, line: line)
            }
            contents[member.name] = bytes
        }
        return contents
    }

    /// One raw stream of `raw/streams.tsv`.
    struct RawStream {
        /// The file's name, and its coders from last to first, joined by "+".
        let name: String
        let coders: [String]
        /// The last coder's properties.
        let properties: [UInt8]
        /// The size and CRC32 of what the stream unpacks to.
        let size: Int64
        let checksum: UInt32
    }

    /// The raw streams the samples' table lists.
    static func rawStreams() throws -> [RawStream] {
        let table = try String(contentsOf: url("raw/streams.tsv"), encoding: .utf8)
        return try table.split(separator: "\n").dropFirst().map { line in
            let fields = line.split(separator: "\t").map(String.init)
            guard fields.count == 5, let size = Int64(fields[3]), let checksum = UInt32(fields[4], radix: 16) else {
                throw TestError.fileNotFound("a line of raw/streams.tsv: \(line)")
            }
            let hex = Array(fields[2])
            let properties = stride(from: 0, to: hex.count - 1, by: 2).compactMap { UInt8(String(hex[$0...($0 + 1)]), radix: 16) }
            return RawStream(name: fields[0], coders: fields[1].split(separator: "+").map(String.init), properties: properties, size: size, checksum: checksum)
        }
    }
}

/// Bytes in memory as a stage, given a few at a time: a decoder must read
/// the same whatever the size of the pieces it is fed.
final class SevenZipMemoryStream: SevenZipStream {
    private let bytes: [UInt8]
    private let step: Int
    private var offset = 0

    /// `bytes`, read `step` at a time.
    init(_ bytes: [UInt8], step: Int = 1 << 16) {
        self.bytes = bytes
        self.step = max(step, 1)
    }

    func read() throws -> [UInt8] {
        let end = min(bytes.count, offset + step)
        defer { offset = end }
        return Array(bytes[offset..<end])
    }
}

/// Everything `stream` gives, to its end.
func sevenZipDrain(_ stream: any SevenZipStream) throws -> [UInt8] {
    var all: [UInt8] = []
    while true {
        let piece = try stream.read()
        if piece.isEmpty { return all }
        all += piece
    }
}

// MARK: - Archives Made by Hand

/// Writes 7z archives a field at a time, as DOC/7zFormat.txt lays them out,
/// so a test can hold exactly the archive it means: stored and encrypted
/// folders, packed and encrypted headers, and headers no writer would make.
/// TextMouth never runs 7-Zip.
enum SevenZipBuilder {
    /// A number in 7z's own form.
    static func number(_ value: UInt64) -> [UInt8] {
        var first: UInt8 = 0
        var mask: UInt8 = 0x80
        var following: [UInt8] = []
        for extra in 0..<8 {
            if value < UInt64(1) << UInt64(7 * (extra + 1)) {
                first |= UInt8(truncatingIfNeeded: value >> UInt64(8 * extra))
                return [first] + following
            }
            first |= mask
            mask >>= 1
            following.append(UInt8(truncatingIfNeeded: value >> UInt64(8 * extra)))
        }
        return [0xFF] + following
    }

    /// `value` as little-endian bytes.
    static func littleEndian<Value: FixedWidthInteger>(_ value: Value) -> [UInt8] {
        (0..<(Value.bitWidth / 8)).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// `flags` as bits, the first in the highest bit of the first byte.
    static func bits(_ flags: [Bool]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: (flags.count + 7) / 8)
        for (index, flag) in flags.enumerated() where flag { bytes[index / 8] |= 0x80 >> UInt8(index % 8) }
        return bytes
    }

    /// One coder: its method ID, properties, and how many streams it reads.
    struct Coder {
        var method: [UInt8]
        var properties: [UInt8] = []
        /// More than one input, or `isComplex`, writes the stream counts.
        var inputs = 1
        var outputs = 1
        var isComplex = false

        static let copy = Coder(method: [0x00])
        static func lzma(_ properties: [UInt8]) -> Coder { Coder(method: [0x03, 0x01, 0x01], properties: properties) }
        static func lzma2(_ property: UInt8) -> Coder { Coder(method: [0x21], properties: [property]) }
        static func aes(_ properties: [UInt8]) -> Coder { Coder(method: [0x06, 0xF1, 0x07, 0x01], properties: properties) }
        /// Zstandard's coder (04 F7 11 01, FMT62) with 7-Zip-zstd's
        /// properties, zstd 1.5 at level 3, which the reader passes over.
        static let zstandard = Coder(method: [0x04, 0xF7, 0x11, 0x01], properties: [1, 5, 3, 0, 0])
    }

    /// One file inside a folder's output.
    struct File {
        var name: String
        var size: Int
        var checksum: UInt32

        /// The file `name` holding `data`.
        init(_ name: String, _ data: [UInt8]) {
            self.init(name, size: data.count, checksum: ArchiveCRC32.checksum(data[...]))
        }

        /// A file known only by its size and CRC32.
        init(_ name: String, size: Int, checksum: UInt32) {
            self.name = name
            self.size = size
            self.checksum = checksum
        }
    }

    /// One folder: a chain of coders, the first making the folder's output
    /// and each reading the next one's, the last reading the packed bytes.
    struct Folder {
        var coders: [Coder]
        var packed: [UInt8]
        var files: [File]
        /// The size of each coder's output; the files' total for each when nil.
        var unpackedSizes: [UInt64]?
        /// The pairs binding the coders, when not a plain chain.
        var bindPairs: [(input: UInt64, output: UInt64)]?

        /// `files` stored as they are.
        static func stored(_ files: [(name: String, data: [UInt8])]) -> Folder {
            Folder(coders: [.copy], packed: files.flatMap(\.data), files: files.map { File($0.name, $0.data) })
        }

        /// `files` encrypted with 7zAES under `password`, at 2^`power`
        /// rounds, with a salt of eight bytes and an IV of sixteen.
        static func encrypted(_ files: [(name: String, data: [UInt8])], password: String, power: UInt8 = 6) throws -> Folder {
            try encrypted(files, packedBy: [], as: files.flatMap(\.data), password: password, power: power)
        }

        /// `files` packed by `coders` as `stream`, and that stream encrypted
        /// with 7zAES as above: the chain 7-Zip writes for a folder both
        /// compressed and encrypted. The stream is padded with zeros to
        /// whole AES blocks, as 7-Zip pads it, and the AES coder's declared
        /// size is the stream's own, without the padding.
        static func encrypted(
            _ files: [(name: String, data: [UInt8])], packedBy coders: [Coder], as stream: [UInt8], password: String, power: UInt8 = 6
        ) throws -> Folder {
            let salt: [UInt8] = Array(0x10..<0x18)
            let iv: [UInt8] = Array(0x40..<0x50)
            var plain = stream
            plain += [UInt8](repeating: 0, count: (16 - plain.count % 16) % 16)
            let packed = try encrypt(plain, key: key(password: password, salt: salt, power: power), iv: iv)
            var sizes = [UInt64](repeating: UInt64(files.reduce(0) { $0 + $1.data.count }), count: coders.count)
            sizes.append(UInt64(stream.count))
            var chain = coders
            chain.append(.aes(aesProperties(power: power, salt: salt, iv: iv)))
            return Folder(coders: chain, packed: packed, files: files.map { File($0.name, $0.data) }, unpackedSizes: sizes)
        }

        /// The folder's bytes in a header.
        fileprivate var record: [UInt8] {
            var bytes = number(UInt64(coders.count))
            for coder in coders {
                let isComplex = coder.isComplex || coder.inputs != 1 || coder.outputs != 1
                var flags = UInt8(coder.method.count)
                if isComplex { flags |= 0x10 }
                if !coder.properties.isEmpty { flags |= 0x20 }
                bytes.append(flags)
                bytes += coder.method
                if isComplex {
                    bytes += number(UInt64(coder.inputs))
                    bytes += number(UInt64(coder.outputs))
                }
                if !coder.properties.isEmpty {
                    bytes += number(UInt64(coder.properties.count))
                    bytes += coder.properties
                }
            }
            let pairs = bindPairs ?? (0..<max(coders.count - 1, 0)).map { (input: UInt64($0), output: UInt64($0 + 1)) }
            for pair in pairs {
                bytes += number(pair.input)
                bytes += number(pair.output)
            }
            return bytes
        }

        /// The size of each coder's output.
        fileprivate var sizes: [UInt64] {
            unpackedSizes ?? [UInt64](repeating: UInt64(files.reduce(0) { $0 + $1.size }), count: coders.count)
        }
    }

    /// 7zAES's properties: the cost, the sizes of the salt and IV, and both.
    static func aesProperties(power: UInt8, salt: [UInt8], iv: [UInt8]) -> [UInt8] {
        var first = power
        if !salt.isEmpty { first |= 0x80 }
        if !iv.isEmpty { first |= 0x40 }
        let saltSize = UInt8(max(salt.count - 1, 0))
        let ivSize = UInt8(max(iv.count - 1, 0))
        var bytes: [UInt8] = [first, saltSize << 4 | ivSize]
        bytes += salt
        bytes += iv
        return bytes
    }

    /// 7zAES's key, hashed here a round at a time with CryptoKit, apart
    /// from the app's own derivation.
    static func key(password: String, salt: [UInt8], power: UInt8) -> [UInt8] {
        let text = password.utf16.flatMap { littleEndian($0) }
        var hash = SHA256()
        for round in 0..<(UInt64(1) << UInt64(power)) {
            hash.update(data: salt)
            hash.update(data: text)
            hash.update(data: littleEndian(round))
        }
        return Array(hash.finalize())
    }

    /// `plain`, whole blocks, encrypted with AES-256 in CBC mode.
    static func encrypt(_ plain: [UInt8], key: [UInt8], iv: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: plain.count)
        var produced = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv, plain, plain.count, &output, output.count, &produced)
        guard status == kCCSuccess, produced == plain.count else { throw TestError.fileNotFound("AES could not encrypt a fixture") }
        return output
    }

    /// A StreamsInfo of `folders`, whose packed streams start at `position`.
    /// - Parameter listsFiles: whether each folder's files are listed with
    ///   their CRC32s (an archive's own streams), or each folder is one
    ///   stream with its own CRC32 (a packed header's).
    static func streamsInfo(_ folders: [Folder], at position: UInt64, listsFiles: Bool) -> [UInt8] {
        var bytes: [UInt8] = [0x06]
        bytes += number(position)
        bytes += number(UInt64(folders.count))
        bytes.append(0x09)
        for folder in folders { bytes += number(UInt64(folder.packed.count)) }
        bytes.append(0x00)

        bytes += [0x07, 0x0B]
        bytes += number(UInt64(folders.count))
        bytes.append(0x00)
        for folder in folders { bytes += folder.record }
        bytes.append(0x0C)
        for folder in folders { for size in folder.sizes { bytes += number(size) } }
        if !listsFiles {
            bytes += [0x0A, 0x01]
            for folder in folders { bytes += littleEndian(folder.files.first?.checksum ?? 0) }
        }
        bytes.append(0x00)

        if listsFiles {
            bytes += [0x08, 0x0D]
            for folder in folders { bytes += number(UInt64(folder.files.count)) }
            bytes.append(0x09)
            for folder in folders { for file in folder.files.dropLast() { bytes += number(UInt64(file.size)) } }
            bytes += [0x0A, 0x01]
            for folder in folders { for file in folder.files { bytes += littleEndian(file.checksum) } }
            bytes.append(0x00)
        }
        bytes.append(0x00)
        return bytes
    }

    /// A Header listing `folders`' files, then `emptyFiles`, then `directories`.
    static func header(_ folders: [Folder], emptyFiles: [String] = [], directories: [String] = []) -> [UInt8] {
        var bytes: [UInt8] = [0x01]
        if !folders.isEmpty {
            bytes.append(0x04)
            bytes += streamsInfo(folders, at: 0, listsFiles: true)
        }
        let names = folders.flatMap { $0.files.map(\.name) } + emptyFiles + directories
        bytes.append(0x05)
        bytes += number(UInt64(names.count))
        let emptyCount = emptyFiles.count + directories.count
        if emptyCount > 0 {
            let isEmptyStream = bits(names.indices.map { $0 >= names.count - emptyCount })
            bytes.append(0x0E)
            bytes += number(UInt64(isEmptyStream.count))
            bytes += isEmptyStream
            let isEmptyFile = bits((0..<emptyCount).map { $0 < emptyFiles.count })
            bytes.append(0x0F)
            bytes += number(UInt64(isEmptyFile.count))
            bytes += isEmptyFile
        }
        var text: [UInt8] = [0x00]
        for name in names {
            text += name.utf16.flatMap { littleEndian($0) }
            text += [0, 0]
        }
        bytes.append(0x11)
        bytes += number(UInt64(text.count))
        bytes += text
        bytes += [0x00, 0x00]
        return bytes
    }

    /// An archive: the signature header, `packed`, and `header`.
    static func archive(header: [UInt8], packed: [UInt8]) -> [UInt8] {
        var start = littleEndian(UInt64(packed.count))
        start += littleEndian(UInt64(header.count))
        start += littleEndian(ArchiveCRC32.checksum(header[...]))
        var bytes = SevenZipArchive.signature
        bytes += [0x00, 0x04]
        bytes += littleEndian(ArchiveCRC32.checksum(start[...]))
        bytes += start
        bytes += packed
        bytes += header
        return bytes
    }

    /// An archive of `folders`, empty files, and folders, with a plain header.
    static func archive(_ folders: [Folder], emptyFiles: [String] = [], directories: [String] = []) -> [UInt8] {
        archive(header: header(folders, emptyFiles: emptyFiles, directories: directories), packed: folders.flatMap(\.packed))
    }

    /// An archive of `folders` whose header is itself a folder: stored, or
    /// encrypted under `headerPassword` when one is given.
    static func archive(_ folders: [Folder], packingHeaderWith headerPassword: String?) throws -> [UInt8] {
        let plain = header(folders)
        let wrapped = try headerPassword.map { try Folder.encrypted([("", plain)], password: $0) } ?? Folder.stored([("", plain)])
        let packed = folders.flatMap(\.packed)
        var outer: [UInt8] = [0x17]
        outer += streamsInfo([wrapped], at: UInt64(packed.count), listsFiles: false)
        return archive(header: outer, packed: packed + wrapped.packed)
    }
}
