import Foundation
import TextMouthBase

// MARK: - What Can Be Wrong with the Bytes

/// What the byte-level readers of a Keynote, Numbers, or Pages file find
/// wrong (research/IWORK-READING-2026-11-28.md). A document is untrusted
/// input: every length in it is checked before a byte is read, and what is
/// wrong is thrown, never trapped on. `IWorkDocumentReader` turns each into
/// the sentence a listener is told.
package enum IWorkDamage: Error, Equatable, SelfDescribingCase {
    /// The bytes end before what they announce, or announce what cannot be.
    case malformed
    /// The document holds more than the reader takes (`IWorkLimits`).
    case tooLarge
}

// MARK: - Limits

/// The most the reader takes from one document. The figures are far above
/// what Apple's apps write (a chunk is 64 KiB; a real document's objects
/// come to a few megabytes) and low enough that a crafted file cannot take
/// the device's memory.
package struct IWorkLimits: Equatable, Sendable {
    /// The most bytes one Snappy chunk may unpack to.
    package var chunkBytes = 4 << 20
    /// The most bytes all of a document's object files may unpack to.
    package var totalBytes = 128_000_000
    /// The most objects a document may hold.
    package var objects = 1_000_000
    /// The most fields read from one message; the rest are not read.
    package var fieldsPerMessage = 4_000_000
    /// The most UTF-16 units read from one text.
    package var textUnits = 32_000_000
    /// How deep a text may hold a shape that holds a text, and a group a group.
    package var nesting = 12
    /// The most slides, sheets, and drawables of one slide or sheet that are read.
    package var slides = 10_000
    package var sheets = 1_000
    package var drawables = 20_000
    /// The most columns of a table that are read (Numbers allows 1,000).
    package var columns = 1_000
    /// The most rows of one table that are read; a table with more ends with
    /// a sentence that says so (`IWorkLabels.tableContinues` in Pages and
    /// Keynote, `IWorkLabels.sheetContinues` in Numbers).
    package var rows = 100_000
    /// The most tiles of one table that are listed: a table of a million
    /// rows, the most Numbers allows, has 3,907.
    package var tiles = 100_000
    /// The most blocks one document may give.
    package var blocks = 2_000_000
    /// The most bytes of text (UTF-8) one document may read as: the limit
    /// the other document readers put on a document's own XML
    /// (`ArchiveEntryLimits.standard.text`). Objects may be named any
    /// number of times, so a small file can ask for one long text over and
    /// over; this holds what all of it comes to.
    package var outputBytes = 64_000_000
    /// How much following references may cost, in bytes of objects looked
    /// up (`IWorkWorkMeter`): `workFactor` times the document's own
    /// unpacked bytes, and `workFloor` on top, which alone is far more than
    /// a small document needs. A real document looks each object up once
    /// or twice; one whose slides, footnotes, tables, or cells all name
    /// the same large object would be read for hours without this.
    package var workFactor = 8
    package var workFloor = 16_000_000

    /// The documented limits every reading uses.
    package static let standard = IWorkLimits()

    /// The limits in force: `standard`, unless a test binds smaller ones
    /// with `IWorkLimits.$current.withValue(_:operation:)`.
    @TaskLocal package static var current = IWorkLimits.standard
}

// MARK: - Snappy

/// A decoder of raw Snappy blocks, the compression of each chunk of an
/// `.iwa` file. Written from Snappy's public format description: a varint of
/// the unpacked length, then elements, each a literal or a copy of bytes
/// already unpacked.
package enum IWorkSnappy {
    /// Unpacks the block `block` onto the end of `output`.
    /// - Parameter limit: the most bytes the block may unpack to.
    /// - Throws: `IWorkDamage.tooLarge` for a block that announces more than
    ///   `limit`, and `.malformed` for one that ends early, copies from
    ///   before its own start, or unpacks to another length than it announced.
    package static func unpack(_ block: ArraySlice<UInt8>, onto output: inout [UInt8], limit: Int) throws {
        var position = block.startIndex
        let end = block.endIndex
        let announced = try IWorkWire.varint(in: block, at: &position)
        guard announced <= UInt64(limit) else { throw IWorkDamage.tooLarge }
        let length = Int(announced)
        // Copies reach back only into this block's own output.
        let start = output.count
        // Room for the block, taken in doublings. A file is thousands of
        // chunks unpacked onto one array, and a reservation of exactly what
        // each needs would copy the whole array for every chunk.
        if output.capacity < start + length {
            output.reserveCapacity(max(start + length, output.capacity * 2))
        }

        while position < end {
            let tag = block[position]
            position += 1
            var count: Int
            var offset = 0
            switch tag & 0b11 {
            case 0:
                // A literal: the next `count` bytes as they are. A length of
                // 60 to 63 says how many bytes hold the real length.
                count = Int(tag >> 2)
                if count >= 60 {
                    let width = count - 59
                    guard end - position >= width else { throw IWorkDamage.malformed }
                    count = 0
                    for index in 0..<width {
                        count |= Int(block[position + index]) << (8 * index)
                    }
                    position += width
                }
                count += 1
                guard count <= end - position, output.count - start + count <= length else {
                    throw IWorkDamage.malformed
                }
                output.append(contentsOf: block[position..<(position + count)])
                position += count
                continue
            case 1:
                // A copy of 4 to 11 bytes from at most 2,047 bytes back.
                guard position < end else { throw IWorkDamage.malformed }
                count = Int((tag >> 2) & 0b111) + 4
                offset = Int(tag >> 5) << 8 | Int(block[position])
                position += 1
            case 2:
                // A copy with a 16-bit offset.
                guard end - position >= 2 else { throw IWorkDamage.malformed }
                count = Int(tag >> 2) + 1
                offset = Int(block[position]) | Int(block[position + 1]) << 8
                position += 2
            default:
                // A copy with a 32-bit offset.
                guard end - position >= 4 else { throw IWorkDamage.malformed }
                count = Int(tag >> 2) + 1
                offset = Int(block[position]) | Int(block[position + 1]) << 8
                    | Int(block[position + 2]) << 16 | Int(block[position + 3]) << 24
                position += 4
            }
            let produced = output.count - start
            guard offset > 0, offset <= produced, produced + count <= length else { throw IWorkDamage.malformed }
            // Byte by byte: a copy may overlap what it writes (a run of one
            // byte is a copy from one byte back).
            var source = output.count - offset
            for _ in 0..<count {
                output.append(output[source])
                source += 1
            }
        }
        guard output.count - start == length else { throw IWorkDamage.malformed }
    }
}

// MARK: - Protobuf Wire Format

/// The protobuf wire format, read without a schema: the reader knows the
/// numbers of the fields it wants and passes over the rest.
package enum IWorkWire {
    /// One field of a message.
    package struct Field {
        /// The field's number.
        package let number: Int
        /// The field's value.
        package let value: Value
    }

    /// A field's value, by its wire type.
    package enum Value {
        /// A varint: an integer, a boolean, or an enumeration.
        case varint(UInt64)
        /// Eight bytes, little-endian: a double or a fixed integer.
        case fixed64(UInt64)
        /// Four bytes, little-endian: a float or a fixed integer.
        case fixed32(UInt32)
        /// A length and that many bytes: a string, a message, or packed numbers.
        case bytes(ArraySlice<UInt8>)
    }

    /// The varint at `position` in `bytes`, leaving `position` after it.
    /// - Throws: `IWorkDamage.malformed` for one that runs off the end or
    ///   past the ten bytes a 64-bit value takes.
    package static func varint(in bytes: ArraySlice<UInt8>, at position: inout Int) throws -> UInt64 {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while position < bytes.endIndex {
            let byte = bytes[position]
            position += 1
            // The tenth byte holds only the top bit of a 64-bit value.
            guard shift < 64 else { throw IWorkDamage.malformed }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        throw IWorkDamage.malformed
    }

    /// The fields of the message `bytes`, in order. A message that is
    /// damaged gives the fields before the damage: a reader that looks for a
    /// field then finds it or does not, and never fails on a field it had
    /// no use for.
    /// - Parameter limit: the most fields read.
    package static func fields(of bytes: ArraySlice<UInt8>, limit: Int = IWorkLimits.current.fieldsPerMessage) -> [Field] {
        var fields: [Field] = []
        var position = bytes.startIndex
        let end = bytes.endIndex
        while position < end, fields.count < limit {
            guard let key = try? varint(in: bytes, at: &position) else { break }
            let number = key >> 3
            // Field numbers are 1 to 2^29 - 1.
            guard number >= 1, number < 1 << 29 else { break }
            let value: Value
            switch key & 0b111 {
            case 0:
                guard let number = try? varint(in: bytes, at: &position) else { return fields }
                value = .varint(number)
            case 1:
                guard end - position >= 8 else { return fields }
                value = .fixed64(littleEndian(bytes, at: position, count: 8))
                position += 8
            case 2:
                guard let length = try? varint(in: bytes, at: &position), length <= UInt64(end - position) else {
                    return fields
                }
                value = .bytes(bytes[position..<(position + Int(length))])
                position += Int(length)
            case 5:
                guard end - position >= 4 else { return fields }
                value = .fixed32(UInt32(truncatingIfNeeded: littleEndian(bytes, at: position, count: 4)))
                position += 4
            default:
                // Groups (3 and 4) are not used by these files; 6 and 7 are
                // not wire types at all.
                return fields
            }
            fields.append(Field(number: Int(number), value: value))
        }
        return fields
    }

    /// The `count` bytes at `position`, which the caller has checked are
    /// there, as a little-endian integer.
    package static func littleEndian(_ bytes: ArraySlice<UInt8>, at position: Int, count: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<count {
            value |= UInt64(bytes[position + index]) << (8 * UInt64(index))
        }
        return value
    }
}

// MARK: - A Message

/// One protobuf message with its fields read (`IWorkWire.fields(of:)`),
/// asked by field number.
package struct IWorkMessage {
    /// The message's fields, in the order the file holds them.
    package let fields: [IWorkWire.Field]

    /// The message `bytes` hold.
    package init(_ bytes: ArraySlice<UInt8>) {
        fields = IWorkWire.fields(of: bytes)
    }

    /// The first value of field `number`, if the message has one.
    private func first(_ number: Int) -> IWorkWire.Value? {
        fields.first { $0.number == number }?.value
    }

    /// The integer in field `number`: a varint, or a fixed value.
    package func integer(_ number: Int) -> UInt64? {
        switch first(number) {
        case .varint(let value)?, .fixed64(let value)?: return value
        case .fixed32(let value)?: return UInt64(value)
        case .bytes?, nil: return nil
        }
    }

    /// Whether field `number` is a true boolean; false when it is absent.
    package func flag(_ number: Int) -> Bool {
        (integer(number) ?? 0) != 0
    }

    /// The bytes of field `number`: a string's, a message's, or a buffer's.
    package func bytes(_ number: Int) -> ArraySlice<UInt8>? {
        if case .bytes(let bytes)? = first(number) { return bytes }
        return nil
    }

    /// The string in field `number`; bytes that are not UTF-8 are repaired
    /// as `String(decoding:as:)` repairs them.
    package func string(_ number: Int) -> String? {
        bytes(number).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Every string of the repeated field `number`, in order.
    package func strings(_ number: Int) -> [String] {
        fields.compactMap { field in
            if field.number == number, case .bytes(let bytes) = field.value {
                return String(decoding: bytes, as: UTF8.self)
            }
            return nil
        }
    }

    /// The message in field `number`.
    package func message(_ number: Int) -> IWorkMessage? {
        bytes(number).map(IWorkMessage.init)
    }

    /// The messages of the repeated field `number`, in order, at most
    /// `limit` of them: a caller that wants only so many has no more read.
    package func messages(_ number: Int, limit: Int = .max) -> [IWorkMessage] {
        var messages: [IWorkMessage] = []
        for field in fields where field.number == number {
            guard messages.count < limit else { break }
            if case .bytes(let bytes) = field.value { messages.append(IWorkMessage(bytes)) }
        }
        return messages
    }

    /// The identifier of the object the reference (`TSP.Reference`) in field
    /// `number` names.
    package func reference(_ number: Int) -> UInt64? {
        message(number)?.integer(1)
    }

    /// The identifiers the repeated reference field `number` names, in order.
    package func references(_ number: Int) -> [UInt64] {
        messages(number).compactMap { $0.integer(1) }
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension IWorkDamage {
    package var description: String {
        switch self {
        case .malformed: return "malformed"  // l10n: no (log text)
        case .tooLarge: return "tooLarge"  // l10n: no (log text)
        }
    }
}
