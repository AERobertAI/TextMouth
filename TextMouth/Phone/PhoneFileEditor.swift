import Combine
import Foundation
import TextMouthBase

// MARK: - What the Editor Is Given (FR84)

/// What a save of the editor's text came to.
enum PhoneFileEditorSaveOutcome: Equatable, Sendable {
    /// The text was taken. `announcement` is what VoiceOver hears once the
    /// editor has closed. A notice, such as a count of ignored lines,
    /// must be heard even if the listener has left the original screen.
    case saved(announcement: String?, includesNotice: Bool = false)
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
/// manifest.json, the person's own interface lines, or their rules for
/// cleaning up transcripts (FR96). The Mac hands each of these to another
/// app and reads the saved file back; no iPhone app edits another app's file
/// and hands it back, so the iPhone edits them in a screen of its own, and
/// each kind says here how its text is saved.
struct PhoneFileEditorDocument {
    /// What is edited.
    enum Kind: Equatable, Sendable {
        /// The text of the book with this ID (Edit Text…).
        case bookText(UUID)
        /// The manifest of the audiobook of tracks with this ID (Edit Manifest…).
        case manifest(UUID)
        /// The person's own interface lines (Edit Interface Text…).
        case interfaceText
        /// Only this language of a large interface file.
        case interfaceLanguage(String)
        /// The person's copy of the transcript cleanup's rules (Edit Rules…).
        case cleanupRules
    }

    /// What we know even if the saved file cannot be opened. Keep the
    /// home with the key so a temporary book never finds a library draft.
    struct DraftSource {
        let kind: Kind
        var home: LibraryHome = .shared
        let title: String

        /// No editor session or saved text is needed to share a draft.
        /// Even a direct call to Save cannot write to the original.
        func recovery(reason: String? = nil) -> PhoneFileEditorDocument {
            let message = SentenceWording.joined([reason, PhoneFileEditorWording.recoverDraft].compactMap { $0 })
            return PhoneFileEditorDocument(kind: kind, home: home, title: title, text: "",
                                           recoveryNotice: message, save: { _ in .refused(message) }, close: {})
        }
    }

    /// What is edited.
    let kind: Kind
    var home: LibraryHome = .shared
    /// The screen's title, which names what is edited.
    let title: String
    /// The text as the editor opens.
    let text: String
    /// What the screen says above the text as it opens, if anything: the
    /// explanation the Mac gives in an alert the first time.
    var notice: String?
    /// Only a copy is available when the original cannot be opened.
    var recoveryNotice: String?
    /// Called as unsaved changes are about to be kept: a temporary book that
    /// has some is a changed one, which comes back after a stop (FR131).
    var keepsDraft: @MainActor () -> Void = {}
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
/// **Both figures come from a measurement.** `PhoneFileEditorMemoryTests`,
/// in the iPhone's unit tests, measures on GitHub's simulator the most
/// memory the app holds while a book's text is opened, edited, and saved
/// through the Mac's own check. Train 1213-0012 (`PHONE_EDITOR_PEAK`) read,
/// for texts of 2.1, 8.4, and 16.8 MB:
/// - TextKit 2, with the save: peaks of 48, 196, and 411 MB, which is 22.9,
///   23.3, and 24.5 times the text, the save holding the most (the text
///   several times over, as the check needs it). A save of 8.4 MB took 6
///   seconds, a save of 16.8 MB 12.
/// - TextKit 1, opened and edited only: 8.6, 34, and 68 MB, within 1 MB of
///   TextKit 2's open and edit figures (6.6/7.7, 26/34, 52/69 MB).
///   The save does not depend on the text system, so TextKit 1 has no
///   advantage that shows in the peak, and TextKit 2, the system's own,
///   stays.
///
/// Those figures left out what UIKit lays out when a long scroll ends
/// (Q68). The test now goes to the end of the text as a listener does, by
/// Command-Down's and by VoiceOver's insertion point, waits until the
/// scroll has ended, and holds the whole edit to the same budget (B75).
///
/// 8 MB stays the limit: at the worst factor measured (24.5) its peak is
/// 205 MB, 51 MB (20%) under `memoryBudgetBytes`, a margin that the 7%
/// spread of the factor across the three sizes does not use up. 10 MB
/// would not fit (257 MB), and so is not the limit; the run's one
/// measurement per size is all there is, so the margin is kept wide.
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

    /// The most memory an edit of a text of `largestTextBytes` may hold at
    /// its peak, from opening it to its save being taken, which the memory
    /// test fails past: 256 MB, under the 300 MB a look-ahead render wants
    /// left (`PhoneMemoryPolicy`).
    static let memoryBudgetBytes: UInt64 = 256 << 20

    /// How long after a change the editor keeps its text as a draft
    /// (`PhoneFileEditorDrafts`), in seconds, every change until then being
    /// kept by the same write. A choice of the review's, not a measurement:
    /// short enough that a crash loses a sentence, long enough that typing
    /// writes a text megabytes long a few times a minute at most. The write
    /// as TextMouth goes to the background, which is what iOS ending the app
    /// calls for, waits for nothing.
    static let draftDelaySeconds: Double = 10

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
///
/// **Unsaved changes are kept** (`PhoneFileEditorDrafts`), since iOS ends an
/// app in the background without asking: a little after each change
/// (`textChanged()`), and at once as TextMouth goes to the background
/// (`keepDraftNow()`). An editor opened where a draft was kept opens on the
/// draft's text (`openingText`) and says so above it, and its Save and
/// Cancel still measure changes against the latest saved text, so
/// Cancel asks before the draft is thrown away. The
/// draft goes as the editor closes, by Save or by Discard. Oversized
/// drafts stay on disk and offer a copy instead of a text view.
@MainActor
final class PhoneFileEditorModel: ObservableObject, Identifiable {
    /// What is edited.
    let document: PhoneFileEditorDocument
    /// The text the text view opens with: the draft kept from an editor
    /// that never closed, or else the text that is saved. Recovery has
    /// no text view and never places the oversized draft in this string.
    let openingText: String
    /// Keep the explanation available after retrying a failed share.
    private let recoveryNotice: String?
    /// Keep a later edit at the same path out of this screen's actions.
    private let recoveryFile: PhoneFileEditorDrafts.File?
    /// A book restored while its draft was on screen owns the draft again.
    var mayRecover: @MainActor () -> Bool = { true }
    /// True when this screen offers the draft as a file instead of editing.
    var isRecoveringDraft: Bool { recoveryNotice != nil }
    /// Gives the text view's text now, or nil before the view is made; set
    /// by the screen, and asked whenever a draft is kept.
    var currentText: @MainActor () -> String? = { nil }

    /// What the screen says above the text: the explanation it opened with,
    /// then why the last save was refused. Static text, so VoiceOver and a
    /// braille display read it where it is, as often as wanted.
    @Published private var message: String?
    /// A failed safety copy must not hide a changed-file warning or a
    /// refused save. Keep both readable until a retry succeeds.
    @Published private var draftFailure: String?
    var notice: String? {
        guard let draftFailure else { return message }
        return SentenceWording.joined([draftFailure, message].compactMap { $0 })
    }
    /// Save, or the copy made for sharing, blocks another action until it finishes.
    @Published private(set) var isSaving = false
    /// Whether Cancel's question about the changes is up.
    @Published var isAskingToDiscard = false

    /// Whether the editor has closed, or is about to: nothing is saved after
    /// that, and the text view takes no more keys while the document ends
    /// what it began (`PhoneEditableTextArea.ChangeListener`).
    private(set) var isClosed = false
    /// Only a plain confirmation may expire on leaving the screen.
    private(set) var saveIncludesNotice = false
    /// Whether a save has been handed to the document, so that the same
    /// text as the editor opened with is still a text to save.
    private var hasSaved = false
    /// Says a refusal's words, once.
    private let announce: @MainActor (String) -> Void
    /// Told that the editor has closed, with what to say after it.
    private let finished: @MainActor (PhoneFileEditorModel, String?) -> Void
    /// Where unsaved changes are kept; nil keeps none.
    private let drafts: PhoneFileEditorDrafts?
    /// Waits `draftDelaySeconds` between a change and its draft; a test
    /// passes a wait of its own.
    private let waitToKeepDraft: @MainActor () async -> Void
    /// Whether a change is waiting to be kept, so that a burst of typing
    /// asks for one write.
    private var isDraftWaiting = false
    /// An earlier timer's reply can arrive after a synchronous suspension.
    private var draftRevision = 0
    /// If typing continued during Save, compare against the text just
    /// taken, even when Undo gets all the way back to the opening text.
    private var savedText: String?
    /// Keep a restored draft's original baseline until a save is taken.
    /// Compute it on the first write only for a new edit. The empty
    /// string marks a restored draft whose original digest is missing.
    private lazy var openedDigest = PhoneFileEditorDrafts.digest(of: document.text)

    /// A model of an editor on `document`, which says a refused save's
    /// words through `announce` and tells `finished` as it closes, with the
    /// words to say once the screen has gone, if any.
    /// - Parameters:
    ///   - draft: The unsaved changes kept from an editor on the same text
    ///     that never closed, which this one opens on; nil for none.
    ///   - drafts: Where this editor keeps its own unsaved changes; nil
    ///     keeps none.
    ///   - waitToKeepDraft: The wait between a change and its draft.
    init(
        document: PhoneFileEditorDocument,
        draft: PhoneFileEditorDrafts.Restoration? = nil,
        drafts: PhoneFileEditorDrafts? = nil,
        waitToKeepDraft: @escaping @MainActor () async -> Void = {
            try? await Task.sleep(for: .seconds(PhoneFileEditorLimits.draftDelaySeconds))
        },
        announce: @escaping @MainActor (String) -> Void,
        finished: @escaping @MainActor (PhoneFileEditorModel, String?) -> Void
    ) {
        self.document = document
        self.drafts = drafts?.forHome(document.home)
        self.waitToKeepDraft = waitToKeepDraft
        self.announce = announce
        self.finished = finished
        if case .copyOnly(let file) = draft {
            recoveryFile = file
            recoveryNotice = document.recoveryNotice ?? (file.bytes > PhoneFileEditorLimits.largestTextBytes
                ? PhoneFileEditorWording.oversizedDraft(bytes: file.bytes) : PhoneFileEditorWording.recoverDraft)
            openingText = document.text
            message = recoveryNotice
            return
        }
        recoveryFile = nil
        recoveryNotice = nil
        let editable = draft?.editableDraft
        openingText = editable?.text ?? document.text
        message = Self.openingNotice(of: document, restoring: editable)
        // Opening a draft over newer saved text is no permission to replace
        // that text. Even an immediate suspension must preserve the warning.
        // An empty digest represents an unknown baseline until Save. Never
        // adopt a changed file just because the original digest was lost.
        if let editable { openedDigest = editable.openedDigest ?? "" }
    }

    /// What the screen says above the text as it opens: that the text is a
    /// draft's, when it is, with whether what was saved has changed since
    /// the draft was begun, and then the document's own explanation.
    private static func openingNotice(of document: PhoneFileEditorDocument, restoring draft: PhoneFileEditorDraft?) -> String? {
        var sentences: [String] = []
        if let draft {
            sentences.append(PhoneFileEditorWording.draftRestored)
            if draft.openedDigest == nil {
                sentences.append(PhoneFileEditorWording.draftUnknownBaseline)
            } else if draft.openedDigest != PhoneFileEditorDrafts.digest(of: document.text) {
                sentences.append(PhoneFileEditorWording.draftOverChangedText)
            }
        }
        if let explanation = document.notice {
            sentences.append(explanation)
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }

    // MARK: Keeping Unsaved Changes

    /// The text view's text changed: its text is kept as a draft after a
    /// short wait, with every change made meanwhile.
    func textChanged() {
        guard drafts != nil, !isClosed, !isDraftWaiting else { return }
        isDraftWaiting = true
        Task { [weak self] in
            await self?.waitToKeepDraft()
            guard let self else { return }
            self.isDraftWaiting = false
            self.keepDraft(waiting: false)
        }
    }

    /// TextMouth is going to the background, where iOS may end it: the
    /// text is kept as a draft before this returns.
    func keepDraftNow() {
        keepDraft(waiting: true)
    }

    /// Keeps the text view's text as this editor's draft, or removes the
    /// draft when the text is what is saved, so nothing unsaved is left to
    /// offer. Nothing once the editor has closed, which removed it, and
    /// nothing before the text view exists. With `waiting`, the write is
    /// done before this returns.
    private func keepDraft(waiting: Bool) {
        guard let drafts, !isClosed, !isRecoveringDraft, let text = currentText() else { return }
        guard isSaving || hasChanges(in: text) else {
            draftRevision += 1
            draftFailure = nil
            drafts.remove(document.kind, waiting: waiting)
            return
        }
        keep(text, in: drafts, waiting: waiting)
    }

    /// Queue writes in the order of the edits. Only the newest report
    /// belongs to the text now on screen.
    private func keep(_ text: String, in drafts: PhoneFileEditorDrafts, waiting: Bool) {
        draftRevision += 1
        let revision = draftRevision
        document.keepsDraft()
        if waiting {
            reportDraft(drafts.keepNow(text, openedDigest: openedDigest, for: document.kind), revision: revision)
        } else {
            drafts.keep(text, openedDigest: openedDigest, for: document.kind) { [weak self] failure in
                Task { @MainActor in self?.reportDraft(failure, revision: revision) }
            }
        }
    }

    /// A persistent failure is spoken once, even across repeated retries.
    private func reportDraft(_ failure: String?, revision: Int) {
        guard !isClosed, revision == draftRevision else { return }
        let warning = failure.map { SentenceWording.joined([TextInputWording.draftFailed, $0]) }
        guard warning != draftFailure else { return }
        draftFailure = warning
        if let warning { announce(warning) }
    }

    /// Compare the bytes that Save writes. Swift's String equality treats
    /// a composed letter and a letter plus its accent as interchangeable.
    /// They have different offsets and the listener may have edited just that.
    func hasChanges(in text: String) -> Bool {
        !text.utf8.elementsEqual((savedText ?? document.text).utf8)
    }

    /// Save: hands `text` to the document. A text taken closes the editor
    /// unless a newer edit is already on screen. A refusal leaves it
    /// open with the text as it is, shows why above
    /// the text, and says it once. A text the same as the editor opened
    /// with, before any save, has nothing to save, and closes the editor.
    func save(_ text: String) async {
        guard !isClosed, !isSaving, !isRecoveringDraft else { return }
        guard hasSaved || hasChanges(in: text) else {
            await close(saying: nil)
            return
        }
        isSaving = true
        hasSaved = true
        // Save can beat the draft timer. Keep the submitted edit before
        // validation for every document. A failed safety copy must not
        // prevent a successful save to the destination.
        draftRevision += 1
        let revision = draftRevision
        var draftProblem: String?
        if let drafts {
            document.keepsDraft()
            // Enqueue before yielding. Hopping to a global queue first
            // could put this older draft behind a newer background write.
            draftProblem = await withCheckedContinuation { continuation in
                drafts.keep(text, openedDigest: openedDigest, for: document.kind) { continuation.resume(returning: $0) }
            }
        }
        let outcome = await document.save(text)
        isSaving = false
        // The Clean Up sheet can take the editor away during this save.
        // Its draft may already belong to a reopened editor. Finish the
        // document's work without deleting that draft or speaking over it.
        if isClosed {
            await document.close()
            return
        }
        switch outcome {
        case .saved(let announcement, let includesNotice):
            // A large book takes seconds to check. A later keystroke,
            // paste or Undo belongs to the next save, not to this one.
            if let latest = currentText(), !latest.utf8.elementsEqual(text.utf8) {
                savedText = text
                openedDigest = PhoneFileEditorDrafts.digest(of: text)
                if let drafts { keep(latest, in: drafts, waiting: false) }
                showRefusal(OperationOutcomeWording.unsavedChanges)
                return
            }
            saveIncludesNotice = includesNotice
            await close(saying: announcement)
        case .refused(let why):
            // Only an edit that stays unsaved needs its safety copy.
            reportDraft(draftProblem, revision: revision)
            showRefusal(why)
        }
    }

    /// Keep the reason available to braille after speaking it once.
    private func showRefusal(_ why: String) {
        message = why
        announce(why)
    }

    /// Make a private copy for sharing. A failed copy leaves recovery
    /// available and the original intact, even if the sheet went away.
    func shareDraft(using shares: KeptCopyShares = .current) async -> URL? {
        guard let recoveryFile, !isClosed, !isSaving, let drafts else { return nil }
        guard mayRecover() else { showRefusal(KeptCopyWording.unavailable); return nil }
        isSaving = true
        defer { isSaving = false }
        do {
            let file = try await drafts.share(recoveryFile, using: shares)
            guard !isClosed else {
                await OffMainWork.run { shares.finish(file) }
                return nil
            }
            message = recoveryNotice
            return file
        } catch {
            if !isClosed { showRefusal(KeptCopyWording.unavailable) }
            return nil
        }
    }

    /// Cancel asks about edits. Done or Escape during recovery leaves
    /// the draft on disk, even after sharing, until an explicit Discard.
    func cancel(text: String) async {
        guard !isClosed, !isSaving else { return }
        if isRecoveringDraft {
            await close(saying: nil, removingDraft: false)
        } else if hasChanges(in: text) {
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
        // A recovery screen can outlive the file its question names.
        if let recoveryFile, let drafts {
            guard mayRecover() else { showRefusal(KeptCopyWording.unavailable); return }
            isSaving = true
            defer { isSaving = false }
            do {
                try await drafts.discard(recoveryFile)
                await close(saying: nil, removingDraft: false)
            } catch {
                if !isClosed { showRefusal(KeptCopyWording.unavailable) }
            }
            return
        }
        await close(saying: nil)
    }

    /// The sheet that presents Edit Rules is going away. Keep the text
    /// before losing its view. A save in progress finishes the document
    /// itself, after its write returns.
    fileprivate func leaveKeepingDraft() {
        guard !isClosed else { return }
        keepDraftNow()
        isClosed = true
        if !isSaving || isRecoveringDraft { Task { [document] in await document.close() } }
    }

    /// End the document and notify its opener once. Remove the draft on
    /// Save or Discard, but keep it when leaving recovery with Done.
    private func close(saying announcement: String?, removingDraft: Bool = true) async {
        guard !isClosed else { return }
        isClosed = true
        if removingDraft { drafts?.remove(document.kind) }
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
    /// The Clean Up sheet.
    case cleanUp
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
        case .interfaceText, .interfaceLanguage, .cleanupRules: return nil
        }
    }
}

/// The iPhone's one editor (FR84), shared by Edit Text…, Edit Manifest…,
/// Edit Interface Text…, and the Clean Up sheet's Edit Rules…: the root shows
/// the screen this publishes over every other screen, as it shows the audio
/// editor's (`PhoneAudioEditorHub`), and a menu only hands its book to
/// `perform(_:on:in:from:)`. The Clean Up sheet shows its own
/// (`screen(overCleanUpSheet:)`).
@MainActor
final class PhoneFileEditorHub: ObservableObject {
    /// The app's editor.
    static let shared = PhoneFileEditorHub()

    /// The editor on screen, or nil.
    @Published private(set) var screen: PhoneFileEditorModel?
    /// Whether the Clean Up sheet is open, the one screen that shows the
    /// editor of its rules; set by `PhoneTranscriptionHub`. As the sheet goes,
    /// that editor goes with it, its unsaved changes kept for the next
    /// Edit Rules…: one that no screen shows would keep every other editor
    /// from opening.
    var isCleanUpSheetOpen = false {
        didSet {
            guard !isCleanUpSheetOpen, let editor = screen(overCleanUpSheet: true) else { return }
            editor.leaveKeepingDraft()
            screen = nil
        }
    }
    /// Each editor that closes, for the screen under it to take VoiceOver's
    /// focus back: sheets and covers don't return it by themselves.
    let closed = PassthroughSubject<PhoneFileEditorClosing, Never>()
    /// A nil model begins dismissal. The editor still covers the destination until onDismiss.
    private var pendingClose: (closing: PhoneFileEditorClosing, say: @MainActor () -> Void)?
    /// The root's current screen. Tests without a navigation stack use
    /// their own announcer for every result.
    var confirmations: SheetConfirmations?

    /// Pauses the book that plays, and leaves it paused: nobody types while
    /// a book speaks, and an edit taken would start its speech again. Set
    /// by the app at launch.
    var pausePlayingBook: @MainActor () -> Void = {}
    /// Says a sentence, why nothing opened or why a save was refused, as
    /// the iPhone says its own words (`PhoneAnnouncer.say`): a moment later
    /// and behind VoiceOver's own speech. Each follows a press (a menu's
    /// item, Save), after which VoiceOver speaks of what the press changed;
    /// words said at once, at the default priority, would cut that off or be
    /// cut off by it, and a reason that is heard in part is not said once.
    var announce: @MainActor (String) -> Void = { PhoneAnnouncer.say($0) }
    /// Says a sentence once the editor's screen has gone.
    var announceAfterClosing: @MainActor (String) -> Void = { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) }

    /// Where the editors keep their unsaved changes, and find the ones an
    /// editor that never closed left (`PhoneFileEditorDrafts`). Nil keeps
    /// and finds none; the app sets its own at launch.
    var drafts: PhoneFileEditorDrafts?

    /// Whether an editor is being opened, so a second request waits its turn
    /// by doing nothing.
    private var isOpening = false

    /// Whether the cleanup rules are being read for the editor.
    private var isReadingCleanupRules = false

    /// Whether the editor holds the cleanup rules, or is about to. Its Save
    /// writes their whole file, so no other device's rules may come into the
    /// file meanwhile (FR117).
    var holdsCleanupRules: Bool { isReadingCleanupRules || screen?.document.kind == .cleanupRules }

    /// An editor with nothing open. The app uses `shared`; tests make their
    /// own.
    init() {}

    /// Opens the editor on what `load` gives, asked for from `origin`, or
    /// says why it can't. Nothing opens while an editor is open or opening,
    /// or once the Clean Up sheet that asked has closed.
    /// - Returns: Whether the editor opened.
    @discardableResult
    func open(
        from origin: PhoneFileEditorOrigin,
        recovering source: PhoneFileEditorDocument.DraftSource? = nil,
        onRefusal: (@MainActor (String) -> Void)? = nil,
        _ load: @MainActor () async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal>
    ) async -> Bool {
        guard screen == nil, !isOpening else { return false }
        isOpening = true
        defer { isOpening = false }
        let document: PhoneFileEditorDocument
        let draft: PhoneFileEditorDrafts.Restoration?
        switch await load() {
        case .failure(let refusal):
            // Presence is enough. Never compare a real (possibly empty)
            // draft with a stand-in for text that could not be read.
            guard let source, let file = await drafts?.forHome(source.home).file(for: source.kind) else {
                (onRefusal ?? announce)(refusal.message)
                return false
            }
            document = source.recovery(reason: refusal.message)
            draft = .copyOnly(file)
        case .success(let loaded):
            document = loaded
            draft = await unsavedChanges(to: loaded)
        }
        guard origin != .cleanUp || isCleanUpSheetOpen else { return false }
        pausePlayingBook()
        screen = PhoneFileEditorModel(document: document, draft: draft, drafts: drafts, announce: announce) { [weak self] model, announcement in
            self?.finished(model, origin: origin, saying: announcement)
        }
        return true
    }

    /// The editor on screen for the Clean Up sheet to show, when
    /// `overCleanUpSheet`, or else for the root to: the root can present
    /// nothing while it presents that sheet, so the sheet presents the
    /// editor of its rules.
    func screen(overCleanUpSheet: Bool) -> PhoneFileEditorModel? {
        (screen?.document.kind == .cleanupRules) == overCleanUpSheet ? screen : nil
    }

    /// The draft an editor on `document`'s text left without closing, for
    /// the new editor to open on. A draft that holds what is saved is
    /// nothing unsaved: it is removed, and nil is the answer.
    private func unsavedChanges(to document: PhoneFileEditorDocument) async -> PhoneFileEditorDrafts.Restoration? {
        guard let drafts = drafts?.forHome(document.home) else { return nil }
        let restoration = await drafts.restoration(for: document.kind)
        if case .editable(let draft) = restoration, draft.text.utf8.elementsEqual(document.text.utf8) {
            drafts.remove(document.kind)
            return nil
        }
        return restoration
    }

    /// TextMouth is going to the background: the editor on screen keeps its
    /// unsaved changes before this returns.
    func keepDraftNow() {
        screen?.keepDraftNow()
    }

    /// Does `command` for `book` of `library`, asked for from `origin`:
    /// opens its text or its manifest in the editor.
    func perform(_ command: PhoneBookEditCommand, on book: Book, in library: LibraryViewModel, from origin: PhoneFileEditorOrigin) async {
        switch command {
        case .editText:
            let source = PhoneFileEditorDocument.DraftSource(kind: .bookText(book.id), home: book.home,
                                                            title: PhoneFileEditorWording.textTitle(bookTitle: book.title))
            await open(from: origin, recovering: source) {
                // Unsaved changes were typed into the text as it was
                // spelled then. Shortened, it would be called changed.
                let hasDraft = await drafts?.forHome(source.home).hasDraft(for: source.kind) ?? false
                return await PhoneBookTextEditing.shared.open(book, in: library, shortening: !hasDraft)
            }
        case .editManifest:
            let source = PhoneFileEditorDocument.DraftSource(kind: .manifest(book.id), home: book.home,
                                                            title: PhoneFileEditorWording.manifestTitle(bookTitle: book.title))
            await open(from: origin, recovering: source) { await PhoneBookManifestEditing.shared.open(book, in: library) }
        }
    }

    /// Recover a whole file first. A language draft can only be opened
    /// in an editor that saves just that language, even if the whole
    /// file now fits.
    func editInterfaceText(
        service: InterfaceTextOverrides = .shared, language: String = InterfaceLanguage.current.language
    ) async {
        let scope: InterfaceTextOverrides.EditScope
        if await drafts?.hasDraft(for: .interfaceText) == true {
            scope = .whole
        } else if await drafts?.hasDraft(for: .interfaceLanguage(language)) == true {
            scope = .languageOnly
        } else {
            scope = .automatic
        }
        let kind: PhoneFileEditorDocument.Kind = scope == .languageOnly ? .interfaceLanguage(language) : .interfaceText
        await open(from: .settings, recovering: .init(kind: kind, title: PhoneFileEditorWording.interfaceTextTitle)) {
            await PhoneInterfaceTextEditing.open(service: service, language: language, scope: scope)
        }
    }

    /// The Clean Up sheet's Edit Rules…: opens what `load` gives, the
    /// person's copy of the cleanup's rules.
    /// - Returns: Why it could not, for the sheet to show and say; else nil.
    func editCleanupRules(
        _ load: @MainActor () async -> Result<PhoneFileEditorDocument, PhoneFileEditorRefusal> = { await PhoneCleanupRulesEditing.open() }
    ) async -> String? {
        isReadingCleanupRules = true
        defer { isReadingCleanupRules = false }
        // The Clean Up sheet says a refusal itself when there is no draft.
        var refusal: String?
        await open(from: .cleanUp, recovering: .init(kind: .cleanupRules, title: PhoneFileEditorWording.cleanupRulesTitle),
                   onRefusal: { refusal = $0 }, load)
        return refusal
    }

    /// The editor `model` has closed: its screen goes, the screen under it
    /// hears of it, and `announcement` is said once the screen has gone.
    private func finished(_ model: PhoneFileEditorModel, origin: PhoneFileEditorOrigin, saying announcement: String?) {
        guard screen === model else { return }
        // Capture the visit before the cover goes and the opener can
        // navigate again. Never classify a notice by its translated words.
        let say = model.saveIncludesNotice ? announceAfterClosing : confirmations?.say ?? announceAfterClosing
        pendingClose = (PhoneFileEditorClosing(kind: model.document.kind, origin: origin), {
            if let announcement { say(announcement) }
        })
        screen = nil
    }

    /// The cover has gone. Only now can the opener identify its own window and start listening.
    func screenDismissed() {
        guard let pendingClose else { return }
        self.pendingClose = nil
        if screen == nil { closed.send(pendingClose.closing) }
        pendingClose.say()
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
