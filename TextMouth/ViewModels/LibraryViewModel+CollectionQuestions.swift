import Foundation
import os
import SwiftUI
import TextMouthBase

// MARK: - An Answer Waited For

/// One answer, given once on the main thread and waited for on an import's
/// own: the first answer counts, and any later one is ignored, so a button
/// pressed twice or a Cancel racing an answer can never answer twice.
final class CollectionAnswer<Value: Sendable>: Sendable {
    /// The answer once given (nil inside: the question was cancelled).
    private let given = OSAllocatedUnfairLock<Value??>(initialState: nil)
    /// Signalled once, when the answer is given.
    private let ready = DispatchSemaphore(value: 0)
    /// Whether Cancel was pressed, before the answer or after it.
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    /// An answer not given yet.
    init() {}

    /// Gives `value` as the answer, nil for a cancel, unless one was given.
    func give(_ value: Value?) {
        let isFirst = given.withLock { answer -> Bool in
            guard case .none = answer else { return false }
            answer = .some(value)
            return true
        }
        if isFirst { ready.signal() }
    }

    /// Cancel: answers nil when nothing was answered yet, and is kept when
    /// an answer was, so Cancel pressed while that answer is tried still
    /// ends the import (`wasCancelled`).
    func cancel() {
        cancelled.withLock { $0 = true }
        give(nil)
    }

    /// Whether Cancel was pressed for this question.
    var wasCancelled: Bool {
        cancelled.withLock { $0 }
    }

    /// Waits for the answer; a cancel of `cancellation`, the import
    /// overlay's Cancel, answers nil at once.
    func wait(for cancellation: ImportCancellation) -> Value? {
        cancellation.whileRunning({ [self] in give(nil) }) { ready.wait() }
        return given.withLock { $0 ?? nil }
    }
}

/// What a folder's question imports.
enum FolderChoice: Sendable {
    case unpackedBooks, everything
}

// MARK: - The Question on Screen

/// The question an archive or folder being imported asks, while its import
/// waits for the answer (FR65, FR66, FR79). One collection's questions share one `id`, so
/// its panel stays up from one attempt to the next, and from its password
/// to the question of its size.
struct CollectionQuestion: Identifiable {
    /// What is asked.
    enum Kind {
        /// The archive's password, and how the attempts have gone.
        case password(UnlockPromptState, CollectionAnswer<UnlockChoice>)
        /// How to import a large archive, with what it unpacks to and the
        /// answer its contents point to.
        case large(unpackedSize: Int64, suggested: LargeCollectionHandling, CollectionAnswer<LargeCollectionHandling>)
        /// What to import of a folder that holds single files beside its
        /// unpacked books, with the number of each.
        case folder(books: Int, files: Int, CollectionAnswer<FolderChoice>)
    }

    let id: UUID
    /// The archive's file name.
    let name: String
    var kind: Kind

    /// What VoiceOver hears as the question comes up: its heading or, after
    /// a password that did not open the archive, why.
    var announcement: String {
        switch kind {
        case .password(let state, _): state.failure ?? ProtectionWording.heading(title: name)
        case .large: CollectionWording.largeHeading
        case .folder: CollectionWording.folderHeading
        }
    }
}

/// The library's answers to an archive's questions: each question is put
/// on the main thread as `LibraryViewModel.collectionQuestion`, shown in the
/// import password sheet on the Mac and the iPhone, and the import waits
/// until it is answered or cancelled.
final class LibraryCollectionQuestions: CollectionQuestions {
    /// The library that shows the questions.
    private weak var library: LibraryViewModel?
    /// The Library window the import started in, which asks them.
    private let origin: ImportOrigin?
    /// The import's cancellation: the overlay's Cancel answers a waiting question.
    private let cancellation: ImportCancellation
    /// The one panel's identity, for every question of this archive.
    private let id = UUID()
    /// Whether each question asked so far was cancelled, read on the
    /// import's thread, the one that asks.
    private var cancels: [() -> Bool] = []

    /// The questions of the one archive or folder that `request` imports, shown by `library`.
    init(library: LibraryViewModel, request: ImportRequest) {
        self.library = library
        origin = request.origin
        cancellation = request.batch
    }

    func password(forCollection name: String, failure: String?) -> UnlockChoice? {
        ask { [id] library, answer in
            library.askCollectionPassword(id: id, name: name, failure: failure, answer: answer)
        }
    }

    func handling(
        ofLargeCollection name: String, unpackedSize: Int64, suggested: LargeCollectionHandling
    ) -> LargeCollectionHandling? {
        ask { [id] library, answer in
            library.askLargeCollection(id: id, name: name, unpackedSize: unpackedSize, suggested: suggested, answer: answer)
        }
    }

    /// Asks what to import of the folder `name`, which holds `books` unpacked
    /// books and `files` single files (FR79); nil when cancelled.
    func folder(_ name: String, books: Int, files: Int) -> FolderChoice? {
        ask { [id] library, answer in
            library.askFolder(id: id, name: name, books: books, files: files, answer: answer)
        }
    }

    func finished(unlocked: Bool) {
        DispatchQueue.main.async { [weak library, id] in
            library?.endCollectionQuestion(id: id, unlocked: unlocked)
        }
    }

    var wasCancelledAfterAnswering: Bool {
        cancels.contains { $0() }
    }

    /// Puts a question on the main thread with `present` and waits for its
    /// answer: nil when the import is cancelled or the library has gone.
    private func ask<Value: Sendable>(
        _ present: @escaping @MainActor @Sendable (LibraryViewModel, CollectionAnswer<Value>) -> Void
    ) -> Value? {
        // Nothing more is asked once a question was cancelled.
        guard !cancellation.isCancelled, !wasCancelledAfterAnswering else { return nil }
        let answer = CollectionAnswer<Value>()
        cancels.append { answer.wasCancelled }
        DispatchQueue.main.async { [weak library, origin] in
            guard let library else {
                answer.give(nil)
                return
            }
            library.placePasswordSheet(chosenIn: origin)
            present(library, answer)
        }
        return answer.wait(for: cancellation)
    }
}

// MARK: - Asking and Answering

extension LibraryViewModel {

    /// Shows the password panel of the archive `name`, or, when its panel is
    /// up, says in it why the last password did not open it.
    func askCollectionPassword(id: UUID, name: String, failure: String?, answer: CollectionAnswer<UnlockChoice>) {
        var state = UnlockPromptState()
        if let current = collectionQuestion, current.id == id, case .password(let earlier, _) = current.kind {
            state = earlier
            state.wrongAttempts += 1
        }
        state.isWorking = false
        state.failure = failure
        // On iPhone a newly presented panel speaks when it takes its
        // turn. An update to a panel already open still speaks here.
        let wasReady = mayPresentImportSheet(.password)
        collectionQuestion = CollectionQuestion(id: id, name: name, kind: .password(state, answer))
        if wasReady { announceCollectionQuestion() }
    }

    /// Tries the password the person typed in an archive's panel (Unlock):
    /// the panel waits, saying it is unlocking, until the import has tried it.
    func submitCollectionPassword(_ choice: UnlockChoice) {
        guard var question = collectionQuestion, case .password(var state, let answer) = question.kind, !state.isWorking else { return }
        state.isWorking = true
        state.failure = nil
        question.kind = .password(state, answer)
        collectionQuestion = question
        VoiceOverAnnouncer.announce(ProtectionWording.unlocking)
        answer.give(choice)
    }

    /// Asks how to import the large archive `name` (FR66).
    func askLargeCollection(
        id: UUID, name: String, unpackedSize: Int64, suggested: LargeCollectionHandling,
        answer: CollectionAnswer<LargeCollectionHandling>
    ) {
        let wasReady = mayPresentImportSheet(.password)
        collectionQuestion = CollectionQuestion(
            id: id, name: name, kind: .large(unpackedSize: unpackedSize, suggested: suggested, answer))
        if wasReady { announceCollectionQuestion() }
    }

    /// Asks what to import of the folder `name` (FR79).
    func askFolder(id: UUID, name: String, books: Int, files: Int, answer: CollectionAnswer<FolderChoice>) {
        let wasReady = mayPresentImportSheet(.password)
        collectionQuestion = CollectionQuestion(id: id, name: name, kind: .folder(books: books, files: files, answer))
        if wasReady { announceCollectionQuestion() }
    }

    /// Speak only the current prompt, never a cancelled or hidden one.
    func announceCollectionQuestion() {
        guard let question = collectionQuestion, importPasswordRequest == nil else { return }
        VoiceOverAnnouncer.announce(question.announcement)
    }

    /// The person's answer to the large archive's question.
    func answerLargeCollection(_ handling: LargeCollectionHandling) {
        guard let question = collectionQuestion, case .large(_, _, let answer) = question.kind else { return }
        closeCollectionQuestion()
        answer.give(handling)
    }

    /// The person's answer to the folder's question.
    func answerFolder(_ choice: FolderChoice) {
        guard let question = collectionQuestion, case .folder(_, _, let answer) = question.kind else { return }
        closeCollectionQuestion()
        answer.give(choice)
    }

    /// Cancel, in any question: the archive's import ends, adding
    /// nothing, even while the password typed is being tried.
    func cancelCollectionQuestion() {
        guard let question = collectionQuestion else { return }
        closeCollectionQuestion()
        switch question.kind {
        case .password(_, let answer): answer.cancel()
        case .large(_, _, let answer): answer.cancel()
        case .folder(_, _, let answer): answer.cancel()
        }
    }

    /// The archive asks nothing more: its panel goes, saying "Unlocked."
    /// when a password typed in it opened the archive.
    func endCollectionQuestion(id: UUID, unlocked: Bool) {
        guard collectionQuestion?.id == id else { return }
        closeCollectionQuestion(unlocked: unlocked)
    }

    /// Takes the archive's question away, which asks about the next selection
    /// that waits, and has VoiceOver hear how it ended. One that still waited
    /// behind a selection's was never on screen, so nothing is said of it.
    private func closeCollectionQuestion(unlocked: Bool = false) {
        let wasShown = importPasswordRequest == nil
        collectionQuestion = nil
        if wasShown { tellQuestionEnded(saying: unlocked ? ProtectionWording.unlocked : nil) }
    }
}

// MARK: - The Panels

/// The panel of an archive's question, in the import password sheet: the
/// unlock panel for its password, and the large archive's question.
struct CollectionQuestionPanel: View {
    let question: CollectionQuestion
    @ObservedObject var libraryViewModel: LibraryViewModel

    var body: some View {
        switch question.kind {
        case .password(let state, _):
            UnlockBookPanel(
                heading: ProtectionWording.heading(title: question.name),
                explanation: CollectionWording.passwordExplanation,
                offersRemoval: false,
                state: state,
                onUnlock: { libraryViewModel.submitCollectionPassword($0) },
                onCancel: { libraryViewModel.cancelCollectionQuestion() }
            )
        case .large(let size, let suggested, _):
            TwoAnswerPanel(
                heading: CollectionWording.largeHeading,
                question: CollectionWording.largeQuestion(name: question.name, size: size),
                identifier: "largeCollection",
                answers: [
                    .init(label: CollectionWording.separateBooks, identifier: "separateBooks",
                          isDefault: suggested == .separateBooks) { libraryViewModel.answerLargeCollection(.separateBooks) },
                    .init(label: CollectionWording.oneAudiobook, identifier: "oneAudiobook",
                          isDefault: suggested == .oneAudiobook) { libraryViewModel.answerLargeCollection(.oneAudiobook) },
                ],
                onCancel: { libraryViewModel.cancelCollectionQuestion() }
            )
        case .folder(let books, let files, _):
            TwoAnswerPanel(
                heading: CollectionWording.folderHeading,
                question: CollectionWording.folderQuestion(name: question.name, books: books, files: files),
                identifier: "folderOfBooks",
                answers: [
                    .init(label: CollectionWording.onlyUnpackedBooks, identifier: "unpackedBooks",
                          isDefault: true) { libraryViewModel.answerFolder(.unpackedBooks) },
                    .init(label: CollectionWording.importEverything, identifier: "everything",
                          isDefault: false) { libraryViewModel.answerFolder(.everything) },
                ],
                onCancel: { libraryViewModel.cancelCollectionQuestion() }
            )
        }
    }
}

/// A question with two answers and Cancel: a RAR archive too large for a
/// stand-in asks one (FR66), and a folder of books with single files another
/// (FR79). The suggested answer is the default (Return); Cancel is Escape. In
/// the order VoiceOver meets them, and nothing depends on colour.
struct TwoAnswerPanel: View {
    /// One answer's button.
    struct Answer: Identifiable {
        let label: String
        /// Its part of the button's accessibility identifier.
        let identifier: String
        let isDefault: Bool
        let choose: () -> Void
        var id: String { identifier }
    }

    let heading: String
    let question: String
    /// The first part of the buttons' accessibility identifiers.
    let identifier: String
    let answers: [Answer]
    let onCancel: () -> Void

    /// Give the entire question room to grow, including a long name.
    var body: some View {
        #if os(iOS)
        ScrollView { panel }
        #else
        panel
            .frame(maxWidth: 480, maxHeight: .infinity, alignment: .center)
            .frame(maxWidth: .infinity)
        #endif
    }

    /// Stack the buttons in reading order on the phone so each label can
    /// wrap across the full width. Keep the Mac's horizontal row.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
            Text(question)
            #if os(iOS)
            buttons
            #else
            HStack { buttons }
            #endif
        }
        .padding(20)
    }

    /// Keep the same shortcuts and suggested answer in both layouts.
    @ViewBuilder private var buttons: some View {
        Button(ProtectionWording.cancel, role: .cancel, action: onCancel)
            #if os(iOS)
            .keyboardShortcut(.phoneCancelButton)
            #else
            .keyboardShortcut(.cancelAction)
            #endif
            .accessibilityIdentifier("\(identifier).cancel")
        ForEach(answers) { answer in
            Button(answer.label, action: answer.choose)
                .keyboardShortcut(answer.isDefault ? .defaultAction : nil)
                .accessibilityIdentifier("\(identifier).\(answer.identifier)")
        }
    }
}
