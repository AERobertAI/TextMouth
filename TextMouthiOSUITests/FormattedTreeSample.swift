import XCTest

/// The book that the tree tests of Formatted Text read (FU42), with the words they look for. The iPhone's test
/// (`FormattedTextTreeUITests`) and the Mac's (`FormattedTextTreeMacUITests`, whose project the runner generates)
/// both compile this file, so that the two read one book and ask for one set of things.
///
/// Neither test turns VoiceOver on: they read the accessibility tree through `XCUIElement`'s snapshot, which
/// shows each element's kind, label, value, and title. It shows no relation between elements, so what only
/// VoiceOver computes from one (a list's "2 of 5", a table cell's column name) and the page's language cannot be
/// asked this way; the lists' items and the table's cells are asked for in their order.
enum FormattedTreeSample {
    /// The book's title, which is its file's name.
    static let title = "FormattedTreeSample"

    /// The book's two headings with their levels.
    static let headings = [(words: "Tree Sample Title", level: "1"), (words: "Second Heading", level: "2")]

    /// The words of the link.
    static let link = "a linked word"

    /// The list's five items, in order.
    static let listItems = ["One apple", "Two pears", "Three plums", "Four figs", "Five dates"]

    /// The table's header cells and its row, in reading order.
    static let tableCells = ["Name", "Port", "Ada", "22"]

    /// The picture's description.
    static let pictureDescription = "A picture of a boat"

    /// The book itself, a Markdown file of the repository. The tests run on the machine that holds the checkout (the
    /// iPhone's in its simulator), so they can read it, and the Mac's script hands its path to the Mac's test.
    static let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TestData/\(title).md").path

    /// Every element below `element`, depth first in the tree's order, from one snapshot.
    @MainActor
    static func elements(below element: XCUIElement) throws -> [any XCUIElementSnapshot] {
        elements(from: try element.snapshot())
    }

    /// `snapshot` and every element below it, in the same order.
    @MainActor
    static func elements(from snapshot: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        var found: [any XCUIElementSnapshot] = []
        var stack = [snapshot]
        while let snapshot = stack.popLast() {
            found.append(snapshot)
            // Pushed last child first, so the first child is read next.
            stack.append(contentsOf: snapshot.children.reversed())
        }
        return found
    }

    /// The words a snapshot carries: its label, value, and title, those that are not empty. A heading's value is its level,
    /// as words on the iPhone and as a number on the Mac.
    @MainActor
    static func words(of snapshot: any XCUIElementSnapshot) -> [String] {
        let value = snapshot.value as? String ?? (snapshot.value as? NSNumber)?.stringValue ?? ""
        return [snapshot.label, value, snapshot.title].filter { !$0.isEmpty }
    }

    /// One line for each element, so that a failed run shows what the tree held.
    @MainActor
    static func described(_ elements: [any XCUIElementSnapshot]) -> String {
        elements.map { "type \($0.elementType.rawValue): \(words(of: $0).joined(separator: " / "))" }
            .joined(separator: "\n")
    }

    /// Where `words` first appears in `elements`, or nil.
    @MainActor
    static func index(of words: String, in elements: [any XCUIElementSnapshot]) -> Int? {
        elements.firstIndex { self.words(of: $0).contains { $0.contains(words) } }
    }

    /// Checks what the tree must hold on either platform: every part's words, in the book's order, the headings with
    /// their levels as their values, and the link as a link.
    @MainActor
    static func assertHoldsTheBook(_ elements: [any XCUIElementSnapshot], file: StaticString = #filePath, line: UInt = #line) {
        let tree = described(elements)
        let parts = headings.map(\.words) + listItems + tableCells + [pictureDescription]
        for part in parts {
            XCTAssertNotNil(index(of: part, in: elements), "No element says \(part):\n\(tree)", file: file, line: line)
        }
        for heading in headings {
            XCTAssertTrue(
                elements.contains {
                    words(of: $0).contains(heading.level) && words(of: $0).contains { $0.contains(heading.words) }
                },
                "No heading \(heading.words) of level \(heading.level):\n\(tree)", file: file, line: line
            )
        }
        XCTAssertTrue(
            elements.contains { $0.elementType == .link && words(of: $0).contains { $0.contains(link) } },
            "No link says \(link):\n\(tree)", file: file, line: line
        )
        // The list's items and the table's cells are read in their order.
        for ordered in [listItems, tableCells] {
            let places = ordered.compactMap { index(of: $0, in: elements) }
            XCTAssertEqual(places, places.sorted(), "\(ordered) are not in order:\n\(tree)", file: file, line: line)
        }
    }
}
