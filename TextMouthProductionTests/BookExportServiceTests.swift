import XCTest
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthBase
@testable import TextMouthParsers

/// What a book can export, and the export itself (FR05): every kind a
/// book's package holds, each with its suggested name and size, copied into
/// a folder without writing over anything, and never downloading a file
/// that is only in the cloud.
///
/// Every book lives in a library folder of the test's own, and every export
/// goes to a sandbox folder; nothing reaches the user's Documents. A hosted
/// test cannot make a real dataless file, so the cloud is a
/// `MaintenanceFileAccess` that names the files it pretends are dataless,
/// and the reads it refuses as the system refuses one.
@MainActor
final class BookExportServiceTests: XCTestCase {

    // MARK: - Listing

    /// A text book offers its own file under its own name, its Markdown,
    /// and its reading text, in that order, each sized from the file it
    /// comes from, none in the cloud.
    func testATextBookOffersItsOwnFileItsMarkdownAndItsReadingText() throws {
        let world = try makeIntegrationWorld("Export Text Offer")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let stem = BookExportService.fileNameStem(for: book.title)
        let cache = MarkdownCacheService.cacheURL(for: book)

        let offer = BookExportService.offer(for: book)

        XCTAssertFalse(offer.isPackageInCloud)
        XCTAssertEqual(offer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio])
        XCTAssertEqual(
            offer.items.map(\.suggestedName),
            ["Harbour Pilots.md", "\(stem) - Text.md", "\(stem) - Text.txt", "\(stem) - Audio.m4b"]
        )
        XCTAssertEqual(offer.item(.originalFile)?.byteCount, try byteCount(of: book.bookFileURL))
        XCTAssertEqual(offer.item(.markdown)?.byteCount, try byteCount(of: cache))
        XCTAssertEqual(offer.item(.plainText)?.byteCount, try byteCount(of: cache), "the Markdown's size stands for the text's")
        XCTAssertEqual(
            offer.item(.markdown)?.files.map(\.source),
            [.converted(from: cache, book: ExportBookDetails(book), by: .markdown)],
            "the Markdown is written from content.md, not copied"
        )
        XCTAssertEqual(offer.item(.plainText)?.files.map(\.source), [.readingText(fromMarkdown: cache)])
        XCTAssertTrue(offer.items.allSatisfy { !$0.isInCloud && $0.folderName == nil })
    }

    /// A multi-file audiobook offers its audio, and its headings as a chapter
    /// list (FMT24): its tracks, together in a folder named after the book,
    /// in the order it plays them, each numbered and named for its chapter.
    func testAMultiFileAudiobookOffersItsTracksNamedForTheirChapters() throws {
        let world = try makeIntegrationWorld("Export Audio Offer")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1, 1])
        let index = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)

        let offer = BookExportService.offer(for: book)

        XCTAssertEqual(offer.items.map(\.kind), [.audio, .headings])
        let audio = try XCTUnwrap(offer.item(.audio))
        XCTAssertEqual(audio.folderName, "Tide Clock Recordings")
        XCTAssertEqual(audio.suggestedName, "Tide Clock Recordings")
        XCTAssertEqual(audio.files.map { $0.source.url.lastPathComponent }, ["01.wav", "02.wav", "03.wav"])
        XCTAssertEqual(
            audio.files.map(\.path),
            index.chapters.enumerated().map { number, chapter in
                "0\(number + 1) - \(BookExportService.safeFileName(chapter.title, fallback: "")).wav"
            }
        )
        let tracks = try audio.files.map { try byteCount(of: $0.source.url) }
        XCTAssertEqual(audio.byteCount, tracks.reduce(0, +))
        XCTAssertFalse(audio.isInCloud)
    }

    /// A segmented audiobook, as a DAISY audiobook is read, offers each of
    /// its files once, in the order its sections first play them, named for
    /// the first section playing each; its manifest is TextMouth's own and
    /// is not offered.
    func testASegmentedAudiobookOffersEachFileOnceInPlayingOrder() throws {
        let world = try makeIntegrationWorld("Export Segmented Offer")
        let sections = try [
            AudioSegment(title: "Landfall", file: "b-second.wav", startTime: 0, endTime: 1),
            XCTUnwrap(AudioSegment(title: "Crossing", clips: [
                AudioClip(file: "b-second.wav", startTime: 1, endTime: 2),
                AudioClip(file: "a-first.wav", startTime: 0, endTime: 1),
            ])),
        ]
        let book = try world.makeSegmentedAudioBook(
            title: "Ferry Log",
            files: ["a-first.wav": 1, "b-second.wav": 2],
            sections: sections
        )

        let audio = try XCTUnwrap(BookExportService.offer(for: book).item(.audio))

        XCTAssertEqual(audio.files.map { $0.source.url.lastPathComponent }, ["b-second.wav", "a-first.wav"])
        XCTAssertEqual(audio.files.map(\.path), ["01 - Landfall.wav", "02 - Crossing.wav"])
    }

    /// The order of an audiobook's files follows its index, a file named
    /// by a section's clips as well as by a chapter, and keeps each file
    /// once; files the index does not name follow in Finder's order, and a
    /// file it names that is gone is left out.
    func testAudioFilesFollowTheIndexThenFindersOrder() {
        let index = Self.audioIndex(chapters: [
            ("Opening", "Disc 2/10.mp3", []),
            ("Middle", "Disc 1/02.mp3", ["Disc 1/02.mp3", "Disc 2/10.mp3", "gone.mp3"]),
            ("", "Disc 1/01.mp3", []),
        ])
        let listed = BookExportService.ListedTracks(["extra 10.mp3", "Disc 1/01.mp3", "extra 9.mp3", "Disc 1/02.mp3", "Disc 2/10.mp3"])

        let ordered = BookExportService.audioFileOrder(listed: listed, index: index)

        XCTAssertEqual(ordered.map(\.path), ["Disc 2/10.mp3", "Disc 1/02.mp3", "Disc 1/01.mp3", "extra 9.mp3", "extra 10.mp3"])
        XCTAssertEqual(ordered.map(\.title), ["Opening", "Middle", "", nil, nil])
        XCTAssertEqual(
            BookExportService.audioFileOrder(listed: .init(["b.mp3", "a.mp3"]), index: nil).map(\.path),
            ["a.mp3", "b.mp3"],
            "with no index, the files keep Finder's order"
        )
    }

    /// Only a disk on which the two spellings reach the same file may supply
    /// a track under another letter case. Unicode composition still matches,
    /// and a missing clip is reported once even if named twice (B301).
    func testATrackNamedInAnotherLetterCaseMustBeTheSameFile() {
        let index = Self.audioIndex(chapters: [
            ("Ebb", "Track02.MP3", []), ("Flood", "TRACK01.mp3", ["gone.mp3"]), ("Slack", "E\u{301}t\u{E9}.mp3", ["gone.mp3"]),
        ])
        let paths = ["track01.mp3", "track02.mp3", "\u{C9}te\u{301}.mp3"]
        let listed = BookExportService.ListedTracks(paths) { _, _ in true }

        let ordered = BookExportService.audioFileOrder(listed: listed, index: index)

        XCTAssertEqual(ordered.map(\.path), ["track02.mp3", "track01.mp3", "\u{C9}te\u{301}.mp3"])
        XCTAssertEqual(ordered.map(\.title), ["Ebb", "Flood", "Slack"])
        XCTAssertEqual(BookExportService.missingTracks(listed: listed, index: index), ["gone.mp3"])

        let separate = BookExportService.ListedTracks(paths) { _, _ in false }
        XCTAssertEqual(BookExportService.missingTracks(listed: separate, index: index), ["Track02.MP3", "TRACK01.mp3", "gone.mp3"])
        let remaining = BookExportService.audioFileOrder(listed: separate, index: index)
        XCTAssertEqual(remaining.map(\.title), ["Slack", nil, nil])
    }

    /// An exact name wins in either order, and a third spelling cannot pick
    /// one of two recordings by chance, even on a case-insensitive share.
    func testTracksThatDifferOnlyInCapitalsNeverStandInForEachOther() {
        let names = ["Disc/Track01.MP3", "Disc/track01.mp3"]
        for paths in [names, Array(names.reversed())] {
            let listed = BookExportService.ListedTracks(paths) { _, _ in true }
            for path in names { XCTAssertEqual(listed.file(named: path), path) }
            XCTAssertNil(listed.file(named: "disc/TRACK01.mp3"))
        }
    }

    /// Test the live lookup too, on the test folder's actual filesystem.
    /// A link inside the book isn't a track, even with a playable extension.
    func testExportUsesOnlyTracksTheReaderCanFind() throws {
        let folder = try makeSandboxDirectory("Export track spellings")
        let file = folder.appendingPathComponent("track01.mp3")
        try Data([1]).write(to: file)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.mp3"), withDestinationURL: file)
        let listed = try BookExportService.audioFiles(in: folder)
        XCTAssertEqual(listed.paths, ["track01.mp3"])
        let alias = "Track01.MP3"
        let reachesFile = FileManager.default.fileExists(atPath: folder.appendingPathComponent(alias).path)
        XCTAssertEqual(listed.file(named: alias), reachesFile ? "track01.mp3" : nil)
    }

    /// The remaining track can still be exported by itself. Once all the
    /// tracks are gone, keep their names in the notice and in another
    /// book's export result, even if the folder itself is gone too (B301).
    func testTheLastAvailableTrackAndAnEmptyAudioFolder() async throws {
        let world = try makeIntegrationWorld("Export Empty Tracks")
        let book = try world.makeSilentAudioBook(title: "Fare Tables", trackDurations: [1, 1])
        let other = try world.makeSilentAudioBook(title: "Port Fees", trackDurations: [1, 1])
        let folder = try makeSandboxDirectory("Export One Track")
        let tracks = book.bookFileURL
        try FileManager.default.removeItem(at: tracks.appendingPathComponent("02.wav"))
        let model = BookExportModel(books: [book], destination: folder)
        await model.load()
        model.setChecked(true, for: .audio)
        model.setConversionID(AudioExportFormat.wav.choiceID, for: .audio)
        XCTAssertTrue(model.offersJoiningTracks)
        model.joinsTracks = false
        let ended = await model.export()
        let outcome = try XCTUnwrap(ended)
        XCTAssertEqual(outcome.exported.count, 1)
        XCTAssertEqual(outcome.failures.map(\.name), ["02.wav"])

        try FileManager.default.removeItem(at: tracks.appendingPathComponent("01.wav"))
        let empty = BookExportModel(books: [book], destination: folder)
        await empty.load()
        let notice = try XCTUnwrap(empty.notice)
        XCTAssertEqual(
            notice, SentenceWording.joined([SavedTextWording.fileIsNotHere(), BookExportWording.tracksMissing(["01.wav", "02.wav"])])
        )
        XCTAssertFalse(empty.choices.contains { $0.kind == .audio || $0.kind == .headings })

        try FileManager.default.removeItem(at: tracks)
        let offers = [book, other].map { BookExportService.offer(for: $0) }
        let expected = ["Fare Tables/01.wav", "Fare Tables/02.wav"]
        let plain = BookExportService.export(offers, kinds: [.audio], to: try makeSandboxDirectory("Export Surviving Tracks"))
        XCTAssertEqual(plain.exported.count, 2)
        XCTAssertEqual(plain.failures.map(\.name), expected)
        let joined = BookExportService.export(
            offers, kinds: [.audio], conversions: [.audio: .audio(AudioExportConversion(format: .flac))],
            to: try makeSandboxDirectory("Export Surviving Book")
        )
        XCTAssertEqual(joined.exported.count, 1)
        XCTAssertEqual(joined.failures.map(\.name), expected)
    }

    /// A DAISY book kept as loose files offers every file of the book,
    /// laid out as in its own folder, in a folder named after the book,
    /// and none of the files TextMouth keeps beside them.
    func testALooseDAISYBookOffersEveryFileOfTheBook() throws {
        let world = try makeIntegrationWorld("Export DAISY Offer")
        let folder = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.packageBook,
            named: "Ferry Timetables",
            in: makeSandboxDirectory("Export DAISY Source")
        )
        let book = try world.importBook(from: folder.appendingPathComponent("book.opf"))

        let offer = BookExportService.offer(for: book)

        XCTAssertEqual(offer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio])
        let original = try XCTUnwrap(offer.item(.originalFile))
        XCTAssertEqual(original.folderName, BookExportService.fileNameStem(for: book.title))
        XCTAssertEqual(original.files.map(\.path), DAISYPackageFixtures.packageBookFiles)
        XCTAssertEqual(original.byteCount, Int64(DAISYPackageFixtures.packageBook.values.map { $0.utf8.count }.reduce(0, +)))
    }

    /// An NLS BARD braille book kept as loose files (FMT56) offers every
    /// volume with its package file, as a loose DAISY book does, not the
    /// package file alone.
    func testALooseBardBrailleBookOffersItsVolumes() throws {
        let world = try makeIntegrationWorld("Export BARD Offer")
        let folder = try makeSandboxDirectory("Export BARD Source").appendingPathComponent("Two Volumes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://openebook.org/namespaces/oeb-package/1.0/" xmlns:dc="http://purl.org/dc/elements/1.0/">
          <metadata><dc-metadata><dc:Title>Two Volumes</dc:Title></dc-metadata></metadata>
          <manifest>
            <item id="v1" href="a1.brf" media-type="text/brf"/>
            <item id="v2" href="a2.brf" media-type="text/brf"/>
          </manifest>
          <spine><itemref idref="v1"/><itemref idref="v2"/></spine>
        </package>
        """
        try Data(package.utf8).write(to: folder.appendingPathComponent("two.bopf"))
        try Data(",HELLO WORLD\r\n".utf8).write(to: folder.appendingPathComponent("a1.brf"))
        try Data(",GOOD NIGHT\r\n".utf8).write(to: folder.appendingPathComponent("a2.brf"))
        let book = try world.importBook(from: folder.appendingPathComponent("two.bopf"))

        let original = try XCTUnwrap(BookExportService.offer(for: book).item(.originalFile))
        XCTAssertEqual(original.files.map(\.path), ["a1.brf", "a2.brf", "two.bopf"])
        XCTAssertEqual(original.folderName, BookExportService.fileNameStem(for: book.title))
    }

    /// A DAISY book in a ZIP offers the ZIP as its own file.
    func testADAISYZipOffersTheZip() throws {
        let world = try makeIntegrationWorld("Export DAISY ZIP Offer")
        let book = try world.importBook(from: requireFile("daisy202_test.zip"))

        let offer = BookExportService.offer(for: book)

        XCTAssertEqual(offer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio])
        XCTAssertEqual(offer.item(.originalFile)?.suggestedName, "daisy202_test.zip")
        XCTAssertNil(offer.item(.originalFile)?.folderName)
    }

    /// The files a recording and a transcription keep in a package are
    /// offered by kind, whatever else the book is: an original take, and a
    /// transcript with, for an audiobook, the text written from it.
    func testAPackageWithATranscriptAndAnOriginalTakeOffersBoth() throws {
        let world = try makeIntegrationWorld("Export Extra Files")
        let audiobook = try world.makeSilentAudioBook(title: "Night Shift Notes", trackDurations: [1])
        try addExtraFiles(to: audiobook, includingText: "<!-- chapter: Start -->\nThe tide turns at nine.")
        let textBook = try world.importBook(from: writeSource(named: "Lock Keeper.md", Self.twoChapters))
        try addExtraFiles(to: textBook, includingText: nil)

        let audioOffer = BookExportService.offer(for: audiobook)
        let textOffer = BookExportService.offer(for: textBook)

        XCTAssertEqual(audioOffer.items.map(\.kind), [.audio, .originalRecording, .transcript])
        XCTAssertEqual(audioOffer.item(.originalRecording)?.suggestedName, "Night Shift Notes - Original Recording.caf")
        XCTAssertEqual(
            audioOffer.item(.transcript)?.files.map(\.path),
            ["Night Shift Notes - Transcript.json", "Night Shift Notes - Transcript.md"]
        )
        XCTAssertEqual(textOffer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio, .originalRecording, .transcript])
        let stem = BookExportService.fileNameStem(for: textBook.title)
        XCTAssertEqual(textOffer.item(.transcript)?.files.map(\.path), ["\(stem) - Transcript.json"])
        XCTAssertEqual(textOffer.item(.originalRecording)?.byteCount, Int64(Self.takeBytes.count))
    }

    // MARK: - Originals an Edit Kept

    /// An audiobook whose file the audio editor first edited offers its
    /// original audio, kept by the engine's own call in the package's
    /// originals folder, under its own extension; exporting copies that
    /// original byte for byte, while Audio stays the book's file as edited.
    func testAnEditedAudiobookOffersItsOriginalAudio() throws {
        let world = try makeIntegrationWorld("Export Original Audio")
        let (book, kept) = try makeEditedAudiobook(in: world)
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("Export Original Audio Destination")

        let offer = BookExportService.offer(for: book)
        let outcome = BookExportService.export([offer], kinds: [.originalAudio], to: destination)

        XCTAssertEqual(offer.items.map(\.kind), [.audio, .originalAudio])
        let item = try XCTUnwrap(offer.item(.originalAudio))
        XCTAssertNil(item.folderName)
        XCTAssertEqual(item.suggestedName, "\(stem) - Original Audio.wav")
        XCTAssertEqual(item.files.map(\.source.url.path), [kept.path])
        XCTAssertEqual(item.byteCount, try byteCount(of: kept))
        XCTAssertFalse(item.isInCloud)
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["\(stem) - Original Audio.wav"])
        let exported = try Data(contentsOf: destination.appendingPathComponent("\(stem) - Original Audio.wav"))
        XCTAssertEqual(exported, try Data(contentsOf: kept))
        XCTAssertNotEqual(exported, try Data(contentsOf: book.bookFileURL), "the edited audio was exported as the original")
    }

    /// A book of tracks offers the originals of the tracks it edited
    /// together, in a folder named for its original audio, each under its
    /// path in the book's audio folder, one edited track as much as two.
    func testABookOfTracksOffersTheOriginalsOfItsEditedTracksInAFolder() throws {
        let world = try makeIntegrationWorld("Export Track Originals")
        let book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1, 1])
        let tracks = try XCTUnwrap(AudioEditPackage.path(of: book.bookFileURL, in: book.tmbDirectory))
        _ = try AudioEditPackage.keepOriginal(ofAudioFile: "\(tracks)/03.wav", inPackage: book.tmbDirectory, at: Date())

        let one = try XCTUnwrap(BookExportService.offer(for: book).item(.originalAudio))
        XCTAssertEqual(one.folderName, "Tide Clock Recordings - Original Audio")
        XCTAssertEqual(one.files.map(\.path), ["03.wav"])

        _ = try AudioEditPackage.keepOriginal(ofAudioFile: "\(tracks)/01.wav", inPackage: book.tmbDirectory, at: Date())
        let offer = BookExportService.offer(for: book)
        let destination = try makeSandboxDirectory("Export Track Originals Destination")
        let outcome = BookExportService.export([offer], kinds: [.originalAudio], to: destination)

        XCTAssertEqual(offer.items.map(\.kind), [.audio, .headings, .originalAudio])
        XCTAssertEqual(offer.item(.originalAudio)?.files.map(\.path), ["01.wav", "03.wav"])
        XCTAssertEqual(outcome.failures, [])
        let folder = destination.appendingPathComponent("Tide Clock Recordings - Original Audio", isDirectory: true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["01.wav", "03.wav"])
    }

    /// Only originals the engine kept are offered: a book never edited
    /// offers none, nor does an originals folder holding only a hidden file,
    /// and a recording's take stays its Original recording alone.
    func testOnlyOriginalsTheEngineKeptAreOffered() throws {
        let world = try makeIntegrationWorld("Export No Originals")
        let book = try world.makeSilentAudioBook(title: "Night Shift Notes", trackDurations: [1])
        try addExtraFiles(to: book, includingText: nil)
        XCTAssertNil(BookExportService.offer(for: book).item(.originalAudio))

        let originals = AudioEditPackage.folder(in: book.tmbDirectory)
            .appendingPathComponent(AudioEditPackage.originalsFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try Data("Finder".utf8).write(to: originals.appendingPathComponent(".DS_Store"))

        let offer = BookExportService.offer(for: book)
        XCTAssertNil(offer.item(.originalAudio))
        XCTAssertEqual(offer.items.map(\.kind), [.audio, .originalRecording, .transcript])
    }

    /// Originals only in the cloud are offered as such and never exported,
    /// the book named in the list's words: a folder that can't be listed
    /// without downloading it, and a kept file that is dataless.
    func testOriginalsInTheCloudAreRefused() throws {
        let world = try makeIntegrationWorld("Export Cloud Originals")
        let (book, kept) = try makeEditedAudiobook(in: world)
        let folder = AudioEditPackage.folder(in: book.tmbDirectory)
            .appendingPathComponent(AudioEditPackage.originalsFolderName, isDirectory: true)
        let destination = try makeSandboxDirectory("Export Cloud Originals Destination")

        for (dataless, inCloud) in [(folder, folder), (kept, kept)] {
            let cloud = Self.cloud(dataless: [dataless])
            let offer = BookExportService.offer(for: book, access: cloud)
            let outcome = BookExportService.export([offer], kinds: [.originalAudio], to: destination, access: cloud)

            XCTAssertEqual(offer.item(.originalAudio)?.fileInCloud, inCloud)
            XCTAssertEqual(outcome.exported, [])
            XCTAssertEqual(outcome.booksInCloud.map(\.title), [book.title])
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    // MARK: - Exporting

    /// Exporting a text book's three kinds copies its own file byte for
    /// byte and writes its Markdown and its reading text, all straight into
    /// the folder chosen, and says so.
    func testExportingATextBookWritesEachKindIntoTheFolder() throws {
        let world = try makeIntegrationWorld("Export Text Copy")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("Export Text Destination")

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: [.originalFile, .markdown, .plainText],
            to: destination
        )

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.booksInCloud, [])
        XCTAssertFalse(outcome.wasCancelled)
        XCTAssertEqual(
            outcome.exported.map(\.lastPathComponent),
            ["Harbour Pilots.md", "\(stem) - Text.md", "\(stem) - Text.txt"]
        )
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)),
            ["Harbour Pilots.md", "\(stem) - Text.md", "\(stem) - Text.txt"]
        )
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("Harbour Pilots.md")),
            try Data(contentsOf: book.bookFileURL)
        )
        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("\(stem) - Text.md"), encoding: .utf8),
            "# First\n\nOne two three.\n\n# Second\n\nFour five.\n\n## Later\n\nSix seven eight.\n",
            "the Markdown is written from content.md, without its chapter markers"
        )
        let text = try String(contentsOf: destination.appendingPathComponent("\(stem) - Text.txt"), encoding: .utf8)
        XCTAssertFalse(text.contains("<!--"), "the reading text holds no chapter markers")
        XCTAssertFalse(text.contains("#"), "the reading text holds no Markdown")
        for words in ["One two three.", "Four five.", "Six seven eight."] {
            XCTAssertTrue(text.contains(words), "the reading text lacks \(words)")
        }
        XCTAssertEqual(BookExportWording.finished(outcome, folderName: "Exports"), "Exported 3 items to Exports.")
    }

    /// The plain text reads a table as the book records it (B92): a book read
    /// with commas is exported with commas, though its content.md has lost the
    /// marker line that says so, as after an Edit Text that deleted it, and so
    /// the export holds the words the reader speaks.
    func testThePlainTextReadsATableAsTheBookRecordsItWithoutTheMarker() throws {
        let world = try makeIntegrationWorld("Export Table Commas")
        let source = try writeSource(named: "Ferry Fees.md", "Fees.\n\n| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.20 |\n")
        let book = try world.importBook(from: source)
        XCTAssertEqual(book.tableReading, .commas, "an import reads a table with commas and records it")
        let cache = MarkdownCacheService.cacheURL(for: book)
        let written = try String(contentsOf: cache, encoding: .utf8)
        XCTAssertTrue(written.hasPrefix(ContentMarkdown.tableMarker), "the text begins with the marker until someone deletes it")
        try Data(ContentMarkdown.withoutTableMarker(written).utf8).write(to: cache)
        let destination = try makeSandboxDirectory("Export Table Destination")

        let outcome = BookExportService.export([BookExportService.offer(for: book)], kinds: [.plainText], to: destination)

        XCTAssertEqual(outcome.failures, [])
        let exported = try XCTUnwrap(outcome.exported.first)
        let text = try String(contentsOf: exported, encoding: .utf8)
        XCTAssertTrue(text.contains("Port, Fee\n\nAlder Quay, 4.20"), text)
        XCTAssertFalse(text.contains("TextMouth"), "the marker line is never exported")
    }

    /// "Text as Markdown" writes "Title - Text.md" with no backslash before a
    /// comma, a period, or any other character Markdown reads literally
    /// (October 23: every one was escaped), and its exact text is pinned.
    func testTheMarkdownExportEscapesOnlyWhatMarkdownNeeds() throws {
        let world = try makeIntegrationWorld("Export Minimal Escapes")
        let source = [
            "<!-- chapter: First -->", "# First", "",
            "Wait, then go. Ask: who is there? Nobody; see 3.5 and 1,000 (or 2_000).", "",
            "* a starred line and a_b and Issue #", "",
        ].joined(separator: "\n")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", source))
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("Export Minimal Escapes Destination")

        let outcome = BookExportService.export([BookExportService.offer(for: book)], kinds: [.markdown], to: destination)

        XCTAssertEqual(outcome.failures, [])
        let markdown = try String(contentsOf: destination.appendingPathComponent("\(stem) - Text.md"), encoding: .utf8)
        XCTAssertFalse(markdown.contains("\\,"), markdown)
        XCTAssertFalse(markdown.contains("\\."), markdown)
        XCTAssertEqual(
            markdown,
            "# First\n\nWait, then go. Ask: who is there? Nobody; see 3.5 and 1,000 (or 2_000).\n\n"
                + "- a starred line and a_b and Issue \\#\n"
        )
    }

    /// A transcribed audiobook's "Transcript" writes its text as Markdown
    /// the same way, unescaped, and its transcript.json byte for byte.
    func testATranscribedAudiobookExportsItsTranscriptTextUnescaped() throws {
        let world = try makeIntegrationWorld("Export Transcript Markdown")
        let book = try world.makeSilentAudioBook(title: "Night Shift Notes", trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("Export Transcript Markdown Destination")

        let outcome = BookExportService.export([BookExportService.offer(for: book)], kinds: [.transcript], to: destination)

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)),
            ["\(stem) - Transcript.json", "\(stem) - Transcript.md"]
        )
        let markdown = try String(contentsOf: destination.appendingPathComponent("\(stem) - Transcript.md"), encoding: .utf8)
        XCTAssertTrue(
            markdown.contains("Gannet wings fold over the breakwater. Rope coils dry on the pier."),
            "the transcript's text is still escaped: \(markdown)"
        )
        XCTAssertFalse(markdown.contains("\\"), markdown)
        XCTAssertEqual(
            try Data(contentsOf: destination.appendingPathComponent("\(stem) - Transcript.json")),
            try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory)),
            "transcript.json is copied byte for byte"
        )
    }

    /// Choosing HTML for "Text as Markdown" replaces the Markdown the offer
    /// lists: "Title - Text.html" is written, and no Markdown.
    func testChoosingHTMLReplacesTheMarkdownTheOfferLists() throws {
        let world = try makeIntegrationWorld("Export Markdown To HTML")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("Export Markdown To HTML Destination")
        let html = BookExportConversion.text(TextExportConversion(HTMLExportWriter(), options: NoTextExportOptions()))

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: [.markdown],
            conversions: [.markdown: html],
            to: destination
        )

        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["\(stem) - Text.html"])
    }

    /// An export never writes over anything: a name already taken in the
    /// folder, as by an earlier export, is followed by a number.
    func testExportingAgainNumbersTheNewFiles() throws {
        let world = try makeIntegrationWorld("Export Twice")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let destination = try makeSandboxDirectory("Export Twice Destination")
        let offer = BookExportService.offer(for: book)
        let stem = BookExportService.fileNameStem(for: book.title)
        try Data("Someone else's notes".utf8).write(to: destination.appendingPathComponent("\(stem) - Text.md"))

        let outcome = BookExportService.export([offer], kinds: [.markdown, .plainText], to: destination)
        let again = BookExportService.export([offer], kinds: [.plainText], to: destination)

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["\(stem) - Text 2.md", "\(stem) - Text.txt"])
        XCTAssertEqual(again.exported.map(\.lastPathComponent), ["\(stem) - Text 2.txt"])
        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("\(stem) - Text.md"), encoding: .utf8),
            "Someone else's notes",
            "an existing file was written over"
        )
    }

    /// One audiobook's tracks go into a folder named after it; several
    /// books each get a folder of their own, whatever they export.
    func testTracksAndSeveralBooksEachGetAFolder() throws {
        let world = try makeIntegrationWorld("Export Folders")
        let audiobook = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        let textBook = try world.importBook(from: writeSource(named: "Lock Keeper.md", Self.twoChapters))
        let one = try makeSandboxDirectory("Export One Audiobook")
        let several = try makeSandboxDirectory("Export Several Books")
        let audioOffer = BookExportService.offer(for: audiobook)
        let textOffer = BookExportService.offer(for: textBook)
        let textStem = BookExportService.fileNameStem(for: textBook.title)

        let alone = BookExportService.export([audioOffer], kinds: [.audio], to: one)
        let together = BookExportService.export([audioOffer, textOffer], kinds: [.audio, .markdown], to: several)

        XCTAssertEqual(alone.failures, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: one.path), ["Tide Clock Recordings"])
        XCTAssertEqual(
            alone.exported.map { $0.pathComponents.suffix(2).joined(separator: "/") },
            audioOffer.item(.audio)?.files.map { "Tide Clock Recordings/\($0.path)" }
        )
        XCTAssertEqual(together.exported.count, 3)
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: several.path)),
            ["Tide Clock Recordings", textStem]
        )
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: several.appendingPathComponent(textStem).path),
            ["\(textStem) - Text.md"]
        )
    }

    /// A DAISY book kept as loose files is exported with every file of the
    /// book, laid out as in its own folder.
    func testALooseDAISYBookIsExportedWithItsLayout() throws {
        let world = try makeIntegrationWorld("Export DAISY Copy")
        let folder = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.navigationBook,
            named: "Rope Splicing",
            in: makeSandboxDirectory("Export DAISY Copy Source")
        )
        let book = try world.importBook(from: folder)
        let destination = try makeSandboxDirectory("Export DAISY Copy Destination")
        let stem = BookExportService.fileNameStem(for: book.title)

        let outcome = BookExportService.export([BookExportService.offer(for: book)], kinds: [.originalFile], to: destination)

        XCTAssertEqual(outcome.failures, [])
        let exported = destination.appendingPathComponent(stem, isDirectory: true)
        for (path, text) in DAISYPackageFixtures.navigationBook {
            XCTAssertEqual(
                try String(contentsOf: exported.appendingPathComponent(path), encoding: .utf8),
                text,
                "\(path) was not exported as it is"
            )
        }
        XCTAssertEqual(outcome.exported.count, DAISYPackageFixtures.navigationBook.count)
    }

    /// A file that cannot be written is named with the reason, and the
    /// rest are still written.
    func testAFileThatCannotBeWrittenIsNamedWithTheReason() throws {
        let world = try makeIntegrationWorld("Export Failure")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let destination = try makeSandboxDirectory("Export Failure Destination")
        let stem = BookExportService.fileNameStem(for: book.title)
        let offer = BookExportService.offer(for: book)
        // content.md that nothing may read cannot be copied; the book's own
        // file beside it still is.
        let cache = MarkdownCacheService.cacheURL(for: book)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cache.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cache.path) }

        let outcome = BookExportService.export([offer], kinds: [.originalFile, .markdown], to: destination)

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour Pilots.md"])
        XCTAssertEqual(outcome.booksInCloud, [])
        let failure = try XCTUnwrap(outcome.failures.first)
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertEqual(failure.name, "\(stem) - Text.md")
        XCTAssertFalse(failure.reason.isEmpty)
        let reason = failure.reason.hasSuffix(".") ? String(failure.reason.dropLast()) : failure.reason
        XCTAssertEqual(
            BookExportWording.finished(outcome, folderName: "Exports"),
            "Exported 1 item to Exports. Couldn't export \(stem) - Text.md: \(reason)."
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destination.appendingPathComponent("\(stem) - Text.md").path),
            "a failed copy left a file behind"
        )
    }

    /// Cancel stops an export before its next file.
    func testCancelStopsBeforeTheNextFile() throws {
        let world = try makeIntegrationWorld("Export Cancel")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let destination = try makeSandboxDirectory("Export Cancel Destination")
        let cancellation = BookExportCancellation()
        cancellation.cancel()

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: [.originalFile, .markdown],
            to: destination,
            cancellation: cancellation
        )

        XCTAssertTrue(outcome.wasCancelled)
        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
        XCTAssertEqual(BookExportWording.finished(outcome, folderName: "Exports"), "Export stopped. Nothing was exported.")
    }

    // MARK: - The Cloud

    /// An item with a file only in the cloud is offered as such and never
    /// exported, its book named in the list's words; the rest of the book
    /// is exported, and nothing is downloaded.
    func testAnItemInTheCloudIsRefusedAndTheRestIsExported() throws {
        let world = try makeIntegrationWorld("Export Cloud Item")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let cloud = Self.cloud(dataless: [cache])
        let destination = try makeSandboxDirectory("Export Cloud Item Destination")

        let offer = BookExportService.offer(for: book, access: cloud)
        let outcome = BookExportService.export([offer], kinds: [.originalFile, .markdown, .plainText], to: destination, access: cloud)

        XCTAssertNil(offer.item(.originalFile)?.fileInCloud)
        XCTAssertEqual(offer.item(.markdown)?.fileInCloud, cache)
        XCTAssertEqual(offer.item(.plainText)?.fileInCloud, cache)
        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour Pilots.md"])
        XCTAssertEqual(outcome.booksInCloud, [BookExportBookName(book)])
        XCTAssertEqual(
            BookExportWording.finished(outcome, folderName: "Exports"),
            "Exported 1 item to Exports. \(book.title) isn't downloaded. "
                + "Download it first: select it in the library, then choose Download Now."
        )
    }

    /// A text book freed by Remove Download, which leaves nothing in the
    /// file's place, offers its original file as in the cloud while sync can
    /// bring it back, and its text is exported all the same (FR115). With
    /// sync off, the file is just not here.
    func testAFreedBooksOriginalFileIsOfferedAsInTheCloud() throws {
        let world = try makeIntegrationWorld("Export Freed Book")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let destination = try makeSandboxDirectory("Export Freed Book Destination")
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        try book.freeDownload()

        let offer = BookExportService.offer(for: book)
        let outcome = BookExportService.export([offer], kinds: [.originalFile, .markdown], to: destination)

        XCTAssertEqual(offer.items.map(\.kind), [.originalFile, .markdown, .plainText, .spokenAudio])
        XCTAssertEqual(offer.items.map(\.isInCloud), [true, false, false, false])
        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["\(BookExportService.fileNameStem(for: book.title)) - Text.md"])
        XCTAssertEqual(outcome.booksInCloud, [BookExportBookName(book)])

        SyncActivity.set(false)
        XCTAssertNil(BookExportService.offer(for: book).item(.originalFile))
    }

    /// An audiobook freed by Remove Download offers its audio as in the
    /// cloud while sync can bring it back, and with it its headings and its
    /// bookmarks, which name its files (B187). With one of its two tracks
    /// still to come, it is not offered as if the other were all of it. With
    /// sync off, nothing can bring its tracks back: the audio only names them.
    func testAFreedAudiobookIsOfferedAsInTheCloud() throws {
        let world = try makeIntegrationWorld("Export Freed Audiobook")
        var book = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1, 1])
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 0, label: "The bell")]
        try book.saveBookInfoThrowing()
        let destination = try makeSandboxDirectory("Export Freed Audiobook Destination")
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let whole = BookExportService.offer(for: book)
        XCTAssertEqual(whole.items.map(\.kind), [.audio, .headings, .bookmarks])
        XCTAssertEqual(whole.items.map(\.isInCloud), [false, false, false])

        let track = book.bookFileURL.appendingPathComponent("02.wav")
        try book.writeSyncPointer(away: ["Tracks/02.wav"], here: ["Tracks/01.wav"])
        try FileManager.default.removeItem(at: track)
        XCTAssertEqual(BookExportService.offer(for: book).item(.audio)?.fileInCloud?.lastPathComponent, "02.wav")

        try book.freeDownload()
        let offer = BookExportService.offer(for: book)
        let outcome = BookExportService.export([offer], kinds: Set(BookExportKind.allCases), to: destination)
        XCTAssertEqual(offer.items.map(\.kind), [.audio, .headings, .bookmarks])
        XCTAssertEqual(offer.items.map(\.isInCloud), [true, true, true])
        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.booksInCloud, [BookExportBookName(book)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])

        SyncActivity.set(false)
        let gone = BookExportService.offer(for: book)
        XCTAssertEqual(gone.items.map(\.kind), [.audio])
        XCTAssertEqual(gone.item(.audio)?.missingTracks, ["01.wav", "02.wav"])
        XCTAssertEqual(gone.item(.audio)?.hasOnlyMissingTracks, true)
    }

    /// A package only in the cloud, as iCloud Drive keeps a book it has
    /// evicted, lists nothing and exports nothing.
    func testAPackageOnlyInTheCloudListsNothing() throws {
        let world = try makeIntegrationWorld("Export Cloud Package")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let cloud = Self.cloud(dataless: [book.tmbDirectory])
        let destination = try makeSandboxDirectory("Export Cloud Package Destination")

        let offer = BookExportService.offer(for: book, access: cloud)
        let outcome = BookExportService.export([offer], kinds: Set(BookExportKind.allCases), to: destination, access: cloud)

        XCTAssertTrue(offer.isPackageInCloud)
        XCTAssertEqual(offer.items, [])
        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(outcome.booksInCloud.map(\.title), [book.title])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    /// A file that goes to the cloud after it was offered is refused as the
    /// system refuses its read, and nothing is left where it would have
    /// gone.
    func testAFileThatGoesToTheCloudBeforeItIsCopiedIsRefused() throws {
        let world = try makeIntegrationWorld("Export Cloud Late")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let destination = try makeSandboxDirectory("Export Cloud Late Destination")
        let offer = BookExportService.offer(for: book)
        let source = book.bookFileURL
        let refusing = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { $0 == source })

        let outcome = BookExportService.export([offer], kinds: [.originalFile], to: destination, access: refusing)

        XCTAssertEqual(outcome.exported, [])
        XCTAssertEqual(outcome.failures, [])
        XCTAssertEqual(outcome.booksInCloud.map(\.title), [book.title])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), [])
    }

    // MARK: - Reading Text and Names

    /// The reading text puts each chapter under its title, once, keeps the
    /// chapters apart, leaves out a chapter with no words, and ends with a
    /// line break.
    func testReadingTextPutsEachChapterUnderItsTitleOnce() {
        let chapters = [
            Chapter(title: "The Harbour", text: "The Harbour\n\nBoats come in."),
            Chapter(title: "Empty", text: "  \n"),
            Chapter(title: "Low Water", text: "Mud flats shine."),
            Chapter(title: "", text: "An untitled ending."),
        ]

        XCTAssertEqual(
            BookExportService.plainText(of: chapters),
            "The Harbour\n\nBoats come in.\n\n\nLow Water\n\nMud flats shine.\n\n\nAn untitled ending.\n"
        )
        XCTAssertEqual(BookExportService.plainText(of: []), "")
    }

    /// A chapter number or the first word of a sentence can happen to be
    /// the title. Only a title on a line of its own counts as the heading.
    func testPlainTextKeepsATitleThatOnlyStartsTheFirstLine() {
        let chapters = [
            Chapter(title: "1", text: "10 tickets remain."),
            Chapter(title: "Terms", text: "Terms of payment apply."),
            Chapter(title: "Notes", text: "Notes \t\r\nChanges agreed."),
            Chapter(title: "Appendix", text: "Appendix"),
        ]

        XCTAssertEqual(
            BookExportService.plainText(of: chapters),
            "1\n\n10 tickets remain.\n\n\nTerms\n\nTerms of payment apply.\n\n\nNotes \t\r\nChanges agreed.\n\n\nAppendix\n"
        )
    }

    /// A title becomes a safe name: no slash or colon, no control
    /// character, no leading dot, no run of spaces, and no more bytes than a
    /// name has room for, cut between characters.
    func testTitlesBecomeSafeNames() {
        XCTAssertEqual(BookExportService.safeFileName("Tides: A/B Guide", fallback: "x"), "Tides- A-B Guide")
        XCTAssertEqual(BookExportService.safeFileName("..hidden\tname\n", fallback: "x"), "hidden name")
        XCTAssertEqual(BookExportService.safeFileName("  ", fallback: "Untitled"), "Untitled")
        XCTAssertEqual(BookExportService.fileNameStem(for: "..."), "Untitled")
        // Dots mixed with white space of any kind never leave a leading dot.
        XCTAssertEqual(BookExportService.safeFileName("\u{00A0}.config", fallback: "x"), "config")
        XCTAssertEqual(BookExportService.safeFileName("\u{3000}.config", fallback: "x"), "config")
        XCTAssertEqual(BookExportService.safeFileName(". .config", fallback: "x"), "config")
        XCTAssertEqual(BookExportService.safeFileName(". . .", fallback: "x"), "x")
        let long = String(repeating: "é", count: 200)
        let cut = BookExportService.safeFileName(long, fallback: "x")
        XCTAssertLessThanOrEqual(cut.utf8.count, BookExportService.maximumStemByteCount)
        XCTAssertEqual(cut, String(repeating: "é", count: BookExportService.maximumStemByteCount / 2))
    }

    /// Finder hides names whose first byte is a dot even when Swift reads
    /// the dot and a following mark as a single character.
    func testADotWithAMarkCannotHideAnExport() {
        XCTAssertEqual(BookExportService.safeFileName(".\u{301}notes", fallback: "x"), "notes")
        XCTAssertEqual(BookExportService.safeFileName(" .\u{FE0F}.draft", fallback: "x"), "draft")
        XCTAssertEqual(BookExportService.safeFileName(".\u{301}", fallback: "x"), "x")
        XCTAssertEqual(BookExportService.safeFileName("e\u{301}.draft", fallback: "x"), "e\u{301}.draft")
    }

    /// A stem whose UTF-8 bytes fit in 180 but whose decomposed UTF-16 units
    /// do not is cut to `maximumStemLength` (B83), leaving room for suffixes
    /// and extensions; letters that Foundation does not lengthen stay whole,
    /// and a single character wider than the limit falls back.
    func testSafeFileNameCutsToDecomposedUnitsAndLeavesRoomForSuffixes() throws {
        // 90 "ǖ" are 180 UTF-8 bytes but 270 decomposed UTF-16 units; 60 fit in 180 units.
        let umlautMacron = BookExportService.safeFileName(String(repeating: "\u{1D6}", count: 90), fallback: "x")
        XCTAssertEqual(Array(umlautMacron.unicodeScalars), Array(String(repeating: "\u{1D6}", count: 60).unicodeScalars))
        XCTAssertEqual(FileNameLength(of: umlautMacron), FileNameLength(bytes: 120, units: 180))
        try assertFileNameCanBeMade(umlautMacron + " - Original Recording.m4a")

        // 60 U+1F82 are 180 UTF-8 bytes but 240 decomposed UTF-16 units; 45 fit in 180 units.
        let greek = BookExportService.safeFileName(String(repeating: "\u{1F82}", count: 60), fallback: "x")
        XCTAssertEqual(Array(greek.unicodeScalars), Array(String(repeating: "\u{1F82}", count: 45).unicodeScalars))
        XCTAssertEqual(FileNameLength(of: greek), FileNameLength(bytes: 135, units: 180))
        try assertFileNameCanBeMade(greek + " - Original Recording.m4a")

        // Foundation leaves the angstrom sign as one unit, so 60 (180 bytes, 60 units) stay whole.
        let angstroms = String(repeating: "\u{212B}", count: 60)
        let keptAngstroms = BookExportService.safeFileName(angstroms, fallback: "x")
        XCTAssertEqual(Array(keptAngstroms.unicodeScalars), Array(angstroms.unicodeScalars))
        XCTAssertEqual(FileNameLength(of: keptAngstroms), FileNameLength(bytes: 180, units: 60))
        try assertFileNameCanBeMade(keptAngstroms + " - Original Recording.m4a")

        // One character wider than 180 bytes (four runs of 31 marks separated by U+FE0F) falls back.
        let run = String(repeating: "\u{301}", count: 31)
        let tooWide = "a" + [run, run, run, run].joined(separator: "\u{FE0F}")
        XCTAssertEqual(BookExportService.safeFileName(tooWide, fallback: "Untitled"), "Untitled")
    }

    /// A letter under more combining marks than APFS allows in a row (31 once
    /// decomposed) loses the extra marks so the disk accepts the name (B83),
    /// and a series of such letters is then cut between whole characters.
    func testSafeFileNameDropsCombiningMarksADiskRefuses() throws {
        let fortyMarks = "e" + String(repeating: "\u{301}", count: 40)
        let thirtyOneMarks = "e" + String(repeating: "\u{301}", count: 31)
        let single = BookExportService.safeFileName(fortyMarks, fallback: "x")
        XCTAssertEqual(Array(single.unicodeScalars), Array(thirtyOneMarks.unicodeScalars))
        try assertFileNameCanBeMade(single)

        // "ǖ" carries two marks of its own decomposed, so it keeps 29 more.
        let markedU = BookExportService.safeFileName("\u{1D6}" + String(repeating: "\u{301}", count: 30), fallback: "x")
        XCTAssertEqual(
            Array(markedU.unicodeScalars),
            Array(("\u{1D6}" + String(repeating: "\u{301}", count: 29)).unicodeScalars)
        )
        try assertFileNameCanBeMade(markedU)

        // The angstrom sign carries one mark canonically, so it keeps 30 more.
        let markedAngstrom = BookExportService.safeFileName("\u{212B}" + String(repeating: "\u{301}", count: 31), fallback: "x")
        XCTAssertEqual(
            Array(markedAngstrom.unicodeScalars),
            Array(("\u{212B}" + String(repeating: "\u{301}", count: 30)).unicodeScalars)
        )
        try assertFileNameCanBeMade(markedAngstrom)

        // Each kept letter takes 63 bytes and 32 units, so two fit in 180 bytes (126 bytes).
        let repeated = BookExportService.safeFileName(String(repeating: fortyMarks, count: 5), fallback: "x")
        XCTAssertEqual(Array(repeated.unicodeScalars), Array(String(repeating: thirtyOneMarks, count: 2).unicodeScalars))
        try assertFileNameCanBeMade(repeated)
    }

    /// Across sizes from 1 to 100 letters, `safeFileName` stays within
    /// `maximumStemLength` by both bytes and decomposed UTF-16 units, leaves
    /// room within `FileNameLength.limit` for the longest suffixes callers
    /// add, cuts only between whole characters, and never cuts while one more
    /// letter fits (B83).
    func testSafeFileNameSizeSweepFitsWithinLimitAndKeepsWholeCharacters() throws {
        let suffixes = [
            FileNameLength(of: " - การบันทึกเสียงต้นฉบับ 99.m4a"),
            FileNameLength(of: " - Enregistrement d\u{2019}origine 99.m4a"),
            FileNameLength(of: "0001 -  99.flac"),
        ]
        // Bytes decide for the first two; decomposed UTF-16 units decide for the last two.
        for letter in ["e" + String(repeating: "\u{301}", count: 7), "\u{672C}", "\u{1D6}", "\u{1F82}"] {
            let oneMore = FileNameLength(of: letter)
            var longest = ""
            for count in stride(from: 1, through: 100, by: 3) {
                let name = String(repeating: letter, count: count)
                let cut = BookExportService.safeFileName(name, fallback: "x")
                let length = FileNameLength(of: cut)
                let about = { "\(count) of \(letter.debugDescription): \(length)" }
                XCTAssertTrue(length.fits(in: BookExportService.maximumStemLength), about())
                for suffix in suffixes {
                    XCTAssertTrue((length + suffix).fits(in: .limit), about())
                }
                XCTAssertTrue(name.unicodeScalars.starts(with: cut.unicodeScalars), about())
                XCTAssertEqual(cut.unicodeScalars.count % letter.unicodeScalars.count, 0, about())
                // Nothing that is cut could have kept one more whole letter.
                if cut.count < count {
                    XCTAssertFalse(oneMore.fits(in: BookExportService.maximumStemLength - length), about())
                }
                longest = cut
            }
            try assertFileNameCanBeMade(longest + " - Original Recording.m4a")
        }
    }

    // MARK: - Never Removing a File

    /// Exports `kinds` of a new text book to a new folder. After the first
    /// file is done, each of the `rivals` (names in the folder) gets a file of
    /// someone else's, as another Export dialog's would.
    /// Returns the outcome, the folder, and the book's name stem.
    private func exportWithRivals(
        _ name: String,
        kinds: Set<BookExportKind>,
        conversions: [BookExportKind: BookExportConversion] = [:],
        rivals: (_ stem: String) -> [String]
    ) throws -> (outcome: BookExportOutcome, destination: URL, stem: String) {
        let world = try makeIntegrationWorld(name)
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let stem = BookExportService.fileNameStem(for: book.title)
        let destination = try makeSandboxDirectory("\(name) Destination")
        let rivalURLs = rivals(stem).map { destination.appendingPathComponent($0) }

        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: kinds,
            conversions: conversions,
            to: destination,
            progress: { done, _ in
                // Once the first file is done the others are already planned
                // (and free); now they are taken.
                guard done == 1 else { return }
                for url in rivalURLs {
                    try? Data("Someone else's".utf8).write(to: url)
                }
            }
        )
        return (outcome, destination, stem)
    }

    /// A file that appears at the target of a copied or a reading-text file
    /// after the plan fails that file, which is named, and stays exactly as
    /// it is: the export never removes anything from the folder.
    func testAFileThatAppearsAfterThePlanSurvivesACopyAndAReadingText() throws {
        let (outcome, destination, stem) = try exportWithRivals(
            "Export Rival Copy",
            kinds: [.originalFile, .markdown, .plainText],
            rivals: { ["\($0) - Text.md", "\($0) - Text.txt"] }
        )

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour Pilots.md"])
        XCTAssertEqual(outcome.failures.map(\.name), ["\(stem) - Text.md", "\(stem) - Text.txt"])
        for name in ["\(stem) - Text.md", "\(stem) - Text.txt"] {
            XCTAssertEqual(
                try String(contentsOf: destination.appendingPathComponent(name), encoding: .utf8),
                "Someone else's",
                "\(name) was removed or written over"
            )
        }
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)),
            ["Harbour Pilots.md", "\(stem) - Text.md", "\(stem) - Text.txt"],
            "the failed files left something else behind"
        )
    }

    /// The same for a converted file: its HTML is made whole in a scratch
    /// file, and the move refuses a file that has appeared at the target.
    func testAFileThatAppearsAfterThePlanSurvivesAConversion() throws {
        let html = BookExportConversion.text(TextExportConversion(HTMLExportWriter(), options: NoTextExportOptions()))
        let (outcome, destination, stem) = try exportWithRivals(
            "Export Rival Conversion",
            kinds: [.originalFile, .markdown],
            conversions: [.markdown: html],
            rivals: { ["\($0) - Text.html"] }
        )

        XCTAssertEqual(outcome.exported.map(\.lastPathComponent), ["Harbour Pilots.md"])
        XCTAssertEqual(outcome.failures.map(\.name), ["\(stem) - Text.html"])
        XCTAssertEqual(
            try String(contentsOf: destination.appendingPathComponent("\(stem) - Text.html"), encoding: .utf8),
            "Someone else's"
        )
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)),
            ["Harbour Pilots.md", "\(stem) - Text.html"]
        )
    }

    /// `moveExclusively` refuses a name that is taken: it throws
    /// `fileWriteFileExists`, the file there keeps its bytes, and the source
    /// stays where it was.
    func testMovingExclusivelyRefusesAnExistingTarget() throws {
        let folder = try makeSandboxDirectory("Export Exclusive Refuse")
        let source = folder.appendingPathComponent("source.txt")
        let target = folder.appendingPathComponent("target.txt")
        try Data("new".utf8).write(to: source)
        try Data("Someone else's".utf8).write(to: target)

        XCTAssertThrowsError(try BookExportService.moveExclusively(source, to: target)) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Someone else's")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new")
    }

    /// `moveExclusively` moves a file, and a folder, to a free name.
    func testMovingExclusivelyMovesToAFreeTarget() throws {
        let folder = try makeSandboxDirectory("Export Exclusive Move")
        let source = folder.appendingPathComponent("source.txt")
        let target = folder.appendingPathComponent("target.txt")
        try Data("new".utf8).write(to: source)
        let package = folder.appendingPathComponent("package.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        let movedPackage = folder.appendingPathComponent("moved.rtfd", isDirectory: true)

        try BookExportService.moveExclusively(source, to: target)
        try BookExportService.moveExclusively(package, to: movedPackage)

        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: movedPackage.appendingPathComponent("TXT.rtf"), encoding: .utf8), "inside")
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
    }

    /// When the rename cannot be exclusive across volumes (`EXDEV`) the
    /// move copies with exclusive creation: it still refuses a name that is
    /// taken, leaving both files as they are, and copies, then removes the
    /// source, for a free one, a file or a folder.
    func testMovingExclusivelyCopiesWhereTheRenameCannot() throws {
        let folder = try makeSandboxDirectory("Export Exclusive Copy")
        let source = folder.appendingPathComponent("source.txt")
        let taken = folder.appendingPathComponent("taken.txt")
        let free = folder.appendingPathComponent("free.txt")
        try Data("new".utf8).write(to: source)
        try Data("Someone else's".utf8).write(to: taken)
        let package = folder.appendingPathComponent("package.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        let freePackage = folder.appendingPathComponent("free.rtfd", isDirectory: true)
        let otherVolume: (URL, URL) -> Int32 = { _, _ in
            errno = EXDEV
            return -1
        }

        XCTAssertThrowsError(try BookExportService.moveExclusively(source, to: taken, rename: otherVolume)) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }
        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "Someone else's")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new")

        try BookExportService.moveExclusively(source, to: free, rename: otherVolume)
        try BookExportService.moveExclusively(package, to: freePackage, rename: otherVolume)

        XCTAssertEqual(try String(contentsOf: free, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path), "the source was kept")
        XCTAssertEqual(try String(contentsOf: freePackage.appendingPathComponent("TXT.rtf"), encoding: .utf8), "inside")
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path), "the source folder was kept")
    }

    /// A different file can hold the source name by the time a failed
    /// rename turns into a copy. Neither export that file nor delete it.
    func testACrossVolumeMoveLeavesAReplacementSourceAlone() throws {
        let folder = try makeSandboxDirectory("Export Source Changed")
        let source = folder.appendingPathComponent("source.txt")
        let moved = folder.appendingPathComponent("moved.txt")
        let target = folder.appendingPathComponent("chosen.txt")
        let original = Data("original".utf8)
        let other = Data("someone else's".utf8)
        try original.write(to: source)

        XCTAssertThrowsError(try BookExportService.moveExclusively(source, to: target, rename: { from, _ in
            do {
                try FileManager.default.moveItem(at: from, to: moved)
                try other.write(to: from, options: .withoutOverwriting)
            } catch { XCTFail(error.localizedDescription) }
            errno = EXDEV
            return -1
        })) { XCTAssertExportFileError($0, CocoaError(.fileWriteFileExists)) }

        XCTAssertEqual(try Data(contentsOf: moved), original)
        XCTAssertEqual(try Data(contentsOf: source), other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    /// Any other error of the rename is thrown as it is, and nothing moves.
    func testMovingExclusivelyThrowsAnyOtherError() throws {
        let folder = try makeSandboxDirectory("Export Exclusive Error")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let target = folder.appendingPathComponent("target.txt")

        XCTAssertThrowsError(
            try BookExportService.moveExclusively(source, to: target, rename: { _, _ in
                errno = EACCES
                return -1
            })
        ) { error in
            XCTAssertExportFileError(error, POSIXError(.EACCES))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    // MARK: - A Failing Copy Across Volumes

    /// A copy across volumes whose source cannot be read leaves the file
    /// another app has at the target as it is: the copy makes the target
    /// itself before reading anything, and finds the name taken. (The copy
    /// once let `copyfile` fail first on the missing source, and then removed
    /// whatever was at the target: the October 30 triage's data-loss item.)
    func testACopyWhoseSourceCannotBeReadLeavesAnotherAppsFile() throws {
        let folder = try makeSandboxDirectory("Export Copy Missing Source")
        let missing = folder.appendingPathComponent("missing.txt")
        let taken = folder.appendingPathComponent("taken.txt")
        try Data("Another app's".utf8).write(to: taken)

        XCTAssertThrowsError(try BookExportService.moveExclusively(missing, to: taken, rename: Self.otherVolume)) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }

        XCTAssertEqual(try String(contentsOf: taken, encoding: .utf8), "Another app's")
    }

    /// A copy that fails once it has made the target removes what it made,
    /// a file or a folder, and throws the failure.
    func testACopyThatFailsRemovesWhatItMade() throws {
        let folder = try makeSandboxDirectory("Export Copy Fails")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let package = try Self.makePackage(in: folder)

        for (from, name) in [(source, "file.txt"), (package, "folder.rtfd")] {
            let target = folder.appendingPathComponent(name)
            XCTAssertThrowsError(
                try BookExportService.copyExclusively(from, to: target) { _, made, _ in
                    XCTAssertTrue(FileManager.default.fileExists(atPath: made.path), "\(name): the target is made first")
                    throw POSIXError(.EIO)
                }
            ) { error in
                XCTAssertExportFileError(error, POSIXError(.EIO), name)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "\(name): what the copy made is left")
        }
        // A source that cannot be read fails the real copy the same way.
        let missing = folder.appendingPathComponent("missing.txt")
        let target = folder.appendingPathComponent("from missing.txt")
        XCTAssertThrowsError(try BookExportService.moveExclusively(missing, to: target, rename: Self.otherVolume)) { error in
            XCTAssertExportFileError(error, POSIXError(.ENOENT))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    /// A copy whose close fails, as a write the file system deferred and then
    /// failed can make it, has failed: what it made is removed and the
    /// system's error thrown, rather than a file that may be cut short left
    /// in the folder chosen.
    func testACopyWhoseCloseFailsRemovesWhatItMade() throws {
        let folder = try makeSandboxDirectory("Export Copy Close Fails")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let target = folder.appendingPathComponent("file.txt")
        var closes = 0

        XCTAssertThrowsError(
            try BookExportService.copyExclusively(source, to: target, closeFile: { descriptor in
                closes += 1
                // The descriptor is closed all the same; only the result fails.
                _ = Darwin.close(descriptor)
                errno = EIO
                return -1
            })
        ) { error in
            XCTAssertExportFileError(error, POSIXError(.EIO))
        }
        XCTAssertEqual(closes, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "a copy whose close failed was left")
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new", "the source was touched")
    }

    /// When another app's item takes the place of the one a failing copy
    /// made, the copy leaves it there: it removes only the item it created,
    /// known by its identity, for a file and for a folder alike.
    func testAFailingCopyLeavesAnItemThatTookTheTargetsPlace() throws {
        let folder = try makeSandboxDirectory("Export Copy Replaced")
        let source = folder.appendingPathComponent("source.txt")
        try Data("new".utf8).write(to: source)
        let package = try Self.makePackage(in: folder)

        for (from, name) in [(source, "file.txt"), (package, "folder.rtfd")] {
            let target = folder.appendingPathComponent(name)
            XCTAssertThrowsError(
                try BookExportService.copyExclusively(from, to: target) { _, made, _ in
                    // Another app takes the name between the copy's making
                    // it and the copy's failing.
                    try FileManager.default.removeItem(at: made)
                    try Data("Another app's".utf8).write(to: made)
                    throw POSIXError(.EIO)
                }
            ) { error in
                XCTAssertExportFileError(error, POSIXError(.EIO), name)
            }
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Another app's", name)
        }
    }

    /// A folder copied across volumes keeps every item, hidden ones too,
    /// and its permissions.
    func testAFolderCopiedAcrossVolumesKeepsItsHiddenItemsAndPermissions() throws {
        let folder = try makeSandboxDirectory("Export Copy Folder")
        let package = try Self.makePackage(in: folder)
        try Data("hidden".utf8).write(to: package.appendingPathComponent(".hidden"))
        try FileManager.default.setAttributes([.posixPermissions: 0o750], ofItemAtPath: package.path)
        let moved = folder.appendingPathComponent("moved.rtfd", isDirectory: true)

        try BookExportService.moveExclusively(package, to: moved, rename: Self.otherVolume)

        XCTAssertEqual(try String(contentsOf: moved.appendingPathComponent("TXT.rtf"), encoding: .utf8), "inside")
        XCTAssertEqual(try String(contentsOf: moved.appendingPathComponent(".hidden"), encoding: .utf8), "hidden")
        let permissions = try FileManager.default.attributesOfItem(atPath: moved.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o750)
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path), "the source folder was kept")
    }

    /// A rename that cannot be exclusive here, standing for a scratch
    /// folder on another volume than the target (`EXDEV`).
    private static let otherVolume: (URL, URL) -> Int32 = { _, _ in
        errno = EXDEV
        return -1
    }

    /// A folder standing for an RTFD package, "package.rtfd" in `folder`,
    /// holding one file, "TXT.rtf", whose text is "inside".
    private static func makePackage(in folder: URL) throws -> URL {
        let package = folder.appendingPathComponent("package.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("inside".utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        return package
    }

    // MARK: - Words

    /// Books in the cloud are named, up to three, then counted, with what
    /// to do in the list's words; a move of the library says the same.
    func testBooksInTheCloudAreNamedInTheListsWords() {
        XCTAssertEqual(
            LibraryCloudWording.notDownloaded(titles: ["Emma"]),
            "Emma isn't downloaded. Download it first: select it in the library, then choose Download Now."
        )
        XCTAssertEqual(
            LibraryCloudWording.notDownloaded(titles: ["Emma", "Persuasion"]),
            "Emma and Persuasion aren't downloaded. Download them first: select them in the library, then choose Download Now."
        )
        XCTAssertEqual(
            LibraryCloudWording.notDownloaded(titles: ["A", "B", "C", "D"]),
            "4 books aren't downloaded. Download them first: select them in the library, then choose Download Now."
        )
        XCTAssertEqual(
            DataDirectoryMoveRefusal.booksNotDownloaded(1).errorDescription,
            "1 book isn't downloaded. Download it first: select it in the library, then choose Download Now."
        )
        XCTAssertEqual(
            DataDirectoryMoveRefusal.booksNotDownloaded(3).errorDescription,
            "3 books aren't downloaded. Download them first: select them in the library, then choose Download Now."
        )
    }

    /// Failures are named with their reasons, up to three; past that, the
    /// first stands for the rest.
    func testFailuresAreNamedWithTheirReasons() {
        let failures = (1...4).map { BookExportFailure(name: "\($0).mp3", reason: "The disk is full.") }

        XCTAssertNil(BookExportWording.failureSentence([]))
        XCTAssertEqual(
            BookExportWording.failureSentence(Array(failures.prefix(1))),
            "Couldn't export 1.mp3: The disk is full."
        )
        XCTAssertEqual(
            BookExportWording.failureSentence(Array(failures.prefix(2))),
            "Couldn't export 2 items: 1.mp3: The disk is full; 2.mp3: The disk is full."
        )
        XCTAssertEqual(
            BookExportWording.failureSentence(failures),
            "Couldn't export 4 items. The first was 1.mp3: The disk is full."
        )
    }

    // MARK: - Fixtures

    /// Two chapters, as a Markdown book with chapter markers holds them.
    private static let twoChapters = """
    <!-- chapter: First -->
    # First

    One two three.

    <!-- chapter: Second -->
    # Second

    Four five.

    ## Later

    Six seven eight.
    """

    /// The stand-in bytes of an original take.
    private static let takeBytes = Data("caff stand-in".utf8)

    /// Writes `text` as a file named `name` in a sandbox folder of its own,
    /// for an import to read.
    private func writeSource(named name: String, _ text: String) throws -> URL {
        let file = try makeSandboxDirectory("Export Source").appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    /// Puts a transcript and an original take in `book`'s package, as the
    /// transcription and the recording code would, and, when `text` is
    /// given, the transcript's text as its content.md.
    private func addExtraFiles(to book: Book, includingText text: String?) throws {
        let package = book.tmbDirectory
        try Data(#"{"segments":[]}"#.utf8).write(to: TextMouthPaths.transcriptPath(in: package))
        try Self.takeBytes.write(to: package.appendingPathComponent(BookOrigin.originalTakeFileName))
        if let text {
            try Data(text.utf8).write(to: MarkdownCacheService.cacheURL(for: book))
        }
    }

    /// An audiobook of one WAVE file whose audio the editor has edited: its
    /// original kept by the engine's own call (`AudioEditPackage.keepOriginal`),
    /// then the book's file written again, longer, as a saved edit does.
    /// Returns the book and its kept original.
    private func makeEditedAudiobook(in world: IntegrationWorld) throws -> (book: Book, original: URL) {
        let source = try makeSandboxDirectory("Export Edited Source").appendingPathComponent("Weir Survey.wav")
        try AudioTestFixtures.writeSilence(to: source, duration: 1)
        let book = try world.importBook(from: source)
        let file = try XCTUnwrap(AudioEditPackage.path(of: book.bookFileURL, in: book.tmbDirectory))
        let original = try AudioEditPackage.keepOriginal(ofAudioFile: file, inPackage: book.tmbDirectory, at: Date())
        try AudioTestFixtures.writeSilence(to: book.bookFileURL, duration: 2)
        return (book, book.tmbDirectory.appendingPathComponent(original.file))
    }

    /// The size of the file at `url`.
    private func byteCount(of url: URL) throws -> Int64 {
        try XCTUnwrap(FileStamp(of: url)?.byteCount)
    }

    /// An access that calls `dataless` dataless and refuses their reads,
    /// as a sync service's evicted files are.
    private static func cloud(dataless: [URL]) -> MaintenanceFileAccess {
        let paths = Set(dataless.map(\.standardizedFileURL.path))
        return MaintenanceFileAccess(
            isDataless: { paths.contains($0.standardizedFileURL.path) },
            refusesRead: { paths.contains($0.standardizedFileURL.path) }
        )
    }

    /// An audiobook's index whose chapters each start in a file and may
    /// play clips of others: (title, file, the files of its clips).
    private static func audioIndex(chapters: [(title: String, file: String, clips: [String])]) -> BookContentIndex {
        BookContentIndex(
            version: BookContentIndex.currentVersion,
            kind: .audio,
            format: .audio,
            generatedAt: Date(timeIntervalSince1970: 0),
            totalWordCount: 0,
            totalCharacterCount: 0,
            totalAudioDuration: nil,
            audioLayout: .segmented,
            chapters: chapters.enumerated().map { number, chapter in
                BookContentChapterIndex(
                    chapterIndex: number,
                    title: chapter.title,
                    startCharacterOffset: 0,
                    characterCount: 0,
                    wordCount: 0,
                    headings: [],
                    audio: BookContentAudioChapterIndex(
                        relativeFilePath: chapter.file,
                        startTime: 0,
                        duration: 1,
                        clips: chapter.clips.isEmpty ? nil : chapter.clips.map {
                            BookContentAudioClipIndex(relativeFilePath: $0, startTime: 0, duration: 1)
                        }
                    )
                )
            }
        )
    }
}
