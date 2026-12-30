import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A talking book's generic chapter names are named from its audio while the
/// book imports (FMT63, D2): the import hears the first seconds of each
/// numbered chapter's name clip, takes the words heard for its name, keeps
/// the book's own name beside it in manifest.json, says how it went, and
/// stops the naming alone when the reader cancels it.
///
/// No speech model is loaded, nothing is played, and no microphone is
/// opened: a scripted stand-in gives the words and times a recognizer would
/// (`ScriptedChapterNames`), and the audio is silence in a WAVE file.
///
/// The Mac's alone: each book's audio is written with AVFoundation
/// (`AudioTestFixtures`), which the iPhone's unit bundle does not compile.
/// Both platforms run the import's naming step itself, on a manifest in
/// memory (`ChapterNamingStepTests`), and what the import says of it
/// (`ChapterNamingProgressTests`).
final class DAISYChapterNamingTests: XCTestCase {

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// The library folder this test imports into.
    private var folderPath: String!

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
        folderPath = "Chapter Naming \(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        if let folderPath {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        }
    }

    /// The four chapters most tests use (`ChapterNamingFixtures.titles`).
    private static let titles = ChapterNamingFixtures.titles

    /// What the stand-in hears in them (`ChapterNamingFixtures.script`).
    private static let script = ChapterNamingFixtures.script

    // MARK: - Naming

    /// Only the chapters whose names are generic are heard: the first and
    /// third take the names their audio gives, the named one is never heard,
    /// and the one whose audio says only its number keeps the book's name.
    /// Each name that was replaced is kept in `bookTitle`, in the manifest
    /// the import wrote, and the reader opens the book under the new names.
    func testGenericChaptersTakeTheNamesHeardInTheirAudio() async throws {
        let names = ScriptedChapterNames(script: Self.script)
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        let imported = try importBook(archive, by: names)

        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"])
        XCTAssertEqual(sections.map(\.bookTitle), ["Track 01", nil, "Track 03", nil])
        XCTAssertEqual(imported.chapterNaming, ChapterNamingReport(named: 2, heard: 3, stopped: nil))
        // Each name's window starts at its clip's start, and is widened from
        // the clip's 2 seconds to 3.
        XCTAssertEqual(names.heard.entries, [
            "installed en", "hear a.wav 0.0 3.0 en", "hear a.wav 12.0 3.0 en", "hear a.wav 18.0 3.0 en"
        ])
        // The sections still play what they played.
        XCTAssertEqual(sections.map(\.startTime), [0, 6, 12, 18])
        XCTAssertEqual(sections.map(\.endTime), [6, 12, 18, 24])
        let parsed = try await AudioBookParser.parseDirectory(url: imported.book.bookFileURL)
        XCTAssertEqual(
            parsed.content.chapters.flatMap(\.headings).map(\.text),
            ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"]
        )
    }

    /// The import's step begins before the first chapter is heard and counts
    /// the chapters heard, to its total, after the audio was converted and
    /// before the book is read.
    func testTheImportShowsItsStepsAndCountsTheChaptersHeard() throws {
        let steps = StepLog()
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        _ = try importBook(archive, by: ScriptedChapterNames(script: Self.script), observer: steps.observer)

        let naming = steps.steps.filter { if case .namingChapters = $0 { return true } else { return false } }
        XCTAssertEqual(naming, [
            .namingChapters(done: 0, of: 3), .namingChapters(done: 1, of: 3),
            .namingChapters(done: 2, of: 3), .namingChapters(done: 3, of: 3)
        ])
        let order = try XCTUnwrap(steps.steps.firstIndex(of: .convertingAudio))
        let first = try XCTUnwrap(steps.steps.firstIndex(of: .namingChapters(done: 0, of: 3)))
        let reading = try XCTUnwrap(steps.steps.firstIndex(of: .readingAudio))
        XCTAssertLessThan(order, first)
        XCTAssertLessThan(first, reading)
    }

    /// A Roman numeral alone is judged among the book's names: the chapters
    /// numbered I, II, III are heard, while a "C" with no neighbouring
    /// numeral is a name, a letter or a word, and is never heard.
    func testALoneRomanNumeralIsHeardOnlyBesideItsNeighbours() throws {
        let names = ScriptedChapterNames(script: Self.script)
        let archive = try makeTalkingBook(titles: ["I", "II", "C", "III"], language: "en")

        let imported = try importBook(archive, by: names)

        XCTAssertEqual(names.heard.entries, [
            "installed en", "hear a.wav 0.0 3.0 en", "hear a.wav 6.0 3.0 en", "hear a.wav 18.0 3.0 en"
        ])
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "II", "C", "III"])
    }

    /// A chapter whose audio the app never decodes (an MP2 or Ogg file,
    /// which the import converts only after the naming) is not heard: a book
    /// of such files asks the recognizer nothing, and reports nothing, where
    /// it would have set the recognizer up for each chapter only to fail and
    /// then said that none of them was named.
    func testAudioTheAppNeverDecodesIsNotHeard() throws {
        let names = ScriptedChapterNames(script: Self.script)
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let segments = try ["Track 01", "Track 02"].enumerated().map { number, title in
            let clip = AudioClip(file: number == 0 ? "a.mp2" : "b.ogg", startTime: 0, endTime: 2)
            return try XCTUnwrap(AudioSegment(title: title, clips: [clip], nameClip: clip))
        }
        var manifest = AudioManifest(segments: segments)

        let report = try ChapterNaming.name(
            &manifest, language: "en", audioDirectory: folder, by: names, stoppedBy: ChapterNamingStop(), progress: { _, _ in }
        )

        XCTAssertNil(report)
        XCTAssertEqual(names.heard.entries, [])
        XCTAssertEqual(manifest.segments?.map(\.title), ["Track 01", "Track 02"])
    }

    /// A book whose names are all its own has nothing to hear: no step, no
    /// call, no report, and the manifest is as the converter made it.
    func testABookWithNoGenericNamesIsNotHeard() throws {
        let names = ScriptedChapterNames(script: Self.script)
        let steps = StepLog()
        let archive = try makeTalkingBook(titles: ["Ferry Schedules", "The Winter Fleet", "Salt Pans"], language: "en")

        let imported = try importBook(archive, by: names, observer: steps.observer)

        XCTAssertNil(imported.chapterNaming)
        XCTAssertEqual(names.heard.entries, [])
        XCTAssertFalse(steps.steps.contains { if case .namingChapters = $0 { return true } else { return false } })
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry Schedules", "The Winter Fleet", "Salt Pans"])
        XCTAssertEqual(sections.map(\.bookTitle), [nil, nil, nil])
    }

    /// The import names only when this Mac already holds the speech model of
    /// the book's language: without it nothing is heard, the book keeps its
    /// own names, and nothing is downloaded (the stand-in is only asked
    /// whether the model is installed).
    func testWithoutTheModelOfTheBooksLanguageNothingIsHeard() throws {
        let names = ScriptedChapterNames(script: Self.script, installedLanguages: ["de"])
        let archive = try makeTalkingBook(titles: Self.titles, language: "en-US")

        let imported = try importBook(archive, by: names)

        XCTAssertNil(imported.chapterNaming)
        XCTAssertEqual(names.heard.entries, ["installed en-US"])
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles)
    }

    /// A book that names no language has none to hear in, and the import
    /// does not guess one: it keeps its names without asking the model.
    func testABookWithNoLanguageIsNotHeard() throws {
        let names = ScriptedChapterNames(script: Self.script)
        let archive = try makeTalkingBook(titles: Self.titles, language: nil)

        let imported = try importBook(archive, by: names)

        XCTAssertNil(imported.chapterNaming)
        XCTAssertEqual(names.heard.entries, [])
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles)
    }

    /// The language the model is asked for is the book's `dc:language`
    /// brought to a locale, however it is spelled.
    func testTheBooksLanguageIsAskedForAsALocale() throws {
        let names = ScriptedChapterNames(script: [:], installedLanguages: [])
        // "Kapitel" is a label only in a German book, so the chapter is heard
        // for only when the language reaches the rules, and the model is
        // asked for German as the book spells it, in the locale's own form.
        let archive = try makeTalkingBook(titles: ["Kapitel 01"], language: "ger-AT")

        _ = try importBook(archive, by: names)

        XCTAssertEqual(names.heard.entries, ["installed de-AT"])
    }

    /// A chapter whose audio cannot be heard keeps the book's name, and the
    /// others are named all the same.
    func testAChapterThatCannotBeHeardKeepsItsName() throws {
        let names = ScriptedChapterNames(script: Self.script, refused: ["a.wav@12"])
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        let imported = try importBook(archive, by: names)

        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "The Winter Fleet", "Track 03", "Chapter 4"])
        XCTAssertEqual(sections.map(\.bookTitle), ["Track 01", nil, nil, nil])
        XCTAssertEqual(imported.chapterNaming, ChapterNamingReport(named: 1, heard: 3, stopped: nil))
    }

    /// An import with no transcriber, which is every import but the
    /// library's own of an archive, on the Mac and the iPhone alike, hears
    /// nothing and leaves the names as the book gave them.
    func testAnImportWithNoTranscriberNamesNothing() throws {
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        let imported = try importBook(archive, by: nil)

        XCTAssertNil(imported.chapterNaming)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles)
    }

    // MARK: - The Library's Import

    /// The library's own import of an archive names the chapters with the
    /// library's recognizer (`LibraryViewModel.chapterNames`). It is the
    /// import the iPhone's Add to Library and a file another app sends reach
    /// (`PhoneImportCopier` calls `importFiles(urls:toFolder:)`), as the
    /// Mac's Import does, in code both apps share: an import that stopped
    /// handing the naming step its recognizer fails here for both (D4).
    @MainActor
    func testTheLibrarysArchiveImportNamesTheChapters() throws {
        useAfterImportingBehavior(.keepOriginal)
        let names = ScriptedChapterNames(script: Self.script)
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        library.chapterNames = names

        library.importFiles(urls: [archive], toFolder: folderPath)

        XCTAssertTrue(
            eventually(within: 60) { !library.library.books.isEmpty || library.showError },
            "the import never finished"
        )
        XCTAssertFalse(library.showError, library.errorMessage ?? "")
        let book = try XCTUnwrap(library.library.books.first)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"])
        XCTAssertEqual(names.heard.entries.first, "installed en", "the import never asked the library's recognizer")
    }

    /// A reload of a talking book from its web address hears the new copy's
    /// chapters too. The names heard as the book was added would otherwise
    /// turn back into numbers (FU37).
    @MainActor
    func testAReloadFromTheWebNamesTheChapters() async throws {
        let names = ScriptedChapterNames(script: Self.script)
        let folder = try makeSandboxDirectory("Web talking book")
        let file = folder.appendingPathComponent("times.zip")
        try FileManager.default.copyItem(at: try makeTalkingBook(titles: Self.titles, language: "en"), to: file)
        var source = WebSource(address: WebTestPages.address)
        source.archiveMember = []
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        library.chapterNames = names

        let copy = await library.importWebCopy(
            WebDownload(file: file, folder: folder, source: source, isPage: false, isArchive: true),
            as: WebImportOrigin(source: source), toFolder: folderPath
        )

        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: try copy.get().bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"])
    }

    // MARK: - Afterwards (D3)

    /// A book added without names is named from Book Settings, its headings
    /// and record take the names heard, and the book's own names come back.
    /// Its bookmarks and saved place stay where they were. The device is held
    /// while the chapters are heard, since the iPhone's lock would stop it.
    @MainActor
    func testABookInTheLibraryIsNamedAndGivenItsOwnNamesBack() async throws {
        let (library, book) = try await importToLibrary(audio: "a.wav")
        let sections = { try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments) }
        XCTAssertEqual(try sections().map(\.title), Self.titles)
        let places = try XCTUnwrap(library.bookByID(book.id)).relocatablePlaces
        library.chapterNames = ScriptedChapterNames(script: Self.script)
        var said: [String] = []
        let model = ChapterNamesModel(book: book, library: library, announce: { said.append($0) })
        await model.load()
        XCTAssertEqual(model.offer, ChapterRenaming.Offer(canName: true, canRestore: false))
        var holds: [String] = []
        library.beginHold = { name in
            holds.append(name)
            return { holds.append("end") }
        }

        await model.name()

        XCTAssertEqual(holds, ["Naming chapters", "end"])
        let named = ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"]
        XCTAssertEqual(try sections().map(\.title), named)
        XCTAssertEqual(try sections().map(\.bookTitle), ["Track 01", nil, "Track 03", nil])
        XCTAssertEqual(headings(of: book, in: library), named)
        XCTAssertEqual(said, [ImportProgressWording.chapterNaming(ChapterNamingReport(named: 2, heard: 3, stopped: nil))])
        XCTAssertEqual(model.offer, ChapterRenaming.Offer(canName: true, canRestore: true), "Chapter 4 is still only a number")
        XCTAssertFalse(model.isWorking)

        await model.restore()

        XCTAssertEqual(try sections().map(\.title), Self.titles)
        XCTAssertEqual(try sections().map(\.bookTitle), [nil, nil, nil, nil])
        XCTAssertEqual(headings(of: book, in: library), Self.titles)
        XCTAssertEqual(said.last, BookSettingsWording.namesRestored)
        XCTAssertEqual(try XCTUnwrap(library.bookByID(book.id)).relocatablePlaces, places)
    }

    /// Without the book's speech model nothing is named, and the button says
    /// what to do. Cancel leaves every name as it was.
    @MainActor
    func testNamingAfterwardsNeedsTheModelAndCanBeCancelled() async throws {
        let (library, book) = try await importToLibrary(audio: "a.wav")
        library.chapterNames = ScriptedChapterNames(script: Self.script, installedLanguages: [])
        var said: [String] = []
        let model = ChapterNamesModel(book: book, library: library, announce: { said.append($0) })
        await model.name()
        XCTAssertEqual(said, [BookSettingsWording.noSpeechModel(languageName: TranscriptionWording.modelLanguageName(of: "en"))])

        library.chapterNames = ScriptedChapterNames(script: Self.script) { key in
            // Waits for the press to land, so that the naming surely reads it
            // before the next chapter. The main actor is free: the test is
            // suspended on the naming.
            if key == "a.wav@0" { DispatchQueue.main.sync { MainActor.assumeIsolated { model.cancel() } } }
        }
        await model.name()

        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles)
    }

    /// A name typed while another is heard stays, and the listener hears
    /// the count actually written to the book.
    @MainActor
    func testNamingCountsOnlyTheNamesTheManifestTook() async throws {
        let (library, book) = try await importToLibrary(audio: "a.wav")
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        library.chapterNames = ScriptedChapterNames(script: Self.script) { key in
            guard key == "a.wav@0" else { return }
            do {
                try BookManifestFile.change(manifestAt: location, of: book.id) { object in
                    guard var rows = object["segments"] as? [[String: Any]], let first = rows.indices.first else { return }
                    rows[first]["title"] = "The timetable"
                    object["segments"] = rows
                }
            } catch { XCTFail(error.localizedDescription) }
        }
        var said: [String] = []
        let model = ChapterNamesModel(book: book, library: library, announce: { said.append($0) })
        await model.name()
        XCTAssertEqual(headings(of: book, in: library).first, "The timetable")
        XCTAssertEqual(said.last, ImportProgressWording.chapterNaming(ChapterNamingReport(named: 1, heard: 3, stopped: nil)))
    }

    /// Names that another device, or a person in manifest.json, gave a book's
    /// sections are taken by the look at its manifest, the row's title kept.
    @MainActor
    func testALookTakesRenamedSections() async throws {
        let (library, book) = try await importToLibrary(audio: "a.wav")
        library.updateBook(id: book.id) { $0.title = "A title typed here" }
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        try BookManifestFile.change(manifestAt: location, of: book.id) { object in
            var rows = object["segments"] as? [[String: Any]] ?? []
            rows[0]["title"] = "Ferry schedules"
            object["segments"] = rows
        }

        let row = try XCTUnwrap(library.bookByID(book.id))
        let found = BookManifestEditSessions.shared.look(at: row)

        guard case .adopted(let edit) = found else { return XCTFail("\(found)") }
        XCTAssertNil(edit.title)
        XCTAssertEqual(edit.index.allHeadings.first?.text, "Ferry schedules")
    }

    /// Another copy corrected the original heading while the displayed
    /// name stayed the same. Restoring from the first read must keep it.
    @MainActor
    func testRestoringNamesKeepsANewerOriginalUnderTheSameHeading() async throws {
        let (_, book) = try await importToLibrary(audio: "a.wav")
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        /// Change just the name kept beside the displayed heading.
        func setOriginal(_ title: String) throws {
            let changed = try BookManifestFile.change(manifestAt: location, of: book.id) { object in
                guard var rows = object["segments"] as? [[String: Any]], let first = rows.indices.first else { return }
                rows[first]["bookTitle"] = title
                rows[first]["heardTitle"] = rows[first]["title"]
                object["segments"] = rows
            }
            XCTAssertTrue(changed)
        }
        try setOriginal("First title")
        let read = try XCTUnwrap(ChapterRenaming.read(book))
        let restored = ChapterRenaming.restoringBookNames(read.sections)
        try setOriginal("Corrected title")

        let edit = try BookManifestEditSessions.shared.queue.sync {
            try ChapterRenaming.write(restored, over: read, of: book)
        }

        XCTAssertNil(edit)
        let saved = try XCTUnwrap(ChapterRenaming.read(book)?.sections.first)
        XCTAssertEqual(saved.title, read.sections.first?.title)
        XCTAssertEqual(saved.bookTitle, "Corrected title")
    }

    /// Replacement keeps the library ID. A recording with exactly the same
    /// numbered chapters must not take the names heard in the first book.
    @MainActor
    func testNamingLeavesAReplacementWithTheSameChapterTimesAlone() async throws {
        let (_, book) = try await importToLibrary(audio: "a.wav")
        let read = try XCTUnwrap(ChapterRenaming.read(book))
        var renamed = read.sections
        let first = try XCTUnwrap(renamed.indices.first)
        renamed[first].title = "Ferry schedules"
        var replacement = book
        replacement.md5Hash = FingerprintHasher.md5.digestOfData(Data("A different recording".utf8))
        var record = try BookInfo.load(from: book.tmbDirectory)
        record.metadata.md5Hash = replacement.md5Hash
        try record.save(to: book.tmbDirectory)

        // The package may arrive before the row, or both may have arrived.
        for row in [book, replacement] {
            let saved = try BookManifestEditSessions.shared.queue.sync {
                try ChapterRenaming.write(renamed, over: read, of: row)
            }
            XCTAssertNil(saved)
            XCTAssertEqual(ChapterRenaming.read(row)?.sections, read.sections)
        }
    }

    /// A new heading with the old start can still cut off a listener's
    /// place. The look must leave the six-second section in the record.
    @MainActor
    func testALookLeavesASectionShortenedAlongsideItsName() async throws {
        let (library, book) = try await importToLibrary(audio: "a.wav")
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        let row = try XCTUnwrap(library.bookByID(book.id))
        let before = try XCTUnwrap(row.storedBookInfo()?.contentIndex?.restoredAudioSegments())
        XCTAssertEqual(before.first?.endTime, 6)
        let changed = try BookManifestFile.change(manifestAt: location, of: book.id) { object in
            guard var rows = object["segments"] as? [[String: Any]], let first = rows.indices.first else { return }
            rows[first]["title"] = "Ferry schedules"
            rows[first]["endTime"] = 2
            rows[first]["clips"] = nil
            object["segments"] = rows
        }
        XCTAssertTrue(changed)

        let found = BookManifestEditSessions.shared.look(at: row)

        guard case .missing = found else { return XCTFail("\(found)") }
        XCTAssertEqual(row.storedBookInfo()?.contentIndex?.restoredAudioSegments(), before)
    }

    /// Audio the app converts is converted first and then heard, the name
    /// clips following their tracks.
    func testConvertedAudioIsHeard() throws {
        let names = ScriptedChapterNames(script: ["a.m4a@0": [TranscriptFixtures.sentence("Ferry schedules.", from: 0, to: 1500)]])
        let archive = try makeTalkingBook(titles: Self.titles, language: "en", audio: "a.caf")

        let imported = try importBook(archive, by: names)

        let manifest = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest)
        XCTAssertEqual(manifest.language, "en")
        XCTAssertEqual(manifest.segments?.first?.title, "Ferry schedules")
        XCTAssertEqual(manifest.segments?.first?.nameClip?.file, "a.m4a")
    }

    // MARK: - Cancel

    /// A recognizer that does not answer within its time limit stops the
    /// naming: the chapter heard before it keeps the name heard, no chapter
    /// after it is heard, and the import goes on, where it would otherwise
    /// wait for good on a recognizer that ignores even Cancel.
    func testARecognizerThatStallsStopsTheNamingAtItsTimeLimit() throws {
        var names = ScriptedChapterNames(script: Self.script, stalled: ["a.wav@12"])
        // Long enough for an answer that comes at once, even on a busy Mac.
        names.timeLimit = .seconds(2)
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        let imported = try importBook(archive, by: names)

        XCTAssertEqual(names.heard.entries, ["installed en", "hear a.wav 0.0 3.0 en", "hear a.wav 12.0 3.0 en"])
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), ["Ferry schedules", "The Winter Fleet", "Track 03", "Chapter 4"])
        XCTAssertEqual(imported.chapterNaming, ChapterNamingReport(named: 1, heard: 3, stopped: nil))
    }

    /// Cancel pressed while the chapters are being named stops the naming
    /// alone: the book is imported with every name its own book gave, none
    /// of those heard so far is kept, no further chapter is heard, and the
    /// report says the naming was cancelled.
    func testCancelDuringTheNamingKeepsTheBookWithItsOwnNames() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: Self.script) { key in
            // The first chapter's name has been heard.
            if key == "a.wav@0" { cancellation.cancel() }
        }
        let steps = StepLog()
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")

        let imported = try ImportCancellation.$current.withValue(cancellation) {
            try importBook(archive, by: names, observer: steps.observer)
        }

        XCTAssertEqual(imported.chapterNaming, ChapterNamingReport(named: 0, heard: 3, stopped: .cancelled))
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles, "a name heard before the cancel was kept")
        XCTAssertEqual(sections.map(\.bookTitle), [nil, nil, nil, nil])
        XCTAssertEqual(names.heard.entries, ["installed en", "hear a.wav 0.0 3.0 en"], "a chapter was heard after the cancel")
        XCTAssertTrue(steps.steps.contains(.readingAudio), "the import stopped with the naming")
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.book.bookFileURL.path))
    }

    /// Cancel pressed while the chapters are being named keeps a book whose
    /// audio the import converted first: a CAF file, converted to M4A and
    /// then heard. The book is imported with its own names and its converted
    /// audio.
    func testCancelDuringTheNamingKeepsABookWhoseAudioIsConverted() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: [:]) { key in
            if key == "a.m4a@0" { cancellation.cancel() }
        }
        let archive = try makeTalkingBook(titles: Self.titles, language: "en", audio: "a.caf")

        let imported = try ImportCancellation.$current.withValue(cancellation) {
            try importBook(archive, by: names)
        }

        XCTAssertEqual(imported.chapterNaming, ChapterNamingReport(named: 0, heard: 3, stopped: .cancelled))
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: imported.book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.title), Self.titles)
        XCTAssertFalse(sections.contains { $0.file == "a.caf" }, "the CAF audio was not converted")
    }

    /// Cancel pressed before the naming begins, while the audio is
    /// converted, stops the import, as Cancel stops any import at its next
    /// step: nothing is heard, no book is published, and nothing is left in
    /// the library folder.
    func testCancelBeforeTheNamingStopsTheImport() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: Self.script)
        let steps = StepLog()
        let archive = try makeTalkingBook(titles: Self.titles, language: "en")
        let stopAtConversion: ImportStepObserver = { step, package in
            try steps.observer(step, package)
            if step == .convertingAudio { cancellation.cancel() }
        }

        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
            try importBook(archive, by: names, observer: stopAtConversion)
        }) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }

        XCTAssertEqual(names.heard.entries, [])
        XCTAssertFalse(steps.steps.contains { if case .namingChapters = $0 { return true } else { return false } })
        XCTAssertFalse(steps.steps.contains(.publishing), "the cancelled import went on to publish its book")
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        XCTAssertEqual(left, [], "the cancelled import left files behind")
    }

    // MARK: - Fixtures

    /// The talking book added to a library of its own with none of its
    /// chapters named, as a book added before naming was. It waits without
    /// holding the main actor, on which the import ends.
    @MainActor
    private func importToLibrary(audio: String) async throws -> (LibraryViewModel, Book) {
        useAfterImportingBehavior(.keepOriginal)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        library.chapterNames = ScriptedChapterNames(script: [:], installedLanguages: [])
        let archive = try makeTalkingBook(titles: Self.titles, language: "en", audio: audio)
        library.importFiles(urls: [archive], toFolder: folderPath)
        let hasEnded = await eventually(timeout: 60) { !library.library.books.isEmpty || library.showError }
        XCTAssertTrue(hasEnded, "the import never finished")
        return (library, try XCTUnwrap(library.library.books.first))
    }

    /// The headings the record of `book` holds.
    @MainActor
    private func headings(of book: Book, in library: LibraryViewModel) -> [String] {
        library.bookByID(book.id)?.storedBookInfo()?.contentIndex?.allHeadings.map(\.text) ?? []
    }

    /// Imports the talking book `archive` as the Mac's import does, hearing
    /// its chapters with `names`.
    private func importBook(
        _ archive: URL,
        by names: ScriptedChapterNames?,
        observer: ImportStepObserver? = nil
    ) throws -> ImportedBook {
        try FileImportService.importDAISYAudioZipWithReport(
            from: archive, standingInFor: nil, toFolder: folderPath, observer: observer, chapterNames: names
        )
    }

    /// A DAISY 2.02 talking book as an archive: one heading for each of
    /// `titles`, linking its section's first phrase, a two-second heading
    /// spoken and four seconds of the section after it, each section six
    /// seconds of silence in one audio file named `audio`, of the type its
    /// extension names. `language` is its `dc:language`, when it has one.
    /// The archive is removed when the test ends.
    private func makeTalkingBook(titles: [String], language: String?, audio: String = "a.wav") throws -> URL {
        let phrases = titles.indices.flatMap { number -> [(String, String, Double, Double)] in
            let start = Double(number * 6)
            return [("p\(number)", audio, start, start + 2), ("b\(number)", audio, start + 2, start + 6)]
        }
        let headings = titles.enumerated().map { number, title in
            "<h1><a href=\"part.smil#p\(number)\">\(title)</a></h1>"
        }
        let languageMeta = language.map { "<meta name=\"dc:language\" content=\"\($0)\"/>" } ?? ""
        let ncc = """
        <?xml version="1.0" encoding="utf-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head>
        <meta name="dc:title" content="Harbor Soundings"/>
        <meta name="dc:creator" content="Odile Marchetti"/>
        \(languageMeta)
        </head><body>
        \(headings.joined(separator: "\n"))
        </body></html>
        """
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let sound = folder.appendingPathComponent(audio)
        try AudioTestFixtures.writeSilence(to: sound, duration: Double(titles.count * 6))
        let archive = try makeTemporaryZip(prefix: "ChapterNaming", entries: [
            "ncc.html": Data(ncc.utf8),
            "part.smil": Data(DAISYMultiClipSectionTests.smil202(phrases).utf8),
            audio: try Data(contentsOf: sound)
        ])
        addTeardownBlock { try? FileManager.default.removeItem(at: archive) }
        return archive
    }
}
