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
/// length, its link density, whether its table holds data) in dictionaries.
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
    /// The child nodes SwiftSoup moved along one place while runs of text
    /// and inline nodes were taken out of their divs
    /// (`ArticleGrabber.putPhrasingContentIntoParagraphs`).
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
