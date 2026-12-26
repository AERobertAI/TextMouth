import Compression
import Foundation

// MARK: - PDF's Syntax, As Far As the PDF Writer Needs It (FMT49)

/// One object of a PDF file as `PDFFileRewriter` reads it from the file Core
/// Graphics drew and writes it back: only what a catalog, a page, an
/// annotation, and a stream's dictionary hold.
///
/// A number, a name, and a string keep the bytes the file has for them, so
/// writing a value back changes nothing in it: no escape is read and written
/// again, and no number is rounded.
enum PDFValue: Equatable {
    case null
    case boolean(Bool)
    /// A number, as written: "12", "-0.5".
    case number(String)
    /// A name, as written after its slash, any "#" escape kept.
    case name(String)
    /// A string, as written, its parentheses or angle brackets included.
    case string([UInt8])
    case array([PDFValue])
    case dictionary(PDFDictionary)
    /// A reference to the object of this number and generation.
    case reference(number: Int, generation: Int)

    /// The whole number the value is, or nil for any other value.
    var integer: Int? {
        if case .number(let text) = self { return Int(text) }
        return nil
    }

    /// The number of the object the value refers to, or nil for a value that
    /// is no reference.
    var referencedObject: Int? {
        if case .reference(let number, _) = self { return number }
        return nil
    }

    /// The dictionary the value is, or nil.
    var dictionary: PDFDictionary? {
        if case .dictionary(let dictionary) = self { return dictionary }
        return nil
    }

    /// The array the value is, or nil.
    var array: [PDFValue]? {
        if case .array(let values) = self { return values }
        return nil
    }

    /// The value as the bytes of a PDF file.
    var serialized: String {
        switch self {
        case .null: return "null" // l10n: no (PDF syntax)
        case .boolean(let value): return value ? "true" : "false" // l10n: no (PDF syntax)
        case .number(let text): return text
        case .name(let name): return "/" + name
        case .string(let bytes): return PDFSyntax.text(bytes)
        case .array(let values): return "[ " + values.map(\.serialized).joined(separator: " ") + " ]"
        case .dictionary(let dictionary): return dictionary.serialized
        case .reference(let number, let generation): return "\(number) \(generation) R"
        }
    }
}

/// A PDF dictionary: its keys in the order the file has them, so that a
/// dictionary written back reads as it did.
struct PDFDictionary: Equatable {
    /// The keys, without their slashes, and their values, in order.
    private(set) var entries: [(key: String, value: PDFValue)] = []

    /// A dictionary with no key.
    init() {}

    /// A dictionary of the one key `key`, whose value is `value`.
    init(key: String, _ value: PDFValue) {
        entries = [(key, value)]
    }

    /// The value of `key`, or nil without one. Setting it replaces the value
    /// where it stands, or adds the key at the end; setting nil removes it.
    subscript(key: String) -> PDFValue? {
        get { entries.first { $0.key == key }?.value }
        set {
            let place = entries.firstIndex { $0.key == key }
            switch (place, newValue) {
            case let (place?, value?): entries[place].value = value
            case let (place?, nil): entries.remove(at: place)
            case let (nil, value?): entries.append((key, value))
            case (nil, nil): break
            }
        }
    }

    /// The dictionary as the bytes of a PDF file.
    var serialized: String {
        "<< " + entries.map { "/\($0.key) \($0.value.serialized)" }.joined(separator: " ") + " >>"
    }

    static func == (first: PDFDictionary, second: PDFDictionary) -> Bool {
        first.entries.count == second.entries.count
            && zip(first.entries, second.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

/// Why a PDF's bytes could not be read as the syntax expected: the file Core
/// Graphics drew is not of the shape the rewriter was written for. The export
/// then fails with a sentence (`BookExportWording.pdfCouldNotBeWritten`), and
/// this value's `detail` goes to the log.
struct PDFSyntaxError: Error, Equatable, CustomStringConvertible {
    /// What was expected, for the log: never any of the book's text.
    let detail: String

    /// An error whose log line is `detail`.
    init(_ detail: String) {
        self.detail = detail
    }

    var description: String { "PDF syntax: \(detail)" } // l10n: no (log text)
}

/// The reading and writing of PDF's syntax: objects, strings, and the
/// operators of a page's content.
enum PDFSyntax {
    /// `bytes` as text, one byte one character: how PDF's own syntax, which
    /// is ASCII, and the bytes kept as they are inside it are made a `String`
    /// and back (`bytes(_:)`) without loss.
    static func text(_ bytes: some Sequence<UInt8>) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: bytes.lazy.map { Unicode.Scalar($0) })
        return String(scalars)
    }

    /// `text`, which holds only characters below 256, as its bytes.
    static func bytes(_ text: String) -> [UInt8] {
        text.unicodeScalars.map { $0.value < 256 ? UInt8($0.value) : 0x3F }
    }

    /// Whether `byte` is PDF's white space.
    static func isWhiteSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    /// Whether `byte` ends a name, a number, or an operator before it.
    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "["),
             UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "/"), UInt8(ascii: "%"):
            return true
        default:
            return false
        }
    }

    // MARK: Text Strings

    /// `text` as a PDF text string: in parentheses when it is ASCII, its
    /// parentheses and backslashes escaped, and else as UTF-16 with its byte
    /// order mark, in hexadecimal (ISO 32000-1, 7.9.2.2).
    static func textString(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            var escaped = "("
            for character in text {
                if character == "(" || character == ")" || character == "\\" { escaped.append("\\") }
                escaped.append(character)
            }
            return escaped + ")"
        }
        var hexadecimal = "<FEFF" // l10n: no (PDF syntax)
        for unit in text.utf16 {
            hexadecimal += String(format: "%04X", unit) // l10n: no (PDF syntax)
        }
        return hexadecimal + ">"
    }

    /// A number of points as PDF writes it: at most two decimals, and no
    /// exponent.
    static func number(_ value: CGFloat) -> String {
        let rounded = (Double(value) * 100).rounded() / 100
        if rounded == rounded.rounded(), abs(rounded) < 1e15 { return String(Int(rounded)) }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), rounded) // l10n: no (PDF syntax)
    }

    // MARK: Flate

    /// `stream`, a Flate stream with its zlib header (RFC 1950), inflated.
    /// - Throws: `PDFSyntaxError` for bytes that are no such stream.
    static func inflate(_ stream: [UInt8]) throws -> [UInt8] {
        guard stream.count > 2, stream[0] & 0x0F == 8 else { throw PDFSyntaxError("a Flate stream has no zlib header") } // l10n: no (log text)
        // The Compression framework reads the deflate data alone, without the
        // header's two bytes; the checksum after it is left unread.
        let deflated = Array(stream[2...])
        var capacity = max(deflated.count * 6, 4096)
        while capacity <= 1 << 30 {
            var inflated = [UInt8](repeating: 0, count: capacity)
            let count = compression_decode_buffer(&inflated, capacity, deflated, deflated.count, nil, COMPRESSION_ZLIB)
            // Nothing comes out of a stream that holds nothing, and of one that is none.
            if count == 0, deflated.starts(with: emptyDeflateBlock) { return [] }
            guard count > 0 else { throw PDFSyntaxError("a Flate stream does not inflate") } // l10n: no (log text)
            // A buffer filled to its end may have been too small: try a larger one.
            if count < capacity {
                inflated.removeLast(capacity - count)
                return inflated
            }
            capacity *= 4
        }
        throw PDFSyntaxError("a Flate stream is too large") // l10n: no (log text)
    }

    /// The deflate data that holds no byte: one last block of fixed codes,
    /// which ends at once.
    private static let emptyDeflateBlock: [UInt8] = [0x03, 0x00]

    /// `bytes` as a Flate stream with its zlib header and checksum.
    /// - Throws: `PDFSyntaxError` when the system's encoder gives nothing.
    static func deflate(_ bytes: [UInt8]) throws -> [UInt8] {
        // The system's encoder gives nothing for nothing; the checksum of nothing is 1.
        guard !bytes.isEmpty else { return [0x78, 0x9C] + emptyDeflateBlock + [0, 0, 0, 1] }
        // Deflate never grows its input by more than a few bytes in a block.
        let capacity = bytes.count + bytes.count / 8 + 256
        var deflated = [UInt8](repeating: 0, count: capacity)
        let count = compression_encode_buffer(&deflated, capacity, bytes, bytes.count, nil, COMPRESSION_ZLIB)
        guard count > 0 else { throw PDFSyntaxError("a stream does not deflate") } // l10n: no (log text)
        // Adler-32 of the bytes before compression ends the stream (RFC 1950).
        var (low, high): (UInt32, UInt32) = (1, 0)
        for byte in bytes {
            low = (low + UInt32(byte)) % 65521
            high = (high + low) % 65521
        }
        let checksum = high << 16 | low
        return [0x78, 0x9C] + deflated[..<count]
            + [UInt8(checksum >> 24), UInt8(checksum >> 16 & 0xFF), UInt8(checksum >> 8 & 0xFF), UInt8(checksum & 0xFF)]
    }
}

// MARK: - Reading Objects

/// Reads PDF values from bytes, from a place that moves on as it reads.
struct PDFObjectParser {
    /// The bytes read from.
    let bytes: [UInt8]
    /// Where the next value begins.
    var position: Int

    /// A parser of `bytes` that begins at `position`.
    init(_ bytes: [UInt8], at position: Int = 0) {
        self.bytes = bytes
        self.position = position
    }

    /// The value that `bytes` begin with.
    /// - Throws: `PDFSyntaxError` for bytes that begin with no value.
    static func value(in bytes: [UInt8]) throws -> PDFValue {
        var parser = PDFObjectParser(bytes)
        return try parser.value()
    }

    /// Moves past white space and comments.
    mutating func skipWhiteSpace() {
        while position < bytes.count {
            if PDFSyntax.isWhiteSpace(bytes[position]) {
                position += 1
            } else if bytes[position] == UInt8(ascii: "%") {
                while position < bytes.count, bytes[position] != 0x0A, bytes[position] != 0x0D { position += 1 }
            } else {
                return
            }
        }
    }

    /// The next run of bytes that are neither white space nor a delimiter,
    /// which may be empty.
    mutating func regularToken() -> String {
        let start = position
        while position < bytes.count, !PDFSyntax.isWhiteSpace(bytes[position]), !PDFSyntax.isDelimiter(bytes[position]) {
            position += 1
        }
        return PDFSyntax.text(bytes[start..<position])
    }

    /// Moves past the keyword `word`, after any white space.
    /// - Throws: `PDFSyntaxError` when something else stands there.
    mutating func expect(_ word: String) throws {
        skipWhiteSpace()
        let found = regularToken()
        guard found == word else { throw PDFSyntaxError("expected \(word)") } // l10n: no (log text)
    }

    /// The next value, held to `depth` more levels of arrays and
    /// dictionaries: the file is TextMouth's own, but a parser that calls
    /// itself is bounded all the same.
    /// - Throws: `PDFSyntaxError` for bytes that are no value.
    mutating func value(depth: Int = 32) throws -> PDFValue {
        skipWhiteSpace()
        guard position < bytes.count, depth > 0 else { throw PDFSyntaxError("a value ends early or nests too deeply") } // l10n: no (log text)
        let byte = bytes[position]
        switch byte {
        case UInt8(ascii: "/"):
            position += 1
            return .name(regularToken())
        case UInt8(ascii: "("):
            return .string(try literalString())
        case UInt8(ascii: "<"):
            if position + 1 < bytes.count, bytes[position + 1] == UInt8(ascii: "<") {
                return .dictionary(try dictionary(depth: depth))
            }
            let start = position
            while position < bytes.count, bytes[position] != UInt8(ascii: ">") { position += 1 }
            guard position < bytes.count else { throw PDFSyntaxError("a hexadecimal string has no end") } // l10n: no (log text)
            position += 1
            return .string(Array(bytes[start..<position]))
        case UInt8(ascii: "["):
            position += 1
            var values: [PDFValue] = []
            while true {
                skipWhiteSpace()
                guard position < bytes.count else { throw PDFSyntaxError("an array has no end") } // l10n: no (log text)
                if bytes[position] == UInt8(ascii: "]") {
                    position += 1
                    return .array(values)
                }
                values.append(try value(depth: depth - 1))
            }
        default:
            return try numberReferenceOrKeyword()
        }
    }

    /// A string in parentheses, as written: its bytes with the parentheses.
    private mutating func literalString() throws -> [UInt8] {
        let start = position
        var open = 0
        while position < bytes.count {
            let byte = bytes[position]
            position += 1
            if byte == UInt8(ascii: "\\") {
                position += 1
            } else if byte == UInt8(ascii: "(") {
                open += 1
            } else if byte == UInt8(ascii: ")") {
                open -= 1
                if open == 0 { return Array(bytes[start..<position]) }
            }
        }
        throw PDFSyntaxError("a string has no end") // l10n: no (log text)
    }

    /// A dictionary, from its "<<" to its ">>".
    private mutating func dictionary(depth: Int) throws -> PDFDictionary {
        position += 2
        var dictionary = PDFDictionary()
        while true {
            skipWhiteSpace()
            guard position + 1 < bytes.count else { throw PDFSyntaxError("a dictionary has no end") } // l10n: no (log text)
            if bytes[position] == UInt8(ascii: ">"), bytes[position + 1] == UInt8(ascii: ">") {
                position += 2
                return dictionary
            }
            guard bytes[position] == UInt8(ascii: "/") else { throw PDFSyntaxError("a dictionary's key is no name") } // l10n: no (log text)
            position += 1
            let key = regularToken()
            dictionary[key] = try value(depth: depth - 1)
        }
    }

    /// A number, a reference (two whole numbers and "R"), or one of the
    /// keywords null, true, and false.
    private mutating func numberReferenceOrKeyword() throws -> PDFValue {
        let token = regularToken()
        switch token {
        case "null": return .null // l10n: no (PDF syntax)
        case "true": return .boolean(true) // l10n: no (PDF syntax)
        case "false": return .boolean(false) // l10n: no (PDF syntax)
        default: break
        }
        guard let first = token.unicodeScalars.first, "+-.0123456789".unicodeScalars.contains(first) else {
            throw PDFSyntaxError("a value is neither a number nor a keyword") // l10n: no (log text)
        }
        // A reference is "12 0 R": look ahead, and come back when it is none.
        if let number = Int(token), number >= 0 {
            let afterNumber = position
            skipWhiteSpace()
            if let generation = Int(regularToken()), generation >= 0 {
                skipWhiteSpace()
                if regularToken() == "R" { return .reference(number: number, generation: generation) }
            }
            position = afterNumber
        }
        return .number(token)
    }
}

// MARK: - A Page's Content

extension PDFSyntax {
    /// Where each marked-content sequence that has a number (`MCID`) begins
    /// in `content`, a page's content stream, in order: the bytes of its tag,
    /// its properties, and the operator `BDC`. Core Graphics writes one for
    /// each `CGPDFContextBeginTag`. A sequence without a number is not among
    /// them: Core Graphics writes those itself, inside the others, to say
    /// which letters a ligature's glyph stands for.
    ///
    /// Strings, and the data of an inline image, are passed over, so that a
    /// book whose words spell an operator is not read as one.
    /// - Throws: `PDFSyntaxError` for content that ends inside a string.
    static func markedContentOpenings(in content: [UInt8]) throws -> [Range<Int>] {
        var openings: [Range<Int>] = []
        // Where each operand of the operator to come begins, and how many
        // arrays and dictionaries are open.
        var operands: [Int] = []
        var depth = 0
        var position = 0
        let count = content.count
        /// Notes that an operand begins here, unless it is inside another.
        func noteOperand() {
            if depth == 0 { operands.append(position) }
        }
        while position < count {
            let byte = content[position]
            if isWhiteSpace(byte) {
                position += 1
            } else if byte == UInt8(ascii: "%") {
                while position < count, content[position] != 0x0A, content[position] != 0x0D { position += 1 }
            } else if byte == UInt8(ascii: "(") {
                noteOperand()
                var open = 0
                while position < count {
                    let inner = content[position]
                    position += 1
                    if inner == UInt8(ascii: "\\") {
                        position += 1
                    } else if inner == UInt8(ascii: "(") {
                        open += 1
                    } else if inner == UInt8(ascii: ")") {
                        open -= 1
                        if open == 0 { break }
                    }
                }
                guard open == 0 else { throw PDFSyntaxError("a page's content ends inside a string") } // l10n: no (log text)
            } else if byte == UInt8(ascii: "<") {
                noteOperand()
                if position + 1 < count, content[position + 1] == UInt8(ascii: "<") {
                    depth += 1
                    position += 2
                } else {
                    while position < count, content[position] != UInt8(ascii: ">") { position += 1 }
                    position += 1
                }
            } else if byte == UInt8(ascii: ">") {
                if position + 1 < count, content[position + 1] == UInt8(ascii: ">") {
                    depth = max(depth - 1, 0)
                    position += 2
                } else {
                    position += 1
                }
            } else if byte == UInt8(ascii: "[") {
                noteOperand()
                depth += 1
                position += 1
            } else if byte == UInt8(ascii: "]") {
                depth = max(depth - 1, 0)
                position += 1
            } else if byte == UInt8(ascii: "/") {
                noteOperand()
                position += 1
                while position < count, !isWhiteSpace(content[position]), !isDelimiter(content[position]) { position += 1 }
            } else if isDelimiter(byte) {
                // A brace or a stray parenthesis: nothing a page's content holds.
                position += 1
            } else {
                let start = position
                while position < count, !isWhiteSpace(content[position]), !isDelimiter(content[position]) { position += 1 }
                let first = content[start]
                let isNumber = first == UInt8(ascii: "+") || first == UInt8(ascii: "-") || first == UInt8(ascii: ".")
                    || (first >= UInt8(ascii: "0") && first <= UInt8(ascii: "9"))
                if isNumber || depth > 0 {
                    if depth == 0 { operands.append(start) }
                    continue
                }
                // An operator: it takes the operands before it.
                let word = content[start..<position]
                if word.elementsEqual("BDC".utf8), operands.count == 2, // l10n: no (a PDF operator)
                   let properties = try? PDFObjectParser.value(in: Array(content[operands[1]..<start])).dictionary,
                   properties["MCID"] != nil {
                    openings.append(operands[0]..<position)
                } else if word.elementsEqual("ID".utf8) { // l10n: no (a PDF operator)
                    // The data of an inline image runs to "EI" between white space.
                    position = endOfInlineImage(in: content, from: position)
                }
                operands.removeAll(keepingCapacity: true)
            }
        }
        return openings
    }

    /// Where the data of an inline image that begins at `start` ends: after
    /// the first "EI" that has white space before it and white space, or the
    /// end, after it.
    private static func endOfInlineImage(in content: [UInt8], from start: Int) -> Int {
        var position = start + 1
        while position + 1 < content.count {
            if content[position] == UInt8(ascii: "E"), content[position + 1] == UInt8(ascii: "I"),
               isWhiteSpace(content[position - 1]),
               position + 2 == content.count || isWhiteSpace(content[position + 2]) {
                return position + 2
            }
            position += 1
        }
        return content.count
    }
}
