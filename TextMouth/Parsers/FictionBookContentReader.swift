import Foundation
import TextMouthBase

/// Reads the XML of a FictionBook (FMT26) into what the book says of itself
/// and its text, as the HTML sections `MOBIParser.preparedBook` makes
/// chapters of.
///
/// Written from the format's own schema (FictionBook 2.21, published by its
/// authors). Elements are matched by their local names, whatever prefix or
/// version of the namespace a file declares.
///
/// How the text is read:
/// - The first `body` is the book. A body after it (the schema keeps those
///   for notes) is a chapter of its own at the end, as the file has it.
/// - A section's title is a heading, one level below the titled sections it
///   lies in. A titled section that lies in none begins a chapter; a section
///   without a title continues the chapter before it. A book none of whose
///   sections is titled has a chapter for each section of its body.
/// - A note's reference mark is not read, nor the number that titles the
///   note, as in every document TextMouth reads.
/// - An epigraph and a citation are quotations, a stanza is one paragraph
///   with a line for each verse, and a table is a table.
/// - A picture is its description, as an EPUB's is.
///
/// `package`, as the class it extends is: Swift 6.4 warns of an endless
/// recursion in the code it makes for a less visible subclass that has an
/// initializer of its own.
package final class FictionBookContentReader: PackageSAXParser {

    // MARK: What was read

    /// What the book says of itself, in the form an EPUB's details are kept.
    private(set) var metadata = EPUBMetadata(
        title: "", author: "", publisher: "", publicationDate: "", isbn: "", language: "", identifier: "", epubVersion: "")

    /// The embedded pictures, collected only on a read that needs their bytes.
    private(set) var pictures = FictionBookPictures()

    /// The text, in the sections the chapters are made of.
    var sections: [MOBIBook.Section] {
        pieces.enumerated().map { index, piece in
            MOBIBook.Section(
                title: piece.label, html: piece.heading + piece.html, headingTargets: [:],
                untitledTakesBookTitle: index == 0,
                continuesPrevious: !piece.beginsChapter && hasTitledSection
            )
        }
    }

    // MARK: State

    /// Whether the read ends where the text begins, with the description read.
    private let stopsAtText: Bool
    /// Ordinary imports skip all binary data. For Describe Pictures the
    /// parser can deliver one binary in many text and CDATA pieces.
    private let readsPictures: Bool
    private var binaryID: String?
    /// How this reader ended the read before the end of the file, once it
    /// has: with all it was asked for, or with a refusal.
    private var outcome: Result<Void, Error>?
    /// The local names of the elements open now, from the root.
    private var path: [String] = []

    /// The text of the description's element being read.
    private var value = ""
    /// Authors and translators use the same elements for a name.
    private var nameParts: [String: String] = [:]
    /// The names of the authors read so far.
    private var authors: [String] = []
    private var translators: [String] = []
    private var subjects: [String] = []
    /// The annotation can have styled words inside each paragraph.
    private var paragraphs: [String] = []

    /// A stretch of the text, cut where a chapter may begin.
    private struct Piece {
        /// The heading it begins with, as HTML; empty when it has none.
        var heading = ""
        /// The rest of it, as HTML.
        var html = ""
        /// What the chapter list calls it when it has no heading.
        var label: String?
        /// Whether it is always the start of a chapter; a section with no
        /// title is one only in a book none of whose sections is titled.
        var beginsChapter = true
    }

    /// The text read so far. The first piece is the body's own title,
    /// epigraphs, and pictures, and a first section without a title.
    private var pieces: [Piece] = []
    /// Whether a section of the first body has begun.
    private var hasSection = false
    /// Whether the first body has a section with a title that begins a chapter.
    private var hasTitledSection = false
    /// How many bodies have begun.
    private var bodyCount = 0

    /// An open element that can have a title.
    private struct Container {
        var element: String
        /// Whether the titles inside it are one level lower for its own.
        var isTitled = false
    }

    /// The body, sections, poems, and stanzas open now, outermost first.
    private var containers: [Container] = []

    /// A paragraph as it is read.
    private struct Line {
        var html = ""
        /// Its words alone, which tell a blank line, a note's mark, and a title.
        var words = ""
        var holdsPicture = false

        /// Whether it holds a word.
        var holdsWords: Bool { !words.allSatisfy(\.isWhitespace) }

        /// Adds `text` to its words, as it is heard.
        mutating func write(_ text: String) {
            let text = OfficeOpenParagraph.spoken(text)
            html += XMLEscaping.markup(text)
            words += text
        }
    }

    /// The paragraph being read.
    private var line = Line()
    /// The finished lines of the block being read (`lineBlocks`).
    private var lines: [Line] = []
    /// The open elements whose paragraphs are the lines of one block (a
    /// title, a subtitle, a stanza, a table's cell), innermost last.
    private var openLineBlocks: [String] = []
    /// The HTML tags of the styles open in the paragraph, innermost last.
    private var openStyles: [String] = []

    /// A link being read.
    private struct OpenLink {
        /// How many bytes of HTML and of words the paragraph held before it.
        var htmlStart: Int
        var wordsStart: Int
        /// Where it leads, nil for a place in the book.
        var address: String?
        /// Whether the file says it leads to a note.
        var isNote: Bool
    }

    /// The links open in the paragraph, innermost last.
    private var openLinks: [OpenLink] = []

    // MARK: Reading

    /// Prepares to read `data`, reporting problems under the name `file`, up
    /// to the book's text when `stopsAtText` is true.
    init(data: Data, file: String, stopsAtText: Bool, readsPictures: Bool = false) {
        self.stopsAtText = stopsAtText
        self.readsPictures = readsPictures
        super.init(
            data: data, file: file,
            malformedXMLError: { _, reason in FictionBookError.damaged(reason: reason) }, refusedXMLError: EPUBParserError.unsafeFile)
    }

    /// Reads the file.
    /// - Throws: `FictionBookError`, `EPUBParserError.unsafeFile`, and
    ///   `ImportCancelled`.
    func read() throws {
        // The parser reports a stop this reader asked for as damage, so what
        // the reader stopped for comes first.
        let parsed = Result { try parseDocument() }
        try (outcome ?? parsed).get()
    }

    /// Ends the read here with `outcome`.
    private func stop(_ parser: XMLParser, with outcome: Result<Void, Error>) {
        self.outcome = outcome
        parser.abortParsing()
    }

    /// Ends the read with the refusal of a damaged file, for `reason`.
    private func refuse(_ parser: XMLParser, _ reason: String) {
        stop(parser, with: .failure(FictionBookError.damaged(reason: reason)))
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        guard !stopIfCancelled(parser), outcome == nil else { return }
        let name = ParserUtilities.stripNamespacePrefix(elementName)
        path.append(name)
        if path.count == 1 {
            if name != "FictionBook" {
                refuse(parser, "its first element is “\(name)”, not “FictionBook”") // l10n: no (a parser's damage reason)
            }
        } else if path.count > PortableXMLDocument.maximumDepth {
            refuse(parser, "its elements are nested too deeply") // l10n: no (a parser's damage reason)
        } else if path[1] == "description" {
            startInDescription(name, attributes: attributes)
        } else if path[1] == "body" {
            if stopsAtText {
                stop(parser, with: .success(()))
            } else {
                startInText(name, attributes: attributes)
            }
        } else if readsPictures, path.count == 2, name == "binary", let id = attributes["id"], !id.isEmpty {
            binaryID = id
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        guard !stopIfCancelled(parser), outcome == nil, let name = path.last else { return }
        if path.count > 1 {
            if path[1] == "description" { endInDescription() }
            if path[1] == "body" { endInText(name) }
            if path.count == 2, let id = binaryID {
                pictures.files.finish(id)
                binaryID = nil
            }
        }
        path.removeLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // Counted too: each entity in a long text comes in a call of its own.
        guard !stopIfCancelled(parser), outcome == nil, path.count > 1 else { return }
        if path[1] == "description" { value += string }
        if path[1] == "body" { line.write(string) }
        if binaryID != nil, path.count == 2 { pictures.files.append(string) }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }

    // MARK: The description

    /// Only the edition's own annotation describes the book we import.
    private var inAnnotation: Bool {
        path.count >= 4 && path[2] == "title-info" && path[3] == "annotation"
    }

    /// An element of the description starts.
    private func startInDescription(_ name: String, attributes: [String: String]) {
        if inAnnotation, path.count > 4 { return }
        value = ""
        // The library keeps one series, the first that has a name (FR110). One
        // inside another is a part of it, and comes after it.
        guard name == "sequence", path[2] == "title-info", metadata.details.series.isEmpty else { return }
        metadata.details = NamedDetails(series: attributes["name"].map(Self.tidy), number: attributes["number"].map(Self.tidy))
    }

    /// An element of the description ends: keeps its text if it is one the
    /// library keeps. A translation's original (`src-title-info`) and the
    /// file's own author (`document-info`) name another book and another
    /// person.
    private func endInDescription() {
        // Close paragraphs, never the emphasis or links within them.
        // Keeping plain text here leaves the blurb out of the book text.
        if inAnnotation {
            if let tag = path.last, ["p", "v", "subtitle", "text-author", "annotation"].contains(tag) {
                let paragraph = Self.tidy(value)
                if !paragraph.isEmpty { paragraphs.append(paragraph) }
                value = ""
            }
            return
        }
        let text = Self.tidy(value)
        value = ""
        switch path.dropFirst(2) {
        case ["title-info", "book-title"]:
            metadata.title = text
        case ["title-info", "genre"], ["title-info", "keywords"]:
            subjects.append(text)
        case ["title-info", "author"], ["title-info", "translator"]:
            let parts = ["first-name", "middle-name", "last-name"].compactMap { nameParts[$0] }.filter { !$0.isEmpty }
            let name = parts.isEmpty ? nameParts["nickname"] ?? "" : parts.joined(separator: " ")
            if path.last == "translator" { translators.append(name) } else { authors.append(name) }
            nameParts = [:]
        case ["title-info"]:
            // Direct reading keeps its original credit line. The library
            // takes the names from the elements before commas are added.
            let names = metadata.details.setAuthors(authors)
            metadata.author = names.joined(separator: ", ")
            metadata.details.translators = NamedDetails.list(translators)
            metadata.details.subjects = NamedDetails.list(subjects)
            if !paragraphs.isEmpty { metadata.details.bookDescription = paragraphs.joined(separator: "\n\n") }
        case ["title-info", "lang"]:
            metadata.language = text
        case ["publish-info", "publisher"]:
            metadata.publisher = text
        case ["publish-info", "year"]:
            metadata.publicationDate = text
        case ["publish-info", "isbn"]:
            metadata.isbn = text
        case ["document-info", "id"]:
            metadata.identifier = text
        default:
            if path.count == 5, path[2] == "title-info", ["author", "translator"].contains(path[3]),
               let part = path.last, ["first-name", "middle-name", "last-name", "nickname"].contains(part) {
                nameParts[part] = text
            }
        }
    }

    // MARK: The text

    /// The HTML tag of each element that styles words.
    private static let styles = ["strong": "strong", "emphasis": "em", "strikethrough": "s", "code": "code"]
    /// The other elements inside a paragraph, of which only the words are read.
    private static let plainInlines: Set<String> = ["style", "sub", "sup"]
    /// The elements whose paragraphs are the lines of one block.
    private static let lineBlocks: Set<String> = ["title", "subtitle", "stanza", "td", "th"]
    /// The HTML tag of each element that holds blocks and is written as it is.
    private static let wrappers = ["epigraph": "blockquote", "cite": "blockquote", "table": "table", "tr": "tr", "td": "td", "th": "th"]

    /// An element of the text starts.
    private func startInText(_ name: String, attributes: [String: String]) {
        if let tag = Self.styles[name] {
            openStyles.append(tag)
            line.html += "<\(tag)>"
        } else if name == "a" {
            let address = Self.address(in: attributes)
            openLinks.append(OpenLink(
                htmlStart: line.html.utf8.count, wordsStart: line.words.utf8.count,
                address: address.hasPrefix("#") || address.isEmpty ? nil : address, isNote: attributes["type"] == "note"))
        } else if name == "image" {
            writePicture(attributes)
        } else if !Self.plainInlines.contains(name) {
            // Every other element, known or not, is a block: it ends the
            // paragraph before it, so its words never run into others.
            endParagraph()
            startBlock(name, attributes: attributes)
        }
    }

    /// A block starts, the paragraph before it ended.
    private func startBlock(_ name: String, attributes: [String: String]) {
        if Self.lineBlocks.contains(name) {
            // The block around it, if any, ends its own lines first.
            writeLines()
            openLineBlocks.append(name)
        }
        if let tag = Self.wrappers[name] { write("<\(tag)\(Self.spans(in: attributes))>") }
        switch name {
        case "body" where path.count == 2:
            bodyCount += 1
            // The first body is the book. A later one is called by the name
            // the file gives it, and what it holds stands below that name.
            let label = bodyCount == 1 ? "" : Self.tidy(attributes["name"] ?? "")
            containers = [Container(element: name, isTitled: !label.isEmpty)]
            pieces.append(Piece(label: label.isEmpty ? nil : label))
        case "section":
            if containers.count == 1, bodyCount == 1 {
                // The first section reads on from the body's own title.
                if hasSection, pieces.last?.html.isEmpty == false { pieces.append(Piece(beginsChapter: false)) }
                hasSection = true
            }
            containers.append(Container(element: name))
        case "poem", "stanza":
            containers.append(Container(element: name))
        default:
            break
        }
    }

    /// An element of the text ends.
    private func endInText(_ name: String) {
        if Self.styles[name] != nil {
            if let tag = openStyles.popLast() { line.html += "</\(tag)>" }
        } else if name == "a" {
            endLink()
        } else if name != "image", !Self.plainInlines.contains(name) {
            endParagraph()
            if Self.lineBlocks.contains(name) {
                writeLines()
                openLineBlocks.removeLast()
            }
            if let tag = Self.wrappers[name] { write("</\(tag)>") }
            if ["section", "poem", "stanza"].contains(name) { containers.removeLast() }
        }
    }

    /// A link ends. One whose words only mark a note is not read, and one to
    /// a place in the book is its words.
    private func endLink() {
        guard let link = openLinks.popLast() else { return }
        let htmlStart = line.html.utf8.index(line.html.startIndex, offsetBy: link.htmlStart)
        let wordsStart = line.words.utf8.index(line.words.startIndex, offsetBy: link.wordsStart)
        let text = Self.tidy(String(line.words[wordsStart...]))
        if link.isNote ? Self.isMark(text) : link.address == nil && Self.isBracketed(text) {
            line.html.removeSubrange(htmlStart...)
            line.words.removeSubrange(wordsStart...)
        } else if let address = link.address {
            line.html.insert(contentsOf: "<a href=\"\(XMLEscaping.markup(address))\">", at: htmlStart)
            line.html += "</a>"
        }
    }

    /// Writes a picture as its description, or as its title when it has
    /// none; without either it has no `alt`, unless the book's is empty, which
    /// calls it decoration. One that stands between paragraphs is a paragraph, and a title
    /// that says more than its description is read after it.
    private func writePicture(_ attributes: [String: String]) {
        let title = Self.tidy(attributes["title"] ?? "")
        let description = Self.tidy(attributes["alt"] ?? "")
        let words = description.isEmpty ? title : description
        let isBlock = ["section", "body"].contains(path[path.count - 2])
        if isBlock { endParagraph() }
        let source = Self.address(in: attributes)
        let alt = words.isEmpty && attributes["alt"] == nil ? "" : " alt=\"\(XMLEscaping.markup(words))\"" // l10n: no (markup)
        line.html += "<img\(alt) src=\"\(XMLEscaping.markup(source))\">" // l10n: no (markup)
        line.words += words
        line.holdsPicture = true
        guard isBlock else { return }
        endParagraph()
        if title != words {
            line.write(title)
            endParagraph()
        }
    }

    // MARK: Paragraphs

    /// How many columns and rows a table's cell spans, as attributes of its
    /// tag; empty for a cell, or another element, that says neither.
    private static func spans(in attributes: [String: String]) -> String {
        ["colspan", "rowspan"].compactMap { name in attributes[name].flatMap { Int($0) }.map { " \(name)=\"\($0)\"" } }.joined()
    }

    /// Adds `html` to the piece being read.
    private func write(_ html: String) {
        pieces[pieces.count - 1].html += html
    }

    /// Ends the paragraph being read and keeps it, if it holds anything, as
    /// a line of its block, or writes it when it lies in none.
    private func endParagraph() {
        // Only a file that puts a block inside a link or a style leaves one
        // open here. It ends with the paragraph, and no word is lost.
        openLinks = []
        while let tag = openStyles.popLast() { line.html += "</\(tag)>" }
        if line.holdsWords || line.holdsPicture { lines.append(line) }
        line = Line()
        if openLineBlocks.isEmpty { writeLines() }
    }

    /// Writes the finished lines as the block they belong to.
    private func writeLines() {
        guard !lines.isEmpty else { return }
        switch openLineBlocks.last {
        case "title": writeTitle()
        case "subtitle": writeSubtitle()
        case "stanza": write("<p>" + lines.map(\.html).joined(separator: "<br>") + "</p>")
        case "td", "th": write(lines.map(\.html).joined(separator: " "))
        default: writeParagraphs()
        }
        lines = []
    }

    /// Writes each finished line as a paragraph.
    private func writeParagraphs() {
        for line in lines { write("<p>\(line.html)</p>") }
    }

    /// Writes the finished lines as the title of the element they lie in:
    /// one heading, which begins a chapter when it titles a section that lies
    /// in no titled one.
    private func writeTitle() {
        let title = Self.joinedTitle(lines.map { Self.tidy($0.words) }.filter { !$0.isEmpty })
        guard !title.isEmpty, let element = containers.last?.element else { return writeParagraphs() }
        // The number of a note says nothing without the mark in the text.
        if bodyCount > 1, element == "section", Self.isMark(title) { return }
        let level = 1 + containers.dropLast().filter(\.isTitled).count
        // The book's own title doesn't lower its chapters.
        if element != "body" || bodyCount > 1 { containers[containers.count - 1].isTitled = true }
        let heading = Self.heading(title, level: level)
        if element == "section", level == 1 {
            // A later body's titles say nothing of how the first is divided.
            if bodyCount == 1 { hasTitledSection = true }
            pieces.append(Piece(heading: heading))
        } else if element == "body", pieces[pieces.count - 1].heading.isEmpty {
            pieces[pieces.count - 1].heading = heading
        } else {
            // A second title in a body, which no FictionBook should have, is
            // a heading too, so that the first keeps its words.
            write(heading)
        }
    }

    /// Writes the finished lines as a heading below the title of the element
    /// they lie in, or as a paragraph when they are only a sign that the
    /// scene changes ("* * *").
    private func writeSubtitle() {
        let title = Self.tidy(lines.map(\.words).joined(separator: " "))
        guard title.contains(where: { $0.isLetter || $0.isNumber }) else { return writeParagraphs() }
        write(Self.heading(title, level: 1 + containers.filter(\.isTitled).count))
    }

    // MARK: Words

    /// The HTML heading `title` at `level`, or at the lowest HTML has.
    private static func heading(_ title: String, level: Int) -> String {
        let tag = "h\(min(level, 6))"
        return "<\(tag)>\(XMLEscaping.markup(title))</\(tag)>"
    }

    /// The lines of a title as one. A full stop ends a line that no
    /// punctuation does, so "Chapter 1" and "The Ferry" don't run together.
    private static func joinedTitle(_ lines: [String]) -> String {
        lines.dropLast().map { $0 + ($0.last?.isPunctuation == true ? " " : ". ") }.joined() + (lines.last ?? "")
    }

    /// Whether `text` only marks a note: anything in brackets, a number or
    /// signs of up to three characters ("12", "**"), or one letter.
    private static func isMark(_ text: String) -> Bool {
        isBracketed(text) || text.count <= (text.contains(where: \.isLetter) ? 1 : 3)
    }

    /// Whether `text` stands in brackets, as a note's mark does: "[1]".
    private static func isBracketed(_ text: String) -> Bool {
        guard let first = text.first, let last = text.last else { return false }
        return "[({".contains(first) && "])}".contains(last)
    }

    /// `text` as it is heard (no soft hyphens, which hide a word from a
    /// search, and hard spaces as spaces), on one line, with no white space at
    /// its ends.
    private static func tidy(_ text: String) -> String {
        let joined = HTMLReadingText.joiningLines(OfficeOpenParagraph.spoken(text))
        return HTMLReadingText.collapsingWhitespace(joined).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Where a link or a picture's `href` leads, whatever prefix the file
    /// gives XLink's names; empty when it has none.
    private static func address(in attributes: [String: String]) -> String {
        attributes.first { ParserUtilities.stripNamespacePrefix($0.key) == "href" }?.value ?? ""
    }
}
