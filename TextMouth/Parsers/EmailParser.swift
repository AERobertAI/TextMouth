import Foundation
import SwiftSoup
import TextMouthBase

/// One navigable heading per message (FMT45). The cache and the direct
/// reader use the same literal Markdown, including for HTML-only mail.
package enum EmailParser {
    /// A mailbox keeps the file's title. An individual message can supply
    /// its own title and author without reading a large attachment.
    package static func metadata(url: URL) throws -> (title: String, author: String)? {
        guard url.pathExtension.lowercased() == "eml" else { return nil }
        try ImportCancellation.throwIfCancelled()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let header = try EmailPart(file.read(upToCount: EmailPart.headerLimit + 1) ?? Data())
        return (header.header("subject"), header.header("from"))
    }

    /// What the listener hears when opening without a cache.
    package static func parse(url: URL) throws -> DocumentContent {
        let source = try markdown(url: url)
        let names = try metadata(url: url)
        let title = names?.title.nilIfEmpty ?? url.deletingPathExtension().lastPathComponent
        let chapter = try MarkdownDocParser.parseChapter(markdown: source, title: title)
        return DocumentContent(title: title, author: names?.author.nilIfEmpty ?? AuthorPlaceholder.unknownAuthor, chapters: [chapter])
    }

    /// The input limit is per message. The output limit applies to all
    /// messages together so a mailbox of tiny messages is bounded too.
    package static func markdown(url: URL) throws -> String {
        var book = Writer()
        try EmailMailbox.read(url) { bytes in
            try book.message(EmailPart(bytes), depth: 0)
        }
        guard !book.output.isEmpty else { throw FileImportError.noTextToRead }
        return book.output
    }

    /// The only accumulator across messages. Limit small parts too, since
    /// each one can ask the HTML reader to build a tree.
    private struct Writer {
        var output = ""
        var remainingParts = 100_000
        // Many tiny lines cost far more as paragraph nodes than as bytes.
        var remainingBlocks = 500_000
        // An encoded message inside another can keep every decoded buffer
        // alive until recursion unwinds. Limit those copies per message.
        var decodedEnclosures: Int64 = 0

        /// Never let a subject or a line of body text supply a second
        /// Markdown heading, a page marker, an image or an active link.
        mutating func append(_ line: String, heading: Bool = false) throws {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            guard remainingBlocks > 0 else { throw MarkupRefusal.tooMuchMarkup }
            remainingBlocks -= 1
            let literal = MarkdownLiteral.escaped(trimmed)
            let prefix = heading ? "# " : ""
            try DocumentByteLimit.check(byteCount: Int64(output.utf8.count + prefix.utf8.count + literal.utf8.count + 2))
            output += prefix
            output += literal
            output += "\n\n"
        }

        /// The envelope in an mbox is a separator only. Read header fields
        /// from the message itself, in the order used by the heading list.
        mutating func message(_ part: EmailPart, depth: Int) throws {
            guard part.hasHeaders else { throw EmailDamage.malformed }
            if depth == 0 { decodedEnclosures = 0 }
            var heading = [part.header("subject").nilIfEmpty ?? EmailWording.noSubject]
            let sender = part.header("from")
            let date = part.header("date")
            if !sender.isEmpty { heading.append(EmailWording.from(sender)) }
            if !date.isEmpty { heading.append(EmailWording.date(date)) }
            try append(heading.joined(separator: ", "), heading: true)
            try read(part, depth: depth)
        }

        /// An attached message has a heading of its own. Other attachments
        /// are only named, even if they contain readable text.
        mutating func read(_ part: EmailPart, depth: Int) throws {
            try ImportCancellation.throwIfCancelled()
            guard depth < 12, remainingParts > 0 else { throw EmailDamage.malformed }
            remainingParts -= 1
            let kind = part.type.token
            let embedded = kind == "message/rfc822" || kind == "message/global"
            let name = part.filename
            if let name { try append(EmailWording.attachment(name)) }
            if embedded {
                let enclosed = try part.decodedBody()
                if part.hasTransferEncoding {
                    decodedEnclosures += Int64(enclosed.count)
                    try DocumentByteLimit.check(byteCount: decodedEnclosures)
                }
                try message(EmailPart(enclosed), depth: depth + 1)
            } else if part.disposition.token == "attachment" || name != nil {
                return
            } else if kind.hasPrefix("multipart/") {
                let children = try part.children()
                if kind == "multipart/alternative" {
                    try alternative(children, depth: depth + 1)
                } else {
                    let defaultType = kind == "multipart/digest" ? "message/rfc822" : "text/plain"
                    for bytes in children {
                        try read(EmailPart(bytes, defaultType: defaultType), depth: depth + 1)
                    }
                }
            } else if kind == "text/plain" || kind == "text/html" {
                try body(part)
            }
        }

        /// Prefer plain text regardless of order. A multipart/related
        /// alternative often holds the HTML and its inline pictures.
        mutating func alternative(_ children: [Data], depth: Int) throws {
            let start = output.utf8.count
            var fallback: Data?
            for bytes in children {
                try ImportCancellation.throwIfCancelled()
                let child = try EmailPart(bytes)
                guard child.disposition.token != "attachment", child.filename == nil else { continue }
                if child.type.token == "text/plain" {
                    try read(child, depth: depth)
                    if output.utf8.count > start { return }
                } else if child.type.token == "text/html" || child.type.token.hasPrefix("multipart/") {
                    fallback = bytes
                }
            }
            if let fallback { try read(EmailPart(fallback), depth: depth) }
        }

        /// HTMLReadingText visits only the local tree. No web view, network
        /// request, or retained picture address is involved. A heading inside
        /// the message contributes its words without a navigation stop.
        mutating func body(_ part: EmailPart) throws {
            let data = try part.decodedBody()
            let html = part.type.token == "text/html"
            let charset = part.type.parameter("charset") ?? (html ? TextFileDecoder.declaredEncodingLabel(in: data) : nil)
            var text = EmailPart.text(data, charset: charset)
            if html {
                let document = try MarkupGuard.parse(text)
                var reading = HTMLReadingText()
                reading.appendChildren(of: document.body() ?? document)
                text = reading.text
            }
            text = TextFileDecoder.normalizingLineEndings(text)
            let flowed = !html && part.type.parameter("format")?.lowercased() == "flowed"
            var paragraph = EmailParagraph(deleteSpace: part.type.parameter("delsp")?.lowercased() == "yes")
            var start = text.startIndex
            var count = 0
            while start < text.endIndex {
                if count.isMultiple(of: 1024) { try ImportCancellation.throwIfCancelled() }
                let end = text[start...].firstIndex(of: "\n") ?? text.endIndex
                let line = String(text[start..<end])
                if flowed {
                    if let complete = paragraph.take(line) { try append(complete) }
                } else {
                    try append(line)
                }
                if end == text.endIndex { break }
                start = text.index(after: end)
                count += 1
            }
            if flowed { try append(paragraph.text) }
        }
    }
}

private extension String {
    /// Missing header values leave the reader's defaults in place.
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension EmailPart {
    /// Prefer the disposition filename to the older Content-Type name.
    var filename: String? {
        guard let name = disposition.parameter("filename") ?? type.parameter("name") else { return nil }
        return Self.words(name).nilIfEmpty
    }

    /// RFC 2046 delimiters must occupy a line of their own. Ignore the
    /// preamble and epilogue. Keep only slices sharing the enclosing bytes,
    /// so thousands of siblings never retain thousands of header maps.
    func children() throws -> [Data] {
        guard let boundary = type.parameter("boundary"), !boundary.isEmpty, boundary.utf8.count <= 200 else {
            throw EmailDamage.malformed
        }
        let marker = Data(("--" + boundary).utf8)
        var rest = body
        var start: Int?
        var result: [Data] = []
        var count = 0
        while !rest.isEmpty {
            if count.isMultiple(of: 1024) { try ImportCancellation.throwIfCancelled() }
            count += 1
            var end = rest.startIndex
            let line = try Self.takeLine(from: &rest, limit: body.count)
            guard line.starts(with: marker) else { continue }
            var tail = line.dropFirst(marker.count)
            let final = tail.starts(with: [45, 45])
            if final { tail = tail.dropFirst(2) }
            guard tail.allSatisfy({ $0 == 9 || $0 == 32 }) else { continue }
            if let start {
                if end > start, body[end - 1] == 10 { end -= 1 }
                if end > start, body[end - 1] == 13 { end -= 1 }
                guard result.count < 4096 else { throw EmailDamage.malformed }
                result.append(body[start..<end])
            }
            if final, !result.isEmpty { return result }
            start = rest.startIndex
        }
        throw EmailDamage.malformed
    }
}

/// RFC 3676. Preserve quote depth, undo space stuffing after the quote
/// marks, and never flow across a signature delimiter or a depth change.
private struct EmailParagraph {
    let deleteSpace: Bool
    var text = ""
    private var depth = 0
    private var flows = false

    /// DelSp deletes just the space that signalled a soft break.
    init(deleteSpace: Bool) {
        self.deleteSpace = deleteSpace
    }

    /// Return a finished paragraph as the next one starts.
    mutating func take(_ line: String) -> String? {
        let quotes = line.prefix(while: { $0 == ">" })
        var words = line[quotes.endIndex...]
        if words.first == " " { words = words.dropFirst() }
        let signature = words == "-- "
        let joins = flows && depth == quotes.count && !signature
        let finished = joins ? nil : text
        if !joins {
            depth = quotes.count
            text = depth > 0 ? String(quotes) + " " : ""
        }
        flows = !signature && words.last == " "
        text += flows && deleteSpace ? words.dropLast() : words
        return finished
    }
}
