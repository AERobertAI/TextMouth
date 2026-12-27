import Foundation
import SwiftSoup
import TextMouthBase

/// Puts right the closing tags of a FictionBook that isn't well-formed XML (FU84). Many are made by hand, and one wrong
/// closing tag stops an XML parser, though the text around it is whole.
///
/// Only closing tags are added, exchanged, or taken out, and signs of the text that XML takes for its own, or doesn't know,
/// are written as it has them (`XMLTagScanner.escapingLoneSigns(in:)`), so no word of the file can be lost or read twice. Where the tags
/// leave open what a stretch of the text is, nothing is put right, and the file is refused as damaged.
struct FictionBookTags {
    /// The elements a FictionBook holds directly in its root, and nowhere else.
    private static let parts: Set<String> = ["description", "body", "binary"]
    /// The elements that hold words and styles, and no other block.
    private static let paragraphs: Set<String> = ["p", "v", "subtitle", "text-author"]
    /// The parts of a person's name and address in the description, which hold words alone.
    private static let nameParts: Set<String> = ["first-name", "middle-name", "last-name", "nickname", "home-page", "email", "id"]
    /// The other elements of the description that hold words alone.
    private static let facts: Set<String> = ["genre", "book-title", "book-name", "keywords", "date", "lang", "src-lang", "city", "year", "isbn"]
    /// The elements of the description that hold a person's name.
    private static let people: Set<String> = ["author", "translator"]
    /// The other elements that are blocks.
    private static let blocks: Set<String> = [
        "section", "title", "epigraph", "annotation", "cite", "poem", "stanza", "table", "tr", "empty-line", "sequence",
    ]
    /// The elements that hold no other block. A cover holds pictures alone.
    private static let lines = paragraphs.union(nameParts).union(facts).union(["coverpage"])
    /// What comes beside an annotation, or after it, and never lies in one: the rest of the description, and a chapter's
    /// sections. Inside an annotation that never ends, the book's language and its cover would go unread (FU111).
    private static let besideAnnotation = facts.union(people).union(["coverpage", "sequence", "section"])
    /// The elements that make a section the text of a chapter, which holds no further section.
    private static let text = paragraphs.union(["cite", "poem", "table"])
    /// The most read ahead of wrong tags, all together, so that a file made of wrong tags takes a second or two at most: in
    /// bytes, of which a tag costs as many as `costOfTag` beside its own.
    private static let mostReadAhead = 50_000_000
    private static let costOfTag = 50

    /// An element that is open where the read is.
    private struct Element {
        /// Its name as the file writes it, and without a prefix.
        var name: String
        var localName: String
        /// Where its opening tag starts, should a missing end go before it.
        var start: Int
        /// Where its opening tag ends.
        var contentStart: Int
        /// Whether it is a section that holds text itself, and so no further section where that rule is kept.
        var endsAtNextSection = false
        /// The greatest number of section levels among completed children.
        var childDepth = 0
        /// The depth of the first child, before a possible break.
        var firstDepth = 0
        /// After a run of chapters, the first child that holds a deeper
        /// group may be the next part, if this part turns out to lack an end.
        var nextPart: Int?
        /// A second increase in depth can mark the next volume. Use it
        /// only when the enclosing section also lacks an end.
        var outerEnd: Int?

        /// Only a grouping section with a missing end uses this boundary.
        var partEnd: Int? { endsAtNextSection ? nil : nextPart }

        /// Keep the possible breaks as each child section ends. An
        /// explicit close needs neither, unless it closed the wrong part.
        mutating func note(_ child: Element, missingEnd: Bool) {
            // After closing a part early, count only its own chapters.
            let depth = (missingEnd && child.partEnd != nil ? child.firstDepth : child.childDepth) + 1
            if depth > childDepth {
                if childDepth == 0 {
                    firstDepth = depth
                } else if nextPart == nil {
                    nextPart = child.start
                } else if outerEnd == nil {
                    outerEnd = child.start
                }
                childDepth = depth
            }
            // Only an identical tag can have closed the child in its
            // parent's place. Pass up the break the child didn't use.
            guard name == child.name else { return }
            if missingEnd {
                nextPart = nextPart ?? child.outerEnd
            } else if let end = child.partEnd {
                outerEnd = nextPart ?? child.outerEnd
                nextPart = end
            }
        }
    }

    private var scanner: XMLTagScanner
    /// The elements open now, from the root.
    private var open: [Element] = []
    /// How many signs of the text were written as XML has them.
    private let signs: Int
    /// Each closing tag put in, taken out, or exchanged: the bytes it replaces, and what stands there instead.
    private var corrections: [(bytes: Range<Int>, tag: String)] = []
    private var readAhead = 0
    /// Whether a section that holds text ends where another begins, as the format has it. Many files don't keep to that, so
    /// it only decides where a section's closing tag is missing.
    private let keepsSectionsApart: Bool

    private init(_ bytes: [UInt8], signs: Int, keepsSectionsApart: Bool = false) {
        scanner = XMLTagScanner(bytes: bytes)
        self.signs = signs
        self.keepsSectionsApart = keepsSectionsApart
    }

    /// `data` with its closing tags and its signs put right, and how many were. Nil when none of them is wrong, and where
    /// it isn't clear what the file means: it ends inside an element, holds a tag that is none, a title without an end,
    /// or something between its bodies.
    ///
    /// A chapter without its end would take every later one into itself. Read again with sections kept apart, the file is
    /// taken so when that explains it with no more corrections.
    /// - Throws: `ImportCancelled`.
    static func mended(_ data: Data) throws -> (data: Data, corrections: Int)? {
        let escaped = XMLTagScanner.escapingLoneSigns(in: Array(data))
        var tags = FictionBookTags(escaped.bytes, signs: escaped.count)
        guard try tags.read(), tags.signs > 0 || !tags.corrections.isEmpty else { return nil }
        if tags.corrections.contains(where: { $0.tag.hasSuffix("section>") }) {
            var apart = FictionBookTags(escaped.bytes, signs: escaped.count, keepsSectionsApart: true)
            if try apart.read(), apart.corrections.count <= tags.corrections.count { tags = apart }
        }
        var mended = Data()
        var copied = 0
        for correction in tags.corrections.sortedStably(by: { $0.bytes.lowerBound < $1.bytes.lowerBound }) {
            mended.append(contentsOf: escaped.bytes[copied..<correction.bytes.lowerBound])
            mended.append(Data(correction.tag.utf8))
            copied = correction.bytes.upperBound
        }
        mended.append(contentsOf: escaped.bytes[copied...])
        return (mended, tags.corrections.count + tags.signs)
    }

    /// Reads every tag and notes what is wrong with the closing ones; false where that isn't clear.
    private mutating func read() throws -> Bool {
        var count = 0
        while let tag = scanner.next() {
            count += 1
            if count.isMultiple(of: 4_096) { try ImportCancellation.throwIfCancelled() }
            // The reader passes over words that lie in no part of the book.
            if open.count == 1, scanner.passedWords { return false }
            guard tag.kind == .closing ? try close(tag) : begin(tag), open.count <= PortableXMLDocument.maximumDepth else { return false }
            if open.isEmpty { break }
        }
        // Something after the root's end is no part of the book, and a file without any tag is none.
        return count > 0 && open.isEmpty && scanner.next() == nil && !scanner.isUnclear
    }

    /// Opens the element that `tag` begins, after ending what can't hold it.
    private mutating func begin(_ tag: XMLTagScanner.Tag) -> Bool {
        let localName = ParserUtilities.stripNamespacePrefix(tag.name)
        if Self.parts.contains(localName) {
            while open.count > 1 {
                guard endInnermost(at: tag.bytes.lowerBound) else { return false }
            }
        } else if open.count == 1, localName != "stylesheet" {
            return false
        } else {
            while let ended = lastIndexOfElement(thatCannotHold: localName) {
                while open.count > ended {
                    guard endInnermost(at: tag.bytes.lowerBound, titleEndsHere: true) else { return false }
                }
            }
            if keepsSectionsApart, Self.text.contains(localName), let last = open.indices.last, open[last].localName == "section" {
                open[last].endsAtNextSection = true
            }
        }
        if tag.kind == .opening {
            open.append(Element(name: tag.name, localName: localName, start: tag.bytes.lowerBound, contentStart: tag.bytes.upperBound))
        }
        return true
    }

    /// Ends the element that `tag` closes, with those inside it that are still open. A closing tag of no open element is
    /// the innermost one's, mistyped, unless that one's own follows: then it closes nothing.
    private mutating func close(_ tag: XMLTagScanner.Tag) throws -> Bool {
        guard let innermost = open.last else { return false }
        if open.contains(where: { $0.name == tag.name }) {
            while let last = open.last, last.name != tag.name {
                guard endInnermost(at: tag.bytes.lowerBound) else { return false }
            }
            finishElement()
        } else if let isClosed = try isClosedAhead(innermost) {
            corrections.append((tag.bytes, isClosed ? "" : "</\(innermost.name)>"))
            if !isClosed { finishElement() }
        } else {
            return false
        }
        return true
    }

    /// Remember a possible break between parts on the existing stack.
    /// A real end always wins. Only the pass already trying missing
    /// section ends uses the depth of the groups, with no extra lookahead.
    @discardableResult
    private mutating func finishElement(missingEnd: Bool = false) -> Element {
        let child = open.removeLast()
        guard keepsSectionsApart, child.localName == "section", let parent = open.indices.last,
              open[parent].localName == "section" else { return child }
        open[parent].note(child, missingEnd: missingEnd)
        return child
    }

    /// Puts in the closing tag that the innermost element lacks, at `position` or the next part. False for a title, unless `titleEndsHere`:
    /// the paragraphs after it look like its own. A link ends where it began, since words the file doesn't say are its
    /// own may be taken for a note's mark and left out.
    private mutating func endInnermost(at position: Int, titleEndsHere: Bool = false) -> Bool {
        let element = finishElement(missingEnd: true)
        guard titleEndsHere || element.localName != "title" else { return false }
        let end = element.localName == "a" ? element.contentStart : element.partEnd ?? position
        corrections.append((end..<end, "</\(element.name)>"))
        return true
    }

    /// Whether `element`, the innermost, is closed further on by a tag of its own, before the element around it is;
    /// nil when finding out takes too long. A closing tag of no open element is as wrong as the one before it, and is
    /// passed over.
    private mutating func isClosedAhead(_ element: Element) throws -> Bool? {
        try ImportCancellation.throwIfCancelled()
        var ahead = scanner
        var depth = 0
        var position = scanner.position
        while let tag = ahead.next() {
            readAhead += tag.bytes.upperBound - position + Self.costOfTag
            position = tag.bytes.upperBound
            guard readAhead <= Self.mostReadAhead else { return nil }
            switch tag.kind {
            case .closing where depth == 0:
                if open.contains(where: { $0.name == tag.name }) { return tag.name == element.name }
            case .closing:
                depth -= 1
            case .opening, .empty:
                let localName = ParserUtilities.stripNamespacePrefix(tag.name)
                if depth == 0, Self.parts.contains(localName) || !Self.canHold(localName, in: element) { return false }
                if tag.kind == .opening { depth += 1 }
            }
        }
        return false
    }

    /// Where, among the open elements, the innermost block is, if it can't hold the element `name`.
    private func lastIndexOfElement(thatCannotHold name: String) -> Int? {
        guard let index = open.lastIndex(where: { Self.isBlock($0.localName) }),
              !Self.canHold(name, in: open[index]) else { return nil }
        return index
    }

    private static func isBlock(_ name: String) -> Bool { lines.contains(name) || people.contains(name) || blocks.contains(name) }

    /// Whether `container`, a block, may hold the element `name`. A line of words holds no block, a title only paragraphs, a
    /// person only the parts of a name, and an annotation nothing that comes beside it. Any of them holds what is no block.
    private static func canHold(_ name: String, in container: Element) -> Bool {
        if container.localName == "annotation", besideAnnotation.contains(name) { return false }
        guard isBlock(name) else { return true }
        if container.localName == "title" { return ["p", "v", "empty-line"].contains(name) }
        if people.contains(container.localName) { return nameParts.contains(name) }
        return !lines.contains(container.localName) && !(name == "section" && container.endsAtNextSection)
    }
}

/// Reads the tags of a file of XML one after another, whether they fit together or not, and passes over all else.
struct XMLTagScanner {
    struct Tag {
        enum Kind { case opening, closing, empty }
        var kind: Kind
        /// The element's name, with its prefix.
        var name: String
        /// Where the tag stands, from its "<" to after its ">".
        var bytes: Range<Int>
    }

    let bytes: [UInt8]
    private(set) var position = 0
    /// Whether words stood between the tag read last and the one before it.
    private(set) var passedWords = false
    /// Whether the read ended at a "<" that begins no whole tag.
    private(set) var isUnclear = false

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The next tag; nil at the end of the file and at a "<" that begins no whole tag.
    mutating func next() -> Tag? {
        passedWords = false
        while !isUnclear, position < bytes.count {
            if bytes[position] != UInt8(ascii: "<") {
                if !Self.isWhitespace(bytes[position]) { passedWords = true }
                position += 1
            } else if passOtherMarkup() {
                continue
            } else if let tag = tag() {
                position = tag.bytes.upperBound
                return tag
            } else {
                isUnclear = true
            }
        }
        return nil
    }

    /// The tag that begins at the "<" here, or nil when it isn't whole: it holds another "<", or a closing one holds
    /// more than its name.
    private func tag() -> Tag? {
        let isClosing = position + 1 < bytes.count && bytes[position + 1] == UInt8(ascii: "/")
        let nameStart = position + (isClosing ? 2 : 1)
        guard let nameEnd = bytes[min(nameStart, bytes.count)...].firstIndex(where: { !Self.isPartOfName($0) }), nameEnd > nameStart
        else { return nil }
        var quote: UInt8?
        for index in nameEnd..<bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "<") || (isClosing && byte != UInt8(ascii: ">") && !Self.isWhitespace(byte)) { return nil }
            if let opened = quote {
                if byte == opened { quote = nil }
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                quote = byte
            } else if byte == UInt8(ascii: ">") {
                return Tag(
                    kind: isClosing ? .closing : bytes[index - 1] == UInt8(ascii: "/") ? .empty : .opening,
                    name: String(decoding: bytes[nameStart..<nameEnd], as: UTF8.self), bytes: position..<index + 1
                )
            }
        }
        return nil
    }

    /// Passes over the comment, the literal text, the instruction, or the declaration that begins here; false where none does.
    private mutating func passOtherMarkup() -> Bool {
        if starts(with: "<!--") {
            pass("-->")
        } else if starts(with: "<![CDATA[") {
            passedWords = true
            pass("]]>")
        } else if starts(with: "<?") {
            pass("?>")
        } else if starts(with: "<!") {
            pass(">")
        } else {
            return false
        }
        return true
    }

    // MARK: Signs that stand for themselves

    /// `bytes` with every "&" and "<" that stands for itself written as XML has it, and how many did: a "&" that begins no
    /// reference, as in "AT&T", and a "<" that can begin no tag, as in "3 < 5" (FU111). XML takes both for its own, in
    /// words and in an address alike, and an XML parser stops there. It stops as well at a name that only HTML gives a
    /// character, such as "&nbsp;", which a book converted from a web page may keep: the character's number stands there.
    static func escapingLoneSigns(in bytes: [UInt8]) -> (bytes: [UInt8], count: Int) {
        var scanner = XMLTagScanner(bytes: bytes)
        var escaped: [UInt8] = []
        var copied = 0, count = 0
        // What each name stands for, looked up once. No book has more than a few names; a file made of them isn't looked up whole.
        var characters: [String: String?] = [:]
        while scanner.position < bytes.count {
            let position = scanner.position
            var found: (length: Int, text: String)?
            switch bytes[position] {
            case UInt8(ascii: "&"):
                if let name = scanner.referenceName {
                    if characters[name] == nil { characters[name] = .some(characters.count < 300 ? references(forHTMLName: name) : nil) }
                    found = characters[name]?.map { (name.utf8.count + 2, $0) }
                } else {
                    found = (1, "&amp;")
                }
            case UInt8(ascii: "<"):
                if scanner.passOtherMarkup() { continue }
                if !scanner.mayBeginTag { found = (1, "&lt;") }
            default: break
            }
            if let found {
                escaped += bytes[copied..<position]
                escaped += Array(found.text.utf8)
                copied = position + found.length
                count += 1
            }
            scanner.position += 1
        }
        return count == 0 ? (bytes, 0) : (escaped + bytes[copied...], count)
    }

    /// The name or number, "#" and all, of the reference that the "&" here begins, known or not: a ";" follows either.
    private var referenceName: String? {
        var end = position + 1
        if end < bytes.count, bytes[end] == UInt8(ascii: "#") { end += 1 }
        let start = end
        while end < bytes.count, Self.isPartOfName(bytes[end]) { end += 1 }
        guard end > start, end < bytes.count, bytes[end] == UInt8(ascii: ";") else { return nil }
        return String(decoding: bytes[position + 1..<end], as: UTF8.self)
    }

    /// The characters that HTML gives `name`, each by its number, which an XML parser reads in any encoding; nil for a
    /// number, for one of the five names that XML has itself, and for a name that HTML doesn't know either.
    private static func references(forHTMLName name: String) -> String? {
        guard !name.hasPrefix("#"), !["amp", "lt", "gt", "quot", "apos"].contains(name),
              let text = try? MarkupGuard.parseBodyFragment("x&\(name);").body()?.getChildNodes().first as? TextNode
        else { return nil }
        // HTML leaves an unknown name as it stands, and reads "&notit;" as the "¬" of its beginning and the rest.
        let characters = text.getWholeText().unicodeScalars.dropFirst()
        guard characters.last != ";" else { return nil }
        return characters.map { "&#\($0.value);" }.joined()
    }

    /// Whether the "<" here may begin a tag: a "/" follows, or what a name may begin with. In a file that was cut off here,
    /// or that writes a letter in two bytes, it may as well.
    private var mayBeginTag: Bool {
        guard position + 1 < bytes.count else { return true }
        switch bytes[position + 1] {
        case UInt8(ascii: "/"), 0: return true
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."): return false
        case let next: return Self.isPartOfName(next)
        }
    }

    private func starts(with text: StaticString) -> Bool {
        position + text.utf8CodeUnitCount <= bytes.count
            && text.withUTF8Buffer { bytes[position..<position + $0.count].elementsEqual($0) }
    }

    /// Passes over everything up to and with the next `end`.
    private mutating func pass(_ end: StaticString) {
        while position < bytes.count, !starts(with: end) { position += 1 }
        position += end.utf8CodeUnitCount
        if position > bytes.count { isUnclear = true }
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// Whether `byte` may stand in an element's name; every letter past ASCII may.
    private static func isPartOfName(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: ":"), UInt8(ascii: "."), 0x80...0xFF:
            return true
        default:
            return false
        }
    }
}
