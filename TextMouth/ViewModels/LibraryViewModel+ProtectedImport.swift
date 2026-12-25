import Foundation
import SwiftUI
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - Asking for Passwords Before Books Are Added (FR41)

/// The question the library asks when books being added are protected by a
/// password: one panel for all of them, a password tried against each, and
/// the answer Import Locked to add them without. The import itself reads
/// nothing of a protected book either way (`FileImportService.publishLockedBook`);
/// what a password typed here does is remember it, so each book opens
/// without asking.
struct ImportPasswordRequest: Identifiable {
    /// One protected file waiting for a password.
    struct File: Equatable {
        /// The file chosen.
        let url: URL
        /// The format it is read as.
        let format: BookFormat
        /// The checksum the import will know the book by, which a remembered
        /// password is kept under.
        let key: String
    }

    let id = UUID()
    /// The protected files no password has opened yet.
    var remaining: [File]
    /// How the attempts have gone.
    var state = UnlockPromptState()
    /// The title of the only protected book, as the library lists it while
    /// it is locked: its file's name (`FileImportService.publishLockedBook`).
    /// Nil when several are asked about together.
    private let title: String?
    /// Carries on with the import of everything chosen.
    let proceed: @MainActor () -> Void

    /// The question about `remaining`, the protected files among those
    /// chosen, whose import `proceed` carries on with.
    init(remaining: [File], proceed: @escaping @MainActor () -> Void) {
        self.remaining = remaining
        title = remaining.count == 1 ? remaining[0].url.deletingPathExtension().lastPathComponent : nil
        self.proceed = proceed
    }

    /// The panel's heading, which names the book when there is only one
    /// (Q30). It says Add, not the Unlock of the question the reader asks,
    /// which can follow Import Locked at once.
    var heading: String {
        title.map { ProtectionWording.importHeading(title: $0) } ?? ProtectionWording.importHeading
    }

    /// The line under the heading.
    var explanation: String {
        title == nil ? ProtectionWording.importExplanation : ProtectionWording.explanation
    }
}

extension LibraryViewModel {

    /// The protected files among `urls`: each a plain file in a format a
    /// password can lock, found by looking at it. A folder, a ZIP archive
    /// of books, and a package are not looked into here.
    nonisolated static func protectedFiles(in urls: [URL]) -> [ImportPasswordRequest.File] {
        urls.compactMap { url in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  !ArchiveInspection.isArchive(named: url.lastPathComponent),
                  let format = BookFormat.detect(from: url),
                  ProtectionDetector.scheme(ofFileAt: url, format: format) != nil,
                  let key = try? FileImportService.importHash(of: url) else { return nil }
            return ImportPasswordRequest.File(url: url, format: format, key: key)
        }
    }

    /// Asks about the protected files among `urls` before they are added.
    /// - Parameter proceed: Carries on with the import, once the person has
    ///   answered; never called when they cancel.
    /// - Returns: Whether a question was asked, so the caller waits for `proceed`.
    @MainActor
    func askForPasswordsBeforeImporting(_ urls: [URL], proceed: @escaping @MainActor () -> Void) -> Bool {
        askForPasswords(of: Self.protectedFiles(in: urls), proceed: proceed)
    }

    /// Asks about `files`, which the caller found protected: the iPhone has
    /// looked at its copies off the main thread.
    ///
    /// One question is asked at a time. Finder, or another app on the
    /// iPhone, can send a second selection at any moment, which waits for a
    /// question of its own (FR107, Q30).
    func askForPasswords(of files: [ImportPasswordRequest.File], proceed: @escaping @MainActor () -> Void) -> Bool {
        guard !files.isEmpty else { return false }
        let request = ImportPasswordRequest(remaining: files, proceed: proceed)
        waitingProtectedImports.append(request)
        advanceProtectedImports()
        #if os(macOS)
        // One that waits is told of when its turn comes (`tellQuestionEnded`).
        if importPasswordRequest?.id == request.id { VoiceOverAnnouncer.announce(request.heading) }
        #endif
        return true
    }

    /// Asks about the next selection that waits. Never replace a question
    /// in the shared password sheet. An archive can also ask while a book
    /// waits, and gets the sheet after that book. With no question left, the
    /// readers that waited open once the sheet has closed.
    func advanceProtectedImports() {
        guard !needsPasswordSheet else { return }
        guard let next = waitingProtectedImports.popFirst() else {
            return VoiceOverAnnouncer.afterSheetCloses { [weak self] in self?.openWaitingReaders() }
        }
        if waitingProtectedImports.isEmpty { waitingProtectedImports = [] }
        importPasswordRequest = next
    }

    /// Ends the question about this selection alone, `unlocked` when a
    /// password opened its books. The next one is asked now: an archive's
    /// that already waits in the same sheet, or the next selection's.
    private func finishProtectedSelection(unlocked: Bool = false) {
        guard importPasswordRequest != nil else { return }
        #if os(macOS)
        importPasswordRequest = nil
        advanceProtectedImports()
        tellQuestionEnded(unlocked: unlocked)
        #else
        // Told while the question is still up, so that it waits for the
        // sheet to close.
        tellQuestionEnded(unlocked: unlocked)
        importPasswordRequest = nil
        if collectionQuestion != nil, mayPresentImportSheet(.password) {
            announceCollectionQuestion()
        }
        advanceProtectedImports()
        #endif
    }

    /// Tries the password the person typed against each protected file still
    /// waiting. The books it opens have it remembered when asked; the import
    /// carries on once none is left, and a password that fits only some says so.
    @MainActor
    func submitImportPassword(_ choice: UnlockChoice) {
        guard var request = importPasswordRequest, !request.state.isWorking else { return }
        request.state.isWorking = true
        request.state.failure = nil
        importPasswordRequest = request
        let files = request.remaining
        let id = request.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Opening is the check: a book that opens is let go at once, since
            // nothing is read here.
            // A lost scratch copy cannot be unlocked. Let the ordinary
            // import report its read failure instead of asking forever.
            let available = files.filter { FileManager.default.isReadableFile(atPath: $0.url.path) }
            let opened = available.filter { file in
                guard (try? UnlockedSources.unlock(fileAt: file.url, format: file.format, password: choice.password)) != nil else { return false }
                UnlockedSources.release(file.url)
                return true
            }
            DispatchQueue.main.async {
                self?.finishImportPassword(id: id, choice: choice, available: available, opened: opened)
            }
        }
    }

    /// What follows an attempt against the waiting files.
    @MainActor
    private func finishImportPassword(
        id: UUID, choice: UnlockChoice, available: [ImportPasswordRequest.File], opened: [ImportPasswordRequest.File]
    ) {
        var choice = choice
        defer { choice.password.wipe() }
        // Escape can cancel a check already running. Its password must
        // neither be saved nor applied to the next selection.
        guard var request = importPasswordRequest, request.id == id else { return }
        if choice.remember {
            for file in opened { CredentialStores.current.remember(choice.password, forBook: file.key) }
        }
        let openedURLs = Set(opened.map(\.url))
        request.remaining = available.filter { !openedURLs.contains($0.url) }
        request.state.isWorking = false
        guard request.remaining.isEmpty else {
            request.state.wrongAttempts += 1
            request.state.failure = opened.isEmpty ? ProtectionWording.wrongPassword : ProtectionWording.partlyOpened
            importPasswordRequest = request
            VoiceOverAnnouncer.announce(request.state.failure ?? "")
            return
        }
        finishProtectedSelection(unlocked: !opened.isEmpty)
        request.proceed()
    }

    /// Has VoiceOver hear that a question of the password sheet has ended:
    /// "Unlocked." when a password opened what it asked about (`unlocked`).
    ///
    /// The Mac says it at once, unless another question has taken the sheet
    /// (Q30). VoiceOver then lands in that question's field, which cuts off
    /// words said before, and nothing there says that the question is
    /// another. So a moment later it hears both in one announcement, since
    /// the second of two would cut off the first.
    ///
    /// On the iPhone the question's sheet closes, which moves VoiceOver and
    /// would cut it off, so it is said as the other words of an import are:
    /// once the sheet has closed, and again if it was cut off (B85). There
    /// the field of the next question names it.
    func tellQuestionEnded(unlocked: Bool) {
        #if os(macOS)
        let ended = unlocked ? [ProtectionWording.unlocked] : []
        guard let next = passwordSheetQuestion else { return ended.forEach { VoiceOverAnnouncer.announce($0) } }
        let landing = UnlockBookPanel.focusDelay + ImportDecisionSheet.announcementLag
        DispatchQueue.main.asyncAfter(deadline: .now() + landing) { [weak self] in
            // Answered meanwhile, it is not asked any more.
            guard self?.passwordSheetQuestion?.id == next.id else { return }
            VoiceOverAnnouncer.announce(SentenceWording.joined(ended + [next.words]))
        }
        #else
        if unlocked { tellOfImport(ProtectionWording.unlocked) }
        #endif
    }

    #if os(macOS)
    /// The question the password sheet shows, by its ID, with what VoiceOver
    /// hears of it.
    private var passwordSheetQuestion: (id: UUID, words: String)? {
        importPasswordRequest.map { ($0.id, $0.heading) } ?? collectionQuestion.map { ($0.id, $0.announcement) }
    }
    #endif

    /// Import Locked: adds the books as they are, with whatever is still locked.
    @MainActor
    func importProtectedBooksLocked() {
        guard let request = importPasswordRequest, !request.state.isWorking else { return }
        finishProtectedSelection()
        request.proceed()
    }

    /// Cancel: nothing is added.
    @MainActor
    func cancelProtectedImport() {
        finishProtectedSelection()
    }

    /// Cancel Import: takes back every selection that waits to ask for a
    /// password. None has an import yet that the cancel could stop. The
    /// question being asked goes too on the iPhone alone: the Mac's stays,
    /// since its sheet has a Cancel of its own.
    func withdrawProtectedImports() {
        waitingProtectedImports = []
        #if os(iOS)
        importPasswordRequest = nil
        #endif
    }

    /// Cancel for whichever question the import password sheet shows: what
    /// VoiceOver's escape does there (a two-finger scrub on the iPhone).
    @MainActor
    func cancelImportSheet() {
        if importPasswordRequest != nil {
            cancelProtectedImport()
        } else {
            cancelCollectionQuestion()
        }
    }
}

// MARK: - The Readers Imports Open

extension LibraryViewModel {
    /// Opens the reader of `bookID`, a book that an import added or found.
    /// While the Mac asks for a password it waits, since its window would
    /// cover the Library window, where that question is (Q30). The iPhone's
    /// question covers the reader instead.
    func openReader(afterImportOf bookID: UUID) {
        waitingReaders.append(bookID)
        openWaitingReaders()
    }

    /// Opens the readers that waited, in order, unless another password is
    /// asked for by now. A book that has left the library opens none.
    private func openWaitingReaders() {
        #if os(macOS)
        guard !needsPasswordSheet else { return }
        #endif
        let bookIDs = waitingReaders
        waitingReaders = []
        for bookID in bookIDs where bookByID(bookID) != nil { readerOpener(bookID) }
    }
}

// MARK: - Taking a Password Off

extension LibraryViewModel {
    /// Rewrites the file of the book `bookID`, which a reader holds unlocked,
    /// without its password, and tells the library and every reader of the
    /// book (FR41, FU09).
    ///
    /// It needs no reader once this returns. It holds the plain form itself,
    /// so a window that closes meanwhile takes nothing away, and marks the
    /// book as being worked on (`textRereads`): Replace Existing, a sync, a
    /// load and quitting wait, and the iPhone keeps TextMouth running. It is
    /// storage work, so the book's package can't move meanwhile.
    /// - Parameter finished: Given what to tell the listener; after a
    ///   failure the file is as it was.
    func removePassword(of bookID: UUID, then finished: @escaping @MainActor (OperationOutcome) -> Void) {
        // A book without a package, of an old library that could not be
        // moved yet, is read from the listener's own file: never rewritten.
        guard let book = bookByID(bookID), !book.tmbDirectoryName.isEmpty else {
            return finished(.failure(ProtectionWording.removeFailed))
        }
        if let refusal = textRewriteRefusal(of: bookID) { return finished(.failure(refusal)) }
        let file = book.bookFileURL
        guard UnlockedSources.hold(file) else { return finished(.failure(ProtectionWording.removeFailed)) }
        textRereads.begin(bookID, for: .passwordRemoval)
        Task {
            let newHash = await OffMainWork.run {
                StorageBoundary.shared.perform(.textExtraction) { _ in
                    try? ProtectionRemoval.removePassword(fromFileAt: file, format: book.format)
                }
            }
            UnlockedSources.release(file)
            if let newHash { passwordWasRemoved(bookID: bookID, oldHash: book.md5Hash, newHash: newHash) }
            textRereads.end(bookID)
            finished(newHash == nil ? .failure(ProtectionWording.removeFailed) : .success(ProtectionWording.removed))
        }
    }

    /// The row of the book whose file lost its password becomes the row of a
    /// new book: the checksum of the file it is now, no password kept for the
    /// file it was, and the metadata reader's version cleared so the next
    /// refresh reads its real title and author (FR41). A device that syncs
    /// the plain copy then finds a book that is not the protected one.
    private func passwordWasRemoved(bookID: UUID, oldHash: String, newHash: String) {
        // Unless another copy of the same file is in the library, which still needs it.
        if !library.books.contains(where: { $0.id != bookID && $0.md5Hash == oldHash }) {
            CredentialStores.current.forget(forBook: oldHash)
        }
        updateBook(id: bookID) { $0.becomeBook(withoutPassword: newHash) }
        bookUpdates.passwordRemoved(bookID: bookID, newHash: newHash)
    }
}

extension Book {
    /// Makes this the row of the file a removed password left (FR41): known
    /// by its checksum, `newHash`, its metadata to be read afresh.
    mutating func becomeBook(withoutPassword newHash: String) {
        md5Hash = newHash
        metadataReaderVersion = nil
    }
}

// MARK: - Leftovers of Stopped Saves

extension LibraryViewModel {
    /// Deletes, in the background, the copies a stop left in the packages
    /// while a book's file was being rewritten: one without the password
    /// that was being removed (FR41), and one of an EPUB with new metadata
    /// (B182). `completion` is given the number of these EPUBs, there.
    ///
    /// The library runs it at launch; tests give it a time of their own.
    /// Such an EPUB that changed within the last hour stays: another
    /// TextMouth may be saving, here or on a Mac that shares the library
    /// (`AudioOriginalSweep.leftoverAge`). Looks at nothing in the cloud.
    func sweepLeftoversOfStoppedSaves(now: Date = Date(), completion: (@Sendable (_ epubs: Int) -> Void)? = nil) {
        // Only paths here: `bookFileURL` looks at the disk for each book.
        let books = library.books.filter { !$0.tmbDirectoryName.isEmpty }
            .map { (package: $0.tmbDirectory, epub: $0.format == .epub ? $0.filePath : nil) }
        let limit = now.addingTimeInterval(-AudioOriginalSweep.leftoverAge)
        DispatchQueue.global(qos: .utility).async {
            var epubs = 0
            DatalessFiles.withoutDownloading {
                for book in books where !DatalessFiles.isDataless(book.package) {
                    // One listing of the package serves both.
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: book.package.path) else { continue }
                    ProtectionRemoval.removeLeftovers(among: names, inPackageAt: book.package)
                    guard let epub = book.epub else { continue }
                    let copies = EPUBParser.removeLeftovers(among: names, ofSavesOf: URL(fileURLWithPath: epub, isDirectory: false), changedBefore: limit)
                    // Older versions sent such a copy to the listener's other devices as a file of the book. A deletion that
                    // isn't noted counts as a file gone missing, and the copy would come back (B203).
                    StoreFetch.noteDeleted(copies, in: book.package)
                    epubs += copies.count
                }
            }
            if epubs > 0 {
                DiagnosticLog.event(.storage, "EPUB_SAVE_LEFTOVERS: deleted \(epubs) half-written EPUB(s) of stopped metadata saves") // l10n: no (debug log text)
            }
            completion?(epubs)
        }
    }

    /// Looks, in the background, at the file of each of `books`, or of every
    /// book, for a password, so the launch's passes and the list find the
    /// answers kept (they are saved in this Mac's caches, so a later launch
    /// looks only at files that changed), and then redraws the list if a row
    /// begins or stops saying "Locked" (FR41).
    func lookForProtectedBooks(among books: [Book]? = nil) {
        let books = books ?? library.books
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let shown = books.map(\.isLockedForDisplay)
            for book in books { _ = book.protectionScheme }
            guard books.map(\.isLockedForDisplay) != shown else { return }
            DispatchQueue.main.async { self?.objectWillChange.send() }
        }
    }
}

// MARK: - The Panel in the Library Window

extension View {
    /// Shows the question about protected books being added, and the
    /// questions of an archive being imported, as a sheet. On the Mac it
    /// `waits` while another sheet goes first (`LibraryWindowSheets`).
    func importPasswordSheet(for libraryViewModel: LibraryViewModel, waits: Bool = false) -> some View {
        modifier(ImportPasswordPresenter(libraryViewModel: libraryViewModel, waits: waits))
    }
}

/// Presents `LibraryViewModel.importPasswordRequest` as a sheet over the
/// Library window, with Import Locked beside Unlock, and, in the same sheet
/// on the Mac and the iPhone, the question an archive being imported asks
/// (`collectionQuestion`, FR65, FR66) once no such request is waiting. On the
/// iPhone it waits for the library's alert and any other sheet: refused
/// beside it, it would never show, and the import would wait on it for good.
private struct ImportPasswordPresenter: ViewModifier {
    @ObservedObject var libraryViewModel: LibraryViewModel
    /// Whether another sheet of the window goes first.
    let waits: Bool
    /// Whether the sheet is up, which then waits for none.
    @State private var isUp = false

    /// Whether a password question is to be asked now.
    private var isAsking: Bool {
        (isUp || !waits) && libraryViewModel.mayPresentImportSheet(.password) && libraryViewModel.needsPasswordSheet
    }

    /// Bind both kinds of password question to one presentation.
    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { isAsking },
            // Only an answer settles it, as with the import questions.
            set: { _ in }
        )) {
            Group {
                if let request = libraryViewModel.importPasswordRequest {
                    UnlockBookPanel(
                        heading: request.heading,
                        explanation: request.explanation,
                        offersRemoval: false,
                        importLocked: { libraryViewModel.importProtectedBooksLocked() },
                        state: request.state,
                        onUnlock: { libraryViewModel.submitImportPassword($0) },
                        onCancel: { libraryViewModel.cancelProtectedImport() }
                    )
                    .id(request.id)
                } else if let question = libraryViewModel.collectionQuestion {
                    CollectionQuestionPanel(question: question, libraryViewModel: libraryViewModel)
                        .id(question.id)
                }
            }
            // Only an answer or Cancel settles it: on the iPhone a swipe down
            // would take the panel away while its import still waits on it.
            .interactiveDismissDisabled()
            // VoiceOver's escape is Cancel, as Escape is on the Mac's keyboard.
            #if os(iOS)
            .phoneSheetEscape { libraryViewModel.cancelImportSheet() }
            #else
            .accessibilityAction(.escape) { libraryViewModel.cancelImportSheet() }
            #endif
        }
        .onChange(of: isAsking, initial: true) { isUp = $1 }
    }
}
