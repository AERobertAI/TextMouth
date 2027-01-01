import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The unsaved changes of the iPhone's editor, kept on the device so that
/// iOS ending TextMouth in the background loses none of them (FR84's
/// review): a draft is written a little after a change and at once as the
/// app goes to the background; the next editor on the same text opens on
/// it and says so; Save taken and Discard remove it, and a refused save
/// keeps it.
///
/// The drafts live in a folder of the test's own, and every document is
/// the test's own: nothing of a library is read, and nothing is spoken.
@MainActor
final class PhoneFileEditorDraftsTests: XCTestCase {
    // MARK: - Fixtures

    /// The wait between a change and its draft, held until the test lets it
    /// go, so no test sleeps.
    @MainActor
    private final class Gate {
        /// How many waits began.
        private(set) var waits = 0
        /// The waits not yet let go.
        private var waiting: [CheckedContinuation<Void, Never>] = []

        /// Holds the caller until `open()`.
        func hold() async {
            waits += 1
            await withCheckedContinuation { waiting.append($0) }
        }

        /// Lets every wait go.
        func open() {
            let held = waiting
            waiting = []
            held.forEach { $0.resume() }
        }
    }

    /// What a test's editor was asked, and what its text view holds.
    @MainActor
    private final class Desk {
        /// The text view's text, which the model asks for.
        var text: String?
        /// The texts handed to the document's save, oldest first.
        var saved: [String] = []
        /// What the next save comes to.
        var outcome: PhoneFileEditorSaveOutcome = .saved(announcement: nil)
        /// How often the editor closed.
        var closings = 0
    }

    /// The saved text every document here opens with.
    private static let savedText = "The pilot boat ties up at the slip."
    /// An edit of it.
    private static let editedText = "The pilot boat ties up at the slip. The gulls argue over the net shed."

    /// Drafts kept in a folder of this test's own.
    private func makeDrafts() throws -> PhoneFileEditorDrafts {
        let folder = try makeSandboxDirectory("Phone Editor Drafts")
        return PhoneFileEditorDrafts(folder: { folder })
    }

    /// A document of `kind` holding `text`, whose saves go to `desk`.
    private func document(_ kind: PhoneFileEditorDocument.Kind, text: String = savedText, notice: String? = nil, desk: Desk) -> PhoneFileEditorDocument {
        PhoneFileEditorDocument(
            kind: kind,
            title: "Text of Harbour Pilots",
            text: text,
            notice: notice,
            save: { text in
                desk.saved.append(text)
                return desk.outcome
            },
            close: {}
        )
    }

    /// An editor on a document of `kind` that keeps its changes in `drafts`
    /// after `gate`'s wait, and reads its text from `desk`.
    private func makeModel(
        _ kind: PhoneFileEditorDocument.Kind,
        drafts: PhoneFileEditorDrafts,
        gate: Gate,
        desk: Desk
    ) -> PhoneFileEditorModel {
        let model = PhoneFileEditorModel(
            document: document(kind, desk: desk),
            drafts: drafts,
            waitToKeepDraft: { await gate.hold() },
            announce: { _ in },
            finished: { _, _ in desk.closings += 1 }
        )
        model.currentText = { desk.text }
        return model
    }

    /// The text of the draft file of `kind`, read from the disk as it is
    /// now; nil when there is none.
    private func textOnDisk(of kind: PhoneFileEditorDocument.Kind, in drafts: PhoneFileEditorDrafts) -> String? {
        try? String(contentsOf: drafts.textURL(for: kind), encoding: .utf8)
    }

    // MARK: - The Store

    /// A draft kept is read back with the digest it was kept with; each
    /// kind has its own, a book's text apart from the same book's manifest;
    /// and one removed is gone while the others stay.
    func testADraftIsKeptReadBackAndRemovedForItsOwnKind() async throws {
        let drafts = try makeDrafts()
        let bookID = UUID()

        drafts.keep("text draft", openedDigest: "a1", for: .bookText(bookID))
        drafts.keep("manifest draft", openedDigest: "b2", for: .manifest(bookID))
        drafts.keep("lines draft", openedDigest: "c3", for: .interfaceText)

        let text = await drafts.draft(for: .bookText(bookID))
        let manifest = await drafts.draft(for: .manifest(bookID))
        let lines = await drafts.draft(for: .interfaceText)
        XCTAssertEqual(text, PhoneFileEditorDraft(text: "text draft", openedDigest: "a1"))
        XCTAssertEqual(manifest, PhoneFileEditorDraft(text: "manifest draft", openedDigest: "b2"))
        XCTAssertEqual(lines, PhoneFileEditorDraft(text: "lines draft", openedDigest: "c3"))
        let other = await drafts.draft(for: .bookText(UUID()))
        XCTAssertNil(other, "another book's draft was found")

        drafts.remove(.bookText(bookID))

        let removed = await drafts.draft(for: .bookText(bookID))
        let kept = await drafts.draft(for: .manifest(bookID))
        XCTAssertNil(removed)
        XCTAssertEqual(kept?.text, "manifest draft")
    }

    /// A later draft replaces an earlier one, and a removal asked after a
    /// write wins over it: the store does what it is asked in order.
    func testWritesAndRemovalsHappenInTheOrderAsked() async throws {
        let drafts = try makeDrafts()

        drafts.keep("first", openedDigest: "a1", for: .interfaceText)
        drafts.keep("second", openedDigest: "a1", for: .interfaceText)
        let second = await drafts.draft(for: .interfaceText)
        XCTAssertEqual(second?.text, "second")

        drafts.keep("third", openedDigest: "a1", for: .interfaceText)
        drafts.remove(.interfaceText)
        let gone = await drafts.draft(for: .interfaceText)
        XCTAssertNil(gone, "a write asked before the removal outlived it")
    }

    /// The drafts' folder and files are named as before: a draft kept by
    /// one version of TextMouth must be found by the next, or an update of
    /// the app loses the unsaved changes the draft was kept for.
    func testTheDraftsFolderAndFilesAreNamedAsBefore() throws {
        XCTAssertEqual(MachineLocalPaths.editorDrafts.lastPathComponent, "Editor Drafts")
        XCTAssertEqual(MachineLocalPaths.editorDrafts.deletingLastPathComponent(), MachineLocalPaths.root, "the drafts left this device's own folder")
        let bookID = try XCTUnwrap(UUID(uuidString: "6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F"))
        XCTAssertEqual(PhoneFileEditorDrafts.fileName(for: .bookText(bookID)), "text-6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F")
        XCTAssertEqual(PhoneFileEditorDrafts.fileName(for: .manifest(bookID)), "manifest-6F1C2D3E-4A5B-4C6D-8E9F-0A1B2C3D4E5F")
        XCTAssertEqual(PhoneFileEditorDrafts.fileName(for: .interfaceText), "interface-text")
        XCTAssertEqual(PhoneFileEditorDrafts.fileName(for: .cleanupRules), "cleanup-rules")
        let drafts = try makeDrafts()
        XCTAssertEqual(drafts.textURL(for: .interfaceText).lastPathComponent, "interface-text.txt")
        // The text is the file's whole content, as UTF-8, and the digest beside it is plain text too.
        drafts.keepNow(Self.editedText, openedDigest: "a1b2", for: .interfaceText)
        XCTAssertEqual(try Data(contentsOf: drafts.textURL(for: .interfaceText)), Data(Self.editedText.utf8))
        let beside = drafts.textURL(for: .interfaceText).deletingPathExtension().appendingPathExtension("opened")
        XCTAssertEqual(try String(contentsOf: beside, encoding: .utf8), "a1b2")
    }

    /// Simulate a full disk at the text replacement. Reopen through a new
    /// store after each batch, checking the words and the warning's origin
    /// against the last successful action for each independent draft. A
    /// failure keeps the earlier words, but not beside another baseline.
    func testInterruptedDraftWritesKeepTheEarlierWordsAndNoOtherBaseline() async throws {
        let directory = try makeSandboxDirectory("Draft write failures")
        let book = UUID()
        let kinds: [PhoneFileEditorDocument.Kind] = [.bookText(book), .manifest(book), .interfaceText, .cleanupRules]
        var expected: [String: PhoneFileEditorDraft] = [:]
        var random = SeededGenerator(state: 484)
        for batch in 0..<32 {
            let drafts = PhoneFileEditorDrafts(writeFile: { data, url in
                if url.pathExtension == "txt", data.starts(with: "full".utf8) { throw CocoaError(.fileWriteOutOfSpace) }
                try SavedFile.write(data, to: url)
            }, folder: { directory })
            for step in 0..<6 {
                let kind = try XCTUnwrap(kinds.randomElement(using: &random))
                let name = PhoneFileEditorDrafts.fileName(for: kind)
                // Within one edit, the baseline stays what it was.
                let same = Bool.random(using: &random) ? expected[name]?.openedDigest : nil
                let baseline = same ?? "before \(batch)-\(step)"
                let text = "draft \(batch)-\(step) é"
                switch random.next() % 5 {
                case 0:
                    let suspending = Bool.random(using: &random)
                    drafts.remove(kind, waiting: suspending)
                    if suspending { XCTAssertNil(textOnDisk(of: kind, in: drafts), "Before suspension in batch \(batch)") }
                    expected[name] = nil
                case 1:
                    drafts.keep("full " + text, openedDigest: baseline, for: kind)
                    if let kept = expected[name], kept.openedDigest != baseline {
                        expected[name] = PhoneFileEditorDraft(text: kept.text, openedDigest: nil)
                    }
                case 2:
                    drafts.keepNow(text, openedDigest: baseline, for: kind)
                    expected[name] = PhoneFileEditorDraft(text: text, openedDigest: baseline)
                default:
                    drafts.keep(text, openedDigest: baseline, for: kind)
                    expected[name] = PhoneFileEditorDraft(text: text, openedDigest: baseline)
                }
            }
            // Wait behind all writes before simulating a relaunch.
            _ = await drafts.hasDraft(for: .cleanupRules)
            let reopened = PhoneFileEditorDrafts(folder: { directory })
            for kind in kinds {
                let actual = await reopened.draft(for: kind)
                let name = PhoneFileEditorDrafts.fileName(for: kind)
                XCTAssertEqual(actual, expected[name], "Batch \(batch), \(name)")
            }
        }
    }

    /// A failed automatic write is visible and spoken once. It does not
    /// take the changed-file warning or the earlier draft away.
    func testFullDiskIsReportedUntilTheNextSuccessfulDraft() async throws {
        let directory = try makeSandboxDirectory("Draft retry")
        let drafts = PhoneFileEditorDrafts(writeFile: { data, url in
            if data == Data("full".utf8) { throw CocoaError(.fileWriteOutOfSpace) }
            try SavedFile.write(data, to: url)
        }, folder: { directory })
        let desk = Desk()
        let hub = makeHub(drafts: drafts)
        var heard: [String] = []
        hub.announce = { heard.append($0) }
        drafts.keep(Self.editedText, openedDigest: "older", for: .interfaceText)
        await hub.open(from: .settings) { .success(self.document(.interfaceText, desk: desk)) }
        let model = try XCTUnwrap(hub.screen)
        let warning = try XCTUnwrap(model.notice)
        model.currentText = { desk.text }
        desk.text = "full"
        hub.keepDraftNow()
        hub.keepDraftNow()
        XCTAssertEqual(heard.count, 1)
        XCTAssertTrue(try XCTUnwrap(model.notice).contains(TextInputWording.draftFailed))
        XCTAssertTrue(try XCTUnwrap(model.notice).contains(warning))
        XCTAssertEqual(textOnDisk(of: .interfaceText, in: drafts), Self.editedText)
        desk.text = "Fits"
        hub.keepDraftNow()
        XCTAssertEqual(model.notice, warning)
        XCTAssertEqual(textOnDisk(of: .interfaceText, in: drafts), desk.text)
    }

    /// The text fit but the baseline did not. A previous baseline equal
    /// to today's saved text must not make the new edit look safe to apply.
    /// A second suspension must not silently adopt that saved text either.
    func testMissingBaselineWarnsAcrossRelaunchesWithAndWithoutAnEarlierDraft() async throws {
        for earlier in [false, true] {
            let directory = try makeSandboxDirectory("Draft baseline")
            let kind = PhoneFileEditorDocument.Kind.interfaceText
            if earlier {
                let old = PhoneFileEditorDrafts(folder: { directory })
                XCTAssertNil(old.keepNow("Prior", openedDigest: PhoneFileEditorDrafts.digest(of: Self.savedText), for: kind))
            }
            let interrupted = PhoneFileEditorDrafts(writeFile: { data, url in
                if url.pathExtension == "opened" { throw CocoaError(.fileWriteOutOfSpace) }
                try SavedFile.write(data, to: url)
            }, folder: { directory })
            XCTAssertNotNil(interrupted.keepNow(Self.editedText, openedDigest: "another baseline", for: kind))

            for _ in 0..<2 {
                let drafts = PhoneFileEditorDrafts(folder: { directory })
                let hub = makeHub(drafts: drafts)
                await hub.open(from: .settings) { .success(self.document(kind, desk: Desk())) }
                let model = try XCTUnwrap(hub.screen)
                XCTAssertEqual(model.openingText, Self.editedText)
                XCTAssertTrue(try XCTUnwrap(model.notice).contains(PhoneFileEditorWording.draftUnknownBaseline))
                model.currentText = { Self.editedText }
                hub.keepDraftNow()
                let kept = await drafts.draft(for: kind)
                XCTAssertEqual(kept, PhoneFileEditorDraft(text: Self.editedText, openedDigest: nil))
            }
        }
    }

    /// A damaged draft is still the person's only copy. Opening, leaving
    /// or sharing it must not replace it with the saved document.
    func testUndecodableDraftStillOffersItsExactBytes() async throws {
        let drafts = try makeDrafts()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let bytes = Data([0x61, 0x62, 0xc3])
        try bytes.write(to: drafts.textURL(for: kind))
        let hub = makeHub(drafts: drafts)
        await hub.open(from: .reader) { .success(self.document(kind, desk: Desk())) }
        let model = try XCTUnwrap(hub.screen)
        XCTAssertTrue(model.isRecoveringDraft)
        model.currentText = { Self.savedText }
        hub.keepDraftNow()
        let shares = KeptCopyShares(temporary: try makeSandboxDirectory("Undecodable copy"))
        let shared = await model.shareDraft(using: shares)
        let copy = try XCTUnwrap(shared)
        XCTAssertEqual(try Data(contentsOf: copy), bytes)
        shares.finish(copy)
        await model.cancel(text: Self.savedText)
        _ = await drafts.hasDraft(for: kind)
        XCTAssertEqual(try Data(contentsOf: drafts.textURL(for: kind)), bytes)
    }

    // MARK: - Keeping While Editing

    /// A change is kept after the wait, with the changes made meanwhile:
    /// a burst of changes asks for one wait and one draft, of the text as
    /// it is when the wait ends.
    func testAChangeIsKeptAfterTheWaitWithTheChangesMadeMeanwhile() async throws {
        let drafts = try makeDrafts()
        let gate = Gate()
        let desk = Desk()
        let model = makeModel(.interfaceText, drafts: drafts, gate: gate, desk: desk)

        desk.text = "The pilot boat ties up at the slip. T"
        model.textChanged()
        desk.text = "The pilot boat ties up at the slip. Th"
        model.textChanged()
        desk.text = Self.editedText
        model.textChanged()
        let began = await eventually(timeout: 5) { gate.waits == 1 }
        XCTAssertTrue(began, "no wait began")
        XCTAssertNil(textOnDisk(of: .interfaceText, in: drafts), "a draft was written before the wait ended")

        gate.open()

        let written = await eventually(timeout: 5) { self.textOnDisk(of: .interfaceText, in: drafts) == Self.editedText }
        XCTAssertTrue(written, "the draft never held the text: \(String(describing: textOnDisk(of: .interfaceText, in: drafts)))")
        XCTAssertEqual(gate.waits, 1, "a burst of changes asked for more than one write")
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertEqual(draft?.openedDigest, PhoneFileEditorDrafts.digest(of: Self.savedText))

        // A change after the draft was kept asks for another.
        desk.text = Self.editedText + " Late."
        model.textChanged()
        let beganAgain = await eventually(timeout: 5) { gate.waits == 2 }
        XCTAssertTrue(beganAgain, "a later change asked for no draft")
        gate.open()
        let rewritten = await eventually(timeout: 5) { self.textOnDisk(of: .interfaceText, in: drafts) == Self.editedText + " Late." }
        XCTAssertTrue(rewritten)
    }

    /// As TextMouth goes to the background the text is on the disk before
    /// the call returns, with no wait: iOS may end the app the moment after.
    func testGoingToTheBackgroundKeepsTheTextBeforeItReturns() throws {
        let drafts = try makeDrafts()
        let gate = Gate()
        let desk = Desk()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let model = makeModel(kind, drafts: drafts, gate: gate, desk: desk)
        desk.text = Self.editedText

        model.keepDraftNow()

        XCTAssertEqual(textOnDisk(of: kind, in: drafts), Self.editedText)
        XCTAssertEqual(gate.waits, 0)
    }

    /// The hub keeps the draft of the editor on screen, and does nothing
    /// with none.
    func testTheHubKeepsTheOpenEditorsTextAsTheAppGoesToTheBackground() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let hub = PhoneFileEditorHub()
        hub.drafts = drafts
        hub.announce = { _ in }
        hub.announceAfterClosing = { _ in }
        hub.keepDraftNow()
        await hub.open(from: .settings) { .success(self.document(.interfaceText, desk: desk)) }
        let screen = try XCTUnwrap(hub.screen)
        screen.currentText = { Self.editedText }

        hub.keepDraftNow()

        XCTAssertEqual(textOnDisk(of: .interfaceText, in: drafts), Self.editedText)
    }

    /// A text changed back to what is saved leaves nothing unsaved: the
    /// draft kept before is removed, and none is written.
    func testATextChangedBackToTheSavedTextLeavesNoDraft() async throws {
        let drafts = try makeDrafts()
        let gate = Gate()
        let desk = Desk()
        let model = makeModel(.interfaceText, drafts: drafts, gate: gate, desk: desk)
        desk.text = Self.editedText
        model.keepDraftNow()
        XCTAssertNotNil(textOnDisk(of: .interfaceText, in: drafts))

        desk.text = Self.savedText
        model.keepDraftNow()

        // A read through the store would wait for pending writes. iOS
        // may stop the app before any of those have run.
        XCTAssertNil(textOnDisk(of: .interfaceText, in: drafts), "Undo must reach disk before suspension")
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertNil(draft, "a draft of the saved text itself was left")
    }

    // MARK: - Closing

    /// The text view still takes keys while Save checks a restored draft.
    /// Even undoing back to the previous saved words is now an unsaved
    /// change, measured against the save just taken.
    func testTypingWhileSaveChecksABookKeepsTheNewerDraft() async throws {
        let drafts = try makeDrafts()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let desk = Desk()
        desk.text = Self.editedText
        let document = PhoneFileEditorDocument(
            kind: kind, title: "Logbook", text: Self.savedText,
            save: { text in
                desk.saved.append(text)
                desk.text = Self.savedText
                return .saved(announcement: BookTextEditWording.updated)
            },
            close: {}
        )
        var said: [String] = []
        let restored = PhoneFileEditorDraft(text: Self.editedText, openedDigest: "older")
        let model = PhoneFileEditorModel(document: document, draft: .editable(restored), drafts: drafts, announce: { said.append($0) },
                                         finished: { _, _ in desk.closings += 1 })
        model.currentText = { desk.text }
        await model.save(Self.editedText)
        XCTAssertFalse(model.isClosed)
        XCTAssertEqual(said, ["Some changes are not saved."])
        XCTAssertEqual(model.notice, said.first)
        let draft = await drafts.draft(for: kind)
        XCTAssertEqual(draft?.text, Self.savedText)
        XCTAssertEqual(draft?.openedDigest, PhoneFileEditorDrafts.digest(of: Self.editedText))
        await model.cancel(text: Self.savedText)
        XCTAssertTrue(model.isAskingToDiscard)
        model.isAskingToDiscard = false
        await model.save(Self.savedText)
        XCTAssertEqual(desk.saved, [Self.editedText, Self.savedText])
        XCTAssertEqual(desk.closings, 1)
        let gone = await drafts.draft(for: kind)
        XCTAssertNil(gone)
    }

    /// Save keeps the latest edit before checking it. A refusal must not
    /// replace a restored draft's baseline with the newer file's digest.
    func testBookSaveKeepsTheLatestDraftBeforeChecking() async throws {
        let drafts = try makeDrafts()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        drafts.keepNow("An older draft", openedDigest: "old", for: kind)
        let document = PhoneFileEditorDocument(
            kind: kind, title: "Logbook", text: Self.savedText,
            save: { text in
                XCTAssertEqual(self.textOnDisk(of: kind, in: drafts), text)
                return .refused("No chapter")
            },
            close: {}
        )
        let hub = makeHub(drafts: drafts)
        await hub.open(from: .reader) { .success(document) }
        let model = try XCTUnwrap(hub.screen)
        await model.save(Self.editedText)
        let draft = await drafts.draft(for: kind)
        XCTAssertEqual(draft?.text, Self.editedText)
        XCTAssertEqual(draft?.openedDigest, "old")
    }

    /// Settings, rules and manifests can be interrupted before the first
    /// timer tick too. A refused save must be available on the next launch.
    func testOtherEditorsKeepTheSubmittedTextBeforeValidation() async throws {
        let drafts = try makeDrafts()
        let kinds: [PhoneFileEditorDocument.Kind] = [.manifest(UUID()), .interfaceText, .cleanupRules]
        for kind in kinds {
            let desk = Desk()
            desk.outcome = .refused("Invalid line")
            let model = makeModel(kind, drafts: drafts, gate: Gate(), desk: desk)
            await model.save(Self.editedText)
            let draft = await drafts.draft(for: kind)
            XCTAssertEqual(draft?.text, Self.editedText)
            XCTAssertEqual(draft?.openedDigest, PhoneFileEditorDrafts.digest(of: Self.savedText))
        }
    }

    /// The disk can be too full for the safety copy, and still take the
    /// text itself. "Could not save the draft" would sound like a failed
    /// Save then. After a refusal it is so, and is said with the reason.
    func testAFailedSafetyCopyIsReportedOnlyWhenSaveIsRefused() async throws {
        let directory = try makeSandboxDirectory("No room for the copy")
        let drafts = PhoneFileEditorDrafts(writeFile: { _, _ in throw CocoaError(.fileWriteOutOfSpace) }, folder: { directory })
        for outcome in [PhoneFileEditorSaveOutcome.saved(announcement: "Updated."), .refused("Invalid line")] {
            let desk = Desk()
            desk.outcome = outcome
            var heard: [String] = []
            let model = PhoneFileEditorModel(document: document(.interfaceText, desk: desk), drafts: drafts,
                                             announce: { heard.append($0) }, finished: { _, _ in desk.closings += 1 })
            await model.save(Self.editedText)
            XCTAssertEqual(desk.saved, [Self.editedText])
            if desk.closings == 1 {
                XCTAssertEqual(heard, [])
            } else {
                XCTAssertEqual(heard.count, 2)
                XCTAssertEqual(heard.first?.hasPrefix(TextInputWording.draftFailed), true, heard.first ?? "nothing said")
                XCTAssertEqual(heard.last, "Invalid line")
                XCTAssertEqual(model.notice, SentenceWording.joined(heard))
            }
        }
    }

    /// A save taken removes the draft: its text is the saved text now.
    func testASaveTakenRemovesTheDraft() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let model = makeModel(.interfaceText, drafts: drafts, gate: Gate(), desk: desk)
        desk.text = Self.editedText
        model.keepDraftNow()

        await model.save(Self.editedText)

        XCTAssertEqual(desk.saved, [Self.editedText])
        XCTAssertEqual(desk.closings, 1)
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertNil(draft, "the draft outlived the save that took its text")
    }

    /// A refused save keeps the draft, and the editor: the text is still
    /// unsaved.
    func testARefusedSaveKeepsTheDraft() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        desk.outcome = .refused("Text not updated: it holds no chapter.")
        let model = makeModel(.interfaceText, drafts: drafts, gate: Gate(), desk: desk)
        desk.text = Self.editedText
        model.keepDraftNow()

        await model.save(Self.editedText)

        XCTAssertEqual(desk.closings, 0)
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertEqual(draft?.text, Self.editedText, "a refused save lost the draft")
    }

    /// Discard removes the draft with the changes, and a wait that ends
    /// after the editor closed writes nothing.
    func testDiscardRemovesTheDraftAndALateWaitWritesNothing() async throws {
        let drafts = try makeDrafts()
        let gate = Gate()
        let desk = Desk()
        let model = makeModel(.interfaceText, drafts: drafts, gate: gate, desk: desk)
        desk.text = Self.editedText
        model.keepDraftNow()
        model.textChanged()
        let began = await eventually(timeout: 5) { gate.waits == 1 }
        XCTAssertTrue(began)

        await model.cancel(text: Self.editedText)
        XCTAssertTrue(model.isAskingToDiscard, "Cancel asked nothing with a change")
        XCTAssertNotNil(textOnDisk(of: .interfaceText, in: drafts), "the question alone removed the draft")
        await model.discard()
        gate.open()
        // The wait's own turn of the main actor runs before the store is asked.
        await Task.yield()
        await Task.yield()

        XCTAssertEqual(desk.closings, 1)
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertNil(draft, "the draft outlived Discard")
        // Nothing can be kept once the editor has closed.
        model.keepDraftNow()
        XCTAssertNil(textOnDisk(of: .interfaceText, in: drafts))
    }

    /// Typing, the timer's writes, a full disk, suspensions, saves that take
    /// their time, and ends of the app, in any order. A suspension keeps the
    /// words on screen, even those of the saved text while a save may be
    /// replacing it, and they are there again once the app has ended. A save
    /// leaves the file with what it was given, or as it was. An editor that
    /// has closed leaves no draft.
    func testNoOrderOfSavesAndSuspensionsLosesTheWordsOnScreen() async throws {
        let directory = try makeSandboxDirectory("Editor orders")
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let timer = Gate(), saves = Gate(), isFull = OSAllocatedUnfairLock(initialState: false)
        var random = SeededGenerator(state: 484)
        var stored = "Saved", typed = ""
        /// Whether a suspension has kept the words on screen.
        var isSafe = false
        /// The save under way: what it was given, and whether it is to be taken.
        var saving: Task<Void, Never>?, given: String?, isTaken = false
        var hasEnded = OSAllocatedUnfairLock(initialState: false)
        var returns = 0, taken = 0

        /// An editor on the saved text, with the draft that is there.
        func open(_ drafts: PhoneFileEditorDrafts) async -> PhoneFileEditorModel {
            let hasEnded = hasEnded
            let document = PhoneFileEditorDocument(kind: kind, title: "Text", text: stored, save: { text in
                given = text
                await saves.hold()
                guard isTaken, !hasEnded.withLock({ $0 }) else { return .refused("No.") }
                stored = text
                return .saved(announcement: nil)
            }, close: {})
            let model = PhoneFileEditorModel(
                document: document, draft: await drafts.restoration(for: kind), drafts: drafts,
                waitToKeepDraft: { await timer.hold() }, announce: { _ in }, finished: { _, _ in }
            )
            typed = model.openingText
            model.currentText = { typed }
            (saving, given, isSafe) = (nil, nil, false)
            return model
        }
        /// Starts the app. What an ended launch still writes goes elsewhere.
        func launch() -> PhoneFileEditorDrafts {
            let isOver = OSAllocatedUnfairLock(initialState: false)
            hasEnded = isOver
            return PhoneFileEditorDrafts(writeFile: { data, url in
                if isFull.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
                try SavedFile.write(data, to: url)
            }, folder: { directory.appendingPathComponent(isOver.withLock { $0 } ? "ended" : "drafts") })
        }

        var drafts = launch()
        var model = await open(drafts)
        for step in 0..<1_500 {
            let place = "Step \(step)"
            switch random.next() % 12 {
            case 0...2:
                typed = try XCTUnwrap([stored, model.document.text, "Typed \(step)", "More \(step)"].randomElement(using: &random))
                isSafe = false
            case 3: model.textChanged()
            case 4: timer.open()
            case 5:
                let fills = random.next() % 3 == 0
                isFull.withLock { $0 = fills }
            case 6, 7:
                model.keepDraftNow()
                isSafe = isSafe || !isFull.withLock { $0 }
                guard isSafe else { break }
                let kept = await drafts.draft(for: kind)
                XCTAssertEqual(kept?.text ?? model.document.text, typed, place)
                XCTAssertTrue(kept != nil || saving == nil, place)
            case 8:
                // The app ends, and a save under way with it, perhaps just after that wrote the file.
                if saving != nil, let given, random.next() % 2 == 0 { stored = given }
                _ = await drafts.hasDraft(for: kind)
                hasEnded.withLock { $0 = true }
                saves.open()
                await saving?.value
                let last = isSafe ? typed : nil
                drafts = launch()
                model = await open(drafts)
                guard let last else { break }
                XCTAssertEqual(typed, last, place)
                returns += 1
            case 9...10 where saving == nil:
                let editor = model, text = typed
                given = nil
                saving = Task { await editor.save(text) }
                let began = await eventually(timeout: 5) { given != nil || editor.isClosed }
                XCTAssertTrue(began, place)
            case 9...10:
                let before = stored
                isTaken = random.next() % 2 == 0
                saves.open()
                await saving?.value
                saving = nil
                XCTAssertEqual(stored, isTaken ? given : before, place)
                XCTAssertEqual(model.isClosed, isTaken && typed == given, place)
                taken += isTaken ? 1 : 0
            default:
                guard saving == nil else { break }
                await model.cancel(text: typed)
                await model.discard()
                XCTAssertTrue(model.isClosed, place)
            }
            guard model.isClosed else { continue }
            let isLeft = await drafts.hasDraft(for: kind)
            XCTAssertFalse(isLeft, place)
            model = await open(drafts)
            XCTAssertEqual(typed, stored, place)
        }
        XCTAssertGreaterThan(min(returns, taken), 10)
        timer.open()
        saves.open()
        await saving?.value
    }

    // MARK: - Opening on a Draft

    /// A hub of the test's own that keeps its drafts in `drafts`.
    private func makeHub(drafts: PhoneFileEditorDrafts) -> PhoneFileEditorHub {
        let hub = PhoneFileEditorHub()
        hub.drafts = drafts
        hub.announce = { _ in }
        hub.announceAfterClosing = { _ in }
        return hub
    }

    /// A refusal must offer only the right file. An empty draft still
    /// represents the person's edit, even without any saved text to compare.
    func testUnavailableFileOffersOnlyItsOwnDraftIncludingAnEmptyEdit() async throws {
        let drafts = try makeDrafts()
        let hub = makeHub(drafts: drafts)
        let bookID = UUID()
        let failure = PhoneFileEditorRefusal("File unavailable.")
        let source = PhoneFileEditorDocument.DraftSource(kind: .manifest(bookID), title: "Manifest")
        drafts.keep("Text", openedDigest: "a", for: .bookText(bookID))
        var refusals: [String] = []
        let absent = await hub.open(from: .reader, recovering: source, onRefusal: { refusals.append($0) }) { .failure(failure) }
        XCTAssertFalse(absent)
        XCTAssertEqual(refusals, [failure.message])

        drafts.keep("", openedDigest: "b", for: source.kind)
        await hub.open(from: .reader, recovering: source) { .failure(failure) }
        let model = try XCTUnwrap(hub.screen)
        XCTAssertTrue(model.isRecoveringDraft)
        model.currentText = { "Unrelated" }
        hub.keepDraftNow()
        await model.save("Unrelated")
        await model.cancel(text: "")
        let kept = await drafts.draft(for: source.kind)
        XCTAssertEqual(kept, PhoneFileEditorDraft(text: "", openedDigest: "b"))

        hub.isCleanUpSheetOpen = true
        drafts.keep("Rule", openedDigest: "c", for: .cleanupRules)
        let refusal = await hub.editCleanupRules { .failure(failure) }
        XCTAssertNil(refusal)
        let rules = try XCTUnwrap(hub.screen(overCleanUpSheet: true))
        XCTAssertTrue(rules.isRecoveringDraft)
        await rules.discard()
        let discarded = await drafts.hasDraft(for: .cleanupRules)
        XCTAssertFalse(discarded)
        let other = await drafts.draft(for: .bookText(bookID))
        XCTAssertEqual(other?.text, "Text")
    }

    /// Two sheets can look at the same path. A replacement of exactly the
    /// same length is still a different draft from the one offered.
    func testRecoveryCannotShareOrDiscardAReplacementDraft() async throws {
        let drafts = try makeDrafts()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let hub = makeHub(drafts: drafts)
        drafts.keep("First", openedDigest: "a", for: kind)
        await hub.open(from: .reader, recovering: .init(kind: kind, title: "Text")) {
            .failure(PhoneFileEditorRefusal("Missing"))
        }
        let old = try XCTUnwrap(hub.screen)
        old.isAskingToDiscard = true
        drafts.keep("Later", openedDigest: "b", for: kind)
        let shares = KeptCopyShares(temporary: try makeSandboxDirectory("Replaced draft"))
        let shared = await old.shareDraft(using: shares)
        XCTAssertNil(shared)
        await old.discard()
        XCTAssertEqual(old.notice, KeptCopyWording.unavailable)
        XCTAssertFalse(old.isClosed)
        let actual = await drafts.draft(for: kind)
        XCTAssertEqual(actual, PhoneFileEditorDraft(text: "Later", openedDigest: "b"))
        await old.cancel(text: "")
        XCTAssertNil(hub.screen)
    }

    /// The limit counts UTF-8 bytes. A multibyte character can finish a
    /// draft at the limit, without losing a byte order mark typed into it.
    func testDraftsJustBelowAndAtTheOpeningLimitAreEditable() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let limit = PhoneFileEditorLimits.largestTextBytes
        for size in [limit - 1, limit] {
            let prefix = "\u{FEFF}"
            let suffix = "é"
            let padding = max(0, size - prefix.utf8.count - suffix.utf8.count)
            let text = prefix + String(repeating: "a", count: padding) + suffix
            drafts.keep(text, openedDigest: PhoneFileEditorDrafts.digest(of: Self.savedText), for: .interfaceText)
            let hub = makeHub(drafts: drafts)
            await hub.open(from: .settings) { .success(self.document(.interfaceText, desk: desk)) }
            let model = try XCTUnwrap(hub.screen)
            XCTAssertFalse(model.isRecoveringDraft)
            XCTAssertEqual(model.openingText.utf8.count, size)
            XCTAssertTrue(model.openingText.utf8.elementsEqual(text.utf8))
            XCTAssertEqual(model.notice, PhoneFileEditorWording.draftRestored)
        }
    }

    /// Paste over a small book, suspend and relaunch. No part of the
    /// oversized draft should reach TextKit, and saving, suspending or
    /// closing recovery must not overwrite it. Share gets an independent
    /// byte-for-byte copy. Only a confirmed Discard removes the original.
    func testOversizedDraftSurvivesRecoveryUntilExplicitlyDiscarded() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        let limit = PhoneFileEditorLimits.largestTextBytes
        let pasted = String(repeating: "a", count: limit - 1) + "é"
        let initial = makeModel(kind, drafts: drafts, gate: Gate(), desk: desk)
        desk.text = pasted
        initial.keepDraftNow()

        let exists = await drafts.hasDraft(for: kind)
        XCTAssertTrue(exists, "A large draft must still prevent Markdown shortening")
        let editable = await drafts.draft(for: kind)
        XCTAssertTrue(editable == nil, "The store decoded an oversized draft")
        let hub = makeHub(drafts: drafts)
        await hub.open(from: .reader) { .success(self.document(kind, desk: desk)) }
        let recovery = try XCTUnwrap(hub.screen)
        XCTAssertTrue(recovery.isRecoveringDraft)
        XCTAssertEqual(recovery.openingText.utf8.count, Self.savedText.utf8.count)
        XCTAssertEqual(recovery.notice, PhoneFileEditorWording.oversizedDraft(bytes: limit + 1))
        // Even a stale text view feeding the model cannot replace the file.
        recovery.currentText = { "Unrelated text" }
        hub.keepDraftNow()
        await recovery.save("Unrelated text")
        XCTAssertTrue(desk.saved.isEmpty)

        let original = drafts.textURL(for: kind)
        // A regular file in place of the share folder simulates a failed
        // copy without changing permissions or touching the source file.
        let blocked = try makeSandboxDirectory("Unavailable share").appendingPathComponent("file")
        try Data().write(to: blocked)
        let unavailable = await recovery.shareDraft(using: KeptCopyShares(temporary: blocked))
        XCTAssertNil(unavailable)
        XCTAssertFalse(recovery.isSaving)
        XCTAssertEqual(recovery.notice, KeptCopyWording.unavailable)
        let shares = KeptCopyShares(temporary: try makeSandboxDirectory("Draft share"))
        let shared = await recovery.shareDraft(using: shares)
        let copy = try XCTUnwrap(shared)
        XCTAssertEqual(recovery.notice, PhoneFileEditorWording.oversizedDraft(bytes: limit + 1))
        XCTAssertNotEqual(copy, original)
        XCTAssertTrue(try Data(contentsOf: copy).elementsEqual(pasted.utf8))
        shares.finish(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        await recovery.cancel(text: recovery.openingText)
        XCTAssertNil(hub.screen)
        XCTAssertTrue(try Data(contentsOf: original).elementsEqual(pasted.utf8))
        let beside = original.deletingPathExtension().appendingPathExtension("opened")
        XCTAssertEqual(try String(contentsOf: beside, encoding: .utf8), PhoneFileEditorDrafts.digest(of: Self.savedText))

        let reopened = makeHub(drafts: drafts)
        await reopened.open(from: .reader) { .success(self.document(kind, desk: desk)) }
        let again = try XCTUnwrap(reopened.screen)
        XCTAssertTrue(again.isRecoveringDraft)
        await again.discard()
        let remains = await drafts.hasDraft(for: kind)
        XCTAssertFalse(remains)
        XCTAssertFalse(FileManager.default.fileExists(atPath: beside.path))
    }

    /// An editor opened where a draft was kept opens on the draft's text
    /// and says so above it, before the document's own explanation. Its
    /// changes are still measured against what is saved, so Cancel asks, and
    /// Save hands the draft's text over though nothing was typed.
    func testTheEditorOpensOnTheDraftAndSaysSo() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let kind = PhoneFileEditorDocument.Kind.bookText(UUID())
        drafts.keep(Self.editedText, openedDigest: PhoneFileEditorDrafts.digest(of: Self.savedText), for: kind)
        let hub = makeHub(drafts: drafts)

        await hub.open(from: .reader) { .success(self.document(kind, notice: "Keep the chapter lines.", desk: desk)) }

        let screen = try XCTUnwrap(hub.screen)
        XCTAssertEqual(screen.openingText, Self.editedText)
        XCTAssertEqual(screen.document.text, Self.savedText)
        XCTAssertEqual(screen.notice, SentenceWording.joined([PhoneFileEditorWording.draftRestored, "Keep the chapter lines."]))
        XCTAssertTrue(screen.hasChanges(in: screen.openingText))

        await screen.cancel(text: screen.openingText)
        XCTAssertTrue(screen.isAskingToDiscard, "Cancel threw the draft away without asking")
        screen.isAskingToDiscard = false
        await screen.save(screen.openingText)

        XCTAssertEqual(desk.saved, [Self.editedText])
        XCTAssertNil(hub.screen)
        let draft = await drafts.draft(for: kind)
        XCTAssertNil(draft)
    }

    /// When what is saved is no longer the text the draft's changes were
    /// made to, every restoration warns that Save will replace it. Neither
    /// an immediate suspension nor further typing accepts the newer file.
    func testADraftOverTextChangedSinceSaysSaveReplacesIt() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let original = PhoneFileEditorDrafts.digest(of: "An older saved text.")
        drafts.keep(Self.editedText, openedDigest: original, for: .interfaceText)
        let warning = SentenceWording.joined([PhoneFileEditorWording.draftRestored, PhoneFileEditorWording.draftOverChangedText])
        let later = Self.editedText + " A second boat arrives."
        for (opening, leaving) in [(Self.editedText, Self.editedText), (Self.editedText, later), (later, later)] {
            let hub = makeHub(drafts: drafts)
            await hub.open(from: .settings) { .success(self.document(.interfaceText, desk: desk)) }
            let screen = try XCTUnwrap(hub.screen)
            XCTAssertEqual(screen.openingText, opening)
            XCTAssertEqual(screen.notice, warning)
            screen.currentText = { leaving }
            hub.keepDraftNow()
            let kept = await drafts.draft(for: .interfaceText)
            XCTAssertEqual(kept?.openedDigest, original)
        }
        XCTAssertTrue(desk.saved.isEmpty)
    }

    /// A draft that holds exactly what is saved is nothing unsaved: the
    /// editor opens as it always does, and the draft is removed. With no
    /// draft at all the editor opens the same way.
    func testADraftOfTheSavedTextIsDroppedAndNothingIsSaid() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        drafts.keep(Self.savedText, openedDigest: "a1", for: .interfaceText)
        let hub = makeHub(drafts: drafts)

        await hub.open(from: .settings) { .success(self.document(.interfaceText, desk: desk)) }

        let screen = try XCTUnwrap(hub.screen)
        XCTAssertEqual(screen.openingText, Self.savedText)
        XCTAssertNil(screen.notice)
        XCTAssertFalse(screen.hasChanges(in: screen.openingText))
        let draft = await drafts.draft(for: .interfaceText)
        XCTAssertNil(draft, "the draft of the saved text was left")
        await screen.cancel(text: screen.openingText)
        XCTAssertNil(hub.screen, "Cancel asked about changes that were not there")
    }

    /// The draft of one book's text is never offered to another book's
    /// editor, nor to the same book's manifest.
    func testADraftIsOfferedOnlyToItsOwnText() async throws {
        let drafts = try makeDrafts()
        let desk = Desk()
        let bookID = UUID()
        drafts.keep(Self.editedText, openedDigest: "a1", for: .bookText(bookID))
        let hub = makeHub(drafts: drafts)

        await hub.open(from: .library) { .success(self.document(.manifest(bookID), desk: desk)) }

        let screen = try XCTUnwrap(hub.screen)
        XCTAssertEqual(screen.openingText, Self.savedText)
        XCTAssertNil(screen.notice)
    }
}
