import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What the iPhone's reader shows while its book is got from the cloud (FR43): each of
/// the four phases, in the iPhone's words, with the one button each offers. The view
/// draws these; a book opened from a synced library that the phone doesn't hold yet
/// would otherwise have said "Loading <title>" for ever.
final class PhoneReaderCloudPhaseTests: XCTestCase {
    private let started = Date(timeIntervalSince1970: 0)

    /// One stopped reader with its own application notifications and
    /// download state. Nothing asks the system to speak or fetch a file.
    @MainActor
    private struct ReaderFixture {
        /// Never lets a load read. A new reader always begins to load its book, and one that came late found the file a test had
        /// just put back: it opened the book, which rightly took the note away before the test looked for it (Q82).
        private static let heldLoads = DispatchQueue(label: "PhoneReaderCloudPhaseTests.heldLoads", attributes: .initiallyInactive)

        let book: Book
        let center = NotificationCenter()
        let storage = FakeBookCloudStorage()
        let states = BookCloudStates()

        /// Set the note and text directly in each test, without opening a book.
        fileprivate func makeReader() -> ReaderViewModel {
            let reader = ReaderViewModel(
                book: book, libraryViewModel: LibraryViewModel(initializeServices: false),
                settingsViewModel: SettingsViewModel(initializeServices: false), notificationCenter: center,
                cloud: ReaderCloudServices(storage: storage, states: states), loadQueue: Self.heldLoads
            )
            reader.silenceSpeechForTesting()
            return reader
        }
    }

    /// An edit of a partial scan rules out an automatic re-read as soon as
    /// the library takes it, even before the next launch settles its stamp.
    @MainActor
    func testAnEditedScanOffersRedoAsSoonAsTheEditIsTaken() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        var book = Book(title: "Notes", format: .pdf, filePath: file.path, md5Hash: "notes")
        book.pageReaderVersion = PageReaderVersions.stamp(
            for: .pdf, pageRunFailed: true, previous: nil, stop: TextRecognitionStop(freeBytes: nil), leavesPagesUnread: true
        )
        let reader = ReaderFixture(book: book).makeReader()
        defer { reader.close() }
        reader.missingFiles = MissingBookFiles.pageNote(for: book)
        XCTAssertEqual(reader.missingFiles, .pageTexts)

        book.editedText = EditedText(cacheDigest: "changed", takenAt: started)
        reader.applyLibraryUpdate(LibraryBookUpdate(book: book, revision: 1))

        XCTAssertEqual(MissingBookFiles.pageNote(for: book), .pagesNeedRedo)
        XCTAssertEqual(reader.missingFiles, .pagesNeedRedo)
        XCTAssertTrue(try XCTUnwrap(reader.savedTextNote).hasSuffix(BookTextEditWording.redoExtraction))
    }

    /// The reader stays open as the next launch's reading again misses one
    /// page. The other pages prove that recognition is running (FU112).
    @MainActor
    func testASecondFailureKeepsTheNoteWithoutPromisingAnotherLaunch() {
        var stop = TextRecognitionStop(freeBytes: nil)
        stop.worksAgain = true
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        var book = Book(title: "Timetable", format: .pdf, filePath: file.path, md5Hash: "ferry")
        book.pageReaderVersion = PageReaderVersions.stamp(
            for: .pdf, pageRunFailed: true, previous: nil, stop: stop, leavesPagesUnread: true
        )
        let reader = ReaderFixture(book: book).makeReader()
        defer { reader.close() }
        reader.missingFiles = .pageTexts
        XCTAssertTrue(PageReaderVersions.isDueForPages(book))
        XCTAssertEqual(MissingBookFiles.pageNote(for: book), .pageTexts)
        XCTAssertEqual(PageReaderVersions.refusalStamp(for: book), PageReaderVersions.stampLeavingText(of: book))
        XCTAssertTrue(PageReaderVersions.leavesPagesUnread(PageReaderVersions.refusalStamp(for: book)))
        // A retry can encounter a page error without a second recognition
        // outage, with or without keeping older words on another page.
        for keptEarlierWords in [false, true] {
            let retry = PageReaderVersions.stamp(
                for: .pdf, pageRunFailed: keptEarlierWords, previous: book.pageReaderVersion, leavesPagesUnread: true
            )
            XCTAssertEqual(retry, PageReaderVersions.stampLeavingText(of: book))
            XCTAssertEqual(PageReaderVersions.stamp(for: .pdf, pageRunFailed: false, previous: retry), PageReaderVersions.current(for: .pdf))
        }
        let before = PhoneReaderSnapshot(of: reader)
        let text = DocumentContent(title: book.title, author: book.author, chapters: [Chapter(title: "Monday", text: "At noon.")])
        reader.book.pageReaderVersion = PageReaderVersions.stamp(
            for: .pdf, pageRunFailed: true, previous: book.pageReaderVersion, stop: stop, leavesPagesUnread: true
        )
        reader.handleLibraryEvent(.textReplaced(bookID: book.id, content: text, movedPlaces: nil))

        XCTAssertFalse(PageReaderVersions.isDueForPages(reader.book))
        XCTAssertTrue(PageReaderVersions.leavesPagesUnread(reader.book.pageReaderVersion))
        XCTAssertNotEqual(PhoneReaderSnapshot(of: reader), before)
        XCTAssertEqual(
            reader.savedTextNote,
            "Some pages of this book haven't been read yet, because text recognition stopped working. "
                + "Choose Redo Text Extraction to read the book's file again."
        )
        reader.book.pageReaderVersion = PageReaderVersions.current(for: .pdf)
        reader.handleLibraryEvent(.textReplaced(bookID: book.id, content: text, movedPlaces: nil))
        XCTAssertNil(reader.savedTextNote)
    }

    /// Finder or Files restored the original while the reader held the saved
    /// text. No cloud state will change when sync is off (FU90).
    @MainActor
    func testReturningToTheReaderNoticesAFilePutBackByHand() async throws {
        try await checkReturn(of: .file)
    }

    /// With no Library window to refresh the cloud state, restoring the
    /// original after an offline download must work the same way.
    @MainActor
    func testReturningAfterAFailedDownloadNoticesTheFileToo() async throws {
        try await checkReturn(of: .undownloadedFile)
    }

    /// The file name can reappear before the words do. A dangling link,
    /// an empty target and a folder in a text file's place are not a restore.
    @MainActor
    func testARestoredNameAloneDoesNotClearTheWarning() async throws {
        let root = try makeSandboxDirectory("RestoredFile")
        let link = root.appendingPathComponent("Années.txt")
        let target = root.appendingPathComponent("Original.txt")
        let book = Book(title: "Années", format: .txt, filePath: link.path, md5Hash: "years")
        let reader = ReaderFixture(book: book).makeReader()
        defer { reader.close() }
        reader.missingFiles = .file
        let files = FileManager.default
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        await reader.lookForRestoredFile()
        XCTAssertEqual(reader.missingFiles, .file)
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        await reader.lookForRestoredFile()
        XCTAssertEqual(reader.missingFiles, .file)
        try files.removeItem(at: target)
        try Data().write(to: target)
        await reader.lookForRestoredFile()
        XCTAssertEqual(reader.missingFiles, .file)

        try Data("Les années passent.".utf8).write(to: target)
        await reader.lookForRestoredFile()
        XCTAssertNil(reader.missingFiles)
    }

    /// Only the note changes on activation. The reader keeps its place.
    @MainActor
    private func checkReturn(of note: MissingBookFiles) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let book = Book(title: "Timetable", format: .txt, filePath: file.path, md5Hash: "ferry")
        let fixture = ReaderFixture(book: book)
        let states = fixture.states
        if note == .undownloadedFile { states.record(.downloadFailed("Offline"), for: book.id) }
        let reader = fixture.makeReader()
        defer { reader.close() }
        reader.currentCharacterOffset = 4
        reader.missingFiles = note
        await reader.lookForRestoredFile()
        XCTAssertEqual(reader.missingFiles, note)

        try Data("The ferry leaves at noon.".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        if note == .undownloadedFile {
            let progress = BookDownloadProgress(completedFiles: 1, totalFiles: 2, completedBytes: 40, totalBytes: 100)
            states.record(.downloading(progress), for: book.id)
            await reader.lookForRestoredFile()
            XCTAssertEqual(
                reader.missingFiles, note,
                "A download can leave a partial file here. Its state: \(String(describing: states.state(of: book.id)))"
            )
            states.record(.downloadFailed("Offline"), for: book.id)
        }
        let changed = expectation(description: "The file was found")
        let watch = reader.$missingFiles.dropFirst().prefix(1).sink { _ in changed.fulfill() }
        defer { watch.cancel() }
        fixture.center.post(name: PlatformApplication.didBecomeActiveNotification, object: nil)
        await fulfillment(of: [changed], timeout: 5)
        XCTAssertNil(reader.savedTextNote)
        XCTAssertEqual(reader.currentCharacterOffset, 4)
        XCTAssertTrue(fixture.storage.downloadsStarted.isEmpty)
    }

    private func content(_ phase: ReaderCloudPhase, provider: CloudProvider? = .iCloudDrive) -> PhoneReaderCloudPhaseContent {
        PhoneReaderCloudPhaseContent.of(phase: phase, title: "Dune", provider: provider, isPhone: true)
    }

    /// A download: its heading, where it comes from, the bar's label, and Cancel with its hint; the bar's value is the Mac's
    /// words (the percent, and the time waited, spoken in full).
    func testDownloading() {
        let progress = BookDownloadProgress(completedFiles: 2, totalFiles: 5, completedBytes: 40, totalBytes: 100)
        let download = ReaderDownload(provider: .iCloudDrive, chapterNumber: nil, startedAt: started, progress: progress)
        XCTAssertEqual(
            content(.downloading(download)).body,
            .download(
                heading: "Downloading Dune",
                source: "From iCloud Drive",
                progressLabel: "Download progress",
                cancel: .init(title: "Cancel", hint: ReaderViewWording.cancelDownloadHint)
            )
        )
        let value = ReaderCloudWording.progressValue(of: download, elapsed: 65, spoken: true)
        XCTAssertTrue(value.contains("40 percent"), value)
        // A chapter's download says which chapter.
        let chapter = ReaderDownload(provider: .iCloudDrive, chapterNumber: 6, startedAt: started, progress: nil)
        guard case .download(_, let source, _, _) = content(.downloading(chapter)).body else { return XCTFail("not a download") }
        XCTAssertEqual(source, "Chapter 6, from iCloud Drive")
    }

    /// A cancelled opening says the book isn't downloaded, and offers Download.
    func testNotDownloaded() {
        XCTAssertEqual(
            content(.notDownloaded).body,
            .message(
                text: ReaderCloudWording.notDownloaded(title: "Dune"),
                action: .init(title: ReaderViewWording.downloadTitle, hint: ReaderViewWording.downloadHint)
            )
        )
    }

    /// A failure says why, naming this iPhone where it names a device, and offers Try Again.
    func testFailed() {
        let phase = ReaderCloudPhase.failed(.partNotOnThisMac)
        guard case .message(let text, let action) = content(phase).body else { return XCTFail("not a message") }
        XCTAssertEqual(text, ReaderCloudWording.message(for: .partNotOnThisMac, title: "Dune", provider: .iCloudDrive))
        XCTAssertEqual(action, .init(title: ReaderViewWording.tryAgainTitle, hint: ReaderViewWording.tryAgainHint))
        guard case .message(let offline, _) = content(.failed(.download(.offline))).body else { return XCTFail("not a message") }
        XCTAssertEqual(offline, ReaderCloudWording.message(for: .download(.offline), title: "Dune", provider: .iCloudDrive))
    }

    /// A book whose files haven't arrived says so on this iPhone, and offers Try Again with the look-again hint.
    func testWaitingForSync() {
        XCTAssertEqual(
            content(.waitingForSync).body,
            .message(
                text: "Dune hasn't arrived on this iPhone yet. iCloud Drive may still be syncing it.",
                action: .init(title: ReaderViewWording.tryAgainTitle, hint: ReaderViewWording.lookAgainHint)
            )
        )
    }
}
