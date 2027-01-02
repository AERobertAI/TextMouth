import AVFoundation
import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// What Start Over in Edit Audio put aside, in Kept Copies (FR127): each file is named and dated, and can be heard, put back,
/// exported and deleted. Players are silent stand-ins apart from one
/// muted player stopped by a failure before its initial seek can finish.
///
/// Such a sound can be the only recording of something the listener said. So after each refusal, failure and cancel, the
/// package is compared with what it was, file by file.
@MainActor
final class AudioEditSetAsideTests: XCTestCase {
    // MARK: - The List

    /// Start Over leaves a row for the edits and one for the sound they recorded. Each says what it is and how large, and never
    /// what the file is called inside the package.
    func testStartingOverLeavesTheEditsAndTheirSoundInTheList() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        let edits = try XCTUnwrap(list.edits.first), sound = try XCTUnwrap(list.sounds.first)

        XCTAssertEqual(list.model.copies.count, 2)
        XCTAssertTrue(edits.label.hasPrefix("Audio edits, "), edits.label)
        XCTAssertTrue(sound.label.hasPrefix("Recorded or pasted sound, "), sound.label)
        for row in list.model.copies {
            let said = KeptCopyWording.row(row)
            XCTAssertTrue(said.contains(started.fixture.book.title), said)
            for name in [started.name, "edits.json", "set-aside", "takes"] { XCTAssertFalse(said.contains(name), said) }
        }
        XCTAssertTrue(list.model.canPutBack(edits))
        XCTAssertFalse(list.model.canPutBack(sound), "the edits bring their sounds along")
        let summary = await KeptCopiesModel.summary(of: started.fixture.book)
        XCTAssertEqual(summary, "2, " + ImportProgressWording.size(edits.bytes + sound.bytes))
    }

    /// Edits are called by their track, as Edit Audio lists it, and dated by the copy's name; a sound by the edit that recorded
    /// it. So copies from before Kept Copies listed any are dated as well. One copy holds the edits of every track, and
    /// what the next one lacks tells which of them were put aside.
    func testEachRowSaysItsTrackAndDate() async throws {
        let fixture = try trackBook(), recorded = Date(timeIntervalSince1970: 1_790_000_000), day = 86_400.0
        try fixture.recordTake("a horn", in: "audio/b.wav", at: recorded)
        try fixture.changeEdits(of: "audio/a.wav") { $0.record(.trimEnd(at: 0.2), at: recorded) }
        try fixture.startOver("audio/b.wav", at: recorded.addingTimeInterval(day))
        let list = await OpenList(of: fixture)
        /// What each row is called, and how many days after the recording it is from.
        func rows() -> [String] {
            list.model.copies.map { "\(KeptCopyWording.name($0.kind)), \($0.date.timeIntervalSince(recorded) / day)" }
        }

        let first = ["Audio edits of “Second Crossing”, 1.0", "Recorded or pasted sound for “Second Crossing”, 0.0"]
        XCTAssertEqual(rows(), first)
        XCTAssertEqual(list.edits.first?.audio?.edits?.audioFile, "audio/b.wav")
        XCTAssertEqual(list.sounds.first?.label, KeptCopyWording.label(
            name: "Recorded or pasted sound for “Second Crossing”, \(fixture.book.title)", date: recorded, bytes: 6
        ))

        try fixture.startOver("audio/a.wav", at: recorded.addingTimeInterval(2 * day))
        await list.model.reload()
        XCTAssertEqual(rows(), ["Audio edits of “a”, 2.0"] + first)
    }

    /// The order of tracks in the history needn't be the order in which
    /// this recording was used in them.
    func testTheSoundNamesItsFirstUseEvenInALaterTrack() async throws {
        let fixture = try trackBook(), early = Date(timeIntervalSince1970: 1_790_000_000)
        let take = try fixture.recordTake("spoken", in: "audio/a.wav", at: early.addingTimeInterval(100))
        try fixture.changeEdits(of: "audio/b.wav") { list in
            list.record(.insert(at: 0, with: .init(file: take, range: .init(start: 0, end: 1))), at: early)
        }
        try fixture.startOver("audio/a.wav")
        let list = await OpenList(of: fixture), sound = try XCTUnwrap(list.sounds.first)
        XCTAssertEqual(sound.date, early)
        XCTAssertTrue(sound.label.contains("Second Crossing"), sound.label)
        XCTAssertTrue(sound.label.contains(fixture.book.title), sound.label)
    }

    /// A copy with edits of several tracks, none of which is in the next one, doesn't tell which were put aside. It can be
    /// handed out and deleted, but neither heard nor put back.
    func testEditsThatNobodyCanTellApartAreNotPutBack() async throws {
        let fixture = try trackBook(), package = fixture.package
        for file in ["audio/a.wav", "audio/b.wav"] {
            try fixture.changeEdits(of: file) { $0.record(.trimEnd(at: 0.2), at: Date()) }
        }
        try AudioEditHistoryStore.update(package: package, bookFile: fixture.book.fileInPackage) { history in
            // An old copy has no track in its name.
            let file = AudioEditPackage.historyURL(in: package)
            _ = try XCTUnwrap(SavedFile.preserveUnusable(file, bytes: Data(contentsOf: file), marker: ".set-aside-"))
            for list in history.files { history.removeList(for: list.audioFile) }
        }

        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.model.copies.first)
        XCTAssertEqual(list.model.copies.count, 1)
        XCTAssertEqual(KeptCopyWording.name(row.kind), "Audio edits")
        XCTAssertFalse(list.model.canPutBack(row))
        XCTAssertEqual(row.audio?.canBeHeard, false)
        XCTAssertNil(row.audio?.hold)
    }

    /// A listener can delete the next history. No new copy should need
    /// that neighbor to tell which of several identical trims belongs to it.
    func testTheChosenTrackSurvivesDeletionOfTheNextCopy() async throws {
        let fixture = try trackBook(), package = fixture.package
        let first = "audio/b.wav", second = "audio/a.wav"
        for file in [first, second] {
            try fixture.changeEdits(of: file) { $0.record(.trimEnd(at: 0.2), at: Date()) }
        }
        let before = try Data(contentsOf: AudioEditPackage.historyURL(in: package))
        try fixture.startOver(first)
        try fixture.startOver(second)
        let list = await OpenList(of: fixture)
        let a = try XCTUnwrap(list.edits.first { $0.audio?.edits?.audioFile == first })
        let b = try XCTUnwrap(list.edits.first { $0.audio?.edits?.audioFile == second })
        XCTAssertEqual(try Data(contentsOf: a.id), before)
        XCTAssertFalse(try XCTUnwrap(a.audio?.edits).isSameState(as: XCTUnwrap(b.audio?.edits)))
        try b.delete(in: package, preserving: fixture.book.bookFileURL)
        await list.model.reload()
        XCTAssertEqual(list.edits.compactMap { $0.audio?.edits?.audioFile }, [first])
    }

    /// A history that can't be read is listed once it is started over, with the sounds of its edits. Before that it is still the
    /// editor's, though a look at it has made a copy.
    func testDamagedEditsAreListedOnceTheyAreStartedOver() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), history = AudioEditPackage.historyURL(in: fixture.package)
        try fixture.recordTake("a correction")
        try Data("not a history".utf8).write(to: history)
        _ = AudioEditHistoryStore.read(fromPackage: fixture.package, bookFile: fixture.book.fileInPackage)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: history).count, 1)
        let list = await OpenList(of: fixture)
        XCTAssertEqual(list.model.copies.map(\.label), [])

        try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library, startingOver: true).close()
        await list.model.reload()
        XCTAssertEqual(list.model.copies.count, 2)
        let edits = try XCTUnwrap(list.edits.first), sound = try XCTUnwrap(list.sounds.first)
        XCTAssertEqual(KeptCopyWording.name(edits.kind), "Audio edits that can't be read")
        XCTAssertFalse(list.model.canPutBack(edits))
        XCTAssertEqual(edits.audio?.canBeHeard, false)
        XCTAssertFalse(edits.travels, "the sync leaves this copy on the device")
        XCTAssertEqual(KeptCopyWording.name(sound.kind), "Recorded or pasted sound")
        XCTAssertEqual(sound.audio?.canBeHeard, true)
    }

    /// A link in the place of TextMouth's own folder can lead to another book's sounds. Nothing there is listed, and a row from
    /// before deletes nothing through it.
    func testNothingIsDeletedThroughALink() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        try fixture.recordTake("a correction")
        try fixture.startOver()
        let list = await OpenList(of: fixture), sound = try XCTUnwrap(list.sounds.first)
        let folder = fixture.package.appendingPathComponent(AudioEditPackage.setAsideTakesFolder)
        let elsewhere = try makeSandboxDirectory("Another Book").appendingPathComponent("takes")
        try FileManager.default.moveItem(at: folder, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: elsewhere)

        let said = await list.answer(sound, isDeleting: true)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, KeptCopyWording.unavailable)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).count, 1)
        await list.model.reload()
        XCTAssertEqual(list.model.copies.map(\.label), [])
    }

    // MARK: - Put Back

    /// Put Back makes the edits those of the editor again, their sound with them, and touches no other file: the book sounds as
    /// before until they are saved. The copy and its sound stay in the list. While the editor is open, its edits are its own.
    func testPutBackBringsTheEditsAndTheirSoundToTheEditor() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        let edits = try XCTUnwrap(list.edits.first)
        try started.bringAudioBack()
        var before = try files(in: started.package)
        list.model.ask(about: edits, isDeleting: false)
        let question = try XCTUnwrap(list.model.question)
        XCTAssertEqual(question.title, edits.label)
        XCTAssertEqual(question.message, "Put these edits back in Edit Audio? TextMouth will keep a copy of any edits you have there now. "
            + "The book won't sound different until you save in Edit Audio.")
        XCTAssertEqual(question.answer, "Put Back")

        let said = await list.answer(edits, isDeleting: false)
        XCTAssertEqual(said, "The edits are back in Edit Audio.", list.model.problem ?? "")
        var after = try files(in: started.package)
        XCTAssertNotEqual(after[AudioEditPackage.historyPath], before[AudioEditPackage.historyPath])
        after[AudioEditPackage.historyPath] = before[AudioEditPackage.historyPath]
        before[started.take] = started.sound
        XCTAssertEqual(after, before, "another file changed")
        XCTAssertEqual(list.model.copies.count, 2)

        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        XCTAssertTrue(session.canUndo)
        XCTAssertEqual(session.duration, 11, accuracy: 0.001)
        let refused = await list.answer(edits, isDeleting: false)
        XCTAssertNil(refused)
        XCTAssertEqual(list.model.problem, KeptCopyWording.unavailable)
        session.close()
    }

    /// Edits that are in the editor now are put aside in turn, and the words say so. Going back and forth between two sets of
    /// edits adds no further copies, and the ones that are there already change nothing.
    func testEditsThatAreThereNowArePutAsideInTurn() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = started.package
        try started.bringAudioBack()
        try await insertSound(lasting: 0.5, at: 2, in: fixture)
        let today = try XCTUnwrap(AudioEditPackage.allTakes(inPackage: package).first)
        let list = await OpenList(of: fixture), earlier = try XCTUnwrap(list.edits.first)
        XCTAssertEqual(list.model.copies.count, 2)

        let both = "The edits are back in Edit Audio. The edits that were there are now in this list."
        let said = await list.answer(earlier, isDeleting: false)
        XCTAssertEqual(said, both, list.model.problem ?? "")
        XCTAssertEqual([list.edits.count, list.sounds.count], [2, 2])
        XCTAssertEqual(try AudioEditPackage.allTakes(inPackage: package), [started.take])

        let later = try XCTUnwrap(list.edits.first { $0.id != earlier.id })
        for (copy, take) in [(later, today), (earlier, started.take)] {
            let said = await list.answer(copy, isDeleting: false)
            XCTAssertEqual(said, both, list.model.problem ?? "")
            XCTAssertEqual(try AudioEditPackage.allTakes(inPackage: package), [take])
            XCTAssertEqual([list.edits.count, list.sounds.count], [2, 2])
        }
        let before = try files(in: package), again = await list.answer(earlier, isDeleting: false)
        XCTAssertEqual(again, "Edit Audio already has the same edits as this copy.")
        XCTAssertEqual(try files(in: package), before)
    }

    /// After a save, an older copy of the same trim still plays from
    /// its original. It can't come back over a list without that original
    /// unless it also identifies the audio now in the book.
    func testAnOlderTrimCannotStandInForTheWayBackToTodaysEdits() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        let file = fixture.book.fileInPackage, checksum = try XCTUnwrap(AudioEditPackage.checksum(of: file, in: package))
        try fixture.changeEdits { $0.record(.trimEnd(at: 0.5), at: Date(), madeOn: checksum) }
        try fixture.startOver()
        let original = try AudioEditPackage.keepOriginal(ofAudioFile: file, inPackage: package, at: Date())
        for base in ["before the save", checksum] {
            try fixture.changeEdits { list in
                list.keepOriginal(original)
                list.record(.trimEnd(at: 0.75), at: Date(), madeOn: base)
            }
            if base != checksum { try fixture.startOver() }
        }
        let rows = await OpenList(of: fixture), earlier = try XCTUnwrap(rows.edits.first { $0.audio?.edits?.original == nil })
        let changed = await rows.answer(earlier, isDeleting: false)
        XCTAssertNotNil(changed, rows.model.problem ?? "")
        let today = try XCTUnwrap(rows.edits.first { $0.audio?.edits?.original != nil && $0.audio?.edits?.file.checksum == checksum })
        let restored = await rows.answer(today, isDeleting: false)
        XCTAssertNotNil(restored, rows.model.problem ?? "")
        let active = try Data(contentsOf: AudioEditPackage.historyURL(in: package))
        XCTAssertEqual(AudioEditHistoryStore.history(in: active)?.list(for: file)?.entries.first?.edit, .trimEnd(at: 0.75))
    }

    /// Matching edits can still be missing their live sound after a
    /// partial restore. A repeat Put Back repairs it without new edits.
    func testPuttingBackTheSameEditsRepairsAMissingSound() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = started.package
        try started.bringAudioBack()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let first = await list.answer(row, isDeleting: false)
        XCTAssertNotNil(first, list.model.problem ?? "")
        let before = try files(in: package), live = package.appendingPathComponent(started.take)
        try FileManager.default.removeItem(at: live)
        let repaired = await list.answer(row, isDeleting: false)
        XCTAssertEqual(repaired, KeptCopyWording.putBack(.done(setAside: false)))
        XCTAssertEqual(try files(in: package), before)

        // If a later recording took the name, never claim the edits
        // are already the same or replace the new recording.
        let replacement = Data("another take".utf8)
        try replacement.write(to: live)
        let refused = await list.answer(row, isDeleting: false)
        XCTAssertNil(refused)
        XCTAssertEqual(try Data(contentsOf: live), replacement)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(started.kept)), started.sound)
    }

    /// Whatever stops a Put Back on its way, every sound stays, and so do the edits in the editor: while a sound is copied, as
    /// today's own are put aside, and as the history is written. The next try does it all.
    func testAPutBackThatFailsLosesNothing() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = started.package
        try started.bringAudioBack()
        try await insertSound(lasting: 0.5, at: 2, in: fixture)
        let list = await OpenList(of: fixture), edits = try XCTUnwrap(list.edits.first), rows = Set(list.model.copies.map(\.id))
        let before = try files(in: package), takes = try AudioEditPackage.allTakes(inPackage: package)
        /// Checks that all is as it was, but for further copies of what is there.
        func assertNothingIsLost(_ what: String) async throws {
            let now = try files(in: package)
            for (path, bytes) in before { XCTAssertEqual(now[path], bytes, "\(what): \(path)") }
            XCTAssertEqual(try AudioEditPackage.allTakes(inPackage: package), takes, what)
            await list.model.reload()
            XCTAssertTrue(rows.isSubset(of: list.model.copies.map(\.id)), what)
        }

        struct Stopped: Error {}
        let setAside = try XCTUnwrap(edits.audio?.edits)
        do {
            _ = try await AudioEditSession.putBack(
                setAside, in: fixture.book, makeProcessor: fixture.library.audioEditProcessorFactory(), requiring: {},
                copyingBy: { source, copy in
                    try Data(contentsOf: source).prefix(100).write(to: copy)
                    throw Stopped()
                }
            )
            XCTFail("The edits came back without their sound")
        } catch is Stopped {}
        try await assertNothingIsLost("a sound copied half")

        let folder = package.appendingPathComponent(AudioEditPackage.setAsideTakesFolder), history = AudioEditPackage.historyURL(in: package)
        let troubles: [(what: String, item: URL, on: [FileAttributeKey: Any], off: [FileAttributeKey: Any])] = [
            ("today's sound not put aside", folder, [.posixPermissions: 0o555], [.posixPermissions: 0o755]),
            ("a history not written", history, [.immutable: true], [.immutable: false]),
        ]
        for trouble in troubles {
            try FileManager.default.setAttributes(trouble.on, ofItemAtPath: trouble.item.path)
            let said = await list.answer(edits, isDeleting: false)
            try FileManager.default.setAttributes(trouble.off, ofItemAtPath: trouble.item.path)
            XCTAssertNil(said, trouble.what)
            XCTAssertEqual(list.model.problem, KeptCopyWording.unavailable, trouble.what)
            try await assertNothingIsLost(trouble.what)
        }

        let said = await list.answer(edits, isDeleting: false)
        XCTAssertEqual(said, "The edits are back in Edit Audio. The edits that were there are now in this list.", list.model.problem ?? "")
        XCTAssertEqual([list.edits.count, list.sounds.count], [2, 2])
        let after = try files(in: package)
        XCTAssertEqual(after[started.take], started.sound)
        for take in takes { XCTAssertEqual(after[AudioEditPackage.setAsideCopy(ofTake: take)], before[take], "today's own sound") }
    }

    /// A file provider can exchange the book after the preview has
    /// passed. Keep the edits already in the editor and roll back the take.
    func testAReplacementDuringPutBackLeavesTheEditorAsItWas() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = fixture.package
        try started.bringAudioBack()
        let checksum = try XCTUnwrap(AudioEditPackage.checksum(of: fixture.book.fileInPackage, in: package))
        try fixture.changeEdits { $0.record(.trimEnd(at: 3), at: Date(), madeOn: checksum) }
        let editor = AudioEditPackage.historyURL(in: package), before = try Data(contentsOf: editor)
        let list = await OpenList(of: fixture), edits = try XCTUnwrap(list.edits.first?.audio?.edits)
        let book = fixture.book, replacement = Data("a new recording".utf8)
        do {
            _ = try await AudioEditSession.putBack(
                edits, in: book, makeProcessor: fixture.library.audioEditProcessorFactory(), requiring: {},
                copyingBy: { source, destination in
                    try FileManager.default.copyItem(at: source, to: destination)
                    try replacement.write(to: book.bookFileURL, options: .atomic)
                }
            )
            XCTFail("The restored edits describe the file that was replaced")
        } catch AudioEditError.editDoesNotFit {}
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), replacement)
        XCTAssertEqual(try Data(contentsOf: editor), before)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(started.kept)), started.sound)
        XCTAssertTrue(try AudioEditPackage.allTakes(inPackage: package).isEmpty)
    }

    /// Displacing a legacy list with no known base would strand it in
    /// Kept Copies. Leave it in the editor where it can still be used.
    func testPutBackCannotStrandAnUnconfirmedList() async throws {
        let started = try await startedOver(), fixture = started.fixture
        try started.bringAudioBack()
        try fixture.changeEdits { $0.record(.trimEnd(at: 3), at: Date()) }
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let before = try files(in: fixture.package)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(try files(in: fixture.package), before)
    }

    /// Don't set aside a list that cannot be restored because the
    /// recording for one of its redo steps is still missing.
    func testPutBackWaitsForAMissingSoundOfTodaysEdits() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = started.package
        try started.bringAudioBack()
        let missing = try fixture.recordTake("waiting")
        try fixture.changeEdits { list in XCTAssertNotNil(list.undo(at: Date())) }
        try FileManager.default.removeItem(at: package.appendingPathComponent(missing))
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let before = try files(in: package)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, KeptCopyWording.soundIsMissing)
        XCTAssertEqual(try files(in: package), before)
    }

    /// A copy can play over its own original, yet the file in the book
    /// can be an unrelated replacement. It must never inherit those edits.
    func testAnOriginalCanBeHeardWithoutEditingAnUnrelatedReplacement() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        let file = fixture.book.fileInPackage, audio = fixture.book.bookFileURL
        let original = try AudioEditPackage.keepOriginal(ofAudioFile: file, inPackage: package, at: Date())
        let checksum = try XCTUnwrap(AudioEditPackage.checksum(of: file, in: package))
        try fixture.changeEdits { list in
            list.keepOriginal(original)
            list.record(.trimEnd(at: 0.5), at: Date(), madeOn: checksum)
        }
        try fixture.startOver()
        try FileManager.default.removeItem(at: audio)
        try AudioTestFixtures.writeIdentityRamp(to: audio, frames: Int(2 * AudioEditorTestBook.rate), sampleRate: AudioEditorTestBook.rate)
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let before = try files(in: package)
        await list.model.playOrStop(row)
        XCTAssertEqual(list.model.playing, row.id)
        list.model.stop()
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, KeptCopyWording.editsDoNotFit)
        XCTAssertEqual(try files(in: package), before)
    }

    /// A kept take can be replaced with a link before a preview. No
    /// audio from the target should ever get as far as the player.
    func testPlayRefusesALinkInPlaceOfAnInsertedRecording() async throws {
        let started = try await startedOver(), fixture = started.fixture, package = fixture.package
        try started.bringAudioBack()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let kept = package.appendingPathComponent(started.kept)
        try FileManager.default.removeItem(at: kept)
        try FileManager.default.createSymbolicLink(at: kept, withDestinationURL: fixture.book.bookFileURL)
        await list.model.playOrStop(row)
        XCTAssertTrue(list.players.flatMap(\.plays).isEmpty)
        XCTAssertNotNil(list.model.problem)
        XCTAssertNil(list.model.playing)
    }

    /// Edits that were made in other audio than the book has now are neither put back nor heard: the editor would only ask to
    /// start over again.
    func testEditsMadeInOtherAudioStayWhereTheyAre() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        let edits = try XCTUnwrap(list.edits.first), before = try files(in: started.package)
        let reason = "TextMouth can't match these edits to the book's current audio."

        let said = await list.answer(edits, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, reason)
        list.model.problem = nil
        await list.model.playOrStop(edits)
        XCTAssertEqual(list.model.problem, reason)
        XCTAssertNil(list.model.playing)
        XCTAssertEqual(list.players.flatMap(\.plays), [])
        XCTAssertEqual(try files(in: started.package), before)
    }

    /// A rename alone is harmless when the bytes are those of the copy.
    func testARenamedFileStillAcceptsItsOwnEdits() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), old = "Harbour Survey.aac"
        let checksum = try XCTUnwrap(AudioEditPackage.checksum(of: fixture.book.fileInPackage, in: fixture.package))
        try fixture.changeEdits(of: old) { $0.record(.trimEnd(at: 0.5), at: Date(), madeOn: checksum) }
        try fixture.startOver(old)
        let list = await OpenList(of: fixture), edits = try XCTUnwrap(list.edits.first)
        XCTAssertEqual(KeptCopyWording.name(edits.kind), "Audio edits")

        let said = await list.answer(edits, isDeleting: false)
        XCTAssertEqual(said, "The edits are back in Edit Audio.", list.model.problem ?? "")
        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        XCTAssertEqual(session.duration, 0.5, accuracy: 0.001)
        session.close()
    }

    /// Replacing a track can leave its previous file elsewhere in the
    /// package. That path is no longer a choice in Edit Audio.
    func testAPreviousTrackStillOnDiskIsNotAChoiceInTheBook() async throws {
        let fixture = try trackBook(), old = "retired/b.wav", package = fixture.package
        let elsewhere = package.appendingPathComponent(old)
        try FileManager.default.createDirectory(at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: package.appendingPathComponent("audio/b.wav"), to: elsewhere)
        let checksum = try XCTUnwrap(AudioEditPackage.checksum(of: old, in: package))
        try fixture.changeEdits(of: old) { $0.record(.trimEnd(at: 0.5), at: Date(), madeOn: checksum) }
        try fixture.startOver(old)
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first), before = try files(in: package)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, KeptCopyWording.editsDoNotFit)
        XCTAssertEqual(try files(in: package), before)
    }

    /// Duration alone can't identify the recording of an older copy
    /// that has no checksum and no original of its own.
    func testAMatchingLengthCannotIdentifyUnconfirmedAudio() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        try fixture.changeEdits { $0.record(.trimEnd(at: 0.5), at: Date()) }
        try fixture.startOver()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        XCTAssertFalse(list.model.canPutBack(row))
        XCTAssertEqual(row.audio?.canBeHeard, false)
        XCTAssertTrue(KeptCopyWording.row(row).hasSuffix(KeptCopyWording.editsDoNotFit))
        let before = try files(in: fixture.package)
        await list.model.playOrStop(row)
        XCTAssertNil(list.model.playing)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(try files(in: fixture.package), before)
    }

    /// A replacement can have both the size and date the editor cached.
    /// Change one sample in a valid recording and restore its date.
    func testTheSameSizeAndDateDoNotMakeAnotherRecordingTheEditors() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), audio = fixture.book.bookFileURL
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: audio.path)
        let checksum = try XCTUnwrap(AudioEditPackage.knownChecksum(of: fixture.book.fileInPackage, in: fixture.package))
        try fixture.changeEdits { $0.record(.trimEnd(at: 0.5), at: date, madeOn: checksum) }
        try fixture.startOver()
        var bytes = try Data(contentsOf: audio)
        let sample = try XCTUnwrap(bytes.popLast())
        bytes.append(sample ^ 1)
        try bytes.write(to: audio, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: audio.path)
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first), before = try files(in: fixture.package)
        await list.model.playOrStop(row)
        XCTAssertNil(list.model.playing)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(try files(in: fixture.package), before)
    }

    // MARK: - Delete

    /// Even valid JSON may be the wrong history. Its name still records
    /// which bytes identified the selected track before the replacement.
    func testAChangedKeptHistoryCannotReleaseATake() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        try fixture.recordTake("voice")
        try fixture.startOver()
        let list = await OpenList(of: fixture), history = try XCTUnwrap(list.edits.first)
        let replaced = Data(#"{"version":1,"files":[]}"#.utf8)
        try replaced.write(to: history.id, options: .atomic)
        await list.model.reload()
        let row = try XCTUnwrap(list.sounds.first)
        XCTAssertEqual(row.audio?.hold, .kept)
        XCTAssertThrowsError(try row.delete(in: package, preserving: fixture.book.bookFileURL))
        XCTAssertEqual(try Data(contentsOf: row.id), Data("voice".utf8))
    }

    /// A history from another device can arrive before its saved sounds.
    /// Dropping redo must keep a second way to reach the only local take.
    func testDiscardingRedoKeepsTheOnlyTakeOfAnOlderHistory() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        let take = try fixture.recordTake("redo")
        let history = AudioEditPackage.historyURL(in: package)
        _ = try XCTUnwrap(SavedFile.preserveUnusable(history, bytes: Data(contentsOf: history), marker: ".set-aside-"))
        try fixture.changeEdits { list in
            XCTAssertNotNil(list.undo(at: Date()))
            list.record(.trimEnd(at: 0.2), at: Date())
        }
        let kept = AudioEditPackage.setAsideCopy(ofTake: take)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(kept)), Data("redo".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent(take).path))
    }

    /// If an unreadable copy may need a sound and it can't be backed up,
    /// keep the live sound even after the new edits have been written.
    func testRetiringATakeCannotReplaceADifferentKeptSound() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        let take = try fixture.recordTake("here"), kept = AudioEditPackage.setAsideCopy(ofTake: take)
        let file = package.appendingPathComponent(kept)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false)
        try Data("there".utf8).write(to: file)
        let history = AudioEditPackage.historyURL(in: package)
        _ = try XCTUnwrap(SavedFile.preserveUnusable(history, bytes: Data("damaged".utf8)))
        try fixture.changeEdits { list in
            XCTAssertNotNil(list.undo(at: Date()))
            list.record(.trimEnd(at: 0.2), at: Date())
        }
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(take)), Data("here".utf8))
        XCTAssertEqual(try Data(contentsOf: file), Data("there".utf8))
    }

    /// A process already changing the package holds the directory open,
    /// even when its next rename will give edits.json another inode.
    func testAnotherWriterKeepsItsTurnUntilDeletionCanCheckAgain() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        try fixture.recordTake("voice")
        try fixture.startOver()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let before = try files(in: package)
        let descriptor = open(package.path, O_RDONLY | O_DIRECTORY)
        guard descriptor >= 0 else { return XCTFail("The fixture's package was not opened") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return XCTFail("The package could not be locked") }
        XCTAssertThrowsError(try row.delete(in: package, preserving: fixture.book.bookFileURL))
        XCTAssertThrowsError(try fixture.changeEdits { $0.record(.trimEnd(at: 0.3), at: Date()) })
        XCTAssertEqual(try files(in: package), before)
        XCTAssertEqual(flock(descriptor, LOCK_UN), 0)
        try row.delete(in: package, preserving: fixture.book.bookFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: row.id.path))
    }

    /// A writer from before the package lock can still replace a history
    /// while its sound is being copied. Its new history and take must stay.
    func testStartOverDoesNotOverwriteAHistoryChangedWhileCopying() throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        let take = try fixture.recordTake("voice"), file = fixture.book.fileInPackage
        let path = AudioEditPackage.historyURL(in: package)
        let other = Data(#"{"version":99,"files":[]}"#.utf8)
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: file) { history in
            _ = try AudioEditPackage.keepSetAside(XCTUnwrap(history.list(for: file)), inPackage: package)
            try other.write(to: path, options: .atomic)
            history.removeList(for: file)
        })
        XCTAssertEqual(try Data(contentsOf: path), other)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(take)), Data("voice".utf8))
    }

    /// The question was for a package, not whatever now has its name,
    /// even if its audioEdits directory was carried into the replacement.
    func testAQuestionDoesNotFollowACopyIntoAnotherPackage() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), package = fixture.package
        try fixture.recordTake("voice")
        try fixture.startOver()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let old = package.deletingLastPathComponent().appendingPathComponent("Retired.tmb")
        try FileManager.default.moveItem(at: package, to: old)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: AudioEditPackage.folder(in: old), to: AudioEditPackage.folder(in: package))
        let before = try files(in: package)
        XCTAssertThrowsError(try row.delete(in: package, preserving: fixture.book.bookFileURL))
        XCTAssertEqual(try files(in: package), before)
    }

    /// A kept edit can be restored until the listener explicitly gives
    /// up that list. The two deletions each ask about just one file.
    func testDeleteAsksAndTakesOnlyTheFileItNames() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        let edits = try XCTUnwrap(list.edits.first), sound = try XCTUnwrap(list.sounds.first)
        var expected = try files(in: started.package)
        XCTAssertEqual(sound.audio?.hold, .kept)
        let refused = await list.answer(sound, isDeleting: true)
        XCTAssertNil(refused)
        XCTAssertEqual(list.model.problem, KeptCopyWording.reason(.kept))
        XCTAssertEqual(try files(in: started.package), expected)

        let synced = KeptCopiesModel.Question(copy: edits, isDeleting: true, isSynced: true)
        let scope = "This deletes all the edits in this copy, including any for other tracks. The sound files stay."
        let sync = "TextMouth will send this deletion to your other devices. A device can keep a sound its edits still need."
        XCTAssertEqual(synced.message, "\(scope) \(sync) You can't undo this.")
        for row in [edits, sound] {
            let before = list.model.copies
            let current = try XCTUnwrap(before.first { $0.id == row.id })
            XCTAssertNil(current.audio?.hold)
            list.model.ask(about: current, isDeleting: true)
            let question = try XCTUnwrap(list.model.question)
            XCTAssertEqual(question.title, "Delete \(current.label) permanently?")
            XCTAssertEqual(question.message, (row.id == edits.id ? scope + " " : "") + "You can't undo this.")
            XCTAssertEqual(question.answer, "Delete")
            list.model.question = nil
            XCTAssertEqual(try files(in: started.package), expected, "Cancel changed something")
            let said = await list.answer(current, isDeleting: true)
            XCTAssertEqual(said, "Deleted \(current.label).", list.model.problem ?? "")
            expected[row.path] = nil
            XCTAssertEqual(try files(in: started.package), expected)
            XCTAssertEqual(list.model.returnRow(for: row.id, before: before), row.id == edits.id ? sound.id : nil)
        }
    }

    /// A stale question must see every list in a new copy, including
    /// ambiguous tracks, redo, and layouts this version cannot read.
    func testAHistoryArrivingAfterTheQuestionProtectsItsSound() async throws {
        let fixture = try trackBook(), package = fixture.package
        let take = try fixture.recordTake("supper", in: "audio/a.wav")
        try fixture.changeEdits(of: "audio/a.wav") { _ = $0.undo(at: Date()) }
        try fixture.changeEdits(of: "audio/b.wav") { $0.record(.trimEnd(at: 1), at: Date()) }
        let history = AudioEditPackage.historyURL(in: package), bytes = try Data(contentsOf: history)
        try AudioEditHistoryStore.update(package: package, bookFile: fixture.book.fileInPackage) { edits in
            try AudioEditPackage.keepTakes([take], inPackage: package)
            edits = AudioEditHistory()
        }
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.sounds.first)
        XCTAssertNil(row.audio?.hold)
        let question = KeptCopiesModel.Question(copy: row, isDeleting: true)
        let copy = LibraryIndexQuarantine.copyURL(for: history, at: Date(), marker: ".set-aside-")
        // Valid JSON with an unfamiliar spelling of a take is no proof
        // that the recording is unused. This one resolves to the same file.
        let text = String(decoding: bytes, as: UTF8.self)
        let alternate = AudioEditPackage.takesFolder + "/../takes/" + (take as NSString).lastPathComponent
        let alias = Data(text.replacingOccurrences(of: take, with: alternate).utf8)
        XCTAssertNotEqual(alias, bytes)
        for incoming in [bytes, alias, Data(#"{"version":99,"files":[]}"#.utf8), Data("broken".utf8)] {
            try incoming.write(to: copy, options: .atomic)
            let said = await list.model.carryOut(question)
            XCTAssertNil(said)
            XCTAssertEqual(list.model.problem, KeptCopyWording.reason(.kept))
            XCTAssertEqual(try Data(contentsOf: row.id), Data("supper".utf8))
            await list.model.reload()
            XCTAssertEqual(list.sounds.first?.audio?.hold, .kept)
        }
    }

    /// A sound that an edit in the editor uses can't be deleted, nor one of an edit that was undone there, which Redo would
    /// bring back. Its row says why. A row from before the edits came back is refused for the same reason.
    func testASoundThatTheEditorUsesCannotBeDeleted() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        let edits = try XCTUnwrap(list.edits.first), unheld = try XCTUnwrap(list.sounds.first)
        let reason = "It can't be deleted, because edits in Edit Audio still use it."
        XCTAssertEqual(unheld.audio?.hold, .kept)
        try started.bringAudioBack()
        _ = await list.answer(edits, isDeleting: false)

        let said = await list.answer(unheld, isDeleting: true)
        XCTAssertNil(said)
        XCTAssertEqual(list.model.problem, reason)
        XCTAssertEqual(try files(in: started.package)[started.kept], started.sound)

        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        for isUndone in [false, true] {
            if isUndone { try await session.undo() }
            await list.model.reload()
            let row = try XCTUnwrap(list.sounds.first)
            XCTAssertEqual(row.audio?.hold, .inUse, "undone: \(isUndone)")
            XCTAssertEqual(KeptCopyWording.row(row), "\(row.label). \(reason)")
        }
        // After the editor drops the redo, the kept list still needs it.
        try await session.perform(.trimEnd(at: 5))
        session.close()
        await list.model.reload()
        XCTAssertEqual(try XCTUnwrap(list.sounds.first).audio?.hold, .kept)
    }

    /// While changes of the book may still be on their way from another device, or the editor's own can't be read, no sound
    /// goes: they may use it. That is asked again after the question.
    func testASoundThatUnknownEditsMayUseCannotBeDeleted() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), history = AudioEditPackage.historyURL(in: fixture.package)
        let kept = AudioEditPackage.setAsideCopy(ofTake: try fixture.recordTake("a correction"))
        try fixture.startOver()
        let today = try Data(contentsOf: history)
        let list = await OpenList(of: fixture)
        _ = await list.answer(try XCTUnwrap(list.edits.first), isDeleting: true)
        let unheld = try XCTUnwrap(list.sounds.first)
        XCTAssertNil(unheld.audio?.hold)
        /// Checks that the row gives `reason`, and that the answer to a question asked before deletes nothing.
        func assertItStays(_ reason: String, _ what: String) async throws {
            await list.model.reload()
            XCTAssertEqual(try KeptCopyWording.row(XCTUnwrap(list.sounds.first)), "\(unheld.label). \(reason)", what)
            let said = await list.answer(unheld, isDeleting: true)
            XCTAssertNil(said, what)
            XCTAssertEqual(list.model.problem, reason, what)
            XCTAssertEqual(try files(in: fixture.package)[kept], Data("a correction".utf8), what)
        }

        let arriving = "It can't be deleted yet, because changes from your other devices may still be on their way."
        list.model.awaitsVersion = { _ in true }
        try await assertItStays(arriving, "a version of the book is still to come")
        list.model.awaitsVersion = { _ in false }
        let wasOn = SyncActivity.isOn
        defer { SyncActivity.set(wasOn) }
        SyncActivity.set(true)
        try fixture.book.writeSyncPointer(away: ["audioEdits/takes/another.caf"])
        try await assertItStays(arriving, "a file of the book is still to come")
        SyncActivity.set(false)
        try await assertItStays(arriving, "the sync stopped mid-download")
        try fixture.book.writeSyncPointer(away: [], here: [kept])
        SyncActivity.set(wasOn)

        let unreadable = "It can't be deleted, because the edits in Edit Audio can't be read, and may use it."
        for damaged in ["not a history", #"{"version":99,"lanes":[]}"#] {
            try Data(damaged.utf8).write(to: history)
            try await assertItStays(unreadable, damaged)
        }

        try today.write(to: history)
        await list.model.reload()
        let said = await list.answer(try XCTUnwrap(list.sounds.first), isDeleting: true)
        XCTAssertEqual(said, "Deleted \(unheld.label).", list.model.problem ?? "")
    }

    /// The sync is told of each file that goes. Untold, it would take the file for lost and bring it back.
    func testTheSyncIsToldOfADeletion() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        try fixture.recordTake("a correction")
        try fixture.startOver()
        let list = await OpenList(of: fixture), rows = list.model.copies
        XCTAssertEqual(rows.map(\.travels), [true, true])
        try fixture.book.writeSyncPointer(away: [], here: rows.map(\.path))
        for row in list.edits + list.sounds {
            let said = await list.answer(row, isDeleting: true)
            XCTAssertNotNil(said, list.model.problem ?? "")
        }
        XCTAssertEqual(StoreFetch.pointer(in: fixture.package)?.deleted?.keys.sorted(), rows.map(\.path).sorted())
    }

    /// Two real packages and a private, in-process sync folder. Changes
    /// on either device can be uploaded as the next version.
    private func secondDevice(for fixture: AudioEditorTestBook) async throws -> (URL, StoreFetch, (URL) throws -> String) {
        let mac = fixture.package
        let bookID = fixture.book.id, file = fixture.book.fileInPackage, storeID = UUID()
        let sandbox = try makeSandboxDirectory("Set Aside Elsewhere"), phone = sandbox.appendingPathComponent("Phone.tmb", isDirectory: true)
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("Sent"))
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("Fetched"))
        /// Sends what `package` holds as the book's next version, and gives that one's name.
        func send(_ package: URL) throws -> String {
            let result = try backup.back(up: package, bookID: bookID, source: file)
            try backup.markUploaded(package: package, bookID: bookID, result: result)
            return result.manifestName
        }
        for package in [mac, phone] {
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: package.appendingPathComponent(TextMouthPaths.bookInfoFileName))
        }

        let pointer = StorePointer(formatVersion: 1, storeID: storeID, bookID: bookID, manifest: try send(mac), files: [])
        try StoreFetch.write(pointer, in: phone)
        try await fetch.fetch(package: phone)
        return (phone, fetch, send)
    }

    /// Another device can have edits that it never sent, and that still use a sound that was put aside and deleted here. It keeps
    /// the sound at its own place, and sends it back with them (FU108).
    func testAnotherDevicesUnsentEditsKeepASoundThatIsDeletedHere() async throws {
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), mac = fixture.package, file = fixture.book.fileInPackage
        let sound = Data("one spoken correction".utf8), take = try fixture.recordTake("one spoken correction")
        let (phone, fetch, send) = try await secondDevice(for: fixture)
        try AudioEditHistoryStore.update(package: phone, bookFile: file) { history in
            var list = try XCTUnwrap(history.list(for: file))
            list.record(.trimEnd(at: 3), at: Date())
            history.setList(list)
        }

        // Here the edits are started over, and then the sound is deleted. The phone takes one version after the other.
        try fixture.startOver()
        _ = try await fetch.update(package: phone, to: try send(mac), takesDerivedText: true, source: file)
        let kept = phone.appendingPathComponent(AudioEditPackage.setAsideCopy(ofTake: take))
        XCTAssertEqual(try Data(contentsOf: kept), sound)
        let list = await OpenList(of: fixture)
        _ = await list.answer(try XCTUnwrap(list.edits.first), isDeleting: true)
        let said = await list.answer(try XCTUnwrap(list.sounds.first), isDeleting: true)
        XCTAssertNotNil(said, list.model.problem ?? "")
        _ = try await fetch.update(package: phone, to: try send(mac), takesDerivedText: true, source: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the deletion never reached the phone")
        XCTAssertEqual(try Data(contentsOf: phone.appendingPathComponent(take)), sound)

        _ = try await fetch.update(package: mac, to: try send(phone), takesDerivedText: true, source: file)
        XCTAssertEqual(try Data(contentsOf: mac.appendingPathComponent(take)), sound)
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: mac, bookFile: file) else {
            return XCTFail("The phone's edits didn't come")
        }
        XCTAssertEqual(history.list(for: file)?.entries.count, 2)
    }

    /// Check the actual files independently of the rows and the code
    /// that decides whether deletion is offered. Include every redo.
    private func checkSounds(in package: URL, recorded: [String: Data], step: String) throws {
        let history = AudioEditPackage.historyURL(in: package)
        let saved = try AudioEditPackage.historyCopies(inPackage: package)
        for file in [history] + saved.map(\.file) {
            let edits = try XCTUnwrap(AudioEditHistoryStore.history(in: Data(contentsOf: file)), step)
            for list in edits.files {
                if let original = list.original {
                    XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(original.file).path), step)
                }
                for entry in list.entries.dropFirst(list.baseCursor) {
                    guard let take = entry.edit.take?.file else { continue }
                    let bytes = try XCTUnwrap(recorded[take], step)
                    let live = package.appendingPathComponent(take)
                    let kept = package.appendingPathComponent(AudioEditPackage.setAsideCopy(ofTake: take))
                    let source = file != history && FileManager.default.fileExists(atPath: kept.path) ? kept : live
                    XCTAssertEqual(try Data(contentsOf: source), bytes, step)
                }
            }
        }
    }

    /// Mix actual saves, history changes and two-way sync. The seed
    /// fixes command order. Reopening every time catches state that
    /// only worked while an in-memory list or a cached asset survived.
    func testSeededOrdersKeepEveryReachableRecordingOnBothDevices() async throws {
        try TestMachine.skipUnlessGitHubRunner("Repeated edits and renders of a silent test book")
        enum Action: CaseIterable { case record, edit, undo, redo, save, startOver, putBack, deleteList, deleteSound, sync }
        var random = SeededGenerator(state: 127)
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self), mac = fixture.package, file = fixture.book.fileInPackage
        try AudioEditHistoryStore.update(package: mac, bookFile: file) { $0.policyOverride = .keep }
        try await insertSound(lasting: 0.1, at: 0, in: fixture)
        let first = try XCTUnwrap(AudioEditPackage.allTakes(inPackage: mac).first)
        var recorded = [first: try Data(contentsOf: mac.appendingPathComponent(first))]
        let (phone, fetch, send) = try await secondDevice(for: fixture)
        for round in 1...6 {
            for action in Action.allCases.shuffled(using: &random) {
                let step = "Seed 127, round \(round), \(action)"
                switch action {
                case .record:
                    try await insertSound(lasting: 0.1 + Double(round) / 100, at: 0, in: fixture)
                    let added = try AudioEditPackage.allTakes(inPackage: mac).filter { recorded[$0] == nil }
                    XCTAssertEqual(added.count, 1, step)
                    let take = try XCTUnwrap(added.first, step)
                    recorded[take] = try Data(contentsOf: mac.appendingPathComponent(take))
                case .edit, .undo, .redo, .save:
                    let editor = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
                    defer { editor.close() }
                    if action == .edit { try await editor.perform(.insertSilence(at: 0, duration: 0.1)) }
                    if action == .undo { try await editor.undo() }
                    if action == .redo { try await editor.redo() }
                    if action == .save, editor.hasUnsavedEdits { _ = try await editor.save() }
                case .startOver:
                    let history = try Data(contentsOf: AudioEditPackage.historyURL(in: mac))
                    if AudioEditHistoryStore.history(in: history)?.list(for: file)?.hasEdits == true { try fixture.startOver() }
                case .putBack, .deleteList, .deleteSound:
                    let list = await OpenList(of: fixture)
                    let candidates = action == .deleteSound ? list.sounds : list.edits
                    if let row = candidates.randomElement(using: &random) {
                        let said = await list.answer(row, isDeleting: action != .putBack)
                        if row.audio?.hold != nil { XCTAssertNil(said, step) }
                    }
                case .sync:
                    // A second editor adds a small edit and sends it back.
                    _ = try await fetch.update(package: phone, to: send(mac), takesDerivedText: true, source: file)
                    let checksum = try XCTUnwrap(AudioEditPackage.checksum(of: file, in: phone), step)
                    try AudioEditHistoryStore.update(package: phone, bookFile: file) { history in
                        var list = history.listOrNew(for: file)
                        list.record(.insertSilence(at: 0, duration: 0.1), at: Date(), madeOn: checksum)
                        history.setList(list)
                    }
                    _ = try await fetch.update(package: mac, to: send(phone), takesDerivedText: true, source: file)
                }
                try checkSounds(in: mac, recorded: recorded, step: step)
                try checkSounds(in: phone, recorded: recorded, step: step)
            }
        }
    }

    /// The question was answered while the book was free. Another
    /// window can begin editing before the sync answers its own query.
    func testAnEditorOpeningDuringTheSyncCheckStopsBothChanges() async throws {
        let started = try await startedOver(), fixture = started.fixture
        try started.bringAudioBack()
        let list = await OpenList(of: fixture), row = try XCTUnwrap(list.edits.first)
        let activity = fixture.library.audioEditActivity, before = try files(in: fixture.package)
        for deleting in [true, false] {
            var editor: AudioEditActivity.Lease?
            list.model.awaitsVersion = { id in
                editor = activity.lease(id)
                return false
            }
            let said = await list.answer(row, isDeleting: deleting)
            XCTAssertNotNil(editor)
            editor?.end()
            XCTAssertNil(said)
            XCTAssertEqual(try files(in: fixture.package), before)
        }
    }

    /// Putting edits back while an incoming list is still in transit
    /// would let two different edits claim the same file.
    func testPutBackWaitsForAnIncomingHistory() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        try started.bringAudioBack()
        let row = try XCTUnwrap(list.edits.first), before = try files(in: started.package)
        list.model.awaitsVersion = { _ in true }
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNil(said)
        XCTAssertEqual(try files(in: started.package), before)
    }

    /// The sync leaves a book alone that is in use. So it is in use before the first of its files changes until after the last, in
    /// a Put Back and in a deletion.
    func testTheSyncLeavesTheBookAloneWhileItsCopiesChange() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        let edits = try XCTUnwrap(list.edits.first), library = fixture.library, id = fixture.book.id
        try started.bringAudioBack()
        var isBusy: [Bool] = []
        let watch = list.model.$isWorking.dropFirst().sink { _ in isBusy.append(library.isBookBusyForSync(id)) }
        defer { watch.cancel() }
        for isDeleting in [false, true] {
            isBusy = []
            let said = await list.answer(edits, isDeleting: isDeleting)
            XCTAssertNotNil(said, list.model.problem ?? "")
            XCTAssertEqual(isBusy, [true, true], "as the work began and ended, deleting: \(isDeleting)")
            XCTAssertFalse(library.isBookBusyForSync(id))
        }
    }

    // MARK: - Export

    /// An export is a whole file of its own, called by what it holds.
    func testEachCopyIsExportedWhole() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture), before = try files(in: started.package)
        let edits = try XCTUnwrap(list.edits.first), sound = try XCTUnwrap(list.sounds.first)
        let expected = [(edits, "Audio edits", "json"), (sound, "Recorded or pasted sound", (started.take as NSString).pathExtension)]
        for (copy, name, type) in expected {
            let folder = try makeSandboxDirectory("Set Aside Export")
            let said = await list.model.export(copy, to: folder)
            XCTAssertNotNil(said, list.model.problem ?? "")
            let exported = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            XCTAssertEqual(exported.count, 1)
            let file = try XCTUnwrap(exported.first)
            XCTAssertTrue(file.lastPathComponent.hasPrefix(name), file.lastPathComponent)
            XCTAssertEqual(file.lastPathComponent.components(separatedBy: started.fixture.book.title).count, 2)
            XCTAssertFalse(file.lastPathComponent.contains(started.name), file.lastPathComponent)
            XCTAssertEqual(file.pathExtension, type)
            XCTAssertEqual(try Data(contentsOf: file), before[copy.path])
        }
    }

    // MARK: - Playing

    /// A sound is heard by itself, and edits over the book's audio, each from its start. A book that plays is paused for it, and
    /// stays so. While a copy is heard the book is in use, so that no sync takes a file from under it.
    func testACopyIsHeardFromItsStart() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        try started.bringAudioBack()
        let reader = list.readingBook(), sound = try XCTUnwrap(list.sounds.first), edits = try XCTUnwrap(list.edits.first)
        for (copy, seconds) in [(sound, 1.0), (edits, 11.0)] {
            await list.model.playOrStop(copy)
            XCTAssertNil(list.model.problem)
            XCTAssertEqual(list.model.playing, copy.id)
            XCTAssertFalse(list.model.isLoading)
            let player = try XCTUnwrap(list.players.last)
            XCTAssertEqual(player.loadedFrames, [Int64(seconds * AudioEditorTestBook.rate)])
            XCTAssertEqual(player.plays, [FakeAudioEditorPlayer.Play(from: 0, until: nil)])
            player.tick(to: 0.5)
            XCTAssertEqual(list.model.playing, copy.id)
            XCTAssertTrue(fixture.library.isBookBusyForSync(fixture.book.id))
        }
        XCTAssertEqual(list.players.map(\.isClosed), [true, false], "the edits took over from the sound")

        list.players.last?.finishPlaying(at: 11)
        XCTAssertNil(list.model.playing)
        XCTAssertFalse(fixture.library.isBookBusyForSync(fixture.book.id))
        XCTAssertEqual(reader.pauses, 1)
        XCTAssertFalse(reader.isPlaying)
    }

    /// Neither preview may erase the filters or silence that a separate
    /// editor made. The sentry stands in for one of its computed files.
    func testPlayAndPutBackLeaveTheEditorsScratchFilesAlone() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        try started.bringAudioBack()
        let row = try XCTUnwrap(list.edits.first)
        let scratch = try AudioEditScratch.folder(for: fixture.book.id), file = scratch.appendingPathComponent("filter.caf")
        defer { AudioEditScratch.remove(for: fixture.book.id) }
        let bytes = Data("another session".utf8)
        try bytes.write(to: file)
        await list.model.playOrStop(row)
        list.model.stop()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let said = await list.answer(row, isDeleting: false)
        XCTAssertNotNil(said, list.model.problem ?? "")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    /// A copy that is heard stops for what comes next: its own command again, a question, the iPhone's two-finger double tap, the
    /// end of the list, and a book that begins to play.
    func testWhatStopsACopyThatIsHeard() async throws {
        let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
        let sound = try XCTUnwrap(list.sounds.first), reader = list.readingBook()
        /// Plays the sound, does what `stop` does, and checks that it is over.
        func assertItStops(_ what: String, by stop: @MainActor () async -> Void) async {
            await list.model.playOrStop(sound)
            XCTAssertEqual(list.model.playing, sound.id, what)
            await stop()
            XCTAssertNil(list.model.playing, what)
            XCTAssertEqual(list.players.last?.isClosed, true, what)
            XCTAssertFalse(fixture.library.isBookBusyForSync(fixture.book.id), what)
            XCTAssertFalse(KeptCopiesModel.stopWhatIsHeard(), what)
        }
        await assertItStops("its command") { await list.model.playOrStop(sound) }
        await assertItStops("a question") { list.model.ask(about: sound, isDeleting: true) }
        await assertItStops("the double tap") { XCTAssertTrue(KeptCopiesModel.stopWhatIsHeard()) }
        await assertItStops("the list's end") { list.model.stop() }
        await assertItStops("a book") {
            list.play(reader)
            list.players.last?.tick(to: 0.5)
        }
        XCTAssertTrue(reader.isPlaying, "the book was paused in turn")
        XCTAssertNil(list.model.problem)
    }

    /// The sheet can outlive its book or the row a listener chose.
    /// Neither preview may keep playing or keep a lease on the book.
    func testAPlayingCopyStopsWhenItsBookOrRowGoesAway() async throws {
        for removeBook in [false, true] {
            let started = try await startedOver(), fixture = started.fixture, list = await OpenList(of: fixture)
            let sound = try XCTUnwrap(list.sounds.first)
            await list.model.playOrStop(sound)
            XCTAssertEqual(list.model.playing, sound.id)
            if removeBook {
                fixture.library.library.books.removeAll { $0.id == fixture.book.id }
                list.players.last?.tick(to: 0.1)
            } else {
                try FileManager.default.removeItem(at: sound.id)
                await list.model.reload()
            }
            XCTAssertNil(list.model.playing)
            XCTAssertEqual(list.players.last?.isClosed, true)
            XCTAssertFalse(fixture.library.audioEditActivity.isBeingEdited(fixture.book.id))
        }
    }

    /// AVFoundation reports a failed item separately from a normal end.
    /// Stop it once, before the initial seek can start any playback.
    func testAnItemFailureStopsThePreviewOnce() async throws {
        try TestMachine.skipUnlessGitHubRunner("An AVPlayer is used for its notifications")
        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        defer { session.close() }
        let preview = try await session.makePreview()
        let player = AVPlayer()
        player.isMuted = true
        let editor = AVAudioEditorPlayer(player: player)
        defer { editor.close() }
        editor.load(preview, at: 0)
        let item = try XCTUnwrap(player.currentItem)
        var stops = 0
        editor.onStop = { stops += 1 }
        editor.play(from: 0, until: nil)
        XCTAssertTrue(editor.isPlaying)
        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: item)
        XCTAssertFalse(editor.isPlaying)
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: item)
        XCTAssertEqual(stops, 1)
    }

    /// Closing the sheet in the same event as Play stops even the
    /// command that hasn't had a chance to run on the main actor yet.
    func testClosingBeforePlayGetsItsTurnStartsNoPlayer() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        let pending = list.model.requestPlayOrStop(try XCTUnwrap(list.sounds.first))
        list.model.stop()
        await pending.value
        XCTAssertTrue(list.players.isEmpty)
        XCTAssertNil(list.model.playing)
    }

    /// A listener can have two Mac windows open. The last request wins,
    /// and a late callback from the old item can't stop a new preview.
    func testOnlyOneWindowPlaysAndOnlyItsOwnCallbacksCanStopIt() async throws {
        let first = try await startedOver(), second = try await startedOver()
        let a = await OpenList(of: first.fixture), b = await OpenList(of: second.fixture)
        let one = try XCTUnwrap(a.sounds.first), two = try XCTUnwrap(b.sounds.first)
        await a.model.playOrStop(one)
        let late = try XCTUnwrap(a.players.last?.onStop)
        await b.model.playOrStop(two)
        XCTAssertNil(a.model.playing)
        XCTAssertEqual(a.players.last?.isClosed, true)
        await a.model.playOrStop(one)
        late()
        XCTAssertNil(b.model.playing)
        XCTAssertEqual(a.model.playing, one.id)
        XCTAssertTrue(KeptCopiesModel.stopWhatIsHeard())
        XCTAssertNil(a.model.playing)
    }

    /// A copy chosen while another is still made ready is the one that is heard.
    func testTheCopyChosenLastIsTheOneThatIsHeard() async throws {
        let started = try await startedOver(), list = await OpenList(of: started.fixture)
        try started.bringAudioBack()
        let sound = try XCTUnwrap(list.sounds.first), edits = try XCTUnwrap(list.edits.first)
        let first = Task { await list.model.playOrStop(edits) }
        let hasBegun = await eventually(timeout: 10) { list.model.playing == edits.id }
        XCTAssertTrue(hasBegun)
        await list.model.playOrStop(sound)
        await first.value

        XCTAssertEqual(list.model.playing, sound.id)
        XCTAssertNil(list.model.problem)
        XCTAssertEqual(list.players.map(\.isClosed), [true, false])
        XCTAssertEqual(list.players.last?.plays.count, 1)
    }

    // MARK: - Going On

    /// In the very file they were made in, edits go on as they were, whatever it is called by now. Any other holds edits that they
    /// don't know, so they wait to be saved over their original, and without one they can't go on. Each gets an identity of
    /// its own, which doesn't make it another state.
    func testEditsGoOnOnlyInTheirOwnAudio() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        var list = AudioEditList(audioFile: "old.wav")
        list.record(.trimEnd(at: 5), at: date, madeOn: "mine")
        list.setMarkers([AudioEditMarker(id: UUID(), time: 1, name: "Pier")])
        let own = list.goingOn(in: "new.wav", holding: "mine", at: date)
        XCTAssertEqual(own.audioFile, "new.wav")
        XCTAssertTrue(own.continues(from: "mine"))
        XCTAssertFalse(own.isSameState(as: list), "the same edit on another track is a separate copy")
        XCTAssertTrue(own.isSameState(as: list.goingOn(in: "new.wav", holding: "mine")))
        XCTAssertNotEqual(own.entries.map(\.id), list.entries.map(\.id))
        XCTAssertNotEqual(own.markers.map(\.id), list.markers.map(\.id))
        XCTAssertEqual(own.entries.map(\.madeAt), [date])
        XCTAssertFalse(list.goingOn(in: "old.wav", holding: "another").continues(from: "another"))
        var further = own
        further.record(.trimStart(to: 1), at: date)
        XCTAssertFalse(further.isSameState(as: list))

        list.keepOriginal(AudioOriginal(file: "audioEdits/originals/old.wav", lastEditedAt: date))
        let waiting = list.goingOn(in: "old.wav", holding: "another")
        XCTAssertFalse(waiting.isRendered)
        XCTAssertTrue(waiting.canUndo)
        // An editor open on that file must load their original first, as it does after another device's save (B512).
        var open = AudioEditList(audioFile: "old.wav")
        open.record(.trimEnd(at: 5), at: date, madeOn: "another")
        XCTAssertFalse(waiting.hasSameAudio(as: open))
        // Where the file that is there is the original itself, the edits start from it.
        var today = AudioEditList(audioFile: "old.wav")
        today.keepOriginal(AudioOriginal(file: "audioEdits/originals/old.wav", lastEditedAt: date))
        XCTAssertEqual(list.goingOn(in: "old.wav", holding: "another", over: today).renderedCursor, 0)
        // Today's list knows how the last save left the book's sections.
        var original = AudioOriginal(file: "audioEdits/originals/old.wav", lastEditedAt: date)
        original.sections = AudioSectionHistory(clock: .init(duration: 9))
        list.keepOriginal(original)
        original.sections = AudioSectionHistory(clock: .init(duration: 9), passages: [40])
        today.keepOriginal(original)
        for checksum in ["mine", "another"] {
            let back = list.goingOn(in: "old.wav", holding: checksum, over: today)
            XCTAssertEqual(back.original?.sections, today.original?.sections)
        }
        XCTAssertEqual(list.goingOn(in: "old.wav", holding: "mine").original?.sections, list.original?.sections)
    }

    /// A list without a checksum has no evidence of a prior render in
    /// this file. Only its original, where it still has one, can be used.
    func testEditsWithoutAChecksumCannotAssumeAFileIsTheirOwn() {
        var list = AudioEditList(audioFile: "old.wav")
        list.record(.trimEnd(at: 5), at: Date())
        let own = list.goingOn(in: "new.wav", holding: "any")
        XCTAssertFalse(own.continues(from: "any"))
        XCTAssertTrue(own.isSameState(as: list.goingOn(in: "new.wav", holding: "any")))
        list.keepOriginal(AudioOriginal(file: "audioEdits/originals/old.wav", lastEditedAt: Date()))
        XCTAssertNil(list.goingOn(in: "old.wav", holding: "any").renderedCursor)
    }

    // MARK: - Helpers

    /// A book whose edits the editor itself started over, since another file had taken the place of its audio.
    @MainActor
    private struct StartedOver {
        let fixture: AudioEditorTestBook
        /// The ten seconds of audio that the edits were made in. The book has five seconds of other audio now.
        let audio: Data
        /// The path of the sound, a second long, that an edit had inserted, as it was before; and its bytes.
        let take: String, sound: Data

        var package: URL { fixture.package }
        /// Where the sound is now, as a path inside the package.
        var kept: String { AudioEditPackage.setAsideCopy(ofTake: take) }
        /// The sound's file name, a UUID, without its extension.
        var name: String { ((take as NSString).lastPathComponent as NSString).deletingPathExtension }

        /// Gives the book the audio back that the edits were made in, as from a backup.
        func bringAudioBack() throws { try audio.write(to: fixture.book.bookFileURL, options: .atomic) }
    }

    /// Makes such a book.
    private func startedOver() async throws -> StartedOver {
        let fixture = try AudioEditorTestBook.ramp(seconds: 10, for: self), file = fixture.book.bookFileURL
        try await insertSound(lasting: 1, at: 8, in: fixture)
        let take = try XCTUnwrap(AudioEditPackage.allTakes(inPackage: fixture.package).first)
        let started = StartedOver(
            fixture: fixture, audio: try Data(contentsOf: file),
            take: take, sound: try Data(contentsOf: fixture.package.appendingPathComponent(take))
        )
        try FileManager.default.removeItem(at: file)
        let rate = AudioEditorTestBook.rate
        try AudioTestFixtures.writeIdentityRamp(to: file, frames: Int(5 * rate), sampleRate: rate)
        try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library, startingOver: true).close()
        return started
    }

    /// Inserts `seconds` seconds of sound into the audio of `fixture` at `time` in the editor, and closes it.
    private func insertSound(lasting seconds: Double, at time: TimeInterval, in fixture: AudioEditorTestBook) async throws {
        let source = try makeSandboxDirectory("Harbour Survey Take").appendingPathComponent("take.wav"), rate = AudioEditorTestBook.rate
        try AudioTestFixtures.writeIdentityRamp(to: source, frames: Int(seconds * rate), sampleRate: rate)
        let session = try await AudioEditSession.open(bookID: fixture.book.id, in: fixture.library)
        try await session.insert(takeAt: source, at: time)
        session.close()
    }

    /// A book of two tracks. Only b.wav has a title.
    private func trackBook() throws -> AudioEditorTestBook {
        try AudioEditorTestBook.tracks(
            manifest: AudioManifest(title: "Ferry Log", chapters: ["b.wav": "Second Crossing"], order: ["b.wav", "a.wav"]), for: self
        )
    }

    /// Every file in the package at `package`, by its path there, with its bytes.
    private func files(in package: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: package.path) {
            let file = package.appendingPathComponent(path)
            if !FolderContents.isFolder(file) { files[path] = try Data(contentsOf: file) }
        }
        return files
    }

    /// Kept Copies of a book, with players that make no sound, readers of its own, and no sync.
    @MainActor
    private final class OpenList {
        let model: KeptCopiesModel
        private let readers = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        /// The players that were made, the newest last.
        private(set) var players: [FakeAudioEditorPlayer] = []

        init(of fixture: AudioEditorTestBook) async {
            model = KeptCopiesModel(book: fixture.book, library: fixture.library)
            model.readers = readers
            model.awaitsVersion = { _ in false }
            model.makePlayer = { [weak self] in
                let player = FakeAudioEditorPlayer()
                self?.players.append(player)
                return player
            }
            await model.reload()
        }

        /// The rows of edits, the newest first.
        var edits: [PhoneKeptCopy] { model.copies.filter { if case .edits = $0.audio { true } else { false } } }
        /// The rows of sounds, the newest first.
        var sounds: [PhoneKeptCopy] { model.copies.filter { if case .sound = $0.audio { true } else { false } } }

        /// Asks about `copy`, and gives the answer that deletes it or puts it back.
        /// - Returns: What is said of it; nil where it wasn't done.
        func answer(_ copy: PhoneKeptCopy, isDeleting: Bool) async -> String? {
            model.ask(about: copy, isDeleting: isDeleting)
            guard let question = model.question else { return nil }
            model.question = nil
            return await model.carryOut(question)
        }

        /// A book that plays.
        func readingBook() -> FakeReader {
            let reader = FakeReader(playing: false, in: readers)
            play(reader)
            return reader
        }

        /// Has the book of `reader` play.
        func play(_ reader: FakeReader) {
            reader.isPlaying = true
            readers.updateNowPlayingInfo(ownerID: reader.ownerID, title: "Ferry Log", author: "", isPlaying: true)
        }
    }
}
