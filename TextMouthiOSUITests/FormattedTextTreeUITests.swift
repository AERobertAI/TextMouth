import XCTest

/// The accessibility tree of the iPhone's Formatted Text, read through `XCUIElement` (FU42): the headings with their levels, the
/// link, the list, the table, and the picture's description are there, in the book's order. VoiceOver is not
/// turned on; `FormattedTreeSample` says what this cannot ask.
final class FormattedTextTreeUITests: TextMouthUITestCase {
    /// Opens the sample book as formatted text and checks what the web view's tree holds.
    func testTheTreeHoldsTheBooksParts() throws {
        let app = try launchIntoTheReader(sendingBookAt: FormattedTreeSample.path)
        try showFormattedText(in: app)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: Self.patience), "No web view:\n\(app.debugDescription)")

        let elements = try FormattedTreeSample.elements(below: web)
        print("FORMATTED_TREE iphone\n\(FormattedTreeSample.described(elements))")
        FormattedTreeSample.assertHoldsTheBook(elements)
    }

    /// FMT66 was first visible here. Ask WebKit for a named link and the
    /// note's words, including a check that neither label is read literally.
    func testAMarkdownFootnoteHasItsOwnLinkInTheTree() throws {
        let text = "A line with a note\\.[^smith]\n\n[^smith]: The note has its own words."
        let book = try writeFileToSend(named: "Footnote Sample.md", data: Data(text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try showFormattedText(in: app)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.links["Footnote 1"].waitForExistence(timeout: Self.patience), app.debugDescription)
        let elements = try FormattedTreeSample.elements(below: web)
        let tree = FormattedTreeSample.described(elements)
        XCTAssertNotNil(FormattedTreeSample.index(of: "The note has its own words.", in: elements), tree)
        XCTAssertNil(FormattedTreeSample.index(of: "[^smith]", in: elements), tree)

        // The same book in Edit Text keeps the typed label, definition
        // and even the unnecessary escape before the stop.
        openTheTextEditor(in: app)
        let editor = textView(in: app)
        XCTAssertEqual(editor.value as? String, text)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(editor.disappears(within: Self.patience), app.debugDescription)
    }
}
