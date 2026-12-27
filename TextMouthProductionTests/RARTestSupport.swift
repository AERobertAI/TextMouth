import CommonCrypto
import CryptoKit
import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Writes bits, most significant first, as `RARBitReader` reads them, so a
/// test can lay out a compressed stream by hand.
struct RARBitWriter {
    /// The finished bytes; the last holds the bits written so far, padded
    /// with zeros.
    private(set) var bytes: [UInt8] = []
    /// How many bits of the last byte are in use (0 when it is complete).
    private var usedBits = 0

    /// How many bits have been written.
    var bitCount: Int { usedBits == 0 ? bytes.count * 8 : (bytes.count - 1) * 8 + usedBits }

    /// Appends the low `count` bits of `value`, highest first.
    mutating func write(_ value: Int, bits count: Int) {
        for shift in stride(from: count - 1, through: 0, by: -1) {
            let bit = UInt8(truncatingIfNeeded: value >> shift) & 1
            if usedBits == 0 {
                bytes.append(bit << 7)
            } else if let last = bytes.popLast() {
                bytes.append(last | bit << UInt8(7 - usedBits))
            }
            usedBits = (usedBits + 1) % 8
        }
    }

    /// Appends each character of `pattern` that is "0" or "1" as one bit;
    /// spaces only group the bits for the reader of the test.
    mutating func write(pattern: String) {
        for character in pattern where character == "0" || character == "1" {
            write(character == "1" ? 1 : 0, bits: 1)
        }
    }

    /// The bytes of `pattern`, as `write(pattern:)` lays them out.
    static func bytes(_ pattern: String) -> [UInt8] {
        var writer = RARBitWriter()
        writer.write(pattern: pattern)
        return writer.bytes
    }
}

/// A decoder that plays a script of window operations instead of decoding
/// bits, so the window, the filters, and the unpacker are tested without a
/// compressed stream. Each `begin` takes the next member's script.
final class ScriptedRARDecoder: RARDecoder {
    /// One window operation.
    enum Step {
        /// Literal bytes.
        case literal([UInt8])
        /// A copy of `length` bytes from `distance` back.
        case copy(length: Int, distance: Int)
        /// A filter queued over `length` bytes, `offset` past the write index.
        case filter(offset: Int, length: Int, apply: RARFilter)
        /// A `fill` that returns without writing, as a broken decoder would.
        case stall
        /// An error thrown from `fill`.
        case fail(RARError)
        /// The member's end, said at once even with the window full, as a
        /// decoder that ends by size may say it.
        case endAtOnce
    }

    /// The scripts of the members still to come, first member first.
    private var members: ArraySlice<[Step]>
    /// The current member's steps.
    private var steps: [Step] = []
    /// The index of the next step.
    private var next = 0
    /// How many bytes of a literal step are already written.
    private var literalOffset = 0
    /// The `reset` flags `begin` received, in order.
    private(set) var resets: [Bool] = []

    /// A decoder whose members play `members`, in order.
    init(members: [[Step]]) {
        self.members = members[...]
    }

    func begin(packed: [UInt8], reset: Bool, unpackedSize: Int64, version: RARDecoderVersion) throws {
        resets.append(reset)
        steps = members.popFirst() ?? []
        next = 0
        literalOffset = 0
    }

    func fill(_ window: inout RARWindow) throws {
        while true {
            if next < steps.count, case .endAtOnce = steps[next] { throw RARError.endOfInput }
            guard !window.isFull else { return }
            guard next < steps.count else { throw RARError.endOfInput }
            switch steps[next] {
            case .literal(let bytes):
                for byte in bytes.dropFirst(literalOffset) where !window.isFull {
                    window.append(byte)
                    literalOffset += 1
                }
                guard literalOffset == bytes.count else { return }
                literalOffset = 0
            case .copy(let length, let distance):
                window.copy(length: length, distance: distance)
            case .filter(let offset, let length, let apply):
                try window.queueFilter(offset: offset, length: length, apply: apply)
            case .stall:
                next += 1
                return
            case .fail(let error):
                throw error
            case .endAtOnce:
                throw RARError.endOfInput
            }
            next += 1
        }
    }
}

/// What the scripted tests share.
enum RARScript {
    /// The bytes a script of literals and copies unpacks to, worked out the
    /// plain way: one growing array, a byte at a time. A copy from before
    /// the first byte reads zeros, as a fresh window does.
    static func expected(_ steps: [ScriptedRARDecoder.Step], history: [UInt8] = []) -> [UInt8] {
        var output = history
        for step in steps {
            switch step {
            case .literal(let bytes):
                output += bytes
            case .copy(let length, let distance):
                for _ in 0..<length {
                    let source = output.count - distance
                    output.append(output.indices.contains(source) ? output[source] : 0)
                }
            case .filter, .stall, .fail, .endAtOnce:
                break
            }
        }
        return Array(output.dropFirst(history.count))
    }

    /// Unpacks one member with `unpacker` and returns its bytes.
    static func unpack(
        _ unpacker: RARUnpacker,
        solid: Bool = false,
        unpackedSize: Int64?,
        limit: Int64 = 1 << 30,
        version: RARDecoderVersion = .v50
    ) throws -> [UInt8] {
        var output: [UInt8] = []
        // One packed byte, so the unpacker does not take the member as empty.
        try unpacker.unpack(packed: [0], version: version, solid: solid, unpackedSize: unpackedSize, limit: limit) {
            output += $0
        }
        return output
    }

    /// `count` bytes that repeat with no short period.
    static func noise(_ count: Int, seed: UInt32 = 1) -> [UInt8] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }
}

/// The RAR samples of `TestData/format-samples/rar` (its README names each
/// one's source, licence, password, and contents).
enum RARSamples {
    /// The file of the sample named `name`.
    static func url(_ name: String) throws -> URL {
        try requireFile("format-samples/rar/\(name)")
    }

    /// The bytes of the sample named `name`.
    static func bytes(_ name: String) throws -> [UInt8] {
        Array(try Data(contentsOf: url(name)))
    }

    /// The archive that starts with the sample file `name`, its later
    /// volumes found beside it.
    static func open(_ name: String, password: String? = nil, limits: ArchiveReaderLimits = .standard) throws -> RARArchive {
        try RARArchive(volumes: RARFileVolumes(first: url(name)), password: password, limits: limits)
    }

    /// The archive whose volumes are exactly the sample files `names`, held
    /// in memory.
    static func open(volumes names: [String], password: String? = nil) throws -> RARArchive {
        try open(volumeBytes: names.map(bytes), password: password)
    }

    /// The archive whose volumes hold exactly `volumeBytes`.
    static func open(volumeBytes: [[UInt8]], password: String? = nil, limits: ArchiveReaderLimits = .standard) throws -> RARArchive {
        try RARArchive(volumes: RARVolumeList(volumes: volumeBytes.map { ArchiveMemoryVolume(data: $0) }), password: password, limits: limits)
    }

    /// Every file member of `archive`, unpacked and checked against the
    /// archive's own record, by name, with each one's size compared with
    /// the size its header declares.
    static func contents(of archive: RARArchive, file: StaticString = #filePath, line: UInt = #line) throws -> [String: [UInt8]] {
        var contents: [String: [UInt8]] = [:]
        for (index, member) in archive.members.enumerated() where member.isFile {
            let bytes = try archive.contents(ofMemberAt: index, limit: 1 << 24)
            XCTAssertEqual(member.unpackedSize, Int64(bytes.count), "the declared size of \(member.name)", file: file, line: line)
            contents[member.name] = bytes
        }
        return contents
    }
}

/// Builds small RAR 5 archives by hand, header by header, for the cases no
/// sample holds: sizes and counts a hostile archive declares.
enum RAR5Builder {
    /// The eight bytes every RAR 5 archive starts with.
    static let signature: [UInt8] = Array("Rar!".utf8) + [0x1A, 0x07, 0x01, 0x00]

    /// `value` as RAR 5's variable-length number.
    static func vint(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = []
        var rest = value
        repeat {
            let low = UInt8(rest & 0x7F)
            rest >>= 7
            bytes.append(rest == 0 ? low : low | 0x80)
        } while rest != 0
        return bytes
    }

    /// One block header with its checksum: a type, flags, its own fields,
    /// extra records, and the size of the data that follows it.
    static func header(type: UInt64, flags: UInt64 = 0, fields: [UInt8], extra: [UInt8] = [], dataSize: UInt64? = nil) -> [UInt8] {
        var body = vint(type)
        body += vint(flags | (extra.isEmpty ? 0 : 1) | (dataSize == nil ? 0 : 2))
        if !extra.isEmpty { body += vint(UInt64(extra.count)) }
        if let dataSize { body += vint(dataSize) }
        body += fields
        body += extra
        var checked = vint(UInt64(body.count))
        checked += body
        let crc = ArchiveCRC32.checksum(checked[...])
        var bytes: [UInt8] = (0..<4).map { UInt8(truncatingIfNeeded: crc >> (8 * $0)) }
        bytes += checked
        return bytes
    }

    /// A file header and its data: a stored member unless `compression`
    /// says otherwise, with the CRC32 of `data`, or of `plainData` when
    /// `data` is that member encrypted.
    static func file(
        _ name: String, data: [UInt8], declaredSize: UInt64? = nil, compression: UInt64 = 0, dataSize: UInt64? = nil,
        flags: UInt64 = 0, extra: [UInt8] = [], plainData: [UInt8]? = nil, isDirectory: Bool = false
    ) -> [UInt8] {
        // File flag 0x0004 puts a CRC32 after the attributes. Bit 0 marks a folder.
        var fields = vint(isDirectory ? 0x0005 : 0x0004)
        fields += vint(declaredSize ?? UInt64(data.count))
        fields += vint(0)
        let crc = ArchiveCRC32.checksum((plainData ?? data)[...])
        fields += (0..<4).map { UInt8(truncatingIfNeeded: crc >> (8 * $0)) }
        fields += vint(compression)
        fields += vint(1)
        fields += vint(UInt64(name.utf8.count))
        fields += Array(name.utf8)
        var bytes = header(type: 2, flags: flags, fields: fields, extra: extra, dataSize: dataSize ?? UInt64(data.count))
        bytes += data
        return bytes
    }

    /// A RAR 5 file block whose data is encrypted with AES-256 under
    /// `password`, with a password check value, as RAR writes one.
    static func encryptedFile(_ name: String, data: [UInt8], password: String) throws -> [UInt8] {
        let salt = [UInt8](1...16)
        let iv = [UInt8](101...116)
        // 2^4 rounds: quick, and the same code path as RAR's 2^15.
        let exponent = 4
        let keys = RARKeys(password: password)
        var check = [UInt8](repeating: 0, count: 8)
        for (index, byte) in try keys.rar5Key(.passwordCheck, salt: salt, exponent: exponent).enumerated() { check[index & 7] ^= byte }
        check += SHA256.hash(data: check).prefix(4)

        // The data, padded with zeros to a whole AES block.
        var padded = data
        padded += [UInt8](repeating: 0, count: (16 - data.count % 16) % 16)
        let key = try keys.rar5Key(.cipher, salt: salt, exponent: exponent)
        var encrypted = [UInt8](repeating: 0, count: padded.count)
        var produced = 0
        let status = CCCrypt(
            CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), 0, key, key.count, iv,
            padded, padded.count, &encrypted, encrypted.count, &produced)
        guard status == kCCSuccess, produced == padded.count else { throw XCTSkip("CommonCrypto could not encrypt the fixture") }

        // The encryption record: type 1, version 0, flags 1 (a check value
        // follows), the round count's exponent, the salt, the IV, the check.
        var record: [UInt8] = [1, 0, 1, UInt8(exponent)]
        record += salt
        record += iv
        record += check
        var extra = vint(UInt64(record.count))
        extra += record
        return file(name, data: encrypted, declaredSize: UInt64(data.count), extra: extra, plainData: data)
    }

    /// The volumes of an archive of one stored file, whose `data` is cut into
    /// `count` pieces, one for each volume, as RAR writes them.
    static func volumes(_ name: String, data: [UInt8], count: Int) -> [[UInt8]] {
        let size = (data.count + count - 1) / count
        return (0..<count).map { number in
            let piece = Array(data[min(number * size, data.count)..<min((number + 1) * size, data.count)])
            let isLast = number == count - 1
            // Every volume but the first numbers itself. A block's flags say
            // whether its file began before it and goes on after it, and its
            // checksum is the piece's own, or the whole file's in the last.
            var bytes = signature
            bytes += header(type: 1, fields: number == 0 ? vint(0x0001) : vint(0x0003) + vint(UInt64(number)))
            bytes += file(
                name, data: piece, declaredSize: UInt64(data.count), flags: (number == 0 ? 0 : 0x0008) | (isLast ? 0 : 0x0010),
                plainData: isLast ? data : piece
            )
            bytes += header(type: 5, fields: vint(isLast ? 0 : 1))
            return bytes
        }
    }

    /// A whole archive: the signature, the archive header, `blocks`, and
    /// the end block.
    static func archive(_ blocks: [[UInt8]], archiveFlags: UInt64 = 0) -> [UInt8] {
        var bytes = signature
        bytes += header(type: 1, fields: vint(archiveFlags))
        for block in blocks { bytes += block }
        bytes += header(type: 5, fields: vint(0))
        return bytes
    }
}
