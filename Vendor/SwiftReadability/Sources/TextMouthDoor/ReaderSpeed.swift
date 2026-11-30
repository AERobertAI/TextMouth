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
