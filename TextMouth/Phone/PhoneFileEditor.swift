import Combine
import Foundation

// MARK: - What the Editor Is Given (FR84)

/// What a save of the editor's text came to.
enum PhoneFileEditorSaveOutcome: Equatable, Sendable {
    /// The text was taken. `announcement` is what VoiceOver hears once the
    /// editor has closed; nil for nothing.
    case saved(announcement: String?)
    /// The text was not taken, with why, a sentence. The editor stays open
    /// with its text as the person left it.
    case refused(String)
}

/// Why the editor did not open, in the words VoiceOver hears.
struct PhoneFileEditorRefusal: Error, Equatable, Sendable {
    /// The sentence to say.
    let message: String

    /// A refusal that says `message`.
    init(_ message: String) {
        self.message = message
    }
}

/// One text open in the iPhone's editor (FR84): a book's text, a book's
/// manifest.json, or the person's own interface lines. The Mac hands each
/// of these to another app and reads the saved file back; no iPhone app
/// edits another app's file and hands it back, so the iPhone edits them in
/// a screen of its own, and each kind says here how its text is saved.
struct PhoneFileEditorDocument {
    /// What is edited.
    enum Kind: Equatable, Sendable {
        /// The text of the book with this ID (Edit Text…).
        case bookText(UUID)
        /// The manifest of the audiobook of tracks with this ID (Edit Manifest…).
        case manifest(UUID)
        /// The person's own interface lines (Edit Interface Text…).
        case interfaceText
    }

    /// What is edited.
    let kind: Kind
    /// The screen's title, which names what is edited.
    let title: String
    /// The text as the editor opens.
    let text: String
    /// What the screen says above the text as it opens, if anything: the
    /// explanation the Mac gives in an alert the first time.
    var notice: String?
    /// Saves the text given, and says what came of it.
    let save: @MainActor (String) async -> PhoneFileEditorSaveOutcome
    /// Called once as the editor closes, saved or not: ends what `save`
    /// needed, and puts back whatever a refused save left behind.
    let close: @MainActor () async -> Void
}

// MARK: - How Large a Text the Editor Takes

/// The largest text the iPhone's editor opens, and which text system shows
/// it (FR84).
///
/// **Both figures are provisional guesses of the fr84 agent, not
/// measurements.** `PhoneFileEditorMemoryTests`, in the iPhone's unit
/// tests, measures on GitHub's simulator how much memory a text view of
/// each text system holds for a text of `largestTextBytes`, and how long it
/// takes to show it, and logs one `PHONE_EDITOR_PEAK` line for each. Whoever
/// reads the first run's lines sets both figures from them, and removes
/// this paragraph.
///
/// The limit must stay above 2.2 MB: Edit Interface Text… fills the
/// person's file with every line of one language, which measured 1.8 to
/// 2.2 MB (`InterfaceTextOverridesFile.largestSize`).
enum PhoneFileEditorLimits {
    /// The largest text opened, in bytes of UTF-8: 8 MB.
    static let largestTextBytes = 8 << 20

    /// Whether the text view lays its text out with TextKit 2, the system's
    /// default, or with TextKit 1 and its layout that skips what is off
    /// screen.
    static let usesTextKit2 = true

    /// The most memory the text view may hold for a text of
    /// `largestTextBytes`, which the memory test fails past: 256 MB, under
    /// the 300 MB a look-ahead render wants left (`PhoneMemoryPolicy`).
    static let memoryBudgetBytes: UInt64 = 256 << 20

    /// Why a file's bytes are not a text the editor shows.
    enum TextFailure: Error, Equatable, Sendable {
        /// The file is larger than the editor takes, with the sentence that
        /// gives both sizes (`PhoneFileEditorWording.tooLarge`), said after
        /// the caller's own sentence naming what could not be opened.
        case tooLarge(String)
        /// The bytes are not UTF-8 text; each caller has its own words.
        case notText
    }

    /// The text of `data`, a file's bytes, for the editor to show, or why
    /// the editor can't show it: it is larger than `limit`, or it is not
    /// UTF-8 text.
    static func text(from data: Data, limit: Int = largestTextBytes) -> Result<String, TextFailure> {
        guard data.count <= limit else {
            return .failure(.tooLarge(PhoneFileEditorWording.tooLarge(bytes: data.count, limit: limit)))
        }
        guard let text = String(data: withoutByteOrderMark(data), encoding: .utf8) else {
            return .failure(.notText)
        }
        return .success(text)
    }

    /// `data` without a UTF-8 byte order mark at its start, which is no part
    /// of the text a person edits.
    private static func withoutByteOrderMark(_ data: Data) -> Data {
        data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
    }
}

// MARK: - The Editor's Screen

/// The model of the iPhone's editor screen (FR84): the title, the text as
/// it opened, Save, and Cancel, which asks before it throws changes away.
///
/// The text view holds the text being edited and gives it to `save(_:)` and
/// `cancel(text:)`; the model never mirrors each keystroke of a text that
/// can be megabytes long. A plain type, so the Mac's test host tests it.
@MainActor
final class PhoneFileEditorModel: ObservableObject, Identifiable {
    /// What is edited.
    let document: PhoneFileEditorDocument

    /// What the screen says above the text: the explanation it opened with,
    /// then why the last save was refused. Static text, so VoiceOver and a
    /// braille display read it where it is, as often as wanted.
    @Published private(set) var notice: String?
    /// Whether a save is under way: Save and Cancel wait for it.
    @Published private(set) var isSaving = false
    /// Whether Cancel's question about the changes is up.
    @Published var isAskingToDiscard = false

    /// Whether the editor has closed: nothing is saved after that.
    private(set) var isClosed = false
    /// Whether a save has been handed to the document, so that the same
    /// text as the editor opened with is still a text to save.
    private var hasSaved = false
    /// Says a refusal's words, once.
    private let announce: @MainActor (String) -> Void
    /// Told that the editor has closed, with what to say after it.
    private let finished: @MainActor (PhoneFileEditorModel, String?) -> Void

    /// A model of an editor on `document`, which says a refused save's
    /// words through `announce` and tells `finished` as it closes, with the
    /// words to say once the screen has gone, if any.
    init(
        document: PhoneFileEditorDocument,
        announce: @escaping @MainActor (String) -> Void,
        finished: @escaping @MainActor (PhoneFileEditorModel, String?) -> Void
    ) {
        self.document = document
        self.announce = announce
        self.finished = finished
        notice = document.notice
    }

    /// Whether `text`, the text view's, holds changes that closing would
    /// lose: it differs from the text the editor opened with.
    func hasChanges(in text: String) -> Bool {
        text != document.text
    }

    /// Save: hands `text` to the document. A text taken closes the editor;
    /// one refused leaves it open with the text as it is, shows why above
    /// the text, and says it once. A text the same as the editor opened
    /// with, before any save, has nothing to save, and closes the editor.
    func save(_ text: String) async {
        guard !isClosed, !isSaving else { return }
        guard hasSaved || hasChanges(in: text) else {
            await close(saying: nil)
            return
        }
        isSaving = true
        hasSaved = true
        let outcome = await document.save(text)
        isSaving = false
        switch outcome {
        case .saved(let announcement):
            await close(saying: announcement)
        case .refused(let why):
            notice = why
            announce(why)
        }
    }

    /// Cancel: closes the editor at once when `text` holds no changes, and
    /// asks first when it does.
    func cancel(text: String) async {
        guard !isClosed, !isSaving else { return }
        if hasChanges(in: text) {
            isAskingToDiscard = true
        } else {
            await close(saying: nil)
        }
    }

    /// The answer Discard to Cancel's question: closes the editor without
    /// saving.
    func discard() async {
        guard !isClosed, !isSaving else { return }
        isAskingToDiscard = false
        await close(saying: nil)
    }

    /// Closes the editor, once: the document ends what it began, and
    /// `finished` hears what to say.
    private func close(saying announcement: String?) async {
        guard !isClosed else { return }
        isClosed = true
        await document.close()
        finished(self, announcement)
    }
}

// MARK: - The One Editor of the App

/// Where the iPhone's editor was asked for, which is where VoiceOver's
/// focus goes back to as it closes.
enum PhoneFileEditorOrigin: Equatable, Sendable {
    /// The reader's Book Actions menu.
    case reader
    /// A book's row in the Library.
    case library
    /// Settings.
    case settings
}

/// An editor that has closed: what it edited, and where it was asked for.
struct PhoneFileEditorClosing: Equatable, Sendable {
    let kind: PhoneFileEditorDocument.Kind
    let origin: PhoneFileEditorOrigin

    /// The book whose Library row asked for the editor, which takes
    /// VoiceOver's focus back; nil for an editor asked for anywhere else.
    var libraryRowBookID: UUID? {
        guard origin == .library else { return nil }
        switch kind {
        case .bookText(let bookID), .manifest(let bookID): return bookID
        case .interfaceText: return nil
        }
    }
}

/// The iPhone's one editor (FR84), shared by Edit Text…, Edit Manifest…,
/// and Edit Interface Text…: the root shows the screen this publishes over
/// every other screen, as it shows the audio editor's (`PhoneAudioEditorHub`),
/// and a menu only hands its book to `perform(_:on:in:from:)`.
@MainActor
final class PhoneFileEditorHub: ObservableObject {
    /// The app's editor.
    static let shared = PhoneFileEditorHub()

    /// The editor on screen, or nil.
    @Published private(set) var screen: PhoneFileEditorModel?
    /// Each editor that closes, for the screen under it to take VoiceOver's
    /// focus back: sheets and covers don't return it by themselves.
    let closed = PassthroughSubject<PhoneFileEditorClosing, Never>()

    /// Pauses the book that plays, and leaves it paused: nobody types while
    /// a book speaks, and an edit taken would start its speech again. Set
    /// by the app at launch.
    var pausePlayingBook: @MainActor () -> Void = {}
    /// Says a sentence now.
    var announce: @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    /// Says a sentence once the editor's screen has gone.
    var announceAfterClosing: @MainActor (String) -> Void = { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) }

    /// Whether an editor is being opened, so a second request waits its turn
    /// by doing nothing.
    private var isOpening = false

    /// An editor with nothing open. The app uses `shared`; tests make their
    /// own.
    init() {}

    /// Opens the editor on what `load` gives, asked for from `origin`, or
    /// says why it can't. Nothing opens while an editor is open or opening.
    /// - Returns: Whether the editor opened.
    @discardableResult
    func open(
        from origin: PhoneFileEditorOrigin,
        _ load: @MainActor () async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal>
    ) async -> Bool {
        guard screen == nil, !isOpening else { return false }
        isOpening = true
        defer { isOpening = false }
        switch await load() {
        case .failure(let refusal):
            announce(refusal.message)
            return false
        case .success(let document):
            pausePlayingBook()
            screen = PhoneFileEditorModel(document: document, announce: announce) { [weak self] model, announcement in
                self?.finished(model, origin: origin, saying: announcement)
            }
            return true
        }
    }

    /// Does `command` for `book` of `library`, asked for from `origin`:
    /// opens its text or its manifest in the editor.
    func perform(_ command: PhoneBookEditCommand, on book: Book, in library: LibraryViewModel, from origin: PhoneFileEditorOrigin) async {
        switch command {
        case .editText:
            await open(from: origin) { await PhoneBookTextEditing.shared.open(book, in: library) }
        case .editManifest:
            await open(from: origin) { await PhoneBookManifestEditing.shared.open(book, in: library) }
        }
    }

    /// Edit Interface Text…: opens the person's own interface lines.
    func editInterfaceText() async {
        await open(from: .settings) { await PhoneInterfaceTextEditing.open() }
    }

    /// The editor `model` has closed: its screen goes, the screen under it
    /// hears of it, and `announcement` is said once the screen has gone.
    private func finished(_ model: PhoneFileEditorModel, origin: PhoneFileEditorOrigin, saying announcement: String?) {
        guard screen === model else { return }
        screen = nil
        closed.send(PhoneFileEditorClosing(kind: model.document.kind, origin: origin))
        if let announcement {
            announceAfterClosing(announcement)
        }
    }
}

// MARK: - The Checks of a Save

/// What the checks of the books open in the editor found, kept so that a
/// save can wait for the check of what it wrote and read what that check
/// came to (FR84).
///
/// Edit Text's and Edit Manifest's sessions check a book on a serial queue
/// and report what each check found from that queue
/// (`BookTextEditSessions`, `BookManifestEditSessions`). The editor hops
/// each report to the main queue, where it acts on it and records it here.
/// `check(_:on:schedule:)` queues a check and then a marker behind it, on
/// the same serial queue and then the main queue, both first in, first out:
/// when the marker arrives, the check's report has been acted on.
@MainActor
final class PhoneEditCheckResults<Found: Sendable> {
    /// What the checks since the last wait began found, by book.
    private var latest: [UUID: Found] = [:]

    /// Records what a check of the book `bookID` found. A check that found
    /// nothing changed (`isUnchanged`) never replaces what an earlier one
    /// found: a reader's check may take the save first, and the save's own
    /// check then finds nothing left to take.
    func record(_ found: Found, for bookID: UUID, isUnchanged: Bool) {
        if isUnchanged, latest[bookID] != nil { return }
        latest[bookID] = found
    }

    /// Forgets what was found for the book `bookID`, as its editor closes.
    func forget(_ bookID: UUID) {
        latest[bookID] = nil
    }

    /// Queues a check of the book `bookID` with `schedule`, which must queue
    /// it on `queue`, waits until its report has been acted on, and returns
    /// what was found; nil when no check reported, as for a book no session
    /// edits.
    func check(_ bookID: UUID, on queue: DispatchQueue, schedule: () -> Void) async -> Found? {
        latest[bookID] = nil
        schedule()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }
        return latest[bookID]
    }
}
