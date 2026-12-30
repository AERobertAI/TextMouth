#if os(macOS)
import Combine
import PDFKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Adding a password-protected book (FR41): it comes in locked, with nothing
/// of its text read or written. A later opening writes at most the optional
/// sealed reading. The PDF is locked by PDFKit in this test's own
/// folder, the library is the hosted test's sandbox, and the credential
/// store is in memory.
@MainActor
final class ProtectedImportTests: XCTestCase {

    /// The words in the fixture, which must reach no file of the package.
    private let words = "The sluice gate opens at dawn."
    /// The folder the source PDF is in.
    private var folder = FileManager.default.temporaryDirectory
    /// Puts the default store back.
    private var restoreStore: (() -> Void)?

    /// Puts an in-memory store in use and makes the source folder; each test begins with it.
    private func prepare() throws {
        restoreStore = CredentialStores.use(InMemoryCredentialStore())
        addTeardownBlock { @MainActor [weak self] in self?.restoreStore?() }
        folder = try makeSandboxDirectory("ProtectedImportTests")
    }

    /// A PDF holding `words`, locked with the user password "secret".
    private func lockedPDF() throws -> URL {
        // A heading, so what the reader makes of the book has one to leak:
        // in the file's own outline, which PDFKit keeps as it locks the
        // file (from macOS 27 on, it leaves out one set on the document,
        // TL33).
        let heading = PDFFixtures.outline([(title: "Zebra Heading", pageIndex: 0)])
        let open = try PDFFixtures.makePDF(for: self, outline: heading) { [words] context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        let url = folder.appendingPathComponent("Sluice Notes.pdf")
        let document = try XCTUnwrap(PDFDocument(url: open))
        XCTAssertTrue(document.write(to: url, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]))
        return url
    }

    /// A .docx holding `words`, its parts zipped with the password "secret"
    /// (ZipCrypto) by the `zip` tool macOS ships; the test is skipped without it.
    private func zipLockedDocx() throws -> URL {
        let tool = "/usr/bin/zip"
        guard FileManager.default.isExecutableFile(atPath: tool) else { throw XCTSkip("zip is not here") }
        let parts = folder.appendingPathComponent("Parts", isDirectory: true)
        for entry in minimalDocxEntries(text: words) {
            let part = parts.appendingPathComponent(entry.path)
            try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.data.write(to: part)
        }
        let url = folder.appendingPathComponent("Sluice Notes.docx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        // The folder's whole contents, so no name is read as a pattern ("[Content_Types].xml").
        process.arguments = ["-q", "-r", "-P", "secret", url.path, "."]
        process.currentDirectoryURL = parts
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw XCTSkip("zip could not make the fixture") }
        return url
    }

    /// The path of every file under `package`, relative to it, sorted. Both
    /// sides are resolved first: the enumerator reports /private/var where
    /// the package's URL says /var.
    private func files(in package: URL) throws -> [String] {
        let root = package.resolvingSymlinksInPath().path
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: package.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]))
        return enumerator.compactMap { item -> String? in
            guard let url = item as? URL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return String(url.resolvingSymlinksInPath().path.dropFirst(root.count))
        }.sorted()
    }

    /// No file of `package` holds the fixture's heading, in any case, and its record's index is empty, or gone as the
    /// library's look at the locked book leaves it.
    private func assertNoZebra(in package: URL) throws {
        for name in try files(in: package) {
            let data = try Data(contentsOf: URL(fileURLWithPath: package.resolvingSymlinksInPath().path + name))
            XCTAssertNil(String(decoding: data, as: UTF8.self).lowercased().range(of: "zebra"), "\(name) holds a heading")
        }
        XCTAssertEqual(try BookInfo.load(from: package).contentIndex?.chapters.count ?? 0, 0)
    }

    /// No file of `package` holds `words` in plain bytes.
    private func assertNoWords(in package: URL, _ message: String = "") throws {
        for name in try files(in: package) {
            let data = try Data(contentsOf: URL(fileURLWithPath: package.resolvingSymlinksInPath().path + name))
            XCTAssertNil(data.range(of: Data("sluice".utf8)), "\(name) holds the book's words. \(message)")
        }
    }

    // MARK: - Asking First

    /// A locked PDF chosen by itself is asked about before it is added; several files are looked at only once they are in.
    func testOnlyOneProtectedFileIsFoundBeforeAdding() throws {
        try prepare()
        let locked = try lockedPDF()
        let open = try PDFFixtures.makePDF(for: self) { [words] context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        XCTAssertEqual(LibraryViewModel.protectedFiles(in: [locked]).map(\.url), [locked])
        for urls in [[open], [open, locked], [folder.appendingPathComponent("missing.pdf")]] {
            XCTAssertEqual(LibraryViewModel.protectedFiles(in: urls), [], "\(urls.map(\.lastPathComponent))")
        }
    }

    /// Waits until `condition` holds of `library`'s published changes.
    private func wait(for library: LibraryViewModel, _ description: String, until condition: @escaping (LibraryViewModel) -> Bool) {
        if condition(library) { return }
        let reached = expectation(description: description)
        reached.assertForOverFulfill = false
        let watch = library.objectWillChange.sink { _ in
            DispatchQueue.main.async { if condition(library) { reached.fulfill() } }
        }
        wait(for: [reached], timeout: 30)
        watch.cancel()
    }

    /// The question is asked, a wrong password keeps it open and says so, the right one remembers
    /// the password under the book's checksum and carries the import on exactly once.
    func testTheQuestionAsksThenCarriesOn() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        var carriedOn = 0
        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { carriedOn += 1 })
        XCTAssertEqual(library.importPasswordRequest?.remaining.map(\.url), [locked])

        library.submitImportPassword(UnlockChoice(password: Secret("nope"), remember: true, removePassword: false))
        wait(for: library, "the refusal") { $0.importPasswordRequest?.state.failure != nil }
        XCTAssertEqual(library.importPasswordRequest?.state.failure, ProtectionWording.wrongPassword)
        XCTAssertEqual(carriedOn, 0)
        XCTAssertTrue(CredentialStores.current.rememberedPasswords().isEmpty)

        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }
        XCTAssertEqual(carriedOn, 1)
        let key = try FileImportService.importHash(of: locked)
        XCTAssertEqual(CredentialStores.current.password(forBook: key), Secret("secret"))
        XCTAssertFalse(UnlockedSources.isUnlocked(locked), "checking the password holds nothing open")
    }

    /// A book that no password opens says why, in the words its reader has: after "Wrong password. Try again." the listener
    /// typed the right one again and again.
    func testABookThatNoPasswordOpensSaysWhy() throws {
        try prepare()
        let locked = try zipLockedDocx()
        // Marks the first entry, in the archive's directory, as strongly encrypted, which TextMouth doesn't open.
        var bytes = try Data(contentsOf: locked)
        let header = try XCTUnwrap(bytes.range(of: Data([0x50, 0x4B, 0x01, 0x02]))).lowerBound
        bytes[header + 8] |= 0x40
        try bytes.write(to: locked)
        let library = LibraryViewModel(initializeServices: false)
        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) {})

        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: library, "the refusal") { $0.importPasswordRequest?.state.failure != nil }
        XCTAssertEqual(library.importPasswordRequest?.state.failure, ProtectionWording.unsupported)
    }

    /// Import Locked carries on with nothing remembered; Cancel adds nothing; a list with no protected book asks nothing.
    func testImportLockedAndCancel() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        var carriedOn = 0
        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { carriedOn += 1 })
        library.importProtectedBooksLocked()
        XCTAssertNil(library.importPasswordRequest)
        XCTAssertEqual(carriedOn, 1)
        XCTAssertTrue(CredentialStores.current.rememberedPasswords().isEmpty)

        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { carriedOn += 1 })
        library.cancelProtectedImport()
        XCTAssertNil(library.importPasswordRequest)
        XCTAssertEqual(carriedOn, 1, "Cancel adds nothing")

        XCTAssertFalse(library.askForPasswordsBeforeImporting([folder.appendingPathComponent("missing.pdf")]) { carriedOn += 1 })
    }

    /// The question names the only protected book, by the title the library lists it under while it is locked, and
    /// says how many and which when several came in (FU10).
    func testTheQuestionNamesTheProtectedBooks() {
        let files = ["Sluice Notes", "Weir No. 2"].map {
            ImportPasswordRequest.File(url: URL(fileURLWithPath: "/Users/reader/\($0).pdf"), format: .pdf, title: $0)
        }
        for (file, heading) in zip(files, ["Add “Sluice Notes”", "Add “Weir No. 2”"]) {
            let one = ImportPasswordRequest(remaining: [file], proceed: {})
            XCTAssertEqual(one.heading, heading)
            XCTAssertEqual(one.explanation, "This book is protected by a password.")
        }

        var several = ImportPasswordRequest(remaining: files, moment: .afterAdding, proceed: {})
        XCTAssertEqual(several.heading, "Unlock 2 protected books")
        XCTAssertEqual(several.explanation, "Added locked: Sluice Notes and Weir No. 2.")
        several.remaining = Array(files.suffix(1))
        XCTAssertEqual(several.heading, "Unlock “Weir No. 2”")
    }

    /// VoiceOver hears each step of the Mac's question as it happens, at once: the question, that a password was wrong,
    /// and, before the import goes on, that the right one opened the book. Words that wait for their turn, as the
    /// iPhone's "Unlocked." does (FR107), are never said here, where the listener is away.
    func testTheMacSaysEachStepOfTheQuestionAtOnce() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        library.listenerPlace = { .away }
        var heard: [VoiceOverAnnouncement] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement) }
        defer { VoiceOverAnnouncer.poster = previous }
        var heardAsTheImportWentOn: [VoiceOverAnnouncement]?

        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { heardAsTheImportWentOn = heard })
        library.submitImportPassword(UnlockChoice(password: Secret("nope"), remember: false, removePassword: false))
        wait(for: library, "the refusal") { $0.importPasswordRequest?.state.failure != nil }
        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }

        let words = ["Add “Sluice Notes”", ProtectionWording.wrongPassword, ProtectionWording.unlocked]
        XCTAssertEqual(heardAsTheImportWentOn, words.map { VoiceOverAnnouncement(message: $0, priority: .high) })
    }

    /// The Mac asks about one selection at a time, as the iPhone does (FR107): one added while another question is up, a
    /// selection's or an archive's, waits for a question of its own (Q30), and only its own answer carries it on. The
    /// overlay's Cancel takes back those that wait, but leaves the question alone, whose sheet has a Cancel of its own.
    func testTheMacAsksAboutOneSelectionAtATime() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        var carriedOn: [Int] = []
        library.askCollectionPassword(id: UUID(), name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        for selection in 1...3 {
            XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { carriedOn.append(selection) }, "\(selection) came in unasked")
        }
        XCTAssertNil(library.importPasswordRequest, "the books' question took the sheet from the archive's")

        library.cancelImportSheet()
        XCTAssertNil(library.collectionQuestion)
        let first = try XCTUnwrap(library.importPasswordRequest?.id, "the first selection was never asked about")
        library.importProtectedBooksLocked()
        XCTAssertEqual(carriedOn, [1])
        let second = try XCTUnwrap(library.importPasswordRequest?.id, "the second selection was never asked about")
        XCTAssertNotEqual(first, second)

        library.cancelImports()
        XCTAssertEqual(library.importPasswordRequest?.id, second, "the overlay's Cancel took the question away")
        library.cancelImportSheet()
        XCTAssertNil(library.importPasswordRequest, "a selection still waited after the overlay's Cancel")
        XCTAssertEqual(carriedOn, [1])
    }

    /// As one question gives way to another in the Mac's sheet, VoiceOver hears in one announcement how the last ended
    /// and what the next asks (Q30), since the second of two would cut off the first. Nothing is said of a question
    /// that joins those waiting, nor of one that was answered before its words came.
    func testTheMacSaysWhichQuestionFollows() throws {
        try prepare()
        let notes = try lockedPDF()
        let log = folder.appendingPathComponent("Weir Log.pdf")
        try FileManager.default.copyItem(at: notes, to: log)
        let library = LibraryViewModel(initializeServices: false)
        var heard: [VoiceOverAnnouncement] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement) }
        defer { VoiceOverAnnouncer.poster = previous }
        let archive = UUID()
        let rightPassword = { UnlockChoice(password: Secret("secret"), remember: false, removePassword: false) }

        for selection in [[notes], [log], [log], [notes]] {
            XCTAssertTrue(library.askForPasswordsBeforeImporting(selection) {})
        }
        library.askCollectionPassword(id: archive, name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        XCTAssertEqual(heard.map(\.message), ["Add “Sluice Notes”"], "a question that waits was told of")

        // An archive's question goes before the selections that wait.
        library.submitImportPassword(rightPassword())
        XCTAssertTrue(eventually(within: 30) { heard.count == 2 }, "nothing was heard of the archive's question")
        library.endCollectionQuestion(id: archive, unlocked: true)
        XCTAssertTrue(eventually(within: 10) { heard.count == 3 }, "nothing was heard of the second selection's question")
        library.importProtectedBooksLocked()
        XCTAssertEqual(library.importPasswordRequest?.heading, "Add “Weir Log”")
        library.cancelImportSheet()
        XCTAssertTrue(eventually(within: 10) { heard.count == 4 }, "nothing was heard of the last selection's question")
        // With nothing waiting, its end is told at once.
        library.submitImportPassword(rightPassword())
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }

        let words = [
            "Add “Sluice Notes”", "Unlocked. Unlock “Locked.zip”", "Unlocked. Add “Weir Log”", "Add “Sluice Notes”", "Unlocked.",
        ]
        XCTAssertEqual(heard, words.map { VoiceOverAnnouncement(message: $0, priority: .high) })
    }

    /// The reader an import opens waits while a password is asked for, a selection's or an archive's, since its window would
    /// cover the Library window, where the question is (Q30). Once no question is left, Cancel being an answer too, the
    /// readers open in order.
    func testNoReaderCoversAQuestionThatFollows() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        let books = ["Sluice Notes", "Weir Log"].map {
            Book(title: $0, format: .pdf, filePath: "/Users/reader/\($0).pdf", md5Hash: $0)
        }
        library.library = Library(books: books)
        let opened = OpenedBooks(recordingFor: library)
        let archive = UUID()
        /// Checks that no reader opens once the question that ended has closed.
        @MainActor func expectNoReader(over question: String) {
            waitForWordsAfterAnswers(in: library)
            XCTAssertEqual(opened.ids, [], "a reader opened over \(question)")
        }

        for book in books + books.prefix(1) {
            XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) {
                library.openAfterImport(book.id, request: ImportRequest(opensAfterImport: true))
            })
        }
        library.askCollectionPassword(id: archive, name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        library.importProtectedBooksLocked()
        expectNoReader(over: "the archive's question")
        library.endCollectionQuestion(id: archive, unlocked: true)
        expectNoReader(over: "the second selection's question")
        library.importProtectedBooksLocked()
        expectNoReader(over: "the last selection's question")
        library.cancelImportSheet()
        waitForWordsAfterAnswers(in: library)
        XCTAssertEqual(opened.ids, books.map(\.id))
    }

    /// Cancel Import takes back a question still to be asked about books that came in locked, and their readers with it:
    /// they opened out of nowhere as the next question ended. The question being asked keeps its book's reader (FU10).
    func testCancelImportTakesBackTheReadersOfItsQuestions() throws {
        try prepare()
        let library = LibraryViewModel(initializeServices: false)
        let books = ["Sluice Notes", "Weir Log"].map {
            Book(title: $0, format: .pdf, filePath: "/Users/reader/\($0).pdf", md5Hash: $0)
        }
        library.library = Library(books: books)
        let opened = OpenedBooks(recordingFor: library)
        for book in books {
            library.lockedArrivals = [book.id]
            library.askAboutLockedArrivals()
            library.openReader(afterImportOf: book.id)
        }
        XCTAssertEqual(library.importPasswordRequest?.remaining.map(\.bookID), [books[0].id])

        library.cancelImports()
        library.cancelImportSheet()
        waitForWordsAfterAnswers(in: library)
        XCTAssertNil(library.importPasswordRequest, "a question was asked after Cancel Import")
        XCTAssertEqual(opened.ids, [books[0].id])
        XCTAssertEqual(library.waitingReaders, [])
    }

    /// A Library window shows one sheet at a time: a protected book's password, a question about an import, or New from Text. The
    /// one that is up stays until it is closed, whatever else asks for the window, so that no key meant for a password or a text
    /// answers a question nobody heard. The others come up afterwards, so none is lost (Q30). On GitHub only, since the sheets
    /// open on screen.
    func testTheQuestionsOfOneWindowFollowEachOther() throws {
        try TestMachine.skipUnlessGitHubRunner("Its sheets open on screen")
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        // The window looks for the texts of a crash only once, and finds none here.
        library.textDrafts.scan(in: library, store: TextDraftStore(folder: try makeSandboxDirectory("SheetTexts")))
        let texts = NewFromTextHub()
        let router = LibraryWindowRouter()
        let books = ImportDecision.ZipBatch(archiveURL: folder.appendingPathComponent("Locks.zip"), books: [], folderPath: "")

        let view = QuestionSheets(library: library, texts: texts, router: router)
        try withHostedView(view, until: { $0.window != nil }) { hostingView in
            let window = try XCTUnwrap(hostingView.window)
            window.orderFrontRegardless()
            router.register(window) { _ in }
            /// What the sheet that is up asks for, by its text fields, of which New from Text has two.
            @MainActor func askedFor() -> String {
                let fields = (window.attachedSheet?.contentView).map(editableTextFields) ?? []
                guard fields.count < 2 else { return "a text" }
                guard let field = fields.first else { return "nothing" }
                return field.placeholderString == ImportDecisionChoiceWording.folderNameLabel ? "a folder" : "a password"
            }
            /// Checks that the sheet for `wanted` comes up, and stays up for a second after `others` have asked for the window.
            @MainActor func expect(_ wanted: String, before others: () -> Void = {}) {
                XCTAssertTrue(waitUntil(timeout: 10) { askedFor() == wanted }, "\(wanted) was to be asked for, not \(askedFor())")
                let sheet = window.attachedSheet
                others()
                XCTAssertFalse(waitUntil(timeout: 1) { window.attachedSheet !== sheet }, "\(askedFor()) took the window from \(wanted)")
            }
            @MainActor func askForAPassword() {
                XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) {})
            }
            /// Chooses New from Text, whose screen is asked for a turn later.
            @MainActor func openNewFromText() {
                texts.request(folderPath: "", addsToReadingList: false)
                texts.showRequested(in: library)
                XCTAssertTrue(waitUntil { texts.model != nil }, "New from Text never asked for the window")
            }

            askForAPassword()
            expect("a password") {
                library.ask(ImportDecision(kind: .zipFolder(books), request: ImportRequest()))
                openNewFromText()
            }
            library.cancelImportSheet()
            expect("a text", before: askForAPassword)
            texts.cancel()
            expect("a password")
            library.cancelImportSheet()
            expect("a folder") {
                openNewFromText()
                askForAPassword()
            }
            library.answerCurrentImportDecision(.cancel)
            expect("a text")
            texts.cancel()
            expect("a password")
            library.cancelImportSheet()
            XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "the sheet for \(askedFor()) stayed up")
        }
    }

    /// A library into which two protected books, Sluice Notes and Weir Log, have just come together, with the question
    /// about both up. The password of each is "secret".
    private func libraryAskingAboutTwoBooks() throws -> LibraryViewModel {
        try prepare()
        let sandbox = try LibraryIndexSandbox.capture()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        addTeardownBlock { @MainActor in sandbox.restore() }
        library.observeImportActivity()
        let notes = try lockedPDF()
        let log = folder.appendingPathComponent("Weir Log.pdf")
        // Another file of the same words: a duplicate would be asked about instead.
        var bytes = try Data(contentsOf: notes)
        bytes.append(UInt8(ascii: "\n"))
        try bytes.write(to: log)

        library.importFiles(urls: [notes, log], applyingAfterImportingBehavior: false)
        XCTAssertNil(library.importPasswordRequest, "asked before they were in")
        XCTAssertTrue(eventually(within: 60) { library.importPasswordRequest != nil })
        // Listed now, since a test may take one out of the library.
        let packages = library.library.books.map(\.tmbDirectory)
        addTeardownBlock { packages.forEach { try? FileManager.default.removeItem(at: $0) } }
        _ = try XCTUnwrap(packages.count == 2 ? packages : nil, "\(packages.count) books came in")
        return library
    }

    /// Has VoiceOver's announcements kept in the returned log until the test ends.
    private func announcementsHeard() -> CallLog<String> {
        let heard = CallLog<String>()
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.record(announcement.message) }
        addTeardownBlock { @MainActor in VoiceOverAnnouncer.poster = previous }
        return heard
    }

    /// Several protected books chosen together come in locked and are asked about once, after the import, whose
    /// question opens them all with one password; Import Locked, its Escape, leaves them as they are (FU10).
    func testSeveralProtectedBooksAreAskedAboutOnceTheyAreIn() throws {
        let library = try libraryAskingAboutTwoBooks()
        let heard = announcementsHeard()
        XCTAssertEqual(library.importPasswordRequest?.heading, "Unlock 2 protected books")
        XCTAssertEqual(library.importPasswordRequest?.moment, .afterAdding)

        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }
        // Among the words of the question's coming up and of the import, which have a moment of their own.
        let steps = [ProtectionWording.unlocking, "Unlocked 2 books."]
        XCTAssertEqual(heard.calls.filter(steps.contains), steps)
        for book in library.library.books {
            XCTAssertEqual(CredentialStores.current.password(forBook: book.md5Hash), Secret("secret"), book.title)
        }
    }

    /// The question after an import comes up unasked. It cut into the book read in another window, and in the Library
    /// VoiceOver cut it off as it landed in the field. Now it waits there in silence, and here it is said after the landing.
    func testTheQuestionAfterAnImportIsSaidInTheLibraryAlone() throws {
        try prepare()
        let heard = announcementsHeard()
        // Kept until both had their moment, which comes in this order.
        let libraries = zip(["Sluice Notes", "Weir Log"], [ListenerPlace.elsewhere, .library]).map { title, place in
            let library = LibraryViewModel(initializeServices: false)
            let book = Book(title: title, format: .pdf, filePath: "/Users/reader/\(title).pdf", md5Hash: title)
            library.library = Library(books: [book])
            library.listenerPlace = { place }
            library.lockedArrivals = [book.id]
            library.askAboutLockedArrivals()
            return library
        }
        // An optimized build lets go of an object after its last use, and the announcement is the libraries' own.
        withExtendedLifetime(libraries) {
            XCTAssertEqual(libraries.compactMap(\.importPasswordRequest?.heading), ["Unlock “Sluice Notes”", "Unlock “Weir Log”"])
            XCTAssertEqual(heard.calls, [], "said as the sheet comes up")
            XCTAssertTrue(eventually(within: 10) { !heard.calls.isEmpty })
            XCTAssertEqual(heard.calls, ["Unlock “Weir Log”"])
        }
    }

    /// The question counts the books its passwords opened: one deleted while it is up was told of as unlocked too (FU10).
    func testADeletedBookIsNotCountedAsUnlocked() throws {
        let library = try libraryAskingAboutTwoBooks()
        let heard = announcementsHeard()
        library.library.removeBook(id: library.library.books[0].id)
        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }
        XCTAssertEqual(heard.calls.last, ProtectionWording.unlocked)
    }

    /// A book whose password another window or device took off leaves the question, which would ask for it forever, and
    /// so does a deleted one. With neither opened by a password, the question ends without a word of unlocking (FU10).
    func testABookWithNothingLeftToAskLeavesTheQuestion() throws {
        let library = try libraryAskingAboutTwoBooks()
        let heard = announcementsHeard()
        let books = library.library.books
        let plain = try PDFFixtures.makePDF(for: self) { [words] context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        try Data(contentsOf: plain).write(to: books[0].bookFileURL)

        library.submitImportPassword(UnlockChoice(password: Secret("nope"), remember: false, removePassword: false))
        wait(for: library, "the refusal") { $0.importPasswordRequest?.state.failure != nil }
        XCTAssertEqual(library.importPasswordRequest?.remaining.map(\.bookID), [books[1].id])
        XCTAssertTrue(heard.calls.contains(ProtectionWording.wrongPassword), "\(heard.calls)")

        library.library.removeBook(id: books[1].id)
        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: library, "the end") { $0.importPasswordRequest == nil }
        XCTAssertFalse(heard.calls.contains(ProtectionWording.unlocked), "\(heard.calls)")
    }

    /// A password typed as a book is added, with Remember off, opens the book the first time and is nowhere afterwards. It
    /// had to be typed again at once, though VoiceOver had said "Unlocked." (FU10).
    func testAPasswordNotRememberedOpensTheAddedBookOnce() throws {
        try prepare()
        let locked = try lockedPDF()
        let library = LibraryViewModel(initializeServices: false)
        let book = Book(title: "Sluice Notes", format: .pdf, filePath: locked.path, md5Hash: try FileImportService.importHash(of: locked))
        XCTAssertTrue(library.askForPasswordsBeforeImporting([locked]) { library.library = Library(books: [book]) })
        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }
        XCTAssertTrue(CredentialStores.current.rememberedPasswords().isEmpty, "it was remembered")

        XCTAssertTrue(ReaderViewModel.openWithRememberedPassword(book), "it had to be typed again")
        UnlockedSources.release(locked)
        XCTAssertFalse(ReaderViewModel.openWithRememberedPassword(book), "it opened the book a second time")
    }

    /// No password stays for a book that was deleted while it was tried: its deletion forgot one that was only saved
    /// afterwards (FU10).
    func testABookDeletedDuringTheCheckKeepsNoPassword() throws {
        let library = try libraryAskingAboutTwoBooks()
        let books = library.library.books
        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        // What the check finds waits for this turn of the main thread to end.
        library.removeDeletedBook(books[0])
        wait(for: library, "the answer") { $0.importPasswordRequest == nil }
        CredentialStores.waitForWrites()
        XCTAssertNil(CredentialStores.current.password(forBook: books[0].md5Hash))
        XCTAssertEqual(CredentialStores.current.password(forBook: books[1].md5Hash), Secret("secret"))
    }

    /// Escape while the Keychain takes its time leaves no password behind for a book that is then never added.
    func testEscapeWhileThePasswordIsSavedLeavesNone() throws {
        try prepare()
        let store = SlowCredentialStore()
        store.isAsked.assertForOverFulfill = false
        let restore = CredentialStores.use(store)
        addTeardownBlock { @MainActor in restore() }
        let library = LibraryViewModel(initializeServices: false)
        XCTAssertTrue(library.askForPasswordsBeforeImporting([try lockedPDF()]) { XCTFail("added after Escape") })

        library.submitImportPassword(UnlockChoice(password: Secret("secret"), remember: true, removePassword: false))
        wait(for: [store.isAsked], timeout: 30)
        library.cancelImportSheet()
        store.maySave.signal()
        CredentialStores.waitForWrites()
        XCTAssertEqual(store.rememberedPasswords(), [Secret("secret")], "nothing was being saved")
        XCTAssertTrue(eventually(within: 10) { store.rememberedPasswords().isEmpty }, "the password stayed")
    }

    /// Deleting the last book of a file forgets its password, an audiobook's too: one made of a large protected archive is
    /// known by the archive's checksum, which its password is kept under (FR66).
    func testDeletingTheLastBookOfAFileForgetsItsPassword() throws {
        try prepare()
        let library = LibraryViewModel(initializeServices: false)
        let copies = ["Weir Log", "Weir Log, Copy"].map {
            Book(title: $0, format: .audio, filePath: "/Users/reader/\($0)", md5Hash: "archive")
        }
        library.library = Library(books: copies)
        CredentialStores.current.remember(Secret("secret"), forBook: "archive")

        library.removeDeletedBook(copies[0])
        CredentialStores.waitForWrites()
        XCTAssertEqual(CredentialStores.current.password(forBook: "archive"), Secret("secret"), "the other copy needs it")
        library.removeDeletedBook(copies[1])
        CredentialStores.waitForWrites()
        XCTAssertNil(CredentialStores.current.password(forBook: "archive"))
    }

    // MARK: - Adding

    /// A password given before import still finds the published book by
    /// its checksum. A reader holds its plain text only while the book is open.
    func testWordAndOpenDocumentKeepThePasswordWithTheFileAndTheTextInMemory() throws {
        try prepare()
        let store = CredentialStores.current
        for (name, password, words) in [
            ("poi-rc4.doc", "tika", "encrypted Word 2007"),
            ("libreoffice-aes-sha256.odt", "password", "secret"),
            ("libreoffice-blowfish.ods", "test", "2")
        ] {
            let source = try copyOfFormatSample("protected/\(name)")
            let library = LibraryViewModel(initializeServices: false)
            var proceeds = false
            let asked = library.askForPasswordsBeforeImporting([source]) { proceeds = true }
            guard asked else { return XCTFail("No password question for \(name)") }
            library.submitImportPassword(UnlockChoice(password: Secret(password), remember: true, removePassword: false))
            wait(for: library, "answer for \(name)") { $0.importPasswordRequest == nil }
            XCTAssertTrue(proceeds, name)
            XCTAssertFalse(UnlockedSources.isUnlocked(source))

            let imported = try FileImportService.importFileWithReport(from: source)
            let book = imported.book
            let package = book.tmbDirectory
            addTeardownBlock { try? FileManager.default.removeItem(at: package) }
            XCTAssertTrue(imported.isLocked && book.isLockedForDisplay, name)
            let key = try FileImportService.importHash(of: source)
            XCTAssertEqual(book.md5Hash, key)
            let remembered = try XCTUnwrap(store.password(forBook: key))
            XCTAssertEqual(remembered, Secret(password))
            do {
                try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: remembered)
                defer { UnlockedSources.release(book.bookFileURL) }
                XCTAssertFalse(book.isLockedForDisplay, name)
                XCTAssertTrue(book.isPasswordProtected, name)
                let reading = try BookContentAnalysisService.load(book: book)
                XCTAssertTrue(reading.content.chapters.map(\.text).joined().contains(words), name)
            }
            XCTAssertTrue(book.isLockedForDisplay, name)
            XCTAssertFalse(try files(in: package).contains { $0.hasSuffix("content.md") })
            XCTAssertEqual(try BookInfo.load(from: package).contentIndex?.chapters.count, 0)
            XCTAssertEqual(try Data(contentsOf: book.bookFileURL), try Data(contentsOf: source))
        }
    }

    /// Locked import skips the reader. It must not accept a visible manifest
    /// when the ZIP's entry count hides the document it describes.
    func testLockedOpenDocumentImportRefusesAnUncountedPart() throws {
        try prepare()
        let sample = try formatSampleURL("protected/libreoffice-aes.ods")
        let archive = try XCTUnwrap(UnlockedSources.archiveOpenedForReading(at: sample))
        let parts = try ["mimetype", "META-INF/manifest.xml", "content.xml"].map { path in
            let member = try XCTUnwrap(archive.file(at: path))
            return TestZIPEntry(path, try ArchiveEntryReader.read(member, in: archive).data)
        }
        let zip = try makeTemporaryZip(prefix: "ShortCount", orderedEntries: parts)
        defer { try? FileManager.default.removeItem(at: zip) }
        let url = folder.appendingPathComponent("Short.ods")
        try FileManager.default.copyItem(at: zip, to: url)
        try setRecordedEntryCount(2, in: url)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .spreadsheet), .openDocument)
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: url))
    }

    /// A locked PDF comes in locked: its file's name is its title, no cache or index of text is written, and its package holds none of its words.
    func testAProtectedPDFIsAddedLockedWithNothingRead() throws {
        try prepare()
        let source = try lockedPDF()
        let imported = try FileImportService.importFileWithReport(from: source)
        let book = imported.book
        XCTAssertEqual(book.title, "Sluice Notes")
        // A row asks before isLocked has had a chance to inspect the published file.
        XCTAssertTrue(book.isLockedForDisplay, "The new row must say Locked on its first appearance")
        XCTAssertTrue(book.isLocked)
        let package = book.tmbDirectory
        let names = try files(in: package)
        XCTAssertFalse(names.contains { $0.hasSuffix("content.md") }, "\(names)")
        XCTAssertTrue(names.contains { $0.hasSuffix("bookInfo.json") }, "\(names)")
        try assertNoWords(in: package)
        // The record is the book's: an empty index, nothing read.
        let record = try BookInfo.load(from: package)
        XCTAssertEqual(record.contentIndex?.chapters.count, 0)
    }

    /// A locked book may keep only the sealed reading, never the plain
    /// text or the headings it supplies to the reader window.
    func testOpeningAnAddedBookWritesOnlySealedText() throws {
        try checkOpening(keepingText: true)
    }

    /// Opting out restores the memory-only opening of an older release.
    func testOpeningAnAddedBookWritesNothingIntoItsPackage() throws {
        try checkOpening(keepingText: false)
    }

    /// Exercise the same reader, saves and file scan for both choices.
    private func checkOpening(keepingText: Bool) throws {
        try prepare()
        let preferences = TextMouthRuntime.current.preferences
        let beforeChoice = preferences.object(forKey: SealedText.preference.key)
        defer { preferences.set(beforeChoice, forKey: SealedText.preference.key) }
        SealedText.preference.write(keepingText, to: preferences)
        let imported = try FileImportService.importFileWithReport(from: try lockedPDF())
        let book = imported.book
        let package = book.tmbDirectory
        // The library's look at the locked book retires the empty index of its import, whenever it comes to it.
        let index = "/" + TextMouthPaths.contentIndexFileName
        let before = try files(in: package).filter { $0 != index }
        let library = LibraryViewModel()
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        )
        addTeardownBlock { @MainActor in reader.close() }
        let asked = expectation(description: "asks")
        asked.assertForOverFulfill = false
        let watchAsk = reader.objectWillChange.sink { _ in
            DispatchQueue.main.async { if reader.unlockPrompt != nil { asked.fulfill() } }
        }
        wait(for: [asked], timeout: 30)
        watchAsk.cancel()

        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        let loaded = expectation(description: "loads")
        loaded.assertForOverFulfill = false
        let watchLoad = reader.objectWillChange.sink { _ in
            DispatchQueue.main.async { if reader.content != nil { loaded.fulfill() } }
        }
        wait(for: [loaded], timeout: 30)
        watchLoad.cancel()
        XCTAssertTrue(reader.content?.chapters.map(\.text).joined().contains("sluice gate") == true)
        // The fixture has a heading in memory, and the saves that follow a load are flushed:
        // (the load queues its save before it shows the book) none of it may reach the package, the record included (the review's serious finding).
        XCTAssertTrue(reader.content?.contentIndex.allHeadings.contains { $0.text.lowercased().contains("zebra") } == true)
        LibraryPersistenceService.flushPendingSave()
        try assertNoZebra(in: package)

        reader.close()
        let after = try files(in: package).filter { $0 != index }
        if keepingText {
            XCTAssertEqual(after, (before + ["/" + SealedText.name]).sorted(), "only a sealed reading")
        } else {
            XCTAssertEqual(after, before, "opening, reading, and closing wrote no file")
        }
        try assertNoWords(in: package, "after the book was open")
    }

    /// A book unlocked for now is protected whatever a look at its file finds meanwhile. Here
    /// its file is replaced by a plain one, as a sync can, while the plain form of the
    /// protected one is in memory: a load still writes no text cache. It took the book for
    /// plain and wrote content.md from what memory held, the protected words and all.
    func testAnUnlockedBookStaysProtectedWhenItsFileIsReplaced() throws {
        try prepare()
        let book = try FileImportService.importFileWithReport(from: try zipLockedDocx()).book
        XCTAssertEqual(ProtectionDetector.keptScheme(ofFileAt: book.bookFileURL), .zip)
        XCTAssertTrue(book.isLocked)
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .docx, password: Secret("secret"))
        defer { UnlockedSources.release(book.bookFileURL) }
        try minimalDocx(text: "Nothing here but gravel.").write(to: book.bookFileURL)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: book.bookFileURL, format: .docx), "a look finds the new file plain")
        XCTAssertTrue(book.isPasswordProtected, "unlocked for now, the book is protected")

        let loaded = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(loaded.content.chapters.map(\.text).joined().contains("sluice gate"), "read from memory")
        LibraryPersistenceService.flushPendingSave()
        try assertNoWords(in: book.tmbDirectory, "after a load while the book was unlocked")
        XCTAssertFalse(try files(in: book.tmbDirectory).contains { $0.hasSuffix("content.md") })
    }

    // MARK: - The Launch

    /// The launch deletes the plain copy a crash left in a protected book's package while its
    /// password was being removed. The sweep goes through the library's books, so it must wait
    /// for the index: it ran before the index was read, over a library of no books, and left
    /// every such copy in its package, where a cloud library uploads it.
    func testTheLaunchSweepsThePlainCopyARemovalLeft() async throws {
        try prepare()
        let fixture = try LibraryFixture(test: self, label: "PasswordLeftover")
        let book = try FileImportService.importFileWithReport(from: try lockedPDF()).book
        try LibraryFixture.write(Library(books: [book], folders: [BookFolder(name: LibraryFixture.folderName)]), to: fixture.root)
        let leftover = book.tmbDirectory.appendingPathComponent(ProtectionRemoval.temporaryPrefix + UUID().uuidString)
        try Data(words.utf8).write(to: leftover)
        // A cut during unpacking can precede even the exchange journal.
        let active = try ImportStaging.forProtection(of: book.tmbDirectory, reading: true)
        defer { active.discard() }
        let abandoned = [MachineLocalPaths.importStaging, book.tmbDirectory.deletingLastPathComponent()].map {
            $0.appendingPathComponent(ImportStaging.freshName(), isDirectory: true)
        }
        for stage in abandoned {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            try SavedFile.write(Data(words.utf8), to: stage.appendingPathComponent("Part"))
            addTeardownBlock { try? FileManager.default.removeItem(at: stage) }
        }

        let model = LibraryViewModel(dataDirectoryEnvironment: fixture.environment)
        XCTAssertTrue(model.hasStartedLibrary, "the library did not start")
        XCTAssertTrue(model.library.books.contains { $0.id == book.id }, "the index was not read")
        let swept = await eventually(timeout: 10) { !FileManager.default.fileExists(atPath: leftover.path) }
        XCTAssertTrue(swept, "the launch left the plain copy in the package")
        let cleaned = await eventually(timeout: 10) {
            abandoned.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }
        }
        XCTAssertTrue(cleaned, "A stopped reading or removal left its unwrapped copy behind")
        XCTAssertTrue(FileManager.default.fileExists(atPath: active.directory.path), "An active reading was swept")
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path), "the book's own file stays")
    }

    /// An unprotected PDF is added as it always was, with its text read and its cache written.
    func testAnOrdinaryPDFIsStillAddedWithItsText() throws {
        try prepare()
        let open = try PDFFixtures.makePDF(for: self) { [words] context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        let source = folder.appendingPathComponent("Ordinary.pdf")
        try FileManager.default.copyItem(at: open, to: source)
        let imported = try FileImportService.importFileWithReport(from: source)
        XCTAssertFalse(imported.book.isLocked)
        XCTAssertTrue(try files(in: imported.book.tmbDirectory).contains { $0.hasSuffix("content.md") })
    }
}

/// A credential store in memory whose Keychain takes its time: it saves a password once the test lets it.
private final class SlowCredentialStore: CredentialStore {
    /// Fulfilled as a password is to be saved.
    let isAsked = XCTestExpectation(description: "a password is to be saved")
    /// Signalled when it may be. It is after a while anyway, so that a failed test holds up no other.
    let maySave = DispatchSemaphore(value: 0)
    /// Where the passwords are.
    private let saved = InMemoryCredentialStore()

    func password(forBook key: String) -> Secret? { saved.password(forBook: key) }
    func rememberedPasswords() -> [Secret] { saved.rememberedPasswords() }
    func remember(_ secret: Secret, forBook key: String) -> Bool {
        isAsked.fulfill()
        _ = maySave.wait(timeout: .now() + 60)
        return saved.remember(secret, forBook: key)
    }
    func forget(forBook key: String) { saved.forget(forBook: key) }
}

/// A stand-in for the Library window, with the sheets that can ask for it at the same time.
private struct QuestionSheets: View {
    /// The library that asks.
    let library: LibraryViewModel
    /// The window's New from Text.
    let texts: NewFromTextHub
    /// Knows this window as the one Library window.
    let router: LibraryWindowRouter
    /// The window the view is in, once it is known.
    @State private var window: NSWindow?

    var body: some View {
        Text("Library")
            .frame(width: 400, height: 300)
            .background(WindowAccessor(onWindowFound: { window = $0 }))
            .modifier(LibraryWindowSheets(library: library, texts: texts, window: window, router: router))
    }
}
#endif
