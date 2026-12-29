import Foundation
import TextMouthBase

// MARK: - The Tokens of Rich Text Format

/// One token of a Rich Text Format document (FMT47), as RTF 1.9.1 (Microsoft,
/// 2008, under the Open Specification Promise) defines them.
package enum RTFToken: Equatable {
    /// `{`: a group begins.
    case groupStart
    /// `}`: a group ends.
    case groupEnd
    /// A control word such as `\par` or `\fs24`: its name (letters only) and
    /// its numeric parameter, nil when it has none. The parameter is clamped
    /// to the range of a 32-bit integer, so a hostile run of digits never
    /// overflows.
    case controlWord(name: String, parameter: Int?)
    /// A control symbol such as `\~` or `\*`: the one character after the
    /// backslash. (`\'hh` is `.hexByte` and a backslash before a line break
    /// is the control word `par`.)
    case controlSymbol(Character)
    /// `\'hh`: one byte, in the code page that applies where it stands.
    /// Nil when fewer than two hexadecimal digits followed the quote: the
    /// escape is invalid and stands for no byte.
    case hexByte(UInt8?)
    /// A run of text bytes, as the range of the document's bytes that holds
    /// them. Line breaks in the file are not text (RTF ignores them), so a
    /// run never holds one.
    case text(Range<Int>)
}

// MARK: - The Tokenizer

/// Reads the tokens of a Rich Text Format document, one at a time, from its
/// bytes. The document is untrusted input: nothing here recurses, every
/// index is checked against the bytes, and a `\binN` that claims more bytes
/// than remain ends the document instead of being believed.
///
/// It does not know what any control word means, except `\bin`, whose
/// binary data it must skip to stay in step with the document.
package struct RTFTokenizer {
    /// The document's bytes.
    package let bytes: [UInt8]
    /// The index of the next byte to read.
    package private(set) var position = 0

    /// The longest control word name read: the specification allows 32
    /// letters. A longer run of letters is read to its end and keeps its
    /// first 32, which no control word is.
    private static let longestName = 32

    /// The most digits of a parameter that count; further digits are read
    /// and ignored, with the value clamped.
    private static let mostParameterDigits = 10

    /// The largest magnitude a parameter takes.
    private static let parameterLimit = Int(Int32.max)

    package init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Whether `byte` ends a run of text: a backslash or a brace. Carriage
    /// returns and line feeds are skipped by the run itself.
    private static func endsText(_ byte: UInt8) -> Bool {
        byte == 0x5C || byte == 0x7B || byte == 0x7D
    }

    // MARK: Reading

    /// The next token, or nil at the end of the document.
    package mutating func next() -> RTFToken? {
        // Line breaks and NULs between tokens are ignored by RTF; skip them
        // so a run of text never starts on one.
        while position < bytes.count, [0x0A, 0x0D, 0x00].contains(bytes[position]) {
            position += 1
        }
        guard position < bytes.count else { return nil }
        let byte = bytes[position]
        switch byte {
        case 0x7B:
            position += 1
            return .groupStart
        case 0x7D:
            position += 1
            return .groupEnd
        case 0x5C:
            position += 1
            return readControl()
        default:
            return readText()
        }
    }

    /// A run of text bytes from the current position to the next backslash,
    /// brace, or end. Line breaks inside it are skipped by splitting the
    /// run, which this does by stopping at one: the next call skips it.
    private mutating func readText() -> RTFToken {
        let start = position
        while position < bytes.count {
            let byte = bytes[position]
            if Self.endsText(byte) || byte == 0x0A || byte == 0x0D || byte == 0x00 { break }
            position += 1
        }
        return .text(start..<position)
    }

    /// The token after a backslash: a control word, a hex byte, or a
    /// control symbol. A backslash that ends the document is nothing.
    private mutating func readControl() -> RTFToken? {
        guard position < bytes.count else { return nil }
        let byte = bytes[position]

        if Ascii.isLetter(byte) {
            return readControlWord()
        }
        position += 1
        switch byte {
        case 0x27:
            // \'hh: two hexadecimal digits. Each digit is taken only if it
            // is one, so an invalid escape never swallows the text after it.
            guard let high = hexDigit() else { return .hexByte(nil) }
            guard let low = hexDigit() else { return .hexByte(nil) }
            return .hexByte(high << 4 | low)
        case 0x0A, 0x0D:
            // A backslash before a line break is a paragraph break (the
            // way Apple's writer ends each paragraph). A CR LF pair is one.
            if byte == 0x0D, position < bytes.count, bytes[position] == 0x0A { position += 1 }
            return .controlWord(name: "par", parameter: nil)
        default:
            return .controlSymbol(Character(Unicode.Scalar(byte)))
        }
    }

    /// Consumes the next byte if it is a hexadecimal digit and returns its
    /// value; consumes nothing and returns nil otherwise.
    private mutating func hexDigit() -> UInt8? {
        guard position < bytes.count, let value = Ascii.hexValue(bytes[position]) else { return nil }
        position += 1
        return value
    }

    /// A control word: its letters, an optional signed number, and the one
    /// space that ends it, which belongs to the word and is not text.
    private mutating func readControlWord() -> RTFToken {
        let start = position
        while position < bytes.count, Ascii.isLetter(bytes[position]) {
            position += 1
        }
        // The name is made in one piece, of at most `longestName` letters.
        let name = String(decoding: bytes[start..<min(position, start + Self.longestName)], as: UTF8.self)
        let parameter = readParameter()
        // The single space after a word (or its number) is its delimiter.
        if position < bytes.count, bytes[position] == 0x20 { position += 1 }
        if name == "bin", let count = parameter, count > 0 {
            // \binN is followed by N bytes of binary data that must not be
            // read as RTF. N is held to the bytes that remain.
            position += min(count, bytes.count - position)
        }
        return .controlWord(name: name, parameter: parameter)
    }

    /// The signed decimal parameter at the current position, or nil when
    /// there is none. A minus sign with no digit after it is not a
    /// parameter and is left as text.
    private mutating func readParameter() -> Int? {
        var index = position
        var isNegative = false
        if index < bytes.count, bytes[index] == 0x2D {
            isNegative = true
            index += 1
        }
        guard index < bytes.count, Ascii.isDigit(bytes[index]) else { return nil }
        var value = 0
        var digits = 0
        while index < bytes.count, Ascii.isDigit(bytes[index]) {
            digits += 1
            // Digits past the tenth cannot change a clamped value.
            if digits <= Self.mostParameterDigits {
                value = value * 10 + Int(bytes[index] - 0x30)
            }
            index += 1
        }
        position = index
        value = min(value, Self.parameterLimit)
        return isNegative ? -value : value
    }
}

extension RTFTokenizer {
    /// A picture is identified by the first byte after \pict.
    var pictureKey: String { "pict\(position)" } // l10n: no (a rich text picture key)

    /// Save cursors into the one bounded document, never decoded pictures.
    /// A nested property group can contain hex of its own, such as a UID.
    package static func pictureIndex(in file: URL) throws -> [String: RTFTokenizer] {
        var input = RTFTokenizer(bytes: Array(try DocumentByteLimit.contents(of: file)))
        var index: [String: RTFTokenizer] = [:]
        var ambiguousTags = Set<String>()
        var picture: (start: RTFTokenizer, depth: Int)?
        var depth = 0
        while let token = input.next() {
            guard index.count < 100_000 else { throw DocumentTooLargeError(limit: DocumentByteLimit.current) }
            switch token {
            case .groupStart: depth += 1
            case .groupEnd:
                if depth == picture?.depth { picture = nil }
                depth -= 1
            case .controlWord("pict", _):
                try ImportCancellation.throwIfCancelled()
                picture = (input, depth)
                index[input.pictureKey] = input
            case .controlWord("bliptag", let number?):
                // Text edited before the command may still name a tag.
                // Never give it a different group's picture by accident.
                if let picture, picture.depth == depth {
                    let tag = String(number)
                    if let prior = index.updateValue(picture.start, forKey: tag), prior.position != picture.start.position {
                        ambiguousTags.insert(tag)
                    }
                }
            default: break
            }
        }
        for tag in ambiguousTags { index[tag] = nil }
        return index
    }

    /// Decode just the current \pict group. The tokenizer consumes a
    /// \bin run as one token, including any braces inside the run.
    package mutating func pictureBytes() -> Data? {
        var depth = 0, data = Data()
        var high: UInt8?
        while let token = next() {
            switch token {
            case .groupStart: depth += 1
            case .groupEnd:
                if depth == 0 { return high == nil ? data : nil }
                depth -= 1
            case .controlWord("bin", let count?) where depth == 0:
                guard count >= 0, count <= position, position < bytes.count, high == nil else { return nil }
                data.append(contentsOf: bytes[(position - count)..<position])
            case .text(let range) where depth == 0:
                for byte in bytes[range] where byte != 32 && byte != 9 {
                    guard let digit = Ascii.hexValue(byte) else { return nil }
                    if let first = high {
                        data.append(first << 4 | digit)
                        high = nil
                    } else {
                        high = digit
                    }
                }
            default: break
            }
        }
        return nil
    }
}
