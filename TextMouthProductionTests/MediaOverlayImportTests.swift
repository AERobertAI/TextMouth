import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// An EPUB whose publisher narrated it (its Media Overlays) imports as an
/// audiobook of the narration, with the book's own text as its transcript
/// (FMT46); one whose narration can't be used imports as its text, as every
/// other EPUB does, and the listener is told why. `EPUBMediaOverlayTests`
/// checks how the narration itself is read.
///
/// Each test imports into a library folder of its own, removed when it
/// ends. Nothing is played: the books hold silence, the sample's tones, and
/// the Ogg tone that the tests of Ogg audio convert. Shared with the
/// iPhone's unit bundle.
final class MediaOverlayImportTests: XCTestCase {
    private typealias Document = NarratedEPUBFixture.Document
    private typealias Par = NarratedEPUBFixture.Par

    /// The read-along sample: three paragraphs, each read by one second of
    /// its one sound file.
    private static let sample = "epub3-media-overlays/three-tones-read-along.epub"

    /// The hosted test root's library index, put back after each test.
    private var index: LibraryIndexSandbox?
    /// The library folder this test imports into.
    private var folderPath = ""
    /// That folder on disk.
    private var folder: URL {
        TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
    }

    override func setUpWithError() throws {
        index = try LibraryIndexSandbox.capture()
        folderPath = "Media Overlays \(UUID().uuidString.prefix(8))"
    }

    override func tearDownWithError() throws {
        index?.restore()
        if !folderPath.isEmpty { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: Fixtures

    /// Imports the book at `url` into this test's library folder; `observer`
    /// is told of the steps that work on its package.
    private func importBook(_ url: URL, observer: ImportStepObserver? = nil) throws -> ImportedBook {
        try FileImportService.importFileWithReport(from: url, toFolder: folderPath, observer: observer)
    }

    /// The book `title` made of `documents`, whose voice is four seconds of
    /// silence.
    private func narratedBook(_ documents: Document..., title: String = "The Narrated Book") -> NarratedEPUBFixture {
        var book = NarratedEPUBFixture(title: title, documents: documents)
        book.audio = [NarratedEPUBFixture.voice: Self.silence]
        return book
    }

    /// Four seconds of silence, as a sound file.
    private static let silence = ToneWriting.wave([.silence(4)], sampleRate: 8_000)

    /// The narrated import publishes an audio folder, with no package
    /// document left to supply these values on the next launch.
    @MainActor
    func testNarrationKeepsPublicationDetailsInTheRecord() throws {
        let epub = try copyOfFormatSample(Self.sample)
        var metadata = try EPUBParser.readMetadata(url: epub)
        metadata.publisher = "Guide Press"
        metadata.publicationDate = "1998"
        metadata.details.translators = ["H. Alonso"]
        metadata.details.bookDescription = "Three short examples."
        metadata.fieldsToWrite = [.translators, .bookDescription]
        _ = try EPUBParser.writeMetadata(metadata, to: epub)
        let book = try importBook(epub).book
        XCTAssertEqual(book.format, .audio)
        XCTAssertEqual(book.epubPublisher, metadata.publisher)
        XCTAssertEqual(book.epubPublicationDate, metadata.publicationDate)
        let stored = try BookInfo.load(from: book.tmbDirectory).metadata
        XCTAssertEqual(stored.publisher, metadata.publisher)
        XCTAssertEqual(stored.publicationDate, metadata.publicationDate)
        XCTAssertEqual(stored.details?.over(NamedDetails()), metadata.details)
    }

    /// The sentences of the transcript in `book`'s package, each as
    /// "file start-end text", its times in milliseconds; none when the
    /// package holds no transcript.
    private func sentences(of book: Book) -> [String] {
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else { return [] }
        return transcript.files.flatMap { file in
            file.sentences.map { "\(file.path) \($0.startMilliseconds)-\($0.endMilliseconds) \($0.text)" }
        }
    }

    // MARK: The Audiobook

    /// The sample becomes an audiobook with the book's title, author,
    /// language, and heading, whose transcript is the three paragraphs, each
    /// timed as the overlay times it. The reader shows them, no
    /// transcription is offered though the setting offers one, and there is
    /// nothing to tell.
    @MainActor
    func testANarratedEPUBImportsAsAnAudiobookOfItsText() throws {
        preservePreferences([TranscriptionPreferences.offerAfterImport.key])
        TranscriptionPreferences.offerAfterImport.write(true, to: TextMouthRuntime.current.preferences)
        let epub = try copyOfFormatSample(Self.sample)

        let imported = try importBook(epub)

        let book = imported.book
        XCTAssertEqual(book.format, .audio)
        XCTAssertEqual(book.title, "Three Tones, Read Along")
        XCTAssertEqual(book.author, "Sample Maker")
        XCTAssertEqual(book.epubLanguage, "en")
        XCTAssertEqual(book.sourceFilePath, epub.path)
        XCTAssertEqual(book.md5Hash, try FileImportService.md5Hash(of: epub), "a second import must find the first")
        XCTAssertNil(imported.notice)
        XCTAssertEqual(namesOfFiles(in: book.bookFileURL), ["manifest.json", "tones.m4a"])
        XCTAssertEqual(headingLines(of: try openedContent(of: book)), ["1: Chapter One"])
        XCTAssertEqual(sentences(of: book), [
            "tones.m4a 0-1000 This paragraph belongs to the first tone, 440 hertz.",
            "tones.m4a 1000-2000 This one belongs to the second tone, 660 hertz.",
            "tones.m4a 2000-3000 And this one to the third tone, 880 hertz.",
        ])
        // The chapter heading alone was not timed to a tone.
        var source = TranscriptSource.narration
        source.passages = 1
        XCTAssertEqual(TranscriptStore.provenance(in: book.tmbDirectory)?.source, source)
        XCTAssertFalse(TranscriptionOffers.offersTranscription(of: book))

        let saved = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let text = try XCTUnwrap(TranscriptTextLoader.load(for: book, audioIndex: saved).text?.chapterText(0))
        XCTAssertEqual(text.components(separatedBy: "Chapter One").count - 1, 1, text)
        XCTAssertTrue(text.contains("This one belongs to the second tone, 660 hertz."), text)
    }

    /// A book read from several sound files, two of one name, plays each
    /// under its own heading, and each file's words are timed in it. The
    /// audiobook has the narrator its EPUB names (FR114).
    func testEachSoundFileKeepsItsOwnWords() throws {
        var fixture = narratedBook(
            Document("one", "<p id=\"a\">The first voice.</p>", pars: [Par("one.xhtml#a", 0, 1, audio: "a/voice.wav")]),
            Document("two", "<p id=\"a\">The second voice.</p>", pars: [Par("two.xhtml#a", 2, 3.5, audio: "b/voice.wav")])
        )
        fixture.contents = "<li><a href=\"one.xhtml\">One</a></li><li><a href=\"two.xhtml\">Two</a></li>"
        fixture.audio = ["a/voice.wav": Self.silence, "b/voice.wav": Self.silence]

        let book = try importBook(fixture.write(in: self)).book

        XCTAssertEqual(headingLines(of: try openedContent(of: book)), ["1: One", "1: Two"])
        XCTAssertEqual(sentences(of: book), ["voice.wav 0-1000 The first voice.", "voice-2.wav 2000-3500 The second voice."])
        XCTAssertEqual(book.details, BookDetails(NamedDetails(narrators: ["Ute Halvorsen"])))
    }

    /// A book whose overlays play the end of a sound file before its
    /// beginning, as the standard allows, is an audiobook all the same, each
    /// heading with its own words (FU83).
    func testANarrationMayPlayItsAudioOutOfOrder() throws {
        var fixture = narratedBook(
            Document("one", "<p id=\"a\">Recorded last.</p>", pars: [Par("one.xhtml#a", 2, 4)]),
            Document("two", "<p id=\"a\">Recorded first.</p>", pars: [Par("two.xhtml#a", 0, 2)])
        )
        fixture.contents = "<li><a href=\"one.xhtml\">One</a></li><li><a href=\"two.xhtml\">Two</a></li>"

        let imported = try importBook(fixture.write(in: self))

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertNil(imported.notice)
        XCTAssertEqual(headingLines(of: try openedContent(of: imported.book)), ["1: One", "1: Two"])
        let saved = try XCTUnwrap(BookInfo.load(from: imported.book.tmbDirectory).contentIndex)
        XCTAssertEqual(saved.restoredAudioSegments()?.map(\.startTime), [2, 0])
        let read = try XCTUnwrap(TranscriptTextLoader.load(for: imported.book, audioIndex: saved).text)
        XCTAssertTrue(try XCTUnwrap(read.chapterText(0)).contains("Recorded last."))
        XCTAssertTrue(try XCTUnwrap(read.chapterText(1)).contains("Recorded first."))
    }

    /// Ogg audio is converted as in every other import, so that no player
    /// is handed it, and the transcript names the converted file.
    func testOggNarrationIsConvertedWithTheTranscriptNamingTheResult() throws {
        let voice = "audio/voice.ogg"
        var fixture = narratedBook(Document("one", "<p id=\"a\">The first second.</p><p id=\"b\">The next.</p>", pars: [
            Par("one.xhtml#a", 0, 1, audio: voice), Par("one.xhtml#b", 1, 1.5, audio: voice),
        ]))
        fixture.audio = [voice: try Data(contentsOf: requireFile("audio/ogg-vorbis-tone.ogg"))]

        let imported = try importBook(fixture.write(in: self))

        XCTAssertNil(imported.notice)
        XCTAssertEqual(namesOfFiles(in: imported.book.bookFileURL), ["manifest.json", "voice.m4a"])
        XCTAssertEqual(
            sentences(of: imported.book), ["voice.m4a 0-1000 The first second.", "voice.m4a 1000-1500 The next."]
        )
    }

    /// A phrase that ends past its file's end is heard to that end, as the
    /// standard asks, and the next file's phrases are left as they are.
    func testAPhraseMayEndPastItsFilesEnd() throws {
        var fixture = narratedBook(Document("one", "<p id=\"a\">To the end.</p><p id=\"b\">Then on.</p>", pars: [
            Par("one.xhtml#a", 1, 30, audio: "a.wav"), Par("one.xhtml#b", 0, 2, audio: "b.wav"),
        ]))
        fixture.audio = ["a.wav": Self.silence, "b.wav": Self.silence]

        let imported = try importBook(fixture.write(in: self))

        XCTAssertNil(imported.notice)
        XCTAssertEqual(sentences(of: imported.book), ["a.wav 1000-4000 To the end.", "b.wav 0-2000 Then on."])
        let index = try XCTUnwrap(BookInfo.load(from: imported.book.tmbDirectory).contentIndex)
        XCTAssertEqual(index.restoredAudioSegments()?.flatMap(\.clips).map(\.endTime), [4, 2])
    }

    /// What the narration leaves out is kept in the transcript, apart from
    /// its sentences, each passage with its place, held to its file's end as
    /// a phrase is. A book that is read whole has no trace of it (FR113).
    func testPassagesWithoutARecordingAreKeptInTheTranscript() throws {
        let read = Document("one", "<p id=\"a\">Read.</p><p id=\"b\">To the end.</p>", pars: [
            Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 30),
        ])
        var some = read
        some.body = "<p id=\"a\">Read.</p><p>Not read.</p><p id=\"b\">To the end.</p>"

        let whole = try importBook(narratedBook(read, title: "Whole").write(in: self)).book
        let book = try importBook(narratedBook(some, Document("two", "<p>After it all.</p>")).write(in: self)).book

        let written = try String(contentsOf: whole.tmbDirectory.appendingPathComponent("transcript.json"), encoding: .utf8)
        XCTAssertFalse(written.contains("passages"))
        XCTAssertEqual(TranscriptStore.provenance(in: whole.tmbDirectory)?.source, .narration)
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else { return XCTFail("no transcript") }
        XCTAssertEqual(sentences(of: book), sentences(of: whole))
        XCTAssertEqual(transcript.passages, [
            TranscriptFixtures.passage("Not read.", at: 1000), TranscriptFixtures.passage("After it all.", at: 4000),
        ])
        XCTAssertEqual(transcript.source?.passages, 2)
    }

    /// The paragraph alone keeps its MathML for the voice. A recorded phrase
    /// still has the exact same printed signs without speech metadata.
    func testOnlyAnUnrecordedEquationNeedsTheSpeechMark() throws {
        let fraction = Equation.token("a", "mi").over(.token("b", "mi"), hasBar: true)
        let body = "<p id=\"a\">See \(fraction.mathML).</p><p>Also \(fraction.mathML).</p><p id=\"b\">Done.</p>"
        let one = Document("one", body, pars: [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 3)])
        let book = try importBook(narratedBook(one).write(in: self)).book
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else { return XCTFail("no transcript") }
        let passage = try XCTUnwrap(transcript.passages?.first)
        XCTAssertEqual(passage.text, "Also a/b.")
        XCTAssertEqual(passage.equations?.first?.end, "Also a/b".utf16.count)
        XCTAssertEqual(passage.equations?.first?.payload, fraction.payload)
        XCTAssertEqual(transcript.files.first?.sentences.first?.text, "See a/b.")
    }

    /// A sound file that could be decoded only in part is told of, though a
    /// phrase ends past that file's end too.
    func testADamagedSoundFileIsToldOfThoughAPhraseEndsPastIt() throws {
        let voice = "audio/voice.wma"
        var fixture = narratedBook(Document("one", "<p id=\"a\">To the end.</p>", pars: [Par("one.xhtml#a", 0, 30, audio: voice)]))
        fixture.audio = [voice: try Data(contentsOf: formatSampleURL("wma/tones-wma1.wma"))]
        let epub = try fixture.write(in: self)

        let tool = ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 3))
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) { try importBook(epub) }

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(imported.notice, "Part of “voice.wma” could not be decoded and is kept as silence.")
    }

    /// A picture book whose narration reads no words is an audiobook without
    /// a transcript.
    func testANarrationOfPicturesHasNoTranscript() throws {
        let fixture = narratedBook(Document("one", "<img id=\"a\" src=\"a.png\"/>", pars: [Par("one.xhtml#a", 0, 1)]))

        let imported = try importBook(fixture.write(in: self))

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertNil(imported.notice)
        XCTAssertFalse(TranscriptStore.hasTranscript(of: imported.book))
    }

    // MARK: The Text

    /// An EPUB without overlays, or with some that name no recording, imports
    /// as its text, as it always has: with no notice, no line about a
    /// narration, and its original deletable.
    func testAnEPUBWithoutANarrationImportsAsItsText() throws {
        for pars in [nil, "<par><text src=\"one.xhtml#a\"/></par>"] {
            let title = "Unread \(UUID().uuidString.prefix(8))"
            var fixture = narratedBook(
                Document("one", "<p id=\"a\">Only to read.</p>", pars: pars.map { _ in [] }), title: title
            )
            fixture.files["OEBPS/one.smil"] = pars.map { Data(NarratedEPUBFixture.smil($0).utf8) }

            let imported = try importBook(fixture.write(in: self))

            XCTAssertEqual(imported.book.format, .epub)
            XCTAssertTrue(allText(of: try openedContent(of: imported.book)).contains("Only to read."))
            XCTAssertNil(imported.notice)
            XCTAssertTrue(imported.mayDeleteOriginal)
            XCTAssertFalse(TranscriptStore.hasTranscript(of: imported.book))
            XCTAssertEqual(debugLogLines(containing: title).filter { $0.contains("EPUB_NARRATION") }, [])
        }
    }

    /// A narration of a sample of the book leaves it its text, and so does
    /// one whose sound file the book lacks; one that leaves out a good deal
    /// still makes an audiobook. The listener is told of each.
    func testTheListenerIsToldWhatANarrationLeavesOut() throws {
        let long = String(repeating: "word ", count: 1_300)
        /// The import of a book whose narration reads `words`, and not the
        /// 5,200 letters of `long` after them.
        func imported(reading words: String) throws -> ImportedBook {
            try importBook(narratedBook(
                Document("one", "<p id=\"a\">\(words)</p>", pars: [Par("one.xhtml#a", 0, 4)]), Document("two", "<p>\(long)</p>")
            ).write(in: self))
        }

        let sample = try imported(reading: "A sample.")
        XCTAssertEqual(sample.book.format, .epub)
        XCTAssertEqual(
            sample.notice,
            "“The Narrated Book” was imported as text, because its recorded narration reads less than half of it."
        )

        var silent = narratedBook(Document("one", "<p id=\"a\">Words.</p>", pars: [Par("one.xhtml#a", 0, 1)]))
        silent.audio = [:]
        let unheard = try importBook(silent.write(in: self))
        XCTAssertEqual(unheard.book.format, .epub)
        XCTAssertEqual(
            unheard.notice, "“The Narrated Book” was imported as text, because its recorded narration couldn't be used."
        )

        let most = try imported(reading: long + long)
        XCTAssertEqual(most.book.format, .audio)
        XCTAssertEqual(
            most.notice,
            "“The Narrated Book” was imported as an audiobook of its recorded narration, which leaves out some of the text."
        )
    }

    /// A narration that can't be used leaves the book its text: one whose
    /// overlay names a file outside the book, one whose sound file holds no
    /// sound, one that starts past its file's end, and one whose file ends
    /// before its last phrase begins. The reason is told and logged, and
    /// nothing of the audiobook stays in the library.
    func testANarrationThatFailsLeavesTheBookItsText() throws {
        let failures: [(name: String, pars: [Par], sound: Data, reason: String)] = [
            (
                "outside", [Par("one.xhtml#a", 0, 1, audio: "../../voice.wav")], Self.silence,
                "The file “OEBPS/one.smil” in this EPUB book refers to “../../voice.wav”, outside the book."
            ),
            ("no sound", [Par("one.xhtml#a", 0, 1)], Data("not a sound".utf8), "voice.wav"),
            ("past the end", [Par("one.xhtml#a", 30, 31)], Self.silence, "voice.wav"),
            (
                "ended before", [Par("one.xhtml#a", 0, 3), Par("one.xhtml#a", 3, 6), Par("one.xhtml#a", 6, 9)], Self.silence,
                "The heading “Chapter One” ends 9 seconds into “voice.wav”, which is only 4 seconds long."
            ),
        ]
        for (name, pars, sound, reason) in failures {
            let title = "Narrated \(UUID().uuidString.prefix(8))"
            var fixture = narratedBook(Document("one", "<p id=\"a\">Words to read.</p>", pars: pars), title: title)
            fixture.audio = [NarratedEPUBFixture.voice: sound]

            let imported = try importBook(fixture.write(in: self))

            XCTAssertEqual(imported.book.format, .epub, name)
            XCTAssertTrue(allText(of: try openedContent(of: imported.book)).contains("Words to read."), name)
            XCTAssertFalse(TranscriptStore.hasTranscript(of: imported.book), name)
            let notice = try XCTUnwrap(imported.notice, name)
            XCTAssertTrue(
                notice.hasPrefix("“\(title)” was imported as text, because its recorded narration couldn't be used. "), notice
            )
            XCTAssertTrue(notice.contains(reason), notice)
            XCTAssertEqual(debugLogLines(containing: "EPUB_NARRATION_UNUSED: \(title): ").count, 1, name)
        }
        XCTAssertEqual(namesOfFiles(in: folder).count, failures.count, "part of an audiobook stayed behind")
    }

    /// A reload keeps the audiobook when the new copy's narration can't be
    /// used whole, and says why: its sound file holds no sound, or could be
    /// decoded only in part. The text made in its place was thrown away, and
    /// the address blamed for giving another kind of file.
    func testAReloadTellsWhyANarrationCannotReplaceTheAudiobook() throws {
        let address = try XCTUnwrap(URL(string: "https://example.org/narrated.epub"))
        let web = WebImportOrigin(source: WebSource(address: address), isReload: true)
        let tool = ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 3))
        for (voice, sound, reason) in [
            (NarratedEPUBFixture.voice, Data("not a sound".utf8), "voice.wav"),
            ("audio/voice.wma", try Data(contentsOf: formatSampleURL("wma/tones-wma1.wma")), "Part of “voice.wma” could not be decoded"),
        ] {
            var fixture = narratedBook(Document("one", "<p id=\"a\">To the end.</p>", pars: [Par("one.xhtml#a", 0, 1, audio: voice)]))
            fixture.audio = [voice: sound]
            let epub = try fixture.write(in: self)

            XCTAssertThrowsError(try FFmpegAudioConverter.$tool.withValue(tool) {
                try FileImportService.importFileWithReport(from: epub, checksum: nil, toFolder: folderPath, web: web)
            }, voice) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
            }
        }
        XCTAssertEqual(namesOfFiles(in: folder), [], "a refused copy stayed behind")
    }

    /// A narration that fails once a damaged sound file of it is converted
    /// leaves the book its text, whose package holds the EPUB whole, that
    /// file included. So the EPUB may go as after any narration that fails,
    /// and nothing is told of a sound the text doesn't have (B165).
    func testAFailedNarrationsDamagedAudioDoesNotKeepTheOriginal() throws {
        let voice = "audio/voice.wma"
        var fixture = narratedBook(
            Document("one", "<p id=\"a\">Words to read.</p>", pars: [Par("one.xhtml#a", 30, 31, audio: voice)])
        )
        fixture.audio = [voice: try Data(contentsOf: formatSampleURL("wma/tones-wma1.wma"))]
        let epub = try fixture.write(in: self)

        let tool = ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 3))
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) { try importBook(epub) }

        XCTAssertEqual(imported.book.format, .epub)
        XCTAssertTrue(imported.mayDeleteOriginal)
        XCTAssertNil(imported.originalKeptNotice)
        let notice = try XCTUnwrap(imported.notice)
        // The reason names the converted file: the failure came after the conversion.
        XCTAssertTrue(notice.contains("voice.m4a"), notice)
        XCTAssertFalse(notice.contains("could not be decoded"), notice)
    }

    // MARK: Cancel

    /// Cancel pressed while the narration is copied, when the overlay says
    /// that the import stops after this book, leaves this book its audiobook.
    func testCancelBeforeTheConversionKeepsTheAudiobook() throws {
        let epub = try copyOfFormatSample(Self.sample)
        let cancellation = ImportCancellation()

        let imported = try ImportCancellation.$current.withValue(cancellation) {
            try importBook(epub) { step, _ in
                if step == .copying { cancellation.cancel() }
            }
        }

        XCTAssertTrue(cancellation.isCancelled)
        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(sentences(of: imported.book).count, 3)
    }

    /// Cancel pressed while the audio is converted, when the overlay says
    /// that it stops now, stops the import: no audiobook, and no text in its
    /// place.
    func testCancelDuringTheConversionStopsTheImport() throws {
        let voice = "audio/voice.ogg"
        var fixture = narratedBook(Document("one", "<p id=\"a\">Words.</p>", pars: [Par("one.xhtml#a", 0, 1, audio: voice)]))
        fixture.audio = [voice: try Data(contentsOf: requireFile("audio/ogg-vorbis-tone.ogg"))]
        let epub = try fixture.write(in: self)
        let stagedBefore = try stagedImportPackages()
        let cancellation = ImportCancellation()

        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
            try importBook(epub) { step, _ in
                if case .convertingImportedAudio = step { cancellation.cancel() }
            }
        }) { error in
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertEqual(namesOfFiles(in: folder), [])
        XCTAssertEqual(try stagedImportPackages().subtracting(stagedBefore), [])
    }

    // MARK: The Original

    /// An empty library that deletes a book's original once it is imported,
    /// as "After Importing a Book" can ask. What it deletes is a test's own
    /// copy, which never reaches the Trash.
    @MainActor
    private func makeLibraryDeletingOriginals() -> LibraryViewModel {
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.deleteAfterImport)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        return model
    }

    /// The EPUB is the only copy of its pictures and layout, so it is kept
    /// though the setting would delete it, and the alert says so.
    @MainActor
    func testTheNarratedEPUBIsKept() throws {
        let epub = try copyOfFormatSample(Self.sample)
        let model = makeLibraryDeletingOriginals()

        model.completeSingleImportedBook(try importBook(epub), originalURL: epub)

        XCTAssertTrue(FileManager.default.fileExists(atPath: epub.path))
        XCTAssertEqual(model.errorTitle, "Book Imported")
        XCTAssertEqual(
            model.errorMessage,
            "The original file was kept: TextMouth imported the recorded narration of “Three Tones, Read Along” with its "
                + "words, and the file is the only copy of its pictures and layout."
        )
    }

    /// A ZIP that holds such an EPUB is kept for the same reason.
    @MainActor
    func testAZIPThatHoldsANarratedEPUBIsKept() throws {
        let epub = try copyOfFormatSample(Self.sample)
        let zip = epub.deletingLastPathComponent().appendingPathComponent("Shelf.zip")
        try FileManager.default.zipItem(at: epub, to: zip)
        let model = makeLibraryDeletingOriginals()

        let batch = try FileImportService.importZip(from: zip, toFolder: folderPath)
        model.completeZIPImport(batch, originalURL: zip, folderPath: folderPath)

        XCTAssertEqual(model.library.books.map(\.format), [.audio])
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
    }

    /// An EPUB kept unpacked in a folder becomes the same audiobook, and its
    /// folder is kept without a word, as every folder is.
    func testAnUnpackedEPUBImportsTheSame() throws {
        let epub = try copyOfFormatSample(Self.sample)
        let unpacked = epub.deletingLastPathComponent().appendingPathComponent("Read Along.epub", isDirectory: true)
        try FileManager.default.unzipItem(at: epub, to: unpacked)

        let imported = try importBook(unpacked)

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(sentences(of: imported.book).count, 3)
        XCTAssertEqual(imported.book.sourceFilePath, unpacked.path)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertNil(imported.originalKeptNotice)
    }
}
