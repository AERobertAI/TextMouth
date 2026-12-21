import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// New from Text… on the iPhone (FR85): what its screen starts with, each of
/// the Mac's refusals in the Mac's words, when the screen opens and closes,
/// and the row that offers it in the Add to Library sheet. The book itself
/// is `PhoneNewFromTextImportTests`'s, in a library folder of its own.
/// Nothing here touches the library, the clipboard, or the network, or
/// makes a sound.
@MainActor
final class PhoneNewFromTextTests: XCTestCase {
    // MARK: - Fixtures

    /// A library with no services running and no book.
    private func emptyLibrary() -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// A hub whose screen is open, its book going in the folder at `folderPath`.
    private func hubShowingScreen(
        folderPath: String = "Notes", addsToReadingList: Bool = false
    ) throws -> (hub: PhoneNewFromTextHub, screen: PhoneNewFromTextModel) {
        let hub = PhoneNewFromTextHub()
        hub.request(folderPath: folderPath, addsToReadingList: addsToReadingList)
        hub.showRequested(in: emptyLibrary())
        waitForMainQueueTurn()
        return (hub, try XCTUnwrap(hub.model, "The screen never opened"))
    }

    /// A library whose launch found `draft` in `store`, offered it, and was
    /// answered Not Now.
    private func libraryLeavingForLater(_ draft: TextDraft, in store: TextDraftStore) async -> LibraryViewModel {
        store.write(draft) { if let error = $0 { XCTFail(error) } }
        let library = emptyLibrary()
        library.library.folders = [BookFolder(name: "Notes")]
        library.textDrafts.scan(in: library, store: store)
        let offered = await eventually(timeout: 5) { !library.importDecisions.isEmpty }
        XCTAssertTrue(offered, "The launch never offered the text")
        library.answerCurrentImportDecision(.cancel)
        return library
    }

    // MARK: - What the Screen Starts With

    /// The screen starts as the Mac's does: a title of "Paste" and the
    /// minute it opened, the author "Unknown", no text, and nothing refused.
    func testTheScreenStartsWithTheMacsTitleAndAuthor() throws {
        let opened = try XCTUnwrap(
            DateComponents(calendar: .current, year: 2026, month: 12, day: 13, hour: 4, minute: 30).date
        )

        let screen = PhoneNewFromTextModel(folderPath: "Notes", openedAt: opened)

        XCTAssertEqual(screen.title, "Paste 2026-12-13 04:30")
        XCTAssertEqual(screen.title, TextImportPolicy.defaultTitle(for: opened))
        XCTAssertEqual(screen.author, "Unknown")
        XCTAssertEqual(screen.text, "")
        XCTAssertEqual(screen.folderPath, "Notes")
        XCTAssertNil(screen.failureMessage)
    }

    /// The screen keeps the folder and the reading list choice of the place
    /// it was asked for at (FU64).
    func testTheScreenKeepsThePlaceItWasAskedForAt() throws {
        for addsToReadingList in [false, true] {
            let screen = try hubShowingScreen(folderPath: "Notes/Drafts", addsToReadingList: addsToReadingList).screen

            XCTAssertEqual(screen.folderPath, "Notes/Drafts")
            XCTAssertEqual(screen.addsToReadingList, addsToReadingList)
        }
    }

    // MARK: - The Refusals

    /// With no text, or only blanks, Add to Library is dimmed and its hint
    /// is the Mac's; with text it can be pressed and has no hint.
    func testAddToLibraryIsRefusedWithoutTextInTheMacsWords() {
        let screen = PhoneNewFromTextModel(folderPath: "")

        for blank in ["", "   ", "\n\t \n"] {
            screen.text = blank
            XCTAssertFalse(screen.canAdd, "Text of \(blank.debugDescription) could be added")
            XCTAssertEqual(screen.addHint, "Enter some text first.")
        }

        screen.text = "  One line.  "
        XCTAssertTrue(screen.canAdd)
        XCTAssertEqual(screen.addHint, "")
    }

    /// A clipboard with no text, or empty text, changes nothing: the Mac's
    /// sentence is shown and said once, and the text typed so far stays.
    func testAPasteWithNoTextIsRefusedInTheMacsWords() {
        let refusal = "The clipboard has no text to paste, so the text is unchanged. Copy some text, then paste again."
        let screen = PhoneNewFromTextModel(folderPath: "")
        screen.text = "Typed so far."

        for nothing in [nil, ""] as [String?] {
            // What the clipboard said, by the same rule the system's reading goes through.
            let contents = TextImportPolicy.ClipboardContents(hasStrings: false, string: nothing)
            screen.failureMessage = nil
            let before = VoiceOverAnnouncer.recordedAnnouncements.count

            screen.paste(contents)

            XCTAssertEqual(screen.text, "Typed so far.")
            XCTAssertEqual(screen.failureMessage, refusal)
            XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 1)
            XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.message, refusal)
        }
    }

    /// Text iOS holds but would not let TextMouth read (Don't Allow Paste) is
    /// no empty clipboard: its sentence says so and what lets a paste through,
    /// not "Copy some text", which a second try would meet with the same refusal.
    func testARefusedPasteSaysSoAndNotThatTheClipboardIsEmpty() {
        let screen = PhoneNewFromTextModel(folderPath: "")
        screen.text = "Typed so far."
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        screen.paste(TextImportPolicy.ClipboardContents(hasStrings: true, string: nil))

        let refusal = TextImportPolicy.clipboardRefusedAnnouncement
        XCTAssertEqual(screen.text, "Typed so far.")
        XCTAssertEqual(screen.failureMessage, refusal)
        XCTAssertFalse(refusal.contains("no text to paste"))
        XCTAssertFalse(refusal.contains("Copy some text"))
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before + 1)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.message, refusal)
    }

    /// A paste replaces the text, as on the Mac, clears the reason the
    /// paste before did nothing, and says nothing.
    func testAPasteReplacesTheTextAndClearsTheRefusal() {
        let screen = PhoneNewFromTextModel(folderPath: "")
        screen.text = "Typed so far."
        screen.paste(.empty)
        let before = VoiceOverAnnouncer.recordedAnnouncements.count

        screen.paste(.text("Pasted — with an é.\nSecond line."))

        XCTAssertEqual(screen.text, "Pasted — with an é.\nSecond line.")
        XCTAssertNil(screen.failureMessage)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.count, before)
    }

    // MARK: - Opening and Closing

    /// The screen opens once the Add to Library sheet has closed, once for
    /// each time it was chosen, for the folder the Library showed; before
    /// that, and after, nothing opens.
    func testTheScreenOpensOnceAfterItWasChosen() {
        let library = emptyLibrary()
        let hub = PhoneNewFromTextHub()

        hub.showRequested(in: library)
        waitForMainQueueTurn()
        XCTAssertNil(hub.model, "A screen opened that nobody chose")

        hub.request(folderPath: "Notes/Drafts", addsToReadingList: false)
        XCTAssertNil(hub.model, "The screen opened while the Add to Library sheet was still open")
        hub.showRequested(in: library)
        waitForMainQueueTurn()
        XCTAssertEqual(hub.model?.folderPath, "Notes/Drafts")

        hub.cancel()
        hub.showRequested(in: library)
        waitForMainQueueTurn()
        XCTAssertNil(hub.model, "The same choice opened the screen twice")
    }

    /// The screen remembers whether the Library showed the Reading List when
    /// New from Text… was chosen (FU64), for the book to be made with that
    /// answer once the screen has gone.
    func testTheScreenKeepsWhetherTheReadingListWasShown() throws {
        for adds in [true, false] {
            let hub = PhoneNewFromTextHub()
            hub.request(folderPath: "Notes", addsToReadingList: adds)
            hub.showRequested(in: emptyLibrary())
            waitForMainQueueTurn()
            XCTAssertEqual(hub.model?.addsToReadingList, adds)
        }
        XCTAssertFalse(PhoneNewFromTextModel(folderPath: "Notes").addsToReadingList, "A screen opened by hand joined the list")
    }

    /// Cancel closes the screen and makes no book, though text was typed.
    func testCancelClosesTheScreenAndMakesNoBook() throws {
        let library = emptyLibrary()
        let (hub, screen) = try hubShowingScreen()
        screen.text = "Text that is given up."

        hub.cancel()
        let madeABook = hub.screenClosed(in: library)

        XCTAssertNil(hub.model)
        // What the hub decided: the import it would start changes the library only later.
        XCTAssertFalse(madeABook, "Cancel made a book")
    }

    /// Cancel asks before discarding only when the text area holds text that
    /// would make a book; a changed title or author with no text closes at
    /// once. The question is the file editor's.
    func testCancelAsksOnlyWhenTheTextAreaHoldsText() {
        XCTAssertEqual(NewFromTextModel.discardTitle, "Discard your changes?")
        let screen = NewFromTextModel(folderPath: "Notes")
        screen.title = "Custom Title"
        screen.author = "A. Author"

        for blank in ["", "   ", "\n\t \n"] {
            screen.text = blank
            var closed = false
            XCTAssertFalse(screen.requestCancel { closed = true }, "Blank text \(blank.debugDescription) asked to discard")
            XCTAssertTrue(closed, "Blank text \(blank.debugDescription) did not close at once")
        }

        screen.text = "A line to keep."
        var closed = false
        XCTAssertTrue(screen.requestCancel { closed = true }, "Typed text was not asked about")
        XCTAssertFalse(closed, "Cancel closed without asking while text was typed")

        screen.text = "   "
        XCTAssertFalse(screen.requestCancel { closed = true })
        XCTAssertTrue(closed, "Clearing the text did not let Cancel close at once")
    }

    #if os(macOS)
    /// The Mac's question comes up in an alert when Escape presses Cancel
    /// over typed text. There Escape and Return both keep the text, and only
    /// Discard closes the screen (Q30). On GitHub only, since the alert opens
    /// on screen.
    func testOnlyDiscardGivesUpTheMacsText() throws {
        try TestMachine.skipUnlessGitHubRunner("Its alert opens on screen")
        let screen = NewFromTextModel(folderPath: "")
        screen.text = "A line to keep."
        var closings = 0
        let view = TextInputView(model: screen, onAdd: {}, onCancel: { closings += 1 })

        try withHostedView(
            view, size: NSSize(width: 600, height: 500), until: { !descendants(of: $0, as: NSTextView.self).isEmpty }
        ) { hostingView in
            let window = try XCTUnwrap(hostingView.window)
            window.orderFrontRegardless()
            /// Presses Cancel, once the view has taken the last answer, and
            /// returns what the question's alert shows.
            @MainActor func ask() throws -> NSView {
                settleHostedView(hostingView)
                XCTAssertTrue(pressKeyEquivalent(.escape, in: hostingView), "Escape did not press the screen's Cancel")
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet?.contentView != nil }, "Cancel asked nothing")
                return try XCTUnwrap(window.attachedSheet?.contentView)
            }

            for (name, key) in [("Escape", KeyEquivalent.escape), ("Return", KeyEquivalent.return)] {
                let question = try ask()
                let keys = descendants(of: question, as: NSButton.self).map { "\($0.title) \($0.keyEquivalent.debugDescription)" }
                _ = pressKey(key, in: question)
                XCTAssertTrue(waitUntil(timeout: 10) { window.attachedSheet == nil }, "\(name) left the question up: \(keys)")
                XCTAssertEqual(closings, 0, "\(name) gave the text up")
            }
            let question = try ask()
            let discard = descendants(of: question, as: NSButton.self).first { $0.title == AudioEditorWording.discardButton }
            try XCTUnwrap(discard, "The question has no Discard").performClick(nil)
            XCTAssertTrue(waitUntil(timeout: 10) { closings == 1 }, "Discard did not close the screen")
        }
        XCTAssertEqual(screen.text, "A line to keep.")
    }
    #endif

    /// Add to Library with no text does nothing: the screen stays, and its
    /// closing some other way afterwards makes no book.
    func testAddToLibraryWithoutTextLeavesTheScreenOpen() throws {
        let library = emptyLibrary()
        let (hub, screen) = try hubShowingScreen()
        screen.text = " \n "

        hub.add(screen)

        XCTAssertTrue(hub.model === screen, "The screen closed with no text to add")
        hub.cancel()
        XCTAssertFalse(hub.screenClosed(in: library), "A screen with no text made a book")
    }

    /// Add to Library with text closes the screen at once; the book is made
    /// only once the screen has gone (`PhoneNewFromTextImportTests`).
    func testAddToLibraryWithTextClosesTheScreen() throws {
        let (hub, screen) = try hubShowingScreen()
        screen.text = "One line."

        hub.add(screen)

        XCTAssertNil(hub.model)
    }

    /// A pause writes only the last edit. Backgrounding doesn't wait for
    /// the pause. An explicit Cancel also wins over a queued write.
    func testDraftPauseBackgroundAndCancel() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftPause"))
        let screen = NewFromTextModel(folderPath: "Notes", addsToReadingList: true)
        screen.watch(in: store)
        screen.title = "  Receipt  "
        screen.author = "R. Patel"
        screen.text = "one"
        screen.text = "two"
        store.drain()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(screen.draftID).path))
        let written = await eventually(timeout: 5) {
            FileManager.default.fileExists(atPath: store.file(screen.draftID).path)
        }
        XCTAssertTrue(written)
        let lifeCycle = PhoneLifeCycle()
        NewFromTextModel.install(on: lifeCycle)
        screen.text = "three\n"
        lifeCycle.sceneDidEnterBackground()
        let recovered = await store.recover()
        let draft = try XCTUnwrap(recovered.first)
        XCTAssertEqual(draft.title, screen.title)
        XCTAssertEqual(draft.author, screen.author)
        XCTAssertEqual(draft.text, screen.text)
        XCTAssertEqual(draft.folderPath, "Notes")
        XCTAssertTrue(draft.addsToReadingList)
        XCTAssertEqual(draft.restored(in: []).folderPath, "")
        screen.text = "four"
        screen.flush()
        screen.retire()
        screen.flush()
        let remaining = await store.recover()
        XCTAssertTrue(remaining.isEmpty)
    }

    /// No draft is kept of a text that is all blanks, whatever its title,
    /// and one kept of an earlier text goes: the next launch would offer to
    /// continue editing nothing.
    func testABlankTextKeepsNoDraft() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftBlank"))
        let screen = NewFromTextModel(folderPath: "")
        screen.watch(in: store)
        screen.title = "Minutes"
        let steps: [(text: String, kept: [String])] = [("", []), ("One line.", ["One line."]), (" \n", [])]
        for (text, kept) in steps {
            screen.text = text
            screen.flush()
            let drafts = await store.recover()
            XCTAssertEqual(drafts.map(\.text), kept)
        }
    }

    /// A full or unavailable local disk cannot be the only store for
    /// pending text. Retry the same revision when the disk returns.
    func testDraftWriteFailureKeepsMemoryUntilRetry() async throws {
        let folder = try makeSandboxDirectory("DraftRetry").appendingPathComponent("Blocked")
        try Data([1]).write(to: folder)
        let store = TextDraftStore(folder: folder)
        let editor = NewFromTextModel(folderPath: "")
        editor.watch(in: store)
        editor.text = "A retained line."
        editor.flush()
        let warned = await eventually(timeout: 5) { editor.draftFailure != nil }
        XCTAssertTrue(warned)
        XCTAssertEqual(editor.text, "A retained line.")
        try FileManager.default.removeItem(at: folder)
        editor.flush()
        let cleared = await eventually(timeout: 5) { editor.draftFailure == nil }
        XCTAssertTrue(cleared)
        let recovered = await store.recover()
        XCTAssertEqual(recovered.first?.text, editor.text)
    }

    /// The drafts are on this device alone, beside the recordings left
    /// behind and outside the library, so no sync, rebuild or comparison of
    /// libraries meets a text. A draft kept by one version of TextMouth must
    /// be found by the next, so its file and its keys stay as they are.
    func testDraftsStayOnThisDeviceAndAreFoundByTheNextVersion() async throws {
        XCTAssertEqual(MachineLocalPaths.textDrafts, MachineLocalPaths.root.appendingPathComponent("Text Drafts", isDirectory: true))
        XCTAssertFalse(MachineLocalPaths.textDrafts.path.hasPrefix(TextMouthPaths.root.path + "/"), "A library holds the drafts")

        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftFormat"))
        let name = "6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F"
        let file = store.file(try XCTUnwrap(UUID(uuidString: name)))
        XCTAssertEqual(file.lastPathComponent, "\(name).draft")
        let json = """
            {"version": 1, "id": "\(name)", "modified": 788400000, "title": "Minutes", "author": "R. Patel",
             "text": "Paid in full.", "folderPath": "Notes", "addsToReadingList": true}
            """
        try Data(json.utf8).write(to: file)
        let recovered = await store.recover()
        let draft = try XCTUnwrap(recovered.first)
        XCTAssertEqual(
            [draft.title, draft.author, draft.text, draft.folderPath], ["Minutes", "R. Patel", "Paid in full.", "Notes"]
        )
        XCTAssertTrue(draft.addsToReadingList)
    }

    /// A second editor has its own file. A newer version is not offered,
    /// overwritten or removed even if another draft is discarded.
    func testDraftVersionsAndIndependentEditors() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftVersions"))
        let first = TextDraft(title: "A", author: "", text: "A", folderPath: "", addsToReadingList: false)
        var second = first
        second.id = UUID()
        second.modified = first.modified.addingTimeInterval(1)
        var newer = first
        newer.version = 2
        newer.id = UUID()
        for draft in [first, second, newer] {
            store.write(draft) { if let error = $0 { XCTFail(error) } }
        }
        let recovered = await store.recover()
        XCTAssertEqual(recovered, [second, first])
        store.remove(first.id)
        let remaining = await store.recover()
        XCTAssertEqual(remaining, [second])
        let bytes = try Data(contentsOf: store.file(newer.id))
        XCTAssertEqual(try JSONDecoder().decode(TextDraft.self, from: bytes), newer)
    }

    /// Two windows ask for a scan. Only one question follows the existing
    /// import. Not Now changes no bytes, and the next launch reopens both
    /// editors in order without replacing an editor already on screen.
    func testOneRecoveryOfferAndTwoEditors() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftLaunch"))
        let first = TextDraft(title: "A", author: "", text: "A", folderPath: "Gone", addsToReadingList: false)
        var second = first
        second.id = UUID()
        second.title = "B"
        second.folderPath = "Notes"
        second.modified = first.modified.addingTimeInterval(1)
        for draft in [first, second] {
            store.write(draft) { if let error = $0 { XCTFail(error) } }
        }
        for answer in [ImportDecisionAnswer.cancel, .continueDrafts] {
            let library = emptyLibrary()
            library.library.folders = [BookFolder(name: "Notes")]
            let earlier = ImportDecision(
                kind: .transcriptionOffer(.init(bookID: UUID(), bookTitle: "Earlier", audioSeconds: nil)),
                request: ImportRequest()
            )
            library.ask(earlier)
            library.textDrafts.scan(in: library, store: store)
            library.textDrafts.scan(in: library, store: store)
            let offered = await eventually(timeout: 5) { library.importDecisions.waiting.count == 2 }
            XCTAssertTrue(offered)
            XCTAssertEqual(library.importDecisions.current?.id, earlier.id)
            library.answerCurrentImportDecision(.cancel)
            let question = try XCTUnwrap(library.importDecisions.current)
            let words = try XCTUnwrap(library.currentImportDecisionWording)
            let phone = try XCTUnwrap(PhoneImportQuestion(decision: question, wording: words))
            XCTAssertEqual(phone.message, "Continue editing your unsaved text?")
            XCTAssertEqual(phone.choices.map { $0.answer(folderName: "") }, [.continueDrafts, .cancel])
            XCTAssertNil(PhoneImportQuestion.automaticAnswer(for: question.kind))
            library.answerCurrentImportDecision(answer)
            XCTAssertTrue(library.importDecisions.isEmpty)
            let hub = PhoneNewFromTextHub()
            library.textDrafts.present(in: hub, of: library)
            if answer == .cancel {
                XCTAssertNil(hub.model)
            } else {
                XCTAssertEqual(hub.model?.draftID, second.id)
                XCTAssertEqual(hub.model?.folderPath, "Notes")
                library.textDrafts.present(in: hub, of: library)
                XCTAssertEqual(hub.model?.draftID, second.id)
                hub.model = nil
                hub.screenClosed(in: library)
                library.textDrafts.present(in: hub, of: library)
                XCTAssertEqual(hub.model?.draftID, first.id)
                XCTAssertEqual(hub.model?.folderPath, "")
            }
            let unchanged = await store.recover()
            XCTAssertEqual(unchanged, [second, first])
        }
    }

    /// New from Text offers a text again that Not Now left for later (Q30),
    /// before the empty screen it was chosen for: Not Now then opens that
    /// screen, and Continue opens the text in its place. Chosen while the
    /// question waits, as from another window, or once the text was
    /// continued, New from Text opens at once. No answer removes the text.
    /// A text typed since is never offered: another window may have it open.
    func testNewFromTextOffersAgainWhatNotNowLeft() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftAgain"))
        let draft = TextDraft(title: "A", author: "", text: "A", folderPath: "Notes", addsToReadingList: false)
        let library = await libraryLeavingForLater(draft, in: store)
        let typedSince = TextDraft(title: "B", author: "", text: "B", folderPath: "Notes", addsToReadingList: false)
        store.write(typedSince) { if let error = $0 { XCTFail(error) } }
        let hub = PhoneNewFromTextHub()
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: hub, of: library) }
        defer { token.cancel() }
        XCTAssertEqual(
            ImportDecisionChoiceWording.laterDrafts.hint,
            "Asks again when you choose New from Text, and next time TextMouth opens."
        )

        let answers: [(folder: String, answer: ImportDecisionAnswer)] = [("First", .cancel), ("Second", .continueDrafts)]
        for (folder, answer) in answers {
            hub.request(folderPath: folder, addsToReadingList: true)
            hub.showRequested(in: library)
            let asked = await eventually(timeout: 5) { !library.importDecisions.isEmpty }
            XCTAssertTrue(asked, "New from Text did not offer the text")
            XCTAssertNil(hub.model, "The empty screen opened under the question")

            hub.request(folderPath: "Beside", addsToReadingList: false)
            hub.showRequested(in: library)
            let openedBeside = await eventually(timeout: 5) { hub.model?.folderPath == "Beside" }
            XCTAssertTrue(openedBeside, "New from Text did not open while the question waited")
            XCTAssertEqual(library.importDecisions.waiting.count, 1, "The text was offered twice at once")
            hub.cancel()
            hub.screenClosed(in: library)

            library.answerCurrentImportDecision(answer)
            let opened = await eventually(timeout: 5) { hub.model != nil }
            XCTAssertTrue(opened, "Nothing opened after the answer")
            if answer == .continueDrafts {
                XCTAssertEqual(hub.model?.draftID, draft.id)
                XCTAssertEqual(hub.model?.text, "A")
            } else {
                XCTAssertEqual(hub.model?.folderPath, folder)
                XCTAssertEqual(hub.model?.addsToReadingList, true)
                XCTAssertEqual(hub.model?.text, "")
            }
            hub.cancel()
            hub.screenClosed(in: library)
            library.textDrafts.present(in: hub, of: library)
            XCTAssertNil(hub.model, "A second screen followed the first")
        }

        hub.request(folderPath: "Third", addsToReadingList: false)
        hub.showRequested(in: library)
        let openedAtOnce = await eventually(timeout: 5) { hub.model?.folderPath == "Third" }
        XCTAssertTrue(openedAtOnce, "A text already continued was offered again")
        XCTAssertTrue(library.importDecisions.isEmpty)
        let kept = await store.recover()
        XCTAssertEqual(kept, [typedSince, draft])
    }

    #if os(macOS)
    /// New from Text never waits for another Library window, where it would
    /// seem to do nothing (Q30): while the screen that Not Now opened there
    /// is up, or a question is asked there, it opens at once. The text left
    /// for later is offered again once neither is.
    func testNewFromTextWaitsForNoOtherWindow() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftWindows"))
        let draft = TextDraft(title: "A", author: "", text: "A", folderPath: "Notes", addsToReadingList: false)
        let library = await libraryLeavingForLater(draft, in: store)
        let (here, there) = (NewFromTextHub(), NewFromTextHub())
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: there, of: library) }
        defer { token.cancel() }
        /// Chooses New from Text in the window of `hub`.
        @MainActor func choose(in hub: NewFromTextHub) {
            hub.request(folderPath: "Notes", addsToReadingList: false)
            hub.showRequested(in: library)
        }
        /// Chooses it here, where it must open at once, and closes the screen.
        @MainActor func expectItToOpenHere(beside what: String, questions: Int) async {
            choose(in: here)
            let opened = await eventually(timeout: 5) { here.model != nil }
            XCTAssertTrue(opened, "New from Text waited for \(what) in the other window")
            XCTAssertEqual(library.importDecisions.waiting.count, questions, "The text was offered behind \(what)")
            here.cancel()
            here.screenClosed(in: library)
        }

        choose(in: there)
        let asked = await eventually(timeout: 5) { !library.importDecisions.isEmpty }
        XCTAssertTrue(asked, "New from Text did not offer the text")
        library.answerCurrentImportDecision(.cancel)
        await expectItToOpenHere(beside: "the screen about to open", questions: 0)
        let openedThere = await eventually(timeout: 5) { there.model != nil }
        XCTAssertTrue(openedThere, "Not Now opened no screen")
        await expectItToOpenHere(beside: "the screen", questions: 0)
        there.cancel()
        there.screenClosed(in: library)

        library.ask(ImportDecision(
            kind: .transcriptionOffer(.init(bookID: UUID(), bookTitle: "Earlier", audioSeconds: nil)), request: ImportRequest()
        ))
        await expectItToOpenHere(beside: "a question", questions: 1)
        library.answerCurrentImportDecision(.cancel)

        choose(in: here)
        let offeredAgain = await eventually(timeout: 5) { !library.importDecisions.isEmpty }
        XCTAssertTrue(offeredAgain, "The text was forgotten")
        XCTAssertNil(here.model)
    }
    #endif

    /// A text left for later that is gone since, as when another copy of
    /// TextMouth discarded it, is not offered: New from Text opens at once.
    func testNewFromTextOffersNoTextThatIsGone() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftGone"))
        let draft = TextDraft(title: "A", author: "", text: "A", folderPath: "Notes", addsToReadingList: false)
        let library = await libraryLeavingForLater(draft, in: store)
        store.remove(draft.id)

        let hub = PhoneNewFromTextHub()
        hub.request(folderPath: "Notes", addsToReadingList: false)
        hub.showRequested(in: library)
        let opened = await eventually(timeout: 5) { hub.model != nil }
        XCTAssertTrue(opened, "The screen never opened")
        XCTAssertEqual(hub.model?.text, "")
        XCTAssertTrue(library.importDecisions.isEmpty, "A text that is gone was offered")
    }

    /// While the library can't be reached, as on a drive that isn't
    /// connected, its folders aren't known and every text would be offered
    /// for the Library Root. The one offer comes once the library is there.
    func testUnsavedTextIsOfferedOnceTheLibraryIsThere() async throws {
        let store = TextDraftStore(folder: try makeSandboxDirectory("TextDraftAway"))
        let draft = TextDraft(title: "A", author: "", text: "A", folderPath: "Notes", addsToReadingList: false)
        store.write(draft) { if let error = $0 { XCTFail(error) } }
        let recovery = TextDraftRecovery()
        let away = emptyLibrary()
        away.noteDataDirectoryUnavailable(.folderMissing(folder: "Absent"))

        recovery.scan(in: away, store: store)
        let offeredTooSoon = await eventually(timeout: 1) { !away.importDecisions.isEmpty }
        XCTAssertFalse(offeredTooSoon)

        let there = emptyLibrary()
        recovery.scan(in: there, store: store)
        let offered = await eventually(timeout: 5) { !there.importDecisions.isEmpty }
        XCTAssertTrue(offered, "The text was never offered")
    }

    /// An editor whose book failed while TextMouth was away comes back with
    /// the listener. Until then nothing keeps looking for its turn, since a
    /// book playing in the background can keep TextMouth running for hours.
    func testAnEditorComesBackWithTheListener() async throws {
        let library = emptyLibrary()
        let center = NotificationCenter()
        library.observeTheListenersPlace(in: center)
        var looks = 0
        library.listenerPlace = { looks += 1; return .away }
        let hub = PhoneNewFromTextHub()
        let token = library.textDrafts.ready.sink { _ in library.textDrafts.present(in: hub, of: library) }
        defer { token.cancel() }
        let editor = NewFromTextModel(folderPath: "")

        library.textDrafts.reopen(editor, from: nil, in: library)
        let looked = await eventually(timeout: 5) { looks > 0 }
        XCTAssertTrue(looked)
        // Another look would follow the first by 0.6 seconds.
        let firstLooks = looks
        let goesOnLooking = await eventually(timeout: 1.5) { looks > firstLooks }
        XCTAssertFalse(goesOnLooking, "It looks for a turn nobody can give it")
        XCTAssertNil(hub.model)

        library.listenerPlace = { .library }
        center.post(name: ListenerPlace.arrivalNotification, object: nil)
        let isBack = await eventually(timeout: 5) { hub.model === editor }
        XCTAssertTrue(isBack, "The editor never came back")
    }

    // MARK: - The Add to Library Sheet

    /// The Mac lists New from Text… third, after Import Folder… and before
    /// New Recording…, with its summary; the phone's sheet takes its row's
    /// words from that same choice.
    func testTheMacOffersNewFromTextThird() {
        let titles = AddToLibraryChoice.allCases.map(\.title)

        XCTAssertEqual(Array(titles.prefix(4)), ["Open Book…", "Import Folder…", "New from Text…", "New Recording…"])
        XCTAssertEqual(AddToLibraryChoice.newFromText.summary, "Makes a book from text you paste or type.")
    }

    /// The phone's Add to Library sheet offers New from Text… in the Mac's
    /// place, between Import Folder… and New Recording…, and its row asks the
    /// hub for the screen; read from the sheet's source, since the Mac's test
    /// host cannot draw an iPhone view (the order on the screen is
    /// `NewFromTextUITests`'s, on GitHub).
    func testThePhonesSheetOffersNewFromTextInTheMacsPlace() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let importFolder = try XCTUnwrap(source.range(of: "row(for: .importFolder, mode: .folder)\n"))
        let newFromText = try XCTUnwrap(source.range(of: "                    newFromTextRow\n"))
        let newRecording = try XCTUnwrap(source.range(of: "                    newRecordingRow\n"))

        XCTAssertLessThan(importFolder.lowerBound, newFromText.lowerBound)
        XCTAssertLessThan(newFromText.lowerBound, newRecording.lowerBound)
        // A touch and a key both go through choose(_:), which asks the hub.
        XCTAssertTrue(source.contains("row(for: .newFromText) { choose(.newFromText) }"))
        XCTAssertTrue(source.contains("case .newFromText:\n            PhoneNewFromTextHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)"))
    }

    /// Every way the phone's Add to Library sheet adds a book hands on both
    /// halves of the request, the folder and whether the Reading List was
    /// shown (FU64): the files the picker returns, New from Text…, and Add from
    /// URL…; read from the sheet's source, as the Mac's test host cannot draw
    /// an iPhone view.
    func testEveryWayTheSheetAddsABookCarriesTheReadingListAnswer() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift")
        let source = try String(contentsOf: file, encoding: .utf8)

        XCTAssertTrue(source.contains("copier.addPicked(urls, for: request)"))
        XCTAssertTrue(source.contains("PhoneAddFromURLHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)"))
        XCTAssertFalse(source.contains("toFolder: folderPath"), "A way of adding a book names the folder alone")
    }
}
