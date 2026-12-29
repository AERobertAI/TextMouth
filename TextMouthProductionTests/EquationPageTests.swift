import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The same generated page and offset map go to WebKit on both platforms.
/// The host has no book open and never speaks.
@MainActor
final class EquationPageTests: XCTestCase {
    /// The slash in "a/b" is one UTF-16 unit. In WebKit it is a fraction
    /// bar, with no character of its own.
    private func page(range: Range<Int>? = nil) throws -> FormattedChapter {
        let html = "<p>See <math><mfrac><mi>a</mi><mi>b</mi></mfrac></math> now.</p>"
        let markdown = try HTMLToMarkdownConverter.convert(html)
        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown)
        XCTAssertEqual(parsed.chapter.text, "See a/b now.")
        return try XCTUnwrap(FormattedMarkdownWriter.write(parsed.chapter, structure: parsed.structure, range: range))
    }

    /// A window through a fraction shows just the requested words, even
    /// if the other end of the fraction falls in a different part.
    func testAWindowCuttingTheFractionKeepsItsText() throws {
        for range in [0..<6, 5..<12] {
            let part = try page(range: range)
            XCTAssertFalse(part.html.contains("<math "))
            XCTAssertTrue(part.html.contains(range.lowerBound == 0 ? "a/" : "/b"))
        }
        let whole = try page()
        XCTAssertTrue(whole.html.contains("<mfrac><mi>a</mi><mi>b</mi></mfrac>"))
        XCTAssertFalse(whole.html.contains("<!-- math:"))
        XCTAssertEqual(whole.scriptMap, [0, 12])
    }

    /// A footnote immediately after a formula is silent. Both its
    /// destination and the second formula use the chapter's UTF-16 map.
    func testEquationAndNoteKeepTheSameMapAndExport() throws {
        let fraction = try HTMLToMarkdownConverter.convert("<p><math><mfrac><mi>a</mi><mi>b</mi></mfrac></math></p>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = "🧮 \(fraction)[^unit] now.\n\n[^unit]: Use \(fraction)."
        let first = "🧮 a/b now."
        let body = first + "\n\n"
        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: source)
        XCTAssertEqual(parsed.chapter.text, body + "Use a/b.")
        XCTAssertEqual(parsed.structure.equations.keys.sorted(), ["🧮 a/b".utf16.count, (body + "Use a/b").utf16.count])
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(parsed.chapter, structure: parsed.structure))
        XCTAssertEqual(page.notes[1], MarkdownStructure.Note(offset: body.utf16.count))
        XCTAssertEqual(page.scriptMap, [0, first.utf16.count, body.utf16.count, "Use a/b.".utf16.count])
        XCTAssertTrue(page.html.contains("data-tm-note=\"1\""))
        let document = try ExportDocumentWalker.document(fromMarkdown: source, book: ExportBookDetails(title: "Ratios"))
        let html = try HTMLExportWriter.page(of: document)
        for output in [page.html, html] {
            XCTAssertEqual(output.components(separatedBy: "<mfrac>").count, 3, output)
            XCTAssertFalse(output.contains("[^unit]"), output)
            XCTAssertFalse(output.contains("<!-- math:"), output)
        }
        let markdown = try MarkdownExportWriter.markdown(of: document)
        XCTAssertFalse(markdown.contains("<!-- math:"), markdown)
        XCTAssertTrue(try MarkdownDocParser.parseChapter(markdown: markdown).text.contains("Use a/b"), markdown)
    }

    /// A selection for export takes the reading of a whole formula,
    /// no silent note number and only the selected part of the prose.
    /// Selecting only a denominator must still give that one letter.
    func testSelectionKeepsDivisionAndOmitsTheAdjacentNoteNumber() async throws {
        let math = try HTMLToMarkdownConverter.convert("<p><math><mfrac><mi>a</mi><mi>b</mi></mfrac></math></p>")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: "Use \(math)[^n] now.\n\n[^n]: Details.")
        let page = try XCTUnwrap(FormattedMarkdownWriter.write(parsed.chapter, structure: parsed.structure))
        let view = FormattedTextPage(rules: await FormattedTextLockdown.ruleList.value)
        defer { view.takeDown() }
        guard await view.load(page.html) else { return XCTFail("WebKit could not load the page") }
        let words = await view.script("""
            if (!textmouth.setup(map).ok) { return []; }
            const block = document.getElementById('b0');
            const denominator = block?.querySelector('mfrac > mi:last-child');
            const selection = window.getSelection();
            if (!denominator || !selection || !block.querySelector('a[data-tm-note]')) { return []; }
            selection.selectAllChildren(block);
            const whole = textmouth.selectedWords().trim();
            selection.setBaseAndExtent(block.firstChild, 1, block.lastChild, 3);
            const partial = textmouth.selectedWords();
            const unchanged = selection.anchorOffset === 1 && selection.focusOffset === 3;
            selection.selectAllChildren(denominator);
            const bottom = textmouth.selectedWords().trim();
            selection.removeAllRanges();
            return [whole, partial, bottom, unchanged ? 'same' : 'changed', textmouth.selectedWords()];
            """, ["map": page.scriptMap]) as? [String]
        XCTAssertEqual(words, ["Use a/b now.", "se a/b no", "b", "same", ""])
    }

    /// A publisher's page lacks the comment and may lack alttext too.
    /// Use the actual selected element, leaving the book's DOM alone.
    func testSelectionOnAnOriginalPageKeepsTheFraction() async throws {
        let read = try await wordsSelected(in: "<p>Use \(Self.fraction) now.</p>")
        XCTAssertEqual(read, "Use a/b now.")
    }

    /// Pages as publishers write them: lines broken anywhere, a formula
    /// inside a word or in brackets, its source in TeX beside it, blocks
    /// without white space between them, and more than one paragraph.
    func testSelectionOnAPublishersPageKeepsItsSpacesAndParagraphs() async throws {
        let read = try await wordsSelected(in: """
            <p>The <math><mi>n</mi></math>th
              term (\(Self.fraction)) is
              <math><semantics><mrow><mi>x</mi><mo>\u{2062}</mo><mi>y</mi></mrow>
              <annotation encoding="application/x-tex">x y</annotation></semantics></math>
              \(Self.fraction).</p>
            <p>\(Self.fraction) ends</p><div>here \(Self.fraction)</div><div>And here.</div>
            """)
        XCTAssertEqual(read, "The nth term (a/b) is xy a/b.\n\na/b ends\n\nhere a/b And here.")
    }

    /// The simplest formula whose parts WebKit's own words separate.
    private static let fraction = "<math><mfrac><mi>a</mi><mi>b</mi></mfrac></math>"

    /// What Export would speak of everything selected on a book's own page
    /// made of `source`, checking that the page and the selection stay.
    private func wordsSelected(in source: String) async throws -> String? {
        let view = FormattedTextPage(rules: await FormattedTextLockdown.ruleList.value)
        defer { view.takeDown() }
        guard await view.load(source) else {
            XCTFail("WebKit could not load the publisher's page")
            return nil
        }
        // One word on the page's first block is enough to set it up.
        let reply = await view.script("""
            const page = textmouth.prepare({style:true, css:'', name:'Ratios', picture:'', footnote:''});
            let length = 0;
            page.texts.forEach((text, i) => {
              if (i && page.blocks[i - 1] !== page.blocks[i]) { length++; }
              length += text.length;
            });
            if (!textmouth.setupAligned([0,3,0,3], [0,0,12], length, false, [-1,-1], {}).ok) { return null; }
            const selection = getSelection();
            selection.selectAllChildren(document.body);
            const original = document.body.innerHTML;
            const ends = [selection.focusNode, selection.focusOffset];
            const result = textmouth.selectedWords();
            const stays = document.body.innerHTML === original
              && selection.focusNode === ends[0] && selection.focusOffset === ends[1];
            return stays ? result : null;
            """)
        if let pieces = reply as? [String] { return Equation.readingOfSelection(pieces)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        // If WebKit already supplied the bar, its selection suffices.
        return (reply as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Setup would refuse this block if it counted MathML text nodes.
    /// Selecting the slash selects the whole fraction, and the following
    /// word stays where it was. Math remains native and unhidden.
    func testWebKitKeepsNativeMathAndFollowsTheNextWord() async throws {
        let written = try page()
        let view = FormattedTextPage(rules: await FormattedTextLockdown.ruleList.value)
        defer { view.takeDown() }
        guard await view.load(written.html) else { return XCTFail("WebKit could not load the page") }
        let state = await view.script("""
            const result = textmouth.setup(map);
            if (!result.ok) { return result; }
            // The iPhone can treat simple paragraphs as one swipe. A
            // paragraph containing mathematics must stay navigable.
            result.combined = textmouth.tellOfSwipes(true);
            const fraction = document.querySelector('math > mfrac');
            result.native = fraction?.namespaceURI === 'http://www.w3.org/1998/Math/MathML'
                && !fraction.closest('[aria-hidden="true"],[role="text"]') && fraction.children.length === 2;
            textmouth.show(0, 12, 5, 6, false, false);
            const first = textmouth.state(true);
            textmouth.show(0, 12, 8, 11, false, false);
            return {...result, texts: first.texts, paints: first.paints,
                    fraction: first.word, after: textmouth.state(false).word};
            """, ["map": written.scriptMap]) as? [String: Any]
        XCTAssertEqual(state?["ok"] as? Bool, true)
        XCTAssertEqual(state?["native"] as? Bool, true)
        XCTAssertEqual(state?["combined"] as? Int, 0)
        XCTAssertEqual(state?["texts"] as? [String], ["See a/b now."])
        if state?["paints"] as? Bool == true {
            XCTAssertEqual(state?["fraction"] as? [String], ["ab"])
            XCTAssertEqual(state?["after"] as? [String], ["now"])
        }
    }
}
