import CoreGraphics
import XCTest
@testable import TextMouthParsers

/// The order the words of a comic's page are read in (DR14): panel by panel
/// and balloon by balloon, from the right in a manga, and a page that is no
/// comic's as it always was. The pages are drawn, and their lines come from
/// the drawing, so no test here needs Vision.
final class ComicPageTests: XCTestCase {
    /// A balloon to draw: its words, its lines apart by "/", and its middle.
    private typealias Balloon = (words: String, x: CGFloat, y: CGFloat)

    // MARK: - Fixtures

    /// The four panels of a page of 360 by 540 pixels, two on each tier, with
    /// `gap` pixels between them, of which their borders take three.
    private func fourPanels(gap: CGFloat = 12) -> [CGRect] {
        let width = ((320 - gap) / 2).rounded(.down), height = ((500 - gap) / 2).rounded(.down)
        return [(0, 0), (1, 0), (0, 1), (1, 1)].map { (column: CGFloat, row: CGFloat) in
            CGRect(x: 20 + column * (width + gap), y: 20 + row * (height + gap), width: width, height: height)
        }
    }

    /// A balloon in each of those panels: on the first tier the one on the
    /// right is far higher than the other, and on the second the one on the
    /// left, so that read by their height alone they come in the wrong order,
    /// from whichever side the comic is read.
    private let oneInEach: [Balloon] = [
        ("WHERE IS/THE FERRY?", 95, 190), ("IT LEFT/AT NOON", 270, 80), ("THEN WE/MUST WAIT", 95, 330), ("OR WALK/AROUND", 270, 450)
    ]

    /// The words of `oneInEach`, in the order of the story.
    private let conversation = ["WHERE IS THE FERRY?", "IT LEFT AT NOON", "THEN WE MUST WAIT", "OR WALK AROUND"]

    /// Two panels one above the other, and the balloons of those and of a tall
    /// panel to their right, whose balloon stands higher than the second's.
    private let stack = [CGRect(x: 20, y: 20, width: 162, height: 240), CGRect(x: 20, y: 272, width: 162, height: 248)]
    private let besideATallPanel: [Balloon] = [("FIRST", 95, 90), ("SECOND", 95, 340), ("LAST", 268, 120)]

    /// `page` with `balloons` drawn on it, their lines in the order text
    /// recognition gives them.
    private func lines(of balloons: [Balloon], on page: DrawnPage) -> [RecognizedTextLine] {
        RecognizedTextLine.inReadingOrder(balloons.flatMap { balloon in
            page.balloon(balloon.words.split(separator: "/").map(String.init), x: balloon.x, y: balloon.y)
        })
    }

    /// `lines` in boxes that reach past the print, as text recognition's may.
    private func inLooseBoxes(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        lines.map { line in
            let over = 0.4 * line.normalizedBounds.height
            return RecognizedTextLine(text: line.text, normalizedBounds: line.normalizedBounds.insetBy(dx: -over, dy: -over))
        }
    }

    /// The balloons read of `page` once `balloons` are drawn on it, each as
    /// one line of words; nil when it is taken for no comic's page.
    private func read(
        _ balloons: [Balloon], on page: DrawnPage, reading direction: ComicPage.Direction = .leftToRight
    ) throws -> [String]? {
        let lines = lines(of: balloons, on: page)
        return ComicPage.paragraphs(of: lines, on: try page.picture(), reading: direction)?.map { $0.joined(separator: " ") }
    }

    /// An empty page of `width` by `height` pixels with `panels` on it.
    private func page(
        _ panels: [CGRect], width: Int = 360, height: Int = 540, paper: CGFloat = 1, turnedBy degrees: CGFloat = 0
    ) throws -> DrawnPage {
        let page = try DrawnPage(width: width, height: height, paper: paper, turnedBy: degrees)
        for panel in panels { page.panel(panel) }
        return page
    }

    // MARK: - Panels

    /// The panels of a tier are read before the next tier, each balloon whole;
    /// from the right in a manga, whose lines are still read from the left.
    func testPanelsAreReadTierByTierFromTheComicsSide() throws {
        XCTAssertEqual(try read(oneInEach, on: page(fourPanels())), conversation)
        XCTAssertEqual(
            try read(oneInEach, on: page(fourPanels()), reading: .rightToLeft),
            ["IT LEFT AT NOON", "WHERE IS THE FERRY?", "OR WALK AROUND", "THEN WE MUST WAIT"]
        )
    }

    /// Panels one above the other beside a tall one are read before the panel
    /// that follows them, and after the one they follow.
    func testPanelsBesideATallOneAreReadTogether() throws {
        let panels = stack + [CGRect(x: 194, y: 20, width: 146, height: 500)]
        XCTAssertEqual(try read(besideATallPanel, on: page(panels)), ["FIRST", "SECOND", "LAST"])
        XCTAssertEqual(try read(besideATallPanel, on: page(panels), reading: .rightToLeft), ["LAST", "FIRST", "SECOND"])
    }

    /// A white panel that runs off the page is no gap: not where its border is
    /// broken, nor where the white between a printer's dots reaches the page's
    /// edge.
    func testAWhitePanelIsNoGap() throws {
        let tall = CGRect(x: 194, y: -4, width: 170, height: 548)
        let broken = try page(stack), dotted = try page(stack)
        for page in [broken, dotted] { page.panel(tall, ground: 1) }
        broken.gap(from: CGPoint(x: 190, y: 300.5), to: CGPoint(x: 200, y: 300.5), width: 1)
        dotted.drawScreen(in: tall.insetBy(dx: 3, dy: 3))

        XCTAssertEqual(try read(besideATallPanel, on: broken), ["FIRST", "SECOND", "LAST"], "a broken border")
        XCTAssertEqual(try read(besideATallPanel, on: dotted), ["FIRST", "SECOND", "LAST"], "a printer's dots")
    }

    /// Panels without a word among them change nothing: the gaps of the tiers
    /// that have some are found all the same.
    func testPanelsWithoutWordsArePassedOver() throws {
        let panels = [
            CGRect(x: 20, y: 20, width: 100, height: 240), CGRect(x: 132, y: 20, width: 208, height: 240),
            CGRect(x: 20, y: 272, width: 208, height: 248), CGRect(x: 240, y: 272, width: 100, height: 248)
        ]
        let balloons: [Balloon] = [("LOW", 70, 180), ("HIGH", 230, 60), ("MIDDLE", 230, 120)]

        XCTAssertEqual(try read(balloons, on: page(panels)), ["LOW", "HIGH", "MIDDLE"])
    }

    /// The gaps are found on a page that leans, on black paper, where they are
    /// only a few pixels wide, and where panels run off the page.
    func testGapsAreFoundOnEveryKindOfPage() throws {
        XCTAssertEqual(try read(oneInEach, on: page(fourPanels(), turnedBy: 2)), conversation, "a page that leans")
        XCTAssertEqual(try read(oneInEach, on: page(fourPanels(), paper: 0)), conversation, "black paper")
        XCTAssertEqual(try read(oneInEach, on: page(fourPanels(gap: 5))), conversation, "narrow gaps")
        // White panels, too, whose ground is the paper's colour.
        let offThePage = try DrawnPage(width: 360, height: 540)
        for corner in [(0, 0), (184, 0), (0, 274), (184, 274)] {
            offThePage.panel(CGRect(x: corner.0 - 4, y: corner.1 - 4, width: 180, height: 270), ground: 1)
        }
        XCTAssertEqual(try read(oneInEach, on: offThePage), conversation, "panels that run off the page")
    }

    /// A tier's gap is followed where the panels of one column end a little
    /// lower than those of the other, and through a balloon that lies across.
    func testAGapIsFollowedPastAStepAndABalloon() throws {
        var panels = fourPanels()
        panels[0].size.height += 12
        panels[2] = CGRect(x: panels[2].minX, y: panels[2].minY + 12, width: panels[2].width, height: panels[2].height - 12)
        XCTAssertEqual(try read(oneInEach, on: page(panels)), conversation, "a step")

        var balloons = oneInEach
        balloons[3].y = 285
        XCTAssertEqual(try read(balloons, on: page(fourPanels())), conversation, "a balloon across the gap")
    }

    /// A gap that slants steeply is followed: the panel above it is read
    /// first, though the balloon below it stands higher.
    func testASlantedGapIsFollowed() throws {
        let page = try page([CGRect(x: 20, y: 20, width: 320, height: 500)])
        page.gap(from: CGPoint(x: 0, y: 380), to: CGPoint(x: 360, y: 160), width: 12)
        XCTAssertEqual(try read([("FIRST", 80, 290), ("SECOND", 285, 265)], on: page), ["FIRST", "SECOND"])
    }

    /// A balloon high in the last panel of a tier, and over its border, is not
    /// read before the tier's first panels: the way that would part it from
    /// them, along the gap above and down through it, is no gap.
    func testABalloonHighInItsPanelWaitsForItsTurn() throws {
        let panels = [20, 130, 240].map { CGRect(x: $0, y: 272, width: 98, height: 248) } + [CGRect(x: 20, y: 20, width: 318, height: 240)]
        let balloons: [Balloon] = [("ABOVE", 180, 80), ("ONE", 70, 400), ("TWO", 180, 420), ("THREE", 318, 300)]
        XCTAssertEqual(try read(balloons, on: page(panels)), ["ABOVE", "ONE", "TWO", "THREE"])
    }

    /// Beside a long speech stands a short reply, as high as its first line,
    /// in a panel without a border: the reply is read second, though a way
    /// between the two parts them as a gap between tiers does.
    func testAReplyBesideASpeechIsReadAfterIt() throws {
        let panel = [CGRect(x: 20, y: 272, width: 320, height: 248)]
        let balloons: [Balloon] = [("ALL THE WAY/FROM THE PIER/TO THE OLD/HARBOUR WALL", 90, 130), ("WHY?", 280, 104), ("BECAUSE", 180, 330)]
        let speech = "ALL THE WAY FROM THE PIER TO THE OLD HARBOUR WALL"
        XCTAssertEqual(try read(balloons, on: page(panel)), [speech, "WHY?", "BECAUSE"])
        XCTAssertEqual(try read(balloons, on: page(panel), reading: .rightToLeft), ["WHY?", speech, "BECAUSE"])
    }

    /// The balloons of a panel are not parted by a way through them that goes
    /// on along a gap further down, though a drawing breaks out of the panel
    /// into the gap below it.
    func testBalloonsAreNotPartedAlongAGapBelowTheirPanel() throws {
        let page = try page([
            CGRect(x: 20, y: 20, width: 320, height: 120), CGRect(x: 20, y: 152, width: 154, height: 368), CGRect(x: 186, y: 152, width: 154, height: 368)
        ])
        page.panel(CGRect(x: 40, y: 120, width: 50, height: 50), ground: 0.5)
        let balloons: [Balloon] = [("IS THE LAST/FERRY GONE?", 220, 54), ("LONG AGO,/I FEAR SO", 140, 106)]
        XCTAssertEqual(try read(balloons, on: page), ["IS THE LAST FERRY GONE?", "LONG AGO, I FEAR SO"])
    }

    /// Two pages in one picture are read one after the other, though their
    /// tiers stand side by side; from the right in a manga.
    func testTwoPagesInOnePictureAreReadOneAfterTheOther() throws {
        let tiers = [20, 380].flatMap { (x: CGFloat) in
            [CGRect(x: x, y: 20, width: 320, height: 240), CGRect(x: x, y: 272, width: 320, height: 248)]
        }
        let balloons: [Balloon] = [("ONE", 100, 90), ("TWO", 200, 340), ("THREE", 480, 80), ("FOUR", 560, 330)]

        XCTAssertEqual(try read(balloons, on: page(tiers, width: 720)), ["ONE", "TWO", "THREE", "FOUR"])
        XCTAssertEqual(try read(balloons, on: page(tiers, width: 720), reading: .rightToLeft), ["THREE", "FOUR", "ONE", "TWO"])
    }

    /// One page wider than high is no two pages: its panels are read tier by
    /// tier, though a gap runs down its middle.
    func testAWidePageIsReadTierByTier() throws {
        let panels = [(20, 20), (276, 20), (20, 186), (276, 186)].map { CGRect(x: $0.0, y: $0.1, width: 244, height: 154) }
        let balloons: [Balloon] = [("ONE", 140, 140), ("TWO", 400, 60), ("THREE", 140, 220), ("FOUR", 400, 300)]
        XCTAssertEqual(try read(balloons, on: page(panels, width: 540, height: 360)), ["ONE", "TWO", "THREE", "FOUR"])
    }

    // MARK: - Balloons

    /// The lines of balloons side by side in one panel are not mixed, and the
    /// balloons of a panel are read from its top, those at one height from the
    /// comic's side.
    func testBalloonsOfOnePanelAreReadWhole() throws {
        let panel = [CGRect(x: 20, y: 20, width: 320, height: 500)]
        let balloons: [Balloon] = [
            ("GOOD MORNING/HARBOUR MASTER/IS IT LATE?", 100, 80), ("ONLY BY/AN HOUR/OR TWO", 260, 92), ("THEN I SHALL/SIT DOWN", 120, 200)
        ]

        XCTAssertEqual(
            try read(balloons, on: page(panel)),
            ["GOOD MORNING HARBOUR MASTER IS IT LATE?", "ONLY BY AN HOUR OR TWO", "THEN I SHALL SIT DOWN"]
        )
        XCTAssertEqual(
            try read(balloons, on: page(panel), reading: .rightToLeft),
            ["ONLY BY AN HOUR OR TWO", "GOOD MORNING HARBOUR MASTER IS IT LATE?", "THEN I SHALL SIT DOWN"]
        )
    }

    /// The lines of a balloon in Japanese run on as one, a word divided
    /// between two of them too, however short the balloon makes them (B159).
    /// Beside another script a line stays a line, read apart from the next.
    func testABalloonsLinesOfJapaneseRunOn() throws {
        let page = try page([CGRect(x: 20, y: 20, width: 320, height: 500)])
        let lines = lines(of: [("船はもう/出てしま/ったのか", 100, 80), ("YES, AT/正午に", 260, 92)], on: page)
        XCTAssertEqual(
            ComicPage.paragraphs(of: lines, on: try page.picture(), reading: .leftToRight), [["船はもう出てしまったのか"], ["YES, AT", "正午に"]]
        )
    }

    /// In a panel without balloons, speeches are told apart by the space
    /// between them.
    func testSpeechesWithoutBalloonsAreTwo() throws {
        let page = try page([CGRect(x: 20, y: 20, width: 320, height: 500)])
        page.panel(CGRect(x: 40, y: 60, width: 280, height: 200), ground: 1)
        let lines = [("WHO GOES", 90), ("THERE?", 104), ("ONLY ME,", 130), ("THE CAT", 144)].map { (text: String, baseline: CGFloat) in
            page.write(text, x: 80, baseline: baseline, size: 12)
        }
        XCTAssertEqual(
            ComicPage.paragraphs(of: lines, on: try page.picture(), reading: .leftToRight), [["WHO GOES", "THERE?"], ["ONLY ME,", "THE CAT"]]
        )
    }

    /// Two captions one right above the other, each in its own box, are two,
    /// though their lines stand as near as those of one balloon, and though
    /// text recognition's boxes are larger than the print and reach over the
    /// captions' borders.
    func testCaptionsThatTouchAreTwo() throws {
        let page = try page([CGRect(x: 20, y: 20, width: 320, height: 500)])
        page.panel(CGRect(x: 40, y: 60, width: 230, height: 33), ground: 1)
        page.panel(CGRect(x: 40, y: 93, width: 230, height: 33), ground: 1)
        let lines = [page.write("THAT EVENING", x: 48, baseline: 86, size: 24), page.write("IN THE HARBOUR", x: 48, baseline: 118, size: 24)]
        for lines in [lines, inLooseBoxes(lines)] {
            XCTAssertEqual(
                ComicPage.paragraphs(of: lines, on: try page.picture(), reading: .leftToRight), [["THAT EVENING"], ["IN THE HARBOUR"]]
            )
        }
    }

    /// A line over the drawing, right below a balloon's last line, is none of
    /// the balloon's.
    func testALineOverTheDrawingIsNotTheBalloonsAboveIt() throws {
        let page = try DrawnPage(width: 360, height: 540)
        page.drawPieces()
        let lines = page.balloon(["WHERE IS", "THE FERRY?"], x: 180, y: 100) + [page.write("GULLS CRY", x: 150, baseline: 132, size: 12)]
        XCTAssertEqual(
            ComicPage.paragraphs(of: inLooseBoxes(lines), on: try page.picture(), reading: .leftToRight), [["WHERE IS", "THE FERRY?"], ["GULLS CRY"]]
        )
    }

    // MARK: - Every Line Once

    /// However a page is drawn, every line read of it comes out once: panels
    /// over one another and past the page's edge, balloons that overlap, lines
    /// where nothing is drawn, off the page, or of no size, and no lines.
    func testEveryLineComesOutOnceWhateverThePage() throws {
        var state: UInt64 = 14
        /// The next of a run of numbers from 0 to `limit`, the same each time.
        func next(_ limit: CGFloat) -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return limit * CGFloat(state >> 32) / CGFloat(UInt32.max)
        }
        var stories = 0
        for number in 0..<40 {
            let width = 60 + next(200), height = 60 + next(200)
            let page = try DrawnPage(width: Int(width), height: Int(height), paper: 0.6)
            for _ in 0..<Int(next(4)) {
                page.panel(CGRect(x: next(width) - 20, y: next(height) - 20, width: next(width), height: next(height)), ground: next(1))
            }
            var lines = (0..<Int(next(9))).flatMap { page.balloon(["NO,", "\($0)!"], x: next(width), y: next(height), size: 8 + next(4)) }
            for size in 0..<Int(next(4)) {
                let box = CGRect(x: next(1.4) - 0.2, y: next(1.4) - 0.2, width: 0.2 * CGFloat(size), height: 0.03 * CGFloat(size))
                lines.append(RecognizedTextLine(text: "LOOSE", normalizedBounds: box))
            }
            let read = RecognizedTextLine.inReadingOrder(lines), direction: ComicPage.Direction = number % 2 == 0 ? .leftToRight : .rightToLeft
            let story = ComicPage.paragraphs(of: read, on: try page.picture(), reading: direction)
            if story != nil { stories += 1 }
            XCTAssertEqual((story ?? PageImageText.paragraphs(of: read)).flatMap { $0 }.sorted(), lines.map(\.text).sorted(), "page \(number)")
        }
        XCTAssertGreaterThan(stories, 10, "\(stories) of the pages were taken for a comic's")
    }

    // MARK: - Pages That Are No Comic's

    /// Prose is no comic's page, in one column or two, with a frame around it
    /// or none, and neither is a page of one line.
    func testProseIsNoComicsPage() throws {
        let prose = DrawnPage.notice + DrawnPage.notice
        for frame in [false, true] {
            for columns in [1, 2] {
                let page = try DrawnPage(width: 360, height: 540)
                if frame { page.panel(CGRect(x: 8, y: 8, width: 344, height: 524), ground: 1) }
                let lines = (0..<columns).flatMap { column in
                    prose.enumerated().map { page.write($1, x: 20 + CGFloat(column) * 165, baseline: 60 + CGFloat($0) * 16, size: columns == 1 ? 14 : 8) }
                }
                XCTAssertNil(
                    ComicPage.paragraphs(of: RecognizedTextLine.inReadingOrder(lines), on: try page.picture(), reading: .leftToRight),
                    "\(columns) columns, \(frame ? "with" : "without") a frame"
                )
            }
        }
        XCTAssertNil(try read([("ALONE", 180, 100)], on: page([CGRect(x: 20, y: 20, width: 320, height: 500)])))
    }

    /// The words of a cover, over a picture of many small pieces, stand in no
    /// balloon, so they are read from the top as before.
    func testWordsOverAPictureAreInNoBalloon() throws {
        let page = try DrawnPage(width: 360, height: 540)
        page.drawPieces()
        let lines = [("THE HARBOUR", 80), ("A STORY OF THE SEA", 130), ("NUMBER ONE", 480)].map { (text: String, baseline: CGFloat) in
            page.write(text, x: 60, baseline: baseline, size: 24)
        }
        XCTAssertNil(ComicPage.paragraphs(of: lines, on: try page.picture(), reading: .leftToRight))
    }

    // MARK: - In a Book

    /// A book of one drawn page.
    private struct Book: PageImageBook {
        let page: CGImage
        let comicDirection: ComicPage.Direction?
        let subject = PageImageWording.Subject.archive
        let pageCount = 1
        func title(ofPage index: Int) -> String { "Page 1" }
        func decodedPage(at index: Int) throws -> DecodedPage { DecodedPage(image: page, hasAlpha: false) }
    }

    /// A recognizer that finds the same lines on every page.
    private struct Recognizer: PageImageTextRecognizer {
        let found: [RecognizedTextLine]
        func lines(in image: CGImage) -> [RecognizedTextLine] { found }
    }

    /// The reader takes a comic's page in the order of its story, each balloon
    /// a paragraph, and the same picture in no comic from its top, as before.
    func testOnlyAComicIsReadInTheOrderOfItsStory() throws {
        let page = try page(fourPanels())
        let found = lines(of: oneInEach, on: page), picture = try page.picture()
        func markdown(_ direction: ComicPage.Direction?) throws -> String {
            try PageImageReader.extract(
                Book(page: picture, comicDirection: direction), includesPages: false, recognizer: Recognizer(found: found)
            ).markdown
        }

        XCTAssertEqual(try markdown(.leftToRight), "WHERE IS\nTHE FERRY?\n\nIT LEFT\nAT NOON\n\nTHEN WE\nMUST WAIT\n\nOR WALK\nAROUND")
        XCTAssertTrue(try markdown(.rightToLeft).hasPrefix("IT LEFT\nAT NOON\n\nWHERE IS\nTHE FERRY?"))
        XCTAssertTrue(try markdown(nil).hasPrefix("IT LEFT"))
        XCTAssertNotEqual(try markdown(nil), try markdown(.rightToLeft))
    }

    /// ComicInfo.xml has a comic read from the right only when it says so: a
    /// manga alone may be printed either way.
    func testComicInfoSaysWhichSideAComicIsReadFrom() throws {
        func direction(_ body: String) throws -> ComicPage.Direction? {
            try PageImageComicInfo(data: Data("<ComicInfo>\(body)</ComicInfo>".utf8))?.direction
        }
        XCTAssertEqual(try direction("<Manga>YesAndRightToLeft</Manga>"), .rightToLeft)
        XCTAssertEqual(try direction("<Manga>\n YesAndRightToLeft </Manga>"), .rightToLeft)
        for other in ["<Manga>Yes</Manga>", "<Manga>No</Manga>", "<Manga>Unknown</Manga>", "<Title>Harbour</Title>"] {
            XCTAssertEqual(try direction(other), .leftToRight, other)
        }
    }
}
