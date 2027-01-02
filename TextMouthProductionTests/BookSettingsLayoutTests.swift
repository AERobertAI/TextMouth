import XCTest
@testable import TextMouth
@testable import TextMouthParsers

extension BookSettingsLayout {
    /// The names and values to read under every heading, in order.
    var facts: [BookInfoDetail] {
        sections.flatMap(\.rows).compactMap { row in
            if case .fact(let detail) = row { detail } else { nil }
        }
    }
}

/// What Book Settings holds for each kind of book (FR112): its headings, in one
/// order on the Mac and the iPhone, and the rows under them. Both bundles run
/// this file, since both apps draw this one list.
final class BookSettingsLayoutTests: XCTestCase {
    typealias Layout = BookSettingsLayout

    // MARK: - Fixtures

    /// A book of the listener's own, in a package, with a file of `format`.
    private func book(_ format: BookFormat, _ file: String = "book.txt", change: (inout Book) -> Void = { _ in }) -> Book {
        var book = Book(
            title: "Harbour Soundings", author: "Ines Varga", format: format, filePath: "/nowhere/\(file)", md5Hash: "layout",
            tmbDirectoryName: "Harbour Soundings.tmb"
        )
        change(&book)
        return book
    }

    /// A page saved from the web, which keeps its address.
    private func webPage() throws -> Book {
        let address = try XCTUnwrap(URL(string: "https://atlas.example/pier"))
        return book(.html, "page.html") { $0.webSource = WebSource(address: address) }
    }

    /// `book` as an item of some feed.
    private func inItsFeed(_ book: Book) -> Book {
        var item = book
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:1")
        return item
    }

    /// The details an EPUB's file keeps.
    private let epubMetadata = EPUBMetadata(
        title: "Harbour Soundings", author: "Ines Varga", publisher: "Quay Press", publicationDate: "2019-04-02",
        isbn: "", language: "en", identifier: "urn:quay:7", epubVersion: "3.0"
    )

    /// The headings of `layout`, in order.
    private func headings(_ layout: Layout) -> [String] { layout.sections.map(\.heading) }

    /// The rows of `layout` under `part`; none for a part that isn't there.
    private func rows(_ part: Layout.Part, in layout: Layout) -> [Layout.Row] {
        layout.sections.first { $0.part == part }?.rows ?? []
    }

    /// The names of the facts under `part`.
    private func names(_ part: Layout.Part, in layout: Layout) -> [String] {
        rows(part, in: layout).compactMap { row in
            if case .fact(let detail) = row { detail.label } else { nil }
        }
    }

    // MARK: - Dates

    /// The publication date and an audiobook's year are said in words, and a date that calibre doesn't know has no row.
    func testDatesAreSaidInWords() {
        func value(of label: String, in info: LibraryBookInfo, _ format: BookFormat) -> String? {
            Layout(of: book(format), info: info).facts.first { $0.label == label }?.value
        }
        var published = epubMetadata
        XCTAssertEqual(value(of: "Publication Date", in: .epub(published, isCloudOnly: false), .epub), "April 2, 2019")
        published.publicationDate = "2026-11-07T00:10:27.614674+00:00"
        XCTAssertEqual(value(of: "Publication Date", in: .epub(published, isCloudOnly: false), .epub), "November 7, 2026")
        published.publicationDate = "0101-01-01T00:00:00+00:00"
        XCTAssertNil(value(of: "Publication Date", in: .epub(published, isCloudOnly: false), .epub))

        var audio = AudioMetadata()
        audio.year = "2016-02-05T08:00:00Z"
        XCTAssertEqual(value(of: "Year", in: .audio(audio, isCloudOnly: false), .audio), "February 5, 2016")
    }

    // MARK: - The Headings

    /// A book read aloud begins with its voice, an audiobook with its sound,
    /// and what only one kind of file has stands under that kind's name. A
    /// heading with nothing under it isn't there.
    func testTheHeadingsOfEachKindOfBook() throws {
        let voice = "Voice and Speed", audio = "Audio", details = "Details", file = "File"
        XCTAssertEqual(headings(Layout(of: book(.epub), info: .epub(epubMetadata, isCloudOnly: false))), [voice, details, file])
        XCTAssertEqual(headings(Layout(of: book(.audio), info: .audio(AudioMetadata(), isCloudOnly: false))), [audio, details, file])

        let braille = book(.braille, "book.brf")
        XCTAssertEqual(headings(Layout(of: braille, info: .simple)), [voice, details, braille.format.displayName, file])
        let text = book(.txt) { ($0.sourceFilePath, $0.textEncoding) = ("/nowhere/book.txt", "windows-1251") }
        XCTAssertTrue(text.offersTextEncodingChoice, "The text book must have a row of its kind, or this proves less")
        XCTAssertEqual(headings(Layout(of: text, info: .simple)), [voice, details, text.format.displayName, file])

        let page = try webPage()
        XCTAssertEqual(headings(Layout(of: page, info: .simple)), [voice, details, "Web Page", file])
        XCTAssertEqual(headings(Layout(of: book(.audio), info: .simple, offersNarration: true)), [audio, details, "Audiobook", file])
    }

    // MARK: - Voice and Speed

    /// All that the reader's voice sheet had, in its order; an audiobook has
    /// its own speed and pitch, and no voice.
    func testTheRowsOfAVoiceAndOfAnAudiobook() {
        let read = Layout(of: book(.epub), info: .simple)
        XCTAssertEqual(rows(.playback, in: read), [
            .language, .voice, .preview, .slider(.speed), .slider(.pitch), .headingPause, .endOfBook, .saveToGlobal, .reset,
        ])
        let played = Layout(of: book(.audio), info: .simple)
        XCTAssertEqual(rows(.playback, in: played), [
            .slider(.audioSpeed), .slider(.audioPitch), .headingPause, .endOfBook, .saveToGlobal, .reset,
        ])
    }

    /// Where a feed, a folder, or the Reading List around the book has a voice
    /// or speed of its own, the sheet begins with whose they are and the switch
    /// that lets the book, or only this episode, keep its own, in place of
    /// Reset (FR23).
    func testABookInAPlaceWithItsOwnSettingsBeginsWithTheSwitch() {
        for item in [book(.epub), inItsFeed(book(.audio))] {
            let alone = rows(.playback, in: Layout(of: item, info: .simple))
            let inAPlace = rows(.playback, in: Layout(of: item, info: .simple, liesInAPlace: true))
            XCTAssertEqual(alone.last, .reset)
            XCTAssertEqual(inAPlace, [.ownSettings] + alone.dropLast())
        }
    }

    // MARK: - Details

    /// An EPUB's details are its file's, each left out while it is empty, and
    /// Edit Details… stands under them all.
    func testAnEPUBsDetailsEndWithEditDetails() {
        let layout = Layout(of: book(.epub), info: .epub(epubMetadata, isCloudOnly: false))
        XCTAssertEqual(names(.details, in: layout), [
            "Title", "Author", "Publisher", "Publication Date", "Language", "Identifier", "EPUB Version",
        ])
        XCTAssertEqual(rows(.details, in: layout).last, .editDetails)
        XCTAssertFalse(rows(.details, in: layout).contains(.inCloud))
    }

    /// Full information offers the same publication details whether a
    /// book was a recording, plain text, or a structured book.
    func testEveryKindOfBookShowsItsPublication() {
        for format in [BookFormat.audio, .txt, .epub, .braille] {
            let row = book(format) {
                $0.epubPublisher = "Quay Press"
                $0.epubPublicationDate = "1981-05"
                $0.epubLanguage = "nl"
            }
            let info: LibraryBookInfo = switch format {
            case .audio: .audio(row.storedAudioMetadata, isCloudOnly: true)
            case .epub: .epub(row.storedEPUBMetadata, isCloudOnly: true)
            default: .simple
            }
            let facts = Layout(of: row, info: info).facts
            XCTAssertEqual(facts.first { $0.label == "Publisher" }?.value, "Quay Press")
            XCTAssertEqual(facts.first { $0.label == "Publication Date" }?.value, "May 1981")
            XCTAssertEqual(facts.first { $0.label == "Language" }?.value, "nl")
        }
    }

    /// Every entry is in full information. Keep commas in a subject and
    /// keep the role beside the person it belongs to.
    func testFullInformationDoesNotShortenTheNewDetails() {
        var named = NamedDetails()
        named.setContributors([
            .init("B. Webb", role: "trl"), .init("S. Cole", role: "edt"), .init("J. Das", role: "ill"),
            .init("calibre (5.36.0) [http://calibre-ebook.com]", role: "bkp"),
            .init("calibre (9.18.0) [http://calibre-ebook.com]"),
        ])
        named.subjects = ["Maps, early", "Europe"]
        named.bookDescription = "Part one.\n\nPart two."
        let row = book(.txt) {
            $0.details = BookDetails(named)
            $0.epubPublisher = "Quay Press"
            $0.epubPublicationDate = "1981"
            $0.epubLanguage = "en"
            $0.epubISBN = "9780306406157"
        }
        let layout = Layout(of: row, info: .simple)
        XCTAssertEqual(names(.details, in: layout), [
            "Title", "Author", "Translator", "Publisher", "Publication Date", "Description", "Language", "ISBN", "Subject", "Editor",
            "Contributor",
        ])
        let facts = layout.facts
        XCTAssertEqual(facts.first { $0.label == "Translator" }?.value, "B. Webb")
        XCTAssertEqual(facts.first { $0.label == "Editor" }?.value, "S. Cole")
        XCTAssertEqual(facts.first { $0.label == "Contributor" }?.value, "J. Das: illustrations")
        XCTAssertEqual(facts.first { $0.label == "Description" }?.value, named.bookDescription)
        XCTAssertEqual(facts.first { $0.label == "Subject" }?.value, "Maps, early and Europe")
    }

    /// A code that books often give is said in words. A rare one, and what the listener wrote, stay, and a code for any
    /// contributor adds nothing to the row's name.
    func testAContributorsRoleIsSaidInWords() {
        let said = ["ill": "J. Das: illustrations", "win": "J. Das: introduction", "stn": "J. Das: stn", "drew the maps": "J. Das: drew the maps",
                    "ctb": "J. Das", "": "J. Das"]
        for (role, value) in said {
            var named = NamedDetails()
            named.contributors = [.init("J. Das", role: role)]
            let row = book(.txt) { $0.details = BookDetails(named) }
            XCTAssertEqual(Layout(of: row, info: .simple).facts.first { $0.label == "Contributor" }?.value, value, role)
        }
    }

    /// A row says how many names remain, but Book Settings gives the
    /// listener every name in order, including the comma in a surname.
    func testAllAuthorsInDetailsAndTwoInTheRow() throws {
        let names = ["Varga, Ines", "Jo Duval", "Paola Conti", "Lars Lund"]
        let listed = book(.epub) {
            $0.author = "Varga, Ines"
            $0.details = BookDetails(NamedDetails(authors: names))
        }
        var metadata = epubMetadata
        metadata.author = listed.author
        metadata.details = listed.namedDetails
        let layout = Layout(of: listed, info: .epub(metadata, isCloudOnly: false))
        let credit = try XCTUnwrap(layout.facts.first { $0.label == "Author" })
        XCTAssertEqual(credit.value, "Varga, Ines, Jo Duval, Paola Conti, and Lars Lund")
        XCTAssertEqual(listed.briefAuthor, "Varga, Ines, Jo Duval, and 2 more")
        XCTAssertEqual(Book.authorCredit(first: "A", listed: ["A", "B"], full: false), "A and B")
    }

    /// A hand-entered name without a list means the same thing when the
    /// EPUB is available as when only the library row can be read (B396).
    func testBookSettingsDoesNotAddFileAuthorsToAnEditedCredit() {
        var file = epubMetadata
        file.details = NamedDetails(authors: [file.author, "Jo Duval"])
        var row = book(.epub)
        XCTAssertEqual(row.mergingEditableEPUBMetadata(file).details.authors, file.details.authors)
        row.author = "I. Varga"
        XCTAssertNil(row.mergingEditableEPUBMetadata(file).details.authors)
        row.author = file.author
        row.markEditedByHand([.author])
        XCTAssertNil(row.mergingEditableEPUBMetadata(file).details.authors)
        row.details.authors = ["Ines Varga", "Paola Conti"]
        XCTAssertEqual(row.mergingEditableEPUBMetadata(file).details.authors, row.details.authors)
    }

    /// The series, its number, and the narrator stand after the author.
    func testTheSeriesAndTheNarratorFollowTheAuthor() {
        var metadata = AudioMetadata(title: "Harbour Soundings", artist: "Ines Varga", album: "Tides")
        metadata.details = NamedDetails(series: "Harbours", number: "2", narrators: ["Ute Halvorsen"])
        let layout = Layout(of: book(.audio), info: .audio(metadata, isCloudOnly: true))
        XCTAssertEqual(names(.details, in: layout), ["Title", "Artist", "Series", "Number in Series", "Narrator", "Album"])
        XCTAssertEqual(rows(.details, in: layout).first, .inCloud, "Some details wait for the download")
    }

    /// A feed's episode or article says why its details can't be edited, names
    /// its feed, and has nothing to edit, to read again, or to keep on every
    /// device.
    func testAFeedsItemHasNothingToEdit() throws {
        let page = inItsFeed(try webPage())
        let episode = inItsFeed(book(.audio))
        for item in [page, episode] {
            let layout = Layout(of: item, info: .simple, feedTitle: "City Notes", offersNarration: true, syncIsOn: true)
            XCTAssertEqual(layout.sections.map(\.part), [.playback, .details, .file])
            XCTAssertEqual(rows(.details, in: layout).first, .whyReadOnly)
            XCTAssertEqual(names(.details, in: layout), ["Title", "Author", "Feed"])
            XCTAssertFalse(rows(.details, in: layout).contains(.editDetails))
            XCTAssertFalse(rows(.file, in: layout).contains(.keptOnAllDevices))
            XCTAssertEqual(rows(.file, in: layout).last, .keptCopies)
        }
        // Its voice and speed can be changed as any book's.
        XCTAssertTrue(rows(.playback, in: Layout(of: page, info: .simple)).contains(.voice))
    }

    // MARK: - The Kind of File

    /// Each kind has only the rows that belong to it: a BRF its code and its
    /// characters, a web page its address, an audiobook its narrator.
    func testTheRowsOfEachKind() {
        XCTAssertEqual(rows(.kind, in: Layout(of: book(.braille, "book.brf"), info: .simple)), [.reread(.brailleCode), .reread(.brailleFileCharacters)])
        XCTAssertEqual(rows(.kind, in: Layout(of: book(.epub), info: .simple)), [])
        XCTAssertEqual(rows(.kind, in: Layout(of: book(.audio), info: .simple, offersNarration: true)), [.narration])
        XCTAssertEqual(rows(.kind, in: Layout(of: book(.audio), info: .simple, offersChapterNames: true)), [.chapterNames])
    }

    /// A braille book of a feed names its code, which only its feed's download
    /// could read again.
    func testAFeedsBrailleNamesItsCode() {
        let item = inItsFeed(book(.braille, "book.brf") { $0.brailleTable = "en-ueb-g2.ctb" })
        XCTAssertEqual(rows(.kind, in: Layout(of: item, info: .simple)), [.reread(.plainBrailleCode)])
    }

    // MARK: - The File

    /// The format, the dates, the words, the pictures, and where the book is
    /// kept, in that order; what isn't known, or needs sync, is left out.
    func testTheRowsOfTheFile() {
        let opened = Date(timeIntervalSince1970: 1_790_000_000)
        let full = book(.epub) { ($0.lastOpened, $0.totalWordCount) = (opened, 1_240) }
        let layout = Layout(of: full, info: .simple, syncIsOn: true)
        XCTAssertEqual(names(.file, in: layout), ["Format", "Added", "Last Opened", "Word Count"])
        XCTAssertEqual(rows(.file, in: layout).suffix(3), [.pictures, .keptOnAllDevices, .keptCopies])

        let new = Layout(of: book(.audio), info: .audio(AudioMetadata(fileFormat: "M4B"), isCloudOnly: false))
        XCTAssertEqual(names(.file, in: new), ["Format", "Added"])
        XCTAssertEqual(new.facts.first { $0.label == "Format" }?.value, "M4B", "The recording's own format says more than Audio")
        XCTAssertEqual(rows(.file, in: new).last, .keptCopies)
        XCTAssertFalse(rows(.file, in: new).contains(.keptOnAllDevices), "Without sync there is nothing to keep it on")
    }

    // MARK: - The Names

    /// The sheet and its command have one name, which stays the shortcut's
    /// stored one: a key the listener recorded for Book Info opens it.
    func testTheShortcutRecordedForBookInfoOpensBookSettings() {
        XCTAssertEqual(BookSettingsWording.name, "Book Settings")
        XCTAssertEqual(BookSettingsWording.title(of: "Canal Survey"), "Book Settings: Canal Survey")
        XCTAssertEqual(ShortcutAction(rawValue: "Book Info"), .showBookInfo)
        XCTAssertEqual(ShortcutAction.showBookInfo.title, "Book Settings")
        XCTAssertEqual(BookSettingsWording.editDetailsButton, "Edit Details…")
    }

    /// A feed's own sheet has the name of a folder's: Feed Settings.
    func testFeedInfoIsFeedSettings() {
        XCTAssertEqual(FeedWording.feedInfoName, "Feed Settings")
    }
}
