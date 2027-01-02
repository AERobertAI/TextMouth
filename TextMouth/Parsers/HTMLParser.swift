import Foundation
import SwiftSoup

package enum HTMLParser {

    package static func parse(html: String, title: String = "Untitled") throws -> DocumentContent { // l10n: no (stored id: the placeholder title a book is saved with, question 9)
        let doc = try MarkupGuard.parse(html)

        // Try to get title from <title> tag
        let docTitle = (try? doc.title()).flatMap({ $0.isEmpty ? nil : $0 }) ?? title

        // Standalone HTML must keep literal punctuation and escaped tags as
        // text. Record DOM heading positions during plain-text extraction
        // rather than interpreting that text as intermediate Markdown. The
        // reading follows the rules the Markdown cache shares (see
        // HTMLReadingText), so a fresh and a cached reading hear the same words.
        let body = doc.body() ?? doc
        let flow = PublicationSemantics.ReadingFlow(source: html)
        try HTMLToMarkdownConverter.removeDuplicateNavigation(from: body, readingFlow: flow)
        HTMLReadingText.joinLines(in: body, flow: flow)
        var reading = HTMLReadingText(recordsHeadings: true, namingColumnsIn: flow)
        reading.appendChildren(of: body)
        let chapter = reading.chapter(title: docTitle)

        return DocumentContent(
            title: docTitle,
            author: extractMetaAuthor(doc) ?? AuthorPlaceholder.unknownAuthor,
            chapters: [chapter]
        )
    }

    /// Whether the page `html` ends inside a tag or a comment with its body
    /// still open, as only a page that breaks off does (B505). Elements left
    /// open say nothing: many whole pages leave out their last end tags.
    package static func breaksOff(_ html: String) -> Bool {
        let bytes = html.utf8
        guard let open = bytes.lastIndex(of: UInt8(ascii: "<")) else { return false }
        let tail = bytes[open...].dropFirst()
        // "3 < 4" opens no tag.
        guard let first = tail.first, Ascii.isLetter(first) || "/!?".utf8.contains(first),
              !tail.contains(UInt8(ascii: ">")) else { return false }
        return html.range(of: "</(body|html)", options: [.regularExpression, .caseInsensitive]) == nil
    }

    private static func extractMetaAuthor(_ doc: Document) -> String? {
        guard let meta = try? doc.select("meta[name=author]").first() else { return nil }
        return try? meta.attr("content")
    }
}

private extension HTMLReadingText {
    /// The reading as one chapter. Whitespace at either end is trimmed from
    /// the text and its heading coordinates together.
    func chapter(title: String) -> Chapter {
        let firstContent = text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)?.lowerBound ?? text.endIndex
        let prefixLength = text.utf16Offset(of: firstContent)
        let plainText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedHeadings = headings.map {
            Heading(level: $0.level, text: $0.text, characterOffset: max(0, $0.characterOffset - prefixLength))
        }
        return Chapter(title: title, text: plainText, headings: normalizedHeadings)
    }
}
