import Combine
import XCTest
@testable import TextMouth

/// The iPhone's audio editor in plain values (FR53, phase E1), on generated
/// audio through the real edit session, with a player that makes no sound:
/// the step the time display moves by; what VoiceOver reads of the time
/// display and the step, and what adjusting and the Actions rotor do; the
/// rotors for chapters, markers, and pauses; the buttons, which change only
/// when a title or what can act does; and Edit Audio… on a Library row.
@MainActor
final class PhoneAudioEditorTests: XCTestCase {

    // MARK: - The Step

    /// The three steps are the Mac's three skips, named by their lengths,
    /// and each moves by the Mac's own command.
    func testTheStepsAreTheMacsThreeSkips() {
        XCTAssertEqual(PhoneAudioEditorStep.allCases.map(\.seconds), [0.1, 1, 10])
        XCTAssertEqual(PhoneAudioEditorStep.allCases.map { $0.name }, ["0.1 seconds", "1 second", "10 seconds"])
        XCTAssertEqual(PhoneAudioEditorStep.allCases.map(\.back), [.editorSkipBackShort, .editorSkipBack, .editorSkipBackLong])
        XCTAssertEqual(PhoneAudioEditorStep.allCases.map(\.forward), [.editorSkipForwardShort, .editorSkipForward, .editorSkipForwardLong])
    }

    /// Adjusting the step stops at its ends, as an adjustable control does;
    /// a press goes round, so a touch reaches every step.
    func testAdjustingTheStepStopsAtItsEndsAndAPressGoesRound() {
        XCTAssertEqual(PhoneAudioEditorStep.short.shorter, .short)
        XCTAssertEqual(PhoneAudioEditorStep.short.longer, .skip)
        XCTAssertEqual(PhoneAudioEditorStep.skip.longer, .long)
        XCTAssertEqual(PhoneAudioEditorStep.long.longer, .long)
        XCTAssertEqual(PhoneAudioEditorStep.long.shorter, .skip)
        XCTAssertEqual(PhoneAudioEditorStep.short.afterPress, .skip)
        XCTAssertEqual(PhoneAudioEditorStep.skip.afterPress, .long)
        XCTAssertEqual(PhoneAudioEditorStep.long.afterPress, .short)
    }

    /// The step control reads its label, the step in words, and its hint,
    /// adjustable and a button.
    func testTheStepControlReadsItsStep() {
        let description = PhoneAudioEditorControls.step(.long)

        XCTAssertEqual(description.label, "Step")
        XCTAssertEqual(description.value, "10 seconds")
        XCTAssertEqual(description.hint, "Chooses how far Position moves.")
        XCTAssertEqual(description.traits, [.button, .adjustable])
        XCTAssertTrue(description.actions.isEmpty)
    }

    // MARK: - The Time Display

    /// The time display is labeled as the Mac's, valued with the cursor's
    /// time of the audio's length in words, drawn as a clock, adjustable,
    /// and a button that starts a media session, since a press plays.
    func testTheTimeDisplayReadsTheCursorsTimeInWords() async throws {
        let harness = try await openRamp(seconds: 10)
        harness.model.move(to: 2)

        let description = PhoneAudioEditorControls.time(of: harness.model)

        XCTAssertEqual(description.label, "Position")
        XCTAssertEqual(description.value, "2 seconds of 10 seconds")
        XCTAssertEqual(description.visibleTitle, "0:02 of 0:10")
        XCTAssertEqual(description.hint, "Plays or pauses. Moves back or forward by the step.")
        XCTAssertEqual(description.traits, [.button, .adjustable, .startsMediaSession])
    }

    /// Its Actions rotor holds the commands used most while moving, in the
    /// plan's order, under the Mac's names.
    func testTheTimeDisplaysActionsAreTheMacsCommands() async throws {
        let harness = try await openRamp(seconds: 10)

        let names = PhoneAudioEditorControls.time(of: harness.model).actions.map { $0.name }

        XCTAssertEqual(names, ["Play / Pause", "Mark In", "Mark Out", "Play Selection", "Cut", "Undo", "Add Marker"])
        XCTAssertEqual(names, PhoneAudioEditorControls.timeActions.map { $0.title })
    }

    /// An action on the rotor has its command's key to name only while the
    /// command can act (FR111): with nothing selected Cut and Play Selection
    /// have none, since their keys do nothing on the screen either.
    func testAnActionHasItsKeyOnlyWhileItCanAct() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        /// The commands whose keys the actions are named with now.
        func keyed() -> [ShortcutAction] {
            PhoneAudioEditorControls.time(of: model).actions.compactMap(\.shortcut)
        }

        XCTAssertEqual(keyed(), [.editorPlayPause, .editorMarkIn, .editorMarkOut, .editorUndo, .editorAddMarker])
        model.selectAll()
        XCTAssertEqual(keyed(), PhoneAudioEditorControls.timeActions)
    }

    /// Undo on the Actions rotor names what it would undo, as the Mac's
    /// button does, and picking an action runs the Mac's command.
    func testAnActionRunsTheMacsCommandAndUndoNamesItsEdit() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 2)

        PhoneAudioEditorControls.perform(.editor(.editorMarkIn, title: "Mark In", canAct: true), on: model)
        model.move(to: 4)
        PhoneAudioEditorControls.perform(.editor(.editorMarkOut, title: "Mark Out", canAct: true), on: model)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 2, end: 4))

        await model.cut()
        let undo = PhoneAudioEditorControls.time(of: model).actions.first { $0 == .editor(.editorUndo, title: $0.name, canAct: true) }
        XCTAssertEqual(undo?.name, "Undo Cut 2 Seconds")

        // An action that is not the editor's does nothing here.
        let before = model.cursor
        PhoneAudioEditorControls.perform(.whereAmIFullSummary, on: model)
        XCTAssertEqual(model.cursor, before)
    }

    /// Adjusting moves the cursor by the step, either way, and says nothing,
    /// since VoiceOver reads the new time; at either end it says it can go
    /// no further, in the Mac's words.
    func testAdjustingMovesByTheStepAndStopsAtEitherEnd() async throws {
        let harness = try await openRamp(seconds: 12)
        let model = harness.model
        let saidBefore = harness.announcements.sentences.count

        PhoneAudioEditorControls.adjust(model, by: .long, forward: true)
        XCTAssertEqual(model.cursor, 10, accuracy: 0.000_1)
        PhoneAudioEditorControls.adjust(model, by: .skip, forward: true)
        XCTAssertEqual(model.cursor, 11, accuracy: 0.000_1)
        PhoneAudioEditorControls.adjust(model, by: .short, forward: false)
        XCTAssertEqual(model.cursor, 10.9, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.count, saidBefore, "a step says nothing")
        XCTAssertEqual(PhoneAudioEditorControls.time(of: model).value, "10.9 seconds of 12 seconds")

        PhoneAudioEditorControls.adjust(model, by: .long, forward: true)
        PhoneAudioEditorControls.adjust(model, by: .long, forward: true)
        XCTAssertEqual(model.cursor, 12, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.atEnd)

        model.move(to: 0)
        PhoneAudioEditorControls.adjust(model, by: .skip, forward: false)
        XCTAssertEqual(model.cursor, 0)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.atStart)
    }

    // MARK: - The Rotors

    /// A rotor is offered only while the audio has something of its kind:
    /// none for plain audio, then each as markers, chapter markers, and
    /// pauses come, named by the Mac's headings.
    func testARotorIsOfferedOnlyWhileTheAudioHasSomethingOfItsKind() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        await setPauses([], in: model)
        XCTAssertEqual(PhoneAudioEditorRotor.offered(by: model), [])

        model.move(to: 3)
        model.addMarker()
        XCTAssertEqual(PhoneAudioEditorRotor.offered(by: model), [.markers])

        await model.insertChapter(titled: "Tide Tables")
        await setPauses([], in: model)
        XCTAssertEqual(PhoneAudioEditorRotor.offered(by: model), [.chapters, .markers])

        await setPauses([AudioEditorPause(start: 5, end: 6)], in: model)
        XCTAssertEqual(PhoneAudioEditorRotor.offered(by: model), [.chapters, .markers, .pauses])
        XCTAssertEqual(PhoneAudioEditorRotor.allCases.map { $0.name }, ["Chapter Markers", "Markers", "Pauses"])
        XCTAssertEqual(PhoneAudioEditorRotor.chapters.name, AudioEditorWording.chaptersHeading)
        XCTAssertEqual(PhoneAudioEditorRotor.markers.name, AudioEditorWording.markersHeading)
        XCTAssertEqual(PhoneAudioEditorRotor.pauses.name, AudioEditorWording.pausesHeading)
    }

    /// The Markers rotor lands on the next marker in time order and the one
    /// before, saying which as the Mac's Go To does, never on the marker the
    /// cursor is on, and moves nothing and says nothing past the last.
    func testTheMarkersRotorMovesFromMarkerToMarker() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        // Dropped out of time order: the rotor goes by time.
        model.move(to: 6)
        model.addMarker()
        model.move(to: 2)
        model.addMarker()
        model.move(to: 0)

        XCTAssertTrue(PhoneAudioEditorRotor.markers.move(model, forward: true))
        XCTAssertEqual(model.cursor, 2, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.marker(1, named: "", at: 2))
        XCTAssertTrue(PhoneAudioEditorRotor.markers.move(model, forward: true))
        XCTAssertEqual(model.cursor, 6, accuracy: 0.000_1)

        let said = harness.announcements.sentences.count
        XCTAssertFalse(PhoneAudioEditorRotor.markers.move(model, forward: true), "nothing after the last marker")
        XCTAssertEqual(model.cursor, 6, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.count, said, "a rotor with nothing that way says nothing")

        XCTAssertTrue(PhoneAudioEditorRotor.markers.move(model, forward: false))
        XCTAssertEqual(model.cursor, 2, accuracy: 0.000_1)
        XCTAssertFalse(PhoneAudioEditorRotor.markers.move(model, forward: false))
    }

    /// The Chapters rotor lands on chapter markers, and the Pauses rotor on
    /// where the sound after each pause begins, each said in the Mac's words.
    func testTheChaptersAndPausesRotorsLandWhereTheMacsCommandsDo() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 4)
        await model.insertChapter(titled: "Tide Tables")
        await setPauses([AudioEditorPause(start: 1, end: 1.5), AudioEditorPause(start: 7, end: 8)], in: model)
        model.move(to: 0)

        XCTAssertEqual(PhoneAudioEditorRotor.chapters.target(in: model, forward: true), .chapter(0))
        XCTAssertNil(PhoneAudioEditorRotor.chapters.target(in: model, forward: false))
        XCTAssertTrue(PhoneAudioEditorRotor.chapters.move(model, forward: true))
        XCTAssertEqual(model.cursor, 4, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.chapter(number: 1, title: "Tide Tables", at: 4))
        XCTAssertNil(PhoneAudioEditorRotor.chapters.target(in: model, forward: true), "the chapter the cursor is on is not landed on again")

        XCTAssertTrue(PhoneAudioEditorRotor.pauses.move(model, forward: true))
        XCTAssertEqual(model.cursor, 8, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.afterPause(AudioEditorPause(start: 7, end: 8)))
        XCTAssertTrue(PhoneAudioEditorRotor.pauses.move(model, forward: false))
        XCTAssertEqual(model.cursor, 1.5, accuracy: 0.000_1)
    }

    /// Gives `model` the pauses `pauses` as found, once the measurement of
    /// its levels under way has ended, so that measurement can't replace
    /// them afterwards: the tests choose their pauses.
    private func setPauses(_ pauses: [AudioEditorPause], in model: AudioEditorModel) async {
        await model.measuring?.value
        model.pauses = pauses
        model.pauseSearch = .found
    }

    // MARK: - The Buttons

    /// The buttons are the Mac's commands under the Mac's four headings, in
    /// the Mac's order, every one of them, Punch In too; each hint says what
    /// the command does and names no key.
    func testTheButtonsAreTheMacsCommandsUnderItsHeadings() async throws {
        let harness = try await openRamp(seconds: 10)

        let groups = PhoneAudioEditorButtons.groups(for: harness.model)

        XCTAssertEqual(groups.map(\.heading), ["Listen and Move", "Select and Mark", "Edit", "Save and Export"])
        XCTAssertEqual(groups.map(\.heading), AudioEditorView.groups.map(\.heading))
        let offered = groups.flatMap(\.buttons).map(\.action)
        let macs = AudioEditorView.groups.flatMap(\.actions)
        XCTAssertEqual(offered, macs)
        XCTAssertEqual(offered.count, 41, "the Mac's window has 41 commands")
        XCTAssertTrue(offered.contains(.editorPunchIn))
        for button in groups.flatMap(\.buttons) {
            XCTAssertEqual(button.title, harness.model.title(for: button.action))
            XCTAssertFalse(button.hint.isEmpty, "\(button.action.rawValue) has no hint")
            XCTAssertFalse(button.hint.contains("hortcut"), "\(button.action.rawValue)'s hint names a key: \(button.hint)")
        }
        let play = try XCTUnwrap(groups.first?.buttons.first)
        XCTAssertEqual(play.hint, AudioEditorWording.explanation(of: .editorPlayPause))
    }

    /// A group's buttons are laid out in rows made at once, in order, the
    /// last row holding what is left, and one to a row at the large sizes.
    func testAGroupsButtonsAreInRowsInOrder() async throws {
        let harness = try await openRamp(seconds: 2)
        let groups = PhoneAudioEditorButtons.groups(for: harness.model)
        let edit = try XCTUnwrap(groups.first { $0.heading == CommonWording.edit })
        let file = try XCTUnwrap(groups.last)

        XCTAssertEqual(edit.rows(of: 2).map(\.count), [2, 2, 2, 2, 2])
        XCTAssertEqual(edit.rows(of: 2).flatMap { $0 }, edit.buttons)
        XCTAssertEqual(file.rows(of: 3).map(\.count), [3, 1])
        XCTAssertEqual(file.rows(of: 1).map(\.count), [1, 1, 1, 1])
        XCTAssertEqual(file.rows(of: 0).flatMap { $0 }, file.buttons, "no columns is one column, never a trap")
        let empty = PhoneAudioEditorButtonGroup(heading: "", buttons: [])
        XCTAssertTrue(empty.rows(of: 2).isEmpty)
    }

    /// The screen's buttons change only when a title or what can act does:
    /// never as the cursor moves, so the list under VoiceOver's focus is not
    /// redrawn while the audio plays; a selection made lets Cut act.
    func testTheScreensButtonsChangeOnlyWhenATitleOrWhatCanActDoes() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        let screen = PhoneAudioEditorScreen(model: model)
        var published = 0
        let watching = screen.$groups.dropFirst().sink { _ in published += 1 }
        defer { watching.cancel() }
        /// The Cut button, as the screen has it now.
        func cut() -> PhoneAudioEditorButton? {
            screen.groups.flatMap(\.buttons).first { $0.action == .editorCut }
        }
        XCTAssertEqual(cut()?.isEnabled, false)

        model.move(to: 3)
        screen.refresh()
        model.move(to: 5)
        screen.refresh()
        XCTAssertEqual(published, 0, "a move of the cursor redrew the buttons")

        model.markIn()
        model.move(to: 7)
        model.markOut()
        screen.refresh()
        XCTAssertEqual(published, 1)
        XCTAssertEqual(cut()?.isEnabled, true)
    }

    /// The screen follows the model by itself, a turn after it changes.
    func testTheScreenFollowsTheModelByItself() async throws {
        let harness = try await openRamp(seconds: 10)
        let screen = PhoneAudioEditorScreen(model: harness.model)
        harness.model.selectAll()

        let followed = await eventually {
            screen.groups.flatMap(\.buttons).first { $0.action == .editorCut }?.isEnabled == true
        }
        XCTAssertTrue(followed, "the screen's Cut stayed dimmed after Select All")
    }

    // MARK: - Export (Phase E2)

    /// An export into a folder writes a new file named for the book, and
    /// never over a file already there: the next free number goes before the
    /// extension.
    func testAnExportIntoAFolderNeverReplacesAFile() {
        let folder = URL(fileURLWithPath: "/Users/reader/Exports", isDirectory: true)
        var there: Set<String> = []
        /// The destination for "Harbour Survey.m4a" with the files in `there`.
        func destination() -> String {
            AudioEditorExportDestination.file(named: "Harbour Survey.m4a", in: folder) { there.contains($0.lastPathComponent) }.lastPathComponent
        }

        XCTAssertEqual(destination(), "Harbour Survey.m4a")
        there = ["Harbour Survey.m4a"]
        XCTAssertEqual(destination(), "Harbour Survey 2.m4a")
        there = ["Harbour Survey.m4a", "Harbour Survey 2.m4a", "Harbour Survey 3.m4a"]
        XCTAssertEqual(destination(), "Harbour Survey 4.m4a")
        XCTAssertEqual(
            AudioEditorExportDestination.file(named: "Harbour Survey.m4a", in: folder) { _ in false }.deletingLastPathComponent().path,
            folder.path
        )
        // A name with no extension is numbered at its end.
        XCTAssertEqual(
            AudioEditorExportDestination.file(named: "Notes", in: folder) { $0.lastPathComponent == "Notes" }.lastPathComponent,
            "Notes 2"
        )
        // A folder that answers yes to everything still ends the search, with a name of its own.
        let last = AudioEditorExportDestination.file(named: "Harbour Survey.m4a", in: folder) { _ in true }
        XCTAssertTrue(last.lastPathComponent.hasPrefix("Harbour Survey "))
        XCTAssertEqual(last.pathExtension, "m4a")
    }

    /// The editor's Export writes the edited audio into the folder chosen,
    /// under the free name, and says so; the book's own file is unchanged.
    func testExportWritesTheEditedAudioIntoTheFolder() async throws {
        let harness = try await openRamp(seconds: 2)
        let model = harness.model
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-editor-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let format = try XCTUnwrap(model.session.exportFormats.first { $0 == .wav } ?? model.session.exportFormats.first)
        let name = model.exportFileName(for: format)
        try Data("already here".utf8).write(to: folder.appendingPathComponent(name))

        let url = AudioEditorExportDestination.file(named: name, in: folder)
        await model.export(as: format, to: url)

        XCTAssertNotEqual(url.lastPathComponent, name, "the export would have replaced a file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), Data("already here".utf8))
        let said = try XCTUnwrap(harness.announcements.sentences.last)
        XCTAssertTrue(said.hasPrefix(AudioEditorWording.exported(file: url.lastPathComponent)), said)
        XCTAssertNil(model.sheet)
    }

    /// A sync can take the name between the folder pick and the export
    /// task. A refused export must write neither the audio nor its labels.
    func testAnArrivalAfterPickingTheFolderKeepsItsRecording() async throws {
        let harness = try await openRamp(seconds: 2)
        let model = harness.model
        let folder = try makeSandboxDirectory("editor-arrival")
        model.addMarker()
        model.exportsLabels = true
        await model.session.markersKept()
        let record = AudioEditPackage.historyURL(in: harness.fixture.package)
        let before = try Data(contentsOf: record)
        let chosen = AudioEditorExportDestination.file(named: model.exportFileName(for: .wav), in: folder)
        let incoming = Data("Arrived from another device".utf8)
        try incoming.write(to: chosen, options: .withoutOverwriting)

        await model.export(as: .wav, to: chosen)

        XCTAssertEqual(try Data(contentsOf: chosen), incoming)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [chosen.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: record), before)
        XCTAssertEqual(model.markers.count, 1)
        XCTAssertTrue(model.lastMessage.hasPrefix("The audio couldn't be exported."))
        XCTAssertEqual(harness.announcements.sentences.last, model.lastMessage)
        XCTAssertNil(model.sheet)
    }

    // MARK: - The Count-In (Phase E3)

    /// The count-in's tone is a WAVE file made in the app: 16-bit mono
    /// linear PCM of the length and rate it says, beginning and ending at
    /// silence so it does not click, and never louder than its peak.
    func testTheCountInToneIsAShortQuietWaveFile() throws {
        let samples = PhoneCountInTone.samples
        XCTAssertEqual(samples.count, Int(PhoneCountInTone.duration * Double(PhoneCountInTone.sampleRate)))
        XCTAssertEqual(samples.first, 0)
        XCTAssertEqual(samples.last, 0)
        let loudest = try XCTUnwrap(samples.map { abs(Int($0)) }.max())
        XCTAssertLessThanOrEqual(Double(loudest), PhoneCountInTone.peak * Double(Int16.max) + 1)
        XCTAssertGreaterThan(Double(loudest), PhoneCountInTone.peak * Double(Int16.max) * 0.9, "the tone never reaches its level")

        let file = PhoneCountInTone.waveFile
        XCTAssertEqual(file.count, 44 + samples.count * 2)
        XCTAssertEqual(String(decoding: file.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: file.subdata(in: 8..<16), as: UTF8.self), "WAVEfmt ")
        XCTAssertEqual(String(decoding: file.subdata(in: 36..<40), as: UTF8.self), "data")
        /// The little-endian number in `range` of the file.
        func number(_ range: Range<Int>) -> Int {
            file.subdata(in: range).reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        XCTAssertEqual(number(4..<8), file.count - 8)
        XCTAssertEqual(number(20..<22), 1, "linear PCM")
        XCTAssertEqual(number(22..<24), 1, "one channel")
        XCTAssertEqual(number(24..<28), PhoneCountInTone.sampleRate)
        XCTAssertEqual(number(34..<36), 16)
        XCTAssertEqual(number(40..<44), samples.count * 2)
    }

    /// The count-in waits for the sentence said last: a report that it
    /// finished, or one iOS did not name, ends the wait; an older
    /// sentence's report does not.
    func testTheCountInWaitsForTheSentenceSaidLast() {
        var watch = PhoneSpokenSentenceWatch()
        XCTAssertTrue(watch.isSpoken, "nothing said is nothing to wait for")

        watch.said("Paused at 2 seconds.")
        watch.said("Recording at 2 seconds, after the beep.")
        XCTAssertFalse(watch.isSpoken)
        watch.finished("Paused at 2 seconds.")
        XCTAssertFalse(watch.isSpoken, "an older sentence's end ended the wait")
        watch.finished("Recording at 2 seconds, after the beep.")
        XCTAssertTrue(watch.isSpoken)

        watch.said("Recording at 4 seconds, after the beep.")
        watch.finished(nil)
        XCTAssertTrue(watch.isSpoken)
        // A report with nothing waiting changes nothing.
        watch.finished("anything")
        XCTAssertTrue(watch.isSpoken)
    }

    // MARK: - The Library's Row

    /// An audiobook kept in a package of its own offers Edit Audio…, the
    /// Mac's command, after Export…; a text book and a feed's episode don't.
    func testAnAudiobooksRowOffersEditAudioAfterExport() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)

        let commands = PhoneLibraryOffer.bookCommands(
            for: fixture.book, isInReadingList: false, moves: nil, removal: PhoneLibraryFixture.phoneRemoval
        )

        // Transcribe Audio… follows it, as on the Mac's row (DR27).
        XCTAssertEqual(commands.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .editAudio, .transcribe, .setPassword, .remove])
        XCTAssertEqual(commands.first { $0.action == .editAudio }?.title, "Edit Audio…")
        XCTAssertEqual(commands.first { $0.action == .editAudio }?.title, LibraryAudioCommand.editAudio(fixture.book).title)

        let textBook = PhoneLibraryOffer.bookCommands(
            for: PhoneLibraryFixture.book("Dune"), isInReadingList: false, moves: nil, removal: PhoneLibraryFixture.phoneRemoval
        )
        XCTAssertFalse(textBook.contains { $0.action == .editAudio })

        var episode = fixture.book
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode-1")
        XCTAssertFalse(LibraryAudioCommand.isAudioEditable(episode))
        let episodeCommands = PhoneLibraryOffer.bookCommands(
            for: episode, isInReadingList: false, moves: nil, removal: PhoneLibraryFixture.phoneRemoval
        )
        XCTAssertFalse(episodeCommands.contains { $0.action == .editAudio })
    }

    // MARK: - The Reader's Book Actions

    /// The reader's Book Actions menu offers Edit Audio… (FR61) for exactly
    /// the books whose Library row offers it, under the same name: an
    /// audiobook in a package of its own, and neither a text book nor a
    /// feed's episode. One rule decides both (`LibraryAudioCommand
    /// .isAudioEditable`), so the two can never disagree.
    func testTheReadersBookActionsOfferEditAudioAsTheRowDoes() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        var episode = fixture.book
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode-1")
        let textBook = PhoneLibraryFixture.book("Dune")

        // The transcript commands follow it, in the Mac's Book menu's order (DR27).
        XCTAssertEqual(PhoneBookActionCommand.commands(for: fixture.book), [.editAudio, .transcribe, .attachTranscript])
        XCTAssertEqual(PhoneBookActionCommand.commands(for: textBook), [.goToSpokenPassage], "a text book has a spoken passage to go to")
        XCTAssertEqual(PhoneBookActionCommand.editAudio.title, "Edit Audio…")
        XCTAssertEqual(PhoneBookActionCommand.editAudio.title, LibraryAudioCommand.editAudio(fixture.book).title)
        XCTAssertFalse(PhoneBookActionCommand.commands(for: episode).contains(.editAudio), "a feed's episode is not edited")
        XCTAssertFalse(PhoneBookActionCommand.commands(for: textBook).contains(.editAudio), "a text book has no audio to edit")

        // The menu and the row agree for every one of them.
        for book in [fixture.book, episode, textBook] {
            let row = PhoneLibraryOffer.bookCommands(
                for: book, isInReadingList: false, moves: nil, removal: PhoneLibraryFixture.phoneRemoval
            )
            XCTAssertEqual(
                PhoneBookActionCommand.editAudio.isOffered(for: book),
                row.contains { $0.action == .editAudio },
                book.title
            )
        }
    }

    /// Describe Pictures… keeps its place in the menu, last, by the rule the
    /// Mac's Book menu offers it by; no book is offered both commands, and
    /// every command of the menu has a name.
    func testTheReadersBookActionsKeepDescribePictures() throws {
        var pictureBook = PhoneLibraryFixture.book("Dune")
        pictureBook.format = .epub
        pictureBook.tmbDirectoryName = "Dune.tmb"
        XCTAssertEqual(LibraryViewModel.canDescribePictures(of: pictureBook), !pictureBook.isLockedForDisplay)
        XCTAssertEqual(
            PhoneBookActionCommand.commands(for: pictureBook),
            [.goToSpokenPassage] + (LibraryViewModel.canDescribePictures(of: pictureBook) ? [.describePictures] : [])
        )
        XCTAssertEqual(PhoneBookActionCommand.describePictures.title, PictureWording.describeCommand)
        XCTAssertEqual(PhoneBookActionCommand.goToSpokenPassage.title, "Go to Spoken Passage")
        XCTAssertEqual(PhoneBookActionCommand.goToSpokenPassage.title, ShortcutAction.goToSpokenPassage.title)
        XCTAssertEqual(
            PhoneBookActionCommand.allCases,
            [.goToSpokenPassage, .editAudio, .transcribe, .retranscribe, .attachTranscript, .cleanUpTranscript, .deleteTranscript,
             .describePictures, .moveToLibrary, .reloadFromWeb],
            "Go to Spoken Passage first, then Edit Audio… and the transcript commands (DR27), and then the Mac's order: Describe Pictures…, Move to Library… (FR101), Reload from Web (FR69)"
        )
        XCTAssertEqual(PhoneBookActionCommand.commands(for: PhoneLibraryFixture.book("Emma")), [.goToSpokenPassage])
    }
}
