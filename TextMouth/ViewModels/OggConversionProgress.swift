import Combine
import os
import SwiftUI
import TextMouthBase

/// How the conversion of a book's audio ended, for the reader whose Play
/// waits for it (`OggConversionProgress.wait(for:until:)`, FU81).
enum AudioConversionEnding: Equatable, Sendable {
    /// The book can be played. `notice` tells of sound that could not be
    /// decoded; nil when all of it was.
    case ready(notice: String?)
    /// It was cancelled, and the book is as it was (FR118).
    case cancelled
    /// TextMouth could not run for a while, as on a Mac asleep, so the reader
    /// waits no more: a book that begins to speak long after its Play would
    /// startle. The conversion goes on.
    case stoodStill
    /// The book could not be converted, for the reason `message` gives under
    /// `title`.
    case failed(title: String, message: String)
}

/// The conversion to AAC of audio the library already has, Ogg (B06) and
/// whatever else no reader may open (B88): which books are being converted,
/// which can't be played until it ends, the readers that wait for it, and how
/// far the book under way has got, which the Mac's Library window shows in
/// its overlay, the iPhone's Library in a card (B146), and the book's reader
/// above its controls, as in "Converting audio: 12 of 176 tracks of “Harbor
/// Dramas”".
///
/// An object of its own, as the text extraction's progress is
/// (`TextExtractionProgress`), so a track converted redraws only the views
/// that show it.
@MainActor
final class OggConversionProgress: ObservableObject {
    /// The overlay's title.
    nonisolated static var title: String {
        // Translators: Title of the overlay or card shown while the audio of a book in the library is converted to a format TextMouth plays. Title case.
        InterfaceText.line("oggConversionProgress.title", "Converting Audio")
    }
    /// How much of the book is converted, as the overlay shows it and
    /// VoiceOver hears it along the way: "42 percent converted".
    nonisolated static func percentConverted(_ percent: Int) -> String {
        // Translators: How much of a book's audio has been converted to a format TextMouth plays, shown in the overlay titled Converting Audio and spoken now and then. %lld is the percent done, from 0 to 100.
        InterfaceText.line("oggConversionProgress.percent", "\(number: percent) percent converted")
    }

    /// What converts; a test puts a stand-in here.
    var tool = ImportAudioConverter.Tool.afconvert

    #if os(macOS)
    /// Begins work the system must not slow down, and returns what ends it.
    /// Behind other windows, App Nap would delay the looks at a conversion,
    /// and one late enough would be taken for a Mac that slept.
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { name in
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: name)
        return { ProcessInfo.processInfo.endActivity(activity) }
    }
    #else
    /// Begins work the system must let finish should the app leave the
    /// screen, and returns what ends it (`PhoneLifeCycle.beginHold`): iOS
    /// then lets a book's conversion go on for a moment, and pauses it until
    /// TextMouth is back (B146).
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }
    #endif
    /// A step of a conversion somebody asked for.
    enum AskedStep {
        case began(bookID: UUID)
        case moved
        case ended(isConverted: Bool)
    }
    /// Hears each such step, for the iPhone's system task, which keeps the
    /// conversion running with the phone locked (`PhoneConversionTask`);
    /// nothing hears it on the Mac. The system takes such a task only for
    /// what a person just asked for, so the pass at launch has none.
    var onAskedStep: @MainActor (AskedStep) -> Void = { _ in }

    /// How often the conversion under way is looked at, for its percent and
    /// whether TextMouth stood still: seldom enough that a braille display is
    /// not kept busy, as with a download.
    var lookInterval = Duration.seconds(ReaderCloudWording.elapsedStep)
    /// The time now, on a clock that goes on while the device sleeps.
    var now: @MainActor () -> ContinuousClock.Instant = { .now }
    /// The longest time between two looks that still counts as TextMouth
    /// running: after a longer one, no book starts by itself. Four looks'
    /// time, a guess: longer than a busy Mac puts a look off, and shorter than
    /// anybody is away.
    static let longestStandstill = Duration.seconds(20)
    /// When the conversion under way was last looked at.
    private var lastLook = ContinuousClock.Instant.now

    /// Ends the hold of the book under way.
    private var endHold: (@MainActor () -> Void)?
    /// Whether somebody asked for the conversion under way as it began.
    private var isAskedUnderWay = false

    /// Names each book as it can be played, somebody waiting for it or not.
    let converted = PassthroughSubject<UUID, Never>()

    /// Whether a book is being converted, which shows the overlay.
    @Published private(set) var isConverting = false
    /// How many of the book's tracks are converted.
    @Published private(set) var current = 0
    /// How many tracks the book has to convert.
    @Published private(set) var total = 0
    /// How much of the book is converted, from 0 to 99 until it is done, by
    /// the bytes written: a book of one long file has no other measure.
    @Published private(set) var percent = 0
    /// What the overlay says; empty while nothing converts.
    @Published private(set) var message = ""
    /// One writer on the main actor. A statistics worker must also be
    /// able to see a conversion that began after it selected its books.
    private nonisolated let converting = OSAllocatedUnfairLock<(id: UUID, title: String)?>(initialState: nil)
    /// The book being converted, and its title, while one is.
    nonisolated private(set) var underWay: (id: UUID, title: String)? {
        get { converting.withLock { $0 } }
        set { converting.withLock { $0 = newValue } }
    }

    /// One conversion in line: of a book somebody asked for, or of the next
    /// book of the pass over the library at launch.
    @MainActor
    private final class Job {
        /// The book it converts, if it is one book's.
        let bookID: UUID?
        /// Whether somebody asked for it, rather than the pass.
        let isAsked: Bool
        /// Whether a reader's Play asked for it, rather than the audio editor
        /// or a transcription.
        let isByPlay: Bool
        /// The work, which waits for the conversions before it.
        var task: Task<Void, Never>?
        /// Whether its turn has come.
        var hasBegun = false
        /// Whether it was cancelled.
        var isCancelled = false
        /// Whether the book plays a converted file by now, whatever becomes
        /// of its other files (`noteChange(of:)`).
        var hasChangedBook = false

        init(bookID: UUID?, isAsked: Bool, isByPlay: Bool) {
            self.bookID = bookID
            self.isAsked = isAsked
            self.isByPlay = isByPlay
        }
    }

    /// The conversions that have not ended, in order.
    @Published private var line: [Job] = []
    /// The last conversion in line: each one starts once the one before it
    /// has ended, so two books never convert at once.
    private var lastInLine: Task<Void, Never>?
    /// The reader that waits: its book, and what tells it how the conversion
    /// ended. One at most waits, since Play in another pauses it.
    private var waiting: (bookID: UUID, ended: @MainActor (AudioConversionEnding) -> Void)?

    // MARK: - The Line

    /// Whether the book `bookID` is being converted, or somebody asked for it
    /// and it waits its turn, so its reader must not play it. A conversion
    /// that was cancelled counts until its last file is gone.
    func isConverting(_ bookID: UUID) -> Bool {
        underWay?.id == bookID || line.contains { $0.isAsked && $0.bookID == bookID }
    }

    /// The reader shows its request even while it waits. The Library shows whichever book has begun.
    /// A cancelled conversion may still be clearing up when a new request arrives for the same book.
    private func cancellableJob(for readerBookID: UUID?) -> Job? {
        if let readerBookID {
            return line.first { $0.isAsked && !$0.isCancelled && $0.bookID == readerBookID }
        }
        guard let underWay else { return nil }
        return line.first { $0.hasBegun && !$0.isCancelled && $0.bookID == underWay.id }
    }

    /// Whether somebody asked already, so nobody has to ask again.
    func isAskedFor(_ bookID: UUID) -> Bool {
        cancellableJob(for: bookID) != nil
    }

    /// Tie the button to the job it shows. A delayed press must not stop the next book or a retry of this one.
    func cancelAction(
        for readerBookID: UUID? = nil,
        perform cancel: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        let shown = cancellableJob(for: readerBookID)
        return { [weak self, weak shown] in
            guard let shown, self?.cancellableJob(for: readerBookID) === shown else { return }
            cancel()
        }
    }

    /// Whether Play started the conversion of the book `bookID` that is in line
    /// or under way, so that its Cancel in the reader takes VoiceOver to Play
    /// (FR118). A Play that found it asked for already didn't.
    func isStartedByPlay(_ bookID: UUID) -> Bool {
        line.contains { $0.isByPlay && !$0.isCancelled && $0.bookID == bookID }
    }

    /// How much of the book `bookID` is converted, from 0 to 99: 0 before its
    /// turn, and while a conversion of it that was cancelled clears up, since
    /// the next one starts over.
    func percent(of bookID: UUID) -> Int {
        guard underWay?.id == bookID, !line.contains(where: { $0.hasBegun && $0.isCancelled }) else { return 0 }
        return percent
    }

    /// Runs `work`, the conversion of one book, once every conversion put in
    /// line before it has ended, then hands `ended` what it came to, when it
    /// is in line no more. A cancelled conversion whose turn never came does
    /// nothing, and ends at once.
    /// - Parameters:
    ///   - bookID: The book, which counts as converting from now until `work`
    ///     ends if somebody asked for it.
    ///   - asked: Whether somebody did, rather than the pass at launch.
    ///   - byPlay: Whether that was a reader's Play (`isStartedByPlay(_:)`).
    @discardableResult
    func enqueue(
        bookID: UUID? = nil,
        asked: Bool = true,
        byPlay: Bool = false,
        _ work: @escaping @MainActor () async -> OggBookConversionResult,
        then ended: @escaping @MainActor (OggBookConversionResult) -> Void = { _ in }
    ) -> Task<Void, Never> {
        let job = Job(bookID: bookID, isAsked: asked, isByPlay: byPlay)
        let previous = lastInLine
        let task = Task { @MainActor [weak self] in
            await previous?.value
            var result = OggBookConversionResult.cancelled
            if !job.isCancelled {
                job.hasBegun = true
                result = await work()
                if result.isConverted { job.hasChangedBook = true }
                // Whatever stopped it on the way, it was cancelled. A book
                // that isn't as it was any more waits, and is told of so.
                if job.isCancelled, !result.isConverted { result = job.hasChangedBook ? .waiting(.bookChanged) : .cancelled }
            }
            self?.line.removeAll { $0 === job }
            ended(result)
        }
        job.task = task
        line.append(job)
        lastInLine = task
        return task
    }

    /// Cancels the conversion of the book `bookID`, under way or in line.
    /// - Returns: Whether that left the book as it was, known once what had
    ///   begun has cleared up after itself: false for one that had come as far
    ///   as the book's own files, and was finished or failed with some of them
    ///   converted, and when nothing was left to cancel.
    func cancel(_ bookID: UUID) -> Task<Bool, Never> {
        let jobs = line.filter { $0.bookID == bookID && !$0.isCancelled }
        for job in jobs {
            job.isCancelled = true
            job.task?.cancel()
        }
        // One whose turn never came is out of the line now, not in its turn.
        line.removeAll { $0.isCancelled && !$0.hasBegun }
        let begun = jobs.filter(\.hasBegun)
        return Task {
            for job in begun { await job.task?.value }
            return !jobs.isEmpty && !begun.contains(where: \.hasChangedBook)
        }
    }

    /// Whether a conversion works on the files of the book `bookID`, if only
    /// to see which must be converted, or was asked for and waits its turn. A
    /// book whose turn in the pass at launch hasn't come is left out: the pass
    /// passes over one that is gone by then.
    func holds(_ bookID: UUID) -> Bool {
        line.contains { ($0.hasBegun || $0.isAsked) && $0.bookID == bookID }
    }

    /// Automatic removal waits for every conversion in line, including a
    /// launch job waiting for its turn and a cancelled job clearing up (B292).
    var pendingBookIDs: Set<UUID> {
        var ids = Set(line.compactMap(\.bookID))
        if let underWay { ids.insert(underWay.id) }
        return ids
    }

    /// Stops the conversion of the book `bookID`, for its removal, and
    /// returns once nothing writes into the book any more. What had begun has
    /// then taken its own files away, also one cancelled earlier; or, if it
    /// had come as far as the book's files, it has finished with them.
    func stop(_ bookID: UUID) async {
        _ = cancel(bookID)
        for job in line where job.bookID == bookID { await job.task?.value }
    }

    /// Notes that the book `bookID`, whose conversion is under way, plays a
    /// converted file from now on: should the rest of it fail, no Cancel may
    /// say that the book is unchanged (FU107).
    func noteChange(of bookID: UUID) {
        line.first { $0.hasBegun && $0.bookID == bookID }?.hasChangedBook = true
    }

    // MARK: - The Reader That Waits

    /// Has `ended` told once how the conversion of the book `bookID` ends,
    /// unless its reader stops waiting first (`stopWaiting(for:)`).
    func wait(for bookID: UUID, until ended: @escaping @MainActor (AudioConversionEnding) -> Void) {
        waiting = (bookID, ended)
    }

    /// The reader of the book `bookID` waits no more.
    func stopWaiting(for bookID: UUID) {
        if waiting?.bookID == bookID { waiting = nil }
    }

    /// Tells the reader that waits for the book `bookID` that its wait ended
    /// as `ending`.
    /// - Returns: Whether one waited, and so tells the listener.
    @discardableResult
    func tellWaiting(for bookID: UUID, _ ending: AudioConversionEnding) -> Bool {
        guard let reader = waiting, reader.bookID == bookID else { return false }
        waiting = nil
        reader.ended(ending)
        return true
    }

    /// Looks at the clock, and ends the wait when TextMouth could not run for
    /// long since the last look, as on a Mac asleep or an iPhone that showed
    /// another app.
    /// - Returns: The book whose reader waited until now, if one did.
    func endWaitIfItStoodStill() -> UUID? {
        let look = now()
        defer { lastLook = look }
        guard lastLook.duration(to: look) > Self.longestStandstill, let bookID = waiting?.bookID else { return nil }
        tellWaiting(for: bookID, .stoodStill)
        return bookID
    }

    // MARK: - The Book under Way

    /// Begins the conversion of `tracks` tracks of the book `bookID`, titled
    /// `title`, with none done.
    func begin(bookID: UUID, title: String, tracks: Int) {
        endHold?()
        endHold = beginHold("Converting a book's audio") // l10n: no (a background task's name, in the system's diagnostics only)
        underWay = (bookID, title)
        lastLook = now()
        total = tracks
        current = 0
        percent = 0
        message = Self.message(done: 0, of: tracks, title: title)
        isConverting = true
        isAskedUnderWay = isAskedFor(bookID)
        if isAskedUnderWay { onAskedStep(.began(bookID: bookID)) }
    }

    /// Notes that `done` of the book's tracks are converted. A count older
    /// than the one shown, arriving late, changes nothing.
    func reach(_ done: Int) {
        guard let underWay, done > current else { return }
        current = min(done, total)
        message = Self.message(done: current, of: total, title: underWay.title)
        if isAskedUnderWay { onAskedStep(.moved) }
    }

    /// Notes that `written` bytes of about `expected` are converted. The
    /// percent never goes back, and stays below 100 until the book is done,
    /// since what is expected is an estimate.
    func reach(bytes written: Int64, of expected: Int64) {
        guard underWay != nil, expected > 0 else { return }
        let reached = Int(min(99, Double(max(0, written)) / Double(expected) * 100))
        guard reached > percent else { return }
        percent = reached
        if isAskedUnderWay { onAskedStep(.moved) }
    }

    /// Ends the conversion of the book `bookID`, whatever came of it:
    /// `isConverted` says whether the book can be played now.
    func end(bookID: UUID, isConverted: Bool = false) {
        guard underWay?.id == bookID else { return }
        underWay = nil
        endHold?()
        endHold = nil
        if isAskedUnderWay { onAskedStep(.ended(isConverted: isConverted)) }
        isAskedUnderWay = false
        isConverting = false
        current = 0
        total = 0
        percent = 0
        message = ""
    }

    /// What the iPhone's card says of the book under way: "Converting audio:
    /// 12 of 176 tracks of “Harbor Dramas”; 42 percent converted".
    var spokenProgress: String {
        SentenceWording.semicolonJoined([message, Self.percentConverted(percent)])
    }

    /// The overlay's line: "Converting audio: 12 of 176 tracks of “Harbor
    /// Dramas”".
    nonisolated static func message(done: Int, of total: Int, title: String) -> String {
        // Translators: Line of the overlay or card shown while a book's audio is converted to a format TextMouth plays. %1$@ is how many of how many tracks are done, such as "12 of 176 tracks", and %2$@ the book's title.
        InterfaceText.line("oggConversionProgress.message", "Converting audio: \(ImportProgressWording.tracks(done: done, of: total)) of “\(title)”")
    }
}
