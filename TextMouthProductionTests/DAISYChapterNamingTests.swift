import os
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

    /// The four chapters most tests use: two numbered ones, a named one, and
    /// a numbered one whose audio says no more than its number.
    private static let titles = ["Track 01", "The Winter Fleet", "Track 03", "Chapter 4"]

    /// What the stand-in hears at the start of the first, third, and fourth
    /// chapters: two names, and a number said as words.
    private static let script: [String: [TranscriptSentence]] = [
        "a.wav@0": [TranscriptFixtures.sentence("Ferry schedules.", from: 0, to: 1500)],
        "a.wav@12": [TranscriptFixtures.sentence("Salt pans.", from: 0, to: 1200)],
        "a.wav@18": [TranscriptFixtures.sentence("Chapter four.", from: 0, to: 1200)]
    ]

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

    /// Cancel pressed while the chapters are being named keeps the book even
    /// when the import goes on to convert its audio: a CAF file, which the
    /// recognizer hears as it is and the import converts, and whose
    /// conversion reads the same Cancel. The conversion is not stopped, and
    /// the book is imported with its own names and its converted audio.
    func testCancelDuringTheNamingKeepsABookWhoseAudioIsConverted() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: [:]) { key in
            if key == "a.caf@0" { cancellation.cancel() }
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

// MARK: - Progress and Announcements

/// What the import overlay says while the chapters of a talking book are
/// named from its audio, and what VoiceOver hears as the import ends
/// (FMT63).
@MainActor
final class ChapterNamingProgressTests: XCTestCase {

    /// The overlay says the step as it says a conversion's, with the chapters
    /// heard of the total; one chapter needs no count. A failure names the
    /// step in the same words.
    func testTheStepCountsTheChapters() {
        XCTAssertEqual(
            ImportProgressWording.book("Harbor Soundings.zip", step: .namingChapters(done: 12, of: 40)),
            "“Harbor Soundings.zip”, naming its chapters from the audio: 12 of 40 chapters"
        )
        XCTAssertEqual(
            ImportProgressWording.book("Harbor Soundings.zip", step: .namingChapters(done: 0, of: 2)),
            "“Harbor Soundings.zip”, naming its chapters from the audio: 0 of 2 chapters"
        )
        XCTAssertEqual(
            ImportProgressWording.book("Harbor Soundings.zip", step: .namingChapters(done: 0, of: 1)),
            "“Harbor Soundings.zip”, naming its chapters from the audio"
        )
        XCTAssertEqual(ImportStep.namingChapters(done: 3, of: 9).activity, "Naming its chapters from the audio")
        XCTAssertEqual(ImportStep.namingChapters(done: 3, of: 9).logPhrase, "naming its chapters from the audio")
    }

    /// VoiceOver hears one line as the import of a talking book whose
    /// chapters were named ends: how many were named of how many were
    /// heard, said after the book's end when the import ran long, and alone
    /// when it did not, since nothing else would say it.
    func testTheEndOfTheNamingIsAnnouncedOnce() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let recorder = recordingAnnouncements {
            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 15, heard: 17, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            clock.advance(by: 12)
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 15, heard: 17, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 1, heard: 1, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 0, heard: 6, stopped: nil))

            // An import that did not name chapters says what it always said.
            progress.showBook("Harbor Soundings.zip")
            progress.end(.book)
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Named 15 of 17 chapters from the audio.",
            "Finished importing “Harbor Soundings.zip”. Named 15 of 17 chapters from the audio.",
            "Named 1 of 1 chapter from the audio.",
            "Named 0 of 6 chapters from the audio."
        ])
    }

    /// Cancel pressed during the naming leaves the book imported, and says
    /// so: VoiceOver hears that the naming was cancelled and the book keeps
    /// its own names. After a Cancel that stopped nothing of the naming
    /// the end stays quiet, as every import's end does after Cancel.
    ///
    /// Each Cancel comes at a step the book finishes past, the naming or
    /// the saving of its record, so the overlay says "after this book": the
    /// same ZIP at its first step would be stopped by Cancel at its
    /// extraction, and the overlay would say "now" (B60).
    func testACancelledNamingIsSaidAndAnyOtherCancelStaysQuiet() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let recorder = recordingAnnouncements {
            progress.showBook("Harbor Soundings.zip", at: .namingChapters(done: 3, of: 17))
            clock.advance(by: 30)
            progress.cancel()
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 0, heard: 17, stopped: .cancelled))

            progress.showBook("Harbor Soundings.zip", at: .namingChapters(done: 16, of: 17))
            clock.advance(by: 30)
            progress.cancel()
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 17, heard: 17, stopped: nil))

            progress.showBook("Harbor Soundings.zip", at: .savingRecord)
            clock.advance(by: 30)
            progress.cancel()
            progress.end(.book)
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Cancelling after this book...",
            "Naming the chapters was cancelled. The book keeps its own chapter names.",
            "Cancelling after this book...",
            "Cancelling after this book..."
        ])
    }
}

// MARK: - Stand-ins

/// What a stand-in transcriber was asked, in order, from whatever thread it
/// was asked on.
final class HeardLog: Sendable {
    /// The lines so far, guarded by its lock.
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// Every line so far, in order.
    var entries: [String] { lines.withLock { $0 } }

    /// Adds one line.
    func note(_ line: String) { lines.withLock { $0.append(line) } }
}

/// The steps an import began, in order.
final class StepLog: Sendable {
    /// The steps so far, guarded by its lock.
    private let seen = OSAllocatedUnfairLock(initialState: [ImportStep]())

    /// Every step so far, in order.
    var steps: [ImportStep] { seen.withLock { $0 } }

    /// An import's step observer that records each step it is told.
    var observer: ImportStepObserver {
        { step, _ in self.seen.withLock { $0.append(step) } }
    }
}

/// A transcriber that hears nothing: it says what a script gives for each
/// stretch it is asked to hear, by the file's name and the second the
/// stretch starts at ("a.wav@12"), and records each question. It loads no
/// speech model and opens no audio file.
struct ScriptedChapterNames: ChapterNameTranscriber {
    /// What is heard, by stretch.
    var script: [String: [TranscriptSentence]]
    /// The two-letter codes of the languages whose model is "installed".
    var installedLanguages: Set<String> = ["en"]
    /// The stretches it fails to hear.
    var refused: Set<String> = []
    /// The stretches it is stuck on: it answers each 20 seconds late,
    /// whatever cancels it, as a recognizer that hangs would.
    var stalled: Set<String> = []
    /// How long the naming waits for an answer.
    var timeLimit: Duration = AsyncBridge.audioTagsTimeLimit
    /// Told each stretch it is asked to hear, as it hears it.
    var whenHeard: @Sendable (String) -> Void = { _ in }
    /// Every question, in order.
    let heard = HeardLog()

    init(
        script: [String: [TranscriptSentence]],
        installedLanguages: Set<String> = ["en"],
        refused: Set<String> = [],
        stalled: Set<String> = [],
        whenHeard: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.script = script
        self.installedLanguages = installedLanguages
        self.refused = refused
        self.stalled = stalled
        self.whenHeard = whenHeard
    }

    func installedLocale(forLanguage language: Locale) async -> Locale? {
        heard.note("installed \(language.identifier(.bcp47))")
        guard let code = language.language.languageCode?.identifier, installedLanguages.contains(code) else { return nil }
        return language
    }

    func sentences(
        inFileAt url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        locale: Locale
    ) async throws -> [TranscriptSentence] {
        let key = "\(url.lastPathComponent)@\(Int(start))"
        heard.note("hear \(url.lastPathComponent) \(start) \(duration) \(locale.identifier(.bcp47))")
        whenHeard(key)
        if refused.contains(key) { throw TranscriptionError.recognitionFailed("the speech recognizer is busy") }
        if stalled.contains(key) {
            // A continuation that no cancellation resumes.
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + 20) { continuation.resume() }
            }
        }
        return script[key] ?? []
    }
}
