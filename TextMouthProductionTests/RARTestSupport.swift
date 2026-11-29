import XCTest
@testable import TextMouth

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
        while !window.isFull {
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
            case .filter, .stall, .fail:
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
