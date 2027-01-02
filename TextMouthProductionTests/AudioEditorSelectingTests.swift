import XCTest
@testable import TextMouth

/// Selecting without a waveform in the audio editor (FR04), on generated
/// audio through the real edit session, with a player that makes no sound:
/// In and Out at the cursor, each change announced by its length and the
/// whole said on request; a phrase, from the cursor to a pause; the
/// chapter the cursor is in; everything, or nothing; playing the
/// selection; and markers dropped, named, gone to, and deleted, beside the
/// pauses in the list, kept in the file's edit list for the next window,
/// and deleted by Revert to Original.
@MainActor
final class AudioEditorSelectingTests: XCTestCase {

    // MARK: - In and Out

    /// In and Out at the cursor make a selection, each saying where it is
    /// and how long the selection is; the status line shows it in clock
    /// times and Speak Selection says it in words.
    func testInAndOutMakeASelectionAndSayIt() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 2)
        model.perform(.editorMarkIn)
        XCTAssertEqual(harness.announcements.sentences.last, "In at 2 seconds. Selected 8 seconds.")
        XCTAssertEqual(model.selection, AudioTimeRange(start: 2, end: 10))

        model.move(to: 5.5)
        model.perform(.editorMarkOut)
        XCTAssertEqual(harness.announcements.sentences.last, "Out at 5.5 seconds. Selected 3.5 seconds.")
        XCTAssertEqual(model.selection, AudioTimeRange(start: 2, end: 5.5))
        XCTAssertEqual(model.statusSentence, "5.5 seconds of 10 seconds; selection from 0:02 to 0:05.5, 3.5 seconds")

        model.perform(.editorSpeakSelection)
        XCTAssertEqual(harness.announcements.sentences.last, "Selection from 2 seconds to 5.5 seconds; 3.5 seconds long.")
    }

    /// Out alone selects from the start; In marked at or after Out clears
    /// Out, so the selection runs forward to the end.
    func testOneEndAloneSelectsToTheOtherEndOfTheAudio() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        model.perform(.editorMarkOut)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 0, end: 3))
        XCTAssertEqual(harness.announcements.sentences.last, "Out at 3 seconds. Selected 3 seconds.")

        model.move(to: 4)
        model.perform(.editorMarkIn)
        XCTAssertNil(model.selectionEnd)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 4, end: 10))

        model.move(to: 4)
        model.perform(.editorMarkOut)
        XCTAssertNil(model.selectionStart, "an Out at In kept the In")
        XCTAssertEqual(model.selection, AudioTimeRange(start: 0, end: 4))
    }

    /// Select All, Select Chapter, and Clear Selection each say what they
    /// did; before the first chapter marker, Select Chapter selects the
    /// audio before it.
    func testSelectAllTheChapterOrNothing() async throws {
        let harness = try await openRamp(seconds: 30)
        let model = harness.model
        model.perform(.editorSelectChapter)
        XCTAssertEqual(harness.announcements.sentences.last, "This audio has no chapter markers.")

        try await model.session.perform(.setChapter(at: 5, title: "Quay"))
        try await model.session.perform(.setChapter(at: 12, title: "Locks"))
        model.move(to: 2)
        model.perform(.editorSelectChapter)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 0, end: 5))
        XCTAssertEqual(harness.announcements.sentences.last, "Selected the 5 seconds before chapter 1.")
        model.move(to: 14)
        model.perform(.editorSelectChapter)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 12, end: 30))
        XCTAssertEqual(harness.announcements.sentences.last, "Selected chapter 2: Locks, 18 seconds.")

        model.perform(.editorSelectAll)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 0, end: 30))
        XCTAssertEqual(harness.announcements.sentences.last, "Selected all 30 seconds.")
        XCTAssertTrue(model.canPerform(.editorClearSelection))

        model.perform(.editorClearSelection)
        XCTAssertNil(model.selection)
        XCTAssertEqual(harness.announcements.sentences.last, "Selection cleared.")
        XCTAssertFalse(model.canPerform(.editorClearSelection))
        model.perform(.editorClearSelection)
        XCTAssertEqual(harness.announcements.sentences.last, "Nothing is selected.")
        model.perform(.editorSpeakSelection)
        XCTAssertEqual(harness.announcements.sentences.last, "Nothing is selected.")
    }

    /// From the start of a phrase, Select to Next Pause selects it with the
    /// pause after it; from its end, Select to Previous Pause selects the
    /// same phrase back to its start.
    func testAPhraseIsSelectedFromPauseToPause() async throws {
        let fixture = try AudioEditorTestBook.make(named: "Phrases.wav", for: self) { url in
            try AudioTestFixtures.writeTones([
                .init(seconds: 1, frequency: 440, amplitude: 0.3),
                .silence(0.8),
                .init(seconds: 1.5, frequency: 330, amplitude: 0.3),
                .silence(0.5),
                .init(seconds: 1, frequency: 550, amplitude: 0.3),
            ], to: url, sampleRate: AudioEditorTestBook.rate)
        }
        let harness = try await EditorHarness.open(fixture, for: self)
        AudioEditorPreferences.playAfterMoves.write(false, to: harness.store)
        let model = harness.model
        defer { model.windowClosed() }
        await model.loadPreview()
        let found = await eventually(timeout: 10) { model.pauseSearch == .found }
        XCTAssertTrue(found, "the pauses were never found")

        model.perform(.editorNextPause)
        model.perform(.editorSelectToNextPause)
        XCTAssertEqual(model.selection?.start ?? -1, 1.8, accuracy: 0.011)
        XCTAssertEqual(model.selection?.end ?? -1, 3.8, accuracy: 0.011)
        XCTAssertEqual(harness.announcements.sentences.last, "Selected 2 seconds.")

        model.perform(.editorClearSelection)
        model.perform(.editorNextPause)
        model.perform(.editorSelectToPreviousPause)
        XCTAssertEqual(model.selection?.start ?? -1, 1.8, accuracy: 0.011)
        XCTAssertEqual(model.selection?.end ?? -1, 3.8, accuracy: 0.011)
    }

    /// Play Selection plays from its start to its end, and the cursor stops
    /// there, with nothing said of the end of the audio.
    func testPlaySelectionStopsAtItsEnd() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.perform(.editorPlaySelection)
        XCTAssertEqual(harness.announcements.sentences.last, "Nothing is selected.")
        XCTAssertFalse(model.canPerform(.editorPlaySelection))

        model.select(AudioTimeRange(start: 2, end: 5))
        model.perform(.editorPlaySelection)
        XCTAssertEqual(harness.player.plays.last, .init(from: 2, until: 5))
        XCTAssertTrue(model.isPlaying)
        harness.player.tick(to: 3)
        XCTAssertEqual(model.cursor, 3)
        harness.player.finishPlaying(at: 5)
        XCTAssertEqual(model.cursor, 5)
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(harness.announcements.sentences.last, "Selected 3 seconds.")
    }

    // MARK: - Markers

    /// Markers are dropped at the cursor at once, numbered in time order,
    /// named, gone to, and deleted, each saying so.
    func testMarkersAreDroppedNamedVisitedAndDeleted() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        model.perform(.editorAddMarker)
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 1 at 3 seconds.")
        model.move(to: 1)
        model.perform(.editorAddMarker)
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 1 at 1 second.")
        XCTAssertEqual(model.orderedMarkers.map(\.time), [1, 3])

        let later = try XCTUnwrap(model.orderedMarkers.last)
        model.renameMarker(later.id, to: "  Intro ")
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 2 named Intro.")
        model.perform(.editorShowMarkers)
        XCTAssertEqual(model.sheet, .markers)
        model.goToMarker(later.id)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.cursor, 3)
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 2, Intro, at 3 seconds.")

        let earlier = try XCTUnwrap(model.orderedMarkers.first)
        model.deleteMarker(earlier.id)
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 1 deleted.")
        XCTAssertEqual(model.markers.map(\.name), ["Intro"])
        model.renameMarker(later.id, to: "")
        XCTAssertEqual(harness.announcements.sentences.last, "Marker 1 has no name now.")
    }

    /// The list's pauses go to where the sound after them begins, or
    /// select the pause itself, closing the list.
    func testThePausesInTheListAreGoneToOrSelected() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        let pause = AudioEditorPause(start: 4, end: 5.5)
        model.sheet = .markers

        model.selectPause(pause)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.selection, AudioTimeRange(start: 4, end: 5.5))
        XCTAssertEqual(model.cursor, 4)

        model.sheet = .markers
        model.goToPause(pause)
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.cursor, 5.5)
        XCTAssertEqual(harness.announcements.sentences.last, "After a pause of 1.5 seconds, at 5.5 seconds.")
        XCTAssertEqual(AudioEditorWording.pauseRow(2, pause), "Pause 2, 1.5 seconds, at 4 seconds")
        XCTAssertEqual(AudioEditorWording.rowButton("Delete", "Marker 3"), "Delete Marker 3")
    }

    // MARK: - Markers Kept

    /// Markers dropped and named are kept in the file's edit list, and the
    /// next window on the book shows them again, in its list too.
    func testMarkersAreKeptAndComeBackWhenTheWindowReopens() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 10, for: self)
        let first = try await EditorHarness.open(fixture, for: self)
        AudioEditorPreferences.playAfterMoves.write(false, to: first.store)
        first.model.move(to: 7)
        first.model.addMarker()
        first.model.move(to: 3)
        first.model.addMarker()
        let later = try XCTUnwrap(first.model.orderedMarkers.last)
        first.model.renameMarker(later.id, to: "Weir")
        await first.model.session.markersKept()
        XCTAssertFalse(first.model.session.isKeepingMarkers)
        first.model.windowClosed()

        XCTAssertEqual(try keptMarkers(of: fixture).map(\.time), [7, 3], "kept in the order they were dropped")
        let second = try await EditorHarness.open(fixture, for: self)
        addTeardownBlock { @MainActor in second.model.windowClosed() }
        XCTAssertEqual(second.model.orderedMarkers.map(\.time), [3, 7])
        XCTAssertEqual(second.model.orderedMarkers.map(\.name), ["", "Weir"])
        XCTAssertEqual(second.model.orderedMarkers.map(\.id), first.model.orderedMarkers.map(\.id))
        second.model.perform(.editorShowMarkers)
        XCTAssertEqual(second.model.sheet, .markers)
        let restored = try XCTUnwrap(second.model.orderedMarkers.last)
        second.model.goToMarker(restored.id)
        XCTAssertEqual(second.announcements.sentences.last, "Marker 2, Weir, at 7 seconds.")
    }

    /// Markers moved by an edit, and back by its undo, are kept where they
    /// moved; markers dropped just before a save are kept with it.
    func testMarkersMovedByEditsAreKeptWhereTheyMoved() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 3)
        model.addMarker()
        model.move(to: 6)
        model.addMarker()
        model.select(AudioTimeRange(start: 2, end: 4))

        await model.cut()
        await model.session.markersKept()
        XCTAssertEqual(try keptMarkers(of: harness.fixture).map(\.time), [2, 4])
        await model.undo()
        await model.session.markersKept()
        XCTAssertEqual(try keptMarkers(of: harness.fixture).map(\.time), [2, 6])

        await model.redo()
        model.move(to: 7)
        model.addMarker()
        let saved = await model.save()
        XCTAssertTrue(saved, "\(harness.announcements.sentences)")
        XCTAssertEqual(try keptMarkers(of: harness.fixture).map(\.time), [2, 4, 7], "a save waits for the markers asked to be kept")
    }

    /// A marker dropped on a stale preview must not put back the other
    /// editor's deleted marker. The window then shows that editor's audio
    /// and markers, so the next marker stays, and the next edit takes the
    /// new set along.
    func testAnOlderWindowCannotReplaceAnotherWindowsMarkers() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 8)
        model.addMarker()
        await model.session.markersKept()
        let other = AudioEditMarker(id: UUID(), time: 7, name: "Other")
        try harness.fixture.changeEdits {
            $0.record(.cut(.init(start: 0, end: 1)), at: Date())
            $0.setMarkers([other])
        }
        model.move(to: 3)
        model.addMarker()
        await model.session.markersKept()
        let caughtUp = await eventually { !model.isWorking && model.duration == 9 }
        XCTAssertTrue(caughtUp, "the window still has the audio of before")
        XCTAssertEqual(try keptMarkers(of: harness.fixture), [other])
        XCTAssertEqual(model.markers, [other])
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertEqual(model.cursor, 2, "the cursor stays at its sound")
        model.addMarker()
        await model.session.markersKept()
        XCTAssertEqual(try keptMarkers(of: harness.fixture).map(\.time), [7, 2])
        model.deleteMarker(try XCTUnwrap(model.markers.last?.id))
        model.select(.init(start: 4, end: 6))
        await model.cut()
        XCTAssertEqual(model.markers.map(\.id), [other.id])
        XCTAssertEqual(model.markers.map(\.time), [5])
        XCTAssertEqual(try keptMarkers(of: harness.fixture), model.markers)
        await model.undo()
        XCTAssertEqual(model.markers, [other])
        await model.redo()
        XCTAssertEqual(model.markers.map(\.time), [5])
    }

    /// Markers waiting behind a write of markers still under way are written
    /// before a save starts, not after it has returned (Q58). The save is
    /// asked for in the same turn as the two markers, so the first marker's
    /// write is always still under way when it starts, which the editor's
    /// own Save reached only when that write was slow:
    /// `testMarkersMovedByEditsAreKeptWhereTheyMoved` failed so on GitHub's
    /// runner (train 1207-0516).
    func testMarkersWaitingBehindAWriteAreKeptBeforeASave() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.select(AudioTimeRange(start: 2, end: 4))
        await model.cut()
        await model.session.markersKept()
        model.move(to: 1)
        model.addMarker()
        model.move(to: 5)
        model.addMarker()
        XCTAssertTrue(model.session.isKeepingMarkers, "the markers were written before the save was asked for")

        try await model.session.save()

        XCTAssertEqual(try keptMarkers(of: harness.fixture).map(\.time), [1, 5], "a save waits for the markers waiting to be kept")
        XCTAssertFalse(model.session.isKeepingMarkers)
    }

    /// Revert to Original deletes the markers, says so first and after, and
    /// Redo doesn't bring them back.
    func testRevertToOriginalDeletesTheMarkers() async throws {
        let harness = try await openRamp(seconds: 10)
        let model = harness.model
        model.move(to: 5)
        model.addMarker()
        model.select(AudioTimeRange(start: 1, end: 2))
        await model.cut()
        XCTAssertEqual(AudioEditorWording.revertExplanation(1, markers: 1), "1 edit is undone. Redo brings them back until you make another edit. The marker is deleted, and Redo doesn't bring it back.")
        XCTAssertEqual(AudioEditorWording.revertExplanation(2, markers: 3), "2 edits are undone. Redo brings them back until you make another edit. The 3 markers are deleted, and Redo doesn't bring them back.")

        await model.revertToOriginal()

        XCTAssertTrue(model.markers.isEmpty)
        XCTAssertEqual(harness.announcements.sentences.last, "Reverted to the original audio. Redo brings back the 1 edit. The marker is deleted.")
        await model.session.markersKept()
        XCTAssertEqual(try keptMarkers(of: harness.fixture), [])
        await model.redo()
        XCTAssertTrue(model.markers.isEmpty)
        XCTAssertEqual(AudioEditorWording.reverted(2, markers: 4), "Reverted to the original audio. Redo brings back the 2 edits. The 4 markers are deleted.")
    }

    /// Refuse each read or write needed by Revert (B463). Once it returns
    /// marker writes are allowed again, exactly when the old command lost
    /// the markers and replaced the failure with a success announcement.
    func testFailedRevertKeepsThePreviewAndTheMarkers() async throws {
        enum Failure: CaseIterable { case sound, history, temporary, replacement }
        let harness = try await openRamp(seconds: 4)
        let model = harness.model, package = harness.fixture.package
        let sound = harness.fixture.book.bookFileURL, file = AudioEditPackage.historyURL(in: package)
        let folder = file.deletingLastPathComponent(), manager = FileManager.default
        await model.insertSilence(1)
        await model.insertSilence(2)
        model.move(to: 3)
        model.addMarker()
        model.select(.init(start: 1, end: 2))
        await model.session.markersKept()
        let markers = model.markers, preview = harness.player.loadedFrames, selection = model.selection
        let audio = try Data(contentsOf: sound), record = try Data(contentsOf: file)
        XCTAssertEqual(model.session.list.cursor, 2)
        XCTAssertEqual(markers.count, 1)

        /// Remove the obstacle before allowing a pending marker write to run.
        func refuse(_ failure: Failure) async throws {
            switch failure {
            case .sound:
                let away = package.appendingPathComponent("away.wav")
                try manager.moveItem(at: sound, to: away)
                defer { try? manager.moveItem(at: away, to: sound) }
                await model.revertToOriginal()
            case .history:
                let lock = try AudioEditHistoryStore.lockPackage(package, bookFile: model.session.audioFile)
                defer { close(lock) }
                await model.revertToOriginal()
            case .temporary:
                try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
                defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
                await model.revertToOriginal()
            case .replacement:
                try manager.setAttributes([.immutable: true], ofItemAtPath: file.path)
                defer { try? manager.setAttributes([.immutable: false], ofItemAtPath: file.path) }
                await model.revertToOriginal()
            }
        }

        for failure in Failure.allCases {
            let count = harness.announcements.sentences.count
            try await refuse(failure)
            await model.session.markersKept()
            let said = harness.announcements.sentences.dropFirst(count)
            XCTAssertEqual(said.count, 1, "\(failure): \(said)")
            XCTAssertFalse(said.contains { $0.hasPrefix("Reverted") })
            XCTAssertEqual(model.lastMessage, said.last)
            XCTAssertEqual(model.markers, markers)
            XCTAssertEqual(model.selection, selection)
            XCTAssertEqual(model.session.list.cursor, 2)
            XCTAssertEqual(harness.player.loadedFrames, preview)
            XCTAssertEqual(try Data(contentsOf: sound), audio)
            XCTAssertEqual(try Data(contentsOf: file), record)
            XCTAssertFalse(model.isWorking)
        }

        // A later marker from another editor was never part of the question.
        let other = AudioEditMarker(id: UUID(), time: 1, name: "Other")
        try harness.fixture.changeEdits { $0.setMarkers(markers + [other]) }
        await model.revertToOriginal()
        await model.session.markersKept()
        XCTAssertEqual(model.lastMessage, AudioEditError.editedElsewhere.localizedDescription)
        XCTAssertEqual(model.markers, markers + [other], "the next question is about all of them")
        XCTAssertEqual(try keptMarkers(of: harness.fixture), markers + [other])
        XCTAssertEqual(model.session.list.cursor, 2)
    }

    /// A leftover origin record can be locked even though the authoritative
    /// edits.json was replaced. The listener and the next open must agree.
    func testRevertWhoseOriginCleanupIsRefusedMatchesTheHistory() async throws {
        let harness = try await openRamp(seconds: 3)
        let model = harness.model, package = harness.fixture.package
        await model.insertSilence(1)
        model.addMarker()
        await model.session.markersKept()
        let source = harness.fixture.book.bookFileURL
        let take = BookOrigin.OriginalTake(fileName: BookOrigin.originalTakeFileName, lastEditedAt: Date(),
                                           policyOverride: .keep, policyAtLastEdit: .keep)
        try FileManager.default.copyItem(at: source, to: package.appendingPathComponent(take.fileName))
        let origin = BookOrigin(kind: .recording, recordedAt: Date(), duration: 3, inputDeviceName: "", originalTake: take)
        try origin.save(toPackage: package)
        let path = package.appendingPathComponent(BookOrigin.fileName).path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path) }
        await model.revertToOriginal()
        XCTAssertEqual(model.lastMessage, AudioEditorWording.reverted(1, markers: 1))
        XCTAssertEqual(model.duration, 3)
        XCTAssertTrue(model.markers.isEmpty)
        XCTAssertFalse(model.session.isKeepingMarkers)
        XCTAssertNotNil(try BookOrigin.load(fromPackage: package)?.originalTake)
        let next = try await EditorHarness.open(harness.fixture, for: self)
        defer { next.model.windowClosed() }
        XCTAssertEqual(next.model.duration, model.duration)
        XCTAssertEqual(next.model.markers, model.markers)
        XCTAssertTrue(next.model.session.canRedo)
    }

    /// Revert works after troubles with the history that the editor lives
    /// through: a marker kept past the audio's end, a marker that couldn't
    /// be kept, and an edit made on another Mac (B463).
    func testRevertWorksAfterTroubleWithTheHistory() async throws {
        enum Trouble: CaseIterable { case markerPastTheEnd, markerNotKept, editElsewhere }
        for trouble in Trouble.allCases {
            let fixture = try AudioEditorTestBook.ramp(seconds: 3, for: self)
            try fixture.changeEdits { list in
                list.record(.insertSilence(at: 0, duration: 1), at: Date())
                if trouble == .markerPastTheEnd { list.setMarkers([AudioEditMarker(id: UUID(), time: 60, name: "Weir")]) }
            }
            let harness = try await EditorHarness.open(fixture, for: self)
            let model = harness.model
            defer { model.windowClosed() }
            switch trouble {
            case .markerPastTheEnd:
                XCTAssertEqual(model.markers.map(\.time), [4], "the editor shows it at the end")
            case .markerNotKept:
                let lock = try AudioEditHistoryStore.lockPackage(fixture.package, bookFile: model.session.audioFile)
                model.addMarker()
                await model.session.markersKept()
                close(lock)
                XCTAssertEqual(try keptMarkers(of: fixture), [])
            case .editElsewhere:
                try fixture.changeEdits { $0.record(.insertSilence(at: 0, duration: 1), at: Date()) }
                await model.insertSilence(1)
                XCTAssertEqual(model.duration, 5, "the other Mac's silence alone")
            }
            let edits = model.session.list.cursor, markers = model.markers.count

            await model.revertToOriginal()

            XCTAssertEqual(model.lastMessage, AudioEditorWording.reverted(edits, markers: markers), "\(trouble)")
            XCTAssertEqual(model.duration, 3, "\(trouble)")
            XCTAssertEqual(try keptMarkers(of: fixture), [], "\(trouble)")
        }
    }

    // MARK: - Helpers

    /// The markers the edit list of `fixture`'s book file keeps, as its
    /// edits.json holds them.
    private func keptMarkers(of fixture: AudioEditorTestBook) throws -> [AudioEditMarker] {
        let file = fixture.book.fileInPackage
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: fixture.package, bookFile: file) else {
            XCTFail("the book's edit history couldn't be read")
            return []
        }
        return history.list(for: file)?.markers ?? []
    }
}
