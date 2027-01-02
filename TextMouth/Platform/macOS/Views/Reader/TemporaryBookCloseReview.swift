import AppKit
import TextMouthBase

/// The question before a temporary book goes (FR131), on the Mac: Delete and Cancel, and Save to Library once something
/// can save (`TemporaryBookSessions.offersSave`). Cancel is what Return and Escape choose while there is nothing to save with,
/// so a key pressed too soon deletes nothing; with Save to Library, Return saves.
@MainActor
enum TemporaryBookCloseReview {
    /// The alert for `book`, whose buttons `choice(for:in:)` reads.
    private static func alert(for book: Book, changed: Bool, offersSave: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = TemporaryBookWording.closeQuestion(title: book.title)
        alert.informativeText = TemporaryBookWording.closeMessage(changed: changed)
        if offersSave { alert.addButton(withTitle: TemporaryBookWording.saveToLibrary) }
        let safe = alert.addButton(withTitle: CommonWording.cancel)
        alert.addButton(withTitle: CommonWording.delete).hasDestructiveAction = true
        // Once every button is there: Escape is Cancel's, whatever a listener has named the buttons.
        alert.reserveEscape(for: safe)
        return alert
    }

    /// The choice that `response` stands for in an alert made with or without Save to Library.
    private static func choice(for response: NSApplication.ModalResponse, offersSave: Bool) -> TemporaryBookCloseChoice {
        let order: [TemporaryBookCloseChoice] = offersSave ? [.save, .cancel, .delete] : [.cancel, .delete]
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return order.indices.contains(index) ? order[index] : .cancel
    }

    /// Asks about `book` in a sheet on `window`, its reader's, and gives the answer to `then`.
    static func ask(about book: Book, changed: Bool, offersSave: Bool, in window: NSWindow, then: @escaping @MainActor (TemporaryBookCloseChoice) -> Void) {
        alert(for: book, changed: changed, offersSave: offersSave).beginSheetModal(for: window) { response in
            then(choice(for: response, offersSave: offersSave))
        }
    }

    /// Asks about `book` in a dialog of its own, as a quit does, and returns the answer.
    static func ask(about book: Book, changed: Bool, offersSave: Bool) -> TemporaryBookCloseChoice {
        NSApp.activate()
        return choice(for: alert(for: book, changed: changed, offersSave: offersSave).runModal(), offersSave: offersSave)
    }

    /// A quit asks about every open temporary book that the setting has a question for, one after the other, before
    /// anything is deleted. Delete for each lets the quit go on, and the books go as the app ends. Cancel for one keeps
    /// them all, and the quit is over. Save to Library isn't offered here yet.
    /// - Returns: Whether the quit is held.
    static func holdQuit(sessions: TemporaryBookSessions = .shared) -> Bool {
        let books = sessions.booksToAskAboutAtQuit
        for book in books where ask(about: book, changed: sessions.isChanged(book.id), offersSave: false) != .delete {
            return true
        }
        sessions.noteDeleteAtQuit(books.map(\.id))
        return false
    }
}

/// Stands in front of a reader window's own delegate, which is SwiftUI's, to answer one question for it: whether the window
/// of a temporary book may close (FR131). Everything else goes on to that delegate as before.
///
/// The window keeps this object alive for as long as it is the delegate (`install(on:bookID:)`).
@MainActor
final class TemporaryBookWindowGuard: NSObject, NSWindowDelegate {
    /// The delegate the window had, which still gets every other message.
    // Confined to the main thread: it is set once, before the window knows this object, and AppKit asks a window's
    // delegate what it answers to on that thread alone.
    nonisolated(unsafe) private weak var inner: (any NSWindowDelegate)?
    /// The book that the window shows now.
    private var bookID: UUID
    private let sessions: TemporaryBookSessions
    /// Whether the question is up: a second Command-W asks nothing more.
    private var isAsking = false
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
    /// this book; then the answer closes it, or leaves it open.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard inner?.windowShouldClose?(sender) ?? true else { return false }
        guard !isAsking, sessions.asksBeforeClosingWindow(of: bookID),
              let book = sessions.library(ofBook: bookID)?.bookByID(bookID) else { return !isAsking }
        isAsking = true
        let sessions = sessions
        TemporaryBookCloseReview.ask(
            about: book, changed: sessions.isChanged(bookID), offersSave: sessions.offersSave, in: sender
        ) { [weak self, weak sender] choice in
            guard let self else { return }
            self.isAsking = false
            switch choice {
            case .cancel:
                break
            case .delete:
                // Closing ends the book, as its reader leaves (`TemporaryBookSessions.readerClosed(ofBook:)`).
                sender?.close()
            case .save:
                let bookID = self.bookID
                Task { @MainActor in
                    // A save that fails says why itself, and the book stays open. One that works closes the window,
                    // so nothing is left to go on playing.
                    if await sessions.save(bookID, goesOn: false) { sender?.close() }
                }
            }
        }
        return false
    }
}
