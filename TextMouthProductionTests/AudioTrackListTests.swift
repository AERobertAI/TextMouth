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
            return try AudioTrackList.manifest(at: url, named: url.lastPathComponent, tracks: ["a.wav", "b.wav"])
        }
        let manifest = try XCTUnwrap(read(other))
        XCTAssertEqual(manifest.tracks, [
            .track(AudioManifestTrack(file: "b.wav", title: "Earlier")),
            .track(AudioManifestTrack(file: "a.wav", title: "Later"))
        ])
        other.state = nil
        XCTAssertNil(try read(other))
    }

    /// OpenDocument uses the same visible cells, without going through
    /// Markdown where punctuation and cell boundaries would be lost.
    func testOpenDocumentKeepsCellPunctuation() throws {
        let rows = odsRow(odsCell("Filename") + odsCell("Title") + odsCell("Book Author"))
            + odsRow(odsCell("a.wav") + odsCell("A, B | C") + odsCell("Lee, Pat"))
        let url = try makeODSPackage(content: odsContentXML(odsTable("Index", rows)))
        let manifest = try XCTUnwrap(AudioTrackList.manifest(at: url, named: url.lastPathComponent, tracks: ["a.wav"]))
        XCTAssertEqual(manifest.bookAuthor, "Lee, Pat")
        XCTAssertEqual(manifest.tracks, [.track(AudioManifestTrack(file: "a.wav", title: "A, B | C"))])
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
}
