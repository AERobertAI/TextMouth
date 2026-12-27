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

/// The books whose pictures are being described now, so a second Describe
/// Pictures on the same book is refused while the first runs.
@MainActor
final class PictureDescriptionJobs {
    /// The app's one set.
    static let shared = PictureDescriptionJobs()

    /// The IDs of the books being described.
    private var bookIDs: Set<UUID> = []

    /// Marks `bookID` as being described; false when it already is.
    func begin(_ bookID: UUID) -> Bool {
        bookIDs.insert(bookID).inserted
    }

    /// Marks `bookID` as no longer being described.
    func end(_ bookID: UUID) {
        bookIDs.remove(bookID)
    }
}

/// What the files of a book said about describing its pictures, read off
/// the main actor.
private enum PictureDescriptionReadiness: Sendable {
    /// Where the pictures that have no alternative text stand, without
    /// their bytes, and the descriptions the book already has.
    case ready(places: [BookPicturePlace], existing: PictureDescriptionRecord?)
    /// The book's text holds an edit of the user's, which writing the
    /// descriptions into the text would replace.
    case textEdited
    /// The book could not be read, for the reason given.
    case failed(String)
}

extension LibraryViewModel {
    /// The tag of the debug log's line about a run of Describe Pictures: its
    /// counts only, never a picture's words.
    nonisolated static let picturesDescribedLogTag = "PICTURES_DESCRIBED"

    /// Whether Describe Pictures… can describe `book`'s pictures. It reads no file
    /// (`Book.isLockedForDisplay`), since the Book menu asks it as it is
    /// drawn; a locked book it does not know of yet is refused by the
    /// reading itself, in its own words.
    nonisolated static func canDescribePictures(of book: Book) -> Bool {
        book.supportsPictureDescriptions && !book.isLockedForDisplay
    }

    /// Describes the pictures of `book` that have no description (Describe
    /// Pictures…), on this device, and writes them into the book's text.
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
    /// - Returns: What to tell the user, as VoiceOver says it.
    func describePictures(
        of book: Book, describer: PictureDescriber? = nil,
        announcingProgress announce: (@MainActor (String) -> Void)? = nil
    ) async -> String {
        guard Self.canDescribePictures(of: book) else { return PictureWording.unsupportedFormat }
        // Refused in the words every command waits in while a book's text
        // is read again, and while a text extraction runs.
        if let busy = readingAgainRefusal() { return PictureWording.failed(busy) }
        guard !isExtracting, PictureDescriptionJobs.shared.begin(book.id) else {
            return PictureWording.failed(Self.tryAgainSentence)
        }
        defer { PictureDescriptionJobs.shared.end(book.id) }

        let describer = describer ?? PictureDescriber.current(preferences: TextMouthRuntime.current.preferences)
        let places: [BookPicturePlace]
        let existing: PictureDescriptionRecord?
        switch await Self.pictureDescriptionReadiness(of: book) {
        case .textEdited: return PictureWording.textEdited
        case .failed(let reason): return PictureWording.failed(reason)
        case .ready(let found, let record): (places, existing) = (found, record)
        }

        let outcome: PictureDescriber.Outcome
        let pace = PictureProgressPace()
        do {
            outcome = try await Self.describing(places, of: book, beside: existing, with: describer) { done, total in
                guard let announce, pace.isDue() else { return }
                Task { @MainActor in announce(PictureWording.progress(done: done, total: total)) }
            }
        } catch {
            return PictureWording.failed(error.localizedDescription)
        }
        let record = outcome.record
        let changed = outcome.describedCount > 0 || record.pictures != (existing?.pictures ?? [])
        // A book with no description, old or new, has nothing to write.
        guard changed || !record.pictures.isEmpty else {
            return PictureWording.finished(described: 0, left: outcome.leftCount, stop: outcome.recognitionStop)
        }

        if changed {
            // The record is written as storage work, in the package where
            // the book is now, before the text that is written from it,
            // and with the edits of descriptions taken while the run went on.
            do {
                try await OffMainWork.runThrowing {
                    let boundary = StorageBoundary.shared
                    try boundary.perform(.textExtraction) { _ in
                        try PictureDescriptionStore.writeDescribed(
                            record, into: boundary.rebasedToCurrent(book).tmbDirectory
                        )
                    }
                }
            } catch {
                return PictureWording.failed(error.localizedDescription)
            }
            DiagnosticLog.event(
                .storage,
                "\(Self.picturesDescribedLogTag): \(book.title): \(outcome.describedCount) described, \(outcome.leftCount) left, \(record.pictures.count) in all"
            )
        }

        // Describing takes time, in which the user may have edited the
        // book's text: writing the text anew would replace that edit, so it
        // is asked about again. The descriptions are saved, and reach the
        // text when it is next read again.
        if await Self.textHoldsAnEdit(of: book) { return PictureWording.textEdited }

        // The text is written from the record even when this run described
        // nothing new: an earlier run may have saved its descriptions and
        // been unable to write the text, which then still lacks them.
        let wasLeft: Bool? = await withCheckedContinuation { continuation in
            let started = rewriteText(afterDescribingPicturesOf: book) { wasLeft in
                continuation.resume(returning: wasLeft)
            }
            if !started { continuation.resume(returning: nil) }
        }
        // The descriptions are saved either way; a text that could not be
        // written now takes them when the book's text is next read again.
        guard wasLeft == false else { return PictureWording.failed(Self.tryAgainSentence) }
        // A run that ended early says how many pictures it left, or the
        // user would take a long book for described.
        return PictureWording.finished(
            described: outcome.describedCount, left: outcome.leftCount, stop: outcome.recognitionStop
        )
    }

    /// The sentence that asks the user to try again shortly, as the cloud
    /// refusals end.
    private nonisolated static var tryAgainSentence: String {
        // Translators: Last sentence of why a cloud operation was refused for now: wait and try again.
        InterfaceText.line("common.tryAgainInAMoment", "Try again in a moment.")
    }

    /// Whether `book`'s text is being edited in Edit Text, or holds an edit
    /// TextMouth took, which only the user's own Redo Text Extraction may
    /// replace (B12). Read off the main actor, since it reads content.md.
    private nonisolated static func textHoldsAnEdit(of book: Book) async -> Bool {
        await OffMainWork.run { holdsAnEdit(book) }
    }

    /// The check of `textHoldsAnEdit(of:)`, for work already off the main actor.
    private nonisolated static func holdsAnEdit(_ book: Book) -> Bool {
        let sessions = BookTextEditSessions.shared
        return sessions.isEditing(book.id) || BookTextEditSessions.holdsTakenEdit(book, access: sessions.access)
    }

    /// Describes the pictures at `places` in `book`'s file, off the main
    /// actor, reading each picture from the file as its turn comes
    /// (`PictureDescriber.describing(_:beside:loadingEach:progress:)`): the
    /// book's pictures are decoded one at a time. `progress` is told, before
    /// each picture, how many are done and how many the run describes.
    /// - Throws: the reader's error if the file cannot be reopened, and
    ///   what the describer throws.
    private nonisolated static func describing(
        _ places: [BookPicturePlace], of book: Book, beside existing: PictureDescriptionRecord?,
        with describer: PictureDescriber, progress: @Sendable (_ done: Int, _ total: Int) -> Void
    ) async throws -> PictureDescriber.Outcome {
        let source: any BookPictureSource
        if book.format == .fictionBook {
            source = try FictionBookParser.pictures(at: book.bookFileURL)
        } else {
            source = try EPUBPictures(url: book.bookFileURL)
        }
        return try await describer.describing(
            places, beside: existing, loadingEach: source.picture(at:), progress: progress
        )
    }

    /// Reads, off the main actor, what describing `book`'s pictures starts
    /// from: whether its text holds an edit, where its pictures without
    /// alternative text stand, and the descriptions it has.
    private nonisolated static func pictureDescriptionReadiness(of book: Book) async -> PictureDescriptionReadiness {
        await OffMainWork.run {
            if holdsAnEdit(book) {
                return .textEdited
            }
            // The pictures are in the book's file, which can be away while
            // its reader shows its saved text (FR115).
            if let refusal = MaintenanceFileAccess.live.missingFileRefusal(of: book) {
                return .failed(refusal)
            }
            do {
                let places: [BookPicturePlace]
                if book.format == .fictionBook {
                    let prepared = try FictionBookParser.bookAndPictures(url: book.bookFileURL)
                    places = prepared.pictures.placesOfPicturesWithoutAlternativeText(in: prepared.book.chapters)
                } else {
                    places = try EPUBPictures.undescribedPictures(inBookAt: book.bookFileURL).places
                }
                switch PictureDescriptionStore.read(from: book.tmbDirectory) {
                case .found(let record): return .ready(places: places, existing: record)
                case .missing, .unusable: return .ready(places: places, existing: nil)
                // Descriptions only in the cloud, or written by a later
                // TextMouth, are never written over.
                case .inCloud: return .failed(tryAgainSentence)
                case .unsupportedVersion: return .failed(PictureWording.newerVersion)
                }
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }
}
