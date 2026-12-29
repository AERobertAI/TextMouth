import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The import's step that names a talking book's chapters from their audio
/// (FMT63), as the Mac and the iPhone both run it (D4): it hears each generic
/// chapter through `ChapterNameTranscriber`, and stops, the book keeping its
/// own names, at the reader's Cancel or, on the iPhone, as the app leaves the
/// screen (`ChapterNamingStop`).
///
/// Shared with the iPhone's unit bundle. Nothing is heard: a scripted
/// stand-in gives the words and times a recognizer would
/// (`ScriptedChapterNames`) for a manifest built in memory, so no speech
/// model is loaded, no audio file is opened, nothing plays, and no
/// microphone is opened.
@MainActor
final class ChapterNamingStepTests: XCTestCase {

    override func setUp() async throws {
        // The app is on the screen, whatever the test host's own life cycle
        // said last.
        ChapterNamingStop.appCameBackToTheScreen()
    }

    override func tearDown() async throws {
        // A test that left the screen does not leave the next one off it.
        ChapterNamingStop.appCameBackToTheScreen()
    }

    /// The report of the four-chapter book named in full: two of the three
    /// numbered chapters take the name heard, and the fourth's audio says no
    /// more than its number.
    private static let named = ChapterNamingReport(named: 2, heard: 3, stopped: nil)
    /// The report of the same book's naming stopped as the app left the
    /// screen: nothing is named.
    private static let leftTheScreen = ChapterNamingReport(named: 0, heard: 3, stopped: .leftTheScreen)
    /// The stretch of the last chapter heard, the fourth; read by the
    /// stand-in's closure, off the main actor.
    nonisolated private static let lastChapter = "a.wav@18"
    /// What the stand-in is asked when every generic chapter is heard.
    private static let everyChapterHeard = [
        "installed en", "hear a.wav 0.0 3.0 en", "hear a.wav 12.0 3.0 en", "hear a.wav 18.0 3.0 en"
    ]

    // MARK: - Naming

    /// The step names the generic chapters as the import does on either
    /// platform: it counts the chapters heard, to its total, as the import's
    /// step, and each chapter named keeps the book's own name beside the one
    /// heard.
    func testTheStepNamesTheGenericChapters() throws {
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script)
        let steps = StepLog()

        let (report, manifest) = try nameChapters(by: names, observer: steps.observer)

        XCTAssertEqual(report, Self.named)
        XCTAssertEqual(manifest.segments?.map(\.title), ["Ferry schedules", "The Winter Fleet", "Salt pans", "Chapter 4"])
        XCTAssertEqual(manifest.segments?.map(\.bookTitle), ["Track 01", nil, "Track 03", nil])
        XCTAssertEqual(names.heard.entries, Self.everyChapterHeard)
        XCTAssertEqual(steps.steps, (0...3).map { ImportStep.namingChapters(done: $0, of: 3) })
    }

    /// Without the speech model of the book's language the step names
    /// nothing, shows no step, downloads nothing (the stand-in is only asked
    /// whether the model is installed), and writes one line to the log.
    func testWithoutTheModelTheStepNamesNothingAndSaysSoInTheLog() throws {
        let line = "CHAPTER_NAMING: skipped, no speech model is installed for en"
        let linesBefore = debugLogLines(containing: line).count
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script, installedLanguages: [])
        let steps = StepLog()

        let (report, manifest) = try nameChapters(by: names, observer: steps.observer)

        XCTAssertNil(report)
        XCTAssertEqual(names.heard.entries, ["installed en"])
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles)
        XCTAssertEqual(steps.steps, [])
        XCTAssertEqual(debugLogLines(containing: line).count, linesBefore + 1)
    }

    // MARK: - Leaving the Screen

    /// The app leaving the screen while a chapter is heard stops the naming:
    /// the book keeps every name its own book gave, the name heard so far
    /// is not kept, no further chapter is heard, and the report says why.
    func testLeavingTheScreenDuringTheNamingKeepsTheBooksOwnNames() throws {
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script) { key in
            // The first chapter's name is being heard.
            if key == "a.wav@0" { ChapterNamingStop.appLeftTheScreen() }
        }

        let (report, manifest) = try nameChapters(by: names)

        XCTAssertEqual(report, Self.leftTheScreen)
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles, "a name heard before the app left was kept")
        XCTAssertEqual(manifest.segments?.map(\.bookTitle), [nil, nil, nil, nil])
        XCTAssertEqual(names.heard.entries, ["installed en", "hear a.wav 0.0 3.0 en"], "a chapter was heard off the screen")
    }

    /// Leaving the screen cuts short the wait for the chapter being heard: a
    /// recognizer that stops when its task is cancelled, as the system's
    /// does, ends at once rather than after its 20 seconds.
    func testLeavingTheScreenCutsShortTheChapterBeingHeard() throws {
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script, slow: ["a.wav@0"]) { key in
            if key == "a.wav@0" { ChapterNamingStop.appLeftTheScreen() }
        }
        let started = ContinuousClock.now

        let (report, _) = try nameChapters(by: names)

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(10), "the naming waited for the chapter's answer")
        XCTAssertEqual(report, Self.leftTheScreen)
        XCTAssertEqual(names.heard.entries, ["installed en", "hear a.wav 0.0 3.0 en"])
    }

    /// A naming begun while the app is off the screen hears no chapter, and
    /// one begun once the app is back names the book.
    func testANamingBegunOffTheScreenWaitsForTheAppToComeBack() throws {
        ChapterNamingStop.appLeftTheScreen()
        let away = ScriptedChapterNames(script: ChapterNamingFixtures.script)

        let (report, manifest) = try nameChapters(by: away)

        XCTAssertEqual(report, Self.leftTheScreen)
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles)
        XCTAssertEqual(away.heard.entries, ["installed en"])

        ChapterNamingStop.appCameBackToTheScreen()
        XCTAssertEqual(try namingReport(), Self.named)
    }

    /// A naming that has ended is let go: the app leaving the screen later
    /// stops only the namings under way.
    func testANamingThatEndedIsNotStoppedLater() {
        let stop = ChapterNamingStop()
        stop.watching(nil) {}

        ChapterNamingStop.appLeftTheScreen()

        XCTAssertNil(stop.reason)
        XCTAssertFalse(stop.cancellation.isCancelled)
    }

    /// The first reason a naming is stopped for is the one kept: a Cancel
    /// after the app left the screen does not make the naming a cancelled
    /// one, nor the other way round. Either cancels the wait on the
    /// recognizer.
    func testAStopKeepsItsFirstReason() {
        let left = ChapterNamingStop()
        XCTAssertNil(left.reason)
        XCTAssertFalse(left.cancellation.isCancelled)
        left.stop(.leftTheScreen)
        left.stop(.cancelled)
        XCTAssertEqual(left.reason, .leftTheScreen)
        XCTAssertTrue(left.cancellation.isCancelled)

        let cancelled = ChapterNamingStop()
        cancelled.stop(.cancelled)
        cancelled.stop(.leftTheScreen)
        XCTAssertEqual(cancelled.reason, .cancelled)
        XCTAssertTrue(cancelled.cancellation.isCancelled)
    }

    // MARK: - The Reader's Cancel

    /// The import's Cancel reaches the naming under way and cuts short the
    /// chapter being heard, as leaving the screen does, and the report says
    /// the naming was cancelled: the book keeps its own names.
    func testTheImportsCancelStopsTheNamingAtOnce() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script, slow: ["a.wav@0"]) { key in
            if key == "a.wav@0" { cancellation.cancel() }
        }
        let started = ContinuousClock.now

        let (report, manifest) = try ImportCancellation.$current.withValue(cancellation) {
            try nameChapters(by: names)
        }

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(10), "the naming waited for the chapter's answer")
        XCTAssertEqual(report, ChapterNamingReport(named: 0, heard: 3, stopped: .cancelled))
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles)
    }

    // MARK: - A Stop After the Last Chapter

    /// The app leaving the screen as the last chapter is heard, when every
    /// name has been heard, still keeps every name the book gave: the names
    /// are written only after the step's last check.
    func testLeavingTheScreenAsTheLastChapterIsHeardKeepsTheBooksOwnNames() throws {
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script) { key in
            if key == Self.lastChapter { ChapterNamingStop.appLeftTheScreen() }
        }

        let (report, manifest) = try nameChapters(by: names)

        XCTAssertEqual(report, Self.leftTheScreen)
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles, "the names heard were kept")
        XCTAssertEqual(manifest.segments?.map(\.bookTitle), [nil, nil, nil, nil])
        XCTAssertEqual(names.heard.entries, Self.everyChapterHeard)
    }

    /// The app leaving the screen as the step says every chapter was heard
    /// keeps the book's own names too.
    func testLeavingTheScreenAsTheStepEndsKeepsTheBooksOwnNames() throws {
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script)
        let leaveAtTheEnd: ImportStepObserver = { step, _ in
            if step == .namingChapters(done: 3, of: 3) { ChapterNamingStop.appLeftTheScreen() }
        }

        let (report, manifest) = try nameChapters(by: names, observer: leaveAtTheEnd)

        XCTAssertEqual(report, Self.leftTheScreen)
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles, "the names heard were kept")
        XCTAssertEqual(names.heard.entries, Self.everyChapterHeard)
    }

    /// The reader's Cancel as the last chapter is heard keeps the book's own
    /// names, and the report says the naming was cancelled.
    func testCancelAsTheLastChapterIsHeardKeepsTheBooksOwnNames() throws {
        let cancellation = ImportCancellation()
        let names = ScriptedChapterNames(script: ChapterNamingFixtures.script) { key in
            if key == Self.lastChapter { cancellation.cancel() }
        }

        let (report, manifest) = try ImportCancellation.$current.withValue(cancellation) {
            try nameChapters(by: names)
        }

        XCTAssertEqual(report, ChapterNamingReport(named: 0, heard: 3, stopped: .cancelled))
        XCTAssertEqual(manifest.segments?.map(\.title), ChapterNamingFixtures.titles, "the names heard were kept")
        XCTAssertEqual(names.heard.entries, Self.everyChapterHeard)
    }

    // MARK: - Afterwards (D3)

    /// Putting the book's own names back leaves a name typed over a heard one,
    /// and takes a name whose heard form was not kept.
    func testPuttingTheNamesBackLeavesATypedName() throws {
        var sections = try XCTUnwrap(ChapterNamingFixtures.manifest().segments)
        for index in [0, 1, 2] { sections[index].bookTitle = "Track 0\(index + 1)" }
        sections[0].heardTitle = sections[0].title
        sections[1].title = "Typed by hand"
        sections[1].heardTitle = "Heard"

        let restored = ChapterRenaming.restoringBookNames(sections)

        XCTAssertEqual(restored.map(\.title), ["Track 01", "Typed by hand", "Track 03", "Chapter 4"])
        XCTAssertEqual(restored.map(\.bookTitle), [nil, "Track 02", nil, nil])
    }

    /// A section of a book added before name clips were kept is heard at its
    /// own start, only when asked afterwards; a section already named is not
    /// heard again.
    func testLaterNamingHearsSectionsWithoutNameClips() throws {
        let section = try XCTUnwrap(AudioSegment(title: "Track 01", clips: [AudioClip(file: "a.wav", startTime: 0, endTime: 60)]))
        var named = section
        named.bookTitle = "Track 02"
        let folder = FileManager.default.temporaryDirectory

        for (fromSectionStarts, expected) in [(false, [Int]()), (true, [0])] {
            XCTAssertEqual(
                ChapterNaming.candidates(in: [section, named], language: "en", audioDirectory: folder, fromSectionStarts: fromSectionStarts),
                expected
            )
        }
    }

    // MARK: - The Library's Import

    /// The library's import of an archive, which the iPhone's Add to Library
    /// and a file another app sends reach as the Mac's Import does, hears
    /// with the system's recognizer on both (D4): an iPhone that named
    /// nothing again fails here. That the import hands this recognizer to
    /// the naming step is the Mac's
    /// `DAISYChapterNamingTests.testTheLibrarysArchiveImportNamesTheChapters`,
    /// on code both apps share.
    func testTheLibrarysArchiveImportHearsWithTheSystemsRecognizer() {
        XCTAssertTrue(FileImportService.systemChapterNames is SystemChapterNameTranscriber)
        XCTAssertTrue(LibraryViewModel(initializeServices: false).chapterNames is SystemChapterNameTranscriber)
    }

    // MARK: - The iPhone's Life Cycle

    /// The iPhone app's life cycle moves the screen
    /// (`PhoneChapterNamingLifeCycle`): its move to the background stops the
    /// naming, and its return toward the foreground lets the next one run.
    /// An app launched in the background starts off the screen, until its
    /// first return.
    func testTheIPhonesLifeCycleMovesTheScreen() throws {
        let lifeCycle = PhoneLifeCycle()
        PhoneChapterNamingLifeCycle.install(on: lifeCycle, launchedInBackground: false)
        XCTAssertEqual(try namingReport(), Self.named)

        lifeCycle.sceneDidEnterBackground()
        XCTAssertEqual(try namingReport(), Self.leftTheScreen)

        lifeCycle.sceneWillEnterForeground()
        XCTAssertEqual(try namingReport(), Self.named)

        let launchedAway = PhoneLifeCycle()
        PhoneChapterNamingLifeCycle.install(on: launchedAway, launchedInBackground: true)
        XCTAssertEqual(try namingReport(), Self.leftTheScreen)

        launchedAway.sceneWillEnterForeground()
        XCTAssertEqual(try namingReport(), Self.named)
    }

    // MARK: - This Device's Recognizer

    /// Writes to the test log whether this device could name a book's
    /// chapters from its audio: the system's support for the recognizer, and
    /// the English model's state (FMT63, D4, which times a naming only where
    /// that model is installed). Both are questions to the system: nothing
    /// is downloaded, and no model is loaded. The model's state is asked
    /// within the import's own limit (`AsyncBridge.audioTagsTimeLimit`),
    /// since no test had asked the iPhone's simulator before: a system that
    /// never answers is written so, and not waited on. Every iPhone system
    /// the app runs on is new enough for the recognizer.
    func testThisDevicesRecognizerIsWrittenToTheLog() {
        let support = TranscriptionAvailability.systemSupport
        let english: String
        do {
            english = try AsyncBridge.waitForResult(timeLimit: AsyncBridge.audioTagsTimeLimit) { () async -> String in
                let status = await TranscriptionAvailability.modelStatus(for: Locale(identifier: "en-US"))
                return "\(status)"
            }
        } catch {
            english = "not answered: \(error)"
        }
        print("CHAPTER_NAMING_PROBE: recognizer \(support), English model \(english)")
        #if os(iOS)
        XCTAssertNotEqual(support, .needsNewerSystem)
        #endif
    }

    // MARK: - Fixtures

    /// The report of the four-chapter book's naming by a stand-in that
    /// hears its script (`nameChapters(by:observer:)`).
    private func namingReport() throws -> ChapterNamingReport? {
        try nameChapters(by: ScriptedChapterNames(script: ChapterNamingFixtures.script)).report
    }

    /// Names the chapters of the four-chapter book
    /// (`ChapterNamingFixtures.manifest()`), whose language is English, as
    /// the import's step does (`FileImportService.nameChapters`), in an
    /// import of its own whose steps `observer` is told: the report, and the
    /// manifest as the step left it.
    private func nameChapters(
        by names: ScriptedChapterNames,
        observer: ImportStepObserver? = nil
    ) throws -> (report: ChapterNamingReport?, manifest: AudioManifest) {
        // The stand-in opens nothing: the folder is only where the import
        // would have put the book's audio.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ChapterNaming-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifestURL = folder.appendingPathComponent(AudioManifest.fileName)
        try JSONEncoder().encode(ChapterNamingFixtures.manifest()).write(to: manifestURL)
        let report = try ImportRun.perform(importing: "Harbor Soundings.zip", observer: observer) { run in
            try FileImportService.nameChapters(
                manifestAt: manifestURL, language: "en", audioDirectory: folder, by: names, run: &run, in: folder
            )
        }
        return (report, try AudioManifest.decoded(from: Data(contentsOf: manifestURL)))
    }
}

// MARK: - Progress and Announcements

/// What the import says while the chapters of a talking book are named from
/// its audio, and what VoiceOver hears as the import ends (FMT63): the
/// Mac's overlay and the iPhone's card show the same step, and VoiceOver
/// hears the same line of how the naming went (D4). What is announced is
/// collected, not posted (`VoiceOverAnnouncer.collectingAnnouncements`).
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
    /// chapters were named ends, however short it was: that the book finished
    /// importing, and how many chapters were named of how many were heard.
    func testTheEndOfTheNamingIsAnnouncedOnce() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let said = VoiceOverAnnouncer.collectingAnnouncements {
            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 15, heard: 17, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            clock.advance(by: 12)
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 15, heard: 17, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 1, heard: 1, stopped: nil))

            progress.showBook("Harbor Soundings.zip")
            progress.end(.book, chapterNaming: ChapterNamingReport(named: 0, heard: 6, stopped: nil))

            // An import that did not name chapters says only its end, which
            // the Mac leaves to be told once no import is left.
            progress.showBook("Harbor Soundings.zip")
            progress.end(.book)
        }

        let end = "Finished importing “Harbor Soundings.zip”."
        let named = [
            "\(end) Named 15 of 17 chapters from the audio.",
            "\(end) Named 15 of 17 chapters from the audio.",
            "\(end) Named 1 of 1 chapter from the audio.",
            "\(end) Named 0 of 6 chapters from the audio."
        ]
        #if os(iOS)
        XCTAssertEqual(said.map(\.message), named + [end])
        #else
        XCTAssertEqual(said.map(\.message), named)
        #endif
    }

    /// Cancel pressed during the naming leaves the book imported, and says
    /// so: VoiceOver hears that the book finished importing, that the naming
    /// was cancelled, and that the book keeps its own names. A Cancel that
    /// came too late to stop the naming, or the import, is followed by the
    /// end it did not stop (B85).
    ///
    /// Each Cancel comes at a step the book finishes past, the naming or
    /// the saving of its record, so the overlay says "after this book": the
    /// same ZIP at its first step would be stopped by Cancel at its
    /// extraction, and the overlay would say "now" (B60).
    func testAfterCancelTheEndSaysWhatBecameOfTheNaming() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let said = VoiceOverAnnouncer.collectingAnnouncements {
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

        XCTAssertEqual(said.map(\.message), [
            "Cancelling after this book...",
            "Finished importing “Harbor Soundings.zip”. Naming the chapters was cancelled. The book keeps its own chapter names.",
            "Cancelling after this book...",
            "Finished importing “Harbor Soundings.zip”. Named 17 of 17 chapters from the audio.",
            "Cancelling after this book...",
            "Finished importing “Harbor Soundings.zip”."
        ])
    }

    /// A naming the iPhone stopped as the app left the screen is said as the
    /// import ends, after the book's end: the book was imported with the
    /// names its own book gives. A Cancel pressed later stops nothing of the
    /// naming or the import, so the same end follows it (B85).
    func testANamingStoppedOffTheScreenIsSaidAsTheImportEnds() {
        let line = "Naming the chapters stopped when TextMouth left the screen. The book keeps its own chapter names."
        let stopped = ChapterNamingReport(named: 0, heard: 17, stopped: .leftTheScreen)
        XCTAssertEqual(ImportProgressWording.chapterNaming(stopped), line)
        XCTAssertFalse(stopped.wasCancelled, "the rest of the import would run as if Cancel had been pressed")
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let said = VoiceOverAnnouncer.collectingAnnouncements {
            progress.showBook("Harbor Soundings.zip", at: .namingChapters(done: 3, of: 17))
            clock.advance(by: 30)
            progress.end(.book, chapterNaming: stopped)

            progress.showBook("Harbor Soundings.zip", at: .savingRecord)
            clock.advance(by: 30)
            progress.cancel()
            progress.end(.book, chapterNaming: stopped)
        }

        let end = "Finished importing “Harbor Soundings.zip”. " + line
        XCTAssertEqual(said.map(\.message), [end, "Cancelling after this book...", end])
    }

    /// The iPhone's progress card shows the naming step as the Mac's overlay
    /// does, with the chapters heard of the total, and once Cancel is
    /// pressed that the import stops after this book, which keeps its own
    /// names.
    func testTheIPhonesCardShowsTheNamingAndItsCancel() {
        let now = Date(timeIntervalSinceReferenceDate: 100)
        var state = ImportProgressState(book: "Harbor Soundings.zip", at: now, step: .namingChapters(done: 3, of: 17))
        let step = "“Harbor Soundings.zip”, naming its chapters from the audio: 3 of 17 chapters"

        XCTAssertEqual(PhoneImportWording.cardLines(copying: nil, state: state, at: now), [step])
        state.cancel()
        XCTAssertEqual(PhoneImportWording.cardLines(copying: nil, state: state, at: now), [step, "Cancelling after this book..."])
    }
}
