import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Cancel must reach the import as ImportCancelled, the one error the library
/// dismisses quietly. Exercise each reader before a later check can hide a miss.
final class PackageImportCancellationTests: XCTestCase {
    /// Run a fresh read with Cancel already pressed. Report both a swallowed
    /// cancellation and a cancellation mistaken for damage at the calling line.
    private func assertCancelled<Value>(
        _ read: () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try read(), file: file, line: line) { error in
                XCTAssertTrue(error is ImportCancelled, "Expected ImportCancelled, got \(error)", file: file, line: line)
            }
        }
    }

    /// A part that crosses the parser's 1,024 starts but stays below the
    /// guard's 4,096. Even elements a reader ignores have to count.
    private func parserPart(root: String) throws -> Data {
        let children = String(repeating: "<extra/>", count: 1_024)
        let part = Data("<\(root)>\(children)</\(root)>".utf8)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertNil(try XMLInputGuard.problem(throwingWhenCancelled: part), "The guard must let the parser run")
        }
        return part
    }

    /// Each Word part gets its own parser. Calling each directly avoids the
    /// checks between parts in the full conversion.
    func testEveryWordPartHearsCancelDuringParsing() throws {
        let part = try parserPart(root: "part")
        try assertCancelled { try DOCXStylesParser(data: part, file: DOCXParser.Part.styles).parse() }
        try assertCancelled { try DOCXFontTableParser(data: part, file: DOCXParser.Part.fontTable).parse() }
        try assertCancelled { try DOCXNumberingParser(data: part, file: DOCXParser.Part.numbering).parse() }
        try assertCancelled { try DOCXRelationshipsParser(data: part, file: DOCXParser.Part.documentRelationships).parse() }
        try assertCancelled { try DOCXMetadataParser(data: part, file: DOCXParser.Part.coreProperties).parse() }
    }

    /// A damaged description is optional. A cancelled description ends the
    /// import, whether the guard or the parser is the first to notice.
    func testComicInfoPreservesCancelFromBothGuardAndParser() throws {
        let small = try parserPart(root: "ComicInfo")
        let large = Data(("<ComicInfo>" + String(repeating: "<extra/>", count: 4_096) + "</ComicInfo>").utf8)
        XCTAssertNotNil(try PageImageComicInfo(data: small))
        XCTAssertNil(try PageImageComicInfo(data: Data("<ComicInfo>".utf8)))
        try assertCancelled { try PageImageComicInfo(data: small) }
        try assertCancelled { try XMLInputGuard.problem(throwingWhenCancelled: large) }
        try assertCancelled { try PageImageComicInfo(data: large) }
    }

    /// Only counting both starts and ends reaches DTBook's 256 events here.
    /// The text before Cancel must not be offered as a partial conversion.
    func testDTBookStillChecksEvery256Events() throws {
        let body = String(repeating: "<p>Schedule</p>", count: 128)
        let data = Data("<dtbook>\(body)</dtbook>".utf8)
        try assertCancelled { try DTBookToMarkdownConverter(data: data, file: "book.xml").convert() }
    }

    /// A fresh ZIP archive of `entries`, in order, whose name ends in
    /// `pathExtension`; removed when the test ends.
    private func archive(of entries: [TestZIPEntry], pathExtension: String) throws -> URL {
        let zip = try makeTemporaryZip(prefix: "CancelImport", orderedEntries: entries)
        let file = zip.deletingPathExtension().appendingPathExtension(pathExtension)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        // A DAISY audio fixture already has the requested .zip name.
        if zip != file { try FileManager.default.moveItem(at: zip, to: file) }
        return file
    }

    /// A fresh comic archive with a placeholder picture. Only the listing
    /// and optional description are read, so it needs no image decoder.
    private func comic(adding entries: [TestZIPEntry] = []) throws -> URL {
        try archive(of: entries + [TestZIPEntry("1.png", Data([1]))], pathExtension: "cbz")
    }

    /// 300 entries whose long names take a ZIP's central directory past
    /// 256 KiB, where the password scan first looks at Cancel.
    private func longDirectory() -> [TestZIPEntry] {
        let prefix = String(repeating: "a", count: 960)
        return (0..<300).map { TestZIPEntry("\(prefix)\($0).txt", Data([0])) }
    }

    /// With fewer than 1,024 entries only the password scan can hear
    /// Cancel. Long entry names take its directory past 256 KiB.
    func testCancelStopsTheCentralDirectoryScan() throws {
        let url = try comic(adding: longDirectory())
        XCTAssertEqual(ZipCentralDirectory.records(ofFileAt: url)?.count, 301)
        try assertCancelled { try UnlockedSources.refuseIfLocked(at: url) }
        try assertCancelled { try DOCXParser.readMetadata(from: url) }
    }

    /// An EPUB's import finishes its book after Cancel, as the overlay's
    /// "Cancelling after this book" says (B60). Its directory is long
    /// enough for the password scan to hear Cancel, yet the EPUB still
    /// opens, and keeps its own title rather than its file's name.
    func testAnEPUBIsOpenedAndNamedAfterCancel() throws {
        let book = PublicationFolderFixtures.epub()
        let names = ["mimetype"] + book.keys.filter { $0 != "mimetype" }.sorted()
        let url = try archive(
            of: names.map { TestZIPEntry($0, Data(book[$0, default: ""].utf8)) } + longDirectory(),
            pathExtension: "epub"
        )
        try assertCancelled { try UnlockedSources.refuseIfLocked(at: url) }
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertNoThrow(try EPUBParser.openArchive(at: url))
            let named = try ImportedFileMetadata.readForImport(from: url, format: .epub, fallbackTitle: nil)
            XCTAssertEqual(named.title, "Tidal Almanac for Small Boats")
        }
    }

    /// Fewer bytes than the password scan's interval but enough short
    /// entries for the comic listing to stop before it can return no names.
    func testMetadataPreservesCancelFromTheComicListing() throws {
        let url = try comic(adding: (0..<1_024).map { TestZIPEntry("\($0).txt", Data([0])) })
        XCTAssertEqual(try PageImageArchive(url: url).pageCount, 1)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertNoThrow(try UnlockedSources.refuseIfLocked(at: url), "The listing must get its turn")
        }
        try assertCancelled { try PageImageArchive.metadata(ofArchiveAt: url) }
        try assertCancelled { try ImportedFileMetadata.readForImport(from: url, format: .comic, fallbackTitle: nil) }
    }

    /// A stored RAR member has no decoder that might notice Cancel for
    /// the writer. A cancelled write must leave no stand-in to reuse.
    func testStoredRARStandInChecksTheImportFlag() throws {
        let url = try copyOfFormatSample("rar/stored.rar", named: "Stored.cbr")
        let before = ArchiveStandIn.RecentStandIn.madeCount
        try assertCancelled { try ArchiveStandIn.temporaryArchive(ofFileAt: url) }
        XCTAssertEqual(ArchiveStandIn.RecentStandIn.madeCount, before)
        XCTAssertNoThrow(try ArchiveStandIn.temporaryArchive(ofFileAt: url))
    }

    /// Tar stops as it lists the archive. A 7z or packed RAR can also
    /// stop while opening. None of these stops means an unreadable comic.
    func testCancelOpeningAComicIsNeverReportedAsDamage() throws {
        let rar = try copyOfFormatSample("rar/m3_default.rar", named: "Packed.cbr")
        let tar = try copyOfFormatSample("tar/harbour-notices.cbt")
        let sevenZip = try copyOfFormatSample("7z/harbour-notices.cb7")
        for url in [tar, rar, sevenZip] {
            try assertCancelled { try PageImageArchive(url: url) }
            try assertCancelled { try PageImageArchive.metadata(ofArchiveAt: url) }
        }
    }

    /// Passing the guarded XML through the real package readers checks
    /// that their optional metadata paths preserve a stopped parse.
    func testTheImportReadsCancelledNamesAsAStop() throws {
        let info = try parserPart(root: "ComicInfo")
        let comicURL = try comic(adding: [TestZIPEntry("ComicInfo.xml", info)])
        let docx = try makeDOCXPackage(
            document: docxDocumentXML(docxParagraph(docxRun("Schedule"))),
            otherParts: [DOCXParser.Part.coreProperties: String(decoding: try parserPart(root: "coreProperties"), as: UTF8.self)]
        )
        try assertCancelled { try ImportedFileMetadata.readForImport(from: comicURL, format: .comic, fallbackTitle: nil) }
        try assertCancelled { try ImportedFileMetadata.readForImport(from: docx, format: .docx, fallbackTitle: nil) }
    }

    /// Each reader that opens a RAR or tar archive under its format's name,
    /// with an archive it opens. It reads the ZIP unpacked to stand in for it.
    private func standInReaders() throws -> [(file: URL, open: (URL) throws -> Any)] {
        /// A fresh copy of a RAR archive, named as a file of another format.
        func rar(_ pathExtension: String) throws -> URL {
            try copyOfFormatSample("rar/stored.rar", named: "Stored.\(pathExtension)")
        }
        return try [
            (rar("zip"), { try ArchiveExtractor.open($0) }),
            (rar("epub"), { try EPUBParser.openArchive(at: $0) }),
            (rar("odt"), { try ODTDocumentReader.Package(at: $0) }),
            (rar("daisy"), { try DAISYParser.makeFileProvider(from: $0) }),
            (rar("docx"), { try DOCXParser.readStyles(from: $0) }),
            (rar("kfx-zip"), { try KFXPackage.kind(ofArchiveAt: $0) }),
            (copyOfFormatSample("tar/harbour-notices.cbt"), { try PageImageArchive(url: $0) })
        ]
    }

    /// Cancel while a stand-in is written is no damage in any reader (B78).
    /// The same files open once nothing is cancelled.
    func testCancelWritingAStandInIsNeverReportedAsDamage() throws {
        for (file, open) in try standInReaders() {
            try assertCancelled { try open(file) }
            XCTAssertNoThrow(try open(file), file.lastPathComponent)
        }
        // A RAR archive that holds no Pages document, so only Cancel is tried.
        let pages = try copyOfFormatSample("rar/stored.rar", named: "Stored.pages")
        try assertCancelled { try IWorkPackage.contents(of: pages) }
    }

    /// A disk with no room for the stand-in is told as one, where a comic was
    /// said to be no comic book archive and the others to be damaged (B78).
    func testAFullDiskWritingAStandInIsToldAsOne() throws {
        let full = ArchiveBudgetTests.limits(audio: .max, other: .max, entries: 10_000, freeSpace: { _ in 0 })
        for (file, open) in try standInReaders() {
            try ArchiveLimits.$current.withValue(full) {
                XCTAssertThrowsError(try open(file)) { error in
                    guard case .notEnoughSpace? = error as? ArchiveBudgetError else {
                        return XCTFail("\(file.lastPathComponent): \(error)")
                    }
                }
            }
        }
    }

    /// A deck's and a workbook's names are optional, Cancel while they are
    /// read is not (B78). Each names part is too short for the guard and
    /// long enough for the parser to hear Cancel.
    func testCancelInTheNamesOfADeckOrAWorkbookStopsTheImport() throws {
        let core = String(decoding: try parserPart(root: "coreProperties"), as: UTF8.self)
        let meta = String(decoding: try parserPart(root: "meta"), as: UTF8.self)
        let flat = odpFlatXML("", meta: String(repeating: "<extra/>", count: 1_024))
        let books: [(file: URL, format: BookFormat)] = try [
            (makePPTXPackage(slides: [], overrides: ["docProps/core.xml": core]), .slides),
            (makeODPPackage(content: odpContentXML(""), meta: meta), .slides),
            (makeSlideFile(flat, named: "Flat Deck.fodp"), .slides),
            (makeSheetPackage(named: "Workbook.xlsx", parts: xlsxParts(sheets: []).merging(["docProps/core.xml": core]) { $1 }), .spreadsheet),
            (makeODSPackage(content: odsContentXML(""), meta: meta), .spreadsheet)
        ]
        for (file, format) in books {
            let named = try ImportedFileMetadata.readForImport(from: file, format: format, fallbackTitle: nil)
            XCTAssertEqual(named.title, file.deletingPathExtension().lastPathComponent)
            try assertCancelled { try ImportedFileMetadata.readForImport(from: file, format: format, fallbackTitle: nil) }
        }
    }

    /// An OpenDocument text is read without its styles when they are damaged,
    /// and a Cancel heard in them was noted as damage. Its names are read
    /// last, after the text, where a Cancel pressed before was heard already.
    func testCancelInTheStylesOfAnODTIsNoDamage() throws {
        let file = try makeSheetPackage(named: "Schedule.odt", parts: [
            "mimetype": ODTDocumentReader.Package.textMediaType,
            ODTDocumentReader.Package.stylesPath: "<office:document-styles \(Self.odsNamespaces)/>",
            ODTDocumentReader.Package.contentPath: "<office:document-content \(Self.odsNamespaces)><office:body><office:text>"
                + "<text:p>Schedule</text:p></office:text></office:body></office:document-content>"
        ])
        XCTAssertTrue(try ODTDocumentReader.html(of: file, includesPages: true).contains("Schedule"))
        try assertCancelled {
            try ODTDocumentReader.html(of: file, includesPages: true) { XCTFail("Cancel was taken for a damaged \($0.file)") }
        }
    }

    /// The files of the DAISY fixture `files`, the one at `path` made long
    /// enough to hear Cancel by elements every reader ignores, put before
    /// `marker`. DAISY's small parsers don't ask for themselves: the guard
    /// before them does, every 4,096 tags.
    private func lengthened(_ path: String, before marker: String, in files: [String: String]) -> [String: String] {
        var files = files
        files[path] = files[path, default: ""]
            .replacingOccurrences(of: marker, with: String(repeating: "<extra/>", count: 4_096) + marker)
        return files
    }

    /// A reader holding the checked listing never has to reopen its path
    /// for the names. The unused URL would give only its filename.
    func testDAISYAudioNamesAndBudgetUseTheCheckedListing() throws {
        let entries = DAISYPackageFixtures.packageBook.map { TestZIPEntry($0.key, Data($0.value.utf8)) }
        let book = try archive(of: [.folder("extra/")] + entries, pathExtension: "zip")
        let opened = try ArchiveExtractor.open(book)
        let provider = try ArchiveFileProvider(wholeArchive: opened, holdingToDeclaredSizes: true)
        XCTAssertEqual(provider.inspection, ArchiveInspection(of: opened))
        XCTAssertEqual(provider.inspection.entryCount, entries.count + 1)
        let source = provider.outsideBudget
        XCTAssertTrue(source.archive === opened)
        let named = try ImportedFileMetadata.readForImport(
            from: book.appendingPathExtension("absent"), format: .daisy, fallbackTitle: nil, daisyProvider: source
        )
        XCTAssertEqual(named.title, "Ferry Timetables of the Outer Sound")
    }

    /// A DAISY audio archive's names are read before anything is staged.
    /// Cancel there was lost, and the audio was converted all the same (B78).
    func testCancelInTheNamesOfADAISYAudioArchiveStopsBeforeConversion() throws {
        let files = lengthened("book.opf", before: "</metadata>", in: DAISYPackageFixtures.packageBook)
        let book = try archive(
            of: files.sorted { $0.key < $1.key }.map { TestZIPEntry($0.key, Data($0.value.utf8)) }, pathExtension: "zip"
        )
        let named = try ImportedFileMetadata.readForImport(from: book, format: .daisy, fallbackTitle: nil)
        XCTAssertEqual(named.title, "Ferry Timetables of the Outer Sound")
        try assertCancelled {
            try FileImportService.importDAISYAudioZipWithReport(from: book) { step, _ in XCTFail("Reached \(step) after Cancel") }
        }
    }

    /// A provider that can stop the copy of one track, leaving all other
    /// reads alone. No audio decoder or disk pressure is needed.
    private struct TalkingBook: DAISYFileProvider {
        let stoppedPath: String
        let failure: Error

        /// Include a file outside the reading order for the remaining pass.
        func listFiles() -> [String] { DAISYPackageFixtures.navigationBookFiles + ["extra.mp3"] }

        /// Read the navigation and SMIL files of the fixture.
        func readFile(at path: String) throws -> Data {
            guard let text = DAISYPackageFixtures.navigationBook[path] else { throw DAISYParserError.missingContent(path) }
            return Data(text.utf8)
        }

        /// Fail only at the path under test.
        func copyFile(at path: String, to destination: URL) throws {
            if path == stoppedPath { throw failure }
            try Data().write(to: destination)
        }
    }

    /// Cancel and a full disk must escape both passes through a DAISY
    /// book's audio files. A missing track refuses the book by its name when
    /// a heading plays it (B189), and is passed over when none does.
    func testDAISYAudioCopyPreservesCancelAndFullDisk() throws {
        for path in ["audio/part1.mp3", "extra.mp3"] {
            /// Give each conversion a fresh destination so no copy is skipped.
            func convert(_ error: Error) throws {
                _ = try DAISYAudioConverter.convert(
                    from: TalkingBook(stoppedPath: path, failure: error), version: .daisy202,
                    toDirectory: makeSandboxDirectory("TalkingBook")
                )
            }
            XCTAssertThrowsError(try convert(ImportCancelled())) { XCTAssertTrue($0 is ImportCancelled, path) }
            let budget = ArchiveBudgetError.tooManyEntries(count: 2, limit: 1, withNestedArchives: false)
            XCTAssertThrowsError(try convert(budget)) { XCTAssertEqual($0 as? ArchiveBudgetError, budget, path) }
            XCTAssertThrowsError(try convert(CocoaError(.fileWriteOutOfSpace))) {
                XCTAssertTrue(ErrorLogDescription.isOutOfSpace($0), path)
            }
            let missing = DAISYParserError.missingContent(path)
            guard path != "extra.mp3" else {
                XCTAssertNoThrow(try convert(missing))
                continue
            }
            XCTAssertThrowsError(try convert(missing)) {
                XCTAssertEqual(
                    $0.localizedDescription,
                    DAISYParserError.malformedXML(file: path, reason: PackageDamage.missingFile).localizedDescription
                )
            }
        }
    }

    /// What a DAISY book can do without, it reads past when damaged, never
    /// when cancelled: the SMIL file that orders two texts, the head of a
    /// text on its own, and either book's list of its own files, for which a
    /// Cancel stood for damage and had the whole folder copied.
    func testCancelInAnOptionalPartOfADAISYBookStopsIt() throws {
        let folder = try makeSandboxDirectory("CancelDAISY")
        /// Writes `files` into a folder of their own named `name`.
        func book(_ name: String, _ files: [String: String]) throws -> URL {
            try DAISYPackageFixtures.writeFolder(files, named: name, in: folder)
        }
        var twoTexts = lengthened("content/timetables.smil", before: "</seq>", in: DAISYPackageFixtures.packageBook)
        twoTexts["content/fares.xml"] = twoTexts["content/timetables.xml"]
        twoTexts["book.opf"] = twoTexts["book.opf", default: ""].replacingOccurrences(
            of: "</manifest>",
            with: "<item id=\"fares\" href=\"content/fares.xml\" media-type=\"application/x-dtbook+xml\"/></manifest>"
        )
        let ordered = try book("Two Texts", twoTexts)
        XCTAssertNoThrow(try DAISYParser.extractMarkdown(from: ordered))
        try assertCancelled { try DAISYParser.extractMarkdown(from: ordered) }

        let text = try book("Text Alone", lengthened("content/timetables.xml", before: "</head>", in: DAISYPackageFixtures.packageBook))
            .appendingPathComponent("content/timetables.xml")
        XCTAssertEqual(try DAISYParser.readMetadata(from: text)?.title, "Ferry Timetables of the Outer Sound")
        try assertCancelled { try DAISYParser.readMetadata(from: text) }

        for loose in try [
            book("Package", lengthened("book.opf", before: "</metadata>", in: DAISYPackageFixtures.packageBook)),
            book("Navigation", lengthened("smil/part1.smil", before: "</seq>", in: DAISYPackageFixtures.navigationBook))
        ] {
            XCTAssertNil(try DAISYPackageInventory.make(for: loose).wholeFolderReason)
            try assertCancelled { try DAISYPackageInventory.make(for: loose) }
        }
    }

    /// Exercise the library's error handler and its actual staging directory.
    /// A sentinel queued behind the import reaches the main queue after any
    /// error presentation. The observer stops a regression before it copies.
    /// A package staged in this Mac's Import Staging folder, outside the
    /// destination, must be gone too (`stagedImportPackages()`).
    @MainActor
    private func assertQuietImport(of url: URL, afterCopy: Bool = false) throws {
        let folderName = "Cancel Import \(UUID().uuidString)"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stagedBefore = try stagedImportPackages()
        let model = LibraryViewModel(initializeServices: false)
        let queue = model.importOperationQueue
        let cancellation = queue.currentCancellation
        if !afterCopy { cancellation.cancel() }
        queue.stepObserver = { step, _ in
            if !afterCopy && step == .copying {
                XCTFail("Reached the copy after Cancel for \(url.lastPathComponent)")
                throw FileImportError.noTextToRead
            }
            if afterCopy && step == .readingText { cancellation.cancel() }
        }
        defer { queue.stepObserver = nil }
        model.importSingleFileAsync(from: url, toFolder: folderName)
        waitForQueuedImports(in: model, timeout: 30)

        XCTAssertTrue(cancellation.isCancelled, "Never reached Cancel for \(url.lastPathComponent)")
        XCTAssertFalse(model.showError, model.errorMessage ?? url.lastPathComponent)
        XCTAssertTrue(model.library.books.isEmpty, url.lastPathComponent)
        if FileManager.default.fileExists(atPath: folder.path) {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], url.lastPathComponent)
        }
        XCTAssertEqual(
            try stagedImportPackages().subtracting(stagedBefore), [], "Left a staged package for \(url.lastPathComponent)"
        )
    }

    /// The tiny files end before the periodic checks. The import must still
    /// stop before copying. Also cover a stopped decoder and stopped XML.
    @MainActor
    func testCancelledImportsShowNoAlertAndNeverReachTheCopy() throws {
        let docx = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(docxRun("Schedule"))))
        let info = try parserPart(root: "ComicInfo")
        let files = try [
            comic(), docx, copyOfFormatSample("xlsx/ledger.xlsx"), copyOfFormatSample("pptx/harbour.pptx"),
            comic(adding: [TestZIPEntry("ComicInfo.xml", info)]),
            copyOfFormatSample("tar/harbour-notices.cbt"),
            copyOfFormatSample("rar/stored.rar", named: "Stored.cbr"),
            copyOfFormatSample("7z/harbour-notices.cb7")
        ]
        for file in files { try assertQuietImport(of: file) }
    }

    /// The progress card starts with a name but learns which reader
    /// opened the book. A compressed file, package and index file can
    /// all lead to a reader different from the name's.
    @MainActor
    func testCancelFollowsTheReaderAndResetsAtTheNextBook() {
        let progress = ImportProgress()
        progress.showBook("Package.tmb", at: .checkingPackage)
        XCTAssertEqual(progress.state.cancelEffect, .atNextStep)
        progress.showBook("Scan.pdf")
        XCTAssertEqual(progress.state.cancelEffect, .stopsNow)
        progress.showBook("Notes.rtf.gz")
        XCTAssertEqual(progress.state.cancelEffect, .stopsNow)
        progress.showBook("Contents.opf")
        progress.recognized(.epub)
        progress.reach(.readingText)
        XCTAssertEqual(progress.state.cancelEffect, .afterThisBook)
        progress.showBook("Book.epub")
        XCTAssertEqual(progress.state.cancelEffect, .atNextStep)
        progress.recognized(.braille)
        XCTAssertEqual(progress.state.cancelEffect, .stopsNow)
        progress.reach(.savingRecord)
        XCTAssertEqual(progress.state.cancelEffect, .afterThisBook)
        progress.showBook("Notes.txt")
        XCTAssertEqual(progress.state.cancelEffect, .afterThisBook)
    }

    /// Once copied, a Cancel while opening the staged book still discards
    /// the whole package and leaves the alert closed.
    @MainActor
    func testCancelDuringReadingDiscardsTheStagedBookQuietly() throws {
        let docx = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(docxRun("Schedule"))))
        try assertQuietImport(of: docx, afterCopy: true)
        try assertQuietImport(of: copyOfFormatSample("pdf/labelled-pages.pdf"), afterCopy: true)
        // This small navigation book can finish between parser checks.
        let entries = DAISYPackageFixtures.navigationBook.map { TestZIPEntry($0.key, Data($0.value.utf8)) }
        try assertQuietImport(of: archive(of: entries, pathExtension: "daisy"), afterCopy: true)
        try assertQuietImport(of: copyOfFormatSample("tar/harbour-notices.cbt"), afterCopy: true)
        // An archive under a document's name, whose stand-in Cancel stops (B78).
        try assertQuietImport(of: copyOfFormatSample("rar/stored.rar", named: "Stored.odt"), afterCopy: true)
    }
}
