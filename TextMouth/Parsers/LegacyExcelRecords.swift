import Foundation

// MARK: - Record Numbers

/// The numbers of the BIFF records the legacy Excel reader acts on
/// ([MS-XLS] 2.3). Every other record is passed over by its length.
package enum BIFFRecordType {
    package static let formula = 0x0006
    package static let endOfSubstream = 0x000A
    package static let header = 0x0014
    package static let footer = 0x0015
    package static let dateMode = 0x0022
    package static let filePass = 0x002F
    package static let continuation = 0x003C
    package static let codePage = 0x0042
    package static let columnInfo = 0x007D
    package static let boundSheet = 0x0085
    package static let setup = 0x00A1
    package static let multipleRK = 0x00BD
    package static let richString = 0x00D6
    package static let extendedFormat = 0x00E0
    package static let mergedCells = 0x00E5
    package static let sharedStrings = 0x00FC
    package static let labelSST = 0x00FD
    package static let userViewBegin = 0x01AA
    package static let userViewEnd = 0x01AB
    package static let number = 0x0203
    package static let label = 0x0204
    package static let booleanOrError = 0x0205
    package static let string = 0x0207
    package static let row = 0x0208
    package static let rk = 0x027E
    package static let format = 0x041E
    package static let beginningOfSubstream = 0x0809
    package static let headerFooter = 0x089C
}

// MARK: - One Record

/// One record of a BIFF stream: its number, and where its data lies in the
/// stream. The data is known to lie inside the stream.
package struct BIFFRecord: Equatable, Sendable {
    /// The record's number (`BIFFRecordType`).
    package let type: Int
    /// The offset of the record's data, right after its 4-byte header.
    package let dataOffset: Int
    /// The length of the data in bytes.
    package let length: Int

    /// The offset of the record that follows this one.
    package var nextOffset: Int { dataOffset + length }
    /// The data's bytes as a range of the stream.
    package var dataRange: Range<Int> { dataOffset..<dataOffset + length }
}

// MARK: - The Stream of Records

/// A BIFF stream (the Workbook stream of a legacy Excel file) read record by
/// record with bounds-checked reads: a header is 2 bytes of record number
/// and 2 bytes of data length, then the data.
package struct BIFFRecordStream: Sendable {
    /// The stream's bytes.
    package let bytes: OLEBytes

    /// The record whose header starts at `offset`, or nil when fewer than the
    /// 4 bytes of a header are left there (the end of the stream).
    /// - Throws: `OLEDamage` when `offset` is outside the stream or the
    ///   record's data runs past its end.
    package func record(at offset: Int) throws -> BIFFRecord? {
        guard offset >= 0, offset <= bytes.count else { throw OLEDamage(reason: "a record at \(offset) is outside the stream") }
        guard bytes.count - offset >= 4 else { return nil }
        let length = try bytes.u16(offset + 2)
        guard bytes.contains(offset: offset + 4, length: length) else {
            throw OLEDamage(reason: "the record at \(offset) runs past the end of the stream")
        }
        return BIFFRecord(type: try bytes.u16(offset), dataOffset: offset + 4, length: length)
    }

    /// The data of `record` and of the CONTINUE records right after it, as
    /// one reader: a record's data is 8,224 bytes at most, so a long one (the
    /// shared strings, a long formula result) goes on in CONTINUE records.
    package func continuedData(of record: BIFFRecord) throws -> BIFFContinuedData {
        var segments = [record.dataRange]
        var offset = record.nextOffset
        while let next = try self.record(at: offset), next.type == BIFFRecordType.continuation {
            segments.append(next.dataRange)
            offset = next.nextOffset
        }
        return BIFFContinuedData(bytes: bytes, segments: segments, offsetAfterLastSegment: offset)
    }
}

// MARK: - Data Continued over Records

/// The data of a record and its CONTINUE records, read front to back. A
/// number or a run of plain bytes is read across a record boundary as if the
/// data were one piece; a string's characters are not, because [MS-XLS]
/// (2.5.293, and the CONTINUE record) begins the rest of a broken string with
/// one byte that says again whether its characters are one byte or two.
package struct BIFFContinuedData {
    /// The stream's bytes.
    private let bytes: OLEBytes
    /// The data of the record and of each CONTINUE record, each inside the stream.
    private let segments: [Range<Int>]
    /// The segment being read.
    private var segmentIndex = 0
    /// The offset in the stream of the next byte to read.
    private var position: Int
    /// The offset of the record after the last CONTINUE record.
    package let offsetAfterLastSegment: Int

    /// - Parameter segments: at least one range, each inside `bytes`.
    package init(bytes: OLEBytes, segments: [Range<Int>], offsetAfterLastSegment: Int) {
        self.bytes = bytes
        self.segments = segments
        self.offsetAfterLastSegment = offsetAfterLastSegment
        position = segments.first?.lowerBound ?? 0
    }

    /// How many bytes are left in the segment being read.
    private var leftInSegment: Int {
        segmentIndex < segments.count ? segments[segmentIndex].upperBound - position : 0
    }

    /// Whether every byte has been read.
    package var isAtEnd: Bool {
        var index = segmentIndex
        var left = leftInSegment
        // The segments after an exhausted one may be empty too.
        while left == 0, index + 1 < segments.count {
            index += 1
            left = segments[index].count
        }
        return left == 0
    }

    /// Moves to the next segment that holds a byte.
    /// - Throws: `OLEDamage` when there is none.
    private mutating func advanceToNextSegment() throws {
        guard segmentIndex + 1 < segments.count else { throw OLEDamage(reason: "a continued record ends inside a value") }
        segmentIndex += 1
        position = segments[segmentIndex].lowerBound
    }

    /// The next byte, from the next segment when this one is used up.
    package mutating func u8() throws -> Int {
        while leftInSegment == 0 { try advanceToNextSegment() }
        let value = Int(bytes.bytes[position])
        position += 1
        return value
    }

    /// The next little-endian number of `width` bytes.
    private mutating func number(width: Int) throws -> Int {
        var value = 0
        for byte in 0..<width { value |= try u8() << (8 * byte) }
        return value
    }

    /// The next unsigned 16-bit number.
    package mutating func u16() throws -> Int { try number(width: 2) }

    /// The next unsigned 32-bit number.
    package mutating func u32() throws -> Int { try number(width: 4) }

    /// Passes over `count` bytes, across record boundaries.
    package mutating func skip(_ count: Int) throws {
        guard count >= 0 else { throw OLEDamage(reason: "a negative length in a continued record") }
        var left = count
        while left > 0 {
            while leftInSegment == 0 { try advanceToNextSegment() }
            let step = min(left, leftInSegment)
            position += step
            left -= step
        }
    }

    /// The next `count` bytes, across record boundaries: a BIFF5 string,
    /// which is bytes in the workbook's code page.
    package mutating func plainBytes(_ count: Int) throws -> [UInt8] {
        guard count >= 0 else { throw OLEDamage(reason: "a negative length in a continued record") }
        var result: [UInt8] = []
        var left = count
        while left > 0 {
            while leftInSegment == 0 { try advanceToNextSegment() }
            let step = min(left, leftInSegment)
            result += bytes.bytes[position..<position + step]
            position += step
            left -= step
        }
        return result
    }

    /// The next `count` characters of a BIFF8 string as UTF-16 code units.
    /// `isWide` says whether they start as two bytes each (the string's
    /// fHighByte flag) or as one, which is the low byte of the unit. When a
    /// record ends before the string does, the next record's first byte gives
    /// the flag again, and the width can change there.
    package mutating func characters(_ count: Int, isWide: Bool) throws -> [UInt16] {
        guard count >= 0 else { throw OLEDamage(reason: "a negative character count") }
        var units: [UInt16] = []
        var left = count
        var isWide = isWide
        while left > 0 {
            if leftInSegment < (isWide ? 2 : 1) {
                // A wide character is never split; a lone byte before the
                // boundary is damage, passed over. The rest of the string
                // begins with its flag byte.
                try advanceToNextSegment()
                isWide = try u8() & 0x01 != 0
                continue
            }
            let width = isWide ? 2 : 1
            let step = min(left, leftInSegment / width)
            if isWide {
                units += try bytes.utf16Units(at: position, count: step)
            } else {
                // One byte a character: the low byte of its code unit.
                units += bytes.bytes[position..<position + step].map { UInt16($0) }
            }
            position += step * width
            left -= step
        }
        return units
    }
}

// MARK: - Strings

/// The strings of BIFF records, which differ between BIFF8 (Excel 97 to
/// 2003: Unicode) and BIFF5 (Excel 5 and 95: bytes in a code page).
package enum BIFFStrings {
    /// The option bits of a BIFF8 string ([MS-XLS] 2.5.293).
    private static let wideCharacters = 0x01
    private static let hasPhoneticData = 0x04
    private static let hasFormattingRuns = 0x08

    /// The text of UTF-16 `units`. A unit that is half of a broken pair reads
    /// as U+FFFD, and a null, which Excel never shows, is dropped.
    package static func text(of units: [UInt16]) -> String {
        String(decoding: units.filter { $0 != 0 }, as: UTF16.self)
    }

    /// A BIFF8 string whose length was already read as `count` characters:
    /// its option byte, the counts of what follows the characters, the
    /// characters, then the formatting runs and the phonetic data, which are
    /// passed over (a listener hears the text, not its fonts or its furigana).
    package static func unicodeString(count: Int, from data: inout BIFFContinuedData) throws -> String {
        let flags = try data.u8()
        let runCount = flags & hasFormattingRuns != 0 ? try data.u16() : 0
        let phoneticLength = flags & hasPhoneticData != 0 ? try data.u32() : 0
        let units = try data.characters(count, isWide: flags & wideCharacters != 0)
        try data.skip(runCount * 4)
        try data.skip(phoneticLength)
        return text(of: units)
    }

    /// A string as `version` stores it, its length in `lengthWidth` bytes (1
    /// or 2) first: Unicode in BIFF8, bytes in `codePage` in BIFF5.
    package static func string(
        from data: inout BIFFContinuedData, lengthWidth: Int, version: LegacyExcelWorkbook.Version, codePage: Int
    ) throws -> String {
        let count = lengthWidth == 1 ? try data.u8() : try data.u16()
        switch version {
        case .biff8:
            return try unicodeString(count: count, from: &data)
        case .biff5:
            return RTFEncodings.decode(try data.plainBytes(count), codePage: codePage)
        }
    }
}
