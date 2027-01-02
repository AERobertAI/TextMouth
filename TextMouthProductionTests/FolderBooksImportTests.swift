import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What Import Folder does with a folder that holds several books, or one
/// among other files, or a DAISY talking book (FR79).
final class FolderBooksImportTests: XCTestCase {
    private typealias DAISY = DAISYPackageFixtures
    private typealias Publications = PublicationFolderFixtures

    /// Where this test's folders are written, outside the library.
    private var sources: URL!
    /// The library folder the books go into.
    private let folderPath = "FolderBooks-\(UUID().uuidString)"

    override func setUpWithError() throws {
        sources = try makeSandboxDirectory("folder-books")
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    }

    /// Writes `files` into a folder named `name` in this test's sources.
    private func writeFolder(_ files: [String: String], named name: String) throws -> URL {
        try DAISY.writeFolder(files, named: name, in: sources)
    }

    /// Looks through `folder` as Import Folder does.
    private func look(through folder: URL) throws -> FileImportService.FolderBooks? {
        try FileImportService.folderBooks(in: folder)
    }

    /// Imports what `found` holds, the single files too.
    private func importAll(
        _ found: FileImportService.FolderBooks, existingHashes: Set<String> = []
    ) -> ZipImportResult {
        FileImportService.importFolderBooks(
            found.batch(includingSingles: true), of: found, toFolder: folderPath, existingHashes: existingHashes
        )
    }

    /// The names of `urls`, in order.
    private func names(_ urls: [URL]) -> [String] {
        urls.map(\.lastPathComponent).sorted()
    }

    /// Every file under `folder`, by its path inside it.
    private func contents(of folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
    }

    // MARK: - Books in Folders of Their Own

    /// Each book in a folder of its own imports as the book it is, beside the
    /// ordinary files; a picture is passed over, and nothing in the chosen
    /// folder changes.
    func testBooksInTheirOwnFoldersEachImportAsThemselves() throws {
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac")
                .merging(DAISY.entries(DAISY.silentNavigationBook, inFolder: "Rope Splicing")) { first, _ in first }
                .merging(["Berths.txt": "Berth three is for visitors.", "photo.jpg": "stand-in picture"]) { first, _ in first },
            named: "Shelf"
        )
        let before = try contents(of: shelf)

        let found = try XCTUnwrap(look(through: shelf))
        XCTAssertEqual(names(found.unpacked), ["Rope Splicing", "Tidal Almanac"])
        XCTAssertEqual(names(found.singles), ["Berths.txt"])
        XCTAssertEqual(found.failures, [])
        XCTAssertEqual(found.nonBookFiles.total, 1)

        let result = importAll(found)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format.rawValue).sorted(), ["daisy", "epub", "txt"])
        XCTAssertEqual(try contents(of: shelf), before)
    }

    /// Unpacked books and audiobooks imported from a folder are known again
    /// when the same folder is chosen a second time. Both times the result
    /// tells of each by its name (FR132).
    func testChoosingTheFolderAgainAddsNothing() throws {
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Again")
        try writeTracks(["Night Ferry/01.wav"], in: shelf)
        let first = importAll(try XCTUnwrap(look(through: shelf)))

        let second = importAll(try XCTUnwrap(look(through: shelf)), existingHashes: Set(first.books.map(\.md5Hash)))

        XCTAssertEqual(first.failures, [])
        XCTAssertEqual(first.books.count, 2)
        XCTAssertEqual(second.books.count, 0)
        XCTAssertEqual(second.skippedDuplicates, 2)

        let imported = first.files.map { file -> String? in
            guard case .imported(let imported) = file.outcome else { return nil }
            return "\(file.name): \(imported.book.md5Hash)"
        }
        let known = second.files.map { file -> String? in
            guard case .known(let checksum?, bookID: nil) = file.outcome else { return nil }
            return "\(file.name): \(checksum)"
        }
        XCTAssertEqual(first.files.map(\.name), ["Night Ferry", "Tidal Almanac"])
        XCTAssertEqual(known, imported)
        XCTAssertFalse(known.contains(nil))
    }

    /// A replacement during copying must not take the original book's
    /// checksum and make the still readable second copy disappear.
    func testAChangedFileDoesNotHideTheNextBookAsADuplicate() throws {
        let words = "The west berth is free until seven."
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Almanac")
                .merging(["1.txt": words, "2.txt": words]) { first, _ in first }, named: "Shelf"
        )
        let found = try XCTUnwrap(look(through: shelf))
        let first = shelf.appendingPathComponent("1.txt")
        let replacement = Data("A different book.".utf8)
        let result = FileImportService.importFolderBooks(
            found.batch(includingSingles: true), of: found, toFolder: folderPath, progress: { event in
                guard case .importingBook(_, _, "1.txt", .copying) = event else { return }
                do { try replacement.write(to: first, options: .atomic) }
                catch { XCTFail(error.localizedDescription) }
            }
        )
        XCTAssertEqual(try Data(contentsOf: first), replacement)
        XCTAssertEqual(result.failures.map(\.fileName), ["1.txt"])
        XCTAssertEqual(result.skippedDuplicates, 0)
        let text = try XCTUnwrap(result.books.first { $0.format == .txt })
        XCTAssertEqual(try Data(contentsOf: text.bookFileURL), Data(words.utf8))
        XCTAssertEqual(text.md5Hash, try FileImportService.md5Hash(of: text.bookFileURL))
    }

    /// A book only in the cloud comes here as its checksum is read, and
    /// iCloud Drive gives it a date in whole seconds then. That was taken for
    /// a change of the book, so a folder of such books came in only when it
    /// was imported again. The same change of a file that was here all along
    /// still stops its import.
    func testABookThatArrivesFromTheCloudAsItIsReadIsImported() throws {
        let shelf = try writeFolder(["Berths.txt": "The west berth is free until seven."], named: "In the cloud")
        let book = shelf.appendingPathComponent("Berths.txt")
        /// Gives the file the date `seconds` after 1970.
        func date(_ file: URL, _ seconds: TimeInterval) throws {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: file.path)
        }
        /// Imports the book, whose date moves as it is read.
        func importing(onlyInCloud: Bool) throws -> ZipImportResult {
            try date(book, 1_750_000_000.25)
            return FileImportService.importSupportedFiles(
                [book], toFolder: folderPath, isDataless: { _ in onlyInCloud },
                checksum: { file in
                    try date(file, 1_750_000_000)
                    return try FileImportService.importHash(of: file)
                }
            )
        }
        let refusal = try XCTUnwrap(importing(onlyInCloud: false).failures.first).message
        XCTAssertTrue(refusal.hasSuffix(OriginalFileChanged().localizedDescription), refusal)

        let result = try importing(onlyInCloud: true)

        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format), [.txt])
    }

    /// A Finder tag, a permission or a sync service's note on a file changes
    /// no word of the book. Neither does its going away once it is copied,
    /// and then the copy may be the only one left.
    func testABookWhoseWordsStayIsImported() throws {
        let shelf = try writeFolder(["1.txt": "The west berth is free.", "2.txt": "The east berth is let."], named: "Touched")
        let (tagged, moved) = (shelf.appendingPathComponent("1.txt"), shelf.appendingPathComponent("2.txt"))
        let result = FileImportService.importSupportedFiles([tagged, moved], toFolder: folderPath, progress: { event in
            switch event {
            case .importingBook(_, _, "1.txt", .copying): XCTAssertEqual(chmod(tagged.path, 0o600), 0)
            case .importingBook(_, _, "2.txt", .publishing):
                do { try FileManager.default.removeItem(at: moved) } catch { XCTFail(error.localizedDescription) }
            default: break
            }
        })
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.count, 2)
    }

    /// The first book is safely in the library. The second, now at the
    /// same path in a different folder, was never selected.
    func testImportStopsAtAReplacementFolderBetweenBooks() throws {
        let shelf = try makeMixedFolder()
        let replacement = try makeMixedFolder()
        let moved = try XCTUnwrap(sources).appendingPathComponent("Moved")
        let found = try XCTUnwrap(look(through: shelf))
        let result = FileImportService.importFolderBooks(
            found.batch(includingSingles: true), of: found, toFolder: folderPath, progress: { event in
                guard case .importing(1, _, _) = event else { return }
                do {
                    try FileManager.default.moveItem(at: shelf, to: moved)
                    try FileManager.default.moveItem(at: replacement, to: shelf)
                } catch { XCTFail(error.localizedDescription) }
            }
        )
        // By name, Berths.txt is the first.
        XCTAssertEqual(result.books.map(\.format), [.txt])
        XCTAssertEqual(result.failures.map(\.fileName), [shelf.lastPathComponent])
        XCTAssertFalse(found.source.isCurrent)
    }

    /// A changed chapter of an unpacked book must not give a package a
    /// checksum that it cannot pass, or hide a second, unchanged copy.
    func testAChapterChangedDuringPackingLeavesTheOtherCopyToImport() throws {
        let files = Publications.epub()
        let shelf = try writeFolder(
            DAISY.entries(files, inFolder: "First").merging(DAISY.entries(files, inFolder: "Second")) { a, _ in a },
            named: "Two copies"
        )
        let found = try XCTUnwrap(look(through: shelf))
        let chapter = shelf.appendingPathComponent("First/OEBPS/ch1.xhtml")
        let later = Data(Publications.epubChapter.replacingOccurrences(of: "Moorings", with: "Departure").utf8)
        // The packer checks free space after hashing and before reading
        // the first entry. Let the source change during that check.
        let limits = ArchiveBudgetTests.limits(audio: .max, other: .max) { _ in
            if (try? Data(contentsOf: chapter)) != later {
                do { try later.write(to: chapter, options: .atomic) }
                catch { XCTFail(error.localizedDescription) }
            }
            return .max
        }
        let result = ArchiveLimits.$current.withValue(limits) { importAll(found) }
        XCTAssertEqual(try Data(contentsOf: chapter), later)
        XCTAssertEqual(result.failures.map(\.fileName), ["First"])
        XCTAssertEqual(result.skippedDuplicates, 0)
        let book = try XCTUnwrap(result.books.first)
        XCTAssertEqual(book.sourceFilePath, shelf.appendingPathComponent("Second").path)
        XCTAssertEqual(try PublicationFolder.contentHash(ofPackedFileAt: book.bookFileURL), book.md5Hash)
    }

    /// Writes a silent WAVE file at each of `paths` in `folder`.
    private func writeTracks(_ paths: [String], in folder: URL) throws {
        for path in paths {
            // Each a different length, so no two tracks are alike.
            try AudioTestFixtures.writeSilence(
                to: folder.appendingPathComponent(path), duration: 1 + Double(paths.firstIndex(of: path) ?? 0)
            )
        }
    }

    // MARK: - A Book Loose Among Other Files

    /// An unpacked EPUB lying among other files imports with its own files
    /// alone, and the others import as what they are.
    func testALooseBookAmongOtherFilesImportsAlone() throws {
        let downloads = try writeFolder(
            Publications.epub().merging(["Receipt.txt": "Two fenders, paid."]) { first, _ in first },
            named: "Downloads"
        )

        let found = try XCTUnwrap(look(through: downloads))
        XCTAssertEqual(names(found.unpacked), ["Downloads"])
        XCTAssertEqual(names(found.singles), ["Receipt.txt"])
        let members = try XCTUnwrap(found.loose.values.first?.members)
        XCTAssertFalse(members.contains { $0.localizedCaseInsensitiveContains("receipt") }, "\(members)")

        let result = importAll(found)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format.rawValue).sorted(), ["epub", "txt"])
    }

    /// A loose book whose own files can't be told is refused in words, and
    /// the rest of the folder imports.
    func testAnUnsureLooseBookIsRefusedAndTheRestImports() throws {
        let downloads = try writeFolder(
            Publications.wordDocument.merging(["Receipt.txt": "Two fenders, paid."]) { first, _ in first },
            named: "Office Downloads"
        )

        let found = try XCTUnwrap(look(through: downloads))

        XCTAssertEqual(found.unpacked, [])
        XCTAssertEqual(names(found.singles), ["Receipt.txt"])
        XCTAssertEqual(found.failures.map(\.fileName), ["Office Downloads"])
        XCTAssertEqual(found.failures.map(\.message), [ImportProgressWording.looseBookUnsure])
    }

    // MARK: - Folders Left as They Were

    /// A folder that is one book, or holds no book folder, is imported as it
    /// always was.
    func testAFolderThatIsOneBookOrHoldsNoBookFolderIsLeftToItsImport() throws {
        let cases: [(String, [String: String])] = [
            ("an EPUB", Publications.epub()),
            ("a Word document", Publications.wordDocument),
            ("a DAISY book", DAISY.silentNavigationBook),
            ("two package files", DAISY.twoBooksFolder),
            ("text files alone", ["One.txt": "One.", "Two.txt": "Two."]),
            ("no book", ["photo.jpg": "stand-in picture"]),
            ("a DAISY book with a readme", DAISY.files(DAISY.silentNavigationBook, changing: ["readme.txt": "Borrowed."])),
            ("a Calibre library", Publications.calibreLibrary)
        ]
        for (label, files) in cases {
            let folder = try writeFolder(files, named: "Alone \(label)")
            XCTAssertNil(try look(through: folder), label)
        }
    }

    // MARK: - What Is Passed Over

    /// Links, apps, hidden items, and a saved page's own pictures folder are
    /// passed over.
    func testLinksPackagesAndSavedPagePicturesArePassedOver() throws {
        let elsewhere = try writeFolder(["Secret.txt": "Not chosen."], named: "Elsewhere")
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac").merging([
                "Harbor.html": "<html><body><p>The harbor opens at six.</p></body></html>",
                "Harbor_files/notes.txt": "Part of the saved page.",
                "Tool.app/Contents/readme.txt": "Inside an application."
            ]) { first, _ in first },
            named: "Mixed"
        )
        try FileManager.default.createSymbolicLink(
            at: shelf.appendingPathComponent("Shortcut"), withDestinationURL: elsewhere
        )

        let found = try XCTUnwrap(look(through: shelf))

        XCTAssertEqual(names(found.singles), ["Harbor.html"])
        XCTAssertEqual(names(found.unpacked), ["Tidal Almanac"])
    }

    /// A folder hidden by its flag alone, as ~/Library is, is passed over.
    func testAFolderWithTheHiddenFlagIsPassedOver() throws {
        let shelf = try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac")
                .merging(["Quiet/Secret.txt": "Not to be found."]) { first, _ in first },
            named: "Flagged"
        )
        var hidden = shelf.appendingPathComponent("Quiet", isDirectory: true)
        var values = URLResourceValues()
        values.isHidden = true
        try hidden.setResourceValues(values)

        let found = try XCTUnwrap(look(through: shelf))

        XCTAssertEqual(found.singles, [])
    }

    // MARK: - Calibre, Audiobooks, and Words

    /// A Calibre library's details are no book: beside an unpacked book, its
    /// book file is a single file and its details are not counted at all.
    func testACalibreLibraryBesideAnUnpackedBook() throws {
        let shelf = try writeFolder(
            DAISY.entries(Publications.calibreLibrary, inFolder: "Calibre")
                .merging(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac")) { first, _ in first },
            named: "Beside Calibre"
        )

        let found = try XCTUnwrap(look(through: shelf))

        XCTAssertEqual(names(found.unpacked), ["Tidal Almanac"])
        XCTAssertEqual(names(found.singles), ["The Salt Ledger.epub"])
        XCTAssertEqual(found.failures, [])
    }

    /// An audiobook over two discs stays one, with the EPUB kept beneath it
    /// beside it.
    func testAMultiDiscAudiobookWithAnEPUBBeneathGivesBoth() throws {
        let folder = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Notes"), named: "Night Ferries")
        try writeTracks(["Disc 1/01.wav", "Disc 2/01.wav"], in: folder)

        let found = try XCTUnwrap(look(through: folder))

        XCTAssertEqual(names(found.unpacked), ["Night Ferries", "Notes"])
        XCTAssertEqual(found.singles, [])
        let result = importAll(found)
        XCTAssertEqual(result.failures, [])
        XCTAssertEqual(result.books.map(\.format.rawValue).sorted(), ["audio", "epub"])
    }

    /// Audio inside an unpacked book is that book's, never a track of the
    /// folder above it.
    func testAnUnpackedBooksOwnAudioIsNoTrackOfTheFolder() throws {
        let narrated = DAISY.entries(
            Publications.epub().merging(["OEBPS/audio/one.mp3": "stand-in audio"]) { first, _ in first },
            inFolder: "Notes"
        )
        let folder = try writeFolder(narrated, named: "Night Ferries")
        XCTAssertFalse(FileImportService.isFolderOfTracks(folder), "no track of its own")

        try writeTracks(["Disc 1/01.wav"], in: folder)

        XCTAssertTrue(FileImportService.isFolderOfTracks(folder))
        XCTAssertEqual(try FileImportService.audioFolderPaths(in: folder), ["Disc 1/01.wav"])
    }

    /// A folder's closing words never say that an original was kept.
    func testAFoldersSummaryNeverSaysAnOriginalWasKept() {
        var result = ZipImportResult(books: [], failures: [ZipImportFailure(fileName: "A", message: "No.")])
        result.lacksSound = true
        XCTAssertEqual(result.failureSummary?.contains(ZipImportResult.originalKeptSentence), true)

        result.isFolder = true
        XCTAssertEqual(result.failureSummary?.contains(ZipImportResult.originalKeptSentence), false)

        var duplicates = ZipImportResult(books: [], failures: [], skippedDuplicates: 1, skippedUnproven: true)
        duplicates.isFolder = true
        XCTAssertFalse(
            ImportProgressWording.nothingImported(from: "Shelf", result: duplicates)
                .contains(ZipImportResult.originalKeptUnprovenSentence)
        )
    }

    /// The new library folder takes a folder's whole name: "Vol. 1" has no
    /// extension.
    func testTheNewFolderTakesAFoldersWholeName() {
        var batch = ImportDecision.ZipBatch(archiveURL: sources.appendingPathComponent("Vol. 1"), books: [], folderPath: "")
        batch.isFolder = true
        XCTAssertEqual(batch.suggestedFolderName, "Vol. 1")
    }

    /// Open Book on the package document of a loose book brings in the book.
    func testOpenBookOnALooseBooksPackageDocumentImportsItsFilesAlone() throws {
        let downloads = try writeFolder(
            Publications.epub(packageAtTop: true).merging(["Receipt.txt": "Two fenders."]) { first, _ in first },
            named: "Opened"
        )

        let imported = try FileImportService.importChosenFile(
            from: downloads.appendingPathComponent("content.opf"), toFolder: folderPath, observer: nil
        )

        XCTAssertEqual(imported.book.format, .epub)
        XCTAssertFalse(imported.mayDeleteOriginal)
    }

    // MARK: - The Question

    /// A library for the question's tests, its index put back afterwards.
    @MainActor
    private func makeLibrary() throws -> LibraryViewModel {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.offersTranscription = { _ in false }
        return model
    }

    /// A folder of one unpacked book and one single file.
    private func makeMixedFolder() throws -> URL {
        try writeFolder(
            DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac")
                .merging(["Berths.txt": "Berth three is for visitors."]) { first, _ in first },
            named: "Mixed \(UUID().uuidString.prefix(6))"
        )
    }

    /// "Only the Unpacked Books" leaves the single files; "Import Everything"
    /// takes them too.
    @MainActor
    func testTheQuestionsTwoAnswers() async throws {
        for (choice, count) in [(FolderChoice.unpackedBooks, 1), (FolderChoice.everything, 2)] {
            let model = try makeLibrary()
            model.importDAISYFolders([try makeMixedFolder()], toFolder: folderPath)
            let asked = await eventually(timeout: 60) { model.collectionQuestion != nil }
            XCTAssertTrue(asked)

            model.answerFolder(choice)

            let finished = await eventually(timeout: 60) { model.library.books.count == count }
            XCTAssertTrue(finished, "\(choice)")
        }
    }

    /// A provider may put a different folder at this path while Import
    /// Everything waits for an answer. The answer was for the first one.
    @MainActor
    func testAnsweringTheQuestionDoesNotImportAReplacementFolder() async throws {
        let model = try makeLibrary()
        let original = try makeMixedFolder()
        let other = try makeMixedFolder()
        let before = try contents(of: other)
        model.importDAISYFolders([original], toFolder: folderPath)
        guard await eventually(timeout: 60, { model.collectionQuestion != nil }) else {
            return XCTFail("Missing folder question")
        }
        defer { if model.collectionQuestion != nil { model.cancelCollectionQuestion() } }
        try FileManager.default.moveItem(at: original, to: sources.appendingPathComponent("Moved"))
        try FileManager.default.moveItem(at: other, to: original)

        model.answerFolder(.everything)

        let ended = await eventually(timeout: 15) { model.showError || !model.library.books.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertTrue(model.showError)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertEqual(try contents(of: original), before)
    }

    /// Cancel adds nothing.
    @MainActor
    func testCancellingTheQuestionAddsNothing() async throws {
        let model = try makeLibrary()
        model.importDAISYFolders([try makeMixedFolder()], toFolder: folderPath)
        let asked = await eventually(timeout: 60) { model.collectionQuestion != nil }
        XCTAssertTrue(asked)

        model.cancelCollectionQuestion()
        // The next import runs only once the cancelled one has ended.
        model.importFiles(urls: [try writeFolder(["After.txt": "Afterwards."], named: "After").appendingPathComponent("After.txt")], toFolder: folderPath)

        let finished = await eventually(timeout: 60) { !model.library.books.isEmpty }
        XCTAssertTrue(finished)
        XCTAssertEqual(model.library.books.map(\.format.rawValue), ["txt"])
    }

    /// With no unpacked book to bring in, nothing is asked: the refusal is
    /// told alone and the single file stays where it is.
    @MainActor
    func testAnUnsureLooseBookAloneAsksNothing() async throws {
        let model = try makeLibrary()
        let downloads = try writeFolder(
            Publications.wordDocument.merging(["Receipt.txt": "Two fenders, paid."]) { first, _ in first },
            named: "Office Downloads"
        )

        model.importDAISYFolders([downloads], toFolder: folderPath)

        let told = await eventually(timeout: 60) { model.showError }
        XCTAssertTrue(told)
        XCTAssertNil(model.collectionQuestion)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertTrue(model.errorMessage?.contains("Office Downloads") == true, model.errorMessage ?? "")
    }

    /// A folder with no single file is imported without a question.
    @MainActor
    func testAFolderWithoutSingleFilesAsksNothing() async throws {
        let model = try makeLibrary()
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Unpacked Only")

        model.importDAISYFolders([shelf], toFolder: folderPath)

        let finished = await eventually(timeout: 60) { model.library.books.count == 1 }
        XCTAssertTrue(finished)
        XCTAssertNil(model.collectionQuestion)
    }

    /// A library folder can be inside the folder the person picks. Stop
    /// before even creating a missing subfolder or a staging directory.
    @MainActor
    func testImportFolderCannotPublishBackIntoTheChosenFolder() async throws {
        let model = try makeLibrary()
        try TextMouthPaths.ensureLibrarySubfolder(folderPath)
        let chosen = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        _ = try DAISY.writeFolder(Publications.epub(), named: "Schedules", in: chosen)
        let before = try contents(of: chosen)
        XCTAssertThrowsError(try FileImportService.requireSeparateDestination(for: chosen, toFolder: folderPath))
        XCTAssertNoThrow(try FileImportService.requireSeparateDestination(for: chosen, toFolder: folderPath + " Two"))

        model.importDAISYFolders([chosen], toFolder: folderPath + "/Copies")

        let ended = await eventually(timeout: 15) { model.showError || !model.library.books.isEmpty }
        XCTAssertTrue(ended)
        XCTAssertTrue(model.showError)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertEqual(try contents(of: chosen), before)
    }

    /// An existing link at the destination can hide the overlap even if
    /// its subfolder has yet to be made.
    func testImportFolderChecksTheDestinationThroughLinks() throws {
        let chosen = try makeMixedFolder()
        try TextMouthPaths.ensureDirectoryStructure()
        let link = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: chosen)
        XCTAssertThrowsError(try FileImportService.requireSeparateDestination(for: chosen, toFolder: folderPath + "/Copies"))
    }

    /// Move the chosen folder and leave an unrelated file at its name,
    /// dropping any resource values cached when the folder was present.
    private func replaceFolder(_ shelf: inout URL, with bytes: Data) throws -> URL {
        try FileManager.default.moveItem(at: shelf, to: sources.appendingPathComponent("Moved"))
        let replacement = URL(fileURLWithPath: shelf.path)
        try bytes.write(to: replacement, options: .withoutOverwriting)
        shelf.removeAllCachedResourceValues()
        XCTAssertFalse(FolderContents.isFolder(shelf))
        return replacement
    }

    /// A file at the chosen name by the time the queue gets to it must
    /// neither enter the library nor become a candidate for deletion.
    @MainActor
    func testImportFolderRefusesAFileThatArrivesWhileWaiting() async throws {
        useAfterImportingBehavior(.askEachTime)
        let model = try makeLibrary()
        var shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Orders"), named: "Invoices.txt")
        let notes = Data("Private notes".utf8)
        let replacement = try replaceFolder(&shelf, with: notes)

        model.importDAISYFolders([shelf], toFolder: folderPath)
        let finished = await eventually(timeout: 15) { model.showError || !model.library.books.isEmpty }
        XCTAssertTrue(finished)
        XCTAssertTrue(model.showError)
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertEqual(try Data(contentsOf: replacement), notes)
    }

    /// A cloud move can put a file at the chosen folder's old path before
    /// publication. It must never reach After Importing a Book.
    @MainActor
    func testAFileThatReplacesTheFolderIsNeverOfferedForDeletion() throws {
        useAfterImportingBehavior(.askEachTime)
        let model = try makeLibrary()
        var shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Timetables"), named: "Downloads")
        let request = ImportRequest().importing(shelf)
        let result = importAll(try XCTUnwrap(look(through: shelf)))
        XCTAssertEqual(result.books.count, 1)
        XCTAssertFalse(result.keepsOriginal)
        let notes = Data("My notes".utf8)
        let replacement = try replaceFolder(&shelf, with: notes)

        model.completeZIPImport(result, originalURL: shelf, folderPath: folderPath, request: request)

        XCTAssertTrue(result.isFolder)
        XCTAssertTrue(model.importDecisions.isEmpty)
        XCTAssertEqual(try Data(contentsOf: replacement), notes)
    }

    /// A folder can move after the batch finishes, before its first ZIP starts.
    @MainActor
    func testAnArchiveStillWaitingInTheQueueChecksItsFolder() async throws {
        let model = try makeLibrary()
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Schedules"), named: "Books")
        let moved = try XCTUnwrap(sources).appendingPathComponent("Moved")
        let replacement = try writeFolder([:], named: "Other")
        for (folder, text) in [(shelf, "The chosen book."), (replacement, "Someone else's book.")] {
            let zip = try makeTemporaryZip(prefix: "Batch", entries: ["Book.txt": Data(text.utf8)])
            try FileManager.default.moveItem(at: zip, to: folder.appendingPathComponent("Book.zip"))
        }
        model.archiveReport = { _, result in
            guard result?.isFolder == true else { return }
            do {
                try FileManager.default.moveItem(at: shelf, to: moved)
                try FileManager.default.moveItem(at: replacement, to: shelf)
            } catch { XCTFail(error.localizedDescription) }
        }
        model.importDAISYFolders([shelf], toFolder: folderPath)
        guard await eventually(timeout: 60, { model.collectionQuestion != nil }) else { return XCTFail("Missing question") }
        model.answerFolder(.everything)
        let ended = await eventually(timeout: 60) { model.showError || model.library.books.count > 1 }
        XCTAssertTrue(ended)
        XCTAssertTrue(model.showError)
        XCTAssertEqual(model.library.books.map(\.format), [.epub])
    }

    /// Each ZIP of tracks comes in as one audiobook, as when chosen alone.
    @MainActor
    func testTwoZIPsOfTracksAfterImportEverythingAreTwoAudiobooks() async throws {
        let model = try makeLibrary()
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Zips")
        for (name, seconds) in [("Morning", 1.0), ("Evening", 2.0)] {
            try writeTracks(["\(name)/01.wav"], in: sources)
            try AudioTestFixtures.writeSilence(
                to: sources.appendingPathComponent("\(name)/02.wav"), duration: seconds + 1
            )
            var entries: [String: Data] = [:]
            for track in ["01.wav", "02.wav"] {
                entries[track] = try Data(contentsOf: sources.appendingPathComponent("\(name)/\(track)"))
            }
            let archive = try makeTemporaryZip(prefix: name, entries: entries)
            try FileManager.default.moveItem(at: archive, to: shelf.appendingPathComponent("\(name).zip"))
        }

        model.importDAISYFolders([shelf], toFolder: folderPath)
        let asked = await eventually(timeout: 60) { model.collectionQuestion != nil }
        XCTAssertTrue(asked)
        model.answerFolder(.everything)

        let finished = await eventually(timeout: 60) { model.library.books.count == 3 }
        XCTAssertTrue(finished)
        XCTAssertEqual(model.library.books.map(\.format.rawValue).sorted(), ["audio", "audio", "epub"])
    }

    /// Looking through a folder stops when the import is cancelled.
    func testLookingThroughAFolderCanBeCancelled() throws {
        let shelf = try writeFolder(DAISY.entries(Publications.epub(), inFolder: "Tidal Almanac"), named: "Stop")
        let cancellation = ImportCancellation()
        cancellation.cancel()

        // The `try` inside makes the closure one that throws.
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try look(through: shelf)) { XCTAssertTrue($0 is ImportCancelled, "\($0)") }
        }
    }

    // MARK: - Talking Books

    /// A folder that is a DAISY 3 talking book imports as the audiobook it
    /// is, as its ZIP does, and its folder is never offered for removal.
    func testADAISY3TalkingBookFolderImportsAsAnAudiobook() throws {
        let folder = sources.appendingPathComponent("Talking Timetables", isDirectory: true)
        for (path, data) in try DAISYPackageImportTests.talkingBookEntries() {
            let file = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let before = try contents(of: folder)

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertTrue(imported.isFromFolder)
        XCTAssertFalse(imported.mayDeleteOriginal)
        XCTAssertEqual(try contents(of: folder), before)
    }

    /// The same for a DAISY 2.02 talking book.
    func testADAISY202TalkingBookFolderImportsAsAnAudiobook() throws {
        let text = DAISY.navigationBook
            .filter { !$0.key.hasPrefix("audio/") }
            .mapValues { $0.replacingOccurrences(of: ".mp3", with: ".wav") }
        let folder = try writeFolder(text, named: "Talking Splices")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("audio"), withIntermediateDirectories: true
        )
        for (name, seconds) in [("part1.wav", 10.0), ("part2.wav", 11.0)] {
            try AudioTestFixtures.writeSilence(to: folder.appendingPathComponent("audio/\(name)"), duration: seconds)
        }

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(imported.book.title, "Notes on Rope Splicing")
    }

    /// A DAISY book with text and no audio keeps its text import.
    func testADAISYFolderWithoutAudioStaysText() throws {
        let folder = try writeFolder(DAISY.silentNavigationBook, named: "Quiet Splices")

        let imported = try FileImportService.importFolderItem(from: folder, toFolder: folderPath)

        XCTAssertEqual(imported.book.format, .daisy)
        XCTAssertTrue(imported.isFromFolder)
    }
}
