import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's transcript while converted files take the places of its tracks (B509).
///
/// The converted book goes on with the newest transcript, whoever saved it and at whichever moment, and a transcript that
/// was deleted stays deleted. The tracks hold no audio, and nothing opens them: their names end in .ogg only because such
/// a track takes a new name when it is converted.
@MainActor
final class ConvertedTranscriptTests: XCTestCase {
    /// The books of a test, whose packages go when it ends.
    private var books: [TranscribedTracks] = []

    override func tearDown() async throws {
        for book in books { book.remove() }
        books = []
    }

    /// A transcribed book of `count` tracks in the hosted library.
    private func makeBook(ofTracks count: Int = 3) throws -> TranscribedTracks {
        let book = try TranscribedTracks(count: count)
        books.append(book)
        try book.make(.transcribe)
        return book
    }

    /// Each change that can be saved while the files take their places is what the converted book has afterwards.
    func testWhatIsSavedMeanwhileStaysInTheConvertedBook() throws {
        for change in TranscribedTracks.Change.allCases {
            for moment in TranscribedTracks.Moment.allCases {
                let book = try makeBook()
                if change == .undoCleanup { try book.make(.cleanUp) }

                try book.convert(book.tracks, while: change, at: moment)

                try book.check("after \(change) \(moment)")
            }
        }
    }

    /// Undo Cleanup puts the words from before the cleanup into the converted book, as it did before the conversion.
    func testUndoCleanupWorksAfterAConversion() throws {
        let book = try makeBook()
        let before = book.words
        try book.make(.cleanUp)
        XCTAssertNotEqual(book.words, before)

        try book.convert(book.tracks)
        try book.make(.undoCleanup)

        XCTAssertEqual(book.words, before)
        try book.check("after Undo Cleanup")
    }

    /// Another device's transcript, made before the conversion, arrives while the one before it follows, which takes long
    /// when a file's date changed. The one that arrived follows in its turn.
    func testATranscriptThatArrivesWhileAnotherFollowsIsTheOneThatStays() throws {
        let book = try makeBook()
        let arrival = try book.transcript(saying: "Ponies came ashore.")
        let package = book.row.tmbDirectory
        let conversions = try book.convert(book.tracks)

        let shown = try follow(conversions, of: book) { try TranscriptStore.write(arrival, into: package) }

        book.words = "Ponies came ashore."
        XCTAssertTrue(book.isShown(in: shown?.text), "what an open reader shows")
        try book.check("after the arrival")
    }

    /// A transcript that is deleted while it follows doesn't come back.
    func testATranscriptDeletedWhileItFollowsStaysDeleted() throws {
        let book = try makeBook()
        let row = book.row
        let conversions = try book.convert(book.tracks)

        let shown = try follow(conversions, of: book) { try TranscriptStore.delete(for: row) }

        book.words = nil
        XCTAssertNil(shown)
        try book.check("after the deletion")
    }

    /// Random orders of transcriptions, cleanups and their undoing, deletions, transcripts that another device sends, and
    /// conversions of some of the tracks. Each conversion may have one of the changes come in while it is committed, and
    /// may fail. After each step the book has the transcript saved last, and shows it.
    func testNoOrderOfStepsLosesTheNewestTranscript() throws {
        for seed in 0..<25 {
            var random = SeededGenerator(state: UInt64(seed))
            let book = try makeBook(ofTracks: 4)
            var story: [String] = []
            for _ in 0..<10 {
                let change = try XCTUnwrap(TranscribedTracks.Change.allCases.randomElement(using: &random))
                let converted = book.tracks.filter { $0.hasSuffix(".ogg") && Bool.random(using: &random) }
                if converted.isEmpty || Bool.random(using: &random) {
                    story.append("\(change)")
                    try book.make(change)
                } else {
                    let moment = try XCTUnwrap(TranscribedTracks.Moment.allCases.randomElement(using: &random))
                    let meanwhile = Int.random(in: 0..<4, using: &random) == 0 ? nil : change
                    let fails = Int.random(in: 0..<4, using: &random) == 0
                    let during = meanwhile.map { "with \($0) \(moment)" } ?? "alone"
                    story.append("\(converted) converted \(during)\(fails ? ", which failed" : "")")
                    try book.convert(converted, while: meanwhile, at: moment, fails: fails)
                }
                guard try book.check("seed \(seed): \(story.joined(separator: ", "))") else { return }
            }
        }
    }

    /// Has the transcript of `book` follow `conversions` once more, with `change` made the first time that a track is read
    /// whole, which another date on it asks for.
    private func follow(
        _ conversions: [ImportAudioConverter.Conversion], of book: TranscribedTracks, while change: @escaping @Sendable () throws -> Void
    ) throws -> TranscriptInstallation? {
        let first = try XCTUnwrap(conversions.first).converted
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: first.path)
        let isMade = OSAllocatedUnfairLock(initialState: false)
        let hasher = FingerprintHasher(
            digestOfFile: { file in
                let isDue = isMade.withLock { made in
                    defer { made = true }
                    return !made
                }
                if isDue { try change() }
                return try FingerprintHasher.md5.digestOfFile(file)
            },
            digestOfData: FingerprintHasher.md5.digestOfData
        )
        let shown = TranscriptStore.follow(conversions, in: book.folder, renaming: true, of: book.row, hasher: hasher)
        XCTAssertTrue(isMade.withLock { $0 }, "No track was read, so nothing came in")
        return shown
    }
}

/// A transcribed book of tracks that a test converts by hand, and the words that its transcript must hold.
@MainActor
private final class TranscribedTracks {
    /// What somebody can do to the transcript at any time. An edit is taken as a new transcription is installed; a sync
    /// only puts another file in the transcript's place.
    enum Change: CaseIterable {
        case transcribe, cleanUp, undoCleanup, delete, sync
    }

    /// When a change comes in while a conversion is committed: before the book's record names the converted files, or
    /// after that.
    enum Moment: CaseIterable {
        case beforeTheRecord, afterTheRecord
    }

    /// What the texts of the transcripts are about, in turn, so that each says something else than the one before.
    private static let goods = [
        "Anchors", "Barrels", "Crates", "Donkeys", "Eels", "Figs", "Gaskets", "Hammocks", "Inkwells", "Jars", "Kettles", "Lanterns",
        "Melons", "Nets", "Oars", "Parcels", "Quills", "Ropes", "Sacks", "Tins",
    ]

    let row: Book
    /// The folder of the tracks.
    let folder: URL
    /// The tracks' file names as they are now, in the book's order.
    private(set) var tracks: [String]
    /// What the transcript must say of each track; nil when the book must have no transcript.
    var words: String?
    /// What it said before the last cleanup, which Undo Cleanup puts back.
    private var wordsBeforeCleanup: String?
    /// How many texts there have been.
    private var textCount = 0

    /// Makes the package of a book of `count` tracks, with its index and its record.
    init(count: Int) throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "TranscribedTracks-\(UUID().uuidString).tmb"
        folder = TextMouthPaths.tmbPath(folderPath: "", tmbName: name).appendingPathComponent("Tracks", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        tracks = (1...count).map { "0\($0).ogg" }
        for track in tracks { try Data("not audio \(track)".utf8).write(to: folder.appendingPathComponent(track)) }
        row = Book(
            title: "Harbour Ledger", format: .audio, filePath: folder.path, md5Hash: "ledger-\(UUID().uuidString)", folderPath: "",
            tmbDirectoryName: name
        )
        // The prober is a stand-in: the real one refuses such files.
        let analysis = try BookContentAnalysisService.analyzeAudio(book: row, url: folder, prober: AudioMediaProber { _ in .success(2) })
        try row.saveBookInfoThrowing(contentIndex: analysis.index)
    }

    /// Deletes the package.
    func remove() {
        try? FileManager.default.removeItem(at: row.tmbDirectory)
    }

    /// A transcript of the tracks as they are now, which hears `words` in each.
    func transcript(saying words: String) throws -> Transcript {
        try TranscriptFixtures.transcript(
            of: tracks.map { (path: $0, url: folder.appendingPathComponent($0)) }, saying: words, duration: 2_000
        )
    }

    /// The transcript that the package holds now.
    private func stored() throws -> Transcript {
        guard case .found(let transcript) = TranscriptStore.read(from: row.tmbDirectory) else { throw CocoaError(.fileNoSuchFile) }
        return transcript
    }

    /// The name of the next goods.
    private func nextGoods() -> String {
        textCount += 1
        return Self.goods[textCount % Self.goods.count]
    }

    /// Makes `change`, unless there is nothing that it could change.
    func make(_ change: Change) throws {
        switch change {
        case .transcribe:
            let heard = nextGoods() + " came ashore."
            try TranscriptStore.install(transcript(saying: heard), for: row)
            (words, wordsBeforeCleanup) = (heard, nil)
        case .sync:
            let sent = nextGoods() + " went to sea."
            try TranscriptStore.write(transcript(saying: sent), into: row.tmbDirectory)
            (words, wordsBeforeCleanup) = (sent, nil)
        case .cleanUp:
            guard let words, let goods = words.split(separator: " ").first.map(String.init) else { return }
            let better = nextGoods()
            let rule = TranscriptCleanupRule(pattern: goods, replacement: better, wholeWord: true, evidence: 2, note: nil)
            let rules = TranscriptCleanupRuleSet(version: 1, date: "2026-10-04", rules: [rule])
            try TranscriptStore.cleanUp(row, expecting: stored(), with: rules, from: .builtIn)
            (self.words, wordsBeforeCleanup) = (better + words.dropFirst(goods.count), words)
        case .undoCleanup:
            guard let wordsBeforeCleanup else { return }
            try TranscriptStore.undoCleanup(of: row, expecting: stored())
            (words, self.wordsBeforeCleanup) = (wordsBeforeCleanup, nil)
        case .delete:
            guard words != nil else { return }
            try TranscriptStore.delete(for: row)
            (words, wordsBeforeCleanup) = (nil, nil)
        }
    }

    /// Converts `names`, some of the tracks, as the library does, with `change` made at `moment`. When it `fails`, the
    /// book's record can't be written, and the tracks stay as they were.
    ///
    /// Once the record names the converted files, the app saves no transcript of the files from before any more. Only a
    /// sync or a deletion comes in then, so any other change is made before that.
    /// - Returns: The conversions, with the names that their files took; none when it failed.
    @discardableResult
    func convert(
        _ names: [String], while change: Change? = nil, at moment: Moment = .beforeTheRecord, fails: Bool = false
    ) throws -> [ImportAudioConverter.Conversion] {
        let isLate = moment == .afterTheRecord && !fails && (change == .sync || change == .delete)
        let conversions = try names.map { try makeConversion(of: $0) }
        let committed: (edit: BookManifestEdit, named: [ImportAudioConverter.Conversion])?
        do {
            committed = try LibraryViewModel.commitTracks(conversions, of: row, folder: folder) { book, index in
                if let change, !isLate { try self.make(change) }
                if fails { throw CocoaError(.fileWriteOutOfSpace) }
                let saved = try LibraryPersistenceService.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil)
                if let change, isLate { try self.make(change) }
                return saved
            }
        } catch let error as CocoaError where fails && error.code == .fileWriteOutOfSpace {
            return []
        }
        let (edit, named) = try XCTUnwrap(committed)
        XCTAssertTrue(isShown(in: edit.transcript), "what an open reader shows")
        // The library puts the files from before away.
        for name in names {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            let place = try XCTUnwrap(tracks.firstIndex(of: name))
            tracks[place] = (name as NSString).deletingPathExtension + ".m4a"
        }
        return named
    }

    /// The conversion of the track `name`, whose converted file has a hidden name yet, ready to be committed.
    private func makeConversion(of name: String) throws -> ImportAudioConverter.Conversion {
        let hidden = folder.appendingPathComponent(".\(UUID().uuidString)\(ImportAudioConverter.temporarySuffix)")
        try Data("converted from \(name)".utf8).write(to: hidden)
        return try ImportAudioConverter.Conversion(
            source: folder.appendingPathComponent(name), converted: hidden, duration: 2, secondsTaken: 1, bytesBefore: 1, bytesAfter: 1,
            bitRate: nil
        ).readyToCommit()
    }

    /// Whether `text` says in each track what the transcript must say, or is none when the book must have none.
    func isShown(in text: TranscriptText?) -> Bool {
        switch (words, text) {
        case (nil, nil): true
        case (let words?, let text?): text.chapters.count == tracks.count && text.chapters.allSatisfy { $0.text.contains(words) }
        default: false
        }
    }

    /// Opens the book, and checks that it plays its tracks as they are now and shows the transcript that it must have, with
    /// no other text kept beside it. Returns whether the transcript is right. `story` tells what was done.
    @discardableResult
    func check(_ story: String, line: UInt = #line) throws -> Bool {
        let index = try BookContentAnalysisService.load(book: row).index
        let load = TranscriptTextLoader.load(for: row, audioIndex: index)
        // As a reader does with a text that had to be written again.
        if load.indexChanged { _ = try LibraryPersistenceService.saveContentAnalysis(for: row, index: load.index, cacheFormatVersion: nil) }
        let transcript = try? stored()
        let kept = LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: row), marker: TextMouthPaths.keptTextCopyMarker
        )
        let isRight = isShown(in: load.text)
        XCTAssertEqual(index.chapters.compactMap(\.audioFilePath), tracks, story, line: line)
        XCTAssertTrue(isRight, "\(story): \(load.text?.chapters.map(\.text) ?? []) instead of \(words ?? "no transcript")", line: line)
        XCTAssertEqual(transcript?.files.map(\.path), words.map { _ in tracks }, story, line: line)
        XCTAssertEqual(kept, [], story, line: line)
        return isRight
    }
}
