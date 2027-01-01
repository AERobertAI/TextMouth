import Foundation
import SwiftSoup
import TextMouthBase
import ZIPFoundation

// MARK: - A Narrated Document

/// What one document of an EPUB gives its narration (`EPUBNarration`): the
/// words of each element the narration reads, where each place the
/// narration or the book's navigation names stands among its elements, and
/// how much of its text nobody reads.
///
/// The words are those the book's text would hold (`HTMLReadingText`):
/// scripts, hidden elements, page lists, and page numbers give none, and an
/// image gives its alternative text. Words that no narrated element holds,
/// such as the comma between two narrated words, still belong to their
/// paragraph: they go to the narrated element before them there, or to the
/// first one after them when none is. A paragraph that holds no narrated
/// element is read by nobody: it is kept apart, and its letters are counted.
struct EPUBNarratedDocument {
    /// Where an element asked about stands in the document.
    struct Position {
        /// Its number in document order, or, inside a narrated element, that
        /// element's, since the narration reaches them together.
        var element: Int
        /// How many runs of words come before it, which tells the elements
        /// inside one narrated element apart.
        var wordsBefore: Int
    }

    /// A paragraph that holds words and no narrated element (FR113).
    struct UnreadParagraph {
        /// Its words, on one line.
        var text: String
        /// The number of the element its words begin in, as a `Position`'s.
        var element: Int
        /// Whether it is a heading.
        var isHeading: Bool
        var equations: [EquationMark]?
    }

    /// The words of each narrated element that holds any, by its ID; the
    /// empty ID is the whole document's.
    private(set) var passages: [String: [EPUBNarration.Passage]] = [:]
    /// Where the elements asked about stand, by their IDs. The empty ID is
    /// the document's start.
    private(set) var positions = ["": Position(element: 0, wordsBefore: 0)]
    /// How many letters and digits the narrated elements hold.
    private(set) var narratedLetters = 0
    /// How many the paragraphs without a narrated element hold, and the
    /// alternative text of the images that nobody reads.
    private(set) var unnarratedLetters = 0
    /// The paragraphs without a narrated element, in the document's order:
    /// those with a letter or a digit, since a row of stars says nothing. An
    /// image's alternative text is no words that everybody sees, so it is
    /// only counted, and what the book's contents list isn't lost.
    private(set) var unreadParagraphs: [UnreadParagraph] = []
    /// The number of the paragraph being read, counted on from the
    /// documents before this one; after the read, the next document's first.
    private(set) var nextParagraph: Int
    /// How many runs of words have been read.
    private var runsOfWords = 0
    /// How many elements have been read, which numbers the one read last.
    private var elementsRead = 0

    // The paragraph being read.

    /// The narrated element whose words were read last in it.
    private var lastReader: String?
    /// Its words before the first that a narrated element holds.
    private var unclaimedWords = ""
    /// Only needed when a paragraph has hidden or navigational spans. Keep
    /// the original paragraph intact until we know no clip will claim it.
    private var visibleWords: String?
    /// Still unclaimed, and relative to the paragraph's visible words.
    private var equations: [EquationMark] = []
    /// How many bytes have already contributed to a collapsed equation end.
    private var countedBytes = 0
    /// Where its words begin, and whether a heading holds them.
    private var start = (element: 0, isHeading: false)
    /// Whether it holds any words yet.
    private var holdsWords = false
    /// Whether white space or a boundary follows the words read last.
    private var spaceIsPending = false

    // MARK: Reading

    /// Reads the document at `path`, whose elements with the IDs `narrated`
    /// the narration reads, and finds where those with the IDs
    /// `alsoPlacing` stand too. `encryptedMembers` are the files the book's
    /// encryption list encrypts.
    ///
    /// Nil when the narration reads nothing of the document and it can't be
    /// read: the narration lacks nothing by it.
    /// - Throws: `EPUBParserError.copyProtected` when it is encrypted
    ///   (B28), and `.damagedFile` when the narration reads it and it can't
    ///   be read.
    init?(
        at path: String, in archive: IndexedArchive, encryptedMembers: Set<String>,
        narrated: Set<String>, alsoPlacing: Set<String>, firstParagraph: Int
    ) throws {
        do {
            guard let entry = archive.file(at: path) else { return nil }
            let bytes = try EPUBParser.data(of: entry, in: archive.archive)
            if encryptedMembers.contains(entry.path), EPUBParser.holdsCiphertext(bytes) {
                throw EPUBParserError.copyProtected
            }
            try self.init(
                html: TextFileDecoder.markupText(bytes), narrated: narrated, alsoPlacing: alsoPlacing,
                firstParagraph: firstParagraph
            )
        } catch let error as EPUBParserError {
            if case .copyProtected = error { throw error }
            guard narrated.isEmpty else { throw error }
            return nil
        } catch {
            guard narrated.isEmpty else {
                throw EPUBParserError.damagedFile(
                    file: path, reason: "its markup could not be read" // l10n: no (a parser's damage reason)
                )
            }
            return nil
        }
    }

    /// Which book supplies the words. Only DAISY 2.02 has NCC labels
    /// by fragment ID, empty when only a span can identify a page.
    enum Source {
        case epub, dtbook, daisy202(DAISY202NCCParser.PageLabels)

        /// Select the same white space rules as the book's text reader.
        var daisyVersion: DAISYVersion? {
            switch self {
            case .epub: nil
            case .dtbook: .daisy3
            case .daisy202: .daisy202
            }
        }
    }

    /// Reads the document written as `html`, as
    /// `init(at:in:encryptedMembers:narrated:alsoPlacing:firstParagraph:)`
    /// says. DAISY pages with clips of their own keep their place.
    /// - Throws: the parser's error, when the markup can't be read.
    init(
        html: String, narrated: Set<String>, alsoPlacing: Set<String> = [], firstParagraph: Int = 0,
        source: Source = .epub
    ) throws {
        nextParagraph = firstParagraph
        let readingFlow = PublicationSemantics.ReadingFlow(source: html)
        let document = try MarkupGuard.parse(html)
        // A page may divide a sentence even on a single line of the
        // file. As with a line ending, only some scripts can join there.
        let checkPages = source.daisyVersion != nil
            && (readingFlow.mayJoinLines || html.unicodeScalars.contains(where: WordScript.joinsAcrossLines))
        /// Both walks skip a page's children, including any styled number.
        func pageNumber(_ element: Element, _ tag: String) -> Bool {
            tag == "pagenum" || Self.isPageNumber(element, tag: tag, source: source)
        }
        let joinedPages = HTMLReadingText.joinLines(
            in: document.body() ?? document, flow: readingFlow, daisy: source.daisyVersion, pageNumber: checkPages ? pageNumber : nil
        )
        let placed = narrated.union(alsoPlacing)

        // The walk keeps its own stack, since imports run on a small one:
        // the nodes still to read, each with the innermost narrated element
        // it lies in, and the ends of the elements being read.
        var steps: [Step] = [
            .read(document.body() ?? document, in: narrated.contains("") ? (id: "", place: 0) : nil, heading: false, visible: true),
        ]
        while let step = steps.popLast() {
            switch step {
            case .read(let node, var reader, var isInHeading, var visible):
                if let text = node as? TextNode {
                    add(text.getWholeText(), to: reader?.id, isHeading: isInHeading, visible: visible)
                }
                guard let element = node as? Element else { continue }
                let tag = element.tagName().lowercased()
                let isMedia = readingFlow.isMedia(element, tag: tag)
                guard isMedia || !readingFlow.excludes(element, tag: tag) else { continue }

                elementsRead += 1
                isInHeading = isInHeading || HTMLReadingText.headingLevel(of: tag) != nil
                let id = element.id()
                if !id.isEmpty, narrated.contains(id) { reader = (id: id, place: elementsRead) }
                // Old books mark a heading's place with a named anchor.
                for name in [id, tag == "a" ? (try? element.attr("name")) ?? "" : ""]
                where placed.contains(name) && positions[name] == nil {
                    positions[name] = Position(element: reader?.place ?? elementsRead, wordsBefore: runsOfWords)
                }
                guard !isMedia else { continue }

                let boundary = HTMLReadingBoundary.of(element, tag: tag, daisy: source.daisyVersion)
                separate(at: boundary)
                // The recording still plays a DAISY page number. Its
                // label adds no timed words, even inside another clip's
                // sentence. An EPUB can use those classes for ordinary text.
                if pageNumber(element, tag) {
                    if !joinedPages.contains(ObjectIdentifier(element)) { separate(at: .word) }
                    continue
                }
                if readingFlow.mayHoldPageBreaks, readingFlow.isPageBreak(element),
                   MarkdownPageMarker.isNoMoreThanLabel(
                       HTMLReadingText.inlineText(of: element),
                       label: HTMLToMarkdownConverter.attributeText(of: element) ?? ""
                   ) { continue }
                // Keep visiting named targets even in navigation, since a
                // clip there still has its own time and words.
                if reader == nil, visible {
                    visible = !Self.omittedFromPassages(element, tag: tag, flow: readingFlow)
                }
                // The clip owns the same words as the reading text. A second
                // walk through the tokens would also read the annotations.
                if Equation.isMath(tag) {
                    if let equation = EquationReader.read(element) {
                        add(equation.reading, to: reader?.id, isHeading: isInHeading, visible: visible)
                        if visible, lastReader == nil {
                            // A passage collapses Unicode spaces, including nonbreaking
                            // spaces. Count only the new stretch since the previous mark.
                            let bytes = (visibleWords ?? unclaimedWords).utf8
                            let tail = String(decoding: bytes.dropFirst(countedBytes), as: UTF8.self)
                            let gap = countedBytes > 0 && tail.first?.isWhitespace == true ? 1 : 0
                            let end = (equations.last?.end ?? 0) + gap + tail.whitespaceCollapsed.utf16.count
                            countedBytes = bytes.count
                            equations.append(EquationMark(end: end, payload: equation.payload))
                        }
                    }
                    separate(at: boundary)
                    continue
                }
                if tag == "img" {
                    let description = HTMLReadingText.alternativeText(of: element) ?? ""
                    if let reader {
                        add(description, to: reader.id, isHeading: isInHeading)
                    } else if visible {
                        // The book's text gives it, so without a reader it is lost.
                        unnarratedLetters += Self.letterCount(of: description)
                    }
                }
                steps.append(.end(boundary))
                steps += element.getChildNodes().reversed().map {
                    Step.read($0, in: reader, heading: isInHeading, visible: visible)
                }
            case let .end(boundary):
                separate(at: boundary)
            }
        }
        endParagraph()
    }

    /// Contents, note links and hidden copies are not extra words. The
    /// visible note body, like a figure's caption, is read in its own turn.
    private static func omittedFromPassages(_ element: Element, tag: String, flow: PublicationSemantics.ReadingFlow) -> Bool {
        if tag == "template" || tag == "noteref" || tag == "annoref" || PublicationSemantics.isTableOfContents(element) {
            return true
        }
        if tag == "a", flow.isNoteLink(element) || PublicationSemantics.hasRole("doc-backlink", element) { return true }
        if element.hasAttr("aria-hidden"), (try? element.attr("aria-hidden").lowercased()) == "true" { return true }
        guard element.hasAttr("style"), let style = try? element.attr("style") else { return false }

        // Inline declarations alone. For each property the last declaration
        // wins among those of the same importance.
        var rules: [String: (hidden: Bool, important: Bool)] = [:]
        for declaration in style.lowercased().split(separator: ";") {
            guard let colon = declaration.firstIndex(of: ":") else { continue }
            let property = declaration[..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
            guard property == "display" || property == "visibility" else { continue }
            var value = declaration[declaration.index(after: colon)...].filter { !$0.isWhitespace }
            let important = value.hasSuffix("!important")
            if important { value.removeLast("!important".count) }
            if !important, rules[property]?.important == true { continue }
            rules[property] = (property == "display" ? value == "none" : value == "hidden" || value == "collapse", important)
        }
        return rules.values.contains { $0.hidden }
    }

    /// A faulty NCC link to a heading or caption cannot take its words
    /// away. Compare the element with the page's label as the text reader
    /// does. Without that link a page span identifies itself, but only its
    /// length can tell its number from a sentence.
    private static func isPageNumber(_ element: Element, tag: String, source: Source) -> Bool {
        guard case .daisy202(let labels) = source else { return false }
        return DAISY202NCCParser.isPageNumber(
            element, labels: labels[element.id()] ?? (tag == "span" && DAISY202NCCParser.isPageEntry(element) ? [""] : [])
        )
    }

    /// A step of the walk through a document.
    private enum Step {
        /// A narrated element: its ID, and where it stands in the document.
        typealias Reader = (id: String, place: Int)
        /// Read a node, which lies in the narrated element given, if any,
        /// and maybe in a heading.
        case read(Node, in: Reader?, heading: Bool, visible: Bool)
        /// The end of an element separates words as its start did.
        case end(HTMLReadingBoundary)
    }

    // MARK: Words

    /// Adds `text` to the paragraph being read, as words of the narrated
    /// element `reader`, or of the one the paragraph's words went to last.
    /// `isHeading` says whether a heading holds them.
    private mutating func add(_ text: String, to reader: String?, isHeading: Bool, visible: Bool = true) {
        let line = HTMLReadingText.collapsingWhitespace(text)
        if !visible, visibleWords == nil {
            visibleWords = unclaimedWords + (spaceIsPending ? " " : "")
        } else if visible {
            visibleWords?.append(line)
        }
        spaceIsPending = spaceIsPending || line.utf8.first == 0x20
        let words = line.trimmingCharacters(in: CharacterSet(charactersIn: " "))
        guard !words.isEmpty else { return }
        runsOfWords += 1
        if !holdsWords { start = (elementsRead, isHeading) }
        unclaimedWords += (spaceIsPending && holdsWords ? " " : "") + words
        holdsWords = true
        spaceIsPending = line.utf8.last == 0x20

        guard let reader = reader ?? lastReader else { return }
        visibleWords = nil
        lastReader = reader
        narratedLetters += Self.letterCount(of: unclaimedWords)
        if let last = passages[reader]?.indices.last, passages[reader]?[last].paragraph == nextParagraph {
            passages[reader]?[last].text += unclaimedWords
        } else {
            passages[reader, default: []].append(EPUBNarration.Passage(text: unclaimedWords, paragraph: nextParagraph))
        }
        unclaimedWords = ""
    }

    /// Keeps the words on either side of `boundary` apart.
    private mutating func separate(at boundary: HTMLReadingBoundary) {
        switch boundary {
        case .none: break
        case .word:
            spaceIsPending = true
            visibleWords?.append(" ")
        case .paragraph: endParagraph()
        }
    }

    /// Ends the paragraph being read. Words still unclaimed are read by
    /// nobody.
    private mutating func endParagraph() {
        let words = visibleWords ?? unclaimedWords
        visibleWords = nil
        let letters = Self.letterCount(of: words)
        if letters > 0 {
            unnarratedLetters += letters
            unreadParagraphs.append(UnreadParagraph(text: words, element: start.element, isHeading: start.isHeading,
                                                     equations: equations.isEmpty ? nil : equations))
        }
        equations = []
        countedBytes = 0
        nextParagraph += holdsWords ? 1 : 0
        (lastReader, unclaimedWords, holdsWords, spaceIsPending) = (nil, "", false, false)
    }

    /// How many letters and digits `text` holds.
    private static func letterCount(of text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + ($1.properties.isAlphabetic || $1.properties.numericType != nil ? 1 : 0) }
    }
}
