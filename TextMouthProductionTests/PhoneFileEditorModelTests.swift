import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The iPhone's editor screen (FR84), which Edit Text…, Edit Manifest…, and
/// Edit Interface Text… share: Save takes the text and closes; a refused
/// save keeps the editor open with its text and says why once; Cancel
/// closes at once without changes and asks first with them; the hub shows
/// one editor, pauses the book as it opens, and says a save's words once
/// the screen has gone. Also the size limit's refusal and which books each
/// command is offered for.
///
/// Every document here is the test's own: nothing is read, written, or
/// spoken.
@MainActor
final class PhoneFileEditorModelTests: XCTestCase {
    /// What a test's document and model were asked to do.
    @MainActor
    private final class Recorder {
        /// The texts handed to the document's save, oldest first.
        var saved: [String] = []
        /// How often the document was closed.
        var closes = 0
        /// What the model said at once.
        var announced: [String] = []
        /// What each closing left to say after the screen, oldest first.
        var finished: [String?] = []
        /// What the next save comes to.
        var outcome: PhoneFileEditorSaveOutcome = .saved(announcement: "Text updated")
    }

    /// A model over a document holding `text`, whose saves, closes, and
    /// words go to `recorder`.
    private func makeModel(text: String = "One.", notice: String? = nil, recorder: Recorder) -> PhoneFileEditorModel {
        let document = PhoneFileEditorDocument(
            kind: .interfaceText,
            title: "Interface Text",
            text: text,
            notice: notice,
            save: { text in
                recorder.saved.append(text)
                return recorder.outcome
            },
            close: { recorder.closes += 1 }
        )
        return PhoneFileEditorModel(
            document: document,
            announce: { recorder.announced.append($0) },
            finished: { _, announcement in recorder.finished.append(announcement) }
        )
    }

    // MARK: - Save

    /// A text taken closes the editor, once, and leaves its words to say
    /// after the screen has gone; nothing is said at once.
    func testASaveTakenClosesTheEditorAndLeavesItsWords() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)

        await model.save("One. Two.")

        XCTAssertEqual(recorder.saved, ["One. Two."])
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, ["Text updated"])
        XCTAssertEqual(recorder.announced, [])
        XCTAssertTrue(model.isClosed)
        XCTAssertFalse(model.isSaving)
    }

    /// Save with the text as it opened has nothing to save: the editor
    /// closes, and the document is never asked to save.
    func testSavingUnchangedTextClosesWithoutSaving() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)

        await model.save("One.")

        XCTAssertEqual(recorder.saved, [])
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, [nil])
    }

    /// A refused save keeps the editor open, shows why above the text, and
    /// says it once; the document is not closed, so the text stays.
    func testARefusedSaveKeepsTheEditorOpenAndSaysWhyOnce() async {
        let recorder = Recorder()
        recorder.outcome = .refused("Manifest not updated: it is not valid JSON.")
        let model = makeModel(notice: "This explanation appears only once.", recorder: recorder)
        XCTAssertEqual(model.notice, "This explanation appears only once.")

        await model.save("{")

        XCTAssertEqual(recorder.saved, ["{"])
        XCTAssertEqual(recorder.closes, 0)
        XCTAssertEqual(recorder.finished, [])
        XCTAssertEqual(recorder.announced, ["Manifest not updated: it is not valid JSON."])
        XCTAssertEqual(model.notice, "Manifest not updated: it is not valid JSON.")
        XCTAssertFalse(model.isClosed)
        XCTAssertFalse(model.isSaving)
    }

    /// After a refusal the next save is handed on even when the text is the
    /// one the editor opened with: the refused text may still be where it
    /// was written, and only a save puts the first text back.
    func testAfterARefusalTheOpeningTextIsStillSaved() async {
        let recorder = Recorder()
        recorder.outcome = .refused("Text not updated: no chapters.")
        let model = makeModel(recorder: recorder)
        await model.save("")
        recorder.outcome = .saved(announcement: nil)

        await model.save("One.")

        XCTAssertEqual(recorder.saved, ["", "One."])
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, [nil])
    }

    // MARK: - Cancel

    /// Cancel without changes closes at once, with nothing asked or said.
    func testCancelWithoutChangesClosesAtOnce() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)

        await model.cancel(text: "One.")

        XCTAssertFalse(model.isAskingToDiscard)
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, [nil])
        XCTAssertEqual(recorder.saved, [])
    }

    /// Cancel with changes asks first and closes nothing; Discard then
    /// closes without saving.
    func testCancelWithChangesAsksAndDiscardCloses() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)

        await model.cancel(text: "One. Two.")

        XCTAssertTrue(model.isAskingToDiscard)
        XCTAssertEqual(recorder.closes, 0)
        XCTAssertFalse(model.isClosed)

        await model.discard()

        XCTAssertFalse(model.isAskingToDiscard)
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, [nil])
        XCTAssertEqual(recorder.saved, [])
    }

    /// The question answered Cancel leaves the editor open, and Save still
    /// saves.
    func testTheQuestionAnsweredCancelLeavesTheEditorOpen() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        await model.cancel(text: "One. Two.")

        // The alert's Cancel only puts the question away.
        model.isAskingToDiscard = false
        await model.save("One. Two.")

        XCTAssertEqual(recorder.saved, ["One. Two."])
        XCTAssertEqual(recorder.closes, 1)
    }

    /// Once the editor has closed, nothing is saved, asked, or closed again.
    func testNothingHappensAfterTheEditorHasClosed() async {
        let recorder = Recorder()
        let model = makeModel(recorder: recorder)
        await model.cancel(text: "One.")

        await model.save("One. Two.")
        await model.cancel(text: "One. Two.")
        await model.discard()

        XCTAssertEqual(recorder.saved, [])
        XCTAssertEqual(recorder.closes, 1)
        XCTAssertEqual(recorder.finished, [nil])
        XCTAssertFalse(model.isAskingToDiscard)
    }

    // MARK: - The Hub

    /// What a test's hub paused, said, and published.
    @MainActor
    private final class HubRecorder {
        var pauses = 0
        var announced: [String] = []
        var announcedAfterClosing: [String] = []
        var closings: [PhoneFileEditorClosing] = []
        var subscription: AnyCancellable?
    }

    /// A hub of the test's own, whose pauses and words go to the recorder.
    private func makeHub() -> (PhoneFileEditorHub, HubRecorder) {
        let hub = PhoneFileEditorHub()
        let recorder = HubRecorder()
        hub.pausePlayingBook = { recorder.pauses += 1 }
        hub.announce = { recorder.announced.append($0) }
        hub.announceAfterClosing = { recorder.announcedAfterClosing.append($0) }
        recorder.subscription = hub.closed.sink { recorder.closings.append($0) }
        return (hub, recorder)
    }

    /// A document of `kind` that takes every save with `words`.
    private func document(_ kind: PhoneFileEditorDocument.Kind, saying words: String?) -> PhoneFileEditorDocument {
        PhoneFileEditorDocument(kind: kind, title: "Title", text: "One.", save: { _ in .saved(announcement: words) }, close: {})
    }

    /// The hub shows the editor, pauses the book that plays, and, as a save
    /// is taken, takes the screen away, tells the screen under it what
    /// closed and where it was asked for, and says the save's words after.
    func testTheHubShowsOneEditorAndSaysASavesWordsAfterItCloses() async throws {
        let (hub, recorder) = makeHub()
        let bookID = UUID()

        let opened = await hub.open(from: .reader) { .success(self.document(.bookText(bookID), saying: "Text updated")) }

        XCTAssertTrue(opened)
        let screen = try XCTUnwrap(hub.screen)
        XCTAssertEqual(recorder.pauses, 1)
        // A second request while one is open opens nothing, and never loads.
        let second = await hub.open(from: .settings) {
            XCTFail("a second editor was loaded")
            return .failure(PhoneFileEditorRefusal("unused"))
        }
        XCTAssertFalse(second)
        XCTAssertTrue(hub.screen === screen)

        await screen.save("One. Two.")

        XCTAssertNil(hub.screen)
        XCTAssertTrue(recorder.closings.isEmpty, "The cover still owns the screen")
        XCTAssertTrue(recorder.announcedAfterClosing.isEmpty)
        hub.screenDismissed()
        hub.screenDismissed()
        XCTAssertEqual(recorder.closings, [PhoneFileEditorClosing(kind: .bookText(bookID), origin: .reader)])
        XCTAssertEqual(recorder.announcedAfterClosing, ["Text updated"])
        XCTAssertEqual(recorder.announced, [])
    }

    /// A document that can't be made opens nothing: its refusal is said,
    /// and no book is paused.
    func testTheHubSaysWhyNothingOpened() async {
        let (hub, recorder) = makeHub()

        let opened = await hub.open(from: .library) { .failure(PhoneFileEditorRefusal("Couldn't open the text of Emma.")) }

        XCTAssertFalse(opened)
        XCTAssertNil(hub.screen)
        XCTAssertEqual(recorder.announced, ["Couldn't open the text of Emma."])
        XCTAssertEqual(recorder.pauses, 0)
        XCTAssertEqual(recorder.closings, [])
    }

    /// An editor cancelled says nothing after it closes, and another can
    /// open then.
    func testACancelledEditorSaysNothingAndAnotherOpens() async throws {
        let (hub, recorder) = makeHub()
        await hub.open(from: .settings) { .success(self.document(.interfaceText, saying: "unused")) }

        let screen = try XCTUnwrap(hub.screen)
        await screen.cancel(text: "One.")

        XCTAssertNil(hub.screen)
        XCTAssertTrue(recorder.closings.isEmpty, "The cover still owns the screen")
        XCTAssertTrue(recorder.announcedAfterClosing.isEmpty)
        hub.screenDismissed()
        hub.screenDismissed()
        XCTAssertEqual(recorder.closings, [PhoneFileEditorClosing(kind: .interfaceText, origin: .settings)])
        XCTAssertEqual(recorder.announcedAfterClosing, [])
        let again = await hub.open(from: .settings) { .success(self.document(.interfaceText, saying: nil)) }
        XCTAssertTrue(again)
    }

    /// The Clean Up sheet shows the editor of its rules, and the root every
    /// other (FR96); the sheet hears why the rules could not open, and says it
    /// itself.
    func testTheCleanUpSheetShowsTheEditorOfItsRules() async throws {
        let (hub, recorder) = makeHub()
        hub.isCleanUpSheetOpen = true

        let refusal = await hub.editCleanupRules { .failure(PhoneFileEditorRefusal("The volume is read-only.")) }

        XCTAssertEqual(refusal, "The volume is read-only.")
        XCTAssertNil(hub.screen)
        XCTAssertEqual(recorder.announced, [])

        let opened = await hub.editCleanupRules { .success(self.document(.cleanupRules, saying: nil)) }

        XCTAssertNil(opened)
        XCTAssertNil(hub.screen(overCleanUpSheet: false))
        let rules = try XCTUnwrap(hub.screen(overCleanUpSheet: true))
        await rules.cancel(text: "One.")
        hub.screenDismissed()
        XCTAssertEqual(recorder.closings, [PhoneFileEditorClosing(kind: .cleanupRules, origin: .cleanUp)])

        await hub.open(from: .settings) { .success(self.document(.interfaceText, saying: nil)) }

        XCTAssertNil(hub.screen(overCleanUpSheet: true))
        XCTAssertNotNil(hub.screen(overCleanUpSheet: false))
    }

    /// The editor of the rules goes with the Clean Up sheet, which alone shows
    /// it (FR96). A sheet closed while the rules are read opens no editor and
    /// pauses no book, and one that closes under its editor takes it along,
    /// the text typed kept for the next Edit Rules…. Another editor then
    /// opens, which one that no screen shows would keep from opening.
    func testTheEditorOfTheRulesGoesWithTheCleanUpSheet() async throws {
        let (hub, recorder) = makeHub()
        let folder = try makeSandboxDirectory("Phone Editor Rules Draft")
        hub.drafts = PhoneFileEditorDrafts(folder: { folder })
        let rules = document(.cleanupRules, saying: nil)
        let lines = document(.interfaceText, saying: nil)

        hub.isCleanUpSheetOpen = true
        let refusal = await hub.editCleanupRules {
            hub.isCleanUpSheetOpen = false
            return .success(rules)
        }

        XCTAssertNil(refusal)
        XCTAssertNil(hub.screen, "the rules opened with no sheet to show them")
        XCTAssertEqual(recorder.pauses, 0)

        hub.isCleanUpSheetOpen = true
        _ = await hub.editCleanupRules { .success(rules) }
        let editor = try XCTUnwrap(hub.screen)
        editor.currentText = { "One. Two." }
        hub.isCleanUpSheetOpen = false

        XCTAssertNil(hub.screen)
        let another = await hub.open(from: .settings) { .success(lines) }
        XCTAssertTrue(another, "an editor that no screen shows kept another from opening")
        // Only the rules' editor is the sheet's: any other stays as a sheet comes and goes.
        hub.isCleanUpSheetOpen = true
        hub.isCleanUpSheetOpen = false
        let settings = try XCTUnwrap(hub.screen)
        await settings.cancel(text: "One.")

        hub.isCleanUpSheetOpen = true
        _ = await hub.editCleanupRules { .success(rules) }
        XCTAssertEqual(hub.screen?.openingText, "One. Two.", "the text typed went with the sheet")
    }

    /// The hub's own words (why nothing opened, why a save was refused)
    /// are said as the iPhone says its words: after a moment and behind
    /// VoiceOver's own speech, never at once over it.
    func testTheHubsOwnWordsWaitBehindVoiceOversSpeech() {
        let previous = PhoneAnnouncer.schedule
        var delays: [TimeInterval] = []
        PhoneAnnouncer.schedule = { delay, work in
            delays.append(delay)
            work()
        }
        defer { PhoneAnnouncer.schedule = previous }
        let hub = PhoneFileEditorHub()

        let recorder = recordingAnnouncements {
            hub.announce("Text not updated: it holds no chapter.")
        }

        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
        XCTAssertEqual(recorder.announcements.map(\.message), ["Text not updated: it holds no chapter."])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.low])
    }

    // MARK: - The Size Limit

    /// A text at the limit opens; one byte more is refused with both sizes,
    /// and bytes that are not UTF-8 are told apart. A byte order mark is no
    /// part of the text.
    func testATextPastTheLimitIsRefusedWithBothSizes() {
        let atLimit = Data(repeating: UInt8(ascii: "a"), count: 2_000)
        XCTAssertEqual(PhoneFileEditorLimits.text(from: atLimit, limit: 2_000), .success(String(repeating: "a", count: 2_000)))

        let over = Data(repeating: UInt8(ascii: "a"), count: 2_001)
        guard case .failure(.tooLarge(let sentence)) = PhoneFileEditorLimits.text(from: over, limit: 2_000) else {
            return XCTFail("a text past the limit was not refused as too large")
        }
        XCTAssertEqual(sentence, PhoneFileEditorWording.tooLarge(bytes: 2_001, limit: 2_000))
        XCTAssertTrue(sentence.hasPrefix("It is "), sentence)
        XCTAssertTrue(sentence.contains("the editor on iPhone takes up to"), sentence)

        XCTAssertEqual(PhoneFileEditorLimits.text(from: Data([0xFF, 0xFE, 0x41])), .failure(.notText))
        XCTAssertEqual(PhoneFileEditorLimits.text(from: Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8)), .success("{}"))
    }

    /// The limit lets Edit Interface Text… open the file it fills, which
    /// measured up to 2.2 MB for one language, and stays under the largest
    /// file of lines TextMouth reads.
    func testTheLimitTakesTheFilledInterfaceText() {
        XCTAssertGreaterThanOrEqual(PhoneFileEditorLimits.largestTextBytes, 4 << 20)
        XCTAssertLessThanOrEqual(PhoneFileEditorLimits.largestTextBytes, InterfaceTextOverridesFile.largestSize)
    }

    // MARK: - Which Books

    /// Edit Text… is offered by the Mac's rule: a text book in a package of
    /// its own, never a feed's article; an audiobook only once transcribed.
    /// Edit Manifest… is offered for an audiobook of the library's own whose
    /// audio is a folder of tracks. The names are the iPhone's own.
    func testEachCommandIsOfferedForTheBooksTheMacOffersItFor() {
        var text = PhoneLibraryFixture.book("Emma")
        text.tmbDirectoryName = "Emma.tmb"
        var article = text
        article.feedLink = FeedBookLink(feedID: UUID(), itemID: "article-1")
        var audio = Book(title: "Harbour Pilots", format: .audio,filePath: "/nonexistent/Harbour Pilots.tmb/audio", md5Hash: "hash")
        audio.tmbDirectoryName = "Harbour Pilots.tmb"
        var episode = audio
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode-1")
        let unpackaged = PhoneLibraryFixture.book("Dune")

        /// The commands for `book`.
        func commands(_ book: Book, transcribed: Bool = false, tracks: Bool = false) -> [PhoneBookEditCommand] {
            PhoneBookEditCommand.commands(for: book, isTranscribed: transcribed, isTrackFolder: tracks)
        }

        XCTAssertEqual(commands(text), [.editText])
        XCTAssertEqual(commands(article), [], "a feed's article belongs to its feed")
        XCTAssertEqual(commands(unpackaged), [], "a book without a package has no content.md to edit")
        XCTAssertEqual(commands(audio), [], "an audiobook without a transcript has no text, and one file has no manifest")
        XCTAssertEqual(commands(audio, transcribed: true), [.editText])
        XCTAssertEqual(commands(audio, tracks: true), [.editManifest])
        XCTAssertEqual(commands(audio, transcribed: true, tracks: true), [.editText, .editManifest], "the Mac's order")
        XCTAssertEqual(commands(episode, transcribed: true, tracks: true), [.editText], "an episode's transcript is edited, its manifest never")
        // By the Mac's own rules, never a copy of them.
        for book in [text, article, audio, episode, unpackaged] {
            for transcribed in [false, true] {
                XCTAssertEqual(
                    PhoneBookEditCommand.editText.isOffered(for: book, isTranscribed: transcribed, isTrackFolder: false),
                    BookTextEditSessions.canEditText(of: book, isTranscribed: transcribed),
                    book.title
                )
                XCTAssertEqual(
                    PhoneBookEditCommand.editManifest.isOffered(for: book, isTranscribed: false, isTrackFolder: transcribed),
                    BookManifestEditing.canEditManifest(of: book, isTrackFolder: transcribed),
                    book.title
                )
            }
        }
        XCTAssertEqual(PhoneBookEditCommand.editText.title, "Edit Text…")
        XCTAssertEqual(PhoneBookEditCommand.editManifest.title, "Edit Manifest…")
        // The screen's titles name what is edited.
        XCTAssertEqual(PhoneFileEditorWording.textTitle(bookTitle: "Emma"), "Text of Emma")
        XCTAssertEqual(PhoneFileEditorWording.manifestTitle(bookTitle: "Harbour Pilots"), "Manifest of Harbour Pilots")
        XCTAssertEqual(PhoneFileEditorWording.interfaceTextTitle, "Interface Text")
        XCTAssertEqual(PhoneFileEditorWording.discardTitle, "Discard your changes?")
    }

    /// A Library row offers the edit commands in the Mac's place, after
    /// Export… and before Edit Audio…, under their names; a row given none
    /// offers none. An editor that a row asked for gives focus back to that
    /// row's book, and one asked for elsewhere to no row.
    func testALibraryRowOffersTheEditCommandsAfterExport() throws {
        var audio = Book(title: "Harbour Pilots", format: .audio, filePath: "/nonexistent/Harbour Pilots.tmb/audio", md5Hash: "hash")
        audio.tmbDirectoryName = "Harbour Pilots.tmb"
        let removal = PhoneLibraryFixture.phoneRemoval

        let with = PhoneLibraryOffer.bookCommands(
            for: audio, isInReadingList: false, moves: nil, removal: removal, editCommands: [.editText, .editManifest]
        )
        let without = PhoneLibraryOffer.bookCommands(for: audio, isInReadingList: false, moves: nil, removal: removal)

        let actions = with.map(\.action)
        let export = try XCTUnwrap(actions.firstIndex(of: .export), "the row has no Export…")
        XCTAssertEqual(Array(actions[(export + 1)...].prefix(3)), [.edit(.editText), .edit(.editManifest), .editAudio])
        XCTAssertEqual(with.first { $0.action == .edit(.editText) }?.title, "Edit Text…")
        XCTAssertEqual(with.first { $0.action == .edit(.editManifest) }?.title, "Edit Manifest…")
        XCTAssertFalse(with.contains { $0.isDestructive && $0.action != .remove })
        XCTAssertFalse(without.contains { $0.action == .edit(.editText) || $0.action == .edit(.editManifest) })

        XCTAssertEqual(PhoneFileEditorClosing(kind: .manifest(audio.id), origin: .library).libraryRowBookID, audio.id)
        XCTAssertEqual(PhoneFileEditorClosing(kind: .bookText(audio.id), origin: .library).libraryRowBookID, audio.id)
        XCTAssertNil(PhoneFileEditorClosing(kind: .bookText(audio.id), origin: .reader).libraryRowBookID)
        XCTAssertNil(PhoneFileEditorClosing(kind: .interfaceText, origin: .library).libraryRowBookID)
    }

    /// The first-use explanations of the iPhone's editor keep the Mac's
    /// sentences but for the first, and the manifest's says nothing of
    /// TextEdit.
    func testTheExplanationsKeepTheMacsSentences() {
        let text = BookTextEditWording.explanationInApp
        XCTAssertTrue(text.hasPrefix("This is the book's text, as Markdown."), text)
        XCTAssertTrue(text.contains("Each line beginning with <!-- chapter: starts a chapter; keep those lines."), text)
        XCTAssertTrue(text.hasSuffix("This explanation appears only once."), text)
        XCTAssertFalse(text.contains("your text editor"), text)
        XCTAssertTrue(BookTextEditWording.explanation.hasPrefix("TextMouth opens the book's text in your text editor, as a Markdown file."))

        let manifest = BookManifestEditWording.explanationInApp
        XCTAssertTrue(manifest.hasPrefix("This is the book's manifest.json."), manifest)
        XCTAssertTrue(manifest.contains("When you save, TextMouth checks the manifest and rearranges the book"), manifest)
        XCTAssertFalse(manifest.contains("TextEdit"), manifest)
        XCTAssertTrue(BookManifestEditWording.explanation.contains("in TextEdit, turn off Smart Quotes"))
    }
}
