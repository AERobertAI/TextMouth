import Foundation
import TextMouthBase
import TextMouthParsers

// BookSharedValues.swift: the per-book choices that travel as shared values (FU25): one register
// each, `bookValue/<book id>/<name>`, for a choice of how a book is read that no typed register
// carries, and for the details any book may have (FR110, FR114). A later per-book choice travels by
// one entry in `BookSharedValues.choices`, or in `rowValues` when no file is read again for it, and one
// line in `BookDataTravel.rowKeys`, and a later detail by its case in `Book.MetadataField.details`; the
// projection, the merge, and the host need no code of its own.
// research/SYNC-BOOK-DATA-2026-11-30.md is the design.

/// One per-book choice, or detail, that travels as a shared value.
struct BookSharedValue: Sendable {
    /// The value's name in its key, letters and digits only: permanent, as a stored name is.
    let name: String
    /// The row's keys the value holds, which `BookDataTravel.rowKeys` classifies as this value's.
    let rowKeys: [String]
    /// The value `book` holds, or nil for a book that holds none: such a book projects no key, so a
    /// library of thousands of books stamps an entry only for the few that made a choice.
    let value: @Sendable (Book) -> JSONValue?
    /// Writes `value` to `book`, a row whose file has not been read on this device yet (a book new
    /// here, or one still in the cloud), so its first reading uses it. False, changing nothing, for
    /// a value this TextMouth cannot read.
    let set: @Sendable (JSONValue, inout Book) -> Bool
    /// `value` without what differs between two devices that made the same choice (a guess each
    /// device makes for itself, the version of a table), so two such values are one.
    let comparable: @Sendable (JSONValue) -> JSONValue
    /// The re-read that brings a book whose file this device has read to `value`
    /// (`LibraryViewModel.readTextAgain`), or nil for a value that is no person's choice (an
    /// import's guess), which a device that has read the book keeps its own reading of.
    let reread: @Sendable (JSONValue) -> TextRereadChoice?
    /// Whether this device can read a book with `value`: it knows the encoding, the braille file
    /// characters, or the braille table. A value it can't use is left unapplied, and the book keeps
    /// its own, as a book keeps its voice where another device's voice is missing.
    let isUsableHere: @Sendable (JSONValue) -> Bool
    /// The detail of the book the value is (FR110, FR114), whose note that the person typed it travels
    /// as the entry's `byHand`; nil for a choice of how the book is read.
    var detail: Book.MetadataField? = nil
    /// How a protected book retires this detail from the public registers.
    /// A list, unlike a text field, is cleared with an empty array.
    var clearedDetail: JSONValue = .string("")
}

/// The shared values, and their look-ups.
enum BookSharedValues {
    /// Every shared value, in a fixed order.
    static let all: [BookSharedValue] = choices + rowValues
    /// The choices of how a book is read: a book this device has read is read again with another
    /// device's.
    static let choices: [BookSharedValue] = [textEncoding, brailleTable, brailleFileCode, htmlReading, tableReading, marginReading]
    /// The values the row alone holds: another device's is written to it, and nothing is read again.
    static let rowValues: [BookSharedValue] = details + [formattedTextScope, headingPause]
    /// The details any book may have.
    static let details: [BookSharedValue] = Book.MetadataField.details.map { value(of: $0) }
        + [coauthors, narrators, value(of: .language, rowKey: "epubLanguage"), value(of: .isbn, rowKey: "epubISBN")]

    /// The shared value named `name`, or nil for a name this TextMouth does not know (a later
    /// TextMouth's, whose entries are kept in the registers and applied to nothing).
    static func named(_ name: String) -> BookSharedValue? {
        all.first { $0.name == name }
    }

    /// Whether `name` may be a shared value's name in a key: letters and digits, so a key's text
    /// splits at its slashes.
    static func isName(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }

    // MARK: The text encoding (encodingchoice, FMT16)

    /// A text book's encoding and who decided it, as one value: `{"encoding": "koi8-r", "source":
    /// "chosen"}`. A person's choice travels to every device, which reads the file again in it; an
    /// import's guess (no `source`) travels to a device that has not read the file yet, so its
    /// first reading is the same, and Automatic is compared by `source` alone, since each device
    /// guesses for itself.
    static let textEncoding = BookSharedValue(
        name: "textEncoding",
        rowKeys: ["textEncoding", "textEncodingSource"],
        value: { book in
            let record = book.textEncodingRecord
            guard !record.isEmpty else { return nil }
            return .object([
                "encoding": SyncValueCoding.string(record.identifier),
                "source": SyncValueCoding.string(record.source?.rawValue),
            ])
        },
        set: { value, book in
            guard let record = encodingRecord(from: value) else { return false }
            book.textEncodingRecord = record
            return true
        },
        comparable: { value in
            // Automatic is the choice; the encoding it guessed is each device's own.
            value["source"]?.stringValue == TextEncodingSource.automatic.rawValue ? .object(["source": value["source"] ?? .null]) : value
        },
        reread: { value in
            guard let record = encodingRecord(from: value) else { return nil }
            switch record.source {
            case .automatic?: return .textEncoding(.automatic)
            case .chosen?: return record.identifier.flatMap(TextEncodingChoices.option(forIdentifier:)).map { .textEncoding($0) }
            case nil: return nil
            }
        },
        isUsableHere: { value in
            guard let record = encodingRecord(from: value) else { return false }
            guard let identifier = record.identifier else { return record.source == .automatic }
            return TextFileDecoder.chosenEncoding(forIdentifier: identifier) != nil
        }
    )

    /// The record a text encoding value holds, or nil for a value that is none: no object, or a
    /// source this TextMouth does not know.
    private static func encodingRecord(from value: JSONValue) -> TextEncodingRecord? {
        guard case .object(let members) = value else { return nil }
        let rawSource = members["source"]?.stringValue
        let source = rawSource.flatMap(TextEncodingSource.init(rawValue:))
        if rawSource != nil, source == nil { return nil }
        let record = TextEncodingRecord(identifier: members["encoding"]?.stringValue, source: source)
        return record.isEmpty ? nil : record
    }

    // MARK: The braille table (FMT21)

    /// The braille table a braille book's cells are translated to print by, with the version of a
    /// Mac's table and whether the import guessed it: `{"table": "en-ueb-g2.ctb"}`. Two devices are
    /// compared by the table alone. A device that has read the book reads it again with the table.
    static let brailleTable = BookSharedValue(
        name: "brailleTable",
        rowKeys: ["brailleTable", "brailleTableVersion", "brailleTableOrigin"],
        value: { book in
            guard let table = book.brailleTable else { return nil }
            return .object([
                "table": .string(table),
                "version": SyncValueCoding.string(book.brailleTableVersion),
                "origin": SyncValueCoding.string(book.brailleTableOrigin?.rawValue),
            ])
        },
        set: { value, book in
            guard let table = value["table"]?.stringValue else { return false }
            book.brailleTable = table
            // The version is of the tables the reading used: this device's own, at its first reading.
            book.brailleTableVersion = BrailleTableCatalog.versionToRecord(forTable: table)
            book.brailleTableOrigin = value["origin"]?.stringValue.flatMap(BrailleTableOrigin.init(rawValue:))
            return true
        },
        comparable: { value in .object(["table": value["table"] ?? .null]) },
        reread: { value in
            value["table"]?.stringValue.flatMap(BrailleTableCatalog.table(withID:)).map { .brailleTable($0) }
        },
        isUsableHere: { value in
            value["table"]?.stringValue.flatMap(BrailleTableCatalog.table(withID:)) != nil
        }
    )

    // MARK: The braille file characters (braillecodes)

    /// The braille file characters a BRF or BRL book's file writes its cells in, by the code's id,
    /// such as `"ascii-eurobraille"`. A device that has read the book reads it again with them.
    static let brailleFileCode = BookSharedValue(
        name: "brailleFileCode",
        rowKeys: ["brailleFileCode"],
        value: { book in book.brailleFileCode.map(JSONValue.string) },
        set: { value, book in
            guard let id = value.stringValue else { return false }
            book.brailleFileCode = id
            return true
        },
        comparable: { $0 },
        reread: { value in value.stringValue.flatMap(BrailleFileCode.code(withID:)).map { .brailleFileCode($0) } },
        isUsableHere: { value in value.stringValue.flatMap(BrailleFileCode.code(withID:)) != nil }
    )

    // MARK: The Reading of an HTML book (FR67)

    /// How an HTML book or a web archive is read, by its raw value: `"article"` (reader mode) or
    /// `"wholePage"`. A book that records none is read whole and projects no key. A device that has
    /// read the book reads it again with the other device's choice, as Book Settings' Reading
    /// pop-up does.
    static let htmlReading = BookSharedValue(
        name: "htmlReading",
        rowKeys: ["htmlReading"],
        value: { book in book.htmlReading.map { .string($0.rawValue) } },
        set: { value, book in
            guard let reading = value.stringValue.flatMap(HTMLReading.init(rawValue:)) else { return false }
            book.htmlReading = reading
            return true
        },
        comparable: { $0 },
        reread: { value in value.stringValue.flatMap(HTMLReading.init(rawValue:)).map { .htmlReading($0) } },
        isUsableHere: { value in value.stringValue.flatMap(HTMLReading.init(rawValue:)) != nil }
    )

    // MARK: How a book's tables are read (B26, FR58)

    /// How a book's tables are read: `"commas"`, once an import or Redo Text
    /// Extraction read a table of the book with commas; for a spreadsheet, `"columnNames"` or
    /// `"commas"`, as the switch of the device where it was last turned says, and for any other book
    /// that says its columns' names, `namesInOtherBooks`. A book that
    /// records none reads one space between a row's cells, as before B26, or, a spreadsheet, commas and
    /// no names, or, a rich text or OpenDocument book, commas (`BookFormat.alwaysReadsTableCommas`),
    /// and projects no key, so only the books whose tables a device read with commas or
    /// names stamp an entry. A device that has read the book reads it again with
    /// the reading, its places moving with the text, so every device reads the book alike; one that
    /// has not takes it for its first reading, which a content.md lost there would not tell it.
    static let tableReading = BookSharedValue(
        name: "tableReading",
        rowKeys: ["tableReading"],
        value: { book in
            book.tableReading.map { .string($0 == .columnNames && !book.format.isSpreadsheet ? namesInOtherBooks : $0.rawValue) }
        },
        set: { value, book in
            guard let reading = tableReading(from: value) else { return false }
            book.tableReading = reading
            return true
        },
        comparable: { $0 },
        reread: { value in tableReading(from: value).map { .tableReading($0) } },
        isUsableHere: { value in tableReading(from: value) != nil }
    )

    /// The value of a book that is no spreadsheet and says its columns' names (FR25). TextMouth 0.6.17
    /// and earlier have names for spreadsheets alone: with the spreadsheets' own value they would read
    /// the book again without any and say so to every device, while a value they don't know they keep.
    private static let namesInOtherBooks = "tableColumnNames"

    /// The table reading a value holds, or nil for one this TextMouth does not know.
    private static func tableReading(from value: JSONValue) -> TableReading? {
        guard let name = value.stringValue else { return nil }
        return name == namesInOtherBooks ? .columnNames : TableReading(rawValue: name)
    }

    // MARK: What is read of a document's margins (DR15, DR16)

    /// The book's own `MarginReading` as one raw string. A book that always used the original reading
    /// projects no key. Turning the switches back projects `"neither"` to restore it elsewhere, too.
    /// A reading for a different kind of document cannot replace this one's text (`TextRereadChoice.fits`).
    static let marginReading = BookSharedValue(
        name: "marginReading",
        rowKeys: ["marginReading"],
        value: { book in book.marginReading.map { .string($0.rawValue) } },
        set: { value, book in
            guard let reading = value.stringValue.flatMap(MarginReading.init(rawValue:)) else { return false }
            book.marginReading = reading
            return true
        },
        comparable: { $0 },
        reread: { value in value.stringValue.flatMap(MarginReading.init(rawValue:)).map { .marginReading($0) } },
        isUsableHere: { value in value.stringValue.flatMap(MarginReading.init(rawValue:)) != nil }
    )

    /// Keep a book's own None distinct from following Settings on each device.
    static let headingPause = BookSharedValue(
        name: "headingPause", rowKeys: ["localHeadingPause"],
        value: { $0.localHeadingPause.map { SyncValueCoding.number($0) } },
        set: { value, book in
            guard let pause = pauseValue(value) else { return false }
            book.localHeadingPause = pause
            return true
        },
        comparable: { $0 }, reread: { _ in nil }, isUsableHere: { pauseValue($0) != nil }
    )

    /// Ignore unsupported values without changing this device's choice.
    private static func pauseValue(_ value: JSONValue) -> Double? {
        SyncValueCoding.double(from: value).flatMap(SettingsPolicy.localHeadingPause)
    }

    // MARK: How much of the formatted text shows at once (FR95)

    /// How much of a book's formatted text shows at once, by its raw value: `"page"`, or `"chapter"`
    /// once the listener has gone back to it. A book nobody chose for projects no key. A value a later
    /// TextMouth wrote is kept in the row too, where it shows a chapter (`FormattedTextScope.init(kept:)`),
    /// and goes on to the other devices as it came.
    static let formattedTextScope = BookSharedValue(
        name: "formattedTextScope",
        rowKeys: ["formattedTextScope"],
        value: { book in book.formattedTextScope.map(JSONValue.string) },
        set: { value, book in
            guard let scope = value.stringValue else { return false }
            book.formattedTextScope = scope
            return true
        },
        comparable: { $0 },
        reread: { _ in nil },
        isUsableHere: { value in value.stringValue != nil }
    )

    // MARK: Coauthors, series and narrator (B395, FR110, FR114)

    /// The primary author already travels under its own key, which an
    /// older device can edit. Carry only the remaining names here, in
    /// order. An absent key leaves previous values alone. An empty list
    /// explicitly clears them even when a package still holds older names.
    static let coauthors = BookSharedValue(
        name: "coauthors", rowKeys: ["details"],
        value: { book in
            guard let names = book.details.authors else { return nil }
            if Book.isUnknownAuthor(book.author) { return .array([]) }
            return .array(names.dropFirst().map(JSONValue.string))
        },
        set: { value, book in
            guard let names = names(in: value, authors: true),
                  names.isEmpty || !Book.isUnknownAuthor(book.author) else { return false }
            book.details.authors = names.isEmpty ? [] : [book.author] + names
            return true
        },
        comparable: { $0 },
        reread: { _ in nil },
        isUsableHere: { names(in: $0, authors: true) != nil },
        detail: .author, clearedDetail: .array([])
    )

    /// Older devices edit the joined narrator line. Apply boundaries only
    /// beside the exact line they came from. A stale list can never replace
    /// a more recent line or revive its names after a clear.
    static let narrators = BookSharedValue(
        name: "narrators", rowKeys: ["details"],
        value: { book in
            guard let names = book.details.narrators else { return nil }
            guard names.joined(separator: ", ").hasSameSpelling(as: book.details[.narrator] ?? "") else { return .array([]) }
            return .array(names.map(JSONValue.string))
        },
        set: { value, book in
            guard let names = names(in: value, authors: false),
                  names.isEmpty || names.joined(separator: ", ").hasSameSpelling(as: book.details[.narrator] ?? "") else { return false }
            book.details.narrators = names
            return true
        },
        comparable: { $0 },
        reread: { _ in nil },
        isUsableHere: { names(in: $0, authors: false) != nil },
        detail: .narrator, clearedDetail: .array([])
    )

    /// Do not apply a partial list if a later version wrote a different
    /// shape for even one name. A comma within a name is ordinary text.
    private static func names(in value: JSONValue, authors: Bool) -> [String]? {
        guard case .array(let values) = value else { return nil }
        let names = values.compactMap(\.stringValue)
        guard names.count == values.count, names.allSatisfy({ $0.nonBlank != nil }) else { return nil }
        if authors {
            guard !names.contains(where: { Book.isUnknownAuthor($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { return nil }
        } else if names.count == 1 || NamedDetails.names(names) != names { return nil }
        return names
    }

    /// A detail any book may have, by its field's name: the series, the book's number there, or the
    /// narrator, as text, `""` once a person cleared it. Each is a value of its own, so a narrator typed
    /// on one device and a series typed on another both stay. A book nothing has named the detail of
    /// projects no key.
    ///
    /// They travel as shared values, and not as registers of `SyncBookField`, because every TextMouth
    /// since 0.6.5 reads a shared value it doesn't know, keeps it, and passes it on.
    private static func value(of detail: Book.MetadataField, rowKey: String = "details") -> BookSharedValue {
        BookSharedValue(
            name: detail.rawValue,
            rowKeys: [rowKey],
            value: { book in
                // An ISBN read from a different edition would give a
                // false match in Find Duplicate Books. Only send edits.
                if detail == .isbn, !book.fieldsEditedByHand.contains(.isbn) { return nil }
                return detail.value(in: book.editableMetadata).map(JSONValue.string)
            },
            set: { value, book in
                guard let text = value.stringValue else { return false }
                detail.set(text, in: &book)
                return true
            },
            comparable: { $0 },
            reread: { _ in nil },
            isUsableHere: { value in value.stringValue != nil },
            detail: detail
        )
    }
}

/// A shared value another device chose for a book this device holds, which differs from the book's
/// own here (FU25): for the host to carry out (`SyncLibraryHost.syncApplySharedValue`). Its key is
/// applied only once the book follows it, so the baseline keeps saying what this device reads with.
struct SyncSharedValueUpdate: Equatable, Sendable {
    var bookID: UUID
    /// The value's name (`BookSharedValue.name`).
    var name: String
    /// The value that won.
    var value: JSONValue

    /// The key the update is for.
    var key: SyncKey { .bookValue(bookID, name: name) }
}

/// What carrying out a shared value's update did.
enum SyncSharedValueOutcome: Equatable, Sendable {
    /// The book follows the value now: its key is applied.
    case landed
    /// The book is busy, or its file isn't here yet: nothing was read, and the next sync asks again.
    case waits
    /// The book's file was read again and refused, for a reason that may pass, as a full disk (B93): a later sync tries
    /// again, each time after a longer wait, since that reads the whole file.
    case failed
    /// The value is not for this book on this device (an import's guess for a book already read
    /// here, a book that left the library, a file the value does not read): nothing is tried again
    /// in this run of the app, and the book keeps its own.
    case left
}
