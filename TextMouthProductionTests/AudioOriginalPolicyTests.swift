import os
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// What happens to the original audio of recordings and edited audiobooks
/// (FR04): kept for good, never kept, or kept for some days after the last
/// edit, one day until the user picks another; a book's own policy wins over
/// the global one. The sweep that applies it deletes exactly the originals
/// whose time is up and that nothing can still need: never one whose edits
/// wait to be rendered from it, never while its book is open in a reader or
/// its audio is being edited or rendered, never one a history it cannot
/// trust lists, and never one only a record in the cloud describes. Every
/// test runs on a clock of its own.
final class AudioOriginalPolicyTests: XCTestCase {

    /// When the originals in these tests were last edited.
    private static let saved = Date(timeIntervalSince1970: 1_791_000_000)
    /// One day, in seconds.
    private static let day: TimeInterval = 24 * 60 * 60

    // MARK: - The Policy

    /// Until the user picks another, an original is deleted one day after
    /// the last edit.
    func testTheStandardPolicyKeepsAnOriginalForOneDay() {
        XCTAssertEqual(AudioOriginalPolicy.standard, .deleteAfter(days: 1))
        XCTAssertEqual(SettingsPolicy.recordingOriginalPolicy.defaultValue, .deleteAfterDays)
        XCTAssertEqual(SettingsPolicy.recordingOriginalDays.defaultValue, 1)
        XCTAssertEqual(SettingsPolicy.recordingOriginalDays.range, 1...365)
    }

    /// Keep never deletes; delete deletes at once; after some days deletes
    /// at exactly that many days, not a moment before.
    func testEachPolicySaysWhenAnOriginalIsDue() {
        let saved = Self.saved
        XCTAssertNil(AudioOriginalPolicy.keep.deletionDate(lastEdited: saved))
        XCTAssertFalse(AudioOriginalPolicy.keep.isDue(lastEdited: saved, now: saved.addingTimeInterval(1_000 * Self.day)))
        XCTAssertTrue(AudioOriginalPolicy.delete.isDue(lastEdited: saved, now: saved))
        let threeDays = AudioOriginalPolicy.deleteAfter(days: 3)
        XCTAssertEqual(threeDays.deletionDate(lastEdited: saved), saved.addingTimeInterval(3 * Self.day))
        XCTAssertFalse(threeDays.isDue(lastEdited: saved, now: saved.addingTimeInterval(3 * Self.day - 1)))
        XCTAssertTrue(threeDays.isDue(lastEdited: saved, now: saved.addingTimeInterval(3 * Self.day)))
    }

    /// A choice and a number of days make the policy, and the policy gives
    /// them back.
    func testAChoiceAndDaysMakeThePolicy() {
        XCTAssertEqual(AudioOriginalPolicy(choice: .keep, days: 9), .keep)
        XCTAssertEqual(AudioOriginalPolicy(choice: .delete, days: 9), .delete)
        XCTAssertEqual(AudioOriginalPolicy(choice: .deleteAfterDays, days: 9), .deleteAfter(days: 9))
        XCTAssertEqual(AudioOriginalPolicy.deleteAfter(days: 9).choice, .deleteAfterDays)
        XCTAssertEqual(AudioOriginalPolicy.Choice.allCases.map(\.rawValue), ["keep", "delete", "deleteAfterDays"])
    }

    /// A book's record holds its own policy by choice and days, a number of
    /// days out of range brought within it, and no days for keep or delete.
    func testABooksPolicyIsWrittenByItsChoiceAndDays() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        XCTAssertEqual(
            String(decoding: try encoder.encode(AudioOriginalPolicy.deleteAfter(days: 3)), as: UTF8.self),
            #"{"choice":"deleteAfterDays","days":3}"#
        )
        XCTAssertEqual(String(decoding: try encoder.encode(AudioOriginalPolicy.keep), as: UTF8.self), #"{"choice":"keep"}"#)

        let decoder = JSONDecoder()
        func decode(_ json: String) throws -> AudioOriginalPolicy {
            try decoder.decode(AudioOriginalPolicy.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(#"{"choice":"delete"}"#), .delete)
        XCTAssertEqual(try decode(#"{"choice":"deleteAfterDays","days":900}"#), .deleteAfter(days: 365))
        XCTAssertEqual(try decode(#"{"choice":"deleteAfterDays"}"#), .deleteAfter(days: 1))
        XCTAssertThrowsError(try decode(#"{"choice":"forever"}"#))
    }

    /// The global policy is kept in the store as a choice and a number of
    /// days, under the names it had when only recordings kept originals;
    /// anything unreadable there reads as the standard policy, and a choice
    /// of keep or delete leaves the days for later.
    func testTheGlobalPolicyIsKeptInTheStore() {
        let store = makeSandboxedPreferences("original-policy")
        XCTAssertEqual(AudioOriginalPolicy.choicePreference.key, "recordingOriginalPolicy")
        XCTAssertEqual(AudioOriginalPolicy.daysPreference.key, "recordingOriginalDays")
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .standard)

        AudioOriginalPolicy.saveGlobal(.deleteAfter(days: 7), in: store)
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .deleteAfter(days: 7))
        AudioOriginalPolicy.saveGlobal(.keep, in: store)
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .keep)
        XCTAssertEqual(AudioOriginalPolicy.daysPreference.read(from: store), 7, "keep forgot the days")

        store.set("forever", forKey: "recordingOriginalPolicy")
        store.set(-4, forKey: "recordingOriginalDays")
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .deleteAfter(days: 1))
        XCTAssertEqual(AudioEditingPreferences.keys, [
            "recordingOriginalPolicy", "recordingOriginalDays", "useInstalledFFmpeg",
            "audioEditorPreviewsFilters", "audioEditorPlaysAfterMoves",
        ])
        XCTAssertFalse(RecordingPreferences.keys.contains("recordingOriginalPolicy"))
    }

    // MARK: - A Recording's Take

    /// Under keep, no take is ever deleted.
    func testKeepNeverDeletesATake() throws {
        let package = try makeRecordingPackage(policy: nil)

        let result = sweep([package], global: .keep, now: Self.saved.addingTimeInterval(1_000 * Self.day))

        XCTAssertEqual(result, AudioOriginalSweep.Result())
        XCTAssertTrue(hasTake(package))
        XCTAssertNotNil(try BookOrigin.load(fromPackage: package)?.originalTake)
    }

    /// Under delete, a take is deleted at the first sweep.
    func testDeleteRemovesATakeAtOnce() throws {
        let package = try makeRecordingPackage(policy: nil)

        let result = sweep([package], global: .delete, now: Self.saved)

        XCTAssertEqual(result.removed, 1)
        XCTAssertFalse(hasTake(package))
    }

    /// After some days, a take stays until its day comes, then goes; its
    /// record says it is gone, and the book's own audio stays. A recording
    /// never edited keeps its record in its origin record throughout.
    func testATakeIsKeptUntilItsDayComes() throws {
        let package = try makeRecordingPackage(policy: nil)

        let early = sweep([package], global: .standard, now: Self.saved.addingTimeInterval(Self.day - 60))
        XCTAssertEqual(early.removed, 0)
        XCTAssertTrue(hasTake(package))

        let due = sweep([package], global: .standard, now: Self.saved.addingTimeInterval(Self.day))
        XCTAssertEqual(due.removed, 1)
        XCTAssertFalse(hasTake(package))
        let origin = try XCTUnwrap(try BookOrigin.load(fromPackage: package))
        XCTAssertNil(origin.originalTake)
        XCTAssertEqual(origin.kind, .recording)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("Ridge Walk.m4a").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: package).path))

        // A second sweep finds nothing more to do.
        XCTAssertEqual(sweep([package], global: .standard, now: Self.saved.addingTimeInterval(2 * Self.day)), AudioOriginalSweep.Result())
    }

    /// A book's own policy wins over the global one, either way.
    func testABooksOwnPolicyWinsOverTheGlobalOne() throws {
        let kept = try makeRecordingPackage(policy: .keep)
        let deleted = try makeRecordingPackage(policy: .delete)

        let result = sweep([kept, deleted], global: .deleteAfter(days: 1), now: Self.saved.addingTimeInterval(30 * Self.day))

        XCTAssertEqual(result.removed, 1)
        XCTAssertTrue(hasTake(kept))
        XCTAssertFalse(hasTake(deleted))
    }

    /// Only a take a record lists is ever deleted: a package without an
    /// origin record keeps a file of the same name, and a record listing no
    /// take is left as it is.
    func testOnlyATakeARecordListsIsDeleted() throws {
        let unrecorded = try makeRecordingPackage(policy: nil, writesRecord: false)
        let noTake = try makeRecordingPackage(policy: nil, keepsTake: false)

        let result = sweep([unrecorded, noTake], global: .delete, now: Self.saved)

        XCTAssertEqual(result, AudioOriginalSweep.Result())
        XCTAssertTrue(hasTake(unrecorded))
        XCTAssertNil(try BookOrigin.load(fromPackage: unrecorded))
    }

    /// A take already gone, deleted by hand, is struck from its record.
    func testATakeAlreadyGoneIsStruckFromTheRecord() throws {
        let package = try makeRecordingPackage(policy: nil)
        try FileManager.default.removeItem(at: package.appendingPathComponent(BookOrigin.originalTakeFileName))

        let result = sweep([package], global: .delete, now: Self.saved)

        XCTAssertEqual(result.removed, 1)
        XCTAssertNil(try BookOrigin.load(fromPackage: package)?.originalTake)
    }

    /// A record edited to name a file outside its package deletes nothing:
    /// the file stays, and the sweep counts a failure.
    func testATakeNamedOutsideItsPackageIsNeverDeleted() throws {
        let package = try makeRecordingPackage(policy: nil)
        let outside = package.deletingLastPathComponent().appendingPathComponent("Keep Me.caf")
        try Data("outside".utf8).write(to: outside)
        var origin = try XCTUnwrap(try BookOrigin.load(fromPackage: package))
        origin.originalTake?.fileName = "../Keep Me.caf"
        try origin.save(toPackage: package)

        let result = sweep([package], global: .delete, now: Self.saved)

        XCTAssertEqual(result.failed, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertTrue(hasTake(package))
        XCTAssertFalse(BookOrigin.isPlainFileName("../Keep Me.caf"))
        XCTAssertFalse(BookOrigin.isPlainFileName(".."))
        XCTAssertTrue(BookOrigin.isPlainFileName(BookOrigin.originalTakeFileName))
    }

    /// A package whose record is only in the cloud is left for a later
    /// sweep: nothing in it is read or deleted, and the others are swept.
    func testARecordOnlyInTheCloudIsLeftForLater() throws {
        let inCloud = try makeRecordingPackage(policy: nil)
        let local = try makeRecordingPackage(policy: nil)

        let result = sweep([inCloud, local], global: .delete, now: Self.saved, loadOrigin: { package in
            if package == inCloud { throw LocalBookFiles.downloadRefusal }
            return try BookOrigin.load(fromPackage: package)
        })

        XCTAssertEqual(result, AudioOriginalSweep.Result(removed: 1, leftInCloud: 1))
        XCTAssertTrue(hasTake(inCloud))
        XCTAssertFalse(hasTake(local))
    }

    /// The recording can be replaced while its origin is being read.
    /// Neither a new package nor a new record agreed to the old policy.
    func testARecordingReplacedDuringTheFirstReadKeepsItsOriginal() throws {
        for replacePackage in [false, true] {
            let package = try makeRecordingPackage(policy: .delete), other = try makeRecordingPackage(policy: .keep)
            let retired = package.deletingLastPathComponent().appendingPathComponent("Retired.tmb")
            var replaced = false
            let result = sweep([package], global: .delete, now: Self.saved, loadOrigin: { place in
                let first = try BookOrigin.load(fromPackage: place)
                if !replaced {
                    if replacePackage {
                        try FileManager.default.moveItem(at: place, to: retired)
                        try FileManager.default.moveItem(at: other, to: place)
                    } else {
                        try BookOrigin.load(fromPackage: other)?.save(toPackage: place)
                    }
                    replaced = true
                }
                return first
            })
            XCTAssertTrue(replaced)
            XCTAssertEqual(result.removed, 0)
            XCTAssertTrue(hasTake(package))
            XCTAssertEqual(try BookOrigin.load(fromPackage: package)?.originalTake?.policyOverride, .keep)
        }
    }

    // MARK: - An Edited Audiobook's Original

    /// The copy stays useful after Put Back even when the current edits
    /// are already saved. Deleting that copy lets the policy apply again.
    func testTheOriginalOutlivesEveryKeptHistoryThatNeedsIt() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true)
        let list = try editList(in: package), original = try XCTUnwrap(list.original)
        let name = try AudioEditPackage.keepSetAside(list, inPackage: package)
        let due = Self.saved.addingTimeInterval(30 * Self.day)
        let kept = sweep([package], bookFile: list.audioFile, global: .delete, now: due)
        XCTAssertEqual(kept.removed, 0)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(original.file)), Data("survey audio".utf8))
        XCTAssertEqual(try editList(in: package).original, original)
        try FileManager.default.removeItem(at: AudioEditPackage.folder(in: package).appendingPathComponent(name))
        let released = sweep([package], bookFile: list.audioFile, global: .delete, now: due)
        XCTAssertEqual(released.removed, 1)
    }

    /// A file provider may add a kept history while the sweep checks
    /// the book. Its original must still be there after that check.
    func testAnOriginalStaysWhenItsHistoryArrivesDuringTheSweep() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true)
        let list = try editList(in: package), original = try XCTUnwrap(list.original)
        let file = AudioEditPackage.historyURL(in: package)
        let copy = LibraryIndexQuarantine.copyURL(for: file, at: Self.saved, marker: ".set-aside-")
        var arrived = false
        let result = sweep([package], bookFile: list.audioFile, global: .delete, now: Self.saved, isInUse: { _ in
            if !arrived {
                arrived = true
                do { try FileManager.default.copyItem(at: file, to: copy) }
                catch { XCTFail("The history did not arrive: \(error)") }
            }
            return false
        })
        XCTAssertTrue(arrived)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(original.file)), Data("survey audio".utf8))
        XCTAssertEqual(try editList(in: package).original, original)
    }

    /// A damaged record can name the book itself. It cannot give the
    /// sweep leave to unlink the recording a listener still plays.
    func testAnOriginalThatNamesTheBookDoesNotDeleteItsAudio() throws {
        let package = try makeRecordingPackage(policy: nil)
        var record = try XCTUnwrap(BookOrigin.load(fromPackage: package))
        record.originalTake?.fileName = "Ridge Walk.m4a"
        try record.save(toPackage: package)
        let result = sweep([package], global: .delete, now: Self.saved)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("Ridge Walk.m4a")), Data("audio".utf8))
    }

    /// A book imported before the name was reserved can itself be
    /// original-take.caf. Even a valid-looking record can't delete it.
    func testTheBooksFileCanHaveTheReservedNameOfATake() throws {
        let package = try makeRecordingPackage(policy: nil), source = BookOrigin.originalTakeFileName
        let result = sweep([package], bookFile: source, global: .delete, now: Self.saved)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(source)), Data("take".utf8))
        XCTAssertNotNil(try BookOrigin.load(fromPackage: package)?.originalTake)
    }

    /// A second track in today's history can still use the same
    /// original, even though the first one is rendered and due.
    func testTheOriginalOfAnotherTrackIsNotSwept() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true)
        let list = try editList(in: package), original = try XCTUnwrap(list.original)
        try AudioEditHistoryStore.update(package: package, bookFile: list.audioFile) { history in
            var track = AudioEditList(audioFile: "audio/b.m4b", original: original)
            track.record(.trimEnd(at: 2), at: Self.saved)
            history.setList(track)
        }
        let result = sweep([package], bookFile: list.audioFile, global: .delete, now: Self.saved)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(original.file)), Data("survey audio".utf8))
    }

    /// An imported audiobook's original, a copy of its file from before its
    /// first edit, is deleted when its day comes, once the book's audio
    /// holds its edits: the history then keeps the edits for reference, and
    /// says undo stops at them. A sync deletes it on the other devices (B203).
    func testAnEditedBooksOriginalIsDeletedWhenItsDayComes() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true)
        let original = try XCTUnwrap(editList(in: package).original)
        try writeStorePointer(here: ["Canal Survey.m4b", original.file], in: package)

        let early = sweep([package], bookFile: "Canal Survey.m4b", global: .standard, now: Self.saved.addingTimeInterval(Self.day - 1))
        XCTAssertEqual(early.removed, 0)

        let due = sweep([package], bookFile: "Canal Survey.m4b", global: .standard, now: Self.saved.addingTimeInterval(Self.day))

        XCTAssertEqual(due.removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent(original.file).path))
        XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted, [original.file: ""])
        let list = try editList(in: package)
        XCTAssertNil(list.original)
        XCTAssertEqual(list.originalDeletedAt, Self.saved.addingTimeInterval(Self.day))
        XCTAssertEqual(list.entries.count, 1)
        XCTAssertFalse(list.canUndo)
        XCTAssertEqual(list.undoLimit, .originalDeleted(Self.saved.addingTimeInterval(Self.day)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("Canal Survey.m4b").path))
    }

    /// An original whose edits wait to be rendered from it stays, however
    /// due: only the original can make them.
    func testAnOriginalStaysWhileEditsWaitToBeRendered() throws {
        let package = try makeEditedPackage(policy: nil, rendered: false)

        let result = sweep([package], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved.addingTimeInterval(30 * Self.day))

        XCTAssertEqual(result, AudioOriginalSweep.Result())
        XCTAssertNotNil(try editList(in: package).original)
    }

    /// An original stays until the book's audio is here, and is the file the
    /// edits were saved into (B260): it is all there is of a book without its
    /// audio, and another file, as when a sync has brought the edits alone,
    /// may hold none of them. It also stays while a save isn't finished.
    func testAnOriginalStaysWhileTheEditedAudioIsNotThere() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true), audio = package.appendingPathComponent("Canal Survey.m4b")
        let edited = try Data(contentsOf: audio)
        /// What a sweep under delete does with the package now.
        func swept() -> AudioOriginalSweep.Result {
            sweep([package], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved)
        }

        try Data("survey before".utf8).write(to: audio)
        XCTAssertEqual(swept(), AudioOriginalSweep.Result())
        try FileManager.default.removeItem(at: audio)
        XCTAssertEqual(swept(), AudioOriginalSweep.Result())

        try edited.write(to: audio)
        let finished = try editList(in: package)
        var unfinished = finished
        let checksum = try XCTUnwrap(finished.file.checksum)
        unfinished.beginSave(putting: finished.file, holding: finished.entries.map(\.id), over: checksum, at: Self.saved)
        for (list, removed) in [(unfinished, 0), (finished, 1)] {
            try AudioEditHistoryStore.write(AudioEditHistory(files: [list]), source: .editsFile, toPackage: package, bookFile: "Canal Survey.m4b")
            XCTAssertEqual(swept().removed, removed)
        }
        XCTAssertNil(try editList(in: package).original)
    }

    /// An original stays while its book is in use: open in a reader, or its
    /// audio being edited or rendered.
    func testAnOriginalStaysWhileItsBookIsInUse() throws {
        let package = try makeEditedPackage(policy: nil, rendered: true)

        let busy = sweep([package], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved, isInUse: { _ in true })
        XCTAssertEqual(busy, AudioOriginalSweep.Result(inUse: 1))
        XCTAssertNotNil(try editList(in: package).original)

        let idle = sweep([package], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved)
        XCTAssertEqual(idle.removed, 1)
    }

    /// A book's own policy, kept in its edit history, wins over the global
    /// one.
    func testABooksPolicyInItsHistoryWins() throws {
        let kept = try makeEditedPackage(policy: .keep, rendered: true)
        let deleted = try makeEditedPackage(policy: .delete, rendered: true)

        let result = sweep([kept, deleted], bookFile: "Canal Survey.m4b", global: .deleteAfter(days: 365), now: Self.saved)

        XCTAssertEqual(result.removed, 1)
        XCTAssertNotNil(try editList(in: kept).original)
        XCTAssertNil(try editList(in: deleted).original)
    }

    // MARK: - The Setting at the Last Edit (FU29)

    /// The policy a book follows: its own, then the setting its audio was
    /// last edited under, then this device's.
    func testTheBooksOwnPolicyThenTheSettingAtItsLastEditThenThisDevices() {
        let thirty = AudioOriginalPolicy.deleteAfter(days: 30)
        XCTAssertEqual(AudioOriginalPolicy.effective(own: .keep, atLastEdit: thirty, global: .delete), .keep)
        XCTAssertEqual(AudioOriginalPolicy.effective(own: nil, atLastEdit: thirty, global: .delete), thirty)
        XCTAssertEqual(AudioOriginalPolicy.effective(own: nil, atLastEdit: nil, global: .delete), .delete)
    }

    /// An edited book that arrived from a device whose setting keeps
    /// originals 30 days keeps its original here for 30 days too, though
    /// this device's own setting deletes at once: the shortest setting no
    /// longer deletes the originals on every device.
    func testAnEditedBookFollowsTheSettingItWasLastEditedUnder() throws {
        let package = try makeEditedPackage(policy: nil, atLastEdit: .deleteAfter(days: 30), rendered: true)

        let early = sweep([package], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved.addingTimeInterval(Self.day))
        XCTAssertEqual(early.removed, 0, "this device's shorter setting deleted the original")
        XCTAssertNotNil(try editList(in: package).original)

        let due = sweep([package], bookFile: "Canal Survey.m4b", global: .keep, now: Self.saved.addingTimeInterval(30 * Self.day))
        XCTAssertEqual(due.removed, 1, "this device's longer setting kept the original past the book's days")
    }

    /// A recording never edited carries the setting it was saved under in
    /// its origin record, and follows it the same way.
    func testARecordingFollowsTheSettingItWasSavedUnder() throws {
        let package = try makeRecordingPackage(policy: nil, atLastEdit: .keep)

        let result = sweep([package], global: .delete, now: Self.saved.addingTimeInterval(365 * Self.day))

        XCTAssertEqual(result.removed, 0)
        XCTAssertTrue(hasTake(package))
        XCTAssertEqual(try BookOrigin.load(fromPackage: package)?.originalTake?.policyAtLastEdit, .keep)
    }

    /// A book's own policy still wins over the setting it was last edited under.
    func testABooksOwnPolicyWinsOverTheSettingAtItsLastEdit() throws {
        let package = try makeEditedPackage(policy: .delete, atLastEdit: .keep, rendered: true)

        let result = sweep([package], bookFile: "Canal Survey.m4b", global: .keep, now: Self.saved)

        XCTAssertEqual(result.removed, 1)
    }

    /// The setting is one optional key of edits.json, at the same layout
    /// version: it is written when set, read back, and a history written
    /// without it, as every earlier one, reads as following this device's.
    func testTheSettingAtTheLastEditIsOneOptionalKeyOfTheHistory() throws {
        let with = try makeEditedPackage(policy: nil, atLastEdit: .deleteAfter(days: 7), rendered: true)
        let text = try String(contentsOf: AudioEditPackage.historyURL(in: with), encoding: .utf8)
        XCTAssertTrue(text.contains("\"policyAtLastEdit\""))
        guard case .found(let read, _) = AudioEditHistoryStore.read(fromPackage: with, bookFile: "Canal Survey.m4b") else {
            return XCTFail("the history could not be read")
        }
        XCTAssertEqual(read.policyAtLastEdit, .deleteAfter(days: 7))

        let without = try makeEditedPackage(policy: nil, rendered: true)
        let earlier = try String(contentsOf: AudioEditPackage.historyURL(in: without), encoding: .utf8)
        XCTAssertFalse(earlier.contains("policyAtLastEdit"), "a history that records none is written as before")
        guard case .found(let plain, _) = AudioEditHistoryStore.read(fromPackage: without, bookFile: "Canal Survey.m4b") else {
            return XCTFail("the history could not be read")
        }
        XCTAssertNil(plain.policyAtLastEdit)
        XCTAssertEqual(plain.effectivePolicy(global: .keep), .keep)
    }

    // MARK: - The Originals of Older Books (FR93)

    /// A book that records no setting follows the longest-keeping one this
    /// device has had, however the setting moved since, while what is saved
    /// now takes the setting as it stands. Nothing is noted until a setting
    /// is shortened, and config.json never carries the note.
    func testOlderBooksFollowTheLongestSettingThisDeviceHasHad() {
        let store = makeSandboxedPreferences("older-originals")
        let note = AudioOriginalPolicy.olderBooksPreference
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .standard)

        // Each setting in turn, and what the older books follow after it.
        let steps: [(set: AudioOriginalPolicy, older: AudioOriginalPolicy)] = [
            (.deleteAfter(days: 30), .deleteAfter(days: 30)),
            (.deleteAfter(days: 29), .deleteAfter(days: 30)),
            (.deleteAfter(days: 3), .deleteAfter(days: 30)),
            (.deleteAfter(days: 60), .deleteAfter(days: 60)),
            (.delete, .deleteAfter(days: 60)),
            (.keep, .keep),
            (.deleteAfter(days: 2), .keep),
        ]
        for (index, step) in steps.enumerated() {
            AudioOriginalPolicy.saveGlobal(step.set, in: store)
            XCTAssertEqual(AudioOriginalPolicy.global(in: store), step.set)
            XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), step.older, "after step \(index), \(step.set)")
            if index == 0 { XCTAssertNil(note.read(from: store), "a longer setting left a note") }
        }
        XCTAssertTrue(ConfigService.AppConfig.Portability.localStoreKeys.contains(note.key))
        XCTAssertFalse(AudioEditingPreferences.keys.contains(note.key))
    }

    /// A note that can't be read keeps the originals: none is deleted on a
    /// guess. With no note, the setting alone decides.
    func testANoteThatCannotBeReadKeepsTheOlderOriginals() {
        let store = makeSandboxedPreferences("older-originals-unreadable")
        let note = AudioOriginalPolicy.olderBooksPreference
        for unreadable in ["{ not json", #"{"choice":"forever"}"#] {
            store.set(unreadable, forKey: note.key)
            XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .keep, unreadable)
        }
        store.set(7, forKey: note.key)
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .keep)
        note.write(nil, to: store)
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .standard)
    }

    /// In a synced library, a book that records no setting may have been
    /// saved on a device set to keep originals, so this one's shorter
    /// setting deletes none of its originals, here and so there. Once
    /// syncing stops, this device's own settings decide again.
    func testInASyncedLibraryAnOlderBooksOriginalStays() {
        let store = makeSandboxedPreferences("older-originals-synced")
        AudioOriginalPolicy.saveGlobal(.deleteAfter(days: 9), in: store)
        SyncPreferences.storeID.write(UUID(), to: store)
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .keep)
        AudioOriginalPolicy.saveGlobal(.deleteAfter(days: 1), in: store)
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .keep)
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .deleteAfter(days: 1), "what is saved now takes the setting")

        SyncPreferences.storeID.write(nil, to: store)
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .deleteAfter(days: 9))
    }

    /// Passing through a short time on the way to a longer one deletes
    /// nothing. A listener goes from Keep to a number of days, which begins
    /// at 1, and on to 30, one day at a time; a sweep runs after each step,
    /// as a launch or a save finishing then would run one. The take of a
    /// recording whose book records no setting, last edited 20 days ago,
    /// stays throughout, and after the setting is shortened again.
    @MainActor
    func testPassingThroughAShortSettingDeletesNoOlderOriginal() throws {
        let store = TextMouthRuntime.current.preferences
        preservePreferences(AudioOriginalPolicy.preferenceKeys + [AudioOriginalPolicy.olderBooksPreference.key])
        AudioOriginalPolicy.saveGlobal(.deleteAfter(days: 1), in: store)
        AudioOriginalPolicy.saveGlobal(.keep, in: store)
        AudioOriginalPolicy.olderBooksPreference.write(nil, to: store)
        let settings = AudioEditingSettingsModel(store: store, locate: { nil })
        let (model, _, package) = try makeLibraryWithRecording(policy: nil)
        let now = Self.saved.addingTimeInterval(20 * Self.day)

        settings.choice = .deleteAfterDays
        XCTAssertEqual(settings.days, 1)
        for days in [1, 2, 3, 15, 29, 30, 7] {
            settings.days = days
            XCTAssertEqual(sweepInBackground(model, now: now)?.removed, 0, "\(days) days deleted the take")
        }
        XCTAssertTrue(hasTake(package))
    }

    /// A history the sweep cannot trust, damaged or from a later version,
    /// deletes no original.
    func testAHistoryTheSweepCannotTrustIsLeftAlone() throws {
        let damaged = try makeEditedPackage(policy: nil, rendered: true)
        let original = try XCTUnwrap(editList(in: damaged).original)
        try Data("{ not json".utf8).write(to: AudioEditPackage.historyURL(in: damaged))
        let newer = try makeEditedPackage(policy: nil, rendered: true)
        let newerOriginal = try XCTUnwrap(editList(in: newer).original)
        try Data(#"{"version":7}"#.utf8).write(to: AudioEditPackage.historyURL(in: newer))

        let result = sweep([damaged, newer], bookFile: "Canal Survey.m4b", global: .delete, now: Self.saved)

        XCTAssertEqual(result, AudioOriginalSweep.Result())
        XCTAssertTrue(FileManager.default.fileExists(atPath: damaged.appendingPathComponent(original.file).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newer.appendingPathComponent(newerOriginal.file).path))
    }

    // MARK: - What a Stopped Edit Leaves (B175)

    /// The half-written file of an edit that TextMouth was stopped in goes with a later sweep, also beside a track in a
    /// folder, and nothing else goes with it. While the book is in use it stays: an edit may be writing it.
    func testWhatAStoppedEditLeftGoesOnceTheBookIsNotInUse() throws {
        let package = try makeEditedPackage(policy: .keep, rendered: true), disc = "audio/Disc 2"
        // A book's own file can have such a name, imported from what a stop left.
        let own = ".\(UUID().uuidString).editing.m4b"
        try AudioEditHistoryStore.update(package: package, bookFile: "Canal Survey.m4b") {
            for file in ["\(disc)/03.mp3", own] { $0.setList(AudioEditList(audioFile: file)) }
        }
        try FileManager.default.createDirectory(at: package.appendingPathComponent(disc), withIntermediateDirectories: true)
        let left = [".\(UUID().uuidString).editing.m4b", "\(disc)/.\(UUID().uuidString).editing.mp3"]
        let others = [
            // Another kind of half-written file, whose own sweep removes it.
            ".\(UUID().uuidString)\(ImportAudioConverter.temporarySuffix)",
            // Names that no render gives.
            "\(UUID().uuidString).editing.m4b", ".Canal Survey.editing.m4b", "\(disc)/03.mp3",
            ".\(UUID().uuidString) my notes.editing.txt", own
        ]
        for path in left + others { try Data("audio".utf8).write(to: package.appendingPathComponent(path)) }
        // A folder is none of an edit's, whatever its name.
        let folder = ".\(UUID().uuidString).editing.m4b", notes = "\(folder)/notes.txt"
        try FileManager.default.createDirectory(at: package.appendingPathComponent(folder), withIntermediateDirectories: true)
        try Data("notes".utf8).write(to: package.appendingPathComponent(notes))
        let later = Date().addingTimeInterval(2 * AudioOriginalSweep.leftoverAge)
        /// Those of `paths` that are still there.
        func here(_ paths: [String]) -> [String] {
            paths.filter { FileManager.default.fileExists(atPath: package.appendingPathComponent($0).path) }
        }

        let busy = sweep([package], bookFile: "Canal Survey.m4b", global: .keep, now: later, isInUse: { _ in true })
        XCTAssertEqual(busy, AudioOriginalSweep.Result())
        XCTAssertEqual(here(left + others), left + others)

        let idle = sweep([package], bookFile: "Canal Survey.m4b", global: .keep, now: later)
        XCTAssertEqual(idle, AudioOriginalSweep.Result(leftovers: 2))
        XCTAssertEqual(here(left + others + [notes]), others + [notes])
        XCTAssertNotNil(try editList(in: package).original)
    }

    /// A half-written file of the last hour stays, though this TextMouth isn't writing it: another copy of the app may be,
    /// here or on a Mac that shares the library, and its save would fail without the file.
    func testAHalfWrittenFileOfTheLastHourStays() throws {
        let package = try makeEditedPackage(policy: .keep, rendered: true)
        let left = package.appendingPathComponent(".\(UUID().uuidString).editing.m4b")
        try Data("half".utf8).write(to: left)
        try FileManager.default.setAttributes([.modificationDate: Self.saved], ofItemAtPath: left.path)
        for (age, leftovers) in [(0, 0), (AudioOriginalSweep.leftoverAge, 0), (AudioOriginalSweep.leftoverAge + 1, 1)] {
            let swept = sweep([package], bookFile: "Canal Survey.m4b", global: .keep, now: Self.saved.addingTimeInterval(age))
            XCTAssertEqual(swept, AudioOriginalSweep.Result(leftovers: leftovers), "after \(age) seconds")
            XCTAssertEqual(FileManager.default.fileExists(atPath: left.path), leftovers == 0, "after \(age) seconds")
        }
    }

    // MARK: - The Library

    /// The library sweeps its audiobooks in the background, as storage work,
    /// and says what it did: here, one take whose day has come.
    @MainActor
    func testTheLibrarySweepsItsAudiobooksInTheBackground() throws {
        let (model, book, package) = try makeLibraryWithRecording(policy: .deleteAfter(days: 1))

        let result = sweepInBackground(model, now: Self.saved.addingTimeInterval(2 * Self.day))

        XCTAssertEqual(result?.removed, 1)
        XCTAssertFalse(hasTake(package))
        XCTAssertEqual(model.bookByID(book.id)?.id, book.id)
    }

    /// The library never deletes the original of a book open in a reader;
    /// once the reader closes, the next sweep does.
    @MainActor
    func testTheLibraryNeverDeletesTheOriginalOfABookOpenInAReader() throws {
        let (model, book, package) = try makeLibraryWithRecording(policy: .delete)
        model.openBookIDs = [book.id]

        let whileOpen = sweepInBackground(model, now: Self.saved)
        XCTAssertEqual(whileOpen?.inUse, 1)
        XCTAssertTrue(hasTake(package))

        model.openBookIDs = []
        let afterClosing = sweepInBackground(model, now: Self.saved)
        XCTAssertEqual(afterClosing?.removed, 1)
        XCTAssertFalse(hasTake(package))
    }

    /// The library never deletes the original of a book whose audio is
    /// being edited or rendered.
    @MainActor
    func testTheLibraryNeverDeletesTheOriginalOfABookBeingEdited() throws {
        let (model, book, package) = try makeLibraryWithRecording(policy: .delete)
        model.audioEditActivity.beginUse(of: book.id)
        model.audioEditActivity.beginUse(of: book.id)

        XCTAssertEqual(sweepInBackground(model, now: Self.saved)?.inUse, 1)
        model.audioEditActivity.endUse(of: book.id)
        XCTAssertEqual(sweepInBackground(model, now: Self.saved)?.inUse, 1, "one use is still under way")
        XCTAssertTrue(hasTake(package))

        model.audioEditActivity.endUse(of: book.id)
        XCTAssertEqual(sweepInBackground(model, now: Self.saved)?.removed, 1)
    }

    /// A book's own policy is set through the library, and "don't keep" then
    /// deletes the take at the next sweep: the one the change starts, or
    /// this test's, whichever comes first.
    @MainActor
    func testABooksOwnPolicyIsSetThroughTheLibrary() async throws {
        let (model, book, package) = try makeLibraryWithRecording(policy: .keep)

        try await model.setAudioOriginalPolicy(.delete, forBook: book.id)

        // Read through the store, which finds the policy in the origin record
        // before the take is deleted and in edits.json after.
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ridge Walk.m4a") else {
            return XCTFail("the history could not be read")
        }
        XCTAssertEqual(history.policyOverride, .delete)
        let result = await sweepInBackgroundAsync(model, now: Self.saved)
        XCTAssertFalse(hasTake(package), "the take outlived its book's own policy: \(String(describing: result))")

        do {
            try await model.setAudioOriginalPolicy(.keep, forBook: UUID())
            XCTFail("a book not in the library took a policy")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .bookNotInLibrary)
        }
    }

    // MARK: - config.json

    /// config.json carries the global policy by name: written as TextMouth
    /// keeps it, applied when edited, and a choice it does not know, or a
    /// number out of range, read as "keep the choice" and "the nearest
    /// supported number".
    @MainActor
    func testThePolicyIsMirroredInConfigJSON() throws {
        let store = makeSandboxedPreferences("original-policy-config")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store)

        var written = ConfigService.AppConfig()
        settings.writePreferences(into: &written)
        XCTAssertEqual(written.recordingOriginalPolicy, "deleteAfterDays")
        XCTAssertEqual(written.recordingOriginalDays, 1)

        settings.applyConfigChanges(try config(#"{"recordingOriginalPolicy": "keep", "recordingOriginalDays": 30}"#))
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .keep)
        XCTAssertEqual(AudioOriginalPolicy.daysPreference.read(from: store), 30)

        // A shorter time in an edited file is noted for the older books, as one chosen in Settings is.
        settings.applyConfigChanges(try config(#"{"recordingOriginalPolicy": "deleteAfterDays"}"#))
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .deleteAfter(days: 30))
        XCTAssertEqual(AudioOriginalPolicy.forOlderBooks(in: store), .keep)
        settings.applyConfigChanges(try config(#"{"recordingOriginalPolicy": "keep"}"#))

        let unusable = try config(#"{"recordingOriginalPolicy": "forever", "recordingOriginalDays": 1000}"#)
        XCTAssertEqual(unusable.recordingOriginalPolicy, "")
        XCTAssertEqual(unusable.recordingOriginalDays, 365)
        settings.applyConfigChanges(unusable)
        XCTAssertEqual(AudioOriginalPolicy.choicePreference.read(from: store), .keep)
        XCTAssertEqual(AudioOriginalPolicy.daysPreference.read(from: store), 365)

        settings.applyConfigChanges(try config("{}"))
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .keep, "a file without the fields changed the policy")
    }

    // MARK: - Storage Settings' Audio Editing Group

    /// The policy picker names each choice, explains them for recordings and
    /// edited audiobooks alike, and follows a change made anywhere, as
    /// config.json makes one; the days stepper shows only for a choice of
    /// days, with its own label.
    @MainActor
    func testTheAudioEditingGroupIsLabelledAndFollowsTheStore() throws {
        let store = makeSandboxedPreferences("audio-editing-settings")
        XCTAssertEqual(AudioOriginalPolicy.Choice.allCases.map(AudioEditingSettingsWording.choiceTitle), [
            "Keep", "Don't keep", "Keep for a number of days",
        ])
        XCTAssertEqual(
            AudioEditingSettingsWording.explanation(.deleteAfter(days: 1)),
            "Originals are kept for 1 day after the book was saved or last edited, then deleted."
        )
        XCTAssertEqual(
            AudioEditingSettingsWording.explanation(.delete),
            "No original is kept: edits change the audio in place, and saved edits can't be undone."
        )
        // A change reaches only what is saved from then on (FU29). That is
        // text under the controls, and the hint no longer says otherwise.
        XCTAssertEqual(
            AudioEditingSettingsWording.policyCaption(.keep),
            "Originals are kept until the book is removed. A change applies to recordings and edits you save from now on. "
                + "Originals already kept stay at least as long as before."
        )
        XCTAssertFalse(AudioEditingSettingsWording.policyHint.contains("already kept"), AudioEditingSettingsWording.policyHint)
        let model = AudioEditingSettingsModel(store: store)
        var changes = 0
        let subscription = model.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        AudioOriginalPolicy.saveGlobal(.deleteAfter(days: 3), in: store)
        XCTAssertGreaterThan(changes, 0, "a change made in the store was not shown")
        XCTAssertEqual(model.days, 3)
        model.choice = .keep
        XCTAssertEqual(AudioOriginalPolicy.global(in: store), .keep)

        model.choice = .deleteAfterDays
        let section = Form { AudioEditingSettingsSection(store: store) }
        // Drawn once an accessibility client finds both controls, which are
        // read below as it finds them. From macOS 27 on SwiftUI draws the
        // pop-up button itself (TL33), so a wait for an `NSPopUpButton` ran
        // its whole five seconds.
        let wanted: Set = [AudioEditingSettingsWording.policyLabel, AudioEditingSettingsWording.daysLabel]
        try withHostedView(section, size: NSSize(width: 600, height: 400), until: {
            wanted.isSubset(of: self.accessibleControls(in: $0).map(\.label))
        }) { hosting in
            let controls = accessibleControls(in: hosting)
            let picker = try XCTUnwrap(
                controls.first { $0.label == AudioEditingSettingsWording.policyLabel },
                "\(controls.map(\.label))"
            )
            XCTAssertEqual(picker.hint, AudioEditingSettingsWording.policyHint)
            let stepper = try XCTUnwrap(
                controls.first { $0.label == AudioEditingSettingsWording.daysLabel },
                "\(controls.map(\.label))"
            )
            XCTAssertEqual(stepper.valueDescription, "3 days")
        }
    }

    // MARK: - Helpers

    /// What sweeping `packages` at `now` under `global` does, each package
    /// standing for a book of its own whose file is `bookFile`, with the
    /// books `isInUse` names in use and origin records read by `loadOrigin`.
    private func sweep(
        _ packages: [URL],
        bookFile: String = "Ridge Walk.m4a",
        global: AudioOriginalPolicy,
        now: Date,
        isInUse: (UUID) -> Bool = { _ in false },
        loadOrigin: (URL) throws -> BookOrigin? = BookOrigin.load(fromPackage:)
    ) -> AudioOriginalSweep.Result {
        AudioOriginalSweep.sweep(
            packages: packages.map { AudioOriginalSweep.Package(bookID: UUID(), url: $0, bookFile: bookFile) },
            global: global,
            now: now,
            isInUse: isInUse,
            loadOrigin: loadOrigin
        )
    }

    /// What `model`'s background sweep at `now` reported, waiting for it.
    @MainActor
    private func sweepInBackground(_ model: LibraryViewModel, now: Date) -> AudioOriginalSweep.Result? {
        let swept = expectation(description: "the sweep finished")
        swept.assertForOverFulfill = false
        let outcome = SweepOutcome()
        model.sweepAudioOriginalsInBackground(now: now) { result in
            outcome.set(result)
            swept.fulfill()
        }
        wait(for: [swept], timeout: 20)
        return outcome.result
    }

    /// `sweepInBackground(_:now:)` for an asynchronous test.
    @MainActor
    private func sweepInBackgroundAsync(_ model: LibraryViewModel, now: Date) async -> AudioOriginalSweep.Result? {
        let swept = expectation(description: "the sweep finished")
        swept.assertForOverFulfill = false
        let outcome = SweepOutcome()
        model.sweepAudioOriginalsInBackground(now: now) { result in
            outcome.set(result)
            swept.fulfill()
        }
        await fulfillment(of: [swept], timeout: 20)
        return outcome.result
    }

    /// A library of one recording, its package in a folder of the sandbox's
    /// library of this test's own, its take saved at `saved` under the
    /// book's own `policy`.
    @MainActor
    private func makeLibraryWithRecording(policy: AudioOriginalPolicy?) throws -> (LibraryViewModel, Book, URL) {
        let folderPath = "Original Sweep \(UUID().uuidString.prefix(8))"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let package = try makeRecordingPackage(policy: policy, in: folder)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let book = Book(
            title: "Ridge Walk",
            format: .audio,
            filePath: package.appendingPathComponent("Ridge Walk.m4a").path,
            md5Hash: UUID().uuidString,
            folderPath: folderPath,
            tmbDirectoryName: package.lastPathComponent
        )
        model.library.addBook(book)
        return (model, book, package)
    }

    /// A recording's package in a folder of this test's own, or in `folder`:
    /// its audio, its take unless `keepsTake` is false, and its origin
    /// record unless `writesRecord` is false, the take saved at `saved`
    /// under the book's own `policy`.
    private func makeRecordingPackage(
        policy: AudioOriginalPolicy?,
        atLastEdit: AudioOriginalPolicy? = nil,
        keepsTake: Bool = true,
        writesRecord: Bool = true,
        in folder: URL? = nil
    ) throws -> URL {
        let parent = try folder ?? RecordingAudioFixtures.makeTakesFolder(for: self)
        let package = parent.appendingPathComponent("Ridge Walk-Unknown-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: package.appendingPathComponent("Ridge Walk.m4a"))
        try Data("take".utf8).write(to: package.appendingPathComponent(BookOrigin.originalTakeFileName))
        if writesRecord {
            try BookOrigin(
                kind: .recording,
                recordedAt: Self.saved.addingTimeInterval(-120),
                duration: 95,
                inputDeviceName: "MacBook Air Microphone",
                originalTake: keepsTake
                    ? BookOrigin.OriginalTake(
                        fileName: BookOrigin.originalTakeFileName, lastEditedAt: Self.saved, policyOverride: policy, policyAtLastEdit: atLastEdit
                    )
                    : nil
            ).save(toPackage: package)
        }
        return package
    }

    /// An imported audiobook's package in a folder of this test's own:
    /// "Canal Survey.m4b", whose bytes stand in for audio, its original kept
    /// under the history's folder, and a history of one cut made at `saved`,
    /// rendered into the book's file then when `rendered`, under the book's
    /// own `policy`.
    private func makeEditedPackage(policy: AudioOriginalPolicy?, atLastEdit: AudioOriginalPolicy? = nil, rendered: Bool) throws -> URL {
        let parent = try RecordingAudioFixtures.makeTakesFolder(for: self)
        let package = parent.appendingPathComponent("Canal Survey-Unknown-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("survey audio".utf8).write(to: package.appendingPathComponent("Canal Survey.m4b"))
        var list = AudioEditList(
            audioFile: "Canal Survey.m4b",
            original: try AudioEditPackage.keepOriginal(ofAudioFile: "Canal Survey.m4b", inPackage: package, at: Self.saved)
        )
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: Self.saved)
        if rendered {
            list.markRendered(entryIDs: [cut.id], at: Self.saved, checksum: try XCTUnwrap(AudioEditPackage.checksum(of: "Canal Survey.m4b", in: package)))
        }
        try AudioEditHistoryStore.write(
            AudioEditHistory(policyOverride: policy, policyAtLastEdit: atLastEdit, files: [list]),
            source: .noRecord,
            toPackage: package,
            bookFile: "Canal Survey.m4b"
        )
        return package
    }

    /// The edit list of "Canal Survey.m4b" in `package`, as edits.json holds it.
    private func editList(in package: URL) throws -> AudioEditList {
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Canal Survey.m4b") else {
            throw AudioEditError.historyUnusable("unreadable in the test")
        }
        return try XCTUnwrap(history.list(for: "Canal Survey.m4b"))
    }

    /// Whether `package` still holds its original take.
    private func hasTake(_ package: URL) -> Bool {
        FileManager.default.fileExists(atPath: package.appendingPathComponent(BookOrigin.originalTakeFileName).path)
    }

    /// Decodes config.json text as `ConfigService` does.
    private func config(_ json: String) throws -> ConfigService.AppConfig {
        try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data(json.utf8))
    }
}

/// What a background sweep reported, handed from its queue to the test.
private final class SweepOutcome: Sendable {
    /// The result, behind a lock.
    private let stored = OSAllocatedUnfairLock<AudioOriginalSweep.Result?>(initialState: nil)

    /// The result, once reported.
    var result: AudioOriginalSweep.Result? {
        stored.withLock { $0 }
    }

    /// Keeps `result`.
    func set(_ result: AudioOriginalSweep.Result) {
        stored.withLock { $0 = result }
    }
}

extension AudioOriginalPolicy {
    /// Saves `policy` as the global policy in `store`. Choosing keep or
    /// delete leaves the number of days as it was, for when the user
    /// chooses to delete after some days again. Only tests save it whole.
    static func saveGlobal(_ policy: AudioOriginalPolicy, in store: UserDefaults) {
        choicePreference.write(policy.choice, to: store)
        if case .deleteAfter(let days) = policy {
            daysPreference.write(days, to: store)
        }
    }
}
