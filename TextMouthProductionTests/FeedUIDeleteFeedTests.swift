import XCTest
@testable import TextMouth

/// Delete Feed… as the listener meets it (FR14): last among a feed's
/// commands, in its menus, its VoiceOver actions, and Feed Settings; a question
/// first, saying what goes and pointing to Move to Library…; once
/// confirmed, the feed deleted, Feed Settings closed, and VoiceOver told only
/// once the question's alert has closed (REV13 item 1); a refusal said in
/// an alert. Feed Settings' subscription button is one button whose title,
/// role, and hint follow the feed's state (REV13 item 2). Against a stub
/// server; nothing is played, and nothing goes to the Trash.
@MainActor
final class FeedUIDeleteFeedTests: XCTestCase {

    // MARK: - The Words

    /// The question names the feed and says what goes, to the Trash or for
    /// good as the removal setting says, naming only what the kept packages
    /// hold; the folder goes when nothing else is in it; and a feed with
    /// downloads points to Move to Library… for one to keep.
    func testTheQuestionSaysWhatGoes() {
        XCTAssertEqual(FeedWording.deleteFeedQuestion(title: "Finish It!"), "Delete the feed “Finish It!”?")
        XCTAssertEqual(FeedWording.deleteFeedButton, "Delete Feed")
        XCTAssertEqual(FeedWording.deleteFeedTitle, "Delete Feed…")
        XCTAssertEqual(
            FeedWording.deleteFeedMessage(
                downloads: 5,
                kept: 3,
                keptParts: [.place, .bookmarks],
                noun: .episode,
                folderPath: "Podcasts/Finish It!",
                mode: .moveToTrash,
                syncIsOn: false
            ),
            "The feed leaves your library, with its list of episodes and its settings. It deletes its 5 downloaded episodes "
                + "and the places and bookmarks kept for 3 removed downloads: they go to the Trash, where you can recover them "
                + "until the Trash is emptied. Its folder “Podcasts/Finish It!” goes too when nothing else is in it. "
                + "To keep an episode, choose Move to Library… on its row first."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedMessage(downloads: 1, kept: 0, keptParts: [], noun: .article, folderPath: "Notes", mode: .deletePermanently, syncIsOn: false),
            "The feed leaves your library, with its list of articles and its settings. It deletes its downloaded article: "
                + "it is deleted permanently and cannot be recovered. Its folder “Notes” goes too when nothing else is in it. "
                + "To keep an article, choose Move to Library… on its row first."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedMessage(downloads: 0, kept: 1, keptParts: [.transcript], noun: .item, folderPath: nil, mode: .moveToTrash, syncIsOn: false),
            "The feed leaves your library, with its list of items and its settings. It deletes the transcript kept for "
                + "1 removed download: it goes to the Trash, where you can recover it until the Trash is emptied."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedMessage(downloads: 0, kept: 0, keptParts: [], noun: .episode, folderPath: "", mode: .moveToTrash, syncIsOn: false),
            "The feed leaves your library, with its list of episodes and its settings."
        )
    }

    /// The items a newer TextMouth added, which this one can't read and
    /// Delete Feed… doesn't delete (V03), are counted as kept.
    func testTheQuestionCountsTheItemsANewerTextMouthAdded() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeedNewer")
        for (count, sentence) in [
            (1, "The feed also has 1 item a newer TextMouth added, which is kept."),
            (2, "The feed also has 2 items a newer TextMouth added, which are kept."),
        ] {
            let row = UnreadableLibraryRow(json: .object(["format": .string("later")]))
            harness.world.library.library.feedShelf.keepUnreadableRows(Array(repeating: row, count: count), of: harness.feed.id)

            let question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))

            XCTAssertTrue(question.message.contains(sentence), question.message)
        }
    }

    /// What VoiceOver hears once a feed is deleted names what went, the
    /// kept packages by what they held, as the question named them (REV14
    /// feeds 9), and what became of its folder; one download is never "1
    /// downloaded episode".
    func testWhatIsSaidOnceAFeedIsDeleted() {
        let all = FeedDeleteOutcome(title: "Finish It!", deletedDownloads: 5, deletedKeptPlaces: 3, folder: .deleted(path: "Podcasts/Finish It!"))
        XCTAssertEqual(
            FeedWording.deletedFeed(all, noun: .episode, keptParts: [.place, .bookmarks]),
            "Deleted the feed “Finish It!”, its 5 downloaded episodes, and the places and bookmarks kept for 3 removed downloads. "
                + "Its folder “Podcasts/Finish It!” is gone too."
        )
        let one = FeedDeleteOutcome(title: "Corkboard", deletedDownloads: 1, deletedKeptPlaces: 0, folder: .stays(path: "Notes"))
        XCTAssertEqual(
            FeedWording.deletedFeed(one, noun: .article, keptParts: []),
            "Deleted the feed “Corkboard” and its downloaded article. Its folder “Notes” stays, as something else is in it."
        )
        let bare = FeedDeleteOutcome(title: "Atlas", deletedDownloads: 0, deletedKeptPlaces: 0, folder: .none)
        XCTAssertEqual(FeedWording.deletedFeed(bare, noun: .episode, keptParts: []), "Deleted the feed “Atlas”.")
        let stuck = FeedDeleteOutcome(title: "Atlas", deletedDownloads: 0, deletedKeptPlaces: 1, folder: .notDeleted(path: "Atlas"))
        XCTAssertEqual(
            FeedWording.deletedFeed(stuck, noun: .episode, keptParts: [.transcript]),
            "Deleted the feed “Atlas” and the transcript kept for 1 removed download. Its folder “Atlas” is empty, but could not be deleted."
        )
        // Packages that held none of the parts named, as one kept for its
        // edited text, are what was kept, as the question says.
        XCTAssertEqual(
            FeedWording.deletedFeed(stuck, noun: .episode, keptParts: []),
            "Deleted the feed “Atlas” and what was kept for 1 removed download. Its folder “Atlas” is empty, but could not be deleted."
        )
    }

    /// Delete Feed… names, once the feed is gone, what the package it kept
    /// for a removed download held, as its question named it (REV14 feeds
    /// 9): here the place kept for the first episode.
    func testDeleteFeedSaysWhatItsKeptPackagesHeld() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeedKept")
        harness.world.library.persistReadingPosition(bookID: harness.book.id, position: ReadingPosition(chapterIndex: 0, characterOffset: 42))
        try harness.world.center.deleteDownload("guid:ep-1", of: harness.feed.id)
        let folderPath = try XCTUnwrap(harness.world.library.feedFolderPath(forFolderID: harness.feed.folderID))
        let question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))
        XCTAssertTrue(question.message.contains("It deletes the place kept for 1 removed download"), question.message)

        harness.presenter.confirm(question, in: harness.context)

        let said = "Deleted the feed “The Tactile Atlas” and the place kept for 1 removed download. Its folder “\(folderPath)” is gone too."
        await waitFor("the deletion is said") { harness.heard.last == said }
    }

    /// Why Delete Feed… left a feed is said in the removal setting's words,
    /// naming what stayed: a download in use, open in a reader, transcribed,
    /// or exported (feed follow-ups item 1), saying what to do first.
    func testWhyAFeedStays() {
        XCTAssertEqual(
            FeedWording.deleteFeedRefused(.downloadInUse(title: "Ep. 368", use: .openInReader), title: "Finish It!", mode: .moveToTrash),
            "“Ep. 368” is open in a reader. Close it, then choose Delete Feed… again."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedRefused(.downloadInUse(title: "Ep. 368", use: .transcribing), title: "Finish It!", mode: .moveToTrash),
            "“Ep. 368” is being transcribed, and deleting its download now would lose the transcript. "
                + "Wait until the transcription ends, or cancel it, then choose Delete Feed… again."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedRefused(.downloadInUse(title: "Ep. 368", use: .exporting), title: "Finish It!", mode: .moveToTrash),
            "“Ep. 368” is being exported, and deleting its download now would stop the export. "
                + "Wait until the export ends, then choose Delete Feed… again."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedRefused(.indexNotWritten, title: "Finish It!", mode: .moveToTrash),
            "TextMouth couldn't save the library before deleting the feed “Finish It!”, so nothing was deleted."
        )
        XCTAssertEqual(
            FeedWording.deleteFeedRefused(.filesStayed(["Ep. 368: No permission."]), title: "Finish It!", mode: .moveToTrash),
            "This item could not be moved to the Trash and remains in the library:\nEp. 368: No permission.\n"
                + "The feed “Finish It!” stays with it."
        )
    }

    /// A removal's files clause agrees with one book or several, and reads
    /// as it always did.
    func testTheRemovalOutcomeAgreesWithItsSubject() {
        XCTAssertEqual(
            RemovalMode.moveToTrash.filesClause(plural: false),
            "its files go to the Trash, where you can recover them until the Trash is emptied"
        )
        XCTAssertEqual(RemovalMode.deletePermanently.filesClause(plural: true), "their files are deleted permanently and cannot be recovered")
        XCTAssertEqual(RemovalMode.keepFiles.filesClause(plural: false), "its files stay in the TextMouth library folder")
    }

    /// What a feed kept is named by what its packages hold, for one or
    /// several, or as what was kept when they hold none of the parts named;
    /// one download is "downloaded episode", never "1 downloaded episode".
    func testWhatAFeedKeptIsNamedByWhatItHolds() {
        XCTAssertEqual(FeedWording.keptPhrase(count: 1, parts: [.place, .bookmarks]), "the place and bookmarks kept for 1 removed download")
        XCTAssertEqual(
            FeedWording.keptPhrase(count: 3, parts: [.place, .settings, .transcript]),
            "the places, own settings, and transcripts kept for 3 removed downloads"
        )
        XCTAssertEqual(FeedWording.keptPhrase(count: 2, parts: []), "what was kept for 2 removed downloads")
        XCTAssertEqual(FeedWording.downloadsPhrase(1, .episode), "its downloaded episode")
        XCTAssertEqual(FeedWording.downloadsPhrase(2, .item), "its 2 downloaded items")
        XCTAssertEqual(FeedWording.KeptParts([.place, .bookmarks]).keptSentence, "Its place and bookmarks are kept.", "Delete Download's words changed")
        XCTAssertEqual(FeedWording.KeptParts([.transcript]).keptSentence, "Its transcript is kept.")
        XCTAssertNil(FeedWording.KeptParts([]).keptSentence)
    }

    // MARK: - Feed Settings' Buttons

    /// Feed Settings' subscription button is Unsubscribe…, destructive, for a
    /// subscribed feed, and Resubscribe for an unsubscribed one, each with
    /// its hint: one button whose words follow the state (REV13 item 2).
    /// Delete Feed… beside it has a hint of its own.
    func testFeedInfosSubscriptionButtonFollowsTheFeedsState() {
        let subscribed = FeedSubscriptionToggle(isSubscribed: true)
        XCTAssertEqual(subscribed.title, "Unsubscribe…")
        XCTAssertTrue(subscribed.isDestructive)
        XCTAssertEqual(subscribed.hint, "Asks first, then stops checking; the feed and its downloads stay")
        // With nothing kept of removed downloads to delete, it asks nothing
        // (FR14).
        let atOnce = FeedSubscriptionToggle(isSubscribed: true, unsubscribeAsks: false)
        XCTAssertEqual(atOnce.title, "Unsubscribe")
        XCTAssertFalse(atOnce.isDestructive)
        XCTAssertEqual(atOnce.hint, "Stops checking; the feed and its downloads stay")
        let unsubscribed = FeedSubscriptionToggle(isSubscribed: false)
        XCTAssertEqual(unsubscribed.title, "Resubscribe")
        XCTAssertFalse(unsubscribed.isDestructive)
        XCTAssertEqual(unsubscribed.hint, FeedWording.resubscribeHint)
        XCTAssertEqual(
            FeedWording.deleteFeedHint,
            "Asks first, then deletes this feed, its downloads, and what it kept of downloads you removed"
        )
    }

    // MARK: - The Command

    /// Delete Feed… asks first, in the words above, counting what goes;
    /// confirmed, the feed is deleted and VoiceOver hears so, not as the
    /// alert closes, but once it has (REV13 item 1).
    func testDeleteFeedAsksFirstThenSaysWhatWentOnceTheAlertHasClosed() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeed")
        let action = try XCTUnwrap(FeedAction.actions(for: harness.feed.id, in: harness.world.center).last)
        XCTAssertEqual(action.command, .deleteFeed)
        XCTAssertEqual(action.role, .destructive)

        harness.presenter.perform(action, in: harness.context)

        let question = try XCTUnwrap(harness.presenter.confirmation)
        let folderPath = try XCTUnwrap(harness.world.library.feedFolderPath(forFolderID: harness.feed.folderID))
        XCTAssertEqual(question.kind, .deleteFeed(feedID: harness.feed.id))
        XCTAssertEqual(question.title, "Delete the feed “The Tactile Atlas”?")
        XCTAssertEqual(question.confirmTitle, "Delete Feed")
        XCTAssertEqual(question.message, FeedWording.deleteFeedMessage(
            downloads: 1,
            kept: 0,
            keptParts: [],
            noun: .episode,
            folderPath: folderPath,
            mode: harness.world.library.removalPreferences.deletionMode,
            syncIsOn: false
        ))
        XCTAssertNotNil(harness.world.center.store.record(of: harness.feed.id), "deleted before it was confirmed")

        harness.presenter.confirm(question, in: harness.context)
        await waitFor("the feed is deleted") { harness.world.center.store.record(of: harness.feed.id) == nil }

        let said = "Deleted the feed “The Tactile Atlas” and its downloaded episode. Its folder “\(folderPath)” is gone too."
        XCTAssertNotEqual(harness.heard.last, said, "said as the alert closed")
        await waitFor("the deletion is said") { harness.heard.last == said }
        XCTAssertEqual(harness.world.library.everyRow(ofFeed: harness.feed.id), [])
    }

    /// Delete Feed… from Feed Settings closes Feed Settings, and the feed goes.
    func testDeleteFeedFromFeedInfoClosesIt() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeedInfo")
        let info = try XCTUnwrap(FeedAction.actions(for: harness.feed.id, in: harness.world.center).first { $0.command == .feedInfo })
        harness.presenter.perform(info, in: harness.context)
        XCTAssertNotNil(harness.presenter.feedInfo)
        let question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))
        XCTAssertEqual(question.kind, .deleteFeed(feedID: harness.feed.id))

        let deletion = harness.presenter.deleteFeed(harness.feed.id, in: harness.context)

        XCTAssertNil(harness.presenter.feedInfo, "Feed Settings stayed open on a deleted feed")
        await deletion?.value
        XCTAssertNil(harness.world.center.store.record(of: harness.feed.id))
        XCTAssertNil(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context), "a deleted feed was asked about")
    }

    /// The question said where the files go, and whether other devices
    /// follow. Once either is no longer so, the feed stays with all it has,
    /// an alert says why, and the same question asked again is good.
    func testDeleteFeedHoldsToWhatItsQuestionSaid() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeedTerms")
        let (library, center) = (harness.world.library, harness.world.center)
        let now = library.removalTerms
        let other = RemovalMode.deleting(movesToTrash: now.mode != .moveToTrash)
        for terms in [
            LibraryViewModel.RemovalTerms(mode: other, syncIsOn: now.syncIsOn),
            LibraryViewModel.RemovalTerms(mode: now.mode, syncIsOn: !now.syncIsOn),
        ] {
            var question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))
            XCTAssertEqual(question.terms, now)
            question.terms = terms
            harness.presenter.confirm(question, in: harness.context)
            await waitFor("the refusal") { harness.presenter.notice != nil }
            XCTAssertEqual(harness.presenter.notice?.message, RemovalText.libraryChanged)
            harness.presenter.notice = nil
            XCTAssertNotNil(center.store.record(of: harness.feed.id))
            XCTAssertNotNil(library.bookByID(harness.book.id))
        }

        let question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))
        harness.presenter.confirm(question, in: harness.context)
        await waitFor("the feed to go") { center.store.record(of: harness.feed.id) == nil }
        XCTAssertNil(harness.presenter.notice)
    }

    /// The deletion waits for imports under way before any file goes. Should
    /// the Trash setting change then, the feed stays with its files, and an
    /// alert says why.
    func testDeleteFeedHoldsToItsQuestionThroughTheEnginesWait() async throws {
        let service = ConfigService.shared
        let setting = service.config.moveToTrashInsteadOfDeleting
        defer { service.config.moveToTrashInsteadOfDeleting = setting }
        service.config.moveToTrashInsteadOfDeleting = true
        let harness = try await Harness(self, label: "FeedUIDeleteFeedWait")
        let center = harness.world.center
        let imports = await harness.world.holdImports(self)
        let question = try XCTUnwrap(harness.presenter.deleteFeedConfirmation(for: harness.feed.id, in: harness.context))
        harness.presenter.confirm(question, in: harness.context)
        await waitFor("the deletion waits") { center.downloads.isClosed(harness.feed.id) }

        service.config.moveToTrashInsteadOfDeleting = false
        imports.release()

        await waitFor("the refusal") { harness.presenter.notice != nil }
        XCTAssertEqual(harness.presenter.notice?.message, RemovalText.libraryChanged)
        XCTAssertNotNil(center.store.record(of: harness.feed.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: harness.book.filePath))
        await waitFor("the feed downloads again") { !center.downloads.isClosed(harness.feed.id) }
    }

    /// A Delete Feed… refused, as while a download is open in a reader, says
    /// why in an alert, which VoiceOver reads as it appears, with nothing
    /// announced besides, which VoiceOver could read twice (REV14 feeds
    /// 6), and the feed stays.
    func testARefusedDeleteFeedSaysWhyInAnAlert() async throws {
        let harness = try await Harness(self, label: "FeedUIDeleteFeedRefused")
        harness.world.library.openBookIDs.insert(harness.book.id)
        defer { harness.world.library.openBookIDs.remove(harness.book.id) }

        await harness.presenter.deleteFeed(harness.feed.id, in: harness.context)?.value

        let refusal = "“Episode 1” is open in a reader. Close it, then choose Delete Feed… again."
        XCTAssertEqual(harness.presenter.notice?.title, FeedWording.deleteRefusedTitle)
        XCTAssertEqual(harness.presenter.notice?.message, refusal)
        XCTAssertFalse(harness.heard.contains(refusal), "the alert's words were announced too")
        XCTAssertNotNil(harness.world.center.store.record(of: harness.feed.id))
    }

    /// The words of a deletion refused while its download is in use (feed
    /// follow-ups item 1): the alert of Delete Download names the download;
    /// the library's list of what a Remove left names it first, so the
    /// reason says "It".
    func testTheRefusalOfADownloadInUse() {
        let transcribing = FeedDownloadInUseError(title: "Ep. 368", use: .transcribing)
        XCTAssertEqual(
            transcribing.sentence,
            "“Ep. 368” is being transcribed, and deleting its download now would lose the transcript. "
                + "Wait until the transcription ends, or cancel it, then try again."
        )
        XCTAssertEqual(
            transcribing.localizedDescription,
            "It is being transcribed, and deleting its download now would lose the transcript. "
                + "Wait until the transcription ends, or cancel it, then try again."
        )
        XCTAssertEqual(LibraryFeedsPresenter.refusal(for: transcribing), transcribing.sentence)
        XCTAssertEqual(
            FeedDownloadInUseError(title: "Ep. 368", use: .openInReader).sentence,
            "“Ep. 368” is open in a reader. Close it, then try again."
        )
        XCTAssertEqual(
            FeedDownloadInUseError(title: "Ep. 368", use: .exporting).localizedDescription,
            "It is being exported, and deleting its download now would stop the export. Wait until the export ends, then try again."
        )
    }

    // MARK: - Harness

    /// A feed of two episodes, the first downloaded, in a folder of its own
    /// inside the world's folder, and a presenter whose announcements the
    /// test hears.
    @MainActor
    private final class Harness {
        let world: FeedTestWorld
        let feed: Feed
        /// The first episode's download.
        let book: Book
        let presenter = LibraryFeedsPresenter()
        /// What VoiceOver was asked to say, in order.
        private(set) var heard: [String] = []

        /// A harness for `test`.
        init(_ test: XCTestCase, label: String) async throws {
            world = try FeedTestWorld(test, label: label)
            let (feed, books) = try await test.feedWithDownloads(
                episodes: 2,
                downloading: 1,
                in: world,
                into: .newFolder(inParentPath: world.folder.path)
            )
            self.feed = feed
            book = try XCTUnwrap(books.first)
            presenter.announce = { [weak self] message, _ in self?.heard.append(message) }
        }

        /// What the commands work with.
        var context: FeedCommandContext {
            FeedCommandContext(center: world.center, library: world.library, window: nil)
        }
    }
}
