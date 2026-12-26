import Foundation
import TextMouthBase
import TextMouthExport

/// One rendering of the Mac's edit bar over an iPhone list. Keep the books
/// in screen order, including when a reading list or a feed sets that order.
struct PhoneLibraryEdit {
    let listedBooks: [Book]
    let selected: [Book]
    let readingList: [ReadingListCommand]

    /// Both apps use the same selection and reading list rules. The phone
    /// has checks only, with no separate native List selection.
    init(books: [Book], checked: Set<UUID>, inList: Set<UUID>, atReadingList: Bool) {
        listedBooks = books
        selected = LibrarySelectionPolicy.selected(in: books, native: [], edit: checked)
        readingList = ReadingListCommand.editBarCommands(for: selected, inList: inList, atReadingList: atReadingList)
    }

    /// What Export is called for the checked books, or nil while none is
    /// checked. Count all checks, including downloaded feed items and books
    /// in the cloud. The sheet decides which kinds each book offers, and says
    /// what isn't downloaded, just as it does for one book or a folder (B187).
    var exportTitle: String? {
        selected.isEmpty ? nil : BookExportWording.commandTitle(count: selected.count)
    }

    /// A replacement import can reuse an ID and a title. A change in
    /// reading progress alone must never invalidate a check.
    static func sameBook(_ now: Book, _ then: Book) -> Bool {
        now.id == then.id && now.feedLink == then.feedLink && now.title == then.title
            && now.folderPath == then.folderPath && now.tmbDirectoryName == then.tmbDirectoryName
            && now.md5Hash == then.md5Hash && now.dateAdded == then.dateAdded
    }

    /// How many of the listed books are checked, in the words of the Mac's edit bar.
    var count: String {
        EditModeBar.accessibilityLabel(selectedCount: selected.count, totalCount: listedBooks.count)
    }

    /// `label` with the count after it, as in "Book Actions, 2 of 40 selected": what VoiceOver calls the two buttons that
    /// show even at the end of a long list.
    /// The count can't be their value, since SwiftUI hands a toolbar button's label on to UIKit but not its value
    /// (Book Actions had an empty one in iOS 27's simulator, December 20, 2026). The Sort button's label ends in its order
    /// for the same reason.
    func counted(_ label: String) -> String {
        SentenceWording.commaJoined([label, LibrarySubviewWording.selectedOf(selected: selected.count, total: listedBooks.count)])
    }

    /// Select All becomes Deselect All only on a nonempty, fully checked list.
    var deselects: Bool {
        EditModeBar.offersDeselectAll(selectedCount: selected.count, totalCount: listedBooks.count)
    }

    /// A mixed selection moves only ordinary books. Explain the others
    /// before opening the sheet as well as when it closes.
    var moveLabel: String {
        LibrarySubviewWording.moveToFolderLabel(count: selected.filter { !$0.isFeedItem }.count)
    }

    /// Preserve the reason for a dimmed button in the accessibility tree.
    var moveHint: String {
        if selected.isEmpty { return LibraryCloudWording.noBooksSelected }
        return LibraryTransitionWording.feedItemsLeft(titles: selected.filter(\.isFeedItem).map(\.title)) ?? ""
    }

    /// The name of the selection button, including the count where it applies.
    var selectAllLabel: String {
        EditModeBar.selectAllLabel(selectedCount: selected.count, totalCount: listedBooks.count)
    }
}

extension PhoneLibraryRows {
    /// Toggle the toolbar's Edit button, or enter from a listed book's Select.
    func toggleEditing(selecting id: UUID? = nil) {
        if let id {
            guard contains(.book(id)) else { return }
            editSelection = [id]
        } else {
            editSelection = editSelection == nil ? [] : nil
        }
    }

    /// Whether Edit Mode took the activation, leaving ordinary taps to Open.
    /// Keep the same row identity and let its selected trait say the change.
    func toggleCheck(_ id: UUID) -> Bool {
        guard let editSelection else { return false }
        if contains(.book(id)) {
            self.editSelection = LibrarySelectionPolicy.toggled(editSelection, id: id)
        }
        return true
    }

    /// Check only books the button named, even if sync just added a row.
    func selectAll(_ bar: PhoneLibraryEdit) {
        guard editSelection != nil else { return }
        editSelection = bar.deselects ? [] : unchangedIDs(from: bar.listedBooks)
    }

    /// Interruptions cancel consent, never the work of checking books.
    /// Only a change of Library folders ends the session. A reader or
    /// Search Library can cover this list and return to the same checks.
    func interruptEditing(from old: [PhoneRoute] = [], to new: [PhoneRoute] = []) {
        pendingRemovalID = nil
        /// Ignore screens that have no Library selection of their own.
        func folders(_ path: [PhoneRoute]) -> [String] {
            path.compactMap { route in
                guard case .folder(let path) = route else { return nil }
                return path
            }
        }
        if folders(old) != folders(new) { endEditing() }
    }

    /// Done and a scrub discard checks. Return whether a scrub was
    /// consumed before search or Back.
    @discardableResult
    func endEditing() -> Bool {
        guard editSelection != nil else { return false }
        editSelection = nil
        return true
    }
}

/// A stale question must never authorize a different set of books.
enum PhoneLibraryEditWording {
    /// Also used when sync changed the effect of deleting a book.
    static var changed: String { RemovalText.libraryChanged }
}

extension PhoneLibraryEdit {
    /// Queue the result behind the menu or question's dismissal and
    /// VoiceOver's return to the Library, which would cut it off (B232);
    /// cut off all the same, it is said again. Over a playing book, where
    /// the results' queue says nothing, it is said once, since the listener
    /// asked for it. A phone has no source window.
    @MainActor
    static func announceResult(_ words: String, from _: PlatformWindow? = nil) {
        let wait = VoiceOverAnnouncer.afterSheetDelay
        if VoiceOverAnnouncer.audioIsBusy {
            PhoneAnnouncer.say(words, after: wait)
        } else {
            PhoneAnnouncer.sayResult(words, after: wait)
        }
    }

    /// The buttons always ask, including when single-row Remove acts at once.
    /// The phone has no Trash and offers no choice to leave files behind.
    var removal: LibraryRemoveCommandWording {
        LibraryRemoveCommandWording(
            preferences: RemovalPreferences(confirmsFirst: true, movesToTrash: false), books: selected
        )
    }

    /// The open reader follows a move and closes before a deletion, a feed
    /// download's too (B184). Leave an export or transcription alone even if
    /// the book is also open. A cloud placeholder moves intact to Recently
    /// Deleted. Ordinary folder moves still wait for the files. A mixed move
    /// leaves feed downloads in place.
    static func fileRefusal(
        for books: [Book], moving: Bool, transcribing: UUID?, exporting: Set<UUID>,
        cloud: (UUID) -> BookCloudState?
    ) -> String? {
        if moving && books.allSatisfy(\.isFeedItem) {
            return LibraryTransitionWording.feedItemsLeft(titles: books.map(\.title))
        }
        var missing: [String] = []
        for book in books where !moving || !book.isFeedItem {
            if book.id == transcribing { return TranscriptionError.busy(book.title).localizedDescription }
            if exporting.contains(book.id) { return TextEncodingWording.exportingRefusal(bookTitle: book.title) }
            switch cloud(book.id) {
            case nil, .local, .downloaded: break
            case .downloading: missing.append(book.title)
            case .inCloud, .downloadFailed, .waitingForSync:
                if moving || book.isFeedItem { missing.append(book.title) }
            }
        }
        return missing.isEmpty ? nil : LibraryCloudWording.notDownloaded(titles: missing)
    }
}

/// The books named by one question, including the reach of the deletion at
/// the moment it was asked. Never let a later change to sync widen consent.
struct PhoneLibraryRemoval: Equatable {
    let id = UUID()
    let books: [Book]
    let syncIsOn: Bool
    /// Which selected books share files when the alert opens.
    var sharing: RemovalSharing?

    /// The shared title and destructive button name downloads when alone.
    var question: RemovalChoiceWording {
        RemovalChoiceWording(books: books, movesToTrash: false)
    }

    /// Downloads keep the feed's action. Even a mixed batch retains books.
    var buttonTitle: String {
        question.feedDownloads?.buttonTitle ?? PhoneRowWording.removalDeleteButton
    }

    /// Name both operations up front. Counting an episode as another
    /// book removal would misstate what happens on other devices.
    static func mixedTitle(for books: [Book]) -> String? {
        let downloads = books.filter(\.isFeedItem)
        guard !downloads.isEmpty, downloads.count < books.count else { return nil }
        let own = books.filter { !$0.isFeedItem }
        return SentenceWording.joined([
            RemovalChoiceWording(books: own, movesToTrash: false).title,
            FeedDownloadRemovalWording(.deletePermanently, items: downloads).confirmationTitle,
        ])
    }

    /// One confirmation covers both groups, each with its own count.
    var title: String { Self.mixedTitle(for: books) ?? question.title }

    /// In a mixed selection count the books and downloads separately.
    /// Only the library's own books disappear from other synced libraries.
    var message: String {
        message(sharing: sharing ?? RemovalSharing())
    }

    /// Only books that take a package with them reach Recently Deleted.
    /// The caller names the other books and explains their local removal.
    func message(sharing: RemovalSharing) -> String {
        let own = books.filter { !$0.isFeedItem && !sharing.staying.contains($0.id) && !sharing.earlier.contains($0.id) }
        let downloads = books.filter(\.isFeedItem)
        var parts: [String] = []
        if !own.isEmpty {
            parts.append(RemovalWording(.deletePermanently, books: own).removalSentence)
            parts.append(RecentlyDeletedWording.warning(RecentlyDeletedBooks.retention))
        } else if !sharing.staying.isEmpty {
            parts.append(RemovalWording(.keepFiles, books: books.filter { !$0.isFeedItem }).removalSentence)
        }
        if (!own.isEmpty || !sharing.staying.isEmpty) && (!syncIsOn || sharing.local.isEmpty) {
            parts.append(PhoneRowWording.removalReach(syncIsOn: syncIsOn, besideDownloads: !downloads.isEmpty))
        }
        if !downloads.isEmpty {
            parts.append(FeedDownloadRemovalWording(.deletePermanently, items: downloads).confirmationMessage)
        }
        return SentenceWording.joined(parts)
    }
}

extension PhoneLibraryRows {
    /// Bring pending library publications forward before acting. A replacement
    /// with the same ID, a changed feed link or a move during a question
    /// invalidates it. Reading progress alone never does.
    func currentSelection(matching expected: [Book]) -> [Book]? {
        guard editSelection != nil, !expected.isEmpty else { return nil }
        rebuild()
        guard let current = editBar?.selected, current.count == expected.count,
              zip(current, expected).allSatisfy({ PhoneLibraryEdit.sameBook($0, $1) }) else { return nil }
        return current
    }

    /// Every file command needs the same books in the same order: Export on
    /// opening its sheet, and again when Export or Share is pressed. The
    /// sheet and the sync commands have their own rules for books in the cloud.
    func checkedFiles(_ expected: [Book]) -> Result<[Book], LibraryEditFailure> {
        guard let books = currentSelection(matching: expected) else {
            return .failure(LibraryEditFailure(message: PhoneLibraryEditWording.changed))
        }
        return .success(books)
    }

    /// The checks can stay the same while a download finishes or a keep
    /// changes elsewhere. Even an equal count can name different books.
    /// Rebuild the command after the menu closes, just before running it.
    func checkedCloudCommand(
        _ offered: LibraryCloudCommand, for expected: [Book], in library: LibraryViewModel
    ) -> LibraryCloudCommand? {
        guard case .success(let books) = checkedFiles(expected) else { return nil }
        let commands = library.cloudCommands.syncedSelectionCommands(for: books, in: library)
        return commands.first {
            $0.kind == offered.kind && $0.books.elementsEqual(offered.books, by: { $0.id == $1.id })
        }
    }

    /// A move or deletion also needs exclusive access to the affected files.
    func checkedFiles(_ expected: [Book], moving: Bool) -> Result<[Book], LibraryEditFailure> {
        let selection = checkedFiles(expected)
        guard case .success(let books) = selection else { return selection }
        if let refusal = fileRefusal(for: books, moving: moving) { return .failure(LibraryEditFailure(message: refusal)) }
        return .success(books)
    }
}

/// A refusal is spoken directly before a sheet, or shown by the sheet itself.
extension LibraryViewModel {
    /// A single-row question can outlive the book or its download.
    /// Accept a newer reading position, but never a replacement or a
    /// feed item that became a library book under the same ID.
    func confirmedPhoneBook(_ requested: Book) -> Book? {
        guard let current = bookByID(requested.id), PhoneLibraryEdit.sameBook(current, requested) else { return nil }
        return current
    }

    /// Why `book` stays while it is transcribed or exported, or its audio
    /// editor records or is at work, or nil: its removal would throw that
    /// away. `cloud` says where its files are, for the iPhone, where a
    /// download under way keeps it too.
    func workRefusal(of book: Book, cloud: (UUID) -> BookCloudState? = { _ in nil }) -> String? {
        guard !audioEditorIsAtWork(book.id) else { return "\(book.title): \(RecentlyDeletedWording.busy)" }
        return PhoneLibraryEdit.fileRefusal(
            for: [book], moving: false, transcribing: TranscribedBooks.shared.transcribingBookID,
            exporting: BookExportModel.booksBeingExported, cloud: cloud
        )
    }

    /// Recheck every entry point before closing a reader. In particular
    /// a refused export must not stop a book playing behind Settings.
    func packageRemovalRefusal(_ book: Book) -> String? {
        guard !book.isFeedItem else { return nil }
        guard recentlyDeleted != nil else { return workRefusal(of: book) }
        if let reason = workRefusal(of: book, cloud: { BookCloudStates.shared.state(of: $0) }) { return reason }
        if let reason = textEncodingChangeRefusal(of: book) { return reason }
        if audioEditActivity.isBeingEdited(book.id) || textEditSessions.isEditing(book.id)
            || BookManifestEditSessions.shared.isEditing(book.id) || booksBeingFreed.contains(book.id) {
            return "\(book.title): \(RecentlyDeletedWording.busy)"
        }
        return nil
    }
}

extension PhoneLibraryRows {
    /// Recheck the exact subset the menu named. A sync that changed list
    /// membership must not turn "Remove 1 book" into "Remove 2 books".
    func changeReadingList(_ offered: ReadingListCommand, perform: (ReadingListCommand) -> Void) -> Bool {
        guard editSelection != nil, !offered.books.isEmpty else { return false }
        rebuild()
        guard let current = editBar?.readingList.first(where: { $0.kind == offered.kind }),
              current.books.count == offered.books.count,
              zip(current.books, offered.books).allSatisfy({ PhoneLibraryEdit.sameBook($0, $1) }) else { return false }
        perform(current)
        // In Reading List the books just taken off disappear and lose their
        // checks. Elsewhere a second action on the same books is still useful.
        rebuild()
        return true
    }

    /// Wrap the folder sheet's own operation, so even a retry or a trip
    /// through New Folder checks the selection again on pressing Move.
    /// A rollback leaves everything checked. On success only feed items stay
    /// checked, including in All Items where moving doesn't hide a row.
    func checkingMoves(_ operations: PhoneFolderOperations) -> PhoneFolderOperations {
        var checked = operations
        checked.moveBooks = { books, destination in
            switch self.checkedFiles(books, moving: true) {
            case .failure(let reason):
                return .failure(reason.message)
            case .success(let current):
                guard self.hasDestination(destination) else {
                    return .failure(MoveToLibraryError.folderMissing.localizedDescription)
                }
                let outcome = await operations.moveBooks(current, destination)
                defer { self.rebuild() }
                guard outcome.succeeded else { return outcome }
                let own = current.filter { !$0.isFeedItem }
                self.editSelection?.subtract(own.map(\.id))
                // Include only actual changes of folder. Hand the sheet
                // one announcement including any downloads left behind.
                let count = own.filter { $0.folderPath != destination }.count
                let moved = LibraryTransitionWording.movedBooks(count)
                return .success(PhoneAnnouncer.joined([moved, outcome.message ?? ""]))
            }
        }
        return checked
    }

    /// Asking again, even about the same books, supersedes the old alert.
    func removalQuestion(for books: [Book], syncIsOn: Bool, sharing: RemovalSharing? = nil) -> PhoneLibraryRemoval {
        let question = PhoneLibraryRemoval(books: books, syncIsOn: syncIsOn, sharing: sharing)
        pendingRemovalID = question.id
        return question
    }

    /// Whether the question `request` still describes what would go, and how
    /// far: asked before a conversion is stopped, or an edit asked about, for
    /// a removal that would only be refused. The question stays unanswered,
    /// and work on a book is no reason yet: the wait may end it.
    func stillAsks(_ request: PhoneLibraryRemoval, syncIsOn: Bool) -> Bool {
        pendingRemovalID == request.id && request.syncIsOn == syncIsOn && currentSelection(matching: request.books) != nil
    }

    /// Answer a removal question once. The removal closes the readers of
    /// what goes through readerCloser, as for a single book. Let the shared
    /// removal report name successes and failures together, then rebuild to
    /// keep only the failed, still-visible rows checked.
    func removeConfirmed(
        _ request: PhoneLibraryRemoval, syncIsOn: Bool,
        remove: ([Book]) -> OperationOutcome
    ) -> OperationOutcome {
        // Consume even on total failure, when the checks are unchanged.
        guard pendingRemovalID == request.id else { return .failure(PhoneLibraryEditWording.changed) }
        pendingRemovalID = nil
        guard request.syncIsOn == syncIsOn else { return .failure(PhoneLibraryEditWording.changed) }
        switch checkedFiles(request.books, moving: false) {
        case .failure(let reason):
            return .failure(reason.message)
        case .success(let current):
            let outcome = remove(current)
            rebuild()
            if outcome.succeeded { endEditing() }
            return outcome
        }
    }
}
