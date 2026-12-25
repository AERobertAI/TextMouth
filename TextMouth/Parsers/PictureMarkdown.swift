import Foundation
import TextMouthBase

/// Finds the pictures in the Markdown TextMouth writes for a book, and
/// writes a book's picture descriptions into it.
///
/// `HTMLToMarkdownConverter` writes every picture of an EPUB or HTML book as
/// a Markdown image, `![alternative text](<source>)`, the alternative text
/// escaped and the source in angle brackets, and writes one with no
/// alternative text as `![](<source>)`, which reads as nothing
/// (`image(_:source:)`), as `DTBookToMarkdownConverter` does for a DAISY 3
/// book. So the Markdown already holds each picture's place and its source,
/// and a description needs no other anchor: it is written as the alternative
/// text of a picture that has none, followed by the marker that says where
/// the words came from (`MarkdownPictureMarker`).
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
        static let asterisk = UInt8(ascii: "*")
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

    // MARK: Word and Rich Text Pictures

    /// What a picture in a Word or rich text document is read as: its
    /// description, or else its title, as OpenDocument text reads one; empty
    /// for a picture with neither, which is silent. What Office writes there by
    /// itself is left out: its note on a description a machine wrote, as in a
    /// slide deck, the labels "Title:" and "Description:", and the name of the
    /// picture's file.
    package static func words(description: String?, title: String? = nil) -> String {
        let parts = unlabelled(SlideBookWriter.tidied(description ?? ""))
        for candidate in [parts.description, parts.title, SlideBookWriter.tidied(title ?? "")] {
            let words = SlideBookWriter.withoutMachineNote(candidate)
            if !words.isEmpty, !isPictureFileName(words) { return words }
        }
        return ""
    }

    /// The description and the title that `text` holds. Where a format has one
    /// place for both (.doc, rich text, VML), Office writes "Title: A ball -
    /// Description: A red ball on a lawn", or the half there is, and writes
    /// the label again each time such a document is saved anew.
    private static func unlabelled(_ text: String) -> (description: String, title: String) {
        let titleLabel = "Title:", label = "Description:" // l10n: no (text Office writes into a file, matched to leave it out)
        var (description, title) = (text, "")
        if text.hasPrefix(titleLabel) {
            let both = text.dropFirst(titleLabel.count)
            let divider = both.range(of: " - " + label)
            title = SlideBookWriter.tidied(String(both[..<(divider?.lowerBound ?? both.endIndex)]))
            description = divider.map { String(both[$0.upperBound...]) } ?? ""
        }
        while description.hasPrefix(label) {
            description = SlideBookWriter.tidied(String(description.dropFirst(label.count)))
        }
        return (SlideBookWriter.tidied(description), title)
    }

    /// Whether `words` are only a picture file's name or path, which Word 2007
    /// to 2013 wrote as the description of each picture put in from a file.
    private static func isPictureFileName(_ words: String) -> Bool {
        guard let dot = words.lastIndex(of: "."), dot > words.startIndex else { return false }
        return pictureFileExtensions.contains(words[words.index(after: dot)...].lowercased())
    }

    /// The extensions of the picture files that Office puts into a document.
    private static let pictureFileExtensions: Set<String> = [
        "bmp", "cgm", "dib", "emf", "emz", "eps", "gif", "heic", "ico", "jfif", "jpe", "jpeg", "jpg",
        "pcx", "pct", "pict", "png", "svg", "tga", "tif", "tiff", "webp", "wmf", "wmz", "wpg",
    ]

    /// `words`, what the shapes of a drawing are read as, in order, without
    /// the empty ones and without one that only repeats the one before it (a
    /// group and its only picture, say).
    package static func unrepeated(_ words: [String]) -> [String] {
        words.reduce(into: []) { said, words in
            if !words.isEmpty && said.last != words { said.append(words) }
        }
    }

    /// The HTML element of a picture read as `words`, for a reader that writes
    /// HTML: the shared converter makes of it what it makes of a web page's
    /// picture (`image(_:source:)`), so the Pictures setting applies.
    package static func element(_ words: String) -> String {
        "<img alt=\"\(XMLEscaping.markup(words))\">" // l10n: no (generated markup, not interface text)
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
    ///
    /// A description keeps a space between itself and the words or the other
    /// picture beside it (B195), inside its own alternative text: there it
    /// breaks no emphasis or link around the picture, and it goes with the
    /// description where that isn't read (`PictureLineFilter`).
    package static func weaving(
        _ markdown: String, description: (_ destination: String) -> PictureDescription?
    ) -> String {
        let images = images(in: markdown)
        let lines = images.map { $0.hasAlternativeText ? nil : description($0.destination).flatMap(line(of:)) }
        guard lines.contains(where: { $0 != nil }) else { return markdown }
        let bytes = Array(markdown.utf8)
        let isRead = zip(images, lines).map { $0.hasAlternativeText || $1 != nil }
        var woven: [UInt8] = []
        woven.reserveCapacity(bytes.count)
        var copiedUpTo = 0
        for (number, image) in images.enumerated() {
            guard let line = lines[number] else { continue }
            let before = wordsEnd(beforeImage: number, of: images, isRead: isRead, in: bytes) ? " " : ""
            let after = wordsBegin(afterImage: number, of: images, isRead: isRead, in: bytes) ? " " : ""
            woven += bytes[copiedUpTo..<image.range.lowerBound]
            woven += Array(("![" + before + MarkdownLiteral.escaped(line.words) + after).utf8)
            // Everything from the bracket that closes the (empty)
            // alternative text is kept as the book's converter wrote it.
            woven += bytes[image.afterAlternativeText]
            woven += Array(line.marker.utf8)
            copiedUpTo = image.range.upperBound
        }
        woven += bytes[copiedUpTo...]
        return String(decoding: woven, as: UTF8.self)
    }

    /// `markdown` as it was before `weaving` wrote into it: each picture that a
    /// marker of ours follows, without its description and the marker.
    package static func unweaving(_ markdown: String) -> String {
        let bytes = Array(markdown.utf8)
        var plain: [UInt8] = []
        var copiedUpTo = 0
        for image in images(in: markdown) {
            let after = bytes[image.range.upperBound...]
            // A marker holds no ">" but its last byte.
            guard after.starts(with: MarkdownPictureMarker.prefix.utf8), let end = after.firstIndex(of: UInt8(ascii: ">")) else { continue }
            plain += bytes[copiedUpTo..<image.range.lowerBound] + "![".utf8 + bytes[image.afterAlternativeText]
            copiedUpTo = end + 1
        }
        return String(decoding: plain + bytes[copiedUpTo...], as: UTF8.self)
    }

    /// The words a picture is read as with `description`, and the marker that
    /// goes after the picture. Nil for a description with no words, and one
    /// whose digest names no picture.
    private static func line(of description: PictureDescription) -> (words: String, marker: String)? {
        // One line, since alternative text cannot hold a paragraph break.
        let words = PictureEvidence.collapsingWhitespace(description.line)
        guard !words.isEmpty,
              let marker = MarkdownPictureMarker(source: description.source, digest: description.digest, text: words) else {
            return nil
        }
        return (words, marker.markdown)
    }

    /// Whether words end right before the image `number` of `images`, with no
    /// space between. Passed over is what reads as nothing: comments, the
    /// marks of emphasis and of a link, and the images that `isRead` says
    /// aren't read. An opening bracket or quotation mark keeps its
    /// place at the picture's words.
    private static func wordsEnd(beforeImage number: Int, of images: [Image], isRead: [Bool], in bytes: [UInt8]) -> Bool {
        var end = images[number].range.lowerBound
        var earlier = number - 1
        while end > 0 {
            if earlier >= 0, images[earlier].range.upperBound == end {
                if isRead[earlier] { return true }
                end = images[earlier].range.lowerBound
                earlier -= 1
            } else if bytes[..<end].suffix(3).elementsEqual("-->".utf8),
                      let start = (0..<end).last(where: { bytes[$0..<end].starts(with: "<!--".utf8) }) {
                end = start
            } else if bytes[..<end].suffix(2).elementsEqual(">)".utf8),
                      let bracket = (0..<end).last(where: { bytes[$0..<end].starts(with: "](<".utf8) }),
                      destination(closingAt: bracket, in: bytes)?.end == end {
                end = bracket
            } else if [Ascii.asterisk, Ascii.openBracket].contains(bytes[end - 1]), end < 2 || bytes[end - 2] != Ascii.backslash {
                end -= 1
            } else {
                // The last character's bytes, four at most; what is cut off before it doesn't matter.
                guard let last = String(decoding: bytes[..<end].suffix(4), as: UTF8.self).unicodeScalars.last else { return false }
                return !last.properties.isWhitespace && ![.openPunctuation, .initialPunctuation].contains(last.properties.generalCategory)
            }
        }
        return false
    }

    /// Whether words begin right after the image `number` of `images`, or a
    /// picture with words of its author's, as `wordsEnd` finds those before it.
    /// A picture described with this one brings its own space. The punctuation
    /// that ends a sentence, a bracket, or a quotation needs none.
    private static func wordsBegin(afterImage number: Int, of images: [Image], isRead: [Bool], in bytes: [UInt8]) -> Bool {
        var start = images[number].range.upperBound
        var later = number + 1
        while start < bytes.count {
            if later < images.count, images[later].range.lowerBound == start {
                if isRead[later] { return images[later].hasAlternativeText }
                start = images[later].range.upperBound
                later += 1
            } else if bytes[start...].starts(with: "<!--".utf8),
                      let end = (start..<bytes.count).first(where: { bytes[$0...].starts(with: "-->".utf8) }) {
                start = end + 3
            } else if let link = destination(closingAt: start, in: bytes) {
                start = link.end
            } else if [Ascii.asterisk, Ascii.openBracket].contains(bytes[start]) {
                start += 1
            } else {
                let isEscaped = bytes[start] == Ascii.backslash
                guard let first = String(decoding: bytes[(start + (isEscaped ? 1 : 0))...].prefix(4), as: UTF8.self).unicodeScalars.first
                else { return false }
                return !first.properties.isWhitespace && !".,;:!?…".unicodeScalars.contains(first)
                    && ![.closePunctuation, .finalPunctuation].contains(first.properties.generalCategory)
            }
        }
        return false
    }
}
