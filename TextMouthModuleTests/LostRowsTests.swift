import CoreGraphics
import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// The rows of print that text recognition loses, read again (B56): which of a
/// page's rows a reading lost, and what a second reading of those puts right.
/// The pages are drawn, and a stand-in reads them row by row, so no test here
/// needs Vision.
final class LostRowsTests: XCTestCase {

    private let notice = DrawnPage.notice
    /// A line of the crowded page.
    private let crowdedLine = "the ferry leaves at half past nine and the gates shut early, so be quick to hop aboard; pay the guard on the way, "
        + "or at the quay, before the horn sounds twice; the last boat back is at six"

    // MARK: - Fixtures

    /// A page of 40 lines as `crowdedLine`, more than one sheet holds.
    private func crowdedPage() throws -> CGImage {
        let page = try DrawnPage(width: 1_600, height: 700)
        page.write(Array(repeating: crowdedLine, count: 40), x: 40, baseline: 60, size: 16, pitch: 0.85)
        return try page.picture()
    }

    /// What a recognizer that reads every row of letters in `picture` finds:
    /// `texts`, from the top, each in its row's box.
    private func reading(
        of picture: CGImage, as texts: [String], confidence: Float = 1, file: StaticString = #filePath, line: UInt = #line
    ) throws -> [RecognizedTextLine] {
        let print = try XCTUnwrap(PagePrint(on: picture), file: file, line: line)
        XCTAssertEqual(print.rows.count, texts.count, "rows of letters in the picture", file: file, line: line)
        let width = CGFloat(print.ink.width), height = CGFloat(print.ink.height)
        return zip(print.rows, texts).map { row, text in
            let box = CGRect(x: row.left / width, y: 1 - CGFloat(row.bottom) / height,
                             width: (row.right - row.left) / width, height: CGFloat(row.bottom - row.top) / height)
            return RecognizedTextLine(text: text, normalizedBounds: box, confidence: confidence)
        }
    }

    /// `lines` with the first two read as one, `text`, in one box.
    private func merging(_ lines: [RecognizedTextLine], into text: String) -> [RecognizedTextLine] {
        let box = lines.prefix(2).reduce(CGRect.null) { $0.union($1.normalizedBounds) }
        return [RecognizedTextLine(text: text, normalizedBounds: box)] + lines.dropFirst(2)
    }

    /// What is read in the end of the page of `notice`, whose first two lines
    /// the first reading merges, when the second reads `second` of them, as
    /// surely as `confidence` says.
    private func noticeRead(again second: [String], confidence: Float = 1) throws -> [String] {
        try read(DrawnPage.ofNotice(), as: notice, merged: "Ask at the desk beside the clotk, days.", again: second, confidence: confidence)
    }

    /// What is read in the end of `page`, whose lines are `texts`, when the
    /// first reading takes the first two for one, `merged`, and the second
    /// reads `second` of them.
    private func read(
        _ page: CGImage, as texts: [String], merged: String, again second: [String], confidence: Float = 1
    ) throws -> [String] {
        var readings = 0
        let lines = try LostRows.lines(in: page) { picture in
            readings += 1
            return readings == 1
                ? merging(try reading(of: picture, as: texts), into: merged)
                : try reading(of: picture, as: second, confidence: confidence)
        }
        return RecognizedTextLine.inReadingOrder(lines).map(\.text)
    }

    // MARK: - What a Reading Lost

    /// A page of which every line was read is read once, and its lines are
    /// left exactly as they were.
    func testAPageReadWholeIsNotReadAgain() throws {
        let picture = try DrawnPage.ofNotice()
        let first = try reading(of: picture, as: notice)
        var readings = 0
        let lines = try LostRows.lines(in: picture) { _ in
            readings += 1
            return first
        }

        XCTAssertEqual(readings, 1)
        XCTAssertEqual(lines, first)
    }

    /// Two lines read as one are read again, set apart, and nothing else is:
    /// all four lines come out, in order.
    func testTwoLinesReadAsOneAreBothReadInTheEnd() throws {
        XCTAssertEqual(try noticeRead(again: Array(notice.prefix(2))), notice)
    }

    /// A line that the first reading passed over is read again, and stands
    /// where it is on the page, on a leaning page too.
    func testALinePassedOverIsReadAndPlaced() throws {
        for degrees in [0, 2.5] as [CGFloat] {
            let picture = try DrawnPage.ofNotice(pitch: 1.2, turnedBy: degrees)
            let whole = try reading(of: picture, as: notice)
            var readings = 0
            let lines = try LostRows.lines(in: picture) { sheet in
                readings += 1
                guard readings == 2 else { return whole.filter { $0.text != notice[2] } }
                return try reading(of: sheet, as: [notice[2]])
            }
            XCTAssertEqual(RecognizedTextLine.inReadingOrder(lines).map(\.text), notice, "turned by \(degrees) degrees")
            let found = try XCTUnwrap(lines.first { $0.text == notice[2] }).normalizedBounds
            let onPage = try XCTUnwrap(whole.first { $0.text == notice[2] }).normalizedBounds
            XCTAssertEqual(found.midX, onPage.midX, accuracy: 0.02)
            XCTAssertEqual(found.midY, onPage.midY, accuracy: 0.02)
        }
    }

    /// A long row that Vision loses for its length, set apart too, is read in
    /// two parts, each with the letters of its own words, and is one line
    /// again, where it stands: no word is lost, doubled or cut, on a leaning
    /// page too. A short row lost with it is on a sheet without it. When the
    /// parts can't be read, the page keeps the rest.
    func testALongRowThatIsLostTwiceIsReadInParts() throws {
        let parts = ["the ferry leaves at half past", "nine and the gates shut, be quick"], rest = ["Bring the green ticket.", "Dogs travel free."]
        for (degrees, fails) in [(0, false), (1, false), (0, true)] as [(CGFloat, Bool)] {
            let page = try DrawnPage(width: 1_200, height: 400, turnedBy: degrees)
            // The widest space, not the middle, is where the row is to be parted.
            page.write([parts.joined(separator: "   ")] + rest, x: 60, baseline: 120, size: 28, pitch: 1.6)
            var readings = 0
            let lines = try LostRows.lines(in: page.picture()) { picture in
                readings += 1
                switch readings {
                case 1: return [try reading(of: picture, as: ["", rest[0], ""])[1]]
                case 2: return try reading(of: picture, as: [rest[1]])
                case 3: return try reading(of: picture, as: [""]).filter { !$0.text.isEmpty }
                default: if fails { throw PDFTextRecognitionError.failed("the model gave up") }
                }
                for (row, part) in zip(try XCTUnwrap(PagePrint(on: picture)).rows, parts) {
                    XCTAssertEqual(Double(row.letters.count), Double(part.count(where: \.isLetter)), accuracy: 2, part)
                }
                // Vision need not give them from the top.
                return try reading(of: picture, as: parts).reversed()
            }

            XCTAssertEqual(readings, 4)
            let whole = parts.joined(separator: " ")
            XCTAssertEqual(RecognizedTextLine.inReadingOrder(lines).map(\.text), (fails ? [] : [whole]) + rest, "turned by \(degrees) degrees")
            guard let box = lines.first(where: { $0.text == whole })?.normalizedBounds else { continue }
            XCTAssertEqual(box.minX, 0.05, accuracy: 0.03)
            XCTAssertGreaterThan(box.width, 0.6)
            XCTAssertEqual(box.midY, 0.7, accuracy: 0.05)
        }
    }

    /// The parts of a Chinese or Japanese line are one line without a space
    /// between them, those of any other with one, whatever their order. Those
    /// of an Arabic line are joined from the right.
    func testPartsAreJoinedAsTheirScriptWritesThem() {
        for (first, second, whole) in [
            ("nine and the gates shut,", "be quick", "nine and the gates shut, be quick"),
            ("他终于明白了，", "原来是这样。", "他终于明白了，原来是这样。"),
            ("他终于明白了", "at last", "他终于明白了 at last"),
            ("وعشر دقائق", "غادرت العبّارة في السادسة", "غادرت العبّارة في السادسة وعشر دقائق"),
        ] {
            let parts = [(second, 0.5), (first, 0.1)].map { text, x in
                RecognizedTextLine(text: text, normalizedBounds: CGRect(x: x, y: 0.4, width: 0.4, height: 0.1), confidence: Float(x))
            }
            let lines = LostRows.joined(parts)
            XCTAssertEqual(lines.map(\.text), [whole])
            XCTAssertEqual(lines.first?.normalizedBounds.maxX ?? 0, 0.9, accuracy: 0.001)
            XCTAssertEqual(lines.first?.confidence, 0.1)
        }
        XCTAssertTrue(LostRows.joined([]).isEmpty)
    }

    /// A long row is parted between its words alone, again and again until no
    /// part is long. A short row is not, nor is one long word.
    func testARowIsPartedBetweenItsWordsWhenItIsLong() throws {
        let page = try DrawnPage(width: 1_600, height: 300)
        page.write("Rindfleischetikettierungsueberwachungsgesetz", x: 60, baseline: 80, size: 32)
        page.write(notice[0], x: 60, baseline: 140, size: 32)
        page.write(crowdedLine, x: 60, baseline: 200, size: 16)
        let print = try XCTUnwrap(PagePrint(on: page.picture()))
        let partings = print.rows.map { $0.partings(in: print.ink) }
        XCTAssertEqual(partings.map(\.isEmpty), [true, true, false])

        let row = try XCTUnwrap(print.rows.last), ends = [row.left] + (partings.last ?? []) + [row.right]
        XCTAssertGreaterThan(ends.count, 4)
        for (start, end) in zip(ends, ends.dropFirst()) {
            XCTAssertLessThan(end - start, (row.right - row.left) / 3)
            XCTAssertGreaterThan(end - start, 0)
        }
        for parting in ends.dropFirst().dropLast() {
            XCTAssertFalse(row.letters.contains { CGFloat($0.left) <= parting && parting <= CGFloat($0.right) }, "a letter is cut at \(parting)")
        }
    }

    /// When a second reading fails, the page keeps what the first read of
    /// it, and what was found on the sheets before; none after is tried.
    func testAFailedSecondReadingTakesNothingFromThePage() throws {
        let picture = try crowdedPage()
        let first = try XCTUnwrap(try reading(of: picture, as: Array(repeating: crowdedLine, count: 40)).last)
        for failing in [2, 3] {
            var readings = 0, found = 0
            let lines = try LostRows.lines(in: picture) { sheet in
                readings += 1
                if readings == 1 { return [first] }
                if readings == failing { throw PDFTextRecognitionError.failed("the model gave up") }
                found = try XCTUnwrap(PagePrint(on: sheet)).rows.count
                return try reading(of: sheet, as: Array(repeating: crowdedLine, count: found))
            }

            XCTAssertEqual(readings, failing)
            XCTAssertEqual(found > 1, failing == 3, "\(found) lines on the sheets before")
            XCTAssertEqual(lines.first, first)
            XCTAssertEqual(lines.count, 1 + found)
        }
    }

    /// Cancel is heard before lost rows are read again, and ends the reading.
    func testCancelIsHeardBeforeASecondReading() throws {
        let picture = try DrawnPage.ofNotice()
        var readings = 0
        XCTAssertThrowsError(try LostRows.lines(in: picture, checkCancellation: { throw ImportCancelled() }) { page in
            readings += 1
            return Array(try reading(of: page, as: notice).dropLast())
        }) { error in
            XCTAssertEqual(error as? ImportCancelled, ImportCancelled())
        }
        XCTAssertEqual(readings, 1)
    }

    // MARK: - Print in Another Script

    /// Four lines of Japanese, as a recognizer for every script might read a
    /// page of `notice`'s size.
    private let japanese = ["渡し船は六時十分に出た。喫茶店の雨戸は", "まだ閉まっていた。ノラが数えると乗客は", "十一人、それに郵便屋のヤギがいた。", "昼ごろに風が変わり、船長は頼んだ。"]

    /// The texts read in the end of `picture`, from the top, when the reading
    /// that passes over other scripts finds `latin` at first and nothing in
    /// the rows it lost, and the one for every script `page` on the page and
    /// `row` in each row; and how often the page was read for every script.
    private func readings(
        of picture: CGImage, latin: [RecognizedTextLine], everyScript page: [RecognizedTextLine], inARow row: String = "",
        confidence: Float = 1, evenWithLittleText: Bool = true
    ) throws -> (texts: [String], pages: Int) {
        var isFirst = true, pages = 0
        let lines = try LostRows.lines(in: picture, readBy: { _ in
            defer { isFirst = false }
            return isFirst ? latin : []
        }, orForEveryScriptBy: { image in
            guard image !== picture else {
                pages += 1
                return page
            }
            let rows = try XCTUnwrap(PagePrint(on: image)).rows.count
            return try self.reading(of: image, as: Array(repeating: row, count: rows), confidence: confidence)
        }, evenWithLittleText: evenWithLittleText)
        return (RecognizedTextLine.inReadingOrder(lines).map(\.text), pages)
    }

    /// A page in another script, passed over or read as nonsense, is read for
    /// every script, and comes out in it whole (B224). One of whose lines the
    /// recognizer was sure is read once.
    func testAPageInAnotherScriptIsReadInIt() throws {
        let picture = try DrawnPage.ofNotice(pitch: 1.2)
        let whole = try reading(of: picture, as: japanese)
        for latin in [[], try reading(of: picture, as: ["LUL (17Á", "] ]= -", "FA#U~", "E."], confidence: 0.3)] {
            let read = try readings(of: picture, latin: latin, everyScript: whole)
            XCTAssertEqual(read.texts, japanese)
            XCTAssertEqual(read.pages, 1)
        }
        let english = try readings(of: picture, latin: try reading(of: picture, as: notice), everyScript: whole)
        XCTAssertEqual(english.texts, notice)
        XCTAssertEqual(english.pages, 0, "a page read whole needs no look for other scripts")
    }

    /// One line in another script on an English page is read where it stands,
    /// and the lines around it stay as they were. A line no script makes
    /// anything of stays out, and so does a drawing's.
    func testALineInAnotherScriptIsReadOnAnEnglishPage() throws {
        let picture = try DrawnPage.ofNotice(pitch: 1.2)
        let whole = try reading(of: picture, as: notice), around = whole.filter { $0.text != notice[2] }
        XCTAssertEqual(
            try readings(of: picture, latin: around, everyScript: [], inARow: japanese[1]).texts, [notice[0], notice[1], japanese[1], notice[3]]
        )
        for (nothing, confidence) in [("", 1), (japanese[1], 0.5), ("8.15 9.40 かはまク 11.50 12.05", 1), (String(repeating: "田", count: 20), 1), (notice[2], 1)] as [(String, Float)] {
            XCTAssertEqual(
                try readings(of: picture, latin: around, everyScript: [], inARow: nothing, confidence: confidence).texts,
                around.map(\.text), nothing
            )
        }
    }

    /// A page with a word or two may hold many more in another script, or a
    /// drawing. It is looked at once more, unless its book is known to be in
    /// the Latin alphabet, and letters seen in the windows of a house, or in
    /// the dashes of a timetable, don't take the place of the words.
    func testAPageWithAWordOrTwoKeepsThemUnlessThereIsPrint() throws {
        let page = try DrawnPage(width: 900, height: 400)
        let sign = page.write("LOST KEYS", x: 60, baseline: 150, size: 60)
        let picture = try page.picture()
        let windows = [0.1, 0.3, 0.5].map { x in
            RecognizedTextLine(text: "田田田日", normalizedBounds: CGRect(x: x, y: 0.1, width: 0.1, height: 0.1))
        }
        let times = [RecognizedTextLine(text: "8.15 か7はまク 9.40 11.50", normalizedBounds: CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.1))]
        let speech = [RecognizedTextLine(text: "船はもう出ましたか", normalizedBounds: CGRect(x: 0.1, y: 0.6, width: 0.4, height: 0.1))]
        for (found, inALongBook, texts, pages) in [
            (windows, false, [sign.text], 1), (times, false, [sign.text], 1), (speech, false, ["船はもう出ましたか"], 1), (speech, true, [sign.text], 0)
        ] {
            let read = try readings(of: picture, latin: [sign], everyScript: found, evenWithLittleText: !inALongBook)
            XCTAssertEqual(read.texts, texts)
            XCTAssertEqual(read.pages, pages)
        }
    }

    /// Rows found across the upright lines of a Japanese page, each with a
    /// character of every line, are left out, though every one is read right.
    func testRowsAcrossUprightLinesAreLeftOut() throws {
        let page = try DrawnPage(width: 900, height: 600)
        for column in 0..<8 {
            for row in 0..<10 { page.write("HEMNTULA".map(String.init)[(column + row) % 8], x: 80 + 64 * CGFloat(column), baseline: 80 + 44 * CGFloat(row), size: 40) }
        }
        let picture = try page.picture()
        XCTAssertGreaterThan(LostRows(of: try XCTUnwrap(PagePrint(on: picture)), readAs: []).numbers.count, 5, "no rows are found across the lines")

        XCTAssertEqual(try readings(of: picture, latin: [], everyScript: [], inARow: "な暖ギれご数し船").texts, [])
    }

    /// When the reading for every script fails, a page keeps what was read of
    /// it, and one of which nothing was read says so instead of being empty.
    func testAFailedReadingForEveryScriptIsToldOnlyOfAnUnreadPage() throws {
        let picture = try DrawnPage.ofNotice(pitch: 1.2)
        let first = [try reading(of: picture, as: notice)[0]]
        func read(_ latin: [RecognizedTextLine]) throws -> [RecognizedTextLine] {
            var isFirst = true
            return try LostRows.lines(in: picture, readBy: { _ in
                defer { isFirst = false }
                return isFirst ? latin : []
            }, orForEveryScriptBy: { _ in throw PDFTextRecognitionError.failed("the model gave up") })
        }
        XCTAssertEqual(try read(first), first)
        XCTAssertThrowsError(try read([])) { XCTAssertEqual(($0 as? PDFTextRecognitionError)?.reason, "the model gave up") }
    }

    /// Recognition that stops part of the way through a page stops the page's
    /// reading (B252), where a reading that fails leaves what was read.
    func testRecognitionThatStopsIsNotPassedOver() throws {
        let picture = try crowdedPage()
        let first = try XCTUnwrap(try reading(of: picture, as: Array(repeating: crowdedLine, count: 40)).last)
        var readings = 0
        XCTAssertThrowsError(try LostRows.lines(in: picture) { _ in
            readings += 1
            if readings == 1 { return [first] }
            throw PDFTextRecognitionError.stopped("text recognition stopped")
        }) { XCTAssertTrue(PDFTextRecognitionError.isStop($0), "\($0)") }
        XCTAssertEqual(readings, 2)
    }

    // MARK: - What a Second Reading Is Worth

    /// A second reading the recognizer is not sure of, one letter over and
    /// over, and one with far fewer letters than the rows have, are no print:
    /// the first reading stays.
    func testASecondReadingThatIsNoPrintIsNotUsed() throws {
        let first = ["Ask at the desk beside the clotk, days."] + notice.dropFirst(2)
        XCTAssertEqual(try noticeRead(again: Array(notice.prefix(2)), confidence: 0.5), first)
        XCTAssertEqual(try noticeRead(again: Array(repeating: String(repeating: "0", count: 40), count: 2)), first)
        XCTAssertEqual(try noticeRead(again: ["Lost", "Ask"]), first)
    }

    /// Figures are believed only of ink that could be figures, all of one
    /// height on one line: a table's are, and the letters of the notice, as
    /// uneven as the leaves and the heads that are read as noughts, are not.
    func testFiguresAreBelievedOnlyOfInkThatCouldBeFigures() throws {
        XCTAssertEqual(
            try noticeRead(again: ["0880 80 0080 880 008 0800 8080", "OO8 0880 8 0080 8800 08O8 80"]),
            ["Ask at the desk beside the clotk, days."] + notice.dropFirst(2)
        )
        let hours = ["0615 0745 0830 1015 1845", "0700 0820 0905 1130 1950", "0725 0855 0940 1205 2010"]
        let page = try DrawnPage(width: 900, height: 300)
        page.write(hours, x: 60, baseline: 100, size: 40, pitch: 0.85)
        XCTAssertEqual(try read(page.picture(), as: hours, merged: "0615 0820", again: Array(hours.prefix(2))), hours)
    }

    /// A scrap of a few letters read where a line was passed over is not that
    /// line, and is left out.
    func testAScrapOfALineIsNotAdded() throws {
        let picture = try DrawnPage.ofNotice(pitch: 1.2)
        let first = Array(try reading(of: picture, as: notice).dropLast())
        var readings = 0
        let lines = try LostRows.lines(in: picture) { sheet in
            readings += 1
            return readings == 1 ? first : try reading(of: sheet, as: ["the um"])
        }
        XCTAssertEqual(readings, 2)
        XCTAssertEqual(lines, first)
    }

    /// When only one of two lines read as one is found again, nothing the
    /// first reading had is lost: the line found is added to it if it is the
    /// other one, and leaves it as it is if it says no more than that.
    func testNothingIsLostWhenOneOfTwoLinesIsNotFoundAgain() throws {
        let merged = "Ask at the desk beside the clotk, days."
        XCTAssertEqual(try noticeRead(again: [notice[0], "?"]), [notice[0], merged] + notice.dropFirst(2))
        XCTAssertEqual(try noticeRead(again: ["?", notice[1]]), [merged] + notice.dropFirst(2))
    }

    /// A dark box beside a line counts as one of its letters, since it is about
    /// as high. What a second reading of that row finds in the box was read
    /// already, and is not added once more.
    func testALineReadAlreadyIsNotAddedAgain() throws {
        let page = try DrawnPage(width: 900, height: 300)
        let sign = page.write("LOST KEYS", x: 60, baseline: 150, size: 60)
        page.panel(CGRect(x: 430, y: 95, width: 200, height: 70), ground: 0)
        let lines = [
            sign, page.write("IT IS SHUT", x: 445, baseline: 122, size: 20, ink: 1), page.write("TILL SIX", x: 445, baseline: 152, size: 20, ink: 1)
        ]
        let lost = LostRows(of: try XCTUnwrap(PagePrint(on: page.picture())), readAs: lines)

        XCTAssertEqual(lost.numbers, [0], "the row that holds the box is not read again")
        XCTAssertEqual(lost.putRight(lines, with: [0: lines]), lines)
    }

    /// A line that was read whole, beside dots that count as letters of its
    /// row, is not replaced for the letter or two the dots are taken for.
    func testALineBesideAPatternStaysAsItWasRead() throws {
        let page = try DrawnPage(width: 900, height: 400)
        let line = page.write("to the ferry", x: 60, baseline: 100, size: 40)
        page.drawDots(from: CGPoint(x: 290, y: 100), count: 12)
        let lost = LostRows(of: try XCTUnwrap(PagePrint(on: page.picture())), readAs: [line])

        XCTAssertEqual(lost.numbers, [0], "the row that runs on into the dots is not read again")
        let again = RecognizedTextLine(text: "to the ferry I I", normalizedBounds: line.normalizedBounds)
        XCTAssertEqual(lost.putRight([line], with: [0: [again]]), [line])
    }

    /// A page with more rows than one sheet holds is read again on several,
    /// each row on one of them, with the ink of its neighbours left out.
    /// Short rows fill no sheet with their pixels, but Vision reads a sheet
    /// badly that is much higher than wide.
    func testManyLostRowsMakeSeveralSheets() throws {
        let narrow = try DrawnPage(width: 400, height: 1_500)
        narrow.write(Array(repeating: "the ferry leaves at nine", count: 100), x: 40, baseline: 60, size: 16, pitch: 0.85)
        for (page, count) in [(try crowdedPage(), 40), (try narrow.picture(), 100)] { try assertSeveralSheets(of: page, holding: count) }
    }

    /// Fails unless the `count` rows of `page` stand on several sheets, each
    /// row on one of them, and none too large or too high.
    private func assertSeveralSheets(of page: CGImage, holding count: Int) throws {
        let print = try XCTUnwrap(PagePrint(on: page))
        XCTAssertEqual(print.rows.count, count)
        let sheets = RowSheet.layouts(ofRows: Array(print.rows.indices), of: print).compactMap { RowSheet($0, from: print) }

        XCTAssertGreaterThan(sheets.count, 1)
        XCTAssertTrue(sheets.allSatisfy { $0.image.width * $0.image.height <= 4_000_000 && $0.image.height <= 3_600 })
        XCTAssertEqual(sheets.map { PagePrint(on: $0.image)?.rows.count ?? 0 }.reduce(0, +), count)
    }
}
