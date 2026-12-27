import SwiftUI
import TextMouthBase

/// The text extraction batch's progress (TODO PERF12): whether a batch
/// runs, how many of its books are done, and the line its overlay shows.
///
/// These used to be four published properties of the library model, so
/// each finished book published the whole model, which re-rendered every
/// Library window's list. They are an object of their own now, which only
/// the views that show them observe: the overlay over each of the Mac's
/// Library windows (`ProgressObserver`), the iPhone's Library row
/// (`PhoneTextExtractionProgress`), and Redo Text Extraction's rows in
/// Settings, the Mac's (`StorageExtractionRows`) and the iPhone's
/// (`PhoneLibraryMaintenance`).
@MainActor
final class TextExtractionProgress: ObservableObject {
    /// The books done of the total, as the overlay's count says it: "3 of
    /// 60 books extracted", and for one book "0 of 1 book extracted" (REV13;
    /// it said "0 of 1 books extracted").
    nonisolated static func count(done: Int, of total: Int) -> String {
        // Translators: The total of the count in the overlay titled Extracting Text: how many books' text is being read. %lld is the number of books. Follows "3 of".
        CountWording.part(done, of: InterfaceText.line("textExtractionProgress.count", "\(number: total) books extracted"))
    }

    /// Whether a batch runs. A second batch is refused while one does.
    @Published private(set) var isExtracting = false
    /// How many of the batch's books are done.
    @Published private(set) var current = 0
    /// How many books the batch has.
    @Published private(set) var total = 0
    /// What the overlay says, as in "Updating text cache: 3 of 60...";
    /// empty while no batch runs.
    @Published private(set) var message = ""

    /// What the last Redo Text Extraction did. It is kept here and not in
    /// Settings, which the listener can leave while the books are read, and
    /// which iOS can discard with its scene.
    @Published private(set) var lastRedo: StorageStatus?

    /// What Redo Text Extraction's rows are asking about: scans that came back
    /// with less text on some pages (B225); nil while they ask nothing.
    @Published private(set) var poorerPages: PoorerPagesQuestion?

    /// Whether they ask, for their alert, which clears it as it closes.
    var asksAboutPoorerPages: Bool {
        get { poorerPages != nil }
        set { if !newValue { poorerPages = nil } }
    }

    /// Whether the listener is at those rows, as they say themselves. A
    /// question elsewhere would bring Settings back over a book being read,
    /// or stand unheard in a window behind it.
    var rowsAreShown: @MainActor () -> Bool = { false }

    /// Whether the rows are still to ask about the scans that wait: once each
    /// time they come on screen, and after a redo that ended without the listener there.
    private var isToAsk = false

    /// Whether what the last redo did is still to be said, once the question
    /// that came with it is answered.
    private var redoIsUnsaid = false

    /// Begins work the system must let finish should the app leave the
    /// screen, and returns what ends it (`PhoneLifeCycle.beginHold`): iOS
    /// then lets a redo go on for a moment once the iPhone is locked. With
    /// nothing installed, as on the Mac, it holds nothing.
    var beginHold: @MainActor (_ name: String) -> (@MainActor () -> Void) = { _ in {} }

    /// Reads the text of every book of `library` again, as Storage settings'
    /// Redo Text Extraction does, and gives what it did to `announce` once
    /// the library's pending saves are done too. Nothing is done while
    /// another extraction runs.
    ///
    /// Scans that came back with less text are asked about at once where the
    /// listener is at the rows, and the alert is then read in place of `announce`;
    /// otherwise the listener hears that each is asked about as it opens.
    /// - Parameter access: How the books' files are reached (FR02).
    func redo(
        in library: LibraryViewModel,
        access: MaintenanceFileAccess = .live,
        announce: (String) -> Void
    ) async {
        guard !isExtracting else { return }
        let endHold = beginHold("Redo Text Extraction") // l10n: no (a background task's name, in the system's diagnostics only)
        defer { endHold() }
        lastRedo = nil
        redoIsUnsaid = false
        guard let outcome = await library.redoAllTextExtractionReturningOutcome(access: access) else { return }
        let done = StorageStatus.finished(library.outcomeConfirmingSaves(outcome))
        let question = await library.poorerPagesQuestion(access: access)
        guard let question else {
            lastRedo = done
            announce(done.message)
            return
        }
        isToAsk = !rowsAreShown()
        if !isToAsk {
            lastRedo = done
            redoIsUnsaid = true
            poorerPages = question
        } else {
            let later = ScanReadingWording.asksLater(question.scans.count)
            let status = StorageStatus(message: SentenceWording.joined([done.message, later]), isFailure: done.isFailure)
            lastRedo = status
            announce(status.message)
        }
    }

    /// Asks about the scans of `library` that still wait for an answer, once
    /// the listener is at the rows: TextMouth was quit, or Settings left, before it.
    /// - Parameter rowsAppeared: Whether the rows have just come on screen, and not only the listener back to them.
    func askAboutPoorerPages(in library: LibraryViewModel, rowsAppeared: Bool) async {
        if rowsAppeared { isToAsk = true }
        /// Whether to ask now.
        func isTime() -> Bool { isToAsk && !isExtracting && poorerPages == nil && rowsAreShown() }
        guard isTime() else { return }
        let question = await library.poorerPagesQuestion()
        guard isTime() else { return }
        isToAsk = false
        poorerPages = question
    }

    /// Does what the listener chose for the scans of `question`, a text of
    /// their new reading or nil for none, and gives what came of it to
    /// `announce`, after what the redo did when that wasn't said yet.
    func answer(
        _ question: PoorerPagesQuestion, with text: HeldTextReading.Text?, in library: LibraryViewModel, announce: (String) -> Void
    ) async {
        let redo = redoIsUnsaid ? lastRedo : nil
        redoIsUnsaid = false
        let outcome = library.outcomeConfirmingSaves(await library.settle(question, with: text))
        let sentences = [redo?.message, outcome.message].compactMap { $0 }
        guard !sentences.isEmpty else { return }
        let status = StorageStatus(
            message: SentenceWording.joined(sentences), isFailure: redo?.isFailure == true || !outcome.succeeded
        )
        lastRedo = status
        announce(status.message)
    }

    /// What the running batch does, as its message names it.
    private var activity = ""

    /// Starts a batch of `total` books that does `activity`, such as
    /// "Updating text cache", with none of them done.
    func begin(_ activity: String, total: Int) {
        self.activity = activity
        self.total = total
        current = 0
        message = Self.message(activity, done: 0, of: total)
        isExtracting = true
    }

    /// Counts one more of the batch's books as done.
    func advance() {
        current += 1
        message = Self.message(activity, done: current, of: total)
    }

    /// Ends the batch. Its counts stay, as before, until the next begins.
    func end() {
        isExtracting = false
        message = ""
        let waited = waiters
        waiters = []
        waited.forEach { $0.resume() }
    }

    /// Those waiting for the batch to end (`ended()`).
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Returns once no batch runs, at once when none does.
    func ended() async {
        while isExtracting {
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    /// The overlay's line for a batch that has done `done` of `total`
    /// books.
    nonisolated static func message(_ activity: String, done: Int, of total: Int) -> String {
        // Translators: Line of the overlay titled Extracting Text. %1$@ is what TextMouth does, such as "Updating text cache", %2$lld how many books are done, and %3$lld how many there are. Ends with an ellipsis written as three full stops.
        InterfaceText.line("textExtractionProgress.message", "\(activity): \(number: done) of \(number: total)...")
    }
}
