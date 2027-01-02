import Foundation
import SwiftUI
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - Asking for Passwords When Books Are Added (FR41, FU10)

/// When an import asks about the protected books it brings.
enum ImportPasswordAsking {
    /// Before adding a protected book chosen by itself, and otherwise once
    /// the whole import has ended, about all of them.
    case whenNeeded
    /// Only once the import has ended: the caller has looked already.
    case atEnd
    /// Not at all: the listener was asked, or chose Import Locked.
    case never
}

/// The question the library asks about books protected by a password: one
/// panel for all of them, a password tried against each, and the answer
/// Import Locked to leave them locked. It is asked before a protected book
/// chosen by itself is added, and after an import that added others locked.
/// The import itself reads nothing of a protected book either way
/// (`FileImportService.publishLockedBook`); a password typed here is only
/// remembered, so that each book opens without asking, or, with Remember
/// off, kept in memory until the book is first opened.
struct ImportPasswordRequest: Identifiable {
    /// One protected book waiting for a password.
    struct File: Equatable {
        /// The file chosen, or the added book's own.
        var url: URL
        /// The format it is read as.
        let format: BookFormat
        /// What the listener knows it by.
        let title: String
        /// The checksum a remembered password is kept under. Nil for a file
        /// not added yet, whose checksum is read off the main thread.
        var key: String?
        /// The book it is in the library, once it has been added.
        var bookID: UUID?
    }

    /// Whether the books are still to be added, or are in already.
    enum Moment {
        case beforeAdding, afterAdding
    }

    let id = UUID()
    /// The protected books no password has opened yet.
    var remaining: [File]
    /// How the attempts have gone.
    var state = UnlockPromptState()
    /// Whether the books are still to be added.
    let moment: Moment
    /// How many books the passwords typed so far have opened. One that was
    /// deleted, or lost its password, while the question was up is no longer
    /// in it and doesn't count.
    var opened = 0
    /// Carries on with the import of everything chosen.
    let proceed: @MainActor () -> Void

    /// The question about `remaining`, the protected books, whose import, if
    /// still to come, `proceed` carries on with.
    init(remaining: [File], moment: Moment = .beforeAdding, proceed: @escaping @MainActor () -> Void) {
        self.remaining = remaining
        self.moment = moment
        self.proceed = proceed
    }

    /// The panel's heading, the first thing heard: what will happen, and
    /// to which book, or how many (Q30).
    var heading: String {
        guard remaining.count == 1, let only = remaining.first else {
            return ProtectionWording.unlockBooksHeading(count: remaining.count)
        }
        // Before adding it says Add, not the Unlock of the question the
        // reader asks, which can follow Import Locked at once.
        return moment == .beforeAdding
            ? ProtectionWording.importHeading(title: only.title)
            : ProtectionWording.heading(title: only.title)
    }

    /// The line under the heading: names the books when there are several.
    var explanation: String {
        remaining.count == 1 ? ProtectionWording.explanation : ProtectionWording.addedLocked(titles: remaining.map(\.title))
    }
}

/// What came of one password, tried on every protected book still waiting.
private struct ImportPasswordAttempt {
    /// The books it opened, each with the checksum it is known by.
    var opened: [ImportPasswordRequest.File] = []
    /// The books it did not open.
    var locked: [ImportPasswordRequest.File] = []
    /// Why the last of these did not open.
    private var failure = UnlockFailure.wrongPassword

    /// What the listener hears when it opened none: why, when one book is
    /// left, which may be damaged or protected in a way TextMouth can't
    /// open. Of several, only that the password is wrong.
    var refusal: String { (locked.count == 1 ? failure : .wrongPassword).words }

    /// Tries `password` on `files`; off the main thread, since each may be
    /// long. Opening is the check: a book that opens is let go at once, since
    /// nothing is read here.
    ///
    /// A file that needs no password any more is in neither list, since
    /// another window or device can take it off meanwhile. Nor is one that
    /// can't be read: asked about, it would be asked about forever, while
    /// the import that follows says what is wrong with it.
    init(_ password: Secret, on files: [ImportPasswordRequest.File]) {
        for var file in files where FileManager.default.isReadableFile(atPath: file.url.path) {
            do {
                try UnlockedSources.unlock(fileAt: file.url, format: file.format, password: password)
                UnlockedSources.release(file.url)
                if file.key == nil { file.key = try? FileImportService.importHash(of: file.url) }
                opened.append(file)
            } catch UnlockFailure.notProtected {
                continue
            } catch {
                locked.append(file)
                failure = error as? UnlockFailure ?? .damaged
            }
        }
    }
}

extension LibraryViewModel {

    /// The protected file that `urls` is, when it is one plain file in a
    /// format a password can lock: the only kind asked about before it is
    /// added. Several files, a folder, a ZIP archive of books, and a package
    /// are asked about once they are in, so this never looks at many.
    nonisolated static func protectedFiles(in urls: [URL]) -> [ImportPasswordRequest.File] {
        guard urls.count == 1, let url = urls.first else { return [] }
        guard url.isExistingFile,
              !ArchiveInspection.isArchive(named: url.lastPathComponent),
              let format = BookFormat.detect(from: url),
              ProtectionDetector.scheme(ofFileAt: url, format: format) != nil else { return [] }
        return [ImportPasswordRequest.File(url: url, format: format, title: url.deletingPathExtension().lastPathComponent)]
    }

    /// Asks about the protected file `urls` is, before it is added.
    /// - Parameters:
    ///   - origin: The Library window it was chosen in, which asks.
    ///   - proceed: Carries on with the import, once the person has
    ///     answered; never called when they cancel.
    /// - Returns: Whether a question was asked, so the caller waits for `proceed`.
    @MainActor
    func askForPasswordsBeforeImporting(
        _ urls: [URL], from origin: ImportOrigin? = nil, proceed: @escaping @MainActor () -> Void
    ) -> Bool {
        askForPasswords(of: Self.protectedFiles(in: urls), chosenIn: origin, proceed: proceed)
    }

    /// Asks about `files`, which the caller found protected: the iPhone has
    /// looked at its copies off the main thread.
    ///
    /// One question is asked at a time. Finder, or another app on the
    /// iPhone, can send a second selection at any moment, which waits for a
    /// question of its own (FR107, Q30).
    func askForPasswords(
        of files: [ImportPasswordRequest.File], moment: ImportPasswordRequest.Moment = .beforeAdding,
        chosenIn origin: ImportOrigin? = nil, proceed: @escaping @MainActor () -> Void
    ) -> Bool {
        guard !files.isEmpty else { return false }
        placePasswordSheet(chosenIn: origin)
        let request = ImportPasswordRequest(remaining: files, moment: moment, proceed: proceed)
        waitingProtectedImports.append(request)
        advanceProtectedImports()
        #if os(macOS)
        // One that waits is told of when its turn comes (`tellQuestionEnded`).
        if importPasswordRequest?.id == request.id {
            switch moment {
            case .beforeAdding: VoiceOverAnnouncer.announce(request.heading)
            case .afterAdding: tellQuestionOnceLanded()
            }
        }
        #endif
        return true
    }

    /// Names the one Library window whose password sheet asks what is asked
    /// next (`passwordWindow`): the one the import started in, `origin`, as
    /// for its other questions, or else the one in front, as for the
    /// library's alert.
    ///
    /// A sheet that is up stays where it is, with what was typed in it. It
    /// comes along only to a listener who has started another import in
    /// another window and is still there: they would hear nothing of that
    /// one until they went back to the sheet. VoiceOver then says again what
    /// it asks.
    func placePasswordSheet(chosenIn origin: ImportOrigin?) {
        let chosen = windowRouter.window(of: origin)
        guard needsPasswordSheet else {
            passwordWindow = chosen ?? windowRouter.libraryWindowInFront
            return
        }
        guard let chosen, chosen === windowRouter.libraryWindowInUse, chosen !== passwordWindow else { return }
        // The question stays the same, so nothing else has the windows look again.
        objectWillChange.send()
        passwordWindow = chosen
        #if os(macOS)
        tellQuestionOnceLanded()
        #endif
    }

    /// Asks once about every book the imports added locked, when they have
    /// ended and none of their other questions is still unanswered (FU10).
    /// A book that has since left the library is not asked about.
    func askAboutLockedArrivals() {
        guard !lockedArrivals.isEmpty, !isImporting, importDecisions.isEmpty else { return }
        let files = lockedArrivals.compactMap { bookByID($0) }.map { book in
            ImportPasswordRequest.File(
                url: book.bookFileURL, format: book.format, title: book.title, key: book.md5Hash, bookID: book.id
            )
        }
        lockedArrivals = []
        if !askForPasswords(of: files, moment: .afterAdding, proceed: {}) { openWaitingReaders() }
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

    /// Ends the question about this selection alone, saying `outcome` when a
    /// password opened its books. The next one is asked now: an archive's
    /// that already waits in the same sheet, or the next selection's.
    private func finishProtectedSelection(saying outcome: String? = nil) {
        guard importPasswordRequest != nil else { return }
        #if os(macOS)
        importPasswordRequest = nil
        advanceProtectedImports()
        tellQuestionEnded(saying: outcome)
        #else
        // Told while the question is still up, so that it waits for the
        // sheet to close.
        tellQuestionEnded(saying: outcome)
        importPasswordRequest = nil
        if collectionQuestion != nil, mayPresentImportSheet(.password) {
            announceCollectionQuestion()
        }
        advanceProtectedImports()
        #endif
    }

    /// Tries the password the person typed against each protected book still
    /// waiting. The books it opens have it remembered when asked; the import
    /// carries on once none is left, and a password that fits only some says so.
    @MainActor
    func submitImportPassword(_ choice: UnlockChoice) {
        guard var request = importPasswordRequest, !request.state.isWorking else { return }
        request.state.isWorking = true
        request.state.failure = nil
        // An added book may have moved since it was asked about, or left, or
        // have another file now.
        request.remaining = request.remaining.compactMap { file in
            guard let bookID = file.bookID else { return file }
            guard let book = bookByID(bookID) else { return nil }
            var file = file
            file.url = book.bookFileURL
            file.key = book.md5Hash
            return file
        }
        importPasswordRequest = request
        // Several books can take a while, so this is said as a reader says it.
        if request.moment == .afterAdding { VoiceOverAnnouncer.announce(ProtectionWording.unlocking) }
        let files = request.remaining
        let id = request.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let attempt = ImportPasswordAttempt(choice.password, on: files)
            DispatchQueue.main.async { self?.rememberImportPassword(id: id, choice: choice, attempt: attempt) }
        }
    }

    /// Keeps the password for the books it opened, off the main thread since
    /// the Keychain may be slow, and then takes the question on. Escape can
    /// cancel a check already running: its password is neither saved nor
    /// applied to the next selection. A book deleted during the check has had
    /// its password forgotten already, so none is saved for it.
    @MainActor
    private func rememberImportPassword(id: UUID, choice: UnlockChoice, attempt: ImportPasswordAttempt) {
        guard importPasswordRequest?.id == id else { return }
        var attempt = attempt
        attempt.opened.removeAll { file in file.bookID.map { bookByID($0) == nil } ?? false }
        let store = CredentialStores.current
        CredentialStores.writes.async { [weak self, attempt] in
            var choice = choice
            for key in attempt.opened.compactMap(\.key) {
                let isKept = choice.remember && store.remember(choice.password, forBook: key)
                // Nor is one the Keychain refuses asked for again at once.
                if !isKept { CredentialStores.keepUntilOpened(choice.password, forBook: key) }
            }
            choice.password.wipe()
            DispatchQueue.main.async { self?.finishImportPassword(id: id, attempt: attempt) }
        }
    }

    /// What follows an attempt against the waiting books. After Escape, as
    /// the password was being saved, a book that was never added keeps none.
    @MainActor
    private func finishImportPassword(id: UUID, attempt: ImportPasswordAttempt) {
        guard var request = importPasswordRequest, request.id == id else {
            return attempt.opened.compactMap(\.key).forEach(forgetPassword(ofFile:))
        }
        request.remaining = attempt.locked
        request.opened += attempt.opened.count
        request.state.isWorking = false
        guard request.remaining.isEmpty else {
            request.state.wrongAttempts += 1
            request.state.failure = attempt.opened.isEmpty
                ? attempt.refusal
                : ProtectionWording.partlyOpened(request.opened, of: request.opened + request.remaining.count)
            importPasswordRequest = request
            VoiceOverAnnouncer.announce(request.state.failure ?? "")
            return
        }
        finishProtectedSelection(saying: request.opened == 0 ? nil : ProtectionWording.unlocked(books: request.opened))
        request.proceed()
    }

    /// Has VoiceOver hear that a question of the password sheet has ended:
    /// `outcome`, "Unlocked." or the like, when a password opened what it
    /// asked about.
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
    func tellQuestionEnded(saying outcome: String?) {
        #if os(macOS)
        if passwordSheetQuestion != nil {
            tellQuestionOnceLanded(after: outcome)
        } else if let outcome {
            VoiceOverAnnouncer.announce(outcome)
        }
        #else
        if let outcome { tellOfImport(outcome) }
        #endif
    }

    #if os(macOS)
    /// Has VoiceOver hear `outcome`, how the last question ended, and what
    /// the password sheet asks, in one announcement once it has landed in the
    /// field. Nothing is said of a question answered meanwhile, nor to a
    /// listener in another window, whose book it would cut into: the question
    /// after an import comes up unasked and waits, as the other import
    /// questions do (`ImportDecisionPresenter.userIsIn(_:)`).
    private func tellQuestionOnceLanded(after outcome: String? = nil) {
        guard let question = passwordSheetQuestion else { return }
        let landing = UnlockBookPanel.focusDelay + ImportDecisionSheet.announcementLag
        DispatchQueue.main.asyncAfter(deadline: .now() + landing) { [weak self] in
            guard let self, passwordSheetQuestion?.id == question.id, listenerPlace() == .library else { return }
            VoiceOverAnnouncer.announce(SentenceWording.joined((outcome.map { [$0] } ?? []) + [question.words]))
        }
    }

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

    /// Cancel Import: takes back every question about passwords still to be
    /// asked, about a selection or about books that came in locked, whose
    /// readers then don't open either. The question being asked goes too on
    /// the iPhone alone: the Mac's stays, since its sheet has a Cancel of
    /// its own.
    func withdrawProtectedImports() {
        let asked = booksAskedAbout
        waitingProtectedImports = []
        lockedArrivals = []
        #if os(iOS)
        importPasswordRequest = nil
        #endif
        let withdrawn = asked.subtracting(booksAskedAbout)
        waitingReaders.removeAll(where: withdrawn.contains)
    }

    /// The added books whose password a question asks for, or still will.
    private var booksAskedAbout: Set<UUID> {
        let questions = waitingProtectedImports + (importPasswordRequest.map { [$0] } ?? [])
        return Set(lockedArrivals + questions.flatMap(\.remaining).compactMap(\.bookID))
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
    /// cover the Library window, where that question is (Q30), unless the
    /// listener is in another one and has left the question (FU146). The
    /// iPhone's question covers the reader instead.
    func openReader(afterImportOf bookID: UUID) {
        #if os(macOS)
        if needsPasswordSheet, let here = windowRouter.libraryWindowInUse, !windowRouter.shows(here, whatCameUpIn: passwordWindow),
           bookByID(bookID) != nil, !booksAskedAbout.contains(bookID) { return readerOpener(bookID) }
        #endif
        waitingReaders.append(bookID)
        openWaitingReaders()
    }

    /// Opens the readers that waited, in order, unless another password is
    /// asked for by now. A book whose own password is asked for, or still to
    /// be (FU10), waits on, and one that has left the library opens none.
    private func openWaitingReaders() {
        #if os(macOS)
        guard !needsPasswordSheet else { return }
        #endif
        let asked = booksAskedAbout
        let bookIDs = waitingReaders.filter { !asked.contains($0) }
        waitingReaders.removeAll { !asked.contains($0) }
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
        guard let book = bookByID(bookID), !book.tmbDirectoryName.isEmpty, library.booksInPackage(of: bookID).count == 1 else {
            return finished(.failure(ProtectionWording.removeFailed))
        }
        if let refusal = textRewriteRefusal(of: bookID) { return finished(.failure(refusal)) }
        let file = book.bookFileURL
        guard UnlockedSources.hold(file) else { return finished(.failure(ProtectionWording.removeFailed)) }
        textRereads.begin(bookID, for: .passwordRemoval)
        Task {
            let removal = await OffMainWork.run {
                StorageBoundary.shared.perform(.textExtraction) { _ in
                    Result {
                        book.home.writePendingRecord(of: book.id)
                        if let held = UnlockedSources.sealedFile(for: file) {
                            return try BookProtection.apply(.remove(held), to: book).book
                        }
                        return try BookProtection.apply(.removeNative, to: book).book
                    }
                }
            }
            UnlockedSources.release(file)
            let outcome: OperationOutcome
            switch removal {
            case .success(let plain):
                publishReplacement(plain, of: book)
                bookUpdates.passwordRemoved(bookID: bookID, newHash: plain.md5Hash)
                outcome = .success(ProtectionWording.removed)
            case .failure(ProtectionRemoval.Failure.wouldChangeDocument):
                outcome = .failure(ProtectionWording.removeWouldChangeDocument)
            case .failure:
                outcome = .failure(ProtectionWording.removeFailed)
            }
            // Publish the new checksum before releasing the iPhone's hold
            // or letting sync, Replace Existing and quit proceed.
            textRereads.end(bookID)
            finished(outcome)
        }
    }

    /// The file changed while a reader may have moved. Take the newer
    /// numbers, never the words of an old position over a protected file.
    /// The index must follow the package before sync and quit are released.
    /// It counts as work on the book (`workKept`).
    private func publishReplacement(_ replacement: Book, of previous: Book) {
        updateBook(id: previous.id) { current in
            var next = replacement
            if current.readingPosition != previous.readingPosition {
                next.readingPosition = current.readingPosition
                next.readingPosition?.omitWords()
            }
            next.localVoiceSettings = current.localVoiceSettings
            current = next
        }
        // Keep the recovery record if the index cannot be written. The
        // persistence failure is reported by the normal library alert.
        home.writePendingRecord(of: previous.id)
        if home.saveAndWait(library) { PasswordChangeJournal.finish(previous.id) }
        if replacement.isProtectedForDisplay { ReadingStatsService.shared.omitTitles(of: [replacement.id]) }
        forgetPassword(ofFile: previous.md5Hash)
        workKept(previous.id)
    }

    /// Refuse unavailable books before the password field appears. The
    /// final exchange repeats the ownership and editing checks.
    func protectionRefusal(for book: Book, changing: Bool, access: MaintenanceFileAccess = .live) async -> String? {
        let jobs = PictureDescriptionJobs.shared
        if jobs.isRunning(book.id) { return PictureWording.waitForDescriptions }
        if book.format.isAudio { return ProtectionWording.audioRefusal }
        if book.isFeedItem && !changing { return ProtectionWording.feedRefusal }
        if textEditSessions.isEditing(book.id) { return ProtectionWording.editingRefusal }
        if reloadingWebBooks.contains(book.id) { return WebSourceWording.working }
        if library.booksInPackage(of: book.id).count > 1 { return ProtectionWording.unavailable }
        if let refusal = textEncodingChangeRefusal(of: book) { return refusal }
        let refusal: String? = await OffMainWork.run {
            DatalessFiles.withoutDownloading {
                if FileManager.default.fileExists(atPath: HeldTextReadings.file(of: book.id, home: book.home).path) {
                    return ProtectionWording.pendingScan
                }
                if access.fileInCloud(of: book, reading: .all) != nil ||
                    StoreFetch.pointer(in: book.tmbDirectory)?.files.contains(where: { !$0.onThisDevice && $0.travels }) == true {
                    return ProtectionWording.cloudRefusal
                }
                guard (try? BookProtection.checkedPackage(of: book)) != nil,
                      changing ? book.protectionScheme == .sealed : !book.isPasswordProtected
                else { return ProtectionWording.unavailable }
                return nil
            }
        }
        // The reader can have started a run while we examined the files.
        return jobs.isRunning(book.id) ? PictureWording.waitForDescriptions : refusal
    }

    /// Protect a book or change its password. An open book has
    /// already proved its password. A closed one needs the current one.
    /// A temporary book's is never remembered (FR131), whatever is asked.
    func setPassword(
        of id: UUID, changing: Bool, current: Secret?, password: Secret, remember: Bool,
        access: MaintenanceFileAccess = .live
    ) async -> OperationOutcome {
        guard let offered = bookByID(id), !password.isEmpty else { return .failure(ProtectionWording.unavailable) }
        if let refusal = await protectionRefusal(for: offered, changing: changing, access: access) { return .failure(refusal) }
        // A second window can add a note during the file check. Take
        // its latest row just before reserving this particular edition.
        guard let book = bookByID(id), book.filePath == offered.filePath, book.md5Hash == offered.md5Hash,
              book.format == offered.format, library.booksInPackage(of: id).count == 1,
              !textEditSessions.isEditing(id), !reloadingWebBooks.contains(id),
              textEncodingChangeRefusal(of: book) == nil else {
            return .failure(ProtectionWording.unavailable)
        }
        textRereads.begin(id, for: .passwordChange)
        defer { textRereads.end(id) }
        do {
            let result = try await OffMainWork.runThrowing {
                try StorageBoundary.shared.perform(.textExtraction) { _ in
                    book.home.writePendingRecord(of: id)
                    var edit = BookProtection.Edit.protect(password)
                    if changing {
                        let source = book.bookFileURL
                        let file: SealedFile
                        if let current { file = try SealedFile.unlock(source, password: current) }
                        else if let open = UnlockedSources.sealedFile(for: source) { file = open }
                        else { throw UnlockFailure.wrongPassword }
                        edit = .change(file, password)
                    }
                    return try BookProtection.apply(edit, to: book)
                }
            }
            if let file = result.file {
                UnlockedSources.holdReplacement(file, at: result.book.bookFileURL)
                defer { UnlockedSources.release(result.book.bookFileURL) }
                publishReplacement(result.book, of: book)
            }
            if remember, home == .shared {
                let store = CredentialStores.current
                let kept = await OffMainWork.run(on: CredentialStores.writes) {
                    store.remember(password, forBook: result.book.md5Hash)
                }
                if !kept { return .success(ProtectionWording.notRemembered) }
            }
            return .success(ProtectionWording.passwordSet)
        } catch let error as UnlockFailure {
            return .failure(error.words)
        } catch {
            return .failure(ProtectionWording.setFailed)
        }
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
    /// A private book's (FR131) lie in its own home, where nobody else saves
    /// (`settleAfterAStop(access:)`).
    func sweepLeftoversOfStoppedSaves(now: Date = Date(), completion: (@Sendable (_ epubs: Int) -> Void)? = nil) {
        // Only paths here: `bookFileURL` looks at the disk for each book.
        let books = library.books.filter { !$0.tmbDirectoryName.isEmpty }
            .map { (package: $0.tmbDirectory, epub: $0.format == .epub ? $0.filePath : nil) }
        let limit = now.addingTimeInterval(-AudioOriginalSweep.leftoverAge)
        let staging = home.directory ?? MachineLocalPaths.importStaging
        DispatchQueue.global(qos: .utility).async {
            var epubs = 0
            DatalessFiles.withoutDownloading {
                // A stopped reading may have left a partial, private
                // extraction even if the book since left the library.
                ImportStaging.removeAbandoned(in: staging, now: now)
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
    /// begins or stops saying "Locked" (FR41): the Mac's by a change of this
    /// model, the iPhone's by `lockedNotesChanged`, row by row.
    /// - Parameter changedBooks: Files sync has replaced, or nil at launch.
    func lookForProtectedBooks(among changedBooks: [Book]? = nil) {
        guard home == .shared else { return }
        let books = changedBooks ?? library.books
        // What the rows say now, asked before another pass, such as a reader that opens, can look at a file first.
        let shown = books.map(\.isProtectedForDisplay)
        let keepText = SealedText.preference.read(from: TextMouthRuntime.current.preferences)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var protectedIDs = Set<UUID>()
            var swept = Set<URL>()
            for book in books where !book.format.isAudio {
                let scheme = ProtectionDetector.scheme(ofFileAt: book.bookFileURL, format: book.format, afterReplacement: changedBooks != nil)
                guard scheme != nil else { continue }
                protectedIDs.insert(book.id)
                // An opt-out in Settings, in config.json or arriving with
                // the package also applies to an existing copy (FR41).
                StorageBoundary.shared.perform(.textExtraction) { _ in
                    DatalessFiles.withoutDownloading {
                        // A stop during password removal can leave its
                        // sibling stage before the exchange was journalled.
                        if let parent = SealedText.package(of: book)?.deletingLastPathComponent(), swept.insert(parent).inserted {
                            ImportStaging.removeAbandoned(in: parent)
                        }
                        BookProtection.discardDerivedReading(of: book)
                        if !keepText || !SealedText.enabled(for: book) { SealedText.remove(from: book) }
                    }
                }
            }
            let protected = protectedIDs
            BookProtection.discardPlainCopies(of: protected, home: .shared)
            let staleRows = books.filter { book in
                protected.contains(book.id) && ProtectionDetector.keptScheme(ofFileAt: book.bookFileURL) == .sealed
                    && book.withoutPrivateDetails(keepingUnknownKeys: changedBooks == nil) != book
            }
            let changed = Set(zip(books, shown).filter { book, wasProtected in book.isProtectedForDisplay != wasProtected }.map(\.0.id))
            guard !protected.isEmpty || !changed.isEmpty else { return }
            DispatchQueue.main.async {
                if !protected.isEmpty { ReadingStatsService.shared.omitTitles(of: protected) }
                // Sync installs the file first. Retire words left by the
                // old edition only while this is still the file we saw.
                for earlier in staleRows {
                    guard let row = self?.bookByID(earlier.id), row.md5Hash == earlier.md5Hash,
                          row.filePath == earlier.filePath, ProtectionDetector.keptScheme(ofFileAt: row.bookFileURL) == .sealed
                    else { continue }
                    self?.updateBook(id: row.id) {
                        $0 = $0.withoutPrivateDetails(keepingUnknownKeys: changedBooks == nil)
                    }
                }
                guard !changed.isEmpty else { return }
                self?.objectWillChange.send()
                self?.lockedNotesChanged.send(changed)
            }
        }
    }
}

// MARK: - The Panel in the Library Window

extension View {
    /// Shows the question about protected books being added, and the
    /// questions of an archive being imported, as a sheet. On the Mac one
    /// Library window shows it (`isHere`), and it `waits` there while another
    /// sheet goes first (`LibraryWindowSheets`).
    func importPasswordSheet(for libraryViewModel: LibraryViewModel, isHere: Bool = true, waits: Bool = false) -> some View {
        modifier(ImportPasswordPresenter(libraryViewModel: libraryViewModel, isHere: isHere, waits: waits))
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
    /// Whether this window is the one that asks.
    let isHere: Bool
    /// Whether another sheet of the window goes first.
    let waits: Bool
    /// Whether the sheet is up, which then waits for none.
    @State private var isUp = false

    /// Whether a password question is to be asked here now.
    private var isAsking: Bool {
        isHere && (isUp || !waits) && libraryViewModel.mayPresentImportSheet(.password) && libraryViewModel.needsPasswordSheet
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
                        importLocked: request.moment == .beforeAdding
                            ? { libraryViewModel.importProtectedBooksLocked() } : nil,
                        cancelTitle: request.moment == .beforeAdding ? ProtectionWording.cancel : ProtectionWording.importLocked,
                        cancelHint: request.moment == .beforeAdding ? nil : ProtectionWording.leaveLockedHint,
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
