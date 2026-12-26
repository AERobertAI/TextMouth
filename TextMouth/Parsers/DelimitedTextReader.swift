import Foundation

// MARK: - TextMouth's Reader of Delimited Text

/// Reads comma-separated and tab-separated values (FMT15): `.csv` and
/// `.tsv` files, as one table that `SheetBookWriter` writes a paragraph a
/// row, the header row first.
///
/// RFC 4180 describes the format and no program keeps to it, so the reader
/// takes what real files hold:
/// - the delimiter is found in the file's first records
///   (`delimiter(of:fileExtension:)`): a comma, a semicolon (what Excel
///   writes where the comma is the decimal point), a tab, or a pipe; a first
///   line `sep=;`, which Excel reads as naming the delimiter, names it here
///   too and is not read aloud;
/// - a field in double quotes may hold the delimiter, line breaks, and a
///   doubled quote for a quote; a quote inside an unquoted field is a
///   character, and text after a closing quote stays in its field;
/// - the bytes are decoded as every text book's are (`TextFileDecoder`): a
///   byte-order mark, UTF-8, UTF-16, or a guessed older encoding, with the
///   line endings made one kind before the reader sees them.
///
/// The records go to the writer one at a time and are never held. A cell's
/// text is its own: nothing is read as a number or a date, since a file of
/// text has no formats to read one by.
package enum DelimitedTextReader {
    /// The delimiters looked for, in the order that settles a tie.
    package static let delimiters: [Character] = [",", ";", "\t", "|"]

    /// How many of the file's first records the delimiter is found from.
    private static let sniffedRecords = 20

    /// How many of the file's first characters the delimiter is found from:
    /// a first record of megabytes is not a table worth sniffing further.
    private static let sniffedCharacters = 65_536

    // MARK: Reading

    /// The Markdown of the table in `text`, already decoded with its line
    /// endings normalized, from a file whose extension is `fileExtension`.
    /// - Throws: `DocumentTooLargeError` for a text past the byte limit, and
    ///   `ImportCancelled` when the import was cancelled.
    package static func markdown(text: String, fileExtension: String) throws -> String {
        let writer = SheetBookWriter()
        try write(text: text, fileExtension: fileExtension, into: writer)
        return try writer.finish()
    }

    /// Feed a book or a track list the same records, including the delimiter
    /// named by an Excel export and the line breaks inside quoted fields.
    static func write(text: String, fileExtension: String, into writer: SheetBookWriter) throws {
        var body = Substring(text)
        var separator = Self.delimiter(of: text, fileExtension: fileExtension)
        if let named = namedDelimiter(in: text) {
            separator = named.delimiter
            body = text[named.rest...]
        }
        writer.beginSheet(named: nil)
        try forEachRecord(in: body, delimiter: separator, requiresCompleteRows: writer.requiresCompleteRows) { fields in
            try writer.addRow(fields)
            return writer.wantsMoreRows
        }
        writer.endSheet()
    }

    /// The table in `text` as a book's content titled `title`, read from
    /// the same Markdown the cache holds.
    /// - Throws: As `markdown(text:fileExtension:)`.
    package static func parse(text: String, fileExtension: String, title: String) throws -> DocumentContent {
        try MarkdownDocParser.parse(markdown: markdown(text: text, fileExtension: fileExtension), title: title)
    }

    // MARK: The Delimiter

    /// The delimiter Excel's `sep=` line names, and where the table begins
    /// after that line; nil when the text does not begin with one.
    private static func namedDelimiter(in text: String) -> (delimiter: Character, rest: String.Index)? {
        let prefix = "sep="
        guard text.prefix(prefix.count).lowercased() == prefix else { return nil }
        let afterPrefix = text.index(text.startIndex, offsetBy: prefix.count)
        guard afterPrefix < text.endIndex else { return nil }
        let delimiter = text[afterPrefix]
        let afterDelimiter = text.index(after: afterPrefix)
        // The line holds nothing else: `sep=;` and its line break.
        guard !delimiter.isNewline, afterDelimiter == text.endIndex || text[afterDelimiter].isNewline else { return nil }
        return (delimiter, afterDelimiter == text.endIndex ? afterDelimiter : text.index(after: afterDelimiter))
    }

    /// The delimiter of the table in `text`: the candidate that cuts the
    /// file's first records into the same number of fields, more than one,
    /// most often. Among candidates that do so equally often, the one that
    /// makes more fields wins, then the one the file's name suggests (a tab
    /// for `.tsv` and `.tab`), then the order of `delimiters`. A file no
    /// candidate cuts (one column) is read by the one its name suggests.
    package static func delimiter(of text: String, fileExtension: String) -> Character {
        let lowered = fileExtension.lowercased()
        let suggested: Character = lowered == "tsv" || lowered == "tab" ? "\t" : ","
        let sample = text.prefix(sniffedCharacters)
        var best: (delimiter: Character, agreeing: Int, fields: Int)?
        // The suggested delimiter is tried first, so it wins a tie.
        for candidate in [suggested] + delimiters.filter({ $0 != suggested }) {
            var counts: [Int: Int] = [:]
            var records = 0
            // A cancelled import ends the sniff with the suggestion.
            try? forEachRecord(in: sample, delimiter: candidate) { fields in
                // A blank line says nothing about the columns.
                if fields.count > 1 || fields.first?.isEmpty == false {
                    counts[fields.count, default: 0] += 1
                    records += 1
                }
                return records < sniffedRecords
            }
            // The commonest width that is more than one column.
            guard let mode = counts.filter({ $0.key > 1 }).max(by: { ($0.value, $0.key) < ($1.value, $1.key) }) else {
                continue
            }
            if best == nil || (mode.value, mode.key) > (best?.agreeing ?? 0, best?.fields ?? 0) {
                best = (candidate, mode.value, mode.key)
            }
        }
        return best?.delimiter ?? suggested
    }

    // MARK: The Records

    /// Where the reader is in a record.
    private enum State {
        /// At the start of a field.
        case fieldStart
        /// In a field without quotes.
        case unquoted
        /// In a quoted field.
        case quoted
        /// Right after a quote inside a quoted field: the field's end, or
        /// the first of a doubled quote.
        case quoteInQuoted
    }

    /// Reads the records of `text`, cut at `delimiter`, and gives the fields
    /// of each to `record`, which says whether to go on. The last record
    /// needs no line break after it, and a quoted field that never closes
    /// ends with the text. A track list requires complete rows: a lost
    /// quote could otherwise hide the next file inside the previous title.
    /// - Throws: What `record` throws, and `SheetReadError` for a damaged
    ///   or clipped row when `requiresCompleteRows`.
    package static func forEachRecord(
        in text: Substring, delimiter: Character, requiresCompleteRows: Bool = false, record: ([String]) throws -> Bool
    ) throws {
        let limits = SheetLimits.current
        // Read by Unicode scalar: every character that matters is one
        // scalar, and a combining mark after a quote must not hide the quote.
        guard let delimiterScalar = delimiter.unicodeScalars.first else { return }
        let quote: Unicode.Scalar = "\""
        let lineFeed: Unicode.Scalar = "\n"
        var state = State.fieldStart
        var field = String.UnicodeScalarView()
        // The field's length, counted as it grows: counting the view itself
        // would walk the whole field at every character.
        var fieldLength = 0
        var fields: [String] = []
        var hasContent = false
        var complete = true

        /// Ends the field being read. A field past the column limit, or the
        /// part of one past the cell limit, is dropped as it is read.
        func endField() {
            if fields.count < limits.columnsPerRow {
                fields.append(String(field))
            } else {
                complete = false
            }
            field.removeAll(keepingCapacity: true)
            fieldLength = 0
            state = .fieldStart
        }
        /// Adds `scalar` to the field being read.
        func append(_ scalar: Unicode.Scalar) {
            guard fieldLength < limits.charactersPerCell else {
                complete = false
                return
            }
            field.append(scalar)
            fieldLength += 1
        }
        /// Ends the record being read and hands its fields on; false when
        /// the caller wants no more records.
        func endRecord() throws -> Bool {
            if state == .quoted { complete = false }
            endField()
            if requiresCompleteRows && !complete { throw SheetReadError() }
            let goesOn = try record(fields)
            fields.removeAll(keepingCapacity: true)
            hasContent = false
            complete = true
            return goesOn
        }

        for scalar in text.unicodeScalars {
            hasContent = true
            switch state {
            case .fieldStart, .unquoted:
                if scalar == quote, state == .fieldStart {
                    state = .quoted
                } else if scalar == delimiterScalar {
                    endField()
                } else if scalar == lineFeed {
                    guard try endRecord() else { return }
                } else {
                    state = .unquoted
                    append(scalar)
                }
            case .quoted:
                if scalar == quote { state = .quoteInQuoted } else { append(scalar) }
            case .quoteInQuoted:
                if scalar == quote {
                    // A doubled quote is one quote.
                    append(scalar)
                    state = .quoted
                } else if scalar == delimiterScalar {
                    endField()
                } else if scalar == lineFeed {
                    guard try endRecord() else { return }
                } else {
                    // Text after the closing quote stays in the field.
                    complete = false
                    state = .unquoted
                    append(scalar)
                }
            }
        }
        // The last record, when the text does not end with a line break.
        if hasContent { _ = try endRecord() }
    }
}
