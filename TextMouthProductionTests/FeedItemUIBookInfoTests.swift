import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// What an episode or article loses while it belongs to its feed (FR11,
/// branch C; the user's answer to late question 4): the details in its Book
/// Settings are only to read, in the Library and in the reader, with a line
/// saying why and no Edit Details…; and its transcript is never cleaned up,
/// while it can still be made and deleted. A book of the library's own keeps
/// all of these.
@MainActor
final class FeedItemUIBookInfoTests: XCTestCase {

    // MARK: - Which Details

    /// The details of an episode or article in its feed can't be edited, those
    /// of any book of the library's own can, and the line under the heading
    /// says why and the way out, Move to Library… (FR11, branch D).
    func testAFeedItemsDetailsAreOnlyToRead() {
        XCTAssertFalse(Self.book.hasReadOnlyBookInfo)
        XCTAssertFalse(Self.audiobook.hasReadOnlyBookInfo)
        XCTAssertTrue(Self.episode.hasReadOnlyBookInfo)
        XCTAssertTrue(Self.article.hasReadOnlyBookInfo)
        XCTAssertEqual(
            BookSettingsWording.whyReadOnly(isArticle: false),
            "An episode's details come from its feed; Move to Library… makes it a book you can edit."
        )
        XCTAssertEqual(
            BookSettingsWording.whyReadOnly(isArticle: true),
            "An article's details come from its feed; Move to Library… makes it a book you can edit."
        )
    }

    /// An episode's details, in order, as its tags and the library give
    /// them: its title, artist, feed, album, genre, the measured duration
    /// shown as the clock shows it and spoken in words, its format, and
    /// when it was added and last opened; a detail without a value is left
    /// out, a duration never measured is the tags' as given, and a feed
    /// whose record is gone is not named.
    func testAnEpisodesDetails() {
        var episode = Self.episode
        episode.audioDuration = 3_840
        episode.lastOpened = Self.opened
        let metadata = AudioMetadata(
            title: "Ep. 368", artist: "Small Hours Audio", album: "Finish It!", genre: "Podcast", year: "",
            duration: "1:04:00", fileFormat: "MP3"
        )

        let details = BookSettingsLayout(of: episode, info: .audio(metadata, isCloudOnly: false), feedTitle: "Finish It!").facts

        XCTAssertEqual(details, [
            BookInfoDetail(label: "Title", value: "Ep. 368"),
            BookInfoDetail(label: "Artist", value: "Small Hours Audio"),
            BookInfoDetail(label: "Feed", value: "Finish It!"),
            BookInfoDetail(label: "Album", value: "Finish It!"),
            BookInfoDetail(label: "Genre", value: "Podcast"),
            BookInfoDetail(label: "Duration", value: "1:04:00", spokenValue: "1 hour, 4 minutes"),
            BookInfoDetail(label: "Format", value: "MP3"),
            BookInfoDetail(label: "Added", value: FeedWording.itemDate(Self.added)),
            BookInfoDetail(label: "Last Opened", value: FeedWording.itemDate(Self.opened)),
        ])

        episode.audioDuration = nil
        let unmeasured = BookSettingsLayout(of: episode, info: .audio(metadata, isCloudOnly: true)).facts
        XCTAssertEqual(unmeasured.first { $0.label == "Duration" }, BookInfoDetail(label: "Duration", value: "1:04:00"))
        XCTAssertFalse(unmeasured.contains { $0.label == "Feed" }, "a feed whose record is gone was named")
        XCTAssertTrue(LibraryBookInfo.audio(metadata, isCloudOnly: true).isCloudOnly)
        XCTAssertFalse(LibraryBookInfo.simple.isCloudOnly)
    }

    /// An article's details: its title, author, feed, format, when it was
    /// added, and its word count; it was never opened, so no last opening.
    func testAnArticlesDetails() {
        var article = Self.article
        article.totalWordCount = 1_240

        XCTAssertEqual(BookSettingsLayout(of: article, info: .simple, feedTitle: "City Notes").facts, [
            BookInfoDetail(label: "Title", value: "Night trams"),
            BookInfoDetail(label: "Author", value: "Wren Oduya"),
            BookInfoDetail(label: "Feed", value: "City Notes"),
            BookInfoDetail(label: "Format", value: "HTML"),
            BookInfoDetail(label: "Added", value: FeedWording.itemDate(Self.added)),
            BookInfoDetail(label: "Word Count", value: 1_240.interfaceFormatted()),
        ])
    }

    /// An article's word count is written in the interface's digits, its
    /// thousands marked (B94).
    func testAnArticlesWordCountIsWrittenAsTheInterfaceWritesNumbers() {
        var article = Self.article
        article.totalWordCount = 1_240

        for (language, region, shown) in [("en", "US", "1,240"), ("de", "DE", "1.240"), ("ar", "EG", "١٬٢٤٠")] {
            let values = InterfaceLanguage.withScope(language: language, region: region) {
                BookSettingsLayout(of: article, info: .simple, feedTitle: "City Notes").facts.map(\.value)
            }
            XCTAssertTrue(values.contains(shown), "\(language)_\(region): \(values)")
        }
    }

    /// Under a Spanish interface every label of an episode's and an
    /// article's details reads in Spanish: none is its English text (B35).
    func testTheDetailsLabelsFollowTheInterfaceLanguage() {
        var episode = Self.episode
        episode.audioDuration = 3_840
        episode.lastOpened = Self.opened
        var article = Self.article
        article.totalWordCount = 1_240
        let metadata = AudioMetadata(
            title: "Ep. 368", artist: "Small Hours Audio", album: "Finish It!", genre: "Podcast", year: "2026",
            duration: "1:04:00", fileFormat: "MP3"
        )
        let english: Set = ["Title", "Artist", "Feed", "Album", "Genre", "Year", "Duration", "Format", "Author", "Added",
                            "Word Count", "Last Opened"]

        let labels = InterfaceLanguage.$scopedLanguage.withValue("es") {
            (BookSettingsLayout(of: episode, info: .audio(metadata, isCloudOnly: false), feedTitle: "Finish It!").facts
                + BookSettingsLayout(of: article, info: .simple, feedTitle: "City Notes").facts).map(\.label)
        }

        XCTAssertEqual(labels.count, 16, "a detail was left out: \(labels)")
        XCTAssertEqual(labels.filter(english.contains), [])
        XCTAssertEqual(Array(labels.prefix(3)), ["Título", "Artista", "Canal"])
    }

    // MARK: - The Sheets as Drawn

    /// A feed item's Book Settings has no Edit Details…, which a book of the
    /// library's own has, hosted the same way; no field of either takes typing.
    func testOnlyABookOfTheLibrarysOwnHasEditDetails() throws {
        for (book, info, edits) in [
            (Self.book, LibraryBookInfo.simple, true),
            (Self.episode, .audio(AudioMetadata(title: "Ep. 368"), isCloudOnly: false), false),
        ] {
            let sheet = try bookSettingsSheet(of: book, info: info)
            withHostedView(sheet, size: NSSize(width: 480, height: 600), until: { self.offers(CommonWording.done, in: $0) }) { hosting in
                XCTAssertEqual(offers(BookSettingsWording.editDetailsButton, in: hosting), edits, "\(book.title): \(clientDump(in: hosting))")
                XCTAssertEqual(editableTextFields(in: hosting).count, 0, "\(book.title): a field in Book Settings takes typing")
            }
        }
    }

    /// Whether `view` has a button called `name`.
    private func offers(_ name: String, in view: NSView) -> Bool {
        accessibilityElements(labelled: name, in: view).contains { $0.accessibilityRole() == .button }
    }

    /// The reader's Book Settings for an article downloaded from its feed names
    /// the feed and has no Edit Details….
    func testTheReadersDetailsOfAFeedItemAreOnlyToRead() async throws {
        let world = try FeedTestWorld(self, label: "FeedItemUIReaderInfo")
        let page = "<html><body><article><h2>Night trams</h2><p>The tram climbs past the depot.</p></article></body></html>"
        world.server.serve("/stories/trams", StubResponse(headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(page.utf8)))
        let item = FeedXML.Item(
            guid: "story-1", title: "Night trams", published: world.day(-1),
            description: "Which routes still run [...]", link: world.server.url("/stories/trams").absoluteString
        )
        world.server.serve("/feed.xml", .feed(FeedXML.rss(title: "City Notes", items: [item])))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:story-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:story-1")
        XCTAssertTrue(book.hasReadOnlyBookInfo)
        XCTAssertEqual(world.library.feedTitle(of: book), "City Notes")

        let reader = try openReader(for: book, in: world)
        await waitFor("the article loads in its reader") { !reader.isLoading }
        XCTAssertNil(reader.errorMessage)
        withHostedView(
            ReaderBookSettingsSheet(viewModel: reader), size: NSSize(width: 480, height: 600),
            until: { !self.accessibilityElements(labelled: "Feed, City Notes", in: $0).isEmpty }
        ) { hosting in
            XCTAssertFalse(accessibilityElements(labelled: "Feed, City Notes", in: hosting).isEmpty, clientDump(in: hosting))
            XCTAssertFalse(offers(BookSettingsWording.editDetailsButton, in: hosting), clientDump(in: hosting))
        }
    }

    // MARK: - Transcript Cleanup

    /// A transcribed episode in its feed offers Retranscribe Audio…, Clean Up
    /// Transcript (Experimental)…, and Delete Transcript…, since a
    /// transcript is the listener's own work, but not Edit Audio…; an
    /// audiobook of the library's own offers all of them.
    func testAFeedEpisodesTranscriptCanBeCleanedUp() {
        let episode = Self.episode
        let audiobook = Self.audiobook
        XCTAssertEqual(
            LibraryAudioCommand.commands(for: [episode], isTranscribed: { _ in true }),
            [.retranscribe(episode), .cleanUpTranscript(episode), .deleteTranscript(episode)]
        )
        XCTAssertEqual(
            LibraryAudioCommand.commands(for: [audiobook], isTranscribed: { _ in true }),
            [.editAudio(audiobook), .retranscribe(audiobook), .cleanUpTranscript(audiobook), .deleteTranscript(audiobook)]
        )
        XCTAssertTrue(LibraryAudioCommand.isTranscribable(episode))
        XCTAssertFalse(LibraryAudioCommand.isAudioEditable(episode))
        XCTAssertTrue(LibraryAudioCommand.isTranscribable(audiobook))
    }

    // MARK: - Helpers

    /// When the books below were added.
    private static let added = Date(timeIntervalSince1970: 1_791_000_000)
    /// When the episode below was last opened, in the tests that open it.
    private static let opened = Date(timeIntervalSince1970: 1_791_086_400)

    /// A text book of the library's own.
    private static let book = Book(title: "Field notes", author: "Ines Varga", format: .txt, filePath: "/notes.txt", md5Hash: "")

    /// An audiobook of the library's own, in a package of its own.
    private static let audiobook = Book(
        title: "Breakwater Soundings", format: .audio, filePath: "/Breakwater.m4a", md5Hash: "", tmbDirectoryName: "Breakwater.tmb"
    )

    /// An episode in its feed, in a package of its own.
    private static var episode: Book {
        var episode = Book(
            title: "Ep. 368", format: .audio, filePath: "/Ep. 368.m4a", md5Hash: "", tmbDirectoryName: "Ep. 368.tmb",
            feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:368")
        )
        episode.dateAdded = added
        return episode
    }

    /// An article in its feed.
    private static var article: Book {
        var article = Book(
            title: "Night trams", author: "Wren Oduya", format: .html, filePath: "/Night trams.html", md5Hash: "",
            tmbDirectoryName: "Night trams.tmb", feedLink: FeedBookLink(feedID: UUID(), itemID: "guid:story-1")
        )
        article.dateAdded = added
        return article
    }

    /// A reader of `book` in `world`'s library, as a reader window makes
    /// one, with settings of the test's own; closed when the test ends.
    private func openReader(for book: Book, in world: FeedTestWorld) throws -> ReaderViewModel {
        let configFile = try makeSandboxDirectory("FeedItemUIReaderConfig").appendingPathComponent("config.json")
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("FeedItemUIReaderSettings"),
            configService: makeConfigService(fileURL: configFile)
        )
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: world.library,
            settingsViewModel: settings,
            substitutionService: TextSubstitutionService(rules: []),
            autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: NotificationCenter(),
            renderScheduler: nil
        )
        addTeardownBlock { @MainActor in reader.close() }
        return reader
    }
}
