import Foundation
import TextMouthBase

/// Puts right the closing tags of a FictionBook that isn't well-formed XML (FU84). Many are made by hand, and one wrong
/// closing tag stops an XML parser, though the text around it is whole.
///
/// Only closing tags are added, exchanged, or taken out, so no word of the file can be lost or read twice. Where the
/// tags leave open what a stretch of the text is, nothing is put right, and the file is refused as damaged.
struct FictionBookTags {
    /// The elements a FictionBook holds directly in its root, and nowhere else.
    private static let parts: Set<String> = ["description", "body", "binary"]
    /// The elements that hold words and styles, and no other block.
    private static let paragraphs: Set<String> = ["p", "v", "subtitle", "text-author"]
    /// The other elements of the text that are blocks.
    private static let blocks: Set<String> = [
        "section", "title", "epigraph", "annotation", "cite", "poem", "stanza", "table", "tr", "empty-line",
    ]
    /// The most tags read ahead of wrong ones, all together, so that a file made of wrong tags takes seconds at most.
    private static let mostTagsAhead = 1_000_000

    /// An element that is open where the read is.
    private struct Element {
        /// Its name as the file writes it, and without a prefix.
        var name: String
        var localName: String
        /// Where its opening tag ends.
        var contentStart: Int
    }

    private var scanner: XMLTagScanner
    /// The elements open now, from the root.
    private var open: [Element] = []
    /// Each closing tag put in, taken out, or exchanged: the bytes it replaces, and what stands there instead.
    private var corrections: [(bytes: Range<Int>, tag: String)] = []
    private var tagsAhead = 0

    private init(_ data: Data) {
        scanner = XMLTagScanner(bytes: Array(data))
    }

    /// `data` with its closing tags put right, and how many were. Nil when none of them is wrong, and where it isn't
    /// clear what the file means: it ends inside an element, holds a tag that is none, a title without an end, or
    /// something between its bodies.
    /// - Throws: `ImportCancelled`.
    static func mended(_ data: Data) throws -> (data: Data, corrections: Int)? {
        var tags = FictionBookTags(data)
        guard try tags.read(), !tags.corrections.isEmpty else { return nil }
        var mended = Data()
        var copied = data.startIndex
        for correction in tags.corrections.sortedStably(by: { $0.bytes.lowerBound < $1.bytes.lowerBound }) {
            mended.append(data[copied..<data.startIndex + correction.bytes.lowerBound])
            mended.append(Data(correction.tag.utf8))
            copied = data.startIndex + correction.bytes.upperBound
        }
        mended.append(data[copied...])
        return (mended, tags.corrections.count)
    }

    /// Reads every tag and notes what is wrong with the closing ones; false where that isn't clear.
    private mutating func read() throws -> Bool {
        var count = 0
        while let tag = scanner.next() {
            count += 1
            if count.isMultiple(of: 4_096) { try ImportCancellation.throwIfCancelled() }
            // The reader passes over words that lie in no part of the book.
            if open.count == 1, scanner.passedWords { return false }
            guard tag.kind == .closing ? close(tag) : begin(tag), open.count <= PortableXMLDocument.maximumDepth else { return false }
            if open.isEmpty { break }
        }
        // Something after the root's end is no part of the book.
        return open.isEmpty && scanner.next() == nil && !scanner.isUnclear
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
        } else if Self.isBlock(localName) {
            while let ended = lastIndexOfElement(thatCannotHold: localName) {
                while open.count > ended {
                    guard endInnermost(at: tag.bytes.lowerBound, titleEndsHere: true) else { return false }
                }
            }
        }
        if tag.kind == .opening {
            open.append(Element(name: tag.name, localName: localName, contentStart: tag.bytes.upperBound))
        }
        return true
    }

    /// Ends the element that `tag` closes, with those inside it that are still open. A closing tag of no open element is
    /// the innermost one's, mistyped, unless that one's own follows: then it closes nothing.
    private mutating func close(_ tag: XMLTagScanner.Tag) -> Bool {
        guard let innermost = open.last else { return false }
        if open.contains(where: { $0.name == tag.name }) {
            while let last = open.last, last.name != tag.name {
                guard endInnermost(at: tag.bytes.lowerBound) else { return false }
            }
            open.removeLast()
        } else if let isClosed = isClosedAhead(innermost) {
            corrections.append((tag.bytes, isClosed ? "" : "</\(innermost.name)>"))
            if !isClosed { open.removeLast() }
        } else {
            return false
        }
        return true
    }

    /// Puts in the closing tag that the innermost element lacks, at `position`. False for a title, unless `titleEndsHere`:
    /// the paragraphs after it look like its own. A link ends where it began, since words the file doesn't say are its
    /// own may be taken for a note's mark and left out.
    private mutating func endInnermost(at position: Int, titleEndsHere: Bool = false) -> Bool {
        let element = open.removeLast()
        guard titleEndsHere || element.localName != "title" else { return false }
        let end = element.localName == "a" ? element.contentStart : position
        corrections.append((end..<end, "</\(element.name)>"))
        return true
    }

    /// Whether `element`, the innermost, is closed further on by a tag of its own, before the element around it is;
    /// nil when finding out takes too long. A closing tag of no open element is as wrong as the one before it, and is
    /// passed over.
    private mutating func isClosedAhead(_ element: Element) -> Bool? {
        var ahead = scanner
        var depth = 0
        while let tag = ahead.next() {
            tagsAhead += 1
            guard tagsAhead <= Self.mostTagsAhead else { return nil }
            switch tag.kind {
            case .closing where depth == 0:
                if open.contains(where: { $0.name == tag.name }) { return tag.name == element.name }
            case .closing:
                depth -= 1
            case .opening, .empty:
                let localName = ParserUtilities.stripNamespacePrefix(tag.name)
                if depth == 0, Self.isBlock(localName), !Self.canHold(localName, in: element.localName) { return false }
                if tag.kind == .opening { depth += 1 }
            }
        }
        return false
    }

    /// Where, among the open elements, the innermost block is, if it can't hold the block `name`.
    private func lastIndexOfElement(thatCannotHold name: String) -> Int? {
        guard let index = open.lastIndex(where: { Self.isBlock($0.localName) }),
              !Self.canHold(name, in: open[index].localName) else { return nil }
        return index
    }

    private static func isBlock(_ name: String) -> Bool { paragraphs.contains(name) || blocks.contains(name) }

    /// Whether the element `container` may hold the block `name`: a paragraph holds none, and a title only paragraphs.
    private static func canHold(_ name: String, in container: String) -> Bool {
        if container == "title" { return ["p", "v", "empty-line"].contains(name) }
        return !paragraphs.contains(container)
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
    private var position = 0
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
            } else if starts(with: "<!--") {
                pass("-->")
            } else if starts(with: "<![CDATA[") {
                passedWords = true
                pass("]]>")
            } else if starts(with: "<?") {
                pass("?>")
            } else if starts(with: "<!") {
                pass(">")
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
