import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthBase

extension AudioEditList {
    /// Notes, at `date`, a save of the edits `entryIDs` as begun, in place,
    /// and finished, the file then having the checksum `checksum`; and says
    /// whether the list knows how many of its edits that file holds.
    @discardableResult
    mutating func markRendered(entryIDs: [UUID], at date: Date, checksum: String = UUID().uuidString) -> Bool {
        beginSave(putting: AudioEditedFile(path: audioFile, checksum: checksum), holding: entryIDs, over: file.checksum ?? "before", at: date)
        settle(on: checksum)
        finishSave()
        return renderedCursor != nil
    }
}

/// The audio edit list, the version control of a book's audio (FR04): edits
/// recorded in order and undone and redone by a cursor, a new edit after an
/// undo discarding the undone tail; what the book's audio holds as last
/// rendered; undo stopping where the audio the edits start from already
/// holds them once the original is gone; edits.json written, read back,
/// preserved when damaged, and left alone when newer or only in the cloud;
/// a recording's take recorded by its origin record until its first edit;
/// and the originals and takes the package keeps.
final class AudioEditListTests: XCTestCase {

    /// When the edits in these tests were made.
    private static let start = Date(timeIntervalSince1970: 1_791_000_000)

    /// A moment `seconds` after `start`.
    private func moment(_ seconds: TimeInterval) -> Date {
        Self.start.addingTimeInterval(seconds)
    }

    // MARK: - Edits in edits.json

    /// Every kind of edit reads back from JSON exactly as it was written.
    func testEveryEditRoundTripsThroughJSON() throws {
        let take = AudioEditTake(file: "audioEdits/takes/A.caf", range: AudioTimeRange(start: 0.25, end: 2))
        let edits: [AudioEdit] = [
            .trimStart(to: 1.5),
            .trimEnd(at: 590),
            .cut(AudioTimeRange(start: 5, end: 7)),
            .move(AudioTimeRange(start: 10, end: 12), to: 2),
            .insertSilence(at: 3, duration: 1),
            .replace(AudioTimeRange(start: 4, end: 6), with: take),
            .setChapter(at: 120, title: "Part Two: The Ferry"),
            .removeChapter(at: 120),
            .filter(chain: "highpass=f=80,volume=3dB", range: AudioTimeRange(start: 0, end: 10)),
            .filter(chain: "loudnorm=I=-16", range: nil),
            .gain(decibels: -3, range: AudioTimeRange(start: 1, end: 2)),
            .gain(decibels: 6, range: nil),
        ]
        let data = try JSONEncoder().encode(edits)
        XCTAssertEqual(try JSONDecoder().decode([AudioEdit].self, from: data), edits)
    }

    /// An edit is one object naming its kind, with only the fields its kind
    /// uses; a filter over the whole file has no range at all.
    func testAnEditIsWrittenAsItsKindAndFields() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(
            String(decoding: try encoder.encode(AudioEdit.cut(AudioTimeRange(start: 5, end: 7))), as: UTF8.self),
            #"{"end":7,"kind":"cut","start":5}"#
        )
        XCTAssertEqual(
            String(decoding: try encoder.encode(AudioEdit.filter(chain: "areverse", range: nil)), as: UTF8.self),
            #"{"chain":"areverse","kind":"filter"}"#
        )
    }

    /// A kind this version does not know is refused, never guessed at.
    func testAnUnknownKindIsRefused() {
        XCTAssertThrowsError(try JSONDecoder().decode(AudioEdit.self, from: Data(#"{"kind":"warp","at":3}"#.utf8)))
    }

    // MARK: - Undo and Redo

    /// The cursor counts the applied edits: undo moves it back, redo forward,
    /// and the applied edits are the ones before it, oldest first.
    func testEditsAreAppliedInOrderAndUndoneAndRedoneByTheCursor() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let cut = list.record(.cut(AudioTimeRange(start: 5, end: 7)), at: moment(1))
        let silence = list.record(.insertSilence(at: 3, duration: 1), at: moment(2))

        XCTAssertEqual(list.cursor, 2)
        XCTAssertEqual(list.appliedEntries.map(\.id), [cut.id, silence.id])
        XCTAssertTrue(list.canUndo)
        XCTAssertFalse(list.canRedo)
        XCTAssertEqual(list.nextUndo, silence)

        XCTAssertEqual(list.undo(at: moment(3)), silence)
        XCTAssertEqual(list.appliedEntries.map(\.id), [cut.id])
        XCTAssertEqual(list.nextRedo, silence)
        XCTAssertEqual(list.undo(at: moment(4)), cut)
        XCTAssertEqual(list.cursor, 0)
        XCTAssertFalse(list.canUndo)
        XCTAssertEqual(list.undoLimit, .nothingToUndo)

        XCTAssertEqual(list.redo(at: moment(5)), cut)
        XCTAssertEqual(list.redo(at: moment(6)), silence)
        XCTAssertEqual(list.entries.count, 2)
        XCTAssertEqual(list.cursor, 2)
    }

    /// A new edit after an undo discards the undone edits: they can no
    /// longer be redone.
    func testANewEditAfterAnUndoDiscardsTheUndoneTail() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let first = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        list.record(.cut(AudioTimeRange(start: 3, end: 4)), at: moment(2))
        list.record(.cut(AudioTimeRange(start: 5, end: 6)), at: moment(3))
        list.undo(at: moment(4))
        list.undo(at: moment(5))

        let replacement = list.record(.trimEnd(at: 30), at: moment(6))

        XCTAssertEqual(list.entries.map(\.id), [first.id, replacement.id])
        XCTAssertEqual(list.cursor, 2)
        XCTAssertFalse(list.canRedo)
    }

    /// Undo with nothing to undo, and redo with nothing undone, change
    /// nothing.
    func testUndoAndRedoChangeNothingAtTheirEnds() {
        var list = AudioEditList(audioFile: "Ferry.m4a")
        let before = list
        XCTAssertNil(list.undo(at: moment(1)))
        XCTAssertNil(list.redo(at: moment(1)))
        XCTAssertEqual(list, before)
    }

    /// The policy's days count from the last change: every edit, undo, redo,
    /// and render counts the original as edited.
    func testEachChangeCountsTheOriginalAsEdited() throws {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let edit = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(10))
        XCTAssertEqual(list.original?.lastEditedAt, moment(10))
        list.undo(at: moment(20))
        XCTAssertEqual(list.original?.lastEditedAt, moment(20))
        list.redo(at: moment(30))
        XCTAssertEqual(list.original?.lastEditedAt, moment(30))
        list.markRendered(entryIDs: [edit.id], at: moment(40))
        XCTAssertEqual(list.original?.lastEditedAt, moment(40))
        XCTAssertEqual(list.entries.first?.madeAt, moment(10), "an entry keeps the time it was made")
    }

    // MARK: - The Rendered State

    /// Before any render the book's audio is the original; a render of the
    /// applied edits leaves nothing to render, until the next edit.
    func testARenderOfTheAppliedEditsLeavesNothingToRender() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        XCTAssertTrue(list.isRendered, "the untouched file is the original")
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        XCTAssertFalse(list.isRendered)

        XCTAssertTrue(list.markRendered(entryIDs: [cut.id], at: moment(2)))
        XCTAssertTrue(list.isRendered)
        XCTAssertEqual(list.renderedCursor, 1)
        XCTAssertEqual(list.lastRenderedAt, moment(2))

        list.undo(at: moment(3))
        XCTAssertFalse(list.isRendered, "an undo past the render is a change to render")
    }

    /// Discarding undone edits the book's audio holds leaves that audio
    /// holding edits the list no longer has.
    func testDiscardingRenderedEditsLeavesTheAudioHoldingEditsNoLongerListed() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let first = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        let second = list.record(.cut(AudioTimeRange(start: 3, end: 4)), at: moment(2))
        list.markRendered(entryIDs: [first.id, second.id], at: moment(3))
        list.undo(at: moment(4))

        list.record(.insertSilence(at: 1, duration: 1), at: moment(5))

        XCTAssertNil(list.renderedCursor)
        XCTAssertFalse(list.isRendered)
        XCTAssertFalse(list.canForgetOriginal, "only the original can make the list's state again")
    }

    /// A render made from edits the list has since replaced is not taken
    /// for the list's own: the file holds edits it no longer has.
    func testARenderOfEditsTheListNoLongerHoldsIsNotTakenForTheList() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let first = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        list.undo(at: moment(2))
        list.record(.cut(AudioTimeRange(start: 8, end: 9)), at: moment(3))

        XCTAssertFalse(list.markRendered(entryIDs: [first.id], at: moment(4)))
        XCTAssertNil(list.renderedCursor)
    }

    // MARK: - An Unfinished Save (B260)

    /// While a save isn't finished, the checksum of the file in place says
    /// which edits it holds: those of the edited file, those of the one
    /// before, or, for any other, nobody knows which. The original stays
    /// meanwhile, and so do the takes that either file could need.
    func testTheFileInPlaceSaysHowFarASaveCame() {
        let punchIn = AudioEdit.replace(
            AudioTimeRange(start: 1, end: 2), with: AudioEditTake(file: "takes/one.caf", range: AudioTimeRange(start: 0, end: 1))
        )
        var list = AudioEditList(audioFile: "Ferry.m4a")
        let first = list.record(punchIn, at: moment(1), madeOn: "before")
        list.beginSave(putting: AudioEditedFile(path: "Ferry.m4a", checksum: "after"), holding: [first.id], over: "before", at: moment(2))
        XCTAssertFalse(list.isRendered, "nothing has moved yet")
        XCTAssertEqual(list.renderedCursor, 0)

        list.settle(on: "after")
        XCTAssertTrue(list.holdsAppliedEdits)
        XCTAssertFalse(list.isRendered, "the book's record doesn't know it yet")
        XCTAssertEqual(list.lastRenderedAt, moment(2))
        XCTAssertEqual(list.takesInUse, ["takes/one.caf"], "the file before may come back")

        list.settle(on: "another")
        XCTAssertNil(list.renderedCursor)
        XCTAssertFalse(list.continues(from: "another"))
        list.settle(on: nil)
        XCTAssertFalse(list.continues(from: "before"), "a file nobody could read is taken for neither")

        list.settle(on: "before")
        XCTAssertFalse(list.isRendered)
        XCTAssertTrue(list.continues(from: "before"))
        list.finishSave()
        XCTAssertNotNil(list.unfinishedSave, "with the file before in place, nothing is finished")

        list.settle(on: "after")
        list.finishSave()
        XCTAssertNil(list.unfinishedSave)
        XCTAssertTrue(list.isRendered)
        XCTAssertEqual(list.takesInUse, [])
        XCTAssertFalse(list.continues(from: "before"), "the edit would be made twice")
    }

    /// An original stays while a save isn't finished, even with every edit
    /// undone that the file in place seems to hold.
    func testAnUnfinishedSaveKeepsTheOriginal() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        list.beginSave(putting: AudioEditedFile(path: "Ferry.m4a", checksum: "after"), holding: [cut.id], over: "before", at: moment(2))
        list.settle(on: "before")
        list.undo(at: moment(3))

        XCTAssertTrue(list.isRendered, "the file before holds no edit")
        XCTAssertFalse(list.forgetOriginal(at: moment(4)), "the edited file may yet arrive")
        list.withdrawSave()
        XCTAssertTrue(list.forgetOriginal(at: moment(5)))
    }

    /// Edits discarded during an unfinished save leave neither of its files
    /// holding exactly what the list has.
    func testDiscardedEditsAreForgottenOfBothFiles() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        list.beginSave(putting: AudioEditedFile(path: "Ferry.m4a", checksum: "after"), holding: [cut.id], over: "before", at: moment(2))
        list.settle(on: "before")
        list.undo(at: moment(3))
        list.record(.cut(AudioTimeRange(start: 5, end: 6)), at: moment(4))

        list.settle(on: "after")
        XCTAssertNil(list.renderedCursor, "the file holds the cut that was discarded")
        list.settle(on: "before")
        XCTAssertEqual(list.renderedCursor, 0)
    }

    /// A save under a new name is found by both names, each telling of its
    /// own file, whichever the book's record gives.
    func testASaveUnderANewNameIsFoundByBothNames() throws {
        var list = AudioEditList(audioFile: "audio/2.flac")
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1), madeOn: "before")
        list.beginSave(putting: AudioEditedFile(path: "audio/2.m4a", checksum: "after"), holding: [cut.id], over: "before", at: moment(2))
        var history = AudioEditHistory(files: [AudioEditList(audioFile: "audio/1.wav"), list])

        let old = try XCTUnwrap(history.list(for: "audio/2.flac")), new = try XCTUnwrap(history.list(for: "audio/2.m4a"))
        XCTAssertEqual([old.renderedCursor, new.renderedCursor], [0, 1])
        XCTAssertEqual([old.replacedFile, new.replacedFile], [nil, "audio/2.flac"])
        XCTAssertNil(history.list(for: "audio/3.wav"))

        var finished = new
        finished.finishSave()
        history.setList(finished)
        XCTAssertEqual(history.files.map(\.audioFile), ["audio/1.wav", "audio/2.m4a"], "one list, in its place")
        XCTAssertNil(history.list(for: "audio/2.flac"))
    }

    /// The editor may reuse a checksum only while the file stays the
    /// same. An in-place change can preserve the size and date.
    func testTheEditorRechecksAFileWithTheSameSizeAndDate() throws {
        let package = try makePackage()
        let file = package.appendingPathComponent("Ferry.wav")
        /// Writes `text` as the file, last changed at `date`.
        func write(_ text: String, at date: Date) throws {
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try write("one take", at: moment(0))
        let first = AudioEditPackage.knownChecksum(of: "Ferry.wav", in: package)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, AudioEditPackage.checksum(of: "Ferry.wav", in: package))

        try write("two take", at: moment(0))
        XCTAssertEqual(AudioEditPackage.knownChecksum(of: "Ferry.wav", in: package), AudioEditPackage.checksum(of: "Ferry.wav", in: package))
        XCTAssertNotEqual(AudioEditPackage.checksum(of: "Ferry.wav", in: package), first)

        try write("two take", at: moment(1))
        let second = AudioEditPackage.checksum(of: "Ferry.wav", in: package)
        XCTAssertEqual(AudioEditPackage.knownChecksum(of: "Ferry.wav", in: package), second)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(AudioEditPackage.knownChecksum(of: "Ferry.wav", in: package))
    }

    /// A history with an unfinished save is written in a layout that an
    /// earlier TextMouth leaves alone, and once it is finished in the one it
    /// reads; both read back exactly. A list of an earlier TextMouth, which
    /// names no checksum, reads as before.
    func testAnUnfinishedSaveIsWrittenInALayoutOfItsOwn() throws {
        let package = try makePackage()
        var list = AudioEditList(audioFile: "Ferry.m4b")
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1), madeOn: "before")
        let move = move(over: cut)
        list.beginSave(
            putting: AudioEditedFile(path: "Ferry.m4b", checksum: "after"), holding: [cut.id], over: "before",
            moving: move, at: moment(2)
        )
        XCTAssertEqual(list.unfinishedSave?.move, move)
        var history = AudioEditHistory(files: [list])
        XCTAssertEqual(history.version, 2)
        try AudioEditHistoryStore.write(history, source: .noRecord, toPackage: package, bookFile: "Ferry.m4b")
        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .found(history, .editsFile))

        list.settle(on: "after")
        list.finishSave()
        history.setList(list)
        XCTAssertEqual(history.version, 1)
        try AudioEditHistoryStore.write(history, source: .editsFile, toPackage: package, bookFile: "Ferry.m4b")
        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .found(history, .editsFile))

        let older = #"{"audioFile":"Ferry.m4b","entries":[],"cursor":0,"renderedCursor":0}"#
        let read = try JSONDecoder().decode(AudioEditList.self, from: Data(older.utf8))
        XCTAssertEqual(read, AudioEditList(audioFile: "Ferry.m4b"))
        XCTAssertTrue(read.continues(from: "any file"))
    }

    /// A sweep names each save that was stopped with its audio in place, for
    /// the library to finish at launch (FU119), and none that would have
    /// anything rendered or that a book in use still needs: a file that isn't
    /// the save's, an edit undone since, a book whose record names the file
    /// before.
    func testASweepNamesTheSavesThatOnlyLackTheirRecord() throws {
        for (old, new, bookFile) in [
            ("Ferry.wav", "Ferry.wav", "Ferry.wav"), ("Ferry.ogg", "Ferry.m4a", "Ferry.m4a"), ("audio/2.ogg", "audio/2.m4a", "audio"),
        ] {
            let package = try makePackage(), id = UUID()
            let file = package.appendingPathComponent(new)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("as recorded".utf8).write(to: package.appendingPathComponent(old))
            let before = try XCTUnwrap(AudioEditPackage.checksum(of: old, in: package))
            let staged = package.appendingPathComponent("staged")
            try Data("edited".utf8).write(to: staged)
            let edited = try XCTUnwrap(AudioEditPackage.checksum(of: "staged", in: package))
            var noted: AudioEditPlaces.Move?
            try AudioEditHistoryStore.replaceAudio(of: old, inPackage: package, bookFile: bookFile) { list in
                let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: self.moment(1), madeOn: before)
                let move = self.move(over: cut)
                noted = move
                list.beginSave(
                    putting: AudioEditedFile(path: new, checksum: edited), holding: [cut.id], over: before, moving: move, at: self.moment(2)
                )
            } by: {
                try Data("edited".utf8).write(to: file)
            }
            let named = { (bookFile: String, isInUse: Bool) in
                AudioOriginalSweep.sweep(
                    packages: [AudioOriginalSweep.Package(bookID: id, url: package, bookFile: bookFile)],
                    global: .keep, now: self.moment(3), isInUse: { _ in isInUse }
                ).stoppedSaves
            }

            let route = try XCTUnwrap(noted?.route, new)
            XCTAssertEqual(named(bookFile, false), [AudioOriginalSweep.StoppedSave(bookID: id, audioFile: new, route: route)], new)
            XCTAssertEqual(named(bookFile, true), [], "\(new): the book is in use")
            if old != new, bookFile == new {
                XCTAssertEqual(named(old, false), [], "the book's record names the file before")
            }
            try Data("half a downl".utf8).write(to: file)
            XCTAssertEqual(named(bookFile, false), [], "\(new): another file is in its place")
            try Data("edited".utf8).write(to: file)
            try AudioEditHistoryStore.update(package: package, bookFile: bookFile) { history in
                var list = try XCTUnwrap(history.list(for: new))
                // Without an original, no edit that the file holds can be undone.
                list.keepOriginal(AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
                XCTAssertNotNil(list.undo(at: self.moment(4)))
                history.setList(list)
            }
            XCTAssertEqual(named(bookFile, false), [], "\(new): the edit was undone since")
        }
    }

    /// How a save of `cut`, made on ten seconds of audio, is to move the places
    /// of a book with one bookmark and a reading position.
    private func move(over cut: AudioEditEntry) -> AudioEditPlaces.Move {
        var route = AudioEditorTimeMap.Route()
        route.make(AudioEditorTimeMap.Crossing(cut, before: 10, after: 9.0625))
        var book = Book(title: "Ferry", format: .audio, filePath: "", md5Hash: "")
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 2, characterOffset: 30)]
        book.readingPosition = ReadingPosition(chapterIndex: 1, characterOffset: 4)
        return AudioEditPlaces.Move(of: book, along: route)
    }

    // MARK: - Without the Original

    /// Once the original is gone, the edits start from the rendered audio:
    /// edits since the render can be undone, the rendered ones stay in the
    /// list for reference but cannot, and the model says why.
    func testWithoutTheOriginalUndoStopsAtTheRenderedAudio() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let first = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        let second = list.record(.cut(AudioTimeRange(start: 3, end: 4)), at: moment(2))
        list.markRendered(entryIDs: [first.id, second.id], at: moment(3))

        XCTAssertTrue(list.forgetOriginal(at: moment(4)))
        XCTAssertNil(list.original)
        XCTAssertEqual(list.originalDeletedAt, moment(4))
        XCTAssertEqual(list.baseCursor, 2)
        XCTAssertFalse(list.canUndo)
        XCTAssertEqual(list.undoLimit, .originalDeleted(moment(4)))
        XCTAssertEqual(list.entries.count, 2, "the rendered edits are kept for reference")

        let third = list.record(.trimEnd(at: 40), at: moment(5))
        XCTAssertTrue(list.canUndo, "an edit since the render can still be undone")
        XCTAssertEqual(list.entriesOverBase.map(\.id), [third.id])
        list.undo(at: moment(6))
        XCTAssertFalse(list.canUndo)
        XCTAssertTrue(list.canRedo)
    }

    /// The original is forgotten only while the book's audio holds exactly
    /// the applied edits: an edit not yet rendered, or an undo past the
    /// render, could only be made again from it.
    func testTheOriginalIsForgottenOnlyWhenTheAudioHoldsTheAppliedEdits() {
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        XCTAssertFalse(list.forgetOriginal(at: moment(2)), "an edit not rendered yet")
        list.markRendered(entryIDs: [cut.id], at: moment(3))
        list.undo(at: moment(4))
        XCTAssertFalse(list.forgetOriginal(at: moment(5)), "an undo past the render")
        XCTAssertNotNil(list.original)
        list.redo(at: moment(6))
        XCTAssertTrue(list.forgetOriginal(at: moment(7)))
    }

    /// Editing in place, with no original ever kept, undoes only what has
    /// not been rendered yet.
    func testEditingInPlaceUndoesOnlyWhatIsNotRendered() {
        var list = AudioEditList(audioFile: "Ferry.m4a")
        let cut = list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        XCTAssertTrue(list.canUndo)
        list.markRendered(entryIDs: [cut.id], at: moment(2))
        XCTAssertFalse(list.canUndo)
        XCTAssertEqual(list.undoLimit, .editedInPlace)
        XCTAssertEqual(
            AudioEditWording.undoLimit(.editedInPlace),
            "No original audio is kept for this book, so saved edits can't be undone."
        )
    }

    // MARK: - Damage

    /// A cursor outside the list's entries is damage, never repaired: a
    /// wrong cursor would apply edits the user undid.
    func testACursorOutsideTheEntriesIsDamage() {
        let json = #"{"audioFile":"Ferry.m4a","entries":[],"cursor":2,"renderedCursor":0}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AudioEditList.self, from: Data(json.utf8)))
        let rendered = #"{"audioFile":"Ferry.m4a","entries":[],"cursor":0,"renderedCursor":5}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AudioEditList.self, from: Data(rendered.utf8)))
        let wayBack = #"{"audioFile":"Ferry.m4a","entries":[],"cursor":0,"wayBack":{"count":1,"route":{"undone":[],"made":[]}}}"#
        XCTAssertThrowsError(try JSONDecoder().decode(AudioEditList.self, from: Data(wayBack.utf8)))
        let unfinished = #"""
            {"audioFile":"Ferry.m4a","entries":[],"cursor":0,"renderedCursor":0,
             "unfinishedSave":{"before":{"path":"Ferry.m4a"},"after":{"path":"Ferry.m4a","renderedCursor":1}}}
            """#
        XCTAssertThrowsError(try JSONDecoder().decode(AudioEditList.self, from: Data(unfinished.utf8)))
    }

    // MARK: - Takes

    /// The takes in use are those of every edit that can still be applied,
    /// undone ones included, but not of edits the audio the edits start
    /// from already holds.
    func testTakesInUseAreThoseOfEditsThatCanStillApply() {
        func punchIn(_ name: String) -> AudioEdit {
            .replace(AudioTimeRange(start: 1, end: 2), with: AudioEditTake(file: name, range: AudioTimeRange(start: 0, end: 1)))
        }
        var list = AudioEditList(audioFile: "Ferry.m4a", original: AudioOriginal(file: "original-take.caf", lastEditedAt: Self.start))
        let first = list.record(punchIn("takes/one.caf"), at: moment(1))
        list.record(punchIn("takes/two.caf"), at: moment(2))
        list.undo(at: moment(3))
        XCTAssertEqual(list.takesInUse, ["takes/one.caf", "takes/two.caf"])

        list.markRendered(entryIDs: [first.id], at: moment(4))
        list.forgetOriginal(at: moment(5))
        XCTAssertEqual(list.takesInUse, ["takes/two.caf"], "the rendered audio holds the first take")
    }

    /// The edits of a file follow it to the name its conversion gives it, but
    /// never over the edits of a file that has that name: both lists stay.
    func testEditsFollowAConvertedFileButReplaceNoOthers() throws {
        var converted = AudioEditList(audioFile: "audio/01.ogg"), other = AudioEditList(audioFile: "audio/02.m4a")
        converted.record(.trimStart(to: 1), at: moment(1))
        other.record(.trimEnd(at: 9), at: moment(2))
        var history = AudioEditHistory()
        history.setList(converted)
        history.setList(other)

        history.renameFile("audio/01.ogg", to: "audio/02.m4a")
        XCTAssertEqual(history.list(for: "audio/01.ogg"), converted)
        XCTAssertEqual(history.list(for: "audio/02.m4a"), other)

        history.renameFile("audio/01.ogg", to: "audio/01.m4a")
        XCTAssertNil(history.list(for: "audio/01.ogg"))
        XCTAssertEqual(try XCTUnwrap(history.list(for: "audio/01.m4a")).entries, converted.entries)
    }

    /// A take that no edit uses any more is deleted, and noted, so that a
    /// sync deletes it on the user's other devices too (B203).
    func testATakeNoLongerInUseIsDeletedOnTheOtherDevicesToo() throws {
        let package = try makeSandboxDirectory("unused-take"), take = "\(AudioEditPackage.takesFolder)/one.caf"
        let file = package.appendingPathComponent(take)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("take".utf8).write(to: file)
        let coming = AudioEditPackage.historyPath + ".set-aside-20261220T121100Z"
        try writeStorePointer(away: [coming], here: [take], in: package)
        XCTAssertEqual(AudioEditPackage.removeTakes([take], inPackage: package), 0)
        XCTAssertEqual(try Data(contentsOf: file), Data("take".utf8))
        try writeStorePointer(here: [take], in: package)
        XCTAssertEqual(AudioEditPackage.removeTakes([take], inPackage: package), 1)
        XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted, [take: ""])
    }

    /// Only a take goes that way: edits.json, which can be edited by hand,
    /// can name the book itself, or a file outside its package.
    func testAPathThatNamesNoTakeIsNeverDeleted() throws {
        let package = try makePackage()
        XCTAssertEqual(AudioEditPackage.removeTakes(["Ferry.m4b", "audioEdits/takes/../../Ferry.m4b"], inPackage: package), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("Ferry.m4b").path))
    }

    // MARK: - The History File

    /// A history is written as edits.json in the package's audioEdits folder
    /// and reads back exactly, with the book's own policy.
    func testAHistoryIsWrittenAndReadBackAsEditsJSON() throws {
        let package = try makePackage()
        var list = AudioEditList(audioFile: "Ferry.m4b")
        list.record(.setChapter(at: 60, title: "Crossing"), at: moment(1))
        let history = AudioEditHistory(policyOverride: .deleteAfter(days: 3), files: [list])

        try AudioEditHistoryStore.write(history, source: .noRecord, toPackage: package, bookFile: "Ferry.m4b")

        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("audioEdits/edits.json").path))
        XCTAssertEqual(
            AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"),
            .found(history, .editsFile)
        )
        let text = try String(contentsOf: AudioEditPackage.historyURL(in: package), encoding: .utf8)
        XCTAssertTrue(text.contains(#""version" : 1"#), text)
    }

    /// Markers are written with their list only when it has some, so a list
    /// without them is written as it was before markers were kept, and a
    /// list written then reads back with none.
    func testMarkersAreWrittenWithTheirListOnlyWhenThereAreAny() throws {
        let package = try makePackage()
        var list = AudioEditList(audioFile: "Ferry.m4b")
        list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: moment(1))
        try AudioEditHistoryStore.write(AudioEditHistory(files: [list]), source: .noRecord, toPackage: package, bookFile: "Ferry.m4b")
        let without = try String(contentsOf: AudioEditPackage.historyURL(in: package), encoding: .utf8)
        XCTAssertFalse(without.contains("markers"), without)

        list.setMarkers([
            AudioEditMarker(id: UUID(), time: 12.5, name: "Retake"),
            AudioEditMarker(id: UUID(), time: 3, name: ""),
        ])
        let history = AudioEditHistory(files: [list])
        try AudioEditHistoryStore.write(history, source: .editsFile, toPackage: package, bookFile: "Ferry.m4b")
        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .found(history, .editsFile))
        let with = try String(contentsOf: AudioEditPackage.historyURL(in: package), encoding: .utf8)
        XCTAssertTrue(with.contains(#""markers" : ["#), with)

        let older = #"{"audioFile": "Ferry.m4b", "entries": [], "cursor": 0, "renderedCursor": 0}"#
        XCTAssertEqual(try JSONDecoder().decode(AudioEditList.self, from: Data(older.utf8)).markers, [])
    }

    /// A package never edited has an empty history, and no file is made for
    /// it by reading.
    func testAPackageWithoutAHistoryHasAnEmptyOne() throws {
        let package = try makePackage()
        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .found(AudioEditHistory(), .noRecord))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.folder(in: package).path))
    }

    /// An edit can return both the list and its policy. A later writer
    /// returning a different type can throw without changing either on disk.
    func testTheLockedUpdateReturnsItsResultAndLeavesAThrownChangeOut() throws {
        enum Stop: Error { case refused }
        let package = try makePackage(), file = "Ferry.m4b"
        let (list, policy) = try AudioEditHistoryStore.update(package: package, bookFile: file) { history in
            var edits = history.listOrNew(for: file)
            edits.record(.trimStart(to: 1), at: self.moment(1))
            history.setList(edits)
            history.policyOverride = .keep
            return (edits, history.policyOverride)
        }
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: file) { history -> Int in
            history.policyOverride = .delete
            throw Stop.refused
        }) { error in
            guard case Stop.refused = error else { return XCTFail("Unexpected error \(error)") }
        }
        guard case .found(let stored, .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: file) else {
            return XCTFail("The saved history could not be read")
        }
        XCTAssertEqual(policy, .keep)
        XCTAssertEqual(stored.policyOverride, policy)
        XCTAssertEqual(stored.list(for: file), list)
    }

    /// A damaged history is preserved beside itself and reported unusable,
    /// and a change refuses to replace it unless asked to start over.
    func testADamagedHistoryIsPreservedAndReportedUnusable() throws {
        let package = try makePackage()
        let url = AudioEditPackage.historyURL(in: package)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":1,"files":[{"audioFile":"Ferry.m4b""#.utf8).write(to: url)

        guard case .unusable = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b") else {
            return XCTFail("a damaged history was read")
        }
        let copies = LibraryIndexQuarantine.existingCopies(of: url)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(contentsOf: try XCTUnwrap(copies.first)), try Data(contentsOf: url))

        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { _ in }) { error in
            guard case AudioEditError.historyUnusable = error else { return XCTFail("\(error)") }
        }
        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b", startingOver: true) { history in
            history.setList(AudioEditList(audioFile: "Ferry.m4b"))
        }
        guard case .found(let fresh, .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b") else {
            return XCTFail("the history was not started over")
        }
        XCTAssertEqual(fresh.files.map(\.audioFile), ["Ferry.m4b"])
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: url).count, 1, "the damaged copy stays")
    }

    /// Start Over replaces a damaged history only once a copy of it stands
    /// beside it. The read that found the damage makes one, but can't while
    /// the disk is full: then nothing changes, and the takes stay as well.
    func testADamagedHistoryIsNotReplacedWhileNoCopyOfItCanBeMade() throws {
        let package = try makePackage(), url = AudioEditPackage.historyURL(in: package)
        let take = package.appendingPathComponent(AudioEditPackage.takesFolder).appendingPathComponent("\(UUID().uuidString).caf")
        try FileManager.default.createDirectory(at: take.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("a recording".utf8).write(to: take)
        let damaged = Data(#"{"version":1,"files":[{"audioFile":"Ferry.m4b""#.utf8)
        try damaged.write(to: url)
        /// Starts the history over, as if the read had made no copy.
        func startOver(keepingUnusableBy keep: (URL) throws -> Void) throws {
            try AudioEditHistoryStore.update(
                package: package, bookFile: "Ferry.m4b", startingOver: true, keepingUnusableBy: keep
            ) { _ in
                for copy in LibraryIndexQuarantine.existingCopies(of: url) { try FileManager.default.removeItem(at: copy) }
            }
        }

        XCTAssertThrowsError(try startOver { _ in throw CocoaError(.fileWriteOutOfSpace) }) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path))

        // Once there is room, the copy is made before the history goes.
        try startOver(keepingUnusableBy: AudioEditPackage.keepUnusableHistory(inPackage:))
        XCTAssertEqual(try LibraryIndexQuarantine.existingCopies(of: url).map { try Data(contentsOf: $0) }, [damaged])
        guard case .found(AudioEditHistory(), .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b") else {
            return XCTFail("The history was not started over")
        }
    }

    /// A link to edits.json can return exactly the damaged bytes today
    /// and point to the empty history as soon as Start Over replaces it.
    func testALinkToTheDamagedHistoryCannotPreserveIt() throws {
        let package = try makePackage(), file = AudioEditPackage.historyURL(in: package)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let damaged = Data(repeating: 0x78, count: file.lastPathComponent.utf8.count)
        try damaged.write(to: file)
        let link = LibraryIndexQuarantine.copyURL(for: file, at: moment(0))
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: file.lastPathComponent)
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b", startingOver: true) { _ in })
        XCTAssertEqual(try Data(contentsOf: file), damaged)
    }

    /// An unreadable directory must never be copied as a history.
    func testADirectoryInPlaceOfTheHistoryIsLeftAlone() throws {
        let package = try makePackage(), file = AudioEditPackage.historyURL(in: package)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let sound = file.appendingPathComponent("unsorted.caf"), bytes = Data("voice".utf8)
        try bytes.write(to: sound)
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b", startingOver: true) { _ in })
        XCTAssertEqual(try Data(contentsOf: sound), bytes)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: file).isEmpty)
    }

    /// A history a later TextMouth wrote is left exactly as it is: not read,
    /// not preserved, not replaced.
    func testAHistoryFromANewerVersionIsLeftAlone() throws {
        let package = try makePackage()
        let url = AudioEditPackage.historyURL(in: package)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let newer = Data(#"{"version":3,"lanes":[]}"#.utf8)
        try newer.write(to: url)

        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .unsupportedVersion(3))
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            history.policyOverride = .keep
        }) { error in
            XCTAssertEqual(error as? AudioEditError, .historyFromNewerVersion(3))
        }
        XCTAssertEqual(try Data(contentsOf: url), newer)
        XCTAssertTrue(LibraryIndexQuarantine.existingCopies(of: url).isEmpty)
    }

    /// A history only in the cloud, or the origin record standing for one,
    /// is never read, so it is never downloaded.
    func testAHistoryOnlyInTheCloudIsNotRead() throws {
        let package = try makePackage()
        let refusal = NSError(domain: NSPOSIXErrorDomain, code: Int(EDEADLK))
        XCTAssertEqual(
            AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b", using: { _ in throw refusal }),
            .inCloud
        )
        XCTAssertEqual(
            AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b", loadOrigin: { _ in throw refusal }),
            .inCloud
        )
        XCTAssertThrowsError(try AudioEditHistoryStore.update(
            package: package,
            bookFile: "Ferry.m4b",
            using: { _ in throw refusal }
        ) { _ in }) { error in
            XCTAssertEqual(error as? AudioEditError, .historyInCloud)
        }
    }

    /// A history the sync has yet to bring, as while a book downloads, is not
    /// taken for none: a new one would replace it on every device. Once the
    /// sync is off nothing brings it, and the audio can be edited.
    func testAHistoryStillToBeFetchedIsNotReplacedByANewOne() throws {
        let package = try makePackage(), wasOn = SyncActivity.isOn
        try writeStorePointer(away: ["audioEdits/edits.json"], here: ["Ferry.m4b"], in: package)
        defer { SyncActivity.set(wasOn) }
        SyncActivity.set(true)

        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .inCloud)
        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { $0.policyOverride = .delete }) { error in
            XCTAssertEqual(error as? AudioEditError, .historyInCloud)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: package).path))
        XCTAssertEqual(
            AudioEditError.historyIsInCloud(isPhone: false),
            "The edit history is only in the cloud, not on this Mac yet. Try again once the book has downloaded."
        )
        XCTAssertEqual(AudioEditError.historyIsInCloud(isPhone: true), "Try again once the book has downloaded.")

        SyncActivity.set(false)
        XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4b"), .found(AudioEditHistory(), .noRecord))
    }

    /// A launch sweeps before the sync is on. A recording whose edits have yet
    /// to arrive keeps its original even so: its older origin record says that
    /// the time is up, and only the edits say what was decided since.
    func testALaunchKeepsTheOriginalWhileTheHistoryIsStillToBeFetched() throws {
        let package = try makePackage(recording: true, takePolicy: .delete), wasOn = SyncActivity.isOn
        try writeStorePointer(away: ["audioEdits/edits.json"], here: ["Ferry.m4a", BookOrigin.originalTakeFileName], in: package)
        defer { SyncActivity.set(wasOn) }
        SyncActivity.set(false)
        let swept = { AudioOriginalSweep.sweep(
            packages: [AudioOriginalSweep.Package(bookID: UUID(), url: package, bookFile: "Ferry.m4a")], global: .keep, now: self.moment(1)
        ) }

        XCTAssertEqual(swept(), AudioOriginalSweep.Result(leftInCloud: 1))
        let take = package.appendingPathComponent(BookOrigin.originalTakeFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: package).path))

        // The current history may be absent on purpose. A copy of
        // another history in transit can need this original just as much.
        let coming = AudioEditPackage.historyPath + ".set-aside-20261220T121100Z"
        try writeStorePointer(away: [coming], here: ["Ferry.m4a", BookOrigin.originalTakeFileName], in: package)
        XCTAssertEqual(swept(), AudioOriginalSweep.Result(leftInCloud: 1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: take.path))

        // With nothing on its way, the record is all there is, and is followed.
        try FileManager.default.removeItem(at: package.appendingPathComponent(StorePointer.fileName))
        XCTAssertEqual(swept().removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: take.path))
    }

    /// A change that changes nothing writes nothing.
    func testAnUnchangedHistoryIsNotWritten() throws {
        let package = try makePackage()
        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { _ in }
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: package).path))
    }

    /// An editor still open after someone deleted the book's package in
    /// Finder doesn't make the package again: with no book in it, it would
    /// neither open nor count as lost (B173). Nothing an edit keeps is
    /// written, and the sweep of originals passes the book by.
    func testAnEditOfADeletedPackageDoesNotMakeItAgain() throws {
        let package = try makePackage()
        try FileManager.default.removeItem(at: package)

        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { _ in
            XCTFail("the edit went on without its package")
        }) { error in
            XCTAssertEqual(error as? AudioEditError, .missingAudio("Ferry.m4b"))
        }
        let swept = AudioOriginalSweep.sweep(
            packages: [AudioOriginalSweep.Package(bookID: UUID(), url: package, bookFile: "Ferry.m4b")],
            global: .delete,
            now: Self.start
        )
        XCTAssertEqual(swept, AudioOriginalSweep.Result())
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
    }

    /// A replacement after the history write must retain its own origin
    /// record and its own sound, even when the old path is reused.
    func testReplacingThePackageDuringCleanupLeavesItsRecordingAlone() throws {
        let package = try makePackage(), other = try makePackage(recording: true)
        let retired = package.deletingLastPathComponent().appendingPathComponent("Retired.tmb")
        let file = "Ferry.m4b", take = AudioEditPackage.takesFolder + "/voice.caf"
        let sound = other.appendingPathComponent(take), bytes = Data("new recording".utf8)
        try FileManager.default.createDirectory(at: sound.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: sound)
        var list = AudioEditList(audioFile: file)
        list.record(.insert(at: 0, with: .init(file: take, range: .init(start: 0, end: 1))), at: Self.start)
        try AudioEditHistoryStore.write(.init(files: [list]), source: .editsFile, toPackage: package, bookFile: file)

        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: file, loadOrigin: { place in
            try FileManager.default.moveItem(at: package, to: retired)
            try FileManager.default.moveItem(at: other, to: place)
            return try BookOrigin.load(fromPackage: place)
        }) { $0.removeList(for: file) })
        XCTAssertNotNil(try BookOrigin.load(fromPackage: package)?.originalTake)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(take)), bytes)
    }

    // MARK: - A Recording's Take

    /// A recording never edited has its take, as its origin record holds
    /// it, as the original of its file, under the record's own policy.
    func testARecordingsTakeIsTheOriginalOfItsFile() throws {
        let package = try makePackage(recording: true, takePolicy: .keep)

        guard case .found(let history, .recordingOrigin) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4a") else {
            return XCTFail("the take was not found")
        }
        XCTAssertEqual(history.policyOverride, .keep)
        XCTAssertEqual(
            history.list(for: "Ferry.m4a")?.original,
            AudioOriginal(file: BookOrigin.originalTakeFileName, lastEditedAt: Self.start)
        )
    }

    /// Until the recording is edited, its origin record keeps describing the
    /// take: a change of its policy or its date goes there, and no edits.json
    /// is made.
    func testARecordingKeepsItsTakeInItsOriginRecordUntilItIsEdited() throws {
        let package = try makePackage(recording: true)

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4a") { history in
            history.policyOverride = .deleteAfter(days: 9)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: package).path))
        let take = try XCTUnwrap(try BookOrigin.load(fromPackage: package)?.originalTake)
        XCTAssertEqual(take.policyOverride, .deleteAfter(days: 9))
        XCTAssertEqual(take.fileName, BookOrigin.originalTakeFileName)
    }

    /// The first edit moves the take's record into edits.json, and the origin
    /// record no longer describes it, so one record describes it at a time.
    func testTheFirstEditMovesTheTakesRecordIntoTheHistory() throws {
        let package = try makePackage(recording: true, takePolicy: .keep)

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4a") { history in
            var list = history.listOrNew(for: "Ferry.m4a")
            list.record(.cut(AudioTimeRange(start: 1, end: 2)), at: self.moment(60))
            history.setList(list)
        }

        let origin = try XCTUnwrap(try BookOrigin.load(fromPackage: package))
        XCTAssertNil(origin.originalTake)
        XCTAssertEqual(origin.kind, .recording, "the rest of the origin record stays")
        guard case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4a") else {
            return XCTFail("edits.json was not written")
        }
        XCTAssertEqual(history.policyOverride, .keep)
        XCTAssertEqual(history.list(for: "Ferry.m4a")?.original?.file, BookOrigin.originalTakeFileName)
        XCTAssertEqual(history.list(for: "Ferry.m4a")?.original?.lastEditedAt, moment(60))
    }

    /// A marker dropped on a recording never edited moves the take's record
    /// into edits.json too, as its origin record has no place for markers.
    func testAMarkerOnARecordingMovesTheTakesRecordIntoTheHistory() throws {
        let package = try makePackage(recording: true, takePolicy: .keep)
        let marker = AudioEditMarker(id: UUID(), time: 4, name: "Cough")

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4a") { history in
            var list = history.listOrNew(for: "Ferry.m4a")
            list.setMarkers([marker])
            history.setList(list)
        }

        XCTAssertNil(try BookOrigin.load(fromPackage: package)?.originalTake)
        guard case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "Ferry.m4a") else {
            return XCTFail("edits.json was not written")
        }
        XCTAssertEqual(history.list(for: "Ferry.m4a")?.markers, [marker])
        XCTAssertEqual(history.list(for: "Ferry.m4a")?.original?.file, BookOrigin.originalTakeFileName)
    }

    // MARK: - Files in the Package

    /// The history's folder is never taken for the book itself: a package
    /// whose record is lost still finds its one book file beside it.
    func testTheEditFolderIsNeverTakenForTheBook() throws {
        let package = try makePackage()
        try FileManager.default.removeItem(at: package.appendingPathComponent("audio"))
        try AudioEditHistoryStore.write(
            AudioEditHistory(files: [AudioEditList(audioFile: "Ferry.m4b")]),
            source: .noRecord,
            toPackage: package,
            bookFile: "Ferry.m4b"
        )
        XCTAssertFalse(FileImportService.isPackageContentName(AudioEditPackage.folderName))
        XCTAssertEqual(try FileImportService.retainedContentURL(in: package).lastPathComponent, "Ferry.m4b")
    }

    /// A path a history names is used only when it stays inside the package.
    func testPathsMustStayInsideThePackage() throws {
        let package = try makePackage()
        for path in ["original-take.caf", "audioEdits/originals/audio/Disc 2/03.mp3", "a.b/c"] {
            XCTAssertEqual(AudioEditPackage.url(of: path, in: package), package.appendingPathComponent(path), path)
        }
        for path in ["", "/etc/hosts", "../Other.tmb/book.m4a", "audioEdits/../../x", "a//b", "./a", "a/."] {
            XCTAssertNil(AudioEditPackage.url(of: path, in: package), path)
        }
        XCTAssertEqual(
            AudioEditPackage.path(of: package.appendingPathComponent("audio/Disc 2/03.mp3"), in: package),
            "audio/Disc 2/03.mp3"
        )
        XCTAssertNil(AudioEditPackage.path(of: package.deletingLastPathComponent().appendingPathComponent("x.m4a"), in: package))
    }

    /// An original is a copy of the file as it is, under the originals
    /// folder at the file's own path, and an earlier original whose record
    /// was lost is never overwritten.
    func testAnOriginalIsACopyThatNeverOverwritesAnother() throws {
        let package = try makePackage()
        let original = try AudioEditPackage.keepOriginal(ofAudioFile: "Ferry.m4b", inPackage: package, at: moment(1))
        XCTAssertEqual(original, AudioOriginal(file: "audioEdits/originals/Ferry.m4b", lastEditedAt: moment(1)))
        XCTAssertEqual(
            try Data(contentsOf: package.appendingPathComponent(original.file)),
            try Data(contentsOf: package.appendingPathComponent("Ferry.m4b"))
        )

        let second = try AudioEditPackage.keepOriginal(ofAudioFile: "Ferry.m4b", inPackage: package, at: moment(2))
        XCTAssertEqual(second.file, "audioEdits/originals/Ferry 2.m4b")

        let track = try AudioEditPackage.keepOriginal(ofAudioFile: "audio/Disc 2/03.mp3", inPackage: package, at: moment(3))
        XCTAssertEqual(track.file, "audioEdits/originals/audio/Disc 2/03.mp3")
        XCTAssertThrowsError(try AudioEditPackage.keepOriginal(ofAudioFile: "../Ferry.m4b", inPackage: package, at: moment(4)))
    }

    /// A stop part way through the copy, which takes long where the file system can't clone, leaves no original (B182).
    /// What it leaves has a hidden name beside the track, stays on this device, and goes with the next launch's sweep.
    /// A track locked in the Finder has an original all the same, though a copy of it is locked too, and an old one's copy
    /// doesn't pass for what a stop left long ago.
    func testAnOriginalWhoseCopyWasStoppedIsNoOriginal() throws {
        let package = try makePackage(), track = "audio/Disc 2/03.mp3", file = package.appendingPathComponent(track)
        try FileManager.default.setAttributes([.modificationDate: moment(0)], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }
        struct Stopped: Error {}
        var half = package
        XCTAssertThrowsError(try AudioEditPackage.keepOriginal(ofAudioFile: track, inPackage: package, at: moment(1), copyingBy: { _, copy in
            half = copy
            throw Stopped()
        })) { XCTAssertTrue($0 is Stopped, "\($0)") }
        try Data("half".utf8).write(to: half)
        XCTAssertTrue(StoreBackup.isLeftOut(try XCTUnwrap(AudioEditPackage.path(of: half, in: package))))
        XCTAssertEqual(namesOfFiles(in: package.appendingPathComponent("audioEdits/originals/audio/Disc 2")), [])

        XCTAssertEqual(AudioEditBookRender.removeLeftovers(beside: [track], inPackage: package, writtenBefore: .distantFuture), 1)
        let original = try AudioEditPackage.keepOriginal(ofAudioFile: track, inPackage: package, at: moment(2))
        XCTAssertEqual(original.file, "audioEdits/originals/\(track)")
        let kept = package.appendingPathComponent(original.file)
        XCTAssertEqual(try Data(contentsOf: kept), try Data(contentsOf: file), "an undo of every edit reaches this")
        let written = try kept.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        XCTAssertGreaterThan(try XCTUnwrap(written), Date(timeIntervalSinceNow: -60))
        XCTAssertEqual(namesOfFiles(in: package.appendingPathComponent("audio/Disc 2")), ["03.mp3"])
    }

    /// A stop part way through copying a take that a Start Over sets aside
    /// leaves nothing that the next one takes for the whole (B208).
    func testATakeWhoseSettingAsideWasStoppedIsCopiedAgain() throws {
        let package = try makePackage()
        let name = "\(UUID().uuidString).caf", take = "\(AudioEditPackage.takesFolder)/\(name)"
        let file = package.appendingPathComponent(take)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("the whole take".utf8).write(to: file)
        let aside = package.appendingPathComponent("audioEdits/takes-set-aside")
        struct Stopped: Error {}
        var half = package
        XCTAssertThrowsError(try AudioEditPackage.keepTakes([take], inPackage: package, copyingBy: { _, copy in
            half = copy
            try Data("the wh".utf8).write(to: copy)
            throw Stopped()
        })) { XCTAssertTrue($0 is Stopped, "\($0)") }
        XCTAssertEqual(namesOfFiles(in: aside), [])
        // A stop of the app clears nothing up, and what it leaves stays on this device.
        try Data("the wh".utf8).write(to: half)
        XCTAssertTrue(StoreBackup.isLeftOut(try XCTUnwrap(AudioEditPackage.path(of: half, in: package))))

        try AudioEditPackage.keepTakes([take], inPackage: package)

        // This could also be another writer's unfinished copy. A retry
        // neither removes it nor counts it as a finished take.
        XCTAssertEqual(try Data(contentsOf: half), Data("the wh".utf8))
        XCTAssertEqual(try AudioEditPackage.allTakes(inPackage: package, in: AudioEditPackage.setAsideTakesFolder),
                       [AudioEditPackage.setAsideCopy(ofTake: take)])
        XCTAssertEqual(try Data(contentsOf: aside.appendingPathComponent(name)), Data("the whole take".utf8))
    }

    /// A name alone doesn't prove a recording is safe to remove. A broken
    /// backup, a link, or a directory must never pass for the same sound.
    func testStartOverRefusesASecondSoundWithTheSameName() throws {
        let package = try makePackage(), take = "\(AudioEditPackage.takesFolder)/A.caf"
        let live = package.appendingPathComponent(take)
        let copy = package.appendingPathComponent(AudioEditPackage.setAsideCopy(ofTake: take))
        let audio = Data("first".utf8), other = Data("later".utf8)
        for url in [live, copy] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try audio.write(to: live)
        try other.write(to: copy)
        XCTAssertThrowsError(try AudioEditPackage.keepTakes([take], inPackage: package))
        XCTAssertThrowsError(try AudioEditPackage.bringBackTakes([take], inPackage: package) { XCTFail("changed the edits") })
        XCTAssertEqual(try Data(contentsOf: live), audio)
        XCTAssertEqual(try Data(contentsOf: copy), other)

        // Two names for the same inode would both change on a write.
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.linkItem(at: live, to: copy)
        XCTAssertFalse(AudioEditPackage.hasBothCopies(of: take, in: package))
        XCTAssertThrowsError(try AudioEditPackage.keepTakes([take], inPackage: package))
        XCTAssertThrowsError(try AudioEditPackage.bringBackTakes([take], inPackage: package) { XCTFail("shared storage") })
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: live)
        XCTAssertThrowsError(try AudioEditPackage.keepTakes([take], inPackage: package))
        try FileManager.default.removeItem(at: copy)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: false)
        XCTAssertThrowsError(try AudioEditPackage.keepTakes([take], inPackage: package))
        XCTAssertEqual(try Data(contentsOf: live), audio)
    }

    /// A provider can remove a saved copy while Put Back is finishing.
    /// Rollback must secure the new take before returning to the old list.
    func testAFailedPutBackDoesNotRollBackTheOnlySurvivingSound() throws {
        let package = try makePackage(), take = "\(AudioEditPackage.takesFolder)/A.caf"
        let live = package.appendingPathComponent(take)
        let saved = package.appendingPathComponent(AudioEditPackage.setAsideCopy(ofTake: take))
        try FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        let audio = Data("first".utf8)
        try audio.write(to: saved)
        // Same length is no guarantee that the copied bytes arrived intact.
        XCTAssertThrowsError(try AudioEditPackage.bringBackTakes([take], inPackage: package, copyingBy: { _, staged in
            try Data("later".utf8).write(to: staged)
        }) { XCTFail("The wrong sound reached the editor") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: live.path))
        XCTAssertThrowsError(try AudioEditPackage.bringBackTakes([take], inPackage: package) {
            try FileManager.default.removeItem(at: saved)
            throw CocoaError(.fileWriteUnknown)
        })
        XCTAssertEqual(try Data(contentsOf: saved), audio)
        XCTAssertFalse(FileManager.default.fileExists(atPath: live.path))
    }

    /// Neither the direction of a copy nor a hand-edited history can
    /// make an unrelated file (or a whole directory) a take.
    func testOnlyPlainTakePathsCanBeCopiedOrRemoved() throws {
        let package = try makePackage(), folder = "\(AudioEditPackage.takesFolder)/Folder"
        let nested = package.appendingPathComponent(folder + "/inside.caf")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: nested)
        for path in ["Ferry.m4b", "\(folder)/inside.caf", folder, "\(AudioEditPackage.takesFolder)/../Ferry.m4b"] {
            XCTAssertThrowsError(try AudioEditPackage.keepTakes([path], inPackage: package), path)
            XCTAssertThrowsError(try AudioEditPackage.bringBackTakes([path], inPackage: package) { XCTFail(path) }, path)
            XCTAssertEqual(AudioEditPackage.removeTakes([path], inPackage: package), 0, path)
        }
        XCTAssertEqual(try Data(contentsOf: nested), Data("kept".utf8))
    }

    /// A take of 16-bit samples is kept as Apple Lossless, smaller and
    /// decoding to the very same samples.
    func testAnIntegerTakeIsKeptLosslesslyCompressed() throws {
        let package = try makePackage()
        let source = package.deletingLastPathComponent().appendingPathComponent("take.caf")
        try AudioTestFixtures.writeInt16Pattern(to: source, frames: 24_000)

        let path = try AudioEditPackage.keepTake(from: source, inPackage: package)

        XCTAssertTrue(path.hasPrefix("audioEdits/takes/"), path)
        XCTAssertTrue(path.hasSuffix(".caf"), path)
        let kept = package.appendingPathComponent(path)
        let format = AudioEditPackage.streamDescription(of: try AVAudioFile(forReading: kept).fileFormat)
        XCTAssertEqual(format.mFormatID, kAudioFormatAppleLossless)
        XCTAssertEqual(try AudioTestFixtures.int16Samples(of: kept), try AudioTestFixtures.int16Samples(of: source))
        let sizes = try [source, kept].map { try XCTUnwrap($0.resourceValues(forKeys: [.fileSizeKey]).fileSize) }
        XCTAssertLessThan(try XCTUnwrap(sizes.last), try XCTUnwrap(sizes.first))
    }

    /// A take of floating-point samples, which Apple Lossless cannot hold,
    /// is copied as it is.
    func testAFloatTakeIsKeptAsItIs() throws {
        let package = try makePackage()
        let source = package.deletingLastPathComponent().appendingPathComponent("take.wav")
        try AudioTestFixtures.writeIdentityRamp(to: source, frames: 8_000, source: .take)

        let path = try AudioEditPackage.keepTake(from: source, inPackage: package)

        XCTAssertTrue(path.hasSuffix(".wav"), path)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(path)), try Data(contentsOf: source))
    }

    /// A change of the history deletes the takes no edit can use any more:
    /// here, one whose edit was discarded after an undo.
    func testUnusedTakesAreRemoved() throws {
        let package = try makePackage()
        let source = package.deletingLastPathComponent().appendingPathComponent("take.caf")
        try AudioTestFixtures.writeInt16Pattern(to: source, frames: 800)
        let kept = try AudioEditPackage.keepTake(from: source, inPackage: package)
        let discarded = try AudioEditPackage.keepTake(from: source, inPackage: package)
        let range = AudioTimeRange(start: 0, end: 0.1)

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            var list = history.listOrNew(for: "Ferry.m4b")
            list.record(.replace(range, with: AudioEditTake(file: kept, range: range)), at: self.moment(1))
            list.record(.replace(range, with: AudioEditTake(file: discarded, range: range)), at: self.moment(2))
            list.undo(at: self.moment(3))
            list.record(.trimEnd(at: 5), at: self.moment(4))
            history.setList(list)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(kept).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent(discarded).path))
    }

    /// Without edits.json, which someone deleted or the cloud has not brought
    /// yet, nothing says which takes are used. The launch's sweep then leaves
    /// them all, and a new history that doesn't use them has copies of them
    /// set aside.
    func testTakesWithoutAHistoryAreNeverLost() throws {
        let package = try makePackage()
        let source = package.deletingLastPathComponent().appendingPathComponent("take.caf")
        try AudioTestFixtures.writeInt16Pattern(to: source, frames: 800)
        let take = package.appendingPathComponent(try AudioEditPackage.keepTake(from: source, inPackage: package))
        let sound = try Data(contentsOf: take)

        _ = AudioOriginalSweep.sweep(
            packages: [AudioOriginalSweep.Package(bookID: UUID(), url: package, bookFile: "Ferry.m4b")], global: .keep, now: moment(1)
        )
        XCTAssertEqual(try? Data(contentsOf: take), sound, "a launch deleted a recorded take")

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            var list = history.listOrNew(for: "Ferry.m4b")
            list.record(.trimEnd(at: 5), at: self.moment(2))
            history.setList(list)
        }
        let kept = package.appendingPathComponent("audioEdits/takes-set-aside").appendingPathComponent(take.lastPathComponent)
        XCTAssertEqual(try? Data(contentsOf: kept), sound)
    }

    /// A take that edits.json doesn't name was recorded on another device:
    /// the edits.json that names it has yet to arrive, or this device's own
    /// edits were kept over it. Neither a launch nor an edit here deletes it,
    /// which a sync would do on the other device too.
    func testATakeOfAnotherDeviceIsNeverDeleted() throws {
        let package = try makePackage()
        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            var list = history.listOrNew(for: "Ferry.m4b")
            list.record(.trimEnd(at: 5), at: self.moment(1))
            history.setList(list)
        }
        let source = package.deletingLastPathComponent().appendingPathComponent("take.caf")
        try AudioTestFixtures.writeInt16Pattern(to: source, frames: 800)
        let take = try AudioEditPackage.keepTake(from: source, inPackage: package)
        let sound = try Data(contentsOf: package.appendingPathComponent(take))
        try writeStorePointer(here: [take], in: package)

        _ = AudioOriginalSweep.sweep(
            packages: [AudioOriginalSweep.Package(bookID: UUID(), url: package, bookFile: "Ferry.m4b")], global: .keep, now: moment(2)
        )
        XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(take)), sound, "a launch deleted it")

        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            var list = history.listOrNew(for: "Ferry.m4b")
            list.record(.trimStart(to: 1), at: self.moment(3))
            history.setList(list)
        }
        XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(take)), sound, "an edit deleted it")
        XCTAssertNil(StoreFetch.pointer(in: package)?.deleted)
    }

    /// A punch-in whose edit can't be written, as on a full disk, leaves no
    /// take behind: no history will ever name it.
    func testAPunchInThatCannotBeRecordedLeavesNoTake() throws {
        let package = try makePackage(), history = AudioEditPackage.historyURL(in: package)
        try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { $0.policyOverride = .keep }
        let source = package.deletingLastPathComponent().appendingPathComponent("take.caf")
        try AudioTestFixtures.writeInt16Pattern(to: source, frames: 800)
        // A locked file can be read, but not replaced.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: history.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: history.path) }
        let range = AudioTimeRange(start: 0, end: 0.1)

        XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: "Ferry.m4b") { history in
            var list = history.listOrNew(for: "Ferry.m4b")
            let take = try AudioEditPackage.keepTake(from: source, inPackage: package)
            list.record(.replace(range, with: AudioEditTake(file: take, range: range)), at: self.moment(1))
            history.setList(list)
        })

        XCTAssertEqual(namesOfFiles(in: package.appendingPathComponent(AudioEditPackage.takesFolder)), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "the recording itself stays")
    }

    // MARK: - Wording

    /// Lengths keep tenths, and each edit has a name for the Edit menu.
    func testDurationsAndActionNames() {
        XCTAssertEqual(AudioEditWording.duration(2.5), "2.5 seconds")
        XCTAssertEqual(AudioEditWording.duration(1), "1 second")
        XCTAssertEqual(AudioEditWording.duration(0.04), "0.04 seconds")
        XCTAssertEqual(AudioEditWording.duration(64.2), "1 minute, 4.2 seconds")
        XCTAssertEqual(AudioEditWording.duration(3_600), "1 hour")
        XCTAssertEqual(AudioEditWording.duration(61, titleCase: true), "1 Minute, 1 Second")
        XCTAssertEqual(AudioEditWording.actionName(.cut(AudioTimeRange(start: 1, end: 3.5))), "Cut 2.5 Seconds")
        XCTAssertEqual(AudioEditWording.actionName(.insertSilence(at: 0, duration: 1)), "Insert 1 Second of Silence")
        XCTAssertEqual(AudioEditWording.actionName(.gain(decibels: -3, range: nil)), "Change Volume by -3 dB")
        XCTAssertEqual(AudioEditWording.actionName(.setChapter(at: 3, title: "One")), "Set Chapter Marker")
    }

    /// An edit's name follows the interface language, not the system's: in
    /// Spanish a title keeps its ordinary case (B32), whatever `Locale.current`
    /// says. A scope formats with the United States as the region, so the
    /// decimal point is "." (es_US).
    func testActionNamesFollowTheInterfaceLanguage() {
        InterfaceLanguage.$scopedLanguage.withValue("es") {
            XCTAssertEqual(AudioEditWording.actionName(.cut(AudioTimeRange(start: 1, end: 3.5))), "Cortar 2.5 segundos")
        }
    }

    // MARK: - Helpers

    /// A book's package in a folder of this test's own, removed when the test
    /// ends: "Ferry.m4b" and a track "audio/Disc 2/03.mp3" whose bytes stand
    /// in for audio, and, for a `recording`, a recording's file "Ferry.m4a",
    /// its take, and an origin record holding the take, saved at `start`
    /// under the book's own `takePolicy` (nil follows the global policy).
    private func makePackage(recording: Bool = false, takePolicy: AudioOriginalPolicy? = nil) throws -> URL {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appendingPathComponent("Ferry-Unknown-1-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(
            at: package.appendingPathComponent("audio/Disc 2", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("book audio".utf8).write(to: package.appendingPathComponent("Ferry.m4b"))
        try Data("track audio".utf8).write(to: package.appendingPathComponent("audio/Disc 2/03.mp3"))
        if recording {
            try Data("recording".utf8).write(to: package.appendingPathComponent("Ferry.m4a"))
            try Data("take".utf8).write(to: package.appendingPathComponent(BookOrigin.originalTakeFileName))
            try BookOrigin(
                kind: .recording,
                recordedAt: Self.start.addingTimeInterval(-120),
                duration: 95,
                inputDeviceName: "MacBook Air Microphone",
                originalTake: BookOrigin.OriginalTake(
                    fileName: BookOrigin.originalTakeFileName,
                    lastEditedAt: Self.start,
                    policyOverride: takePolicy
                )
            ).save(toPackage: package)
        }
        return package
    }
}
