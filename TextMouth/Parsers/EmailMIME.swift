import Foundation
import TextMouthBase

/// Why an email file can't be read, apart from the limit on a whole message
/// (`DocumentTooLargeError`). A refusal gives no excerpt of a private
/// message, even in the log.
enum EmailDamage: String, LocalizedError, LogDescribing, NamedCase {
    case malformed
    /// A mailbox has a line past `EmailMailbox.lineLimit`.
    case lineTooLong
    /// The headers of a message pass `EmailPart.headerLimit`.
    case headersTooLong

    /// What the listener is told: what is wrong, or what is too long and its limit.
    var errorDescription: String? {
        switch self {
        case .malformed: EmailWording.damaged
        case .lineTooLong: EmailWording.lineTooLong
        case .headersTooLong: EmailWording.headersTooLong
        }
    }

    var logDescription: String {
        switch self {
        case .malformed: "Damaged or incomplete email." // l10n: no (debug log)
        case .lineTooLong: "A line of the mailbox is too long." // l10n: no (debug log)
        case .headersTooLong: "The headers of an email are too long." // l10n: no (debug log)
        }
    }
}

/// The parts of an Internet message that describe its contents (RFC 2045).
/// Work on byte slices until the transfer encoding has been removed. A part
/// can use an entirely different character set from its enclosing message.
struct EmailPart {
    /// The most bytes of headers in one message or part.
    static let headerLimit = 256 * 1024
    // Never construct a dictionary of all the routing and trace fields.
    private static let retained: Set<String> = [
        "subject", "from", "date", "content-type", "content-disposition", "content-transfer-encoding",
    ]
    private let fields: [String: String]
    let hasHeaders: Bool
    let body: Data
    let type: Field
    let disposition: Field
    private let transferEncoding: String

    /// Unfold continuation lines before decoding any encoded words. Retain
    /// the first occurrence only. The limit includes ignored headers too.
    init(_ bytes: Data, defaultType: String = "text/plain") throws {
        var fields: [String: String] = [:]
        var sawHeader = false
        var name = ""
        var value = Data()
        var rest = bytes
        let limit = Self.headerLimit
        while !rest.isEmpty {
            let line = try Self.takeLine(from: &rest, limit: limit)
            guard bytes.count - rest.count <= limit else { throw EmailDamage.headersTooLong }
            if line.isEmpty { break }
            if line.first == 32 || line.first == 9 {
                guard sawHeader else { throw EmailDamage.malformed }
                if !name.isEmpty { value.append(line) }
                continue
            }
            if !name.isEmpty { fields[name] = Self.fieldText(value) }
            guard let colon = line.firstIndex(of: 58), colon > line.startIndex,
                  line[..<colon].allSatisfy({ (33...126).contains($0) }) else { throw EmailDamage.malformed }
            sawHeader = true
            let key = String(decoding: line[..<colon], as: UTF8.self).lowercased()
            name = Self.retained.contains(key) && fields[key] == nil ? key : ""
            value = name.isEmpty ? Data() : Data(line[(colon + 1)...])
        }
        if !name.isEmpty { fields[name] = Self.fieldText(value) }
        self.hasHeaders = sawHeader
        self.fields = fields
        self.body = rest
        self.type = Field(fields["content-type"] ?? defaultType)
        self.disposition = Field(fields["content-disposition"] ?? "", ignoringComments: false)
        self.transferEncoding = Field(fields["content-transfer-encoding"] ?? "").token
    }

    /// Consume one CRLF or LF line without copying the remainder. Limit the
    /// search itself so even a header without a newline stops promptly. Only
    /// a header passes the limit: the lines of a body are given all of it.
    static func takeLine(from bytes: inout Data, limit: Int) throws -> Data {
        let end = bytes.prefix(limit + 1).firstIndex(of: 10) ?? bytes.endIndex
        guard end - bytes.startIndex <= limit else { throw EmailDamage.headersTooLong }
        let line = bytes[..<end]
        bytes = end == bytes.endIndex ? Data() : bytes[(end + 1)...]
        return line.last == 13 ? line.dropLast() : line
    }

    /// Headers outside encoded words can themselves contain UTF-8 (RFC 6532).
    private static func fieldText(_ bytes: Data) -> String {
        text(bytes, charset: nil).trimmingCharacters(in: .whitespaces)
    }

    /// Subject, sender, date and filenames must each stay on one line,
    /// including after an encoded word has supplied a newline.
    func header(_ name: String) -> String {
        Self.words(fields[name] ?? "")
    }

    /// RFC 2047 discards whitespace only between adjacent encoded words.
    /// Leave a damaged word as written so its neighbours are still read.
    static func words(_ raw: String) -> String {
        let pattern = #"=\?([^?\s]{1,100})\?([bBqQ])\?([^?\s]{1,4096})\?="#
        guard raw.contains("=?"), let expression = try? NSRegularExpression(pattern: pattern) else {
            return oneLine(raw)
        }
        let source = raw as NSString
        let whole = NSRange(location: 0, length: source.length)
        var result = ""
        var end = 0
        var previous = false
        for match in expression.matches(in: raw, range: whole) {
            let gap = source.substring(with: NSRange(location: end, length: match.range.location - end))
            let encoded = Data(source.substring(with: match.range(at: 3)).utf8)
            let base64 = source.substring(with: match.range(at: 2)).lowercased() == "b"
            let bytes = base64 ? Data(base64Encoded: encoded) : unescape(encoded, marker: 61, word: true)
            if let bytes {
                if !previous || !gap.allSatisfy(\.isWhitespace) { result += gap }
                // RFC 2231 permits a language after the charset, e.g. *ja.
                let label = source.substring(with: match.range(at: 1))
                result += text(bytes, charset: String(label.prefix { $0 != "*" }))
            } else {
                result += gap
                result += source.substring(with: match.range)
            }
            previous = bytes != nil
            end = NSMaxRange(match.range)
        }
        result += source.substring(from: end)
        return oneLine(result)
    }

    /// Foundation counts the zero-width joiner and non-joiner as controls.
    /// Keep these within words and emoji while disarming line breaks.
    private static let headerBreaks = CharacterSet.controlCharacters.union(.newlines)
        .subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))

    /// Keep address punctuation and the shape of the sender's words.
    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: headerBreaks).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// As in the other text readers, valid UTF-8 wins over an obsolete
    /// declaration. Honour multibyte Unicode encodings before that test.
    static func text(_ bytes: Data, charset: String?) -> String {
        let encoding = charset.flatMap { $0.utf8.count <= 100 ? TextFileDecoder.encoding(forLabel: $0) : nil }
        // Even non-Latin UTF-16 can look entirely like ASCII, as can
        // ISO-2022-JP. Trust those explicit declarations before UTF-8.
        if let encoding {
            let wide: [String.Encoding] = [.utf16, .utf16BigEndian, .utf16LittleEndian, .utf32, .utf32BigEndian, .utf32LittleEndian]
            if wide.contains(encoding) || TextEncodingCatalog.entry(for: encoding)?.isSevenBit == true,
               let declared = TextFileDecoder.decodedText(bytes, in: encoding) {
                return TextFileDecoder.droppingLeadingByteOrderMarks(declared)
            }
        }
        let hasZero = bytes.contains(0)
        // Without a usable label the text reader can still recognize a
        // byte order mark or a pattern of zero bytes.
        if encoding == nil, hasZero || bytes.first == 0xFF || bytes.first == 0xFE,
           let decoded = try? TextFileDecoder.decode(bytes, fileName: "", format: .txt) {
            return decoded.text
        }
        if !hasZero, let utf8 = String(data: bytes, encoding: .utf8) {
            return TextFileDecoder.droppingLeadingByteOrderMarks(utf8)
        }
        let text = encoding.flatMap { TextFileDecoder.decodedText(bytes, in: $0) }
        return TextFileDecoder.droppingLeadingByteOrderMarks(text ?? TextFileDecoder.windows1252Text(bytes))
    }

    /// Only these transfer encodings allocate a decoded enclosure.
    var hasTransferEncoding: Bool {
        transferEncoding == "base64" || transferEncoding == "quoted-printable"
    }

    /// Do not read a cut-off base64 message as though it were complete.
    /// An attachment never gets this far, whatever its transfer encoding.
    func decodedBody() throws -> Data {
        switch transferEncoding {
        case "base64":
            let compact = body.filter { $0 != 32 && $0 != 9 && $0 != 10 && $0 != 13 }
            guard compact.count.isMultiple(of: 4), let decoded = Data(base64Encoded: compact) else {
                throw EmailDamage.malformed
            }
            return decoded
        case "quoted-printable": return Self.unescape(body, marker: 61)
        default: return body
        }
    }

    /// Quoted-printable, including soft wrapping, Q words (underscore
    /// means space) and RFC 2231 percent escapes share two-digit bytes.
    static func unescape(_ data: Data, marker: UInt8, word: Bool = false) -> Data {
        guard word || data.contains(marker) else { return data }
        var output = Data()
        output.reserveCapacity(data.count)
        var index = data.startIndex
        while index < data.endIndex {
            let byte = data[index]
            index += 1
            if byte == marker {
                if index + 1 < data.endIndex,
                   let high = Character(Unicode.Scalar(data[index])).hexDigitValue,
                   let low = Character(Unicode.Scalar(data[index + 1])).hexDigitValue {
                    output.append(UInt8(high * 16 + low))
                    index += 2
                    continue
                }
                if marker == 61, !word {
                    if data[index...].starts(with: [13, 10]) { index += 2; continue }
                    if data[index...].first == 10 { index += 1; continue }
                }
            }
            output.append(word && byte == 95 ? 32 : byte)
        }
        return output
    }

    /// A semicolon inside a quoted filename belongs to that filename.
    struct Field {
        let token: String
        private var parameters: [String: String] = [:]

        /// Split outside quotes and nested comments. RFC 2045 allows
        /// comments in type and transfer headers, except inside quotes.
        init(_ value: String, ignoringComments: Bool = true) {
            var pieces: [String] = []
            var piece = ""
            var quoted = false
            var escaped = false
            var commentDepth = 0
            for character in value.unicodeScalars {
                if escaped {
                    if commentDepth == 0 { piece.unicodeScalars.append(character) }
                    escaped = false
                } else if (quoted || commentDepth > 0) && character == "\\" {
                    escaped = true
                } else if ignoringComments && !quoted && character == "(" {
                    commentDepth += 1
                } else if commentDepth > 0 {
                    if character == ")" { commentDepth -= 1 }
                } else if character == "\"" {
                    quoted.toggle()
                    if !pieces.isEmpty { piece.unicodeScalars.append(character) }
                } else if !quoted && character == ";" {
                    pieces.append(piece)
                    piece = ""
                } else if !quoted && pieces.isEmpty && (character == " " || character == "\t") {
                    // Folding and comments may separate the type, slash and subtype.
                    continue
                } else {
                    piece.unicodeScalars.append(character)
                }
            }
            pieces.append(piece)
            token = pieces[0].lowercased()
            for piece in pieces.dropFirst() {
                guard let equals = piece.firstIndex(of: "=") else { continue }
                let key = piece[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
                // Trim outside the quotes only. A space just before a closing
                // quote can separate two words in a continued filename.
                let value = piece[piece.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                if value.utf8.count >= 2, value.first == "\"", value.last == "\"" {
                    parameters[key] = String(value.dropFirst().dropLast())
                } else {
                    parameters[key] = value
                }
            }
        }

        /// Prefer an extended parameter to its ASCII fallback (RFC 2231).
        /// Only starred pieces use percent escapes. Join their bytes before
        /// decoding the charset since one character may span two pieces.
        func parameter(_ name: String) -> String? {
            let single = parameters[name + "*"]
            var bytes: Data
            var charset: String?
            if let first = single ?? parameters[name + "*0*"] {
                // Only the first piece carries the charset and language.
                let fields = first.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if fields.count == 3 {
                    charset = String(fields[0])
                    bytes = EmailPart.unescape(Data(fields[2].utf8), marker: 37)
                } else {
                    // Keep even a malformed prefix and its continuations.
                    bytes = Data(first.utf8)
                }
                if single != nil { return EmailPart.text(bytes, charset: charset) }
            } else if let first = parameters[name + "*0"] {
                bytes = Data(first.utf8)
            } else {
                return parameters[name]
            }
            var index = 1
            while true {
                let key = "\(name)*\(index)"
                if let encoded = parameters[key + "*"] {
                    bytes.append(EmailPart.unescape(Data(encoded.utf8), marker: 37))
                } else if let literal = parameters[key] {
                    bytes.append(contentsOf: literal.utf8)
                } else {
                    return EmailPart.text(bytes, charset: charset)
                }
                index += 1
            }
        }
    }
}
