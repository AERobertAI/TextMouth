import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The list beside an archive's tracks (FR59), shared by both apps.
/// Each example uses the same sheet readers as an ordinary import.
final class AudioTrackListTests: XCTestCase {
    /// Read a small list as though the tracks were beside it, with only
    /// their actual paths available to the lookup.
    private func list(
        _ text: String, tracks: [String] = ["a.wav", "b.wav"], named name: String = "Tracks.csv"
    ) throws -> AudioManifest? {
        let url = try makeSheetFile(named: (name as NSString).lastPathComponent, Data(text.utf8))
        return try AudioTrackList.manifest(at: url, named: name, tracks: tracks)
    }

    /// The visible list in a workbook beside `tracks`, if it has one.
    private func list(in workbook: URL, tracks: [String] = ["a.wav", "b.wav"]) throws -> AudioManifest? {
        try AudioTrackList.manifest(at: workbook, named: workbook.lastPathComponent, tracks: tracks)
    }

    /// Book fields may be filled in just once. Chapter groups start where
    /// the sorted tracks first use them. Omitted tracks still play.
    func testBookAndChapterNamesFollowNumericPlayingOrder() throws {
        let tracks = ["a.wav", "b.wav", "c.wav", "d.wav"]
        let manifest = try XCTUnwrap(list("""
            File Name,Track Title,Order,Chapter,Book Title,Author
            a.wav,"Signs, signals",10,Return,At the till,Jo Patel
            b.wav,Checkout,2,Sales,,
            c.wav,Open,1,Sales,At the till,Jo Patel
            """, tracks: tracks))
        XCTAssertEqual(manifest.bookTitle, "At the till")
        XCTAssertEqual(manifest.bookAuthor, "Jo Patel")
        let plan = AudioTrackPlan(arranging: tracks, by: manifest)
        XCTAssertEqual(plan.tracks.map(\.name), ["c.wav", "b.wav", "a.wav", "d.wav"])
        XCTAssertEqual(plan.tracks.map(\.title), ["Open", "Checkout", "Signs, signals", "d"])
        XCTAssertEqual(plan.tracks.map(\.groupHeading), ["Sales", nil, "Return", nil])
        XCTAssertEqual(plan.tracks.map(\.level), [2, 2, 2, 1])
        XCTAssertTrue(plan.tracks.allSatisfy { $0.pauseAfter == 0 })
    }

    /// A workbook can write its Order cells in the interface's digits.
    /// Sorting and duplicate detection still compare their integer values.
    func testOrderInArabicAndPersianDigits() throws {
        let manifest = try XCTUnwrap(list("File,Order\na.wav,١٠\nb.wav,۲"))
        let plan = AudioTrackPlan(arranging: ["a.wav", "b.wav"], by: manifest)
        XCTAssertEqual(plan.tracks.map(\.name), ["b.wav", "a.wav"])
        XCTAssertNil(try list("File,Order\na.wav,١\nb.wav,1"))
        XCTAssertNil(try list("File,Order\na.wav,١٫٥\nb.wav,2"))
    }

    /// Explicit paths can distinguish discs. A file name without a folder
    /// must be unique, and the manifest always uses the on-disk spelling.
    func testListRelativePathsAndUniqueShortNames() throws {
        let tracks = ["CD 1/01.wav", "CD 2/01.wav", "CD 1/Tape  3.wav"]
        let manifest = try XCTUnwrap(list(
            "PATH\tChapter\ncd 2\\01.WAV\tTwo\n./CD 1/01.wav\tOne\nTape  3.wav\tThree",
            tracks: tracks, named: "Side.TSV"
        ))
        let plan = AudioTrackPlan(arranging: tracks, by: manifest)
        XCTAssertEqual(plan.tracks.map(\.name), ["CD 2/01.wav", "CD 1/01.wav", "CD 1/Tape  3.wav"])
        XCTAssertEqual(plan.tracks.map(\.title), ["Two", "One", "Three"])
        let local = try XCTUnwrap(list("File,Title\n01.wav,First", tracks: tracks, named: "CD 1/Index.csv"))
        XCTAssertEqual(local.tracks, [.track(AudioManifestTrack(file: "CD 1/01.wav", title: "First"))])
        XCTAssertNil(try list("File,Title\n01.wav,Which", tracks: tracks))
        XCTAssertNil(try list("File,Title\nTape 3.wav,Which", tracks: tracks))
        XCTAssertNil(try list("File,Title\nA.wav,Which", tracks: ["a.wav", "A.wav"]))
        XCTAssertNil(try list("01.wav", tracks: ["01.wav", "CD/01.wav"], named: "CD/Index.csv"))
    }

    /// Only a bare name may stand for a recording in another directory.
    /// A Windows path can also name a file whose own name has a backslash.
    func testExplicitTrackPathsCannotPickAnUnrelatedRecording() throws {
        let tracks = ["CD 2/01.wav"]
        let index = "CD 1/Index.csv"
        let first = [AudioManifestEntry.track(AudioManifestTrack(file: "CD 2/01.wav"))]
        XCTAssertEqual(try list("01.wav", tracks: tracks, named: index)?.tracks, first)
        XCTAssertNil(try list("./01.wav", tracks: tracks, named: index))
        XCTAssertNil(try list("a.wav/."))
        XCTAssertEqual(try list(#"CD 2\01.wav"#, tracks: tracks)?.tracks, first)
        let literal = try list(#"CD 2\01.wav"#, tracks: [#"CD 2\01.wav"#])
        XCTAssertEqual(literal?.tracks, [.track(AudioManifestTrack(file: #"CD 2\01.wav"#))])
        XCTAssertNil(try list(#"CD 2\01.wav"#, tracks: tracks + [#"CD 2\01.wav"#]))
    }

    /// Spaces at the start of a path are legal in an archive. Removing one
    /// can silently give a different recording the title and playing order.
    func testLeadingSpaceInATrackNameSurvivesCSVAndWorkbookReading() throws {
        let tracks = ["a.wav", " a.wav"]
        let expected = [AudioManifestEntry.track(AudioManifestTrack(file: " a.wav", title: "First"))]
        let csv = "File,Title\n\" a.wav\",\"  First  \""
        XCTAssertEqual(try list(csv, tracks: tracks)?.tracks, expected)
        let rows = odsRow(odsCell("File") + odsCell("Title"))
            + odsRow(odsCell("<text:s/>a.wav") + odsCell("First"))
        let workbook = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        XCTAssertEqual(try list(in: workbook, tracks: tracks)?.tracks, expected)
        XCTAssertEqual(try sheetLines(of: workbook), ["# Index", "File, Title", "a.wav, First"])
    }

    /// An empty paragraph inside a cell is a second line break in a path.
    /// Discarding it would pick a different file.
    func testOpenDocumentDoesNotDropBlankLinesInsideATrackName() throws {
        let rows = odsRow(odsCell("File")) + odsRow(odsCell("Tape</text:p><text:p/><text:p>1.wav"))
        let workbook = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        XCTAssertNil(try list(in: workbook, tracks: ["Tape\n1.wav"]))
        XCTAssertEqual(try sheetLines(of: workbook), ["# Index", "File", "Tape 1.wav"])
    }

    /// OpenDocument can store a whole run of blank rows in a few bytes.
    /// With a space as their stored string they still contribute no words
    /// to the list, and must not spend its allowance before the first file.
    func testRepeatedStoredSpacesDoNotHideTheTrackList() throws {
        let blank = odsCell(nil, type: nil, #"office:value-type="string" office:string-value=" ""#)
        let rows = odsRow(blank, #"table:number-rows-repeated="4096""#) + odsRow(odsCell("b.wav"))
        let workbook = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        try DocumentByteLimit.$current.withValue(4096) {
            XCTAssertEqual(try list(in: workbook)?.tracks, [.track(AudioManifestTrack(file: "b.wav"))])
            XCTAssertEqual(try sheetLines(of: workbook), ["# Index", "b.wav"])
        }
    }

    /// Without numbering the sheet's row order stands. Conflicting book
    /// details leave only those fields to the archive's normal defaults.
    func testRowOrderAndNoGuessAboutTheAuthor() throws {
        let manifest = try XCTUnwrap(list("sep=;\r\nTrack;Album;Artist\r\nb.wav;One;Bo\r\na.wav;Two;Li\r\n"))
        XCTAssertNil(manifest.bookTitle)
        XCTAssertNil(manifest.bookAuthor)
        XCTAssertEqual(manifest.tracks, [.track(AudioManifestTrack(file: "b.wav")), .track(AudioManifestTrack(file: "a.wav"))])
        XCTAssertEqual(try list("b.wav\na.wav")?.tracks, manifest.tracks)
    }

    /// A dubious entry never becomes a guessed file, a repeated track or a
    /// partly applied order. Unrelated tables never name a recording.
    func testAmbiguousOrUnrelatedListsGiveNoManifest() throws {
        for text in [
            "", "Author,Title\nPat,Notes", "File,Title", "File,Path\na.wav,b.wav", "File,Title,Title\na.wav,A,B",
            "File,Title\na.wav,One\nmissing.wav,Two", "File,Title\na.wav,One\nA.wav,Two",
            "File,Order\na.wav,1\nb.wav,1", "File,Order\na.wav,2\nb.wav,", "File,Order\na.wav,1.5",
            "File,Title\n,One", "File,Title\n../a.wav,A", "File,Title\n/a.wav,A", "File,Title\nfile:///a.wav,A",
            "File,Title\nElsewhere/a.wav,A", "File,Title\nhttps://example.org/b.wav,B"
        ] {
            XCTAssertNil(try list(text), text)
        }
    }

    /// A CSV reader can still speak a clipped row or an unclosed quote,
    /// but it can't safely use one as a set of fields to arrange a book.
    func testDamagedOrClippedFieldsCannotArrangeTracks() throws {
        for text in [
            "File,Title\na.wav,\"Unclosed\nb.wav,Next",
            "File,Title\na.wav,\"One\"two",
            "File,Title\nb.wav,One, two",
            "b.wav\na.wav,unexpected"
        ] {
            XCTAssertNil(try list(text), text)
        }
        var limits = SheetLimits.standard
        limits.charactersPerCell = 5
        limits.columnsPerRow = 2
        let rows = odsRow(odsCell("File") + odsCell("Title")) + odsRow(odsCell("b.wav") + odsCell("Opening"))
        let workbook = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        try SheetLimits.$current.withValue(limits) {
            XCTAssertNil(try list("File,Title\na.wavx,Wrong"))
            XCTAssertNil(try list("File,Title\nb.wav,Opening"))
            XCTAssertNil(try list("File,Title,Order\nb.wav,Two,2\na.wav,One,1"))
            XCTAssertNil(try list(in: workbook, tracks: ["b.wav"]))
        }
    }

    /// The Excel and OpenDocument readers can both stop reading columns
    /// before the row reaches the writer. Never mistake a lost Order
    /// column for permission to use the opposite order.
    func testAWorkbookCannotLoseItsOrderColumn() throws {
        let table = [["File", "Title", "Order"], ["b.wav", "Two", "2"], ["a.wav", "One", "1"]]
        let odsRows = table.map { row in odsRow(row.map { odsCell($0) }.joined()) }.joined()
        let ods = try makeODSPackage(content: odsContentXML(odsTable("Index", odsRows)))
        let excelRows = table.enumerated().map { index, row in
            let cells = zip(["A", "B", "C"], row).map { column, text in
                xlsxText("\(column)\(index + 1)", text)
            }.joined()
            return "<row>\(cells)</row>"
        }.joined()
        let sheet = XLSXTestSheet(name: "Index", rows: excelRows)
        let excel = try makeSheetPackage(named: "Names.xlsx", parts: xlsxParts(sheets: [sheet]))
        var limits = SheetLimits.standard
        limits.columnsPerRow = 2
        for url in [ods, excel] {
            XCTAssertEqual(try list(in: url)?.tracks?.first, .track(AudioManifestTrack(file: "a.wav", title: "One")))
            try SheetLimits.$current.withValue(limits) {
                XCTAssertNil(try list(in: url))
                XCTAssertEqual(try sheetLines(of: url), ["# Index", "File, Title", "b.wav, Two", "a.wav, One"])
            }
        }
    }

    /// An ordinary worksheet may accompany the list. A hidden sheet or
    /// row cannot reorder the book. Two visible lists leave it alone.
    func testExcelUsesOneVisibleListAndNumericCells() throws {
        let header = xlsxText("A1", "File") + xlsxText("B1", "Track #") + xlsxText("C1", "Title")
        let first = xlsxText("A2", "a.wav") + xlsxNumber("B2", "2") + xlsxText("C2", "Later")
        let second = xlsxText("A4", "b.wav") + xlsxNumber("B4", "1") + xlsxText("C4", "Earlier")
        let rows = """
            <row r="1">\(header)</row><row r="2">\(first)</row>
            <row r="3" hidden="1">\(xlsxText("A3", "wrong.wav"))</row><row r="4">\(second)</row>
            """
        let sheet = XLSXTestSheet(name: "Tracks", rows: rows)
        var other = XLSXTestSheet(name: "Old list", rows: rows, state: "hidden")
        let notes = XLSXTestSheet(name: "Notes", rows: "<row>\(xlsxText("A1", "Instructions"))</row>")
        /// Read the same workbook with its second list hidden or visible.
        func read(_ extra: XLSXTestSheet) throws -> AudioManifest? {
            let url = try makeSheetPackage(named: "Names.xlsx", parts: xlsxParts(sheets: [notes, sheet, extra]))
            return try list(in: url)
        }
        let manifest = try XCTUnwrap(read(other))
        XCTAssertEqual(manifest.tracks, [
            .track(AudioManifestTrack(file: "b.wav", title: "Earlier")),
            .track(AudioManifestTrack(file: "a.wav", title: "Later"))
        ])
        other.state = nil
        XCTAssertNil(try read(other))
    }

    /// A blank template and a filled-in tab give the same single list
    /// whichever one comes first in the workbook.
    func testAnEmptyListTemplateDoesNotCompeteWithARecording() throws {
        let header = "<row>\(xlsxText("A1", "File"))</row>"
        let template = XLSXTestSheet(name: "Template", rows: header)
        let index = XLSXTestSheet(name: "Index", rows: header + "<row>\(xlsxText("A2", "b.wav"))</row>")
        for sheets in [[template, index], [index, template]] {
            let url = try makeSheetPackage(named: "Lists.xlsx", parts: xlsxParts(sheets: sheets))
            XCTAssertEqual(try list(in: url)?.tracks, [.track(AudioManifestTrack(file: "b.wav"))])
        }
    }

    /// A lost shared string in the middle of the header can turn Order
    /// into an unnamed column. Row order would then play the book backwards.
    func testMissingExcelHeadingCannotReverseTheTracks() throws {
        let header = xlsxText("A1", "File") + #"<c r="B1" t="s"><v>0</v></c>"# + xlsxText("C1", "Title")
        let rows = """
            <row>\(header)</row>
            <row>\(xlsxText("A2", "b.wav"))\(xlsxNumber("B2", "2"))\(xlsxText("C2", "Two"))</row>
            <row>\(xlsxText("A3", "a.wav"))\(xlsxNumber("B3", "1"))\(xlsxText("C3", "One"))</row>
            """
        let index = XLSXTestSheet(name: "Index", rows: rows)
        var parts = xlsxParts(sheets: [index], sharedStrings: "<si><t>Order</t></si>")
        let complete = try makeSheetPackage(named: "Index.xlsx", parts: parts)
        XCTAssertEqual(try list(in: complete)?.tracks?.first, .track(AudioManifestTrack(file: "a.wav", title: "One")))
        parts.removeValue(forKey: "xl/sharedStrings.xml")
        let damaged = try makeSheetPackage(named: "Index.xlsx", parts: parts)
        XCTAssertNil(try list(in: damaged))
        XCTAssertEqual(try sheetLines(of: damaged), ["# Index", "File, , Title", "b.wav, 2, Two", "a.wav, 1, One"])
    }

    /// An unreadable tab may contain a competing list. A hidden tab
    /// cannot, and a workbook opened for reading still gives its other rows.
    func testMissingVisibleExcelSheetCannotLeaveAnApparentlyUniqueList() throws {
        let index = XLSXTestSheet(name: "Index", rows: "<row>\(xlsxText("A1", "b.wav"))</row>")
        var other = XLSXTestSheet(name: "Other", rows: "<row>\(xlsxText("A1", "a.wav"))</row>")
        /// Leave the second tab in the workbook but break the link to it
        /// or omit its worksheet altogether.
        func workbook(with sheet: XLSXTestSheet, brokenLink: Bool = false) throws -> URL {
            var parts = xlsxParts(sheets: [index, sheet])
            if brokenLink {
                parts["xl/workbook.xml"] = parts["xl/workbook.xml"]?.replacingOccurrences(of: "rId2", with: "missing")
            } else {
                parts.removeValue(forKey: "xl/worksheets/sheet2.xml")
            }
            return try makeSheetPackage(named: "Incomplete.xlsx", parts: parts)
        }
        let damaged = try workbook(with: other)
        XCTAssertNil(try list(in: damaged))
        XCTAssertNil(try list(in: workbook(with: other, brokenLink: true)))
        XCTAssertEqual(try sheetLines(of: damaged), ["# Index", "b.wav"])
        other.state = "hidden"
        XCTAssertEqual(try list(in: workbook(with: other))?.tracks, [.track(AudioManifestTrack(file: "b.wav"))])
    }

    /// The Excel book reader recovers missing coordinates and keeps the
    /// last value of a cell. A list must not choose a file or a playing
    /// order when two addresses disagree.
    func testExcelTrackAddressesMustAgree() throws {
        /// Try each set of cells after the same File heading.
        func workbook(_ body: String) throws -> URL {
            let rows = "<row>\(xlsxText("A1", "File"))</row>" + body
            let parts = xlsxParts(sheets: [XLSXTestSheet(name: "Index", rows: rows)])
            return try makeSheetPackage(named: "Coordinates.xlsx", parts: parts)
        }
        let sparse = try workbook("<row>\(xlsxText("A4", "b.wav"))</row>")
        XCTAssertEqual(try list(in: sparse)?.tracks, [.track(AudioManifestTrack(file: "b.wav"))])
        let duplicate = try workbook("<row>\(xlsxText("A2", "a.wav"))\(xlsxText("A2", "b.wav"))</row>")
        XCTAssertNil(try list(in: duplicate))
        XCTAssertEqual(try sheetLines(of: duplicate), ["# Index", "File", "b.wav"])
        for body in [
            "<row r=\"2\">\(xlsxText("A3", "b.wav"))</row>",
            "<row>\(xlsxText("A0", "b.wav"))</row>",
            "<row r=\"0\">\(xlsxText("A2", "b.wav"))</row>",
            "<row r=\"3\">\(xlsxText("A3", "b.wav"))</row><row r=\"2\">\(xlsxText("A2", "a.wav"))</row>"
        ] {
            XCTAssertNil(try list(in: workbook(body)), body)
        }
    }

    /// An older Excel workbook may refer to a lost heading or assign two
    /// names to one cell. The ordinary reader salvages what it can. Neither
    /// the surviving order nor the last name can safely arrange a recording.
    func testLegacyExcelNeedsUnambiguousValuesToUseTheList() throws {
        /// Only the reference to the middle heading changes.
        func index(order: BIFFWorkbookBuilder.Cell) throws -> URL {
            let builder = BIFFWorkbookBuilder.oneSheet(cells: [
                (0, 0, .text("File")), (0, 1, order), (0, 2, .text("Title")),
                (1, 0, .text("b.wav")), (1, 1, .number(2)), (1, 2, .text("Two")),
                (2, 0, .text("a.wav")), (2, 1, .number(1)), (2, 2, .text("One"))
            ])
            return try makeSheetFile(named: "Index.xls", builder.file())
        }
        let complete = try index(order: .text("Order"))
        XCTAssertEqual(try list(in: complete)?.tracks?.first, .track(AudioManifestTrack(file: "a.wav", title: "One")))
        let damaged = try index(order: .sharedString(index: 100))
        XCTAssertNil(try list(in: damaged))
        XCTAssertEqual(try sheetLines(of: damaged), ["# Tides", "File, , Title", "b.wav, 2, Two", "a.wav, 1, One"])

        let duplicate = BIFFWorkbookBuilder.oneSheet(cells: [(0, 0, .text("a.wav")), (0, 0, .text("b.wav"))])
        let ambiguous = try makeSheetFile(named: "Twice.xls", duplicate.file())
        XCTAssertNil(try list(in: ambiguous))
        XCTAssertEqual(try sheetLines(of: ambiguous), ["# Tides", "b.wav"])
    }

    /// The old Excel directory counts hidden tabs too. A visible list at
    /// the limit is not unique if a second one sits just beyond the limit.
    func testLegacyExcelCannotLoseACompetingListAtTheSheetLimit() throws {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [
            .init(name: "Hidden", state: 1),
            .init(name: "Index", cells: [(0, 0, .text("b.wav"))]),
            .init(name: "Other", cells: [(0, 0, .text("a.wav"))])
        ]
        let file = try makeSheetFile(named: "Tabs.xls", builder.file())
        var limits = SheetLimits.standard
        limits.sheets = 2
        try SheetLimits.$current.withValue(limits) {
            XCTAssertNil(try list(in: file))
            XCTAssertEqual(try sheetLines(of: file), ["# Index", "b.wav"])
        }
    }

    /// The ZIP and each sheet fit separately, and the visible cells are
    /// tiny. Only the automatic read caps the sum of the expanded sheets.
    func testExcelTrackListSharesItsLimitAcrossWorksheets() throws {
        let padding = String(repeating: " ", count: 16_384)
        let rows = "<row>\(xlsxText("A1", "File"))</row><row>\(xlsxText("A2", "b.wav"))</row>"
        let index = XLSXTestSheet(name: "Tracks", rows: padding + rows)
        let notes = XLSXTestSheet(name: "Notes", rows: padding + "<row>\(xlsxText("A1", "Read me"))</row>")
        let url = try makeSheetPackage(named: "Names.xlsx", parts: xlsxParts(sheets: [index, notes]))
        XCTAssertEqual(try list(in: url)?.tracks, [.track(AudioManifestTrack(file: "b.wav"))])
        try DocumentByteLimit.$current.withValue(24 * 1024) {
            XCTAssertNil(try list(in: url))
            XCTAssertEqual(try sheetLines(of: url), ["# Tracks", "File", "b.wav", "# Notes", "Read me"])
        }
    }

    /// OpenDocument uses the same visible cells, without going through
    /// Markdown where punctuation and cell boundaries would be lost.
    func testOpenDocumentKeepsCellPunctuation() throws {
        let rows = odsRow(odsCell("Filename") + odsCell("Title") + odsCell("Book Author"))
            + odsRow(odsCell("a.wav") + odsCell("A, B | C") + odsCell("Lee, Pat"))
        let url = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        let manifest = try XCTUnwrap(list(in: url, tracks: ["a.wav"]))
        XCTAssertEqual(manifest.bookAuthor, "Lee, Pat")
        XCTAssertEqual(manifest.tracks, [.track(AudioManifestTrack(file: "a.wav", title: "A, B | C"))])
    }

    /// The two file names sound alike when spoken as ordinary spreadsheet
    /// text. Only the one with both spaces may supply the named chapter.
    func testOpenDocumentMatchesAnExplicitRunOfSpaces() throws {
        let rows = odsRow(odsCell("File") + odsCell("Title"))
            + odsRow(odsCell(#"Tape<text:s text:c="2"/>1.wav"#) + odsCell("First"))
        let url = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        let manifest = try XCTUnwrap(list(in: url, tracks: ["Tape 1.wav", "Tape  1.wav"]))
        XCTAssertEqual(manifest.tracks, [.track(AudioManifestTrack(file: "Tape  1.wav", title: "First"))])
        XCTAssertEqual(try sheetLines(of: url), ["# Index", "File, Title", "Tape 1.wav, First"])
    }

    /// Speaking a tab or a line break as a space, or bounding a run of
    /// spaces, must never select a different recording with that spelling.
    func testOpenDocumentCannotMatchAFileByChangingItsWhitespace() throws {
        for separator in ["<text:tab/>", "<text:line-break/>", "</text:p><text:p>", #"<text:s text:c="65"/>"#] {
            let rows = odsRow(odsCell("File")) + odsRow(odsCell("Tape\(separator)1.wav"))
            let url = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
            let clipped = "Tape" + String(repeating: " ", count: 64) + "1.wav"
            XCTAssertNil(try list(in: url, tracks: ["Tape 1.wav", clipped]), separator)
            XCTAssertEqual(try sheetLines(of: url), ["# Index", "File", "Tape 1.wav"], separator)
        }
    }

    /// The optional read can give up, but never on just the rows past a
    /// limit, nor can a bad spreadsheet turn Cancel into a successful import.
    func testBoundsAndCancellation() throws {
        let text = "File,Title\na.wav,One\nb.wav,Two"
        var limits = SheetLimits.standard
        limits.rowsPerSheet = 2
        XCTAssertNil(try SheetLimits.$current.withValue(limits) { try list(text) })
        XCTAssertNil(try DocumentByteLimit.$current.withValue(8) { try list(text) })
        XCTAssertNil(try list("damaged workbook", named: "Tracks.xlsx"))
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try list(text) }) { error in
            XCTAssertTrue(error is ImportCancelled)
        }
    }

    // MARK: - Importing the archive

    /// Add two silent recordings to the files in a Finder-style wrapper,
    /// then import the ZIP into a library folder of this test's own.
    private func importTracks(beside files: [String: Data]) throws -> (book: ImportedBook, archive: URL) {
        let silence = ToneWriting.wave([.silence(1)], sampleRate: 8_000)
        var entries = files
        entries["Sessions/01.wav"] = silence
        entries["Sessions/02.wav"] = silence
        let archive = try makeSheetPackage(named: "Recordings.zip", bytes: entries)
        XCTAssertTrue(LibraryViewModel.isAudioZip(url: archive))
        let path = "Track list \(UUID().uuidString)"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(path, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return (try FileImportService.importAudioZipWithReport(from: archive, toFolder: path), archive)
    }

    /// Replace Existing can add the list to an older import without moving
    /// a file. The old first heading now names the whole group. Skipping its
    /// track must still skip that track alone, with places on the same audio.
    func testReplacementKeepsASkippedTrackUnderItsNewHeading() throws {
        let (before, _) = try importTracks(beside: [:])
        let text = "File,Title,Chapter\n01.wav,Introduction,01\n02.wav,Interview,01"
        let (after, _) = try importTracks(beside: ["Sessions/Index.csv": Data(text.utf8)])
        let old = try XCTUnwrap(BookInfo.load(from: before.book.tmbDirectory).contentIndex)
        let new = try XCTUnwrap(BookInfo.load(from: after.book.tmbDirectory).contentIndex)
        XCTAssertEqual(old.chapters.compactMap(\.audioFilePath), new.chapters.compactMap(\.audioFilePath))
        let skip = SkippedHeading(level: 1, label: "01", chapterIndex: 0, characterOffset: 0, includesSubheadings: true)
        XCTAssertEqual(old.chapters.first?.headings.first?.id, skip.id)
        XCTAssertEqual(new.chapters.first?.headings.first?.id, skip.id)
        let places = PlaceRelocator.Places(
            position: ReadingPosition(chapterIndex: 1, characterOffset: 3),
            bookmarks: [Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: "Question", dateCreated: Date())],
            skippedHeadings: [skip]
        )
        let moved = DuplicateReplacement.movedAudioPlaces(places, from: old, to: new)
        XCTAssertEqual(moved.position, places.position)
        XCTAssertEqual(moved.bookmarks, places.bookmarks)
        XCTAssertEqual(moved.skippedHeadings, [
            SkippedHeading(level: 2, label: "Introduction", chapterIndex: 0, characterOffset: 0,
                           includesSubheadings: true, length: new.chapters.first?.characterCount)
        ])
        XCTAssertTrue(moved.waitingSkippedHeadings.isEmpty)
    }

    /// Two groups with the same label are still different places. A new
    /// track title must not send the second group's skip back to the first.
    func testRetitlingKeepsTheSkipOnTheSameOccurrenceOfAGroup() throws {
        /// Only the title of the last recording changes.
        func index(endingWith title: String) throws -> BookContentIndex {
            let list = "File,Title,Chapter\n01.wav,One,Notes\n02.wav,Two,Talk\n03.wav,\(title),Notes"
            let (imported, _) = try importTracks(beside: [
                "Sessions/Index.csv": Data(list.utf8),
                "Sessions/03.wav": ToneWriting.wave([.silence(1)], sampleRate: 8_000)
            ])
            return try XCTUnwrap(BookInfo.load(from: imported.book.tmbDirectory).contentIndex)
        }
        let old = try index(endingWith: "Three")
        let new = try index(endingWith: "Answers")
        let group = SkippedHeading(level: 1, label: "Notes", chapterIndex: 2, characterOffset: 0)
        let track = SkippedHeading(level: 2, label: "Three", chapterIndex: 2, characterOffset: 0)
        let places = PlaceRelocator.Places(skippedHeadings: [group, track])
        let moved = DuplicateReplacement.movedAudioPlaces(places, from: old, to: new)
        XCTAssertEqual(moved.skippedHeadings, [
            group, SkippedHeading(level: 2, label: "Answers", chapterIndex: 2, characterOffset: 0,
                                  length: new.chapters.last?.characterCount)
        ])
        XCTAssertTrue(moved.waitingSkippedHeadings.isEmpty)
    }

    /// The recorded book opens in list order with its own heading levels.
    /// Name the list once as used, the other book once as left behind.
    func testCSVArrangesTheSavedBookAndAccountsForTheOtherFiles() throws {
        let list = """
            Audio file path,Track order,Title,Chapter,Book,Author
            01.wav,2,Questions,Friday,At the till,Jo Patel
            Sessions/02.wav,1,Demonstration,Friday,,
            """
        let (imported, archive) = try importTracks(beside: [
            "Sessions/Tracks.csv": Data(list.utf8), "Sessions/Extras.cbz": Data("another book".utf8),
            "__MACOSX/Sessions/._Tracks.csv": Data(), "Sessions/cover.jpg": Data()
        ])
        let book = imported.book
        XCTAssertEqual(book.title, "At the till")
        XCTAssertEqual(book.author, "Jo Patel")
        XCTAssertEqual(book.md5Hash, try FileImportService.md5Hash(of: archive))
        XCTAssertEqual(headingLines(of: try openedContent(of: book)), ["1: Friday", "2: Demonstration", "2: Questions"])
        let saved = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        XCTAssertEqual(saved.chapters.compactMap(\.audioFilePath).map { ($0 as NSString).lastPathComponent }, ["02.wav", "01.wav"])
        let found = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL))
        XCTAssertEqual(found.location.prefix, "Sessions/")
        XCTAssertEqual(found.manifest.tracks, [
            .heading("Friday"), .track(AudioManifestTrack(file: "02.wav", title: "Demonstration")),
            .track(AudioManifestTrack(file: "01.wav", title: "Questions"))
        ])
        XCTAssertEqual(imported.archiveLeftovers?.otherBooks, ["Extras.cbz"])
        XCTAssertEqual(
            imported.originalKeptNotice,
            "TextMouth used “Sessions/Tracks.csv” as the track list for “At the till” and kept the archive “Recordings.zip” "
                + "so you can read the whole spreadsheet. Not imported from the archive: “Extras.cbz”. To import the rest, unpack the archive."
        )
    }

    /// The list alone protects the original under Delete After Import and
    /// the copy sent to an iPhone. Its notes still need the whole workbook.
    @MainActor
    func testAUsedWorkbookAloneKeepsTheOriginalArchive() throws {
        let index = try LibraryIndexSandbox.capture()
        defer { index.restore() }
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.deleteAfterImport)
        let rows = odsRow(odsCell("File") + odsCell("Title") + odsCell("Notes"))
            + odsRow(odsCell("02.wav") + odsCell("Welcome") + odsCell("Read before listening"))
        let sheet = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        let (imported, archive) = try importTracks(beside: ["Sessions/Index.ods": try Data(contentsOf: sheet)])
        let original = try Data(contentsOf: archive)
        XCTAssertEqual(headingLines(of: try openedContent(of: imported.book)), ["1: Welcome", "1: 01"])
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertFalse(imported.holdsAllOfOriginal)
        XCTAssertEqual(imported.archiveLeftovers?.otherBooks, [])
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.offersTranscription = { _ in false }
        model.completeSingleImportedBook(imported, originalURL: archive)
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertEqual(model.library.books.map(\.id), [imported.book.id])
        XCTAssertEqual(
            model.errorMessage,
            "TextMouth used “Sessions/Index.ods” as the track list for “Recordings” and kept the archive “Recordings.zip” "
                + "so you can read the whole spreadsheet."
        )
    }

    /// An unknown file or competing lists leave all the recordings in
    /// Finder order. Every sheet is still reported and protected.
    func testUncertainListsLeaveAnOrdinaryAudiobook() throws {
        for files in [
            ["Sessions/Index.csv": Data("File,Title\n02.wav,Welcome\n03.wav,Missing".utf8)],
            ["Sessions/Index.csv": Data("02.wav\n01.wav".utf8), "Sessions/Order.tsv": Data("01.wav\n02.wav".utf8)]
        ] {
            let (imported, _) = try importTracks(beside: files)
            XCTAssertEqual(headingLines(of: try openedContent(of: imported.book)), ["1: 01", "1: 02"])
            XCTAssertNil(AudioManifest.read(inAudioFolder: imported.book.bookFileURL))
            XCTAssertNil(imported.archiveLeftovers?.trackList)
            XCTAssertEqual(imported.archiveLeftovers?.otherBooks, files.keys.map { ($0 as NSString).lastPathComponent }.sorted())
            XCTAssertFalse(imported.mayDeleteOriginal)
            XCTAssertFalse(imported.holdsAllOfOriginal)
        }
    }

    /// A manifest or cue sheet already says how to play these recordings.
    /// The competing CSV remains a named, unused spreadsheet in either case.
    func testManifestAndCueSheetTakePrecedence() throws {
        let csv = Data("File,Title\n02.wav,From CSV".utf8)
        let manifest = Data(#"{"tracks":[{"file":"01.wav","title":"From manifest"}]}"#.utf8)
        let cue = Data("""
            FILE "01.wav" WAVE
              TRACK 01 AUDIO
                TITLE "From cue"
                INDEX 01 00:00:00
            """.utf8)
        for (name, bytes, title) in [("manifest.json", manifest, "From manifest"), ("Album.cue", cue, "From cue")] {
            let (imported, _) = try importTracks(beside: ["Sessions/Index.csv": csv, "Sessions/\(name)": bytes])
            XCTAssertEqual(headingLines(of: try openedContent(of: imported.book)), ["1: \(title)", "1: 02"])
            XCTAssertEqual(imported.archiveLeftovers?.otherBooks, ["Index.csv"])
            XCTAssertNil(imported.archiveLeftovers?.trackList)
        }
    }
}
