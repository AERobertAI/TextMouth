import SwiftUI
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// Why a typed book or a recording did not join the library: its index, which
/// has to name the book before the draft or the take may go, could not be
/// saved. `reason` is the whole sentence.
private struct LibraryIndexNotSaved: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// The questions imports ask the user (TODO I01): whether to replace or keep
/// a duplicate, whether to delete an original file, and whether to put a ZIP
/// archive's books in a new folder.
///
/// Imports finish one after another off the main thread and go on while a
/// question waits, so every question is queued in `importDecisions`, holding
/// everything its answer acts on, and asked one at a time in order. An
/// answer reaches only the question it was given to
/// (`answerImportDecision(_:with:)`): that question's own books and files,
/// captured when its import finished, and its own request to open the book.
/// Cancelling a question settles that question alone; the import overlay's
/// Cancel withdraws every question of the batch it stops
/// (`withdrawCancelledImportDecisions()`).
extension LibraryViewModel {

    /// How a duplicate's new copy that cannot be discarded is reported.
    private static var discardFailureContext: String { LibraryViewModelWording.couldNotDiscardDuplicateImport }

    // MARK: - Asking

    /// Asks `decision` once every question queued before it is settled. A
    /// question whose batch was cancelled is withdrawn at once instead,
    /// unasked (`withdraw(_:)`). When it was about a duplicate, its import
    /// ran to its end and still brought no book in, so it is told of as one
    /// that Cancel stopped (B85).
    func ask(_ decision: ImportDecision) {
        guard !decision.request.isCancelled else {
            withdraw(decision)
            if case .duplicate = decision.kind { tellImportCancelled() }
            return
        }
        importDecisions.enqueue(decision)
    }

    /// The words the question sheet shows, and VoiceOver speaks, for the
    /// question being asked; nil while none is. A duplicate names the copy
    /// it matches now, and says so when its files stay for another book, as
    /// `removeReplacedPackage(of:)` leaves them. An original file's question
    /// follows the Trash preference in force, which its deletion reads too.
    var currentImportDecisionWording: ImportDecisionWording? {
        guard let decision = importDecisions.current else { return nil }
        var match: Book?
        if case .duplicate(let duplicate) = decision.kind {
            match = duplicateMatch(for: duplicate.book)
        }
        return ImportDecisionWording(
            for: decision,
            position: importDecisions.position,
            total: importDecisions.total,
            matchingTitle: match?.title,
            matchingFormat: match?.format,
            movesToTrash: removalPreferences.movesToTrash,
            existingFilesStay: match.map { allFilesStay(removing: [$0]) } ?? false
        )
    }

    // MARK: - Duplicate Detection

    /// The books Find Duplicate Books scans: the library's own, never a
    /// feed's items (FR11), which belong to their feed, where one file may
    /// come from two shows.
    var booksForDuplicateScan: [Book] {
        library.libraryBooks
    }

    /// The book in the library that `book` is a copy of: one with the same
    /// file content, or failing that one imported from the same source path,
    /// or, for a book added from a web address, one added from the same
    /// address (FU24, the user's answer to question 4: a known address
    /// offers what a duplicate file does). Nil when the library holds no copy.
    func duplicateMatch(for book: Book) -> Book? {
        /// Whether `existing` was imported from the same source path as `book`.
        func isFromSameSource(_ existing: Book) -> Bool {
            guard let sourcePath = book.sourceFilePath, !sourcePath.isEmpty else { return false }
            return existing.sourceFilePath == sourcePath
        }
        // Only the library's own books: a feed's item may carry the same file
        // as a book, as two shows can carry one file (FR11).
        let others = library.libraryBooks.lazy.filter { $0.id != book.id }
        // An edited recording can still be this import's earlier copy.
        // Only the question uses this evidence, never lookForFile or Delete.
        if let exact = others.first(where: { $0.md5Hash == book.md5Hash }) { return exact }
        if book.format.isAudio, !book.md5Hash.isEmpty,
           let edited = others.first(where: { $0.format.isAudio && $0.audioImportHash == book.md5Hash }) { return edited }
        return others.first(where: isFromSameSource)
            ?? book.webSource.flatMap { bookAdded(fromWebAddress: $0.address, archiveMember: $0.archiveMember, besides: book.id) }
    }

    /// Looks at the files of the library's books whose rows have `checksum`, before an import compares by it, and gives each
    /// row that certainly has another file's checksum its own file's (B254). By a wrong one a new book passed for one the
    /// library has: an archive's was left out, and the archive deleted.
    ///
    /// It reads whole files, so it is called on the import queue, never on the main thread.
    @discardableResult
    nonisolated func lookForFile(withChecksum checksum: String) -> LibraryChecksumMatch {
        let books = DispatchQueue.main.sync { library.libraryBooks.filter { $0.md5Hash == checksum } }
        var match = LibraryChecksumMatch.none
        for book in books {
            switch checkChecksum(of: book) {
            case .isTheFiles:
                // Prefer a recording if another format happens to have the same bytes.
                if case .verified(let first) = match, first.format.isAudio || !book.format.isAudio { break }
                match = .verified(book)
            case .isUnproven, nil: if match == .none { match = .unproven }
            case .isAnothers: break
            }
        }
        return match
    }

    /// Reads the files of `book`, and gives its row their checksum when the row certainly has another file's.
    /// - Parameter countsAudioEdits: As `BookFileReading.verdict(on:countsAudioEdits:isHeldElsewhere:)` has it.
    /// - Returns: What the files say of the row's checksum, or nil when they can't be read now.
    private nonisolated func checkChecksum(of book: Book, countsAudioEdits: Bool = false) -> BookFileReading.Verdict? {
        autoreleasepool {
            let outcome = try? BookFileReading.read(book, check: ImportCancellation.throwIfCancelled)
            guard case .read(let reading) = outcome else { return nil }
            let verdict = reading.verdict(on: book, countsAudioEdits: countsAudioEdits)
            if verdict == .isAnothers {
                DispatchQueue.main.sync { correctChecksum(of: book, to: reading.checksum, countsAudioEdits: countsAudioEdits) }
            }
            return verdict
        }
    }

    /// Looks at the files of the books whose rows have one of `checksums`, by which a sync left another device's new book
    /// out (B269). A row that certainly has another file's checksum gets its own file's, and the next sync adds the book.
    ///
    /// Every sync leaves the same books out again, and one comes every few minutes. So each checksum is looked at once in a
    /// launch, off the main thread, and only the files are read that can show it to be wrong. None is downloaded.
    func lookAtFiles(withChecksums checksums: Set<String>) {
        let unseen = checksums.subtracting(checksumsLookedAt)
        guard !unseen.isEmpty else { return }
        checksumsLookedAt.formUnion(unseen)
        let books = library.libraryBooks.filter { unseen.contains($0.md5Hash) }
        let earlier = checksumLook
        checksumLook = Task {
            // One look at a time, however many books a first sync leaves out.
            await earlier?.value
            let hasCorrected = await OffMainWork.run(on: .global(qos: .utility)) {
                var hasCorrected = false
                for book in books where BookFileReading.canShowAnothersChecksum(of: book) {
                    if self.checkChecksum(of: book, countsAudioEdits: true) == .isAnothers { hasCorrected = true }
                }
                return hasCorrected
            }
            if hasCorrected { SyncCenter.shared.applyAtNextSync() }
        }
    }

    /// Gives the row of `book` the checksum of the file it holds, which a reading found to be another than the row's
    /// (B254). A row that changed since the reading keeps its own.
    func correctChecksum(of book: Book, to checksum: String, countsAudioEdits: Bool = false) {
        guard let row = bookByID(book.id), row.md5Hash == book.md5Hash, row.filePath == book.filePath else { return }
        updateBook(id: book.id) { row in
            // A legacy edit can still have its archive's checksum (B269).
            // Keep it for the import question and for unedited tracks.
            if countsAudioEdits && row.format.isAudio { row.takeEditedAudioHash(checksum) }
            else { row.md5Hash = checksum }
        }
        DiagnosticLog.event(.storage, "CHECKSUM_CORRECTED: a book's row had another file's checksum, and has its own file's now")
    }

    /// Adds `book` to the library or, when the library already holds a copy
    /// of it, queues the question whether to replace that copy, keep both,
    /// or discard the new one. The new copy's package, which its import has
    /// already published, is marked first as waiting for that answer
    /// (`DuplicateQuestionMarker`), since the question lives only in memory.
    ///
    /// - Parameters:
    ///   - originalURL: The file the book was imported from, which the
    ///     "After Importing a Book" preference may delete once the book is
    ///     kept; nil when it must stay.
    ///   - warning: What the new book is missing, told with the question
    ///     when one is needed.
    ///   - request: What the book's import was asked to do.
    ///   - finishedWords: What VoiceOver hears as the import ends, held by
    ///     `ImportProgress.endHoldingAnnouncement(_:chapterNaming:)`: told
    ///     when the question's answer keeps the copy, and never when the copy
    ///     is discarded (B69).
    /// - Returns: Whether the library now lists the book
    ///   (`listImportedBook(_:)`), and the caller tells of it; false when its
    ///   question was queued instead or the library already held the same
    ///   row.
    @discardableResult
    func addBookCheckingDuplicate(
        _ book: Book,
        originalURL: URL? = nil,
        warning: String? = nil,
        request: ImportRequest = ImportRequest(),
        finishedWords: ImportEndWords? = nil
    ) -> Bool {
        if let existing = duplicateMatch(for: book) {
            let duplicate = ImportDecision.DuplicateBook(
                book: book,
                existing: existing,
                originalURL: originalURL,
                warning: warning,
                transcriptOutcome: DuplicateReplacement.transcriptOutcome(replacing: existing, with: book),
                isNarratedPair: NarratedPlaces.canFollow(from: existing, to: book),
                finishedWords: finishedWords
            )
            // Before the question is queued: a quit or a crash before its
            // answer then leaves a package the next launch sets aside, rather
            // than one it would take for an interrupted import's.
            markAwaitingAnswer(book)
            ask(ImportDecision(kind: .duplicate(duplicate), request: request))
            return false
        }
        return listImportedBook(book)
    }

    /// A draft or take can go only after the package and its row are
    /// durable. A duplicate transfers the completion to the question, which
    /// may keep a different ID. The import queue never waits for a person.
    /// When the row can't be saved, the book joins nothing and its package
    /// goes, since the draft or take comes back and is added again.
    @discardableResult
    func addAuthoredBook(
        _ book: Book,
        request: ImportRequest,
        finishedWords: ImportEndWords? = nil,
        waiting: @MainActor () -> Void = {},
        completion: @escaping @MainActor @Sendable (Result<Book, Error>) -> Void
    ) -> Bool {
        var request = request
        request.authoredResult = completion
        if duplicateMatch(for: book) != nil {
            addBookCheckingDuplicate(book, request: request, finishedWords: finishedWords)
            waiting()
            return false
        }
        do {
            try listOnceSaved(book)
        } catch {
            completion(.failure(error))
            return false
        }
        completion(.success(book))
        followFolder(of: book)
        return true
    }

    /// Lists `book`, whose package is in the library, once its row is in the index on the disk. It asks nothing, whatever
    /// copies of the book the library has.
    /// - Throws: Why the row could not be saved. The library is then as it was, and the package goes.
    func listOnceSaved(_ book: Book) throws {
        // The launch's repair may have listed the package first, as in
        // `listImportedBook(_:)`: then it is the library's, saved or not.
        let wasListed = bookByID(book.id) != nil
        var changed = library
        if !wasListed { changed.books.append(book) }
        do {
            try commitOnceSaved(changed)
        } catch {
            if !wasListed { removePackage(ofUnsaved: book) }
            throw error
        }
    }

    /// Removes the package of `book`, a typed book or a recording the index
    /// did not take. Not to the Trash: the text or take is still there, and
    /// each try on a full disk would leave one more copy. A package that
    /// can't be removed is logged; the next launch lists it, as it does an
    /// interrupted import's.
    private func removePackage(ofUnsaved book: Book) {
        do {
            try DuplicateReplacement.removeReplacedPackage(of: book, movesToTrash: false)
        } catch {
            DiagnosticLog.event(
                .storage,
                "AUTHORED_PACKAGE_LEFT: \(DiagnosticLog.loggablePath(book.tmbDirectory)): "
                    + ErrorLogDescription.logDescription(of: error)
            )
        }
    }

    /// Makes `changed` the library once its index is on disk
    /// (`LibraryPersistenceService.saveAndWait(_:)`). A failed write leaves
    /// the library as it was, and a save of it as it is then settles the
    /// failure, so no retry writes a row the library does not hold.
    /// - Throws: `LibraryIndexNotSaved`, saying why.
    func commitOnceSaved(_ changed: Library) throws {
        guard LibraryPersistenceService.saveAndWait(changed) else {
            let refusal = LibraryIndexNotSaved(reason: reasonIndexWasNotSaved)
            save()
            throw refusal
        }
        library = changed
    }

    /// Why the index could not be written just now, as a sentence: it can't
    /// be read, so nothing replaces it; the library is out of reach; or what
    /// the system said of the write.
    var reasonIndexWasNotSaved: String {
        if LibraryPersistenceService.areIndexWritesSuspended { return LibraryIndexRecoveryText.banner }
        if let dataDirectoryUnavailability { return dataDirectoryUnavailability.explanation }
        let failure = failureCenter.outstandingFailures().last { $0.key == .libraryIndex }
        return failure?.sentence
            ?? PersistenceFailure.Subject.libraryIndex.sentence(reason: PersistenceFailure.sentence(""))
    }

    /// Marks the package of `book`, a duplicate's new copy, as waiting for
    /// the answer to its question (`DuplicateQuestionMarker`). A row naming
    /// no package the library manages gets none, so no marker ever lands in
    /// a library folder itself. A marker that cannot be written is logged,
    /// and the question is asked all the same: only a quit before its answer
    /// would then leave the copy behind, as before markers.
    func markAwaitingAnswer(_ book: Book) {
        guard FileImportService.namesManagedPackage(book) else { return }
        let package = book.tmbDirectory
        do {
            try DuplicateQuestionMarker.write(into: package)
        } catch {
            DiagnosticLog.event(
                .storage,
                "DUPLICATE_UNANSWERED: \(DiagnosticLog.loggablePath(package)): could not be marked as waiting for "
                    + "the answer to its duplicate question, so a quit before the answer would leave it: "
                    + error.localizedDescription
            )
        }
    }

    // MARK: - Once a Book Is in the Library

    /// The question "After Importing a Book" raises about `url`, the original
    /// file of the book `bookID` (nil for a ZIP archive's books) just added
    /// to the library, carrying `request`. Nil when there is no file, when
    /// `request` is for a working copy TextMouth made itself (B43), when
    /// the preference keeps it, or when it deletes it now, which this does.
    func originalFileQuestion(for url: URL?, of bookID: UUID?, request: ImportRequest) -> ImportDecision? {
        guard let url, request.appliesAfterImportingBehavior,
              !Self.hasCloudOriginal(request.originalStamp, and: request.laterOriginals) else { return nil }
        switch configService.config.importDeleteBehavior {
        case .keepOriginal:
            return nil
        case .deleteAfterImport:
            deleteOriginalFile(at: url, unchangedSince: request.originalStamp, and: request.laterOriginals)
            return nil
        case .askEachTime:
            return ImportDecision(kind: .originalFile(.init(url: url, bookID: bookID)), request: request)
        }
    }

    /// Finishes `book`, just added to the library from `originalURL`: applies
    /// the "After Importing a Book" preference to the original, then opens
    /// the book when `request` asked for that. A question about the original
    /// is asked first, and the book opens once it is answered.
    ///
    /// - Parameters:
    ///   - followingAnswer: Whether answering the current question added the
    ///     book: that question is settled here, and the question about the
    ///     same file's original is asked next, before every other question
    ///     waiting. Otherwise an import added the book directly, and its
    ///     question waits behind the others.
    ///   - offeringTranscription: Whether an audiobook is offered for
    ///     transcription, as every import offers one, except a replaced book
    ///     that kept its transcript (ST04).
    func finishAddedBook(
        _ book: Book,
        originalURL: URL?,
        request: ImportRequest,
        followingAnswer: Bool = false,
        offeringTranscription: Bool = true
    ) {
        let question = originalFileQuestion(for: originalURL, of: book.id, request: request)
        if followingAnswer {
            importDecisions.settleCurrent(followedBy: question)
        } else if let question {
            ask(question)
        }
        if offeringTranscription {
            offerTranscription(of: book, request: request)
        }
        if question == nil {
            openAfterImport(book.id, request: request)
        }
    }

    /// Asks whether to transcribe `book`, just added to the library by an
    /// import made with `request`, when the import offers that (FR05): an
    /// audiobook, while "Offer to transcribe after importing an audiobook"
    /// is on. The offer waits behind every question already waiting, so it
    /// follows the import's own; it never holds up the book's opening.
    func offerTranscription(of book: Book, request: ImportRequest) {
        guard offersTranscription(book) else { return }
        ask(TranscriptionOffers.question(for: book, request: request))
    }

    /// Opens the reader of `bookID`, a book an import added, when `request`
    /// asked for that, its batch was not cancelled, and the book is still in
    /// the library (`openReader(afterImportOf:)`).
    func openAfterImport(_ bookID: UUID?, request: ImportRequest) {
        guard let bookID, request.opensAfterImport, !request.isCancelled else { return }
        openReader(afterImportOf: bookID)
    }

    // MARK: - Answering

    /// Answers the question `id` with `answer`, when it is the question being
    /// asked and takes that answer. The answer acts on that question's own
    /// books and files, then the question is settled and the next is asked.
    ///
    /// - Returns: What happened. After a failure the question is still being
    ///   asked, and the outcome says why, for its sheet to show beside the
    ///   choices. An answer to a question no longer being asked, such as a
    ///   second press of a button whose question was just settled, does
    ///   nothing and succeeds, so it can never land on the next question.
    ///   An answer given while the library moves is refused, and the
    ///   question waits for one once the move ends.
    @discardableResult
    func answerImportDecision(_ id: ImportDecision.ID, with answer: ImportDecisionAnswer) -> OperationOutcome {
        switch decisionToAnswer(id, with: answer) {
        case .settled(let outcome):
            return outcome
        case .answer(let decision):
            return carryOut(answer, to: decision)
        }
    }

    /// Answers the question `id` with `answer` as `answerImportDecision(_:with:)`
    /// does, but off the main actor for the one answer that can take long:
    /// Replace Existing of a duplicate, which first reads a long braille book
    /// again in the braille file characters of the copy it replaces
    /// (`DuplicateReplacement.prepare`), seconds of translation that would
    /// freeze every window and VoiceOver's focus if the main actor did them.
    /// The question stays while the work runs, marked as being answered
    /// (`ImportDecisionQueue.answering`), so no other answer acts on it, and
    /// the book is marked as being read again (`booksBeingReadAgain`), so
    /// what would rewrite its text waits and a quit waits for the work. Every
    /// other answer is carried out at once, as the synchronous form does.
    ///
    /// The sheets that show the question call this form, and wait for its
    /// outcome with their buttons dimmed.
    ///
    /// - Parameter prepare: Makes the new copy ready to take the old copy's
    ///   place (`replacementPreparer`); a test passes its own to see where
    ///   the work runs.
    func answerImportDecisionOffMain(
        _ id: ImportDecision.ID,
        with answer: ImportDecisionAnswer,
        prepare: @escaping ReplacementPreparer = LibraryViewModel.replacementPreparer
    ) async -> OperationOutcome {
        switch decisionToAnswer(id, with: answer) {
        case .settled(let outcome):
            return outcome
        case .answer(let decision):
            guard answer == .replaceExisting, case .duplicate(let duplicate) = decision.kind else {
                return carryOut(answer, to: decision)
            }
            return await replaceExistingOffMain(with: duplicate, of: decision, prepare: prepare)
        }
    }

    /// What an answer comes to before it acts.
    private enum AnswerGate {
        /// The answer acts on nothing, and this is its outcome: the question
        /// is no longer being asked, the library moves, or another answer is
        /// being carried out.
        case settled(OperationOutcome)
        /// The answer acts on this question, the one being asked.
        case answer(ImportDecision)
    }

    /// The question `id` an answer `answer` acts on, or the outcome of an
    /// answer that acts on none.
    ///
    /// - An answer to a question that is not being asked, or that does not
    ///   take it, does nothing and succeeds, so it can never land on the
    ///   next question.
    /// - No answer acts while the library moves. A window shows one sheet
    ///   at a time, so a Library window already asking this question when
    ///   the move began keeps asking it instead of showing the move, and
    ///   its answer would change the library as it is copied: Replace
    ///   Existing, for one, would delete the library's copy from the old
    ///   data directory after the copy took it, leaving a stray package in
    ///   the new one. The question stays, to be answered once the move ends.
    /// - No answer acts while another is being carried out off the main
    ///   actor (`answerImportDecisionOffMain(_:with:prepare:)`): the
    ///   question stays, saying so.
    private func decisionToAnswer(_ id: ImportDecision.ID, with answer: ImportDecisionAnswer) -> AnswerGate {
        guard let decision = importDecisions.current,
              decision.id == id,
              answer.fits(decision.kind) else {
            return .settled(.success(nil))
        }
        guard dataDirectoryMove == nil else {
            return .settled(.failure(DataDirectoryMoveWording.importAnswerRefusal))
        }
        guard importDecisions.answering == nil else {
            return .settled(.failure(DuplicateCopyWording.answerUnderWay))
        }
        return .answer(decision)
    }

    /// Carries out `answer` to `decision`, the question being asked, at once.
    private func carryOut(_ answer: ImportDecisionAnswer, to decision: ImportDecision) -> OperationOutcome {
        switch decision.kind {
        case .duplicate(let duplicate):
            return settle(duplicate, of: decision, with: answer)
        case .originalFile(let original):
            return settle(original, of: decision, with: answer)
        case .zipFolder(let batch):
            return settle(batch, of: decision, with: answer)
        case .textDrafts(let drafts, let screen):
            importDecisions.settleCurrent()
            var editors = [screen].compactMap { $0 }
            if answer == .continueDrafts {
                editors = drafts.map { NewFromTextModel(draft: $0.restored(in: library.folders)) }
            } else {
                textDrafts.leaveForLater(drafts)
            }
            for editor in editors { textDrafts.reopen(editor, from: decision.request.origin, in: self) }
            return .success(nil)
        case .transcriptionOffer(let offer):
            return settle(offer, of: decision, with: answer)
        }
    }

    /// Answers an offer to transcribe an audiobook just imported (FR05):
    /// Transcribe hands the book to the Library window that asked, which
    /// opens the Transcribe Audio sheet for it and starts once it can; Not
    /// Now leaves the book as it is. A book that left the library meanwhile
    /// is not transcribed.
    private func settle(
        _ offer: ImportDecision.TranscriptionOffer,
        of decision: ImportDecision,
        with answer: ImportDecisionAnswer
    ) -> OperationOutcome {
        importDecisions.settleCurrent()
        if answer == .transcribe, bookByID(offer.bookID) != nil {
            acceptedTranscriptionOffers.send(TranscriptionOfferAcceptance(
                bookID: offer.bookID,
                origin: decision.request.origin
            ))
        }
        return .success(nil)
    }

    /// Answers a duplicate's question. Replace puts the new copy in the place
    /// of the library's copy that matches now, as that same book
    /// (`replaceExisting(with:of:)`, ST04); Keep Both adds it beside the old
    /// one (`keep(_:of:)`); either then follows the "After Importing a Book"
    /// preference for the new copy's original and opens the book when its
    /// import asked. Cancel discards the new copy, which leaves its original
    /// alone.
    ///
    /// Neither Replace nor Keep Both keeps a copy whose package is gone, as
    /// another Mac's launch or Finder can take it while the question waits:
    /// the question stays, saying so (`DuplicateCopyWording.copyGone`), so no
    /// row names files that are not there and the original is never deleted
    /// for them. While the library can't be reached (its drive dropped off
    /// while the question waited) the question stays too, saying that
    /// instead (`refusalToKeep`), since the copy is intact.
    private func settle(
        _ duplicate: ImportDecision.DuplicateBook,
        of decision: ImportDecision,
        with answer: ImportDecisionAnswer
    ) -> OperationOutcome {
        switch answer {
        case .replaceExisting:
            return refusalToKeep(duplicate) ?? replaceExisting(with: duplicate, of: decision)
        case .keepBoth:
            return refusalToKeep(duplicate) ?? keep(duplicate, of: decision)
        case .cancel:
            do {
                try FileImportService.deleteBookPackage(duplicate.book)
            } catch {
                return .failure(Self.discardFailureContext, error)
            }
            tellCompanionsLeftOut(of: duplicate.book, withItsBook: true)
            importDecisions.settleCurrent()
            decision.request.authoredResult?(.failure(ImportCancelled()))
            return .success(nil)
        case .deleteOriginal, .createFolder, .transcribe, .continueDrafts:
            // A duplicate does not take these (`ImportDecisionAnswer.fits`).
            return .success(nil)
        }
    }

    /// Tells what `companionsLeftOut` is told of the file `copy` was made from.
    private func tellCompanionsLeftOut(of copy: Book, withItsBook: Bool) {
        guard let path = copy.sourceFilePath else { return }
        companionsLeftOut?(URL(fileURLWithPath: path), withItsBook)
    }

    /// Keeps a duplicate's new copy as a book of its own, beside the copy
    /// it matched, as Keep Both does, and as Replace does once no copy
    /// matches any more.
    ///
    /// The marker saying the copy waits for an answer goes first, before
    /// the copy joins the library, so no package the library lists ever
    /// holds it (`DuplicateQuestionMarker`). A marker that cannot be removed
    /// keeps the copy out and the question asked, saying that TextMouth
    /// could not keep the copy and that Cancel discards it
    /// (`DuplicateCopyWording.markerStays`); the system's reason, which
    /// names a hidden file, goes to the debug log.
    private func keep(_ duplicate: ImportDecision.DuplicateBook, of decision: ImportDecision) -> OperationOutcome {
        do {
            try DuplicateQuestionMarker.remove(from: duplicate.book.tmbDirectory)
        } catch {
            DiagnosticLog.event(
                .storage,
                "DUPLICATE_KEEP_FAILED: the marker of a new copy awaiting its answer could not be removed: "
                    + error.localizedDescription
            )
            return .failure(DuplicateCopyWording.markerStays(bookTitle: duplicate.book.title))
        }
        // `Library.addBook` refuses a second copy of the same content, which
        // Keep Both asks for: the new copy joins directly.
        if decision.request.authoredResult != nil {
            // As with Replace, a failed write leaves the question open
            // and the package marked. A retry cannot append a second row.
            var both = library
            both.books.append(duplicate.book)
            do {
                try commitOnceSaved(both)
            } catch {
                markAwaitingAnswer(duplicate.book)
                return .failure(DuplicateReplacement.IndexNotSaved().localizedDescription)
            }
        } else {
            library.books.append(duplicate.book)
            save()
        }
        finishKeeping(duplicate.book, from: duplicate, originalURL: duplicate.originalURL, of: decision)
        return .success(nil)
    }

    /// The refusal of an answer that would keep `duplicate`'s new copy,
    /// Replace or Keep Both, while the library can't be reached, which is
    /// checked first (a copy that cannot be found then is not gone: its
    /// files are intact where the library is out of reach), and once the
    /// copy's package is no longer a folder at its place in the library;
    /// nil while it is there. Each sentence names the book.
    private func refusalToKeep(_ duplicate: ImportDecision.DuplicateBook) -> OperationOutcome? {
        let title = duplicate.book.title
        guard dataDirectoryUnavailability == nil else {
            return .failure(DuplicateCopyWording.libraryUnreachable(bookTitle: title))
        }
        return duplicate.book.tmbDirectory.isFolder ? nil : .failure(DuplicateCopyWording.copyGone(bookTitle: title))
    }

    /// Finishes keeping `book`, the book a duplicate's answer left in the
    /// library: imported at the Reading List, it joins the list's end,
    /// unless it already has a place there, as a replaced book keeps its
    /// own; then the question about its original is asked, and the book
    /// opened, as its import asked. An audiobook is offered for
    /// transcription while `offeringTranscription`.
    private func finishKeeping(
        _ book: Book,
        from duplicate: ImportDecision.DuplicateBook,
        originalURL: URL?,
        of decision: ImportDecision,
        offeringTranscription: Bool = true
    ) {
        // The import's end is told now that the book is in the library
        // (B69), with what the answer did.
        if let finishedWords = duplicate.finishedWords {
            importWordsToTell.add(finishedWords)
        }
        addImportedBooksToReadingList([book], request: decision.request)
        finishAddedBook(
            book,
            originalURL: originalURL,
            request: decision.request,
            followingAnswer: true,
            offeringTranscription: offeringTranscription
        )
        decision.request.authoredResult?(.success(book))
    }

    // MARK: - Replacing (ST04)

    /// How a replacement that could not go ahead is reported.
    private static var replaceFailureContext: String { LibraryViewModelWording.couldNotReplaceDuplicate }

    /// Answers Replace Existing (ST04): the new copy takes the place of the
    /// library's copy that matches now, which an earlier answer may have
    /// changed since the question arose, as that same book, with its ID,
    /// places, bookmarks, settings, folder, place on the reading list, and,
    /// for the same audio, its transcript (`DuplicateReplacement`). Once no
    /// copy matches, the new copy joins as Keep Both adds it.
    ///
    /// The library's copy is left as it is, and the question stays, saying
    /// why, while the copy is in use (`replacementRefusal(of:)`), while
    /// something carried over is only in the cloud, and when the new copy
    /// cannot be committed; the new copy's package is then as its import
    /// left it.
    ///
    /// The old copy's package goes only once the new copy is committed:
    /// its record, with the carried state under the kept ID, and then the
    /// library's index naming it, are on disk first. A stop at any moment
    /// leaves either the old book whole, or the new copy with everything
    /// carried over; an old package a stop leaves behind names a listed
    /// book, so the launch never adopts it as a second row of the same ID
    /// (`FileImportService.adoptOrphanedTMBPackages`). Once committed, the
    /// replacement stands: an old package that cannot be removed then is
    /// reported, and stays (`removeReplacedPackage(of:)`).
    ///
    /// The new copy's marker, saying it waits for this answer, comes off as
    /// part of the commit (`commitReplacement(of:by:)`); a replacement that
    /// is not committed leaves the copy marked again, as its question stays.
    private func replaceExisting(
        with duplicate: ImportDecision.DuplicateBook,
        of decision: ImportDecision
    ) -> OperationOutcome {
        switch startReplacing(with: duplicate, of: decision) {
        case .settled(let outcome):
            return outcome
        case .prepare(let existing):
            let copy = duplicate.book
            let prepared = Result { try Self.replacementPreparer(existing, copy) }
            return finishReplacing(existing, prepared: prepared, with: duplicate, of: decision)
        }
    }

    /// Answers Replace Existing as `replaceExisting(with:of:)` does, but with
    /// the new copy made ready off the main actor
    /// (`answerImportDecisionOffMain(_:with:prepare:)`). Everything that
    /// reads or changes the library's rows stays on the main actor, before
    /// and after the wait; the wait is only the work on the new copy's
    /// package and the old copy's files, which touches neither.
    ///
    /// While it waits the question is marked as being answered, and the
    /// library's copy as being read again, so what would rewrite its text,
    /// a reader opening it, and a quit all wait for it. When it ends,
    /// nothing may have changed under it: the question must still be the one
    /// being asked, the library must not be moving, the library's copy must
    /// be the row and the sync version the work was made from
    /// (`isUnchanged(_:since:)`), and the copy must still be free
    /// to replace (`replacementRefusal(of:)`). If any of that fails, the new
    /// copy is put back as its import published it, and the question stays,
    /// saying why.
    private func replaceExistingOffMain(
        with duplicate: ImportDecision.DuplicateBook,
        of decision: ImportDecision,
        prepare: @escaping ReplacementPreparer
    ) async -> OperationOutcome {
        if let refusal = refusalToKeep(duplicate) {
            return refusal
        }
        switch startReplacing(with: duplicate, of: decision) {
        case .settled(let outcome):
            return outcome
        case .prepare(let existing):
            importDecisions.beginAnswering(decision.id)
            textRereads.begin(existing.id, for: .replacement)
            let copy = duplicate.book
            let prepared = await OffMainWork.run { Result { try prepare(existing, copy) } }
            textRereads.end(existing.id)
            importDecisions.endAnswering()
            // Back on the main actor, with the library as it is now.
            guard importDecisions.current?.id == decision.id else {
                // The question was withdrawn meanwhile (its batch was
                // cancelled): there is nothing to answer any more.
                putBack(prepared)
                return .success(nil)
            }
            if dataDirectoryMove != nil {
                putBack(prepared)
                return .failure(DataDirectoryMoveWording.importAnswerRefusal)
            }
            guard isUnchanged(existing, since: prepared) else {
                putBack(prepared)
                return .failure(DuplicateCopyWording.changedWhileReplacing(bookTitle: existing.title))
            }
            if let refusal = replacementRefusal(of: existing) {
                putBack(prepared)
                return .failure(refusal.sentence)
            }
            return finishReplacing(existing, prepared: prepared, with: duplicate, of: decision)
        }
    }

    // MARK: Replacing Without a Question (FR67)

    /// What replaces a book without a question in the app.
    enum QuietReplacer: Equatable {
        /// A reload from the book's web address (`reloadFromWeb`).
        case webReload
        /// An import for a command in Terminal, where the listener has decided, by this option or by an answer (FR132).
        case terminal(option: String)
    }

    /// Puts `copy`, a new copy its import has published in a package of its
    /// own, in the place of the book `existingID`, exactly as Replace
    /// Existing answers a duplicate's question (`DuplicateReplacement`), but
    /// with no question: `replacer` has already decided. The book keeps its ID, its place in the
    /// library, its places moved to the new text, its own settings, its
    /// hand-edited metadata, and a copy of text TextMouth did not write
    /// (an Edit Text change); the old package goes as Replace Existing's
    /// does. The work runs off the main actor, the book marked as being
    /// read again meanwhile. Nothing is said aloud: the caller words one
    /// message of what this returns, as two would cut each other off (B85).
    ///
    /// `whileOpenInReader` lets the replacement go ahead with the book open
    /// in a reader (FR69): only for a book this device has yet to fetch
    /// (`Book.awaitsFirstWebLoad`), whose reader holds no file of it and
    /// waits for this very copy. Otherwise the iPhone closes the reader
    /// first, now that there is a copy to put in the book's place
    /// (`refusalOnceReaderCloses(of:)`, B192).
    ///
    /// When nothing is replaced (the book is gone or in use, it changed
    /// meanwhile, or the work failed), the new copy's package is removed
    /// and the book is as it was.
    /// - Returns: `.success`, with what the listener should know of it: where
    ///   text TextMouth did not write was kept, which places are near ones, and
    ///   a transcript that wasn't used; or `.failure` with why nothing
    ///   was replaced, as a reason the caller words its own sentence around.
    func replaceBook(
        _ existingID: UUID,
        with copy: Book,
        for replacer: QuietReplacer = .webReload,
        whileOpenInReader: Bool = false,
        prepare: @escaping ReplacementPreparer = LibraryViewModel.replacementPreparer
    ) async -> OperationOutcome {
        /// A web replacement normally gives the new copy up. Do not delete
        /// a later save and the earlier text its rollback just kept.
        func givingUpCopy(_ outcome: OperationOutcome) -> OperationOutcome {
            guard let names = try? FeedItemPackage.listedEntryNames(of: copy.tmbDirectory),
                  !names.contains(where: { PackageFileNames.isKeptCopy($0, source: copy.bookFileURL.lastPathComponent) }) else { return outcome }
            try? FileImportService.deleteBookPackage(copy)
            return outcome
        }
        /// The new copy given up for `refusal`, in words that name what to choose again (B361).
        func refused(_ refusal: DuplicateReplacement.Refusal) -> OperationOutcome {
            let again = if case .terminal(let option) = replacer { option } else { WebSourceWording.reloadButton }
            return givingUpCopy(.failure(refusal.sentence(toRepeat: again)))
        }
        /// The new copy given up since the book isn't as it was any more.
        func changed(_ book: Book) -> OperationOutcome {
            givingUpCopy(.failure(replacer == .webReload
                ? WebSourceWording.changedWhileReloading(bookTitle: book.title)
                : SentenceWording.labelled(book.title, RemovalText.libraryChanged)))
        }
        /// Why `book` can't be replaced now, an open reader passed over when the caller allows one.
        func standingRefusal(of book: Book) -> DuplicateReplacement.Refusal? {
            let refusal = replacementRefusal(of: book)
            if whileOpenInReader, case .inUse(.openInReader, _)? = refusal { return nil }
            return refusal
        }
        guard let existing = bookByID(existingID) else {
            return givingUpCopy(.failure(TextEncodingWording.bookGoneRefusal))
        }
        if let refusal = whileOpenInReader ? standingRefusal(of: existing) : refusalOnceReaderCloses(of: existing) {
            return refused(refusal)
        }
        // The latest analysis reaches the row first, as before any replacement.
        analysisSummaries.flush()
        let current = bookByID(existingID) ?? existing
        // The question in Terminal promised it, as the app's does (`isNarratedPair`).
        let promisesPlaces = replacer != .webReload && NarratedPlaces.canFollow(from: current, to: copy)
        // A quit before the commit then leaves a package the next launch discards.
        markAwaitingAnswer(copy)
        textRereads.begin(existingID, for: replacer == .webReload ? .webPage : .replacement)
        let prepared = await OffMainWork.run { Result { try prepare(current, copy) } }
        textRereads.end(existingID)
        // Back on the main actor, with the library as it is now.
        guard isUnchanged(current, since: prepared) else {
            putBack(prepared)
            return changed(current)
        }
        if let refusal = standingRefusal(of: current) {
            putBack(prepared)
            return refused(refusal)
        }
        var preparation: DuplicateReplacement.Preparation
        switch prepared {
        case .success(let made):
            preparation = made
        case .failure(let refusal as DuplicateReplacement.Refusal):
            return refused(refusal)
        case .failure(let error):
            return givingUpCopy(.failure(error.localizedDescription))
        }
        if promisesPlaces, !preparation.keepsPlaces {
            preparation.undo()
            return changed(current)
        }
        do {
            try commitReplacement(of: current, by: &preparation)
        } catch {
            preparation.undo()
            return givingUpCopy(.failure(error.localizedDescription))
        }
        removeReplacedPackage(of: current)
        let words = [
            preparation.keptText.map { _ in KeptCopyWording.kept },
            preparation.putNear.sentence,
            preparation.broughtTranscriptNotUsed.map { TranscriptionWording.broughtTranscriptNotUsed(fileName: $0.fileName) },
        ].compactMap { $0 }
        return .success(words.isEmpty ? nil : SentenceWording.joined(words))
    }

    // MARK: Making the New Copy Ready

    /// Makes the new copy `copy` ready to take the place of `existing`, the
    /// library's copy, and returns what the library needs to commit it or
    /// undo it (`DuplicateReplacement.prepare(replacing:with:access:now:)`).
    /// A test passes its own to `answerImportDecisionOffMain(_:with:prepare:)`
    /// to see where the work runs.
    typealias ReplacementPreparer = @Sendable (_ existing: Book, _ copy: Book) throws -> DuplicateReplacement.Preparation

    /// The preparation the library does: one piece of storage work from the
    /// first read to the move into the old copy's folder, so a folder edit or
    /// a data-directory move that begins meanwhile waits for it to end
    /// (`StorageBoundary.perform`; on the main actor it holds nothing, as
    /// the work never ran on a background queue there).
    nonisolated static let replacementPreparer: ReplacementPreparer = { existing, copy in
        try StorageBoundary.shared.perform(.textExtraction) { _ in
            try DuplicateReplacement.prepare(replacing: existing, with: copy)
        }
    }

    /// Where Replace Existing stands once the question is looked at.
    private enum ReplacementStart {
        /// There is nothing to prepare, and this is the answer's outcome:
        /// the copy joined the library as Keep Both adds it, or the
        /// replacement is refused.
        case settled(OperationOutcome)
        /// The new copy is to be made ready to take the place of this book,
        /// the library's copy as it is now.
        case prepare(existing: Book)
    }

    /// The first part of Replace Existing, on the main actor: finds the
    /// library's copy that matches the new one now, which an earlier answer
    /// may have changed since the question arose; adds the new copy as Keep
    /// Both does once no copy matches; and refuses while the copy is in use,
    /// its reader closed first on the iPhone, so the row the work is made
    /// from has the place saved (`refusalOnceReaderCloses(of:)`). Analyses of
    /// the old copy waiting in the buffer reach its row now, while the row is
    /// the old copy's. One still on its way (on the main queue, or running)
    /// can arrive after the replacement: it names the old package, which the
    /// new row's is not, so it never lands there (`applyAnalysisSummaries`).
    private func startReplacing(
        with duplicate: ImportDecision.DuplicateBook,
        of decision: ImportDecision
    ) -> ReplacementStart {
        guard let match = duplicateMatch(for: duplicate.book) else {
            return .settled(keep(duplicate, of: decision))
        }
        if let refusal = refusalOnceReaderCloses(of: match) {
            return .settled(.failure(refusal.sentence))
        }
        analysisSummaries.flush()
        return .prepare(existing: bookByID(match.id) ?? match)
    }

    /// Whether the library's copy `existing` is still what `prepared` was made from: the same row, and a package of the
    /// same sync version (`DuplicateReplacement.Preparation.isCurrent(for:)`).
    private func isUnchanged(_ existing: Book, since prepared: Result<DuplicateReplacement.Preparation, Error>) -> Bool {
        guard bookByID(existing.id) == existing else { return false }
        guard case .success(let preparation) = prepared else { return true }
        return preparation.isCurrent(for: existing)
    }

    /// Puts the new copy back as its import published it when its
    /// preparation `prepared` succeeded and the replacement does not go
    /// ahead; a preparation that failed has undone itself.
    private func putBack(_ prepared: Result<DuplicateReplacement.Preparation, Error>) {
        if case .success(let preparation) = prepared {
            preparation.undo()
        }
    }

    /// The last part of Replace Existing, on the main actor: commits the new
    /// copy `prepared` in the place of `existing`, removes the old copy's
    /// package, and tells the listener what was kept; or says why the new
    /// copy could not be made ready or committed, leaving the question and
    /// both copies as they were.
    private func finishReplacing(
        _ existing: Book,
        prepared: Result<DuplicateReplacement.Preparation, Error>,
        with duplicate: ImportDecision.DuplicateBook,
        of decision: ImportDecision
    ) -> OperationOutcome {
        var preparation: DuplicateReplacement.Preparation
        switch prepared {
        case .success(let made):
            preparation = made
        case .failure(let refusal as DuplicateReplacement.Refusal):
            return .failure(refusal.sentence)
        case .failure(let error):
            return .failure(Self.replaceFailureContext, error)
        }
        // Losing the timed words after the question must not turn a
        // promise to keep notes into a replacement that discards them.
        if duplicate.isNarratedPair, !preparation.keepsPlaces {
            preparation.undo()
            return .failure(DuplicateCopyWording.changedWhileReplacing(bookTitle: existing.title))
        }
        do {
            try commitReplacement(of: existing, by: &preparation)
        } catch {
            preparation.undo()
            // The question stays, so the copy is marked again as waiting for
            // its answer, should the commit have taken the marker off.
            markAwaitingAnswer(duplicate.book)
            return .failure(Self.replaceFailureContext, error)
        }
        removeReplacedPackage(of: existing)
        if preparation.keptText != nil {
            // Where the old copy's text went is said aloud, as every other
            // path that keeps such a copy says it.
            tellOfImport(DuplicateReplacement.keptTextAnnouncement(title: existing.title))
        }
        if let putNear = preparation.putNear.sentence {
            // Nothing at such a place says that it isn't the one marked.
            tellOfImport(putNear)
        }
        var originalURL = duplicate.originalURL
        if let unused = preparation.broughtTranscriptNotUsed {
            // The transcript file found beside the new copy's audio, which
            // the old copy's transcript took the place of, as the question
            // said, is named with the way to use it after all (B1).
            var words = TranscriptionWording.broughtTranscriptNotUsed(fileName: unused.fileName)
            // The listener can attach one that came in an archive only from there: its other copy is inside the book's
            // package. So the archive stays (B284). A recording's own file may go: the transcript lies beside it.
            if let original = originalURL, ArchiveInspection.isArchiveOrCompressedFile(named: original.lastPathComponent) {
                originalURL = nil
                if mayLetOriginalGo(decision.request) {
                    words = SentenceWording.joined([words, ZipImportResult.originalKeptSentence])
                }
            }
            tellOfImport(words)
            tellCompanionsLeftOut(of: duplicate.book, withItsBook: false)
        }
        finishKeeping(
            preparation.book, from: duplicate, originalURL: originalURL, of: decision,
            offeringTranscription: !preparation.hasTranscript
        )
        return .success(nil)
    }

    /// Why Replace Existing waits for `existing`, the library's copy of a
    /// duplicate, or nil when it need not: the copy is being transcribed or
    /// exported, work that reads the old copy's files and would lose what it
    /// makes (`feedBookWork(on:)`, the work a feed download's deletion
    /// refuses); or its audio is being edited, or saved from the audio
    /// editor. Nor does it go ahead while another operation holds the
    /// library's storage work, as a folder edit does while it moves packages
    /// off the main thread: the replacement would carry nothing from a
    /// package moved meanwhile, and its record would be written into the old
    /// package's new place (ST04 review, finding 5). Nor while the copy's
    /// text is being read again in another encoding, which writes into the
    /// package the replacement removes (`readingAgainRefusal(of:)`,
    /// encodingchoice). Last, the copy is open in a reader, whose saves of
    /// places in the old text would reach the new copy under the same ID:
    /// asked last, since the iPhone closes the reader once nothing else
    /// refuses (`refusalOnceReaderCloses(of:)`).
    func replacementRefusal(of existing: Book) -> DuplicateReplacement.Refusal? {
        if let held = StorageBoundary.shared.heldFor {
            return .storageBusy(held)
        }
        if let work = feedBookWork(on: existing.id) {
            return .inUse(work, title: existing.title)
        }
        if audioEditActivity.isBeingEdited(existing.id) {
            return .audioBeingEdited(title: existing.title)
        }
        if let readingAgain = readingAgainRefusal(of: existing.id) {
            return .readingAgain(readingAgain)
        }
        if isBookOpenNow(existing.id) {
            return .inUse(.openInReader, title: existing.title)
        }
        return nil
    }

    /// Why `existing` can't be replaced now, once the reader that has it open
    /// is closed, its place saved (B192): on the iPhone, where a played book
    /// stays open behind the Library (`closesReaders`). Whatever else refuses
    /// leaves the reader open; the Mac closes none, so there an open book
    /// still refuses.
    private func refusalOnceReaderCloses(of existing: Book) -> DuplicateReplacement.Refusal? {
        let refusal = replacementRefusal(of: existing)
        guard closesReaders, case .inUse(.openInReader, _)? = refusal else { return refusal }
        readerCloser(existing.id)
        return replacementRefusal(of: existing)
    }

    /// Commits `preparation.book`, the new copy, in the place of `existing`,
    /// whose package is still where it was: in its row, so the library's
    /// order and the reading list, which name the book by its ID, keep it.
    ///
    /// Each step reaches the disk before the next: whatever waits to be
    /// written of the old copy goes into its own package, so nothing queued
    /// for the ID lands after the new record; then the new copy's record,
    /// with the carried state under the kept ID; then the new copy's marker
    /// saying it waits for this answer comes off (`DuplicateQuestionMarker`);
    /// then the library's index naming it
    /// (`LibraryPersistenceService.saveAndWait(_:)`). Only then does the
    /// library hold the new row. A failed step leaves the library as it was.
    /// The reading text this Mac kept for the old copy goes, and a session
    /// editing its text or manifest ends: what it watches went with the old
    /// copy.
    ///
    /// The marker comes off after the record and before the index: so the
    /// index never names a package holding it, and a package a stop leaves
    /// unmarked and unlisted names the listed book, which no launch adopts.
    /// - Throws: why the new copy's record, its marker, or the library's
    ///   index could not be written or removed.
    private func commitReplacement(of existing: Book, by preparation: inout DuplicateReplacement.Preparation) throws {
        let book = preparation.book
        LibraryPersistenceService.writePendingBookInfoNow(bookID: existing.id)
        // Move to Library's note, if the old copy's record holds one, goes
        // into the new copy's record: the book stays the library's own, so a
        // stale feed record cannot take it back into its feed at a launch
        // (risk 4). Read now, while the old package is still in place, and
        // without downloading it.
        let movedToLibrary = existing.ownStoredRecord()?.metadata.movedToLibrary
        let written = try book.saveBookInfoThrowing(inPackageAt: book.tmbDirectory, notingMoveToLibraryAt: movedToLibrary)
        preparation.noteRecordWritten(written)
        try DuplicateQuestionMarker.remove(from: preparation.movedTo)
        var replaced = library
        if let index = replaced.books.firstIndex(where: { $0.id == existing.id }) {
            replaced.books[index] = book
        } else {
            replaced.books.append(book)
        }
        do {
            try commitOnceSaved(replaced)
        } catch {
            throw DuplicateReplacement.IndexNotSaved()
        }
        // The new record holds the book's state now: nothing of the old
        // copy's counts as unsaved.
        LibraryPersistenceService.forgetDeletedBook(existing)
        existing.home.readingTexts().remove(bookID: existing.id)
        HeldTextReadings.remove(existing.id, home: existing.home)
        endEditingSessions(of: existing)
        if book.format.isAudio || existing.format.isAudio {
            TranscribedBooks.shared.record(book.id, isTranscribed: preparation.hasTranscript)
        }
        DiagnosticLog.event(.storage, Self.replacementLogLine(for: book, preparation: preparation))
    }

    /// Removes the package of `existing`, which a committed new copy has
    /// replaced, as Removal Behavior says (`removesReplacedPackage`). The
    /// replacement stands whatever happens: a package that cannot be removed
    /// stays in its folder, and the library's alert says so; it names a
    /// listed book, so no launch adopts it as a second one.
    ///
    /// A package that another row still names (`sharedPackages()`) is that
    /// book's only file, and stays without a word: nothing went wrong, and
    /// the two books have a package each from now on.
    private func removeReplacedPackage(of existing: Book) {
        guard !isPackageNamed(like: existing) else {
            DiagnosticLog.event(.storage, "DUPLICATE_REPLACED_SHARED: another book uses the old package of \(existing.title), so it stays")
            return
        }
        let movesToTrash = removalPreferences.movesToTrash
        do {
            try removesReplacedPackage(existing, movesToTrash)
        } catch {
            presentFailure(of: .failure(DuplicateReplacement.oldCopyLeftMessage(
                title: existing.title,
                movesToTrash: movesToTrash,
                reason: error.localizedDescription
            )))
        }
    }

    /// The debug log's line for a replacement: the book, what it kept, and
    /// the copy of the old text kept beside the new one, if any.
    static func replacementLogLine(for book: Book, preparation: DuplicateReplacement.Preparation) -> String {
        var line = "DUPLICATE_REPLACED: \(book.title): the new copy took its place under its ID, "
            + "with \(CountWording.bookmarks(book.bookmarks.count))"
        if book.format.isAudio {
            line += preparation.keptTranscript ? ", and its transcript" : ", without a transcript"
        }
        if let keptText = preparation.keptText {
            line += "; its earlier text was kept as \(keptText.lastPathComponent)"
        }
        return line
    }

    /// Ends the Edit Text and Edit Manifest sessions of `existing`, the
    /// replaced copy, if any: what they watch is its content.md or manifest,
    /// and a check finding the new copy's files would take them for an edit.
    /// Edit Text says it stopped, as it does for a book removed; Edit
    /// Manifest ends quietly, as it does then. Only a session that exists is
    /// ended, so no editor is made for none.
    private func endEditingSessions(of existing: Book) {
        if textEditSessions.isEditing(existing.id) {
            bookTextEditor().endBecauseBookWasReplaced(existing.id, title: existing.title)
        }
        textEditSessions.end(existing.id)
        if BookManifestEditSessions.shared.isEditing(existing.id) {
            BookManifestEditor.shared.end(existing.id)
        }
    }

    /// Answers an original file's question: deletes the file, or keeps it.
    /// A deletion that fails is reported to the failure center with a retry
    /// (TODO S09) rather than held against the question. Either way the book
    /// is in the library, so it opens now when its import asked for that.
    private func settle(
        _ original: ImportDecision.OriginalFile,
        of decision: ImportDecision,
        with answer: ImportDecisionAnswer
    ) -> OperationOutcome {
        if answer == .deleteOriginal {
            deleteOriginalFile(at: original.url, unchangedSince: decision.request.originalStamp, and: decision.request.laterOriginals)
        }
        importDecisions.settleCurrent()
        openAfterImport(original.bookID, request: decision.request)
        return .success(nil)
    }

    /// Answers a ZIP archive's folder question: moves its books into a new
    /// folder, or leaves them where they are. A folder that cannot be made
    /// keeps the question open, with the reason, so another name can be
    /// tried. Books imported at the Reading List are told of only now that
    /// it is settled which folder they are in.
    private func settle(
        _ batch: ImportDecision.ZipBatch,
        of decision: ImportDecision,
        with answer: ImportDecisionAnswer
    ) -> OperationOutcome {
        if case .createFolder(let name) = answer {
            let outcome = moveBooks(of: batch, intoNewFolderNamed: name)
            guard outcome.succeeded else { return outcome }
        }
        finishFolderQuestion(batch, for: decision)
        importDecisions.settleCurrent()
        return .success(nil)
    }

    /// Both an answer and withdrawal retire the phone's launch report.
    /// Count only books still on the reading list when the folder settles.
    private func finishFolderQuestion(_ batch: ImportDecision.ZipBatch, for decision: ImportDecision) {
        archiveReport?(batch.archiveURL, nil)
        guard decision.request.addsToReadingList else { return }
        let listed = Set(readingList.bookIDs)
        let books = batch.books.filter { listed.contains($0.id) }.compactMap { bookByID($0.id) }
        tellOfJoiningTheReadingList(books, afterQuestion: true)
    }

    /// Moves the books `batch` added, those still in the library, into a new
    /// folder named `name` inside the folder they were imported into. A name
    /// the library refuses changes nothing and says why; a move that fails is
    /// rolled back (`commitLibraryTransition`).
    private func moveBooks(of batch: ImportDecision.ZipBatch, intoNewFolderNamed name: String) -> OperationOutcome {
        var proposed = library
        let folder: BookFolder
        do {
            folder = try proposed.createFolderThrowing(name: name, parentPath: folderNow(at: batch.folderPath))
        } catch {
            return Self.outcome(refusing: error, context: LibraryViewModelWording.couldNotCreateFolder)
        }
        // Books are told apart by ID: keeping both copies of a book is
        // allowed, so its content cannot tell which copy this archive added.
        let affectedIDs = Set(batch.books.map(\.id))
        for index in proposed.books.indices where affectedIDs.contains(proposed.books[index].id) {
            proposed.books[index].folderPath = folder.fullPath
        }
        do {
            try TextMouthPaths.ensureLibrarySubfolder(folder.fullPath)
            try commitLibraryTransition(proposed, affectedBookIDs: affectedIDs)
            return .success(nil)
        } catch {
            return .failure(LibraryViewModelWording.couldNotOrganizeImportedZIPBooks, error)
        }
    }

    // MARK: - Withdrawing

    /// Withdraws every waiting question whose batch was cancelled, the one
    /// being asked included, as the import overlay's Cancel does for the
    /// batch it stops; the questions of later imports stay in their order.
    func withdrawCancelledImportDecisions() {
        let withdrawn = importDecisions.withdrawAll(where: { $0.request.isCancelled })
        importWordsToTell.restoreEnds(for: withdrawn)
        for decision in withdrawn {
            withdraw(decision)
        }
    }

    /// Withdraws `decision` unasked, as Cancel answers it but opening
    /// nothing: a duplicate's new copy is discarded, an original file is
    /// kept, and a ZIP archive's books stay where they are. A copy that
    /// cannot be discarded is reported through the library's alert.
    private func withdraw(_ decision: ImportDecision) {
        switch decision.kind {
        case .duplicate(let duplicate):
            discardCopy(duplicate.book)
            tellCompanionsLeftOut(of: duplicate.book, withItsBook: true)
            decision.request.authoredResult?(.failure(ImportCancelled()))
        case .zipFolder(let batch):
            finishFolderQuestion(batch, for: decision)
        case .originalFile, .transcriptionOffer, .textDrafts:
            break
        }
    }

    /// A late match leaves the archive intact. Undo publication only while
    /// the archive and all its volumes still hold the files we read (FU75).
    /// A reinstated package always stays, marked as removed again (B85).
    func putBackRefusedPackages(_ refused: [ImportedBook], originals: [ImportedOriginal] = []) {
        guard !refused.isEmpty else { return }
        let canDiscard = originals.allSatisfy { original in
            guard let before = original.stamp, let now = OriginalFileStamp(of: original.url) else { return false }
            return now.stillHoldsArchive(before)
        }
        // A repair may have listed one under another ID, or a sync may
        // have listed a different revision of this ID. Check ownership
        // once for the batch, with fresh IDs as in isPackageNamed(like:).
        var snapshot = library
        let probes = refused.map { $0.book.withID(UUID()) }
        snapshot.books.append(contentsOf: probes)
        let owners = RemovalPackages(snapshot)
        for (imported, probe) in zip(refused, probes) {
            let book = imported.book
            guard FileImportService.namesManagedPackage(book), !book.isFeedItem, !owners.wasShared(probe),
                  let identity = imported.packageIdentity, !FileImportService.isSymbolicLink(book.tmbDirectory),
                  FileIdentity(of: book.tmbDirectory) == identity else { continue }
            if imported.packageIsOwnCopy {
                if canDiscard { discardCopy(book) }
            } else {
                do {
                    try RemovedFromLibraryMarker(book: book).write(into: book.tmbDirectory)
                } catch {
                    RemovedFromLibraryMarker.log("could not be marked as removed again: \(error)", for: book)
                }
            }
        }
    }

    /// Deletes the package of `copy`, a book an import brought in and the
    /// library does not list, as the Trash setting says. One that cannot be
    /// deleted is reported through the library's alert.
    func discardCopy(_ copy: Book) {
        do {
            try FileImportService.deleteBookPackage(copy)
        } catch {
            presentFilesystemError(Self.discardFailureContext, error: error)
        }
    }

    // MARK: - Questions a Quit Left Unanswered

    /// The launch repair's adoption of the packages the library does not
    /// list (`FileImportService.adoptOrphanedTMBPackages`), which then
    /// sets aside each duplicate's new copy the adoption passed over
    /// whose question this library is not asking: one that a quit, a logout,
    /// or a crash left unanswered (`DuplicateQuestionMarker`). A copy whose
    /// question still waits here, as when the repair runs again once the
    /// data directory is back, stays for its answer, and so does one whose
    /// question is less than a day old, which another Mac sharing the
    /// library may be asking. Only this repair moves copies: every other walk
    /// only passes such copies over.
    ///
    /// - Parameters:
    ///   - libraryDirectory: The folder walked: the library's, or a test's.
    ///   - access: How the repair reaches the packages' files (FR02).
    ///   - skips: The repair's tally of what it left in the cloud.
    ///   - trashItem: Moves a copy to the Trash; tests replace it, so
    ///     nothing they do reaches the real Trash.
    ///   - now: The time the age of a question is measured at.
    /// - Returns: How many books were adopted.
    @discardableResult
    func adoptOrphanedPackages(
        libraryDirectory: URL = TextMouthPaths.libraryDir,
        access: MaintenanceFileAccess = .live,
        skips: CloudSkips? = nil,
        trashItem: (URL) throws -> Void = FileImportService.moveToTrash,
        now: Date = Date()
    ) -> Int {
        let unanswered = UnansweredDuplicates()
        let adopted = FileImportService.adoptOrphanedTMBPackages(
            library: &library,
            libraryDirectory: libraryDirectory,
            access: access,
            skips: skips,
            unanswered: unanswered
        )
        guard !unanswered.packages.isEmpty else { return adopted }
        let store = recentlyDeleted?.store
        let moved = setAsideUnanswered(unanswered, store: store, access: access, trashItem: trashItem, now: now)
        // Once, after the repair, so one alert covers every copy.
        if !moved.isEmpty {
            if store != nil {
                presentAlert(RecentlyDeletedWording.unansweredCopies(moved), title: RecentlyDeletedWording.title)
            } else {
                presentAlert(
                    DuplicateCopyWording.unansweredTrashed(titles: moved),
                    title: DuplicateCopyWording.unansweredTrashedTitle
                )
            }
        }
        return adopted
    }

    /// How long a duplicate's question must have stood unanswered before
    /// the launch sets its copy aside: a day. A question another Mac sharing
    /// the library is asking has a marker newer than that, and its copy is
    /// there on this Mac too once the library is fully downloaded.
    private static let unansweredQuestionGrace: TimeInterval = 24 * 60 * 60

    /// Moves only a package whose question is no longer waiting and whose
    /// marker is older than a day. Nobody chose to delete it, so the Mac
    /// always uses the Trash and the phone keeps it without a deadline.
    /// If the move fails the marked package stays for the next launch.
    /// - Returns: The titles of the copies moved, for the alert.
    private func setAsideUnanswered(
        _ unanswered: UnansweredDuplicates,
        store: RecentlyDeleted?,
        access: MaintenanceFileAccess,
        trashItem: (URL) throws -> Void,
        now: Date
    ) -> [String] {
        // The copies this library is still asking about, by package name,
        // which a data-directory move keeps.
        let asked = Set(importDecisions.waiting.compactMap { decision -> String? in
            guard case .duplicate(let duplicate) = decision.kind else { return nil }
            return duplicate.book.tmbDirectoryName
        })
        var moved: [String] = []
        var firstFailure: Error?
        // Look up hidden owners once, only on a phone with an old copy.
        // Never promise Recover for a book whose ID it would refuse.
        lazy var unlistedIDs = RecentlyDeleted.Recovery.unlistedIDs(in: self.library)
        for package in unanswered.packages where !asked.contains(package.lastPathComponent) {
            let named = "DUPLICATE_UNANSWERED: \(DiagnosticLog.loggablePath(package)): "
                + "the duplicate question about this new copy was never answered" // l10n: no (debug log line)
            guard Self.questionIsOlderThanGrace(of: package, now: now) else {
                DiagnosticLog.event(
                    .storage,
                    "\(named), but it is less than a day old, so another Mac may be asking it and the copy stays"
                )
                continue
            }
            do {
                if let store {
                    // Use the same record and on-disk folder the launch
                    // would adopt. Never send a live row through recovery.
                    guard let book = try FileImportService.orphanedBook(
                        in: package, libraryDirectory: TextMouthPaths.libraryDir, access: access
                    )?.book, bookByID(book.id) == nil, !unlistedIDs.contains(book.id) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let folderID = library.folders.first { $0.fullPath == book.folderPath }?.id
                    let id = try store.put(book, folderID: folderID, retention: .indefinitely, now: now)
                    // The index never listed this package, so the receipt
                    // can be committed now. A quit here leaves it pending
                    // for RecentlyDeleted.reconcile at the next launch.
                    try store.commit(id)
                    moved.append(book.title)
                    DiagnosticLog.event(.storage, "\(named), so the copy was moved to Recently Deleted")
                } else {
                    guard !ThisDevice.isPhone else { throw CocoaError(.fileWriteUnknown) }
                    let title = Self.title(ofUnansweredCopy: package)
                    try trashItem(package)
                    moved.append(title)
                    DiagnosticLog.event(.storage, "\(named), so the copy was moved to the Trash")
                }
            } catch {
                if firstFailure == nil { firstFailure = error }
                DiagnosticLog.event(
                    .storage,
                    "\(named), and the move did not finish, so the next launch tries again: "
                        + error.localizedDescription
                )
            }
        }
        if let firstFailure, store != nil {
            presentAlert(RecentlyDeletedWording.problem(firstFailure), title: RecentlyDeletedWording.title)
        }
        return moved
    }

    /// Whether the duplicate question about the copy in `package` has stood
    /// for more than a day at `now`, by when its marker was written. A
    /// marker whose date cannot be read counts as new: leaving a copy for
    /// the next launch loses nothing.
    private static func questionIsOlderThanGrace(of package: URL, now: Date) -> Bool {
        let marker = DuplicateQuestionMarker.url(in: package)
        guard let written = (try? FileManager.default.attributesOfItem(atPath: marker.path))?[.modificationDate] as? Date
        else { return false }
        return now.timeIntervalSince(written) > unansweredQuestionGrace
    }

    /// The title of the new copy in `package`, from its record, or the
    /// package's name without ".tmb" when the record cannot be read.
    private static func title(ofUnansweredCopy package: URL) -> String {
        if let title = (try? BookInfo.load(from: package))?.metadata.title, !title.isEmpty {
            return title
        }
        return package.deletingPathExtension().lastPathComponent
    }

    // MARK: - Deleting an Original

    /// A file an import read, with its stamp from before the read, nil when
    /// it wasn't looked at.
    typealias ImportedOriginal = (url: URL, stamp: OriginalFileStamp?)

    /// The first read of a cloud placeholder can change its size and
    /// date. Keep the whole set silently, before a question or removal.
    private static func hasCloudOriginal(_ first: OriginalFileStamp?, and later: [ImportedOriginal]) -> Bool {
        first?.wasDataless == true || later.contains { $0.stamp?.wasDataless == true }
    }

    /// Deletes `url`, the original file of a book just imported, to the
    /// Trash or permanently as "Move to Trash instead of deleting" chooses
    /// (TODO S09). A deletion that fails is reported to the failure center
    /// with the file's path, in the words of that mode, and with a retry, so
    /// a file left behind is never taken for one removed; one that succeeds
    /// settles an earlier failure for the file. Leaving a file behind loses
    /// nothing, so such a failure never holds up quitting.
    ///
    /// A file that changed since its import read it isn't the one the library
    /// has, whether the listener is asked hours later or a retry comes a day
    /// after. It stays, and is reported with that reason and without a retry
    /// (B265). One that can't be examined now stays too, and can be tried again.
    ///
    /// The volumes of an archive in several go together or not at all
    /// (FU122): every file is looked at before any goes, and a set with one
    /// that changed, that may not be deleted or that was renamed or moved
    /// away stays whole, which the report says. Each is looked at again as it
    /// goes. When one is refused only then, those before it are gone, and the
    /// retry removes the rest.
    ///
    /// - Parameters:
    ///   - url: The original file.
    ///   - imported: The file's stamp from before its import
    ///     (`ImportRequest.originalStamp`); nil when it isn't known.
    ///   - later: The volumes read after `url`
    ///     (`ImportRequest.laterOriginals`); none for one file.
    ///   - delete: Removes a file; tests replace it, so nothing they do
    ///     reaches the real Trash. Its retry removes the same way.
    func deleteOriginalFile(
        at url: URL,
        unchangedSince imported: OriginalFileStamp? = nil,
        and later: [ImportedOriginal] = [],
        using delete: @escaping @MainActor @Sendable (URL) throws -> Void = { url in
            try FileImportService.deleteOriginalFile(at: url)
        }
    ) {
        guard !Self.hasCloudOriginal(imported, and: later) else { return }
        let originals: [ImportedOriginal] = [(url, imported)] + later
        /// What hasn't gone yet, which a retry removes.
        var left = originals
        var failing = url
        do {
            let files = MaintenanceFileAccess.live
            // A set that is gone altogether is removed, as one file is.
            if !later.isEmpty, !originals.allSatisfy({ files.isGone($0.url) }) {
                for original in originals {
                    failing = original.url
                    // A folder or a file of TextMouth's is never deleted, so then neither is any of its set.
                    if let reason = FileImportService.reasonToKeepOriginal(at: original.url) {
                        DiagnosticLog.event(.import, "ORIGINAL_KEPT: \(original.url.lastPathComponent): \(reason), so every volume of its set stays")
                        return
                    }
                    guard !files.isGone(original.url) else { throw OriginalFileMissing() }
                    try Self.checkOriginal(original)
                    try Self.checkMayDelete(original.url)
                }
            }
            while let original = left.first {
                failing = original.url
                try Self.checkOriginal(original)
                try delete(original.url)
                left.removeFirst()
                failureCenter.recordSuccess(.originalFile(original.url.path))
            }
        } catch {
            // A set has one report, of the volume that stops it now, not also of one that stopped it before.
            for original in left where original.url != failing {
                failureCenter.withdraw(.originalFile(original.url.path))
            }
            let subject = PersistenceFailure.Subject.originalFile(path: failing.path, movesToTrash: removalPreferences.movesToTrash)
            let isWholeSet = !later.isEmpty && left.count == originals.count
            let reason: any Error = isWholeSet ? OriginalSetKept(reason: error) : error
            if error is OriginalFileChanged {
                failureCenter.recordFailure(subject, path: failing.path, error: reason)
            } else {
                failureCenter.recordFailure(subject, path: failing.path, error: reason) { [weak self, left] _ in
                    self?.deleteOriginalFile(at: left[0].url, unchangedSince: left[0].stamp, and: Array(left.dropFirst()), using: delete)
                }
            }
        }
    }

    /// Checks `original` as `checkOriginal(at:isStill:)` does, when its stamp is known.
    private static func checkOriginal(_ original: ImportedOriginal) throws {
        if let stamp = original.stamp { try checkOriginal(at: original.url, isStill: stamp) }
    }

    /// Checks that the system would let the file at `url` go, as far as it
    /// says beforehand: a locked file or a folder that can't be written
    /// refuses.
    /// - Throws: `CocoaError(.fileWriteNoPermission)`, naming the file.
    private static func checkMayDelete(_ url: URL) throws {
        // A new URL each time: a URL keeps the values it was asked for.
        let isLocked = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable
        guard isLocked != true, FileManager.default.isDeletableFile(atPath: url.path) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    /// Checks that the file at `url` is the one its import read, which had the
    /// stamp `imported`. A file that is gone passes, since it counts as
    /// removed, and so does a folder, which the deletion itself refuses.
    /// - Throws: `OriginalFileChanged` when another file lies there, or the
    ///   system's reason when the file can't be examined.
    private static func checkOriginal(at url: URL, isStill imported: OriginalFileStamp) throws {
        guard !MaintenanceFileAccess.live.isGone(url), !FolderContents.isFolder(url) else { return }
        guard let now = OriginalFileStamp(of: url) else {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            throw CocoaError(.fileReadUnknown)
        }
        guard now.matches(imported) else { throw OriginalFileChanged() }
    }
}
