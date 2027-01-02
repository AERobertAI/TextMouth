#if os(macOS)
// The Mac's NSAccessibilityPriorityLevel; the iPhone's is the app's own.
import AppKit
#endif
import Combine
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// "Finished importing …" is said once the book is in the library, never
/// before a duplicate's question is answered and never when the answer is to
/// skip the copy (B69).
///
/// The sentence used to be said as the import ended, before the library
/// asked whether to keep a copy of a book it already held, so a person who
/// then discarded the copy had heard that a book was imported when none was.
/// Both ways of importing one book are tested, a file and text typed in
/// (New from Text), since both end in the same question.
///
/// Also here is what an import says that brings nothing in, that Cancel
/// stops, or that ends while another's alert shows, so no import ends in
/// silence (B85).
///
/// Shared with the iPhone's unit bundle. Each test imports into a library
/// folder of its own in the hosted tests' isolated library, with the
/// library index put back afterwards; a clock that moves a minute at each
/// reading makes every import run long, so the Mac says its end as the
/// iPhone does, and the announcements are recorded, never spoken.
@MainActor
final class ImportFinishedAfterDuplicateTests: XCTestCase {

    /// A ZIP name can fit in UTF-8 and still run past the disk's limit
    /// when decomposed. Keep the archive, name each omission even inside
    /// another archive and retain the order of the readable books.
    func testLongArchiveNamesLeaveOnlyTheirOwnFilesOut() throws {
        let bytes = String(repeating: "b", count: 252) + ".txt"
        let units = String(repeating: "ǖ", count: 84) + ".txt"
        XCTAssertEqual(FileNameLength(of: units).units, 256)
        XCTAssertLessThan(units.utf8.count, 255)
        let inside = try makeTemporaryZip(prefix: "Inner", orderedEntries: [
            TestZIPEntry(units, Data("omitted".utf8)), TestZIPEntry("Third.txt", Data("third".utf8))
        ])
        defer { try? FileManager.default.removeItem(at: inside) }
        let archive = try makeTemporaryZip(prefix: "Outside", orderedEntries: [
            TestZIPEntry("Second.txt", Data("second".utf8)), TestZIPEntry(bytes, Data("too long".utf8)),
            TestZIPEntry("First.txt", Data("first".utf8)), TestZIPEntry("Middle.zip", try Data(contentsOf: inside))
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        let before = try Data(contentsOf: archive)
        let result = try FileImportService.importZip(from: archive, toFolder: folderPath)
        XCTAssertEqual(result.books.map(\.title), ["First", "Second", "Third"])
        XCTAssertEqual(result.failures.map(\.fileName), [bytes, units])
        let report = try XCTUnwrap(result.failureSummary)
        XCTAssertTrue(report.contains(bytes))
        XCTAssertTrue(report.contains(units))
        XCTAssertTrue(result.keepsOriginal)
        XCTAssertEqual(try Data(contentsOf: archive), before)
    }

    /// A name already in a book may be longer in UTF-8 than one
    /// TextMouth would generate. Keep it if the destination accepts it.
    func testAnArchiveKeepsAnExistingNameThatFitsTheDisk() throws {
        let name = String(repeating: "一", count: 90) + ".txt"
        XCTAssertEqual(FileNameLength(of: name).units, 94)
        XCTAssertEqual(name.utf8.count, 274)
        let data = Data("A complete book.".utf8)
        let folder = try makeSandboxDirectory("LongUTF8Name")
        try data.write(to: folder.appendingPathComponent(name))
        let archive = try makeTemporaryZip(prefix: "LongUTF8Name", entries: [name: data])
        defer { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive, toFolder: folderPath)
        XCTAssertTrue(result.failures.isEmpty)
        let book = try XCTUnwrap(result.books.first)
        XCTAssertEqual(book.bookFileURL.lastPathComponent, name)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), data)
    }

    /// An archive of tracks has a different completion path. Neither
    /// after-import deletion nor iPhone Inbox cleanup may take its original.
    func testAnOversizedTrackNameKeepsTheOriginalAndNamesTheLostTrack() throws {
        let name = String(repeating: "t", count: 252) + ".wav"
        let track = ToneWriting.wave([.silence(1)], sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "Tracks", entries: ["One.wav": track, name: track])
        defer { try? FileManager.default.removeItem(at: archive) }
        let imported = try FileImportService.importAudioZipWithReport(from: archive, toFolder: folderPath)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertFalse(imported.holdsAllOfOriginal)
        XCTAssertTrue(imported.notice?.contains(name) == true)
        XCTAssertEqual(imported.book.format, .audio)
    }

    /// A reload has no warning to accept. Never replace the complete
    /// recording with the one track that survived extraction.
    func testAReloadCannotPublishAnArchiveMissingATrackByName() throws {
        let name = String(repeating: "a", count: 252) + ".wav"
        let track = ToneWriting.wave([.silence(1)], sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "ReloadTracks", entries: ["First.wav": track, name: track])
        defer { try? FileManager.default.removeItem(at: archive) }
        let address = try XCTUnwrap(URL(string: "https://example.org/recording.zip"))
        let origin = try WebImportOrigin(source: WebSource(address: address), isReload: true).inArchive(at: [])
        XCTAssertThrowsError(try FileImportService.reloadArchive(
            at: archive, web: origin, toFolder: folderPath, observer: nil
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains(name), error.localizedDescription)
        }
        try assertNoStagedBook(archive.lastPathComponent)
    }

    /// With no track left there is no book to carry the notice. The
    /// failure itself must name the entry that couldn't be unpacked.
    func testAnArchiveWithNoFittingTrackNamesExplainsTheOmission() throws {
        let name = String(repeating: "b", count: 252) + ".wav"
        let track = ToneWriting.wave([.silence(1)], sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "OnlyTrack", entries: [name: track])
        defer { try? FileManager.default.removeItem(at: archive) }
        XCTAssertThrowsError(try FileImportService.importAudioZipWithReport(from: archive, toFolder: folderPath)) { error in
            XCTAssertTrue(error.localizedDescription.contains(name), error.localizedDescription)
        }
        try assertNoStagedBook(archive.lastPathComponent)
    }

    /// A writer can replace a perfectly readable file after the import
    /// computed its checksum. A cut-short book then looks like a duplicate
    /// of a file it never held. Exercise each route through track staging.
    func testAChangedTrackListOrArchiveCannotPublishAnOldChecksum() throws {
        let folder = try makeSandboxDirectory("ChangingTracks")
        let track = folder.appendingPathComponent("One.wav")
        let playlist = folder.appendingPathComponent("Talk.m3u")
        let sheet = folder.appendingPathComponent("Talk.cue")
        let sound = ToneWriting.wave([.silence(1)], sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "ChangingTracks", entries: ["One.wav": sound])
        defer { try? FileManager.default.removeItem(at: archive) }
        try sound.write(to: track)
        try Data("One.wav\n".utf8).write(to: playlist)
        try Data("FILE \"One.wav\" WAVE\n TRACK 01 AUDIO\n INDEX 01 00:00:00\n".utf8).write(to: sheet)

        let cases: [(URL, URL, (URL, String, ImportStepObserver?) throws -> ImportedBook)] = [
            (folder, track, FileImportService.importAudioFolderWithReport),
            (playlist, track, FileImportService.importPlaylistWithReport),
            (playlist, playlist, FileImportService.importPlaylistWithReport),
            (sheet, track, FileImportService.importCueSheetWithReport),
            (sheet, sheet, FileImportService.importCueSheetWithReport),
            (archive, archive, FileImportService.importAudioZipWithReport)
        ]
        for (source, changing, importBook) in cases {
            let label = "\(source.lastPathComponent) while \(changing.lastPathComponent) changes"
            let bytes = try Data(contentsOf: changing)
            var replaced = false
            XCTAssertThrowsError(try importBook(source, folderPath, { step, _ in
                guard step == .copying || step == .extractingArchive else { return }
                try bytes.write(to: changing, options: .atomic)
                replaced = true
            }), label) { error in
                XCTAssertTrue((error as? ImportFailure)?.underlying is OriginalFileChanged, "\(label) got \(error)")
            }
            XCTAssertTrue(replaced, label)
            XCTAssertEqual(try Data(contentsOf: changing), bytes, label)
            try assertNoStagedBook(label)
        }
    }

    /// Touch the file as extraction begins, keeping even a second read
    /// valid. Only the stamp reveals the change.
    private func assertChangeRefused(
        at archive: URL, importing: (@escaping (ZipImportProgress) -> Void) throws -> ZipImportResult
    ) throws {
        let bytes = try Data(contentsOf: archive)
        var changed = false
        XCTAssertThrowsError(try importing { progress in
            guard case .extracting = progress, !changed else { return }
            do {
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: archive.path)
                changed = true
            } catch { XCTFail("Could not update the fixture \(error)") }
        }) { error in
            XCTAssertTrue((error as? ImportFailure)?.underlying is OriginalFileChanged, "\(error)")
        }
        XCTAssertTrue(changed)
        XCTAssertEqual(try Data(contentsOf: archive), bytes)
        try assertNoStagedBook(archive.lastPathComponent)
    }

    /// A ZIP changed after the directory was read could publish its
    /// earlier contents as a complete batch. The source must survive.
    func testAnArchiveChangedDuringExtractionPublishesNoBook() throws {
        let archive = try makeTemporaryZip(prefix: "ChangingBatch", entries: [
            "One.txt": Data("one".utf8), "Two.txt": Data("two".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        try assertChangeRefused(at: archive) { progress in
            try FileImportService.importZip(from: archive, toFolder: folderPath, progress: progress)
        }
    }

    /// A large RAR is read straight from its volumes after the question
    /// about how to import it. Any one of them can still be changing.
    func testALaterVolumeChangedDuringExtractionPublishesNoBook() throws {
        let root = try makeSandboxDirectory("ChangingVolume")
        for part in 1...3 {
            let name = "multivol.part\(part).rar"
            try FileManager.default.copyItem(at: RARSamples.url(name), to: root.appendingPathComponent(name))
        }
        let first = root.appendingPathComponent("multivol.part1.rar")
        let second = root.appendingPathComponent("multivol.part2.rar")
        let archive = try RARArchive(volumes: RARFileVolumes(first: first))
        XCTAssertNotNil(archive.laterFileStamps[second])
        try assertChangeRefused(at: second) { progress in
            try FileImportService.importLargeArchive(archive, from: first, toFolder: folderPath, progress: progress)
        }
    }

    /// An archive can wait at a question between its listing and import.
    /// Even a byte-for-byte replacement is a different original.
    func testACollectionCannotSwitchFilesAfterPlanning() throws {
        let archive = try makeTemporaryZip(prefix: "ChangingPlan", entries: ["One.txt": Data("one".utf8)])
        defer { try? FileManager.default.removeItem(at: archive) }
        let collection = try CollectionArchive(of: archive, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        let bytes = try Data(contentsOf: archive)
        try bytes.write(to: archive, options: .atomic)
        XCTAssertThrowsError(try FileImportService.importCollection(
            collection, chosen: archive, toFolder: folderPath, observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false }
        )) { error in
            XCTAssertTrue(error is OriginalFileChanged, "\(error)")
        }
        try assertNoStagedBook(archive.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: archive), bytes)
    }

    /// Include hidden staging folders as well as published packages.
    private func assertNoStagedBook(_ context: String) throws {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], context)
        }
    }

    /// Compare the same thousand files with and without the new checks. On
    /// GitHub's iPhone they cost 0.05 ms a track, whatever its length.
    func testCheckingAThousandTracksAddsAtMostAFifthOfASecond() throws {
        try TestMachine.skipUnlessGitHubRunner("Compare two passes over one thousand sandbox tracks")
        let root = try makeSandboxDirectory("TrackStampCost")
        let sound = ToneWriting.wave([.silence(0.1)], sampleRate: 8_000)
        let tracks = (1...1_000).map { number in
            let name = "\(number).wav"
            return (path: name, source: root.appendingPathComponent(name, isDirectory: false))
        }
        for track in tracks { try sound.write(to: track.source) }
        let paths = tracks.map(\.path)
        let expected = try FileImportService.folderHash(of: paths, in: root)

        /// The old and new checksums must be identical. Release each
        /// sandbox copy before the next measurement.
        func elapsed(checking: Bool) throws -> TimeInterval {
            let target = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: target) }
            var run = ImportRun(fileName: "Tracks", observer: nil)
            let start = ProcessInfo.processInfo.systemUptime
            let hash = try checking ? run.trackHash(of: paths, in: root) : FileImportService.folderHash(of: paths, in: root)
            try FileImportService.copyTracks(tracks, into: target)
            try run.checkSources()
            let time = ProcessInfo.processInfo.systemUptime - start
            XCTAssertEqual(hash, expected)
            XCTAssertEqual(run.sources.count, checking ? paths.count : 0)
            return time
        }
        // Alternate the two orders. Compare the best of each to reduce
        // noise from unrelated work on the runner.
        var before: [TimeInterval] = [], after: [TimeInterval] = []
        for checkingFirst in [false, true, false, true] {
            if checkingFirst { after.append(try elapsed(checking: true)) }
            before.append(try elapsed(checking: false))
            if !checkingFirst { after.append(try elapsed(checking: true)) }
        }
        let sample = "Before \(before), after \(after)"
        let report = XCTAttachment(string: sample)
        report.lifetime = .keepAlways
        add(report)
        XCTAssertLessThanOrEqual(try XCTUnwrap(after.min()) - (try XCTUnwrap(before.min())), 0.2, sample)
    }

    /// A new import uses an ordinary name in the package and leaves its
    /// source alone. Near misses, including a non-digest, need no rename.
    func testReservedSourceIsStagedUnderAnOrdinaryName() throws {
        let root = try makeSandboxDirectory("reserved-import")
        let source = root.appendingPathComponent("content.md.edited-notes.txt")
        let words = Data("Notes from the first meeting.".utf8)
        try words.write(to: source)
        model.importFiles(urls: [source], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        let book = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(try Data(contentsOf: source), words)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
        XCTAssertEqual(book.bookFileURL.lastPathComponent, "book.txt")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.originalFileName, "book.txt")

        for name in ["transcript.json.edited-a.MP3", "contentIndex.json.edited-a.txt",
                     "bookInfo.json.edited-a.txt", "storeCopy.edited-" + String(repeating: "a", count: 64)] {
            let staged = FileImportService.stagedFileName(for: root.appendingPathComponent(name))
            XCTAssertTrue(PackageFileNames.isPackageContentName(staged), name)
        }
        for name in ["storeCopy.edited-notes.txt", "content.mdx.edited.txt", "my.edited-notes.txt"] {
            XCTAssertEqual(FileImportService.stagedFileName(for: root.appendingPathComponent(name)), name)
        }
        let kindle = root.appendingPathComponent("content.md.mobi")
        XCTAssertEqual(FileImportService.stagedFileName(for: kindle), "book.mobi")
        let typed = try FileImportService.importText(
            "A separate note.", title: "A separate note", author: "",
            fileName: source.lastPathComponent, toFolder: folderPath
        )
        XCTAssertEqual(typed.book.bookFileURL.lastPathComponent, "book.txt")
        for name in ["bookInfo.json.edited-a.epub", "content.md.epub"] {
            let braille = root.appendingPathComponent(name)
            XCTAssertEqual(FileImportService.stagedFileName(for: braille, format: .braille), "book.ebrl")
        }
    }

    /// Loose DAISY imports have their own staging path. The inventory
    /// must include the selected OPF, even with a reserved spelling.
    func testLooseBookKeepsItsEntryUnderTheStagedName() throws {
        let root = try makeSandboxDirectory("reserved-opf")
        let name = "transcript.json.edited-draft.opf"
        var files = DAISYPackageFixtures.packageBook
        let opf = try XCTUnwrap(files.removeValue(forKey: "book.opf"))
        files[name] = opf.replacingOccurrences(of: "book.opf", with: name)
        let folder = try DAISYPackageFixtures.writeFolder(files, named: "Source", in: root)
        let source = folder.appendingPathComponent(name)
        let inventory = try DAISYPackageInventory.make(for: source)
        let staged = try inventory.copyFiles(into: root.appendingPathComponent("Copy"),
                                             namingEntry: FileImportService.stagedFileName(for: source))
        XCTAssertEqual(staged.lastPathComponent, "book.opf")
        XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: staged))
    }

    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into, removed when it ends.
    private let folderPath = "Finished After Duplicate \(UUID().uuidString.prefix(8))"
    /// The poster that was in place, put back when the test ends.
    private var previousPoster: VoiceOverAnnouncer.Poster?
    /// The packages in the library at each post. A replacement changes the
    /// package while keeping both the number of books and the book's ID.
    /// With each, the priority it was posted at.
    private var heard: [(words: String, packages: [String], priority: NSAccessibilityPriorityLevel)] = []
    /// The library model under test, inert: it starts no services, so only
    /// the imports under test run.
    private let model = LibraryViewModel(
        initializeServices: false,
        importProgress: ImportProgress(now: ImportFinishedAfterDuplicateTests.minuteClock())
    )

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.keepOriginal)
        model.library = Library()
        model.closesBriefly(in: self)
        previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { [weak self] announcement, _ in
            guard let self else { return }
            heard.append((announcement.message, model.library.books.map(\.tmbDirectoryName), announcement.priority))
        }
    }

    override func tearDown() async throws {
        // Optional: tear-down also runs when set-up failed partway.
        if let previousPoster { VoiceOverAnnouncer.poster = previousPoster }
        // XCTest keeps every test case, and so this model, until the whole
        // run ends. What an import left to tell is said a moment after its
        // test, when the next test's recorder would take it for its own.
        model.importWordsToTell = ImportWordsToTell()
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - The Book Is In

    /// A new book made from typed text says it finished importing once, with
    /// the book already in the library.
    func testANewBookFromTextSaysItFinishedOnceTheBookIsIn() {
        makeBookFromText("Deck Notes")

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes")])
        XCTAssertEqual(heard.map(\.packages.count), [1], "the book was not in the library when its end was said")
        XCTAssertTrue(model.importDecisions.isEmpty)
    }

    /// A new file says it finished importing once, with the book already in
    /// the library.
    func testANewFileSaysItFinishedOnceTheBookIsIn() throws {
        try importFile("Atlas of Tides")

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Atlas of Tides.txt")])
        XCTAssertEqual(heard.map(\.packages.count), [1], "the book was not in the library when its end was said")
    }

    /// A package is checked before the copy starts. If another import has
    /// since added the same content, the second completion must not say it
    /// finished importing: the library's alert says the book is there.
    func testAPackageSpeaksOnlyAfterTheLibraryAcceptsIt() {
        let book = Book(title: "Rosters", format: .txt, filePath: "/Users/reader/Rosters.txt", md5Hash: "rosters")
        let copy = Book(title: "Copy", format: .txt, filePath: "/Users/reader/Copy.txt", md5Hash: book.md5Hash)
        let opened = OpenedBooks(recordingFor: model)
        model.importProgress.showBook("Rosters.tmb")
        model.completePackageImport(ImportedBook(book: book), openAfterImport: false)
        model.importProgress.showBook("Copy.tmb")
        model.completePackageImport(ImportedBook(book: copy), openAfterImport: true)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Rosters.tmb")])
        XCTAssertEqual(heard.map(\.packages.count), [1])
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertTrue(opened.ids.isEmpty)
        XCTAssertEqual(model.importProgress.state, ImportProgressState())
        assertAlert(says: "“Copy” is already in your library, as “Rosters”.")
    }

    /// Only the question withdrawn by Cancel loses its ability to tell
    /// the count. Declining the other folder normally still tells it.
    func testWithdrawnFolderRestoresOnlyItsOwnArchiveCounts() {
        let library = modelWhoseImportsTakeNoTime()
        library.listenerPlace = { .away }
        for name in ["First", "Second"] {
            let request = name == "First"
                ? ImportRequest(batch: library.importOperationQueue.currentCancellation)
                : ImportRequest()
            let books = [Self.bareBook(name + " A"), Self.bareBook(name + " B")]
            let url = URL(fileURLWithPath: "/Users/reader/\(name).zip")
            library.importProgress.showArchive(url.lastPathComponent)
            library.completeZIPImport(ZipImportResult(books: books, failures: [], skippedDuplicates: 3),
                                      originalURL: url, folderPath: "", request: request)
        }
        library.cancelImports()
        XCTAssertEqual(library.library.books.count, 4)
        XCTAssertTrue(library.answerCurrentImportDecision(.cancel).succeeded)
        library.listenerPlace = { .library }
        library.bringWhatWaitsOnceClosed()
        // Cancel speaks its immediate feedback independently of the
        // deferred outcome, even with a simulated listener away.
        XCTAssertTrue(eventually(within: 10) { self.heard.count >= 2 })
        let end = ImportProgressWording.finished(batch: "First.zip", imported: 2, skippedDuplicates: 3, failed: 0)
        XCTAssertEqual(heard.map(\.words), [
            ImportProgressWording.cancelling(.atNextStep),
            SentenceWording.joined([end, ImportCancelled().localizedDescription])
        ])
    }

    /// A ZIP can finish after a matching book joins the library. Only
    /// additions count in its announcement. With none, the alert suffices.
    func testABatchCountsOnlyBooksTheLibraryAccepted() {
        let archive = URL(fileURLWithPath: "/Users/reader/Rosters.zip")
        let first = Book(title: "One", format: .txt, filePath: "/Users/reader/One.txt", md5Hash: "one")
        let second = Book(title: "Two", format: .txt, filePath: "/Users/reader/Two.txt", md5Hash: "two")
        model.library = Library(books: [first])
        let result = ZipImportResult(books: [first, second], failures: [], skippedDuplicates: 1)
        model.importProgress.showArchive(archive.lastPathComponent)
        model.completeZIPImport(result, originalURL: archive, folderPath: "")
        XCTAssertEqual(heard.map(\.words), [
            ImportProgressWording.finished(batch: archive.lastPathComponent, imported: 1, skippedDuplicates: 2, failed: 0)
        ])
        XCTAssertEqual(heard.map(\.packages.count), [2])

        heard = []
        model.importProgress.showArchive(archive.lastPathComponent)
        model.completeZIPImport(result, originalURL: archive, folderPath: "")
        XCTAssertTrue(heard.isEmpty)
        XCTAssertEqual(model.errorMessage, ImportProgressWording.noNewBooks(in: archive.lastPathComponent, alreadyInLibrary: 3))
    }

    /// A batch joins in one change, in archive order. Every row reserves its ID, but feed items leave their
    /// files available to ordinary books. A refused entry must not reserve its other key (FU68).
    func testTheLibraryPublishesTheAcceptedPartOfAnArchiveOnce() {
        let existing = Self.bareBook("Listed")
        var item = Self.bareBook("Episode")
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode")
        model.library = Library(books: [existing, item])
        let first = Self.bareBook("Episode"), second = Self.bareBook("Tables")
        var sameID = item
        sameID.feedLink = nil
        var sameFile = second
        sameFile.md5Hash = existing.md5Hash
        var repeatedID = first
        repeatedID.md5Hash = second.md5Hash
        let archive = URL(fileURLWithPath: "/Users/reader/Guides.zip")
        let result = ZipImportResult(
            books: [sameID, first, sameFile, repeatedID, second, Self.bareBook("Tables")], failures: []
        )
        var sizes: [Int] = []
        let updates = model.libraryPublisher.dropFirst().sink { sizes.append($0.books.count) }
        defer { updates.cancel() }

        model.completeZIPImport(result, originalURL: archive, folderPath: "")

        XCTAssertEqual(sizes, [4])
        XCTAssertEqual(model.library.books.map(\.id), [existing.id, item.id, first.id, second.id])
    }

    // MARK: - Short Imports

    /// An import that ends at once and adds one book says so on the iPhone,
    /// from an archive as from a file: focus stays where it was, and nothing
    /// else says the book is in. A zipped book said nothing there (B85). The
    /// Mac leaves it to be told once no import is left. On both, an archive
    /// that adds several books asks about a folder for them, and one with a
    /// file that failed has its alert.
    func testAShortImportOfOneBookSaysItsEndOnTheIPhone() {
        let progress = ImportProgress(now: { Date(timeIntervalSince1970: 0) })
        let (one, two) = (Self.bareBook("One"), Self.bareBook("Two"))
        progress.showBook("Rosters.txt")
        progress.end(.book)
        progress.showArchive("Rosters.zip")
        progress.end(.batch(ZipImportResult(books: [one], failures: [], skippedDuplicates: 2)))
        progress.showArchive("Shelf.zip")
        progress.end(.batch(ZipImportResult(books: [one, two], failures: [])))
        progress.showArchive("Damaged.zip")
        let failure = ZipImportFailure(fileName: "Two.docx", message: "Reading its text failed: unreadable")
        progress.end(.batch(ZipImportResult(books: [one], failures: [failure])))

        #if os(iOS)
        let expected = [
            ImportProgressWording.finished(book: "Rosters.txt"),
            ImportProgressWording.finished(batch: "Rosters.zip", imported: 1, skippedDuplicates: 2, failed: 0)
        ]
        #else
        let expected: [String] = []
        #endif
        XCTAssertEqual(heard.map(\.words), expected)
    }

    /// Files that import at once are each told of as they end on the iPhone.
    /// The Mac said nothing at all of them, so nobody heard that a book had
    /// come in (B85). It now says one sentence once no import is left, after
    /// the speech under way: one book by its name, several as a count, since
    /// a hundred files can be chosen at once.
    func testShortImportsAreToldOnceNoneIsLeft() throws {
        let model = modelWhoseImportsTakeNoTime()
        model.observeImportActivity()
        let files = try makeFiles(["Rosters", "Shifts", "Tide Tables"])

        for chosen in [files.prefix(1), files.dropFirst()] {
            model.importFiles(urls: Array(chosen), toFolder: folderPath)
            waitForQueuedImports(in: model)
            XCTAssertTrue(eventually(within: 10) { !model.isImporting }, "the imports never ended")
            waitForWordsAfterAnswers(in: model)
        }

        #if os(iOS)
        let expected = files.map { ImportProgressWording.finished(book: $0.lastPathComponent) }
        #else
        let expected = [ImportProgressWording.finished(book: "Rosters.txt"), "Imported 2 books."]
        #endif
        XCTAssertEqual(heard.map(\.words), expected)
        XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "words cut off others: \(heard.map(\.priority))")
        XCTAssertEqual(model.library.books.count, 3)
    }

    #if os(macOS)
    /// The Mac does not tell of a short import whose book is told of anyway:
    /// in the alert that says what is missing from it, by the reader it
    /// opens in, or by the reading list's own words. Told all the same is
    /// what none of them says: how a talking book's chapters were named, and
    /// that a book came in whose reader Cancel kept from opening.
    func testAShortImportToldOfOtherwiseIsNotToldOfAgain() {
        let model = modelWhoseImportsTakeNoTime()
        let opened = OpenedBooks(recordingFor: model)
        let missing = ExtractionReport(
            container: "this book", chapterCount: 2,
            omissions: [ExtractionOmission(chapterNumber: 2, member: "Two.txt", reason: .missingMember)]
        )

        /// What the import of `name` leaves to tell a listener in the
        /// library, who has pressed OK in the alert, if it raised one.
        func left(
            _ name: String, report: ExtractionReport? = nil, naming: ChapterNamingReport? = nil, request: ImportRequest = ImportRequest()
        ) -> String? {
            // The alert of the one before has closed.
            waitForWordsAfterAnswers(in: model)
            var imported = ImportedBook(book: Self.bareBook(name))
            if let report { imported.report = report }
            imported.chapterNaming = naming
            model.importProgress.showBook("\(name).txt")
            model.completeSingleImportedBook(imported, originalURL: URL(fileURLWithPath: imported.book.filePath), request: request)
            XCTAssertEqual(model.showError, report != nil, "\(name): \(model.errorMessage ?? "no alert")")
            model.showError = false
            return model.importWordsToTell.take(inLibrary: true).announcement
        }

        XCTAssertEqual(left("Rosters"), ImportProgressWording.finished(book: "Rosters.txt"))
        XCTAssertNil(left("Partial", report: missing), "the alert tells of it")
        XCTAssertNil(left("Opened", request: ImportRequest(opensAfterImport: true)), "its reader opens")
        XCTAssertNil(left("Listed", request: ImportRequest(addsToReadingList: true)), "the reading list's words tell of it")

        let named = ChapterNamingReport(named: 2, heard: 3, stopped: nil)
        XCTAssertEqual(left("Lectures", report: missing, naming: named), SentenceWording.joined([
            ImportProgressWording.finished(book: "Lectures.txt"), ImportProgressWording.chapterNaming(named)
        ]))
        let stopped = ImportRequest(opensAfterImport: true)
        stopped.batch.cancel()
        XCTAssertEqual(left("Stopped", request: stopped), ImportProgressWording.finished(book: "Stopped.txt"))
        XCTAssertEqual(model.library.books.count, 6)
        XCTAssertEqual(opened.ids.count, 1)
    }

    /// A listener in another window, such as a reader's, hears neither the
    /// Library window's alert nor its question come up, so each of these
    /// imports ended in silence there (B85). What either says in the library
    /// is told there in words: that a package's book is in the library
    /// already, that a file failed, or something in an archive did, that an
    /// archive held no new book or several, that Cancel stopped it, and that
    /// a book came in, with part of it missing.
    func testAListenerInAnotherWindowIsToldWhatTheLibrarysAlertSays() throws {
        let package = try makePackageOutside("Tide Tables")
        let gone = package.deletingLastPathComponent().appendingPathComponent("Gone.txt")
        let listed = try matchingBook(titled: "Tide Tables", of: package)
        let one = Self.bareBook("One")
        let shelf = [Self.bareBook("Two"), Self.bareBook("Three")]
        let failure = ZipImportFailure(fileName: "Two.docx", message: "Reading its text failed: unreadable")
        var partial = ImportedBook(book: Self.bareBook("Partial"))
        partial.report = ExtractionReport(
            container: "this book", chapterCount: 2,
            omissions: [ExtractionOmission(chapterNumber: 2, member: "Two.txt", reason: .missingMember)]
        )
        let archives = [
            ("Damaged.zip", ZipImportResult(books: [one], failures: [failure])),
            ("Held.zip", ZipImportResult(books: [], failures: [], skippedDuplicates: 2)),
            ("Stopped.zip", ZipImportResult(books: [], failures: [], cancellation: .afterBooks(completed: 1, total: 2))),
            ("Shelf.zip", ZipImportResult(books: shelf, failures: [])),
        ]

        /// What a listener in `place` is told in words of one import of each
        /// kind, also once the question is answered and the alerts are gone.
        func words(in place: ListenerPlace) throws -> String {
            heard = []
            let model = modelWhoseImportsTakeNoTime()
            model.library = Library(books: [listed])
            model.listenerPlace = { place }
            model.openTMBPackage(from: package, opensReader: false)
            model.importFiles(urls: [gone], toFolder: folderPath)
            waitForQueuedImports(in: model)
            for (archive, result) in archives {
                model.importProgress.showArchive(archive)
                model.completeZIPImport(result, originalURL: URL(fileURLWithPath: "/Users/reader/\(archive)"), folderPath: folderPath)
            }
            model.importProgress.showBook("Partial.txt")
            model.completeSingleImportedBook(partial, originalURL: URL(fileURLWithPath: partial.book.filePath))
            waitForWordsAfterAnswers(in: model)

            XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
            for _ in 1...10 where model.showError {
                model.showError = false
                waitForWordsAfterAnswers(in: model)
            }
            XCTAssertFalse(model.showError, "the alerts never ended: \(model.errorMessage ?? "")")
            XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "words cut off others: \(heard.map(\.priority))")
            return SentenceWording.joined(heard.map(\.words))
        }

        XCTAssertEqual(try words(in: .elsewhere), SentenceWording.joined([
            "“Tide Tables” is already in your library.",
            ImportProgressWording.failed("Gone.txt"),
            ImportProgressWording.finished(batch: "Damaged.zip", imported: 1, skippedDuplicates: 0, failed: 1),
            ImportProgressWording.noNewBooks(in: "Held.zip", alreadyInLibrary: 2),
            "Import cancelled after 1 of 2 books.",
            ImportProgressWording.finished(batch: "Shelf.zip", imported: 2, skippedDuplicates: 0, failed: 0),
            ImportProgressWording.finished(book: "Partial.txt")
        ]))
        XCTAssertEqual(try words(in: .library), "", "the alert or the question was told again")
    }

    /// Nor does a question that waits in the Library window, or its alert,
    /// keep an import's end from a listener in another window: it is said
    /// there as it comes, where it would cut off neither (B85).
    func testAnEndIsToldInAnotherWindowWhileTheLibraryAsks() throws {
        try importFile("Rosters")
        try importFile("Rosters")
        model.presentAlert("The drive is full.")
        XCTAssertNotNil(model.importDecisions.current, "the second copy raised no question")
        heard = []

        model.listenerPlace = { .elsewhere }
        try importFile("Shifts")
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Shifts.txt")])

        model.listenerPlace = { .library }
        try importFile("Tide Tables")
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.count, 1, "said over the alert and the question: \(heard.map(\.words))")
    }
    #endif

    // MARK: - A Duplicate Skipped

    /// One selection queues a duplicate, fails on a missing file and adds
    /// another book. Neither says a word over the duplicate's question: the
    /// alert alone tells of the failure, and the book's end waits (B85).
    /// Cancelling the queue withdraws the pending answer.
    func testSeveralFilesKeepTheirOwnEndWhenOneFailsAndAnotherWaits() throws {
        let folder = try makeSandboxDirectory("SeveralImports")
        let first = folder.appendingPathComponent("Rosters.txt")
        let copy = folder.appendingPathComponent("Copy.txt")
        let missing = folder.appendingPathComponent("Missing.txt")
        let other = folder.appendingPathComponent("Shifts.txt")
        try Data("Staff directory".utf8).write(to: first)
        try FileManager.default.copyItem(at: first, to: copy)
        try Data("Shift assignments".utf8).write(to: other)

        model.importFiles(urls: [first, copy, missing, other], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        let question = try XCTUnwrap(model.importDecisions.current)
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: first.lastPathComponent)])
        XCTAssertEqual(heard.map(\.packages.count), [1])
        heard = []

        model.cancelImports()
        XCTAssertTrue(model.importDecisions.isEmpty)
        // A late press on the old question must not post its held sentence.
        model.answerImportDecision(question.id, with: .keepBoth)
        // OK in the alert about the missing file, which the iPhone shows
        // once the question has gone, and waits for before it tells more.
        waitForWordsAfterAnswers(in: model)
        XCTAssertTrue(model.showError && model.errorMessage?.contains(missing.lastPathComponent) == true, "the failure was not told")
        model.showError = false
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), [
            ImportProgressWording.cancelling(.atNextStep),
            "\(ImportProgressWording.finished(book: other.lastPathComponent)) Import cancelled."
        ])
        XCTAssertEqual(model.library.books.count, 2)
    }

    /// A copy of a book the library holds waits for its answer in silence,
    /// and discarding it (Skip) leaves the library as it was, and says
    /// nothing of finishing an import, for text typed in and for a file.
    func testASkippedDuplicateSaysNothing() throws {
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")
        heard = []

        makeBookFromText("Deck Notes")
        XCTAssertEqual(model.importDecisions.waiting.count, 1, "the copy was not asked about")
        try importFile("Atlas of Tides")
        XCTAssertEqual(model.importDecisions.waiting.count, 2, "the file's copy was not asked about")
        XCTAssertTrue(heard.isEmpty, "an import's end was said before its question was answered: \(heard.map(\.words))")

        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        waitForWordsAfterAnswers(in: model)

        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertEqual(model.library.books.count, 2, "a skipped copy joined the library")
        XCTAssertTrue(heard.isEmpty, "a skipped copy said it finished importing: \(heard.map(\.words))")
    }

    /// A save replaces the book's checksum. The original from another
    /// path must still ask before joining the library, and never count as
    /// a file already kept for purposes of deleting the source (FU126).
    func testAnEditedRecordingsOriginalFromAnotherFolderStillAsks() async throws {
        let sources = try makeSandboxDirectory("original-audio")
        let original = sources.appendingPathComponent("Minutes.wav")
        let copy = try makeSandboxDirectory("second-audio").appendingPathComponent("Meeting.wav")
        try ToneWriting.writeWAVE([.silence(3)], to: original, sampleRate: 8_000)
        try FileManager.default.copyItem(at: original, to: copy)
        model.importFiles(urls: [original], toFolder: folderPath)
        await waitForQueuedImports(in: model)
        let first = try XCTUnwrap(model.library.books.first)
        do {
            let session = try await AudioEditSession.open(bookID: first.id, in: model)
            defer { session.close() }
            for end in [2.0, 1.0] {
                try await session.perform(.trimEnd(at: end))
                _ = try await session.save()
            }
        }
        let saved = try XCTUnwrap(model.bookByID(first.id))
        XCTAssertNotEqual(saved.md5Hash, first.md5Hash)
        XCTAssertEqual(saved.audioImportHash, first.md5Hash)
        XCTAssertEqual(try BookInfo.load(from: saved.tmbDirectory).metadata.audioImportHash, first.md5Hash)
        let library = model
        let verified = await OffMainWork.run { library.lookForFile(withChecksum: first.md5Hash) }
        XCTAssertEqual(verified, .none)
        model.importFiles(urls: [copy], toFolder: folderPath)
        await waitForQueuedImports(in: model)
        XCTAssertEqual(model.library.books.count, 1)
        XCTAssertEqual(model.importDecisions.waiting.count, 1)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        await waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(model.bookByID(first.id)?.md5Hash, saved.md5Hash)
        XCTAssertEqual(try FileImportService.md5Hash(of: copy), first.md5Hash)
        // A copy actually held still comes first, even when listed last.
        let exact = first.withID(UUID())
        model.library.books.append(exact)
        XCTAssertEqual(model.duplicateMatch(for: first.withID(UUID()))?.id, exact.id)
    }

    /// Two imports of one archive stay one book on each device until a
    /// track changes. The very first backup after that save must let the
    /// unedited device see the other book too, without a second edit (FU126).
    func testBothDevicesSeeAnEditedCopyOfTheSameArchive() async throws {
        let track = ToneWriting.wave([.silence(3)], sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "Minutes", entries: ["a.wav": track, "b.wav": track])
        defer { try? FileManager.default.removeItem(at: archive) }
        let first = try FileImportService.importAudioZip(from: archive, toFolder: folderPath)
        model.library = Library(books: [first])
        let other = first.withID(UUID())
        // What one merge offers on the receiving device, from the exact
        // content value that the backup makes from the row.
        func offered(_ book: Book, to local: Book) -> [Book] {
            let content = SyncContent(manifest: "copy", of: book)
            let entries = [
                SyncTestFixtures.entry(.book(book.id, .presence), .bool(true), wall: 1),
                SyncTestFixtures.entry(.book(book.id, .content), SyncValueCoding.json(content), wall: 2)
            ]
            return SyncMerge.apply(SyncTestFixtures.registers(entries), to: Library(books: [local]), voices: nil)
                .booksToAdd.map(\.book)
        }
        XCTAssertTrue(offered(first, to: other).isEmpty)
        let editor = try await AudioEditSession.open(bookID: first.id, audioFile: "audio/a.wav", in: model)
        defer { editor.close() }
        try await editor.setPolicyOverride(.keep)
        try await editor.perform(.trimEnd(at: 2))
        let edited = try await editor.save().book
        XCTAssertNotEqual(edited.md5Hash, first.md5Hash)
        XCTAssertEqual(edited.audioImportHash, first.md5Hash)
        let new = try XCTUnwrap(offered(edited, to: other).first)
        XCTAssertEqual(new.id, first.id)
        XCTAssertEqual(new.audioImportHash, first.md5Hash)
        XCTAssertEqual(offered(other, to: edited).map(\.id), [other.id])
        XCTAssertTrue(offered(edited, to: edited.withID(UUID())).isEmpty)
        XCTAssertEqual(model.duplicateMatch(for: other)?.id, first.id)

        // A full undo must not turn the identical archive into two books.
        _ = try await editor.undo()
        let restored = try await editor.save().book
        XCTAssertEqual(restored.md5Hash, first.md5Hash)
        XCTAssertTrue(offered(restored, to: other).isEmpty)
    }

    /// Only a legacy edit without a digest needs to read its track. A
    /// redirected path must never give another file's bytes to the book.
    func testAnOlderTrackWithoutAChecksumStaysInsideItsFolder() throws {
        let folder = try makeSandboxDirectory("older-edit")
        let source = folder.appendingPathComponent("été.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: source, sampleRate: 8_000)
        try ToneWriting.writeWAVE([.silence(1)], to: folder.appendingPathComponent("b.wav"), sampleRate: 8_000)
        let book = try FileImportService.importAudioFolderWithReport(from: folder, toFolder: folderPath).book
        let track = AudioEditedFile(path: "audio/été.wav")
        XCTAssertNotNil(BookFileReading.checksum(of: [track], in: book))
        let link = book.bookFileURL.appendingPathComponent("again.wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertNil(BookFileReading.checksum(of: [.init(path: "audio/again.wav")], in: book))
        XCTAssertNil(BookFileReading.checksum(of: [.init(path: "audio/missing.wav")], in: book))
    }

    /// A save must not read unrelated files after writing the new track.
    /// A cover without permission used to leave an unfinished save here.
    /// Each track contributes once, until its own last edit is undone.
    func testAClosedCoverDoesNotStopASaveOrChangeWhichTracksCount() async throws {
        let folder = try makeSandboxDirectory("Unrelated cover")
        for name in ["a.wav", "b.wav"] {
            try ToneWriting.writeWAVE([.silence(3)], to: folder.appendingPathComponent(name), sampleRate: 8_000)
        }
        let initial = try FileImportService.importAudioFolderWithReport(from: folder, toFolder: folderPath).book
        model.library = Library(books: [initial])
        let cover = initial.bookFileURL.appendingPathComponent("jacket.jpg")
        try Data("cover".utf8).write(to: cover)
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: cover.path)
        defer { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cover.path) }

        // Open only one track at a time, as the listener does.
        func save(_ track: String, undo: Bool = false) async throws -> Book {
            let editor = try await AudioEditSession.open(bookID: initial.id, audioFile: "audio/" + track, in: model)
            defer { editor.close() }
            try await editor.setPolicyOverride(.keep)
            if undo { _ = try await editor.undo() }
            else { try await editor.perform(.trimEnd(at: 2)) }
            return try await editor.save().book
        }
        let one = try await save("a.wav")
        XCTAssertNotEqual(one.md5Hash, initial.md5Hash)
        let two = try await save("b.wav")
        XCTAssertNotEqual(two.md5Hash, one.md5Hash)
        let back = try await save("b.wav", undo: true)
        XCTAssertEqual(back.md5Hash, one.md5Hash)

        // A device receiving an identical edit leaves it out. B269 must
        // not then mistake this row for a pre-0.6.16 archive and split it.
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: cover.path)
        model.lookAtFiles(withChecksums: [back.md5Hash])
        await model.checksumLook?.value
        XCTAssertEqual(model.bookByID(back.id)?.md5Hash, one.md5Hash)
        let restored = try await save("a.wav", undo: true)
        XCTAssertEqual(restored.md5Hash, initial.md5Hash)
    }

    // MARK: - A Duplicate Kept

    /// Add Anyway (Keep Both) says the import finished once, after the copy
    /// has joined the library, and not as the question is asked or as its
    /// sheet closes, which would cut the words off (B85).
    func testAKeptDuplicateSaysItFinishedOnceAfterTheCopyIsIn() throws {
        try importFile("Atlas of Tides")
        heard = []
        try importFile("Atlas of Tides")
        XCTAssertTrue(heard.isEmpty, "an import's end was said before its question was answered")

        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        XCTAssertTrue(heard.isEmpty, "an import's end was said as its question closed")
        waitForWordsAfterAnswers(in: model)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Atlas of Tides.txt")])
        XCTAssertEqual(heard.map(\.packages.count), [2], "the copy was not in the library when its end was said")
        XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "words cut off others: \(heard.map(\.priority))")
    }

    /// While another question follows, the first one's words wait: the next
    /// sheet, read as it opens, would cut them off (B85). Once the last is
    /// answered, the two ends are one sentence.
    func testTwoKeptDuplicatesAreToldOfTogetherAfterTheLastAnswer() throws {
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")
        heard = []
        makeBookFromText("Deck Notes")
        try importFile("Atlas of Tides")

        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        waitForWordsAfterAnswers(in: model)
        XCTAssertTrue(heard.isEmpty, "said over the question that followed: \(heard.map(\.words))")

        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["Imported 2 books."])
        XCTAssertEqual(heard.map(\.packages.count), [4])
    }

    /// Replace Existing keeps the new copy in the old one's place, so it says
    /// the import finished as well, once.
    func testAReplacingDuplicateSaysItFinishedOnceAfterTheReplacement() throws {
        makeBookFromText("Deck Notes")
        heard = []
        makeBookFromText("Deck Notes")
        XCTAssertTrue(heard.isEmpty)

        let decision = try XCTUnwrap(model.importDecisions.current)
        let duplicate = try XCTUnwrap(decision.duplicate)
        XCTAssertNotEqual(duplicate.existing.tmbDirectoryName, duplicate.book.tmbDirectoryName)

        // The old copy is open. Its question must keep its words until the
        // reader closes it and tries again.
        model.openBookIDs = [duplicate.existing.id]
        XCTAssertFalse(model.answerImportDecision(decision.id, with: .replaceExisting).succeeded)
        XCTAssertTrue(heard.isEmpty)
        model.openBookIDs = []
        XCTAssertTrue(model.answerImportDecision(decision.id, with: .replaceExisting).succeeded)
        waitForWordsAfterAnswers(in: model)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes")])
        XCTAssertEqual(heard.map(\.packages), [[duplicate.book.tmbDirectoryName]])
    }

    /// Replace Existing says where it kept the old copy's text, saved in
    /// another editor, and then that the import finished, as one
    /// announcement, which waits for the speech under way (B85). Said one
    /// after the other, the import's end cut the sentence off, so the user
    /// never heard where the earlier text went.
    func testAReplacementsOwnWordsAreNotCutOffByTheImportsEnd() throws {
        makeBookFromText("Deck Notes")
        let existing = try XCTUnwrap(model.library.books.first)
        // Text TextMouth did not write, which the replacement keeps beside
        // the new copy's text (DuplicateReplacementTests).
        try Data("A save made in another editor.".utf8).write(to: MarkdownCacheService.cacheURL(for: existing))
        heard = []
        makeBookFromText("Deck Notes")

        XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
        waitForWordsAfterAnswers(in: model)

        let package = try XCTUnwrap(model.library.books.first).tmbDirectory
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(atPath: package.path).contains(where: TextMouthPaths.isKeptTextCopy),
            "the text saved in another editor was not kept"
        )
        XCTAssertEqual(heard.map(\.words), [SentenceWording.joined([
            DuplicateReplacement.keptTextAnnouncement(title: existing.title),
            ImportProgressWording.finished(book: "Deck Notes")
        ])])
        XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "words cut off others: \(heard.map(\.priority))")
    }

    /// Replace Existing can have two things to say of an audiobook: where
    /// the old copy's text, saved in another editor, was kept, and that the
    /// transcript file beside the new audio was not used. They are one
    /// announcement with the import's end, in that order: said one after the
    /// other, the second cut off the first on the iPhone (B85).
    func testWhatAReplacementOfAnAudiobookKeptIsOneAnnouncement() throws {
        let sources = try makeSandboxDirectory("ReplacedAudio")
        try importAudiobook("Earlier Tide", in: sources)
        let existing = try XCTUnwrap(model.library.books.first)
        // A reader opening the book writes its transcript's text and records
        // it. The save after that is text TextMouth did not write.
        let index = try XCTUnwrap(BookInfo.load(from: existing.tmbDirectory).contentIndex)
        model.updateContentIndex(bookID: existing.id, index: TranscriptTextLoader.load(for: existing, audioIndex: index).index)
        LibraryPersistenceService.flushPendingSave()
        try Data("A save made in another editor.".utf8).write(to: MarkdownCacheService.cacheURL(for: existing))
        // The listener's own edit keeps the old transcript over the new file's.
        guard case .found(var transcript) = TranscriptStore.read(from: existing.tmbDirectory) else {
            return XCTFail("the transcript beside the audio was not attached")
        }
        transcript.editedAt = TranscriptFixtures.date
        try TranscriptStore.write(transcript, into: existing.tmbDirectory)
        // Cancel, first, leaves the new file's transcript in no book, as the iPhone is told (B281).
        var leftOut: [String] = []
        model.companionsLeftOut = { source, withItsBook in leftOut.append("\(source.lastPathComponent) \(withItsBook)") }
        try importAudiobook("Tide", in: sources)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        XCTAssertEqual(leftOut, ["Tide.wav true"])
        try importAudiobook("Tide", in: sources)
        heard = []

        XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
        XCTAssertEqual(leftOut, ["Tide.wav true", "Tide.wav false"])
        waitForWordsAfterAnswers(in: model)

        let package = try XCTUnwrap(model.library.books.first).tmbDirectory
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(atPath: package.path).contains(where: TextMouthPaths.isKeptTextCopy),
            "the text saved in another editor was not kept"
        )
        XCTAssertEqual(heard.map(\.words), [SentenceWording.joined([
            DuplicateReplacement.keptTextAnnouncement(title: existing.title),
            TranscriptionWording.broughtTranscriptNotUsed(fileName: "Tide.vtt"),
            ImportProgressWording.finished(book: "Tide.wav")
        ])])
        XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "words cut off others: \(heard.map(\.priority))")
    }

    /// Replace Existing keeps the listener's own transcript over the one in an archive of the recording. Only in
    /// the archive can the listener choose that one, so it stays, and that is said, whatever becomes of originals (B284).
    /// Where the archive's transcript is the one that comes in, nothing is left out, and it goes.
    func testReplacingKeepsTheArchiveWhoseTranscriptWasNotUsed() throws {
        let track = try makeSandboxDirectory("ReplacedFromAnArchive").appendingPathComponent("Tide.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: track, sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "Tide", entries: [
            "Tide.wav": try Data(contentsOf: track), "Tide.vtt": Data("WEBVTT\n\n00:00.000 --> 00:00.800\nThe slip is clear.\n".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        model.importFiles(urls: [archive], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        useAfterImportingBehavior(.deleteAfterImport)
        for editedAt in [TranscriptFixtures.date, nil] {
            let existing = try XCTUnwrap(model.library.books.first)
            guard case .found(var transcript) = TranscriptStore.read(from: existing.tmbDirectory) else {
                return XCTFail("the transcript in the archive was not attached")
            }
            transcript.editedAt = editedAt
            try TranscriptStore.write(transcript, into: existing.tmbDirectory)
            model.importFiles(urls: [archive], toFolder: folderPath)
            waitForQueuedImports(in: self.model)
            heard = []
            XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
            waitForWordsAfterAnswers(in: model)

            let stays = editedAt != nil
            XCTAssertEqual(FileManager.default.fileExists(atPath: archive.path), stays)
            let words = heard.map(\.words).joined(separator: " ")
            XCTAssertEqual(words.contains(TranscriptionWording.broughtTranscriptNotUsed(fileName: "Tide.vtt")), stays, words)
            XCTAssertEqual(words.contains(ZipImportResult.originalKeptSentence), stays, words)
        }
    }

    /// Put stand-in bytes where the converter or editor kept originals.
    /// No decoder needs to open these files.
    @discardableResult
    private func original(_ bytes: String, in book: Book, at path: String) throws -> URL {
        let url = book.tmbDirectory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Answer a real duplicate question with sync on so Replace Existing
    /// carries the old package's pointer to the newly imported book.
    private func replace(_ old: Book, with copy: Book) async throws {
        XCTAssertFalse(model.addBookCheckingDuplicate(copy))
        let question = try XCTUnwrap(model.importDecisions.current)
        XCTAssertEqual(question.duplicate?.existing.id, old.id)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let answer = await model.answerImportDecisionOffMain(question.id, with: .replaceExisting)
        XCTAssertTrue(answer.succeeded, answer.failureMessage ?? "")
    }

    /// A file with another extension after content.md can be the whole
    /// book. No other change can trigger the second backup here (B141).
    func testReplacingContentMarkdownNamedSourceReachesAnotherDevice() async throws {
        try await checkContentMarkdownReplacement(racingRevision: false)
    }

    /// An update to the old name can come between Replace Existing and
    /// the first upload. Both devices must then open the replacement.
    func testReplacingAnOlderImportKeepsAConcurrentRevisionSeparately() async throws {
        try await checkContentMarkdownReplacement(racingRevision: true)
    }

    /// Exercise the real duplicate decision on a new import and on a
    /// package whose original file and record still use the 0.6.10 name.
    private func checkContentMarkdownReplacement(racingRevision: Bool) async throws {
        let sandbox = try makeSandboxDirectory("replace-content-md")
        let source = sandbox.appendingPathComponent("content.md.edited.txt")
        let first = Data("The meeting opens at ten.".utf8)
        let revised = Data("The meeting opens at eleven in room four.".utf8)
        try first.write(to: source)
        var old = try FileImportService.importFile(from: source, toFolder: folderPath)
        if racingRevision {
            let file = old.tmbDirectory.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.moveItem(at: old.bookFileURL, to: file)
            old.filePath = file.path
            try old.makeBookInfo().saveRecord(to: old.tmbDirectory)
        }
        model.library = Library(books: [old])
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("Drive"))
        let folder = SyncFolder(root: drive.root, access: drive)
        let backup = StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("Staging"))
        let prior = try backup.back(up: old.tmbDirectory, bookID: old.id, source: old.bookFileURL.lastPathComponent)
        try backup.markUploaded(package: old.tmbDirectory, bookID: old.id, result: prior)
        let other = sandbox.appendingPathComponent("Other.tmb")
        try FileManager.default.copyItem(at: old.tmbDirectory, to: other)

        // The path still matches even though the checksum has changed.
        try revised.write(to: source)
        let copy = try FileImportService.importFile(from: source, toFolder: folderPath)
        XCTAssertNotEqual(copy.md5Hash, old.md5Hash)
        try await replace(old, with: copy)
        let book = try XCTUnwrap(model.bookByID(old.id))
        let name = book.bookFileURL.lastPathComponent
        XCTAssertEqual(name, "book.txt")
        XCTAssertEqual(try Data(contentsOf: source), revised)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.originalFileName, name)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), revised)
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.manifest, prior.manifestName)
        XCTAssertEqual(StoreBackup.look(at: book.tmbDirectory, bookID: book.id, storeID: backup.storeID,
                                        recorded: prior.manifestName, held: prior.manifestName, source: name), .changed)

        let fetch = StoreFetch(folder: folder, storeID: backup.storeID, staging: backup.staging)
        if racingRevision {
            let carried = try XCTUnwrap(StoreFetch.pointer(in: book.tmbDirectory))
            XCTAssertFalse(carried.files.contains { $0.path == source.lastPathComponent })
            let concurrent = Data("The meeting has been postponed.".utf8)
            let file = other.appendingPathComponent(source.lastPathComponent)
            try concurrent.write(to: file)
            let peer = try backup.back(up: other, bookID: book.id, source: source.lastPathComponent)
            try backup.markUploaded(package: other, bookID: book.id, result: peer)
            let outcome = try await fetch.update(package: book.tmbDirectory, to: peer.manifestName, takesDerivedText: false)
            let content = SyncContent(manifest: peer.manifestName, format: old.format, dateAdded: old.dateAdded, md5Hash: old.md5Hash)
            model.syncDidUpdateContent(bookID: book.id, content: content, outcome: outcome)
            XCTAssertEqual(model.bookByID(book.id)?.bookFileURL.lastPathComponent, name)
            XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash)
            let kept = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: file))
            XCTAssertEqual(try Data(contentsOf: book.tmbDirectory.appendingPathComponent(kept)), concurrent)
            XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.appendingPathComponent(source.lastPathComponent).path))
        }

        // Check the blob and the other device's copy, not just the scan.
        let next = try backup.back(up: book.tmbDirectory, bookID: book.id, source: name)
        XCTAssertNotEqual(next.manifestName, prior.manifestName)
        XCTAssertFalse(next.manifest.files.contains { $0.path == source.lastPathComponent || PackageFileNames.isKeptDownload($0.path) })
        let entry = try XCTUnwrap(next.manifest.files.first { $0.path == name })
        XCTAssertEqual(try Data(contentsOf: folder.bookFolder(book.id).appendingPathComponent(entry.blob)), revised)
        let update = try await fetch.update(package: other, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(update.changedContent)
        XCTAssertEqual(update.contentPath, name)
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent(name)), revised)
    }

    /// Remove Download leaves the originals here. Replace Existing can
    /// use them without fetching the old book, and the next backup must
    /// send the new bytes even at the same path, size and date (FU76).
    func testReplaceAfterRemoveDownloadReachesAnotherDevice() async throws {
        let sandbox = try makeSandboxDirectory("replace-removed")
        let source = sandbox.appendingPathComponent("Departures.txt")
        let first = Data("The train leaves at four.".utf8)
        let revised = Data("The train leaves at five.".utf8)
        try first.write(to: source)
        let old = try FileImportService.importFileWithReport(from: source, toFolder: folderPath).book
        model.library = Library(books: [old])
        let kept = ImportAudioConverter.keptOriginalsFolderName + "/Disc/01.flac"
        try original("kept bytes", in: old, at: kept)
        let manager = FileManager.default
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: old.filePath)

        // All devices start with the same package and recorded manifest.
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("Drive"))
        let folder = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let staging = sandbox.appendingPathComponent("Staging")
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
        let prior = try backup.back(up: old.tmbDirectory, bookID: old.id)
        try backup.markUploaded(package: old.tmbDirectory, bookID: old.id, result: prior)
        let other = sandbox.appendingPathComponent("Other.tmb")
        try manager.copyItem(at: old.tmbDirectory, to: other)
        let removal = StoreRemoval(folder: folder, storeID: storeID, staging: staging)
        _ = try await removal.removeDownload(of: old.tmbDirectory, bookID: old.id, mayDownload: true)
        XCTAssertFalse(manager.fileExists(atPath: old.filePath))
        XCTAssertTrue(StoreFetch.isMissingFiles(old.tmbDirectory))
        XCTAssertThrowsError(try backup.back(up: old.tmbDirectory, bookID: old.id)) { error in
            XCTAssertTrue(error is StoreBackup.FilesAreAway)
        }
        let removedElsewhere = sandbox.appendingPathComponent("Removed.tmb")
        try manager.copyItem(at: old.tmbDirectory, to: removedElsewhere)

        // Import a revision from the same source and answer the question
        // through the shared Mac and iPhone path.
        try revised.write(to: source)
        let copy = try FileImportService.importFileWithReport(from: source, toFolder: folderPath).book
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: copy.filePath)
        try await replace(old, with: copy)
        let book = try XCTUnwrap(model.bookByID(old.id))
        XCTAssertFalse(manager.fileExists(atPath: old.tmbDirectory.path))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), revised)
        XCTAssertEqual(try Data(contentsOf: book.tmbDirectory.appendingPathComponent(kept)), Data("kept bytes".utf8))
        XCTAssertFalse(StoreFetch.isMissingFiles(book.tmbDirectory))
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.manifest, prior.manifestName)
        XCTAssertEqual(StoreBackup.look(at: book.tmbDirectory, bookID: book.id, storeID: storeID,
                                        recorded: prior.manifestName, held: prior.manifestName), .changed)

        // The old blob stays in the store. Only the new manifest names
        // the revised bytes, and the other device takes that version.
        let next = try backup.back(up: book.tmbDirectory, bookID: book.id)
        XCTAssertNotEqual(next.manifestName, prior.manifestName)
        XCTAssertTrue(next.manifest.files.contains { $0.path == kept })
        try backup.markUploaded(package: book.tmbDirectory, bookID: book.id, result: next)
        let previous = try XCTUnwrap(prior.manifest.files.first { $0.role == "content" })
        let stored = folder.bookFolder(book.id).appendingPathComponent(previous.blob)
        XCTAssertEqual(try Data(contentsOf: stored), first)
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: staging)
        let update = try await fetch.update(package: other, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(update.changedPaths, [previous.path])
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent(previous.path)), revised)
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent(kept)), Data("kept bytes".utf8))
        XCTAssertEqual(StoreFetch.pointer(in: other)?.manifest, next.manifestName)

        // A device that also removed its download takes the new manifest
        // now and gets only the new source when it asks for the book.
        _ = try await fetch.update(package: removedElsewhere, to: next.manifestName, takesDerivedText: false)
        let pending = try XCTUnwrap(StoreFetch.pointer(in: removedElsewhere))
        XCTAssertEqual(pending.manifest, next.manifestName)
        XCTAssertEqual(pending.files.filter { !$0.onThisDevice }.map(\.path), [previous.path])
        let sourceThere = removedElsewhere.appendingPathComponent(previous.path)
        XCTAssertFalse(manager.fileExists(atPath: sourceThere.path))
        let fetched = try await fetch.fetch(package: removedElsewhere)
        XCTAssertEqual(fetched, previous.path)
        XCTAssertEqual(try Data(contentsOf: sourceThere), revised)
        XCTAssertEqual(try Data(contentsOf: removedElsewhere.appendingPathComponent(kept)), Data("kept bytes".utf8))
        XCTAssertFalse(StoreFetch.isMissingFiles(removedElsewhere))
    }

    /// A download can bring the first cut before the listener opens the
    /// reader. Saving a second cut must count both for a late place, and
    /// only the second for a bookmark already in the shorter file (B213).
    func testAnotherEditBeforeOpeningTheReaderFollowsBothCuts() async throws {
        let folder = try makeSandboxDirectory("two-cuts")
        for name in ["a.wav", "b.wav"] {
            try ToneWriting.writeWAVE([.silence(10)], to: folder.appendingPathComponent(name), sampleRate: 8_000)
        }
        let original = try FileImportService.importAudioFolderWithReport(from: folder, toFolder: folderPath).book
        model.library = Library(books: [original])
        let editor = try await AudioEditSession.open(bookID: original.id, audioFile: "audio/a.wav", in: model)
        defer { editor.close() }
        try await editor.setPolicyOverride(.keep)
        try await editor.perform(.trimStart(to: 1))
        var shorter = try await editor.save().book

        // Both listeners stopped seven seconds into the file each had.
        var late = ReadingPosition(characterOffset: 70)
        late.audioPlace = .init(file: .init(book: original.md5Hash, track: "a.wav"), at: late.place)
        var first = Bookmark(number: 1, chapterIndex: 0, characterOffset: 70)
        first.audioPlace = late.audioPlace
        var second = Bookmark(number: 2, chapterIndex: 0, characterOffset: 70)
        second.audioPlace = try XCTUnwrap(AudioEditHistoryStore.edition(of: shorter)?.mark(at: second.place))
        XCTAssertNotEqual(first.audioPlace, second.audioPlace)
        shorter.readingPosition = late
        shorter.bookmarks = [first, second]
        model.library = Library(books: [shorter])

        try await editor.perform(.trimStart(to: 2))
        let edited = try await editor.save().book
        XCTAssertEqual(edited.readingPosition?.characterOffset, 40)
        XCTAssertEqual(edited.readingPosition?.lastUpdated, late.dateOnceMoved)
        XCTAssertEqual(edited.bookmarks.map(\.characterOffset), [40, 50])
        let edition = try XCTUnwrap(AudioEditHistoryStore.edition(of: edited))
        XCTAssertEqual(edited.readingPosition?.audioPlace, edition.moved(try XCTUnwrap(late.audioPlace)))
        for bookmark in edited.bookmarks {
            XCTAssertEqual(bookmark.audioPlace, edition.mark(at: bookmark.place))
        }
    }

    /// Neither an edit nor a sync can replace the recording under an open
    /// reader. On reopening after each one the next save must name the
    /// render that is actually playing, or a peer applies the cut twice (B213).
    func testNextListeningNamesTheEditedTrackHereAndAfterSync() async throws {
        let root = try makeSandboxDirectory("listening-after-sync")
        let folder = root.appendingPathComponent("Talks")
        for name in ["a.wav", "b.wav"] {
            try ToneWriting.writeWAVE([.silence(3)], to: folder.appendingPathComponent(name), sampleRate: 8_000)
        }
        let original = try FileImportService.importAudioFolderWithReport(from: folder, toFolder: folderPath).book
        model.library = Library(books: [original])
        let drive = SyncTestDrive(root: root.appendingPathComponent("Drive"))
        let store = SyncFolder(root: drive.root, access: drive)
        let backup = StoreBackup(folder: store, storeID: UUID(), staging: root.appendingPathComponent("Staging"))
        let first = try backup.back(up: original.tmbDirectory, bookID: original.id)
        try backup.markUploaded(package: original.tmbDirectory, bookID: original.id, result: first)
        var peer = original
        peer.tmbDirectoryName = "Other.tmb"
        peer.nameFile(in: peer.tmbDirectory)
        try FileManager.default.copyItem(at: original.tmbDirectory, to: peer.tmbDirectory)

        // Read and save through the same opening path as the listener.
        func listen(in book: Book, at offset: Int) async throws -> AudioEditPlaces.Mark {
            let reader = stoppedAudioReader(for: book, in: model)
            defer { reader.close() }
            let loaded = await eventually(timeout: 10) { !reader.isLoading }
            XCTAssertTrue(loaded)
            XCTAssertTrue(model.isBookBusyForSync(book.id))
            XCTAssertTrue(model.audioEditActivity.isOpenInReader(book.id))
            reader.currentCharacterOffset = offset
            reader.savePosition()
            let mark = try XCTUnwrap(model.bookByID(book.id)?.readingPosition?.audioPlace)
            XCTAssertEqual(mark.at, .init(chapter: 0, offset: offset))
            XCTAssertEqual(mark.file.track, "a.wav")
            return mark
        }
        let previous = try await listen(in: original, at: 17)
        XCTAssertNil(previous.file.render)
        do {
            let editor = try await AudioEditSession.open(bookID: original.id, audioFile: "audio/a.wav", in: model)
            defer { editor.close() }
            try await editor.perform(.trimStart(to: 1))
            _ = try await editor.save()
        }
        let edited = try XCTUnwrap(model.bookByID(original.id))
        let local = try await listen(in: edited, at: 12)
        XCTAssertEqual(local.file.render, try FileDigest.sha256(of: edited.bookFileURL.appendingPathComponent("a.wav")))
        let version = try backup.back(up: edited.tmbDirectory, bookID: edited.id)
        // A corrected local row is evidence only for the backed-up edit.
        // The previous version's pointer still names the uncut sound.
        let legacy = SyncContent(manifest: version.manifestName, of: original)
        XCTAssertFalse(StoreBackup.needsAudioCorrection(legacy, of: edited, held: legacy.manifest, storeID: backup.storeID))
        try backup.markUploaded(package: edited.tmbDirectory, bookID: edited.id, result: version)
        XCTAssertTrue(StoreBackup.needsAudioCorrection(legacy, of: edited, held: legacy.manifest, storeID: backup.storeID))
        XCTAssertFalse(StoreBackup.needsAudioCorrection(legacy, of: edited, held: first.manifestName, storeID: backup.storeID))

        // The other device still has the old track open. The download
        // waits for the close, just as SyncCenter.mayReplaceFiles requires.
        LibraryPersistenceService.flushPendingSave()
        model.library = Library(books: [peer])
        let before = try await listen(in: peer, at: 19)
        XCTAssertEqual(before.file, previous.file)
        XCTAssertFalse(model.isBookBusyForSync(peer.id))
        let fetch = StoreFetch(folder: store, storeID: backup.storeID, staging: backup.staging)
        let outcome = try await fetch.update(package: peer.tmbDirectory, to: version.manifestName, takesDerivedText: true)
        XCTAssertTrue(outcome.changedContent)
        let incoming = SyncContent(manifest: version.manifestName, of: edited)
        // A stop here leaves the old library row beside a completed download.
        // The fetch doesn't repeat its change, so the row must be checked.
        let replay = try await fetch.update(
            package: peer.tmbDirectory, to: version.manifestName, takesDerivedText: true, source: peer.fileInPackage
        )
        XCTAssertFalse(replay.changedContent)
        let behind = await SyncCenter.isBehind(peer, incoming)
        XCTAssertTrue(behind)
        model.syncDidUpdateContent(bookID: peer.id, content: incoming, outcome: outcome)
        let received = try await listen(in: XCTUnwrap(model.bookByID(peer.id)), at: 14)
        XCTAssertEqual(received.file, local.file)
        XCTAssertEqual(try AudioEditHistoryStore.edition(of: XCTUnwrap(model.bookByID(peer.id)))?.moved(received), received)

        // A local change after the download must never get its checksum.
        try ToneWriting.writeWAVE([.silence(1)], to: peer.bookFileURL.appendingPathComponent("b.wav"), sampleRate: 8_000)
        let changed = await SyncCenter.isBehind(peer, incoming)
        XCTAssertFalse(changed)
    }

    /// The old package really goes away after the answer. All three
    /// original export choices must still point at the retained bytes.
    func testReplacementKeepsOriginalAudioWithoutItsHistory() throws {
        let sources = try makeSandboxDirectory("kept-audio")
        try importAudiobook("Side one", in: sources)
        let old = try XCTUnwrap(model.library.books.first)
        let folder = ImportAudioConverter.keptOriginalsFolderName
        let edited = AudioEditPackage.originalFile(forAudioFile: "Side one.wav")
        try original("track", in: old, at: folder + "/Disc/01.wv")
        try original("correction", in: old, at: folder + "/Disc/01.wvc")
        try original("before editing", in: old, at: edited)
        try original("take", in: old, at: BookOrigin.originalTakeFileName)
        try original("history", in: old, at: AudioEditPackage.folderName + "/" + AudioEditPackage.historyFileName)
        try importAudiobook("Side two", in: sources)
        heard = []
        XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
        waitForWordsAfterAnswers(in: model)

        let replacement = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(replacement.id, old.id)
        XCTAssertNotEqual(replacement.tmbDirectory, old.tmbDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.tmbDirectory.path))
        let offer = BookExportService.offer(for: replacement)
        XCTAssertEqual(offer.item(.originalFile)?.files.map(\.path), ["Disc/01.wv", "Disc/01.wvc"])
        XCTAssertNotNil(offer.item(.originalAudio))
        XCTAssertNotNil(offer.item(.originalRecording))
        XCTAssertFalse(FileManager.default.fileExists(atPath: AudioEditPackage.historyURL(in: replacement.tmbDirectory).path))
        for (path, bytes) in [(folder + "/Disc/01.wv", "track"), (folder + "/Disc/01.wvc", "correction"),
                              (edited, "before editing"), (BookOrigin.originalTakeFileName, "take")] {
            XCTAssertEqual(try Data(contentsOf: replacement.tmbDirectory.appendingPathComponent(path)), Data(bytes.utf8), path)
        }
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Side two.wav")])
    }

    /// Same path and size do not establish equality. A failed commit
    /// must leave each package exactly its own original.
    func testOriginalCollisionsCloudRefusalAndUndo() throws {
        /// Give the duplicate check two real packages with identical
        /// audio. Waiting for two imports timed out on the simulator
        /// before this test could check the originals.
        func audioPackage(_ title: String) throws -> Book {
            let name = title + ".tmb"
            let package = TextMouthPaths.tmbPath(folderPath: folderPath, tmbName: name)
            let audio = package.appendingPathComponent(title + ".wav")
            try ToneWriting.writeWAVE([.silence(1)], to: audio, sampleRate: 8_000)
            let book = Book(title: title, format: .audio, filePath: audio.path,
                            md5Hash: try FileImportService.md5Hash(of: audio), folderPath: folderPath, tmbDirectoryName: name)
            try book.saveBookInfoThrowing()
            return book
        }
        let first = try audioPackage("First")
        let second = try audioPackage("Second")
        XCTAssertTrue(model.addBookCheckingDuplicate(first))
        XCTAssertFalse(model.addBookCheckingDuplicate(second))
        let question = try XCTUnwrap(model.importDecisions.current?.duplicate)
        let old = question.existing
        let copy = question.book
        XCTAssertEqual(old.id, first.id)
        XCTAssertEqual(copy.id, second.id)
        let path = ImportAudioConverter.keptOriginalsFolderName + "/Disc/01.flac"
        let before = try original("first", in: old, at: path)
        let after = try original("first", in: copy, at: path)
        let cloud = MaintenanceFileAccess(isDataless: { $0.lastPathComponent == "01.flac" })
        XCTAssertThrowsError(try DuplicateReplacement.prepare(replacing: old, with: copy, access: cloud)) { error in
            XCTAssertEqual(error as? DuplicateReplacement.Refusal, .filesInCloud(title: old.title))
        }
        /// The originals kept in `package`, where they really are: a listing
        /// names the Mac's temporary folder "/private/var", and the path of
        /// the package "/var".
        func originals(in package: URL) -> [URL] {
            ImportAudioConverter.keptOriginals(inPackage: package).map { $0.resolvingSymlinksInPath() }
        }
        let same = try DuplicateReplacement.prepare(replacing: old, with: copy)
        XCTAssertEqual(originals(in: same.movedTo), [after.resolvingSymlinksInPath()])
        same.undo()

        try Data("other".utf8).write(to: after)
        let both = try DuplicateReplacement.prepare(replacing: old, with: copy)
        let files = ImportAudioConverter.keptOriginals(inPackage: both.movedTo)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(try Set(files.map { try Data(contentsOf: $0) }), [Data("first".utf8), Data("other".utf8)])
        both.undo()
        XCTAssertEqual(originals(in: copy.tmbDirectory), [after.resolvingSymlinksInPath()])
        XCTAssertEqual(try Data(contentsOf: before), Data("first".utf8))
        XCTAssertEqual(try Data(contentsOf: after), Data("other".utf8))

        // A second independent recording cannot use the same take slot.
        let oldTake = try original("take A", in: old, at: BookOrigin.originalTakeFileName)
        let newTake = try original("take B", in: copy, at: BookOrigin.originalTakeFileName)
        XCTAssertThrowsError(try DuplicateReplacement.prepare(replacing: old, with: copy)) { error in
            XCTAssertEqual(error as? DuplicateReplacement.Refusal, .differentTakes(title: old.title))
        }
        XCTAssertEqual(
            model.answerCurrentImportDecision(.replaceExisting),
            .failure("The two copies of “\(old.title)” have different original takes. Choose Keep Both to keep both books.")
        )
        XCTAssertEqual(model.importDecisions.current?.duplicate?.book.id, copy.id, "Keep Both must still be offered")
        XCTAssertEqual(try Data(contentsOf: oldTake), Data("take A".utf8))
        XCTAssertEqual(try Data(contentsOf: newTake), Data("take B".utf8))
    }

    // MARK: - What the Import Held

    /// A chapter report belongs to the pending copy. Give a small text
    /// package a report so the test needs no audio or speech recognizer.
    func testChapterNamingWaitsForTheAnswerAndIsLostOnSkip() throws {
        let source = URL(fileURLWithPath: "/Users/reader/Lectures.zip")
        let report = ChapterNamingReport(named: 2, heard: 3, stopped: nil)
        let original = try FileImportService.importText(
            "Lectures", title: "Original", author: "", fileName: "Original.txt", toFolder: folderPath
        )
        model.library = Library(books: [original.book])
        // Replacing first leaves one existing copy for Keep Both to find.
        for answer in [ImportDecisionAnswer.cancel, .replaceExisting, .keepBoth] {
            var copy = try FileImportService.importText(
                "Lectures", title: "Lectures", author: "", fileName: "Lectures.txt", toFolder: folderPath
            )
            copy.chapterNaming = report
            model.importProgress.showBook(source.lastPathComponent)
            model.completeSingleImportedBook(copy, originalURL: source)
            XCTAssertTrue(heard.isEmpty)
            XCTAssertTrue(model.answerCurrentImportDecision(answer).succeeded)
            waitForWordsAfterAnswers(in: model)
            if answer == .cancel {
                XCTAssertTrue(heard.isEmpty)
                continue
            }
            XCTAssertEqual(heard.map(\.words), [SentenceWording.joined([
                ImportProgressWording.finished(book: source.lastPathComponent),
                ImportProgressWording.chapterNaming(report)
            ])])
            XCTAssertEqual(heard.map(\.packages), [model.library.books.map(\.tmbDirectoryName)])
            XCTAssertEqual(model.library.books.count, answer == .keepBoth ? 2 : 1)
            heard = []
        }
    }

    /// An import's end is handed over instead of said, and clears the
    /// overlay. Only one book's may be told with others as a count of books:
    /// an archive's end keeps its own count, and a talking book's says how
    /// its chapters were named.
    func testEndingAnImportHandsOverItsWordsInsteadOfSayingThem() throws {
        let progress = model.importProgress
        let (one, two) = (Self.bareBook("One"), Self.bareBook("Two"))

        /// What the end of an archive's import, which ended as `ending`,
        /// hands over.
        func words(_ ending: ImportProgress.Ending, chapterNaming: ChapterNamingReport? = nil) -> ImportEndWords? {
            progress.showArchive("Harbour Talks.zip")
            defer { XCTAssertEqual(progress.state, ImportProgressState(), "the overlay still shows the import") }
            return progress.endHoldingAnnouncement(ending, chapterNaming: chapterNaming)
        }

        XCTAssertEqual(words(.book)?.sentence, ImportProgressWording.finished(book: "Harbour Talks.zip"))
        XCTAssertEqual(words(.book)?.isOneBook, true)
        XCTAssertEqual(words(.book, chapterNaming: ChapterNamingReport(named: 2, heard: 3, stopped: nil))?.isOneBook, false)
        XCTAssertEqual(words(.batch(ZipImportResult(books: [one], failures: [])))?.isOneBook, true)
        XCTAssertEqual(words(.batch(ZipImportResult(books: [one, two], failures: [])))?.isOneBook, false)
        let partial = try XCTUnwrap(words(.batch(ZipImportResult(books: [one], failures: [], skippedDuplicates: 2))))
        let single = try XCTUnwrap(words(.book))
        XCTAssertEqual([partial, single].announcement, SentenceWording.joined([partial.sentence, single.sentence]))
        XCTAssertTrue(heard.isEmpty, "handing over the words said them: \(heard.map(\.words))")
    }

    // MARK: - After Cancel

    /// On the iPhone, Cancel can stop a file that is still being copied, so
    /// no import began, and none ends to clear the progress. It went on
    /// cancelling, and Cancel pressed while a later file was copied said
    /// nothing (B85). Each press is now heard, and leaves nothing shown. Once
    /// the progress card has gone, it is said that the import was cancelled.
    func testCancelBeforeAnyImportBeganIsHeardEachTime() {
        model.cancelImports()
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "still cancelling with nothing to cancel")
        model.cancelImports()

        let words = ImportProgressWording.cancelling(.atNextStep)
        XCTAssertEqual(heard.map(\.words), [words, words])
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), [words, words, "Import cancelled."])
    }

    /// "Cancelling now..." was the last word of an import of one file that
    /// Cancel stopped (B85). It now says that it was cancelled, after the
    /// speech under way, and once: the file chosen with it never starts.
    func testAnImportThatCancelStoppedSaysSoOnce() throws {
        let model = self.model
        whenAnImportBegins(.copying) {
            DispatchQueue.main.sync { model.cancelImports() }
            // As a reader that checks for Cancel stops.
            try ImportCancellation.throwIfCancelled()
        }

        model.importFiles(urls: try makeFiles(["Rosters", "Shifts"]), toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        waitForWordsAfterAnswers(in: model)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.cancelling(.afterThisBook), "Import cancelled."])
        XCTAssertTrue(Self.waitsForSpeechUnderWay(try XCTUnwrap(heard.last).priority), "it cuts off the press's words")
        XCTAssertTrue(model.library.books.isEmpty, "imported: \(model.library.books.map(\.title))")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
    }

    /// Cancel's hint says that it stops the waiting imports too, but only
    /// ZIP archives stopped: the files chosen together with the one cancelled
    /// went on coming in (B85). A file, a package and a file from the web now
    /// never start. Text typed in New from Text comes in all the same, since
    /// its import holds the only copy.
    func testImportsWaitingAtCancelNeverStart() throws {
        let file = try XCTUnwrap(makeFiles(["Rosters"]).first)
        let web = try XCTUnwrap(makeFiles(["Web Page"]).first)
        let package = try makePackageOutside("Harbour Talks")
        let packages = try packagesAtTheTop()
        let address = try XCTUnwrap(URL(string: "https://example.org/page.txt"))
        let gate = DispatchSemaphore(value: 0)
        model.importOperationQueue.enqueue { _ = gate.wait(timeout: .now() + 60) }

        model.importFiles(urls: [file], toFolder: folderPath)
        model.openTMBPackage(from: package)
        model.importWebDownload(
            WebDownload(
                file: web, folder: web.deletingLastPathComponent(), source: WebSource(address: address),
                isPage: false, isArchive: false
            ),
            toFolder: folderPath
        )
        model.createBookFromText(title: "Deck Notes", author: "", text: "Coil the line and dry it.", toFolder: folderPath)
        model.cancelImports()
        gate.signal()
        waitForQueuedImports(in: self.model)

        XCTAssertEqual(model.library.books.map(\.title), ["Deck Notes"])
        XCTAssertEqual(try packagesAtTheTop(), packages)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        for name in ["Rosters.txt", "Harbour Talks.tmb", "Web Page.txt"] {
            XCTAssertFalse(debugLogLines(containing: "IMPORT_CANCELLED: \(name): before it started").isEmpty, "\(name) is not in the log")
        }
    }

    /// A duplicate typed book still needs its own answer. Cancel once
    /// while writing it and again with the question pending. Neither press
    /// may discard the new title, author or text.
    func testCancelLeavesTheTypedCopyForItsOwnAnswer() throws {
        let model = self.model
        let text = "This draft has its own byline."
        model.createBookFromText(title: "Notes", author: "", text: text, toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        whenAnImportBegins(.copying) {
            DispatchQueue.main.sync { model.cancelImports() }
            try ImportCancellation.throwIfCancelled()
        }
        model.createBookFromText(title: "Draft", author: "R. Price", text: text, toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        let question = try XCTUnwrap(model.importDecisions.current)
        model.cancelImports()
        XCTAssertEqual(model.importDecisions.current?.id, question.id)
        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        let draft = try XCTUnwrap(model.library.books.first { $0.title == "Draft" })
        XCTAssertEqual(draft.author, "R. Price")
        XCTAssertEqual(try String(contentsOf: draft.bookFileURL, encoding: .utf8), text)
    }

    /// A book the library already holds, whose import Cancel did not stop, is
    /// not asked about, and its copy goes. Nothing said so (B85): it is told
    /// of as one that was cancelled, and the library keeps what it had.
    func testACopyWhoseImportEndsAfterCancelSaysItWasCancelled() throws {
        try importFile("Atlas of Tides")
        let listed = model.library.books.map(\.tmbDirectoryName)
        heard = []
        let model = self.model
        whenAnImportBegins(.copying) { DispatchQueue.main.sync { model.cancelImports() } }

        try importFile("Atlas of Tides")
        waitForWordsAfterAnswers(in: model)

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.cancelling(.afterThisBook), "Import cancelled."])
        XCTAssertTrue(model.importDecisions.isEmpty, "a cancelled import asked its question")
        XCTAssertEqual(model.library.books.map(\.tmbDirectoryName), listed)
    }

    /// What is left to tell keeps its order, in one announcement. Single
    /// books are told as a count, an archive keeps its own, and two presses
    /// of Cancel are told of once. What an alert or a question told of is
    /// left out for a listener in the library, and not counted.
    func testWhatIsLeftToTellKeepsItsOrder() {
        var left = ImportWordsToTell()
        /// Adds the end of an import, of one book unless it is said otherwise.
        func add(_ sentence: String, isOneBook: Bool = true, isToldInLibrary: Bool = false) {
            left.add(ImportEndWords(sentence: sentence, isOneBook: isOneBook, isToldInLibrary: isToldInLibrary))
        }

        add("Finished importing “Rosters.txt”.")
        for _ in 1...2 {
            add("Import cancelled.", isOneBook: false)
        }
        XCTAssertEqual(left.take(inLibrary: true).announcement, "Finished importing “Rosters.txt”. Import cancelled.")
        XCTAssertNil(left.take(inLibrary: true).announcement)

        for inLibrary in [true, false] {
            add("Finished importing “Rosters.txt”.")
            add("Finished importing “Shelf.zip”: 3 books imported.", isOneBook: false)
            add("Finished importing “Shifts.txt”.")
            add("Finished importing “Partial.txt”.", isToldInLibrary: true)
            add("Could not import “Missing.txt”.", isOneBook: false, isToldInLibrary: true)
            XCTAssertEqual(left.take(inLibrary: inLibrary).announcement, inLibrary
                ? "Imported 2 books. Finished importing “Shelf.zip”: 3 books imported."
                : "Imported 3 books. Finished importing “Shelf.zip”: 3 books imported. Could not import “Missing.txt”.")
        }
    }

    /// Distinct results keep their first position, including the first
    /// and last of a long queue with a second copy of every sentence.
    func testManyDifferentEndsStayInOrderOnceEach() {
        let sentences = (1...1000).map { "File \($0) failed." }
        let twice = (sentences + sentences).map { ImportEndWords(sentence: $0) }
        XCTAssertEqual(twice.announcement, SentenceWording.joined(sentences))
    }

    /// "Cancelling after this book..." was the last word of an import that
    /// Cancel did not stop, though its books had joined the library (B85).
    /// One that came in whole now says so, a file's or an archive's, however
    /// soon it ends, and after those words rather than over them. One that
    /// Cancel stopped says nothing here: its alert says where it stopped, as
    /// a failure's says why it failed.
    func testAnImportThatCancelDidNotStopSaysItFinished() {
        let progress = ImportProgress(now: { Date(timeIntervalSince1970: 0) })
        let (one, two) = (Self.bareBook("One"), Self.bareBook("Two"))
        let archive = "Harbour Talks.zip"

        /// What is heard as the import of `archive` ends as `ending`, Cancel
        /// having been pressed while it ran.
        func wordsAfterCancel(_ ending: ImportProgress.Ending) -> [String] {
            progress.showBook(archive)
            progress.cancel()
            heard = []
            progress.end(ending)
            XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "it cuts off the press's words")
            return heard.map(\.words)
        }

        XCTAssertEqual(wordsAfterCancel(.book), [ImportProgressWording.finished(book: archive)])
        XCTAssertEqual(
            wordsAfterCancel(.batch(ZipImportResult(books: [one, two], failures: []))),
            [ImportProgressWording.finished(batch: archive, imported: 2, skippedDuplicates: 0, failed: 0)]
        )
        let stopped = ZipImportResult(books: [one], failures: [], cancellation: .afterBooks(completed: 1, total: 2))
        XCTAssertEqual(wordsAfterCancel(.batch(stopped)), [])
        XCTAssertEqual(wordsAfterCancel(.failure), [])
    }

    /// The same import of a book the library may already hold waits for the
    /// answer to its question, like any other's.
    func testTheEndCancelDidNotStopIsHeldForAQuestion() {
        let progress = model.importProgress
        progress.showBook("Harbour Talks.zip")
        progress.cancel()
        heard = []

        XCTAssertEqual(progress.endHoldingAnnouncement(.book)?.sentence, ImportProgressWording.finished(book: "Harbour Talks.zip"))
        XCTAssertTrue(heard.isEmpty, "said before its question was answered: \(heard.map(\.words))")
    }

    // MARK: - While the Listener Is in Another App

    /// VoiceOver speaks nothing of an app that is not in front, so a long
    /// import that ended while the listener was in another app ended in
    /// silence (B85). Its end now waits for their return and is told once,
    /// and the ends of several as a count.
    func testEndsInTheBackgroundAreToldOnTheListenersReturn() throws {
        let center = NotificationCenter()
        model.observeTheListenersPlace(in: center)

        /// What is said to a listener who was away while the books called
        /// `titles` were imported, and comes back to one window after another.
        func wordsOnReturning(after titles: [String]) throws -> [String] {
            heard = []
            model.listenerPlace = { .away }
            for title in titles {
                try importFile(title)
            }
            waitForWordsAfterAnswers(in: model)
            XCTAssertTrue(heard.isEmpty, "said to nobody: \(heard.map(\.words))")

            model.listenerPlace = { .library }
            for _ in 1...2 {
                center.post(name: ListenerPlace.arrivalNotification, object: nil)
            }
            XCTAssertTrue(eventually(within: 10) { !self.heard.isEmpty }, "nothing was said on the return after \(titles)")
            waitForWordsAfterAnswers(in: model)
            XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) }, "it cuts off what VoiceOver reads on the return")
            return heard.map(\.words)
        }

        XCTAssertEqual(try wordsOnReturning(after: ["Atlas of Tides"]), [ImportProgressWording.finished(book: "Atlas of Tides.txt")])
        XCTAssertEqual(try wordsOnReturning(after: ["Deck Notes", "Rosters"]), [ImportProgressWording.imported(2)])
    }

    /// The iPhone stops naming a talking book's chapters as TextMouth leaves
    /// the screen, so its import ends while the listener is away. They hear
    /// that the naming stopped, and why, once, as they come back and never
    /// before (FU52). With a book playing as they do, they hear it once that
    /// book has stopped, neither over it nor, as it once was, never.
    func testANamingStoppedWhileTheListenerWasAwayIsToldOnceOnTheirReturn() throws {
        let center = NotificationCenter()
        model.observeTheListenersPlace(in: center)
        let bookPlays = LockedValue(false)
        model.importResults = AnnouncementResults(reports: { false }, playing: { bookPlays.value })
        let source = URL(fileURLWithPath: "/Users/reader/Lectures.zip")
        let stopped = ChapterNamingReport(named: 0, heard: 3, stopped: .leftTheScreen)

        for playsOnReturning in [false, true] {
            let context = playsOnReturning ? "with a book playing" : "with nothing playing"
            heard = []
            model.listenerPlace = { .away }
            var book = try FileImportService.importText(
                "Notes \(context).", title: "Lectures \(context)", author: "", fileName: "Lectures.txt", toFolder: folderPath
            )
            book.chapterNaming = stopped
            model.importProgress.showBook(source.lastPathComponent)
            model.completeSingleImportedBook(book, originalURL: source)
            waitForWordsAfterAnswers(in: model)
            XCTAssertTrue(heard.isEmpty, "\(context), said to nobody: \(heard.map(\.words))")

            bookPlays.value = playsOnReturning
            model.listenerPlace = { .library }
            center.post(name: ListenerPlace.arrivalNotification, object: nil)
            if playsOnReturning {
                waitForMainQueueTurn()
                waitForWordsAfterAnswers(in: model)
                XCTAssertTrue(heard.isEmpty, "said over the book: \(heard.map(\.words))")
                bookPlays.value = false
                // As the iPhone's session does when a book stops (`PhoneSession`).
                model.bringWhatWaitsOnceClosed()
            }
            XCTAssertTrue(eventually(within: 10) { !self.heard.isEmpty }, "\(context), never said")
            center.post(name: ListenerPlace.arrivalNotification, object: nil)
            waitForWordsAfterAnswers(in: model)

            XCTAssertEqual(heard.map(\.words), [SentenceWording.joined([
                ImportProgressWording.finished(book: source.lastPathComponent),
                ImportProgressWording.chapterNaming(stopped)
            ])], context)
        }
    }

    /// On relaunch, a sent file's alert and a picked file's words can both
    /// wait behind another alert. Neither owns a new copy started meanwhile.
    func testAnImportReportSurvivesUntilEachPartGetsItsTurn() throws {
        let inbox = try makeSandboxDirectory("HeldInbox")
        let sent = inbox.appendingPathComponent("Route.txt")
        try Data("Two stops".utf8).write(to: sent)
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("HeldReport"))
        let picked = PhoneImportRecord.Entry(name: "Schedule", copyPath: nil)
        let retry = PhoneImportRecord.Entry(name: "Route", copyPath: nil, sentFile: sent.lastPathComponent)
        let record = PhoneImportRecord(entries: [picked, retry])
        try record.save(to: file)
        var holding = PhoneImportHolding()
        holding.readLastRun(at: file, protectedDataAvailable: true)
        model.listenerPlace = { .library }
        model.isScreenCovered = { false }
        model.importResults = AnnouncementResults(reports: { false }, playing: { false })
        model.presentAlert("Earlier alert.")
        XCTAssertTrue(model.showError)
        let removable = record.reportAfterClose(in: model, sentFiles: PhoneSentFiles(inbox: inbox)) {
            holding.updateLastRun($0, at: file)
        }
        XCTAssertTrue(removable.isEmpty)
        holding.clearFinishedImports(at: file)
        XCTAssertEqual(PhoneImportRecord.load(from: file), record)
        XCTAssertTrue(heard.isEmpty)
        let later = PhoneImportRecord.Entry(name: "Journey", copyPath: nil)
        XCTAssertTrue(holding.updateLastRun(record, starting: [later], at: file))

        model.showError = false
        waitForWordsAfterAnswers(in: model)
        XCTAssertTrue(model.showError)
        XCTAssertEqual(model.errorFiles.map(\.lastPathComponent), [sent.lastPathComponent])
        XCTAssertEqual(PhoneImportRecord.load(from: file)?.entries, [picked, later])
        XCTAssertTrue(heard.isEmpty)
        model.showError = false
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), [try XCTUnwrap(PhoneImportWording.stoppedWhenClosed([picked.name]))])
        XCTAssertEqual(PhoneImportRecord.load(from: file)?.entries, [later])
        holding.clearFinishedImports(at: file)
        XCTAssertNil(PhoneImportRecord.load(from: file))
    }

    // MARK: - Words VoiceOver Was Cut Off In

    /// Words cut off as the listener presses Play, or leaves TextMouth, are
    /// not lost: they are said again once the book has stopped, or the
    /// listener is back, however long that took (FU52).
    func testWordsCutOffByABookOrByLeavingAreSaidAgainHoweverLate() {
        for leaves in [false, true] {
            let context = leaves ? "after leaving TextMouth" : "after a book played"
            var time = ContinuousClock.now
            let bookPlays = LockedValue(false)
            var ended: (@MainActor (Bool) -> Void)?
            let results = AnnouncementResults(
                now: { time }, reports: { true }, playing: { bookPlays.value },
                wait: { _, done in ended = done; return true }, settle: model.onceClosed
            )
            model.importResults = results
            heard = []
            model.tellOfImport("One is in.")
            ended?(false)
            if leaves { results.sceneResigned() } else { bookPlays.value = true }
            waitForWordsAfterAnswers(in: model)
            XCTAssertEqual(heard.map(\.words), ["One is in."], "\(context): said again at once")

            time = time.advanced(by: .seconds(3600))
            if leaves {
                results.sceneBecameActive()
                // VoiceOver has landed on the screen.
                time = time.advanced(by: .seconds(4))
            } else {
                bookPlays.value = false
                model.bringWhatWaitsOnceClosed()
            }
            waitForWordsAfterAnswers(in: model)
            XCTAssertEqual(heard.map(\.words), ["One is in.", "One is in."], "\(context): lost")
            ended?(true)
            waitForWordsAfterAnswers(in: model)
            XCTAssertEqual(heard.count, 2, "\(context): said again though heard to its end")
        }
    }

    /// An iPhone's VoiceOver lands on the screen anew as TextMouth opens and
    /// as a sheet closes, and cut off what was said of an import, so nobody
    /// heard that it had ended (B85). Where VoiceOver tells how it ended an
    /// announcement, the next waits until it has, and one it was cut off in
    /// is said again before what was left meanwhile. One that what follows
    /// tells of too, as the opening of the book's reader does, is said once.
    func testWordsVoiceOverWasCutOffInAreSaidAgain() {
        let voice = TellingVoice(of: model)
        model.tellOfImport("One is in.")
        model.tellOfImport("Two is in.")
        XCTAssertEqual(heard.map(\.words), ["One is in."], "the second was said over the first")

        voice.end(isWhole: false)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["One is in.", "One is in."])
        voice.end(isWhole: true)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["One is in.", "One is in.", "Two is in."])

        voice.end(isWhole: true)
        model.tellEnd(ImportEndWords(sentence: "Three is in.", isSaidAtOnce: true, isOneBook: true), isToldOtherwise: true)
        voice.end(isWhole: false)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["One is in.", "One is in.", "Two is in.", "Three is in."])
        XCTAssertTrue(heard.allSatisfy { Self.waitsForSpeechUnderWay($0.priority) })
    }

    /// An interruption reported during the post must not be missed. A
    /// second result during the pause belongs behind the interrupted one.
    func testAnImmediateInterruptionKeepsItsPlaceUntilTheRetry() {
        let voice = TellingVoice(of: model)
        let record = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, window in
            record(announcement, window)
            voice.end(isWhole: false)
        }
        model.tellOfImport("First.")
        VoiceOverAnnouncer.poster = record
        model.tellOfImport("Next.")
        XCTAssertEqual(heard.map(\.words), ["First."])
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["First.", "First."])
        voice.end(isWhole: true)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), ["First.", "First.", "Next."])
        voice.end(isWhole: true)
    }

    /// Even a very long list gets a finite fallback if iOS never reports
    /// its end. Short announcements still allow time for the previous one.
    func testAnUnreportedAnnouncementWaitsAtMostAMinute() {
        XCTAssertEqual(VoiceOverAnnouncer.importWaitLimit(for: "Short"), 5.75)
        XCTAssertEqual(VoiceOverAnnouncer.importWaitLimit(for: String(repeating: "Book. ", count: 10_000)), 60)
    }

    /// Words that the library's alert cut off as it came up wait until it has
    /// closed. A listener who moves on each time hears them three times in
    /// all, and no more.
    func testCutOffWordsWaitForTheAlertAndEndAfterThreeSayings() {
        let voice = TellingVoice(of: model)
        model.tellOfImport("One is in.")
        model.presentAlert("Two could not be read.")
        voice.end(isWhole: false)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.count, 1, "said over the alert")

        model.showError = false
        waitForWordsAfterAnswers(in: model)
        for sayings in 2...3 {
            XCTAssertEqual(heard.map(\.words), Array(repeating: "One is in.", count: sayings))
            voice.end(isWhole: false)
            waitForWordsAfterAnswers(in: model)
        }
        XCTAssertEqual(heard.count, 3, "said again to a listener who moved on three times")
    }

    // MARK: - Package Warnings

    /// What the import of a package has to tell (the edited text it
    /// replaced) is told in the alert too, as a file's is, and no reader
    /// opens over it (B166). It used to be told to nobody.
    func testAPackagesNoticeIsToldInsteadOfOpeningIt() {
        let opened = OpenedBooks(recordingFor: model)
        let told = "The text of Rosters was read again from its own file."
        model.completePackageImport(ImportedBook(book: Self.bareBook("Rosters"), notice: told), openAfterImport: true)

        XCTAssertTrue(model.showError, "nobody was told")
        XCTAssertEqual(model.errorMessage, told)
        XCTAssertEqual(model.errorTitle, "Book Imported")
        XCTAssertTrue(opened.ids.isEmpty, "the reader opened over the alert")
    }

    /// An archive whose books came in whole tells in the alert what their
    /// imports had to say, of the books the library took alone, so its end
    /// is not said over the alert (B166).
    func testAnArchivesAlertTellsOfTheBooksTheLibraryTook() {
        let library = modelWhoseImportsTakeNoTime()
        let (listed, new) = (Self.bareBook("Listed"), Self.bareBook("New"))
        library.library = Library(books: [listed])
        let notices = [listed, new].map {
            ImportedBookNotice(bookID: $0.id, name: "\($0.title).wma", title: $0.title, text: "“\($0.title).vtt” wasn't attached.")
        }
        library.importProgress.showArchive("Reels.zip")
        library.completeZIPImport(
            ZipImportResult(books: [listed, new], failures: [], notices: notices),
            originalURL: URL(fileURLWithPath: "/Users/reader/Reels.zip"), folderPath: ""
        )
        XCTAssertEqual(library.errorMessage, "Imported 1 book.\n“New.vtt” wasn't attached.")
        XCTAssertEqual(library.errorTitle, "Book Imported")
        library.showError = false
        waitForWordsAfterAnswers(in: library)
        XCTAssertTrue(heard.isEmpty, "told again beside the alert: \(heard.map(\.words))")
    }

    /// The debug log names each book whose import had something to tell, one
    /// imported by itself and one of an archive, since the alert about many
    /// books only counts the last of them (B166).
    func testTheLogNamesEachBookWithSomethingToTell() {
        let library = modelWhoseImportsTakeNoTime()
        let books = [Self.bareBook("Alone \(UUID())"), Self.bareBook("Archived \(UUID())")]
        let files = books.map { "\($0.title).wma" }
        library.completeSingleImportedBook(
            ImportedBook(book: books[0], notice: "Part of it is missing."), originalURL: URL(fileURLWithPath: "/Users/reader/\(files[0])")
        )
        let archived = ImportedBookNotice(bookID: books[1].id, name: files[1], title: books[1].title, text: "Part of it is missing.")
        library.completeZIPImport(
            ZipImportResult(books: [books[1]], failures: [], notices: [archived]),
            originalURL: URL(fileURLWithPath: "/Users/reader/Reels.zip"), folderPath: ""
        )
        for file in files {
            XCTAssertEqual(debugLogLines(containing: "IMPORT_NOTICE: \(file)").count, 1, file)
        }
    }

    /// The folder task finishes later. Its warning must leave the next
    /// import's name in place until that book joins the library.
    func testAPackageWarningLeavesTheNextFilesProgressAlone() async throws {
        var partial = try FileImportService.importText(
            "First chapter", title: "Partial", author: "", fileName: "Partial.txt", toFolder: folderPath
        )
        partial.report = ExtractionReport(
            container: "this book", chapterCount: 2,
            omissions: [ExtractionOmission(chapterNumber: 2, member: "Two.txt", reason: .missingMember)]
        )
        let warning = try XCTUnwrap(partial.warning)
        model.importProgress.showBook("Partial.tmb")
        // Even a package already in its chosen folder finishes on a task.
        model.completePackageImport(partial, openAfterImport: false, toFolder: folderPath)
        model.importProgress.showBook("Next.txt")
        let arrived = await eventually(timeout: 60) { self.model.errorMessage == warning }
        XCTAssertTrue(arrived, model.errorMessage ?? "The package warning never arrived")
        let next = Book(title: "Next", format: .txt, filePath: "/Users/reader/Next.txt", md5Hash: "next")
        model.completeSingleImportedBook(ImportedBook(book: next), originalURL: URL(fileURLWithPath: next.filePath))

        // The alert alone tells of the package, and the next book's end
        // waits until OK is pressed in it.
        XCTAssertTrue(heard.isEmpty, "said over the alert: \(heard.map(\.words))")
        model.showError = false
        let wasToldOf = await eventually(timeout: 10) { !self.heard.isEmpty }
        XCTAssertTrue(wasToldOf, "the next book's end was never told")
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Next.txt")])
        XCTAssertEqual(heard.map(\.packages.count), [2])
    }

    // MARK: - A Package the Library Refuses

    /// A book with the same content can join the library while a package is
    /// copied into it. The library's alert says the book is there, the copy
    /// this import made goes, and the package that was chosen stays (B85).
    /// Until then nothing was said, and the copy stayed in the library
    /// folder, in no list.
    func testARefusedPackageIsToldOfAndItsCopyGoes() throws {
        let package = try makePackageOutside("Tide Tables")
        let chosen = try FileManager.default.subpathsOfDirectory(atPath: package.path).sorted()
        let before = try packagesAtTheTop()
        let match = try matchingBook(titled: "Harbour Tides", of: package)
        addToLibrary(match, whenTheImportBegins: .copying)

        model.openTMBPackage(from: package)
        waitForQueuedImports(in: self.model)

        assertAlert(says: "“Tide Tables” is already in your library, as “Harbour Tides”.")
        XCTAssertTrue(heard.isEmpty, "a refused package said: \(heard.map(\.words))")
        XCTAssertEqual(model.library.books.map(\.id), [match.id])
        XCTAssertEqual(try packagesAtTheTop(), before, "the refused copy stayed in the library folder")
        XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: package.path).sorted(), chosen)
        XCTAssertEqual(model.importProgress.state, ImportProgressState())
    }

    /// A package Remove from Library Only kept is the listener's, never a
    /// copy to clear away. Its import takes it back where it lies, so when
    /// the library then refuses its book, it stays with every file it held,
    /// and marked as removed: once the matching book is gone, the next
    /// launch does not bring this one back.
    func testARefusedPackageTheListenerKeptStaysAndStaysRemoved() throws {
        let kept = try FileImportService.importText(
            "Coil the line.", title: "Deck Notes", author: "", fileName: "Deck Notes.txt", toFolder: folderPath
        ).book
        model.library = Library(books: [kept])
        model.removeBooksFromLibraryOnly([kept])
        XCTAssertTrue(RemovedFromLibraryMarker.retires(kept), "the book was not removed as the test needs")
        let files = try Set(FileManager.default.contentsOfDirectory(atPath: kept.tmbDirectory.path))
        let match = Book(title: "Rope Work", format: .txt, filePath: "/Users/reader/Rope.txt", md5Hash: kept.md5Hash)
        addToLibrary(match, whenTheImportBegins: .reinstating)
        heard = []

        model.openTMBPackage(from: kept.tmbDirectory)
        waitForQueuedImports(in: self.model)

        assertAlert(says: "“Deck Notes” is already in your library, as “Rope Work”.")
        XCTAssertTrue(heard.isEmpty, "a refused package said: \(heard.map(\.words))")
        XCTAssertEqual(model.library.books.map(\.id), [match.id])
        let left = try Set(FileManager.default.contentsOfDirectory(atPath: kept.tmbDirectory.path))
        XCTAssertTrue(files.isSubset(of: left), "a package the listener kept lost \(files.subtracting(left))")
        XCTAssertTrue(RemovedFromLibraryMarker.retires(kept), "the package is no longer marked as removed")
        var relaunched = Library()
        FileImportService.adoptOrphanedTMBPackages(
            library: &relaunched,
            libraryDirectory: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        )
        XCTAssertTrue(relaunched.books.isEmpty, "a launch brought back the book the listener removed")
    }

    /// Open the retained package twice without waiting, once through a
    /// link to its parent. The queue reinstates it once, and the second
    /// request finds the listed book without touching its directory.
    func testTwoRequestsForTheSameKeptPackageThroughALink() throws {
        let kept = try FileImportService.importText(
            "Written at home.", title: "Letter", author: "", fileName: "Letter.txt", toFolder: folderPath
        ).book
        let directory = kept.tmbDirectory
        let identity = try XCTUnwrap(FileIdentity(of: directory))
        let link = try makeSandboxDirectory("Links").appendingPathComponent("Shelf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory.deletingLastPathComponent())
        model.library = Library(books: [kept])
        model.removeBooksFromLibraryOnly([kept])

        model.openTMBPackage(from: link.appendingPathComponent(directory.lastPathComponent), opensReader: false)
        model.openTMBPackage(from: directory, opensReader: false)
        waitForQueuedImports(in: self.model)

        assertAlert(says: "“Letter” is already in your library.")
        XCTAssertEqual(model.library.books.map(\.id), [kept.id])
        XCTAssertEqual(FileIdentity(of: directory), identity)
        XCTAssertFalse(RemovedFromLibraryMarker.retires(kept))
    }

    /// A directory name alone is no proof that the directory there is
    /// still ours. Simulate a move followed by another package taking the
    /// published name before the main queue gets the result.
    func testRefusalLeavesANewOccupantOfThePublishedNameAlone() throws {
        let source = try makePackageOutside("Lists")
        let replacement = try makePackageOutside("Letters")
        let imported = try FileImportService.importTMBPackage(FileImportService.identifyTMBPackage(at: source))
        let published = imported.book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: published) }
        let moved = source.deletingLastPathComponent().appendingPathComponent("Moved.tmb")
        try FileManager.default.moveItem(at: published, to: moved)
        try FileManager.default.moveItem(at: replacement, to: published)
        let expected = try BookInfo.load(from: published).metadata.bookID
        model.library = Library(books: [try matchingBook(titled: "Already listed", of: source)])

        model.completePackageImport(imported, openAfterImport: false)

        XCTAssertTrue(model.showError)
        XCTAssertEqual(try BookInfo.load(from: published).metadata.bookID, expected)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    /// A sync may add another revision of this ID while a package is
    /// copying. The library must have only one row and keep that revision.
    func testAnIDThatArrivesWithDifferentContentPreventsASecondRow() throws {
        let package = try makePackageOutside("Lists")
        let source = try FileImportService.identifyTMBPackage(at: package)
        let revision = Book(id: source.bookID, title: "Revised", format: .txt,
                            filePath: "/Users/reader/Revised.txt", md5Hash: "changed")
        let before = try packagesAtTheTop()
        addToLibrary(revision, whenTheImportBegins: .copying)

        model.openTMBPackage(from: package)
        waitForQueuedImports(in: self.model)

        assertAlert(says: "“Lists” is already in your library, as “Revised”.")
        XCTAssertEqual(model.library.books.map(\.title), ["Revised"])
        XCTAssertEqual(try packagesAtTheTop(), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path))
    }

    /// The launch's repair lists a package it finds in no list, as one just
    /// copied in is until its import ends. That package is the library's
    /// then: it stays, and the import ends as one whose book was added.
    func testAPackageTheLaunchListedMeanwhileStays() throws {
        let package = try makePackageOutside("Tide Tables")
        let opened = OpenedBooks(recordingFor: model)
        let imported = try FileImportService.importTMBPackage(FileImportService.identifyTMBPackage(at: package))
        let copy = imported.book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: copy) }
        XCTAssertTrue(imported.packageIsOwnCopy)
        // The repair finds every package in the tests' library folder, so
        // the library takes this one's book only.
        var repaired = Library()
        FileImportService.adoptOrphanedTMBPackages(library: &repaired)
        model.library = Library(books: repaired.books.filter { $0.id == imported.book.id })
        XCTAssertEqual(model.library.books.map(\.tmbDirectory), [copy], "the repair did not list the package, as the test needs")

        model.importProgress.showBook(package.lastPathComponent)
        model.completePackageImport(imported, openAfterImport: true)

        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "a package the library lists was removed")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: package.lastPathComponent)])
        XCTAssertEqual(opened.ids, [imported.book.id])
    }

    /// So does a file's import, which the launch's repair runs beside when a
    /// book opened from the Finder starts TextMouth. It ended without a word,
    /// and the book did not open.
    func testAFileTheLaunchListedMeanwhileFinishes() throws {
        let opened = OpenedBooks(recordingFor: model)
        let imported = try FileImportService.importText(
            "Coil the line.", title: "Deck Notes", author: "", fileName: "Deck Notes.txt", toFolder: folderPath
        )
        model.library = Library(books: [imported.book])

        model.importProgress.showBook("Deck Notes.txt")
        model.completeSingleImportedBook(
            imported, originalURL: URL(fileURLWithPath: "/Users/reader/Deck Notes.txt"), request: ImportRequest(opensAfterImport: true)
        )

        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Deck Notes.txt")])
        XCTAssertEqual(opened.ids, [imported.book.id])
        XCTAssertEqual(model.library.books.map(\.id), [imported.book.id])
    }

    // MARK: - A Package the Library Already Has

    /// Picking an existing package at the Reading List adds the library's book just once and leaves it in its
    /// folder. The Mac can open it, while the phone tells of the match before the list's words (FU75).
    func testPickingAListedPackageAtTheReadingListAddsTheBookItFound() throws {
        let package = try makePackageOutside("Tide Tables")
        var listed = try matchingBook(titled: "Harbour Tides", of: package)
        listed.folderPath = "Harbour"
        model.library = Library(books: [listed])
        let opened = OpenedBooks(recordingFor: model)

        model.openTMBPackage(from: package, toFolder: "Elsewhere", addingToReadingList: true, opensReader: false)
        waitForQueuedImports(in: self.model)

        assertAlert(says: "“Tide Tables” is already in your library, as “Harbour Tides”.")
        XCTAssertEqual(model.readingList.bookIDs, [listed.id])
        XCTAssertEqual(model.bookByID(listed.id)?.folderPath, "Harbour")
        XCTAssertTrue(opened.ids.isEmpty)
        model.showError = false
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(heard.map(\.words), [ReadingListWording.importedAnnouncement(added: [listed.title], folderPath: "Harbour")])

        // A second pick opens the listed book on the Mac, without appending it again.
        model.openTMBPackage(from: package, addingToReadingList: true)
        waitForQueuedImports(in: self.model)
        XCTAssertEqual(opened.ids, [listed.id])
        XCTAssertEqual(model.readingList.bookIDs, [listed.id])
        XCTAssertEqual(heard.count, 1)
    }

    /// The same request still holds when a matching book arrives while the package is being copied.
    func testTheReadingListGetsTheBookThatArrivesDuringTheCopy() throws {
        let package = try makePackageOutside("Tide Tables")
        let listed = try matchingBook(titled: "Harbour Tides", of: package)
        addToLibrary(listed, whenTheImportBegins: .copying)

        model.openTMBPackage(from: package, addingToReadingList: true)
        waitForQueuedImports(in: self.model)

        XCTAssertEqual(model.readingList.bookIDs, [listed.id])
        XCTAssertEqual(model.library.books.map(\.id), [listed.id])
    }

    /// A package whose book the library lists, chosen where packages do not
    /// open (every one picked on the iPhone, and all but the first on the
    /// Mac), says in the library's alert that the book is there, by the title
    /// it is listed under (B85). It was passed over without a word.
    func testAPackageAlreadyListedIsToldOfWhereItDoesNotOpen() throws {
        let package = try makePackageOutside("Tide Tables")
        let opened = OpenedBooks(recordingFor: model)
        for (listed, sentence) in [
            ("Tide Tables", "“Tide Tables” is already in your library."),
            ("Harbour Tides", "“Tide Tables” is already in your library, as “Harbour Tides”."),
        ] {
            model.library = Library(books: [try matchingBook(titled: listed, of: package)])

            model.openTMBPackage(from: package, opensReader: false)
            waitForQueuedImports(in: self.model)

            assertAlert(says: sentence)
            XCTAssertEqual(model.library.books.map(\.title), [listed])
            XCTAssertEqual(model.importProgress.state, ImportProgressState())
            model.showError = false
            waitForWordsAfterAnswers(in: model)
        }
        XCTAssertTrue(heard.isEmpty, "a package passed over said: \(heard.map(\.words))")
        XCTAssertTrue(opened.ids.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.path), "the chosen package was removed")
    }

    /// Chosen to be opened, the same package opens the book the library has,
    /// which says enough: no alert takes the focus from its reader.
    func testAPackageAlreadyListedOpensItsBookWithoutAnAlert() throws {
        let package = try makePackageOutside("Tide Tables")
        let listed = try matchingBook(titled: "Harbour Tides", of: package)
        model.library = Library(books: [listed])
        let opened = OpenedBooks(recordingFor: model)

        model.openTMBPackage(from: package)
        waitForQueuedImports(in: self.model)

        XCTAssertEqual(opened.ids, [listed.id])
        XCTAssertTrue(model.readingList.bookIDs.isEmpty)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
    }

    // MARK: - The Library Alert

    /// Two files that both fail are each told (B85). The second's message
    /// used to take the first's place in the alert, so whoever read the
    /// alert late heard of one file alone. The alert names each, and no
    /// words are said over it, though both imports ran long.
    func testTwoFailedFilesAreEachToldInTheAlert() throws {
        let folder = try makeSandboxDirectory("FailedImports")
        let names = ["Missing One.txt", "Missing Two.txt"]

        model.importFiles(urls: names.map(folder.appendingPathComponent), toFolder: folderPath)
        waitForQueuedImports(in: self.model)

        for name in names {
            XCTAssertTrue(
                eventually(within: 10) { self.model.showError && self.model.errorMessage?.contains(name) == true },
                "\(name) was never told of: \(model.errorMessage ?? "no message")"
            )
            model.showError = false
        }
        waitForWordsAfterAnswers(in: model)
        XCTAssertTrue(heard.isEmpty, "the alert was told again: \(heard.map(\.words))")
    }

    /// Let every failed file queue before any can be heard. The alert
    /// should stop at the fifth name, with no second alert for the rest.
    func testFailedImportsWaitingTogetherNameOnlyFiveFiles() throws {
        let folder = try makeSandboxDirectory("ManyFailedImports")
        let names = (1...8).map { "Missing \($0).txt" }
        model.presentAlert("Earlier")
        model.importFiles(urls: names.map(folder.appendingPathComponent), toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        model.showError = false
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        let message = try XCTUnwrap(model.errorMessage)
        for (index, name) in names.enumerated() {
            XCTAssertEqual(message.contains(name), index < 5, message)
        }
        XCTAssertTrue(message.hasSuffix("\n3 more"), message)
        model.showError = false
        waitForWordsAfterAnswers(in: model)
        XCTAssertFalse(model.showError)
        XCTAssertTrue(heard.isEmpty)
    }

    /// A download reason can contain a second sentence on another
    /// line. Count files, and keep every URL behind Try Again.
    func testOnePickerAlertKeepsEveryRetryEvenWhenItNamesOnlyFive() {
        let files = (1...8).map { URL(fileURLWithPath: "/Users/reader/Inbox/Book\($0).txt") }
        let reasons = files.map { $0.lastPathComponent + "\nCould not download." }
        model.presentAlert(reasons, title: ImportProgressWording.someFilesNotImportedTitle, keeping: files)
        XCTAssertEqual(model.errorFiles, files)
        XCTAssertEqual(model.errorMessage, reasons.prefix(5).joined(separator: "\n") + "\n3 more")
        model.showError = false
    }

    /// XCTest can keep the old model alive. Even its already queued work
    /// must miss the next test's recorder after the teardown action runs.
    func testBriefSheetClosingsEndWithTheirTest() {
        let old = LibraryViewModel(initializeServices: false)
        let end = old.closesBriefly(in: self)
        var calls = 0
        old.onceClosed { calls += 1 }
        end()
        old.onceClosed { calls += 1 }

        // The current test's library still takes its own turn.
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(calls, 0, "A previous test's sheet work escaped teardown")
    }

    /// A message raised while the alert shows another waits until that one
    /// has closed, and keeps its own title. Messages that wait together
    /// under one title are shown together, a line each, in their order. One
    /// raised as the alert closes waits too: shown at once on the iPhone, it
    /// was taken for closed with the one before, so nothing that waited for
    /// OK waited for it.
    func testMessagesWaitForTheAlertAndKeepTheirTitles() {
        model.presentAlert("First", title: "One")
        model.presentAlert("Second", title: "Two")
        model.presentAlert("Third", title: "Two")
        model.presentAlert("Fourth")

        let alerts: [(title: String?, message: String)] = [("One", "First"), ("Two", "Second\nThird"), (nil, "Fourth")]
        for (title, message) in alerts {
            XCTAssertTrue(eventually(within: 10) { self.model.showError }, "\(message) was never shown")
            XCTAssertEqual(model.errorMessage, message)
            XCTAssertEqual(model.errorTitle, title)
            model.showError = false
            XCTAssertFalse(model.showError, "the next message was shown before the alert had closed")
        }

        model.presentAlert("Fifth")
        XCTAssertFalse(model.showError, "a message was shown while the alert before it still closed")
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the message raised as the alert closed was lost")
        XCTAssertEqual(model.errorMessage, "Fifth")
        model.showError = false
        assertAlert(shown: false, "A message was shown twice")
        XCTAssertFalse(model.isAlertUp, "The wait ended before the fifth alert closed")
    }

    /// The app gives an alert `VoiceOverAnnouncer.afterSheetDelay` to close,
    /// which the other tests here shorten (`closesBriefly(in:)`).
    func testTheNextMessageComesOnceTheAlertHasHadItsTimeToClose() {
        let library = LibraryViewModel(initializeServices: false)
        library.presentAlert("First")
        library.presentAlert("Second")
        XCTAssertEqual(VoiceOverAnnouncer.afterSheetDelay, 0.6)
        // Measure both publications. Setup and slow polling cannot then
        // disguise a second alert that appeared too soon.
        var closed: DispatchTime?
        let watch = library.$showError.dropFirst().sink { showing in
            if !showing {
                closed = .now()
            } else if let closed {
                XCTAssertGreaterThanOrEqual(DispatchTime.now(), closed + 0.6, "The next alert came too soon")
            } else {
                XCTFail("The second alert appeared before the first one closed")
            }
        }
        defer { watch.cancel() }
        library.showError = false
        // The app schedules the next alert on this same queue. A second
        // full closing delay would still fit an eventual ten-second wait.
        letTheMainQueueRun(for: 0.7)
        XCTAssertTrue(library.showError, "The second message missed its turn")
        XCTAssertEqual(library.errorMessage, "Second")
    }

    /// What several files chosen together have to tell is told together as
    /// an archive's is (B166): the first book's words come up at once, as
    /// for a book imported alone, and those of the books that came in while
    /// that alert showed are said once in the next, which names their files.
    /// An archive's own alert stays apart, with its own title.
    func testBooksImportedTogetherAreToldOfTogether() {
        let silence = { (file: String) in "Part of “\(file)” could not be decoded and is kept as silence." }
        for number in 1...10 {
            let file = URL(fileURLWithPath: "/Users/reader/Reel \(number).wma")
            let imported = ImportedBook(book: Self.bareBook("Reel \(number)"), notice: silence(file.lastPathComponent))
            model.completeSingleImportedBook(imported, originalURL: file)
        }
        model.presentAlert("Imported 1 book.", title: ImportProgressWording.bookImportedTitle)

        let alerts = [
            ("Book Imported", silence("Reel 1.wma")),
            (
                "Books Imported",
                silence("Reel 2.wma")
                    + " The same applies to “Reel 3.wma”, “Reel 4.wma”, “Reel 5.wma”, and “Reel 6.wma”.\n4 more"
            ),
            ("Book Imported", "Imported 1 book."),
        ]
        for (title, message) in alerts {
            XCTAssertTrue(eventually(within: 10) { self.model.showError }, "\(message) was never shown")
            XCTAssertEqual(model.errorTitle, title)
            XCTAssertEqual(model.errorMessage, message)
            model.showError = false
        }
        assertAlert(shown: false, "A book was told of twice")
        XCTAssertFalse(model.isAlertUp, "The wait ended before the import alert closed")
    }

    /// On the iPhone a sheet or an editor can cover the screen that the alert
    /// comes up over, as New Book from Text does while an import fails. The
    /// alert would take its place, with the text typed in it, so a message
    /// waits until it has closed, with those raised meanwhile (B85). It waits
    /// for a second screen that follows the first at once, too.
    func testAMessageWaitsForWhatCoversTheScreen() {
        var checks = 0
        model.isScreenCovered = { checks += 1; return true }
        var initial = 0
        assertAlert(shown: false, turns: 2, "Shown over what covers the screen") {
            model.presentAlert("First")
            model.presentAlert("Second")
            initial = checks
        }
        XCTAssertGreaterThanOrEqual(checks - initial, 2, "The library never rechecked the cover twice")

        model.isScreenCovered = { false }
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the messages went with what covered the screen")
        XCTAssertEqual(model.errorMessage, "First\nSecond")
        model.showError = false
        waitForWordsAfterAnswers(in: model)

        // Covered, free as the next screen comes, and covered by that one.
        var looks = [true, false, true]
        model.isScreenCovered = { looks.isEmpty ? false : looks.removeFirst() }
        model.presentAlert("Third")
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the message went with the second screen")
        XCTAssertTrue(looks.isEmpty, "shown as one screen followed another")
    }

    /// The iPhone shows one thing at a time over its screen, and a second one
    /// asked for would never be seen or heard (B85). A question that arises
    /// while the alert shows, as one does for an archive with several books
    /// and a file that failed, comes up once the alert has closed. A message
    /// raised while a question is asked waits for its answer. On the Mac each
    /// comes up at once. On both, what the import has to tell comes after the
    /// two, which it would cut off.
    func testTheAlertAndAQuestionTakeTurnsOnTheIPhone() throws {
        let takesTurns = Self.alertAndQuestionsTakeTurns
        try importFile("Rosters")
        heard = []

        model.presentAlert("Broken Log.epub could not be read.")
        try importFile("Rosters")
        let decision = try XCTUnwrap(model.importDecisions.current, "the second copy raised no question")
        XCTAssertEqual(PhoneImportQuestion.toShow(in: model) == nil, takesTurns)

        model.showError = false
        XCTAssertEqual(PhoneImportQuestion.toShow(in: model) == nil, takesTurns, "asked while the alert still closes")
        XCTAssertTrue(
            eventually(within: 10) { PhoneImportQuestion.toShow(in: self.model)?.decisionID == decision.id },
            "the question went with the alert"
        )
        assertAlert(shown: !takesTurns, "The duplicate question and alert took the wrong turns") {
            model.presentAlert("The drive is full.")
        }

        model.answerImportDecision(decision.id, with: .keepBoth)
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the message went with the question")
        waitForWordsAfterAnswers(in: model)
        XCTAssertTrue(heard.isEmpty, "said over the alert: \(heard.map(\.words))")

        model.showError = false
        XCTAssertTrue(eventually(within: 10) { !self.heard.isEmpty }, "the import's end was never told")
        XCTAssertEqual(heard.map(\.words), [ImportProgressWording.finished(book: "Rosters.txt")])
    }

    #if os(iOS)
    /// A Delete alert owns its turn even before UIKit puts it on
    /// screen. Neither the question nor a playback error can displace
    /// it. A screen leaving the stack gives up its waiting alert.
    func testOtherPhoneAlertsAndQuestionsShareOneTurn() {
        let deletion = UUID(), playback = UUID(), gone = UUID()
        model.requestPhoneAlert(deletion, showing: true)
        model.askCollectionPassword(id: UUID(), name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        model.requestPhoneAlert(gone, showing: true)
        model.presentAlert("First")
        model.requestPhoneAlert(playback, showing: true)
        model.presentAlert("Second")
        XCTAssertEqual(model.phoneAlertPresenter, deletion)
        XCTAssertNil(model.phoneImportSheet)
        XCTAssertTrue(heard.isEmpty)
        model.requestPhoneAlert(gone, showing: false)
        model.requestPhoneAlert(deletion, showing: false)
        XCTAssertTrue(eventually(within: 10) { self.model.phoneImportSheet == .password })
        XCTAssertNil(model.phoneAlertPresenter)
        model.cancelCollectionQuestion()
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        XCTAssertEqual(model.errorMessage, "First")
        model.showError = false
        XCTAssertTrue(eventually(within: 10) { self.model.phoneAlertPresenter == playback })
        model.tellOfImport("Done")
        XCTAssertFalse(heard.contains { $0.words == "Done" })
        model.requestPhoneAlert(playback, showing: false)
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        XCTAssertEqual(model.errorMessage, "Second")
        model.showError = false
        XCTAssertTrue(eventually(within: 10) { self.heard.last?.words == "Done" })
    }

    /// The index recovery's sheet opens with TextMouth, before iOS shows it
    /// as a cover. A question and an alert of that moment wait until the
    /// recovery is closed, and an editor doesn't come back over it.
    func testQuestionsAndAlertsWaitForTheIndexRecovery() {
        model.isScreenCovered = { false }
        model.showIndexRecoveryOptions = true
        model.presentAlert("Later")
        model.ask(ImportDecision(kind: .textDrafts([]), request: ImportRequest()))
        waitForWordsAfterAnswers(in: model)
        XCTAssertNil(model.phoneImportSheet, "asked as the recovery opened")
        XCTAssertFalse(model.showError, "shown as the recovery opened")

        model.showIndexRecoveryOptions = false
        XCTAssertTrue(eventually(within: 10) { self.model.phoneImportSheet == .decision }, "the question went with the recovery")
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the alert went with the recovery")

        model.showError = false
        XCTAssertTrue(eventually(within: 10) { self.model.canReturnToText })
        model.showIndexRecoveryOptions = true
        XCTAssertFalse(model.canReturnToText)
    }

    /// New episodes get a turn only after both the question and another
    /// presenter's alert, even if the news arrived before that alert.
    func testFeedNewsWaitsForQuestionsAndOtherAlerts() {
        model.askCollectionPassword(id: UUID(), name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        let playback = UUID()
        model.requestFeedTurn { [weak model] in model?.presentAlert("Atlas", title: "New Episodes") }
        model.requestPhoneAlert(playback, showing: true)
        XCTAssertFalse(model.showError)
        model.cancelCollectionQuestion()
        XCTAssertTrue(eventually(within: 10) { self.model.phoneAlertPresenter == playback })
        XCTAssertFalse(model.showError)
        model.requestPhoneAlert(playback, showing: false)
        XCTAssertTrue(eventually(within: 10) { self.model.errorMessage == "Atlas" })
        XCTAssertEqual(model.errorTitle, "New Episodes")
    }

    /// Simulate a presented sheet replaced by another cover. A missing
    /// sheet must receive a fresh turn with the very same decision.
    func testDisplacedQuestionReturnsAndReleasesTheNextAlert() throws {
        model.watchesPhoneImportSheet = true
        model.isScreenCovered = { false }
        // The question must still be up as its import has ended: as long as the app takes a sheet to be opening.
        model.onceClosed = VoiceOverAnnouncer.afterSheetCloses
        try importFile("Rosters")
        try importFile("Rosters")
        let first = try XCTUnwrap(PhoneImportQuestion.toShow(in: model))
        model.isScreenCovered = { true }
        model.presentAlert("After")
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(PhoneImportQuestion.toShow(in: model), first)
        model.isScreenCovered = { false }
        XCTAssertTrue(eventually(within: 10) { self.model.phoneImportSheet == nil })
        XCTAssertFalse(model.showError)
        XCTAssertTrue(eventually(within: 10) { PhoneImportQuestion.toShow(in: self.model) == first })
        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        XCTAssertEqual(model.errorMessage, "After")
    }

    /// Music or a book can keep the process alive for hours. An alert
    /// with no announcement must sleep until the next activation too.
    func testBackgroundAlertSleepsUntilActivationWithoutSpeech() {
        let center = NotificationCenter()
        model.observeTheListenersPlace(in: center)
        model.listenerPlace = { .away }
        var checks = 0
        model.isScreenCovered = { checks += 1; return true }
        model.presentAlert("The book could not be read.")
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(checks, 0)
        XCTAssertFalse(model.showError)
        XCTAssertTrue(model.importWordsToTell.isEmpty)

        model.isScreenCovered = { false }
        model.listenerPlace = { .library }
        center.post(name: ListenerPlace.arrivalNotification, object: nil)
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        XCTAssertEqual(model.errorMessage, "The book could not be read.")
    }

    /// A covered root cannot show either question. Once the editor closes,
    /// one answer at a time must lead to the waiting library alert.
    func testCoveredQuestionsTakeTurnsBeforeTheNextAlert() throws {
        model.isScreenCovered = { true }
        try importFile("Roster")
        try importFile("Roster")
        heard = []
        model.askCollectionPassword(id: UUID(), name: "Locked.zip", failure: nil, answer: CollectionAnswer())
        XCTAssertTrue(heard.isEmpty, "the hidden question interrupted the editor")
        model.presentAlert("Later")
        XCTAssertNil(PhoneImportQuestion.toShow(in: model))
        XCTAssertFalse(model.mayPresentImportSheet(.password))
        XCTAssertFalse(model.showError)

        model.isScreenCovered = { false }
        XCTAssertTrue(eventually(within: 10) { self.model.mayPresentImportSheet(.password) })
        XCTAssertNil(PhoneImportQuestion.toShow(in: model))
        XCTAssertEqual(heard.map(\.words), ["Unlock “Locked.zip”"])
        model.cancelCollectionQuestion()
        XCTAssertTrue(eventually(within: 10) { PhoneImportQuestion.toShow(in: self.model) != nil })
        XCTAssertFalse(model.showError)
        XCTAssertTrue(model.answerCurrentImportDecision(.keepBoth).succeeded)
        XCTAssertTrue(eventually(within: 10) { self.model.showError })
        XCTAssertEqual(model.errorMessage, "Later")
    }
    #endif

    /// SwiftUI writes false into the alert's binding twice as the alert closes,
    /// the second time in the middle of updating the views, where nothing may
    /// be published. The library hears the first alone.
    func testTheAlertsSecondClosingIsNotPublished() {
        model.presentAlert("The drive is full.")
        let alert = Binding.droppingRepeats(model, \.showError)
        XCTAssertTrue(alert.wrappedValue)
        var changes = 0
        let watch = model.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }

        alert.wrappedValue = false
        XCTAssertFalse(model.showError)
        XCTAssertGreaterThan(changes, 0, "the closing was not published")
        changes = 0
        alert.wrappedValue = false
        XCTAssertEqual(changes, 0, "published though nothing changed")
    }

    /// The question for a protected book's password keeps the iPhone's alert
    /// waiting as the others do.
    func testAMessageWaitsForAPasswordsQuestionOnTheIPhone() {
        let locked = URL(fileURLWithPath: "/Users/reader/Locked.epub")
        model.importPasswordRequest = ImportPasswordRequest(remaining: [.init(url: locked, format: .epub, title: "Locked")], proceed: {})

        assertAlert(shown: !Self.alertAndQuestionsTakeTurns, "The password question and alert took the wrong turns") {
            model.presentAlert("Broken Log.epub could not be read.")
        }

        model.importPasswordRequest = nil
        XCTAssertTrue(eventually(within: 10) { self.model.showError }, "the message went with the question")
    }

    // MARK: - Helpers

    /// Remember even an alert that disappears before the final sample. A
    /// momentary presentation can displace the sheet already on screen.
    private func assertAlert(
        shown expected: Bool, turns: Int = 1, _ message: String, file: StaticString = #filePath, line: UInt = #line,
        during action: () -> Void = {}
    ) {
        var appeared = false
        let watch = model.$showError.sink { if $0 { appeared = true } }
        defer { watch.cancel() }
        // Subscribe before asking, including when presentation is synchronous.
        action()
        for _ in 0..<turns { waitForWordsAfterAnswers(in: model) }
        XCTAssertEqual(appeared, expected, message, file: file, line: line)
        XCTAssertEqual(model.showError, expected, message, file: file, line: line)
    }

    /// A VoiceOver that tells how it ended what a model has it say of
    /// imports, as an iPhone's does, once a test has it end.
    @MainActor
    private final class TellingVoice {
        /// What tells the model how the words said last ended.
        private var tell: (@MainActor (_ isWhole: Bool) -> Void)?

        /// The voice `model` speaks with from now on.
        init(of model: LibraryViewModel) {
            model.importResults = AnnouncementResults(reports: { true }, playing: { false }, wait: { _, ended in
                self.tell = ended
                return true
            }, settle: model.onceClosed)
        }

        /// Ends the words under way: said to their end, or cut off.
        func end(isWhole: Bool, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNotNil(tell, "nothing was being said", file: file, line: line)
            let told = tell
            tell = nil
            told?(isWhole)
        }
    }

    /// Whether VoiceOver says an announcement posted at `priority` after
    /// the speech under way rather than cutting it off
    /// (NSAccessibilityPriorityLevel+iOS.swift). Imports specifically keep
    /// B85's low priority on the phone.
    private static func waitsForSpeechUnderWay(_ priority: NSAccessibilityPriorityLevel) -> Bool {
        #if os(iOS)
        return priority == .low
        #else
        return priority != .high
        #endif
    }

    /// Whether the app shows the library's alert and an import question one
    /// at a time, as the iPhone does.
    private static let alertAndQuestionsTakeTurns: Bool = {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }()

    /// An empty library, inert as `model` is, whose imports all end at the
    /// moment they began, so none of them runs long.
    private func modelWhoseImportsTakeNoTime() -> LibraryViewModel {
        let model = LibraryViewModel(
            initializeServices: false, importProgress: ImportProgress(now: { Date(timeIntervalSince1970: 0) })
        )
        model.library = Library()
        model.closesBriefly(in: self)
        return model
    }

    /// A clock that reads a minute later each time it is read.
    private static func minuteClock() -> @MainActor () -> Date {
        var seconds: TimeInterval = 0
        return {
            seconds += 60
            return Date(timeIntervalSince1970: seconds)
        }
    }

    /// A text book titled `title`, as a library's row alone: it has no package.
    private static func bareBook(_ title: String) -> Book {
        Book(title: title, format: .txt, filePath: "/Users/reader/\(title).txt", md5Hash: title)
    }

    /// Asserts that the library's alert shows, says `message`, and is titled
    /// "Already in Library".
    private func assertAlert(says message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.showError, "nothing was said", file: file, line: line)
        XCTAssertEqual(model.errorMessage, message, file: file, line: line)
        XCTAssertEqual(model.errorTitle, "Already in Library", file: file, line: line)
    }

    /// A TextMouth package of a book titled `title`, outside the library,
    /// which holds neither the book nor its package: as a package waits in
    /// the Finder, or in Files, to be chosen.
    private func makePackageOutside(_ title: String) throws -> URL {
        let book = try FileImportService.importText(
            "High water at \(title).", title: title, author: "", fileName: "\(title).txt", toFolder: folderPath
        ).book
        let package = try makeSandboxDirectory("Packages").appendingPathComponent("\(title).tmb", isDirectory: true)
        try FileManager.default.moveItem(at: book.tmbDirectory, to: package)
        return package
    }

    /// A book the library could hold under the title `title`, with the
    /// content of the book in `package`.
    private func matchingBook(titled title: String, of package: URL) throws -> Book {
        let hash = try BookInfo.load(from: package).metadata.md5Hash
        return Book(title: title, format: .txt, filePath: "/Users/reader/\(title).txt", md5Hash: hash)
    }

    /// Adds `book` to the library as the next import begins `step`, as a
    /// sync, or an answer to another import's question, can at any moment.
    private func addToLibrary(_ book: Book, whenTheImportBegins step: ImportStep) {
        let model = self.model
        whenAnImportBegins(step) {
            DispatchQueue.main.sync { _ = model.library.addBook(book) }
        }
    }

    /// Runs `act` on the import's own thread as an import begins `step`,
    /// until the test ends. What it throws ends that import.
    private func whenAnImportBegins(_ step: ImportStep, _ act: @escaping @Sendable () throws -> Void) {
        let queue = model.importOperationQueue
        queue.stepObserver = { reached, _ in
            if reached == step { try act() }
        }
        addTeardownBlock { queue.stepObserver = nil }
    }

    /// The names of the packages at the library's top level, where a
    /// package's import puts its copy.
    private func packagesAtTheTop() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path).filter { $0.hasSuffix(".tmb") })
    }

    /// Makes a book called `title` from typed text, as New from Text does,
    /// and waits for the import to end. The same title gives the same text,
    /// so a second call makes a copy of the first.
    private func makeBookFromText(_ title: String) {
        model.createBookFromText(
            title: title,
            author: "",
            text: "Notes kept for \(title): coil the line and dry it before stowing.",
            toFolder: folderPath
        )
        waitForQueuedImports(in: self.model)
    }

    /// Imports the plain-text file named `title`, written with words of its
    /// own, as Add to Library does, and waits for the import to end. The
    /// same title gives the same file, so a second call imports a copy.
    private func importFile(_ title: String) throws {
        model.importFiles(urls: try makeFiles([title]), toFolder: folderPath)
        waitForQueuedImports(in: self.model)
    }

    /// Writes a plain-text file for each of `titles`, with words of its own,
    /// outside the library. The same title gives the same file.
    private func makeFiles(_ titles: [String]) throws -> [URL] {
        let directory = try makeSandboxDirectory("ImportFinished")
        return try titles.map { title in
            let file = directory.appendingPathComponent("\(title).txt")
            try Data("Notes kept for \(title): coil the line and dry it before stowing.".utf8).write(to: file)
            return file
        }
    }

    /// Imports a second of silence named `name`, written in `directory` with
    /// a transcript file of the same name beside it, which its import
    /// attaches (FMT23), and waits for the import to end. The audio is the
    /// same each time, so a second call imports a copy of the first.
    private func importAudiobook(_ name: String, in directory: URL) throws {
        let audio = directory.appendingPathComponent("\(name).wav")
        try ToneWriting.writeWAVE([.silence(1)], to: audio, sampleRate: 8_000)
        try Data("WEBVTT\n\n00:00.000 --> 00:00.800\nThe slip is clear.\n".utf8)
            .write(to: directory.appendingPathComponent("\(name).vtt"))
        model.importFiles(urls: [audio], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
    }
}

extension ImportFinishedAfterDuplicateTests {
    /// Caption folders use the ordinary queue, retain the originals even
    /// under Delete, and announce each name after the book reaches the library.
    func testCaptionFolderAddsBooksInOrderAndPreservesTheOriginals() throws {
        let folder = try makeSandboxDirectory("CaptionFolder")
        let nested = folder.appendingPathComponent("Part 2", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let first = folder.appendingPathComponent("01.vtt")
        let second = nested.appendingPathComponent("02.srt")
        try Data("WEBVTT\n\n00:01 --> 00:02\nFirst.".utf8).write(to: first)
        try Data("1\n00:01 --> 00:02\nSecond.".utf8).write(to: second)
        try Data().write(to: folder.appendingPathComponent(".hidden.srt"))
        useAfterImportingBehavior(.deleteAfterImport)
        model.importDAISYFolders([folder], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        XCTAssertEqual(Set(model.library.books.map(\.title)), ["01", "02"])
        XCTAssertEqual(heard.map(\.words), [first, second].map { ImportProgressWording.finished(book: $0.lastPathComponent) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        // The same caption again prompts as any other text book does.
        model.importFiles(urls: [second], toFolder: folderPath)
        waitForQueuedImports(in: self.model)
        XCTAssertEqual(model.importDecisions.current?.duplicate?.existing.title, "02")

        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)

        // Even unrelated tracks leave the whole folder to audio pairing.
        try Data().write(to: folder.appendingPathComponent("Other.mp3"))
        XCTAssertTrue(TranscriptPairing.standaloneBooks(in: folder).isEmpty)
    }
}

extension ImportFinishedAfterDuplicateTests {
    /// A picked caption can stand alone even when the matching track
    /// exists. When both are picked the shared importer keeps only audio.
    func testCaptionSelectionAndMismatchedFolderNotice() throws {
        let folder = try makeSandboxDirectory("CaptionSelection")
        let track = folder.appendingPathComponent("Sample.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: track, sampleRate: 8_000)
        let caption = folder.appendingPathComponent("Sample.vtt")
        let other = folder.appendingPathComponent("Else.srt")
        try Data("WEBVTT\n\n00:00 --> 00:00.8\nYes.".utf8).write(to: caption)
        try Data("1\n00:00 --> 00:00.8\nNo.".utf8).write(to: other)
        XCTAssertEqual(TranscriptPairing.bookSources([caption]).books, [caption])
        let picked = TranscriptPairing.bookSources([caption, other, track])
        XCTAssertEqual(picked.books, [track])
        XCTAssertEqual(picked.unmatched, [other])

        let result = try importedForTest(folder)
        XCTAssertEqual(result.book.format, .audio)
        XCTAssertTrue(TranscriptStore.hasTranscript(of: result.book))
        XCTAssertEqual(result.notice, TranscriptionWording.transcriptNotAttached(
            fileName: "Else.srt", reason: TranscriptionWording.howToAttach()
        ))
    }

    /// A partially readable transcript still gives the listener its usable
    /// words. Its archive has the only complete copy of the captions, whether
    /// the tracks become one audiobook or the archive holds other books too.
    func testPartialTranscriptKeepsItsArchiveAndNamesWhatWasMissed() throws {
        let complete = "WEBVTT\n\n00:00.000 --> 00:00.300\nWords kept.\n\n"
        let damaged = complete + "00:00.600 --> 00:00.100\nWords lost.\n\n"
            + "00:00.500 --> 00:00.800\n" + String(repeating: "x", count: TimedTextLimits.maximumCueCharacters + 1)
        let archive = try makeTemporaryZip(prefix: "PartialTranscript", entries: [
            "Sample.wav": ToneWriting.wave([.silence(1)], sampleRate: 8_000), "Sample.vtt": Data(damaged.utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }

        let imported = try FileImportService.importAudioZipWithReport(from: archive, toFolder: folderPath)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertFalse(imported.holdsAllOfOriginal)
        let notice = try XCTUnwrap(imported.notice)
        XCTAssertTrue(notice.contains("Sample.vtt"), notice)
        XCTAssertTrue(notice.contains("1 timed passage was unreadable and left out."), notice)
        XCTAssertTrue(notice.contains("1 timed passage was too long and cut short."), notice)
        guard case .found(let transcript) = TranscriptStore.read(from: imported.book.tmbDirectory) else {
            return XCTFail("The usable passages were not attached")
        }
        XCTAssertEqual(transcript.files.first?.sentences.first?.text, "Words kept.")
        XCTAssertEqual(transcript.files.first?.sentences.count, 2)

        // Exercise the batch path with exactly the same files and no other
        // reason to keep the ZIP, even a duplicate in the library.
        let batch = try FileImportService.importZip(from: archive, toFolder: folderPath)
        XCTAssertTrue(batch.failures.isEmpty)
        XCTAssertTrue(batch.keepsOriginal)
        XCTAssertEqual(batch.notices.map(\.text), [notice])
    }

    /// A ZIP of captions is a batch. One beside its audio in a mixed ZIP
    /// stays a transcript, and one in another folder still becomes a book.
    func testCaptionArchiveRoutingAndMixedBatch() throws {
        let text = Data("WEBVTT\n\n00:00 --> 00:00.8\nYes.".utf8)
        let subRip = Data("1\n00:00 --> 00:00.8\nNo.".utf8)
        XCTAssertTrue(LibraryViewModel.holdsOnlyTracks(["Sample.wav", "Sample.vtt", "Other.srt"]))
        XCTAssertFalse(LibraryViewModel.holdsOnlyTracks(["Sample.vtt", "Other.srt"]))
        XCTAssertTrue(LibraryViewModel.holdsOnlyTracks(["Sample.wav", "Sample.lrc", "Other.ttml"]))
        XCTAssertFalse(LibraryViewModel.holdsOnlyTracks(["Sample.lrc", "Other.ttml"]))
        let track = try makeSandboxDirectory("CaptionZip").appendingPathComponent("Sample.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: track, sampleRate: 8_000)
        let archive = try makeTemporaryZip(prefix: "CaptionZip", entries: [
            "Audio/Sample.wav": try Data(contentsOf: track), "Audio/Sample.vtt": text,
            "Audio/Unused.srt": subRip, "Separate/Other.srt": subRip, "Index.txt": Data("Notes".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        XCTAssertFalse(LibraryViewModel.isAudioZip(url: archive))
        let result = try FileImportService.importZip(from: archive, toFolder: folderPath)
        XCTAssertEqual(Set(result.books.map(\.format)), [.audio, .subRip, .txt])
        XCTAssertEqual(result.books.count, 3)
        let audio = try XCTUnwrap(result.books.first { $0.format == .audio })
        XCTAssertTrue(TranscriptStore.hasTranscript(of: audio))
        let book = try XCTUnwrap(result.books.first { $0.format == .subRip })
        XCTAssertEqual(try openedContent(of: book).allText, "No.")
        XCTAssertEqual(result.failures.map(\.fileName), ["Unused.srt"])
        XCTAssertTrue(result.keepsOriginal)
    }
}
