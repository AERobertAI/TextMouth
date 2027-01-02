import Foundation
import TextMouthArchives
import TextMouthParsers

// MARK: - Opening a Protected Book (FR41)

extension ReaderViewModel {

    /// Whether the book is to be unlocked before it is read. One that
    /// another window has unlocked is held for this window too, so that it
    /// stays unlocked here once that window closes.
    func mustUnlockFirst() -> Bool {
        if !holdsUnlockedBook && !hasClosed { holdsUnlockedBook = UnlockedSources.hold(book.bookFileURL) }
        if holdsUnlockedBook {
            libraryViewModel.protectEarlierNotes(of: book.id)
            let record = libraryViewModel.bookByID(book.id) ?? book
            book.bookmarks = record.bookmarks
            let reading = record.openingBookmarks()
            bookmarks = reading.marks
            if reading.damaged { announceToVoiceOver(ProtectionWording.notesFailed) }
        }
        return !holdsUnlockedBook && book.isLocked
    }

    /// Starts unlocking the book before it is read: every password this
    /// device remembers is tried first, the book's own and then the others,
    /// newest first (books from one source often share a password), and the
    /// person is asked only when none opens it. Runs off the main thread,
    /// since a large archive takes a moment to open.
    func beginUnlocking() {
        isLoading = true
        let book = self.book
        loadQueue.async { [weak self] in
            let opened = Self.openWithRememberedPassword(book)
            DispatchQueue.main.async {
                guard let self else {
                    if opened { UnlockedSources.release(book.bookFileURL) }
                    return
                }
                guard !self.hasClosed else {
                    if opened { UnlockedSources.release(book.bookFileURL) }
                    return
                }
                if opened {
                    self.takeHold(on: book)
                    self.unlockPrompt = nil
                    self.loadContent()
                } else {
                    // Ask: the panel takes the place of the book.
                    self.unlockPrompt = UnlockPromptState()
                    self.isLoading = false
                    self.announceToVoiceOver(ProtectionWording.heading(title: book.title))
                }
            }
        }
    }

    /// The attempt that began with `opened`, this reader's book as it was then, has unlocked it. The library may have moved
    /// the book meanwhile, or Save to Library copied it (FR131), and then the hold goes along to where its file is now.
    private func takeHold(on opened: Book) {
        holdsUnlockedBook = true
        followMove(from: opened)
    }

    /// Opens `book` with a password given before, if one fits: the one typed
    /// as it was added, which serves this once, then its own remembered one,
    /// then every other. Nothing is asked and nothing is said.
    ///
    /// A temporary book (FR131) tries what is remembered and takes nothing: the password typed as a book was added
    /// waits for that book, which can be the same file in the library.
    /// - Returns: Whether the book is now unlocked for this reader, holding it once.
    nonisolated static func openWithRememberedPassword(_ book: Book) -> Bool {
        let typed = book.belongsToSharedLibrary ? CredentialStores.takeTyped(forBook: book.md5Hash).map { [$0] } ?? [] : []
        let remembered = ArchiveKeyBudget.forAttempt()
        for var candidate in typed + CredentialStores.current.candidates(forBook: book.md5Hash) {
            defer { candidate.wipe() }
            do {
                try remembered.sharing {
                    try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: candidate)
                }
                return true
            } catch UnlockFailure.wrongPassword, UnlockFailure.wrongPasswordOrDamaged {
                continue
            } catch {
                // Too large, damaged, unsupported or not protected: no password helps.
                return false
            }
        }
        return false
    }

    /// Tries the password the person typed (the panel's Unlock). A wrong one
    /// says so, aloud and in a line of text, and leaves the field focused.
    func submitUnlock(_ choice: UnlockChoice) {
        guard var prompt = unlockPrompt, !prompt.isWorking else { return }
        prompt.isWorking = true
        prompt.failure = nil
        unlockPrompt = prompt
        announceToVoiceOver(ProtectionWording.unlocking)
        let book = self.book
        loadQueue.async { [weak self] in
            var outcome: Result<Void, UnlockFailure> = .success(())
            do {
                try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: choice.password)
            } catch let failure as UnlockFailure {
                outcome = .failure(failure)
            } catch {
                outcome = .failure(.damaged)
            }
            let finished = outcome
            DispatchQueue.main.async { Self.unlockEnded(finished, choice: choice, book: book, for: self) }
        }
    }

    /// Hands the outcome of an attempt to `reader`. One that is gone, its
    /// window closed while the password was tried, leaves the book locked: it
    /// would open without its password until TextMouth quits.
    static func unlockEnded(_ outcome: Result<Void, UnlockFailure>, choice: UnlockChoice, book: Book, for reader: ReaderViewModel?) {
        if let reader { return reader.finishUnlock(outcome, choice: choice, book: book) }
        if case .success = outcome { UnlockedSources.release(book.bookFileURL) }
    }

    /// What follows an attempt: on success, the password is remembered when
    /// asked (unless it is being taken off the book), off the main thread
    /// since the Keychain may be slow, and the book goes on to open. A temporary book's password is never remembered
    /// (FR131): the book leaves nothing behind, in the Keychain either.
    private func finishUnlock(_ outcome: Result<Void, UnlockFailure>, choice: UnlockChoice, book: Book) {
        guard case .success = outcome, choice.remember, !hasClosed, book.belongsToSharedLibrary else {
            return takeUnlockOutcome(outcome, choice: choice, book: book, kept: true)
        }
        let store = CredentialStores.current
        CredentialStores.writes.async { [weak self] in
            let kept = store.remember(choice.password, forBook: book.md5Hash)
            DispatchQueue.main.async {
                guard let self else { return UnlockedSources.release(book.bookFileURL) }
                self.takeUnlockOutcome(outcome, choice: choice, book: book, kept: kept)
            }
        }
    }

    /// What the attempt leads to, once a password asked to be remembered has
    /// been (`kept` says whether it was): the password is removed when asked,
    /// and the book loads; on failure, the panel says why.
    private func takeUnlockOutcome(
        _ outcome: Result<Void, UnlockFailure>, choice: UnlockChoice, book: Book, kept: Bool
    ) {
        var choice = choice
        defer { choice.password.wipe() }
        guard !hasClosed else {
            if case .success = outcome { UnlockedSources.release(book.bookFileURL) }
            return
        }
        switch outcome {
        case .success:
            takeHold(on: book)
            unlockPrompt = nil
            // The library's row stops saying "Locked".
            libraryViewModel.objectWillChange.send()
            if choice.removePassword {
                removePasswordThenLoad()
            } else {
                announceToVoiceOver(kept ? ProtectionWording.unlocked : ProtectionWording.rememberFailed)
                loadContent()
            }
        case .failure(.notProtected):
            // Another window took the password off meanwhile.
            unlockPrompt = nil
            loadContent()
        case .failure(let failure):
            var prompt = unlockPrompt ?? UnlockPromptState()
            prompt.isWorking = false
            if failure == .wrongPassword || failure == .wrongPasswordOrDamaged { prompt.wrongAttempts += 1 }
            prompt.failure = failure.words
            unlockPrompt = prompt
            announceToVoiceOver(failure.words)
        }
    }

    /// Whether Remove Password can be offered for the open book (FU09): it
    /// is protected, this reader holds it unlocked, and it is not already
    /// being removed.
    var canRemovePassword: Bool {
        holdsUnlockedBook && !isRemovingPassword && !hasClosed
    }

    /// Takes the password off the open book's file, once the listener has
    /// said so (`removePasswordQuestion(of:isAsked:)`), exactly as the unlock
    /// panel's checkbox does, and says what came of it. The book on screen
    /// stays where it is. A reader that has closed meanwhile does nothing.
    func removePassword() {
        guard canRemovePassword else { return }
        takePasswordOff { [weak self] message in
            // The question has just closed, and VoiceOver's landing after it
            // would cut off words said at once.
            VoiceOverAnnouncer.announceAfterSheetCloses(message, from: self?.hostWindow)
        }
    }

    /// The unlock panel's removal: the password comes off, then the book is
    /// loaded as any other. A write that fails leaves the file as it was and
    /// the book unlocked for now, which loads as usual.
    private func removePasswordThenLoad() {
        takePasswordOff { [weak self] message in
            guard let self, !self.hasClosed else { return VoiceOverAnnouncer.announce(message) }
            self.announceToVoiceOver(message)
            self.loadContent()
        }
    }

    /// Has the library rewrite the book's file without its password, which
    /// goes on though this reader closes, and hands `finished` what to say
    /// of it.
    private func takePasswordOff(then finished: @escaping @MainActor (_ message: String) -> Void) {
        isRemovingPassword = true
        libraryViewModel.removePassword(of: book.id) { [weak self] outcome in
            self?.isRemovingPassword = false
            finished(outcome.message ?? "")
        }
    }

    /// The book's file has no password any more, whichever of its windows
    /// took it off: nothing needs holding, and a window that asks for the
    /// password opens the book.
    func followRemovedPassword(newHash: String) {
        releaseUnlockedBook()
        if let restored = libraryViewModel.bookByID(book.id) {
            book.format = restored.format
            book.bookmarks = restored.bookmarks
            bookmarks = restored.readerBookmarks
        }
        book.becomeBook(withoutPassword: newHash)
        if unlockPrompt != nil {
            unlockPrompt = nil
            loadContent()
        }
    }

    /// Lets go of this reader's hold on its book's plain form; the last
    /// window to close frees it. Called when the reader closes.
    func releaseUnlockedBook() {
        guard holdsUnlockedBook else { return }
        holdsUnlockedBook = false
        UnlockedSources.release(book.bookFileURL)
        // The row says "Locked" again once the last window lets go.
        libraryViewModel.objectWillChange.send()
    }
}

extension UnlockFailure {
    /// Why the password typed did not open the book, for the panel and VoiceOver.
    var words: String {
        switch self {
        case .wrongPassword: ProtectionWording.wrongPassword
        case .wrongPasswordOrDamaged: RARWording.wrongPasswordOrDamaged
        case .unsupported: ProtectionWording.unsupported
        // The generic size refusal is shared by compressed formats.
        case .tooLarge: TarWording.tooLarge
        // Collections ask separately. Here a RAR is always a comic.
        case .missingVolume: PageImageWording.splitArchive
        case .unusableName: ArchiveStandInWording.unusableName
        case .readFailed: SevenZipWording.readFailed
        case .damaged, .notProtected: ProtectionWording.damaged
        }
    }
}
