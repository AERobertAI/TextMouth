import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// The iPhone's spoken audio export (FR31, phase 2), as plain values the Mac's test host reads: the rows the sheet shows
/// under Text as spoken audio, the bar with Close in Stop's place while the file is made and the Stop row, the card at the
/// top of the Library, and what the system's continued task shows and measures. The sheet, the card, and the task draw
/// and carry only what these decide.
///
/// Nothing here speaks: no synthesizer is made.
@MainActor
final class PhoneExportSpeechTests: XCTestCase {

    // MARK: - A Book and a Voice

    /// A voice that is not a Personal Voice.
    private let moira = SpeechExportVoiceInfo(identifier: "com.apple.voice.compact.en-IE.Moira", name: "Moira", isPersonalVoice: false)

    /// A book can have the same missing voice as its folder, and another
    /// folder may have no selection. Neither needs a second service wait.
    func testExportAsksOnlyOnceForEachNonemptyVoiceInOrder() {
        let book = Book(title: "Routes", format: .txt, filePath: "Routes.txt", md5Hash: "routes", localVoiceID: "missing")
        let layers = ["", "missing", "voix.élise"].map {
            PlaybackLayer(place: .folder(UUID()), name: "Routes", choices: PlaybackChoices(voiceID: $0))
        }
        let settings = SpeechExportVoiceSettings(voiceIdentifier: "", wordsPerMinute: 200, pitch: 1)
        var asked: [String] = []
        let chosen = SpeechExportVoiceSettings.of(book, around: layers, global: settings, isInstalled: { identifier in
            asked.append(identifier)
            return false
        }, fallback: { "fallback" })
        XCTAssertEqual(asked, ["missing", "voix.élise"])
        XCTAssertEqual(chosen.voiceIdentifier, "fallback")
    }

    /// An export whose book has a voice of its own. Only the supplied
    /// service answers the dialog's question about that voice.
    private func dialogLookingUp(_ info: @escaping @Sendable (String) -> SpeechExportVoiceInfo?) async throws -> BookExportModel {
        let folder = try makeSandboxDirectory("SpeechOptions")
        let file = folder.appendingPathComponent("Routes.md")
        let text = Data("# Routes\n\nBy bus.".utf8)
        try text.write(to: file)
        var book = Book(
            title: "Routes", format: .markdown, filePath: file.path, md5Hash: UUID().uuidString,
            tmbDirectoryName: "SpeechOptions-\(UUID().uuidString).tmb"
        )
        book.localVoiceID = moira.identifier
        let package = book.tmbDirectory
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try text.write(to: MarkdownCacheService.cacheURL(for: book))

        var environment = SpeechExportEnvironment.live
        environment.voiceInfo = info
        let model = BookExportModel(
            books: [book], destination: folder, speechEnvironment: environment,
            speechDefaults: makeSandboxedPreferences("SpeechOptions")
        )
        await model.load()
        model.setChecked(true, for: .spokenAudio)
        return model
    }

    /// Opening spoken audio must leave the sheet responsive even if the voice
    /// service takes a long time. The answer that chose the voice also names it.
    func testSpeechOptionsLookUpTheBooksVoiceOnceOffTheMainThread() async throws {
        let voice = moira
        let calls = OSAllocatedUnfairLock(initialState: [String]())
        let model = try await dialogLookingUp { identifier in
            XCTAssertFalse(Thread.isMainThread, "Export waited for \(identifier) on the main thread")
            calls.withLock { $0.append(identifier) }
            return voice
        }
        let ready = await eventually(timeout: 10) { model.speechOptions != nil }
        XCTAssertTrue(ready, "Spoken audio never gave the options for \(model.choices)")
        XCTAssertEqual(model.speechOptions?.voice, voice)
        XCTAssertEqual(calls.withLock { $0 }, [voice.identifier])
    }

    /// The first kind remains checked when the listener adds spoken audio.
    /// Exporting just that first file would silently omit the requested audio.
    func testExportWithAnotherKindCheckedWaitsForTheVoiceOnlyWhileAudioIsChecked() async throws {
        let service = GatedVoiceService(naming: nil)
        defer { service.answer() }
        let voice = moira
        let model = try await dialogLookingUp { identifier in
            _ = service.ask(.identifier(identifier))
            return voice
        }
        let waiting = await eventually(timeout: 5) { !service.questions.isEmpty }
        guard waiting else { return XCTFail("The voice lookup never began") }
        XCTAssertTrue(model.isChecked(.originalFile))
        XCTAssertFalse(model.canExport, "Export could finish with only the original file")
        model.setChecked(false, for: .spokenAudio)
        XCTAssertTrue(model.canExport, "An unchecked option held up the original file")
        model.setChecked(true, for: .spokenAudio)
        XCTAssertFalse(model.canExport)

        service.answer()
        let ready = await eventually(timeout: 5) { model.canExport }
        XCTAssertTrue(ready)
        XCTAssertNotNil(model.conversions[.spokenAudio])
        XCTAssertEqual(service.questions, [.identifier(voice.identifier)])
    }

    /// An unanswered lookup used to keep the dialog alive after Cancel.
    /// Let the reply through only once the model has gone.
    func testClosingTheExportDialogDoesNotWaitForTheVoice() async throws {
        let service = GatedVoiceService(naming: nil)
        defer { service.answer() }
        let voice = moira
        var model: BookExportModel? = try await dialogLookingUp { identifier in
            _ = service.ask(.identifier(identifier))
            return voice
        }
        let waiting = await eventually(timeout: 5) { service.questions == [.identifier(voice.identifier)] }
        XCTAssertTrue(waiting)
        let released = { [weak model] in model == nil }
        model?.screenClosed()
        model = nil
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(released(), "The unfinished voice lookup kept the closed dialog")
    }

    /// Listing the book again can start a second lookup before the first
    /// finishes. Only the reply for the new listing may set its voice.
    func testAnEarlierListingCannotChooseTheNewListingsVoice() async throws {
        let first = GatedVoiceService(naming: nil)
        let second = GatedVoiceService(naming: nil)
        defer { first.answer(); second.answer() }
        let firstReturned = OSAllocatedUnfairLock(initialState: false)
        let voice = moira
        let model = try await dialogLookingUp { identifier in
            if first.questions.isEmpty {
                _ = first.ask(.identifier(identifier))
                firstReturned.withLock { $0 = true }
                return SpeechExportVoiceInfo(identifier: identifier, name: "Prior name", isPersonalVoice: true)
            }
            _ = second.ask(.identifier(identifier))
            return voice
        }
        let waiting = await eventually(timeout: 5) { !first.questions.isEmpty }
        guard waiting else { return XCTFail("The first lookup never began") }
        await model.load()
        model.setChecked(true, for: .spokenAudio)
        let waitingAgain = await eventually(timeout: 5) { !second.questions.isEmpty }
        guard waitingAgain else { return XCTFail("The new listing never asked for its voice") }
        first.answer()
        let returned = await eventually(timeout: 5) { firstReturned.withLock { $0 } }
        XCTAssertTrue(returned)
        await waitForMainQueueTurnAsync()
        XCTAssertNil(model.speechOptions, "The earlier listing set the new listing's options")
        second.answer()
        let ready = await eventually(timeout: 5) { model.speechOptions != nil }
        XCTAssertTrue(ready)
        XCTAssertEqual(model.speechOptions?.voice, voice)
    }

    /// The options for a book with `headings` (none for a book without), spoken by `voice` at the speed and pitch given.
    private func makeState(
        headings: [Heading] = [
            Heading(level: 1, text: "Chapter 1", chapterIndex: 0, characterOffset: 0),
            Heading(level: 2, text: "Notes", chapterIndex: 0, characterOffset: 120),
            Heading(level: 1, text: "Chapter 2", chapterIndex: 1, characterOffset: 0)
        ],
        voice: SpeechExportVoiceInfo? = nil,
        wordsPerMinute: Double = 200,
        pitch: Double = 1.0
    ) -> SpeechExportOptionsState {
        SpeechExportOptionsState(
            headings: headings,
            skippedHeadingIDs: [],
            voice: voice ?? moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: (voice ?? moira).identifier, wordsPerMinute: wordsPerMinute, pitch: pitch)
        )
    }

    // MARK: - The Rows

    /// The row of `control` among `rows`, nil when there is none.
    private func row(_ control: PhoneExportOffer.SpeechRow.Control, in rows: [PhoneExportOffer.SpeechRow]) -> PhoneExportOffer.SpeechRow? {
        rows.first { $0.control == control }
    }

    /// The notes among `rows`, in order.
    private func notes(in rows: [PhoneExportOffer.SpeechRow]) -> [PhoneExportOffer.SpeechRow] {
        rows.filter { $0.control == .note }
    }

    /// A book with headings has the Mac's rows in the Mac's order, each with its label, its value, and its hint, and the
    /// licence line in the iPhone's words: the sheet draws these and nothing else, so this is what VoiceOver says.
    func testTheRowsAreTheMacsInTheMacsOrderWithTheirWords() {
        let rows = PhoneExportOffer.speechRows(makeState())

        XCTAssertEqual(rows.map(\.control), [
            .choice(.format), .choice(.from), .choice(.through), .speed, .pitch, .note, .note
        ])
        XCTAssertEqual(rows.map(\.label).prefix(5), ["Format", "From", "To", "Speed", "Pitch"])
        XCTAssertTrue(row(.choice(.format), in: rows)?.value?.hasPrefix("M4B") == true, "Format says \(String(describing: row(.choice(.format), in: rows)?.value))")
        XCTAssertEqual(row(.choice(.from), in: rows)?.value, "Beginning of the book")
        XCTAssertEqual(row(.choice(.through), in: rows)?.value, "End of the book")
        XCTAssertEqual(row(.speed, in: rows)?.value, "200 words per minute")
        XCTAssertEqual(row(.pitch, in: rows)?.value, SpeechExportWording.pitchValue(1.0))
        XCTAssertEqual(rows.filter { $0.control != .note }.map(\.hint), [
            SpeechExportWording.formatHint, SpeechExportWording.fromHint, SpeechExportWording.throughHint,
            SpeechExportWording.speedHint, SpeechExportWording.pitchHint
        ])
        XCTAssertEqual(row(.choice(.from), in: rows)?.hint, "Where the audio begins: the book's beginning, or a heading.")
        XCTAssertEqual(row(.choice(.through), in: rows)?.hint, "The heading whose section ends the audio, with its subheadings, or the end of the book.")
        // The notes: the voice, then the licence in the iPhone's words (a test on the Mac asks for them).
        XCTAssertEqual(notes(in: rows).map(\.label), [SpeechExportWording.voiceLine(moira), SpeechExportWording.licence])
        XCTAssertTrue(rows.allSatisfy { $0.control != .note || ($0.value == nil && $0.hint.isEmpty) })
    }

    /// While chapters are kept, their line is the first row, as on the Mac, and stays the same row as its words change with the
    /// options, so that VoiceOver stays on it. The button that discards them is the second (FR29).
    func testTheLineAboutKeptChaptersIsTheFirstRow() {
        let state = makeState()
        let note = SpeechExportNote(
            bookID: UUID(), bookTitle: "Routes", range: .wholeBook, wordsPerMinute: 200, pitch: 1, format: .m4b, chapterCount: 12
        )
        state.keptChapters = SpeechExportOptionsState.KeptChapters(
            kept: SpeechExportKept(key: "kept", note: note, recording: .init(chapters: 5), byteCount: 310_000_000),
            areAnotherBooks: false, range: .wholeBook, fit: true
        )

        let rows = PhoneExportOffer.speechRows(state)
        XCTAssertEqual(rows.map(\.control), [
            .keptChapters, .discard, .choice(.format), .choice(.from), .choice(.through), .speed, .pitch, .note, .note
        ])
        XCTAssertEqual(row(.discard, in: rows)?.label, "Discard Spoken Chapters")
        XCTAssertNil(row(.discard, in: rows)?.value)
        XCTAssertEqual(row(.discard, in: rows)?.hint, "Deletes them at once. The next export starts over.")
        let first = rows.first
        XCTAssertEqual(first?.label, "Chapters already spoken: 5 of 12, 310 MB. With these options, the export goes on from chapter 6.")
        XCTAssertNil(first?.value)
        XCTAssertEqual(first?.hint, "")
        state.wordsPerMinute = 225
        let changed = PhoneExportOffer.speechRows(state).first
        XCTAssertNotEqual(changed?.label, first?.label)
        XCTAssertEqual(changed?.id, first?.id)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "two rows share an identity")
    }

    /// The choices the rows name are the options' own: choosing a heading for From changes the From row's value, and one
    /// past the To moves the To with it, as on the Mac.
    func testTheFromAndToRowsFollowTheRangeInReadingOrder() throws {
        let state = makeState()
        let first = try XCTUnwrap(state.headings.first)
        let second = try XCTUnwrap(state.headings.dropFirst().first)

        state.setFrom(second.id)

        let rows = PhoneExportOffer.speechRows(state)
        XCTAssertEqual(row(.choice(.from), in: rows)?.value, SpeechExportWording.headingItem(second, isSkipped: false))
        XCTAssertEqual(row(.choice(.through), in: rows)?.value, "End of the book")
        state.setThrough(first.id)
        XCTAssertEqual(
            row(.choice(.from), in: PhoneExportOffer.speechRows(state))?.value,
            SpeechExportWording.headingItem(first, isSkipped: false), "To before From moves From"
        )
    }

    /// A book without headings says the whole of it is exported, in place of From and To.
    func testABookWithoutHeadingsSaysSoInPlaceOfFromAndTo() {
        let rows = PhoneExportOffer.speechRows(makeState(headings: []))

        XCTAssertEqual(rows.map(\.control), [.choice(.format), .note, .speed, .pitch, .note, .note])
        XCTAssertEqual(notes(in: rows).first?.label, "This book has no headings, so all of it is exported.")
        XCTAssertFalse(rows.contains { $0.label == "From" || $0.label == "To" })
    }

    /// Selected text replaces the heading choices while on. A change of
    /// length keeps the identity of the estimate row for VoiceOver.
    func testSelectingAPassageLeavesTheEstimateInItsPlace() throws {
        let state = SpeechExportOptionsState(
            headings: makeState().headings, skippedHeadingIDs: [], voice: moira,
            settings: SpeechExportVoiceSettings(voiceIdentifier: moira.identifier, wordsPerMinute: 200, pitch: 1),
            measure: SpeechExportText.Measure(wordCounts: [0, 200, 100, 100], selectedWords: 20)
        )
        let before = PhoneExportOffer.speechRows(state)
        let initial = try XCTUnwrap(row(.estimate, in: before))
        XCTAssertEqual(row(.selectedText, in: before)?.hint, SpeechExportWording.selectedTextHint)
        state.usesSelection = true
        let after = PhoneExportOffer.speechRows(state)
        let selected = try XCTUnwrap(row(.estimate, in: after))
        XCTAssertEqual(selected.id, initial.id)
        XCTAssertNotEqual(selected.label, initial.label)
        XCTAssertEqual(selected.label, SpeechExportWording.estimate(seconds: 6, bytes: 48_000))
        XCTAssertNil(row(.choice(.from), in: after))
        XCTAssertNil(row(.choice(.through), in: after))
        state.usesSelection = false
        XCTAssertEqual(PhoneExportOffer.speechRows(state), before)
    }

    /// The phone offers every format and describes the selected one.
    /// With more than 999 headings FLAC's limit is a row of its own.
    func testTheNewSpeechFormatsAndTheirHints() {
        let headings = (0..<1_000).map { Heading(level: 1, text: "Heading \($0)", chapterIndex: $0, characterOffset: 0) }
        let state = makeState(headings: headings)
        XCTAssertEqual(state.formats, [.m4b, .m4a, .mp3, .appleLossless, .flac, .wav, .aiff, .caf])
        for format in [SpeechExportFormat.appleLossless, .flac, .wav, .aiff, .caf] {
            state.format = format
            let rows = PhoneExportOffer.speechRows(state)
            XCTAssertEqual(rows.first?.value, format.title)
            XCTAssertEqual(rows.first?.hint, AudioExportWording.hint(for: format))
            if format == .flac {
                XCTAssertEqual(rows.dropFirst().first?.control, .note)
                XCTAssertEqual(rows.dropFirst().first?.label, "FLAC marks the first 999 chapters out of 1,000. M4B marks them all.")
            }
        }
    }

    /// MP3 for more headings than an MP3 has chapters for says so right after the Format row, as on the Mac.
    func testTheMP3NoteFollowsTheFormatRow() {
        let headings = (0..<300).map { Heading(level: 1, text: "Heading \($0 + 1)", chapterIndex: $0, characterOffset: 0) }
        let state = makeState(headings: headings)
        let warning = "MP3 marks the first 255 chapters out of 300. M4B marks them all."
        XCTAssertFalse(PhoneExportOffer.speechRows(state).contains { $0.label == warning })

        state.format = .mp3

        let rows = PhoneExportOffer.speechRows(state)
        XCTAssertEqual(rows.dropFirst().first?.control, .note)
        XCTAssertEqual(rows.dropFirst().first?.label, warning)
    }

    /// A voice that cannot be recorded, or none at all, is the refusal's own sentence in the voice line, in the
    /// iPhone's words on the iPhone; the rows still list.
    func testTheVoiceLineSaysWhyWhenThereIsNoUsableVoice() {
        let personal = SpeechExportVoiceInfo(identifier: "personal", name: "Ottilie", isPersonalVoice: true)

        let rows = PhoneExportOffer.speechRows(makeState(voice: personal))

        XCTAssertEqual(
            notes(in: rows).first?.label,
            SpeechExportError.personalVoice(name: "Ottilie").description(onPhone: SpeechRefusalWording.runsOnPhone)
        )
    }

    /// Pitch in the reader, Settings and export is written as the person's language and region write a decimal, the
    /// normal pitch and any other alike: a comma in France, Germany and Brazil, Arabic-Indic digits in Egypt, and a
    /// point in Mexico and Switzerland, though Spain and Germany write a comma; Persian in Germany keeps Latin digits.
    func testPitchUsesTheInterfaceLanguagesDecimalMark() {
        // Foundation may isolate an interpolated number in right-to-left text differently on each platform.
        func withoutIsolates(_ label: String) -> String {
            String(label.unicodeScalars.filter { !(0x2066...0x2069).contains($0.value) })
        }

        for (language, region, normal, raised) in [
            ("fr", "FR", "Normale (1,0×)", "1,2×"),
            ("de", "DE", "Normal (1,0-fach)", "1,2-fach"),
            ("pt-BR", "BR", "Normal (1,0x)", "1,2x"),
            ("ar", "EG", "عادي (١٫٠×)", "١٫٢×"),
            ("es", "MX", "Normal (1.0x)", "1.2x"),
            ("de", "CH", "Normal (1.0-fach)", "1.2-fach"),
            ("fa", "DE", "عادی (1,0 برابر)", "1,2 برابر")
        ] {
            InterfaceLanguage.withScope(language: language, region: region) {
                // The export sheet's own wording, which is SpeechService's pitch label: the iPhone's unit tests
                // may not name SpeechService itself (ios_ui_tests.py's sound rule), and this says the same text.
                XCTAssertEqual(withoutIsolates(SpeechExportWording.pitchValue(1.04)), normal, "\(language)_\(region)")
                let rows = PhoneExportOffer.speechRows(makeState(pitch: 1.2))
                XCTAssertEqual(withoutIsolates(row(.pitch, in: rows)?.value ?? ""), raised, "\(language)_\(region)")
            }
        }
    }

    /// The pitch steps as the reader's and Settings' pitch sliders do.
    func testThePitchStepsAsSettingsDoes() {
        XCTAssertEqual(PhoneExportOffer.pitchStep, 0.1)
    }

    // MARK: - The Bar and the Stop Row

    /// While the other kinds are written, Stop leads the bar with the export's hint, and with the spoken audio hint when
    /// spoken audio is exported; while the spoken audio file is made, Close takes its place, with its hint, and Stop is
    /// a row of its own with the hint that says the chapters are kept.
    func testCloseTakesStopsPlaceWhileTheSpokenAudioFileIsMade() {
        let writing = PhoneExportOffer.bar(stage: .exporting, canExport: false, isExportingSpeech: true, isMakingSpeech: false)
        XCTAssertEqual(writing.leading.role, .stop)
        XCTAssertEqual(writing.leading.hint, SpeechExportWording.stopHint)
        let plain = PhoneExportOffer.bar(stage: .exporting, canExport: false)
        XCTAssertEqual(plain.leading.role, .stop)
        XCTAssertEqual(plain.leading.hint, "Stops the export. The file being made is not kept.")

        let making = PhoneExportOffer.bar(stage: .exporting, canExport: false, isExportingSpeech: true, isMakingSpeech: true)
        XCTAssertEqual(making.leading.role, .close)
        XCTAssertEqual(making.leading.title, "Close")
        XCTAssertEqual(making.leading.hint, "Closes Export. The export goes on, and the Library shows how far it has come.")

        let stop = PhoneExportOffer.stopRow(stage: .exporting, isMakingSpeech: true)
        XCTAssertEqual(stop?.role, .stop)
        XCTAssertEqual(stop?.title, "Stop")
        XCTAssertEqual(stop?.hint, SpeechExportWording.stopHint)
        // Never with Stop in the bar, and never when nothing runs.
        XCTAssertNil(PhoneExportOffer.stopRow(stage: .exporting, isMakingSpeech: false))
        XCTAssertNil(PhoneExportOffer.stopRow(stage: .ready, isMakingSpeech: true))
        XCTAssertNil(PhoneExportOffer.stopRow(stage: .finished, isMakingSpeech: true))
    }

    /// Focus on a row of the progress that goes as the export moves goes to what takes its place: the Stop row, where the
    /// sheet itself sends focus as the spoken audio file begins, goes once that file is made, to the progress while a file
    /// of the same book follows, and to what the export did once it has ended; the progress row goes as the export ends.
    /// Focus on a row that stays, or anywhere else, is left where the person put it.
    func testFocusOnAProgressRowThatGoesMovesToWhatTakesItsPlace() {
        typealias Offer = PhoneExportOffer
        let moves: [(Offer.ProgressFocus?, Offer.Stage, Bool, Offer.ProgressFocus?, String)] = [
            (.stopRow, .exporting, false, .progress, "the spoken audio file made, a transcript follows"),
            (.stopRow, .finished, false, .finished, "the export ended with the spoken audio file"),
            (.progress, .finished, false, .finished, "the export ended"),
            (.stopRow, .exporting, true, nil, "the Stop row is still there"),
            (.progress, .exporting, false, nil, "the progress row is still there"),
            (.progress, .exporting, true, nil, "the progress row is still there, with the Stop row"),
            (.finished, .finished, false, nil, "what the export did is still there"),
            (.finished, .exporting, false, nil, "focus on the end's words as a new export begins is the person's"),
            (nil, .finished, false, nil, "focus elsewhere is the person's: the end is announced"),
            (nil, .exporting, false, nil, "focus elsewhere is the person's"),
            (.stopRow, .ready, false, nil, "an export back where it began has nothing in the row's place")
        ]
        for (focused, stage, isMakingSpeech, expected, why) in moves {
            XCTAssertEqual(
                Offer.focusAfterProgressMoves(from: focused, stage: stage, isMakingSpeech: isMakingSpeech), expected,
                "\(String(describing: focused)) at \(stage), making speech \(isMakingSpeech): \(why)"
            )
        }
        // The row the sheet's focus then lands on is picked as it moves, 0.35 seconds on: a short file after the spoken
        // audio can end the export within the wait, and the progress row with it, so it is what the export did then.
        XCTAssertEqual(Offer.progressRow(at: .exporting), .progress)
        XCTAssertEqual(Offer.progressRow(at: .finished), .finished, "an export that ended within the wait")
        XCTAssertNil(Offer.progressRow(at: .ready))
        XCTAssertNil(Offer.progressRow(at: .listing))
    }

    /// Before and after an export the bar is as it was: Cancel, and Close once it has ended, however spoken audio goes.
    func testTheBarBeforeAndAfterIsUnchangedBySpokenAudio() {
        XCTAssertEqual(PhoneExportOffer.bar(stage: .ready, canExport: true, isExportingSpeech: true, isMakingSpeech: true).leading.role, .cancel)
        XCTAssertEqual(PhoneExportOffer.bar(stage: .finished, canExport: true, isMakingSpeech: true).leading.role, .close)
        XCTAssertEqual(PhoneExportOffer.bar(stage: .finished, canExport: true).leading.hint, "")
    }

    // MARK: - Share…

    /// Share… is offered once an export has ended with a file written, with its hint, and never before or without a file.
    func testShareIsOfferedOnlyAfterAnExportThatWroteFiles() {
        let share = PhoneExportOffer.shareButton(stage: .finished, exportedCount: 2)

        XCTAssertEqual(share?.title, "Share…")
        XCTAssertEqual(share?.hint, "Sends the files just exported to another app or person.")
        XCTAssertNil(PhoneExportOffer.shareButton(stage: .finished, exportedCount: 0), "nothing was written to send")
        XCTAssertNil(PhoneExportOffer.shareButton(stage: .exporting, exportedCount: 2))
        XCTAssertNil(PhoneExportOffer.shareButton(stage: .ready, exportedCount: 2))
        XCTAssertNil(PhoneExportOffer.shareButton(stage: .listing, exportedCount: 2))
    }

    // MARK: - Where the Card Sends Focus

    /// One owner for each change of the card, and one request: the card appearing asks for nothing (the dismissal of the sheet
    /// that closed on it does, once), its end moves focus only off the card's Stop, and its closing goes to the first row.
    func testTheCardsFocusHasOneOwnerForEachChange() {
        XCTAssertNil(PhoneExportCardFocus.target(for: .appeared, focusWasOnStop: false), "the card's appearing competes with the dismissal")
        XCTAssertNil(PhoneExportCardFocus.target(for: .appeared, focusWasOnStop: true))
        XCTAssertNil(PhoneExportCardFocus.target(for: .ended, focusWasOnStop: false), "the end pulled focus off where the person was")
        XCTAssertEqual(PhoneExportCardFocus.target(for: .ended, focusWasOnStop: true), .card)
        XCTAssertEqual(PhoneExportCardFocus.target(for: .closed, focusWasOnStop: false), .firstRow)
        // A new export replacing an ended card is begun in a sheet the person is in: no Library screen asks for focus.
        XCTAssertNil(PhoneExportCardFocus.target(for: .replaced, focusWasOnStop: false), "focus was asked for behind the sheet")
        XCTAssertNil(PhoneExportCardFocus.target(for: .replaced, focusWasOnStop: true))
    }

    /// The Library's dismissal of a sheet that closed on a card asks for the card, not the row that opened it; any other
    /// dismissal asks for the opener, as it always did.
    func testTheDismissalFocusesTheCardInPlaceOfTheOpener() {
        XCTAssertEqual(PhoneExportCardFocus.afterSheetClosed(cardAppeared: true), .card)
        XCTAssertEqual(PhoneExportCardFocus.afterSheetClosed(cardAppeared: false), .opener)
    }

    // MARK: - The Library's Card

    /// The card shows the sheet's title and the progress with Stop while the export runs, and the Mac's sentence with Close
    /// once it has ended; none before.
    func testTheCardSaysTheProgressWithStopAndThenTheEndWithClose() {
        XCTAssertNil(PhoneExportOffer.card(stage: .ready, title: "Export Moby-Dick", progressText: nil, fraction: nil, finishedWords: nil))
        XCTAssertNil(PhoneExportOffer.card(stage: .listing, title: "Export Moby-Dick", progressText: nil, fraction: nil, finishedWords: nil))

        let running = PhoneExportOffer.card(
            stage: .exporting, title: "Export Moby-Dick", progressText: "Speaking chapter 3 of 12…", fraction: 0.25, finishedWords: nil
        )
        XCTAssertEqual(running?.title, "Export Moby-Dick")
        XCTAssertEqual(running?.status, "Speaking chapter 3 of 12…")
        XCTAssertEqual(running?.fraction, 0.25)
        XCTAssertEqual(running?.stop?.title, "Stop")
        XCTAssertEqual(running?.stop?.hint, SpeechExportWording.stopHint)
        XCTAssertNil(running?.close)

        let ended = PhoneExportOffer.card(
            stage: .finished, title: "Export Moby-Dick", progressText: nil, fraction: nil, finishedWords: "Exported 1 item to Downloads."
        )
        XCTAssertEqual(ended?.status, "Exported 1 item to Downloads.")
        XCTAssertNil(ended?.fraction)
        XCTAssertNil(ended?.stop)
        XCTAssertEqual(ended?.close?.title, "Close")
    }

    // MARK: - The Continued Task

    /// The task shows the sheet's title, the progress words as its subtitle, and the fraction in a thousand units; a
    /// fraction outside 0 to 1 is held to it, and none counts as nothing done.
    func testTheTaskMirrorsTheTitleTheWordsAndTheFraction() {
        let update = PhoneExportTaskMirror.update(title: "Export Moby-Dick", progressText: "Speaking chapter 3 of 12…", fraction: 0.2504)

        XCTAssertEqual(update.title, "Export Moby-Dick")
        XCTAssertEqual(update.subtitle, "Speaking chapter 3 of 12…")
        XCTAssertEqual(update.completedUnits, 250)
        XCTAssertEqual(PhoneExportTaskMirror.totalUnits, 1_000)
        XCTAssertEqual(PhoneExportTaskMirror.update(title: "t", progressText: nil, fraction: nil).completedUnits, 0)
        XCTAssertEqual(PhoneExportTaskMirror.update(title: "t", progressText: nil, fraction: nil).subtitle, "")
        XCTAssertEqual(PhoneExportTaskMirror.update(title: "t", progressText: nil, fraction: -3).completedUnits, 0)
        XCTAssertEqual(PhoneExportTaskMirror.update(title: "t", progressText: nil, fraction: 7).completedUnits, 1_000)
        XCTAssertEqual(PhoneExportTaskMirror.update(title: "t", progressText: nil, fraction: 1).completedUnits, PhoneExportTaskMirror.totalUnits)
    }

    /// The model's own fraction goes back when the speech ends and the bar returns to the items done, and the task's bar must
    /// not: fed a backward step, the floor holds the most reported (the session passes every update through it).
    func testTheTaskProgressNeverGoesBack() {
        var told = PhoneExportTaskMirror.NeverBackwards()
        let fractions: [Double?] = [0, 0.1, 0.4, 0.2, 1, nil, 0, 0.3]

        let units = fractions.map { fraction -> Int64 in
            told.next(PhoneExportTaskMirror.update(title: "t", progressText: "w", fraction: fraction)).completedUnits
        }

        XCTAssertEqual(units, [0, 100, 400, 400, 1_000, 1_000, 1_000, 1_000])
    }

    /// The floor changes nothing but the units: the title and the words go through as they are.
    func testTheFloorKeepsTheTitleAndTheWords() {
        var told = PhoneExportTaskMirror.NeverBackwards()
        _ = told.next(PhoneExportTaskMirror.update(title: "Export A", progressText: "one", fraction: 0.5))

        let later = told.next(PhoneExportTaskMirror.update(title: "Export A", progressText: "two", fraction: 0.1))

        XCTAssertEqual(later.subtitle, "two")
        XCTAssertEqual(later.title, "Export A")
        XCTAssertEqual(later.completedUnits, 500)
    }

    // MARK: - Another Export Is Running

    /// While another export runs, Export is dimmed and its hint says so and where that export's card is; nothing else of the
    /// bar changes, and with none running the hint is the Mac's.
    func testExportIsDimmedWhileAnotherExportRuns() {
        let blocked = PhoneExportOffer.bar(stage: .ready, canExport: true, anotherExportIsRunning: true)
        XCTAssertFalse(blocked.export.isEnabled, "Export was offered with another export running")
        XCTAssertEqual(blocked.export.hint, "Another export is running. Its card is at the top of the Library.")
        XCTAssertEqual(blocked.leading.role, .cancel)

        let free = PhoneExportOffer.bar(stage: .ready, canExport: true, anotherExportIsRunning: false)
        XCTAssertTrue(free.export.isEnabled)
        XCTAssertEqual(free.export.hint, BookExportWording.exportHint)
        XCTAssertFalse(PhoneExportOffer.bar(stage: .ready, canExport: false).export.isEnabled)
    }

    // MARK: - The New Words

    /// The sentences of the fix round, as the person hears them.
    func testTheWordsOfTheFixRound() {
        XCTAssertEqual(PhoneExportWording.canCloseNow, "You can close this. The export goes on.")
        XCTAssertEqual(PhoneExportWording.stoppedBySystem, "iOS stopped this export.")
        XCTAssertEqual(
            PhoneExportWording.questionWithNoSheet,
            "A chapter nested too deeply needed a question, and the sheet was closed, so the export stopped."
        )
        XCTAssertEqual(PhoneExportWording.anotherExportRuns, "Another export is running. Its card is at the top of the Library.")
    }
}
