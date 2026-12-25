import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// The marker content.md carries after a described picture
/// (`MarkdownPictureMarker`), what the reader's walk notes of each picture
/// (`Chapter.pictures`), and the writing of descriptions into a book's
/// Markdown (`PictureMarkdown`).
final class PictureMarkerTests: XCTestCase {
    /// A digest whose first sixteen digits a marker holds.
    private let digest = PictureFixtures.digest("3fa9c1d2e4b60718")

    /// The chapter `markdown` reads as, markers read, as a book's text is.
    private func chapter(_ markdown: String, readingMarkers: Bool = true) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: readingMarkers)
    }

    /// The words of `picture` in `chapter`'s text.
    private func words(of picture: PictureLine, in chapter: Chapter) -> String {
        let text = chapter.text as NSString
        let range = NSRange(location: picture.characterOffset, length: picture.length)
        guard range.location >= 0, NSMaxRange(range) <= text.length else { return "" }
        return text.substring(with: range)
    }

    // MARK: - The Marker

    /// A marker is written as one comment and read back as it was.
    func testAMarkerReadsBackAsItWasWritten() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "A chart."))

        XCTAssertEqual(marker.markdown, "<!-- picture: machine 3fa9c1d2e4b60718 \(MarkdownPictureMarker.check(of: "A chart.")) -->")
        XCTAssertEqual(MarkdownPictureMarker.decode(marker.markdown), marker)
        guard case .picture(let decoded)? = MarkdownMarker.decode(marker.markdown) else {
            return XCTFail("the marker is not one of content.md's markers")
        }
        XCTAssertEqual(decoded, marker)
        XCTAssertEqual(marker.digest.count, MarkdownPictureMarker.digestLength)
        XCTAssertEqual(marker.textCheck.count, MarkdownPictureMarker.checkLength)
    }

    /// Words the author gave take no marker, and a digest too short or not
    /// hexadecimal names no picture.
    func testNoMarkerIsMadeForTheAuthorOrABadDigest() {
        XCTAssertNil(MarkdownPictureMarker(source: .author, digest: digest, text: "x"))
        XCTAssertNil(MarkdownPictureMarker(source: .machine, digest: "3fa9", text: "x"))
        XCTAssertNil(MarkdownPictureMarker(source: .machine, digest: "ZZZZc1d2e4b60718aa", text: "x"))
    }

    /// Only the exact form is a marker, so a comment the book carried stays
    /// an ordinary comment.
    func testOnlyTheExactFormIsAMarker() {
        let comments = [
            "<!-- picture -->",
            "<!-- picture: author 3fa9c1d2e4b60718 5e1f9a2b -->",
            "<!-- picture: machine 3fa9c1d2e4b6 5e1f9a2b -->",
            "<!-- picture: machine 3FA9C1D2E4B60718 5e1f9a2b -->",
            "<!-- picture: machine 3fa9c1d2e4b60718 5e1f -->",
            "<!-- picture: machine  3fa9c1d2e4b60718 5e1f9a2b -->",
            "<!-- picture: machine 3fa9c1d2e4b60718 5e1f9a2b extra -->",
            "<!-- page: 12 -->",
            "picture: machine 3fa9c1d2e4b60718 5e1f9a2b",
        ]
        for comment in comments {
            XCTAssertNil(MarkdownPictureMarker.decode(comment), comment)
        }
        XCTAssertNotNil(MarkdownPictureMarker.decode("  <!-- picture: edited 3fa9c1d2e4b60718 5e1f9a2b -->\n"))
    }

    /// The check of a description's words ignores spacing and how an
    /// accented letter is composed, and changes with the words, which is
    /// how an edit is seen.
    func testTheCheckFollowsTheWordsNotTheirSpacing() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "Café  by the\nquay."))

        XCTAssertEqual(marker.readSource(ofText: " Cafe\u{301} by the quay. "), .machine)
        XCTAssertEqual(marker.readSource(ofText: "Café by the quay"), .edited)
        XCTAssertEqual(marker.readSource(ofText: ""), .edited)
    }

    // MARK: - What the Reader Notes

    /// The reader notes each picture that reads as words: the author's with
    /// no marker, and a described one by its marker. The marker adds no
    /// reading text, and a picture with no alternative text is not noted.
    func testTheReaderNotesEachPictureAndWhoWroteItsWords() throws {
        let line = "Image, described by the computer: A chart or diagram."
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: line))
        let described = "![" + MarkdownLiteral.escaped(line) + "](<fig.png>)" + marker.markdown
        let markdown = "See ![A small boat](<boat.png>) here.\n\n\(described)\n\n![](<rule.png>)\n\nAfter."

        let read = try chapter(markdown)

        XCTAssertEqual(read.text, "See A small boat here.\n\n\(line)\n\nAfter.")
        XCTAssertEqual(read.pictures.count, 2)
        let author = try XCTUnwrap(read.pictures.first)
        let machine = try XCTUnwrap(read.pictures.last)
        XCTAssertEqual(words(of: author, in: read), "A small boat")
        XCTAssertEqual(author.source, .author)
        XCTAssertNil(author.digest)
        XCTAssertEqual(words(of: machine, in: read), line)
        XCTAssertEqual(machine.source, .machine)
        XCTAssertEqual(machine.digest, "3fa9c1d2e4b60718")
        // The same text without the marker reads as the same words.
        XCTAssertEqual(try chapter(markdown.replacingOccurrences(of: marker.markdown, with: "")).text, read.text)
    }

    /// Words changed in Edit Text no longer match the marker's check, so
    /// they are read as the user's own, with no file rewritten; a marker
    /// that says "edited" reads so whatever the words.
    func testChangedWordsAreReadAsTheUsersOwn() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "A chart."))
        let editedMarker = try XCTUnwrap(MarkdownPictureMarker(source: .edited, digest: digest, text: "Sales by quarter."))

        let changed = try chapter("![Sales by quarter, rising.](<fig.png>)\(marker.markdown)")
        let kept = try chapter("![Sales by quarter.](<fig.png>)\(editedMarker.markdown)")

        XCTAssertEqual(changed.pictures.map(\.source), [.edited])
        XCTAssertEqual(changed.pictures.first?.digest, "3fa9c1d2e4b60718")
        XCTAssertEqual(kept.pictures.map(\.source), [.edited])
    }

    /// A reader that reads no markers (a Markdown file of the user's own)
    /// takes every picture's words for the author's.
    func testWithoutMarkersEveryPictureIsTheAuthors() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "A chart."))

        let read = try chapter("![A chart.](<fig.png>)\(marker.markdown)", readingMarkers: false)

        XCTAssertEqual(read.pictures.map(\.source), [.author])
        XCTAssertEqual(read.text, "A chart.")
    }

    /// A marker that follows no picture names none: after other words, or
    /// at the start of a line whose picture was deleted, where the words
    /// after it are still read.
    func testAMarkerWithoutItsPictureIsIgnored() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "A chart."))

        let afterWords = try chapter("![A chart.](<fig.png>) and more\(marker.markdown)")
        let alone = try chapter("Before.\n\n\(marker.markdown)Words that stay.\n\nAfter.")

        XCTAssertEqual(afterWords.pictures.map(\.source), [.author])
        XCTAssertEqual(alone.pictures, [])
        XCTAssertEqual(alone.text, "Before.\n\nWords that stay.\n\nAfter.")
    }

    /// A picture inside a link, and one inside a heading, is noted where
    /// its words stand.
    func testPicturesInsideOtherMarkdownAreNoted() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "A seal."))
        let picture = "![A seal\\.](<seal.png>)\(marker.markdown)"

        let linked = try chapter("Go [\(picture)](<https://example.org>) now.")
        let heading = try chapter("# \(picture) Crest\n\nBody.")

        for read in [linked, heading] {
            let noted = try XCTUnwrap(read.pictures.first, read.text)
            XCTAssertEqual(words(of: noted, in: read), "A seal.")
            XCTAssertEqual(noted.source, .machine)
        }
        XCTAssertEqual(heading.headings.first?.text, "A seal. Crest")
    }

    // MARK: - Finding Pictures in Markdown

    /// The images of a text are found as the converter writes them, with
    /// the source's escapes removed.
    func testImagesAreFoundAsTheConverterWritesThem() throws {
        let markdown = "One ![](<a b.png>) two ![Caf\\[e\\]](<img/x\\>y.png>)\n![ ](<c.png>)"

        let images = PictureMarkdown.images(in: markdown)

        XCTAssertEqual(images.map(\.destination), ["a b.png", "img/x>y.png", "c.png"])
        XCTAssertEqual(images.map(\.hasAlternativeText), [false, true, false])
        XCTAssertEqual(images.map(\.alternativeText), ["", "Caf\\[e\\]", " "])
        let first = try XCTUnwrap(images.first)
        let bytes = Array(markdown.utf8)
        XCTAssertLessThanOrEqual(first.range.upperBound, bytes.count)
        XCTAssertEqual(String(decoding: bytes[first.range], as: UTF8.self), "![](<a b.png>)")
    }

    /// Code is passed over, and so is anything that is not the converter's
    /// form: an escaped `!`, a source without angle brackets, and a nested
    /// bracket.
    func testCodeAndOtherFormsAreNotImages() {
        let markdown = """
        A span `![](<a.png>)` and \\![](<b.png>) and ![](c.png) and ![x [y]](<d.png>).

        ```
        ![](<e.png>)
        ```

        ~~~~
        ![](<f.png>)
        ~~~~

        Real ![](<g.png>) one.
        """

        XCTAssertEqual(PictureMarkdown.images(in: markdown).map(\.destination), ["g.png"])
    }

    // MARK: - Writing Descriptions

    /// A description is written as the alternative text of a picture that
    /// has none, with its marker after it; the author's alternative text
    /// and a picture nothing is known of stay exactly as they are.
    func testADescriptionIsWrittenOnlyWhereTheAuthorGaveNone() throws {
        let markdown = "![](<fig.png>)\n\n![Words the author gave](<fig.png>)\n\n![](<other.png>)"
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")

        let woven = PictureMarkdown.weaving(markdown) { $0 == "fig.png" ? description : nil }

        let marker = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: description.digest, text: description.line))
        XCTAssertEqual(
            woven,
            "![Image\\, described by the computer\\: A chart\\.](<fig.png>)\(marker.markdown)\n\n"
                + "![Words the author gave](<fig.png>)\n\n![](<other.png>)"
        )
        let read = try chapter(woven)
        XCTAssertEqual(read.pictures.map(\.source), [.machine, .author])
        XCTAssertEqual(read.text, "Image, described by the computer: A chart.\n\nWords the author gave")
    }

    /// Markdown with no picture to describe comes back as the same bytes,
    /// and a description with no words writes nothing.
    func testNothingIsWrittenWhereThereIsNothingToWrite() {
        let markdown = "Words ![Alt](<a.png>) and ![](<b.png>)."
        var empty = PictureFixtures.machine("3fa9c1d2e4b60718", "")
        empty.mark = ""

        XCTAssertEqual(PictureMarkdown.weaving(markdown) { _ in nil }, markdown)
        XCTAssertEqual(PictureMarkdown.weaving(markdown) { _ in empty }, markdown)
        XCTAssertEqual(PictureMarkdown.weaving("No pictures.") { _ in empty }, "No pictures.")
    }

    /// A description of any characters is read back as exactly its words,
    /// still the computer's: Markdown's own characters, quotation marks,
    /// accents, and other scripts change nothing.
    func testADescriptionOfAnyCharactersReadsBackAsItsWords() throws {
        let texts = [
            #"Rows: a, b; "c" [d] <e> & f_g *h* \ i | j ` k ~l~ #m (n) !o"#,
            "Text in the image: 100% — «prix» … ‘quoted’ don't -- e\u{301}te\u{301} 東京 مرحبا",
            "QR code: https://example.org/a-test-page?x=1&y=[2]#top",
            "<!-- picture: machine 3fa9c1d2e4b60718 5e1f9a2b -->",
        ]
        for text in texts {
            let description = PictureFixtures.machine("3fa9c1d2e4b60718", text)

            let read = try chapter(PictureMarkdown.weaving("Before ![](<p.png>) after.") { _ in description })

            let picture = try XCTUnwrap(read.pictures.first, text)
            XCTAssertEqual(read.pictures.count, 1, text)
            XCTAssertEqual(picture.source, .machine, text)
            XCTAssertEqual(
                words(of: picture, in: read).precomposedStringWithCanonicalMapping,
                description.line.precomposedStringWithCanonicalMapping,
                text
            )
        }
    }

    /// A description keeps a space from the words or the other picture beside
    /// it (B195): two with nothing between them ran together ("…a red
    /// boat.Image, described…"), and so did one and its caption. Emphasis, a
    /// link, a page, and a picture that isn't described are looked past. Left
    /// out of what is spoken, a description takes its spaces with it.
    func testADescriptionKeepsApartFromWhatStandsBesideIt() throws {
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")
        let line = description.line
        let page = MarkdownPageMarker(label: "7", ordinal: 7).markdown
        for (markdown, expected) in [
            ("![](<a.png>)![](<b.png>)", "\(line) \(line)"),
            ("![](<a.png>)![](<unknown.png>)\(page)![](<b.png>)", "\(line) \(line)"),
            ("Ferry![](<a.png>)leaves", "Ferry \(line) leaves"),
            ("Ferry ![](<a.png>) leaves", "Ferry \(line) leaves"),
            ("*Ferry*![](<a.png>)**leaves**", "Ferry \(line) leaves"),
            ("*Ferry![](<a.png>)leaves*", "Ferry \(line) leaves"),
            ("![](<a.png>)\(page)Figure 1", "\(line) Figure 1"),
            ("[Ferry](<a.xhtml>)[![](<a.png>)](<large.xhtml>)[leaves](<b.xhtml>)", "Ferry \(line) leaves"),
            ("[![](<unknown.png>)](<large.xhtml>)![](<a.png>)", line),
            ("![Pier](<p.png>)![](<a.png>)![Quay](<q.png>)", "Pier \(line) Quay"),
            ("The plan \\(![](<a.png>)\\), then", "The plan (\(line)), then"),
            ("東京![](<a.png>)港", "東京 \(line) 港"),
        ] {
            let markdown = "Quay.\n\n" + markdown

            let read = try chapter(PictureMarkdown.weaving(markdown) { $0 == "unknown.png" ? nil : description })

            XCTAssertEqual(read.text, "Quay.\n\n" + expected, markdown)
            let machine = read.pictures.filter { $0.source == .machine }
            XCTAssertEqual(
                machine.map { words(of: $0, in: read).trimmingCharacters(in: .whitespaces) },
                Array(repeating: line, count: expected.components(separatedBy: line).count - 1), markdown
            )
            let spoken = NSMutableString(string: read.text)
            for range in PictureLineFilter.silentRanges(of: read.pictures, under: .authorOnly).reversed() {
                spoken.deleteCharacters(in: NSRange(location: range.lowerBound, length: range.count))
            }
            XCTAssertEqual(
                (spoken as String).trimmingCharacters(in: .whitespacesAndNewlines), try chapter(markdown).text, markdown
            )
        }
    }

    /// A heading is one line of words, so a picture in it that has none keeps
    /// its place below the heading, where its description is then read
    /// (B195). It used to be lost, and nothing said so. A picture with the
    /// author's words is still words of the heading.
    func testAPictureInAHeadingIsAParagraphBelowIt() throws {
        let html = "<html><body><h1>Moorings <a href=\"large.xhtml\"><img src=\"plan.png\"/></a>"
            + "<img src=\"quay.png\" alt=\"and quays\"/></h1><p>The ferry berths here.</p>"
            + "<h2><img src=\"tides.png\" alt=\" \"/></h2><p>The flood runs north.</p></body></html>"

        let markdown = try HTMLToMarkdownConverter.convert(html)

        XCTAssertEqual(PictureMarkdown.images(in: markdown).map(\.destination), ["plan.png", "tides.png"], markdown)
        // A heading without words is an empty paragraph, as it was before.
        let plain = "Moorings and quays\n\nThe ferry berths here.\n\n\n\nThe flood runs north."
        XCTAssertEqual(try chapter(markdown).text, plain)
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")
        let read = try chapter(PictureMarkdown.weaving(markdown) { _ in description })
        XCTAssertEqual(
            read.text,
            "Moorings and quays\n\n\(description.line)\n\nThe ferry berths here.\n\n\n\n\(description.line)\n\nThe flood runs north."
        )
        XCTAssertEqual(read.headings.map(\.text), try chapter(markdown).headings.map(\.text), "a description names no section")
    }

    /// An export carries a described picture's words with their mark, as
    /// the text they are, and nothing of the marker: so every export, a
    /// braille file included, says the computer wrote them, as a braille
    /// display shows it in the reader.
    @MainActor
    func testAnExportCarriesTheDescriptionWithItsMark() throws {
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "A chart.")
        let markdown = "Before.\n\n" + PictureMarkdown.weaving("![](<fig.png>)") { _ in description }

        let document = try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: ""))

        let paragraphs: [String] = document.blocks.compactMap { block in
            if case .paragraph(let runs) = block { return runs.plainText }
            return nil
        }
        XCTAssertEqual(paragraphs, ["Before.", "Image, described by the computer: A chart."])
    }

    /// A description of several lines is written on one, since alternative
    /// text cannot hold a paragraph break.
    func testADescriptionOfSeveralLinesIsWrittenOnOne() throws {
        let description = PictureFixtures.machine("3fa9c1d2e4b60718", "First line.\n\nSecond   line.")

        let read = try chapter(PictureMarkdown.weaving("![](<p.png>)") { _ in description })

        XCTAssertEqual(read.text, "Image, described by the computer: First line. Second line.")
        XCTAssertEqual(read.pictures.map(\.source), [.machine])
    }
}
