import Foundation

// TextMouth's own file, not SwiftReadability's (Vendor/SwiftReadability/README.md):
// what TextMouth's edits to the vendored finder call (FU23). The edits
// themselves are Scripts/vendor/swiftreadability/textmouth.patch, and
// research/READER-MODE-SPEED-2026-11-30.md says what each one saves.

// MARK: - An Element as a Key

/// An element as a dictionary's key: the element itself, by identity, kept
/// alive for as long as the entry is.
///
/// The finder keeps what it knows of an element (its score, its text's
/// length, the lengths of its links, whether its table holds data) in dictionaries.
/// It keyed them by `ObjectIdentifier`, an address, which is the element's
/// only while the element lives: the search removes elements and makes new
/// ones, a new one can be given a removed one's address, and it then read the
/// removed one's entry as its own. Which address a new element gets differs
/// from run to run, so the same page could give different articles (the
/// research, "The article that changed from run to run"). A key that holds
/// its element keeps the address taken.
struct ElementKey: Hashable {
    /// The element the entry is about.
    let element: Element

    /// The key for `element`.
    init(_ element: Element) {
        self.element = element
    }

    /// Two keys are equal when they name the same element, not two alike.
    static func == (left: ElementKey, right: ElementKey) -> Bool {
        left.element === right.element
    }

    /// Hashes the element's identity (SwiftSoup's own hash of an element
    /// writes out its whole HTML).
    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(element))
    }
}

// MARK: - The Finder's Work, Counted

/// How much work the finder did on one page, in the three steps that once
/// grew with the square of the page. The counts are for tests: each must
/// grow no faster than the page does (`ReaderModeWorkTests`).
public struct ReaderWork: Equatable, Sendable {
    /// The bytes of text the finder read out of the tree, counted every time
    /// it read them (`ProcessorBase.getInnerText`).
    public var textBytesRead = 0
    /// The nodes passed on the way from elements to their next sibling
    /// elements (`Element.nextElementSiblingFromHere`).
    public var siblingSteps = 0
    /// The child nodes SwiftSoup moved while runs of text
    /// and inline nodes were taken out of their divs and put back as
    /// paragraphs (`ArticleGrabber.putPhrasingContentIntoParagraphs`),
    /// counted at each removal, compaction and insertion as it is made.
    public var childNodesShifted = 0

    /// No work.
    public init() {}

    /// The work of two of the finder's parts together.
    static func + (left: ReaderWork, right: ReaderWork) -> ReaderWork {
        var sum = left
        sum.textBytesRead += right.textBytesRead
        sum.siblingSteps += right.siblingSteps
        sum.childNodesShifted += right.childNodesShifted
        return sum
    }
}

// MARK: - White Space

/// Whether `scalar` is white space: Unicode's White_Space property, which is
/// also the set ICU's `\s` matches (checked against NSRegularExpression on
/// every scalar, November 30, 2026). The six in ASCII (the tab, the four
/// line controls after it, and the space), and everything past U+3000, the
/// last of them, are answered without the Unicode tables, which took most of
/// the finder's time where it asked them of every character.
@inline(__always)
func isUnicodeWhiteSpace(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.isASCII { return scalar == " " || ("\t"..."\r").contains(scalar) }
    if scalar.value > 0x3000 { return false }
    return scalar.properties.isWhitespace
}

/// `text` with each run of two or more white space characters made one
/// space, and a single one left as it is: what Readability's `normalize`
/// pattern, `\s{2,}`, replaced through NSRegularExpression, which copied
/// every text the finder read to UTF-16 and back. Text without such a run
/// is returned as it is, not copied.
func joinedWhiteSpaceRuns(_ text: String) -> String {
    let scalars = text.unicodeScalars
    // Find the first run of two; most short texts have none.
    var runStart = scalars.startIndex
    var runLength = 0
    var index = scalars.startIndex
    while index < scalars.endIndex, runLength < 2 {
        if isUnicodeWhiteSpace(scalars[index]) {
            if runLength == 0 { runStart = index }
            runLength += 1
        } else {
            runLength = 0
        }
        scalars.formIndex(after: &index)
    }
    guard runLength == 2 else { return text }

    var joined = String()
    joined.reserveCapacity(text.utf8.count)
    joined.unicodeScalars.append(contentsOf: scalars[..<runStart])
    // The white space read since the last other character: how much, and its first character.
    var run = 0
    var first: Unicode.Scalar = " "
    /// Writes the run read so far: one character as it is, two or more as one space.
    func endRun() {
        if run == 1 {
            joined.unicodeScalars.append(first)
        } else if run > 1 {
            joined.unicodeScalars.append(" ")
        }
        run = 0
    }
    for scalar in scalars[runStart...] {
        if isUnicodeWhiteSpace(scalar) {
            if run == 0 { first = scalar }
            run += 1
        } else {
            endRun()
            joined.unicodeScalars.append(scalar)
        }
    }
    endRun()
    return joined
}

public extension ReaderArticle {
    /// `text` as the finder reads it to compare and measure it, each run of
    /// two or more white space characters made one space
    /// (`joinedWhiteSpaceRuns`): public for the tests that hold it to the
    /// regular expression it stands for.
    static func joiningWhiteSpaceRuns(in text: String) -> String {
        joinedWhiteSpaceRuns(text)
    }
}

// MARK: - Walking the Tree

extension Element {
    /// Compact the child list once after `putPhrasingContentIntoParagraphs`
    /// has moved all but blank text nodes into paragraphs. A text node's
    /// removal needs no change to the element indexes (`Node.removeChild`).
    /// Return the count of children that moved (FU36).
    func removeInterblockWhiteSpace() -> Int {
        guard let first = childNodes.firstIndex(where: { $0 is TextNode }) else { return 0 }
        childNodes.removeAll { child in
            guard child is TextNode else { return false }
            child.parentNode = nil
            return true
        }
        reindexChildren(first)
        markSourceDirty()
        bumpTextMutationVersion()
        return childNodes.count - first
    }

    /// The next sibling that is an element, or nil after the last one: what
    /// SwiftSoup's `nextElementSibling()` answers, found by walking on from
    /// this element's own place among its parent's nodes. SwiftSoup's lists
    /// every element child of the parent and searches the list for this one
    /// on each call, so a walk over a parent's children with it costs their
    /// number squared. `steps` grows by the nodes passed.
    func nextElementSiblingFromHere(steps: inout Int) -> Element? {
        var next = nextSibling()
        while let node = next {
            steps += 1
            if let element = node as? Element { return element }
            next = node.nextSibling()
        }
        return nil
    }

    /// The first child that is an element, without listing them all.
    func firstElementChild() -> Element? {
        for node in getChildNodes() {
            if let element = node as? Element { return element }
        }
        return nil
    }

    /// The element after this one in document order (Readability's
    /// `_getNextNode`, which the article grabber and the postprocessor each
    /// had a copy of): its first child element, unless `skippingChildren`;
    /// or else its next sibling element; or else the next sibling element of
    /// its nearest ancestor that has one. Nil at the end of the document.
    /// `steps` grows by the sibling nodes passed.
    func nextInDocumentOrder(skippingChildren: Bool, steps: inout Int) -> Element? {
        if !skippingChildren, let child = firstElementChild() { return child }
        var current: Element? = self
        while let element = current {
            if let next = element.nextElementSiblingFromHere(steps: &steps) { return next }
            current = element.parent()
        }
        return nil
    }
}
