import XCTest
@testable import TextMouth

/// Speak Info and Speak Full Info on the iPhone (FR86): what each says for a
/// Library row, word for word what the Mac says for the same row; which rows
/// offer the two commands, where, and under which names; and that a summary
/// is said once, through `PhoneAnnouncer`, behind VoiceOver's own speech.
///
/// Nothing here speaks: announcements are caught before they are posted, and
/// no test reaches the app's own voice (`PhoneSpeakInfoVoiceTests`, on the
/// Mac alone, covers it through a recorder).
@MainActor
final class PhoneSpeakInfoTests: XCTestCase {
    /// The moment every summary is worded as of.
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The reading speed every time left is estimated at, the fixture rows'.
    private static let wordsPerMinute: Double = 200

    /// What reached VoiceOver's announcer, oldest first.
    private var announced: [VoiceOverAnnouncement] = []
    /// The delays `PhoneAnnouncer` waited before each announcement.
    private var delays: [TimeInterval] = []
    /// The announcer's poster before a test replaced it.
    private var previousPoster: VoiceOverAnnouncer.Poster?
    /// `PhoneAnnouncer`'s scheduler before a test replaced it.
    private var previousSchedule: (@MainActor (TimeInterval, @escaping @MainActor @Sendable () -> Void) -> Void)?

    /// Catches every announcement instead of posting it, and runs each at
    /// once, its delay noted.
    override func setUp() async throws {
        try await super.setUp()
        announced = []
        delays = []
        previousPoster = VoiceOverAnnouncer.poster
        previousSchedule = PhoneAnnouncer.schedule
        VoiceOverAnnouncer.poster = { [weak self] announcement, _ in
            self?.announced.append(announcement)
        }
        PhoneAnnouncer.schedule = { [weak self] delay, work in
            self?.delays.append(delay)
            work()
        }
    }

    /// Puts the announcer and the scheduler back as they were.
    override func tearDown() async throws {
        if let previousPoster {
            VoiceOverAnnouncer.poster = previousPoster
        }
        if let previousSchedule {
            PhoneAnnouncer.schedule = previousSchedule
        }
        try await super.tearDown()
    }

    // MARK: - The Words

    /// A text book's brief summary is the Mac's: its title, its author, its
    /// format, where it is, and the time left at the reading speed.
    func testATextBooksBriefSummaryIsTheMacs() throws {
        let book = PhoneLibraryFixture.book("Emma", by: "Jane Austen")
        let model = PhoneLibraryFixture.model(books: [book])

        let words = try words(.brief, forRowOf: .book(book.id), in: model)

        XCTAssertEqual(words, macWords(.brief, for: .book(book), in: model))
        XCTAssertTrue(words.hasPrefix("Emma. By Jane Austen. Plain Text. Not in a folder. "), words)
        // 2,000 words at 200 words a minute.
        XCTAssertTrue(words.hasSuffix(" 10 minutes remaining."), words)
        XCTAssertFalse(words.contains("Added "), "the brief summary says no more than the Mac's: \(words)")
    }

    /// An audiobook's summary says its time left at the speed it plays at:
    /// an hour at the default audiobook speed of 1.5 is 40 minutes (FU33).
    func testAnAudiobooksSummarySaysTheTimeLeftAtItsSpeed() throws {
        let book = Book(
            title: "Dune", author: "Frank Herbert", format: .audio, filePath: "/nonexistent/dune.m4b", md5Hash: "hash-dune-audio",
            audioDuration: 3_600
        )
        let model = PhoneLibraryFixture.model(books: [book])

        let words = try words(.brief, forRowOf: .book(book.id), in: model, defaultAudioSpeed: 1.5)

        XCTAssertEqual(words, macWords(.brief, for: .book(book), in: model, defaultAudioSpeed: 1.5))
        XCTAssertTrue(words.hasPrefix("Dune. By Frank Herbert. \(book.format.displayName). Not in a folder. "), words)
        XCTAssertTrue(words.contains(" 40 minutes remaining."), words)
        XCTAssertTrue(words.hasSuffix(" Unopened."), "a book never opened says so last: \(words)")
    }

    /// A book nothing named an author for leaves the author out, as on the
    /// Mac: for no author at all, and for the stored placeholder.
    func testABookWithNoAuthorLeavesTheAuthorOut() throws {
        for author in ["", Book.unknownAuthor] {
            let book = PhoneLibraryFixture.book("Emma", by: author)
            let model = PhoneLibraryFixture.model(books: [book])

            let words = try words(.brief, forRowOf: .book(book.id), in: model)

            XCTAssertEqual(words, macWords(.brief, for: .book(book), in: model))
            XCTAssertTrue(words.hasPrefix("Emma. Plain Text. Not in a folder. "), "author \"\(author)\": \(words)")
            XCTAssertFalse(words.contains("By "), "author \"\(author)\": \(words)")
        }
    }

    /// A book partly read says its progress as its row says it, and its
    /// folder; its full summary begins with the brief one and adds when it
    /// was added and its bookmarks.
    func testABookPartlyReadSaysItsProgressAndItsFullSummaryAddsTheRest() throws {
        let classics = BookFolder(name: "Classics")
        let book = PhoneLibraryFixture.book("Middlemarch", by: "George Eliot", in: "Classics", percent: 42)
        let model = PhoneLibraryFixture.model(books: [book], folders: [classics])
        let location = LibraryLocation(category: .folders, folderPath: "Classics")

        let brief = try words(.brief, forRowOf: .book(book.id), in: model, at: location)
        let full = try words(.full, forRowOf: .book(book.id), in: model, at: location)

        XCTAssertEqual(brief, macWords(.brief, for: .book(book), in: model))
        XCTAssertTrue(brief.hasPrefix("Middlemarch. By George Eliot. Plain Text. In Classics. 42 percent. "), brief)
        XCTAssertTrue(brief.hasSuffix(" remaining."), brief)
        XCTAssertEqual(full, macWords(.full, for: .book(book), in: model))
        XCTAssertTrue(full.hasPrefix(brief), "the full summary begins with the brief one: \(full)")
        XCTAssertTrue(full.contains(" Added "), full)
        XCTAssertTrue(full.contains(" 0 bookmarks."), full)
        XCTAssertFalse(full.contains("File size"), "a file that can't be measured says no size: \(full)")
    }

    /// A folder's row says the Mac's folder summary: its name, "Folder", and
    /// its books counted with the unopened ones among them.
    func testAFoldersSummaryIsTheMacs() throws {
        let classics = BookFolder(name: "Classics")
        let books = [
            PhoneLibraryFixture.book("Emma", in: "Classics"),
            PhoneLibraryFixture.book("Persuasion", in: "Classics", opened: false),
        ]
        let model = PhoneLibraryFixture.model(books: books, folders: [classics])

        let brief = try words(.brief, forRowOf: .folder(classics.id), in: model)
        let full = try words(.full, forRowOf: .folder(classics.id), in: model)

        XCTAssertEqual(brief, "Classics. Folder. 2 books, 1 unopened.")
        XCTAssertEqual(brief, macWords(.brief, for: .folder(classics), in: model))
        XCTAssertEqual(full, macWords(.full, for: .folder(classics), in: model))
        XCTAssertTrue(full.hasPrefix(brief), full)
        XCTAssertTrue(full.hasSuffix(" remaining in total."), full)
    }

    /// The row of a feed's item not downloaded says what the row says, then
    /// what its default action does, as the Mac's item row does; the summary
    /// is tied to the item's own identity, the Mac's selection tag.
    func testAFeedItemsSummaryIsItsRowsWordsAndWhatOpeningDoes() throws {
        let feedID = UUID()
        let row = PhoneRowValue(
            id: .feedItem(feedID: feedID, itemID: "episode-12"),
            label: "The first visit, Not downloaded, March 3, 5 minutes",
            title: "The first visit",
            detail: nil,
            commands: [],
            hint: "Downloads it, then opens it."
        )
        let model = PhoneLibraryFixture.model(books: [])

        let found = try XCTUnwrap(PhoneSpeakInfo.subject(
            of: row, detail: .full, in: model, wordsPerMinute: Self.wordsPerMinute, defaultAudioSpeed: AudioSpeed.normal, now: Self.now
        ))

        XCTAssertEqual(found.id, FeedItemRowContent.selectionID(feedID: feedID, itemID: "episode-12"))
        XCTAssertEqual(
            LibraryInfoSpeaker.text(for: found.subject, detail: .brief, now: Self.now),
            "The first visit, Not downloaded, March 3, 5 minutes."
        )
        XCTAssertEqual(
            LibraryInfoSpeaker.text(for: found.subject, detail: .full, now: Self.now),
            "The first visit, Not downloaded, March 3, 5 minutes. Downloads it, then opens it."
        )
    }

    /// A sentence's row describes nothing, so a press says nothing: it is
    /// pressed, not only asked for its facts, and nothing is announced.
    func testASentencesRowSaysNothing() {
        let model = PhoneLibraryFixture.model(books: [])
        let row = PhoneRowValue.note(.emptyLibrary)

        let said = PhoneSpeakInfo().press(.brief, onRow: row, in: model, settings: SettingsViewModel(initializeServices: false), now: Self.now)

        XCTAssertNil(said)
        XCTAssertEqual(announced, [])
    }

    /// The row of a book, a folder, or a feed that has gone since the row
    /// was drawn says its own words, as the Mac's feed row falls back on the
    /// row's own facts, rather than leave a VoiceOver user with silence.
    func testARowWhoseRecordHasGoneSaysItsOwnWords() {
        let model = PhoneLibraryFixture.model(books: [])
        let gone: [PhoneRowID] = [.book(UUID()), .folder(UUID()), .feed(UUID())]

        for id in gone {
            let row = PhoneRowValue(id: id, label: "Emma, By Jane Austen, 42 percent", title: "Emma", detail: nil, commands: [])
            let said = PhoneSpeakInfo().press(.brief, onRow: row, in: model, settings: SettingsViewModel(initializeServices: false), now: Self.now)

            XCTAssertEqual(said, "Emma, By Jane Austen, 42 percent.", "\(id)")
        }
        XCTAssertEqual(announced.map(\.message), Array(repeating: "Emma, By Jane Austen, 42 percent.", count: 3))
    }

    /// The iPhone leaves out the two notes of a book's full summary that
    /// name what only the Mac has, a book kept on this Mac and a reader
    /// window, and says every other fact as the Mac does; a folder's facts
    /// are the Mac's untouched.
    func testTheIPhoneLeavesOutTheNotesOnlyTheMacHas() {
        var facts = BookInfoFacts(
            title: "Middlemarch", author: "George Eliot", format: "EPUB", folderPath: "Classics", progress: "42 percent",
            timeRemaining: 7_500, isUnopened: false, dateAdded: Self.now.addingTimeInterval(-86_400 * 30), lastOpened: nil,
            bookmarkCount: 3, fileSize: nil, cloudNote: "In Cloud", isKeptOnThisMac: true, isOpenInWindow: true
        )
        let onMac = LibraryInfoWording.full(.book(facts), now: Self.now)
        let onPhone = LibraryInfoWording.full(PhoneSpeakInfo.onPhone(.book(facts)), now: Self.now)
        facts.isKeptOnThisMac = false
        facts.isOpenInWindow = false

        XCTAssertTrue(onMac.contains(KeptOnThisMacNote.text), onMac)
        XCTAssertTrue(onMac.contains(LibraryInfoWording.openInWindowNote), onMac)
        XCTAssertEqual(onPhone, LibraryInfoWording.full(.book(facts), now: Self.now))
        XCTAssertFalse(onPhone.contains(KeptOnThisMacNote.text), onPhone)
        XCTAssertFalse(onPhone.contains(LibraryInfoWording.openInWindowNote), onPhone)
        XCTAssertTrue(onPhone.hasSuffix(" 3 bookmarks. In Cloud."), onPhone)

        let folder = LibraryInfoSubject.folder(
            FolderInfoFacts(name: "Classics", bookCount: 12, unopenedCount: 3, feedCount: 0, subfolderCount: 0, timeRemaining: nil)
        )
        XCTAssertEqual(PhoneSpeakInfo.onPhone(folder), folder)
    }

    // MARK: - What a Row Offers

    /// The two commands are the Mac's, by its names and in its order: Speak
    /// Info, then Speak Full Info.
    func testTheCommandsAreTheMacsInItsOrder() {
        XCTAssertEqual(PhoneSpeakInfo.details, [.brief, .full])
        XCTAssertEqual(PhoneSpeakInfo.details.map(PhoneSpeakInfo.title(of:)), ["Speak Info", "Speak Full Info"])
        XCTAssertEqual(PhoneSpeakInfo.title(of: .brief), ShortcutAction.speakInfo.title)
        XCTAssertEqual(PhoneSpeakInfo.title(of: .full), ShortcutAction.speakFullInfo.title)
        XCTAssertEqual(PhoneLibraryOffer.speakInfoCommands.map(\.action), [.spokenInfo(.brief), .spokenInfo(.full)])
        XCTAssertEqual(PhoneLibraryOffer.speakInfoCommands.map(\.title), ["Speak Info", "Speak Full Info"])
        XCTAssertFalse(PhoneLibraryOffer.speakInfoCommands.contains(where: \.isDestructive))
    }

    /// A book's row and a folder's row offer Speak Info and Speak Full Info
    /// after their own commands, which stay as they were and in their order.
    func testABooksAndAFoldersRowOfferBothAfterTheirOwnCommands() throws {
        let classics = BookFolder(name: "Classics")
        let book = PhoneLibraryFixture.book("Emma")
        let model = PhoneLibraryFixture.model(books: [book, PhoneLibraryFixture.book("Persuasion", in: "Classics")], folders: [classics])
        let rows = PhoneLibraryFixture.rows(of: model).sections.flatMap(\.rows)

        let bookRow = try XCTUnwrap(rows.first { $0.id == .book(book.id) })
        XCTAssertEqual(bookRow.commands.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .setPassword, .remove])
        XCTAssertEqual(
            bookRow.offeredCommands.map(\.action),
            [.bookInfo, .addToReadingList, .moveToFolder, .export, .setPassword, .remove, .spokenInfo(.brief), .spokenInfo(.full)]
        )
        XCTAssertEqual(bookRow.offeredCommands.suffix(2).map(\.title), ["Speak Info", "Speak Full Info"])

        let folderRow = try XCTUnwrap(rows.first { $0.id == .folder(classics.id) })
        XCTAssertEqual(folderRow.offeredCommands.map(\.action), folderRow.commands.map(\.action) + [.spokenInfo(.brief), .spokenInfo(.full)])
        XCTAssertFalse(folderRow.commands.isEmpty)
    }

    /// A feed's row and a feed item's row offer both too, and a sentence's
    /// row, which describes nothing, offers nothing; no row offers a command
    /// twice, since a command's action is its identity in the list.
    func testAFeedsRowsOfferBothAndASentenceOffersNothing() {
        let feedID = UUID()
        let own = PhoneLibraryOffer.Command(action: .bookInfo, title: BookSettingsWording.name)
        for id in [PhoneRowID.feed(feedID), .feedItem(feedID: feedID, itemID: "episode-12")] {
            let row = PhoneRowValue(id: id, label: "Row", title: "Row", detail: nil, commands: [own])
            XCTAssertEqual(row.offeredCommands.map(\.action), [.bookInfo, .spokenInfo(.brief), .spokenInfo(.full)], "\(id)")
            XCTAssertEqual(Set(row.offeredCommands.map(\.id)).count, row.offeredCommands.count, "\(id)")
        }
        XCTAssertEqual(PhoneRowValue.note(.emptyLibrary).offeredCommands, [])
    }

    // MARK: - How It Is Said

    /// With VoiceOver on, a summary is said once, through `PhoneAnnouncer`:
    /// one announcement, after its moment's wait, at the low priority that
    /// queues behind VoiceOver's own speech and never cuts it off.
    func testASummaryIsSaidOnceBehindVoiceOversSpeech() throws {
        let book = PhoneLibraryFixture.book("Emma", by: "Jane Austen")
        let model = PhoneLibraryFixture.model(books: [book])
        let speaker = PhoneSpeakInfo()
        let found = try subject(.brief, ofRow: .book(book.id), in: model)

        let said = speaker.press(.brief, about: found.id, subject: found.subject, voice: nil, wordsPerMinute: Self.wordsPerMinute, now: Self.now)

        let words = macWords(.brief, for: .book(book), in: model)
        XCTAssertEqual(said, words)
        XCTAssertEqual(announced, [VoiceOverAnnouncement(message: words, priority: .low)])
        XCTAssertEqual(delays, [PhoneAnnouncer.delay])
    }

    /// Every press says its summary with VoiceOver on, the full one after
    /// the brief one too: an announcement is never stopped by a second press.
    func testEveryPressSaysItsSummaryWithVoiceOverOn() throws {
        let book = PhoneLibraryFixture.book("Emma", by: "Jane Austen")
        let model = PhoneLibraryFixture.model(books: [book])
        let speaker = PhoneSpeakInfo()

        for detail in [SummaryDetail.brief, .brief, .full] {
            let found = try subject(detail, ofRow: .book(book.id), in: model)
            speaker.press(detail, about: found.id, subject: found.subject, voice: nil, wordsPerMinute: Self.wordsPerMinute, now: Self.now)
        }

        let brief = macWords(.brief, for: .book(book), in: model)
        XCTAssertEqual(announced.map(\.message), [brief, brief, macWords(.full, for: .book(book), in: model)])
        XCTAssertEqual(Set(announced.map(\.priority)), [.low])
    }

    /// A press made from a menu, which closes as it is pressed, waits the
    /// repo's moment for words that must outlast a menu closing
    /// (`VoiceOverAnnouncer.afterSheetDelay`, 0.6 seconds), not the usual
    /// 0.15: VoiceOver returns its focus to the menu's button about 0.35
    /// seconds after the menu closes, and reads it over a summary already
    /// begun. Said still once, at the low priority; a press from a rotor
    /// action keeps the usual moment. Unverified on a device.
    func testAPressFromAMenuWaitsOutVoiceOversReturnToTheButton() throws {
        let book = PhoneLibraryFixture.book("Emma", by: "Jane Austen")
        let model = PhoneLibraryFixture.model(books: [book])
        let speaker = PhoneSpeakInfo()
        let found = try subject(.brief, ofRow: .book(book.id), in: model)

        speaker.press(.brief, about: found.id, subject: found.subject, voice: nil, wordsPerMinute: Self.wordsPerMinute, now: Self.now, afterMenu: true)
        speaker.press(.brief, about: found.id, subject: found.subject, voice: nil, wordsPerMinute: Self.wordsPerMinute, now: Self.now)

        XCTAssertEqual(delays, [VoiceOverAnnouncer.afterSheetDelay, PhoneAnnouncer.delay])
        XCTAssertGreaterThan(VoiceOverAnnouncer.afterSheetDelay, 0.35, "later than the focus's return to the button")
        XCTAssertEqual(Set(announced.map(\.priority)), [.low])
        XCTAssertEqual(announced.count, 2)
    }

    /// The Library row's context menu performs the two commands in their
    /// menu form, which waits; the row's VoiceOver actions perform them as
    /// they are. Every other command is the same in both.
    func testTheContextMenuPerformsTheTwoCommandsInTheirMenuForm() {
        XCTAssertEqual(PhoneLibraryOffer.Action.spokenInfo(.brief).inMenu, .spokenInfoFromMenu(.brief))
        XCTAssertEqual(PhoneLibraryOffer.Action.spokenInfo(.full).inMenu, .spokenInfoFromMenu(.full))
        XCTAssertEqual(PhoneLibraryOffer.Action.bookInfo.inMenu, .bookInfo)
        XCTAssertEqual(PhoneLibraryOffer.Action.remove.inMenu, .remove)
        XCTAssertFalse(PhoneLibraryOffer.speakInfoCommands.map(\.action).contains(.spokenInfoFromMenu(.brief)), "no row offers the menu form")
    }

    // MARK: - Helpers

    /// The row `id` of `model`'s list at `location`, as the iPhone builds it.
    private func row(
        _ id: PhoneRowID,
        in model: LibraryViewModel,
        at location: LibraryLocation = LibraryLocation(category: .folders, folderPath: "")
    ) throws -> PhoneRowValue {
        let rows = PhoneLibraryFixture.rows(of: model, at: location).sections.flatMap(\.rows)
        return try XCTUnwrap(rows.first { $0.id == id }, "No row \(id) among \(rows.map(\.label))")
    }

    /// The facts the iPhone gathers for the row `id`, for `detail`.
    private func subject(
        _ detail: SummaryDetail,
        ofRow id: PhoneRowID,
        in model: LibraryViewModel,
        at location: LibraryLocation = LibraryLocation(category: .folders, folderPath: ""),
        defaultAudioSpeed: Double = AudioSpeed.normal
    ) throws -> (id: UUID, subject: LibraryInfoSubject) {
        try XCTUnwrap(PhoneSpeakInfo.subject(
            of: try row(id, in: model, at: location),
            detail: detail,
            in: model,
            wordsPerMinute: Self.wordsPerMinute,
            defaultAudioSpeed: defaultAudioSpeed,
            now: Self.now
        ))
    }

    /// What the iPhone says for the row `id`: its facts, as the iPhone says
    /// them, in the shared wording.
    private func words(
        _ detail: SummaryDetail,
        forRowOf id: PhoneRowID,
        in model: LibraryViewModel,
        at location: LibraryLocation = LibraryLocation(category: .folders, folderPath: ""),
        defaultAudioSpeed: Double = AudioSpeed.normal
    ) throws -> String {
        let found = try subject(detail, ofRow: id, in: model, at: location, defaultAudioSpeed: defaultAudioSpeed)
        return LibraryInfoSpeaker.text(for: PhoneSpeakInfo.onPhone(found.subject), detail: detail, now: Self.now)
    }

    /// What the Mac's Library speaks for `row`, gathered and worded by the
    /// Mac's own code (`LibraryView.speakSelectedInfo`'s steps).
    private func macWords(
        _ detail: SummaryDetail,
        for row: LibraryInfoRow,
        in model: LibraryViewModel,
        defaultAudioSpeed: Double = AudioSpeed.normal
    ) -> String {
        let subject = LibraryInfoSubject(
            row,
            library: model,
            feedFolders: .following(model.feeds),
            wordsPerMinute: Self.wordsPerMinute,
            defaultAudioSpeed: defaultAudioSpeed,
            cloudStates: .shared,
            keptBooks: .shared,
            measuresFileSize: detail == .full,
            now: Self.now
        )
        return LibraryInfoSpeaker.text(for: subject, detail: detail, now: Self.now)
    }
}
