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
    private(set) var closes = 0

    func windowDidResize(_ notification: Notification) { resizes += 1 }

    func windowWillClose(_ notification: Notification) { closes += 1 }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeQuestions += 1
        return allowsClose
    }
}

/// A listener who answers the question before a temporary book goes with `answers`, in order, and then with Cancel.
@MainActor
private final class Answers {
    private var answers: [TemporaryBookCloseChoice]
    /// The titles of the books that were asked about, and whether each question had a window to hang on.
    private(set) var asked: [String] = []
    private(set) var hadWindow: [Bool] = []
    /// While it is set, a question waits for it before it is answered.
    var gate: Task<Void, Never>?

    init(_ answers: TemporaryBookCloseChoice...) { self.answers = answers }

    /// Adds `answers` to those that are left.
    func add(_ answers: TemporaryBookCloseChoice...) { self.answers += answers }

    /// The questions, in place of the app's alert.
    var ask: TemporaryBookAsker {
        { [self] book, _, window in
            asked.append(book.title)
            hadWindow.append(window != nil)
            await gate?.value
            return answers.isEmpty ? .cancel : answers.removeFirst()
        }
    }
}

/// A stand-in for Save to Library, which works or fails as told, and the requests to quit again.
@MainActor
private final class SavesAndQuits {
    var works = true
    /// Whether each save was told that the book stays open.
    private(set) var saves: [Bool] = []
    private(set) var quits = 0

    func quit() { quits += 1 }

    /// Takes the place of the app's save in `sessions`.
    func stand(in sessions: TemporaryBookSessions) {
        sessions.saver = { [self, unowned sessions] id in
            saves.append(sessions.goesOnAfterSave(id))
            if works { sessions.finishSaved(id) }
            return works
        }
    }
}

/// What closing a temporary book's window and quitting ask (FR131), with a test's answers in place of the alert: which
/// windows are guarded, that everything else still reaches the window's own delegate, and what each answer leads to.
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

    /// The window of a changed book asks in a sheet of its own. Cancel, and a save that fails, leave it open, and the next
    /// Command-W asks again. Delete closes it, and Save to Library does once the library has the book.
    @MainActor
    func testEachAnswerClosesTheWindowOrLeavesItOpen() async throws {
        for (answer, works) in [(TemporaryBookCloseChoice.cancel, true), (.delete, true), (.save, true), (.save, false)] {
            let story = "\(answer), \(works)"
            let sessions = TemporaryBookSessions()
            let saver = SavesAndQuits()
            saver.works = works
            saver.stand(in: sessions)
            let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note("\(story).txt"))))
            sessions.noteChanged(id)
            let inner = RecordingWindowDelegate()
            let window = makeWindow(delegate: inner)
            TemporaryBookWindowGuard.install(on: window, bookID: id, sessions: sessions)
            let installed = try XCTUnwrap(window.delegate as? TemporaryBookWindowGuard)
            let answers = Answers(answer)
            installed.ask = answers.ask

            XCTAssertFalse(installed.windowShouldClose(window), story)
            // The question isn't asked twice, however often the listener presses Command-W.
            XCTAssertFalse(installed.windowShouldClose(window), story)
            await installed.review?.value
            XCTAssertNil(installed.review, story)
            XCTAssertEqual(answers.asked.count, 1, story)
            XCTAssertEqual(answers.hadWindow, [true], story)
            XCTAssertEqual(saver.saves, answer == .save ? [false] : [], "\(story): a window that closes has nothing to go on with")
            let closes = answer == .delete || (answer == .save && works)
            XCTAssertEqual(inner.closes, closes ? 1 : 0, story)
            if !closes {
                XCTAssertTrue(sessions.holds(id), story)
                XCTAssertFalse(installed.windowShouldClose(window), story)
                await installed.review?.value
                XCTAssertEqual(answers.asked.count, 2, story)
            }
            sessions.endAll()
        }
    }

    // MARK: - Quitting

    /// A quit with no temporary book that has a question is held by nothing and shows nothing.
    @MainActor
    func testAQuitWithNothingToAskGoesOn() throws {
        let sessions = TemporaryBookSessions()
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let answers = Answers()
        let quit = TemporaryBookQuitReview(sessions: sessions, ask: answers.ask)
        XCTAssertFalse(quit.holdQuit {})
        sessions.closing = { .deleteSilently }
        sessions.noteChanged(id)
        XCTAssertFalse(quit.holdQuit {})
        XCTAssertEqual(answers.asked, [])
        sessions.endForTermination()
        XCTAssertFalse(sessions.holds(id))
    }

    /// Three open books, two of them changed: the quit asks about those two alone, in front of everything. Save to Library
    /// for one and Delete for the other let it go on once, with nothing left to ask, and nothing leaves the disk before the
    /// app ends.
    @MainActor
    func testAQuitGoesOnOnceEveryBookHasItsAnswer() async throws {
        let sessions = TemporaryBookSessions()
        let saver = SavesAndQuits()
        saver.stand(in: sessions)
        let ids = try ["Anchorage.txt", "Breakwater.txt", "Causeway.txt"].map { name in
            try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note(name))))
        }
        let folder = try XCTUnwrap(sessions.library(ofBook: ids[1])?.home.directory)
        for id in ids.prefix(2) { sessions.noteChanged(id) }
        let answers = Answers(.save, .delete)
        let quit = TemporaryBookQuitReview(sessions: sessions, ask: answers.ask)

        XCTAssertTrue(quit.holdQuit(then: saver.quit))
        XCTAssertTrue(quit.holdQuit(then: saver.quit), "a second Command-Q went past the question")
        await quit.review?.value
        XCTAssertEqual(answers.asked, ["Anchorage", "Breakwater"])
        XCTAssertEqual(answers.hadWindow, [false, false])
        XCTAssertEqual(saver.saves, [true], "a later Cancel would find the saved book's window gone")
        XCTAssertEqual(saver.quits, 1)
        XCTAssertTrue(isThere(folder), "a book went before the app ended")
        XCTAssertFalse(quit.holdQuit(then: saver.quit))
        sessions.endForTermination()
        XCTAssertEqual(sessions.bookIDs, [])
        XCTAssertFalse(isThere(folder))
    }

    /// Cancel for one book, or a save of it that fails, keeps TextMouth open with every book, the one whose answer was
    /// Delete included. So does a cancel that comes after the questions, as the guard's own question can have. The next quit
    /// asks about every book again.
    @MainActor
    func testACancelledQuitKeepsEveryBookAndAsksAgain() async throws {
        let sessions = TemporaryBookSessions()
        let saver = SavesAndQuits()
        saver.works = false
        saver.stand(in: sessions)
        let ids = try ["Anchorage.txt", "Breakwater.txt"].map { name in
            try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note(name))))
        }
        for id in ids { sessions.noteChanged(id) }
        let answers = Answers()
        let quit = TemporaryBookQuitReview(sessions: sessions, ask: answers.ask)

        for (number, second) in [TemporaryBookCloseChoice.cancel, .save].enumerated() {
            answers.add(.delete, second)
            XCTAssertTrue(quit.holdQuit(then: saver.quit))
            await quit.review?.value
            XCTAssertEqual(saver.quits, 0)
            XCTAssertEqual(answers.asked.count, (number + 1) * 2)
            XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), ids)
        }

        answers.add(.delete, .delete)
        XCTAssertTrue(quit.holdQuit(then: saver.quit))
        await quit.review?.value
        XCTAssertEqual(saver.quits, 1)
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        quit.quitWasCancelled()
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), ids)
        sessions.endAll()
    }

    /// A book that is being saved as TextMouth quits isn't asked about: the quit waits for the save and has its result,
    /// whatever the setting says.
    @MainActor
    func testAQuitWaitsForASaveUnderWay() async throws {
        for works in [true, false] {
            let sessions = TemporaryBookSessions()
            sessions.closing = { .deleteSilently }
            let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note("\(works).txt"))))
            let saver = SavesAndQuits()
            let (release, gate) = AsyncStream<Void>.makeStream()
            sessions.saver = { [unowned sessions] id in
                for await _ in release { break }
                if works { sessions.finishSaved(id) }
                return works
            }
            let answers = Answers()
            let quit = TemporaryBookQuitReview(sessions: sessions, ask: answers.ask)
            let saving = Task { await sessions.save(id, goesOn: true) }
            let underWay = await eventually { sessions.isSaving(id) }
            XCTAssertTrue(underWay)

            XCTAssertTrue(quit.holdQuit(then: saver.quit))
            // The system ends the session meanwhile, as it can at any moment: the book stays for the next start.
            sessions.endForTermination()
            XCTAssertTrue(sessions.holds(id))
            gate.yield()
            await quit.review?.value
            let isSaved = await saving.value
            XCTAssertEqual(isSaved, works)
            XCTAssertEqual(saver.quits, works ? 1 : 0)
            XCTAssertEqual(answers.asked, [])
            sessions.endAll()
        }
    }

    /// The app's quit asks the temporary books' question with the others that come before anything is flushed: a request is
    /// cancelled while the question is up, and the app is asked to quit again only once the answer lets it.
    @MainActor
    func testTheAppsQuitIsCancelledWhileTheQuestionHoldsIt() async throws {
        let sessions = TemporaryBookSessions()
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        sessions.noteChanged(id)
        let answers = Answers(.cancel, .delete)
        let requests = SavesAndQuits()
        let delegate = AppDelegate()
        delegate.requestTermination = { requests.quit() }
        delegate.temporaryBooks = TemporaryBookQuitReview(sessions: sessions, ask: answers.ask)
        for quits in 0...1 {
            XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
            await delegate.temporaryBooks.review?.value
            XCTAssertEqual(requests.quits, quits)
        }
        XCTAssertEqual(answers.asked.count, 2)
        sessions.endAll()
    }
}
