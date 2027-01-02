import AppKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// A window delegate that a test stands in for SwiftUI's: it notes what reaches it and answers the close as told.
@MainActor
private final class RecordingWindowDelegate: NSObject, NSWindowDelegate {
    var allowsClose = true
    private(set) var resizes = 0
    private(set) var closeQuestions = 0

    func windowDidResize(_ notification: Notification) { resizes += 1 }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeQuestions += 1
        return allowsClose
    }
}

/// How often a test's stand-in for the quit's question was asked.
@MainActor
private final class QuestionCount {
    var value = 0
}

/// The guard in front of a reader window's delegate (FR131), as far as it goes without a question on screen: which
/// windows get one, that everything else still reaches the window's own delegate, and that a window with nothing to ask
/// closes as before.
final class TemporaryBookWindowGuardTests: TemporaryBookTestCase {
    /// A window that shows nothing, with `delegate` as its own.
    @MainActor
    private func makeWindow(delegate: RecordingWindowDelegate) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.delegate = delegate
        return window
    }

    /// The window of a book of the library keeps its delegate. A temporary book's gets the guard once, which passes on
    /// what it has no answer for, asks the window's own delegate about a close first, and lets a book with nothing to
    /// ask close.
    @MainActor
    func testOnlyATemporaryBooksWindowIsGuardedAndStillHearsEverything() throws {
        let sessions = TemporaryBookSessions()
        sessions.closing = { .deleteSilently }
        let owner = try TemporaryBook.make(from: note())
        let id = try XCTUnwrap(sessions.begin(owner))
        let inner = RecordingWindowDelegate()
        let window = makeWindow(delegate: inner)

        TemporaryBookWindowGuard.install(on: window, bookID: UUID(), sessions: sessions)
        XCTAssertTrue(window.delegate === inner, "a window of the listener's own book got a guard")

        TemporaryBookWindowGuard.install(on: window, bookID: id, sessions: sessions)
        let installed = try XCTUnwrap(window.delegate as? TemporaryBookWindowGuard)
        TemporaryBookWindowGuard.install(on: window, bookID: id, sessions: sessions)
        XCTAssertTrue(window.delegate === installed, "a second guard stood in front of the first")

        // What the guard doesn't answer reaches the window's own delegate.
        XCTAssertTrue(installed.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        XCTAssertFalse(installed.responds(to: #selector(NSWindowDelegate.windowWillMiniaturize(_:))))
        let resized = NSNotification(name: NSWindow.didResizeNotification, object: window)
        _ = installed.perform(#selector(NSWindowDelegate.windowDidResize(_:)), with: resized)
        XCTAssertEqual(inner.resizes, 1)

        // Nothing to ask: the window may close, unless its own delegate says no.
        XCTAssertTrue(installed.windowShouldClose(window))
        XCTAssertEqual(inner.closeQuestions, 1)
        inner.allowsClose = false
        XCTAssertFalse(installed.windowShouldClose(window))

        // The guard answers for the book the window shows now: a book of the library asks nothing, whatever the setting.
        inner.allowsClose = true
        sessions.closing = { .alwaysAsk }
        TemporaryBookWindowGuard.install(on: window, bookID: UUID(), sessions: sessions)
        XCTAssertTrue(installed.windowShouldClose(window))
        sessions.endAll()
    }

    /// A quit with no temporary book that has a question is held by nothing and shows nothing.
    @MainActor
    func testAQuitWithNothingToAskGoesOn() throws {
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: note())
        let id = try XCTUnwrap(sessions.begin(owner))
        XCTAssertFalse(TemporaryBookCloseReview.holdQuit(sessions: sessions))
        sessions.closing = { .deleteSilently }
        sessions.noteChanged(id)
        XCTAssertFalse(TemporaryBookCloseReview.holdQuit(sessions: sessions))
        sessions.endForTermination()
        XCTAssertFalse(sessions.holds(id))
    }

    /// The app's quit asks the temporary books' question with the others that come before anything is flushed, and a
    /// question that holds the quit cancels it.
    @MainActor
    func testTheAppsQuitIsCancelledWhileTheQuestionHoldsIt() {
        let delegate = AppDelegate()
        let asked = QuestionCount()
        delegate.requestTermination = {}
        delegate.temporaryBooksHoldQuit = {
            asked.value += 1
            return true
        }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
        XCTAssertEqual(asked.value, 1)
    }
}
