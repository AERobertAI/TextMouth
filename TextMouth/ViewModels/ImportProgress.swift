import SwiftUI
import TextMouthBase
import TextMouthParsers

/// What the import overlay shows at one moment (FR10): the bar's books done
/// of the total, which is 0 of 0 while the bar only spins, the line beneath
/// it, which says what the import is doing, and the lines under that: how
/// long the book under way has taken, once that is long enough to say, the
/// time a ZIP batch has left, or that the imports are cancelling, and how
/// many imports wait behind the one shown.
struct ImportProgressState: Equatable {
    /// A book being imported, the step it is at, and when it began.
    struct BookUnderWay: Equatable {
        /// Its name: its file, or a DAISY book's folder, as the archive or
        /// the Finder names it.
        let name: String
        /// Its number in a ZIP batch, from 1; nil for an import of one book.
        let number: Int?
        /// The step it is at.
        var step: ImportStep
        /// A package, index file or compressed file may lead to a
        /// different reader from the one suggested by the name.
        var format: BookFormat?
        /// When it began, which the time on it counts from.
        let startedAt: Date
        /// Whether it is done: its line stays until the next book begins,
        /// but the time on it is no longer said.
        var isDone = false
        /// How far the extraction of an archive holding one audiobook has
        /// got, which its line says while that is its step (FR10).
        var extraction: ArchiveExtractionProgress?

        /// The extraction its line says: only while it is extracted.
        var extractionShown: ArchiveExtractionProgress? {
            step == .extractingArchive ? extraction : nil
        }

        /// Whether Cancel stops this book, so it is not imported, rather
        /// than after it (B60): at the steps whose work checks for Cancel as
        /// it runs, which are the archive's extraction, the conversions of
        /// audio, and a book read page by page; and from the first step
        /// through the reading of its text, for a book whose reader checks
        /// at that reading or before it. Every other step
        /// finishes, and so does naming a talking book's chapters, which
        /// Cancel stops alone, the book being imported with the names it has.
        var cancelStopsIt: Bool {
            switch step {
            case .extractingArchive, .convertingAudio, .convertingImportedAudio, .readingPages:
                return true
            case .checkingFormat, .readingSource, .preparingPackage, .copying, .readingText:
                // An audio file's extension still tells whether the
                // import converts its sound before keeping it.
                if let format, format != .audio { return format.stopsAtCancelWhileReadingText }
                return BookFormat.readingStopsAtCancel(fileNamed: name)
            default:
                return false
            }
        }
    }

    /// The books done, which the bar and its count show.
    var current = 0
    /// The books the bar counts toward; 0 while the bar only spins.
    var total = 0
    /// What the import is doing while no book is under way: a sentence
    /// alone, as an import starts or waits, or how far an archive's
    /// extraction has got.
    private(set) var notice = ""

    /// An archive being extracted, which its line counts: kept as what it is made from, not as a sentence, so the line is
    /// worded in the interface language in use when it is read (FR39).
    struct Extracting: Equatable {
        let archive: String
        let progress: ArchiveExtractionProgress
    }

    /// The archive extracted while the bar only spins; nil otherwise.
    private(set) var extracting: Extracting?
    /// The book under way, while one is.
    private(set) var book: BookUnderWay?
    /// What the batch's books timed so far took, those imported or failed,
    /// each by its size where that tells its time, which the time left is
    /// estimated from (`TimeLeftEstimate`).
    private(set) var timing = WorkTiming()
    /// The sizes the batch's books are timed by, in the batch's order, as
    /// `ZipImportProgress.foundBooks` tells them: a text book's bytes, or
    /// nil for a book whose size says little of its time
    /// (`FileImportService.timedSize(of:)`); empty until told.
    private(set) var bookSizes: [Int64?] = []
    /// The seconds the batch has left, estimated as its last book finished;
    /// nil while no estimate applies (`TimeLeftEstimate`).
    private(set) var secondsLeft: TimeInterval?
    /// Whether Cancel was pressed while this import runs (TODO I05).
    private(set) var isCancelling = false
    /// The imports queued behind the one shown, waiting their turn on the
    /// import queue, which the overlay counts (FR10). They outlast the
    /// import shown, so a new import's state keeps them
    /// (`ImportProgress.begin(_:subject:at:)`).
    var waitingImports = 0

    /// The state that shows `message` alone, under a bar that only spins:
    /// an import starting or waiting.
    init(message: String = "") {
        notice = message
    }

    /// The state of an import of one book, named `name`, begun at `date` at
    /// `step`: a file or an archive holding one book, which begins by
    /// reading the file, a TextMouth package, which begins by checking it,
    /// or text typed in New from Text, which begins by creating its package.
    init(book name: String, at date: Date, step: ImportStep = .readingSource) {
        book = BookUnderWay(name: name, number: nil, step: step, startedAt: date)
    }

    /// The line under the bar: the book under way and the step it is at,
    /// with how far an archive holding one audiobook has been extracted
    /// while it is, or, with none, the notice.
    var message: String {
        guard let book else {
            if let extracting { return ImportProgressWording.extracting(archive: extracting.archive, progress: extracting.progress) }
            return notice
        }
        guard let number = book.number else {
            return ImportProgressWording.book(book.name, step: book.step, extraction: book.extractionShown)
        }
        return ImportProgressWording.book(book.name, number: number, of: total, step: book.step)
    }

    /// Takes a ZIP batch's `progress`, reported at `date` (TODO I05, FR10).
    /// While the archive is extracted the bar only spins and the line counts
    /// the archive's items and bytes, so the overlay moves before the first
    /// book; once
    /// books import, the bar counts the books done, and the line names the
    /// book under way and the step it is at, which it keeps until the next
    /// book begins. Each book is timed from its first report to its last,
    /// and as each finishes the time left is estimated again; the
    /// extraction is never timed.
    mutating func receive(_ progress: ZipImportProgress, at date: Date) {
        switch progress {
        case let .extracting(archive, extraction):
            current = 0
            total = 0
            book = nil
            notice = ""
            extracting = Extracting(archive: archive, progress: extraction)
        case let .foundBooks(sizes):
            bookSizes = sizes
        case let .importingBook(number, total, name, step):
            // A book's first report begins it; the later ones move its step.
            if book?.number == number {
                book?.step = step
            } else {
                book = BookUnderWay(name: name, number: number, step: step, startedAt: date)
            }
            // The books before this one are done.
            current = number - 1
            self.total = total
        case let .importing(done, total, skippedDuplicate):
            current = done
            self.total = total
            // The book done is the one under way, timed from its start by
            // its size, unless it was skipped as a duplicate: that takes
            // next to no time, and counting it would make an archive whose
            // first books are already in the library promise far too little.
            if let finished = book, finished.number == done, !finished.isDone {
                book?.isDone = true
                if !skippedDuplicate {
                    timing.add(seconds: date.timeIntervalSince(finished.startedAt), bytes: sizeOfBook(numbered: done) ?? 0)
                }
            }
            // The books left are all counted, duplicates among them or not,
            // so the estimate errs long rather than short.
            secondsLeft = TimeLeftEstimate.secondsLeft(after: timing, for: booksLeft(after: done, of: total))
        }
    }

    /// The size the batch's book numbered `number`, from 1, is timed by;
    /// nil when it has none or none was told.
    private func sizeOfBook(numbered number: Int) -> Int64? {
        let index = number - 1
        return bookSizes.indices.contains(index) ? bookSizes[index] : nil
    }

    /// The books of a batch of `total` still to come once `done` are, each
    /// by the size it is timed by; none once every book is done.
    private func booksLeft(after done: Int, of total: Int) -> [TimeLeftEstimate.Remaining] {
        // A range from the first book left to the last, never empty: the
        // guard leaves its lower bound no higher than its upper.
        guard total > 0, done < total else { return [] }
        return (max(done, 0) + 1...total).map { TimeLeftEstimate.Remaining(bytes: sizeOfBook(numbered: $0)) }
    }

    /// The import of one book began `step`.
    mutating func reach(_ step: ImportStep) {
        book?.step = step
    }

    /// Remember the reader only for the book that is under way.
    mutating func recognized(_ format: BookFormat) {
        book?.format = format
    }

    /// The archive holding the one book under way, an audiobook's tracks,
    /// has been extracted as far as `extraction` says (FR10).
    mutating func receive(extraction: ArchiveExtractionProgress) {
        book?.extraction = extraction
    }

    /// Notes that Cancel was pressed: the overlay says the import is
    /// cancelling, and no longer estimates the time left, since a batch
    /// stops after the book under way.
    mutating func cancel() {
        isCancelling = true
    }

    /// When Cancel stops the import now: at its next step before any book is
    /// under way, at once for a book that Cancel stops, and after the book
    /// otherwise. What the overlay and VoiceOver say once Cancel is pressed.
    var cancelEffect: ImportProgressWording.CancelEffect {
        guard let book else { return .atNextStep }
        // A package check may stop while hashing its entries or finish
        // checking a single file. An EPUB may still turn out to be braille.
        // Do not promise either outcome before it is known.
        if book.step == .checkingPackage { return .atNextStep }
        if book.format == nil, book.step == .readingSource,
           (book.name as NSString).pathExtension.lowercased() == "epub" { return .atNextStep }
        return book.cancelStopsIt ? .stopsNow : .afterThisBook
    }

    /// The lines the overlay shows at `now` under the line that says what
    /// the import is doing: how long the book under way has taken, once
    /// that is long enough to say and until it is done
    /// (`ImportProgressWording.timeOnBook(_:)`);
    /// then that the import is cancelling, once Cancel is pressed, or else
    /// the time left, once a book of a batch of several is done and while
    /// books are left, and how many imports wait behind this one. Once
    /// Cancel is pressed the waiting imports are not counted: they never
    /// start.
    func details(at now: Date) -> [String] {
        var details: [String] = []
        if let book, !book.isDone,
           let timeOnBook = ImportProgressWording.timeOnBook(now.timeIntervalSince(book.startedAt)) {
            details.append(timeOnBook)
        }
        if isCancelling {
            details.append(ImportProgressWording.cancelling(cancelEffect))
            return details
        }
        if let secondsLeft {
            details.append(ImportProgressWording.timeLeft(secondsLeft))
        }
        if waitingImports > 0 {
            details.append(ImportProgressWording.waiting(waitingImports))
        }
        return details
    }

    /// The lines the overlay shows at `now` under its title, in order: the
    /// books done of the total, while the bar counts them, the line that
    /// says what the import is doing, and the details under it.
    func lines(at now: Date) -> [String] {
        let count = total > 0 ? [ImportProgressWording.count(done: current, of: total)] : []
        return count + [message] + details(at: now)
    }

    /// What VoiceOver reads for the overlay at `now`: its title and every
    /// line it shows, as "Importing Books: 2 of 100 books processed. Book 3
    /// of 100: “Moby Dick.epub”, reading its text. 15 seconds on this book.
    /// About 4 minutes left."
    func spokenStatus(at now: Date) -> String {
        ImportProgressWording.spokenStatus(lines(at: now))
    }
}

/// What VoiceOver hears as an import ends, for its caller to tell once the
/// book is in the library (`LibraryViewModel.tellEnd(_:isToldOtherwise:)`).
struct ImportEndWords: Equatable {
    /// The sentence, such as "Finished importing “Dune.epub”."
    let sentence: String
    /// Whether it is said as the import ends, or else once no import is left.
    var isSaidAtOnce = false
    /// Whether it says no more than that one book came in. Several of these
    /// left to tell together are told as a count.
    var isOneBook = false
    /// Whether the library's alert or a question tells of the end too. The
    /// words are then for a listener in another window of the Mac's, such as
    /// a reader's, where neither is heard to come up.
    var isToldInLibrary = false
    /// Only this folder question can stand in for a short archive's words.
    var folderQuestion: ImportDecision.ID?
}

extension [ImportEndWords] {
    /// All of these as one announcement, so that no part of it cuts off
    /// another, or nil when there are none. Several single books become one
    /// count, in the first one's place: naming each would take long to hear.
    /// An archive's end keeps its own count, and a talking book's says how its
    /// chapters were named. The same sentence is never said twice, as after
    /// two quick presses of Cancel.
    var announcement: String? {
        var told = self
        let books = told.filter(\.isOneBook).count
        if books > 1, let first = told.firstIndex(where: \.isOneBook) {
            told[first] = ImportEndWords(sentence: ImportProgressWording.imported(books))
            told.removeAll(where: \.isOneBook)
        }
        // Keep first occurrences in order without rescanning every
        // earlier sentence for each distinct failure in a large batch.
        var seen = Set<String>()
        let sentences = told.compactMap { seen.insert($0.sentence).inserted ? $0.sentence : nil }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}

/// What imports have left to tell while an alert or a question of theirs is
/// in front of the listener, while TextMouth is not, while VoiceOver still
/// says what was told last, while a book plays or a recording runs on the
/// iPhone or, on the Mac, while short imports run, said as one announcement
/// after that
/// (`LibraryViewModel.bringWhatWaitsOnceClosed()`, B85).
struct ImportWordsToTell {
    /// What waits, in the order it arose.
    private var left: [ImportEndWords] = []

    /// A question or leaving the app interrupted a result. Keep the
    /// unsaid part and its remaining tries until the next arrival.
    var resume: AnnouncementResults.Work?

    /// Whether nothing is left to tell.
    var isEmpty: Bool { left.isEmpty && resume == nil }

    /// Adds the end of an import, such as "Finished importing “Dune.epub”.",
    /// or what else the listener needs to hear of one, such as where Replace
    /// Existing kept the old copy's text.
    mutating func add(_ words: ImportEndWords) {
        left.append(words)
    }

    /// Restore the original counts for a question Cancel withdrew (B116).
    /// One pass even for many archives. An end already heard in another
    /// window is no longer here, so it cannot be repeated.
    mutating func restoreEnds(for withdrawn: [ImportDecision]) {
        let ids = Set(withdrawn.map(\.id))
        for index in left.indices {
            if let id = left[index].folderQuestion, ids.contains(id) {
                left[index].isToldInLibrary = false
            }
        }
    }

    /// Takes everything left to tell. A listener who is in the library, as
    /// `inLibrary` says, has heard some of it from an alert or a question,
    /// and that is left out.
    mutating func take(inLibrary: Bool) -> [ImportEndWords] {
        defer { left = [] }
        return left.filter { !(inLibrary && $0.isToldInLibrary) }
    }
}

/// Imports, feed downloads and library moves report only the highest new
/// quarter, even if a large step crosses several or the total grows.
struct QuarterTracker {
    private var highest = 0

    /// Remember even a silent step. Completion has its own announcement.
    mutating func reach(_ done: Int, of total: Int) -> Int? {
        guard done > 0, total > 0 else { return nil }
        // Keep the whole product even near Int.max. Below completion the quotient fits in 0...3.
        let quarter = done >= total ? 4 : total.dividingFullWidth(done.multipliedFullWidth(by: 4)).quotient
        guard quarter > highest else { return nil }
        highest = quarter
        return quarter < 4 ? quarter : nil
    }
}

/// The progress of the imports under way, as the Library window's import
/// overlay shows it (`LibraryWindowView.importProgressOverlay(for:at:)`).
///
/// It is an object of its own, which only the overlay observes, as the text
/// extraction's progress is (`TextExtractionProgress`, TODO PERF12): a ZIP
/// batch reports every step of every book, and each report published by the
/// library model itself would redraw every Library window's list. The
/// library model owns one and changes it on the main thread; whether the
/// overlay shows at all is still the model's `isImporting`.
///
/// VoiceOver hears an import that runs long without having to find the
/// overlay (FR10): each quarter of a ZIP batch's books, once, and how the
/// import ended; and, at once, that Cancel was pressed, and then that the
/// import came in whole, when Cancel did not stop it, or else that it was
/// cancelled (`LibraryViewModel.tellImportCancelled()`). The end of an import
/// that ran shorter than `announcedAfter` is said at once only on the phone.
/// The Mac tells the short ones together once none is left, so a hundred
/// small files are one sentence (`LibraryViewModel.tellEnd`, B85).
@MainActor
final class ImportProgress: ObservableObject {
    /// How an import shown in the overlay ended, which its announcement says.
    enum Ending {
        /// A ZIP batch of books returned `result`.
        case batch(ZipImportResult)
        /// One book was imported: a file, or an archive holding one book.
        case book
        /// The import failed, and the library's alert says why.
        case failure
    }

    /// How long an import must have run before VoiceOver hears its quarters,
    /// and on the Mac its end as it ends: one that ends sooner ends before
    /// the user could wonder whether it is stuck.
    static let announcedAfter: TimeInterval = 10

    /// What the overlay shows now.
    @Published private(set) var state = ImportProgressState()
    /// The time now, which times the books and which the overlay's lines are
    /// read at: a date that moves only while TextMouth runs, or a test's own.
    let now: @MainActor () -> Date
    /// What `now` counts by; nil in a test with its own.
    private let clock: RunningClock?
    /// Whether the clock is held, as it is while imports run.
    private var holdsClock = false
    /// What the import shown is called in announcements: its archive's name,
    /// or its one book's; nil for an import that names neither.
    private var subject: String?
    /// When the import shown began running; nil while none is shown.
    private var startedAt: Date?
    private var quarters = QuarterTracker()

    /// Progress timed by `clock`, so a night the Mac slept through, or an
    /// evening iOS kept the app suspended, counts for no book. Counted, it
    /// made one book take hours, and the time left of its batch days.
    init(clock: RunningClock = .work) {
        self.clock = clock
        let start = Date().addingTimeInterval(-clock.now())
        now = { start.addingTimeInterval(clock.now()) }
    }

    /// Progress timed by a test's own `now`.
    init(now: @escaping @MainActor () -> Date) {
        clock = nil
        self.now = now
    }

    #if os(iOS)
    /// Whether a book plays now, which the phone's import sets: while one
    /// does, the quarters of a batch are not said over it (the spec's
    /// "Progress"), and a book another app sent doesn't open in its place.
    var isBookPlaying: @MainActor () -> Bool = { false }
    #endif

    /// How urgent what an import says unasked is: it waits for VoiceOver's
    /// own speech, and for what was said before it, and never cuts into
    /// either (the engineering review's F18). Keep B85's explicit low
    /// priority on the phone. Medium now also queues there.
    #if os(iOS)
    private static let unaskedPriority = NSAccessibilityPriorityLevel.low
    #else
    private static let unaskedPriority = NSAccessibilityPriorityLevel.medium
    #endif

    /// Has VoiceOver say `words`, what an import tells of itself without
    /// being asked: a quarter of its books, how it ended, or what it kept.
    static func announceUnasked(_ words: String) {
        VoiceOverAnnouncer.announceProgress(words, priority: unaskedPriority)
    }

    /// Shows `message` alone, under a bar that only spins: an import
    /// starting, or waiting for a data-directory move (TODO S04).
    func show(_ message: String) {
        begin(ImportProgressState(message: message), subject: nil, at: now())
    }

    /// Shows the ZIP archive named `name` beginning to import, before it is
    /// known to hold one book or a batch of them (FR10).
    func showArchive(_ name: String) {
        begin(ImportProgressState(message: ImportProgressWording.startingArchive), subject: name, at: now())
    }

    /// Shows the folder named `name` being looked through for its books
    /// (FR79), before any of them is imported.
    func showFolder(_ name: String) {
        begin(ImportProgressState(message: ImportProgressWording.lookingThroughFolder), subject: name, at: now())
    }

    /// Shows the import of one book, named `name`, beginning now at `step`
    /// (FR10): a file, or an archive holding one book, at reading the file;
    /// a TextMouth package at checking it; New from Text's text at creating
    /// its package.
    func showBook(_ name: String, at step: ImportStep = .readingSource) {
        let date = now()
        begin(ImportProgressState(book: name, at: date, step: step), subject: name, at: date)
    }

    /// Shows `newState`, the start of an import known as `subject`, begun
    /// at `date`, with none of its quarters reached, and the imports still
    /// waiting behind it.
    private func begin(_ newState: ImportProgressState, subject: String?, at date: Date) {
        var started = newState
        started.waitingImports = state.waitingImports
        state = started
        self.subject = subject
        startedAt = date
        quarters = QuarterTracker()
    }

    /// Takes the import queue's count of the imports queued or running
    /// (`SerialImportQueue.onActivityChanged`): those behind the one shown
    /// are waiting, and the overlay counts them (FR10). Publishes only a
    /// change, since the overlay redraws for each. The clock is held while
    /// there are any, or it would count little of a book between two reports.
    func noteImportsQueued(_ count: Int) {
        if holdsClock != (count > 0) {
            holdsClock.toggle()
            if holdsClock { clock?.hold() } else { clock?.release() }
        }
        let waiting = max(0, count - 1)
        guard state.waitingImports != waiting else { return }
        state.waitingImports = waiting
    }

    /// Shows that the import of one book began `step`.
    func reach(_ step: ImportStep) {
        state.reach(step)
    }

    /// The import queue has identified the reader, possibly from
    /// information inside an archive.
    func recognized(_ format: BookFormat) {
        if state.book?.format != format { state.recognized(format) }
    }

    /// Takes a ZIP batch's `progress`, timed as it arrives: how far its
    /// extraction has got, the book under way and its step, and the books
    /// done, with the time left (TODO I05, FR10). A book done that takes
    /// the batch past a quarter of its books is announced.
    func receive(_ progress: ZipImportProgress) {
        let date = now()
        state.receive(progress, at: date)
        if case let .importing(done, total, _) = progress {
            announceQuarter(reachedBy: done, of: total, at: date)
        }
    }

    /// Announces the quarter of its `total` books a batch reached as its
    /// `done`th book finished, when it reached a new one: the highest, once,
    /// with the books processed and the time left. A quarter reached before
    /// the import has run long passes silently, as do those after Cancel;
    /// the last quarter is the batch's end, announced on its own.
    private func announceQuarter(reachedBy done: Int, of total: Int, at date: Date) {
        guard quarters.reach(done, of: total) != nil, !state.isCancelling, hasRunLong(at: date), let subject else { return }
        #if os(iOS)
        // On the phone a quarter is said only while no book plays.
        guard !isBookPlaying() else { return }
        #endif
        Self.announceUnasked(ImportProgressWording.quarter(of: subject, done: done, total: total, secondsLeft: state.secondsLeft))
    }

    /// Notes that Cancel was pressed while this import runs, which the
    /// overlay then says in place of the time left, and VoiceOver hears at
    /// once, in the overlay's own words, so the press is heard to count
    /// (TODO I05, FR10). A second press says nothing more.
    func cancel() {
        guard !state.isCancelling else { return }
        state.cancel()
        VoiceOverAnnouncer.announce(ImportProgressWording.cancelling(state.cancelEffect))
    }

    /// Ends the import shown, which ended as `ending`: the overlay shows
    /// nothing more. What VoiceOver hears of it
    /// (`endAnnouncement(for:chapterNaming:)`) is returned, not said, for the
    /// caller to tell once it is true. A book whose duplicate question is
    /// still to be answered has not finished importing, and may never (B69):
    /// its words wait for the answer. `chapterNaming`, for an import that
    /// named a talking book's chapters from its audio (FMT63), adds how that
    /// went to the same words, which are then said at once.
    /// - Returns: The words, or nil for an import that named neither an
    ///   archive nor a book.
    func endHoldingAnnouncement(_ ending: Ending, chapterNaming: ChapterNamingReport? = nil) -> ImportEndWords? {
        let end = endAnnouncement(for: ending, chapterNaming: chapterNaming)
        clear()
        return end
    }

    /// What VoiceOver hears as the import shown ends as `ending`, or nil
    /// when it named neither an archive nor a book. The library's alert says
    /// why an import failed, what failed in a ZIP batch or is missing from
    /// its book, where Cancel stopped it, and that it found no new book
    /// (`ImportProgressWording.nothingImported(from:result:)`). An
    /// announcement too would say it twice, so there the words are left to a
    /// listener who does not hear the alert (`ImportEndWords.isToldInLibrary`).
    private func endAnnouncement(for ending: Ending, chapterNaming: ChapterNamingReport?) -> ImportEndWords? {
        guard let subject else { return nil }
        let ranLong = hasRunLong(at: now())
        // Once Cancel is pressed, the listener waits to hear what came of
        // it. An import that came in whole all the same, since Cancel came
        // too late for it or stopped only the naming of its chapters, says
        // so at once: nothing else would (B85).
        let isAwaited = ranLong || state.isCancelling || chapterNaming != nil
        #if os(iOS)
        // On the phone one book's end is said as it comes, however soon:
        // focus stays where it was, and nothing else says the book is in.
        let saysOneBookAtOnce = true
        #else
        let saysOneBookAtOnce = isAwaited
        #endif
        switch ending {
        case .batch(let result):
            let finished = ImportProgressWording.finished(
                batch: subject,
                imported: result.books.count,
                skippedDuplicates: result.skippedDuplicates,
                failed: result.failedCount
            )
            // Avoid formatting the entire failure report a second time.
            let hasAlert = result.hasSummary || result.foundNoNewBook
            let isOneBook = result.books.count == 1 && !hasAlert
            return ImportEndWords(
                sentence: result.cancellation?.sentence ?? finished,
                isSaidAtOnce: isOneBook
                    ? saysOneBookAtOnce
                    : isAwaited && result.cancellation == nil && !result.foundNoNewBook,
                // A count of new books would lose the skipped count.
                isOneBook: isOneBook && result.skippedDuplicates == 0,
                // The question about a folder for its several books tells of
                // a short one.
                isToldInLibrary: hasAlert || !(isOneBook || isAwaited)
            )
        case .book:
            // The book's end, and how its chapters were named, as one line.
            let sentences = [ImportProgressWording.finished(book: subject), chapterNaming.map(ImportProgressWording.chapterNaming)]
            return ImportEndWords(
                sentence: SentenceWording.joined(sentences.compactMap { $0 }),
                isSaidAtOnce: saysOneBookAtOnce,
                isOneBook: chapterNaming == nil
            )
        case .failure:
            return ImportEndWords(
                sentence: ImportProgressWording.failed(subject),
                isSaidAtOnce: ranLong && !state.isCancelling,
                isToldInLibrary: true
            )
        }
    }

    /// What Speak Import Progress says now: what VoiceOver reads for the
    /// overlay, its every line, while an import shows or `isImporting`
    /// says one is queued or running; otherwise that none is under way.
    func spokenStatus(whileImporting isImporting: Bool) -> String {
        guard isImporting || state != ImportProgressState() else {
            return ImportProgressWording.noImportUnderWay
        }
        return state.spokenStatus(at: now())
    }

    /// Whether the import shown has run for `announcedAfter` by `date`.
    private func hasRunLong(at date: Date) -> Bool {
        guard let startedAt else { return false }
        return date.timeIntervalSince(startedAt) >= Self.announcedAfter
    }

    /// Shows nothing more of the import shown: it ended, or none is under
    /// way. The imports waiting behind it are still counted until the queue
    /// says how many are left (`noteImportsQueued(_:)`).
    func clear() {
        var cleared = ImportProgressState()
        cleared.waitingImports = state.waitingImports
        state = cleared
        subject = nil
        startedAt = nil
        quarters = QuarterTracker()
    }

    /// For an import of one book that runs on the import queue: shows, on
    /// the main queue, that the book named `name` begins at `firstStep`,
    /// and returns the observer that shows each step its import then begins
    /// on the book's package, before it tells `next`, the queue's test hook,
    /// when there is one (FR10).
    nonisolated func observeBook(
        _ name: String,
        startingAt firstStep: ImportStep = .readingSource,
        then next: ImportStepObserver? = nil
    ) -> ImportStepObserver {
        DispatchQueue.main.async { self.showBook(name, at: firstStep) }
        return { step, package in
            DispatchQueue.main.async { self.reach(step) }
            try next?(step, package)
        }
    }

    /// For an archive holding one audiobook, imported on the import queue:
    /// the extractor's progress callback, which shows on the main queue how
    /// far the archive has been extracted, its items and bytes, on the
    /// book's line (FR10). The extractor tells it at most about two hundred
    /// times an archive (`ArchiveExtractor`).
    nonisolated func observeExtraction() -> (ArchiveExtractionProgress) -> Void {
        { extraction in
            DispatchQueue.main.async { self.receive(extraction: extraction) }
        }
    }

    /// For an archive, or a folder of books, imported on the import queue: shows it as the one book it holds, whose steps
    /// the observer that `book` makes is told, or as a batch (FR10).
    nonisolated func observeCollection(book: @escaping () -> ImportStepObserver?) -> CollectionImportObservers {
        CollectionImportObservers(
            book: book,
            extraction: { self.observeExtraction() },
            batch: { report in DispatchQueue.main.async { self.receive(report) } }
        )
    }

    /// Shows how far the archive holding the one book under way has been
    /// extracted.
    func receive(extraction: ArchiveExtractionProgress) {
        state.receive(extraction: extraction)
    }
}
