import PDFKit
import UIKit
import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers
@testable import TextMouth

/// The request that opens the iPhone's Add to Library sheet (FU64): it is made
/// from the Library's location, and takes from it both where the books go and
/// whether they also join the reading list, by the rule both apps share
/// (`LibraryLocation.addsImportedBooksToReadingList`). Nothing here plays,
/// speaks, or reaches the network.
final class PhoneAddToLibraryRequestTests: XCTestCase {
    /// Made over the Reading List, the request asks for the reading list, and
    /// keeps the location's folder. The phone opens this view at the root.
    func testTheReadingListsRequestAsksForTheReadingList() {
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: .readingList, folderPath: ""))

        XCTAssertTrue(request.addsToReadingList)
        XCTAssertEqual(request.folderPath, "")

        // A root-only fixture would also pass if the request forgot the folder.
        let nested = PhoneAddToLibraryRequest(location: LibraryLocation(category: .readingList, folderPath: "Fiction/Plays"))
        XCTAssertTrue(nested.addsToReadingList)
        XCTAssertEqual(nested.folderPath, "Fiction/Plays")
    }

    /// Made over any other view, it does not, and its folder is the location's.
    func testEveryOtherViewsRequestDoesNotAskForTheReadingList() {
        for category in LibraryCategory.allCases where category != .readingList {
            let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: category, folderPath: "Fiction"))
            XCTAssertFalse(request.addsToReadingList, "\(category.rawValue) asked for the reading list")
            XCTAssertEqual(request.folderPath, "Fiction")
        }
    }

    /// Closed with nothing chosen, the sheet sends VoiceOver back to the button that opened it, once (FR109). After a
    /// choice, for a sheet that a keyboard shortcut opened, and while an alert waits to come up, nothing is asked.
    /// The copier is this test's own, over the app's library, whose queue of alerts is put back as it was.
    @MainActor
    func testOnlyAClosingWithoutAChoiceReturnsToTheButton() {
        let library = TextMouthAppDelegate.model.library
        let copier = PhoneImportCopier(model: TextMouthAppDelegate.model)
        let location = LibraryLocation(category: .folders, folderPath: "")
        var returns = 0
        /// Opens the sheet as the button does.
        func pressTheButton() { copier.showAddToLibrary(at: location) { returns += 1 } }

        pressTheButton()
        XCTAssertEqual(returns, 0, "asked as the sheet opened")
        copier.addToLibraryClosed()
        XCTAssertEqual(returns, 1, "the button was not asked for")

        copier.addToLibraryFolder = PhoneAddToLibraryRequest(location: location, shortcut: .openBook)
        copier.addToLibraryClosed()
        XCTAssertEqual(returns, 1, "a sheet that no button opened returned to one")

        pressTheButton()
        copier.choseInAddToLibrary()
        copier.addToLibraryClosed()
        XCTAssertEqual(returns, 1, "asked for the button after a choice")

        let alert = UUID()
        let isCovered = library.isScreenCovered
        library.isScreenCovered = { true }
        defer {
            library.requestPhoneAlert(alert, showing: false)
            library.isScreenCovered = isCovered
        }
        pressTheButton()
        library.requestPhoneAlert(alert, showing: true)
        copier.addToLibraryClosed()
        XCTAssertEqual(returns, 1, "asked for the button with an alert about to come up")
    }

    /// The app's own root shows the sheet and has VoiceOver return as it closes, which an interface test can't tell
    /// without VoiceOver.
    @MainActor
    func testTheRootReturnsToTheButtonAsTheSheetCloses() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first { $0.delegate is TextMouthSceneDelegate })
        let root = try XCTUnwrap((scene.delegate as? TextMouthSceneDelegate)?.window?.rootViewController)
        let copier = PhoneImportCopier.shared
        var returns = 0
        copier.showAddToLibrary(at: LibraryLocation(category: .folders, folderPath: "")) { returns += 1 }
        defer { copier.addToLibraryFolder = nil }
        // A sheet still coming up can't be closed yet.
        XCTAssertTrue(eventually(within: 30) { root.presentedViewController?.isBeingPresented == false }, "the sheet never opened")
        XCTAssertEqual(returns, 0, "asked before the sheet closed")
        copier.addToLibraryFolder = nil
        XCTAssertTrue(eventually(within: 30) { returns > 0 }, "the closing never reached the button")
        XCTAssertEqual(returns, 1)
    }

    /// What an action in Shortcuts gives (FR128) comes into Library Root and isn't opened, though no book plays: the one
    /// that the listener reads stays the one that Continue Listening goes on with.
    @MainActor
    func testAnActionsFilesComeInUnopened() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        defer {
            sandbox.restore()
            for book in library.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        let copier = PhoneImportCopier(model: try makeModel(over: library), inbox: nil)
        // After the model, whose session has the library open books on its own screen.
        let opened = OpenedBooks(recordingFor: library)
        let file = try makeSandboxDirectory("action").appendingPathComponent("Tools.txt")
        try Data("Use a number two screwdriver.".utf8).write(to: file)

        copier.addForAnAction([file])

        XCTAssertTrue(eventually(within: 30) { !library.library.books.isEmpty }, library.errorMessage ?? "Nothing was added")
        waitForQueuedImports(in: library)
        XCTAssertEqual(library.library.books.map(\.title), ["Tools"])
        XCTAssertEqual(library.library.books.map(\.folderPath), [""])
        XCTAssertTrue(library.readingList.bookIDs.isEmpty)
        XCTAssertEqual(opened.ids, [])
    }

    /// Remove says that a sent file is gone, and has VoiceOver leave the file's row in Settings, which goes with it (B325).
    /// After Keep the row stays, so a removal that comes later moves nothing. The copier is this test's own, over a folder
    /// that stands for the Inbox.
    @MainActor
    func testRemoveSaysThatTheFileIsGoneAndLeavesItsRow() throws {
        let inbox = try makeSandboxDirectory("Inbox")
        let files = try ["Broken Log.epub", "Torn Chart.epub"].map { name in
            let words = Data("This is no EPUB.".utf8)
            let file = PhoneSentFiles.Kept(url: inbox.appendingPathComponent(name), bytes: Int64(words.count))
            try words.write(to: file.url)
            return file
        }
        let (broken, torn) = (try XCTUnwrap(files.first), try XCTUnwrap(files.last))
        let copier = PhoneImportCopier(model: TextMouthAppDelegate.model, inbox: inbox)
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = schedule }
        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        /// What was said of the files since the test began.
        func said() -> [String] {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).map(\.message).filter { $0.hasPrefix("Deleted") }
        }
        var left: [String] = []

        copier.rowAsks(about: broken) { left.append(broken.id) }
        copier.removeSentFiles([broken.url])
        XCTAssertTrue(eventually(within: 10) { !said().isEmpty }, "Nothing was said of the file that is gone")
        XCTAssertEqual(said(), ["Deleted “Broken Log.epub” permanently."])
        XCTAssertEqual(copier.keptFiles.map(\.id), [torn.id])
        XCTAssertEqual(left, [broken.id], "VoiceOver was left on a row that is gone")

        copier.rowAsks(about: torn) { left.append(torn.id) }
        copier.keepSentFiles()
        copier.removeSentFiles([torn.url])
        XCTAssertTrue(eventually(within: 10) { copier.keptFiles.isEmpty }, "The second file is still listed")
        XCTAssertEqual(left, [broken.id], "VoiceOver was sent off a row after Keep")
    }

    /// Stand in for Files with a copy of a real text package outside the
    /// library. Remove the source package before the picker hands it back.
    @MainActor
    private func makePackage(in sources: URL) throws -> URL {
        let book = try FileImportService.importText(
            "Fitting a replacement hinge.", title: "Hinges", author: "", fileName: "Hinges.txt"
        ).book
        defer { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        let copy = sources.appendingPathComponent("Hinges.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        return copy
    }

    /// Wait for the serial import queue, including a package the library
    /// already has, for which no book, progress report or question is
    /// published.
    @MainActor
    private func deliver(_ copies: [URL], to model: LibraryViewModel, at category: LibraryCategory) {
        let request = PhoneAddToLibraryRequest(location: LibraryLocation(category: category, folderPath: ""))
        PhoneImportCopier.handOver(copies, protected: LibraryViewModel.protectedFiles(in: copies),
                                   to: .library(request), into: model, starting: {})
        waitForQueuedImports(in: model)
    }

    /// Make the plain fixture in memory. Only the password-protected
    /// PDF is written, in the test's own temporary folder.
    @MainActor
    private func protectedCopy(_ name: String, password: String) throws -> URL {
        let folder = try makeSandboxDirectory("protected")
        let url = folder.appendingPathComponent(name + ".pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 300))
        let bytes = renderer.pdfData { context in
            context.beginPage()
            NSString(string: "Private chapter \(name)").draw(at: CGPoint(x: 10, y: 10), withAttributes: [:])
        }
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertTrue(pdf.write(to: url, withOptions: [.userPasswordOption: password, .ownerPasswordOption: "owner"]))
        return url
    }

    /// What the password field of the question that `model` asks is called,
    /// which VoiceOver says as it lands there (`UnlockBookPanel`).
    @MainActor
    private func fieldName(in model: LibraryViewModel) -> String? {
        model.importPasswordRequest.map { $0.state.fieldLabel(asking: $0.heading) }
    }

    /// Several protected books come in locked and are asked about once, after
    /// the import (FU10). The question waits through backgrounding, a wrong
    /// answer and a partial one. Only the requested key survives, never a
    /// plain cache.
    @MainActor
    func testPickedPasswordsWaitAndRememberOnlyWhatOpened() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let restore = CredentialStores.use(InMemoryCredentialStore())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        defer {
            restore()
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        let center = NotificationCenter()
        model.observeImportActivity()
        model.observeTheListenersPlace(in: center)
        model.listenerPlace = { .away }
        let one = try protectedCopy("Receipts", password: "first-pass")
        let two = try protectedCopy("Ledger", password: "second-pass")
        deliver([one, two], to: model, at: .readingList)
        XCTAssertTrue(eventually(within: 30) { model.importPasswordRequest != nil })
        XCTAssertEqual(model.readingListBooks.map(\.title), ["Receipts", "Ledger"])
        // Trying the first password looks at each book again. The rows must
        // already say Locked if the listener leaves without trying one.
        XCTAssertEqual(model.readingListBooks.map(\.isLockedForDisplay), [true, true])
        XCTAssertNil(model.phoneImportSheet)
        XCTAssertEqual(model.importPasswordRequest?.remaining.map(\.title), ["Receipts", "Ledger"])
        model.listenerPlace = { .library }
        center.post(name: ListenerPlace.arrivalNotification, object: nil)
        XCTAssertTrue(eventually(within: 10) { model.phoneImportSheet == .password })
        XCTAssertEqual(model.importPasswordRequest?.state.wrongAttempts, 0)
        XCTAssertEqual(fieldName(in: model), "Unlock 2 protected books, Password")
        model.submitImportPassword(UnlockChoice(password: Secret("wrong"), remember: true, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { model.importPasswordRequest?.state.failure == ProtectionWording.wrongPassword })
        XCTAssertEqual(model.importPasswordRequest?.state.wrongAttempts, 1)
        XCTAssertEqual(fieldName(in: model), "Wrong password. Try again. Password")
        XCTAssertTrue(CredentialStores.current.rememberedPasswords().isEmpty)
        model.submitImportPassword(UnlockChoice(password: Secret("first-pass"), remember: true, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { model.importPasswordRequest?.state.failure == ProtectionWording.partlyOpened(1, of: 2) })
        XCTAssertEqual(model.importPasswordRequest?.state.wrongAttempts, 2)
        XCTAssertEqual(model.importPasswordRequest?.remaining.map(\.title), ["Ledger"])
        XCTAssertFalse(model.library.books.contains { UnlockedSources.isUnlocked($0.bookFileURL) })
        model.submitImportPassword(UnlockChoice(password: Secret("second-pass"), remember: false, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { model.importPasswordRequest == nil })
        XCTAssertEqual(CredentialStores.current.password(forBook: try FileImportService.importHash(of: one)), Secret("first-pass"))
        XCTAssertNil(CredentialStores.current.password(forBook: try FileImportService.importHash(of: two)))
        XCTAssertFalse(PhoneImportCopier.needsCopies(in: model))
        for book in model.library.books {
            XCTAssertTrue(book.isLocked)
            let info = try BookInfo.load(from: book.tmbDirectory)
            XCTAssertEqual(info.contentIndex?.chapters.count, 0)
            let items = try XCTUnwrap(FileManager.default.enumerator(at: book.tmbDirectory, includingPropertiesForKeys: [.isRegularFileKey]))
            for case let url as URL in items where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                let data = try Data(contentsOf: url)
                for text in ["Private chapter", "first-pass", "second-pass"] {
                    XCTAssertNil(data.range(of: Data(text.utf8)))
                }
            }
        }
    }

    /// Another app can send a second selection during a check. Escape
    /// abandons that attempt. Import Locked starts only the next route.
    @MainActor
    func testSentBooksWaitSeparatelyAndCancelCannotAnswerTheNext() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let restore = CredentialStores.use(InMemoryCredentialStore())
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        defer {
            restore()
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        let opened = OpenedBooks(recordingFor: model)
        let one = try protectedCopy("Receipts", password: "first-pass")
        let two = try protectedCopy("Ledger", password: "second-pass")
        var started: [URL] = []
        for url in [one, two] {
            PhoneImportCopier.handOver([url], protected: LibraryViewModel.protectedFiles(in: [url]),
                                       to: .opened(.importAndOpen), into: model) { started.append(url) }
        }
        XCTAssertTrue(started.isEmpty)
        model.submitImportPassword(UnlockChoice(password: Secret("first-pass"), remember: true, removePassword: false))
        model.cancelImportSheet()
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(model.importPasswordRequest?.remaining.map(\.url), [two])
        XCTAssertEqual(fieldName(in: model), "Add “Ledger”, Password", "the question doesn't name its one book")
        XCTAssertTrue(CredentialStores.current.rememberedPasswords().isEmpty)
        model.importProtectedBooksLocked()
        waitForQueuedImports(in: model)
        XCTAssertEqual(started, [two])
        XCTAssertEqual(model.library.books.map(\.title), ["Ledger"])
        XCTAssertEqual(opened.ids, model.library.books.map(\.id))
        XCTAssertNil(model.importPasswordRequest)
    }

    /// While the password of a book that came in locked is asked for, another import's book opens under the question,
    /// and the book asked about doesn't: its reader would ask for the same password again (FU10).
    @MainActor
    func testNoReaderAsksForThePasswordTheQuestionAsksFor() {
        let model = LibraryViewModel(initializeServices: false)
        let books = ["Receipts", "Ledger"].map {
            Book(title: $0, format: .pdf, filePath: "/var/mobile/\($0).pdf", md5Hash: $0)
        }
        model.library = Library(books: books)
        let opened = OpenedBooks(recordingFor: model)
        model.lockedArrivals = [books[0].id]
        model.openReader(afterImportOf: books[0].id)
        model.askAboutLockedArrivals()
        XCTAssertEqual(model.importPasswordRequest?.remaining.map(\.bookID), [books[0].id])

        model.openReader(afterImportOf: books[1].id)
        XCTAssertEqual(opened.ids, [books[1].id])
        model.cancelImportSheet()
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(opened.ids, [books[1].id, books[0].id])
    }

    /// A book another app sent, whose question waited while a book was started, as from the headphones, comes in
    /// and doesn't open: the book that plays plays on.
    @MainActor
    func testABookStartedWhileTheQuestionWaitsPlaysOn() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        defer {
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        let opened = OpenedBooks(recordingFor: model)
        let sent = try protectedCopy("Receipts", password: "first-pass")
        PhoneImportCopier.handOver([sent], protected: LibraryViewModel.protectedFiles(in: [sent]),
                                   to: .opened(.importAndOpen), into: model) {}
        model.importProgress.isBookPlaying = { true }
        model.importProtectedBooksLocked()
        waitForQueuedImports(in: model)
        XCTAssertEqual(model.library.books.map(\.title), ["Receipts"])
        XCTAssertTrue(opened.ids.isEmpty, "the sent book opened over the one that plays")
    }

    /// VoiceOver hears why a password was refused at once, with its sheet still up. "Unlocked." comes as the sheet
    /// closes, which moves VoiceOver and can cut it off, so it is said again until it was heard whole (B85), for an
    /// added book and for an archive alike.
    @MainActor
    func testUnlockedIsSaidAgainWhenTheClosingSheetCutsItOff() throws {
        let restore = CredentialStores.use(InMemoryCredentialStore())
        let previous = VoiceOverAnnouncer.poster
        defer {
            restore()
            VoiceOverAnnouncer.poster = previous
        }
        var heard: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement.message) }
        let model = LibraryViewModel(initializeServices: false)
        model.listenerPlace = { .library }
        model.isScreenCovered = { false }
        // VoiceOver is cut off in the first words it is given, and says the next to their end.
        var isCutOff = true
        model.importResults = AnnouncementResults(reports: { true }, playing: { false }, wait: { _, ended in
            let isWhole = !isCutOff
            isCutOff = false
            DispatchQueue.main.async { ended(isWhole) }
            return true
        })
        let locked = try protectedCopy("Receipts", password: "first-pass")
        XCTAssertTrue(model.askForPasswordsBeforeImporting([locked]) {})
        XCTAssertTrue(heard.isEmpty, "the field names the question as VoiceOver lands on it")
        model.submitImportPassword(UnlockChoice(password: Secret("wrong"), remember: false, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { model.importPasswordRequest?.state.failure != nil })
        XCTAssertEqual(heard, [ProtectionWording.wrongPassword])
        model.submitImportPassword(UnlockChoice(password: Secret("first-pass"), remember: false, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { heard.count == 3 })
        XCTAssertEqual(heard, [ProtectionWording.wrongPassword, ProtectionWording.unlocked, ProtectionWording.unlocked])

        waitForWordsAfterAnswers(in: model)
        heard = []
        isCutOff = true
        let archive = UUID()
        model.askCollectionPassword(id: archive, name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        model.endCollectionQuestion(id: archive, unlocked: true)
        XCTAssertTrue(eventually(within: 10) { heard.filter { $0 == ProtectionWording.unlocked }.count == 2 })
    }

    /// An archive keeps its turn. Losing a private copy during the
    /// wait is a read failure, not a succession of wrong passwords.
    @MainActor
    func testMissingCopyReportsFailureAfterArchiveAndCancelStopsTheRest() throws {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let source = try protectedCopy("Receipts", password: "first-pass")
        model.askCollectionPassword(id: UUID(), name: "Earlier.zip", failure: nil, answer: CollectionAnswer())
        model.importFiles(urls: [source])
        XCTAssertNil(model.importPasswordRequest)
        model.cancelImportSheet()
        XCTAssertNotNil(model.importPasswordRequest)
        try FileManager.default.removeItem(at: source)
        model.submitImportPassword(UnlockChoice(password: Secret("first-pass"), remember: false, removePassword: false))
        XCTAssertTrue(eventually(within: 30) { model.showError })
        XCTAssertTrue(model.errorMessage?.contains("Receipts.pdf") == true)
        XCTAssertFalse(PhoneImportCopier.needsCopies(in: model))
        XCTAssertTrue(model.library.books.isEmpty)

        let next = try protectedCopy("Ledger", password: "second-pass")
        model.importAndOpenFiles(urls: [next])
        model.importFiles(urls: [next])
        XCTAssertTrue(PhoneImportCopier.needsCopies(in: model))
        model.cancelImports()
        XCTAssertFalse(PhoneImportCopier.needsCopies(in: model))
        XCTAssertNil(model.importPasswordRequest)
    }

    /// Exercise both branches after copying, without the system picker.
    /// A package picked again after it left the list returns to it as the
    /// library's own copy (FU75), and the library's alert says the book is
    /// there: after "Importing Hinges" nothing was said at all (B85).
    @MainActor
    func testPickerAddsFilesPackagesAndFoldersOnlyAtTheReadingList() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        defer {
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        useAfterImportingBehavior(.keepOriginal)
        let opened = OpenedBooks(recordingFor: model)
        let sources = try makeSandboxDirectory("picker")
        let package = try makePackage(in: sources)
        let file = sources.appendingPathComponent("Tools.txt")
        try Data("Use a number two screwdriver.".utf8).write(to: file)
        let folder = try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.silentNavigationBook, named: "Notes", in: sources)
        let other = sources.appendingPathComponent("Parts.txt")
        try Data("Two countersunk screws.".utf8).write(to: other)

        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        deliver([other], to: model, at: .allItems)
        XCTAssertTrue(model.readingList.bookIDs.isEmpty)
        deliver([package, file], to: model, at: .readingList)
        deliver([folder], to: model, at: .readingList)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.library.books.count, 4)
        let titles = ["Hinges", "Tools", "Notes on Rope Splicing"]
        XCTAssertEqual(model.readingListBooks.map(\.title), titles)
        XCTAssertTrue(model.readingListBooks.allSatisfy { $0.folderPath.isEmpty })

        let first = try XCTUnwrap(model.readingListBooks.first)
        model.removeFromReadingList([first.id])
        deliver([package], to: model, at: .readingList)
        XCTAssertEqual(model.library.books.count, 4)
        let returned = titles.dropFirst() + titles.prefix(1)
        XCTAssertEqual(model.readingListBooks.map(\.title), Array(returned))
        XCTAssertEqual(model.readingListBooks.last?.id, first.id)
        XCTAssertTrue(model.showError, "A package the library already has was skipped in silence")
        XCTAssertEqual(model.errorTitle, "Already in Library")
        XCTAssertEqual(model.errorMessage, "“Hinges” is already in your library.")
        model.showError = false
        // Once the alert has closed, the next shows at once.
        waitForWordsAfterAnswers(in: model)

        // A readable file with no text fails during import, after copying.
        let blank = sources.appendingPathComponent("Blank.txt")
        try Data("   ".utf8).write(to: blank)
        deliver([blank], to: model, at: .readingList)
        XCTAssertTrue(model.showError, "The empty document was not refused")
        XCTAssertEqual(model.library.books.count, 4)
        XCTAssertEqual(model.readingListBooks.map(\.title), Array(returned))
        XCTAssertTrue(opened.ids.isEmpty)
        // Default iOS priority would interrupt the import's own message.
        let additions = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).filter { $0.message.contains("reading list") }
        XCTAssertEqual(additions, (titles + titles.prefix(1)).map {
            VoiceOverAnnouncement(message: "Added to reading list: \($0). The book is in Library Root.", priority: .low)
        })
    }

    /// Nothing starts while the picker and the sheet are closing, which would
    /// cut words off, and "Importing Tools" is asked for before anything
    /// does, waiting for VoiceOver's own speech: an import that ends at once
    /// is heard to begin, then to end (B85).
    @MainActor
    func testAPickedImportIsSaidFirstAndStartsOnceTheSheetHasClosed() {
        let previous = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = previous }
        var events: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in
            events.append("\(announcement.message) at \(announcement.priority == .low ? "low" : "another") priority")
        }
        let started = expectation(description: "the import started")
        started.assertForOverFulfill = false

        // A first request cancelled while the picker closes must be
        // silent and never start. Its cancellation must spare the next.
        let queue = SerialImportQueue()
        let skipped = URL(fileURLWithPath: "/Users/reader/Skipped.txt")
        PhoneImportCopier.afterPicking([skipped], batch: queue.currentCancellation) {
            events.append("started the cancelled copy")
        }
        queue.cancelEnqueued()
        let tools = URL(fileURLWithPath: "/Users/reader/Tools.txt")
        PhoneImportCopier.afterPicking([tools], batch: queue.currentCancellation) {
            events.append("started")
            started.fulfill()
        }

        XCTAssertEqual(events, [], "The import began while the sheet was closing")
        wait(for: [started], timeout: 30)
        XCTAssertEqual(events, ["Importing Tools at low priority", "started"])
    }

    /// Two requests over the same location are two requests, so the sheet
    /// shows again for the same folder.
    func testEachRequestIsNewEvenOverTheSameLocation() {
        let location = LibraryLocation(category: .folders, folderPath: "")

        XCTAssertNotEqual(PhoneAddToLibraryRequest(location: location), PhoneAddToLibraryRequest(location: location))
    }
}

/// The hub that opens the iPhone's Add from URL sheet over the Library (FU64):
/// it carries the request's folder and its answer about the reading list to
/// the sheet's model, once, after the Add to Library sheet has closed.
@MainActor
final class PhoneAddFromURLHubReadingListTests: XCTestCase {
    /// Lets the main queue run what was put on it before now, where the hub opens the sheet.
    private func drainMainQueue() {
        let drained = expectation(description: "the main queue ran")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [drained], timeout: 5)
    }

    /// A library with no services running and no book.
    private func emptyLibrary() -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// The paste and drop use the same destination as Add to Library. An
    /// address is offered for review, and a late one cannot replace a draft.
    func testOfferingAnAddressFillsOnlyANewSheetAndWaitsForAdd() throws {
        let library = emptyLibrary()
        let hub = PhoneAddFromURLHub()
        let address = try XCTUnwrap(URL(string: "http://news.example/daily"))
        let list = LibraryLocation(category: .readingList, folderPath: "")
        let folder = LibraryLocation(category: .folders, folderPath: "Serials")
        hub.offer(address, in: library, at: list)
        let first = try XCTUnwrap(hub.model)
        XCTAssertEqual(first.address, address.absoluteString)
        XCTAssertTrue(first.addsToReadingList)
        XCTAssertEqual(first.folderPath, "")
        XCTAssertFalse(first.notes.isEmpty, "Plain HTTP still needs its warning")
        XCTAssertTrue(first.canAdd)
        XCTAssertFalse(first.isWorking)
        XCTAssertFalse(first.isAdded)

        first.address = "A draft"
        hub.offer(address, in: library, at: folder)
        XCTAssertTrue(hub.model === first)
        XCTAssertEqual(hub.model?.address, "A draft")
        hub.model = nil
        hub.offer(address, in: library, at: folder)
        XCTAssertEqual(hub.model?.folderPath, "Serials")
        XCTAssertEqual(hub.model?.addsToReadingList, false)
    }

    /// A link from another program (FR73) opens the sheet over the Library alone. Over a sheet, which may hold unsaved
    /// text, and for a library that is shut, it opens nothing, and VoiceOver hears why: TextMouth came to the front for
    /// it all the same.
    func testALinkOpensTheSheetOrSaysWhyNot() throws {
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = schedule }
        let link = try XCTUnwrap(URL(string: "textmouth://add?url=https%3A%2F%2Fnews.example%2Fdaily"))
        let library = TextMouthAppDelegate.model.library
        XCTAssertTrue(library.hasStartedLibrary, "The tests' app has no library")
        let hub = PhoneAddFromURLHub()
        /// What is said as the link comes for `library`, with the Library in front or not.
        func said(for library: LibraryViewModel, isRootInFront: Bool) -> [String] {
            let start = VoiceOverAnnouncer.recordedAnnouncements.count
            hub.offer(link: link, in: library, isRootInFront: isRootInFront)
            return VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).map(\.message)
        }

        XCTAssertEqual(said(for: emptyLibrary(), isRootInFront: true), ["Books can't be added while the library isn't available."])
        XCTAssertEqual(said(for: library, isRootInFront: false), ["Close this first."])
        XCTAssertNil(hub.model)
        XCTAssertEqual(said(for: library, isRootInFront: true), [])
        let sheet = try XCTUnwrap(hub.model)
        XCTAssertEqual(sheet.address, "https://news.example/daily")
        sheet.address = "A draft"
        XCTAssertEqual(said(for: library, isRootInFront: true), ["Close this first."])
        XCTAssertTrue(hub.model === sheet)
        XCTAssertEqual(sheet.address, "A draft")
    }

    /// Supply the providers directly so no test reads a person's clipboard.
    /// Check both kinds of link, ordinary text, a file and an empty paste.
    func testWebAddressProvidersOpenOnlyWebAddresses() throws {
        let link = try XCTUnwrap(NSURL(string: "https://news.example/daily"))
        let file = NSURL(fileURLWithPath: "/Books/Article.html")
        // A link copied with its caption takes precedence over the text.
        let caption = NSItemProvider(object: "Morning edition" as NSString)
        let examples: [([NSItemProvider], String?)] = [
            ([NSItemProvider(object: link)], "https://news.example/daily"),
            ([caption, NSItemProvider(object: link)], "https://news.example/daily"),
            ([NSItemProvider(object: "news.example/daily" as NSString)], "https://news.example/daily"),
            ([NSItemProvider(object: "  news.example/café\n" as NSString)], "https://news.example/caf%C3%A9"),
            ([NSItemProvider(object: " \t\n" as NSString)], nil),
            ([NSItemProvider(object: "news.example\nweekly.example" as NSString)], nil),
            ([NSItemProvider(object: "book title" as NSString)], nil),
            ([NSItemProvider(object: file)], nil),
            ([], nil),
        ]
        for (items, expected) in examples {
            let answered = expectation(description: "Address accepted or refused")
            answered.assertForOverFulfill = false
            let asked = WebAddressDrop.loadAddress(from: items, onFailure: {
                XCTAssertNil(expected)
                answered.fulfill()
            }, then: { address in
                XCTAssertEqual(expected, address.absoluteString)
                answered.fulfill()
            })
            XCTAssertEqual(asked, !items.isEmpty)
            wait(for: [answered], timeout: 5)
        }
    }

    /// The sheet's model holds the folder and the answer the request made,
    /// for either answer, and is not made before it is asked for.
    func testTheSheetTakesTheRequestsFolderAndReadingListAnswer() {
        let library = emptyLibrary()
        for adds in [true, false] {
            let hub = PhoneAddFromURLHub()
            hub.showRequested(in: library)
            drainMainQueue()
            XCTAssertNil(hub.model, "A sheet opened that nobody chose")

            hub.request(folderPath: "Articles", addsToReadingList: adds)
            hub.showRequested(in: library)
            XCTAssertNil(hub.model, "the Add to Library sheet is still closing")
            drainMainQueue()
            XCTAssertEqual(hub.model?.folderPath, "Articles")
            XCTAssertEqual(hub.model?.addsToReadingList, adds)

            hub.model = nil
            hub.showRequested(in: library)
            drainMainQueue()
            XCTAssertNil(hub.model, "one choice opened the sheet twice")
        }
    }
}
