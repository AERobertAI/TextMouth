import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// An import holds ZIPFoundation's listing of an archive to the archive's own
/// count (`ArchiveListing`, B76). The listing ends at the first entry that
/// cannot be read, so a damaged ZIP used to import as if it held no more than
/// the files before the damage. These tests pin both halves of the check: a
/// book with any file damaged is refused by every reader, and a sound one by
/// none, whatever its writer or a download left in its end record.
/// `ArchiveExtractionTests` and `ArchiveImportBoundsTests` hold a batch, an
/// audio archive, and an archive inside another to the same.
final class ArchiveListingTests: XCTestCase {

    // MARK: - Sound Archives

    /// Every ZIP archive among the format samples, written by LibreOffice,
    /// Word, Pages, Keynote, Kindle Create, and others, is taken as whole.
    func testEverySampleArchiveIsTakenAsWhole() throws {
        let folder = try requireFile("format-samples")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var checked = 0
        for case let file as URL in files where (try? FileHandle(forReadingFrom: file).read(upToCount: 2)) == Data("PK".utf8) {
            XCTAssertNoThrow(try refuseShortListing(of: Archive(url: file, accessMode: .read)), file.lastPathComponent)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 60, "The samples were not found")
    }

    /// What a writer or a download leaves in a sound archive is never taken
    /// for damage: not in an archive with folders and a link among its
    /// files, nor in an empty one, read from its file or, as a book unlocked
    /// with its password is, from memory.
    func testASoundArchiveIsTakenAsWholeInEveryForm() throws {
        let log: [TestZIPEntry] = [
            .folder("Log/"), TestZIPEntry("Log/one.txt", Data("One".utf8)), .link("Log/latest", to: "one.txt"),
            TestZIPEntry("two.txt", Data("Two".utf8)), .folder("Empty/"), TestZIPEntry("three.txt", Data())
        ]
        for entries in [log, []] {
            for form in SoundZIPForm.allCases {
                let url = try archive(of: entries)
                try rewriteArchive(at: url, as: form)
                for archive in try [Archive(url: url, accessMode: .read), Archive(data: Data(contentsOf: url), accessMode: .read)] {
                    XCTAssertEqual(archive.map(\.path), entries.map(\.path), form.rawValue)
                    XCTAssertNoThrow(try refuseShortListing(of: archive), form.rawValue)
                }
            }
        }
    }

    /// The same large archive with its true count in ZIP64 lists whole.
    func testZIP64CountsEveryFileAboveTheLegacyLimit() throws {
        let url = try makeCrowdedZip(count: 65_541, zip64: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let archive = try Archive(url: url, accessMode: .read)
        let count = archive.reduce(0) { total, _ in total + 1 }
        XCTAssertEqual(count, 65_541)
        XCTAssertNil(ZipCentralDirectory.shortfall(ofListing: count, of: archive))
        // The nonthrowing directory reader must use the same ZIP64 count.
        XCTAssertEqual(ZipCentralDirectory.records(ofFileAt: url)?.count, count)
    }

    /// A misplaced directory must fail the fixture instead of subscripting
    /// past its bytes when adding a prefix.
    func testPrefixFixtureChecksTheDirectoryOffset() throws {
        let url = try archive(of: [])
        var bytes = try Data(contentsOf: url)
        guard bytes.count == 22 else { return XCTFail("Expected a bare ZIP end record") }
        // Offset 1 is past the empty directory but still safe to read
        // even with the check removed.
        bytes.replaceSubrange(16..<20, with: [1, 0, 0, 0])
        try bytes.write(to: url)
        XCTAssertThrowsError(try rewriteArchive(at: url, as: .bytesInFront))
    }

    /// A writer without ZIP64 counts in 16 bits. 65,535 files still fit. 65,541
    /// are counted as 5, which is all that ZIPFoundation then lists, so the
    /// archive is refused for holding too many files, never as a damaged one.
    func testMoreFilesThanTheCountCanSayAreTooManyNotDamage() throws {
        XCTAssertNoThrow(try refuseShortListing(of: crowdedArchive(count: 65_535)))
        for count in [65_536, 65_541] {
            XCTAssertThrowsError(try refuseShortListing(of: crowdedArchive(count: count))) { error in
                XCTAssertEqual(error as? ArchiveBudgetError, .tooManyEntries(
                    count: count, limit: ArchiveLimits.current.maximumEntries, withNestedArchives: false
                ))
            }
        }
    }

#if os(macOS)
    /// What the Mac's own tools write is taken as whole: the Finder's
    /// Compress (`ditto`), `zip` in each of its ways, with a program in front
    /// and its offsets put right (`zip -A`) among them, and `bsdtar`.
    func testArchivesOfTheMacsOwnToolsAreTakenAsWhole() throws {
        let folder = try makeSandboxDirectory("ArchiveTools")
        let source = folder.appendingPathComponent("src/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for name in ["one.txt", "two.txt", "inner/three.txt"] {
            try Data("Words of \(name)".utf8).write(to: folder.appendingPathComponent("src/\(name)"))
        }
        /// Runs `tool` in the folder, skipping the test where the Mac lacks it.
        func run(_ tool: String, _ arguments: String...) throws {
            guard FileManager.default.isExecutableFile(atPath: tool) else { throw XCTSkip("\(tool) is not here") }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let ended = XCTestExpectation(description: "\(tool) ends")
            ended.assertForOverFulfill = false
            process.terminationHandler = { _ in ended.fulfill() }
            try process.run()
            guard XCTWaiter.wait(for: [ended], timeout: 30) == .completed else {
                process.terminate()
                return XCTFail("\(tool) \(arguments) did not end in 30 seconds")
            }
            XCTAssertEqual(process.terminationStatus, 0, "\(tool) \(arguments)")
        }
        try run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", "src", "finder.zip")
        try run("/usr/bin/zip", "-q", "-r", "plain.zip", "src")
        try run("/usr/bin/zip", "-q", "-r", "-fd", "descriptors.zip", "src")
        try run("/usr/bin/zip", "-q", "-r", "-fz", "zip64.zip", "src")
        try run("/usr/bin/bsdtar", "-a", "-cf", "bsdtar.zip", "src")
        let plain = try Data(contentsOf: folder.appendingPathComponent("plain.zip"))
        try (Data("#!/bin/sh\n".utf8) + plain).write(to: folder.appendingPathComponent("program.zip"))
        try run("/usr/bin/zip", "-q", "-A", "program.zip")

        for name in ["finder", "plain", "descriptors", "zip64", "bsdtar", "program"] {
            let archive = try Archive(url: folder.appendingPathComponent("\(name).zip"), accessMode: .read)
            let files = archive.filter { $0.type == .file && !$0.path.hasPrefix("__MACOSX") }.map(\.path)
            XCTAssertEqual(files.sorted(), ["src/inner/three.txt", "src/one.txt", "src/two.txt"], name)
            XCTAssertNoThrow(try refuseShortListing(of: archive), name)
        }
    }
#endif

    // MARK: - Damaged Archives

    /// The listing of six files whose third is damaged holds two. The check
    /// names the third when the directory still records it, as protected by a
    /// password when it is, and calls the archive damaged when the directory
    /// itself breaks off there. More bytes after the archive's end than a
    /// comment can hold change none of this (B114).
    func testTheFirstFileLeftOutIsNamed() throws {
        let pages = (1...6).map { TestZIPEntry("page\($0).txt", Data("Page \($0)".utf8)) }
        for bytesAfter in [0, 70_000] {
            func refusal(after damage: (URL) throws -> Void) throws -> Error? {
                let url = try archive(of: pages)
                try damage(url)
                try (Data(contentsOf: url) + Data(count: bytesAfter)).write(to: url)
                let opened = try Archive(url: url, accessMode: .read)
                XCTAssertEqual(opened.map(\.path), ["page1.txt", "page2.txt"])
                var thrown: Error?
                XCTAssertThrowsError(try refuseShortListing(of: opened), "\(bytesAfter) bytes after") { thrown = $0 }
                return thrown
            }

            let named = try refusal { try damageHeader(.local, of: "page3.txt", in: $0) }
            XCTAssertEqual(named as? Refusal, Refusal(file: "page3.txt", reason: ArchiveListing.leftOutReason))
            let locked = try refusal { try markEncrypted(["page3.txt"], in: $0) }
            XCTAssertEqual((locked as? EncryptedArchiveError)?.names, ["page3.txt"])
            let broken = try refusal { try damageHeader(.central, of: "page3.txt", in: $0) }
            XCTAssertEqual(broken?.localizedDescription, "The archive is damaged, incomplete, or not a ZIP archive.")
        }
    }

    // MARK: - Rewriting

    /// A file is rewritten only when its end record is where the format puts
    /// it (B65). With more bytes after it than a comment can hold, the file
    /// is still read, but a rewrite, which keeps nothing after the record,
    /// is refused: nothing tells whether those bytes are padding or, say, a
    /// second archive that was joined on and cut short (B77).
    func testAFileIsNotRewrittenWhenMoreFollowsItsEndThanACommentCanHold() throws {
        for (bytesAfter, rewrites) in [(65_535, true), (65_536, false)] {
            let url = try archive(of: [TestZIPEntry("page.txt", Data("Page".utf8))])
            try (Data(contentsOf: url) + Data(count: bytesAfter)).write(to: url)
            let opened = try Archive(url: url, accessMode: .read)
            XCTAssertNoThrow(try refuseShortListing(of: opened), "\(bytesAfter) bytes after")
            let rewrite = { try ArchiveListing.refuseShortListing(of: opened, inFileAt: url, damage: Refusal.init) }
            if rewrites {
                XCTAssertNoThrow(try rewrite())
            } else {
                XCTAssertThrowsError(try rewrite()) {
                    XCTAssertEqual($0.localizedDescription, "The archive is damaged, incomplete, or not a ZIP archive.")
                }
            }
        }
    }

    // MARK: - Each Reader

    /// A folder does not crowd the preview out of a Pages document.
    /// One more file than the reader can take must never give a partial book.
    func testIWorkCountsOnlyFilesAndRefusesAPartialDocument() throws {
        let preview = Data("preview".utf8)
        let book = try archive(of: [
            TestZIPEntry("index.xml", Data()), .folder("QuickLook/"), TestZIPEntry("QuickLook/Preview.pdf", preview)
        ], pathExtension: "pages")
        guard case .legacy(let bytes) = try IWorkPackage.contents(of: book, fileLimit: 2) else {
            return XCTFail("Expected an iWork ’09 document")
        }
        XCTAssertEqual(bytes, preview)
        XCTAssertThrowsError(try IWorkPackage.contents(of: book, fileLimit: 1)) {
            XCTAssertEqual($0 as? ArchiveBudgetError, .tooManyEntries(count: 2, limit: 1, withNestedArchives: false))
        }
    }

    /// Every reader reads a sound book the same in every form it takes.
    func testEveryReaderTakesASoundBookInEveryForm() throws {
        for reader in try readers() {
            let whole = try reader.read(reader.book)
            for form in SoundZIPForm.allCases where form != .bytesInFront || !reader.goesByFirstBytes {
                let book = try copy(of: reader.book)
                try rewriteArchive(at: book, as: form)
                XCTAssertEqual(try reader.read(book), whole, "\(reader.book.lastPathComponent), \(form)")
            }
        }
    }

    /// Every reader refuses a book whichever of its files is damaged, the
    /// last as well as the first: the files after it are lost with it, and a
    /// part that is not there, such as a slide or the styles, would read as
    /// one the book never had.
    func testEveryReaderRefusesABookWithAnyFileDamaged() throws {
        for reader in try readers() {
            let files = try Archive(url: reader.book, accessMode: .read).map(\.path)
            let last = try XCTUnwrap(files.last)
            for (header, file) in files.map({ (ZIPHeaderKind.local, $0) }) + [(.central, last)] {
                let book = try copy(of: reader.book)
                try damageHeader(header, of: file, in: book)
                XCTAssertThrowsError(try reader.read(book), "\(reader.book.lastPathComponent) without \(file)") { error in
                    guard reader.namesTheFile, header == .local else { return }
                    XCTAssertTrue(error.localizedDescription.contains(file), "\(file): \(error.localizedDescription)")
                }
            }
        }
    }

    /// Every reader refuses a book whose archive counts a file fewer than it
    /// holds, which the listing never reaches. The password scan finds that
    /// file for most of them; a Kindle set and the archive inside a zipped
    /// Keynote package have no such scan (B114).
    func testEveryReaderRefusesABookThatCountsAFileTooFew() throws {
        for reader in try readers() {
            let book = try copy(of: reader.book)
            let files = try Archive(url: book, accessMode: .read).reduce(0) { count, _ in count + 1 }
            try setRecordedEntryCount(UInt16(files - 1), in: book)
            XCTAssertThrowsError(try reader.read(book), reader.book.lastPathComponent)
        }
    }

    /// Import Locked publishes a copy before reading its text. A short ZIP
    /// count would make that book lose the last part when it is unlocked.
    func testALockedBookCannotHideAFilePastItsCount() throws {
        let file = try archive(of: [
            TestZIPEntry("word/document.xml", Data("locked".utf8)),
            TestZIPEntry("word/footnotes.xml", Data("notes".utf8))
        ], pathExtension: "docx")
        try markEncrypted(["word/document.xml"], in: file)
        try setRecordedEntryCount(1, in: file)
        let directory = "Locked \(UUID().uuidString)"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(directory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }

        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: file, format: .docx), .zip)
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: file, toFolder: directory)) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.underlying.localizedDescription, FileImportError.unreadableArchive.localizedDescription)
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        // The same flags on a complete listing still allow Import Locked.
        try setRecordedEntryCount(2, in: file)
        XCTAssertTrue(try FileImportService.importFileWithReport(from: file, toFolder: directory).isLocked)
    }

    /// A large directory can have a count that wrapped at 65,536.
    /// Here no reader will follow the password check to count it again.
    func testTheLastCheckBeforeImportLockedIncludesAWrappedCount() throws {
        let file = try makeCrowdedZip(count: 65_541)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(ZipCentralDirectory.records(ofFileAt: file)?.count, 5)
        XCTAssertThrowsError(try ZipCentralDirectory.records(
            ofFileAt: file, checkingCancellation: {}, listingFollows: false,
            onUncounted: { throw FileImportError.unreadableArchive }
        )) { error in
            XCTAssertEqual(error.localizedDescription, FileImportError.unreadableArchive.localizedDescription)
        }
    }

    /// A damaged checksum leaves the XML and iWork objects readable. Each
    /// reader must refuse that damage on import and still recover an old book.
    func testDocumentTextMustMatchTheChecksumWhenImported() throws {
        /// Change only the recorded checksum so syntax cannot explain a refusal.
        func check(_ sample: URL, member: String, read: (URL) throws -> String) throws {
            let file = try copy(of: sample)
            let expected = try read(file)
            XCTAssertFalse(expected.isEmpty, member)
            try setRecordedChecksum(of: member, in: file, to: 1)
            XCTAssertThrowsError(try read(file), member) { error in
                // Every reader must name the changed part and the failed
                // check, even when it can still parse all of the text.
                XCTAssertTrue(error.localizedDescription.contains(member), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains("checksum"), error.localizedDescription)
                // A launch must not retry the same damaged file every time.
                XCTAssertTrue(ReaderRefusal.isLasting(error), "\(member) was treated as a temporary failure: \(error)")
            }
            let recovered = try ArchiveListing.$isEnforced.withValue(false) { try read(file) }
            XCTAssertEqual(recovered, expected, member)
            // A zero means the writer supplied no checksum.
            try setRecordedChecksum(of: member, in: file, to: 0)
            XCTAssertEqual(try read(file), expected, member)
        }
        try check(requireFile("daisy202_test.zip"), member: "content.html") { try DAISYParser.extractMarkdown(from: $0) }
        // A wrong checksum in a note or a symbol's font table must not
        // disappear with the optional part while the body still imports.
        let word = try formatSampleURL("docx/libreoffice-footnote.docx")
        for part in [DOCXParser.Part.document, DOCXParser.Part.footnotes, DOCXParser.Part.fontTable] {
            try check(word, member: part) { try DOCXParser.extractMarkdown(from: $0) }
        }
        try check(formatSampleURL("pages/allotment-minutes.pages"), member: "Index/Document.iwa") {
            try IWorkDocumentReader.extract(from: $0, format: .iworkPages).markdown
        }
    }

    /// Only a header the listener chose to read matters to the import.
    /// A bad checksum must name that part instead of silently dropping it.
    func testAWordHeaderIsHeldToItsChecksumOnlyWhenRead() throws {
        let part = "word/header1.xml"
        let section = #"<w:sectPr><w:headerReference w:type="default" r:id="h"/></w:sectPr>"#
        let file = try makeDOCXPackage(
            document: docxDocumentXML(docxParagraph(docxRun("Body")) + section),
            otherParts: [
                DOCXParser.Part.documentRelationships: #"<Relationships><Relationship Id="h" Target="header1.xml"/></Relationships>"#,
                part: docxNotesXML(root: "hdr", docxParagraph(docxRun("Issue number")))
            ]
        )
        try setRecordedChecksum(of: part, in: file, to: 1)
        XCTAssertTrue(try DOCXParser.extractMarkdown(from: file).contains("Body"))
        try MarginReading.$current.withValue(.headersAndFooters) {
            XCTAssertThrowsError(try DOCXParser.extractMarkdown(from: file)) { error in
                XCTAssertTrue(error.localizedDescription.contains(part))
            }
            let recovered = try ArchiveListing.$isEnforced.withValue(false) { try DOCXParser.extractMarkdown(from: file) }
            XCTAssertTrue(recovered.contains("Issue number"), recovered)
        }
    }

    /// An EPUB alone is still read from a damaged archive, as it always was:
    /// its report names each chapter that is missing, the one damaged and
    /// those lost after it.
    func testADamagedEPUBNamesEachChapterItLost() throws {
        let book = try copy(of: formatSampleURL("azw3/quay-almanac.epub"))
        XCTAssertTrue(try EPUBParser.prepareBook(url: book).report.isComplete)
        try damageHeader(.local, of: "OEBPS/ch2.xhtml", in: book)

        let read = try EPUBParser.prepareBook(url: book)
        XCTAssertEqual(read.chapters.count, 1)
        XCTAssertEqual(read.report.omissions.map(\.member), ["OEBPS/ch2.xhtml", "OEBPS/ch3.xhtml"])
    }

    // MARK: - Fixtures

    /// A reader of books kept in archives, with a small sound book to read.
    private struct Reader {
        let book: URL
        /// Whether its refusal names the file that could not be read.
        let namesTheFile: Bool
        /// Whether it knows its format by the file's first bytes, a ZIP's, so
        /// that with a program in front the file was never one of its own.
        let goesByFirstBytes: Bool
        /// The book at a URL as the reader reads it.
        let read: (URL) throws -> String
    }

    /// Every reader of a book kept in a ZIP archive but the EPUB's.
    private func readers() throws -> [Reader] {
        /// `read` with the format sample at `path`.
        func sample(
            _ path: String, namesTheFile: Bool = false, goesByFirstBytes: Bool = false, _ read: @escaping (URL) throws -> String
        ) throws -> Reader {
            Reader(book: try formatSampleURL(path), namesTheFile: namesTheFile, goesByFirstBytes: goesByFirstBytes, read: read)
        }
        /// The reader of `format`, one of Pages, Numbers, and Keynote.
        func iWork(_ format: BookFormat) -> (URL) throws -> String {
            return { try IWorkDocumentReader.extract(from: $0, format: format).markdown }
        }
        let kindleSet = try archive(of: [
            TestZIPEntry("book.kfx", Data(contentsOf: formatSampleURL("kfx/kfx-features.kfx"))), TestZIPEntry("note.txt", Data("note".utf8))
        ], pathExtension: "kfx-zip")
        // The archive of a zipped Keynote package's objects, which is read inside a package.
        let package = try Archive(url: formatSampleURL("keynote/tide-table-talk-package.key"), accessMode: .read)
        let objects = try makeSandboxDirectory("ArchiveListing").appendingPathComponent("Index.zip")
        _ = try package.extract(XCTUnwrap(package["Tide Table Talk.key/Index.zip"]), to: objects)
        let talkingBook = try archive(of: DAISYPackageFixtures.navigationBook.sorted { $0.key < $1.key }.map {
            TestZIPEntry($0.key, Data($0.value.utf8))
        })
        let braille = try EBrailleFixtures.archive(
            EBrailleFixtures.files(body: "<p>\(EBrailleFixtures.cells("HELLO WORLD"))</p>", pageList: [("ebraille/vol0.html", "1")]), for: self
        )
        return try [
            sample("docx/libreoffice-footnote.docx", namesTheFile: true) { try DOCXParser.extractMarkdown(from: $0) },
            sample("odt/headings.odt") { try ODTDocumentReader.html(of: $0, includesPages: true) },
            sample("ods/ledger.ods", goesByFirstBytes: true) { try SpreadsheetReader.extractMarkdown(from: $0) },
            sample("xlsx/ledger.xlsx", goesByFirstBytes: true) { try SpreadsheetReader.extractMarkdown(from: $0) },
            sample("odp/harbour.odp", goesByFirstBytes: true) { try SlideBookReader.extractMarkdown(from: $0) },
            sample("pptx/harbour.pptx", goesByFirstBytes: true) { try SlideBookReader.extractMarkdown(from: $0) },
            sample("pages/allotment-minutes.pages", iWork(.iworkPages)),
            sample("numbers/plant-sale.numbers", iWork(.iworkNumbers)),
            sample("keynote/tide-table-talk.key", iWork(.iworkKeynote)),
            Reader(book: objects, namesTheFile: false, goesByFirstBytes: false) {
                try iWork(.iworkKeynote)(self.archive(of: [TestZIPEntry("Talk.key/Index.zip", Data(contentsOf: $0))], pathExtension: "key"))
            },
            sample("cbz/harbour-notices.cbz", namesTheFile: true) { url in
                let comic = try PageImageArchive(url: url)
                return (0..<comic.pageCount).map(comic.title(ofPage:)).joined(separator: "\n")
            },
            Reader(book: requireFile("daisy202_test.zip"), namesTheFile: true, goesByFirstBytes: false) {
                try DAISYParser.extractMarkdown(from: $0)
            },
            // An audio import, which holds each track to its checksum (B86).
            Reader(book: talkingBook, namesTheFile: true, goesByFirstBytes: false) { url in
                try UnlockedSources.refuseIfLocked(at: url)
                let provider = try ArchiveFileProvider(wholeArchive: Archive(url: url, accessMode: .read), holdingToDeclaredSizes: true)
                let folder = try self.makeSandboxDirectory("ArchiveListing")
                _ = try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: folder)
                return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().map { track in
                    try track + ": " + String(contentsOf: folder.appendingPathComponent(track), encoding: .utf8)
                }.joined(separator: "\n")
            },
            Reader(book: braille, namesTheFile: true, goesByFirstBytes: false) {
                try String(describing: EBraillePackage.open(at: $0).pageListTitles())
            },
            Reader(book: kindleSet, namesTheFile: false, goesByFirstBytes: true) {
                try KFXParser.parse(url: $0).chapters.map(\.text).joined()
            }
        ]
    }

    /// The refusal `refuseShortListing(of:)` makes of a file left out.
    private struct Refusal: Error, Equatable {
        let file: String
        let reason: String
    }

    /// Lists `archive` and holds the listing to its count, as a reader does.
    private func refuseShortListing(of archive: Archive) throws {
        let listed = archive.reduce(0) { count, _ in count + 1 }
        try ArchiveListing.refuseShortListing(holding: listed, of: archive, damage: Refusal.init)
    }

    /// A new archive holding `entries` in order, removed when the test ends.
    private func archive(of entries: [TestZIPEntry], pathExtension: String = "zip") throws -> URL {
        let made = try makeTemporaryZip(prefix: "ArchiveListing", orderedEntries: entries)
        addTeardownBlock { try? FileManager.default.removeItem(at: made) }
        return try copy(of: made, pathExtension: pathExtension)
    }

    /// An archive of `count` empty files, counted in 16 bits, open for reading.
    private func crowdedArchive(count: Int) throws -> Archive {
        let url = try makeCrowdedZip(count: count)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try Archive(url: url, accessMode: .read)
    }

    /// A copy of `book` in a folder of its own, removed when the test ends,
    /// with its own extension or the one given.
    private func copy(of book: URL, pathExtension: String? = nil) throws -> URL {
        let copy = try makeSandboxDirectory("ArchiveListing")
            .appendingPathComponent("Copy").appendingPathExtension(pathExtension ?? book.pathExtension)
        try FileManager.default.copyItem(at: book, to: copy)
        return copy
    }
}
