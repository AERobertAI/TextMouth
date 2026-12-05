import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

// What the tests of the RAR 1.5 to 4 decoders share (FMT58): a walk of an
// archive's file headers that hands each member's packed bytes to a
// decoder, and an assembler for the RAR 3 virtual machine's programs.

// MARK: - Members of a sample archive

/// One member of an unencrypted, single-volume RAR 1.5 to 4 archive, as its
/// file header describes it.
struct RARLegacySampleMember {
    var name: String
    /// The unpack version the header names: 15, 20, 26, 29, or 36.
    var version: Int
    /// 0x30 for a stored member, 0x31 to 0x35 for a compressed one.
    var method: Int
    var packed: [UInt8]
    var unpackedSize: Int
    /// The CRC32 of the unpacked bytes, as the archive records it.
    var checksum: UInt32
    /// Whether the member continues the window of the member before.
    var isSolid: Bool
    var isDirectory: Bool

    /// Whether the member's bytes are stored as they are.
    var isStored: Bool { method == 0x30 }

    /// The decoder version the header's number stands for.
    var decoderVersion: RARDecoderVersion {
        switch version {
        case 15: return .v15
        case 20, 26: return .v20
        default: return .v29
        }
    }
}

/// Reads the samples in `TestData/format-samples/rar-legacy`.
///
/// The walk below is the tests' own, and knows only what these samples
/// need: the marker, the main header's solid flag, and file headers. It
/// hands a test each member's packed bytes, which `RARArchive` keeps to
/// itself, so a test can choose the decoder, or cut and change the bytes;
/// and it checks the decoders against the archives' records by a second
/// reading of the headers. `RARLegacyCorpusTests` also opens every sample
/// through `RARArchive`. No offset here is trusted: a short or odd file
/// ends the walk.
enum RARLegacySamples {
    /// Every file member of the archive in `bytes`, in order.
    static func members(of bytes: [UInt8]) -> [RARLegacySampleMember] {
        let marker: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]
        guard bytes.count >= marker.count, Array(bytes[0..<marker.count]) == marker else { return [] }

        /// The little-endian number in `count` bytes at `offset`, or nil
        /// past the end.
        func number(at offset: Int, count: Int) -> Int? {
            guard offset >= 0, count > 0, offset <= bytes.count - count else { return nil }
            var value = 0
            for index in (0..<count).reversed() { value = value << 8 | Int(bytes[offset + index]) }
            return value
        }

        var members: [RARLegacySampleMember] = []
        var archiveIsSolid = false
        var position = marker.count
        // Each block: a 2-byte CRC, a type, 2 bytes of flags, a 2-byte size.
        while let type = number(at: position + 2, count: 1),
              let flags = number(at: position + 3, count: 2),
              let headerSize = number(at: position + 5, count: 2),
              headerSize >= 7 {
            var dataSize = 0
            if type == 0x73 {
                archiveIsSolid = flags & 0x0008 != 0
            } else if type == 0x74 {
                guard let packedSize = number(at: position + 7, count: 4),
                      let unpackedSize = number(at: position + 11, count: 4),
                      let checksum = number(at: position + 16, count: 4),
                      let version = number(at: position + 24, count: 1),
                      let method = number(at: position + 25, count: 1),
                      let nameSize = number(at: position + 26, count: 2) else { break }
                let nameStart = position + 32 + (flags & 0x100 != 0 ? 8 : 0)
                let dataStart = position + headerSize
                guard nameStart <= bytes.count - nameSize, dataStart <= bytes.count else { break }
                // A damaged sample may declare more packed bytes than the
                // file holds: the member gets the bytes that are there.
                let dataEnd = min(dataStart + packedSize, bytes.count)
                let nameBytes = bytes[nameStart..<nameStart + nameSize].prefix { $0 != 0 }
                // Below version 20 only the archive's own flag says "solid".
                let isSolid = version >= 20 ? flags & 0x10 != 0 : archiveIsSolid && !members.isEmpty
                members.append(RARLegacySampleMember(
                    name: String(decoding: nameBytes, as: UTF8.self),
                    version: version,
                    method: method,
                    packed: Array(bytes[dataStart..<dataEnd]),
                    unpackedSize: unpackedSize,
                    checksum: UInt32(truncatingIfNeeded: checksum),
                    isSolid: isSolid,
                    isDirectory: flags & 0xE0 == 0xE0
                ))
                dataSize = packedSize
            } else if flags & 0x8000 != 0 {
                dataSize = number(at: position + 7, count: 4) ?? 0
            }
            if type == 0x7B { break }
            position += headerSize + dataSize
        }
        return members
    }

    /// The CRC32 of `bytes`.
    static func checksum(_ bytes: [UInt8]) -> UInt32 {
        ArchiveCRC32.checksum(bytes[...])
    }

    /// Unpacks every file member of `members` in order, one unpacker for
    /// each solid run, and returns each member's bytes; a member that
    /// throws gives its error instead.
    ///
    /// - Parameter makeDecoder: the decoder for a run's first member; nil
    ///   takes the app's own factory.
    static func unpack(
        _ members: [RARLegacySampleMember],
        makeDecoder: ((RARDecoderVersion) -> any RARDecoder)? = nil
    ) -> [Result<[UInt8], Error>] {
        var unpacker: RARUnpacker?
        var results: [Result<[UInt8], Error>] = []
        for member in members where !member.isDirectory {
            if member.isStored {
                results.append(.success(member.packed))
                continue
            }
            let version = member.decoderVersion
            results.append(Result {
                if !member.isSolid || unpacker == nil {
                    // 4 MB, the largest dictionary RAR 4 writes.
                    if let makeDecoder {
                        unpacker = RARUnpacker(
                            decoder: makeDecoder(version), version: version, windowSize: 0x40_0000, solidArchive: true
                        )
                    } else {
                        unpacker = try RARUnpacker(version: version, windowSize: 0x40_0000, solidArchive: true)
                    }
                }
                var output: [UInt8] = []
                output.reserveCapacity(member.unpackedSize)
                try unpacker?.unpack(
                    packed: member.packed,
                    version: version,
                    solid: member.isSolid,
                    unpackedSize: Int64(member.unpackedSize),
                    limit: 1 << 30
                ) { output += $0 }
                return output
            })
        }
        return results
    }
}

extension XCTestCase {
    /// The sample archive `name` in `TestData/format-samples/rar-legacy`,
    /// opened as the app opens a RAR file.
    func legacyRARArchive(_ name: String) throws -> RARArchive {
        try RARArchive(volumes: RARFileVolumes(first: formatSampleURL("rar-legacy/\(name)")))
    }

    /// The file members of the sample archive `name` in
    /// `TestData/format-samples/rar-legacy`.
    func legacyRARMembers(_ name: String) throws -> [RARLegacySampleMember] {
        let data = try Data(contentsOf: formatSampleURL("rar-legacy/\(name)"))
        let members = RARLegacySamples.members(of: [UInt8](data)).filter { !$0.isDirectory }
        XCTAssertFalse(members.isEmpty, "\(name) holds members")
        return members
    }
}

// MARK: - Programs for the virtual machine

/// Assembles a program for the RAR 3 virtual machine into the bits an
/// archive stores, as `RARVMProgram(code:)` reads them.
struct RARVMAssembler {
    private var commands: [RARVMCommand] = []

    /// Adds a command. A jump to a fixed command is written
    /// `.immediate(RARVMAssembler.absolute(index))`.
    mutating func add(_ operation: RARVMOperation, byteMode: Bool = false, _ operands: RARVMOperand...) {
        var command = RARVMCommand(operation: operation, byteMode: byteMode)
        if let first = operands.first { command.first = first }
        if operands.count > 1 { command.second = operands[1] }
        commands.append(command)
    }

    /// The immediate that makes a jump go to command `index`: values from
    /// 256 up are absolute.
    static func absolute(_ index: Int) -> UInt32 { UInt32(index + 256) }

    /// The program's code: the checksum byte, then the static data (when
    /// there is any), then the commands.
    func code(staticData: [UInt8] = []) -> [UInt8] {
        var bits = RARBitWriter()
        bits.write(staticData.isEmpty ? 0 : 1, bits: 1)
        if !staticData.isEmpty {
            Self.write(UInt32(staticData.count - 1), to: &bits)
            for byte in staticData { bits.write(Int(byte), bits: 8) }
        }
        for command in commands {
            let number = command.operation.rawValue
            if number < 8 {
                bits.write(number, bits: 4)
            } else {
                bits.write(number + 24, bits: 6)
            }
            if command.operation.hasByteMode { bits.write(command.byteMode ? 1 : 0, bits: 1) }
            if command.operation.operandCount > 0 { Self.write(command.first, byteMode: command.byteMode, to: &bits) }
            if command.operation.operandCount > 1 { Self.write(command.second, byteMode: command.byteMode, to: &bits) }
        }
        // The checksum byte is the XOR of the rest.
        var checksum: UInt8 = 0
        for byte in bits.bytes { checksum ^= byte }
        var code = [checksum]
        code += bits.bytes
        return code
    }

    /// Writes a number in RAR 3's variable-length form.
    private static func write(_ value: UInt32, to bits: inout RARBitWriter) {
        if value < 16 {
            bits.write(0, bits: 2)
            bits.write(Int(value), bits: 4)
        } else if value < 0x10000 {
            bits.write(2, bits: 2)
            bits.write(Int(value), bits: 16)
        } else {
            bits.write(3, bits: 2)
            bits.write(Int(value), bits: 32)
        }
    }

    /// Writes an operand: a register is `1`, an immediate `00`, memory at
    /// a register `010`, at a register plus an offset `0110`, and at a
    /// fixed address `0111`.
    private static func write(_ operand: RARVMOperand, byteMode: Bool, to bits: inout RARBitWriter) {
        switch operand {
        case .register(let register):
            bits.write(pattern: "1")
            bits.write(register, bits: 3)
        case .immediate(let value):
            bits.write(pattern: "00")
            if byteMode {
                bits.write(Int(value), bits: 8)
            } else {
                write(value, to: &bits)
            }
        case .registerIndirect(let register):
            bits.write(pattern: "010")
            bits.write(register, bits: 3)
        case .baseIndexed(let register, let offset):
            bits.write(pattern: "0110")
            bits.write(register, bits: 3)
            write(offset, to: &bits)
        case .direct(let address):
            bits.write(pattern: "0111")
            write(address, to: &bits)
        }
    }
}
