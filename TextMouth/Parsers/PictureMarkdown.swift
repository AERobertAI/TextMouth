import Foundation
import TextMouthBase

/// Finds the pictures in the Markdown TextMouth writes for a book, and
/// writes a book's picture descriptions into it.
///
/// `HTMLToMarkdownConverter` writes every picture of an EPUB or HTML book as
/// a Markdown image, `![alternative text](<source>)`, the alternative text
/// escaped and the source in angle brackets, and writes one with no
/// alternative text as `![](<source>)`, which reads as nothing
/// (`image(_:source:isDecoration:)`), as `DTBookToMarkdownConverter` does for a DAISY 3
/// book. So the Markdown already holds each picture's place and its source,
/// and a description needs no other anchor: it is written as the alternative
/// text of a picture that has none, followed by the marker that says where
/// the words came from (`MarkdownPictureMarker`).
///
/// The author's own alternative text is never touched: only a picture
/// whose alternative text is empty takes a description.
///
/// A picture the author calls decoration carries a mark
/// (`decorationMark`) until the book is read whole. Then each other picture
/// without a description gets a note that says so (`notingUndescribed`,
/// FR62), and no decoration mark is stored.
package enum PictureMarkdown {
    /// Preserve additional file names for Describe Pictures, a cache with
    /// a saved record and an export. Ordinary imports keep the original text.
    @TaskLocal package static var includeNames = false

    /// Office readers pass a picture's words through a string before they
    /// write markup. During export alone, take the file along even when
    /// the author gave it words. A fresh separator keeps a book's own
    /// punctuation from being mistaken for an address.
    @TaskLocal private static var exportSeparator: String?
    static var exporting: Bool { exportSeparator != nil }

    /// Read the names in memory. Nothing written to the reading cache
    /// or compared with an earlier cache needs these extra addresses.
    package static func withExportNames<T>(_ read: () throws -> T) rethrows -> T {
        try $exportSeparator.withValue(UUID().uuidString) {
            try $includeNames.withValue(true, operation: read)
        }
    }

    /// A DAISY book joins many documents into one text, losing their
    /// bases. Resolve the picture before the documents are joined.
    @TaskLocal static var daisyDocument: String?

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
        /// Whether the author calls the picture decoration, as a reader's
        /// Markdown says until the book is read whole (`decorationMark`).
        package var isDecoration = false

        /// Whether the author gave the picture alternative text.
        package var hasAlternativeText: Bool {
            alternativeText.contains { !$0.isWhitespace }
        }

        /// Only these older identifiers can need a document or a byte
        /// offset to distinguish two pictures with the same short name.
        package func needsQualification(in format: BookFormat) -> Bool {
            switch format {
            case .docx: return !destination.contains("#")
            case .doc: return destination.utf8.count <= 47 && destination.split(separator: "-").count == 16
            case .rtf, .rtfd: return Int(destination) != nil
            case .daisy: return !destination.hasPrefix("/") && !EPUBPictures.hasScheme(destination)
            default: return false
            }
        }

        /// A different explicit address beside the same words can mean a
        /// different edition. Permit just the reader's known qualifications.
        fileprivate func canTakeAddress(from image: Image, in format: BookFormat) -> Bool {
            guard alternativeText == image.alternativeText else { return false }
            if destination.isEmpty || destination == image.destination { return true }
            guard needsQualification(in: format) else { return false }
            switch format {
            case .docx: return image.destination.hasSuffix("#" + destination)
            case .doc: return image.destination.hasPrefix("inline")
            case .rtf, .rtfd: return image.destination.hasPrefix("pict")
            case .daisy:
                let name = destination.prefix { $0 != "#" && $0 != "?" }.split(separator: "/").last
                guard let name, let decoded = String(name).removingPercentEncoding,
                      image.destination.hasPrefix("/"), let file = image.destination.split(separator: "/").last else { return false }
                return decoded == String(file).removingPercentEncoding
            default: return false
            }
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
    /// Find the form the converter writes, with an escaped alternative
    /// text and an address in angle brackets. An inline data URL can
    /// also stand without the brackets in a Markdown book.
    /// Code is passed over, so a line of code that spells an image
    /// names no picture: a fenced code block from its opening fence to its
    /// closing one, and a code span between its backticks.
    package static func images(in markdown: String) -> [Image] {
        findImages(in: imageBytes(markdown))
    }

    /// Give an earlier reading its file names for export. Only matching
    /// pictures in the same order can supply an address. Copy the rest,
    /// including every mark on a description, from the saved reading.
    package static func restoringAddresses(in saved: String, from named: String, format: BookFormat) -> String? {
        let earlier = images(in: saved)
        let latest = images(in: named)
        guard !earlier.isEmpty, earlier.count == latest.count else { return nil }
        var copy = ""
        var start = 0
        for (old, new) in zip(earlier, latest) {
            guard old.canTakeAddress(from: new, in: format) else { return nil }
            guard !new.destination.isEmpty, old.destination != new.destination else { continue }
            copy.append(contentsOf: original(start..<old.afterAlternativeText.lowerBound, in: saved))
            copy.append(contentsOf: original(new.afterAlternativeText, in: named))
            start = old.range.upperBound
        }
        guard start > 0 else { return saved }
        copy.append(contentsOf: original(start..<saved.utf8.count, in: saved))
        return copy
    }

    /// A reading without picture syntax can take the missing places only
    /// if all its other markup survives, including link destinations.
    /// A saved picture marker can carry a correction. Never replace it.
    package static func sameMarkup(addingPicturesTo saved: String, from named: String, format: BookFormat) -> Bool {
        guard !saved.contains(MarkdownPictureMarker.prefix) else { return false }
        let text = unweaving(named)
        let earlier = images(in: saved)
        let latest = images(in: text)
        guard latest.count > earlier.count else { return false }
        // The newly visible pictures may fall between earlier ones.
        // Require every earlier place to occur again, in reading order.
        var remaining = latest[...]
        for old in earlier {
            guard let match = remaining.firstIndex(where: { old.canTakeAddress(from: $0, in: format) }) else { return false }
            remaining = remaining.suffix(from: match + 1)
        }

        /// Compare the author's words where an image went. A standalone
        /// picture paragraph can leave a blank line or an extra space.
        func apartFromPictures(_ text: String, _ pictures: [Image]) -> String {
            var markup = ""
            var start = 0
            for picture in pictures {
                markup.append(contentsOf: original(start..<picture.range.lowerBound, in: text))
                markup += picture.alternativeText
                start = picture.range.upperBound
            }
            markup.append(contentsOf: original(start..<text.utf8.count, in: text))
            return HTMLReadingText.collapsingWhitespace(markup).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let old = apartFromPictures(saved, earlier)
        let new = apartFromPictures(text, latest)
        // Text saved before the literal writer lacks its punctuation escapes.
        return old == new || MarkdownLiteral.escaped(old) == new
    }

    /// Skip copying a chapter when no image can start in it. The full
    /// walk still decides whether an opener is escaped or in code.
    private static func imageBytes(_ markdown: String) -> [UInt8] {
        markdown.containsUTF8Byte(Ascii.exclamation, followedBy: Ascii.openBracket) ? Array(markdown.utf8) : []
    }

    /// Walk the same bytes used to inspect markers and write captions.
    /// A data URL can occupy nearly the whole book. Skip copying it
    /// when the caller already knows the picture by its position.
    private static func findImages(in bytes: [UInt8], withDestinations: Bool = true) -> [Image] {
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
                if let image = image(at: index, in: bytes, withDestination: withDestinations) {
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

    /// Refuse an unbounded number of references before allocating an
    /// image, a key and a digest for each. Count even a malformed opener.
    package static func checkForDescriptions(_ text: String) throws {
        var budget = Budget()
        try budget.add(text)
    }

    /// Charge every occurrence before building the lines. A tiny book
    /// can repeat one long description thousands of times. Even a byte
    /// order mark expands by less than three times when escaped.
    struct Budget {
        private var size: Int64 = 0
        private var pictures = 0

        /// The whole book, including other chapters, shares one limit.
        mutating func add(_ text: String) throws {
            size += Int64(text.utf8.count)
            try DocumentByteLimit.check(byteCount: size)
            var previous = UInt8(0)
            for byte in text.utf8 {
                if previous == Ascii.exclamation, byte == Ascii.openBracket {
                    pictures += 1
                    guard pictures <= PictureDescriptionRecord.maximumPictures else { throw CocoaError(.fileReadCorruptFile) }
                }
                previous = byte
            }
        }

        /// Include the marker, surrounding spaces and escaped wording.
        mutating func add(_ caption: PictureDescription) throws {
            size += 80 + 3 * Int64(caption.mark.utf8.count + caption.text.utf8.count)
            try DocumentByteLimit.check(byteCount: size)
        }
    }

    /// The references a run may visit, in their original order. A note or
    /// an earlier machine description in content.md is not author text.
    /// Keep the marker check here, beside the same check for Book Settings.
    package static func candidates(in markdown: String) -> [(order: Int, destination: String, markedDigest: String?)] {
        let bytes = imageBytes(markdown)
        let images = findImages(in: bytes)
        guard !images.isEmpty else { return [] }
        var result: [(Int, String, String?)] = []
        for (group, mark) in describableGroups(images, in: bytes) {
            let digest = mark?.source == .machine ? mark?.digest : nil
            for index in group { result.append((index, images[index].destination, digest)) }
        }
        return result
    }

    /// A listener who replaces a note describes every picture it still
    /// covers. Stop at the first intervening words, page or other marker.
    /// Use these same groups to list the pictures and to split a note.
    private static func describableGroups(_ images: [Image], in bytes: [UInt8]) -> [(Range<Int>, MarkdownPictureMarker?)] {
        var groups: [(Range<Int>, MarkdownPictureMarker?)] = []
        var next = 0
        while next < images.count {
            let first = next, image = images[first]
            next += 1
            var end = image.range.upperBound
            let mark = marker(at: end, in: bytes)
            if let mark {
                end += mark.markdown.utf8.count
                while next < images.count, next - first < mark.undescribedCount {
                    let member = images[next]
                    guard !member.hasAlternativeText,
                          !bytes[member.range.upperBound...].starts(with: MarkdownPictureMarker.prefix.utf8),
                          readsAsNothing(bytes, in: end..<member.range.lowerBound) else { break }
                    end = member.range.upperBound
                    next += 1
                }
                if mark.readSource(ofText: unescaped(Array(image.alternativeText.utf8)[...])) == .edited { continue }
            } else if image.hasAlternativeText || bytes[end...].starts(with: MarkdownPictureMarker.prefix.utf8) {
                // Keep the author's words and even a damaged marker intact.
                continue
            }
            groups.append((first..<next, mark))
        }
        return groups
    }

    /// A reference inserted just under a page marker, either silent or
    /// followed by a note or caption. Refuse any other words on the line.
    static func isPagePicture(_ line: Substring) -> Bool {
        guard line.hasPrefix("!["), line.contains("](<#page-") else { return false }
        let bytes = Array(line.utf8)
        guard let image = image(at: 0, in: bytes), image.destination.hasPrefix("#page-") else { return false }
        let end = image.range.upperBound
        if !image.hasAlternativeText { return end == bytes.count }
        guard let mark = marker(at: end, in: bytes) else { return false }
        return end + mark.markdown.utf8.count == bytes.count
    }

    /// The image whose `!` is at `start`, or nil when what follows is not
    /// an image as the converter writes one.
    private static func image(at start: Int, in bytes: [UInt8], withDestination: Bool = true) -> Image? {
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
        guard let source = destination(closingAt: index, in: bytes) ?? inlineData(closingAt: index, in: bytes) else { return nil }
        return Image(
            range: start..<source.end,
            alternativeText: String(decoding: bytes[textStart..<index], as: UTF8.self),
            destination: withDestination ? unescaped(bytes[source.address]) : "",
            isDecoration: source.isMarked
        )
    }

    /// A Markdown author can write ![](data:...) directly. Accept a
    /// single URL only. Spaces, nested parentheses and a title need the
    /// converter's unambiguous form or percent escapes.
    private static func inlineData(
        closingAt index: Int, in bytes: [UInt8]
    ) -> (address: Range<Int>, end: Int, isMarked: Bool)? {
        let start = index + 2
        guard start + 5 < bytes.count, bytes[index] == Ascii.closeBracket, bytes[index + 1] == Ascii.openParenthesis,
              InlinePictures.isInline(String(decoding: bytes[start..<(start + 5)], as: UTF8.self)) else { return nil }
        var end = start + 5
        while end < bytes.count, bytes[end] != Ascii.closeParenthesis {
            guard bytes[end] > Ascii.space, bytes[end] != Ascii.openParenthesis else { return nil }
            end += 1
        }
        guard end < bytes.count else { return nil }
        return (start..<end, end + 1, false)
    }

    /// Where the image or link whose closing bracket would be at `index`
    /// leads, as the converter writes it: `](<`, an address with no line
    /// break, and `>)`, with the mark of decoration before the parenthesis or
    /// without it. The address, still escaped, the offset after the
    /// parenthesis, and whether the mark is there; nil when anything else
    /// stands there.
    private static func destination(
        closingAt index: Int, in bytes: [UInt8]
    ) -> (address: Range<Int>, end: Int, isMarked: Bool)? {
        guard index + 2 < bytes.count, bytes[index] == Ascii.closeBracket,
              bytes[index + 1] == Ascii.openParenthesis, bytes[index + 2] == Ascii.lessThan else { return nil }
        // The address runs to the first `>` that is not escaped.
        let start = index + 3
        var end = start
        while end < bytes.count, bytes[end] != Ascii.greaterThan {
            if bytes[end] == Ascii.lineFeed || bytes[end] == Ascii.lessThan { return nil }
            end += bytes[end] == Ascii.backslash ? 2 : 1
        }
        guard end < bytes.count else { return nil }
        let isMarked = bytes[(end + 1)...].starts(with: decorationMark.utf8)
        let closing = end + 1 + (isMarked ? decorationMark.utf8.count : 0)
        guard closing < bytes.count, bytes[closing] == Ascii.closeParenthesis else { return nil }
        return (start..<end, closing + 1, isMarked)
    }

    /// A source or an alternative text as the book wrote it: the converter's
    /// backslash before a character removed (`MarkdownLiteral`).
    private static func unescaped(_ escaped: ArraySlice<UInt8>) -> String {
        guard escaped.contains(Ascii.backslash) else { return String(decoding: escaped, as: UTF8.self) }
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
    static func endOfFencedBlock(startingAtLine lineStart: Int, in bytes: [UInt8]) -> Int? {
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
    static func endOfLine(from index: Int, in bytes: [UInt8]) -> Int {
        var end = index
        while end < bytes.count, bytes[end] != Ascii.lineFeed { end += 1 }
        return min(bytes.count, end + 1)
    }

    /// Where the code span whose opening backticks begin at `start` ends:
    /// the offset after its closing run of as many backticks, or, when no
    /// such run follows, the offset after the opening run, which is then
    /// literal backticks.
    static func endOfCodeSpan(openingAt start: Int, in bytes: [UInt8]) -> Int {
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
        static let hyphen = UInt8(ascii: "-")
        static let pipe = UInt8(ascii: "|")
        static let tab = UInt8(ascii: "\t")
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

    /// `markdown`, the words of a heading, without the pictures in it that have
    /// no description, and those pictures. A heading's label holds words alone,
    /// so such a picture, whose place a note may say, stands after the heading.
    package static func partingUndescribed(fromHeading markdown: String) -> (label: String, pictures: [String]) {
        let pictures = undescribed(in: markdown)
        guard !pictures.isEmpty else { return (markdown, []) }
        let bytes = Array(markdown.utf8)
        var label: [UInt8] = [], copiedUpTo = 0
        for picture in pictures {
            label += bytes[copiedUpTo..<picture.range.lowerBound]
            copiedUpTo = picture.range.upperBound
        }
        label += bytes[copiedUpTo...]
        return (String(decoding: label, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), pictures.map(\.markdown))
    }

    // MARK: Word and Rich Text Pictures

    /// Whether FU118 could change this stored book. A note's punctuation
    /// has Markdown escapes here. Words outside a picture never count.
    @Sendable package static func hasLocalizedOfficeNote(in markdown: String) -> Bool {
        guard markdown.contains("![") else { return false }
        return images(in: markdown).contains { image in
            let words = unescaped(Array(image.alternativeText.utf8)[...])
            return SlideBookWriter.localizedNoteStart(in: words) != nil
        }
    }

    /// What a picture in an office document (Word, rich text, OpenDocument text,
    /// or a slide deck) is read as: its description, or else its title. What
    /// Office writes there by itself is left out: its note on a description a
    /// machine wrote, the labels "Title:" and "Description:", and the name of
    /// the picture's file.
    ///
    /// Without either, a picture is `unsaid`: `file` names what it shows, as
    /// the document does, or is empty when nothing tells. A shape that shows no
    /// picture, or one the author calls decoration, has a nil `file`, and is
    /// silent: its words are empty.
    package static func words(description: String?, title: String? = nil, picture file: String? = nil) -> String {
        // The slide writer tidies descriptions a second time. The file
        // at the end must never turn a caption into a bare file name.
        if let exportSeparator, let description, description.contains(exportSeparator) { return description }
        let parts = unlabelled(SlideBookWriter.tidied(description ?? ""))
        for candidate in [parts.description, parts.title, SlideBookWriter.tidied(title ?? "")] {
            let words = SlideBookWriter.withoutMachineNote(candidate)
            if !words.isEmpty, !isPictureFileName(words) {
                guard let exportSeparator, let file, !file.isEmpty else { return words }
                return words + exportSeparator + file
            }
        }
        return file.map(unsaid(_:)) ?? ""
    }

    /// What stands for the words of a picture that has none (FR62), from the
    /// reader that finds it to `image` or `element`, which write the picture
    /// without a description: a mark no text holds, a digit, by which a page
    /// with nothing else counts as one with words (FU117), and `file`.
    private static func unsaid(_ file: String) -> String {
        String(unsaidMark) + "0" + file
    }

    /// The mark `unsaid` begins with: a character that is never one of a text.
    private static let unsaidMark = Unicode.Scalar(0xFDD1 as UInt32) ?? "\u{FFFD}"

    /// Whether `words` stand for a picture without a description, and are no
    /// words to be kept apart from others.
    package static func isUnsaid(_ words: String) -> Bool {
        words.unicodeScalars.first == unsaidMark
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
    /// to 2013 wrote as the description of each picture put in from a file, as
    /// some programs do that make web pages and EPUBs (FU116).
    ///
    /// One word is, and so is a path. Several words may be the author's own
    /// ("The button that saves chart.png"), and are kept unless they name the
    /// very file that the picture is, at `source`. An office document, which
    /// has no `source`, names its files anew: there Word wrote the name, unless
    /// `words` hold what no file's name can.
    package static func isPictureFileName(_ words: String, at source: String? = nil) -> Bool {
        guard let dot = words.lastIndex(of: "."), dot > words.startIndex,
              isPictureFileExtension(String(words[words.index(after: dot)...])) else { return false }
        // Chinese, Japanese and Thai write a sentence without a space.
        let isOneWord = !words.unicodeScalars.contains { $0.properties.isWhitespace || WordScript.script(ofLetter: $0) != nil }
        let folder = words.firstIndex { $0 == "/" || $0 == "\\" }.map { words[..<$0] }
        if isOneWord || folder.map({ !$0.contains(where: \.isWhitespace) }) == true { return true }
        guard let source else { return !words.contains { ":*?\"<>|".contains($0) } && !words[..<dot].hasSuffix(" ") }
        return comparableFileName(words) == comparableFileName(source)
    }

    /// The name of the file at `address`, or a file's name as somebody wrote
    /// it, for a comparison: without its folder and what a web address has
    /// after it, in small letters, and with one space for whatever a program
    /// that puts files on the web writes between its words.
    private static func comparableFileName(_ address: String) -> [Substring] {
        let path = address.prefix { $0 != "?" && $0 != "#" }
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        return (name.removingPercentEncoding ?? name).lowercased().split { " -_+".contains($0) }
    }

    /// Whether `ext`, a file name's extension in any letter case, names a
    /// picture file.
    package static func isPictureFileExtension(_ ext: String) -> Bool {
        pictureFileExtensions.contains(ext.lowercased())
    }

    /// The extensions of picture files, in a document or on the web.
    private static let pictureFileExtensions: Set<String> = [
        "apng", "avif", "bmp", "cgm", "dib", "emf", "emz", "eps", "gif", "heic", "heif", "ico", "jfif", "jp2", "jpe", "jpeg", "jpg",
        "jxl", "pcx", "pct", "pict", "png", "svg", "svgz", "tga", "tif", "tiff", "webp", "wmf", "wmz", "wpg",
    ]

    /// `words`, what the shapes of a drawing are read as, in order, without
    /// the empty ones and without one that only repeats the one before it (a
    /// group and its only picture, say). A drawing with any description is a
    /// described one, whichever of its pictures has none.
    package static func unrepeated(_ words: [String]) -> [String] {
        let isDescribed = words.contains { !$0.isEmpty && !isUnsaid($0) }
        return words.reduce(into: []) { said, words in
            if !words.isEmpty && said.last != words && !(isDescribed && isUnsaid(words)) { said.append(words) }
        }
    }

    /// The HTML element of a picture read as `words`, for a reader that writes
    /// HTML: the shared converter makes of it what it makes of a web page's
    /// picture (`image(_:source:isDecoration:)`), so the Pictures setting applies.
    package static func element(_ words: String) -> String {
        let (alt, file) = parts(of: words)
        let caption = alt.isEmpty ? "" : " alt=\"\(XMLEscaping.markup(alt))\"" // l10n: no (generated markup)
        let source = file.map { " src=\"\(XMLEscaping.markup($0))\"" } ?? "" // l10n: no (generated markup)
        return "<img\(caption)\(source)>" // l10n: no (generated markup)
    }

    /// The picture that an office document's reader writes as Markdown, read
    /// as `words`.
    package static func image(of words: String) -> String {
        let (alt, file) = parts(of: words)
        return image(alt, source: file ?? "")
    }

    /// A Word relationship belongs to its own document or notes part.
    /// The ordinary text still carries just the ID, as older texts do.
    static func image(of words: String, inWordPart part: String) -> String {
        let (alt, file) = parts(of: words)
        return image(alt, source: file.map { includeNames ? part + "#" + $0 : $0 } ?? "")
    }

    /// Separate a reader's internal picture name before escaping the
    /// description and the destination independently for Markdown or HTML.
    private static func parts(of words: String) -> (String, String?) {
        if isUnsaid(words) { return ("", String(String.UnicodeScalarView(words.unicodeScalars.dropFirst(2)))) }
        if let exportSeparator, let divider = words.range(of: exportSeparator) {
            return (String(words[..<divider.lowerBound]), String(words[divider.upperBound...]))
        }
        return (words, nil)
    }

    // MARK: Writing

    /// What a reader writes after the address of a picture its author calls
    /// decoration, until the book is read whole (`notingUndescribed`): a
    /// Markdown title, which reads as nothing.
    private static let decorationMark = " \"decoration\"" // l10n: no (markup that is never stored or read)

    /// The picture at `source` as a book's converter writes it,
    /// `![alternative text](<source>)`. The alternative text, one line of
    /// plain text, is escaped; empty, it reads as nothing until the book is
    /// read whole, and always for a picture that `isDecoration`.
    package static func image(_ alternativeText: String, source: String, isDecoration: Bool = false) -> String {
        var address = source
        if includeNames, let file = daisyDocument, alternativeText.isEmpty || exporting, !EPUBPictures.hasScheme(source) {
            // The leading slash identifies a path from the package
            // root. Escape a literal percent or hash exactly once.
            let path = try? DAISYPackageInventory.packagePath(of: source, in: file)
            address = "/" + (path?.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")
        }
        return "![" + MarkdownLiteral.escaped(alternativeText) + "](" + MarkdownLiteral.destination(address)
            + (isDecoration ? decorationMark : "") + ")"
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
        _ markdown: String, description: (_ destination: String) throws -> PictureDescription?
    ) rethrows -> String {
        let bytes = imageBytes(markdown)
        let images = findImages(in: bytes)
        let lines = try images.map { $0.hasAlternativeText ? nil : try description($0.destination).flatMap(line(of:)) }
        guard lines.contains(where: { $0 != nil }) else { return markdown }
        return writing(lines, at: images, in: markdown, bytes: bytes)
    }

    /// Describe only references that survived Edit Text. The caller
    /// verifies the saved text's digest before these numbers can be used.
    /// Work in UTF-8 offsets, leaving chapter markers, spacing, escapes,
    /// code and every other byte outside the replacements alone.
    package static func weavingIntoEdit(
        _ markdown: String, references: [Int: String], record: PictureDescriptionRecord, words: ((Int) -> String)? = nil
    ) throws -> String {
        guard !references.isEmpty else { return markdown }
        var budget = Budget()
        try budget.add(markdown)
        let bytes = Array(markdown.utf8)
        let images = findImages(in: bytes, withDestinations: false)
        let descriptions = record.descriptionsByDigest
        var lines = [(words: String, marker: String)?](repeating: nil, count: images.count)
        for (group, mark) in describableGroups(images, in: bytes) {
            for number in group {
                guard let digest = references[number], let description = descriptions[digest],
                      let line = line(of: description) else { continue }
                if let mark, mark.source == .machine {
                    // Leave a changed source alone. When the caption is
                    // already there, preserve the listener's exact bytes.
                    guard digest.hasPrefix(mark.digest), mark.markdown != line.marker else { continue }
                }
                try budget.add(description)
                lines[number] = line
            }
            // Keep a note on each remaining run of unresolved pictures.
            guard let words, group.count > 1, lines[group].contains(where: { $0 != nil }) else { continue }
            var index = group.lowerBound
            while index < group.upperBound {
                guard lines[index] == nil else { index += 1; continue }
                let start = index
                repeat { index += 1 } while index < group.upperBound && lines[index] == nil
                lines[start] = note(for: index - start, words: words)
            }
        }
        guard lines.contains(where: { $0 != nil }) else { return markdown }
        return writing(lines, at: images, in: markdown, bytes: bytes, replacingMarkers: true)
    }

    /// `markdown`, a whole book as its reader wrote it, with a note at each
    /// picture its author gave no description: `words`, which says that there
    /// is one, or how many, and the marker that says it is no description
    /// (`MarkdownPictureMarker.undescribed(count:text:)`).
    ///
    /// These stay silent:
    /// - a picture the author calls decoration;
    /// - an ornament: a picture file the book shows `ornamentCount` times or
    ///   more, between scenes or at each chapter's head;
    /// - a picture right after an undescribed one, with nothing to read and no
    ///   page or chapter between them, which the first one's note counts.
    ///
    /// Without `words`, no note is written, and only the marks of decoration
    /// go. `wroteAny` is whether there is a note.
    package static func notingUndescribed(
        _ markdown: String, words: ((_ count: Int) -> String)?
    ) -> (markdown: String, wroteAny: Bool) {
        let noted = notingUndescribed(in: [markdown], words: words) { _, source in source }
        return (noted.texts.joined(), noted.wroteAny)
    }

    /// `notingUndescribed(_:words:)` for a book in several `texts`. `file`
    /// tells which file the picture at `source` of the text numbered `text`
    /// is: an address may lead from each text's folder to another file, and by
    /// several addresses to one.
    package static func notingUndescribed(
        in texts: [String], words: ((_ count: Int) -> String)?, file: (_ text: Int, _ source: String) -> String
    ) -> (texts: [String], wroteAny: Bool) {
        let images = texts.map(images(in:))
        let files = images.enumerated().map { text, images in
            images.map { $0.destination.isEmpty ? "" : file(text, $0.destination) }
        }
        let uses = files.joined().reduce(into: [:]) { $0[$1, default: 0] += 1 }
        let ornaments = Set(uses.filter { !$0.key.isEmpty && $0.value >= ornamentCount }.keys)
        let noted = texts.indices.map { text in
            notingUndescribed(texts[text], images: images[text], words: words) { ornaments.contains(files[text][$0]) }
        }
        return (noted.map(\.markdown), noted.contains(where: \.wroteAny))
    }

    /// `notingUndescribed(_:words:)` for a text with `images`, of which
    /// `isOrnament` tells by its number whether one is an ornament.
    private static func notingUndescribed(
        _ markdown: String, images: [Image], words: ((_ count: Int) -> String)?, isOrnament: (Int) -> Bool
    ) -> (markdown: String, wroteAny: Bool) {
        guard images.contains(where: { !$0.hasAlternativeText || $0.isDecoration }) else { return (markdown, false) }
        let bytes = Array(markdown.utf8)
        /// How many pictures the note at each picture stands for.
        var counts = [Int](repeating: 0, count: images.count)
        /// The picture whose note stands for the ones that follow it.
        var first: Int?
        var end = 0
        for (number, image) in images.enumerated() {
            if !readsAsNothing(bytes, in: end..<image.range.lowerBound) { first = nil }
            end = image.range.upperBound
            guard !image.hasAlternativeText else {
                first = nil
                continue
            }
            if image.isDecoration || isOrnament(number) { continue }
            let noted = first ?? number
            counts[noted] += 1
            first = noted
        }
        let lines = counts.map { count -> (words: String, marker: String)? in
            guard count > 0, let words else { return nil }
            return note(for: count, words: words)
        }
        return (writing(lines, at: images, in: markdown, bytes: bytes, isWholeBook: true), lines.contains { $0 != nil })
    }

    /// A new group and what remains of an old group use the same marker.
    private static func note(for count: Int, words: (Int) -> String) -> (words: String, marker: String) {
        let text = PictureEvidence.collapsingWhitespace(words(count))
        return (text, MarkdownPictureMarker.undescribed(count: count, text: text).markdown)
    }

    /// Whether `markdown`, a book's stored text, has a picture that a text
    /// from before these notes leaves without one: a picture without words,
    /// which may be decoration, or with its file's name for a description
    /// (FU116).
    package static func mayLackNotes(_ markdown: String) -> Bool {
        images(in: markdown).contains { image in
            !image.hasAlternativeText || isPictureFileName(
                unescaped(Array(image.alternativeText.utf8)[...]).trimmingCharacters(in: .whitespacesAndNewlines), at: image.destination
            )
        }
    }

    /// What a book's stored text tells of its pictures.
    package struct Count: Equatable, Sendable {
        /// The pictures with a description, and those a note stands for.
        package var all = 0
        /// How many of them have no description.
        package var undescribed = 0
        /// Whether a note stands at any picture.
        package var hasNotes = false
        /// Whether any picture is silent: decoration, an ornament, or one that
        /// a neighbour's note counts.
        package var hasSilent = false
    }

    /// The pictures of `markdown`, a book's stored text. A computer's words
    /// for a picture whose digest is in `wordless` only say that it found
    /// nothing to describe.
    package static func count(in markdown: String, wordless: Set<String>) -> Count {
        let bytes = imageBytes(markdown)
        // A marker has the first digits of the digest.
        let wordless = Set(wordless.map { String($0.prefix(MarkdownPictureMarker.digestLength)) })
        return findImages(in: bytes, withDestinations: false).reduce(into: Count()) { count, image in
            guard image.hasAlternativeText else {
                count.hasSilent = true
                return
            }
            let marker = marker(at: image.range.upperBound, in: bytes)
            // An edited marker cannot count more images than can fit in
            // this text. Otherwise a few large forged counts could overflow.
            let number = min(bytes.count, max(1, marker?.undescribedCount ?? 1))
            count.all += number
            // Words the user wrote over a note describe what it stood for.
            switch marker?.readSource(ofText: unescaped(Array(image.alternativeText.utf8)[...])) {
            case .undescribed:
                count.hasNotes = true
                count.undescribed += number
            case .machine where marker.map { wordless.contains($0.digest) } == true:
                count.undescribed += 1
            default:
                break
            }
        }
    }

    /// The picture marker that begins at `index` of `bytes`, right after a
    /// picture; nil when none does.
    private static func marker(at index: Int, in bytes: [UInt8]) -> MarkdownPictureMarker? {
        let end = Array("-->".utf8)
        guard index < bytes.count, bytes[index] == Ascii.lessThan,
              let last = bytes[index...].prefix(80).firstRange(of: end)?.upperBound else { return nil }
        return MarkdownPictureMarker.decode(String(decoding: bytes[index..<last], as: UTF8.self))
    }

    /// How many times a book shows the same picture file before that picture
    /// is an ornament, whose place no note says.
    package static let ornamentCount = 3

    /// Whether `range` of `bytes`, what stands beside a picture, reads as
    /// nothing and begins no page or chapter: white space, no-break spaces
    /// too, the marks of emphasis, of a list, of a quotation, and of a table,
    /// and the links that hold the pictures.
    private static func readsAsNothing(_ bytes: [UInt8], in range: Range<Int>) -> Bool {
        let silent: Set<UInt8> = [
            Ascii.space, Ascii.tab, Ascii.lineFeed, 0xC2, 0xA0,
            Ascii.asterisk, Ascii.hyphen, Ascii.greaterThan, Ascii.openBracket, Ascii.pipe,
        ]
        var index = range.lowerBound
        while index < range.upperBound {
            if let link = destination(closingAt: index, in: bytes) {
                index = link.end
            } else if silent.contains(bytes[index]) {
                index += 1
            } else {
                return false
            }
        }
        return true
    }

    /// Whether `markdown`, a paragraph, holds pictures and nothing else that is
    /// read. The mark of a page that begins at one isn't read.
    package static func isPicturesAlone(_ markdown: String) -> Bool {
        let markdown = markdown.replacingOccurrences(of: "<!--.*?-->", with: "", options: .regularExpression)
        let bytes = Array(markdown.utf8)
        let images = findImages(in: bytes, withDestinations: false)
        let starts = [0] + images.map(\.range.upperBound), ends = images.map(\.range.lowerBound) + [bytes.count]
        return !images.isEmpty && zip(starts, ends).allSatisfy { readsAsNothing(bytes, in: $0..<$1) }
    }

    /// Copy a run straight into the output without an intermediate byte
    /// array. Image boundaries fall beside ASCII syntax, so they are
    /// scalar boundaries even beside a combining mark or within CR LF.
    private static func original(_ range: Range<Int>, in markdown: String) -> Substring {
        let start = markdown.utf8.index(markdown.startIndex, offsetBy: range.lowerBound)
        let end = markdown.utf8.index(start, offsetBy: range.count)
        return Substring(markdown.unicodeScalars[start..<end])
    }

    /// `markdown` with each of `lines` written at the picture of `images` it
    /// belongs to, as its alternative text and then its marker, with a space
    /// between the words and what stands beside them. When it `isWholeBook`,
    /// no picture keeps the mark of decoration; otherwise only one that gets
    /// words loses it.
    private static func writing(
        _ lines: [(words: String, marker: String)?], at images: [Image], in markdown: String, bytes: [UInt8],
        isWholeBook: Bool = false, replacingMarkers: Bool = false
    ) -> String {
        let isRead = zip(images, lines).map { $0.hasAlternativeText || $1 != nil }
        var woven = ""
        // Include escaping and both possible spaces, as in Budget. A
        // single extra byte must not double a book-sized allocation.
        woven.reserveCapacity(lines.reduce(bytes.count) { size, line in
            guard let line else { return size }
            return size + 3 * line.words.utf8.count + line.marker.utf8.count + 2
        })
        var copiedUpTo = 0
        for (number, image) in images.enumerated() {
            guard lines[number] != nil || (isWholeBook && image.isDecoration) else { continue }
            var words = image.alternativeText
            if let line = lines[number] {
                let before = wordsEnd(beforeImage: number, of: images, isRead: isRead, in: bytes) ? " " : ""
                let after = wordsBegin(afterImage: number, of: images, isRead: isRead, in: bytes) ? " " : ""
                words = before + MarkdownLiteral.escaped(line.words) + after
            }
            woven.append(contentsOf: original(copiedUpTo..<image.range.lowerBound, in: markdown))
            woven += "![" + words
            // The source is kept as the book's converter wrote it.
            let marked = image.isDecoration ? decorationMark.utf8.count + 1 : 0
            woven.append(contentsOf: original(image.afterAlternativeText.dropLast(marked), in: markdown))
            if marked > 0 { woven += ")" }
            woven += lines[number]?.marker ?? ""
            copiedUpTo = image.range.upperBound
            if replacingMarkers, let mark = marker(at: copiedUpTo, in: bytes) {
                copiedUpTo += mark.markdown.utf8.count
            }
        }
        woven.append(contentsOf: original(copiedUpTo..<bytes.count, in: markdown))
        return woven
    }

    /// `markdown` as it was before `weaving` wrote into it: each picture that a
    /// marker of ours follows, without its description and the marker.
    package static func unweaving(_ markdown: String) -> String {
        let bytes = imageBytes(markdown)
        var plain = ""
        var copiedUpTo = 0
        // A damaged marker that never closes ends at a later picture's ">", and that picture is then part of it.
        for image in findImages(in: bytes, withDestinations: false) where image.range.lowerBound >= copiedUpTo {
            let after = bytes[image.range.upperBound...]
            // A marker holds no ">" but its last byte.
            guard after.starts(with: MarkdownPictureMarker.prefix.utf8), let end = after.firstIndex(of: UInt8(ascii: ">")) else { continue }
            if copiedUpTo == 0 { plain.reserveCapacity(bytes.count) }
            plain.append(contentsOf: original(copiedUpTo..<image.range.lowerBound, in: markdown))
            plain += "!["
            plain.append(contentsOf: original(image.afterAlternativeText, in: markdown))
            copiedUpTo = end + 1
        }
        guard copiedUpTo > 0 else { return markdown }
        plain.append(contentsOf: original(copiedUpTo..<bytes.count, in: markdown))
        return plain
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
