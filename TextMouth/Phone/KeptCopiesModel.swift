import Foundation
import TextMouthExport

/// What the Kept Copies lists of both apps show and do (B126, FU104). Each app draws the list in its own way, and says
/// the outcome and shows the failure as its screens do.
@MainActor
final class KeptCopiesModel: ObservableObject {
    typealias Words = KeptCopyWording
    typealias Copy = PhoneKeptCopy

    /// What the listener is asked before a copy goes, or takes the place of the book's text. It owns the exact snapshot
    /// chosen, even across a refresh.
    struct Question {
        let copy: Copy
        let isDeleting: Bool
        /// The question, which names the copy.
        var title: String { isDeleting ? Words.deleteQuestion(copy) : copy.label }
        /// What follows from the answer.
        var message: String { isDeleting ? Words.noUndo : Words.replace }
        /// The button that does it.
        var answer: String { isDeleting ? LibraryViewsSettingsWording.deleteButton : Words.putBack }
    }

    /// The book whose copies these are.
    let book: Book
    /// The library that holds it.
    let library: LibraryViewModel
    /// The copies, the newest first, as the last look found them.
    @Published private(set) var copies: [Copy] = []
    /// Whether a copy is being deleted, put back or handed out. The list takes no other command meanwhile.
    @Published private(set) var isWorking = false
    // SwiftUI can send a second dismissal during a view update. Its binding can still
    // see the old value, so discard repeated dismissals at the model.
    @Published private var pendingQuestion: Question?
    @Published private var reportedProblem: String?

    /// The question on show. Even another question with the same title owns its own copy.
    var question: Question? {
        get { pendingQuestion }
        set {
            if newValue != nil || pendingQuestion != nil { pendingQuestion = newValue }
        }
    }

    /// Why the last command did nothing, cleared once the listener dismisses it or another command begins.
    var problem: String? {
        get { reportedProblem }
        set {
            if newValue != nil || reportedProblem != nil { reportedProblem = newValue }
        }
    }

    /// Whether the book has text of its own or a transcript's, and whether the editor can take it.
    private var hasTranscript = false, hasCache = false

    init(book: Book, library: LibraryViewModel) {
        self.book = book
        self.library = library
    }

    /// How many copies `book` has and their size, for the row that opens the list; nil for none.
    static func summary(of book: Book) async -> String? {
        await Words.summary(Copy.list(of: book))
    }

    /// Lists the copies afresh.
    func reload() async {
        let found = await Copy.list(of: book), package = book.tmbDirectory
        let hasTranscript = await BookTextEditSessions.hasText(book)
        let hasCache = await OffMainWork.run { Copy.hasEditableCache(in: package) }
        guard !Task.isCancelled else { return }
        self.hasTranscript = hasTranscript
        self.hasCache = hasCache
        copies = found
    }

    /// Whether `copy` can be the book's text again.
    func canPutBack(_ copy: Copy) -> Bool {
        hasCache && copy.canPutBack(in: book, hasTranscript: hasTranscript)
    }

    /// Does what the listener has answered `request` with, and lists the copies afresh.
    /// - Returns: What to say; nil where nothing was done, for the reason in `problem`, or where nothing is to be said.
    func carryOut(_ request: Question) async -> String? {
        // The book and its writers are looked at now, not as the question was asked.
        guard !isWorking, let current = library.bookByID(book.id), !library.keptCopyBusy(book) else {
            problem = Words.unavailable
            return nil
        }
        return await working {
            let copy = request.copy
            var said: String?
            if request.isDeleting {
                try await OffMainWork.runThrowing {
                    try StorageBoundary.shared.perform(.contentAnalysis) { _ in
                        try copy.delete(in: current.tmbDirectory, preserving: current.bookFileURL)
                    }
                }
                said = LibraryViewsSettingsWording.deleted(name: copy.label)
            } else {
                // The Mac's Edit Text can have the text open in another app. What was saved there is taken first, and
                // that app's next save is an edit of the text put back.
                let editor = BookTextEditor.shared, wasEditing = await editor.pauseEditing(of: current)
                let outcome = await PhoneBookTextEditing.shared.putBack(copy, for: current, in: library)
                if wasEditing { await editor.resumeEditing(of: library.bookByID(book.id) ?? current) }
                switch outcome {
                case .saved(let announcement): said = announcement
                case .refused(let refusal): throw Refusal(message: refusal)
                }
            }
            await reload()
            return said
        }
    }

    /// Makes files of `copy` for the system's share sheet, in a folder of their own; nil where that failed.
    func share(_ copy: Copy) async -> [URL]? {
        let package = book.tmbDirectory, name = name(of: copy)
        return await working { try await OffMainWork.runThrowing { try copy.share(in: package, named: name) } }
    }

    /// Copies the files of `copy` into `folder`, which the listener chose, and gives what to say; nil where any failed.
    func export(_ copy: Copy, to folder: URL) async -> String? {
        guard !BookExportModel.isInsideDataDirectory(folder) else {
            problem = BookExportWording.destinationInLibrary
            return nil
        }
        let package = book.tmbDirectory, name = name(of: copy)
        return await working {
            let outcome = await OffMainWork.run { copy.export(to: folder, from: package, named: name) }
            let said = BookExportWording.finished(outcome, folderName: BookExportWording.folderName(of: folder))
            if !outcome.failures.isEmpty { throw Refusal(message: said) }
            return said
        }
    }

    /// What a file handed out is called where its old name isn't known.
    private func name(of copy: Copy) -> String { copy.label + " - " + book.title }

    /// Why a command wasn't done, where more is known than that the copy is unavailable.
    private struct Refusal: Error { let message: String }

    /// Runs `command` unless another still runs, and notes why it failed.
    private func working<Outcome>(_ command: () async throws -> Outcome?) async -> Outcome? {
        guard !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        problem = nil
        do { return try await command() } catch {
            problem = (error as? Refusal)?.message ?? Words.unavailable
            return nil
        }
    }
}
