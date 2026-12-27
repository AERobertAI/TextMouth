import Foundation

/// A window into a memory-mapped Palm database or one of its records.
package typealias MOBIView = ByteWindow<Data>

extension ByteWindow where Storage == Data {
    /// A whole MOBI book supplied as an array.
    package init(_ bytes: [UInt8]) {
        self.init(Data(bytes))
    }

    /// The window from `offset` to its end.
    package func window(from offset: Int, _ what: String) throws -> MOBIView {
        // A zero-length read at `offset` is inside the window exactly when
        // `offset` is, so this refuses an offset past the end.
        try require(offset, 0, what)
        return try window(offset, count - offset, what)
    }

    /// The bytes at `offset`, `length` of them, as an array.
    package func slice(_ offset: Int, _ length: Int, _ what: String) throws -> [UInt8] {
        try window(offset, length, what).array
    }

    /// The window's bytes as an array.
    package var array: [UInt8] { Array(bytes[range]) }

    /// Whether the four bytes at `offset` are the ASCII `tag`, false when
    /// they are not there.
    package func hasTag(_ tag: String, at offset: Int) -> Bool {
        hasPrefix(tag.utf8, at: offset)
    }
}

/// The Palm database a Kindle book (MOBI) or a PalmDOC book is stored in:
/// a header, a table of records, and the records themselves. It knows
/// where each record lies and nothing of what it holds.
///
/// Written from the format's specification (the MobileRead wiki's "PDB"
/// and "MOBI" pages) and read against foliate-js's `mobi.js` (MIT) for the
/// header's field offsets: header name at 0 (32 bytes), type at 60 and
/// creator at 64 (4 bytes each), record count at 76 (16 bits), and the
/// records' entries from 78, 8 bytes each, the first 4 the record's offset.
package struct MOBIPalmDatabase: Sendable {
    /// The bytes of the whole file.
    package let file: MOBIView
    /// The database name (bytes 0 to 31, up to the first NUL), which names
    /// the book when it names no title itself.
    package let name: String
    /// The four-byte type: `BOOK` for a MOBI book, `TEXt` for a PalmDOC.
    package let type: String
    /// The four-byte creator: `MOBI` for a MOBI book, `REAd` for a PalmDOC.
    package let creator: String
    /// Each record's bytes, in order. A record ends where the next begins
    /// and the last at the file's end.
    private let records: [MOBIView]

    /// The type and creator of a MOBI book, and of a plain PalmDOC book.
    package static let mobiSignature = (type: "BOOK", creator: "MOBI")
    package static let palmDocSignature = (type: "TEXt", creator: "REAd") // l10n: no (a file-format signature or a parser's damage reason)

    /// The size of the header before the record table.
    private static let headerSize = 78

    /// Reads the database in `bytes`.
    package init(bytes: [UInt8]) throws {
        try self.init(data: Data(bytes))
    }

    /// Reads the database in `data`, which may be a file mapped into memory.
    /// - Throws: `MOBIError.notAKindleBook` when the type and creator are
    ///   neither of the two a book has, and `.damaged` for a record table
    ///   that does not fit the file or records whose offsets do not ascend
    ///   inside it.
    package init(data: Data) throws {
        let file = MOBIView(data)
        guard file.count >= Self.headerSize else { throw MOBIError.notAKindleBook }
        self.file = file

        // The type and creator decide whether this is a book at all, before
        // any count is believed.
        let type = Self.text(of: try file.slice(60, 4, "The database type"))
        let creator = Self.text(of: try file.slice(64, 4, "The database creator"))
        let isBook = (type == Self.mobiSignature.type && creator == Self.mobiSignature.creator)
            || (type == Self.palmDocSignature.type && creator == Self.palmDocSignature.creator)
        guard isBook else { throw MOBIError.notAKindleBook }
        self.type = type
        self.creator = creator

        let nameBytes = try file.slice(0, 32, "The database name")
        name = Self.text(of: Array(nameBytes.prefix { $0 != 0 }))

        // The record table: 8 bytes an entry. The count is a 16-bit number,
        // so the table is 512 KB at most; it must still fit the file.
        let recordCount = try file.uint16(76, "The record count")
        guard recordCount >= 1 else { throw MOBIError.notAKindleBook }
        let tableEnd = Self.headerSize + recordCount * 8
        guard tableEnd <= file.count else {
            throw MOBIError.damaged("the table of records is longer than the book")
        }

        // Each record starts where its entry says, and must not start before
        // the table ends, before the record ahead of it, or after the file
        // ends. A record ends where the next starts, so ascending starts are
        // also what keeps the records from overlapping.
        var starts: [Int] = []
        starts.reserveCapacity(recordCount + 1)
        for index in 0..<recordCount {
            let start = try file.uint32(Self.headerSize + index * 8, "Record \(index)'s offset")
            guard start >= tableEnd, start <= file.count, start >= (starts.last ?? 0) else {
                throw MOBIError.damaged("record \(index) does not lie inside the book in order")
            }
            starts.append(start)
        }
        starts.append(file.count)
        records = try (0..<recordCount).map {
            try file.window(starts[$0], starts[$0 + 1] - starts[$0], "Record \($0)") // l10n: no (a file-format signature or a parser's damage reason)
        }
    }

    /// A database made of `records` of another one, under the same names.
    private init(of other: MOBIPalmDatabase, records: [MOBIView]) {
        file = other.file
        name = other.name
        type = other.type
        creator = other.creator
        self.records = records
    }

    /// The database as it is seen from record `first` on: its record 0 is
    /// this one's record `first`, and every record number a header in it
    /// names counts from there. This is how the KF8 half of a hybrid file
    /// (a MOBI 6 book first, then a boundary, then a KF8 book) is read: its
    /// headers, text, and indexes number their records from the half's own
    /// first record.
    /// - Throws: `MOBIError.damaged` when the book has no record `first`.
    package func starting(atRecord first: Int) throws -> MOBIPalmDatabase {
        guard records.indices.contains(first) else {
            throw MOBIError.damaged("the second part of the book begins at record \(first), and the book has only \(records.count)")
        }
        return MOBIPalmDatabase(of: self, records: Array(records[first...]))
    }

    /// How many records the database holds.
    package var recordCount: Int { records.count }

    /// Record `index`.
    /// - Throws: `MOBIError.damaged` when the book has no such record.
    package func record(_ index: Int, _ what: String = "A record") throws -> MOBIView {
        guard records.indices.contains(index) else {
            throw MOBIError.damaged("\(what) is record \(index), and the book has only \(records.count)")
        }
        return records[index]
    }

    /// `bytes` read as Latin-1, which keeps each byte as the character of
    /// its value: the type, creator, and name are ASCII in every real book.
    private static func text(of bytes: [UInt8]) -> String {
        String(bytes.map { Character(Unicode.Scalar($0)) })
    }
}
