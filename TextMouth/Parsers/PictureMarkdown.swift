import Foundation

/// Finds the pictures in the Markdown TextMouth writes for a book, and
/// writes a book's picture descriptions into it.
///
/// `HTMLToMarkdownConverter` writes every picture of an EPUB or HTML book as
/// a Markdown image, `![alternative text](<source>)`, the alternative text
/// escaped and the source in angle brackets, and writes one with no
/// alternative text as `![](<source>)`, which reads as nothing
/// (`image(_:source:)`). `DTBookToMarkdownConverter` does the same in the
/// cells of a table read with commas. So the Markdown already holds each
/// picture's place and its source, and a description needs no other anchor:
/// it is written as the alternative text of a picture that has none, followed
/// by the marker that says where the words came from (`MarkdownPictureMarker`).
///
/// The author's own alternative text is never touched: only a picture
/// whose alternative text is empty takes a description.
package enum PictureMarkdown {
    /// One image as the converter writes it.
    package struct Image: Equatable {
        /// The image's whole syntax, from `!` to `)`, as UTF-8 offsets into
        /// the Markdown.
        package var range: Range<Int>
        /// The alternative text as written, escaped; empty for a picture
        /// with none.
        package var alternativeText: String
        /// The source as the book wrote it, its escapes removed.
        package var destination: String

        /// Whether the author gave the picture alternative text.
        package var hasAlternativeText: Bool {
            alternativeText.contains { !$0.isWhitespace }
        }

        /// The image from the bracket that closes its alternative text to
        /// its end, "](<source>)", as UTF-8 offsets into the Markdown.
        fileprivate var afterAlternativeText: Range<Int> {
            range.lowerBound + 2 + alternativeText.utf8.count..<range.upperBound
        }
    }

    // MARK: Finding

    /// The images in `markdown`, in order.
    ///
    /// Only the form the converter writes is found: `![`, text with every
    /// bracket inside it escaped, `](<`, a source with no line break, and
    /// `>)`. Code is passed over, so a line of code that spells an image
    /// names no picture: a fenced code block from its opening fence to its
    /// closing one, and a code span between its backticks.
    package static func images(in markdown: String) -> [Image] {
        let bytes = Array(markdown.utf8)
        var found: [Image] = []
        var index = 0
        var atLineStart = true
        while index < bytes.count {
            if atLineStart, let afterFence = endOfFencedBlock(startingAtLine: index, in: bytes) {
                index = afterFence
                continue
            }
            let byte = bytes[index]
            atLineStart = byte == Ascii.lineFeed
            switch byte {
            case Ascii.backslash:
                // An escaped character is never syntax. A backslash before a
                // line break is a hard break, and the next line starts after it.
                atLineStart = index + 1 < bytes.count && bytes[index + 1] == Ascii.lineFeed
                index += 2
            case Ascii.backtick:
                index = endOfCodeSpan(openingAt: index, in: bytes)
            case Ascii.exclamation:
                if let image = image(at: index, in: bytes) {
                    found.append(image)
                    index = image.range.upperBound
                } else {
                    index += 1
                }
            default:
                index += 1
            }
        }
        return found
    }

    /// The image whose `!` is at `start`, or nil when what follows is not
    /// an image as the converter writes one.
    private static func image(at start: Int, in bytes: [UInt8]) -> Image? {
        guard start + 1 < bytes.count, bytes[start + 1] == Ascii.openBracket else { return nil }
        // The alternative text runs to the first bracket that is not
        // escaped. An opening bracket inside it is not ours: the converter
        // escapes every one.
        var index = start + 2
        let textStart = index
        while index < bytes.count, bytes[index] != Ascii.closeBracket {
            if bytes[index] == Ascii.openBracket || bytes[index] == Ascii.lineFeed { return nil }
            index += bytes[index] == Ascii.backslash ? 2 : 1
        }
        guard let source = destination(closingAt: index, in: bytes) else { return nil }
        return Image(
            range: start..<source.end,
            alternativeText: String(decoding: bytes[textStart..<index], as: UTF8.self),
            destination: unescapedDestination(bytes[source.address])
        )
    }

    /// Where the image or link whose closing bracket would be at `index`
    /// leads, as the converter writes it: `](<`, an address with no line
    /// break, and `>)`. The address, still escaped, and the offset after the
    /// parenthesis; nil when anything else stands there.
    private static func destination(closingAt index: Int, in bytes: [UInt8]) -> (address: Range<Int>, end: Int)? {
        guard index + 2 < bytes.count, bytes[index] == Ascii.closeBracket,
              bytes[index + 1] == Ascii.openParenthesis, bytes[index + 2] == Ascii.lessThan else { return nil }
        // The address runs to the first `>` that is not escaped.
        let start = index + 3
        var end = start
        while end < bytes.count, bytes[end] != Ascii.greaterThan {
            if bytes[end] == Ascii.lineFeed || bytes[end] == Ascii.lessThan { return nil }
            end += bytes[end] == Ascii.backslash ? 2 : 1
        }
        guard end + 1 < bytes.count, bytes[end + 1] == Ascii.closeParenthesis else { return nil }
        return (start..<end, end + 2)
    }

    /// A source as the book wrote it: the converter's backslash before each
    /// `<`, `>`, and backslash removed (`MarkdownLiteral.destination(_:)`).
    private static func unescapedDestination(_ escaped: ArraySlice<UInt8>) -> String {
        var plain: [UInt8] = []
        plain.reserveCapacity(escaped.count)
        var index = escaped.startIndex
        while index < escaped.endIndex {
            if escaped[index] == Ascii.backslash, index + 1 < escaped.endIndex {
                index += 1
            }
            plain.append(escaped[index])
            index += 1
        }
        return String(decoding: plain, as: UTF8.self)
    }

    /// Where the fenced code block that opens on the line starting at
    /// `lineStart` ends: the offset after its closing fence's line, or the
    /// end of the text when it is never closed. Nil when the line opens no
    /// fence: up to three spaces, then three or more backticks or tildes.
    private static func endOfFencedBlock(startingAtLine lineStart: Int, in bytes: [UInt8]) -> Int? {
        guard let fence = fence(onLineAt: lineStart, in: bytes) else { return nil }
        var index = endOfLine(from: lineStart, in: bytes)
        while index < bytes.count {
            if let closing = self.fence(onLineAt: index, in: bytes),
               closing.character == fence.character, closing.length >= fence.length {
                return endOfLine(from: index, in: bytes)
            }
            index = endOfLine(from: index, in: bytes)
        }
        return bytes.count
    }

    /// The fence the line starting at `lineStart` begins with, if any: its
    /// character and how many of it there are.
    private static func fence(onLineAt lineStart: Int, in bytes: [UInt8]) -> (character: UInt8, length: Int)? {
        var index = lineStart
        var indent = 0
        while index < bytes.count, bytes[index] == Ascii.space, indent < 3 {
            index += 1
            indent += 1
        }
        guard index < bytes.count, bytes[index] == Ascii.backtick || bytes[index] == Ascii.tilde else { return nil }
        let character = bytes[index]
        var length = 0
        while index < bytes.count, bytes[index] == character {
            index += 1
            length += 1
        }
        return length >= 3 ? (character, length) : nil
    }

    /// The offset after the line break that ends the line holding `index`,
    /// or the end of the text.
    private static func endOfLine(from index: Int, in bytes: [UInt8]) -> Int {
        var end = index
        while end < bytes.count, bytes[end] != Ascii.lineFeed { end += 1 }
        return min(bytes.count, end + 1)
    }

    /// Where the code span whose opening backticks begin at `start` ends:
    /// the offset after its closing run of as many backticks, or, when no
    /// such run follows, the offset after the opening run, which is then
    /// literal backticks.
    private static func endOfCodeSpan(openingAt start: Int, in bytes: [UInt8]) -> Int {
        var index = start
        while index < bytes.count, bytes[index] == Ascii.backtick { index += 1 }
        let length = index - start
        let afterOpening = index
        while index < bytes.count {
            guard bytes[index] == Ascii.backtick else {
                index += 1
                continue
            }
            let runStart = index
            while index < bytes.count, bytes[index] == Ascii.backtick { index += 1 }
            if index - runStart == length { return index }
        }
        return afterOpening
    }

    /// The ASCII characters the scan looks for.
    private enum Ascii {
        static let lineFeed = UInt8(ascii: "\n")
        static let space = UInt8(ascii: " ")
        static let backslash = UInt8(ascii: "\\")
        static let backtick = UInt8(ascii: "`")
        static let tilde = UInt8(ascii: "~")
        static let exclamation = UInt8(ascii: "!")
        static let openBracket = UInt8(ascii: "[")
        static let closeBracket = UInt8(ascii: "]")
        static let openParenthesis = UInt8(ascii: "(")
        static let closeParenthesis = UInt8(ascii: ")")
        static let lessThan = UInt8(ascii: "<")
        static let greaterThan = UInt8(ascii: ">")
    }

    // MARK: Pictures With No Description

    /// A picture with no description, taken out of the text it stood in.
    package struct Undescribed: Equatable {
        /// Where it stood, with the link that held it alone, as UTF-8
        /// offsets into the Markdown.
        package var range: Range<Int>
        /// The picture, in that link, as Markdown that reads as nothing until
        /// a description is written into it (`weaving`).
        package var markdown: String
    }

    /// The pictures in `markdown` that have no description, in order. An
    /// alternative text of white space alone is none, and is left out, so that
    /// what is written of the picture reads as nothing wherever it goes.
    package static func undescribed(in markdown: String) -> [Undescribed] {
        let images = images(in: markdown).filter { !$0.hasAlternativeText }
        guard !images.isEmpty else { return [] }
        let bytes = Array(markdown.utf8)
        return images.map { image in
            let picture = "![" + String(decoding: bytes[image.afterAlternativeText], as: UTF8.self)
            let (start, end) = (image.range.lowerBound, image.range.upperBound)
            // The link's opening bracket touches the picture on one side, and its closing one on the other.
            guard start > 0, bytes[start - 1] == Ascii.openBracket, let link = destination(closingAt: end, in: bytes) else {
                return Undescribed(range: image.range, markdown: picture)
            }
            return Undescribed(
                range: start - 1..<link.end, markdown: "[" + picture + String(decoding: bytes[end..<link.end], as: UTF8.self)
            )
        }
    }

    // MARK: Writing

    /// The picture at `source` as a book's converter writes it,
    /// `![alternative text](<source>)`. The alternative text, one line of
    /// plain text, is escaped; empty, it reads as nothing.
    package static func image(_ alternativeText: String, source: String) -> String {
        "![" + MarkdownLiteral.escaped(alternativeText) + "](" + MarkdownLiteral.destination(source) + ")"
    }

    /// `markdown` with a description written at each picture that has no
    /// alternative text and for which `description` gives one: its line as
    /// the image's alternative text, then its marker. `description` is
    /// asked with each such picture's source, as the book wrote it.
    ///
    /// A picture with the author's alternative text is left exactly as it
    /// is, as is one `description` knows nothing of, so Markdown with no
    /// picture to describe comes back as the same bytes.
    package static func weaving(
        _ markdown: String, description: (_ destination: String) -> PictureDescription?
    ) -> String {
        let images = images(in: markdown).filter { !$0.hasAlternativeText }
        guard !images.isEmpty else { return markdown }
        let bytes = Array(markdown.utf8)
        var woven: [UInt8] = []
        woven.reserveCapacity(bytes.count)
        var copiedUpTo = 0
        for image in images {
            // Everything from the bracket that closes the (empty)
            // alternative text is kept as the book's converter wrote it.
            guard let described = description(image.destination),
                  let written = self.written(described, before: bytes[image.afterAlternativeText]) else { continue }
            woven += bytes[copiedUpTo..<image.range.lowerBound]
            woven += Array(written.utf8)
            copiedUpTo = image.range.upperBound
        }
        guard copiedUpTo > 0 else { return markdown }
        woven += bytes[copiedUpTo...]
        return String(decoding: woven, as: UTF8.self)
    }

    /// The Markdown of a picture read as `description`: an image whose
    /// alternative text is the description's line, closed by `rest` (the
    /// original image from its closing bracket on, "](<source>)"), and the
    /// marker after it. Nil for a description with no line, and one whose
    /// digest names no picture.
    private static func written(_ description: PictureDescription, before rest: ArraySlice<UInt8>) -> String? {
        // One line, since alternative text cannot hold a paragraph break.
        let line = PictureEvidence.collapsingWhitespace(description.line)
        guard !line.isEmpty,
              let marker = MarkdownPictureMarker(source: description.source, digest: description.digest, text: line) else {
            return nil
        }
        return "![" + MarkdownLiteral.escaped(line) + String(decoding: rest, as: UTF8.self) + marker.markdown
    }
}
