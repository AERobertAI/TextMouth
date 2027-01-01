import XCTest
@testable import TextMouth
@testable import TextMouthParsers
@testable import TextMouthSearch
import UniformTypeIdentifiers

/// The encoding a text book was guessed to be in (FMT16), kept in the book's
/// row, its package record, and its removal marker, so that every later
/// reading of the book uses it: written only for a book that has one, read
/// from files written before it existed, and repaired when it is damaged.
final class BookTextEncodingTests: XCTestCase {

    // MARK: - Fixtures

    /// A plain-text book guessed to be in `encoding`, nil for none.
    private func book(encoding: String?, format: BookFormat = .txt) -> Book {
        Book(
            title: "Ledger", format: format, filePath: "/nowhere/Ledger.\(format.fileExtensions.first ?? "txt")",
            md5Hash: "text-encoding-fixture", tmbDirectoryName: "Ledger.tmb", textEncoding: encoding
        )
    }

    /// The JSON a library row of `book` is written as.
    private func row(of book: Book) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
    }

    /// The book a library row's JSON decodes as.
    private func decoded(_ row: [String: Any]) throws -> Book {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Book.self, from: JSONSerialization.data(withJSONObject: row))
    }

    // MARK: - The Library Row

    /// A book guessed to be in an encoding writes it in its row, and reads it
    /// back; a book with none writes no key, so every other row of the
    /// library is exactly as it was.
    func testARowHoldsTheEncodingOnlyForABookThatHasOne() throws {
        let guessed = try row(of: book(encoding: "windows-1251"))
        XCTAssertEqual(guessed["textEncoding"] as? String, "windows-1251")
        XCTAssertEqual(try decoded(guessed).textEncoding, "windows-1251")

        XCTAssertNil(try row(of: book(encoding: nil))["textEncoding"])
    }

    /// A row written before the field existed, or one whose value cannot be
    /// read, decodes with no encoding and keeps the rest of the book: the
    /// whole library does not fail over one damaged field, and the book is
    /// read as every book was before guesses were recorded.
    func testARowWithoutTheFieldOrWithAnUnreadableOneDecodesWithNone() throws {
        var older = try row(of: book(encoding: "koi8-r"))
        older.removeValue(forKey: "textEncoding")
        XCTAssertNil(try decoded(older).textEncoding)

        var damaged = try row(of: book(encoding: "koi8-r"))
        damaged["textEncoding"] = 17
        let repaired = try decoded(damaged)
        XCTAssertNil(repaired.textEncoding)
        XCTAssertEqual(repaired.title, "Ledger")
        XCTAssertEqual(repaired.format, .txt)
    }

    // MARK: - The Package Record

    /// The package record keeps the encoding in its metadata, written to
    /// bookInfo.json and read from it, and the book made from the record has it.
    func testThePackageRecordKeepsTheEncoding() throws {
        let guessed = book(encoding: "shift_jis")
        let info = guessed.makeBookInfo()
        XCTAssertEqual(info.metadata.textEncoding, "shift_jis")

        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try info.save(to: package)
        let loaded = try BookInfo.load(from: package)
        XCTAssertEqual(loaded.metadata.textEncoding, "shift_jis")
        let rebuilt = Book(record: loaded, filePath: guessed.filePath, folderPath: "", tmbDirectoryName: "Ledger.tmb")
        XCTAssertEqual(rebuilt.textEncoding, "shift_jis")

        XCTAssertNil(book(encoding: nil).makeBookInfo().metadata.textEncoding)
    }

    /// A record written before the field existed loads, and the book made
    /// from it has no encoding.
    func testARecordWithoutTheFieldStillLoads() throws {
        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try book(encoding: "koi8-r").makeBookInfo().save(to: package)

        let recordURL = TextMouthPaths.bookInfoPath(in: package)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any])
        var metadata = try XCTUnwrap(record["metadata"] as? [String: Any])
        XCTAssertEqual(metadata["textEncoding"] as? String, "koi8-r")
        metadata["textEncoding"] = nil
        record["metadata"] = metadata
        try JSONSerialization.data(withJSONObject: record).write(to: recordURL)

        let info = try BookInfo.load(from: package)
        XCTAssertNil(info.metadata.textEncoding)
        XCTAssertNil(Book(record: info, filePath: "/nowhere/Ledger.txt", folderPath: "", tmbDirectoryName: "Ledger.tmb").textEncoding)
    }

    /// A record whose encoding cannot be read (a number, a list, an object)
    /// loads with no encoding and keeps the rest of the book, as a row does:
    /// one damaged field does not fail the whole record, which would take
    /// the book's place, bookmarks, and settings with it. A value that reads
    /// is kept, and a null is none.
    func testARecordWithAnUnreadableEncodingStillLoadsWithNone() throws {
        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let recordURL = TextMouthPaths.bookInfoPath(in: package)
        func load(withEncoding value: Any) throws -> BookInfo {
            try book(encoding: "koi8-r").makeBookInfo().save(to: package)
            var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any])
            var metadata = try XCTUnwrap(record["metadata"] as? [String: Any])
            metadata["textEncoding"] = value
            record["metadata"] = metadata
            try JSONSerialization.data(withJSONObject: record).write(to: recordURL)
            return try BookInfo.load(from: package)
        }

        XCTAssertEqual(try load(withEncoding: "windows-1251").metadata.textEncoding, "windows-1251")
        XCTAssertNil(try load(withEncoding: NSNull()).metadata.textEncoding)
        for damaged in [17, ["koi8-r"], ["name": "koi8-r"], true] as [Any] {
            let info = try load(withEncoding: damaged)
            XCTAssertNil(info.metadata.textEncoding, "\(damaged)")
            XCTAssertEqual(info.metadata.title, "Ledger", "\(damaged)")
            XCTAssertEqual(info.metadata.format, .txt, "\(damaged)")
        }
    }

    /// A save of a row that lost its encoding keeps the stored record's, and
    /// a row's own encoding wins.
    func testTheStoredRecordsEncodingSurvivesARowThatLostIt() {
        let guessed = book(encoding: "windows-1250")
        let stored = StoredBookRecord(info: guessed.makeBookInfo(), keepsContentIndex: false)

        var lost = guessed
        lost.textEncoding = nil
        XCTAssertEqual(lost.bookInfo(replacing: stored, contentIndex: nil).metadata.textEncoding, "windows-1250")
        XCTAssertNil(lost.bookInfo(replacing: nil, contentIndex: nil).metadata.textEncoding)

        var changed = guessed
        changed.textEncoding = "iso-8859-2"
        XCTAssertEqual(changed.bookInfo(replacing: stored, contentIndex: nil).metadata.textEncoding, "iso-8859-2")
    }

    // MARK: - The Removal Marker

    /// The marker written when a book is removed from the library only keeps
    /// the encoding, which bookInfo.json, deleted by the removal, also held;
    /// a marker written before the field existed has none and still reads.
    func testTheMarkerKeepsTheEncodingAndAnOlderMarkerHasNone() throws {
        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let guessed = book(encoding: "euc-kr")
        XCTAssertEqual(RemovedFromLibraryMarker(book: guessed).textEncoding, "euc-kr")

        try RemovedFromLibraryMarker(book: guessed).write(into: package)
        XCTAssertEqual(try RemovedFromLibraryMarker.read(in: package).textEncoding, "euc-kr")

        // Take the field out of the file, as a marker from an earlier build.
        let url = TextMouthPaths.removedFromLibraryMarkerPath(in: package)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        fields.removeValue(forKey: "textEncoding")
        try JSONSerialization.data(withJSONObject: fields).write(to: url)

        let older = try RemovedFromLibraryMarker.read(in: package)
        XCTAssertEqual(older.bookID, guessed.id)
        XCTAssertNil(older.textEncoding)
    }

    /// A text book rebuilt from its marker (its record is gone) is read in
    /// the encoding the marker keeps; a book of a format that has no use for
    /// an encoding (an EPUB, whatever the marker holds) takes none from it.
    func testABookRebuiltFromItsMarkerKeepsItsEncoding() throws {
        let cases: [(format: BookFormat, fileName: String, encoding: String?)] = [
            (.txt, "Ledger.txt", "windows-1251"),
            (.markdown, "Ledger.md", "windows-1251"),
            (.webVTT, "Ledger.vtt", "windows-1251"),
            (.subRip, "Ledger.srt", "windows-1251"),
            (.lrc, "Ledger.lrc", "windows-1251"),
            (.ttml, "Ledger.ttml", nil),
            (.epub, "Ledger.epub", nil),
        ]
        for (format, fileName, expected) in cases {
            let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("Hello\n".utf8).write(to: package.appendingPathComponent(fileName))
            let marker = RemovedFromLibraryMarker(book: book(encoding: "windows-1251", format: format))

            let rebuilt = try FileImportService.reconstructedBook(
                inPackage: package, marker: marker, folderPath: "", dateAdded: Date()
            )
            XCTAssertEqual(rebuilt.format, format, fileName)
            XCTAssertEqual(rebuilt.textEncoding, expected, fileName)
        }
    }

    // MARK: - Formats

    /// Plain text, captions but TTML's, Markdown, HTML, and delimited text go
    /// through the text file decoder and so have an encoding to guess.
    func testFormatsUsingTheTextFileDecoder() {
        XCTAssertEqual(
            Set(BookFormat.allCases.filter(\.usesTextFileDecoder)), [.txt, .webVTT, .subRip, .lrc, .markdown, .html, .csv]
        )
    }

    // MARK: - Who Decided (encodingchoice)

    /// A book whose encoding the listener decided, `source`, with the
    /// encoding `encoding`.
    private func book(encoding: String?, source: TextEncodingSource?, format: BookFormat = .txt) -> Book {
        var decided = book(encoding: encoding, format: format)
        decided.textEncodingSource = source
        return decided
    }

    /// The source is written by its saved names, "chosen" and "automatic",
    /// and read back; a book nobody chose for writes no key, so its row is
    /// exactly as it was.
    func testARowHoldsWhoDecidedOnlyWhenTheListenerDid() throws {
        let chosen = try row(of: book(encoding: "koi8-r", source: .chosen))
        XCTAssertEqual(chosen["textEncodingSource"] as? String, "chosen")
        XCTAssertEqual(try decoded(chosen).textEncodingSource, .chosen)
        XCTAssertEqual(try decoded(chosen).textEncoding, "koi8-r")

        let automatic = try row(of: book(encoding: nil, source: .automatic))
        XCTAssertEqual(automatic["textEncodingSource"] as? String, "automatic")
        XCTAssertNil(automatic["textEncoding"])
        XCTAssertEqual(try decoded(automatic).textEncodingRecord, TextEncodingRecord(identifier: nil, source: .automatic))

        XCTAssertNil(try row(of: book(encoding: "windows-1251"))["textEncodingSource"])
    }

    /// A row written before the field existed decodes as the import's; one
    /// whose value cannot be read, as a later TextMouth's might be, does too,
    /// keeping its encoding (which then reads as a guess) and the rest of
    /// the book.
    func testARowWithoutTheSourceOrWithAnUnreadableOneDecodesAsTheImports() throws {
        var older = try row(of: book(encoding: "koi8-r", source: .chosen))
        older.removeValue(forKey: "textEncodingSource")
        XCTAssertEqual(try decoded(older).textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: nil))

        for damaged in ["picked", 17, ["chosen"]] as [Any] {
            var row = try row(of: book(encoding: "koi8-r", source: .chosen))
            row["textEncodingSource"] = damaged
            let repaired = try decoded(row)
            XCTAssertNil(repaired.textEncodingSource, "\(damaged)")
            XCTAssertEqual(repaired.textEncoding, "koi8-r", "\(damaged)")
            XCTAssertEqual(repaired.title, "Ledger", "\(damaged)")
        }
    }

    /// The package record keeps who decided, written to bookInfo.json and
    /// read from it, and the book made from the record has it.
    func testThePackageRecordKeepsWhoDecided() throws {
        let chosen = book(encoding: "utf-8", source: .chosen)
        let info = chosen.makeBookInfo()
        XCTAssertEqual(info.metadata.textEncodingRecord, TextEncodingRecord(identifier: "utf-8", source: .chosen))

        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try info.save(to: package)
        let loaded = try BookInfo.load(from: package)
        XCTAssertEqual(loaded.metadata.textEncodingSource, .chosen)
        let rebuilt = Book(record: loaded, filePath: chosen.filePath, folderPath: "", tmbDirectoryName: "Ledger.tmb")
        XCTAssertEqual(rebuilt.textEncodingRecord, chosen.textEncodingRecord)
    }

    /// A record without the source, or with one that cannot be read, loads
    /// with none, keeping its encoding and the rest of the record.
    func testARecordWithoutTheSourceOrWithAnUnreadableOneStillLoads() throws {
        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let recordURL = TextMouthPaths.bookInfoPath(in: package)
        func load(withSource value: Any?) throws -> BookInfo {
            try book(encoding: "koi8-r", source: .chosen).makeBookInfo().save(to: package)
            var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any])
            var metadata = try XCTUnwrap(record["metadata"] as? [String: Any])
            XCTAssertEqual(metadata["textEncodingSource"] as? String, "chosen")
            metadata["textEncodingSource"] = value
            record["metadata"] = metadata
            try JSONSerialization.data(withJSONObject: record).write(to: recordURL)
            return try BookInfo.load(from: package)
        }

        XCTAssertEqual(try load(withSource: "automatic").metadata.textEncodingSource, .automatic)
        for damaged in [nil, NSNull(), "picked", 3] as [Any?] {
            let info = try load(withSource: damaged)
            XCTAssertNil(info.metadata.textEncodingSource, "\(String(describing: damaged))")
            XCTAssertEqual(info.metadata.textEncoding, "koi8-r", "\(String(describing: damaged))")
            XCTAssertEqual(info.metadata.title, "Ledger", "\(String(describing: damaged))")
        }
    }

    /// The encoding and who decided it go into the record as one. A
    /// decision the record holds is a re-read's, which only the next
    /// re-read's write replaces: a row that lags behind it, saved with or
    /// without an index, keeps it (review of October 24, finding 5), and the
    /// next re-read records its own, Automatic with no encoding left to
    /// record included. Over a record that names no decision, a row that
    /// holds either writes its own, so a guess never takes another's source,
    /// and only a row that holds neither takes the record's pair.
    func testTheEncodingAndWhoDecidedGoIntoTheRecordAsOne() {
        let chosen = StoredBookRecord(
            info: book(encoding: "koi8-r", source: .chosen).makeBookInfo(), keepsContentIndex: true
        )
        let guessed = StoredBookRecord(info: book(encoding: "koi8-r").makeBookInfo(), keepsContentIndex: true)
        let index = BookContentIndex.build(fromChapters: [Chapter(title: "One", text: "one two")], format: .txt)
        func written(
            _ row: Book, over stored: StoredBookRecord?, index: BookContentIndex? = nil, deciding: Bool = false
        ) -> TextEncodingRecord {
            row.bookInfo(replacing: stored, contentIndex: index, decidingTextEncoding: deciding)
                .metadata.textEncodingRecord
        }
        let koi8Chosen = TextEncodingRecord(identifier: "koi8-r", source: .chosen)
        let cp866Chosen = book(encoding: "cp866", source: .chosen)
        let automaticWithNothing = book(encoding: nil, source: .automatic)

        // The record's decision, kept by a lagging row with or without an index.
        for row in [book(encoding: "windows-1251"), automaticWithNothing, cp866Chosen] {
            XCTAssertEqual(written(row, over: chosen), koi8Chosen, "\(row.textEncodingRecord)")
            XCTAssertEqual(written(row, over: chosen, index: index), koi8Chosen, "\(row.textEncodingRecord)")
        }
        // Replaced by the next re-read's decision.
        XCTAssertEqual(
            written(automaticWithNothing, over: chosen, index: index, deciding: true),
            TextEncodingRecord(identifier: nil, source: .automatic)
        )
        XCTAssertEqual(
            written(cp866Chosen, over: chosen, index: index, deciding: true),
            TextEncodingRecord(identifier: "cp866", source: .chosen)
        )

        // No decision in the record: the row's own, or else the record's.
        XCTAssertEqual(
            written(book(encoding: "windows-1251"), over: guessed),
            TextEncodingRecord(identifier: "windows-1251", source: nil)
        )
        XCTAssertEqual(
            written(book(encoding: "koi8-r", source: .chosen), over: guessed), koi8Chosen,
            "a decision a record lost, as an older build rewrites it, goes back"
        )
        XCTAssertEqual(written(book(encoding: nil), over: guessed), TextEncodingRecord(identifier: "koi8-r", source: nil))
        XCTAssertEqual(written(book(encoding: nil), over: chosen), koi8Chosen)
        XCTAssertEqual(written(book(encoding: nil), over: nil), .unrecorded)
    }

    /// The removal marker keeps who decided, so a book added back keeps the
    /// listener's choice; a marker without the field, or with one that
    /// cannot be read, still reads, with none.
    func testTheMarkerKeepsWhoDecided() throws {
        let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let chosen = book(encoding: "koi8-r", source: .chosen)
        try RemovedFromLibraryMarker(book: chosen).write(into: package)
        XCTAssertEqual(try RemovedFromLibraryMarker.read(in: package).textEncodingSource, .chosen)

        let url = TextMouthPaths.removedFromLibraryMarkerPath(in: package)
        for value in [nil, "picked", 5] as [Any?] {
            try RemovedFromLibraryMarker(book: chosen).write(into: package)
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            fields["textEncodingSource"] = value
            try JSONSerialization.data(withJSONObject: fields).write(to: url)
            let marker = try RemovedFromLibraryMarker.read(in: package)
            XCTAssertEqual(marker.bookID, chosen.id, "\(String(describing: value))")
            XCTAssertNil(marker.textEncodingSource, "\(String(describing: value))")
            XCTAssertEqual(marker.textEncoding, "koi8-r", "\(String(describing: value))")
        }
        XCTAssertNil(RemovedFromLibraryMarker(book: book(encoding: "koi8-r")).textEncodingSource)
    }

    /// A text book rebuilt from its marker keeps who decided; a book of a
    /// format that has no use for an encoding takes neither.
    func testABookRebuiltFromItsMarkerKeepsWhoDecided() throws {
        for (format, fileName, expected) in [
            (BookFormat.txt, "Ledger.txt", TextEncodingRecord(identifier: "koi8-r", source: .chosen)),
            (.epub, "Ledger.epub", TextEncodingRecord.unrecorded),
        ] {
            let package = try makeSandboxDirectory("TextEncoding").appendingPathComponent("Ledger.tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("Hello\n".utf8).write(to: package.appendingPathComponent(fileName))
            let marker = RemovedFromLibraryMarker(book: book(encoding: "koi8-r", source: .chosen, format: format))
            let rebuilt = try FileImportService.reconstructedBook(
                inPackage: package, marker: marker, folderPath: "", dateAdded: Date()
            )
            XCTAssertEqual(rebuilt.textEncodingRecord, expected, fileName)
        }
    }

    /// How a book's record says to read its file: a choice whatever the
    /// bytes say, a guess (the import's or Automatic's) only when they name
    /// no encoding, and with nothing recorded as every book was read before
    /// guesses. A source without an encoding chooses nothing.
    func testTheReadingPolicyOfARecord() {
        XCTAssertEqual(TextEncodingRecord.unrecorded.policy, .fallback)
        XCTAssertEqual(TextEncodingRecord(identifier: "koi8-r", source: nil).policy, .recorded("koi8-r"))
        XCTAssertEqual(TextEncodingRecord(identifier: "koi8-r", source: .automatic).policy, .recorded("koi8-r"))
        XCTAssertEqual(TextEncodingRecord(identifier: "koi8-r", source: .chosen).policy, .chosen("koi8-r"))
        XCTAssertEqual(TextEncodingRecord(identifier: nil, source: .automatic).policy, .fallback)
        XCTAssertEqual(TextEncodingRecord(identifier: nil, source: .chosen).policy, .fallback)
        XCTAssertTrue(TextEncodingRecord(identifier: "utf-8", source: .chosen).isChosen)
        XCTAssertFalse(TextEncodingRecord(identifier: nil, source: .chosen).isChosen)
        XCTAssertTrue(TextEncodingRecord.unrecorded.isEmpty)
        XCTAssertFalse(TextEncodingRecord(identifier: nil, source: .automatic).isEmpty)
    }
}

extension BookTextEncodingTests {
    /// A caption book is an editable, indexed text book. Opening its cache,
    /// parsing the original and reading the package record agree on format.
    /// TTML's XML names its encoding, so there is none to choose.
    func testCaptionImportsKeepSourceAndLiteralTextThroughReopening() throws {
        let folder = try makeSandboxDirectory("CaptionBooks")
        // What each kind of file holds before and after one caption's words.
        let types: [(format: BookFormat, before: String, after: String)] = [
            (.webVTT, "WEBVTT\n\n00:01 --> 00:02\n", "\n"),
            (.subRip, "1\n00:01 --> 00:02\n", "\n"),
            (.lrc, "[00:01.00]", "\n"),
            (.ttml, #"<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1s" end="2s">"#, "</p></div></body></tt>"),
        ]
        for (format, before, after) in types {
            let captions = try XCTUnwrap(format.captionFormat)
            let file = folder.appendingPathComponent("Interview." + captions.fileExtension.uppercased())
            let source = Data((before + "# Which *one*?" + after).utf8)
            try source.write(to: file)
            let book = try importedForTest(file).book
            XCTAssertEqual(book.format, format)
            XCTAssertEqual(book.format.displayName, captions.name)
            let type = try XCTUnwrap(UTType(filenameExtension: captions.fileExtension))
            XCTAssertTrue(FileImportService.supportedTypes.contains(type))
            XCTAssertEqual(book.offersTextEncodingChoice, format != .ttml)
            XCTAssertTrue(BookTextEditSessions.canEditText(of: book, isTranscribed: false))
            XCTAssertEqual(book.title, "Interview")
            XCTAssertEqual(try Data(contentsOf: book.bookFileURL), source)
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.format, format)
            XCTAssertEqual(try decoded(row(of: book)).format, format)
            XCTAssertEqual(try FileImportService.importHash(of: file), book.md5Hash)
            let content = try openedContent(of: book)
            XCTAssertNil(content.transcript)
            XCTAssertEqual(content.allText, "# Which *one*?")
            XCTAssertEqual(content.contentIndex.format, format)
            let direct = try BookParser.parse(url: file, format: format)
            XCTAssertEqual(direct.allText, content.allText)
            XCTAssertEqual(direct.contentIndex.format, format)

            // The copy in the package, not the outside source, feeds a stale cache.
            let revised = Data((before + "Second take." + after).utf8)
            try revised.write(to: file)
            XCTAssertNotEqual(try FileImportService.importHash(of: file), book.md5Hash)
            XCTAssertEqual(try openedContent(of: book).allText, content.allText)
            try revised.write(to: book.bookFileURL)
            XCTAssertEqual(try openedContent(of: book).allText, "Second take.")
        }
    }

    /// A chosen legacy encoding is applied before reading the times, also
    /// when regenerating content.md. The last byte is Cyrillic in Windows-1251.
    func testCaptionsUseTheChosenEncodingOnBothReadingPaths() throws {
        let folder = try makeSandboxDirectory("CaptionEncoding")
        for (format, times) in [(BookFormat.subRip, "1\r\n00:00:00,000 --> 00:00:01,000\r\n"), (.lrc, "[00:00.00]")] {
            let file = folder.appendingPathComponent("Roll.\(try XCTUnwrap(format.fileExtensions.first))")
            try (Data(times.utf8) + Data([0xC0])).write(to: file)
            var book = try importedForTest(file).book
            book.textEncoding = "windows-1251"
            book.textEncodingSource = .chosen
            XCTAssertEqual(try MarkdownCacheService.extractedMarkdown(for: book, includesPages: true), "А")
            XCTAssertEqual(try BookParser.parse(url: file, format: format, encodingPolicy: .chosen("windows-1251")).allText, "А")
            XCTAssertEqual(try BookParser.parse(url: file, format: format, encodingPolicy: .chosen("windows-1252")).allText, "À")
        }
    }

    /// A book with no timed words, or a damaged one, never gets published or
    /// loses its original.
    @MainActor
    func testCaptionBookWithoutWordsReportsTheReaderReason() throws {
        let folder = try makeSandboxDirectory("NoCaptions")
        for (name, text, reason) in [
            ("Empty.srt", "1\n00:01 --> 00:02\n", "The SubRip file holds no timed text TextMouth can use."),
            ("Untimed.lrc", "[ti:Evening Tide]\nRow home.\n", "The LRC file holds no timed text TextMouth can use."),
            (
                "Cut.ttml", #"<tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="0s" end="1s">Row home.</p>"#,
                "The file isn't a TTML transcript TextMouth can read."
            ),
        ] {
            let file = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            try assertImportRefused(file, saying: reason)
        }
    }

    /// A sparse file tests the boundary before copying. A later read of
    /// that same path checks the limit independently of the import.
    func testCaptionSizeLimitAppliesBeforeHashingAndOnReread() throws {
        let file = try makeSandboxDirectory("LargeCaptions").appendingPathComponent("Notes.vtt")
        try Data("WEBVTT\n\n00:01 --> 00:02\nYes.\n\n".utf8).write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        let limit = TimedTextLimits.localFileBytes
        try handle.truncate(atOffset: UInt64(limit + 1))
        try handle.close()
        XCTAssertThrowsError(try FileImportService.importHash(of: file)) {
            XCTAssertEqual($0 as? TimedTextError, .tooLarge(byteLimit: limit))
        }
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: file)) {
            XCTAssertEqual(($0 as? ImportFailure)?.underlying as? TimedTextError, .tooLarge(byteLimit: limit))
        }
        // TTML, which the text decoder never reads, is bounded all the same.
        for format in [BookFormat.webVTT, .ttml] {
            XCTAssertThrowsError(try BookParser.parse(url: file, format: format)) {
                XCTAssertEqual($0 as? TimedTextError, .tooLarge(byteLimit: limit))
            }
        }
    }
}

extension BookTextEncodingTests {
    /// A byte-order mark and Windows line ends are signatures, and a cut
    /// multibyte character in a later cue cannot change the title's encoding.
    func testCaptionHeaderSurvivesATruncatedUTF8Sample() throws {
        let file = try makeSandboxDirectory("CaptionSample").appendingPathComponent("Show.en.vtt")
        let prefix = "\u{FEFF}WEBVTT\r\nTitle: Reçu\r\nLanguage: fr\r\n\r\n00:00 --> 00:02\r\n"
        let padding = String(repeating: "x", count: max(0, 4095 - prefix.utf8.count))
        try Data((prefix + padding + "字").utf8).write(to: file)
        let metadata = ImportedFileMetadata.read(from: file, format: .webVTT)
        XCTAssertEqual(metadata.title, "Reçu")
        XCTAssertEqual(metadata.language, "fr")

        // A refresh with no supplied title uses the same stem as import.
        try Data("WEBVTT\n\n00:00 --> 00:02\nHello".utf8).write(to: file)
        XCTAssertEqual(ImportedFileMetadata.read(from: file, format: .webVTT).title, "Show")
        XCTAssertEqual(ImportedFileMetadata.read(from: file, format: .webVTT, fallbackTitle: "Kept").title, "Kept")
    }

    /// A header wins over a filename hint. Title-like words inside a cue
    /// stay in the book. The language survives a package reconstruction.
    func testCaptionLanguageAndTitleComeFromHeaderThenFileName() throws {
        let folder = try makeSandboxDirectory("CaptionHeader")
        let file = folder.appendingPathComponent("Lesson.en.vtt")
        let text = "WEBVTT\nKind: captions\nLanguage: fr_CA\nTitle: Le reçu\n\n00:00 --> 00:01\nTitle: 3"
        try Data(text.utf8).write(to: file)
        let book = try importedForTest(file).book
        XCTAssertEqual(book.title, "Le reçu")
        XCTAssertEqual(book.epubLanguage, "fr-CA")
        XCTAssertEqual(try openedContent(of: book).allText, "Title: 3")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.language, "fr-CA")
        let srt = folder.appendingPathComponent("Lesson.en.srt")
        try Data("1\n00:00 --> 00:01\nReceipt".utf8).write(to: srt)
        let lesson = try importedForTest(srt).book
        XCTAssertEqual(lesson.title, "Lesson")
        XCTAssertEqual(lesson.epubLanguage, "en")
        let restored = try FileImportService.reconstructedBook(
            inPackage: lesson.tmbDirectory, marker: RemovedFromLibraryMarker(book: lesson), folderPath: "", dateAdded: Date()
        )
        XCTAssertEqual(restored.epubLanguage, "en")
        let revision = folder.appendingPathComponent("Lesson.02.srt")
        try Data("Language: ??\n\n00:00 --> 00:01\nReceipt".utf8).write(to: revision)
        let unnamed = ImportedFileMetadata.read(from: revision, format: .subRip)
        XCTAssertEqual(unnamed.title, "Lesson.02")
        XCTAssertNil(unnamed.language)
        // "und" says that the file names no language, so the name's stands.
        try Data("WEBVTT\nLanguage: und\n\n00:00 --> 00:01\nReceipt".utf8).write(to: file)
        XCTAssertEqual(ImportedFileMetadata.read(from: file, format: .webVTT).language, "en")
    }

    /// An LRC file's title and artist tags name its book and its author, and
    /// a TTML file's title and language its book. A blank title, and an
    /// artist too long to be a name, leave the file's own name and no author.
    func testLRCAndTTMLFilesNameTheirBooks() throws {
        let folder = try makeSandboxDirectory("CaptionNames")
        func imported(_ name: String, _ text: String) throws -> Book {
            let file = folder.appendingPathComponent(name)
            try Data(text.utf8).write(to: file)
            return try importedForTest(file).book
        }

        let song = try imported("Track 4.en.lrc", "[ar:The Ferrymen]\n[ti:Evening Tide]\n[00:01.00]Row home.")
        XCTAssertEqual(song.title, "Evening Tide")
        XCTAssertEqual(song.author, "The Ferrymen")
        XCTAssertEqual(song.epubLanguage, "en")
        XCTAssertEqual(try openedContent(of: song).allText, "Row home.")

        let artist = String(repeating: "a", count: 257)
        let unnamed = try imported("Track 5.lrc", "[ti:]\n[ar:\(artist)]\n[00:01.00]Row home.")
        XCTAssertEqual(unnamed.title, "Track 5")
        XCTAssertEqual(unnamed.author, Book.unknownAuthor)

        let lesson = try imported("Lesson.en.dfxp", """
            <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" xml:lang="fr_CA">
            <head><metadata><ttm:title>Le reçu</ttm:title></metadata></head>
            <body><div><p begin="0s" end="1s">Bonjour.</p></div></body></tt>
            """)
        XCTAssertEqual(lesson.format, .ttml)
        XCTAssertEqual(lesson.title, "Le reçu")
        XCTAssertEqual(lesson.epubLanguage, "fr-CA")
        XCTAssertEqual(try openedContent(of: lesson).allText, "Bonjour.")
    }

    /// A text file whose lines look like an LRC file's is a text file by its
    /// name, and keeps its times and tags as words.
    func testATextFileThatLooksLikeLRCIsReadAsText() throws {
        let file = try makeSandboxDirectory("LooksLikeLRC").appendingPathComponent("Minutes.txt")
        try Data("[ti:Evening Tide]\n\n[00:01.00]Row home.\n".utf8).write(to: file)
        let book = try importedForTest(file).book
        XCTAssertEqual(book.format, .txt)
        XCTAssertEqual(book.title, "Minutes")
        let text = try openedContent(of: book).allText
        for line in ["[ti:Evening Tide]", "[00:01.00]Row home."] {
            XCTAssertTrue(text.contains(line), text)
        }
    }
}

extension BookTextEncodingTests {
    /// The same package as plain text supplies search, all four export
    /// choices and the original to sync. A phrase crosses a cue boundary.
    func testCaptionTextFeedsSearchExportAndSync() throws {
        let file = try makeSandboxDirectory("CaptionSearch").appendingPathComponent("Order.vtt")
        try Data("WEBVTT\n\n00:00 --> 00:01\nHold the\n\n00:01 --> 00:02\nreceipt.".utf8).write(to: file)
        let book = try importedForTest(file).book
        let content = try openedContent(of: book)
        let corpus = BookSearchCorpus(
            chapterTexts: content.chapters.map(\.text), chapterTitles: content.chapters.map(\.title),
            headings: content.allHeadings, bookTitle: book.title
        )
        guard case .matches(let matches, false) = try BookSearchEngine.search(query: "the receipt", useRegex: false, in: corpus)
        else { return XCTFail("Expected an ordinary phrase search") }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(try BookSearchEngine.search(query: "00:01", useRegex: false, in: corpus), .matches([], isTruncated: false))
        let offer = BookExportService.offer(for: book)
        XCTAssertEqual(offer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio])
        XCTAssertEqual(offer.item(.originalFile)?.suggestedName, file.lastPathComponent)
        XCTAssertEqual(BookDataTravel.verdict(forFile: book.bookFileURL.lastPathComponent), .travels(.files))
    }
}
