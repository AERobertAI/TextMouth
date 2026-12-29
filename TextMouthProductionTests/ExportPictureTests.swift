import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

// MARK: - Pictures to Export

/// The smallest picture of each kind an export keeps: one pixel, a whole file of its kind.
enum ExportPictureFixtures {
    static let png = data("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")
    // Keep all nine bits of the clear code, pixel and end-of-information
    // code. A reader need not tolerate the last code being cut short.
    static let gif = data("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAICRAEAOw==")
    static let webP = data("UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")
    // The old header ended before any scan data. The export now checks
    // that a decoder can actually read each picture before copying it.
    static let jpeg = DrawnPictures.encoded(DrawnPictures.canvas(width: 1, height: 1), as: .jpeg) ?? Data()

    /// The bytes `text` writes in base64; none for text that is not base64, which no picture test passes with.
    private static func data(_ text: String) -> Data {
        Data(base64Encoded: text) ?? Data()
    }
}

/// A finder that has the pictures of a made-up book by their sources, numbers them as they are first met, and keeps
/// every place it was asked for.
final class PictureShelf {
    /// The pictures' files, by source.
    private let files: [String: Data]
    /// The sources of the pictures TextMouth found nothing to say of.
    private let undescribed: Set<String>
    /// The pictures handed out so far, by source.
    private var found: [String: ExportPicture] = [:]
    /// Every place asked for, in order.
    private(set) var places: [ExportPicturePlace] = []

    init(_ files: [String: Data], undescribed: Set<String> = []) {
        self.files = files
        self.undescribed = undescribed
    }

    /// The finder a walk is given.
    var finder: ExportPictureFinder {
        { [self] place in
            places.append(place)
            if let known = found[place.source] { return known }
            guard let bytes = files[place.source], let kind = ExportPictureKind(of: bytes) else { return nil }
            let picture = ExportPicture(
                number: found.count + 1, kind: kind, isStill: kind.isStill(in: bytes),
                isUndescribed: undescribed.contains(place.source), read: { bytes }
            )
            found[place.source] = picture
            return picture
        }
    }
}

// MARK: - The Tests

/// The kinds of picture an export keeps, and the pictures the walk of a book's content.md keeps for a writer that asks
/// (DR22): each a run of its own with its alternative text, at its place among the words; and that a walk with no
/// finder, or for a picture the finder does not have, reads as it always did.
final class ExportPictureTests: XCTestCase {

    // MARK: Helpers

    /// The document of `markdown`, with the pictures `shelf` has, for a book with no title.
    private func walk(
        _ markdown: String, _ shelf: PictureShelf?, options: ExportWalkOptions = .bookStructure
    ) throws -> ExportDocument {
        try ExportDocumentWalker.document(
            fromMarkdown: markdown, book: ExportBookDetails(title: ""), options: options, pictures: shelf?.finder
        )
    }

    /// A shelf with one picture, "tide.png".
    private func tideShelf() -> PictureShelf {
        PictureShelf(["tide.png": ExportPictureFixtures.png])
    }

    /// The first picture a shelf hands out, when it is a PNG.
    private let firstPNG = ExportPicture(number: 1, kind: .png, read: { nil })

    /// The run of the picture `firstPNG` with `words` as its alternative text.
    private func run(_ words: String, isEmphasis: Bool = false, link: String? = nil) -> ExportRun {
        ExportRun(words, isEmphasis: isEmphasis, link: link, picture: firstPNG)
    }

    // MARK: The Kinds

    /// Each kind is told by the picture's bytes, and has the media type and extension EPUB's readers know it by.
    func testEachKindIsToldByItsBytes() {
        let expected: [(bytes: Data, kind: ExportPictureKind, type: String, fileExtension: String)] = [
            (ExportPictureFixtures.jpeg, .jpeg, "image/jpeg", "jpg"),
            (ExportPictureFixtures.png, .png, "image/png", "png"),
            (ExportPictureFixtures.gif, .gif, "image/gif", "gif"),
            (ExportPictureFixtures.webP, .webP, "image/webp", "webp"),
        ]
        XCTAssertEqual(expected.count, ExportPictureKind.allCases.count, "every kind is here")
        for (bytes, kind, type, fileExtension) in expected {
            XCTAssertEqual(ExportPictureKind(of: bytes), kind)
            XCTAssertEqual(kind.mediaType, type)
            XCTAssertEqual(kind.fileExtension, fileExtension)
        }
    }

    /// What is no picture of these kinds has none: a BMP, a TIFF, a HEIC, a page, a sound in a RIFF file, a picture
    /// cut off inside its first bytes, and nothing at all.
    func testAnythingElseHasNoKind() {
        let others: [Data] = [
            Data("BM".utf8) + Data(count: 60),
            Data([0x49, 0x49, 0x2A, 0x00]) + Data(count: 60),
            Data([0, 0, 0, 0x18]) + Data("ftypheic".utf8) + Data(count: 60),
            Data("<html><body>Not found</body></html>".utf8),
            Data("RIFF".utf8) + Data(count: 4) + Data("WAVE".utf8),
            ExportPictureFixtures.png.prefix(7),
            ExportPictureFixtures.jpeg.prefix(2),
            Data(),
        ]
        for bytes in others {
            XCTAssertNil(ExportPictureKind(of: bytes), "\(bytes.count) bytes")
        }
    }

    /// The kind is read from the first byte of the data itself, wherever a slice of a longer one begins.
    func testASliceIsReadFromItsOwnStart() {
        let slice = (Data("before".utf8) + ExportPictureFixtures.gif).dropFirst(6)
        XCTAssertEqual(ExportPictureKind(of: slice), .gif)
        let png = (Data("before".utf8) + ExportPictureFixtures.png).dropFirst(6)
        XCTAssertTrue(ExportPictureKind.png.isStill(in: png))
    }

    /// Only a JPEG and a PNG that holds no animation are sure to stay still.
    func testOnlyAJPEGAndAPlainPNGAreSureToStayStill() throws {
        XCTAssertTrue(ExportPictureKind.jpeg.isStill(in: ExportPictureFixtures.jpeg))
        XCTAssertTrue(ExportPictureKind.png.isStill(in: ExportPictureFixtures.png))
        XCTAssertFalse(ExportPictureKind.gif.isStill(in: ExportPictureFixtures.gif))
        XCTAssertFalse(ExportPictureKind.webP.isStill(in: ExportPictureFixtures.webP))

        // An animated PNG has its animation's chunk before the first picture data; the same letters inside the data
        // are no chunk.
        let png = ExportPictureFixtures.png
        let pictureData = try XCTUnwrap(png.range(of: Data("IDAT".utf8)))
        let animated = png[..<pictureData.lowerBound] + Data("acTL".utf8) + png[pictureData.lowerBound...]
        XCTAssertFalse(ExportPictureKind.png.isStill(in: Data(animated)))
        let letters = png[..<pictureData.upperBound] + Data("acTL".utf8) + png[pictureData.upperBound...]
        XCTAssertTrue(ExportPictureKind.png.isStill(in: Data(letters)))
    }

    // MARK: A Picture Among the Words

    /// A picture is a run of its own at its place, with its alternative text, in the style and the link it stands in.
    /// The words around it are untouched, and the block's plain text is what it is without pictures.
    func testAPictureIsARunWithItsAlternativeText() throws {
        let markdown = "Before ![Tides by day](<tide.png>) after, *and ![again](<tide.png>)* "
            + "[![linked](<tide.png>)](https://example.com/)."
        let document = try walk(markdown, tideShelf())
        XCTAssertEqual(document.blocks, [.paragraph([
            ExportRun("Before "), run("Tides by day"), ExportRun(" after, "), ExportRun("and ", isEmphasis: true),
            run("again", isEmphasis: true), ExportRun(" "), run("linked", link: "https://example.com/"), ExportRun("."),
        ])])
        XCTAssertEqual(document.blocks.map(\.plainText), try walk(markdown, nil).blocks.map(\.plainText))
        XCTAssertEqual(document.pictureRuns.map(\.text), ["Tides by day", "again", "linked"])
    }

    /// Alternative text broken over lines is one line, with no white space at its ends.
    func testAlternativeTextIsOneLine() throws {
        let document = try walk("![ Tides\nby  \nday ](<tide.png>)", tideShelf())
        XCTAssertEqual(document.blocks, [.paragraph([run("Tides by day")])])
    }

    /// The computer's description is the picture's alternative text, as the listener hears it, and the marker after it
    /// adds nothing.
    func testADescriptionIsTheAlternativeText() throws {
        let marker = try XCTUnwrap(MarkdownPictureMarker(
            source: .machine, digest: String(repeating: "a", count: 64), text: "Image, described by the computer: A chart."
        ))
        let document = try walk(
            "![Image, described by the computer: A chart.](<tide.png>)\(marker.markdown)", tideShelf()
        )
        XCTAssertEqual(document.blocks, [.paragraph([run("Image, described by the computer: A chart.")])])
    }

    /// A picture inside a list, a quote, and a heading is found, in the order the book reads them.
    func testPicturesAreFoundAtAnyDepth() throws {
        let markdown = "# Head ![one](<tide.png>)\n\n- Item\n  - ![two](<tide.png>)\n\n> Quote ![three](<tide.png>)"
        let document = try walk(markdown, tideShelf())
        XCTAssertEqual(document.pictureRuns.map(\.text), ["one", "two", "three"])
        XCTAssertEqual(document.headings.map(\.plainText), ["Head one"], "a heading is named by its picture's words too")
    }

    // MARK: Pictures the Walk Does Not Keep

    /// A picture the finder does not have is its alternative text among the words, and one with none is nothing: the
    /// document is the one a walk with no finder makes.
    func testAPictureTheFinderDoesNotHaveIsItsWords() throws {
        let markdown = "Before ![Lost chart](<lost.png>) after.\n\n![](<lost.png>)\n\n# ![](<lost.png>)\n\nEnd."
        let shelf = tideShelf()
        XCTAssertEqual(try walk(markdown, shelf), try walk(markdown, nil))
        XCTAssertEqual(shelf.places.map(\.source), ["lost.png", "lost.png", "lost.png"], "each was asked for")
        XCTAssertEqual(try walk(markdown, nil).blocks, [
            .paragraph([ExportRun("Before Lost chart after.")]), .paragraph([ExportRun("End.")]),
        ])
    }

    /// A walk of the words alone never asks for a picture.
    func testAWalkOfTheWordsAloneAsksForNoPicture() throws {
        let shelf = tideShelf()
        let document = try walk("![Tides](<tide.png>)", shelf, options: .plain)
        XCTAssertEqual(document.blocks, [.paragraph([ExportRun("Tides")])])
        XCTAssertEqual(shelf.places, [])
    }

    /// A picture in a table's cell stays in it: that cell has runs, beside the text every cell has, with the page that
    /// starts there. A place the contents point at goes before the table, once, as from any cell.
    func testAPictureInATableCellStaysInIt() throws {
        let page = ExportPageBreak(label: "3", id: "page_1")
        let aside = MarkdownHeadingAnnotation(level: 2, text: "Aside").markdown
        let document = try walk(
            "| A | B |\n|---|---|\n| *See* ![Tides](<tide.png>)<!-- page: 3 -->\(aside) now | ![Lost](<lost.png>) |", tideShelf()
        )
        guard case .navigationTarget(let target)? = document.blocks.first else { return XCTFail("\(document.blocks)") }
        XCTAssertEqual(target.text, "Aside")
        XCTAssertEqual(Array(document.blocks.dropFirst()), [.table(ExportTable(
            rows: [["A", "B"], ["See Tides now", "Lost"]],
            hasHeaderRow: true,
            cellPages: [ExportCellPage(row: 1, column: 0, offset: 9, page: page)],
            pictureCells: [ExportPictureCell(row: 1, column: 0, runs: [
                ExportRun("See", isEmphasis: true), ExportRun(" "), run("Tides"), ExportRun("", pageBreak: page), ExportRun(" now"),
            ])]
        ))])
        XCTAssertEqual(document.pictureRuns, [run("Tides")])
    }

    /// Pictures with no words are enough to keep a table's head row, which is left out when it holds nothing; the rows
    /// then move up, and the pictures in them too.
    func testAHeadRowOfPicturesIsKeptAndPicturesMoveUpWithTheirRow() throws {
        let kept = try walk("| ![](<tide.png>) | |\n|---|---|\n| a | b |", tideShelf())
        XCTAssertEqual(kept.blocks, [.table(ExportTable(
            rows: [["", ""], ["a", "b"]], hasHeaderRow: true, pictureCells: [ExportPictureCell(row: 0, column: 0, runs: [run("")])]
        ))])
        let moved = try walk("| | |\n|---|---|\n| a | ![](<tide.png>) |", tideShelf())
        XCTAssertEqual(moved.blocks, [.table(ExportTable(
            rows: [["a", ""]], hasHeaderRow: false, pictureCells: [ExportPictureCell(row: 0, column: 1, runs: [run("")])]
        ))])
    }

    /// A picture inside another's alternative text is its words: an image has only one line of text.
    func testAPictureInsideAlternativeTextIsItsWords() throws {
        let shelf = tideShelf()
        let document = try walk("![outer ![inner](<other.png>) end](<tide.png>)", shelf)
        XCTAssertEqual(document.blocks, [.paragraph([run("outer inner end")])])
        XCTAssertEqual(shelf.places.map(\.source), ["tide.png"])
    }

    /// A chapter written as it is, for nesting too deeply, has no picture: its Markdown is its text.
    func testAChapterWrittenAsWrittenHasNoPicture() throws {
        let deep = String(repeating: "> ", count: MarkupGuard.Limits.standard.deepestNesting + 2)
        let document = try ExportDocumentWalker.document(
            fromMarkdown: deep + "![Tides](<tide.png>)", book: ExportBookDetails(title: ""), options: .bookStructure,
            pictures: tideShelf().finder, deepChapters: { _ in .writeAsWritten }
        )
        XCTAssertEqual(document.pictureRuns, [])
        XCTAssertTrue(document.blocks.map(\.plainText).joined().contains("![Tides](<tide.png>)"))
    }

    // MARK: Pictures with No Words

    /// A picture with no alternative text is kept, as a paragraph of its own where it stands alone, and as a run
    /// where it stands among words, whose white space beside it stays.
    func testAPictureWithNoWordsIsKept() throws {
        let document = try walk("![](<tide.png>)\n\nWords ![](<tide.png>)\n\n![](<tide.png>) more.", tideShelf())
        XCTAssertEqual(document.blocks, [
            .paragraph([run("")]),
            .paragraph([ExportRun("Words "), run("")]),
            .paragraph([run(""), ExportRun(" more.")]),
        ])
        XCTAssertEqual(document.blocks.map(\.holdsOnlyPictures), [true, false, false])
    }

    /// A heading that is only a picture with no words is no heading, which the contents could not name: the picture is
    /// a paragraph.
    func testAHeadingOfAPictureWithNoWordsIsAParagraph() throws {
        let document = try walk("## <!-- page: 7 -->![](<tide.png>)", tideShelf())
        XCTAssertEqual(document.blocks, [
            .pageBreak(ExportPageBreak(label: "7", id: "page_1")), .paragraph([run("")]),
        ])
    }

    /// Places beside a picture with no words stay the blocks they are without it, in their order, with the picture
    /// between them.
    func testPlacesBesideAPictureWithNoWordsStayBlocks() throws {
        let markdown = "**<!-- page: 1 -->** ![](<tide.png>) <!-- page: 2 --> ![](<tide.png>) ![](<tide.png>)"
        let document = try walk(markdown, tideShelf())
        XCTAssertEqual(document.blocks, [
            .pageBreak(ExportPageBreak(label: "1", id: "page_1")),
            .paragraph([run(""), ExportRun(" ")]),
            .pageBreak(ExportPageBreak(label: "2", id: "page_2")),
            .paragraph([run(""), ExportRun(" "), run("")]),
        ])
        XCTAssertEqual(
            document.blocks.filter { !$0.holdsOnlyPictures }, try walk(markdown, nil).blocks,
            "the pages are where they are without the pictures"
        )
    }

    /// The contents are the same with a picture that has no words as without it: a target before the picture and a
    /// heading after it are one place, and so are two targets with only the picture between them.
    func testAPictureWithNoWordsAddsNoContentsEntry() throws {
        let one = MarkdownHeadingAnnotation(level: 2, text: "One").markdown
        let two = MarkdownHeadingAnnotation(level: 2, text: "Two").markdown
        for markdown in [
            "\(one)\n\n![](<tide.png>)\n\n# Real\n\nWords.",
            "\(one)\n\n![](<tide.png>)\n\n\(two)\n\nWords.",
            "\(one)![](<tide.png>)\n\n# Real\n\nWords.",
        ] {
            let withPicture = ExportBlock.contentsItems(in: try walk(markdown, tideShelf()).blocks)
            let without = ExportBlock.contentsItems(in: try walk(markdown, nil).blocks)
            XCTAssertEqual(withPicture, without, markdown)
            XCTAssertEqual(withPicture.count, 1, markdown)
        }
    }

    // MARK: What the Finder Is Told

    /// The finder is told each picture's source as the book wrote it, its chapter, and how many chapters there are; a
    /// text with no chapter marker is one chapter.
    func testTheFinderIsToldTheSourceAndTheChapter() throws {
        let shelf = tideShelf()
        _ = try walk(
            "<!-- chapter: A -->\nWords.\n\n<!-- chapter: B -->\n![](<a \\<b\\>.png>)\n\n<!-- chapter: C -->\n![x](tide.png)", shelf
        )
        XCTAssertEqual(shelf.places, [
            ExportPicturePlace(source: "a <b>.png", chapter: 1, chapterCount: 3),
            ExportPicturePlace(source: "tide.png", chapter: 2, chapterCount: 3),
        ])
        let single = tideShelf()
        _ = try walk("![](<>)", single)
        XCTAssertEqual(single.places, [ExportPicturePlace(source: "", chapter: 0, chapterCount: 1)])
    }

    /// A place inside a picture's alternative text, which only a hand edit makes, is kept, before the picture.
    func testAPlaceInsideAlternativeTextIsKept() throws {
        let document = try walk("![Tides <!-- page: 3 -->by day](<tide.png>)", tideShelf())
        XCTAssertEqual(document.blocks, [
            .paragraph([ExportRun("", pageBreak: ExportPageBreak(label: "3", id: "page_1")), run("Tides by day")]),
        ])
    }
}
