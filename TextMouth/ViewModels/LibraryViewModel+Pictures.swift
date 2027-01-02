import Combine
import Foundation
import os
import TextMouthBase
import TextMouthParsers

/// Says when a long run of Describe Pictures is due to say how far it is:
/// once each `interval`, counted from the run's start, however fast the
/// pictures pass.
///
/// A run has no window of its own yet, and a book of hundreds of pictures
/// takes many minutes: without a word now and then, a listener cannot
/// tell a run at work from one that hung. The words are spoken at low
/// priority, so they wait for whatever VoiceOver is reading.
struct PictureProgressPace: Sendable {
    /// How long passes between two announcements, in seconds.
    static let interval: TimeInterval = 60

    /// When the run began, or last said how far it was.
    private let lastSaid: OSAllocatedUnfairLock<Date>

    /// A pace whose first announcement is due `interval` after `start`.
    init(start: Date = Date()) {
        lastSaid = OSAllocatedUnfairLock(initialState: start)
    }

    /// Whether an announcement is due at `now`; when it is, the next is
    /// due `interval` after `now`.
    func isDue(at now: Date = Date()) -> Bool {
        lastSaid.withLock { last in
            guard now.timeIntervalSince(last) >= Self.interval else { return false }
            last = now
            return true
        }
    }
}

/// One job per book, including while its results are being saved. A
/// menu captures its own task so an old Cancel cannot start a new run
/// or cancel a later run of the same book.
@MainActor
final class PictureDescriptionJobs: ObservableObject {
    /// The app's jobs, shared by all readers.
    static let shared = PictureDescriptionJobs()

    /// Stop offering Cancel as soon as recognition has finished.
    @Published private(set) var cancellable: [UUID: Task<String, Never>] = [:]
    /// The longest a quit of the Mac app waits for the picture in hand and
    /// for the save of those before it.
    static let longestQuitWait: Duration = .seconds(10)
    /// Keep refusing a second run through the save and text rewrite.
    private var runs: [UUID: Task<String, Never>] = [:]
    /// Resume a long book's next batch in this app session. Leave the
    /// on-disk and synced records free of device-specific retry state.
    var nextPicture: [UUID: String] = [:]
    /// The iPhone stops looking at pictures when it leaves the screen.
    private var inBackground = false
    private var endHold: (@MainActor () -> Void)?
    private var pendingAnnouncements: [@MainActor () -> Void] = []

    /// The book still needs its files during the save and text rewrite,
    /// even though there is no longer a picture the reader can cancel.
    func isRunning(_ bookID: UUID) -> Bool { runs[bookID] != nil }

    /// Run the command and propagate cancellation from either its caller
    /// or its menu. Nil means the book could not start a new run.
    func run(_ bookID: UUID, work: @escaping @MainActor () async -> String) async -> String? {
        guard !inBackground, runs[bookID] == nil else { return nil }
        let task = Task { await work() }
        runs[bookID] = task
        cancellable[bookID] = task
        defer {
            finishedReading(bookID)
            runs[bookID] = nil
            if runs.isEmpty {
                endHold?()
                endHold = nil
            }
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// The completed descriptions are saved even after cancellation.
    func finishedReading(_ bookID: UUID) {
        if cancellable[bookID] != nil { cancellable[bookID] = nil }
    }

    /// Stop recognition and give any partial save time to finish. Even
    /// if several books are open, one hold covers all of their saves.
    func enteredBackground(beginHold: () -> (@MainActor () -> Void)) {
        inBackground = true
        if !runs.isEmpty, endHold == nil { endHold = beginHold() }
        for task in cancellable.values { task.cancel() }
    }

    /// What a quit of the Mac app waits for (`QuitHold`): each run stops as
    /// its Cancel stops it, and saves what it described. A quit that ended
    /// one where it stood lost up to two hours of descriptions.
    func quitWork(longestWait: Duration = PictureDescriptionJobs.longestQuitWait) -> QuitHold.Work {
        QuitHold.Work(
            isRunning: { !self.runs.isEmpty },
            end: {
                for task in self.cancellable.values { task.cancel() }
                for task in self.runs.values { _ = await task.value }
            },
            longestWait: longestWait,
            kind: "picture descriptions",
            finishing: { PictureWording.savingAtQuit }
        )
    }

    /// A listener returning to the app hears how far the command got.
    func becameActive() {
        inBackground = false
        let pending = pendingAnnouncements
        pendingAnnouncements.removeAll()
        for announce in pending { announce() }
    }

    /// Defer only the final answer. Progress that is out of date is
    /// never replayed on returning to the reader.
    func whenActive(_ announce: @escaping @MainActor () -> Void) {
        if inBackground { pendingAnnouncements.append(announce) }
        else { announce() }
    }
}

/// What the files of a book said about describing its pictures, read off
/// the main actor.
private enum PictureDescriptionReadiness: Sendable {
    /// Where the pictures that have no alternative text stand, without
    /// their bytes, and the descriptions the book already has.
    case ready(list: BookPictureList, existing: PictureDescriptionRecord?, edit: String? = nil)
    /// A reader that preceded picture references wrote this text.
    case refresh
    /// The editor is still open on this book.
    case textEdited
    /// The book could not be read, for the reason given.
    case failed(String)
}

extension LibraryViewModel {
    /// The tag of the debug log's line about a run of Describe Pictures: its
    /// counts only, never a picture's words.
    nonisolated static let picturesDescribedLogTag = "PICTURES_DESCRIBED"

    /// The menu checks only in-memory answers. Even when temporarily
    /// unlocked, a protected book must leave no plain descriptions behind.
    /// A temporary book (FR131) isn't offered it yet: the descriptions are
    /// saved by the library's own writer, which takes nothing for such a book.
    nonisolated static func canDescribePictures(of book: Book) -> Bool {
        book.belongsToSharedLibrary && book.supportsPictureDescriptions && !book.isProtectedForDisplay
            && !UnlockedSources.isUnlocked(book.bookFileURL)
    }

    /// Describes pictures without author text and improves older machine
    /// descriptions when possible. Writes the results into the book's text.
    ///
    /// The pictures without alternative text are found in the book's file
    /// and described beside the descriptions it has (`PictureDescriber`);
    /// the record is written to the book's package, the one it replaces
    /// kept beside it; and the book's text is written anew, so each
    /// description stands at its picture's place, the book's saved places
    /// following their words. Nothing is described at import or without
    /// this being asked for.
    /// - Parameters:
    ///   - describer: The describer; the app's own unless a test gives one.
    ///   - announce: Given, about once a minute while a long run goes on,
    ///     how far it is (`PictureWording.progress(done:total:)`), for the
    ///     caller to have VoiceOver say from its own window.
    /// - Returns: What to tell the user, as VoiceOver says it. Empty when a
    ///   temporary book was deleted meanwhile (FR131), which tells nothing.
    func describePictures(
        of book: Book, describer: PictureDescriber? = nil,
        announcingProgress announce: (@MainActor (String) -> Void)? = nil
    ) async -> String {
        guard book.supportsPictureDescriptions else { return PictureWording.unsupportedFormat }
        guard Self.canDescribePictures(of: book) else { return ProtectionWording.explanation }
        // Refused in the words every command waits in while a book's text
        // is read again, and while a text extraction runs.
        if let busy = readingAgainRefusal() { return PictureWording.failed(busy) }
        guard !isExtracting else { return PictureWording.failed(PictureWording.tryAgain) }
        let jobs = PictureDescriptionJobs.shared
        let result = await jobs.run(book.id) {
            await self.describeAndSavePictures(of: book, describer: describer, jobs: jobs, announce: announce)
        }
        guard !home.isGivenUp else { return "" }
        return result ?? PictureWording.failed(PictureWording.tryAgain)
    }

    /// The task the reader can cancel. Keep finished pictures even if
    /// the listener leaves the screen or stops partway through the book.
    private func describeAndSavePictures(
        of original: Book, describer: PictureDescriber?, jobs: PictureDescriptionJobs,
        announce: (@MainActor (String) -> Void)?
    ) async -> String {
        var describer = describer ?? PictureDescriber.current(preferences: TextMouthRuntime.current.preferences)
        describer.resumeAt = jobs.nextPicture[original.id]
        let book: Book
        var readiness = await Self.pictureDescriptionReadiness(of: original)
        if case .refresh = readiness {
            // Ask for the same one-book rewrite that moves saved places
            // after a description. Never start a library-wide migration.
            guard !Task.isCancelled else { return PictureWording.stopped }
            guard await rewritePictureText(of: original) else { return PictureWording.failed(PictureWording.tryAgain) }
            book = library.books.first { $0.id == original.id } ?? original
            readiness = await Self.pictureDescriptionReadiness(of: book, mayRefresh: false)
        } else {
            book = original
        }
        guard !Task.isCancelled else { return PictureWording.stopped }
        let list: BookPictureList
        let existing: PictureDescriptionRecord?
        let edit: String?
        switch readiness {
        case .textEdited: return PictureWording.textEdited
        case .failed(let reason): return PictureWording.failed(reason)
        case .refresh: return PictureWording.nothingToDescribe
        case .ready(let found, let record, let digest): (list, existing, edit) = (found, record, digest)
        }
        // A listener can remove every picture from an edit. Its record
        // still belongs to the book and may be wanted after a later Redo.
        guard !list.places.isEmpty else {
            return PictureWording.finished(described: 0, left: 0, unreadable: list.missing)
        }

        // Serialize every save with moves and edits. Ask where the book
        // is only after any pending move has finished, even mid-run.
        var saved = PictureDescriptionStore.RunSave()
        let save: @MainActor @Sendable (PictureDescriptionRecord) async throws -> Void = { record in
            let previous = saved
            saved = try await OffMainWork.runThrowing {
                let boundary = StorageBoundary.shared
                return try boundary.perform(.textExtraction) { _ in
                    let placed = DispatchQueue.main.sync { self.atItsPlaceNow(book) }
                    let current = boundary.rebasedToCurrent(placed ?? book)
                    guard !current.isPasswordProtected else { throw LibraryEditFailure(message: ProtectionWording.explanation) }
                    if edit != nil { try Self.checkEditedSource(of: current) }
                    return try PictureDescriptionStore.writeDescribed(record, since: existing, for: current, after: previous)
                }
            }
            self.workKept(book.id)
        }
        describer.checkpoint = save
        let outcome: PictureDescriber.Outcome
        let pace = PictureProgressPace()
        do {
            let partial = edit != nil || list.missing > 0 || existing?.pictures.contains { $0.source == .edited } == true
            outcome = try await Self.describing(
                list.places, of: book, beside: existing, preservingOthers: partial, with: describer
            ) { done, total in
                guard let announce, pace.isDue() else { return }
                Task { @MainActor in
                    guard jobs.cancellable[book.id]?.isCancelled == false else { return }
                    announce(PictureWording.progress(done: done, total: total))
                }
            }
        } catch {
            return PictureWording.failed(error.localizedDescription)
        }
        jobs.finishedReading(book.id)
        let unreadable = list.missing + outcome.unreadableCount
        let record = outcome.record
        let changed = outcome.describedCount > 0 || record.pictures != (existing?.pictures ?? [])
        // Never rewrite the record or the text for a cancellation before
        // the first result, even if some pictures have since gone away.
        let needsText = !(outcome.wasCancelled && outcome.describedCount == 0) && (changed || !record.pictures.isEmpty)

        if changed && needsText {
            do {
                try await save(record)
            } catch {
                return PictureWording.failed(error.localizedDescription)
            }
            DiagnosticLog.event(
                .storage,
                "\(Self.picturesDescribedLogTag): \(book.title): \(saved.describedCount) described, \(outcome.leftCount) left, \(saved.total) in all"
            )
        }

        // Remember the next picture only after a successful save or a
        // batch with nothing to save, such as a page of tiny ornaments.
        jobs.nextPicture[book.id] = outcome.nextPicture
        guard needsText else {
            return PictureWording.finished(
                described: 0, left: outcome.leftCount, stop: outcome.recognitionStop,
                cancelled: outcome.wasCancelled, unreadable: unreadable
            )
        }

        // An editor can have opened or saved newer words during recognition.
        // Keep the record and leave those words alone until another request.
        if BookTextEditSessions.shared.isEditing(book.id) { return PictureWording.textEdited }
        let placed = atItsPlaceNow(book) ?? book
        let current = await OffMainWork.run { BookTextEditSessions.recordedEditDigest(of: placed, access: .live) }
        guard current == edit else { return PictureWording.failed(PictureWording.tryAgain) }
        let source = edit.map { MarkdownCacheService.TextSource.pictureEdit(digest: $0, references: list.editedReferences) }

        // The text is written from the record even when this run described
        // nothing new: an earlier run may have saved its descriptions and
        // been unable to write the text, which then still lacks them.
        guard await rewritePictureText(of: placed, from: source) else { return PictureWording.failed(PictureWording.tryAgain) }
        // A run that ended early says how many pictures it left, or the
        // user would take a long book for described.
        return PictureWording.finished(
            described: saved.describedCount, left: outcome.leftCount, stop: outcome.recognitionStop,
            cancelled: outcome.wasCancelled, keptPrevious: saved.keptPrevious, unreadable: unreadable
        )
    }

    /// The same guarded rewrite before a run on an old text and after a
    /// successful save. A refusal leaves the current text alone.
    private func rewritePictureText(of book: Book, from source: MarkdownCacheService.TextSource? = nil) async -> Bool {
        await withCheckedContinuation { continuation in
            let started = rewriteText(afterDescribingPicturesOf: book, from: source) { wasLeft in
                continuation.resume(returning: !wasLeft)
            }
            if !started { continuation.resume(returning: false) }
        }
    }

    /// Describes the pictures at `places` in `book`'s file, off the main
    /// actor, reading each picture from the file as its turn comes
    /// (`PictureDescriber.describing(_:beside:loadingEach:progress:)`): the
    /// book's pictures are decoded one at a time. `progress` is told, before
    /// each picture, how many are done and how many the run describes.
    /// - Throws: the reader's error if the file cannot be reopened, and
    ///   what the describer throws.
    private nonisolated static func describing(
        _ places: [BookPicturePlace], of book: Book, beside existing: PictureDescriptionRecord?, preservingOthers: Bool,
        with describer: PictureDescriber, progress: @Sendable (_ done: Int, _ total: Int) -> Void
    ) async throws -> PictureDescriber.Outcome {
        guard let open = book.format.pictureReader else { throw CocoaError(.featureUnsupported) }
        let access = MaintenanceFileAccess.live
        let source = try access.read(book.bookFileURL) { try open(book.bookFileURL) }
        return try await describer.describing(places, beside: existing, preservingOtherDescriptions: preservingOthers, loadingEach: { place in
            try? access.read(book.bookFileURL) { source.picture(at: place) }
        }, progress: progress)
    }

    /// Reads, off the main actor, what describing `book`'s pictures starts
    /// from: whether its text holds an edit, where its pictures without
    /// alternative text stand, and the descriptions it has.
    private nonisolated static func pictureDescriptionReadiness(
        of book: Book, mayRefresh: Bool = true
    ) async -> PictureDescriptionReadiness {
        let cancellation = ImportCancellation()
        return await withTaskCancellationHandler {
            await OffMainWork.run {
                ImportCancellation.$current.withValue(cancellation) {
                    readPictureList(of: book, mayRefresh: mayRefresh)
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
    }

    /// As for a travelling edit, check that the file still belongs to
    /// this text. A replacement can arrive before or during recognition,
    /// and the description record is saved before the text writer runs.
    private nonisolated static func checkEditedSource(of book: Book) throws {
        guard let source = BookTextEditSessions.recordedTextCacheFingerprint(of: book, access: .live)?.source,
              !BookTextEditSessions.hasChanged(source, at: book.bookFileURL, access: .live)
        else { throw LibraryEditFailure(message: PictureWording.tryAgain) }
    }

    /// Open and digest off the main thread. A cancellation while gathering
    /// places must never prune descriptions of the remaining pictures.
    private nonisolated static func readPictureList(of book: Book, mayRefresh: Bool) -> PictureDescriptionReadiness {
        if BookTextEditSessions.shared.isEditing(book.id) { return .textEdited }
        // The pictures are in the book's file, which can be away while
        // its reader shows its saved text (FR115).
        if let refusal = MaintenanceFileAccess.live.missingFileRefusal(of: book) {
            return .failed(refusal)
        }
        // A command can arrive before the library's background check.
        guard !book.isPasswordProtected else { return .failed(ProtectionWording.explanation) }
        do {
            guard let open = book.format.pictureReader else { return .failed(PictureWording.unsupportedFormat) }
            let access = MaintenanceFileAccess.live
            let edit = BookTextEditSessions.recordedEditDigest(of: book, access: access)
            let cache = MarkdownCacheService.cacheURL(for: book)
            // A scan cannot recover page boundaries without another
            // recognition run. Only the listener's Redo can request one.
            let pages = try edit == nil ? access.read(book.bookFileURL) { try book.picturePages() } : nil
            if mayRefresh, access.isGone(cache) {
                return pages != nil || edit != nil ? .failed(PictureWording.tryAgain) : .refresh
            }
            let expected = book.pictureTextDigest(edit: edit, access: access)
            var markdown = try book.pictureText(at: cache, expectedDigest: expected, access: access)
            if edit != nil {
                // The saved references are authoritative. Even a missing
                // picture cannot be inferred from a new import.
                if PictureMarkdown.candidates(in: markdown).isEmpty {
                    return .ready(list: BookPictureList(), existing: nil, edit: edit)
                }
                try checkEditedSource(of: book)
            } else if mayRefresh, pages == nil {
                // Word and DAISY can lose a part's base, KFX a silent
                // picture and rich text the position behind a shared tag.
                // Keep these extra names in memory until the rewrite.
                let unnamed = PictureMarkdown.images(in: markdown).isEmpty
                let inlineFrames = [.odt, .slides].contains(book.format) && markdown.contains("](<>)")
                if try unnamed || inlineFrames || [.doc, .docx, .daisy, .kfx, .rtf, .rtfd].contains(book.format) ||
                    (book.format == .mobi && access.read(book.bookFileURL) { try KFXPictures.isContainer(at: book.bookFileURL) }) {
                    let latest = try access.read(book.bookFileURL) {
                        try PictureMarkdown.$includeNames.withValue(true) {
                            try MarkdownCacheService.extractedText(for: book, includesPages: true)
                        }
                    }
                    if let latest { try PictureMarkdown.checkForDescriptions(latest.markdown) }
                    // A book without pictures need not be rewritten.
                    if unnamed {
                        if let latest, !PictureMarkdown.images(in: latest.markdown).isEmpty { return .refresh }
                        return .ready(list: BookPictureList(), existing: nil)
                    }
                    markdown = latest?.markdown ?? markdown
                }
            }
            let list = try access.read(book.bookFileURL) {
                if let pages {
                    let named = try pages.namingPictures(in: markdown)
                    return pages.pictures(in: [(named, "")])
                }
                let source = try open(book.bookFileURL)
                if edit != nil { return try source.pictures(inEditedText: markdown) }
                return try source.pictures(in: book.pictureTexts(in: markdown))
            }
            switch PictureDescriptionStore.read(from: book.tmbDirectory) {
            case .found(let record): return .ready(list: list, existing: record, edit: edit)
            case .missing, .unusable: return .ready(list: list, existing: nil, edit: edit)
            // Descriptions only in the cloud, or written by a later
            // TextMouth, are never written over.
            case .inCloud: return .failed(PictureWording.tryAgain)
            case .unsupportedVersion: return .failed(PictureWording.newerVersion)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
