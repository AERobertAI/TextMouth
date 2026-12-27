import XCTest
@testable import TextMouth

/// The library's Remove on feed items, episodes and articles in their feeds'
/// folders, is their Delete Download (FR11, branch A2): their files go, as
/// the Trash preference says, and each item's place, bookmarks, and
/// transcript are kept. So when every book it removes is a feed item, its
/// question speaks of deleting downloads and offers no Remove from Library
/// Only, which a feed item refuses, and its report says what was kept rather
/// than that the item went to the Trash (the A2 review's item I).
final class LibraryFeedRemoveTests: XCTestCase {

    // MARK: - The Question

    /// For feed items alone the question is Delete Download's, in each
    /// deleting mode, with no Remove from Library Only. Beside a book, the
    /// download goes only if the listener deletes files. Sync adds
    /// nothing to Delete Download's, since a feed's downloads stay on each
    /// device; beside books, its sentence speaks of the books alone.
    func testTheQuestionForFeedItemsAloneIsDeleteDownloads() {
        let episode = Self.feedItem("Ep. 368")
        let article = Self.feedItem("Lamentable Lemmings")
        let book = Book(title: "Field Notes", format: .txt, filePath: "/Library/Notes.tmb/notes.txt", md5Hash: "notes", tmbDirectoryName: "Notes.tmb")

        let one = RemovalChoiceWording(books: [episode], movesToTrash: true)
        XCTAssertEqual(one.title, "Delete Download?")
        XCTAssertEqual(one.deleteButtonTitle, "Delete Download")
        XCTAssertFalse(one.offersLibraryOnly)
        XCTAssertEqual(
            one.message(syncIsOn: true),
            "The download of “Ep. 368” will be deleted. Its files go to the Trash, where you can recover them until the Trash is emptied. "
                + "Its place, bookmarks, and transcript, if it has any, are kept, and it can be downloaded again."
        )

        let two = RemovalChoiceWording(books: [episode, article], movesToTrash: false)
        XCTAssertEqual(two.title, "Delete 2 Downloads?")
        XCTAssertEqual(two.deleteButtonTitle, "Delete Downloads")
        XCTAssertFalse(two.offersLibraryOnly)
        XCTAssertEqual(
            two.message(syncIsOn: true),
            "2 downloads will be deleted. Their files are deleted permanently and cannot be recovered. "
                + "Their places, bookmarks, and transcripts, if they have any, are kept, and they can be downloaded again."
        )

        let mixed = RemovalChoiceWording(books: [book, episode], movesToTrash: true)
        XCTAssertTrue(mixed.offersLibraryOnly)
        XCTAssertEqual(mixed.title, "Remove Book? Delete Download?")
        XCTAssertEqual(mixed.deleteButtonTitle, "Move to Trash")
        let message = mixed.message(syncIsOn: false)
        XCTAssertTrue(message.hasPrefix("Choose how to remove “Field Notes” from the library."), message)
        XCTAssertTrue(message.contains("Only Move to Trash removes the download of “Ep. 368”."), message)
        XCTAssertTrue(message.contains("Its place, bookmarks, and transcript"), message)
        XCTAssertEqual(
            mixed.message(syncIsOn: true),
            mixed.message(syncIsOn: false) + " Sync is on, so books you remove here are also deleted on your other devices."
        )

        let several = RemovalChoiceWording(books: [episode, book, article], movesToTrash: false)
        XCTAssertEqual(several.title, "Remove Book? Delete 2 Downloads?")
        let permanent = several.message(syncIsOn: false)
        XCTAssertTrue(permanent.contains("Only Delete Permanently removes 2 downloads."), permanent)
    }

    // MARK: - The Command (REV11 F2)

    /// For feed items alone the library's Remove is worded as their Delete
    /// Download, asking first or deleting at once as the preference says,
    /// and its hint never promises the choice to keep the files, which their
    /// question does not offer; books, and books with feed items, keep the
    /// library's words.
    func testTheRemoveCommandForFeedItemsAloneIsDeleteDownload() {
        let episode = Self.feedItem("Ep. 368")
        let article = Self.feedItem("Lamentable Lemmings")
        let book = Book(title: "Field Notes", format: .txt, filePath: "/Library/Notes.tmb/notes.txt", md5Hash: "notes", tmbDirectoryName: "Notes.tmb")
        let asks = RemovalPreferences(confirmsFirst: true, movesToTrash: true)
        let atOnce = RemovalPreferences(confirmsFirst: false, movesToTrash: false)

        let one = LibraryRemoveCommandWording(preferences: asks, books: [episode])
        XCTAssertEqual(one.menuTitle, "Delete Download…")
        XCTAssertEqual(one.shortTitle, "Delete Download…")
        XCTAssertEqual(one.accessibilityLabel, "Delete the download of “Ep. 368”")
        XCTAssertEqual(
            one.accessibilityHint,
            "Asks before deleting. Its place, bookmarks, and transcript, if it has any, are kept, and it can be downloaded again."
        )

        let two = LibraryRemoveCommandWording(preferences: atOnce, books: [episode, article])
        XCTAssertEqual(two.menuTitle, "Delete 2 Downloads")
        XCTAssertEqual(two.shortTitle, "Delete Downloads")
        XCTAssertEqual(two.accessibilityLabel, "Delete 2 downloads")
        XCTAssertEqual(
            two.accessibilityHint,
            "Their files are deleted permanently and cannot be recovered. "
                + "Their places, bookmarks, and transcripts, if they have any, are kept, and they can be downloaded again."
        )

        // The edit bar knows how many are selected, and that each is a feed item.
        let bar = LibraryRemoveCommandWording(preferences: asks, count: 1, feedItemsOnly: true)
        XCTAssertEqual(bar.shortTitle, "Delete Download…")
        XCTAssertEqual(bar.accessibilityLabel, "Delete 1 download")
        XCTAssertFalse(bar.accessibilityHint.contains("keep them"), bar.accessibilityHint)

        let mixed = LibraryRemoveCommandWording(preferences: asks, books: [book, episode])
        XCTAssertNil(mixed.feedDownloads)
        XCTAssertEqual(mixed.menuTitle, "Remove 2 Books from Library...")
        XCTAssertNil(LibraryRemoveCommandWording(preferences: asks, count: 0, feedItemsOnly: true).feedDownloads)
    }

    /// A row's menu offers the library's Remove unless the row is one feed
    /// item whose own commands offer Delete Download, which Remove would
    /// repeat; several feed items, a book, and a feed item whose commands
    /// are not known keep it.
    func testARowLeavesOutRemoveBesideItsOwnDeleteDownload() {
        let episode = Self.feedItem("Ep. 368")
        let book = Book(title: "Field Notes", format: .txt, filePath: "/Library/Notes.tmb/notes.txt", md5Hash: "notes", tmbDirectoryName: "Notes.tmb")
        let own = FeedItemAction.actions(
            feedID: UUID(),
            itemID: "guid:Ep. 368",
            itemTitle: "Ep. 368",
            state: .downloaded(bookID: episode.id),
            isPlayed: false,
            isArticle: false,
            onBookRow: true
        )
        XCTAssertTrue(own.contains { $0.command == .deleteDownload })

        XCTAssertFalse(LibraryRemoveCommandWording.isOfferedOnRow(for: [episode], feedActions: own))
        XCTAssertTrue(LibraryRemoveCommandWording.isOfferedOnRow(for: [episode], feedActions: []))
        XCTAssertTrue(LibraryRemoveCommandWording.isOfferedOnRow(for: [episode, Self.feedItem("Ep. 367")], feedActions: own))
        XCTAssertTrue(LibraryRemoveCommandWording.isOfferedOnRow(for: [book], feedActions: []))
    }

    /// The Library menu's Remove names the key Library window's selection:
    /// for feed items alone, their Delete Download, as the edit bar names it,
    /// with the ellipsis only when it asks first; for books, or books and
    /// feed items together, or nothing selected, the library's own words
    /// (the feed-policy-review follow-up of REV11 F2).
    func testTheLibraryMenusRemoveNamesFeedItemsAsTheirDeleteDownload() {
        let episode = Self.feedItem("Ep. 368")
        let other = Self.feedItem("Ep. 367")
        let book = Book(title: "Field Notes", format: .txt, filePath: "/Library/Notes.tmb/notes.txt", md5Hash: "notes", tmbDirectoryName: "Notes.tmb")
        let asks = RemovalPreferences(confirmsFirst: true, movesToTrash: true)
        let atOnce = RemovalPreferences(confirmsFirst: false, movesToTrash: false)
        func title(_ preferences: RemovalPreferences, _ books: [Book]?) -> String {
            LibraryRemoveCommandWording.menuBarTitle(preferences: preferences, selection: books.map(LibraryRemovalSelection.init))
        }

        XCTAssertEqual(title(asks, [episode]), "Delete Download…")
        XCTAssertEqual(title(asks, [episode, other]), "Delete Downloads…")
        XCTAssertEqual(title(atOnce, [episode, other]), "Delete Downloads")
        XCTAssertEqual(title(asks, [episode, book]), "Remove from Library...")
        XCTAssertEqual(title(atOnce, [book]), "Delete Permanently")
        XCTAssertEqual(title(asks, []), "Remove from Library...")
        XCTAssertEqual(title(asks, nil), "Remove from Library...", "with no Library window in front")
        XCTAssertEqual(LibraryRemovalSelection([episode, other]), LibraryRemovalSelection([other, episode]))
        XCTAssertFalse(LibraryRemovalSelection([]).feedItemsOnly)
    }

    // MARK: - The Report

    /// The report names the books that went and the downloads deleted, and
    /// says what the kept packages hold, naming only the parts they hold,
    /// never "place, bookmarks, and transcript" whatever each kept: a
    /// package kept for none of those parts says nothing kept.
    func testTheReportSaysWhatTheDownloadsKept() {
        let episode = Self.feedItem("Ep. 368")
        let others = [Self.feedItem("Ep. 367"), Self.feedItem("Ep. 366")]
        let book = Book(title: "Field Notes", format: .txt, filePath: "/Library/Notes.tmb/notes.txt", md5Hash: "notes", tmbDirectoryName: "Notes.tmb")

        XCTAssertEqual(
            LibraryViewModel.removalCompletion([book, episode], mode: .moveToTrash, kept: [episode.id: [.place, .bookmarks]]),
            "Moved “Field Notes” to the Trash. Moved the download of “Ep. 368” to the Trash. "
                + "Its place and bookmarks are kept."
        )
        XCTAssertEqual(
            LibraryViewModel.removalCompletion([episode], mode: .moveToTrash, kept: [episode.id: [.transcript]]),
            "Moved the download of “Ep. 368” to the Trash. Its transcript is kept."
        )
        XCTAssertEqual(
            LibraryViewModel.removalCompletion([episode], mode: .moveToTrash, kept: [:]),
            "Moved the download of “Ep. 368” to the Trash."
        )
        XCTAssertEqual(
            LibraryViewModel.removalCompletion([episode], mode: .moveToTrash, kept: [episode.id: []]),
            "Moved the download of “Ep. 368” to the Trash.",
            "a package kept for none of the parts named was said to keep them"
        )
        XCTAssertEqual(
            LibraryViewModel.removalCompletion(
                [episode] + others,
                mode: .deletePermanently,
                kept: [episode.id: [.place], others[0].id: [.place, .transcript]]
            ),
            "Deleted 3 downloads permanently. The places and transcripts of 2 of them are kept."
        )
        XCTAssertEqual(
            LibraryViewModel.removalCompletion(others, mode: .moveToTrash, kept: [others[0].id: [.bookmarks], others[1].id: [.settings]]),
            "Moved 2 downloads to the Trash. Their bookmarks and own settings are kept."
        )
        XCTAssertNil(LibraryViewModel.removalCompletion([], mode: .moveToTrash, kept: [:]))
    }

    /// Removing an episode the listener opened, as the library's Remove does
    /// once its question is confirmed, deletes its download, keeps its row
    /// on its feed's shelf, and returns what it did in the words of the
    /// removal setting in force, saying nothing itself, for the question's
    /// owner to say once the question has closed (REV11 F6).
    @MainActor
    func testRemovingAnOpenedEpisodeSaysItsPlaceIsKept() async throws {
        let world = try FeedTestWorld(self, label: "LibraryFeedRemove")
        await world.start()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let item = FeedXML.Item(guid: "ep-1", title: "Episode One", published: world.day(-1),
                                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        world.library.persistReadingPosition(bookID: book.id, position: ReadingPosition(chapterIndex: 0, characterOffset: 42))
        let mode = world.library.removalPreferences.deletionMode

        var report: String?
        let heard = recordingAnnouncements {
            report = world.library.removeBooksAndDelete([book])
        }

        XCTAssertFalse(world.library.showError, world.library.errorMessage ?? "")
        XCTAssertNil(world.library.bookByID(book.id))
        XCTAssertEqual(world.library.feedItemRows(of: feed.id).kept["guid:ep-1"]?.id, book.id)
        XCTAssertEqual(heard.announcements, [], "the report was said while the question closed")
        XCTAssertEqual(report, FeedDownloadRemovalWording(mode, items: [book]).completionMessage(kept: [[.place]]))
        XCTAssertTrue(report?.hasSuffix("Its place is kept.") == true, report ?? "")

        // The question's button says it a moment after the question closes.
        let words = try XCTUnwrap(report)
        let capture = AnnouncementCapture()
        defer { capture.stop() }
        VoiceOverAnnouncer.announceAfterSheetCloses(words, from: nil)
        XCTAssertEqual(capture.messages, [], "the report was said before the question had closed")
        await waitFor("the report is said once the question has closed") { capture.messages == [words] }
    }

    /// The library's Remove leaves an episode being transcribed, whose
    /// transcript would be lost with its file (feed follow-ups item 1): the
    /// library's error alert names it and says why and what to do, and the
    /// episode, its file, and its item stay; nothing is said as done.
    @MainActor
    func testRemovingAnEpisodeBeingTranscribedLeavesItAndSaysWhy() async throws {
        let world = try FeedTestWorld(self, label: "LibraryFeedRemoveTranscribing")
        await world.start()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let item = FeedXML.Item(guid: "ep-1", title: "Episode One", published: world.day(-1),
                                enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4")
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        let transcriptions = TranscribedBooks.shared
        let transcribingBefore = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in transcriptions.setTranscribing(transcribingBefore) }
        transcriptions.setTranscribing(book.id)
        let mode = world.library.removalPreferences.deletionMode

        let report = world.library.removeBooksAndDelete([book])
        transcriptions.setTranscribing(nil)

        XCTAssertNil(report, "a removal that deleted nothing was reported as done")
        XCTAssertTrue(world.library.showError)
        XCTAssertEqual(
            world.library.errorMessage,
            mode.failureMessage([
                "Episode One: It is being transcribed, and deleting its download now would lose the transcript. "
                    + "Wait until the transcription ends, or cancel it, then try again.",
            ])
        )
        XCTAssertNotNil(world.library.bookByID(book.id), "the episode being transcribed left the library")
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertEqual(world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state, .downloaded(bookID: book.id))
    }

    // MARK: - Fixtures

    /// A feed item's row titled `title`, with no package behind it.
    private static func feedItem(_ title: String) -> Book {
        Book(
            title: title,
            format: .audio,
            filePath: "/Feeds/\(title).tmb/\(title).m4a",
            md5Hash: title,
            tmbDirectoryName: "\(title).tmb",
            feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:\(title)")
        )
    }
}
