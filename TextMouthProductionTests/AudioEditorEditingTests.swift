import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Editing in the audio editor (FR04), on generated audio through the real
/// edit session, with a player that makes no sound and a recorder that
/// needs no microphone: Cut, Copy, and Paste, each landing on its exact
/// sample, a Paste right after a Cut making one move; Trim to Selection,
/// undone as one; silence and chapter markers through their sheets'
/// answers; Undo and Redo, named as the Edit menu names them; markers
/// following the sound; a filter previewed, then applied; and punch-ins
/// that replace the selection or insert at the cursor, or are discarded.
@MainActor
final class AudioEditorEditingTests: XCTestCase {

    // MARK: - The Time Map

    /// Times follow a cut, a trim, an insertion, a replacement, and a filter
    /// as chapter markers do, and back through an undo.
    func testTimesFollowAnEditAndComeBackThroughItsUndo() {
        let cut = AudioEdit.cut(AudioTimeRange(start: 2, end: 4))
        XCTAssertEqual(AudioEditorTimeMap.forward(1, through: cut, before: 10, after: 8), 1)
        XCTAssertEqual(AudioEditorTimeMap.forward(3, through: cut, before: 10, after: 8), 2)
        XCTAssertEqual(AudioEditorTimeMap.forward(6, through: cut, before: 10, after: 8), 4)
        XCTAssertEqual(AudioEditorTimeMap.backward(4, through: cut, before: 10, after: 8), 6)
        XCTAssertEqual(AudioEditorTimeMap.backward(2, through: cut, before: 10, after: 8), 2, "the cut point stays before the sound put back")

        XCTAssertEqual(AudioEditorTimeMap.forward(3, through: .trimStart(to: 2), before: 10, after: 8), 1)
        XCTAssertEqual(AudioEditorTimeMap.forward(1, through: .trimStart(to: 2), before: 10, after: 8), 0)
        XCTAssertEqual(AudioEditorTimeMap.forward(9, through: .trimEnd(at: 7), before: 10, after: 7), 7)
        XCTAssertEqual(AudioEditorTimeMap.backward(1, through: .trimStart(to: 2), before: 10, after: 8), 3)

        let silence = AudioEdit.insertSilence(at: 5, duration: 1.5)
        XCTAssertEqual(AudioEditorTimeMap.forward(5, through: silence, before: 10, after: 11.5), 5, "a time where sound goes in stays before it")
        XCTAssertEqual(AudioEditorTimeMap.forward(6, through: silence, before: 10, after: 11.5), 7.5)
        XCTAssertEqual(AudioEditorTimeMap.backward(6, through: silence, before: 10, after: 11.5), 5)
        XCTAssertEqual(AudioEditorTimeMap.backward(8, through: silence, before: 10, after: 11.5), 6.5)

        let replace = AudioEdit.replace(AudioTimeRange(start: 2, end: 4), with: AudioEditTake(file: "take", range: AudioTimeRange(start: 0, end: 4)))
        XCTAssertEqual(AudioEditorTimeMap.forward(3, through: replace, before: 10, after: 12), 4, "inside goes to the same proportion")
        XCTAssertEqual(AudioEditorTimeMap.forward(5, through: replace, before: 10, after: 12), 7)
        XCTAssertEqual(AudioEditorTimeMap.backward(4, through: replace, before: 10, after: 12), 3)

        let filter = AudioEdit.filter(chain: "atempo=2", range: nil)
        XCTAssertEqual(AudioEditorTimeMap.forward(8, through: filter, before: 10, after: 5), 4)
        XCTAssertEqual(AudioEditorTimeMap.backward(4, through: filter, before: 10, after: 5), 8)
        XCTAssertEqual(AudioEditorTimeMap.forward(3, through: .setChapter(at: 1, title: "Quay"), before: 10, after: 10), 3)
    }

    /// A move carries the times inside it with it, closes up behind it, and
    /// opens up where it lands, either way; its undo puts every time back.
    func testTimesFollowAMoveEitherWayAndBack() {
        let later = AudioEdit.move(AudioTimeRange(start: 2, end: 4), to: 8)
        for (before, after) in [(1.0, 1.0), (3.0, 7.0), (5.0, 3.0), (8.0, 6.0), (9.0, 9.0)] {
            XCTAssertEqual(AudioEditorTimeMap.forward(before, through: later, before: 10, after: 10), after, "\(before)")
            if before != 8 {
                XCTAssertEqual(AudioEditorTimeMap.backward(after, through: later, before: 10, after: 10), before, "back from \(after)")
            }
        }
        let earlier = AudioEdit.move(AudioTimeRange(start: 6, end: 8), to: 2)
        for (before, after) in [(1.0, 1.0), (2.0, 2.0), (3.0, 5.0), (7.0, 3.0), (9.0, 9.0)] {
            XCTAssertEqual(AudioEditorTimeMap.forward(before, through: earlier, before: 10, after: 10), after, "\(before)")
            if before != 2 {
                XCTAssertEqual(AudioEditorTimeMap.backward(after, through: earlier, before: 10, after: 10), before, "back from \(after)")
            }
        }
        XCTAssertEqual(AudioEditorTimeMap.place(of: later), 2)
        XCTAssertEqual(AudioEditorTimeMap.place(of: .trimEnd(at: 7)), 7)
    }

    // MARK: - The Engine's Insertion

    /// An insertion is recorded, read back from edits.json, named, and laid
    /// into the timeline as sound from its take, a marker at its place
    /// staying before it.
    func testAnInsertionIsATakeLaidInAtItsPlace() throws {
        let insert = AudioEdit.insert(at: 1, with: AudioEditTake(file: "audioEdits/takes/clip.caf", range: AudioTimeRange(start: 0, end: 0.5)))
        let data = try JSONEncoder().encode(insert)
        XCTAssertEqual(try JSONDecoder().decode(AudioEdit.self, from: data), insert)
        XCTAssertEqual(AudioEditWording.actionName(insert), "Insert 0.5 Seconds of Audio")
        XCTAssertEqual(insert.take?.file, "audioEdits/takes/clip.caf")

        var timeline = AudioEditTimeline(sampleRate: 8_000, baseFrames: 16_000, chapters: [.init(frame: 8_000, title: "Locks")])
        try timeline.applyRearranging(insert)
        XCTAssertEqual(timeline.length, 20_000)
        XCTAssertEqual(timeline.segments.map(\.length), [8_000, 4_000, 8_000])
        XCTAssertEqual(timeline.segments[checked: 1]?.source, .take("audioEdits/takes/clip.caf"))
        XCTAssertEqual(timeline.chapters.map(\.frame), [8_000], "the marker at the place stayed before the new sound")
        XCTAssertThrowsError(try timeline.applyRearranging(.insert(at: 5, with: AudioEditTake(file: "t", range: AudioTimeRange(start: 0, end: 1)))))
    }

    // MARK: - Cut, Copy, and Paste

    /// Cut removes the selection to the sample, says the new length, and
    /// keeps it for Paste; Undo puts it back and says so; Redo cuts again.
    func testCutUndoAndRedo() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 2, end: 4))

        await model.cut()
        XCTAssertEqual(model.duration, 8, accuracy: 0.000_1)
        XCTAssertEqual(model.cursor, 2)
        XCTAssertNil(model.selection)
        XCTAssertEqual(harness.announcements.sentences.last, "Cut 2 seconds. Now 8 seconds long.")
        XCTAssertEqual(model.undoName, "Cut 2 Seconds")
        XCTAssertEqual(model.title(for: .editorUndo), "Undo Cut 2 Seconds")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 15_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 15_999)))
        XCTAssertEqual(samples[checked: 16_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 32_000)))
        XCTAssertNotNil(model.clip?.file)
        XCTAssertEqual(harness.player.loadedFrames.last, 64_000, "the preview wasn't reloaded with the cut")

        await model.undo()
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertEqual(model.cursor, 2)
        XCTAssertEqual(harness.announcements.sentences.last, "Undid Cut 2 Seconds. Now 10 seconds long.")
        XCTAssertEqual(model.redoName, "Cut 2 Seconds")
        await model.redo()
        XCTAssertEqual(model.duration, 8, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Redid Cut 2 Seconds. Now 8 seconds long.")
        await model.redo()
        XCTAssertEqual(harness.announcements.sentences.last, "There's nothing to redo.")
    }

    /// Copy keeps the selection, and Paste puts a copy at the cursor, every
    /// sample in place, as one edit named for the audio it inserted.
    func testCopyAndPasteAtTheCursor() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        await model.paste()
        XCTAssertEqual(harness.announcements.sentences.last, "Nothing has been cut or copied.")
        model.select(AudioTimeRange(start: 1, end: 2))
        await model.copy()
        XCTAssertEqual(harness.announcements.sentences.last, "Copied 1 second.")
        model.clearSelection()
        model.move(to: 5)

        await model.paste()
        XCTAssertEqual(model.duration, 11, accuracy: 0.000_1)
        XCTAssertEqual(model.cursor, 6, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Pasted 1 second. Now 11 seconds long.")
        XCTAssertEqual(model.undoName, "Insert 1 Second of Audio")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 39_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 39_999)))
        XCTAssertEqual(samples[checked: 40_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 8_000)))
        XCTAssertEqual(samples[checked: 47_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 15_999)))
        XCTAssertEqual(samples[checked: 48_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 40_000)))
    }

    /// On a disk with less free than the reserve the editor keeps nothing
    /// for Paste and says why, whatever disk the test itself runs on.
    func testCopyOnAFullDiskKeepsNoClipAndSaysSo() async throws {
        let book = try AudioEditorTestBook.ramp(seconds: 10, for: self)
        let harness = try await EditorHarness.open(book, for: self, freeSpace: AudioEditorClip.reserve)
        let model = harness.model
        addTeardownBlock { @MainActor in model.windowClosed() }
        model.select(AudioTimeRange(start: 1, end: 2))
        await model.copy()
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.diskTooFullToKeepClip)
        XCTAssertNil(model.clip, "a clip was kept on a full disk")
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
    }

    /// A Paste over a selection replaces it with the audio copied.
    func testPasteOverASelectionReplacesIt() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 1, end: 2))
        await model.copy()
        model.select(AudioTimeRange(start: 6, end: 9))

        await model.paste()
        XCTAssertEqual(model.duration, 8, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Pasted 1 second over 3 seconds. Now 8 seconds long.")
        XCTAssertEqual(model.undoName, "Replace 3 Seconds")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 48_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 8_000)))
        XCTAssertEqual(samples[checked: 56_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 72_000)))
    }

    /// A Paste right after a Cut moves the audio cut, as one edit undone in
    /// one, every sample in place; at the cut's own place it puts the audio
    /// back, the cut left to redo.
    func testAPasteRightAfterACutMovesTheAudio() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        model.addMarker()
        model.select(AudioTimeRange(start: 2, end: 4))
        await model.cut()
        model.move(to: 6)

        await model.paste()
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertEqual(model.undoName, "Move 2 Seconds")
        XCTAssertEqual(harness.announcements.sentences.last, "Moved 2 seconds to 6 seconds.")
        XCTAssertEqual(model.cursor, 8, accuracy: 0.000_1)
        XCTAssertEqual(model.markers.map(\.time), [7], "the marker stays in the middle of the moved sound")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 16_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 32_000)))
        XCTAssertEqual(samples[checked: 48_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 16_000)))
        XCTAssertEqual(samples[checked: 64_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 64_000)))
        await model.undo()
        XCTAssertFalse(model.session.canUndo, "the move and the cut took two undos")
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertEqual(model.markers.map(\.time), [3])

        model.move(to: 4)
        model.addMarker()
        model.select(AudioTimeRange(start: 3, end: 5))
        await model.cut()
        await model.paste()
        XCTAssertEqual(harness.announcements.sentences.last, "Pasted 2 seconds back where they were cut.")
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertTrue(model.session.canRedo)
        XCTAssertNil(model.clip?.cut, "a second Paste would move nothing")
        XCTAssertEqual(model.markers.map(\.time), [3, 4], "Paste in place restores each marker separately")
    }

    /// A hair past the cut's own place, where a step on and one back can
    /// leave the cursor, is that place too: a Paste there puts the audio back
    /// and hands it to the player, and is no move to where the audio already
    /// is, which would be refused (B181).
    func testAPasteAHairPastTheCutPutsTheAudioBack() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        for place in [3.000_01, 2.999_99] {
            model.select(AudioTimeRange(start: 3, end: 5))
            await model.cut()
            model.move(to: place)
            await model.paste()
            XCTAssertEqual(harness.announcements.sentences.last, "Pasted 2 seconds back where they were cut.", "\(place)")
            XCTAssertEqual(model.duration, 10, accuracy: 0.000_1, "\(place)")
            XCTAssertEqual(harness.player.loadedFrames.last, 80_000, "the player kept the audio without what was put back")
            XCTAssertFalse(model.session.canUndo, "\(place)")
        }
    }

    /// Cut refuses a selection of all the audio, as Trim to Selection does,
    /// before anything is kept for Paste: nothing is cut, and the selection
    /// stays. It is said in the interface's language (B181).
    func testCutRefusesAllOfTheAudio() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.selectAll()
        await model.cut()
        XCTAssertEqual(harness.announcements.sentences.last, "A cut can't remove all of the audio.")
        XCTAssertNil(model.clip)
        XCTAssertFalse(FileManager.default.fileExists(atPath: model.clipFolder.path), "audio was rendered for a cut never made")
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertFalse(model.session.canUndo)
        XCTAssertNotNil(model.selection)
        XCTAssertFalse(model.isWorking)
        XCTAssertEqual(
            InterfaceLanguage.withScope(language: "es", region: "ES") { AudioEditorWording.cutIsEverything },
            "No se puede cortar todo el audio."
        )

        // Less at either end than an edit can tell is no audio left either.
        model.select(AudioTimeRange(start: 0.000_2, end: 9.999_8))
        await model.cut()
        XCTAssertEqual(harness.announcements.sentences.last, "A cut can't remove all of the audio.")
        XCTAssertFalse(model.session.canUndo)

        // A cut that leaves audio on one side alone is made, whichever side.
        for range in [AudioTimeRange(start: 0, end: 9.9), AudioTimeRange(start: 0.1, end: 10)] {
            model.select(range)
            await model.cut()
            XCTAssertEqual(model.duration, 0.1, accuracy: 0.000_1, "\(range)")
            await model.undo()
            XCTAssertEqual(model.duration, 10, accuracy: 0.000_1, "\(range)")
        }
    }

    /// A command that couldn't be carried out is said in the listener's own
    /// words, and noted in the debug log with the reason those leave out,
    /// which names no file (B181).
    func testWhatACommandCouldntDoIsSaidAndNoted() async throws {
        let harness = try await openRamp(seconds: 10)
        let misfit = AudioEditError.editDoesNotFit("That time is after the end of the audio, at 10.0 seconds.")
        let lines = logLines(in: .debug) { harness.model.announceFailure(misfit) }
        XCTAssertEqual(harness.announcements.sentences.last, "An edit doesn't fit the audio.")
        XCTAssertEqual(harness.model.lastMessage, "An edit doesn't fit the audio.")
        let noted = "AUDIO_EDITOR: Harbour Survey: a command couldn't be carried out "
            + "(editDoesNotFit: That time is after the end of the audio, at 10.0 seconds.)"
        XCTAssertEqual(lines.filter { $0.contains(noted) }.count, 1, "\(lines)")
    }

    // MARK: - Trim, Silence, and Chapter Markers

    /// Trim to Selection keeps only the selection, as one step Undo and
    /// Redo name and take as one.
    func testTrimToSelectionIsOneStep() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 2, end: 7))

        await model.trimToSelection()
        XCTAssertEqual(model.duration, 5, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Trimmed to the selection: 5 seconds kept.")
        XCTAssertEqual(model.undoName, "Trim to Selection")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples.first.map(AudioTestFixtures.rampSample), .some(.frame(.book, 16_000)))
        XCTAssertEqual(samples.count, 40_000)

        await model.undo()
        XCTAssertEqual(model.duration, 10, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Undid Trim to Selection. Now 10 seconds long.")
        XCTAssertEqual(model.redoName, "Trim to Selection")
        await model.redo()
        XCTAssertEqual(model.duration, 5, accuracy: 0.000_1)

        model.select(AudioTimeRange(start: 0, end: 5))
        await model.trimToSelection()
        XCTAssertEqual(harness.announcements.sentences.last, "The selection is all the audio; nothing to trim.")
    }

    /// Insert Silence takes a length typed in its sheet, refusing none at
    /// all, and inserts it at the cursor, which goes past it.
    func testInsertSilenceTakesALengthTyped() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 4)
        model.perform(.editorInsertSilence)
        XCTAssertEqual(model.prompt, .insertSilence)
        XCTAssertEqual(model.initialText(for: .insertSilence), "1")
        // In the digits the sheet writes its examples with (B94).
        XCTAssertEqual(InterfaceLanguage.withScope(language: "ar", region: "EG") { model.initialText(for: .insertSilence) }, "١")
        XCTAssertEqual(model.answer(.insertSilence, with: "0"), "Silence must be longer than zero.")
        // Less than one sample, at 8,000 a second, is no silence either (B181).
        XCTAssertEqual(model.answer(.insertSilence, with: "0.00005"), "Silence must be longer than zero.")
        XCTAssertEqual(model.answer(.insertSilence, with: "48:00:00"), "Silence can last at most a day.")

        XCTAssertNil(model.answer(.insertSilence, with: "1.5"))
        XCTAssertNil(model.sheet)
        let inserted = await eventually { abs(model.duration - 11.5) < 0.000_1 && !model.isWorking }
        XCTAssertTrue(inserted, "the silence was never inserted")
        XCTAssertEqual(model.cursor, 5.5, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Inserted 1.5 seconds of silence. Now 11.5 seconds long.")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 32_000].map(AudioTestFixtures.rampSample), .some(.silence))
        XCTAssertEqual(samples[checked: 44_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 32_000)))
    }

    /// Insert Chapter Marker offers the next chapter's number, refuses a
    /// blank title, and sets the marker; its row renames and removes it,
    /// each an edit Undo takes back.
    func testChapterMarkersAreSetRenamedAndRemoved() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        XCTAssertEqual(model.initialText(for: .insertChapter), "Chapter 1")
        XCTAssertEqual(model.answer(.insertChapter, with: "  "), "A chapter marker needs a title.")
        await model.insertChapter(titled: "Quay")
        XCTAssertEqual(model.chapters.map(\.title), ["Quay"])
        XCTAssertEqual(harness.announcements.sentences.last, "Chapter marker “Quay” set at 3 seconds.")
        XCTAssertEqual(model.initialText(for: .insertChapter), "Quay", "a marker at the cursor is offered for renaming")
        model.move(to: 6)
        XCTAssertEqual(model.initialText(for: .insertChapter), "Chapter 2")

        await model.renameChapter(at: 3, to: "Harbour")
        XCTAssertEqual(model.chapters.map(\.title), ["Harbour"])
        XCTAssertEqual(harness.announcements.sentences.last, "Chapter marker renamed “Harbour”.")
        await model.removeChapter(at: 3, titled: "Harbour")
        XCTAssertTrue(model.chapters.isEmpty)
        XCTAssertEqual(harness.announcements.sentences.last, "Chapter marker “Harbour” removed.")
        XCTAssertEqual(model.undoName, "Remove Chapter Marker")
        await model.undo()
        XCTAssertEqual(model.chapters.map(\.title), ["Harbour"])
    }

    /// Where the audio ends there is no sound for a chapter. Insert Chapter
    /// Marker says so before it asks for a title (B181).
    func testAChapterMarkerIsRefusedAtTheVeryEnd() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.goToEnd()
        model.perform(.editorInsertChapter)
        XCTAssertNil(model.sheet, "a title was asked for that no marker could take")
        XCTAssertEqual(harness.announcements.sentences.last, "A chapter marker can't be at the very end of the audio.")
        InterfaceLanguage.withScope(language: "de", region: "DE") { model.perform(.editorInsertChapter) }
        XCTAssertEqual(harness.announcements.sentences.last, "Eine Kapitelmarke kann nicht ganz am Ende des Audios stehen.")
    }

    /// The audio plays on behind the sheet, to its very end even, while a
    /// title or a length is typed, and the marker and the silence go where
    /// they were asked for. Until December 29, 2026, they went to where the
    /// audio had got to.
    func testAMarkerAndASilenceGoWhereTheyWereAskedFor() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 4)
        model.togglePlay()
        model.perform(.editorInsertChapter)
        harness.player.finishPlaying(at: 10)
        XCTAssertNil(model.answer(.insertChapter, with: "Quay"))
        let isSet = await eventuallyHolds { !model.isWorking && model.chapters.map(\.start) == [4] }
        XCTAssertTrue(isSet, "\(model.chapters)")
        XCTAssertEqual(harness.announcements.sentences.last, "Chapter marker “Quay” set at 4 seconds.")

        model.move(to: 6)
        model.togglePlay()
        model.perform(.editorInsertSilence)
        harness.player.tick(to: 9)
        XCTAssertNil(model.answer(.insertSilence, with: "2"))
        let isInserted = await eventuallyHolds { !model.isWorking && model.duration == 12 }
        XCTAssertTrue(isInserted, "\(model.duration)")
        XCTAssertEqual(model.session.list.nextUndo?.edit, .insertSilence(at: 6, duration: 2))
        XCTAssertEqual(model.cursor, 8, "the cursor is past the silence")
    }

    /// Another Mac's cut is taken over while a sheet asks for a length, as a marker set behind it finds out. The silence still
    /// goes where it was asked for, two seconds earlier by now (B512).
    func testASilenceAskedForStaysAtItsSoundAfterAnotherMacsEdits() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 8)
        model.perform(.editorInsertSilence)
        try harness.fixture.changeEdits { $0.record(.cut(.init(start: 0, end: 2)), at: Date()) }
        model.addMarker()
        let isTakenOver = await eventuallyHolds { !model.isWorking && model.duration == 8 }
        XCTAssertTrue(isTakenOver, "\(model.duration)")
        XCTAssertNil(model.answer(.insertSilence, with: "1"))
        let isInserted = await eventuallyHolds { !model.isWorking && model.duration == 9 }
        XCTAssertTrue(isInserted, "\(model.duration)")
        XCTAssertEqual(model.session.list.nextUndo?.edit, .insertSilence(at: 6, duration: 1))
    }

    /// Another Mac trims the recording while it is open here. A silence past the new end is refused, and the editor then
    /// shows and plays the recording as it is now (B503).
    func testARefusedEditShowsWhatAnotherMacDid() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 5, end: 8))
        let other = AudioEditMarker(id: UUID(), time: 1, name: "Other")
        try harness.fixture.changeEdits {
            $0.record(.trimEnd(at: 2), at: Date())
            $0.setMarkers([other])
        }
        await model.insertSilence(1, at: 6)
        XCTAssertEqual(model.duration, 2)
        XCTAssertEqual(model.session.list.entries.map(\.edit), [.trimEnd(at: 2)])
        XCTAssertEqual(harness.player.loadedFrames.last, model.session.timeline.length)
        XCTAssertLessThanOrEqual(model.cursor, 2)
        XCTAssertNil(model.selection)
        XCTAssertEqual(model.markers, [other])
    }

    /// Another Mac cuts two seconds from the start while a stretch is chosen here. Cut then does nothing and says why. The
    /// stretch and the cursor stay at their sound, so that a second Cut takes out what the listener heard (B512).
    func testACutWaitsUntilTheListenerKnowsOfAnotherMacsEdits() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 8)
        model.select(AudioTimeRange(start: 5, end: 6))
        try harness.fixture.changeEdits { $0.record(.cut(.init(start: 0, end: 2)), at: Date()) }
        await model.cut()
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertEqual(model.session.list.entries.map(\.edit), [.cut(.init(start: 0, end: 2))])
        XCTAssertEqual(harness.player.loadedFrames.last, model.session.timeline.length)
        XCTAssertEqual(model.cursor, 6)
        XCTAssertEqual(model.selection, .init(start: 3, end: 4))
        await model.cut()
        XCTAssertEqual(model.duration, 7)
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 23_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 39_999)))
        XCTAssertEqual(samples[checked: 24_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 48_000)))
    }

    /// Another Mac cuts two seconds from the start while the audio plays here. Copy keeps nothing and says why, with the cursor
    /// at the sound that was playing, and a second Copy keeps what the listener chose (B512).
    func testACopyWaitsUntilTheListenerKnowsOfAnotherMacsEdits() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 5, end: 6))
        model.move(to: 7)
        model.togglePlay()
        harness.player.tick(to: 9.5)
        try harness.fixture.changeEdits { $0.record(.cut(.init(start: 0, end: 2)), at: Date()) }
        await model.copy()
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertNil(model.clip)
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(model.cursor, 7.5)
        XCTAssertEqual(model.selection, .init(start: 3, end: 4))
        await model.copy()
        XCTAssertEqual(try firstSample(of: XCTUnwrap(model.clip?.file)), .some(.frame(.book, 40_000)))
    }

    /// Another Mac puts a second of silence first and saves, and no original is kept, so Copy and Export would read another
    /// file than the one heard here. Either says so once, and then takes the right sound (B512).
    func testCopyAndExportLeaveAFileThatAnotherMacSavedAlone() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("exported-\(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let saveElsewhere = try await otherMac(beside: harness)

        model.select(AudioTimeRange(start: 5, end: 6))
        try await saveElsewhere()
        await model.copy()
        XCTAssertNil(model.clip, "other sound was kept for Paste")
        XCTAssertNil(model.selection, "nobody can tell where the stretch chosen is now")
        model.select(AudioTimeRange(start: 6, end: 7))
        await model.copy()
        XCTAssertEqual(try firstSample(of: XCTUnwrap(model.clip?.file)), .some(.frame(.book, 40_000)))

        try await saveElsewhere()
        await model.export(as: .wav, to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "other sound was exported")
        XCTAssertTrue(model.lastMessage.hasSuffix(AudioEditError.editedElsewhere.localizedDescription), model.lastMessage)
        XCTAssertEqual(harness.player.loadedFrames.last, 96_000, "the editor plays the audio as it is now")
        await model.export(as: .wav, to: file)
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: file).count, 96_000)
    }

    /// Another Mac moves the first second to the end and saves, and no original is kept: another file, as long as the one
    /// before. A command refused for it has the editor play it at once, and no longer the sound of before (B512).
    func testAFileAsLongAsTheOneBeforeIsPlayedOnceTakenOver() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        let saveElsewhere = try await otherMac(beside: harness, .move(.init(start: 0, end: 1), to: 10))
        model.select(AudioTimeRange(start: 5, end: 6))
        let loads = harness.player.loadedFrames
        try await saveElsewhere()
        await model.cut()
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertEqual(harness.player.loadedFrames, loads + [80_000])
    }

    /// Undo names the cut made here, so it never undoes the one that another Mac has made since (B512).
    func testUndoLeavesAnotherMacsNewerEditAlone() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 0, end: 1))
        await model.cut()
        try harness.fixture.changeEdits { $0.record(.trimEnd(at: 5), at: Date()) }
        await model.undo()
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertEqual(model.duration, 5)
        XCTAssertEqual(model.undoName, AudioEditWording.actionName(.trimEnd(at: 5)), "Undo now names the other Mac's edit")
        await model.undo()
        XCTAssertEqual(model.duration, 9)
    }

    /// A take isn't asked for when it could only be refused: Punch In says that another Mac has edited the audio, and
    /// records the next time (B512).
    func testAPunchInLooksForAnotherMacsEditsFirst() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        model.move(to: 4)
        try harness.fixture.changeEdits { $0.record(.cut(.init(start: 0, end: 1)), at: Date()) }
        await model.startPunchIn()
        XCTAssertNil(model.punchIn)
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        let recorded = await harness.backend.url
        XCTAssertNil(recorded, "a take was recorded")
        XCTAssertEqual(model.cursor, 3)
        await model.startPunchIn()
        await harness.backend.record(seconds: 1)
        await model.stopPunchIn()
        XCTAssertEqual(model.duration, 6, accuracy: 0.001)
        XCTAssertEqual(model.selection?.start ?? -1, 3, accuracy: 0.000_1)
    }

    /// Markers follow the sound through an edit and back through its undo.
    func testMarkersFollowTheSound() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        model.addMarker()
        model.move(to: 6)
        model.addMarker()
        model.select(AudioTimeRange(start: 2, end: 4))

        await model.cut()
        XCTAssertEqual(model.orderedMarkers.map(\.time), [2, 4])
        await model.undo()
        XCTAssertEqual(model.orderedMarkers.map(\.time), [2, 6], "a marker inside the cut stays at the cut point")
    }

    // MARK: - Filters

    /// Another Mac saves before a filter's preview, and again while one plays. The first isn't played over a file that nobody
    /// here has heard, and the audio that comes back after the second is the audio as it is now. Either is said (B512).
    func testAFiltersPreviewLooksForAnotherMacsSave() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 6, for: self)
        fixture.library.audioFilterEngine = { .builtIn }
        let harness = try await EditorHarness.open(fixture, for: self)
        let model = harness.model, elsewhere = AudioEditError.editedElsewhere.localizedDescription
        addTeardownBlock { @MainActor in model.windowClosed() }
        await model.loadPreview()
        let louder = AudioFilterPreset(id: UUID(), name: "Louder", chain: "volume=6dB")
        let saveElsewhere = try await otherMac(beside: harness)

        model.select(AudioTimeRange(start: 2, end: 4))
        let plays = harness.player.plays
        try await saveElsewhere()
        await model.previewFilter(louder, on: .selection)
        XCTAssertEqual(harness.player.plays, plays, "a filter was played over other sound")
        XCTAssertNil(model.filterPreview)
        XCTAssertEqual(model.lastMessage, elsewhere)
        XCTAssertEqual(harness.player.loadedFrames.last, 56_000)

        model.select(AudioTimeRange(start: 3, end: 5))
        await model.previewFilter(louder, on: .selection)
        XCTAssertEqual(harness.player.plays.last, .init(from: 3, until: 5))
        try await saveElsewhere()
        harness.player.finishPlaying(at: 5)
        let isBack = await eventuallyHolds { harness.player.loadedFrames.last == 64_000 && !model.isWorking }
        XCTAssertTrue(isBack, "\(harness.player.loadedFrames)")
        XCTAssertEqual(model.lastMessage, elsewhere)
    }

    /// A filter's preview plays the processed stretch without changing the
    /// audio, and the edited audio comes back when it ends; applying it
    /// changes the selection's level alone, keeps it selected, and says so.
    func testAFilterIsPreviewedThenApplied() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 6, for: self)
        fixture.library.audioFilterEngine = { .builtIn }
        let harness = try await EditorHarness.open(fixture, for: self)
        let model = harness.model
        addTeardownBlock { @MainActor in model.windowClosed() }
        AudioEditorPreferences.playAfterMoves.write(false, to: harness.store)
        await model.loadPreview()
        let louder = AudioFilterPreset(id: UUID(), name: "Louder", chain: "volume=6dB")
        await model.previewFilter(louder, on: .selection)
        XCTAssertEqual(harness.announcements.sentences.last, "Nothing is selected.")

        model.select(AudioTimeRange(start: 2, end: 4))
        await model.previewFilter(louder, on: .selection)
        XCTAssertEqual(harness.player.plays.last, .init(from: 2, until: 4))
        XCTAssertEqual(model.filterPreview?.presetID, louder.id)
        XCTAssertEqual(model.duration, 6, accuracy: 0.000_1, "a preview changed the audio")
        XCTAssertFalse(model.session.canUndo)
        let loads = harness.player.loadedFrames.count
        harness.player.finishPlaying(at: 4)
        XCTAssertNil(model.filterPreview)
        let restored = await eventually { harness.player.loadedFrames.count > loads }
        XCTAssertTrue(restored, "the edited audio never came back after the preview")

        await model.applyFilter(louder, to: .selection)
        XCTAssertEqual(harness.announcements.sentences.last, "Applied Louder to 2 seconds. Now 6 seconds long.")
        XCTAssertEqual(model.selection, AudioTimeRange(start: 2, end: 4))
        XCTAssertEqual(model.undoName, "Apply Filter")
        let samples = try await editedSamples(model)
        let gain = Float(pow(10, 6.0 / 20))
        let inside = try XCTUnwrap(samples[checked: 20_000])
        XCTAssertEqual(inside, Float(20_001) * Float(AudioTestFixtures.rampStep) * gain, accuracy: 0.000_01)
        XCTAssertEqual(samples[checked: 40_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 40_000)))
    }

    // MARK: - Punch In

    /// A punch-in over the selection says what it will record and from
    /// which microphone, records through the recorder, and on Stop replaces
    /// the selection with the take, which is then selected.
    func testAPunchInReplacesTheSelection() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        XCTAssertEqual(model.microphones.map(\.name), ["MacBook Air Microphone", "AirPods Pro"])
        model.select(AudioTimeRange(start: 2, end: 3))

        await model.togglePunchIn()
        XCTAssertEqual(model.punchIn?.isRecording, true)
        XCTAssertTrue(harness.announcements.sentences.contains(
            "Recording over 1 second at 2 seconds, from MacBook Air Microphone, after the beep. "
                + "Punch In or Stop ends it; Clear Selection discards it."
        ))
        XCTAssertEqual(model.title(for: .editorPunchIn), "Stop Recording")
        XCTAssertFalse(model.canPerform(.editorCut))
        model.perform(.editorSkipForward)
        XCTAssertEqual(harness.announcements.sentences.last, "Recording. Stop the recording first.")
        await harness.backend.record(seconds: 1.5)
        await model.recorder.service.refresh()
        XCTAssertTrue(model.statusSentence.hasPrefix("Recording, 1.5 seconds, level minus 9 decibels"), model.statusSentence)

        await model.togglePunchIn()
        XCTAssertNil(model.punchIn)
        XCTAssertEqual(model.duration, 6.5, accuracy: 0.001)
        XCTAssertEqual(model.selection?.start ?? -1, 2, accuracy: 0.000_1)
        XCTAssertEqual(model.selection?.end ?? -1, 3.5, accuracy: 0.001)
        XCTAssertEqual(
            harness.announcements.sentences.last,
            "Replaced 1 second with 1.5 seconds of new recording, which is selected. Now 6.5 seconds long."
        )
        XCTAssertEqual(model.undoName, "Replace 1 Second")
        let samples = try await editedSamples(model)
        XCTAssertEqual(samples[checked: 15_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 15_999)))
        XCTAssertEqual(samples[checked: 28_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 24_000)))
        let takeFile = await harness.backend.url
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(takeFile).path), "the take outlived its edit")
    }

    /// With nothing selected, a punch-in is inserted at the cursor; one
    /// discarded with Clear Selection changes nothing.
    func testAPunchInInsertsAtTheCursorOrIsDiscarded() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        model.move(to: 4)
        await model.startPunchIn()
        await harness.backend.record(seconds: 1)
        model.perform(.editorClearSelection)
        let discarded = await eventually { model.punchIn == nil }
        XCTAssertTrue(discarded)
        XCTAssertEqual(harness.announcements.sentences.last, "Recording discarded.")
        XCTAssertEqual(model.duration, 6, accuracy: 0.000_1)

        await model.startPunchIn()
        await harness.backend.record(seconds: 1)
        await model.stopPunchIn()
        XCTAssertEqual(model.duration, 7, accuracy: 0.001)
        XCTAssertEqual(model.selection?.start ?? -1, 4, accuracy: 0.000_1)
        XCTAssertEqual(harness.announcements.sentences.last, "Inserted 1 second of new recording, which is selected. Now 7 seconds long.")
        XCTAssertEqual(model.undoName, "Insert 1 Second of Audio")
    }

    /// A punch-in discarded during its count-in is the recorder's until the
    /// count-in has ended. Punch In meanwhile is refused and said: begun, it
    /// would never start, and would count as getting ready for good, with
    /// Stop doing nothing and Close refused. Once the count-in has ended, a
    /// punch-in records as ever.
    func testAPunchInBegunWhileADiscardedOnesCountInRunsIsRefused() async throws {
        let countIn = HeldCountIn(for: self)
        let harness = try await EditorHarness.open(
            try AudioEditorTestBook.ramp(seconds: 6, for: self), for: self, countIn: { await countIn.hold() }
        )
        let model = harness.model
        addTeardownBlock { @MainActor in model.windowClosed() }
        model.move(to: 4)

        let first = Task { await model.startPunchIn() }
        let waiting = await eventually { countIn.isWaiting }
        XCTAssertTrue(waiting, "the punch-in never reached its count-in")
        await model.cancelPunchIn()
        XCTAssertNil(model.punchIn)
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.punchInDiscarded)

        await model.startPunchIn()
        XCTAssertNil(model.punchIn, "a punch-in began while the recorder was still starting the one before")
        XCTAssertEqual(harness.announcements.sentences.last, AudioEditorWording.stillWorking)

        countIn.end()
        await first.value
        XCTAssertTrue(model.recorder.service.canStart, "the discarded take was never let go")
        XCTAssertEqual(model.duration, 6, accuracy: 0.000_1)

        await model.startPunchIn()
        XCTAssertEqual(model.punchIn?.isRecording, true)
        await harness.backend.record(seconds: 1)
        await model.stopPunchIn()
        XCTAssertEqual(model.duration, 7, accuracy: 0.001)
    }

    /// A book that plays is paused before the count-in, so it isn't in the
    /// take, and nothing plays it on afterwards (B513). A punch-in that the
    /// microphone's permission refuses leaves it playing.
    func testAPunchInPausesTheBookThatPlays() async throws {
        let readers = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let book = FakeReader(playing: true, in: readers)
        let fixture = try AudioEditorTestBook.ramp(seconds: 2, for: self)
        let refused = try await EditorHarness.open(
            fixture, for: self, permission: FakeMicrophonePermission(.denied), readers: readers
        ).model
        addTeardownBlock { @MainActor in refused.windowClosed() }
        await refused.startPunchIn()
        XCTAssertTrue(book.isPlaying, "a punch-in that never began paused the book")
        refused.windowClosed()

        var playedAtTheCountIn: Bool?
        let harness = try await EditorHarness.open(
            try AudioEditorTestBook.ramp(seconds: 2, for: self), for: self, readers: readers,
            countIn: { playedAtTheCountIn = book.isPlaying }
        )
        let model = harness.model
        addTeardownBlock { @MainActor in model.windowClosed() }
        await model.startPunchIn()
        XCTAssertEqual(model.punchIn?.isRecording, true)
        XCTAssertEqual(playedAtTheCountIn, false, "the book played on into the take")
        await harness.backend.record(seconds: 1)
        await model.stopPunchIn()
        XCTAssertFalse(book.isPlaying)
        XCTAssertEqual(book.pauses, 1)
    }

    /// A microphone lost mid-take ends it, says why, and keeps what was
    /// recorded; a refused permission records nothing and says why.
    func testALostMicrophoneKeepsTheTakeAndARefusalRecordsNothing() async throws {
        let harness = try await openRamp(seconds: 6)
        let model = harness.model
        model.select(AudioTimeRange(start: 1, end: 2))
        await model.startPunchIn()
        await harness.backend.record(seconds: 0.5)
        try await harness.backend.disconnect()
        let kept = await eventually { model.punchIn == nil && !model.isWorking && abs(model.duration - 5.5) < 0.001 }
        XCTAssertTrue(kept, "the take recorded before the loss wasn't kept")
        XCTAssertTrue(harness.announcements.sentences.contains(RecordingFailure.deviceDisconnected("MacBook Air Microphone").errorDescription ?? "-"))

        let refusing = try await EditorHarness.open(try AudioEditorTestBook.ramp(seconds: 2, for: self), for: self, permission: FakeMicrophonePermission(.denied))
        let refused = refusing.model
        addTeardownBlock { @MainActor in refused.windowClosed() }
        await refused.startPunchIn()
        XCTAssertNil(refused.punchIn)
        XCTAssertEqual(refusing.announcements.sentences.last, RecordingFailure.permission(.denied).errorDescription)
    }

    // MARK: - Helpers

    /// Every sample of `model`'s edited audio as it stands, rendered without
    /// loss.
    private func editedSamples(_ model: AudioEditorModel) async throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("edited-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        try await model.session.renderStretch(AudioTimeRange(start: 0, end: model.duration), to: url)
        return try AudioTestFixtures.floatSamples(of: url)
    }

    /// The first sample of the audio at `url`, made of an identity ramp.
    private func firstSample(of url: URL) throws -> AudioTestFixtures.RampSample? {
        try AudioTestFixtures.floatSamples(of: url).first.map(AudioTestFixtures.rampSample)
    }

    /// Opens the book of `harness` on another Mac too, which shares its folder and keeps no original. What this gives makes
    /// `edit` there, a second of silence at the start unless told otherwise, each time it is called, and saves.
    private func otherMac(
        beside harness: EditorHarness, _ edit: AudioEdit = .insertSilence(at: 0, duration: 1)
    ) async throws -> @MainActor () async throws -> Void {
        let other = try await AudioEditSession.open(bookID: harness.fixture.book.id, in: harness.fixture.library)
        addTeardownBlock { @MainActor in other.close() }
        try await other.setPolicyOverride(.delete)
        return {
            try await other.perform(edit)
            try await other.save()
        }
    }
}
