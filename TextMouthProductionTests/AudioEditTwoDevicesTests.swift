import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Two devices that edit one recording in turn (B503), each with its own row of the book, over one package that both see,
/// as in a data folder that two Macs share. Whatever the one does, a save on the other takes its bookmarks and its reading
/// position along with their sound. Each fifth of a second of the recording has a level of its own, so the file itself says
/// which sound is where in it.
@MainActor
final class AudioEditTwoDevicesTests: XCTestCase {
    /// Edits that the other device made and hasn't saved are saved with this one's, and the places follow both: one at
    /// eight seconds comes forward by three, and not only by the two that were cut here.
    func testASaveTakesPlacesAlongTheOtherDevicesEdits() async throws {
        let devices = try await makeDevices(bookmarksAt: [80, 80])
        try await devices.on(0) { try await $0.perform(.cut(.init(start: 0, end: 1))) }
        try await devices.on(1) {
            try await $0.performAgain(.cut(.init(start: 4, end: 6)))
            try await $0.save()
        }
        XCTAssertEqual(devices.offsets(on: 1), [50, 50])
        XCTAssertEqual(devices.rows[1].readingPosition?.characterOffset, 50)
        XCTAssertEqual(devices.offsets(on: 0, inTheFileOf: 1), [50, 50])
    }

    /// An edit writes the markers at their new times in the same list.
    /// Reopening after either cut must find all the other device's markers.
    func testEachCutTakesTheLatestMarkersWithIt() async throws {
        let devices = try await makeDevices(bookmarksAt: [])
        let one = AudioEditMarker(id: UUID(), time: 8, name: "One")
        let two = AudioEditMarker(id: UUID(), time: 3, name: "Two")
        try await devices.on(0) { editor in
            editor.keepMarkers([one])
            try await editor.perform(.cut(.init(start: 0, end: 1)))
            XCTAssertEqual(editor.list.markers.map(\.time), [7])
            editor.keepMarkers(editor.list.markers + [two])
            await editor.markersKept()
        }
        try await devices.on(1) { editor in
            try await editor.performAgain(.cut(.init(start: 4, end: 6)))
            XCTAssertEqual(editor.list.markers.map(\.id), [one.id, two.id])
            XCTAssertEqual(editor.list.markers.map(\.time), [5, 3])
        }
        try await devices.reopen(0)
        try await devices.on(0) { editor in
            XCTAssertEqual(editor.list.markers.map(\.time), [5, 3])
            try await editor.undo()
            XCTAssertEqual(editor.list.markers.map(\.time), [7, 3])
            try await editor.redo()
            XCTAssertEqual(editor.list.markers.map(\.time), [5, 3])
        }
    }

    /// The other device saves first, with the original kept and without one. This device's row still describes the
    /// recording of before, and its save comes over the other's file: its places go the whole way, and the other's the rest.
    func testASaveOverTheOtherDevicesSaveMovesPlacesTheWholeWay() async throws {
        for policy in [AudioOriginalPolicy.keep, .delete] {
            let devices = try await makeDevices(bookmarksAt: [80, 80])
            try await devices.on(0) {
                try await $0.setPolicyOverride(policy)
                try await $0.perform(.cut(.init(start: 0, end: 1)))
                try await $0.save()
            }
            XCTAssertEqual(devices.offsets(on: 0), [70, 70], "\(policy)")
            XCTAssertEqual(devices.offsets(on: 1, inTheFileOf: 0), [70, 70], "\(policy)")
            try await devices.on(1) {
                var ways: [AudioEditorTimeMap.Route?] = []
                $0.onTakenOver = { ways.append($0) }
                try await $0.performAgain(.cut(.init(start: 4, end: 6)))
                XCTAssertEqual(ways, [nil], "\(policy): after the other's save, nobody can tell where a chosen stretch went")
                try await $0.save()
            }
            XCTAssertEqual(devices.offsets(on: 1), [50, 50], "\(policy)")
            XCTAssertEqual(devices.rows[1].readingPosition?.characterOffset, 50, "\(policy)")
            XCTAssertEqual(devices.offsets(on: 0, inTheFileOf: 1), [50, 50], "\(policy)")
        }
    }

    /// The other device saves two cuts, one after the other. Undoing the second here and saving brings the very file of the
    /// first save back, and the places of this device's row, which knows of neither, go along the first cut alone.
    func testASaveThatBringsAnEarlierFileBackMovesPlacesTheWholeWay() async throws {
        let devices = try await makeDevices(bookmarksAt: [80, 80])
        try await devices.on(0) {
            try await $0.setPolicyOverride(.keep)
            for range in [AudioTimeRange(start: 0, end: 1), .init(start: 4, end: 6)] {
                try await $0.perform(.cut(range))
                try await $0.save()
            }
        }
        try await devices.reopen(1)
        try await devices.on(1) {
            try await $0.undo()
            try await $0.save()
        }
        XCTAssertEqual(devices.offsets(on: 1), [70, 70])
        XCTAssertEqual(devices.offsets(on: 0, inTheFileOf: 1), [70, 70])
    }

    /// The other device undoes the cut made here and makes another. A save here then takes the places along the other's
    /// cut, and not along the one that is gone.
    func testASaveForgetsAnEditThatTheOtherDeviceUndid() async throws {
        let devices = try await makeDevices(bookmarksAt: [80, 80])
        try await devices.on(1) { try await $0.perform(.cut(.init(start: 4, end: 6))) }
        try await devices.reopen(0)
        try await devices.on(0) {
            try await $0.undo()
            try await $0.perform(.cut(.init(start: 0, end: 1)))
        }
        try await devices.on(1) { try await $0.save() }
        XCTAssertEqual(devices.offsets(on: 1), [70, 70])
    }

    /// Saved edits are undone and others made in their place, which drops them from the history while the file still holds
    /// them. The places come back from them all the same, in an editor opened since, here and on the other device.
    func testASaveComesBackFromEditsThatTheHistoryNoLongerHas() async throws {
        for saving in 0...1 {
            let devices = try await makeDevices(bookmarksAt: [80, 80])
            try await devices.on(0) {
                try await $0.setPolicyOverride(.keep)
                try await $0.perform(.cut(.init(start: 0, end: 1)))
                try await $0.perform(.cut(.init(start: 4, end: 5)))
                try await $0.save()
                try await $0.undo()
                try await $0.perform(.insertSilence(at: 0, duration: 1))
            }
            try await devices.reopen(0)
            try await devices.on(0) {
                try await $0.undo()
                try await $0.undo()
                try await $0.perform(.cut(.init(start: 4, end: 7)))
            }
            try await devices.reopen(saving)
            try await devices.on(saving) { try await $0.save() }
            XCTAssertEqual(devices.offsets(on: saving), [50, 50], "saved by \(saving)")
            XCTAssertEqual(devices.offsets(on: 1 - saving, inTheFileOf: saving), [50, 50], "saved by \(saving)")
        }
    }

    /// An edit that no longer fits, as the other device has trimmed the recording, is refused and recorded nowhere, and
    /// one that fits is made as ever.
    func testAnEditThatNoLongerFitsIsRecordedNowhere() async throws {
        let devices = try await makeDevices(bookmarksAt: [])
        try await devices.on(0) { try await $0.perform(.trimEnd(at: 2)) }
        try await devices.on(1) { editor in
            do {
                try await editor.perform(.cut(.init(start: 4, end: 6)))
                XCTFail("An edit past the end was made")
            } catch is AudioEditError {}
            XCTAssertEqual(editor.duration, 2)
            XCTAssertEqual(editor.list.entries.count, 1)
            try await editor.perform(.cut(.init(start: 0, end: 1)))
        }
        try await devices.reopen(0)
        XCTAssertEqual(devices.editors[0].duration, 1)
    }

    /// The other device puts a second of silence first and saves, and no original is kept. What is known here, laid over that
    /// file, would be an export without the last second, and nobody would hear of it. It is refused, and the next is whole
    /// (B512).
    func testAnExportLooksForTheOtherDevicesSaveFirst() async throws {
        let devices = try await makeDevices(bookmarksAt: [])
        try await devices.on(0) {
            try await $0.setPolicyOverride(.delete)
            try await $0.perform(.insertSilence(at: 0, duration: 1))
            try await $0.save()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Levels \(UUID().uuidString).wav")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        try await devices.on(1) { editor in
            do {
                try await editor.export(to: file, as: .wav)
                XCTFail("This was exported, and nobody here has heard it: \(try devices.blocks(of: file))")
            } catch AudioEditError.editedElsewhere {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            try await editor.export(to: file, as: .wav)
        }
        XCTAssertEqual(try devices.blocks(of: file), [Int?](repeating: nil, count: 5) + (0..<50).map { $0 })
    }

    /// A redo that can't be made, as of a filter that isn't there, leaves the audio and the history as they were, and the
    /// next edit is made as ever.
    func testARedoThatCantBeMadeChangesNothing() async throws {
        let devices = try await makeDevices(bookmarksAt: [])
        let row = devices.rows[1]
        try AudioEditHistoryStore.update(package: row.tmbDirectory, bookFile: row.fileInPackage) { history in
            var list = history.listOrNew(for: row.fileInPackage)
            list.record(.filter(chain: "there is no such filter", range: nil), at: Date())
            list.undo(at: Date())
            history.setList(list)
        }
        try await devices.reopen(1)
        try await devices.on(1) { editor in
            do {
                try await editor.redo()
                XCTFail("The filter was made")
            } catch {}
            XCTAssertTrue(editor.canRedo)
            try await editor.perform(.cut(.init(start: 0, end: 1)))
            XCTAssertEqual(editor.duration, 9)
        }
        try await devices.reopen(0)
        XCTAssertEqual(devices.editors[0].duration, 9)
    }

    /// Random histories of the two: cuts, moves, silence, trims, Undo, Redo, Save, and editors closed and opened again, with
    /// the original kept and without one.
    func testRandomHistories() async throws {
        for seed in [1, 2, 3, 4, 5, 6, 7, 8, 202, 898] as [UInt64] { try await follow(seed: seed) }
    }

    // MARK: A history

    /// Goes through the history of `seed`. After each save, each bookmark must be at its sound, in the row of the device that
    /// saved and, when the file arrives there, in the other's. One whose sound was cut is put back, without a mark, where
    /// the sound returns.
    private func follow(seed: UInt64) async throws {
        var random = SeededGenerator(state: seed)
        // A bookmark in the middle of every fifth block.
        let marked = Array(stride(from: 2, to: 50, by: 5))
        let devices = try await makeDevices(bookmarksAt: marked.map { 2 * $0 + 1 })
        // The bookmarks whose sound has been in every file since the device's row was written.
        var followed = [Set(marked.indices), Set(marked.indices)]
        var log: [String] = []
        let policy: AudioOriginalPolicy = Bool.random(using: &random) ? .keep : .delete
        try await devices.on(0) { try await $0.setPolicyOverride(policy) }
        for _ in 0..<40 {
            let at = Int.random(in: 0...1, using: &random)
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4:
                let edit = anyEdit(ofBlocks: Int((devices.editors[at].duration * 5).rounded()), using: &random)
                log.append("\(at): \(edit)")
                // One that no longer fits after the other device's is refused.
                do { try await devices.onceKnown(at) { try await $0.perform(edit) } } catch is AudioEditError { log.append("refused") }
            case 4, 5:
                let undone = try await devices.onceKnown(at) { try await $0.undo() }
                log.append("\(at): undo \(undone.map { "\($0.edit)" } ?? "nothing")")
            case 6:
                let redone = try await devices.onceKnown(at) { try await $0.redo() }
                log.append("\(at): redo \(redone.map { "\($0.edit)" } ?? "nothing")")
            case 7:
                try await devices.reopen(at)
                log.append("\(at): opens the editor again")
            default:
                guard try await devices.on(at, { try await $0.save() }).rendered else { continue }
                log.append("\(at): save")
                let blocks = try devices.blocks()
                // Where the sound of each bookmark is now, if it is anywhere.
                let places = marked.map { block in blocks.firstIndex(of: block).map { 2 * $0 + 1 } }
                for (device, offsets) in [(at, devices.offsets(on: at)), (1 - at, devices.offsets(on: 1 - at, inTheFileOf: at))] {
                    guard offsets.count == places.count else { return XCTFail("Seed \(seed) changed the number of bookmarks on \(device)") }
                    followed[device] = followed[device].filter { places[$0] != nil }
                    for index in followed[device].sorted() where offsets[index] != places[index] {
                        return XCTFail(
                            "Seed \(seed), \(policy): bookmark \(index) of \(device) is at \(String(describing: offsets[index])), "
                                + "its sound at \(String(describing: places[index]))\n" + log.joined(separator: "\n")
                        )
                    }
                }
                for index in marked.indices where !followed[at].contains(index) {
                    guard let place = places[index] else { continue }
                    devices.putBookmark(index, at: place, on: at)
                    followed[at].insert(index)
                }
            }
        }
    }

    /// An edit of a recording of `count` blocks, at the blocks' edges.
    private func anyEdit(ofBlocks count: Int, using random: inout SeededGenerator) -> AudioEdit {
        /// The time of the edge before the block `block`.
        func time(_ block: Int) -> TimeInterval { Double(block) / 5 }
        guard count > 12 else { return .insertSilence(at: 0, duration: time(5)) }
        let first = Int.random(in: 0..<(count - 4), using: &random)
        let range = AudioTimeRange(start: time(first), end: time(first + Int.random(in: 1...4, using: &random)))
        switch Int.random(in: 0..<9, using: &random) {
        case 0: return .trimStart(to: time(Int.random(in: 1...3, using: &random)))
        case 1: return .trimEnd(at: time(count - Int.random(in: 1...3, using: &random)))
        case 2, 3: return .insertSilence(at: time(first), duration: time(Int.random(in: 1...4, using: &random)))
        case 4, 5: return .move(range, to: time(first > 4 ? Int.random(in: 0..<first, using: &random) : count))
        default: return .cut(range)
        }
    }

    /// Two devices with a new recording, a bookmark at each of `offsets`, in tenths of a second, and the reading position
    /// at the first.
    private func makeDevices(bookmarksAt offsets: [Int]) async throws -> TwoDevices {
        let index = try LibraryIndexSandbox.capture()
        let folder = "Two devices \(UUID().uuidString)"
        let parent = TextMouthPaths.libraryDir.appendingPathComponent(folder)
        let package = parent.appendingPathComponent("Levels.tmb")
        var book = Book(
            title: "Levels", format: .audio, filePath: package.appendingPathComponent("levels.wav").path,
            md5Hash: "before-\(UUID().uuidString)", folderPath: folder, tmbDirectoryName: package.lastPathComponent
        )
        addTeardownBlock { @MainActor [id = book.id] in
            index.restore()
            AudioEditScratch.remove(for: id)
            ReadingTextCache.shared.remove(bookID: id)
            try? FileManager.default.removeItem(at: parent)
        }
        try TwoDevices.writeRecording(ofBlocks: 50, to: book.bookFileURL)
        book.bookmarks = offsets.enumerated().map { number, offset in
            var bookmark = Bookmark(number: number + 1, chapterIndex: 0, characterOffset: offset)
            // Every other one names its file, as bookmarks have since 0.6.14.
            if number.isMultiple(of: 2) { bookmark.audioPlace = .init(file: .init(book: book.md5Hash), at: bookmark.place) }
            return bookmark
        }
        book.readingPosition = offsets.first.map { ReadingPosition(chapterIndex: 0, characterOffset: $0, globalCharacterOffset: $0) }
        let devices = try await TwoDevices(holding: book)
        addTeardownBlock { @MainActor in devices.editors.forEach { $0.close() } }
        return devices
    }
}

/// Two devices, each with its row of one book and an editor open on its recording.
@MainActor
private final class TwoDevices {
    /// Frames per second of the recording, and the frames of one of its blocks, a fifth of a second. Edits are at the
    /// blocks' edges and places in their middles, so no rounding decides where a place goes.
    private static let rate = 8_000.0, block = 1_600
    /// Block n has the steady level (n + 1) / 64, which a 32-bit float holds exactly.
    private static let levels: Float = 64

    /// The library, which holds the row of the device at work.
    private let library = LibraryViewModel(initializeServices: false)
    private(set) var rows: [Book]
    private(set) var editors: [AudioEditSession] = []

    /// Both devices hold `book`, and open an editor of it.
    init(holding book: Book) async throws {
        rows = [book, book]
        library.library = Library()
        library.library.addBook(book)
        for _ in rows { editors.append(try await AudioEditSession.open(bookID: book.id, in: library)) }
    }

    /// Does `work` in the editor of the device `at`, while the library is that device's.
    @discardableResult
    func on<Result>(_ at: Int, _ work: (AudioEditSession) async throws -> Result) async throws -> Result {
        guard !library.library.books.isEmpty else { throw AudioEditError.bookNotInLibrary }
        library.library.books[0] = rows[at]
        defer {
            if let row = library.library.books.first { rows[at] = row }
            else { XCTFail("The recording disappeared from the library") }
        }
        return try await work(editors[at])
    }

    /// Does `work` as `on` does, and once more where the editor only then learned of the other device's edits (B512).
    @discardableResult
    func onceKnown<Result>(_ at: Int, _ work: (AudioEditSession) async throws -> Result) async throws -> Result {
        do { return try await on(at, work) } catch AudioEditError.editedElsewhere { return try await on(at, work) }
    }

    /// Closes the editor of the device `at`, and opens it again.
    func reopen(_ at: Int) async throws {
        editors[at].close()
        editors[at] = try await on(at) { _ in try await AudioEditSession.open(bookID: rows[at].id, in: library) }
    }

    /// Where the bookmarks are in the row of the device `at`, in tenths of a second.
    func offsets(on at: Int) -> [Int?] { rows[at].bookmarks.map(\.characterOffset) }

    /// Where the device `at` finds its bookmarks once it has the file that the device `other` has just saved.
    func offsets(on at: Int, inTheFileOf other: Int) -> [Int?] {
        let edition = AudioEditHistoryStore.edition(of: rows[other])
        return rows[at].bookmarks.map { edition?.moved(.init(file: .init(book: rows[at].md5Hash), at: $0.place))?.at.offset }
    }

    /// Puts the bookmark `index` of the device `at` at `offset`, without a mark of the file it is in.
    func putBookmark(_ index: Int, at offset: Int, on at: Int) {
        rows[at].bookmarks[index].characterOffset = offset
        rows[at].bookmarks[index].audioPlace = nil
    }

    /// Writes a recording of `count` blocks to `url`, as a WAVE file of 32-bit floats.
    static func writeRecording(ofBlocks count: Int, to url: URL) throws {
        let blocks = (1...count).map { ToneWriting.Tone(seconds: Double(block) / rate, frequency: 0, amplitude: Float($0) / levels) }
        try ToneWriting.writeWAVE(blocks, to: url, sampleRate: rate)
    }

    /// The blocks of the recording in the order its file, or its export at `url`, has them now, and nil where it has silence.
    /// Read from the bytes, since no unit test of the iPhone may name the frameworks that play sound: past "RIFF", a size and
    /// "WAVE", each chunk has its name and its size before what it holds. The recording has samples of 32-bit floats, and a
    /// saved one 32-bit integers.
    func blocks(of url: URL? = nil) throws -> [Int?] {
        let file = [UInt8](try Data(contentsOf: url ?? rows[0].bookFileURL))
        /// The little-endian number at the byte `at`.
        func number(at: Int) -> UInt32 { file[at..<(at + 4)].reversed().reduce(0) { $0 << 8 | UInt32($1) } }
        var chunk = 12, hasFloats = false
        while chunk + 8 <= file.count, !file[chunk..<(chunk + 4)].elementsEqual("data".utf8) {
            let size = Int(number(at: chunk + 4))
            // A format starts with its number, and 3 is that of floats.
            if file[chunk..<(chunk + 4)].elementsEqual("fmt ".utf8), chunk + 8 < file.count { hasFloats = file[chunk + 8] == 3 }
            chunk += 8 + size + size % 2
        }
        let samples = chunk + 8, end = try XCTUnwrap(samples <= file.count ? samples + Int(number(at: chunk + 4)) : nil)
        XCTAssertLessThanOrEqual(end, file.count)
        // A truncated last sample cannot supply the four bytes of a level.
        return stride(from: samples + 2 * Self.block, to: min(end, file.count) - 3, by: 4 * Self.block).map { middle in
            let sample = number(at: middle)
            let level = hasFloats ? Float(bitPattern: sample) : Float(Int32(bitPattern: sample)) / 0x1p31
            return Int(exactly: (level * Self.levels).rounded()).flatMap { $0 > 0 ? $0 - 1 : nil }
        }
    }
}

// MARK: - Edits That Were Started Over

extension AudioEditSession {
    /// Makes `edit` in an editor that doesn't know of the other device's edits yet: it is refused, as its times are of the
    /// audio before them, and made once the editor has them (B512).
    func performAgain(_ edit: AudioEdit) async throws {
        do {
            try await perform(edit)
            XCTFail("The edit was made on audio that nobody here has heard")
        } catch AudioEditError.editedElsewhere {
            try await perform(edit)
        }
    }
}
