import Foundation

// MARK: - The Line to Mend

/// The lines of a JSON text that a person writes by hand, such as their rules
/// for cleaning up transcripts: which one to mend when the text can't be used
/// (FR116).
///
/// Foundation's decoder names the value at fault but not its line, and of a
/// text that is not JSON it gives the byte it stopped at, which is often past
/// the mistake: a comma or a quotation mark left out at the end of one line is
/// only missed on the next. So the text is stepped over here (`Walker`), to the
/// value at fault or to the first mistake.
///
/// `StoredKeyScan` steps over JSON too, but for speed, over files TextMouth
/// wrote, and gives up on any other text. This reads the texts it gives up on.
package struct JSONLines {
    /// Where a text stops being JSON, as the walker finds it.
    enum Mistake: Error, SelfDescribingCase {
        /// At this byte of the text.
        case at(Int)
        /// The text is nested too deep to say.
        case nestedTooDeep

        /// The case as reflection would print it.
        var description: String {
            switch self {
            case .at(let place): "at(\(place))"  // l10n: no (log text)
            case .nestedTooDeep: "nestedTooDeep"  // l10n: no (log text)
            }
        }
    }

    /// The text's bytes, without a byte order mark, which Foundation leaves out
    /// of its count as well.
    private let bytes: [UInt8]

    /// The lines of `text`, or nil when it is not UTF-8, the only encoding read
    /// here: a zero byte is part of no text a person writes in it, and part of
    /// every one in UTF-16, which the decoder takes too.
    package init?(_ text: Data) {
        guard !text.contains(0) else { return nil }
        let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
        bytes = Array(text.starts(with: byteOrderMark) ? text.dropFirst(byteOrderMark.count) : text)
    }

    /// The line to mend, counted from 1, after `JSONDecoder` refused the text
    /// with `error`: the one the value at fault begins on, or, for a value that
    /// is missing, the object that lacks it; or the one where the text stops
    /// being JSON. Nil when no one line is at fault, as when the whole text is
    /// of the wrong kind or lacks a value of its own, or when none was found.
    package func lineToMend(after error: any Error) -> Int? {
        switch error {
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
             DecodingError.keyNotFound(_, let context):
            return line(ofValueAt: context.codingPath)
        case DecodingError.dataCorrupted(let context):
            guard context.codingPath.isEmpty else { return line(ofValueAt: context.codingPath) }
            // What the walker lets pass, such as an escape JSON doesn't have,
            // Foundation says the place of.
            return (firstMistake ?? context.underlyingError.flatMap(Self.stop(in:))).flatMap(line(at:))
        default:
            return nil
        }
    }

    /// The line, counted from 1, that the value `path` leads to begins on. Nil
    /// for an empty path, which leads to the whole text, and for a value that
    /// is not there.
    package func line(ofValueAt path: [any CodingKey]) -> Int? {
        guard !path.isEmpty else { return nil }
        var walker = Walker(bytes: bytes)
        return (try? walker.value(toward: path[...])).flatMap(line(at:))
    }

    /// The byte at which Foundation found that a text is not JSON, as `error`
    /// gives it (`JSONSerialization`'s, or the one under `JSONDecoder`'s); nil
    /// when it gives none, as for a text that ends too early.
    package static func stop(in error: any Error) -> Int? {
        (error as NSError).userInfo["NSJSONSerializationErrorIndex"] as? Int
    }

    /// The byte at which the text stops being JSON; nil when the walker finds
    /// no mistake in it.
    private var firstMistake: Int? {
        var walker = Walker(bytes: bytes)
        do {
            _ = try walker.value()
            walker.skipSpace()
            return walker.next == nil ? nil : walker.place
        } catch {
            guard case .at(let mistake) = error else { return nil }
            return mistake
        }
    }

    /// The line, counted from 1, of the byte at `place`. A place past the last
    /// thing written, where a text that ends too early goes wrong, is on that
    /// thing's line; a text of nothing but white space has no line to mend.
    private func line(at place: Int) -> Int? {
        guard let last = bytes.lastIndex(where: { !Walker.isSpace($0) }) else { return nil }
        return bytes[..<max(0, min(place, last))].count { $0 == UInt8(ascii: "\n") } + 1
    }
}

// MARK: - Stepping Over the Text

/// Steps over a JSON text, value by value, as far as it is one.
///
/// It takes what Foundation's decoder takes (measured on macOS 27.2), a comma
/// after the last entry included, and leaves two things to it: how a number is
/// written, and which escapes a string may hold.
private struct Walker {
    /// How deep a text may nest before the walker gives up on it, so that none
    /// can run the stack out: as deep as `StoredKeyScan` goes.
    private static let maximumDepth = 128

    /// The whole text.
    let bytes: [UInt8]
    /// The next byte to read.
    private(set) var place = 0

    /// A walker at the start of `bytes`.
    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The next byte; nil at the end of the text.
    var next: UInt8? {
        place < bytes.count ? bytes[place] : nil
    }

    /// Whether `byte` is white space between JSON's values.
    static func isSpace(_ byte: UInt8) -> Bool {
        [0x20, 0x09, 0x0A, 0x0D].contains(byte)
    }

    /// Steps over white space.
    mutating func skipSpace() {
        while let byte = next, Self.isSpace(byte) { place += 1 }
    }

    /// Steps over the next value.
    /// - Parameters:
    ///   - path: The way on to the value looked for; nil when this value
    ///     neither is it nor holds it.
    ///   - depth: How many objects and lists this value is inside.
    /// - Returns: Where the value looked for begins, once it was met.
    mutating func value(toward path: ArraySlice<any CodingKey>? = nil, depth: Int = 0) throws(JSONLines.Mistake) -> Int? {
        skipSpace()
        let start = place
        var found: Int?
        switch next {
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            found = try entries(toward: path, depth: depth)
        case UInt8(ascii: "\""):
            _ = try string()
        default:
            try word()
        }
        return path?.isEmpty == true ? start : found
    }

    /// Steps over an object or a list, at its opening bracket, looking for a
    /// value as `value(toward:depth:)` does. Of two members with one name the
    /// first counts, as it does for the decoder.
    private mutating func entries(toward path: ArraySlice<any CodingKey>?, depth: Int) throws(JSONLines.Mistake) -> Int? {
        guard depth < Self.maximumDepth else { throw .nestedTooDeep }
        let isObject = next == UInt8(ascii: "{")
        let closing = UInt8(ascii: isObject ? "}" : "]")
        var found: Int?
        var number = 0
        place += 1
        skipSpace()
        while next != closing {
            var isOnTheWay = path?.first?.intValue == number
            if isObject {
                let name = try string()
                isOnTheWay = path?.first.map { bytes[name].elementsEqual($0.stringValue.utf8) } ?? false
                skipSpace()
                guard next == UInt8(ascii: ":") else { throw .at(place) }
                place += 1
            }
            let inside = try value(toward: isOnTheWay ? path?.dropFirst() : nil, depth: depth + 1)
            found = found ?? inside
            try endOfEntry(before: closing)
            number += 1
        }
        place += 1
        return found
    }

    /// Steps over the comma after an entry, or up to `closing`, the bracket that
    /// ends the entries. When the next entry follows with no comma, the mistake
    /// is where the comma belongs, at the end of the entry before; anything else
    /// is itself the mistake.
    private mutating func endOfEntry(before closing: UInt8) throws(JSONLines.Mistake) {
        let last = place - 1
        skipSpace()
        if next == UInt8(ascii: ",") {
            place += 1
            skipSpace()
        } else if next != closing {
            // An object's entry begins with its name in quotation marks, and
            // the lists of a hand-written file hold objects or texts.
            let beginsEntry = next == UInt8(ascii: "\"") || (closing == UInt8(ascii: "]") && next == UInt8(ascii: "{"))
            throw .at(beginsEntry ? last : place)
        }
    }

    /// Steps over a string, and gives what is between its quotation marks. A
    /// string left open at the end of its line is the mistake, since JSON has no
    /// string of several lines.
    private mutating func string() throws(JSONLines.Mistake) -> Range<Int> {
        let start = place
        guard next == UInt8(ascii: "\"") else { throw .at(start) }
        place += 1
        while let byte = next, byte != UInt8(ascii: "\n") {
            place += 1
            if byte == UInt8(ascii: "\"") { return start + 1..<place - 1 }
            // The character after a backslash is part of the string.
            if byte == UInt8(ascii: "\\") { place += 1 }
        }
        throw .at(start)
    }

    /// Steps over a number, `true`, `false`, or `null`. Anything else there,
    /// such as a text in curly quotation marks, and nothing at all, is a mistake.
    private mutating func word() throws(JSONLines.Mistake) {
        let start = place
        while let byte = next, !Self.isSpace(byte), !",:{}[]\"".utf8.contains(byte) { place += 1 }
        let word = String(decoding: bytes[start..<place], as: UTF8.self)
        guard ["true", "false", "null"].contains(word) || word.first.map({ "-0123456789".contains($0) }) == true else {
            throw .at(start)
        }
    }
}
