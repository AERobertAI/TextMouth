import AppKit
import TextMouthBase

/// Asks what becomes of a temporary book that is about to go, in a sheet on the window given, or in front without one: the
/// app's alert (`TemporaryBookCloseReview.ask`), or a test's answer.
typealias TemporaryBookAsker = @MainActor (Book, TemporaryBookSessions, NSWindow?) async -> TemporaryBookCloseChoice

/// The question before a temporary book goes (FR131), on the Mac, as its window closes and as TextMouth quits.
@MainActor
enum TemporaryBookCloseReview {
    /// Asks about `book`: Save to Library, once something can save (`TemporaryBookSessions.offersSave`), Cancel and Delete.
    /// Return saves. With nothing to save with, Return cancels as Escape does, so a key pressed too soon deletes nothing.
    static let ask: TemporaryBookAsker = { book, sessions, window in
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = TemporaryBookWording.closeQuestion(title: book.title)
        alert.informativeText = sessions.closeMessage(for: book.id)
        // The choices in the order of their buttons.
        var choices: [TemporaryBookCloseChoice] = [.cancel, .delete]
        if sessions.offersSave {
            alert.addButton(withTitle: TemporaryBookWording.saveToLibrary)
            choices.insert(.save, at: 0)
        }
        let safe = alert.addButton(withTitle: CommonWording.cancel)
        alert.addButton(withTitle: CommonWording.delete).hasDestructiveAction = true
        // Once every button is there: Escape is Cancel's, whatever a listener has named the buttons.
        alert.reserveEscape(for: safe)
        if window == nil { NSApp.activate() }
        let pressed = await alert.run(on: window).rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        // A sheet that went with its window has no answer.
        return choices.indices.contains(pressed) ? choices[pressed] : .cancel
    }

    /// Asks about `book` with `ask`, and saves it when that is the answer. A book that is being saved has its answer, and
    /// only the end of that save is waited for.
    /// - Returns: What came of it. A save that failed has said why, and counts as Cancel.
    static func settle(
        _ book: Book, in sessions: TemporaryBookSessions, on window: NSWindow?, asking ask: TemporaryBookAsker
    ) async -> TemporaryBookCloseChoice {
        let choice = sessions.isSaving(book.id) ? .save : await ask(book, sessions, window)
        guard choice == .save else { return choice }
        return await sessions.save(book.id) ? .save : .cancel
    }
}

// MARK: - Quitting

/// Asks, as TextMouth quits, about the open temporary books that the setting has a question for (FR131). Nothing goes off
/// the disk here: a book whose answer is Delete goes as the app ends.
@MainActor
final class TemporaryBookQuitReview {
    private let sessions: TemporaryBookSessions
    /// Asks about one book.
    private let ask: TemporaryBookAsker
    /// The questions, while they are asked and carried out. Tests wait for it.
    private(set) var review: Task<Void, Never>?

    /// A review of `sessions`. An audio editor of `editors` that still has a book was asked about before, and closes when
    /// the book is to be saved, which nothing else may work on then. Each is the app's unless a test gives its own.
    init(
        sessions: TemporaryBookSessions = .shared, editors: AudioEditorWindowController = .shared,
        ask: @escaping TemporaryBookAsker = TemporaryBookCloseReview.ask
    ) {
        self.sessions = sessions
        self.ask = { book, sessions, window in
            let choice = await ask(book, sessions, window)
            if choice == .save { editors.makeRoomForSave(of: book.id) }
            return choice
        }
    }

    /// Holds a request to quit while a book has a question, as the app delegate asks before TextMouth quits. Once every book
    /// has its answer, `quit` asks to quit again, and that request finds nothing to ask. Cancel, or a save that fails, keeps
    /// TextMouth open with every book. A request that comes while the questions are asked is held without asking again.
    /// - Returns: Whether the request is to be cancelled for now.
    func holdQuit(then quit: @escaping @MainActor @Sendable () -> Void) -> Bool {
        guard review == nil else { return true }
        guard !sessions.booksToAskAboutAtQuit.isEmpty else { return false }
        review = Task {
            let goesOn = await settleEach()
            review = nil
            if goesOn { quit() } else { quitWasCancelled() }
        }
        return true
    }

    /// The quit was cancelled, here or by a later question: the next one asks about every book again.
    func quitWasCancelled() { sessions.forgetDeletesAtQuit() }

    /// Asks about one book after the other, carrying out each answer before the next question.
    /// - Returns: Whether the quit goes on.
    private func settleEach() async -> Bool {
        while let book = sessions.booksToAskAboutAtQuit.first {
            // A saved book stays open: another question can still cancel the quit.
            switch await TemporaryBookCloseReview.settle(book, in: sessions, on: nil, asking: ask) {
            case .cancel: return false
            case .delete: sessions.noteDeleteAtQuit([book.id])
            case .save: break
            }
        }
        return true
    }
}

// MARK: - Save to Library

extension TemporaryBookSaveDialogs {
    /// The Mac's: sheets on the book's window while the listener is in it, and dialogs of their own otherwise. The alerts of
    /// the Library would need an open Library window.
    static let alerts = TemporaryBookSaveDialogs(
        keepsBoth: { book, existing in
            let alert = NSAlert()
            alert.messageText = ImportDecisionWording.duplicateTitle
            alert.informativeText = TemporaryBookWording.keepBothQuestion(title: book.title, existing: existing.title)
            alert.addButton(withTitle: ImportDecisionChoiceWording.keepBoth.title)
            alert.addEscapeButton(withTitle: CommonWording.cancel)
            return await alert.run(on: keyWindow(of: book)) == .alertFirstButtonReturn
        },
        tellsFailure: { book, reason in
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = TemporaryBookWording.notSaved(title: book.title)
            alert.informativeText = reason
            alert.addEscapeButton(withTitle: CommonWording.ok)
            _ = await alert.run(on: keyWindow(of: book))
        }
    )

    /// The window of a reader of the temporary book `book`, if it has the keyboard now.
    @MainActor
    private static func keyWindow(of book: Book) -> NSWindow? {
        TemporaryBookSessions.shared.library(ofBook: book.id)?.openReaders.readers(of: book.id)
            .compactMap(\.hostWindow).first(where: \.isKeyWindow)
    }
}

// MARK: - Closing the Window

/// Stands in front of a reader window's own delegate, which is SwiftUI's, to answer one question for it: whether the window
/// of a temporary book may close (FR131). Everything else goes on to that delegate as before.
///
/// The window keeps this object alive for as long as it is the delegate (`install(on:bookID:sessions:)`).
@MainActor
final class TemporaryBookWindowGuard: NSObject, NSWindowDelegate {
    /// The delegate the window had, which still gets every other message.
    // Confined to the main thread: it is set once, before the window knows this object, and AppKit asks a window's
    // delegate what it answers to on that thread alone.
    nonisolated(unsafe) private weak var inner: (any NSWindowDelegate)?
    /// The book that the window shows now.
    private var bookID: UUID
    private let sessions: TemporaryBookSessions
    /// Asks about the book. A test sets its own.
    var ask: TemporaryBookAsker = TemporaryBookCloseReview.ask
    /// The question, while it is asked and carried out: a second Command-W asks nothing more. Tests wait for it.
    private(set) var review: Task<Void, Never>?
    /// Under which the window holds its guard.
    private static var key: UInt8 = 0

    private init(inner: (any NSWindowDelegate)?, bookID: UUID, sessions: TemporaryBookSessions) {
        self.inner = inner
        self.bookID = bookID
        self.sessions = sessions
    }

    /// Puts a guard for the temporary book `bookID` in front of the delegate of `window`, once. A window of any other book
    /// is left as it is. SwiftUI shows a later book in a window that it closed, so a guard that is there already learns
    /// which book it now answers for.
    static func install(on window: NSWindow, bookID: UUID, sessions: TemporaryBookSessions = .shared) {
        if let installed = window.delegate as? TemporaryBookWindowGuard {
            installed.bookID = bookID
            return
        }
        guard sessions.holds(bookID) else { return }
        let windowGuard = TemporaryBookWindowGuard(inner: window.delegate, bookID: bookID, sessions: sessions)
        objc_setAssociatedObject(window, &key, windowGuard, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        window.delegate = windowGuard
    }

    // MARK: Everything but the question goes on

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || inner?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { inner }

    // MARK: The question

    /// The close button, Command-W and Close All ask here. The window closes at once unless the setting has a question for
    /// this book. Then the answer closes it, or leaves it open: Delete ends the book as its reader leaves
    /// (`TemporaryBookSessions.readerClosed(ofBook:)`), and Save to Library closes the window once the library has the book.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard inner?.windowShouldClose?(sender) ?? true, review == nil else { return false }
        guard sessions.asksBeforeClosingWindow(of: bookID),
              let book = sessions.library(ofBook: bookID)?.bookByID(bookID) else { return true }
        review = Task { [weak self, sessions, ask, weak sender] in
            let choice = await TemporaryBookCloseReview.settle(book, in: sessions, on: sender, asking: ask)
            self?.review = nil
            if choice != .cancel { sender?.close() }
        }
        return false
    }
}
