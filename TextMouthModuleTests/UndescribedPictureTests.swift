import XCTest
@testable import TextMouthParsers

/// What a book says at a picture its author gave no description (FR62), and
/// which pictures stay silent: decoration, ornaments, and those that a
/// neighbour's note counts. Also what a web page's own marks make of a
/// picture, and that its file's name is no description (FU116).
final class UndescribedPictureTests: XCTestCase {
    /// The words of a note for `count` pictures.
    private static func words(_ count: Int) -> String {
        count == 1 ? "Image, no description." : "\(count) images, no descriptions."
    }

    private static let note = words(1)

    /// `markdown`, as a reader wrote it, with its notes.
    private func noted(_ markdown: String) -> String {
        PictureMarkdown.notingUndescribed(markdown, words: Self.words).markdown
    }

    /// What is read of `markdown` once it has its notes.
    private func heard(_ markdown: String) throws -> String {
        try MarkdownDocParser.parseChapter(markdown: noted(markdown), title: "").text
    }

    // MARK: - The Notes

    /// A late image can follow punctuation, even when its first mark
    /// combines with the opening bracket as a single Character.
    func testAPictureOpenerIsFoundAsBytes() {
        let prose = String(repeating: "¡Sí! [one](<one>) ", count: 100)
        XCTAssertTrue(PictureMarkdown.images(in: prose + "!").isEmpty)
        let images = PictureMarkdown.images(in: prose + "!![\u{301}](<a.png>)")
        XCTAssertEqual(images.map(\.destination), ["a.png"])
        XCTAssertEqual(images.map(\.alternativeText), ["\u{301}"])
        XCTAssertTrue(PictureMarkdown.notingUndescribed(prose + "![](<b.png>)", words: Self.words).wroteAny)
    }

    /// The note stands at the picture's place, as the words of a picture whose
    /// source is known, and the picture keeps its file.
    func testAPictureWithoutADescriptionSaysSo() throws {
        let markdown = noted("Before.\n\n![](<a.png>)\n\nAfter.")
        let marker = MarkdownPictureMarker.undescribed(count: 1, text: Self.note).markdown
        XCTAssertEqual(markdown, "Before.\n\n![\(MarkdownLiteral.escaped(Self.note))](<a.png>)\(marker)\n\nAfter.")
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text, "Before.\n\n\(Self.note)\n\nAfter.")
        XCTAssertEqual(chapter.pictures.map(\.source), [.undescribed])
        // A text with its notes gets no more of them.
        XCTAssertEqual(noted(markdown), markdown)
        XCTAssertTrue(PictureMarkdown.notingUndescribed("![](<a.png>)", words: Self.words).wroteAny)
        XCTAssertFalse(PictureMarkdown.notingUndescribed("![Pier](<a.png>)", words: Self.words).wroteAny)
    }

    /// Decoration says nothing, and the mark that a reader gives it is gone
    /// from the text that is kept. So is it from a text without notes, which
    /// is otherwise what the reader wrote.
    func testDecorationStaysSilentAndItsMarkIsNotKept() throws {
        let decoration = PictureMarkdown.image("", source: "rule.png", isDecoration: true)
        XCTAssertNotEqual(decoration, "![](<rule.png>)")
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: "One \(decoration)two.", title: "").text, "One two.")
        XCTAssertEqual(noted("One.\n\n\(decoration)\n\nTwo."), "One.\n\n![](<rule.png>)\n\nTwo.")
        let plain = PictureMarkdown.notingUndescribed("\(decoration) ![](<a.png>)", words: nil)
        XCTAssertEqual(plain.markdown, "![](<rule.png>) ![](<a.png>)")
        XCTAssertFalse(plain.wroteAny)
    }

    /// A picture file that the book shows three times or more, as between its
    /// scenes, is an ornament: hundreds of them say nothing. Shown twice it is
    /// a picture like any other.
    func testAnOrnamentStaysSilent() throws {
        let scenes = (0..<300).map { "Scene \($0).\n\n![](<flower.png>)" }.joined(separator: "\n\n")
        XCTAssertEqual(noted(scenes), scenes)
        XCTAssertEqual(try heard("![](<a.png>)\n\nOne.\n\n![](<a.png>)"), "\(Self.note)\n\nOne.\n\n\(Self.note)")
        // Pictures whose files nothing names are not taken for one file.
        let unnamed = [String](repeating: "![](<>)", count: 4).joined(separator: "\n\nWords.\n\n")
        XCTAssertEqual(try heard(unnamed).components(separatedBy: Self.note).count - 1, 4)
    }

    /// In a book of several texts an ornament is told by its file, not by its
    /// address: one address leads from each chapter's own folder to another
    /// picture, and one ornament has several addresses.
    func testAnOrnamentIsToldByItsFile() {
        let figure = "Words.\n\n![](<images/fig1.png>)", folders = ["one", "two", "three", "."]
        let figures = PictureMarkdown.notingUndescribed(in: [figure, figure, figure, figure], words: Self.words) {
            folders[$0] + "/" + $1
        }
        XCTAssertEqual(figures.texts, [String](repeating: noted(figure), count: 4))
        XCTAssertTrue(figures.wroteAny)

        let ornaments = ["![](<leaf.png>)", "![](<../leaf.png>)", "![](<./leaf.png>) ![](<a.png>)"]
        let scenes = PictureMarkdown.notingUndescribed(in: ornaments, words: Self.words) { $1.split(separator: "/").last.map(String.init) ?? "" }
        XCTAssertEqual(scenes.texts, Array(ornaments.prefix(2)) + ["![](<./leaf.png>) " + noted("![](<a.png>)")])
    }

    /// Pictures with nothing to read between them are said once, with their
    /// number: in a row, on lines of their own, in a list, in a table, and
    /// each a link. Words, a described picture, a page, and a chapter end the row.
    func testNeighboursAreSaidOnceWithTheirNumber() throws {
        let page = MarkdownPageMarker(label: "7", ordinal: 7).markdown
        for (markdown, counts) in [
            ("![](<a.png>)![](<b.png>)", [2]),
            ("![](<a.png>)\n\n![](<b.png>)\n\n![](<c.png>)", [3]),
            ("- ![](<a.png>)\n- ![](<b.png>)", [2]),
            ("| ![](<a.png>) | ![](<b.png>) |\n|---|---|\n| ![](<c.png>) | |", [3]),
            ("[![](<a.png>)](<a.xhtml>) [![](<b.png>)](<b.xhtml>)", [2]),
            ("![](<a.png>) and ![](<b.png>)", [1, 1]),
            ("![](<a.png>)![Pier](<p.png>)![](<b.png>)", [1, 1]),
            ("![](<a.png>)\n\n\(page)![](<b.png>)", [1, 1]),
            ("![](<a.png>)\n\n<!-- chapter: Two -->\n![](<b.png>)", [1, 1]),
            // Decoration between two pictures parts them no more than a space.
            ("![](<a.png>)\(PictureMarkdown.image("", source: "r.png", isDecoration: true))![](<b.png>)", [2]),
        ] {
            let text = noted(markdown)
            let markers = text.components(separatedBy: "<!-- picture: none ").dropFirst().compactMap { Int($0.prefix(16)) }
            XCTAssertEqual(markers, counts, text)
            let words = try MarkdownDocParser.parseChapter(markdown: text, title: "").text
            for count in Set(counts) { XCTAssertTrue(words.contains(Self.words(count)), words) }
        }
    }

    /// A space stands between a note and the words that touch the picture.
    func testANoteStandsApartFromTheWordsBesideIt() throws {
        for markdown in ["Ferry![](<a.png>)leaves", "Ferry ![](<a.png>) leaves", "*Ferry![](<a.png>)leaves*"] {
            XCTAssertEqual(try heard(markdown), "Ferry \(Self.note) leaves", markdown)
        }
    }

    // MARK: - What a Web Page Says of a Picture

    /// An empty alternative text, a role of presentation, and a size of a
    /// pixel say that a picture is decoration. No alternative text, or only
    /// the name of the picture's file, says nothing of it. The direct reader
    /// of a page says no file's name either.
    func testAWebPagesMarksDecideWhatIsDecoration() throws {
        for (attributes, isDecoration) in [
            ("", false), ("alt=\"boat.png\"", false), ("alt=\" images/Boat%201.JPG \"", false), ("width=\"300\" height=\"3\"", false),
            ("alt=\"\"", true), ("alt=\" \"", true), ("role=\"presentation\"", true), ("role=\"none\"", true),
            ("width=\"1\" height=\"1\"", true), ("height=\"1px\"", true),
        ] {
            let html = "<html><body><p>One</p><p><img src=\"boat.png\" \(attributes)></p><p>two.</p></body></html>"
            let markdown = try HTMLToMarkdownConverter.convert(html)
            XCTAssertEqual(PictureMarkdown.images(in: markdown).map(\.isDecoration), [isDecoration], attributes)
            XCTAssertEqual(try heard(markdown), isDecoration ? "One\n\ntwo." : "One\n\n\(Self.note)\n\ntwo.", attributes)
        }
        let described = try HTMLToMarkdownConverter.convert("<p><img src=\"boat.png\" alt=\"The file boat.png on a desk\"></p>")
        XCTAssertEqual(try heard(described), "The file boat.png on a desk")
    }

    /// Several words that end in a file's name are the author's own, unless
    /// they name the picture's own file, however the address writes it. One
    /// word and a path are a file's name wherever they stand. Chinese and
    /// Japanese write a sentence as one word.
    func testWordsThatEndInAFileNameAreTheAuthors() {
        let address = "../images/Harbour%20at-night.jpg?w=300#top"
        for (words, isFileName) in [
            ("The button that saves report.png", false), ("Dialog: Save as report.png", false), ("Example of a .gif", false),
            ("Fig. 3.png explained", false), ("map.of.europe", false), ("港の写真を保存するボタンreport.png", false), (".png", false),
            ("harbour at night.jpg", true), ("Harbour_at_night.JPG", true), ("report.png", true), ("Fig.3.webp", true), ("лодка.avif", true),
            ("C:\\My Pictures\\Red boat.png", true), ("images/Red boat.png", true), ("Red boat.png", false),
        ] {
            XCTAssertEqual(PictureMarkdown.isPictureFileName(words, at: address), isFileName, words)
        }
        // An office document names no file: there the name is Word's own, unless no file can have it.
        for (words, isFileName) in [("Red boat.png", true), ("Dialog: Save as report.png", false), ("Example of a .gif", false)] {
            XCTAssertEqual(PictureMarkdown.isPictureFileName(words), isFileName, words)
        }
    }

    /// So is a page's icon, inside something it hides from screen readers.
    func testAPictureInsideSomethingHiddenIsDecoration() throws {
        let page = "<p>One</p><p><span aria-hidden=\"true\"><b><img src=\"icon.png\"></b></span></p><p>two.</p>"
        XCTAssertEqual(try heard(try HTMLToMarkdownConverter.convert(page)), "One\n\ntwo.")
    }

    /// A picture whose alternative text says nothing has the label or the
    /// title that a screen reader reads instead, unless its author calls it
    /// decoration, or that too is only its file's name.
    func testALabelOrATitleDescribesAPicture() throws {
        for (attributes, words) in [
            ("title=\"A quay\"", "A quay"), ("aria-label=\" A  pier \" title=\"A quay\"", "A pier"),
            ("alt=\"boat.png\" title=\"A boat\"", "A boat"), ("alt=\"A buoy\" title=\"A boat\"", "A buoy"),
            ("title=\"boat.png\"", Self.note), ("alt=\"\" title=\"A boat\"", ""), ("aria-hidden=\"true\" title=\"A boat\"", ""),
        ] {
            let html = "<html><body><p><img src=\"boat.png\" \(attributes)></p></body></html>"
            XCTAssertEqual(try heard(HTMLToMarkdownConverter.convert(html)), words, attributes)
        }
    }

    /// A text without pages, which the launch compares with the stored one and
    /// a web page's reload with the page it had, is what it was before the
    /// notes: file names stand in it, and nothing is called decoration.
    func testATextWithoutPagesIsTheTextOfBefore() throws {
        let html = "<html><body><h1>One <img src=\"r.png\"></h1><p><img src=\"boat.png\" alt=\"boat.png\"> <img src=\"q.png\" alt=\"\">"
            + "<img src=\"t.png\" title=\"A quay\"></p></body></html>"
        XCTAssertEqual(
            try HTMLToMarkdownConverter.convert(html, includesPages: false),
            "# One\n\n![](<r.png>)\n\n![boat\\.png](<boat.png>) ![](<q.png>)![](<t.png>)"
        )
    }

    /// A feed's item gets no note, and no mark of decoration stays in it.
    func testAFeedsItemHasNoNoteAndNoMark() throws {
        let item = try XCTUnwrap(FeedTextConverter.read(html: "<p>One.</p><p><img src=\"a.png\" alt=\"\"><img src=\"b.png\"></p>"))
        XCTAssertEqual(item.markdown, "One\\.\n\n![](<a.png>)![](<b.png>)")
        XCTAssertEqual(item.plainText, "One.")
    }

    /// An old Kindle book gives its pictures numbers and no address: the one it
    /// shows time after time is an ornament there too.
    func testAnOldKindleBooksOrnamentIsSilent() throws {
        let scene = "<p>Words.</p><p><img recindex=\"00007\"></p>"
        let html = "<html><body>" + scene + scene + scene + "<p>End.</p><p><img recindex=\"00008\"></p></body></html>"
        let markdown = try HTMLToMarkdownConverter.convert(html)
        XCTAssertEqual(PictureMarkdown.images(in: markdown).map(\.destination), Array(repeating: "recindex:00007", count: 3) + ["recindex:00008"])
        XCTAssertEqual(try heard(markdown).components(separatedBy: Self.note).count, 2)
        // The text the launch compares with an older one has no such address.
        let plain = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        XCTAssertFalse(plain.contains("recindex"), plain)
    }

    /// In a heading, a picture's file name is no word of its label, and the
    /// picture says below it that it has no description, though nothing names
    /// its file, as in rich text.
    func testAFileNameIsNoWordOfAHeading() throws {
        for picture in ["src=\"plan.png\" alt=\"plan.png\"", "src=\"\""] {
            let markdown = try HTMLToMarkdownConverter.convert("<h1>Moorings <img \(picture)></h1><p>Words.</p>")
            let chapter = try MarkdownDocParser.parseChapter(markdown: noted(markdown), title: "", includeNavigationHeadings: true)
            XCTAssertEqual(chapter.text, "Moorings\n\n\(Self.note)\n\nWords.", picture)
            XCTAssertEqual(chapter.headings.map(\.text), ["Moorings"], picture)
        }
    }

    /// A contents entry that names the picture above a heading makes no second
    /// row beside that heading's, as when the picture was silent. An entry for
    /// a picture with no heading right below has its own, as has one above a
    /// described picture.
    func testANoteDoesNotPartAContentsEntryFromItsHeading() throws {
        let entry = MarkdownHeadingAnnotation(level: 1, text: "Tides, from the contents").markdown
        let chart = MarkdownHeadingAnnotation(level: 1, text: "Chart").markdown
        for (markdown, rows) in [
            ("\(entry)\n\n![](<a.png>)\n\n# Tides\n\nWords.", ["Tides"]),
            ("Before.\n\n\(entry)\n\n![](<a.png>)\n\n![](<b.png>)\n\n# Tides\n\n![](<c.png>)", ["Tides"]),
            ("\(chart)\n\n![](<a.png>)\n\nWords.\n\n# Tides", ["Chart", "Tides"]),
            ("\(chart)\n\n![](<a.png>)\n\n\(entry)\n\n![](<b.png>)\n\n# Tides", ["Chart", "Tides"]),
            ("\(entry)\n\n![Pier](<a.png>)\n\n# Tides", ["Tides, from the contents", "Tides"]),
        ] {
            let chapter = try MarkdownDocParser.parseChapter(markdown: noted(markdown), title: "", includeNavigationHeadings: true)
            XCTAssertEqual(chapter.headings.map(\.text), rows, markdown)
        }
    }

    // MARK: - An Office Document's Pictures

    /// What an office reader makes of a picture without words: nothing for a
    /// shape that shows no picture, and a picture without a description, with
    /// its file where one is named, for one that does. A drawing with any
    /// description is described.
    func testAnOfficePictureWithoutWordsIsAPictureStill() {
        XCTAssertEqual(PictureMarkdown.words(description: "", title: nil), "")
        XCTAssertEqual(PictureMarkdown.words(description: "A boat", picture: "rId4"), "A boat")
        let named = PictureMarkdown.words(description: "boat.png", picture: "a & b.png")
        let unnamed = PictureMarkdown.words(description: nil, picture: "")
        XCTAssertEqual([named, unnamed, "A boat", ""].map(PictureMarkdown.isUnsaid(_:)), [true, true, false, false])
        XCTAssertEqual([named, unnamed].map(PictureMarkdown.image(of:)), ["![](<a & b.png>)", "![](<>)"])
        XCTAssertEqual(PictureMarkdown.element(named), "<img src=\"a &amp; b.png\">")
        XCTAssertEqual(PictureMarkdown.unrepeated([unnamed, named, named, ""]), [unnamed, named])
        XCTAssertEqual(PictureMarkdown.unrepeated([unnamed, "A boat", named]), ["A boat"])
        // The digit has a page with nothing else count as one with words (FU117).
        XCTAssertTrue(unnamed.unicodeScalars.contains(where: PageBreakMarkup.isCounted(_:)))
    }

    // MARK: - A Stored Text

    /// Which stored texts a newer reader gives other words, so that their
    /// books are read again: those with a silent picture, or with a file's name.
    func testAStoredTextTellsWhetherItMayLackNotes() {
        for (markdown, mayLack) in [
            ("No pictures.", false), ("![Pier](<a.png>)", false), (noted("![](<a.png>)"), false),
            ("Words ![](<a.png>)", true), ("![a\\.png](<a.png>)", true), ("![The file a\\.png on a desk](<a.png>)", false),
            ("![Red boat\\.png](<img/red-boat.png>)", true), ("![Save as red boat\\.png](<red-boat.png>)", false),
        ] {
            XCTAssertEqual(PictureMarkdown.mayLackNotes(markdown), mayLack, markdown)
        }
    }

    /// A chapter of notes alone holds nothing to read, so that a scan without
    /// a word is refused as before; one word beside them is something.
    func testNotesAreNoTextOfTheBooksOwn() throws {
        for (markdown, holdsText) in [
            ("![](<a.png>)", false), ("![](<a.png>)\n\n# ![](<b.png>)\n\n![](<c.png>)", false), (" ", false),
            ("![](<a.png>)\n\nAfter.", true), ("Before.\n\n![](<a.png>)", true), ("![Pier](<a.png>)", true),
        ] {
            let chapter = try MarkdownDocParser.parseChapter(markdown: noted(markdown), title: "", includeNavigationHeadings: true)
            XCTAssertEqual(chapter.holdsText, holdsText, markdown)
        }
    }

    /// The count of a book's pictures: every one with words or a note, a note
    /// by its number, and none of the silent ones. Words the user wrote over a
    /// note describe the picture; the computer's that it found nothing don't.
    func testTheCountOfABooksPictures() throws {
        let digest = String(repeating: "a", count: 64)
        let machine = try XCTUnwrap(MarkdownPictureMarker(source: .machine, digest: digest, text: "Image."))
        let markdown = noted("""
            ![Pier](<p.png>)

            ![](<a.png>)![](<b.png>)

            Words. ![](<c.png>)

            \(PictureMarkdown.image("", source: "rule.png", isDecoration: true))

            ![Image\\.](<d.png>)\(machine.markdown)
            """)
        XCTAssertEqual(
            PictureMarkdown.count(in: markdown, wordless: []),
            PictureMarkdown.Count(all: 5, undescribed: 3, hasNotes: true, hasSilent: true)
        )
        XCTAssertEqual(PictureMarkdown.count(in: markdown, wordless: [digest]).undescribed, 4)
        let edited = markdown.replacingOccurrences(of: MarkdownLiteral.escaped(Self.note), with: "A red buoy")
        XCTAssertNotEqual(edited, markdown)
        XCTAssertEqual(
            PictureMarkdown.count(in: edited, wordless: []),
            PictureMarkdown.Count(all: 5, undescribed: 2, hasNotes: true, hasSilent: true)
        )
        XCTAssertEqual(PictureMarkdown.count(in: "Words.", wordless: []), PictureMarkdown.Count())
    }
}
