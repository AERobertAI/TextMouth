import CoreGraphics
import os
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Books that can't be read again. A launch reads one once for each version of its reader, and no more, unless what failed may pass by
/// itself (B79); Redo Text Extraction says which books it couldn't read (B80). Both platforms use real files.
final class RefusedRereadTests: XCTestCase {
    /// The library index as it was before the test, put back afterwards.
    private var index: LibraryIndexSandbox?

    override func setUpWithError() throws {
        try super.setUpWithError()
        index = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        index?.restore()
        try super.tearDownWithError()
    }

    // MARK: - The Launch (B79)

    /// A refused book keeps its text, is read at one launch, and is left alone until its reader's version rises, the text reader's or
    /// the page reader's. The good book beside it is read as ever.
    @MainActor
    func testARefusedBookIsReadOnceForEachVersionOfItsReader() async throws {
        let damaged = try makeBook("Damaged", file: Self.garbage)
        let good = try makeBook("Good", file: goodFile())
        LibraryPersistenceService.save(Library(books: [damaged, good]))

        let first = try await launch()
        XCTAssertEqual(first.read.filter { $0 == damaged.id }.count, 1)
        XCTAssertEqual(first.read.filter { $0 == good.id }.count, 1)
        XCTAssertNotEqual(text(of: good), Self.keptText, "the good book was not read")
        let settled = try XCTUnwrap(first.library.bookByID(damaged.id))
        assertSettled(settled, "the damaged book")
        XCTAssertEqual(settled.pageReaderVersion, PageReaderVersions.failedStamp(for: .epub))
        XCTAssertNil(settled.editedText, "its text was recorded as an edit")
        XCTAssertEqual(failureLines(of: damaged, next: "not read again until its reader or its file changes"), 1)

        let second = try await launch()
        XCTAssertEqual(second.read, [], "a later launch read a book")

        // Only one of the two versions is older each time, as after a rise of the other.
        let saved = try XCTUnwrap(BookInfo.load(from: settled.tmbDirectory).contentIndex)
        for (cache, pages) in [("3.0.3", settled.pageReaderVersion), (MarkdownCacheService.currentCacheVersion, "0.9.0+failed")] {
            let risen = try XCTUnwrap(LibraryPersistenceService.saveContentAnalysis(
                for: settled, index: saved, cacheFormatVersion: cache, pageReaderVersion: .some(pages)
            ))
            LibraryPersistenceService.save(Library(books: [risen]))
            let before = failureLines(of: damaged)
            let afterRise = try await launch()
            XCTAssertEqual(failureLines(of: damaged), before + 1, "text \(cache), pages \(pages ?? "none"): not read again")
            assertSettled(try XCTUnwrap(afterRise.library.bookByID(damaged.id)), "the damaged book, read again")
            let next = try await launch()
            XCTAssertEqual(next.read, [])
            XCTAssertEqual(failureLines(of: damaged), before + 1, "text \(cache), pages \(pages ?? "none"): read at every launch")
        }
    }

    /// A replacement can arrive between classification and saving the old text. Only the
    /// failed source may be fingerprinted, so the replacement is still due on the next pass.
    func testAReplacementCannotInheritARefusal() throws {
        let book = try makeBook("Replaced", file: Self.garbage)
        let refusal = try XCTUnwrap(judgement(of: book)?.refusedSource)
        try goodFile().write(to: book.bookFileURL, options: .atomic)
        let row = try XCTUnwrap(BookTextEditSessions.shared.settleKeptText(
            of: book, pageReaderVersion: .some(PageReaderVersions.failedStamp(for: .epub)),
            refusedSource: refusal, access: .live
        ))
        XCTAssertEqual(row.textCacheFingerprint?.source, refusal)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live).map(\.id), [book.id])
    }

    /// A cache-format bump alone can meet a damaged file. Repairing it in place can
    /// leave its byte count unchanged. Check its date and keep the unverified old text.
    @MainActor
    func testSameSizeRepairAfterACacheOnlyRefusal() async throws {
        let good = try goodFile()
        var book = try makeBook("Same size", file: Data(repeating: 0, count: good.count))
        book.pageReaderVersion = PageReaderVersions.current(for: .epub)
        LibraryPersistenceService.save(Library(books: [book]))
        let first = try await launch()
        let row = try XCTUnwrap(first.library.bookByID(book.id))
        assertSettled(row, "damaged")
        try good.write(to: book.bookFileURL, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: book.filePath)
        let repaired = try await launch()
        XCTAssertEqual(repaired.read, [book.id])
        XCTAssertNotEqual(text(of: book), Self.keptText)
        try assertKeptCopy(of: book)
    }

    /// A book whose file is gone from its folder is looked for at one launch, keeps its text, and is read once the file is back, with
    /// a copy kept of the text it had meanwhile, which may have been the user's.
    @MainActor
    func testABookWhoseFileIsGoneIsReadOnceTheFileIsBack() async throws {
        let book = try makeBook("Gone", file: nil)
        LibraryPersistenceService.save(Library(books: [book]))

        let first = try await launch()
        assertSettled(try XCTUnwrap(first.library.bookByID(book.id)), "the book whose file is gone")
        XCTAssertEqual(failureLines(of: book, next: "not read again until its reader or its file changes: its file is missing"), 1)
        let second = try await launch()
        XCTAssertEqual(second.read, [])

        try goodFile().write(to: book.bookFileURL)
        let third = try await launch()
        XCTAssertEqual(third.read, [book.id])
        XCTAssertNotEqual(text(of: book), Self.keptText, "the file that came back was not read")
        try assertKeptCopy(of: book)
    }

    /// Exactly one copy of the old text survived replacement by a repaired source.
    private func assertKeptCopy(of book: Book) throws {
        let copies = LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book), marker: TextMouthPaths.keptTextCopyMarker
        )
        XCTAssertEqual(try copies.map { try String(contentsOf: $0, encoding: .utf8) }, [Self.keptText])
    }

    /// What may pass by itself is never stamped, whatever the reader called it: each of these books keeps its text and its old
    /// version, is tried at every launch, and is read once what failed has passed. The EPUB reader calls a file it can't read, and an
    /// empty one, "not an archive", as it calls damage.
    @MainActor
    func testAFailureThatMayPassIsTriedAgainAtEveryLaunch() async throws {
        let files = FileManager.default
        let away = try makeSandboxDirectory("Away").appendingPathComponent("Volume")
        let link = try makeBook("A volume that is away", file: nil)
        try files.createSymbolicLink(at: link.bookFileURL, withDestinationURL: away.appendingPathComponent("source.epub"))
        let unreadable = try makeBook("A file the disk won't give", file: goodFile())
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.bookFileURL.path)
        let empty = try makeBook("A file still arriving", file: Data())
        let unwritable = try makeBook("A disk that takes nothing", file: goodFile())
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: unwritable.tmbDirectory.path)
        let changing = try makeBook("A file changed while it was read", file: Self.garbage)
        let books = [link, unreadable, empty, unwritable, changing]
        LibraryPersistenceService.save(Library(books: books))

        for number in 1...2 {
            let launched = try await launch(whileReading: { book in
                // Grows as it is read, so its bytes are never those that were there before.
                if book.id == changing.id, let bytes = try? Data(contentsOf: book.bookFileURL) {
                    try? (bytes + [0]).write(to: book.bookFileURL)
                }
            })
            for book in books {
                XCTAssertTrue(launched.read.contains(book.id), "\(book.title): not tried at launch \(number)")
                let row = try XCTUnwrap(launched.library.bookByID(book.id))
                XCTAssertEqual(row.cacheFormatVersion, "3.0.3", "\(book.title): stamped at launch \(number)")
                XCTAssertNil(row.pageReaderVersion, "\(book.title): stamped at launch \(number)")
                XCTAssertEqual(text(of: book), Self.keptText, book.title)
                XCTAssertEqual(failureLines(of: book, next: "read again at the next launch"), number, book.title)
            }
        }

        try files.createDirectory(at: away, withIntermediateDirectories: true)
        try goodFile().write(to: away.appendingPathComponent("source.epub"))
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.bookFileURL.path)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unwritable.tmbDirectory.path)
        for book in [empty, changing] { try goodFile().write(to: book.bookFileURL) }
        let mended = try await launch()
        for book in books {
            XCTAssertEqual(mended.library.bookByID(book.id)?.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, book.title)
            XCTAssertNotEqual(text(of: book), Self.keptText, "\(book.title): not read once it could be")
        }
    }

    /// Only an absence confirmed in a reachable folder settles a book. Even then an unrelated
    /// failure, a download stand-in or a source that vanished during the read must not settle it.
    func testMissingRequiresEvidenceOfAbsence() throws {
        let book = try makeBook("Unavailable", file: Self.garbage)
        let before = try XCTUnwrap(FileStamp(of: book.bookFileURL))
        try FileManager.default.removeItem(at: book.bookFileURL)

        /// Judge the failure against the stamp the launch saw.
        func failure(_ error: any Error, stamp: FileStamp? = nil) -> RereadFailure {
            RereadFailure(error, reading: book, stampedBefore: stamp, access: .live)
        }
        let missing = CocoaError(.fileReadNoSuchFile)
        XCTAssertEqual(failure(missing, stamp: before), .passing)
        for error: any Error in [CancellationError(), ImportCancelled(), POSIXError(.EIO), CocoaError(.fileWriteOutOfSpace)] {
            XCTAssertEqual(failure(error), .passing)
        }
        XCTAssertEqual(failure(missing), .missing)
        let standIn = book.tmbDirectory.appendingPathComponent(".source.epub.icloud")
        try Data().write(to: standIn)
        XCTAssertEqual(failure(missing), .inCloud)
        try FileManager.default.removeItem(at: standIn)
        try FileManager.default.removeItem(at: book.tmbDirectory)
        XCTAssertFalse(failure(missing).isLasting)
    }

    /// A loose DAISY book can recover when only a file beside its package document changes.
    func testDamageBesideThePackageDocumentDoesNotSettleADaisyBook() throws {
        var book = try makeBook("Loose", format: .daisy, file: nil)
        book.filePath = book.tmbDirectory.appendingPathComponent("book.opf").path
        try Self.garbage.write(to: book.bookFileURL)
        let damage = DAISYParserError.malformedXML(file: "part.xml", reason: "cut short")
        let before = try XCTUnwrap(FileStamp(of: book.bookFileURL))
        XCTAssertEqual(RereadFailure(damage, reading: book, stampedBefore: before, access: .live), .passing)
    }

    /// A book whose file went to the cloud while it was read is a book in the cloud, skipped and counted as one, not a refused one.
    @MainActor
    func testAFileThatWentToTheCloudWhileItWasReadIsNotRefused() async throws {
        let book = try makeBook("To The Cloud", file: Self.garbage)
        LibraryPersistenceService.save(Library(books: [book]))
        let inCloud = OSAllocatedUnfairLock(initialState: false)
        let access = MaintenanceFileAccess(isDataless: { url in
            url.lastPathComponent == "source.epub" && inCloud.withLock { $0 }
        })
        let skipped = "MAINTENANCE_SKIPPED_IN_CLOUD: \(MaintenancePass.textCacheUpdate.rawValue): skipped 1 book"
        let skippedBefore = debugLogLines(containing: skipped).count

        let launched = try await launch(access: access, whileReading: { _ in inCloud.withLock { $0 = true } })

        XCTAssertEqual(launched.read, [book.id])
        XCTAssertEqual(launched.library.bookByID(book.id)?.cacheFormatVersion, "3.0.3")
        XCTAssertEqual(debugLogLines(containing: skipped).count, skippedBefore + 1)
        XCTAssertEqual(failureLines(of: book), 0)
    }

    /// For every format: a file of garbage its reader refuses is refused, for a reason the log gives in words, a deleted one is
    /// missing, and an empty one, or one whose volume is away, may pass, whatever each reader calls them.
    func testEveryFormatsFailureIsJudgedByItsFile() throws {
        let files = FileManager.default
        var refused: Set<BookFormat> = []
        for format in BookFormat.allCases where !format.isAudio {
            let book = try makeBook("Any \(format.rawValue)", format: format, file: Self.garbage)
            // A text file takes any bytes, so it may read.
            if let (error, judgement) = failure(of: book) {
                let fingerprint = try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5))
                XCTAssertEqual(judgement, .refused(fingerprint), "\(format.rawValue): garbage")
                let reason = MarkdownCacheService.failureReason(error)
                XCTAssertFalse(reason.hasPrefix("error ") || reason.contains(book.tmbDirectoryName), "\(format.rawValue): \(reason)")
                refused.insert(format)
            }
            try files.removeItem(at: book.bookFileURL)
            XCTAssertEqual(judgement(of: book), .missing, "\(format.rawValue): a deleted file")
            try write(Data(), of: book)
            if let failure = judgement(of: book) {
                XCTAssertEqual(failure, .passing, "\(format.rawValue): an empty file")
            }
            try files.removeItem(at: book.bookFileURL)
            let away = URL(fileURLWithPath: "/Volumes/No Such Volume \(UUID().uuidString)/book")
            try files.createSymbolicLink(at: book.bookFileURL, withDestinationURL: away)
            XCTAssertEqual(judgement(of: book), .passing, "\(format.rawValue): a volume that is away")
        }
        let strict: Set<BookFormat> = [
            .epub, .docx, .odt, .wordml, .webarchive, .ssml, .braille, .daisy, .pdf, .mobi, .kfx, .picture, .comic, .slides,
            .spreadsheet, .iworkPages, .iworkKeynote, .iworkNumbers, .webVTT, .subRip, .lrc, .ttml, .fictionBook, .email,
        ]
        XCTAssertEqual(strict.subtracting(refused), [], "these read garbage as a book, so their refusal was not judged")
    }

    /// A Word document whose first bytes are gone is damaged: its refusal lasts, so it is read once.
    func testAWordDocumentWithItsFirstBytesGoneIsRefusedOnce() throws {
        var file = CompoundFileBuilder()
        file.streams = [("WordDocument", [UInt8](repeating: 0, count: 4096))]
        let data = file.build().data
        XCTAssertThrowsError(try WordDocumentReader.html(from: data, includesPages: false))
        let book = try makeBook("Zeroed Word", format: .doc, file: data)
        XCTAssertEqual(judgement(of: book), .refused(try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5))))
    }

    // MARK: - A Book With No Text Here (B79)

    /// One batch may finish after a replacement took an ID or another reader filled a cache.
    /// Only a book still without a reading in its original package takes the note.
    @MainActor
    func testRefusalBatchSkipsReplacedAndNewlyReadBooks() throws {
        let waiting = try makeBook("Waiting", file: nil, text: nil)
        let replaced = try makeBook("Replaced", file: nil, text: nil)
        let read = try makeBook("Read", file: Self.garbage)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [waiting, replaced, read])
        model.applyRefusalNotes([
            waiting.id: .init(packageName: waiting.tmbDirectoryName, value: "waiting"),
            replaced.id: .init(packageName: "earlier.tmb", value: "replaced"),
            read.id: .init(packageName: read.tmbDirectoryName, value: "read"),
        ])
        XCTAssertEqual(model.bookByID(waiting.id)?.pageReaderVersion, "waiting")
        XCTAssertNil(model.bookByID(replaced.id)?.pageReaderVersion)
        XCTAssertNil(model.bookByID(read.id)?.pageReaderVersion)
        LibraryPersistenceService.flushPendingSave()
    }

    /// A book that has no content.md yet, as one that came by sync, is read at one launch and no other while its file is refused or
    /// gone, by the statistics pass too; again once its file is another; and opening it always tries. One whose failure may pass is
    /// tried at every launch.
    @MainActor
    func testARefusedBookWithNoTextIsReadAgainOnlyOnceItsFileIsAnother() async throws {
        let damaged = try makeBook("No Text", file: Self.garbage, text: nil)
        let gone = try makeBook("No Text And Gone", file: nil, text: nil)
        let arriving = try makeBook("No Text And Arriving", file: Data(), text: nil)
        LibraryPersistenceService.save(Library(books: [damaged, gone, arriving]))

        let first = try await launch()
        XCTAssertEqual(first.read.filter { $0 == damaged.id }.count, 1, "the statistics pass read it too")
        XCTAssertEqual(first.read.filter { $0 == gone.id }.count, 1)
        let second = try await launch()
        XCTAssertEqual(Set(second.read), [arriving.id])
        XCTAssertNil(second.library.bookByID(arriving.id)?.pageReaderVersion)

        // Another way of reading the same file may read it.
        var row = try XCTUnwrap(second.library.bookByID(damaged.id))
        XCTAssertTrue(row.isRefusedAsItIs)
        XCTAssertTrue(row.recordsNoReadingHere, "the note counts as a reading, which would keep an edited text of it from arriving")
        XCTAssertThrowsError(try BookContentAnalysisService.load(book: row), "opening it did not try")
        row.textEncoding = "windows-1252"
        XCTAssertFalse(row.isRefusedAsItIs)

        // Other bytes are read once, and the good file's are the book's text.
        try (Self.garbage + [0]).write(to: damaged.bookFileURL)
        let third = try await launch()
        XCTAssertEqual(third.read.filter { $0 == damaged.id }.count, 1)
        for book in [damaged, gone, arriving] { try goodFile().write(to: book.bookFileURL) }
        let mended = try await launch()
        XCTAssertEqual(Set(mended.read), [damaged.id, gone.id, arriving.id])
        for book in [damaged, gone, arriving] {
            XCTAssertNotNil(text(of: book), "\(book.title): not read once it could be")
            XCTAssertEqual(mended.library.bookByID(book.id)?.pageReaderVersion, PageReaderVersions.current(for: .epub), book.title)
        }
    }

    // MARK: - A Book That Ended TextMouth as It Was Read (B298)

    /// A book whose reading ended TextMouth is read by none of the next launch's passes, and keeps its text, its version and its
    /// details; the book beside it is read as ever, with a note while it is. Once its file is another, the launch reads it again.
    @MainActor
    func testABookThatClosedTextMouthIsLeftAloneUntilItsFileChanges() async throws {
        let fatal = try makeBook("Fatal", file: goodFile())
        let good = try makeBook("Good", file: goodFile())
        try endTextMouth(whileReading: fatal)
        LibraryPersistenceService.save(Library(books: [fatal, good]))

        let details = LibraryViewModel(initializeServices: false)
        details.library = Library(books: [fatal, good])
        let refreshed = expectation(description: "Launch checked both books for outdated details")
        refreshed.assertForOverFulfill = false
        details.refreshOutdatedMetadata { refreshed.fulfill() }
        await fulfillment(of: [refreshed], timeout: 60)
        XCTAssertNil(details.bookByID(fatal.id)?.metadataReaderVersion, "its details were read")
        XCTAssertNotNil(details.bookByID(good.id)?.metadataReaderVersion, "the good book's details were not read")

        LibraryPersistenceService.save(Library(books: [fatal, good]))
        let isNoted = OSAllocatedUnfairLock(initialState: false)
        let first = try await launch { book in
            let isThere = Self.hasNote(book)
            isNoted.withLock { $0 = isThere }
        }
        XCTAssertEqual(first.read, [good.id])
        XCTAssertTrue(isNoted.withLock { $0 }, "a book is read without a note")
        XCTAssertFalse(Self.hasNote(good), "the note stayed after the reading")
        XCTAssertNotEqual(text(of: good), Self.keptText)
        XCTAssertEqual(text(of: fatal), Self.keptText)
        XCTAssertEqual(first.library.bookByID(fatal.id)?.cacheFormatVersion, "3.0.3", "the book left alone was stamped")
        XCTAssertNil(first.library.bookByID(fatal.id)?.totalWordCount, "the book left alone was analyzed")

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: fatal.filePath)
        let second = try await launch()
        XCTAssertEqual(second.read, [fatal.id])
        XCTAssertNotEqual(text(of: fatal), Self.keptText)
        XCTAssertFalse(Self.hasNote(fatal))
    }

    /// The launch names such a book once, under its title. A note that another TextMouth left names nothing, since this one reads the
    /// book again.
    @MainActor
    func testABookThatClosedTextMouthIsNamedOnce() throws {
        let fatal = try makeBook("Fatal", file: goodFile())
        let good = try makeBook("Good", file: goodFile())
        /// What the library's alert says as a launch begins: its title and its message, both nil without one.
        func told() -> [String?] {
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [good, fatal])
            model.tellOfBooksThatClosedTextMouth()
            return [model.errorTitle, model.errorMessage]
        }
        XCTAssertEqual(told(), [nil, nil])
        try endTextMouth(whileReading: fatal)
        XCTAssertEqual(told(), [fatal.title, LibraryViewModelWording.closedWhileReading])
        XCTAssertEqual(told(), [nil, nil], "named again")
        XCTAssertTrue(ReadingNotes.closedTextMouth(fatal), "forgotten once it was named")

        try endTextMouth(whileReading: fatal)
        let note = ReadingNotes.url(of: fatal.id)
        try Data(String(contentsOf: note, encoding: .utf8).replacingOccurrences(of: "index ", with: "older ").utf8).write(to: note)
        XCTAssertFalse(ReadingNotes.closedTextMouth(fatal))
        XCTAssertEqual(told(), [nil, nil])
    }

    /// What nobody asked for, as a sync's choice or the spreadsheets' switch, waits for such a book too. Redo Text Extraction, which
    /// the listener asks for, reads it, and a reading that ends well clears it.
    @MainActor
    func testOnlyTheListenerHasABookThatClosedTextMouthReadAgain() async throws {
        let sheet = try makeBook("Fatal sheet", format: .csv, file: Data("Town,Trams\nLeeds,7\n".utf8))
        try endTextMouth(whileReading: sheet)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [sheet])

        let quiet = await model.readTextAgain(bookID: sheet.id, choosing: .tableReading(.columnNames), quietly: true)
        XCTAssertEqual(quiet, .failure(TextEncodingWording.failedRefusal(bookTitle: sheet.title, reason: nil)))
        XCTAssertEqual(text(of: sheet), Self.keptText)

        _ = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertNotEqual(text(of: sheet), Self.keptText)
        XCTAssertFalse(ReadingNotes.closedTextMouth(sheet))
    }

    /// The launch looks for changed manifests before it updates statistics.
    /// A changed order must not make it retry a track that ended the app.
    @MainActor
    func testAnInterruptedTrackReadingWaitsEvenWithANewManifestOrder() async throws {
        var book = try makeBook("Two tracks", format: .audio, file: nil, text: nil)
        let tracks = book.tmbDirectory.appendingPathComponent("Tracks", isDirectory: true)
        book.filePath = tracks.path
        for name in ["01.wav", "02.wav"] {
            try ToneWriting.writeWAVE([.silence(0.2)], to: tracks.appendingPathComponent(name), sampleRate: 44_100)
        }
        let analysis = try BookContentAnalysisService.load(book: book)
        try book.saveBookInfoThrowing(contentIndex: analysis.index)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let manifest = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        try Data(#"{"tracks":["02.wav","01.wav"]}"#.utf8).write(to: manifest)
        try endTextMouth(whileReading: book)
        let done = expectation(description: "Launch checked the manifest")
        done.assertForOverFulfill = false
        library.takeOutsideManifestEdits { done.fulfill() }
        await fulfillment(of: [done], timeout: 10)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
        XCTAssertTrue(ReadingNotes.closedTextMouth(book))

        // The edit really does reorder the book when a reader asks for it.
        let retry = BookManifestEditSessions.shared.look(at: book)
        guard case .adopted = retry else { return XCTFail("A requested retry left the order unchanged: \(retry)") }
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav"])
        XCTAssertFalse(ReadingNotes.closedTextMouth(book))
    }

    /// An RTFD is a folder without tracks. Its document and attachments
    /// still identify a reading that must wait until its source changes.
    func testARichTextFolderKeepsItsReadingNoteUntilAnAttachmentChanges() throws {
        let book = try makeBook("With attachments", format: .rtfd, file: Data("Document".utf8))
        let attachment = book.bookFileURL.appendingPathComponent("Notes.txt")
        try Data("Notes".utf8).write(to: attachment)
        try endTextMouth(whileReading: book)
        XCTAssertTrue(ReadingNotes.closedTextMouth(book))
        try Data("More notes".utf8).write(to: attachment)
        XCTAssertFalse(ReadingNotes.closedTextMouth(book))
    }

    /// A quit, or the iPhone app leaving the screen, takes the notes away, and writes none until the app is back: the system may end
    /// it then, which is no book's fault.
    func testLeavingTextMouthBlamesNoBook() throws {
        let book = try makeBook("Read as TextMouth quits", file: goodFile())
        defer { ReadingNotes.comeBack() }
        ReadingNotes.whileReading(book) {
            XCTAssertTrue(Self.hasNote(book))
            XCTAssertFalse(ReadingNotes.closedTextMouth(book), "a book being read now is blamed")
            ReadingNotes.leave()
            XCTAssertFalse(Self.hasNote(book))
        }
        ReadingNotes.whileReading(book) { XCTAssertFalse(Self.hasNote(book)) }
        ReadingNotes.comeBack()
        ReadingNotes.whileReading(book) { XCTAssertTrue(Self.hasNote(book)) }
        XCTAssertFalse(Self.hasNote(book))
    }

    /// Whether there is a note of `book` on the disk.
    private static func hasNote(_ book: Book) -> Bool {
        FileManager.default.fileExists(atPath: ReadingNotes.url(of: book.id).path)
    }

    /// Leaves what a TextMouth that ended as it read `book` leaves: the note it had written, which goes when the test ends.
    private func endTextMouth(whileReading book: Book) throws {
        let note = ReadingNotes.url(of: book.id)
        let written = try ReadingNotes.whileReading(book) { try Data(contentsOf: note) }
        try written.write(to: note)
        addTeardownBlock { try? FileManager.default.removeItem(at: note) }
    }

    // MARK: - An Audiobook Whose Analysis Fails (B105)

    /// An audiobook the analyzer refuses at three launches in a row, one
    /// refusal having perhaps come of a passing trouble, is left alone from
    /// then on, with one line in the log for each refusal, until its file is
    /// another.
    @MainActor
    func testAnAudiobookThatFailsAtThreeLaunchesIsLeftAlone() async throws {
        let damaged = try makeBook("Damaged Audio", format: .audio, file: Self.garbage, text: nil)
        LibraryPersistenceService.save(Library(books: [damaged]))
        func lines(_ next: String) -> Int {
            debugLogLines(containing: "AUDIO_ANALYSIS_FAILED: \(damaged.title): \(next)").count
        }

        for launches in 1...AudioAnalysisFailures.launchesBeforeItStands {
            XCTAssertFalse(AudioAnalysisFailures.stillStands(for: damaged))
            _ = try await launch()
            XCTAssertEqual(lines(""), launches, "launch \(launches) did not try")
        }
        XCTAssertEqual(lines("not analyzed again"), 1)
        XCTAssertTrue(AudioAnalysisFailures.stillStands(for: damaged))
        _ = try await launch()
        XCTAssertEqual(lines(""), AudioAnalysisFailures.launchesBeforeItStands, "a later launch analyzed it again")

        try (Self.garbage + [0]).write(to: damaged.bookFileURL)
        XCTAssertFalse(AudioAnalysisFailures.stillStands(for: damaged))
    }

    /// Only the analyzer's own refusal, the same each time, comes to stand:
    /// not another error, not a refusal that another came between, not one of
    /// a file that can't be read, and not another TextMouth's.
    func testAnAudioFailureThatMayPassIsNotRemembered() throws {
        let book = try makeBook("Busy Disk", format: .audio, file: Self.garbage, text: nil)
        let folder = book.tmbDirectory
        /// Notes `error` at as many launches as it takes, and says whether it stands.
        func stands(_ error: any Error, launches: Int = AudioAnalysisFailures.launchesBeforeItStands, access: MaintenanceFileAccess = .live) -> Bool {
            for _ in 0..<launches { AudioAnalysisFailures.note(error, of: book, access: access, in: folder) }
            return AudioAnalysisFailures.stillStands(for: book, in: folder)
        }
        let unplayable = AudioParseError.unplayableFile(file: book.bookFileURL.lastPathComponent, problem: .cannotOpen)
        let unreadable = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { _ in true })

        XCTAssertFalse(stands(CocoaError(.fileReadUnknown)))
        XCTAssertFalse(stands(unplayable, access: unreadable))
        XCTAssertFalse(stands(AudioParseError.noAudioFiles, launches: 1))
        XCTAssertFalse(stands(unplayable, launches: AudioAnalysisFailures.launchesBeforeItStands - 1))
        XCTAssertTrue(stands(unplayable, launches: 1))

        let memory = folder.appendingPathComponent("\(book.id.uuidString).json")
        try Data(String(contentsOf: memory, encoding: .utf8).replacingOccurrences(of: "index ", with: "older ").utf8).write(to: memory)
        XCTAssertFalse(AudioAnalysisFailures.stillStands(for: book, in: folder), "another TextMouth's failure stands")
    }

    // MARK: - A Page Not Read Again (B56)

    /// A picture of two pages, whose second one text recognition fails on this time, or finds clearly less on than before, keeps that
    /// page's text and takes the new one of the first. One more launch reads it, each page once, and no later one does.
    /// Redo Text Extraction names a failed book but asks what to keep when the page came back shorter (B225).
    @MainActor
    func testAPageReadWorseThanBeforeKeepsItsWordsForTwoLaunches() async throws {
        let recognizer = PageImageReader.defaultRecognizer
        defer { PageImageReader.defaultRecognizer = recognizer }
        let current = try XCTUnwrap(PageReaderVersions.current(for: .picture))
        let earlier = "The ferry timetable changes on Monday"
        let readings: [(worse: String?, why: String)] = [(nil, "the model gave up"), ("The ferry", "it was read with 24 letters fewer")]
        for (worse, why) in readings {
            let book = try makeBook("Two pages", format: .picture, file: pictureFile(), text: pictureText("Notice", earlier))
            LibraryPersistenceService.save(Library(books: [book]))
            let pages = PagesInTurn("Notice of works", worse)
            PageImageReader.defaultRecognizer = pages
            let problem = "1 of 2 pages keeps the text it had: page 2 (\(why))."
            for (number, note) in ["+failed-once", "+failed"].enumerated() {
                let launched = try await launch()
                XCTAssertEqual(text(of: book), pictureText("Notice of works", earlier), "launch \(number + 1), \(why)")
                XCTAssertEqual(launched.library.bookByID(book.id)?.pageReaderVersion, current + note, why)
                XCTAssertEqual(debugLogLines(containing: "PAGES_RUN_FAILED: \(book.title): \(problem)").count, number + 1)
                XCTAssertEqual(pages.readings, 2 * (number + 1), "a page was read twice at launch \(number + 1), \(why)")
            }
            let last = try await launch()
            XCTAssertEqual(last.read, [], "a third launch read it, \(why)")

            // Follow Settings through the alert or announcement that the listener gets.
            let progress = last.library.textExtraction
            progress.rowsAreShown = { true }
            var spoken: [String] = []
            await progress.redo(in: last.library) { spoken.append($0) }
            XCTAssertEqual(text(of: book), pictureText("Notice of works", earlier), "Redo Text Extraction, \(why)")
            if worse == nil {
                let refused = LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: [book.title])
                XCTAssertEqual(progress.lastRedo, StorageStatus.finished(refused))
                XCTAssertEqual(spoken, [try XCTUnwrap(refused.message)])
                XCTAssertNil(progress.poorerPages)
                XCTAssertEqual(failureLines(of: book, next: problem), 1)
            } else {
                let question = try XCTUnwrap(progress.poorerPages)
                XCTAssertEqual(question, PoorerPagesQuestion(scans: [.init(bookID: book.id, title: book.title, pagesWithLess: 1, home: .shared)]))
                XCTAssertEqual(spoken, [], "The alert speaks for itself")
                XCTAssertEqual(failureLines(of: book), 0)

                // Choose Change Nothing before trying again with a better reading.
                progress.asksAboutPoorerPages = false
                await progress.answer(question, with: nil, in: last.library) { spoken.append($0) }
                XCTAssertEqual(spoken, [StorageSettingsWording.done])
                XCTAssertEqual(text(of: book), pictureText("Notice of works", earlier))
            }

            PageImageReader.defaultRecognizer = PagesInTurn("Notice of works", "\(earlier), the third of May")
            let mended = await last.library.redoAllTextExtractionReturningOutcome()
            XCTAssertEqual(mended, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0), why)
            XCTAssertEqual(text(of: book), pictureText("Notice of works", "\(earlier), the third of May"), why)
            XCTAssertEqual(last.library.bookByID(book.id)?.pageReaderVersion, current, why)
        }
    }

    /// Redo Text Extraction reads a picture's file over the text the user made longer in Edit Text, as it does for every book, though
    /// the file has fewer words; and it leaves that text when a page that has words in it can't be read.
    @MainActor
    func testRedoReadsAPicturesFileOverAnEdit() async throws {
        let recognizer = PageImageReader.defaultRecognizer
        defer { PageImageReader.defaultRecognizer = recognizer }
        let edited = pictureText("Notice, with a note of my own that no picture holds", "Second page")
        var book = try makeBook("Edited picture", format: .picture, file: pictureFile(), text: edited)
        book.editedText = EditedText(cacheDigest: FingerprintHasher.md5.digestOfData(Data(edited.utf8)), takenAt: Date(timeIntervalSince1970: 10_000))
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])

        PageImageReader.defaultRecognizer = PagesInTurn("Notice", nil)
        let refused = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(refused, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: [book.title]))
        XCTAssertEqual(text(of: book), edited)

        PageImageReader.defaultRecognizer = PagesInTurn("Notice", "Second page")
        let redone = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(redone, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0))
        XCTAssertEqual(text(of: book), pictureText("Notice", "Second page"))
    }

    /// A page that never read has no words to lose, so its book takes the new text of the others, and no later launch reads it.
    @MainActor
    func testAPageThatNeverReadDoesNotHoldItsBook() async throws {
        let recognizer = PageImageReader.defaultRecognizer
        defer { PageImageReader.defaultRecognizer = recognizer }
        let book = try makeBook("Unread page", format: .picture, file: pictureFile(), text: pictureText("First", nil))
        LibraryPersistenceService.save(Library(books: [book]))

        PageImageReader.defaultRecognizer = PagesInTurn("First page", nil)
        let first = try await launch()
        XCTAssertEqual(text(of: book), pictureText("First page", nil))
        XCTAssertEqual(first.library.bookByID(book.id)?.pageReaderVersion, PageReaderVersions.current(for: .picture))
        let second = try await launch()
        XCTAssertEqual(second.read, [])
    }

    // MARK: - Redo Text Extraction (B80)

    /// Remove from Library Only keeps the package. Its old text should still be
    /// there, and the dropped analysis must not count as a failed extraction.
    @MainActor
    func testRedoDoesNotNameABookRemovedDuringExtraction() async throws {
        let book = try makeBook("Removed during Redo", file: goodFile())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        MarkdownCacheService.extractionObserver = { reading in
            guard reading.id == book.id else { return }
            do {
                _ = try LibraryPersistenceService.retirePackage(of: reading)
            } catch {
                XCTFail("Could not retire the package during extraction: \(error)")
            }
        }
        defer {
            MarkdownCacheService.extractionObserver = nil
            try? LibraryPersistenceService.reinstatePackage(of: book)
        }
        let outcome = await model.redoAllTextExtractionReturningOutcome()
        XCTAssertTrue(RemovedFromLibraryMarker.retires(book))
        XCTAssertEqual(outcome, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: []))
        XCTAssertEqual(failureLines(of: book), 0)
        XCTAssertEqual(text(of: book), Self.keptText)
    }

    /// Force a record failure after Redo has written the new text. The user still
    /// owns the old edit, including the copy sync sends to another device.
    @MainActor
    func testRedoThatCannotSaveItsRecordRestoresTheEditAndPlaces() async throws {
        var book = try makeBook("Cannot save", file: goodFile())
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        let source = try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5))
        book.textCacheFingerprint = TextCacheFingerprint(source: source, cache: before)
        book.readingPosition = ReadingPosition(characterOffset: 3)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)]
        let taken = Date(timeIntervalSince1970: 10_000)
        book.editedText = EditedText(cacheDigest: before.digest, takenAt: taken)
        let envelope = EditedTextEnvelope(takenAt: taken, digest: before.digest, text: Self.keptText)
        try EditedTextTravel.write(envelope, in: book.tmbDirectory)
        // A folder in place of bookInfo.json lets the atomic cache write succeed
        // and prevents the later record write, as in TextEncodingRereadTests.
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        try FileManager.default.createDirectory(at: record, withIntermediateDirectories: false)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let outcome = await model.redoAllTextExtractionReturningOutcome()
        let message = try XCTUnwrap(outcome?.message, "Redo must finish and report the failed record save")
        XCTAssertTrue(message.contains(book.title))
        XCTAssertEqual(failureLines(of: book), 1)
        XCTAssertEqual(FileFingerprint(of: cache, hasher: .md5), before)
        XCTAssertEqual(EditedTextTravel.read(in: book.tmbDirectory), envelope)
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.readingPosition, book.readingPosition)
        XCTAssertEqual(row.bookmarks, book.bookmarks)
        XCTAssertEqual(row.editedText, book.editedText)
    }

    /// An Edit Text session open on a book that Redo reads again checks content.md between the new text's write and its record's, as it
    /// does when a reader opens the book just then. It finds no edit there, nor after a failed save put the old text back, when the
    /// session is as it was: the book's file changed since it began, which an edit saved later must still hear.
    @MainActor
    func testAnOpenEditTextSessionNeverTakesABatchsTextForAnEdit() async throws {
        for savesItsRecord in [true, false] {
            let book = try makeBook(savesItsRecord ? "Edited" : "Edited, not saved", file: goodFile())
            let cache = MarkdownCacheService.cacheURL(for: book)
            if !savesItsRecord {
                try FileManager.default.createDirectory(
                    at: TextMouthPaths.bookInfoPath(in: book.tmbDirectory), withIntermediateDirectories: false
                )
            }
            var baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
            baseline.source = FileFingerprint(stamp: FileStamp(byteCount: 1, modificationTimeNanoseconds: 1), digest: "an earlier file")
            BookTextEditSessions.shared.begin(book.id, .init(baseline: baseline, report: { _, _ in }))
            defer { BookTextEditSessions.shared.end(book.id) }
            // The batch asks whether the book's files are in the cloud once more before it saves the record.
            let foundNoEdit = OSAllocatedUnfairLock<Bool?>(initialState: nil)
            let access = MaintenanceFileAccess(isDataless: { _ in
                if foundNoEdit.withLock({ $0 }) == nil, let now = try? Data(contentsOf: cache), now != Data(Self.keptText.utf8) {
                    let answer = Self.findsNoEdit(of: book)
                    foundNoEdit.withLock { $0 = answer }
                }
                return false
            })
            let model = LibraryViewModel(initializeServices: false)
            model.library = Library(books: [book])

            let outcome = await model.redoAllTextExtractionReturningOutcome(access: access)

            // A pass that read every book has no message, which Storage settings say as "Done.".
            XCTAssertEqual(outcome?.message?.contains(book.title) ?? false, !savesItsRecord, "\(String(describing: outcome))")
            XCTAssertEqual(foundNoEdit.withLock { $0 }, true, "\(book.title): the batch's text was taken for an edit, or no check was made")
            XCTAssertTrue(Self.findsNoEdit(of: book), "\(book.title): after the batch")
            XCTAssertEqual(BookTextEditSessions.shared.baseline(of: book.id) == baseline, !savesItsRecord, book.title)
            XCTAssertEqual(text(of: book) == Self.keptText, !savesItsRecord, book.title)
            XCTAssertNil(model.bookByID(book.id)?.editedText, book.title)
        }
    }

    /// Whether the Edit Text session open on `book` finds its content.md without an edit.
    private static func findsNoEdit(of book: Book) -> Bool {
        if case .readAsUsual = BookTextEditSessions.shared.settlePendingEdit(of: book) { return true }
        return false
    }

    /// Stop after the writer returned, before the batch could commit or roll back.
    /// The normal launch recovery should see the journal and put the old bytes back.
    @MainActor
    func testAStoppedBatchLeavesTheOldTextForLaunchRecovery() throws {
        let book = try makeBook("Interrupted", file: goodFile())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let batch = MarkdownCacheService.BatchWrite(access: .live)
        defer { batch.finish(book, committed: false) }
        let generated = try MarkdownCacheService.generateReportedCacheContent(for: book, batch: batch)
        XCTAssertNotNil(generated)
        XCTAssertNotEqual(text(of: book), Self.keptText)
        RereadJournal.forgetJournalsInUse()
        XCTAssertEqual(model.settleStoppedRereads(), [.putBack])
        XCTAssertEqual(text(of: book), Self.keptText)
    }

    /// A save outside TextMouth after the interruption belongs to the reader.
    /// Recovery cannot replace it with the backup made before the batch.
    @MainActor
    func testStoppedBatchRecoveryKeepsAnInterveningEdit() throws {
        let book = try makeBook("Edited after quit", file: goodFile())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let batch = MarkdownCacheService.BatchWrite(access: .live)
        defer { batch.finish(book, committed: false) }
        _ = try MarkdownCacheService.generateReportedCacheContent(for: book, batch: batch)
        let edit = "A paragraph saved after the app quit."
        try Data(edit.utf8).write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
        RereadJournal.forgetJournalsInUse()
        XCTAssertEqual(model.settleStoppedRereads(), [.whole])
        XCTAssertEqual(text(of: book), edit)
        XCTAssertEqual(model.settleStoppedRereads(), [])
    }

    /// Two batches stopped on one book, the first one's journal still there when the second began, with an edit saved between them: the
    /// newest is undone first, which puts the edit back, and the other then leaves it.
    @MainActor
    func testJournalsOfTwoStoppedBatchesAreUndoneNewestFirst() throws {
        let book = try makeBook("Stopped twice", file: goodFile())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let edit = "A paragraph saved between the two."
        for saved in [Self.keptText, edit] {
            try Data(saved.utf8).write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
            _ = try MarkdownCacheService.generateReportedCacheContent(for: book, batch: .init(access: .live))
            XCTAssertNotEqual(text(of: book), saved)
            RereadJournal.forgetJournalsInUse()
        }
        XCTAssertEqual(model.settleStoppedRereads(), [.putBack, .whole])
        XCTAssertEqual(text(of: book), edit)
    }

    /// Redo Text Extraction names the books it couldn't read, in the library's order, leaves each as it was, its stamps too, and logs
    /// one line for each. It reads the good one.
    @MainActor
    func testRedoTextExtractionNamesTheBooksItCouldNotRead() async throws {
        let damaged = try makeBook("Damaged", file: Self.garbage)
        let good = try makeBook("Good", file: goodFile())
        let gone = try makeBook("Gone", file: nil)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [damaged, good, gone])

        let outcome = await model.redoAllTextExtractionReturningOutcome()

        XCTAssertEqual(outcome, .success(
            "Done. 2 books couldn't be read again, so their text is unchanged: “\(damaged.title)” and “\(gone.title)”. The debug log says why."
        ))
        XCTAssertNotEqual(text(of: good), Self.keptText)
        for book in [damaged, gone] {
            XCTAssertEqual(text(of: book), Self.keptText)
            XCTAssertEqual(model.bookByID(book.id)?.cacheFormatVersion, "3.0.3", "\(book.title) was stamped")
            XCTAssertNil(model.bookByID(book.id)?.pageReaderVersion, "\(book.title) was stamped")
            XCTAssertEqual(failureLines(of: book), 1)
        }
        XCTAssertEqual(failureLines(of: gone, next: "its file is missing"), 1)

        // Writing a book's text anew after its pictures were described says too that it was left.
        let told = expectation(description: "The rewrite finished")
        told.assertForOverFulfill = false
        XCTAssertTrue(model.rewriteText(afterDescribingPicturesOf: damaged) { wasLeft in
            XCTAssertTrue(wasLeft, "a text that couldn't be written anew was taken for written")
            told.fulfill()
        })
        await fulfillment(of: [told], timeout: 60)
    }

    /// An hour's Redo leaves time to move a book to another folder and to remove one. The first is read where it is by its turn, and
    /// neither is called unreadable.
    @MainActor
    func testRedoFollowsABookMovedMeanwhileAndForgetsARemovedOne() async throws {
        let first = try makeBook("First", format: .txt, file: Data("Tide tables.".utf8))
        let moved = try makeBook("Moved", format: .txt, file: Data("Bus times.".utf8))
        let removed = try makeBook("Removed", format: .txt, file: Data("Ferry fares.".utf8))
        let folder = "Redo \(UUID().uuidString.prefix(8))"
        addTeardownBlock { try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folder)) }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [first, moved, removed], folders: [BookFolder(name: folder)])
        // The first book isn't done until the move waits for it, so the other two still have their turns to come.
        let begun = expectation(description: "Redo reads the first book")
        begun.assertForOverFulfill = false
        MarkdownCacheService.extractionObserver = { reading in
            guard reading.id == first.id else { return }
            begun.fulfill()
            let deadline = Date().addingTimeInterval(10)
            while StorageBoundary.shared.heldFor == nil, Date() < deadline { usleep(5_000) }
        }
        defer { MarkdownCacheService.extractionObserver = nil }

        let redo = Task { await model.redoAllTextExtractionReturningOutcome() }
        await fulfillment(of: [begun], timeout: 10)
        model.library.books.removeAll { $0.id == removed.id }
        try FileManager.default.removeItem(at: removed.tmbDirectory)
        let move = await model.moveBooksReturningOutcome([moved], toFolder: folder, announceCompletion: false)
        XCTAssertTrue(move.succeeded, move.message ?? "")
        let outcome = await redo.value

        XCTAssertEqual(outcome, LibraryViewModel.textReextractionOutcome(skippedInCloud: 0))
        let row = try XCTUnwrap(model.bookByID(moved.id))
        XCTAssertEqual(row.folderPath, folder)
        XCTAssertEqual(text(of: row)?.contains("Bus times"), true, "the moved book was not read again")
    }

    /// The sentence names up to three books and counts the rest, after the sentences of the books skipped.
    func testRedoTextExtractionNamesThreeBooksAtMost() {
        func sentence(_ titles: String...) -> OperationOutcome {
            LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: titles)
        }
        XCTAssertEqual(sentence("Emma"), .success(
            "Done. 1 book couldn't be read again, so its text is unchanged: “Emma”. The debug log says why."
        ))
        XCTAssertEqual(sentence("Emma", "Persuasion", "Sanditon"), .success(
            "Done. 3 books couldn't be read again, so their text is unchanged: “Emma”, “Persuasion”, and “Sanditon”. The debug log says why."
        ))
        XCTAssertEqual(sentence("Emma", "Persuasion", "Sanditon", "Evelina", "Cecilia"), .success(
            "Done. 5 books couldn't be read again, so their text is unchanged: “Emma”, “Persuasion”, “Sanditon”, and 2 more. The debug log says why."
        ))
        XCTAssertEqual(
            LibraryViewModel.textReextractionOutcome(skippedInCloud: 12, heldByEdits: 1, unread: ["Emma"]),
            .success("Done. 12 books in the cloud were skipped. 1 book whose edited text can't be used yet was skipped. "
                + "1 book couldn't be read again, so its text is unchanged: “Emma”. The debug log says why.")
        )
    }

    /// A long title must leave room for the other names and the count. Check the actual
    /// language pack, including right-to-left lists of titles written in both directions.
    func testRedoKeepsTheAnnouncementShortInSeveralLanguages() throws {
        let long = "Notes " + String(repeating: "x", count: 4_000) + " Volume XII"
        for language in ["en", "ar", "he", "pl", "ru", "uk"] {
            try InterfaceLanguage.$scopedLanguage.withValue(language) {
                for count in [1, 2, 3, 4, 100] {
                    let names = Array(([long, "دفتر", "יומן"] + Array(repeating: "Hidden", count: 97)).prefix(count))
                    let outcome = LibraryViewModel.textReextractionOutcome(skippedInCloud: 0, unread: names)
                    let message = try XCTUnwrap(outcome.message)
                    let context = "\(language), \(count)"
                    XCTAssertTrue(message.contains("Notes ") && message.contains(" Volume XII"), context)
                    XCTAssertLessThan(message.count, 300, context)
                    // Hebrew also uses יומן in the words for the debug log.
                    // Only a quoted occurrence is a book title.
                    XCTAssertEqual(message.contains("“دفتر”"), count >= 2, context)
                    XCTAssertEqual(message.contains("“יומן”"), count >= 3, context)
                    XCTAssertFalse(message.contains("Hidden"), context)
                    XCTAssertEqual(message.contains("couldn't"), language == "en", context)
                    let numbers = message.split { !$0.isNumber }.map { $0.compactMap(\.wholeNumberValue) }
                    let expected = count > 3 ? [count, count - 3] : [count]
                    XCTAssertEqual(numbers, expected.map { String($0).compactMap(\.wholeNumberValue) }, context)
                    if language == "ar" || language == "he" {
                        XCTAssertTrue(message.contains("\u{2068}“Notes "), context)
                        XCTAssertTrue(message.contains("Volume XII”\u{2069}"), context)
                    }
                }
            }
        }
    }

    /// Writing a text cache that fails leaves one line in the debug log, on one line, naming the book and the reason, where it only
    /// printed one.
    func testACacheThatCannotBeWrittenIsLoggedOnce() throws {
        var book = try makeBook("Unwritten", file: Self.garbage)
        XCTAssertFalse(MarkdownCacheService.generateCacheAndStampVersion(for: &book))
        let lines = debugLogLines(containing: "TEXT_CACHE_FAILED: \(book.title): ")
        XCTAssertEqual(lines.count, 1)
        XCTAssertFalse(try XCTUnwrap(lines.first).hasSuffix("\(book.title): "), "the line gives no reason")
    }

    /// An external source path or a parser's excerpt is not part of the book title.
    /// Neither should escape through the error description. Even a multiline title is one event.
    func testCacheFailureLogOmitsPathsAndParserExcerpts() throws {
        let book = try makeBook("Split\nTitle", file: nil)
        let secret = "/Users/reader/Documents/Private.epub"
        MarkdownCacheService.logGenerationFailure(EPUBParserError.fileNotFound(secret), for: book)
        let error = NSError(domain: XMLParser.errorDomain, code: 76, userInfo: [NSLocalizedDescriptionKey: "Private paragraph"])
        MarkdownCacheService.logGenerationFailure(error, for: book)
        let title = book.title.replacingOccurrences(of: "\n", with: " ")
        let lines = debugLogLines(containing: "TEXT_CACHE_FAILED: \(title): ")
        XCTAssertEqual(lines.count, 2)
        XCTAssertFalse(lines.contains { $0.contains("Private") })
        XCTAssertTrue(lines.contains { $0.contains("76") && $0.contains(XMLParser.errorDomain) })
    }

    /// What TextMouth itself refuses has words of its own in the log, where Redo Text Extraction's message sends the listener. They
    /// name no place on the disk and quote nothing of the book.
    func testCacheFailureLogSaysWhyInWords() {
        let reasons: [(any Error, String)] = [
            (DAISYPackageError.severalPackages(["One.opf", "Two.opf"]),
             "The folder holds 2 DAISY books (One.opf, Two.opf). Import each book's .opf file on its own."),
            (DAISYPackageError.referenceOutsidePackage(reference: "file:///Users/reader/Private.mp3", file: "book.opf"),
             "one of its files refers to a file outside the book's folder"),
            (PackageGuardRefusal.tooManyEntries(limit: 10),
             "The book's package holds more than 10 files, more than TextMouth reads from one book."),
            (BrailleFileError.notBrailleASCII(.character("é"), line: 3), "Line 3 holds something that is not braille ASCII."),
            (PageImageError.noText(.archive, pageCount: 2), "No text was found in this comic book archive."),
        ]
        for (error, words) in reasons {
            XCTAssertEqual(MarkdownCacheService.failureReason(error), words)
        }
    }

    // MARK: - Helpers

    /// Bytes no book has: every byte there is, over and over.
    private static let garbage = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })

    /// The text each book was read as before, by an older TextMouth.
    private static let keptText = "# Kept\n\nThe text it had.\n"

    /// The bytes of an EPUB that reads.
    private func goodFile() throws -> Data {
        try Data(contentsOf: formatSampleURL("epub3-pages/page-list.epub"))
    }

    /// The bytes of a picture of two pages.
    private func pictureFile() throws -> Data {
        try Data(contentsOf: formatSampleURL("tiff-multipage/two-pages.tiff"))
    }

    /// The content.md of a picture whose pages hold `words`, nil for a page without any.
    private func pictureText(_ words: String?...) -> String {
        let pages = words.enumerated().map { index, words in
            PageImagePageText(title: PageImageWording.pageTitle(index + 1), paragraphs: words.map { [[$0]] } ?? [])
        }
        return PageImageText.markdown(of: pages, includesPages: true)
    }

    /// Text recognition that reads the pages of a book in turn, however often it is read: one line of words on each, or a failure for nil.
    private final class PagesInTurn: PageImageTextRecognizer {
        private let pages: [String?]
        private let asked = OSAllocatedUnfairLock(initialState: 0)

        init(_ pages: String?...) {
            self.pages = pages
        }

        /// How many pages were read so far.
        var readings: Int { asked.withLock { $0 } }

        func lines(in image: CGImage) throws -> [RecognizedTextLine] {
            let number = asked.withLock { count in
                defer { count += 1 }
                return count % pages.count
            }
            guard let words = pages[number] else { throw PDFTextRecognitionError.failed("the model gave up") }
            return [RecognizedTextLine(text: words, normalizedBounds: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05))]
        }
    }

    /// A book of `format`, as an older TextMouth read it: in a package of its own, removed when the test ends, with the row of an older
    /// cache format, `text` as its content.md (nil for none), and `bytes` as its file (nil for none). Its title is made unique,
    /// so that its log lines can be counted.
    private func makeBook(
        _ title: String, format: BookFormat = .epub, file bytes: Data?, text: String? = RefusedRereadTests.keptText
    ) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "RefusedReread-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: package.path)
            try? FileManager.default.removeItem(at: package)
        }
        // WordML has no extension of its own.
        let book = Book(
            title: "\(title) \(UUID().uuidString)", format: format,
            filePath: package.appendingPathComponent("source.\(format.fileExtensions.first ?? "xml")").path,
            md5Hash: UUID().uuidString, tmbDirectoryName: name, cacheFormatVersion: text == nil ? nil : "3.0.3"
        )
        if let bytes { try write(bytes, of: book) }
        if let text { try Data(text.utf8).write(to: MarkdownCacheService.cacheURL(for: book)) }
        return book
    }

    /// Writes `bytes` as `book`'s file, or, for an RTFD, as the document in its folder.
    private func write(_ bytes: Data, of book: Book) throws {
        guard book.format == .rtfd else { return try bytes.write(to: book.bookFileURL) }
        try FileManager.default.createDirectory(at: book.bookFileURL, withIntermediateDirectories: true)
        try bytes.write(to: book.bookFileURL.appendingPathComponent("TXT.rtf"))
    }

    /// What `book`'s content.md holds; nil when there is none.
    private func text(of book: Book) -> String? {
        try? String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    /// Why `book`'s file can't be read, and how the launch's pass judges that; nil when the file reads.
    private func failure(of book: Book) -> (error: any Error, judgement: RereadFailure)? {
        let stamp = FileStamp(of: book.bookFileURL)
        do {
            _ = try MarkdownCacheService.extractedText(for: book, includesPages: true)
            return nil
        } catch {
            return (error, RereadFailure(error, reading: book, stampedBefore: stamp, access: .live))
        }
    }

    /// The judgement alone.
    private func judgement(of book: Book) -> RereadFailure? {
        failure(of: book)?.judgement
    }

    /// How many lines of the debug log say that `book`'s text could not be read, with `next` after the title when it is given.
    private func failureLines(of book: Book, next: String = "") -> Int {
        debugLogLines(containing: "TEXT_CACHE_FAILED: \(book.title): \(next)").count
    }

    /// Asserts that `row` keeps the text it had and is current, in its package's record too, so that no launch reads its file.
    private func assertSettled(_ row: Book, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(text(of: row), Self.keptText, "\(what) lost its text", file: file, line: line)
        XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, "\(what)'s row is not stamped", file: file, line: line)
        let record = try? BookInfo.load(from: row.tmbDirectory)
        XCTAssertEqual(record?.state.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, "\(what)'s record is not stamped", file: file, line: line)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "\(what) is chosen again", file: file, line: line)
    }

    /// One launch over the library that library.json holds: its cache pass, then its statistics pass.
    /// - Parameter whileReading: Told each book as its file is about to be read, after the launch looked at the file.
    /// - Returns: The library afterwards, saved, and the books whose files were read for their text, each as often as it was read.
    @MainActor
    private func launch(
        access: MaintenanceFileAccess = .live, whileReading: (@Sendable (Book) -> Void)? = nil
    ) async throws -> (library: LibraryViewModel, read: [UUID]) {
        LibraryPersistenceService.flushPendingSave()
        let model = LibraryViewModel(initializeServices: false)
        model.library = try XCTUnwrap(LibraryPersistenceService.load().library)
        let read = OSAllocatedUnfairLock<[UUID]>(initialState: [])
        let steps = OSAllocatedUnfairLock<[String]>(initialState: [])
        let began = ContinuousClock.now
        let slowness = Self.reportSlowness(since: began) { steps.withLock { $0 } }
        defer { slowness.cancel() }
        MarkdownCacheService.extractionObserver = { book in
            read.withLock { $0.append(book.id) }
            steps.withLock { $0.append("reads \(book.title) at \(ContinuousClock.now - began)") }
            whileReading?(book)
        }
        defer { MarkdownCacheService.extractionObserver = nil }
        let finished = expectation(description: "The launch's passes finished")
        finished.assertForOverFulfill = false
        model.extractMissingContentCaches(access: access) {
            steps.withLock { $0.append("texts done at \(ContinuousClock.now - began)") }
            model.calculateMissingBookStats(access: access) { finished.fulfill() }
        }
        await fulfillment(of: [finished], timeout: 120)
        LibraryPersistenceService.flushPendingSave()
        return (model, read.withLock { $0 })
    }

    /// Prints, every 15 seconds once a launch has taken 30, the `steps` its passes have come to, the processor time this process
    /// has used, and how busy the machine is. A pass once stood still for two minutes (B167): one that hangs uses no processor
    /// time from line to line, and one that is only starved uses some.
    private static func reportSlowness(
        since began: ContinuousClock.Instant, steps: @escaping @Sendable () -> [String]
    ) -> Task<Void, any Error> {
        Task.detached(priority: .userInitiated) {
            try await Task.sleep(for: .seconds(30))
            while true {
                let processorSeconds = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9
                var load = 0.0
                getloadavg(&load, 1)
                print("SLOW_LAUNCH_PASS \(ContinuousClock.now - began): \(steps()), processor \(processorSeconds) s, load \(load)")
                try await Task.sleep(for: .seconds(15))
            }
        }
    }
}
