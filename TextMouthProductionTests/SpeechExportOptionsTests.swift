import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The spoken audio options of the Export dialog (FMT43): every word they
/// show or speak, the state behind them, and the view that draws them.
@MainActor
final class SpeechExportOptionsTests: XCTestCase {
    // MARK: - A Book and a Voice

    /// The book's first chapter.
    private let chapterOne = Heading(level: 1, text: "Chapter 1", chapterIndex: 0, characterOffset: 0)
    /// A section under the first chapter.
    private let notes = Heading(level: 2, text: "Notes", chapterIndex: 0, characterOffset: 120)
    /// The book's second chapter.
    private let chapterTwo = Heading(level: 1, text: "Chapter 2", chapterIndex: 1, characterOffset: 0)

    /// The book's three headings, in reading order.
    private var headings: [Heading] {
        [chapterOne, notes, chapterTwo]
    }

    /// A voice that is not a Personal Voice, which the book is read with.
    private let moira = SpeechExportVoiceInfo(
        identifier: "com.apple.voice.compact.en-IE.Moira",
        name: "Moira",
        isPersonalVoice: false
    )

    /// The options for a book with `headings` (the three above unless
    /// others are given), of which those in `skipped` are skipped, read by
    /// Moira at `wordsPerMinute` and `pitch`, offering the formats a speech
    /// export can write.
    private func makeState(
        _ headings: [Heading]? = nil,
        skipped: Set<String> = [],
        wordsPerMinute: Double = 225,
        pitch: Double = 1.2
    ) -> SpeechExportOptionsState {
        SpeechExportOptionsState(
            headings: headings ?? self.headings,
            skippedHeadingIDs: skipped,
            voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: wordsPerMinute, pitch: pitch)
        )
    }

    /// `count` level-1 headings, one in each of `count` chapters.
    private func manyHeadings(_ count: Int) -> [Heading] {
        (0..<count).map { Heading(level: 1, text: "Heading \($0 + 1)", chapterIndex: $0, characterOffset: 0) }
    }

    // MARK: - An MP3's Chapters

    /// An MP3 marks the first 255 chapters. The options
    /// count the headings the chosen range reads, its skipped ones left out,
    /// and while MP3 is chosen for more than 255, they say so under the
    /// Format pop-up; for 255 or fewer, or in M4B or M4A, they say nothing.
    func testAnMP3OfMoreHeadingsThanItHasChaptersForSaysSo() throws {
        let headings = manyHeadings(300)
        let state = makeState(headings)
        XCTAssertEqual(state.headingCount, 300)
        XCTAssertNil(state.chapterLimitNote, "the note showed for M4B")

        state.format = .mp3
        XCTAssertEqual(state.chapterLimitNote, "MP3 marks the first 255 chapters out of 300. M4B marks them all.")
        state.format = .m4a
        XCTAssertNil(state.chapterLimitNote, "the note showed for M4A")

        state.format = .mp3
        state.setThrough(try XCTUnwrap(headings.dropFirst(254).first).id)
        XCTAssertEqual(state.headingCount, 255)
        XCTAssertNil(state.chapterLimitNote, "the note showed for 255 headings")
        state.setThrough(try XCTUnwrap(headings.dropFirst(255).first).id)
        XCTAssertEqual(state.headingCount, 256)
        XCTAssertEqual(state.chapterLimitNote, "MP3 marks the first 255 chapters out of 256. M4B marks them all.")
        state.setFrom(try XCTUnwrap(headings.dropFirst().first).id)
        XCTAssertEqual(state.headingCount, 255, "the range's own headings were not counted")
        XCTAssertNil(state.chapterLimitNote)

        let skipping = makeState(headings, skipped: Set(headings.prefix(45).map(\.id)))
        skipping.format = .mp3
        XCTAssertEqual(skipping.headingCount, 255, "skipped headings were counted")
        XCTAssertNil(skipping.chapterLimitNote)
    }

    /// Introductory text takes the first marker without adding a heading.
    /// Starting at the first heading leaves exactly enough markers.
    func testTheFormatLimitCountsAnOpeningChapterWithoutAHeading() throws {
        for format in [SpeechExportFormat.mp3, .flac] {
            let limit = try XCTUnwrap(format.mostChapters)
            let headings = manyHeadings(limit)
            let state = SpeechExportOptionsState(
                headings: headings, skippedHeadingIDs: [], voice: moira,
                settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
                measure: SpeechExportText.Measure(wordCounts: Array(repeating: 1, count: limit + 1))
            )
            state.format = format
            XCTAssertEqual(state.headingCount, limit)
            let total = format == .mp3 ? "256" : "1,000"
            XCTAssertEqual(state.chapterLimitNote, "\(format.title) marks the first \(limit) chapters out of \(total). M4B marks them all.")
            XCTAssertNotEqual(state.chapterLimitNote, state.formatHint)
            state.setFrom(try XCTUnwrap(headings.first).id)
            XCTAssertNil(state.chapterLimitNote)
        }
    }

    /// A range through a heading counts that heading's subheadings too, as
    /// the export reads them.
    func testTheCountTakesTheToHeadingsSubheadings() {
        let state = makeState()
        state.setFrom(chapterOne.id)
        state.setThrough(chapterOne.id)
        XCTAssertEqual(state.headingCount, 2, "Chapter 1 and its Notes")
        state.setThrough(chapterTwo.id)
        XCTAssertEqual(state.headingCount, 3)
    }

    // MARK: - The Words

    /// Every label, hint, value, item, and line of the options, and the
    /// words a file's name is made of, exactly.
    func testEveryWordOfTheOptions() {
        XCTAssertEqual(SpeechExportWording.estimate(seconds: 3_612, bytes: 50_000_000), "About 1 hour of audio, 50 MB.")
        XCTAssertEqual(SpeechExportWording.selectedText, "Selected text")
        XCTAssertEqual(SpeechExportWording.selectedTextHint, "Exports only the text selected in the reader.")
        XCTAssertEqual(SpeechExportWording.formatLabel, "Format")
        XCTAssertEqual(
            SpeechExportWording.formatHint,
            "Chooses the file format. M4B is an audiobook. M4A and MP3 play in more apps. MP3 marks up to 255 chapters."
        )
        XCTAssertEqual(
            SpeechExportWording.chapterLimit(format: .mp3, chapters: 1_000),
            "MP3 marks the first 255 chapters out of 1,000. M4B marks them all."
        )
        XCTAssertEqual(
            SpeechExportWording.chapterLimit(format: .flac, chapters: 1_000),
            "FLAC marks the first 999 chapters out of 1,000. M4B marks them all."
        )
        XCTAssertEqual(SpeechExportWording.fromLabel, "From")
        XCTAssertEqual(SpeechExportWording.fromHint, "Where the audio begins: the book's beginning, or a "
                                                         + "heading.")
        XCTAssertEqual(SpeechExportWording.beginningOfBook, "Beginning of the book")
        XCTAssertEqual(SpeechExportWording.throughLabel, "To")
        XCTAssertEqual(
            SpeechExportWording.throughHint,
            "The heading whose section ends the audio, with its subheadings, or the end of the book."
        )
        XCTAssertEqual(SpeechExportWording.endOfBook, "End of the book")
        XCTAssertEqual(SpeechExportWording.noHeadings, "This book has no headings, so all of it is exported.")

        XCTAssertEqual(SpeechExportWording.speedLabel, "Speed")
        XCTAssertEqual(SpeechExportWording.speedValue(200), "200 words per minute")
        // A speed between whole words is spoken rounded, a half up.
        XCTAssertEqual(SpeechExportWording.speedValue(212.5), "213 words per minute")
        XCTAssertEqual(SpeechExportWording.speedHint, "How fast the voice speaks in the file.")
        XCTAssertEqual(SpeechExportWording.pitchLabel, "Pitch")
        XCTAssertEqual(SpeechExportWording.pitchValue(1), "Normal (1.0x)")
        XCTAssertEqual(SpeechExportWording.pitchValue(1.5), "1.5x")
        XCTAssertEqual(SpeechExportWording.pitchHint, "How high the voice sounds in the file.")

        XCTAssertEqual(
            SpeechExportWording.licence,
            "Speech from the Mac's voices is for personal, non-commercial use, under Apple's licence."
        )

        XCTAssertEqual(SpeechExportWording.wholeBookName, "Audio")
        XCTAssertEqual(SpeechExportWording.beginningName, "Beginning")
        XCTAssertEqual(SpeechExportWording.endName, "End")
        XCTAssertEqual(SpeechExportWording.fileName(stem: "Middlemarch", part: "Audio"), "Middlemarch - Audio")
        XCTAssertEqual(SpeechExportWording.rangeName(from: "Beginning", through: "Chapter 2"), "Beginning to Chapter 2")
    }

    /// A heading is listed in the words the headings panel speaks it with,
    /// on one line: a skipped one after "Skipped, ", and one written on two
    /// lines with each run of white space made one space.
    func testAHeadingIsListedInTheHeadingsPanelsWords() {
        let notes = Heading(level: 2, text: "Notes", chapterIndex: 0, characterOffset: 120)
        XCTAssertEqual(SpeechExportWording.headingItem(notes, isSkipped: true), "Skipped, Notes - level 2")
        XCTAssertEqual(SpeechExportWording.headingItem(notes, isSkipped: false), "Notes - level 2")

        let twoLines = Heading(level: 1, text: "  Chapter 3\n\tThe Long  Way Round \n", chapterIndex: 2)
        XCTAssertEqual(SpeechExportWording.headingItem(twoLines, isSkipped: false), "Chapter 3 The Long Way Round - level 1")
        XCTAssertEqual(
            SpeechExportWording.headingItem(twoLines, isSkipped: true),
            HeadingNavigatorView.accessibilityDescription(text: "Chapter 3 The Long Way Round", level: 1, isSkipped: true)
        )
        XCTAssertEqual(SpeechExportWording.oneLine(" \n\t "), "")
    }

    /// The voice line names the voice; with no voice installed, or a
    /// Personal Voice, which macOS never records to a file, it says the
    /// export's own refusal instead.
    func testTheVoiceLineNamesTheVoiceOrSaysWhyItCannotSpeak() {
        XCTAssertEqual(SpeechExportWording.voiceLine(moira), "Voice: Moira")

        XCTAssertEqual(SpeechExportWording.voiceLine(nil), SpeechExportError.noVoice.errorDescription)
        XCTAssertEqual(
            SpeechExportWording.voiceLine(nil),
            "No voice is installed. Add one in System Settings, Accessibility, Spoken Content, then export "
                + "again."
        )

        let personal = SpeechExportVoiceInfo(
            identifier: "com.apple.speech.personalvoice.test",
            name: "Evening Voice",
            isPersonalVoice: true
        )
        XCTAssertEqual(
            SpeechExportWording.voiceLine(personal),
            SpeechExportError.personalVoice(name: "Evening Voice").errorDescription
        )
        XCTAssertEqual(
            SpeechExportWording.voiceLine(personal),
            "\u{201C}Evening Voice\u{201D} is a Personal Voice, which macOS can't record to a file. Choose "
                + "another voice with the Book Settings button in the reader, then export again."
        )
    }

    // MARK: - The State

    /// Recompute both values for the selected part. The first two
    /// headings are parent and child, and count as one range.
    func testTheDurationAndFileSizeFollowTheRangeSpeedAndFormat() {
        let state = SpeechExportOptionsState(
            headings: headings, skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [200, 100, 100, 200])
        )
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 181.5, bytes: 182 * 8_000))
        state.setFrom(chapterOne.id)
        state.setThrough(chapterOne.id)
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 60.5, bytes: 61 * 8_000))
        state.wordsPerMinute = 400
        state.format = .wav
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 30.5, bytes: 31 * 44_100))
        state.format = .appleLossless
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 30.5, bytes: 31 * 30_870))
    }

    /// The opening and one heading are already recorded at 48 kHz.
    /// A silent heading consumes no chapter. The two remaining headings
    /// add one gap, and changing pitch starts the estimate over.
    func testTheEstimateUsesOnlyMatchingRecordingsAndCountsEachGapOnce() {
        let state = SpeechExportOptionsState(
            headings: manyHeadings(5), skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [100, 0, 300, 100, 0, 100])
        )
        state.format = .wav
        let note = SpeechExportNote(
            bookID: UUID(), bookTitle: "Departures", range: .wholeBook, wordsPerMinute: 200, pitch: 1, format: .mp3, chapterCount: 4
        )
        let kept = SpeechExportKept(
            key: "kept", note: note, recording: .init(chapters: 2, frames: 65 * 48_000, sampleRate: 48_000), byteCount: 6_240_000
        )
        state.keptChapters = .init(kept: kept, areAnotherBooks: false, range: .wholeBook, fit: true)
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 125.5, bytes: 126 * 96_000))
        state.pitch = 1.1
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 181.5, bytes: 182 * 44_100))
        state.pitch = 1
        state.keptChapters = .init(kept: kept, areAnotherBooks: false, range: .wholeBook, fit: false)
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 181.5, bytes: 182 * 44_100))
    }

    /// A fully recorded passage needs just its measured time. A new
    /// selection of the same length must still wait for a matching key.
    func testARecordedSelectionUsesNoFurtherSpeechTime() {
        let state = SpeechExportOptionsState(
            headings: [], skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [1_000], selectedWords: 200)
        )
        state.usesSelection = true
        state.format = .caf
        let note = SpeechExportNote(
            bookID: UUID(), bookTitle: "Departures", range: .selectedText, wordsPerMinute: 200, pitch: 1, format: .mp3, chapterCount: 1
        )
        let kept = SpeechExportKept(
            key: "kept", note: note, recording: .init(chapters: 1, frames: 960_000, sampleRate: 24_000, channels: 2), byteCount: 3_840_000
        )
        state.keptChapters = .init(kept: kept, areAnotherBooks: false, range: .selectedText, fit: true)
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 40, bytes: 3_840_000))
        state.wordsPerMinute = 400
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 30, bytes: 30 * 44_100))
        state.wordsPerMinute = 200
        state.keptChapters = .init(kept: kept, areAnotherBooks: false, range: .selectedText, fit: nil)
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 60, bytes: 60 * 44_100))
    }

    /// A long book gets the existing format refusal before Export is
    /// pressed. Choosing CAF restores the estimate.
    func testAnOversizedWAVIsExplainedInTheOptions() {
        let state = SpeechExportOptionsState(
            headings: [], skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 180, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [300_000])
        )
        state.format = .wav
        XCTAssertEqual(state.estimate, AudioExportError.tooLarge(format: .wav, needed: 4_410_000_000).localizedDescription)
        state.format = .caf
        XCTAssertEqual(state.estimate, SpeechExportWording.estimate(seconds: 100_000, bytes: 4_410_000_000))
    }

    /// The options start at M4B, the whole book, and the book's own speed
    /// and pitch, offering the formats a speech export can write unless
    /// others are given, the first of them chosen.
    func testTheOptionsStartAtM4BTheWholeBookAndTheBooksSpeedAndPitch() {
        let state = makeState()
        XCTAssertEqual(state.formats, SpeechExportFormat.availableForSpeech)
        XCTAssertEqual(state.format, .m4b)
        XCTAssertNil(state.fromHeadingID)
        XCTAssertNil(state.throughHeadingID)
        XCTAssertEqual(state.fromTag, "")
        XCTAssertEqual(state.throughTag, "")
        XCTAssertEqual(state.wordsPerMinute, 225)
        XCTAssertEqual(state.pitch, 1.2)
        XCTAssertEqual(
            state.choices,
            SpeechExportOptionsState.Choices(format: .m4b, range: .wholeBook, wordsPerMinute: 225, pitch: 1.2)
        )
        XCTAssertEqual(state.headings, headings)
        XCTAssertEqual(state.voice, moira)

        let offered = SpeechExportOptionsState(
            headings: headings,
            skippedHeadingIDs: [],
            voice: nil,
            settings: SpeechExportVoiceSettings(voiceIdentifier: nil, wordsPerMinute: 225, pitch: 1.2),
            formats: [.mp3, .m4a]
        )
        XCTAssertEqual(offered.formats, [.mp3, .m4a])
        XCTAssertEqual(offered.format, .mp3)
        XCTAssertNil(offered.voice)
    }

    /// A speed or pitch outside the ones Settings offers is held to the
    /// nearer end, whether it is the book's own or set later; one that is no
    /// number becomes Settings' default; one inside is kept as it is.
    func testTheSpeedAndPitchAreHeldToTheOnesSettingsOffers() {
        let state = makeState(wordsPerMinute: 900, pitch: 0.1)
        XCTAssertEqual(state.wordsPerMinute, 650)
        XCTAssertEqual(state.pitch, 0.5)

        state.wordsPerMinute = 20
        state.pitch = 3
        XCTAssertEqual(state.wordsPerMinute, 50)
        XCTAssertEqual(state.pitch, 2)

        state.wordsPerMinute = 375
        state.pitch = 0.8
        XCTAssertEqual(state.wordsPerMinute, 375)
        XCTAssertEqual(state.pitch, 0.8)

        state.wordsPerMinute = .nan
        state.pitch = .infinity
        XCTAssertEqual(state.wordsPerMinute, SettingsPolicy.wordsPerMinute.defaultValue)
        XCTAssertEqual(state.pitch, SettingsPolicy.pitchMultiplier.defaultValue)
    }

    /// A From past the To moves the To to it, and a To before the From
    /// moves the From to it, so the range is then that one heading; a From
    /// before the To, or a To after the From, moves nothing else.
    func testTheRangeStaysInReadingOrder() {
        let state = makeState()
        state.setThrough(notes.id)
        state.setFrom(chapterOne.id)
        XCTAssertEqual(state.choices.range, SpeechExportRange(fromHeadingID: chapterOne.id, throughHeadingID: notes.id))

        // From the second chapter, past the To.
        state.setFrom(chapterTwo.id)
        XCTAssertEqual(state.fromHeadingID, chapterTwo.id)
        XCTAssertEqual(state.throughHeadingID, chapterTwo.id)

        // To the first chapter, before the From.
        state.setThrough(chapterOne.id)
        XCTAssertEqual(state.fromHeadingID, chapterOne.id)
        XCTAssertEqual(state.throughHeadingID, chapterOne.id)

        // To the second chapter, after the From.
        state.setThrough(chapterTwo.id)
        XCTAssertEqual(state.fromHeadingID, chapterOne.id)
        XCTAssertEqual(state.throughHeadingID, chapterTwo.id)
        XCTAssertEqual(state.fromTag, chapterOne.id)
        XCTAssertEqual(state.throughTag, chapterTwo.id)
    }

    /// The empty tag is the book's beginning in From and its end in To, and
    /// moves neither other end; a tag naming none of the book's headings
    /// changes nothing.
    func testTheEmptyTagIsTheBeginningOrTheEndAndAnUnknownOneChangesNothing() {
        let state = makeState()
        state.setFrom(notes.id)
        state.setThrough(notes.id)

        state.setFrom("no such heading")
        state.setThrough("no such heading")
        XCTAssertEqual(state.fromHeadingID, notes.id)
        XCTAssertEqual(state.throughHeadingID, notes.id)

        state.setFrom("")
        XCTAssertNil(state.fromHeadingID)
        XCTAssertEqual(state.throughHeadingID, notes.id)
        state.setThrough("")
        XCTAssertNil(state.throughHeadingID)
        XCTAssertEqual(state.choices.range, .wholeBook)
        XCTAssertEqual(state.fromTag, "")
        XCTAssertEqual(state.throughTag, "")
    }

    /// The choices carry the format, the range, the speed, and the pitch
    /// chosen.
    func testTheChoicesCarryEverythingChosen() {
        let state = makeState()
        state.format = .m4a
        state.setFrom(notes.id)
        state.setThrough(chapterTwo.id)
        state.wordsPerMinute = 300
        state.pitch = 0.9
        XCTAssertEqual(
            state.choices,
            SpeechExportOptionsState.Choices(
                format: .m4a,
                range: SpeechExportRange(fromHeadingID: notes.id, throughHeadingID: chapterTwo.id),
                wordsPerMinute: 300,
                pitch: 0.9
            )
        )
    }

    /// From lists the book's beginning and then each heading, and To each
    /// heading and then the book's end: a heading in the headings panel's
    /// words, tagged with its ID, and the beginning and end tagged "". Two
    /// headings that share an ID are listed once.
    func testThePopUpsListTheBeginningEachHeadingAndTheEnd() {
        let state = makeState(skipped: [notes.id])
        XCTAssertTrue(state.hasHeadings)
        XCTAssertEqual(state.skippedHeadingIDs, [notes.id])
        let headingTitles = ["Chapter 1 - level 1", "Skipped, Notes - level 2", "Chapter 2 - level 1"]
        XCTAssertEqual(state.fromItems.map(\.title), ["Beginning of the book"] + headingTitles)
        XCTAssertEqual(state.fromItems.map(\.tag), ["", chapterOne.id, notes.id, chapterTwo.id])
        XCTAssertEqual(state.throughItems.map(\.title), headingTitles + ["End of the book"])
        XCTAssertEqual(state.throughItems.map(\.tag), [chapterOne.id, notes.id, chapterTwo.id, ""])
        XCTAssertEqual(state.fromItems.map(\.id), state.fromItems.map(\.tag))

        let repeated = makeState([chapterOne, chapterOne, chapterTwo])
        XCTAssertEqual(repeated.fromItems.map(\.tag), ["", chapterOne.id, chapterTwo.id])
        XCTAssertEqual(repeated.throughItems.map(\.tag), [chapterOne.id, chapterTwo.id, ""])
    }

    /// A book without headings lists only its beginning and its end, and is
    /// exported whole whatever is asked.
    func testABookWithoutHeadingsIsExportedWhole() {
        let state = makeState([])
        XCTAssertFalse(state.hasHeadings)
        XCTAssertEqual(state.fromItems, [SpeechExportOptionsState.Item(tag: "", title: "Beginning of the book")])
        XCTAssertEqual(state.throughItems, [SpeechExportOptionsState.Item(tag: "", title: "End of the book")])
        state.setFrom(chapterOne.id)
        state.setThrough(chapterOne.id)
        XCTAssertEqual(state.choices.range, .wholeBook)
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Audio")
    }

    // MARK: - Chapters Already Spoken

    /// The first sentence of the line about the chapters `keep` makes.
    private static let spokenCount = "Chapters already spoken: 5 of 12, 310 MB."

    /// Has `state` tell of chapters kept, `spoken` of 12, by an export of `range` at 225 words per minute and a pitch of 1.2,
    /// compared with an export of `compared`, or else of the range `state` has.
    private func keep(
        spoken: Int = 5,
        of range: SpeechExportRange = .wholeBook,
        comparedWith compared: SpeechExportRange? = nil,
        fit: Bool?,
        areAnotherBooks: Bool = false,
        in state: SpeechExportOptionsState
    ) {
        let note = SpeechExportNote(
            bookID: UUID(), bookTitle: "The Quayside Almanac", range: range, wordsPerMinute: 225, pitch: 1.2, format: .m4a, chapterCount: 12
        )
        state.keptChapters = SpeechExportOptionsState.KeptChapters(
            kept: SpeechExportKept(key: "kept", note: note, recording: .init(chapters: spoken), byteCount: 310_000_000),
            areAnotherBooks: areAnotherBooks,
            range: compared ?? state.choices.range, fit: fit
        )
    }

    /// While chapters are kept, one line says how many are spoken, their size, and that the export goes on from the next, or
    /// has only the file to make. With another speed or pitch it says that the export starts over, and once the slider is
    /// back, however it counted its steps, that it goes on; the format changes nothing (FR29).
    func testTheLineSaysWhatTheExportDoesWithTheChaptersSpoken() {
        let state = makeState()
        XCTAssertNil(state.keptWords, "a line stood there with no chapters kept")
        let goesOn = Self.spokenCount + " With these options, the export goes on from chapter 6."
        let startsOver = Self.spokenCount + " With these options, the export deletes them and starts over."

        keep(fit: true, in: state)
        XCTAssertEqual(state.keptWords, goesOn)
        state.format = .mp3
        XCTAssertEqual(state.keptWords, goesOn, "the format changed what is kept")
        state.wordsPerMinute = 250
        XCTAssertEqual(state.keptWords, startsOver)
        state.wordsPerMinute = 225
        XCTAssertEqual(state.keptWords, goesOn)
        state.pitch = 1.3
        XCTAssertEqual(state.keptWords, startsOver)
        // 1.2 as the iPhone's slider counts back to it.
        state.pitch = 0.5 + 7 * 0.1
        XCTAssertEqual(state.pitch, 1.2)
        XCTAssertEqual(state.keptWords, goesOn)

        keep(spoken: 12, fit: true, in: state)
        XCTAssertEqual(state.keptWords, "Chapters already spoken: 12 of 12, 310 MB. With these options, only the audio file is left to make.")
    }

    /// The line promises nothing it doesn't know: until the range just chosen is compared, and where the export would refuse
    /// before it touched the chapters, it only counts them. Where the chapters don't fit, it says that the options are
    /// others, or, with the range they were spoken for or without its headings in the book, that the book has changed (FR29).
    func testTheLinePromisesNothingItDoesNotKnow() {
        let state = makeState()
        let startsOver = Self.spokenCount + " With these options, the export deletes them and starts over."
        let changed = Self.spokenCount + " The book's text or the way it is spoken has changed, so the export deletes them and starts over."
        keep(fit: nil, in: state)
        XCTAssertEqual(state.keptWords, Self.spokenCount)

        keep(fit: false, in: state)
        XCTAssertEqual(state.keptWords, changed)
        state.setFrom(notes.id)
        XCTAssertEqual(state.keptWords, Self.spokenCount, "the line spoke of a range not compared")
        keep(fit: false, in: state)
        XCTAssertEqual(state.keptWords, startsOver)
        keep(of: SpeechExportRange(fromHeadingID: "gone", throughHeadingID: nil), fit: false, in: state)
        XCTAssertEqual(state.keptWords, changed)
        // Another range can hold the very same words, as from the first heading of a book that begins with it.
        keep(fit: true, in: state)
        XCTAssertEqual(state.keptWords, Self.spokenCount + " With these options, the export goes on from chapter 6.")
    }

    /// Of another book's chapters the line says that this book's export deletes them, whatever the range; and nothing where
    /// the export would refuse before it did. Only the book's own can be discarded here (FR29).
    func testTheLineSaysThatTheExportDeletesAnotherBooksChapters() {
        let state = makeState()
        XCTAssertFalse(state.canDiscardChapters)
        keep(fit: nil, in: state)
        XCTAssertTrue(state.canDiscardChapters)
        let deletes = "Exporting this book deletes the chapters already spoken of “The Quayside Almanac”: 5 of 12, 310 MB."
        keep(fit: false, areAnotherBooks: true, in: state)
        XCTAssertEqual(state.keptWords, deletes)
        XCTAssertFalse(state.canDiscardChapters)
        state.setFrom(notes.id)
        XCTAssertEqual(state.keptWords, deletes)
        keep(fit: nil, areAnotherBooks: true, in: state)
        XCTAssertNil(state.keptWords)
    }

    /// The options start as the kept export's: its format, range, speed, and pitch, held as ever to those Settings offers. A
    /// format not offered, and a range whose headings the book no longer has, leave theirs as they were (FR29).
    func testTheOptionsStartAsTheKeptExports() {
        let state = makeState()
        let range = SpeechExportRange(fromHeadingID: notes.id, throughHeadingID: chapterTwo.id)
        var note = SpeechExportNote(
            bookID: UUID(), bookTitle: "The Quayside Almanac", range: range, wordsPerMinute: 300, pitch: 0.9, format: .m4a, chapterCount: 2
        )
        state.start(as: note)
        XCTAssertEqual(state.choices, SpeechExportOptionsState.Choices(format: .m4a, range: range, wordsPerMinute: 300, pitch: 0.9))

        let onlyM4B = SpeechExportOptionsState(
            headings: headings, skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 225, pitch: 1.2), formats: [.m4b]
        )
        note.range = SpeechExportRange(fromHeadingID: notes.id, throughHeadingID: "gone")
        note.wordsPerMinute = 2_000
        onlyM4B.start(as: note)
        XCTAssertEqual(
            onlyM4B.choices, SpeechExportOptionsState.Choices(format: .m4b, range: .wholeBook, wordsPerMinute: 650, pitch: 0.9)
        )
    }

    /// Only a range chosen anew has the chapters compared again: neither a slider's step nor the format does, so the
    /// sliders stay as quick as ever (FR29).
    func testOnlyANewRangeHasTheChaptersComparedAgain() {
        let state = makeState()
        var chosen = 0
        state.rangeChosen = { chosen += 1 }
        state.wordsPerMinute = 300
        state.pitch = 0.9
        state.format = .mp3
        state.setFrom("no such heading")
        XCTAssertEqual(chosen, 0)
        state.setFrom(notes.id)
        state.setThrough(chapterTwo.id)
        XCTAssertEqual(chosen, 2)
    }

    // MARK: - The File's Name

    /// The file is named after the book and the part of it spoken: the
    /// whole book, one heading, a range, a range from the beginning, and a
    /// range to the end.
    func testTheFileIsNamedAfterTheBookAndThePartSpoken() {
        let state = makeState()
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Audio")

        state.setFrom(notes.id)
        state.setThrough(notes.id)
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Notes")

        state.setThrough(chapterTwo.id)
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Notes to Chapter 2")

        state.setFrom("")
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Beginning to Chapter 2")

        state.setFrom(chapterOne.id)
        state.setThrough("")
        XCTAssertEqual(state.fileTitle(bookTitle: "Middlemarch"), "Middlemarch - Chapter 1 to End")
    }

    /// The name is made safe as every export makes one: the book's title as
    /// every export names a book ("Untitled" for a blank one), a heading on
    /// one line, a slash or colon made a hyphen. A heading of blank text is
    /// named by the book's title, as its chapter in the file is.
    func testTheFilesNameIsMadeSafe() {
        let slashed = Heading(level: 1, text: "Act 1/Scene 2:\nThe Quarrel", chapterIndex: 0, characterOffset: 0)
        let blank = Heading(level: 2, text: " \n ", chapterIndex: 0, characterOffset: 40)
        let state = makeState([slashed, blank])
        state.setFrom(slashed.id)
        state.setThrough(slashed.id)
        XCTAssertEqual(state.fileTitle(bookTitle: "Plays: Volume 2"), "Plays- Volume 2 - Act 1-Scene 2- The Quarrel")
        XCTAssertEqual(state.fileTitle(bookTitle: "  "), "Untitled - Act 1-Scene 2- The Quarrel")

        state.setThrough(blank.id)
        XCTAssertEqual(state.fileTitle(bookTitle: "Plays"), "Plays - Act 1-Scene 2- The Quarrel to Plays")
        state.setFrom(blank.id)
        XCTAssertEqual(state.fileTitle(bookTitle: "Plays"), "Plays - Plays")
    }

    /// A name with a heading of 300 characters is cut to the 180 bytes an
    /// export's name may have, between characters: a letter of two bytes is
    /// never cut in half.
    func testALongHeadingsNameIsCutTo180Bytes() {
        let long = Heading(level: 1, text: String(repeating: "a", count: 300), chapterIndex: 0, characterOffset: 0)
        let accented = Heading(level: 1, text: String(repeating: "\u{E9}", count: 300), chapterIndex: 1, characterOffset: 0)
        let state = makeState([long, accented])
        state.setFrom(long.id)
        state.setThrough(long.id)
        let name = state.fileTitle(bookTitle: "Book")
        XCTAssertEqual(name, "Book - " + String(repeating: "a", count: 173))
        XCTAssertEqual(name.utf8.count, BookExportService.maximumStemByteCount)

        state.setThrough(accented.id)
        state.setFrom(accented.id)
        let accentedName = state.fileTitle(bookTitle: "Book")
        XCTAssertEqual(accentedName, "Book - " + String(repeating: "\u{E9}", count: 86))
        XCTAssertEqual(accentedName.utf8.count, 179)
    }

    // MARK: - Drawn

    /// The window the drawn options are hosted in: the Export dialog's
    /// narrowest width, and room for every option.
    private let hostSize = NSSize(width: 460, height: 420)

    /// Drawn for a book with three headings, the options show three pop-ups,
    /// in reading order: the formats, From's items, and To's items, at M4B
    /// and the whole book. And two sliders, the speed's and the pitch's,
    /// each standing where the book's speed or pitch stands among the ones
    /// Settings offers (SwiftUI may count a slider's values from 0 to 1, so
    /// each is read by where it stands between its ends; the next test
    /// moves each to its ends).
    func testTheOptionsDrawThreePopUpsAndTwoSliders() throws {
        try skipUnlessMenusMayOpen()
        let state = makeState()
        try withOptionsView(state, popUps: 3) { hosting in
            let popUps = clientPopUps(in: hosting)
            guard popUps.count == 3 else { return XCTFail("the options drew \(popUps.count) pop-ups") }
            let (format, from, through) = (popUps[0], popUps[1], popUps[2])
            XCTAssertEqual(format.itemTitles, state.formats.map(\.title))
            XCTAssertEqual(format.titleOfSelectedItem, SpeechExportFormat.m4b.title)
            XCTAssertEqual(from.itemTitles, state.fromItems.map(\.title))
            XCTAssertEqual(from.titleOfSelectedItem, SpeechExportWording.beginningOfBook)
            XCTAssertEqual(through.itemTitles, state.throughItems.map(\.title))
            XCTAssertEqual(through.titleOfSelectedItem, SpeechExportWording.endOfBook)

            let sliders = clientSliders(in: hosting)
            guard sliders.count == 2 else { return XCTFail("the options drew \(sliders.count) sliders") }
            let (rate, pitch) = (sliders[0], sliders[1])
            XCTAssertEqual(position(of: rate), position(of: 225, in: SettingsPolicy.wordsPerMinute.range), accuracy: 0.001)
            XCTAssertEqual(position(of: pitch), position(of: 1.2, in: SettingsPolicy.pitchMultiplier.range), accuracy: 0.001)
        }
    }

    /// Each slider runs over the speeds or pitches Settings offers: moved to
    /// its maximum, as a drag would, it sets the fastest speed or the
    /// highest pitch, and moved to its minimum, the slowest or the lowest.
    func testTheSlidersRunOverTheSpeedsAndPitchesSettingsOffers() throws {
        let state = makeState()
        try withOptionsView(state, popUps: 3) { hosting in
            let sliders = clientSliders(in: hosting)
            guard sliders.count == 2 else { return XCTFail("the options drew \(sliders.count) sliders") }
            let (rate, pitch) = (sliders[0], sliders[1])

            move(rate, to: rate.maxValue)
            move(pitch, to: pitch.maxValue)
            XCTAssertTrue(
                waitUntil { state.wordsPerMinute == 650 && abs(state.pitch - 2) < 0.000_1 },
                "the speed is \(state.wordsPerMinute) and the pitch \(state.pitch)"
            )

            move(rate, to: rate.minValue)
            move(pitch, to: pitch.minValue)
            XCTAssertTrue(
                waitUntil { state.wordsPerMinute == 50 && abs(state.pitch - 0.5) < 0.000_1 },
                "the speed is \(state.wordsPerMinute) and the pitch \(state.pitch)"
            )
        }
    }

    /// Choosing in the pop-ups sets the options: a format; a From past the
    /// To, the book's end, which leaves the To where it is; and a To before
    /// the From, which moves the From to it. The pop-ups then show what was
    /// chosen.
    func testThePopUpsSetTheOptions() throws {
        try skipUnlessMenusMayOpen()
        let state = makeState()
        try withOptionsView(state, popUps: 3) { hosting in
            // M4A, the second format.
            choose(item: 1, inPopUp: 0, of: hosting)
            XCTAssertTrue(waitUntil { state.format == .m4a }, "the format is \(state.format)")

            // From the second chapter, From's last item, before the book's end.
            choose(item: 3, inPopUp: 1, of: hosting)
            XCTAssertTrue(waitUntil { state.fromHeadingID == self.chapterTwo.id }, "the range is \(state.choices.range)")
            XCTAssertNil(state.throughHeadingID)

            // To the first chapter, To's first item, before the From.
            choose(item: 0, inPopUp: 2, of: hosting)
            XCTAssertTrue(
                waitUntil { state.throughHeadingID == self.chapterOne.id && state.fromHeadingID == self.chapterOne.id },
                "the range is \(state.choices.range)"
            )

            let shown = [SpeechExportFormat.m4a.title, "Chapter 1 - level 1", "Chapter 1 - level 1"]
            XCTAssertTrue(
                waitUntil {
                    hosting.layoutSubtreeIfNeeded()
                    return self.shownTitles(in: hosting) == shown
                },
                "the pop-ups show \(shownTitles(in: hosting))"
            )
        }
    }

    /// A step of a slider draws the options anew, but not the From and To
    /// pop-ups, whose menus can hold thousands of headings; choosing in one
    /// of them draws them.
    func testASliderStepLeavesTheRangePopUpsAsTheyAre() throws {
        try skipUnlessMenusMayOpen()
        let state = makeState()
        try withOptionsView(state, popUps: 3) { hosting in
            let name = "SpeechExportRangePicker"
            XCTAssertGreaterThan(ViewBodyCounter.count(of: name), 0, "the pop-ups never drew")
            settle(hosting)
            let before = ViewBodyCounter.count(of: name)
            let valueBefore = clientSliders(in: hosting).first?.doubleValue

            state.wordsPerMinute += ReaderViewModel.speechSpeedStep
            state.pitch += 0.1
            settle(hosting)

            XCTAssertNotEqual(
                clientSliders(in: hosting).first?.doubleValue,
                valueBefore,
                "the options were not drawn anew, so this shows nothing"
            )
            XCTAssertEqual(ViewBodyCounter.count(of: name), before, "a slider's step drew the pop-ups")

            choose(item: 3, inPopUp: 1, of: hosting)
            XCTAssertTrue(waitUntil {
                hosting.layoutSubtreeIfNeeded()
                return ViewBodyCounter.count(of: name) > before
            }, "choosing in a pop-up did not draw it")
        }
    }

    /// Without headings, the options draw the Format pop-up alone, a line
    /// saying the whole book is exported standing in for From and To, and
    /// both sliders.
    func testWithoutHeadingsTheOptionsDrawOnePopUp() throws {
        try skipUnlessMenusMayOpen()
        let state = makeState([])
        try withOptionsView(state, popUps: 1) { hosting in
            let popUps = clientPopUps(in: hosting)
            XCTAssertEqual(popUps.map(\.itemTitles), [state.formats.map(\.title)])
            XCTAssertEqual(clientSliders(in: hosting).count, 2)
        }
    }

    /// A heading of 300 characters, chosen as the From, leaves the options
    /// no wider than the dialog holds them: the From and To pop-ups shorten
    /// it, and the voice and licence lines wrap, as does the line about
    /// chapters kept.
    func testALongHeadingLeavesTheOptionsNarrow() {
        let long = Heading(level: 1, text: String(repeating: "W", count: 300), chapterIndex: 0, characterOffset: 0)
        let state = makeState([long, chapterTwo])
        state.setFrom(long.id)
        keep(fit: false, in: state)
        let size = NSHostingView(rootView: SpeechExportOptionsView(state: state, discard: { "" })).fittingSize
        XCTAssertLessThanOrEqual(size.width, 440)
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)
    }

    /// VoiceOver hears each control's label, value, and hint: each pop-up
    /// with the item chosen, each slider with its value in words; and no
    /// label names the kind of control, which VoiceOver says itself.
    ///
    /// The controls are read among the window's accessibility elements as an
    /// accessibility client finds them, as VoiceOver does, and as the dialog's
    /// other pop-up tests read theirs (`TextEncodingPopUpTests`,
    /// `BrailleSettingsViewTests`). The options are in no group of their own:
    /// under one, SwiftUI stood its own elements, with no role, value, or
    /// hint, in for the controls (train 1107-0800).
    func testVoiceOverHearsEachControlsLabelValueAndHint() throws {
        let state = makeState()
        state.setFrom(notes.id)
        try withOptionsView(state, popUps: 3) { hosting in
            XCTAssertTrue(
                waitUntil { self.accessibleControls(in: hosting).contains { $0.label == SpeechExportWording.formatLabel } },
                "no control is labelled \(SpeechExportWording.formatLabel): \(accessibleControls(in: hosting).map(\.label))"
            )
            let controls = accessibleControls(in: hosting)

            let format = try control(labelled: SpeechExportWording.formatLabel, in: controls)
            XCTAssertEqual(format.role, .popUpButton)
            XCTAssertEqual(format.element.accessibilityValue() as? String, SpeechExportFormat.m4b.title)
            XCTAssertEqual(format.hint, SpeechExportWording.formatHint)
            let from = try control(labelled: SpeechExportWording.fromLabel, in: controls)
            XCTAssertEqual(from.role, .popUpButton)
            XCTAssertEqual(from.element.accessibilityValue() as? String, "Notes - level 2")
            XCTAssertEqual(from.hint, SpeechExportWording.fromHint)
            let through = try control(labelled: SpeechExportWording.throughLabel, in: controls)
            XCTAssertEqual(through.role, .popUpButton)
            XCTAssertEqual(through.element.accessibilityValue() as? String, SpeechExportWording.endOfBook)
            XCTAssertEqual(through.hint, SpeechExportWording.throughHint)

            let rate = try control(labelled: SpeechExportWording.speedLabel, in: controls)
            XCTAssertEqual(rate.role, .slider)
            XCTAssertEqual(rate.valueDescription, "225 words per minute")
            XCTAssertEqual(rate.hint, SpeechExportWording.speedHint)
            let pitch = try control(labelled: SpeechExportWording.pitchLabel, in: controls)
            XCTAssertEqual(pitch.role, .slider)
            XCTAssertEqual(pitch.valueDescription, "1.2x")
            XCTAssertEqual(pitch.hint, SpeechExportWording.pitchHint)
            // VoiceOver names each a slider, and says its hint as a hint, never
            // in the role's place (SwiftUI's own slider on macOS 27 put it there).
            let slider = try XCTUnwrap(NSAccessibility.Role.slider.description(with: nil))
            XCTAssertEqual([rate.element.roleDescription, pitch.element.roleDescription], [slider, slider])

            XCTAssertFalse(
                controls.contains {
                    $0.label.localizedCaseInsensitiveContains("slider") || $0.label.localizedCaseInsensitiveContains("pop-up")
                },
                "\(controls.map(\.label))"
            )
        }
    }

    /// VoiceOver can choose the selection and return to the same heading
    /// range with the same checkbox. The From and To pop-ups go away only
    /// while the selection takes their place.
    func testSelectedTextIsACheckboxThatRestoresTheRange() throws {
        let state = SpeechExportOptionsState(
            headings: headings, skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [0, 200, 100, 100], selectedWords: 20)
        )
        state.setFrom(notes.id)
        let range = state.choices.range
        try withOptionsView(state, popUps: 3) { hosting in
            for checked in [false, true] {
                let box = try control(labelled: SpeechExportWording.selectedText, in: accessibleControls(in: hosting))
                XCTAssertEqual(box.role, .checkBox)
                XCTAssertEqual(box.hint, SpeechExportWording.selectedTextHint)
                XCTAssertEqual((box.element.accessibilityValue() as? NSNumber)?.boolValue, checked)
                XCTAssertTrue(box.element.accessibilityPerformPress())
                XCTAssertTrue(waitUntil {
                    hosting.layoutSubtreeIfNeeded()
                    return self.clientPopUps(in: hosting).count == (checked ? 3 : 1)
                })
                XCTAssertEqual(state.choices.range, checked ? range : .selectedText)
            }
        }
    }

    /// The line about chapters kept comes first, then the button that discards them, then Format. Both go as the button is
    /// pressed, so in the middle of the press VoiceOver is brought from it to Format, and hears there what has come of it.
    /// Chapters that couldn't be deleted keep the line, the button, and VoiceOver, which hears why at once (FR29).
    func testDiscardBringsVoiceOverToTheFormat() throws {
        let saved = (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront, VoiceOverLanding.mover, VoiceOverAnnouncer.poster)
        defer { (VoiceOverLanding.voiceOverRuns, VoiceOverLanding.isFront, VoiceOverLanding.mover, VoiceOverAnnouncer.poster) = saved }
        var said: [VoiceOverAnnouncement] = []
        VoiceOverAnnouncer.poster = { announcement, _ in said.append(announcement) }
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.isFront = { _ in true }
        var asked: [AnyObject] = []
        VoiceOverLanding.mover = { target, _ in asked.append(target as AnyObject) }
        // Without headings, Format is the only pop-up.
        let state = makeState([])
        keep(fit: true, in: state)
        let line = try XCTUnwrap(state.keptWords)
        let discard = "Discard Spoken Chapters"
        var isRefused = true
        let view = SpeechExportOptionsView(state: state) {
            guard !isRefused else { return "They are in use." }
            state.keptChapters = nil
            return "They are gone."
        }
        try withHostedView(
            view.frame(width: hostSize.width, height: hostSize.height), size: hostSize,
            until: { accessibleControls(in: $0).contains { $0.label == discard } }
        ) { hosting in
            let controls = accessibleControls(in: hosting)
            let start = try XCTUnwrap(controls.firstIndex { $0.label == line }, "no line: \(controls.map(\.label))")
            XCTAssertEqual(controls.dropFirst(start).prefix(3).map(\.label), [line, discard, SpeechExportWording.formatLabel])
            XCTAssertEqual(try control(labelled: discard, in: controls).hint, "Deletes them at once. The next export starts over.")
            let button = appElement(under: hosting) { $0.accessibilityIdentifier?() == SpeechExportOptionsView.discardID }
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(button, "VoiceOver can't be known to be on the button"))

            try pressButton(named: discard, in: hosting)
            XCTAssertEqual(said, [VoiceOverAnnouncement(message: "They are in use.", priority: .high)])
            XCTAssertTrue(asked.isEmpty, "VoiceOver was taken from a button that stays")

            isRefused = false
            said = []
            try pressButton(named: discard, in: hosting, saysYes: false)
            // On a slow Mac it is asked twice.
            XCTAssertEqual(Set(asked.map { VoiceOverLanding.roles(of: $0) }), [NSAccessibility.Role.popUpButton.rawValue])
            XCTAssertEqual(said, [], "said before VoiceOver has landed")
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(asked.last as? NSObject))
            XCTAssertTrue(waitUntil(timeout: 5) { !said.isEmpty }, "never said")
            XCTAssertEqual(said, [VoiceOverAnnouncement(message: "They are gone.", priority: .medium)])
            let isGone = waitUntil(timeout: 5) {
                hosting.layoutSubtreeIfNeeded()
                return !accessibleControls(in: hosting).contains { $0.label == discard || $0.label == line }
            }
            XCTAssertTrue(isGone, "the line or the button stayed")
        }
    }

    // MARK: - Hosting

    /// Hosts the options of `state` in a window of `hostSize`, inside a frame
    /// of that size, as a hosted view must not outgrow its window
    /// (`withHostedView`), until they have drawn `popUps` pop-ups and their
    /// two sliders; then passes the hosting view to `body`.
    private func withOptionsView(_ state: SpeechExportOptionsState, popUps: Int, _ body: (NSView) throws -> Void) throws {
        let view = SpeechExportOptionsView(state: state, discard: { "" }).frame(width: hostSize.width, height: hostSize.height)
        try withHostedView(view, size: hostSize, until: {
            self.clientPopUps(in: $0).count == popUps
                && self.clientSliders(in: $0).count == 2
        }) { hosting in
            try body(hosting)
        }
    }

    /// Lets whatever drawing is queued in `hosting` finish: half a second of
    /// the main run loop, laying the view out as it goes.
    private func settle(_ hosting: NSView) {
        _ = waitUntil(timeout: 0.5) {
            hosting.layoutSubtreeIfNeeded()
            return false
        }
    }

    /// Where `slider` stands between its ends, from 0 at its minimum to 1 at
    /// its maximum, whatever numbers the slider counts its values in.
    private func position(of slider: ClientSlider) -> Double {
        (slider.doubleValue - slider.minValue) / (slider.maxValue - slider.minValue)
    }

    /// Where `value` stands between the ends of `range`, from 0 to 1.
    private func position(of value: Double, in range: ClosedRange<Double>) -> Double {
        (value - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    /// Moves `slider` to `value`, in its own numbers, as VoiceOver sets it
    /// and as a drag that ends there does.
    private func move(_ slider: ClientSlider, to value: Double) {
        slider.doubleValue = value
    }

    /// The titles of the items the pop-ups in `hosting` show, in order.
    private func shownTitles(in hosting: NSView) -> [String?] {
        clientPopUps(in: hosting).map(\.titleOfSelectedItem)
    }

    /// Chooses item `item` of pop-up number `number` (0 Format, 1 From,
    /// 2 To) of the options in `hosting`, as a click in its menu does. The
    /// pop-ups are found afresh, as SwiftUI may draw them anew after a
    /// change; a pop-up or an item the options lack fails the test.
    private func choose(item: Int, inPopUp number: Int, of hosting: NSView) {
        hosting.layoutSubtreeIfNeeded()
        let popUps = clientPopUps(in: hosting)
        guard popUps.indices.contains(number), let menu = popUps[number].menu, item < menu.numberOfItems else {
            return XCTFail("the options have no item \(item) in pop-up \(number): \(popUps.map(\.itemTitles))")
        }
        menu.performActionForItem(at: item)
    }
}
