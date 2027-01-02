import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Sectioned audio on both devices. Measure the generated tones through
/// the tests' offline reader, without opening a playback or input device.
@MainActor
final class AudioSectionSaveTests: XCTestCase {
    /// Frames per second of the test recordings.
    private static let rate = 8_000.0

    /// Cancellation must reach the save across the dispatch queue. Neither the
    /// sound nor the clock it plays against may move until both can be installed.
    func testInterruptedSectionSaveLeavesTheBookAndPendingCutIntact() async throws {
        let (model, book, package) = try sectionBook()
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: model)
        defer { session.close() }
        try await session.perform(.cut(AudioTimeRange(start: 0.25, end: 0.75)))
        let urls = [track, manifest, AudioEditPackage.historyURL(in: package)]
        let before = try urls.map { try Data(contentsOf: $0) }

        // Cancel this save only, before it can leave the main actor.
        let saving = Task { @MainActor in try await session.save() }
        saving.cancel()
        do {
            _ = try await saving.value
            XCTFail("The cancelled save replaced the book")
        } catch is CancellationError {}
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
        XCTAssertTrue(session.hasUnsavedEdits)
        XCTAssertTrue(session.canUndo)

        // The progress sheet's stop request can also arrive during
        // encoding on a different queue, after the task has begun.
        let stop = ImportCancellation()
        do {
            try await session.save(cancellation: stop, progress: { _ in stop.cancel() })
            XCTFail("A save cancelled during rendering replaced the book.")
        } catch is CancellationError {}
        XCTAssertTrue(stop.isCancelled)
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, before)

        // Failure after the complete private copy was flushed must be as
        // harmless as early cancellation. Retry must apply the cut once.
        do {
            _ = try await model.saveAudioEdits(
                ofBook: book.id, audioFile: session.audioFile, timeRoute: session.savedFileRoute,
                sectionClock: session.timeline.sectionClock, exchange: { _, _ in ENOSPC }
            )
            XCTFail("A failed exchange reported success.")
        } catch {
            XCTAssertEqual((error as NSError).code, Int(ENOSPC))
        }
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
        let saved = try await session.save()
        XCTAssertEqual(saved.duration, 2.5, accuracy: 0.001)
        let samples = try await measured(track)
        XCTAssertEqual(samples.count, 20_000)
    }

    /// Compare a shuffled sequence with a model of equal-sized trims.
    /// Only Save changes the recording. Only a committed revert drops
    /// markers, and even across a reload Redo brings back just the sound.
    func testRevertAndRefusalsFollowTheEditsAcrossSaves() async throws {
        enum Action: CaseIterable { case trim, mark, undo, redo, refuse, revert, save, reopen }
        let (library, book, package) = try sectionBook()
        let file = "audio/a.wav", track = package.appendingPathComponent(file)
        let initial = try await measured(track)
        let step = 0.03125, frames = 250
        var session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: library)
        defer { session.close() }
        try await session.setPolicyOverride(.keep)
        var cursor = 0, total = 0, saved = 0
        var random = SeededGenerator(state: 463)
        var markers: [AudioEditMarker] = []

        /// A marker in the trimmed part falls at zero. Undo adds back
        /// the trim's length before the marker's sound.
        func shiftMarkers(by seconds: Double) {
            markers = markers.map { marker in
                var moved = marker
                moved.time = max(0, moved.time + seconds)
                return moved
            }
        }

        /// A trim discards any redo branch.
        func trim() async throws {
            try await session.perform(.trimStart(to: step))
            shiftMarkers(by: -step)
            cursor += 1
            total = cursor
        }

        let first: [Action] = [.trim, .mark, .save, .reopen, .trim, .refuse, .revert, .save, .reopen, .redo]
        let shuffled = (0..<3).flatMap { _ in Action.allCases.shuffled(using: &random) }
        for action in first + shuffled {
            switch action {
            case .trim:
                try await trim()
            case .mark:
                markers.append(AudioEditMarker(id: UUID(), time: 0, name: "Start"))
                session.keepMarkers(markers)
            case .undo:
                try await session.undo()
                if cursor > 0 { shiftMarkers(by: step) }
                cursor = max(0, cursor - 1)
            case .redo:
                try await session.redo()
                if cursor < total { shiftMarkers(by: -step) }
                cursor = min(total, cursor + 1)
            case .refuse:
                if cursor == 0 { try await trim() }
                let lock = try await lockAsAnotherProgram(package, of: book)
                defer { close(lock) }
                do {
                    _ = try await session.revertToOriginal(deleting: markers)
                    XCTFail("Reverted while another writer held the package")
                } catch {
                    XCTAssertEqual((error as NSError).code, Int(EWOULDBLOCK))
                }
            case .revert:
                if cursor == 0 { try await trim() }
                let preview = try await session.revertToOriginal(deleting: markers)
                XCTAssertEqual(preview.frames, Int64(initial.count))
                cursor = 0
                markers = []
                if let route = session.savedFileRoute {
                    XCTAssertEqual(route.map(2 - Double(saved) * step), 2, accuracy: 0.0001)
                }
            case .save:
                if session.hasUnsavedEdits { try await session.save() }
                saved = cursor
            case .reopen:
                session.close()
                session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: library)
                XCTAssertEqual(session.list.markers, markers)
            }
            await session.markersKept()
            guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: package, bookFile: book.fileInPackage)
            else { return XCTFail("Unreadable history after \(action)") }
            let stored = try XCTUnwrap(history.list(for: file))
            XCTAssertEqual(stored.cursor, cursor, "\(action)")
            XCTAssertEqual(stored.markers, markers, "\(action)")
            XCTAssertEqual(stored.entries.count, total, "\(action)")
            XCTAssertEqual(session.canRedo, cursor < total, "\(action)")
            XCTAssertEqual(session.duration, 3 - Double(cursor) * step, accuracy: 0.0001)
            let sound = try await measured(track)
            XCTAssertTrue(sound.elementsEqual(initial.dropFirst(frames * saved)), "\(action)")
        }
    }

    /// Keep a separate small model of the chapter names at each step.
    /// Revisit both sides of a save and branch after an undo. A refused
    /// edit must never turn up later as a cached chapter (FU163).
    func testChapterUndoFollowsTheSavedAndReloadedHistory() async throws {
        enum Step: CaseIterable { case set, remove, undo, redo, refuse, save, reopen }
        let (library, book, package) = try sectionBook()
        let file = "audio/a.wav"
        var session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: library)
        defer { session.close() }
        try await session.setPolicyOverride(.keep)
        var random = SeededGenerator(state: 163)
        var states: [[Int: String]] = [[:]]
        var cursor = 0

        // The first pass leaves enough edits for the cache to have gaps.
        // Naming each marker by the step also distinguishes replacements.
        let acrossSave: [Step] = [.undo, .save, .reopen, .redo, .undo, .undo, .set, .redo, .save, .undo, .redo]
        let shuffled = (0..<3).flatMap { _ in Step.allCases.shuffled(using: &random) }
        let steps = Array(repeating: Step.set, count: 40) + acrossSave + shuffled
        for (number, step) in steps.enumerated() {
            switch step {
            case .set, .remove:
                var next = try XCTUnwrap(states[checked: cursor])
                if step == .remove, let tick = next.keys.min() {
                    try await session.perform(.removeChapter(at: Double(tick) / 16))
                    next[tick] = nil
                } else {
                    let tick = Int.random(in: 0..<40, using: &random)
                    let title = "Entry \(number)"
                    try await session.perform(.setChapter(at: Double(tick) / 16, title: title))
                    next[tick] = title
                }
                states = Array(states.prefix(cursor + 1)) + [next]
                cursor += 1
            case .undo:
                try await session.undo()
                cursor = max(0, cursor - 1)
            case .redo:
                try await session.redo()
                cursor = min(states.count - 1, cursor + 1)
            case .refuse:
                let lock = try await lockAsAnotherProgram(package, of: book)
                defer { close(lock) }
                do {
                    try await session.perform(.setChapter(at: 0, title: "Refused"))
                    XCTFail("An edit succeeded through a held lock")
                } catch {
                    XCTAssertEqual((error as NSError).code, Int(EWOULDBLOCK))
                }
            case .save:
                if session.hasUnsavedEdits { try await session.save() }
            case .reopen:
                session.close()
                session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: library)
            }
            let expected = try XCTUnwrap(states[checked: cursor])
            let ordered = expected.sortedStably { $0.key < $1.key }
            let message = "Step \(number), \(step)"
            XCTAssertEqual(session.chapters.map(\.title), ordered.map(\.value), message)
            XCTAssertEqual(session.chapters.map(\.start), ordered.map { Double($0.key) / 16 }, message)
            XCTAssertEqual(session.canUndo, cursor > 0, message)
            XCTAssertEqual(session.canRedo, cursor + 1 < states.count, message)
        }
    }

    /// Each save starts a sweep of the originals in the background. An Undo
    /// pressed while the sweep holds the package waits for it. Only a lock
    /// taken past the store, as another program takes it, is refused.
    func testUndoWaitsForTheSweepAfterASave() async throws {
        let (library, book, package) = try sectionBook()
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: library)
        defer { session.close() }
        try await session.setPolicyOverride(.keep)
        try await session.perform(.setChapter(at: 0.5, title: "Entry"))
        try await session.save()

        /// Starts `work` while such a sweep holds the package, and has the
        /// sweep let go a moment later.
        func duringASweep(_ work: () async throws -> Void) async throws {
            let holding = expectation(description: "The sweep holds the package"), letGo = DispatchSemaphore(value: 0)
            holding.assertForOverFulfill = false
            let swept = AudioBookPlace(book: book).sweepPackage
            DispatchQueue.global(qos: .utility).async {
                _ = AudioOriginalSweep.sweep(packages: [swept], global: .keep, now: Date(), isInUse: { _ in
                    holding.fulfill()
                    return letGo.wait(timeout: .now() + 30) == .success
                })
            }
            await fulfillment(of: [holding], timeout: 30)
            XCTAssertThrowsError(try AudioEditHistoryStore.lockPackage(package, bookFile: book.fileInPackage)) {
                XCTAssertEqual(($0 as NSError).code, Int(EWOULDBLOCK))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { letGo.signal() }
            try await work()
        }

        try await duringASweep { try await session.undo() }
        XCTAssertTrue(session.canRedo)
        try await duringASweep { close(try await lockAsAnotherProgram(package, of: book)) }
    }

    /// Undo and Redo bring a filter back as it was, with the sections it
    /// moved, and without running it again: the file it made is gone here,
    /// and stays gone (FU163).
    func testUndoAndRedoNeverRunAFilterAgain() async throws {
        let (library, book, _) = try sectionBook()
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: library)
        defer { session.close() }
        try await session.perform(.insertSilence(at: 1, duration: 1))
        let gapped = session.timeline
        try await session.perform(.filter(chain: "silenceremove=stop_periods=-1:stop_duration=0.1:stop_threshold=-50dB", range: nil))
        let filtered = session.timeline
        XCTAssertLessThan(filtered.length, gapped.length)
        XCTAssertNotEqual(filtered.sectionClock, gapped.sectionClock)
        try await session.perform(.setChapter(at: 0, title: "Start"))
        let named = session.timeline
        let scratch = try AudioEditScratch.folder(for: book.id, home: book.home)
        for file in try FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: file)
        }

        for expected in [filtered, gapped] {
            try await session.undo()
            XCTAssertEqual(session.timeline, expected)
        }
        for expected in [filtered, named] {
            try await session.redo()
            XCTAssertEqual(session.timeline, expected)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: scratch.path), [])
    }

    /// A filter is made over an edit that another editor made first, and is
    /// still that one after Undo and Redo.
    func testAFilterHearsAnEditMadeElsewhere() async throws {
        let (library, book, package) = try sectionBook()
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: library)
        defer { session.close() }
        try await session.perform(.setChapter(at: 0, title: "Start"))
        try AudioEditHistoryStore.update(package: package, bookFile: book.fileInPackage) { history in
            var list = try XCTUnwrap(history.list(for: "audio/a.wav"))
            list.record(.cut(AudioTimeRange(start: 0, end: 1)), at: Date())
            history.setList(list)
        }

        try await session.performAgain(.filter(chain: "volume=-6dB", range: nil))
        let made = session.timeline
        XCTAssertEqual(made.duration, 2, accuracy: 0.001)
        try await session.undo()
        try await session.redo()

        XCTAssertEqual(session.timeline, made)
    }

    /// Use the list the encoder actually receives, including a chapter
    /// added for sound before the first marker. Count only real losses.
    func testLimitedChapterTagsReportExactlyWhatWasLeftOut() async throws {
        let (_, book, package) = try sectionBook()
        let original = book.bookFileURL.appendingPathComponent("a.wav")
        let base = try await AudioEditBase.load(original, name: "a.wav")
        let sources = AudioEditComposition.Sources(base: base, package: package, scratch: package)
        for format in [AudioExportFormat.mp3, .flac] {
            let limit = try XCTUnwrap(format.mostChapters)
            for (count, offset) in [(limit, 0), (limit + 1, 0), (limit, 1), (limit + 2, 1)] {
                let chapters = (0..<count).map { index in
                    AudioEditTimeline.Chapter(frame: Int64((index + offset) * 16), title: "Entry \(index)")
                }
                let timeline = AudioEditTimeline(sampleRate: base.sampleRate, baseFrames: base.frames, chapters: chapters)
                let output = package.appendingPathComponent("Copy-\(count)-\(offset).\(format.fileExtension)")
                let outcome = try await AudioEditRenderer.render(
                    timeline, sources: sources, to: output, format: format.renderFormat,
                    metadata: AudioRenderMetadata(title: "Opening", author: nil)
                )
                let total = count + offset
                let written = try await AudioEditBase.load(output, name: output.lastPathComponent)
                XCTAssertEqual(written.chapters.count, limit, output.lastPathComponent)
                XCTAssertEqual(written.chapters.first?.title, offset == 0 ? "Entry 0" : "Opening")
                XCTAssertEqual(written.chapters.last?.title, "Entry \(limit - 1 - offset)")
                if total == limit {
                    XCTAssertNil(outcome.chapterLoss)
                } else {
                    XCTAssertEqual(outcome.chapterLoss?.kept, limit)
                    XCTAssertEqual(outcome.chapterLoss?.total, total)
                    let result = AudioEditorWording.reporting(outcome.chapterLoss, markers: count, result: "Done.")
                    let omitted = total - limit
                    let phrase = omitted == 1 ? "1 chapter marker was" : "\(omitted) chapter markers were"
                    XCTAssertEqual(result, "\(phrase) left out because the file reached its chapter limit. Done.")
                }
            }
        }
    }

    /// Simulate a provider taking the name at every boundary, including
    /// inside the final delivery. Nothing in the source book is a receipt
    /// for an export. Even after a refusal it must still be editable (B469).
    func testOnlyAFreeNameReceivesAnEditedRecording() async throws {
        enum Step: CaseIterable { case picked, noScratch, rendering, delivery, refused, done }
        let (library, book, package) = try sectionBook()
        let folder = package.deletingLastPathComponent()
        let file = "audio/a.wav", recording = package.appendingPathComponent(file)
        let history = AudioEditPackage.historyURL(in: package)
        let rival = Data("Another recording".utf8)
        var random = SeededGenerator(state: 469)
        try await withSession(of: book, audioFile: file, in: library) { session in
            try await session.perform(.trimStart(to: 0.25))
            try await session.perform(.setChapter(at: 0, title: "Test"))
            session.keepMarkers([.init(id: UUID(), time: 0, name: "Start")])
            await session.markersKept()
            let before = try [recording, history].map { try Data(contentsOf: $0) }
            for step in Step.allCases.shuffled(using: &random) {
                let target = folder.appendingPathComponent("\(step).wav")
                let scratch = folder.appendingPathComponent("private-\(step)")
                if step == .picked { try rival.write(to: target, options: .withoutOverwriting) }
                let delivery = BookExportDelivery(makeScratchFolder: { _ in
                    if step == .noScratch { throw CocoaError(.fileWriteOutOfSpace) }
                    if step == .rendering { try rival.write(to: target, options: .withoutOverwriting) }
                    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
                    return scratch
                }, deliver: { source, destination, stop in
                    if step == .refused { throw CocoaError(.fileWriteNoPermission) }
                    if step == .delivery { try rival.write(to: target, options: .withoutOverwriting) }
                    try BookExportDelivery.standard.deliver(source, destination, stop)
                })
                do {
                    try await session.export(to: target, as: .wav, delivery: delivery)
                    XCTAssertEqual(step, .done)
                } catch {
                    switch step {
                    case .noScratch: XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
                    case .refused: XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission)
                    case .picked, .rendering, .delivery: XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
                    case .done: throw error
                    }
                }
                switch step {
                case .picked, .rendering, .delivery:
                    XCTAssertEqual(try Data(contentsOf: target), rival)
                case .noScratch, .refused:
                    XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
                case .done:
                    try await checkRecording(target, frames: 22_000, opening: "Test")
                }
                XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
                XCTAssertEqual(try [recording, history].map { try Data(contentsOf: $0) }, before)
            }
        }
    }

    /// A stop on the other side of the exchange leaves a complete
    /// edited package. Only the library's earlier row needs to catch up.
    func testReopeningAfterTheExchangeFinishesOnceEvenWithoutAnOriginal() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        let note = package.deletingLastPathComponent().appendingPathComponent("stopped-save.json")
        let row = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        let mark = Bookmark(number: 2, chapterIndex: 0, characterOffset: 8, label: "Later")
        model.library.books[row].bookmarks = [mark]
        let before = try XCTUnwrap(model.bookByID(book.id))
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.setPolicyOverride(.delete)
            try await session.perform(.cut(.init(start: 0.25, end: 0.75)))
            // Capture the exact note that would survive a power loss.
            _ = try await model.saveAudioEdits(
                ofBook: book.id, audioFile: file, timeRoute: session.savedFileRoute,
                sectionClock: session.timeline.sectionClock, exchange: { staged, live in
                    do {
                        let pending = try Data(contentsOf: AudioEditPackage.historyURL(in: staged))
                        try pending.write(to: note)
                    } catch { return EIO }
                    return SavedFile.swapItems(staged, live)
                }
            )
        }
        let track = package.appendingPathComponent(file)
        let rendered = try Data(contentsOf: track)
        let after = try XCTUnwrap(model.bookByID(book.id))
        let pending = try Data(contentsOf: note)
        for rowAtStop in [before, after] {
            // Stop before writing the row, then just before clearing
            // the note. Only the former still needs its bookmark moved.
            let index = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
            model.library.books[index] = rowAtStop
            try pending.write(to: AudioEditPackage.historyURL(in: package))
            try await withSession(of: book, audioFile: file, in: model) { session in
                XCTAssertNil(session.list.unfinishedSave)
                XCTAssertNil(session.list.original)
                XCTAssertFalse(session.hasUnsavedEdits)
                XCTAssertEqual(session.sectionMarks.map(\.time), [0, 0.5, 1.5])
            }
            XCTAssertEqual(try Data(contentsOf: track), rendered)
            XCTAssertEqual(model.bookByID(book.id)?.md5Hash, after.md5Hash)
            XCTAssertEqual(model.bookByID(book.id)?.audioDuration, 2.5)
            XCTAssertEqual(model.bookByID(book.id)?.bookmarks.first?.characterOffset, 3)
            XCTAssertEqual(try AudioEditHistoryStore.routes(in: package).count, 1)
        }
    }

    /// A new manifest, a changed render or a replaced original may
    /// still have exactly the same duration as the editor's preview.
    func testSaveRejectsChangedMarksCurrentSoundAndOriginal() async throws {
        let (model, book, package) = try sectionBook()
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: model)
        defer { session.close() }
        /// Leave the new bytes alone when the editor notices a race.
        func refusesSave() async throws {
            let urls = [track, manifest, AudioEditPackage.historyURL(in: package)]
            let before = try urls.map { try Data(contentsOf: $0) }
            do {
                try await session.save()
                XCTFail("Saved an edit over a different book.")
            } catch { XCTAssertEqual(error as? AudioEditError, .fileChanged) }
            XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, before)
        }

        try await session.perform(.cut(.init(start: 1, end: 2)))
        let text = try Data(contentsOf: manifest)
        let replacement = AudioSegment(title: "Changed", file: "a.wav", startTime: 0, endTime: 3)
        try BookManifestFile.encoded(AudioManifest(segments: [replacement])).write(to: manifest)
        try await refusesSave()
        try text.write(to: manifest)
        try await session.save()

        try await session.undo()
        let sound = try Data(contentsOf: track)
        try ToneWriting.writeWAVE([.init(seconds: 2, frequency: 880, amplitude: 0.5)], to: track, sampleRate: Self.rate)
        try await refusesSave()
        try sound.write(to: track)
        let original = package.appendingPathComponent(try XCTUnwrap(session.list.original?.file))
        try ToneWriting.writeWAVE([.init(seconds: 3, frequency: 880, amplitude: 0.5)], to: original, sampleRate: Self.rate)
        let changed = try Data(contentsOf: original)
        try await refusesSave()
        XCTAssertEqual(try Data(contentsOf: original), changed)
    }

    /// Another device saves a cut of the same track first, and this one's row still describes the book of before. A save
    /// over that one takes the row's bookmark the whole way, whether or not it names its file (B503).
    func testASaveOverAnotherDevicesSaveMovesTheRowsPlaces() async throws {
        let (model, book, _) = try sectionBook()
        let file = "audio/a.wav", fifth = AudioTimeRange(start: 0, end: 0.2)
        model.library.books[0].bookmarks = [true, false].map { isMarked in
            var bookmark = Bookmark(number: isMarked ? 1 : 2, chapterIndex: 0, characterOffset: 8)
            if isMarked { bookmark.audioPlace = .init(file: .init(book: book.md5Hash), at: bookmark.place) }
            return bookmark
        }
        let row = model.library.books[0]
        try await withSession(of: book, audioFile: file, in: model) { here in
            try await withSession(of: book, audioFile: file, in: model) { elsewhere in
                try await elsewhere.perform(.cut(fifth))
                try await elsewhere.save()
            }
            XCTAssertEqual(model.library.books[0].bookmarks.map(\.characterOffset), [6, 6])
            model.library.books[0] = row
            try await here.performAgain(.cut(fifth))
            try await here.save()
        }
        XCTAssertEqual(model.library.books[0].bookmarks.map(\.characterOffset), [4, 4])
    }

    /// A reader can fall back to playing files when a manifest goes
    /// missing. An edit made that way could invalidate every old section.
    func testLostOrUnreadableManifestNeverTurnsASectionEditIntoATrackEdit() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let audio = package.appendingPathComponent(file)
        let bytes = try Data(contentsOf: audio)
        let index = try BookContentAnalysisService.analyzeAudio(book: book, url: book.bookFileURL).index
        try book.saveBookInfoThrowing(contentIndex: index)
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.trimStart(to: 0.5))
        }
        try FileManager.default.moveItem(at: manifest, to: package.appendingPathComponent("held.json"))
        for damaged in [false, true] {
            if damaged { try Data("{".utf8).write(to: manifest) }
            XCTAssertThrowsError(try AudioEditorTracks.of(book))
            do {
                try await withSession(of: book, audioFile: file, in: model) { _ in XCTFail("Opened without sections.") }
            } catch { XCTAssertEqual(error as? AudioEditError, .sectionTiming) }
            do {
                _ = try await model.saveAudioEdits(ofBook: book.id, audioFile: file)
                XCTFail("Saved without sections.")
            } catch { XCTAssertEqual(error as? AudioEditError, .sectionTiming) }
            XCTAssertEqual(try Data(contentsOf: audio), bytes)
        }
    }

    /// Even the chooser must reject a linked manifest before it takes
    /// section times from another book. A dangling link is no safer.
    func testLinkedManifestCannotSupplyEditorTimes() throws {
        let (_, book, package) = try sectionBook()
        try book.saveBookInfoThrowing(contentIndex: BookContentAnalysisService.analyzeAudio(book: book, url: book.bookFileURL).index)
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let other = package.appendingPathComponent("elsewhere.json")
        try FileManager.default.moveItem(at: manifest, to: other)
        try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: other)
        XCTAssertThrowsError(try AudioEditorTracks.of(book)) {
            XCTAssertEqual($0 as? AudioEditError, .fileOutsidePackage)
        }
        try FileManager.default.moveItem(at: other, to: package.appendingPathComponent("away.json"))
        XCTAssertThrowsError(try AudioEditorTracks.of(book)) {
            XCTAssertEqual($0 as? AudioEditError, .fileOutsidePackage)
        }
    }

    /// A second copy of the history can arrive without changing the
    /// recording or its length. Do not save a different gain by mistake.
    func testSaveChecksWhichEditsTheListenerPreviewed() async throws {
        let (model, book, package) = try sectionBook()
        let track = "audio/a.wav"
        let url = package.appendingPathComponent(track)
        let bytes = try Data(contentsOf: url)
        try await withSession(of: book, audioFile: track, in: model) { session in
            try await session.perform(.gain(decibels: -6, range: nil))
            try AudioEditHistoryStore.update(package: package, bookFile: book.fileInPackage) { history in
                var list = history.listOrNew(for: track)
                list.undo(at: Date())
                list.record(.gain(decibels: -3, range: nil), at: Date())
                history.setList(list)
            }
            let competing = try Data(contentsOf: AudioEditPackage.historyURL(in: package))
            do {
                try await session.save()
                XCTFail("Applied another device’s edit.")
            } catch { XCTAssertEqual(error as? AudioEditError, .editedElsewhere) }
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(try Data(contentsOf: AudioEditPackage.historyURL(in: package)), competing)
        }
    }

    /// A recording can arrive even after the last look at the package.
    /// Simulate that writer in the exchange itself, without a timing race.
    func testNewTakeAtTheExchangeRestoresTheCompetingPackage() async throws {
        let (model, book, package) = try sectionBook()
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: model)
        defer { session.close() }
        try await session.perform(.cut(.init(start: 1, end: 2)))
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let urls = [track, manifest, AudioEditPackage.historyURL(in: package)]
        let before = try urls.map { try Data(contentsOf: $0) }
        let take = try Data(contentsOf: track)
        do {
            _ = try await model.saveAudioEdits(
                ofBook: book.id, audioFile: session.audioFile, timeRoute: session.savedFileRoute,
                sectionClock: session.timeline.sectionClock, exchange: { staged, live in
                    do {
                        try take.write(to: live.appendingPathComponent(".new-take.wav"), options: .withoutOverwriting)
                    } catch { return EIO }
                    return SavedFile.swapItems(staged, live)
                }
            )
            XCTFail("A competing recording was replaced.")
        } catch { XCTAssertEqual(error as? AudioEditError, .fileChanged) }
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(".new-take.wav")), take)
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, before)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
        XCTAssertTrue(session.hasUnsavedEdits)
    }

    /// Simulate a stop immediately after the actual swap, before either
    /// side is checked or the library row is written. Reopening should
    /// finish the saved cut once and still allow a byte-exact undo.
    func testStopJustAfterTheSwapKeepsTheOriginalForUndo() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        let live = package.appendingPathComponent(file)
        let original = try Data(contentsOf: live)
        let held = trackDisplacedPackage()
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.setPolicyOverride(.keep)
            try await session.perform(.cut(.init(start: 1, end: 2)))
            do {
                _ = try await model.saveAudioEdits(
                    ofBook: book.id, audioFile: file, timeRoute: session.savedFileRoute,
                    sectionClock: session.timeline.sectionClock, exchange: { staged, destination in
                        if let error = SavedFile.swapItems(staged, destination) { return error }
                        held.withLock { $0 = staged }
                        return EIO
                    }
                )
                XCTFail("The stopped save updated the library.")
            } catch { XCTAssertEqual((error as NSError).code, Int(EIO)) }
        }
        let kept = try XCTUnwrap(held.withLock { $0 })
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(file)), original)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
        let edited = try Data(contentsOf: live)
        XCTAssertNotEqual(edited, original)
        try await withSession(of: book, audioFile: file, in: model) { session in
            XCTAssertNil(session.list.unfinishedSave)
            XCTAssertEqual(model.bookByID(book.id)?.audioDuration, 2)
            XCTAssertEqual(try Data(contentsOf: live), edited)
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 1])
            try await session.undo()
            let restored = try await session.save()
            XCTAssertEqual(restored.book.md5Hash, book.md5Hash)
            XCTAssertEqual(try Data(contentsOf: live), original)
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 2])
        }
    }

    /// A writer can replace the newly installed recording too. With
    /// Delete Originals the displaced copy may hold the only original.
    func testChangedRecordingJustAfterTheExchangeKeepsBothPackages() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: model)
        defer { session.close() }
        try await session.setPolicyOverride(.delete)
        try await session.perform(.cut(.init(start: 1, end: 2)))
        let original = try Data(contentsOf: package.appendingPathComponent(file))
        let history = try Data(contentsOf: AudioEditPackage.historyURL(in: package))
        let held = trackDisplacedPackage()
        let newFile = package.deletingLastPathComponent().appendingPathComponent("take.wav")
        try ToneWriting.writeWAVE([.init(seconds: 2, frequency: 880, amplitude: 0.5)], to: newFile, sampleRate: Self.rate)
        let take = try Data(contentsOf: newFile)
        do {
            _ = try await model.saveAudioEdits(
                ofBook: book.id, audioFile: file, timeRoute: session.savedFileRoute,
                sectionClock: session.timeline.sectionClock, exchange: { staged, live in
                    if let error = SavedFile.swapItems(staged, live) { return error }
                    held.withLock { $0 = staged }
                    do {
                        try take.write(to: live.appendingPathComponent(file), options: .atomic)
                    } catch { return EIO }
                    return nil
                }
            )
            XCTFail("Reported a different recording as the saved edit.")
        } catch { XCTAssertEqual(error as? AudioEditError, .fileChanged) }
        let kept = try XCTUnwrap(held.withLock { $0 })
        XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(file)), original)
        XCTAssertEqual(try Data(contentsOf: AudioEditPackage.historyURL(in: kept)), history)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(file)), take)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
    }

    /// Remove a whole heading's sound, reopen the package and restore it.
    /// The two remaining tones must keep their exact order and samples.
    func testSectionSaveAndReopenedUndoKeepTheRecordingAndItsHeadingsTogether() async throws {
        let (model, book, package) = try sectionBook()
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        let bytes = try Data(contentsOf: track)
        let samples = try await measured(track)
        let note = Bookmark(number: 8, chapterIndex: 1, characterOffset: 4, label: "Recheck")
        let row = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        model.library.books[row].bookmarks = [note]
        model.library.books[row].readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 3, globalCharacterOffset: 23)
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 2])
            try await session.perform(.cut(.init(start: 1, end: 2)))
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 1])
            let outcome = try await session.save()
            XCTAssertEqual(outcome.book.audioDuration, 2)
            XCTAssertEqual(outcome.book.bookmarks.first?.id, note.id)
            XCTAssertEqual(outcome.book.bookmarks.first?.label, note.label)
            XCTAssertEqual(outcome.book.bookmarks.first?.chapterIndex, 1)
            XCTAssertEqual(outcome.book.bookmarks.first?.characterOffset, 0)
            XCTAssertEqual(outcome.book.readingPosition?.globalCharacterOffset, 14)
            let edited = try await measured(track)
            XCTAssertEqual(edited.count, 16_000)
            XCTAssertEqual(ToneMeasurement.toneFrequency(edited.prefix(8_000), sampleRate: Self.rate), 220, accuracy: 2)
            XCTAssertEqual(ToneMeasurement.toneFrequency(edited.suffix(8_000), sampleRate: Self.rate), 440, accuracy: 2)
            XCTAssertTrue(edited.elementsEqual(samples.prefix(8_000) + samples.suffix(8_000)))
            let original = try XCTUnwrap(session.list.original)
            let kept = try await measured(package.appendingPathComponent(original.file))
            XCTAssertTrue(kept.elementsEqual(samples))
        }
        let saved = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertNotEqual(saved.md5Hash, book.md5Hash)
        let index = try XCTUnwrap(saved.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.chapters.map(\.title), ["Stop 1", "Stop 2", "Stop 3"])
        XCTAssertEqual(index.chapters.compactMap { $0.audio?.duration }, [1, 0, 1])
        XCTAssertEqual(try AudioEditHistoryStore.routes(in: package).count, 1)
        try await withSession(of: saved, audioFile: "audio/a.wav", in: model) { session in
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 1])
            try await session.undo()
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 2])
            let restored = try await session.save()
            XCTAssertEqual(restored.book.audioDuration, 3)
            XCTAssertEqual(restored.book.bookmarks.first?.place, note.place)
            XCTAssertEqual(restored.book.md5Hash, book.md5Hash)
            let back = try await measured(track)
            XCTAssertTrue(back.elementsEqual(samples))
            XCTAssertEqual(try Data(contentsOf: track), bytes)
        }
        let manifest = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest)
        XCTAssertEqual(manifest.segments?.map(\.startTime), [0, 1, 2])
        XCTAssertEqual(manifest.segments?.map(\.endTime), [1, 2, 3])
    }

    /// Edits set aside keep the section times of their own last save. After
    /// a later save they can still be heard, and go on from today's times.
    func testEarlierEditsOfASectionBookCanBeHeardAndPutBack() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        /// The edits as the book keeps them now.
        func edits() throws -> AudioEditList {
            guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: package, bookFile: book.fileInPackage)
            else { throw AudioEditError.sectionTiming }
            return try XCTUnwrap(history.list(for: file))
        }
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.cut(.init(start: 0.25, end: 0.75)))
            try await session.save()
        }
        let earlier = try edits()
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.trimStart(to: 0.5))
            try await session.save()
        }
        let now = try XCTUnwrap(model.bookByID(book.id))
        let scratch = AudioEditCaches.newClipFolder(home: .shared)
        defer { AudioEditCaches.endClipFolder(scratch) }
        let makeProcessor = model.audioEditProcessorFactory()
        let heard = try await AudioEditSession.preview(ofSetAside: earlier, in: now, scratch: scratch, makeProcessor: makeProcessor)
        XCTAssertEqual(Double(heard.frames) / heard.sampleRate, 2.5, accuracy: 0.001)
        let outcome = try await AudioEditSession.putBack(earlier, in: now, makeProcessor: makeProcessor, requiring: {})
        XCTAssertEqual(outcome, .done(setAside: true))
        try await withSession(of: now, audioFile: file, in: model) { session in
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 0.5, 1.5])
            XCTAssertTrue(session.hasUnsavedEdits)
            try await session.save()
        }
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.startTime), [0, 0.5, 1.5])
        XCTAssertEqual(sections.map(\.endTime), [0.5, 1.5, 2.5])
    }

    /// After a hand edit of the manifest the kept times no longer fit. The
    /// editor says so as for any other audio, so that it can offer to start
    /// over, and then shows the sections as they are now.
    func testAChangedManifestLeavesAWayToStartOver() async throws {
        let (model, book, package) = try sectionBook()
        let file = "audio/a.wav"
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.cut(.init(start: 0.25, end: 0.75)))
            try await session.save()
        }
        let sound = try Data(contentsOf: package.appendingPathComponent(file))
        let found = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL))
        var sections = try XCTUnwrap(found.manifest.segments)
        sections[1] = AudioSegment(title: "Stop 2", file: "a.wav", startTime: 0.6, endTime: 1.5)
        try BookManifestFile.encoded(AudioManifest(segments: sections)).write(to: found.location.url)
        do {
            try await AudioEditSession.open(bookID: book.id, audioFile: file, in: model).close()
            XCTFail("The old times would be saved over the new ones.")
        } catch AudioEditError.editDoesNotFit {}
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: file, in: model, startingOver: true)
        defer { session.close() }
        XCTAssertEqual(session.sectionMarks.map(\.time), [0, 0.6, 1.5])
        XCTAssertFalse(session.canUndo)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(file)), sound)
    }

    /// Times summed over several edits can miss the length of the file by
    /// a last bit. A section cut away at the end still saves there, with
    /// its page, and can be edited again without the original.
    func testJoinAHairPastTheEndOfTheFileStillSaves() async throws {
        let (model, book, _) = try sectionBook()
        var sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        sections[2].pages = [.init(label: "7", clipIndex: 0, startTime: 2.5)]
        try BookManifestFile.encoded(AudioManifest(segments: sections))
            .write(to: book.bookFileURL.appendingPathComponent(AudioManifest.fileName))
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            try await session.perform(.trimEnd(at: 1.6))
            for _ in 1...2 { try await session.perform(.cut(.init(start: 0.1, end: 0.2))) }
            XCTAssertGreaterThan(try XCTUnwrap(session.sectionMarks.last?.time), session.duration)
            try await session.save()
        }
        let index = try XCTUnwrap(model.bookByID(book.id)?.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.chapters.last?.audio?.pages?.map(\.label), ["7"])
        let last = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments?.last?.clips.last)
        XCTAssertEqual(last.empty, true)
        XCTAssertEqual(try AudioSectionClock(duration: 1.4).clip(last).startTime, 1.4)
    }

    /// A finished book keeps that state when the last chapter loses
    /// all its recording, then again when the listener puts it back.
    func testFinishedPositionStaysAtTheEndOfACutFinalSection() async throws {
        let (model, book, _) = try sectionBook()
        let row = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        model.library.books[row].readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 10, globalCharacterOffset: 30)
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            try await session.perform(.trimEnd(at: 2))
            let shorter = try await session.save()
            XCTAssertEqual(shorter.book.readingPosition?.globalCharacterOffset, 21)
            XCTAssertTrue(shorter.book.restsAtEnd)
            try await session.undo()
            let restored = try await session.save()
            XCTAssertEqual(restored.book.readingPosition?.globalCharacterOffset, 30)
            XCTAssertTrue(restored.book.restsAtEnd)
        }
    }

    /// A real take pasted at a join belongs to the next section. Gain
    /// changes its amplitude without changing any of its sample positions.
    func testPastingAtAJoinAndChangingGainKeepSectionTiming() async throws {
        let (model, book, package) = try sectionBook()
        let take = package.deletingLastPathComponent().appendingPathComponent("take.wav")
        try ToneWriting.writeWAVE([.init(seconds: 1, frequency: 550, amplitude: 0.5)], to: take, sampleRate: Self.rate)
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            try await session.insert(takeAt: take, at: 1)
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 3])
            try await session.perform(.gain(decibels: -6, range: .init(start: 1, end: 2)))
            XCTAssertEqual(session.sectionMarks.map(\.time), [0, 1, 3])
            let saved = try await session.save()
            XCTAssertEqual(saved.book.audioDuration, 4)
        }
        let frames = try await measured(book.bookFileURL.appendingPathComponent("a.wav"))
        XCTAssertEqual(frames.count, 32_000)
        let middle = frames.dropFirst(8_000).prefix(8_000)
        XCTAssertEqual(ToneMeasurement.toneFrequency(middle, sampleRate: Self.rate), 550, accuracy: 2)
        XCTAssertEqual(ToneMeasurement.peak(middle), 0.25, accuracy: 0.01)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.map(\.startTime), [0, 1, 3])
        XCTAssertEqual(sections.map(\.endTime), [1, 3, 4])
    }

    /// A chain without a reproducible clock is refused before changing
    /// the edit list. An unchanged duration alone would admit reversal.
    func testUntraceableFiltersLeaveTheSectionEditListAlone() async throws {
        let (model, book, _) = try sectionBook()
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            let original = session.list
            let marks = session.sectionMarks
            for chain in ["areverse", "atempo=2", "aecho=0.8:0.9:1000:0.3", "silenceremove,silenceremove"] {
                do {
                    try await session.perform(.filter(chain: chain, range: nil))
                    XCTFail("Accepted \(chain) without usable section times.")
                } catch { XCTAssertEqual(error as? AudioEditError, .sectionTiming, chain) }
                XCTAssertEqual(session.list, original)
                XCTAssertEqual(session.sectionMarks, marks)
            }
        }
    }

    /// The detector's windows decide exactly how much of the middle
    /// pause remains. The third tone must still start at its own heading.
    func testRemovingSilenceUsesTheSameFramesInPreviewAndSave() async throws {
        let (model, book, _) = try sectionBook()
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        try ToneWriting.writeWAVE([
            .init(seconds: 1, frequency: 220, amplitude: 0.5), .silence(1),
            .init(seconds: 1, frequency: 440, amplitude: 0.5)
        ], to: track, sampleRate: Self.rate)
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/a.wav", in: model)
        defer { session.close() }
        let chain = "silenceremove=stop_periods=-1:stop_duration=0.5:stop_threshold=-40dB:stop_silence=0.1"
        try await session.perform(.filter(chain: chain, range: nil))
        let preview = try XCTUnwrap(session.sectionMarks.last?.time)
        // The first quiet window follows sound. Count the next half
        // second, then retain a further tenth before the next tone.
        XCTAssertEqual(preview, 1 + 0.02 + 0.5 + 0.1, accuracy: 1 / Self.rate)
        XCTAssertEqual(preview, session.duration - 1, accuracy: 1 / Self.rate)
        try await session.save()
        let samples = try await measured(track)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(try XCTUnwrap(sections.last?.startTime), preview, accuracy: 1 / Self.rate)
        XCTAssertEqual(preview, Double(samples.count) / Self.rate - 1, accuracy: 1 / Self.rate)
        XCTAssertEqual(ToneMeasurement.toneFrequency(samples.suffix(8_000), sampleRate: Self.rate), 440, accuracy: 2)
    }

    /// Five-frame windows at 48 kHz. Sound passes the six-frame start
    /// threshold at frame 65,536, in a quiet window split across reads.
    /// Its loud predecessor must still count in the second scan (FU167).
    func testShortestSilenceWindowKeepsItsGridAndFinalPartialLevel() async throws {
        let (_, book, package) = try sectionBook(singleRecording: true)
        let input = book.bookFileURL, rate = 48_000.0
        let gap = ToneWriting.Tone.silence(15 / rate)
        try ToneWriting.writeWAVE([
            .silence(65_530 / rate), .init(seconds: 5 / rate, frequency: 0, amplitude: 0.5), gap,
            .init(seconds: 4_800 / rate, frequency: 0, amplitude: 0.5), gap,
            .init(seconds: 3 / rate, frequency: 12_000, amplitude: 0.5)
        ], to: input, sampleRate: rate, channels: 2)
        // The last three samples are 0, 0.5, 0. Their RMS is 0.289.
        // Padding the window with zeros would reduce it to 0.224.
        let chain = "silenceremove=window=0.0001:start_periods=1:start_duration=0.000125:start_threshold=0.25:"
        let cases: [(String, [Range<Int64>])] = [
            ("stop_periods=-1:stop_threshold=0.25", [0..<65_536, 65_540..<65_550, 70_355..<70_365]),
            ("stop_periods=-1:stop_threshold=0.3", [0..<65_536, 65_540..<65_550, 70_355..<70_368]),
            ("start_silence=0.00025:stop_periods=-1:stop_threshold=0.3:detection=peak",
             [0..<65_524, 65_540..<65_550, 70_355..<70_365]),
            ("stop_periods=1:stop_threshold=0.25:stop_silence=0.1", [0..<65_536, 65_540..<65_541, 70_341..<70_368])
        ]
        for (number, example) in cases.enumerated() {
            let (options, expected) = example
            let output = package.appendingPathComponent("short-\(number).caf")
            let filters = try AudioFilterChain.parse(chain + options).builtInFilters()
            let removed = try await OffMainWork.runThrowing {
                var ranges: [Range<Int64>] = []
                try AudioFilterRunner.run(filters, input: input, output: output, scratch: package) { ranges = $0 }
                return ranges
            }
            XCTAssertEqual(removed, expected, options)
            let rendered = try await AudioEditBase.load(output, name: output.lastPathComponent, readingChapters: false)
            XCTAssertEqual(rendered.frames, 70_368 - Int64(expected.reduce(0) { $0 + $1.count }), options)
        }
    }

    /// Trim Silence at Both Ends uses reversal, so give the editor a
    /// single recording without a section clock. Undo must read the
    /// recording, redo the finished trim, never a discarded pass (FU166).
    func testTrimmingBothEndsLeavesOnlyTheReusableAudioForRedo() async throws {
        let (library, book, _) = try sectionBook(singleRecording: true)
        let track = book.bookFileURL
        try ToneWriting.writeWAVE([
            .silence(0.5), .init(seconds: 1, frequency: 440, amplitude: 0.5), .silence(0.5)
        ], to: track, sampleRate: Self.rate)
        let original = try Data(contentsOf: track)
        library.audioFilterEngine = { .builtIn }
        let session = try await AudioEditSession.open(bookID: book.id, in: library)
        defer { session.close() }
        let chain = PremadeFilterPreset.trimSilenceAtBothEnds.chain
        try await session.perform(.filter(chain: chain, range: nil))
        let scratch = try AudioEditScratch.folder(for: book.id, home: book.home)
        let rendered = try FileManager.default.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "caf" }
        XCTAssertEqual(rendered.count, 1)
        let processed = try XCTUnwrap(rendered.first)
        XCTAssertTrue(processed.lastPathComponent.hasPrefix("processed-"))
        let trimmed = try Data(contentsOf: processed)
        try await session.undo()
        XCTAssertEqual(session.timeline.length, 16_000)
        try await session.redo()
        XCTAssertEqual(session.timeline.length, 8_000)
        XCTAssertEqual(try Data(contentsOf: track), original)
        XCTAssertEqual(try Data(contentsOf: processed), trimmed)
        try await session.perform(.setChapter(at: 0, title: "Start"))
        try await session.save()
        try await checkRecording(track, frames: 8_000, opening: "Start")
        let samples = try await measured(track)
        XCTAssertEqual(ToneMeasurement.toneFrequency(samples, sampleRate: Self.rate), 440, accuracy: 2)
    }

    /// A wrapped manifest plays a second file and repeats a portion of
    /// the first. Only the selected file changes. Save must preserve
    /// speech-derived titles, a page, a passage and a producer's own key.
    func testMixedSharedClipsAndTheirTranscriptSurviveSave() async throws {
        let (model, book, package) = try sectionBook()
        let folder = book.bookFileURL
        let disc = folder.appendingPathComponent("Disc")
        let first = disc.appendingPathComponent("a.wav"), other = disc.appendingPathComponent("b.wav")
        try FileManager.default.createDirectory(at: disc, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("a.wav"), to: first)
        let manifest = disc.appendingPathComponent(AudioManifest.fileName)
        try FileManager.default.moveItem(at: folder.appendingPathComponent(AudioManifest.fileName), to: manifest)
        try ToneWriting.writeWAVE([.init(seconds: 1, frequency: 660, amplitude: 0.5)], to: other, sampleRate: Self.rate)
        let otherBytes = try Data(contentsOf: other)
        let original = #"""
        {"segments":[
          {"title":"First","file":"a.wav","startTime":0,"endTime":1.25,"vendor":37},
          {"title":"Second","file":"a.wav","startTime":0.5,"endTime":1.75},
          {"title":"Supper","bookTitle":"3","heardTitle":"Supper",
           "nameClip":{"file":"a.wav","startTime":1.5,"endTime":1.8},
           "pages":[{"label":"7","clipIndex":0,"startTime":1.9}],
           "clips":[{"file":"a.wav","startTime":1.5,"endTime":0},
                    {"file":"b.wav","startTime":0,"endTime":1},
                    {"file":"a.wav","startTime":2,"endTime":3.2}]}
        ]}
        """#
        try Data(original.utf8).write(to: manifest)
        let tracks = try AudioEditorTracks.of(book)
        XCTAssertEqual(tracks, .tracks([.init(path: "audio/Disc/a.wav", title: "a"), .init(path: "audio/Disc/b.wav", title: "b")]))
        var transcript = TranscriptFixtures.transcript([
            ("Disc/a.wav", 3000, [TranscriptFixtures.sentence("First", from: 0, to: 1000),
                                   TranscriptFixtures.sentence("Supper", from: 1500, to: 1800)]),
            ("Disc/b.wav", 1000, [TranscriptFixtures.sentence("Dessert", from: 0, to: 700)])
        ])
        transcript.source = .daisyNarration
        transcript.passages = [TranscriptFixtures.passage("A footnote", chapter: 2, clip: 0, at: 1900)]
        for i in transcript.files.indices {
            let url = folder.appendingPathComponent(transcript.files[i].path)
            transcript.files[i].fingerprint = try XCTUnwrap(FileFingerprint(of: url, hasher: .md5, forTranscript: true))
        }
        try TranscriptStore.write(transcript, into: package)
        let oldWords = TranscriptText.identity(of: "A footnote", kind: .text, at: 400,
                                               recording: TranscriptText.recordingDigest(of: transcript.audioFiles))
        var note = Bookmark(number: 4, chapterIndex: 2, characterOffset: 4, label: "Read this")
        note.passage = .init(chapter: 2, cursor: 4, entry: 1, offset: 3, words: oldWords)
        let row = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        model.library.books[row].bookmarks = [note]
        try await withSession(of: book, audioFile: "audio/Disc/a.wav", in: model) { session in
            try await session.perform(.cut(.init(start: 0.25, end: 0.75)))
            try await session.save()
        }
        let frames = try await measured(first)
        XCTAssertEqual(frames.count, 20_000)
        XCTAssertEqual(try Data(contentsOf: other), otherBytes)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: folder)?.manifest.segments)
        XCTAssertEqual(sections.map(\.startTime), [0, 0.25, 1])
        let mixed = try XCTUnwrap(sections.last)
        XCTAssertEqual(mixed.clips.map(\.endTime), [2.5, 1, 2.5])
        XCTAssertEqual(mixed.nameClip?.startTime, 1)
        XCTAssertEqual(mixed.bookTitle, "3")
        XCTAssertEqual(mixed.heardTitle, "Supper")
        XCTAssertEqual(mixed.pages.first?.startTime, 1.4)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
        XCTAssertEqual((raw?["segments"] as? [[String: Any]])?.first?["vendor"] as? Int, 37)
        guard case .found(let updated) = TranscriptStore.read(from: package) else { return XCTFail("Missing text") }
        XCTAssertEqual(updated.files.first?.sentences.last?.startMilliseconds, 1000)
        XCTAssertEqual(updated.passages?.first?.atMilliseconds, 1400)
        XCTAssertEqual(updated.files.last, transcript.files.last)
        let kept = try XCTUnwrap(model.bookByID(book.id)?.bookmarks.first?.passage)
        XCTAssertEqual(kept.offset, 3)
        XCTAssertEqual(kept.entry, 1)
        XCTAssertNotEqual(kept.words, oldWords)
        XCTAssertEqual(kept.words, TranscriptText.identity(of: "A footnote", kind: .text, at: 400,
                                                          recording: TranscriptText.recordingDigest(of: updated.audioFiles)))
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.transcript?.audioFiles, updated.audioFiles)
        // Three headings, three spoken words and the two-word footnote.
        XCTAssertEqual(index.transcript?.totalWordCount, 8)

        // The second file in this very section has an independent
        // original. Restoring the first must leave the second edit in
        // place, including its words. Restore both in save order.
        let path = "audio/Disc/b.wav"
        try await withSession(of: book, audioFile: path, in: model) { session in
            try await session.perform(.insertSilence(at: 0, duration: 0.25))
            try await session.save()
        }
        let extended = try Data(contentsOf: other)
        XCTAssertNotEqual(extended, otherBytes)
        try await withSession(of: book, audioFile: "audio/Disc/a.wav", in: model) { session in
            try await session.undo()
            try await session.save()
        }
        XCTAssertEqual(try Data(contentsOf: other), extended)
        let partial = try XCTUnwrap(AudioManifest.read(inAudioFolder: folder)?.manifest.segments?.last)
        XCTAssertEqual(partial.clips.map(\.endTime), [0, 1.25, 3.2])
        XCTAssertEqual(partial.pages.first?.startTime, 1.9)
        guard case .found(let both) = TranscriptStore.read(from: package) else { return XCTFail("Missing text") }
        XCTAssertEqual(both.files.first?.sentences, transcript.files.first?.sentences)
        XCTAssertEqual(both.files.last?.sentences.first?.startMilliseconds, 250)
        XCTAssertEqual(both.passages, transcript.passages)
        try await withSession(of: book, audioFile: path, in: model) { session in
            try await session.undo()
            try await session.save()
        }
        XCTAssertEqual(try Data(contentsOf: other), otherBytes)
        XCTAssertEqual(model.bookByID(book.id)?.bookmarks.first?.passage, note.passage)
        XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
        let restored = try XCTUnwrap(AudioManifest.read(inAudioFolder: folder)?.manifest)
        XCTAssertEqual(restored.segments, try AudioManifest.decoded(from: Data(original.utf8)).segments)
    }

    /// The manifest omits one second in the middle. A move there would
    /// remove the first sentence from the reading text, although the
    /// transcript file would still contain it. A move into a clip is safe.
    func testMoveIntoAnUnplayedGapCannotHideTranscriptWords() async throws {
        let (model, book, package) = try sectionBook()
        let track = book.bookFileURL.appendingPathComponent("a.wav")
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
        let clips = [
            AudioSegment(title: "One", file: "a.wav", startTime: 0, endTime: 1),
            AudioSegment(title: "Two", file: "a.wav", startTime: 2, endTime: 3)
        ]
        let original = try BookManifestFile.encoded(AudioManifest(segments: clips))
        try original.write(to: manifest)
        let sound = try Data(contentsOf: track)
        var words = TranscriptFixtures.transcript([("a.wav", 3000, [
            TranscriptFixtures.sentence("Tickets.", from: 250, to: 500),
            TranscriptFixtures.sentence("Receipts.", from: 600, to: 900)
        ])])
        words.source = .daisyNarration
        var file = try XCTUnwrap(words.files.first)
        file.fingerprint = try XCTUnwrap(FileFingerprint(of: track, hasher: .md5, forTranscript: true))
        words.files = [file]
        try TranscriptStore.write(words, into: package)
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            let phrase = AudioTimeRange(start: 0.25, end: 0.5)
            try await session.perform(.move(phrase, to: 1.5))
            do {
                try await session.save()
                XCTFail("The sentence would disappear from the reader.")
            } catch { XCTAssertEqual(error as? AudioEditError, .sectionTiming) }
            XCTAssertEqual(try Data(contentsOf: track), sound)
            XCTAssertEqual(try Data(contentsOf: manifest), original)
            XCTAssertEqual(TranscriptStore.read(from: package), .found(words))
            try await session.undo()
            try await session.perform(.move(phrase, to: 2.5))
            try await session.save()
        }
        guard case .found(let saved) = TranscriptStore.read(from: package) else { return XCTFail("Missing words") }
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let text = TranscriptTextBuilder.chapters(of: saved, over: index, bookFileName: "")
        XCTAssertEqual(text.map { $0.sentences.map(\.text) }, [["Receipts."], ["Tickets."]])
    }

    /// Between two saves the audio can be transcribed again, the transcript
    /// deleted, or another recording's left behind. A save takes the words
    /// there are, and nothing about them stops it.
    func testAnyChangeOfTheTranscriptLeavesTheNextSaveFree() async throws {
        let (model, book, package) = try sectionBook()
        /// Removes a tenth of a second of sound.
        func cut() async throws {
            try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
                try await session.perform(.cut(.init(start: 0.5, end: 0.6)))
                try await session.save()
            }
        }
        /// When each sentence starts now.
        func starts() throws -> [Int] {
            guard case .found(let words) = TranscriptStore.read(from: package) else { throw AudioEditError.sectionTiming }
            return try XCTUnwrap(words.files.first).sentences.map(\.startMilliseconds)
        }
        try attach([("Fares.", 0, 400), ("Tickets.", 1000, 1900)], to: book, in: package)
        try await cut()
        XCTAssertEqual(try starts(), [0, 900])
        try attach([("Tickets.", 950, 1700)], to: book, in: package)
        try await cut()
        XCTAssertEqual(try starts(), [850])
        try TranscriptStore.delete(for: XCTUnwrap(model.bookByID(book.id)))
        try await cut()
        XCTAssertEqual(TranscriptStore.read(from: package), .missing)
        let other = try attach([("Tickets.", 950, 1700)], to: book, in: package, ofItsRecording: false)
        try await cut()
        XCTAssertEqual(TranscriptStore.read(from: package), .found(other))
        XCTAssertNil(book.storedBookInfo()?.contentIndex?.transcript)
        XCTAssertEqual(try AudioEditorTracks.of(book), .tracks([.init(path: "audio/a.wav", title: "a")]))
    }

    /// A recognized sentence can begin between two clips and end in one.
    /// When the part that plays is cut, no section plays the rest. The save
    /// goes on, and the words stay in their section.
    func testCuttingThePlayedPartOfASentenceIsSaved() async throws {
        let (model, book, package) = try sectionBook()
        let clips = [
            AudioSegment(title: "One", file: "a.wav", startTime: 0, endTime: 1),
            AudioSegment(title: "Two", file: "a.wav", startTime: 2, endTime: 3)
        ]
        try BookManifestFile.encoded(AudioManifest(segments: clips))
            .write(to: book.bookFileURL.appendingPathComponent(AudioManifest.fileName))
        let words = try attach([("Tickets.", 100, 900), ("Mind the step.", 1800, 2400), ("Receipts.", 2500, 2900)], to: book, in: package)
        /// The sentences the reader shows, by section.
        func shown() throws -> [[String]] {
            guard case .found(let saved) = TranscriptStore.read(from: package) else { throw AudioEditError.sectionTiming }
            let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
            return TranscriptTextBuilder.chapters(of: saved, over: index, bookFileName: "").map { $0.sentences.map(\.text) }
        }
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            try await session.perform(.cut(.init(start: 2, end: 2.45)))
            try await session.save()
        }
        XCTAssertEqual(try shown(), [["Tickets."], ["Mind the step.", "Receipts."]])
        try await withSession(of: book, audioFile: "audio/a.wav", in: model) { session in
            try await session.undo()
            try await session.save()
        }
        XCTAssertEqual(try shown(), [["Tickets."], ["Mind the step.", "Receipts."]])
        guard case .found(let back) = TranscriptStore.read(from: package) else { return XCTFail("Missing words") }
        XCTAssertEqual(back.files.first?.sentences, words.files.first?.sentences)
    }

    /// A moved phrase can cross a section boundary. The bookmark goes
    /// to the same note in the recording, including after reopening.
    func testMovingSoundIntoAnotherSectionMovesItsBookmarkAndPosition() async throws {
        let (model, book, _) = try sectionBook()
        let row = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        let mark = Bookmark(number: 7, chapterIndex: 0, characterOffset: 4, label: "Listen")
        model.library.books[row].bookmarks = [mark]
        model.library.books[row].readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 4, globalCharacterOffset: 4)
        let file = "audio/a.wav"
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.move(.init(start: 0.2, end: 0.6), to: 2.5))
            let result = try await session.save()
            // The moved sound begins half a second into section three.
            XCTAssertEqual(result.book.bookmarks.first?.place, .init(chapter: 2, offset: 7))
            XCTAssertEqual(result.book.readingPosition?.chapterIndex, 2)
            XCTAssertEqual(result.book.readingPosition?.characterOffset, 7)
            let samples = try await measured(book.bookFileURL.appendingPathComponent("a.wav"))
            let moved = samples.dropFirst(16_800).prefix(3_200)
            XCTAssertEqual(ToneMeasurement.toneFrequency(moved, sampleRate: Self.rate), 220, accuracy: 2)
        }
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.undo()
            let restored = try await session.save()
            XCTAssertEqual(restored.book.bookmarks.first?.place, mark.place)
            XCTAssertEqual(restored.book.readingPosition?.globalCharacterOffset, 4)
        }
    }

    /// Two sandboxed devices use the real package store. One edits,
    /// the other takes the update with a bookmark still on the old audio.
    func testSyncSendsTheSectionRecordingOriginalAndBookmarkRouteTogether() async throws {
        let (model, book, package) = try sectionBook()
        let root = package.deletingLastPathComponent()
        let storeID = UUID()
        let drive = SyncTestDrive(root: root.appendingPathComponent("Drive", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: root.appendingPathComponent("Sending"))
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: root.appendingPathComponent("Receiving"))
        let other = root.appendingPathComponent("Received.tmb", isDirectory: true)
        let source = book.fileInPackage
        let audio = other.appendingPathComponent(source)
        let received = audio.appendingPathComponent("a.wav")
        /// Write the same pointer as a completed upload.
        func send() throws -> String {
            let result = try backup.back(up: package, bookID: book.id, source: source)
            try backup.markUploaded(package: package, bookID: book.id, result: result)
            return result.manifestName
        }

        let index = try BookContentAnalysisService.analyzeAudio(book: book, url: book.bookFileURL).index
        try book.saveBookInfoThrowing(contentIndex: index)
        let first = try send()
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: other.appendingPathComponent(TextMouthPaths.bookInfoFileName))
        try StoreFetch.write(StorePointer(formatVersion: 1, storeID: storeID, bookID: book.id, manifest: first, files: []), in: other)
        try await fetch.fetch(package: other)
        let original = try await measured(received)
        var note = Bookmark(number: 7, chapterIndex: 0, characterOffset: 8, label: "Second device")
        note.audioPlace = AudioEditPlaces.Edition(book: book.md5Hash, index: index).mark(at: note.place)
        let file = source + "/a.wav"
        try await withSession(of: book, audioFile: file, in: model) { session in
            try await session.perform(.cut(.init(start: 0.25, end: 0.75)))
            try await session.save()
        }
        let version = try send()
        XCTAssertNotEqual(first, version)
        _ = try await fetch.update(package: other, to: version, takesDerivedText: true, source: source)
        let edited = try await measured(received)
        XCTAssertTrue(edited.elementsEqual(original.prefix(2_000) + original.dropFirst(6_000)))
        XCTAssertEqual(AudioManifest.read(inAudioFolder: audio)?.manifest.segments?.map(\.startTime), [0, 0.5, 1.5])
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: other, bookFile: source)
        else { return XCTFail("The edit list did not reach the second device.") }
        let retained = try XCTUnwrap(history.list(for: file)?.original)
        let kept = try await measured(other.appendingPathComponent(retained.file))
        XCTAssertTrue(kept.elementsEqual(original))
        XCTAssertEqual(retained.sections?.clips.count, 3)

        // The receiving row arrives separately. Only the fetched index
        // and saved route can place a note from the earlier edition.
        var row = try XCTUnwrap(model.bookByID(book.id))
        row.filePath = audio.path
        row.tmbDirectoryName = other.lastPathComponent
        let downloaded = try BookContentAnalysisService.analyzeAudio(book: row, url: audio).index
        let edition = try XCTUnwrap(AudioEditHistoryStore.edition(of: row, index: downloaded))
        let moved = edition.opening(.init(bookmarks: [note]))
        XCTAssertEqual(moved.bookmarks.first?.characterOffset, 3)
        XCTAssertEqual(moved.bookmarks.first?.label, note.label)
        XCTAssertEqual(edition.opening(moved), moved)
    }

    // MARK: - Helpers

    /// Saves `sentences`, each with its start and end in milliseconds, as a
    /// transcript of the book's one file, or of another recording.
    @discardableResult
    private func attach(
        _ sentences: [(text: String, start: Int, end: Int)], to book: Book, in package: URL, ofItsRecording: Bool = true
    ) throws -> Transcript {
        var words = TranscriptFixtures.transcript([
            ("a.wav", 3000, sentences.map { TranscriptFixtures.sentence($0.text, from: $0.start, to: $0.end) })
        ])
        if ofItsRecording {
            let track = book.bookFileURL.appendingPathComponent("a.wav")
            var file = try XCTUnwrap(words.files.first)
            file.fingerprint = try XCTUnwrap(FileFingerprint(of: track, hasher: .md5, forTranscript: true))
            words.files = [file]
        }
        try TranscriptStore.write(words, into: package)
        return words
    }

    /// Read the marker itself. A single opening marker is part of the
    /// saved WAVE even though the reader gives it no chapter list.
    private func checkRecording(_ url: URL, frames: Int, opening: String) async throws {
        let samples = try await measured(url)
        let markers = try XCTUnwrap(AudioMarkerList.read(at: url)?.markers)
        XCTAssertEqual(samples.count, frames)
        XCTAssertEqual(markers.map(\.name), [opening])
        XCTAssertEqual(markers.map(\.frame), [0])
    }

    /// Read the single channel without pitch adjustment.
    private func measured(_ url: URL) async throws -> [Float] {
        let reader = try XCTUnwrap(AudioPitchTap(pitch: 1))
        let buffers = try await reader.samples(readingFileAt: url, sampleRate: Self.rate, shifting: false)
        return try XCTUnwrap(buffers.first)
    }

    /// The displaced copy may live in the import scratch folder outside
    /// the test book's folder. Remove exactly the copy this test displaced.
    private func trackDisplacedPackage() -> OSAllocatedUnfairLock<URL?> {
        let held = OSAllocatedUnfairLock<URL?>(initialState: nil)
        addTeardownBlock {
            if let url = held.withLock({ $0 }) { _ = ImportStaging.removeStagedPackage(at: url) }
        }
        return held
    }

    /// Three distinct tones make a section's identity testable without
    /// playback. A test of a filter unavailable on sections supplies its
    /// own single recording in the same sandbox instead.
    private func sectionBook(singleRecording: Bool = false) throws -> (LibraryViewModel, Book, URL) {
        let savedIndex = try LibraryIndexSandbox.capture()
        let root = "Section edits \(UUID().uuidString)"
        let parent = TextMouthPaths.libraryDir.appendingPathComponent(root)
        let package = parent.appendingPathComponent("Sections.tmb")
        let folder = package.appendingPathComponent("audio")
        let file = singleRecording ? package.appendingPathComponent("signal.wav") : folder
        let book = Book(title: "Stops", format: .audio, filePath: file.path,
                        md5Hash: "before-\(UUID().uuidString)", folderPath: root, tmbDirectoryName: package.lastPathComponent)
        addTeardownBlock { @MainActor in
            savedIndex.restore()
            AudioEditScratch.remove(for: book.id)
            ReadingTextCache.shared.remove(bookID: book.id)
            try? FileManager.default.removeItem(at: parent)
        }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.library.addBook(book)
        if singleRecording { return (model, book, package) }
        let tones = [220.0, 330, 440].map { ToneWriting.Tone(seconds: 1, frequency: $0, amplitude: 0.5) }
        try ToneWriting.writeWAVE(tones, to: folder.appendingPathComponent("a.wav"), sampleRate: Self.rate)
        let sections = [0.0, 1, 2].map {
            AudioSegment(title: "Stop \(Int($0) + 1)", file: "a.wav", startTime: $0, endTime: $0 + 1)
        }
        try BookManifestFile.encoded(AudioManifest(segments: sections)).write(to: folder.appendingPathComponent(AudioManifest.fileName))
        return (model, book, package)
    }

    /// Takes the lock of `book`'s package as another program would. The
    /// sweep that a save or a change of the policy started may hold it for
    /// a moment, so this asks again until it is free, for five seconds.
    private func lockAsAnotherProgram(_ package: URL, of book: Book) async throws -> Int32 {
        for _ in 0..<500 {
            if let lock = try? AudioEditHistoryStore.lockPackage(package, bookFile: book.fileInPackage) { return lock }
            try await Task.sleep(for: .milliseconds(10))
        }
        return try AudioEditHistoryStore.lockPackage(package, bookFile: book.fileInPackage)
    }

    /// Opens an editing session of the file `audioFile` of `book`, the
    /// book's own when nil, has `work` use it, and closes it.
    private func withSession(
        of book: Book,
        audioFile: String? = nil,
        in model: LibraryViewModel,
        _ work: (AudioEditSession) async throws -> Void
    ) async throws {
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: audioFile, in: model)
        defer { session.close() }
        try await work(session)
    }
}
