import Foundation
import TextMouthBase

/// How the app answers commands in Terminal (FR132). Each answer is one
/// uninterrupted step on the main actor, so that nothing changes between the
/// last look at a book and its removal.
///
/// A removal goes the way of the library's own, by the same checks and the
/// same functions. Two things differ. The command says what becomes of the
/// files, so the preference about the Trash isn't read. And what the app
/// would close, stop or ask about first keeps the book: a command touches
/// nothing that the listener has open.
extension LibraryViewModel {
    /// Answers `request` of `command`. Nil for an import, which has begun or
    /// waits for its turn: all there is to say of it follows in its own talk.
    func answer(_ request: AppRequest, of command: AppConnection) -> AppAnswer? {
        let answer = self.answer(request) { command.isOpen }
        guard case .importItem(let order) = request, answer == .importing else { return answer }
        let progress = importProgress
        let talk = ImportTalk(with: command, about: order.file.lastPathComponent) { hasBegun in
            // Before its turn the line in the window is about another import,
            // unless a move of the library holds all of them.
            hasBegun || StorageBoundary.shared.heldFor != nil ? progress.state.message : StorageWork.importing.waitingMessage
        }
        enqueueImport { [self] in
            guard talk.begin() else { return }
            // Cancel in the Library window ends this import along with the
            // app's own. Control-C ends no other.
            (ImportCancellation.current ?? talk.cancellation).whileRunning({ talk.cancellation.cancel() }) {
                ImportCancellation.$current.withValue(talk.cancellation) {
                    TerminalImport(order, into: self, telling: talk).run()
                }
            }
        }
        return nil
    }

    /// Answers `request`.
    /// - Parameters:
    ///   - trash: Moves an item to the Trash and says where it is there; a
    ///     test gives its own.
    ///   - isWanted: Whether the command still waits for the answer. For one
    ///     that was stopped, nothing is removed any more.
    func answer(
        _ request: AppRequest, trash: (URL) throws -> URL? = LibraryViewModel.putInTrash, isWanted: () -> Bool
    ) -> AppAnswer {
        do {
            if let away = dataDirectoryUnavailability {
                if away.isGettingFromCloud { return .notYet }
                throw AppRefusal(code: .unavailable, words: away.explanation)
            }
            switch request {
            case .findBooks(let names):
                let books = library.books.filter(\.belongsToSharedLibrary)
                return .found(names.map { TMouth.books(named: $0, in: books).map { FoundBook($0) } })
            case .offerRemoval(let book, let way):
                return .offered(try offerRemoval(of: book, way).offer)
            case .removeBook(let agreed):
                let (row, offer) = try offerRemoval(of: agreed.book, agreed.way)
                guard offer == agreed else { throw Self.changed(agreed.book) }
                return try isWanted() ? remove(row, agreed.way, trash: trash) : .notYet
            case .importItem(let order):
                try requireChangeable()
                guard order.folder.isEmpty || library.existingFolder(equivalentTo: order.folder) != nil else {
                    throw AppRefusal(code: .noFolder, words: TMouthWording.noFolder(order.folder))
                }
                return isWanted() && !ImportTalk.isFull ? .importing : .notYet
            case .openBook(let id):
                try requireFilesAtRest()
                guard library.books.contains(where: { $0.id == id && $0.belongsToSharedLibrary }) else {
                    throw AppRefusal(code: .changed, words: AudioEditError.bookNotInLibrary.localizedDescription)
                }
                guard isWanted() else { return .notYet }
                readerOpener(id)
                return .opened
            }
        } catch {
            return .refused(error as? AppRefusal ?? AppRefusal(code: .failed, words: error.localizedDescription))
        }
    }

    /// Moves the item at `url` to the Trash and returns where it is there.
    nonisolated static func putInTrash(_ url: URL) throws -> URL? {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        return place as URL?
    }

    /// Throws why the library's files can't be used now: they are being moved
    /// or repaired.
    private func requireFilesAtRest() throws {
        guard let reason = StorageBoundary.shared.heldFor else { return }
        throw AppRefusal(code: .unavailable, words: StorageBusyError(reason: reason).localizedDescription)
    }

    /// Throws why no book can join or leave the library now: its files can't
    /// be used, or its list can't be saved.
    private func requireChangeable() throws {
        try requireFilesAtRest()
        // A list whose last save failed is saved again first: the old one
        // would bring a removed book back later, without its files.
        guard maySyncNow, !syncUnsavedRecords.index || LibraryPersistenceService.saveAndWait(library) else {
            throw AppRefusal(code: .unavailable, words: reasonIndexWasNotSaved)
        }
    }

    // MARK: - The Terms

    /// The row of `book`, if it is still the book the command found, and what
    /// its removal would do, in the words of the app's own question. Throws
    /// why it can't go.
    private func offerRemoval(of book: FoundBook, _ way: RemovalMode) throws -> (row: Book, offer: RemovalOffer) {
        try requireChangeable()
        // A removal takes every row with the ID, so there may be no other.
        let rows = library.books.filter { $0.id == book.id }
        guard rows.count == 1, let row = rows.first, row.belongsToSharedLibrary, FoundBook(row) == book else {
            throw Self.changed(book)
        }
        if let refusal = refusal(of: row) { throw refusal }

        let sharing = removalSharing([row])
        let syncIsOn = SyncCenter.shared.maySendRemovals(from: self)
        let wording = RemovalWording(way, count: 1, title: book.titleAndAuthor)
        // Files that stay for another book go nowhere, whatever was asked.
        let effect = sharing.staying.contains(row.id)
            ? wording.removalSentence
            : SentenceWording.joined(
                [wording.confirmationMessage] + RemovalWording.syncSentences(syncIsOn: syncIsOn && sharing.local.isEmpty)
            )
        let question = deletionMessage(effect, deleting: [row], sharing: sharing, syncIsOn: syncIsOn)
        return (row, RemovalOffer(book: book, way: way, question: question))
    }

    /// Why `row` stays: it belongs to a feed, or something has it open or
    /// works on it. Work that ends by itself is named, so that the listener
    /// knows what to wait for.
    private func refusal(of row: Book) -> AppRefusal? {
        let id = row.id
        if row.isFeedItem {
            return Self.refusal(.feedItem, row.title, FeedItemPackageError.staysInItsFeed.localizedDescription)
        }
        if isBookOpenNow(id) || playingBookID() == id {
            return Self.refusal(.open, row.title, FeedDownloadInUseError(title: row.title, use: .openInReader).localizedDescription)
        }
        if let words = packageRemovalRefusal(row) ?? readingAgainRefusal(of: id) { return AppRefusal(code: .busy, words: words) }
        if PictureDescriptionJobs.shared.isRunning(id) { return Self.refusal(.busy, row.title, PictureWording.waitForDescriptions) }
        if oggConversion.pendingBookIDs.contains(id) { return Self.refusal(.busy, row.title, ReaderOggWording.beingConverted) }
        guard !isBookBusyForSync(id), !reloadingWebBooks.contains(id), !BookManifestEditSessions.shared.isEditing(id),
              !removalWaits(for: [id]) else {
            return Self.refusal(.busy, row.title, RecentlyDeletedWording.busy)
        }
        return nil
    }

    /// A refusal about the book titled `title`.
    private static func refusal(_ code: AppRefusal.Code, _ title: String, _ reason: String) -> AppRefusal {
        AppRefusal(code: code, words: SentenceWording.labelled(title, reason))
    }

    /// The refusal of a book that isn't what the listener was asked about.
    private static func changed(_ book: FoundBook) -> AppRefusal {
        refusal(.changed, book.title, RemovalText.libraryChanged)
    }

    // MARK: - The Removal

    /// Removes `row` in the way the listener agreed to, and says so once its
    /// files are where they should be and the library's list is saved
    /// without it.
    private func remove(_ row: Book, _ asked: RemovalMode, trash: (URL) throws -> URL?) throws -> AppAnswer {
        let files = MaintenanceFileAccess.live
        let package = row.tmbDirectory
        let hadFiles = !files.isGone(package)
        let wording = RemovalWording(asked, count: 1, title: row.title)
        var way = asked
        var report = wording.completionMessage
        if asked == .keepFiles {
            let problems = takeOutOfLibraryOnly([row])
            if let reason = problems.refused.first { throw AppRefusal(code: .failed, words: asked.failureMessage([reason])) }
            if let left = Self.libraryOnlyRemovalProblems(refused: [], recordsLeft: problems.recordsLeft) {
                report = SentenceWording.joined([report, left])
            }
        } else {
            var pending: [UUID] = []
            do {
                let filesStay = try removeWithFiles(row, shared: RemovalPackages(library), removed: [], pending: &pending) {
                    // Nothing is deleted in place of a Trash that fails. And
                    // the book keeps its row, with its place, unless the disk
                    // shows its files gone, and in the Trash if they went there.
                    var hasArrived = asked == .deletePermanently || !hadFiles
                    try FileImportService.deleteBookPackage($0, movesToTrash: asked == .moveToTrash) { url in
                        hasArrived = try trash(url).map { !files.isGone($0) } ?? false
                    }
                    guard hasArrived, files.isGone(package) else { throw LibraryEditFailure(message: TMouthWording.failed) }
                }
                if filesStay { (way, report) = (.keepFiles, wording.completionLeavingFiles) }
            } catch {
                let reason = SentenceWording.labelled(row.title, error.localizedDescription)
                throw AppRefusal(code: .failed, words: asked.failureMessage([reason]))
            }
        }
        // A book whose files were missing already has only left the list.
        if !hadFiles { (way, report) = (.keepFiles, RemovalMode.removedSentence(RemovalText.quoted(row.title))) }
        guard LibraryPersistenceService.saveAndWait(library) else {
            throw AppRefusal(code: .notSaved, words: SentenceWording.joined([report, reasonIndexWasNotSaved]))
        }
        return .removed(way, report: report)
    }
}
