#if os(macOS)
import os
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Protected and large collections (FR65, FR66): a ZIP or RAR archive of
/// books or tracks that has a password asks for it once, through
/// `CollectionQuestions`, and then imports as a plain one does; a RAR
/// archive too large for its stand-in is extracted straight to disk, as
/// separate books or one audiobook, as the person answers.
///
/// Protected ZIP archives come from `zip -P`, which macOS ships, so the
/// decryption is checked against a writer that is not TextMouth's; protected
/// RAR archives are made by hand (`RAR5Builder.encryptedFile`). A "large"
/// archive is a small one with a small stand-in limit, so nothing near 4 GB
/// is ever written.
final class CollectionImportTests: XCTestCase {

    // MARK: - Fixtures

    /// The password of every protected fixture.
    private let password = "tidewater-ledger"

    /// The folder this test's files are made in.
    private var folder = FileManager.default.temporaryDirectory

    /// The credential store put back when the test ends.
    private var restoreStore: (() -> Void)?

    /// The store this test's passwords are remembered in.
    private let store = InMemoryCredentialStore()

    override func setUpWithError() throws {
        folder = try makeSandboxDirectory("CollectionImport")
        restoreStore = CredentialStores.use(store)
    }

    override func tearDown() {
        restoreStore?()
        super.tearDown()
    }

    /// Two text books, as a collection holds them.
    private let twoBooks: [String: String] = [
        "Books/first.txt": "The first book.\n\nIt has two paragraphs.\n",
        "Books/second.md": "# The second book\n\nIt has a heading.\n"
    ]

    /// A ZIP archive named `name` of `files`, protected by `password` (the
    /// fixtures' own unless another is given) with ZipCrypto, written by
    /// `zip -P`, which adds them to an archive of that name made before;
    /// skips the test when `zip` cannot run.
    private func protectedZip(_ files: [String: String], named name: String, password: String? = nil) throws -> URL {
        let source = try DAISYPackageFixtures.writeFolder(files, named: "src-\(UUID().uuidString)", in: folder)
        let url = folder.appendingPathComponent(name)
        let zip = "/usr/bin/zip"
        guard FileManager.default.isExecutableFile(atPath: zip) else { throw XCTSkip("\(zip) is not here") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: zip)
        process.arguments = ["-q", "-r", "-P", password ?? self.password, url.path, "."]
        process.currentDirectoryURL = source
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw XCTSkip("\(zip) could not make the fixture") }
        return url
    }

    /// A RAR 5 archive named `name` of `files`, each encrypted with the
    /// password when `protected`, stored otherwise.
    private func rar(_ files: [(name: String, data: [UInt8])], named name: String, protected: Bool) throws -> URL {
        let blocks = try files.map { file in
            protected
                ? try RAR5Builder.encryptedFile(file.name, data: file.data, password: password)
                : RAR5Builder.file(file.name, data: file.data)
        }
        let url = folder.appendingPathComponent(name)
        try Data(RAR5Builder.archive(blocks)).write(to: url)
        return url
    }

    /// `twoBooks` as the RAR members `rar(_:named:protected:)` takes.
    private var twoBookMembers: [(name: String, data: [UInt8])] {
        twoBooks.keys.sorted().map { ($0, Array(twoBooks[$0, default: ""].utf8)) }
    }

    /// A choice in the password panel of `text`, remembered when `remember`.
    private func typed(_ text: String, remember: Bool = false) -> UnlockChoice {
        UnlockChoice(password: Secret(text), remember: remember, removePassword: false)
    }

    /// Imports `collection`, made from `url`, as the library does, and
    /// removes each book it adds when the test ends.
    private func importing(_ collection: CollectionArchive, chosen url: URL) throws -> CollectionImport {
        let imported = try FileImportService.importCollection(
            collection, chosen: url, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([], []) }, isCancelled: { false })
        let books: [Book]
        switch imported {
        case .book(let book): books = [book.book]
        case .batch(let result): books = result.books
        }
        for book in books {
            addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        return imported
    }

    /// The titles of the books a batch brought, in order; fails for one book.
    private func batchTitles(_ imported: CollectionImport, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        guard case .batch(let result) = imported else {
            XCTFail("one book, not a batch", file: file, line: line)
            return []
        }
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)", file: file, line: line)
        return result.books.map(\.title).sorted()
    }

    // MARK: - A Protected ZIP Collection (FR65)

    func testAProtectedZIPBatchImportsAfterOnePasswordPrompt() throws {
        let zip = try protectedZip(twoBooks, named: "Locked Books.zip")
        let questions = ScriptedCollectionQuestions(passwords: [typed(password, remember: true)])
        let collection = try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        defer { collection.remove() }

        // One panel, asked once, closed as unlocked.
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(questions.finishedCalls, [true])
        // The plain copy is read in its place, and named for it.
        let plain = try XCTUnwrap(collection.zipURL)
        XCTAssertNotEqual(plain, zip)
        XCTAssertEqual(plain.lastPathComponent, "Locked Books.zip")
        XCTAssertEqual(collection.original, zip)
        XCTAssertTrue(EncryptedArchiveGuard.encryptedNames(inFileAt: plain).isEmpty)

        XCTAssertEqual(batchTitles(try importing(collection, chosen: zip)), ["first", "second"])
        // Remembered under the archive's checksum, as a book's is under its own.
        XCTAssertEqual(store.password(forBook: try FileImportService.md5Hash(of: zip)), Secret(password))

        // The plain copy goes with its folder; the protected original stays as it was.
        collection.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath: plain.path))
        XCTAssertFalse(EncryptedArchiveGuard.encryptedNames(inFileAt: zip).isEmpty)
    }

    func testAWrongPasswordThenTheRightOneStaysInOnePanel() throws {
        let zip = try protectedZip(twoBooks, named: "Twice.zip")
        let questions = ScriptedCollectionQuestions(passwords: [typed("not it"), typed(password)])
        let collection = try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        // The second ask is the same panel, saying why the first did not open it.
        XCTAssertEqual(questions.failuresShown, [nil, ProtectionWording.wrongPassword])
        XCTAssertEqual(questions.finishedCalls, [true])
        // Nothing was remembered: Remember was off.
        XCTAssertTrue(store.rememberedPasswords().isEmpty)
        XCTAssertEqual(batchTitles(try importing(collection, chosen: zip)), ["first", "second"])
    }

    func testARememberedPasswordOpensACollectionWithoutAsking() throws {
        let zip = try protectedZip(twoBooks, named: "Known.zip")
        // A password remembered for another book, and a newer one that does not fit.
        store.remember(Secret(password), forBook: "another book")
        store.remember(Secret("a newer password"), forBook: "a newer book")
        let questions = ScriptedCollectionQuestions(passwords: [])
        let collection = try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertEqual(questions.failuresShown, [])
        // No password was typed, so the panel never said "Unlocked."
        XCTAssertEqual(questions.finishedCalls, [false])
        XCTAssertEqual(batchTitles(try importing(collection, chosen: zip)), ["first", "second"])
    }

    /// A protected ZIP with more bytes after its end than a comment can hold
    /// is asked about and imports whole. Its password went unnoticed, and the
    /// books from the first protected one on were lost without a word (B114).
    func testAProtectedZIPWithManyBytesAfterItsEndImportsWhole() throws {
        let zip = try protectedZip(twoBooks, named: "Padded.zip")
        try rewriteArchive(at: zip, as: .manyBytesAfter)
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        let collection = try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(batchTitles(try importing(collection, chosen: zip)), ["first", "second"])
    }

    /// A protected ZIP that counts a file fewer than it holds is refused as
    /// damaged: its plain copy would hold only the files counted, and import
    /// short without a word (B114).
    func testAProtectedZIPThatCountsAFileTooFewIsRefusedAsDamaged() throws {
        let zip = try protectedZip(twoBooks, named: "Miscounted.zip")
        let files = try XCTUnwrap(ZipCentralDirectory.records(ofFileAt: zip)).count
        try setRecordedEntryCount(UInt16(files - 1), in: zip)
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: { false })) {
            XCTAssertEqual($0.localizedDescription, "The archive is damaged, incomplete, or not a ZIP archive.")
        }
    }

    func testCancelInThePasswordPanelAddsNothing() throws {
        let zip = try protectedZip(twoBooks, named: "Declined.zip")
        let questions = ScriptedCollectionQuestions(passwords: [nil])
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: { false })) {
            XCTAssertEqual($0 as? CollectionImportDeclined, CollectionImportDeclined())
        }
        XCTAssertEqual(questions.finishedCalls, [false])
    }

    func testCancelPressedWhileThePasswordIsTriedAddsNothing() throws {
        let zip = try protectedZip(twoBooks, named: "Changed Mind.zip")
        // The right password, then Cancel while the panel says it is unlocking.
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)], cancelsWhileTrying: true)
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: { false })) {
            XCTAssertEqual($0 as? CollectionImportDeclined, CollectionImportDeclined())
        }
        XCTAssertEqual(questions.finishedCalls, [false])
    }

    /// Refuse unsupported protection in words, even though size now has
    /// its own explanation. No plain copy or second prompt is due.
    func testAProtectionTextMouthCannotOpenIsRefusedInWordsNotAsAnError() throws {
        let zip = try makeTemporaryZip(prefix: "Strong", entries: ["book.txt": Data("A book".utf8)])
        defer { try? FileManager.default.removeItem(at: zip) }
        try markEncrypted(["book.txt"], in: zip, strong: true)
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: { false })) {
            XCTAssertEqual(($0 as? EncryptedArchiveError)?.names, ["book.txt"])
            XCTAssertNotNil(($0 as? LocalizedError)?.errorDescription)
        }
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(questions.finishedCalls, [false])
    }

    /// A track larger than the protected ZIP reader can hold must not
    /// send the listener looking for a different password.
    func testAnOversizedProtectedTrackIsRefusedForItsSize() throws {
        let zip = try protectedZip(["track.mp3": "five!"], named: "Too Big.zip")
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        let tiny = ArchiveEntryLimits(audio: 4, text: 4)
        XCTAssertThrowsError(try ArchiveEntryLimits.$current.withValue(tiny) {
            try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        }) {
            XCTAssertEqual($0.localizedDescription, "Import failed: The file is too large for TextMouth to open.")
        }
        XCTAssertEqual(questions.finishedCalls, [false])
    }

    func testCancelStopsAPlainCopyBetweenItsEntries() throws {
        let zip = try protectedZip(twoBooks, named: "Stopped.zip")
        // Cancel is pressed once the copy has begun: the check before it passes.
        let checks = OSAllocatedUnfairLock(initialState: 0)
        let cancelledOnceBegun: ImportCancellationCheck = {
            checks.withLock { count in
                count += 1
                return count > 1
            }
        }
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: cancelledOnceBegun)) {
            XCTAssertTrue($0 is ImportCancelled, "\($0)")
        }
        // The decryptor asks before each entry, the first included.
        let file = folder.appendingPathComponent("stopped.zip")
        XCTAssertThrowsError(
            try ZipDecryptor.writePlainArchive(ofFileAt: zip, password: Secret(password), to: file, isCancelled: { true })
        ) {
            XCTAssertTrue($0 is ImportCancelled, "\($0)")
        }
    }

    func testAFileUnderASecondPasswordIsRefusedInWordsNotAsAnError() throws {
        // The first file is under the fixtures' password, a later one under another.
        _ = try protectedZip(["Books/first.txt": "The first book.\n"], named: "Two Keys.zip")
        let zip = try protectedZip(["Books/second.md": "# The second book\n"], named: "Two Keys.zip", password: "another key")
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        XCTAssertThrowsError(try CollectionArchive(of: zip, questions: questions, isCancelled: { false })) {
            XCTAssertEqual(($0 as? EncryptedArchiveError)?.names, ["Books/first.txt", "Books/second.md"])
            XCTAssertNotNil(($0 as? LocalizedError)?.errorDescription)
        }
        // The password fit the file it was checked on: asked once.
        XCTAssertEqual(questions.failuresShown, [nil])
    }

    func testAProtectedZIPWithNoOneToAskIsRefusedInWordsAsBefore() throws {
        let zip = try protectedZip(twoBooks, named: "Unasked.zip")
        let collection = try CollectionArchive(of: zip, questions: nil, isCancelled: { false })
        XCTAssertEqual(collection.zipURL, zip)
        XCTAssertNil(collection.original)
        XCTAssertThrowsError(try FileImportService.importZip(from: zip)) {
            XCTAssertTrue(($0 as? ImportFailure)?.localizedDescription.contains("protected by a password") == true, "\($0)")
        }
    }

    func testAProtectedDAISYZIPImportsAsOneBook() throws {
        let zip = try protectedZip(DAISYPackageFixtures.packageBook, named: "Ferry Timetables.zip")
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        let collection = try CollectionArchive(of: zip, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        guard case .book(let imported) = try importing(collection, chosen: zip) else {
            return XCTFail("a DAISY book is one book")
        }
        XCTAssertEqual(imported.book.format, .daisy)
        XCTAssertEqual(imported.book.title, "Ferry Timetables of the Outer Sound")
        XCTAssertEqual(questions.failuresShown, [nil])
    }

    // MARK: - A Protected RAR Collection (FR65)

    /// A tight allowance for automatic attempts must leave the password
    /// panel usable, even if a remembered password would have opened it.
    func testACollectionAsksOnceWhenRememberedPasswordsUseTheAllowance() throws {
        let url = try rar(twoBookMembers, named: "Ledger.rar", protected: true)
        store.remember(Secret(password), forBook: "another book")
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)])
        let automatic = ArchiveKeyBudget(rounds: 1)
        let collection = try automatic.sharing {
            try CollectionArchive(of: url, questions: questions, isCancelled: { false })
        }
        defer { collection.remove() }
        XCTAssertTrue(automatic.refused)
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(questions.finishedCalls, [true])
        XCTAssertEqual(batchTitles(try importing(collection, chosen: url)), ["first", "second"])
    }

    func testAProtectedRARBatchImportsAfterOnePasswordPrompt() throws {
        let url = try rar(twoBookMembers, named: "Locked Books.rar", protected: true)
        let questions = ScriptedCollectionQuestions(passwords: [typed("wrong"), typed(password)])
        let collection = try CollectionArchive(of: url, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        // RAR 5's check value tells a wrong password at once.
        XCTAssertEqual(questions.failuresShown, [nil, ProtectionWording.wrongPassword])
        XCTAssertEqual(questions.finishedCalls, [true])
        XCTAssertEqual(try XCTUnwrap(collection.zipURL).lastPathComponent, "Locked Books.zip")
        XCTAssertEqual(batchTitles(try importing(collection, chosen: url)), ["first", "second"])
    }

    func testAProtectedRARSampleOpensWithItsPassword() throws {
        // A sample written by RAR itself, with AES and its password "password".
        let locked = try copyOfFormatSample("rar/password_aes.rar")
        let questions = ScriptedCollectionQuestions(passwords: [typed("password")])
        let collection = try CollectionArchive(of: locked, questions: questions, isCancelled: { false })
        defer { collection.remove() }
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(batchTitles(try importing(collection, chosen: locked)), ["hello"])
    }

    /// A protected set of volumes asks for its password once for all of them, says when it is wrong, and names the
    /// volumes it was read from, also where the headers hide everything until then. Cancel at the question, and Cancel
    /// while the volumes are unpacked, leave nothing behind.
    func testAProtectedSetOfVolumesAsksOnce() throws {
        let work = ArchiveExtractionDirectory.defaultParent
        /// The working folders there are.
        func folders() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []) }
        for set in ["encrypted_multivol", "header_encrypted_stored_multivol"] {
            let names = (1...3).map { "\(set).part\($0).rar" }
            for name in names { try FileManager.default.copyItem(at: RARSamples.url(name), to: folder.appendingPathComponent(name)) }
            let first = folder.appendingPathComponent(names[0])
            let questions = ScriptedCollectionQuestions(passwords: [typed("not it"), typed("password")])
            let collection = try CollectionArchive(of: first, questions: questions, isCancelled: { false })
            XCTAssertEqual(questions.failuresShown, [nil, ProtectionWording.wrongPassword], set)
            XCTAssertEqual(questions.finishedCalls, [true], set)
            XCTAssertEqual(collection.laterFiles.map(\.lastPathComponent), Array(names.dropFirst()), set)
            collection.remove()

            let before = folders()
            let declined = ScriptedCollectionQuestions(passwords: [typed("not it"), nil])
            XCTAssertThrowsError(try CollectionArchive(of: first, questions: declined, isCancelled: { false }), set) {
                XCTAssertTrue($0 is CollectionImportDeclined, "\($0)")
            }
            let cancelled = ScriptedCollectionQuestions(passwords: [typed("password")])
            let checks = OSAllocatedUnfairLock(initialState: 0)
            XCTAssertThrowsError(try CollectionArchive(of: first, questions: cancelled, isCancelled: {
                checks.withLock { $0 += 1; return $0 > 1 }
            }), set) {
                XCTAssertTrue($0 is ImportCancelled, "\($0)")
            }
            XCTAssertEqual(folders().subtracting(before), [], set)
        }
    }

    func testAPasswordIsProvenByTheFileQuickestToUnpackNotTheSmallest() {
        let salt = RAREncryption.rar3(salt: [UInt8](1...8))
        func file(_ size: Int64, solid: Bool = false, packed: Bool = true, encrypted: Bool = true) -> RARMember {
            RARMember(
                name: "f\(size)", unpackedSize: size, isSolid: solid,
                compression: packed ? .packed(.v29) : .stored, encryption: encrypted ? salt : nil)
        }
        // The smallest file ends a solid run: unpacking it unpacks the large
        // one before it too, so the large one alone is quicker.
        XCTAssertEqual(CollectionArchive.quickestProof(among: [file(1_000_000), file(10, solid: true)]), 0)
        // A new run, or a stored file, costs only its own bytes.
        XCTAssertEqual(CollectionArchive.quickestProof(among: [file(1_000_000), file(10, solid: true), file(5_000)]), 2)
        XCTAssertEqual(CollectionArchive.quickestProof(among: [file(1_000_000), file(10, solid: true), file(20, packed: false)]), 2)
        // A plain file proves nothing, though the run counts it.
        XCTAssertEqual(CollectionArchive.quickestProof(among: [file(1_000_000, encrypted: false), file(10, solid: true)]), 1)
        XCTAssertNil(CollectionArchive.quickestProof(among: [file(10, encrypted: false)]))
        // What the proof costs: the run's files before it, and its own size.
        XCTAssertEqual(
            CollectionArchive.cheapestProof(among: [file(1_000_000, encrypted: false), file(10, solid: true)]),
            OwnArchiveProof(index: 1, bytesBefore: 1_000_000, size: 10))
        XCTAssertEqual(
            CollectionArchive.cheapestProof(among: [file(1_000_000), file(10, solid: true), file(20, packed: false)]),
            OwnArchiveProof(index: 2, bytesBefore: 0, size: 20))
    }

    // MARK: - A Large RAR Collection (FR66)

    func testALargeRARAsksHowToImportItAndIsExtractedStraightToDisk() throws {
        let url = try rar(twoBookMembers, named: "Big Shelf.rar", protected: false)
        let questions = ScriptedCollectionQuestions(passwords: [], handling: .separateBooks)
        // A limit below the archive's size makes it large without gigabytes.
        let collection = try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })
        defer { collection.remove() }
        // No stand-in is written: the archive itself is read.
        XCTAssertNil(collection.zipURL)
        let declared = twoBookMembers.reduce(Int64(0)) { $0 + Int64($1.data.count) }
        XCTAssertEqual(questions.largeQuestions.map(\.size), [declared])
        XCTAssertEqual(questions.largeQuestions.map(\.suggested), [.separateBooks])
        XCTAssertEqual(batchTitles(try importing(collection, chosen: url)), ["first", "second"])
    }

    func testALargeProtectedRAROfTracksBecomesOneAudiobook() throws {
        var members: [(name: String, data: [UInt8])] = []
        for name in ["01 Arrival.wav", "02 Departure.wav"] {
            let track = folder.appendingPathComponent(name)
            try AudioTestFixtures.writeSilence(to: track, duration: 0.5)
            members.append(("Talks/\(name)", Array(try Data(contentsOf: track))))
        }
        let url = try rar(members, named: "Harbour Talks.rar", protected: true)
        let questions = ScriptedCollectionQuestions(passwords: [typed(password)], handling: .oneAudiobook)
        let collection = try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })
        defer { collection.remove() }
        // The password first, then the size: one panel, closed once.
        XCTAssertEqual(questions.failuresShown, [nil])
        XCTAssertEqual(questions.largeQuestions.map(\.suggested), [.oneAudiobook])
        XCTAssertEqual(questions.finishedCalls, [true])
        guard case .book(let imported) = try importing(collection, chosen: url) else {
            return XCTFail("the tracks are one audiobook")
        }
        XCTAssertEqual(imported.book.title, "Harbour Talks")
        XCTAssertEqual(imported.book.format, .audio)
        XCTAssertEqual(imported.book.sourceFilePath, url.path)
    }

    func testCancelInTheLargeQuestionAddsNothing() throws {
        let url = try rar(twoBookMembers, named: "Declined Shelf.rar", protected: false)
        let questions = ScriptedCollectionQuestions(passwords: [], handling: nil)
        XCTAssertThrowsError(try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })) {
            XCTAssertEqual($0 as? CollectionImportDeclined, CollectionImportDeclined())
        }
    }

    func testALargeRARItsExtractionWouldRefuseIsRefusedBeforeItAsks() throws {
        let url = try rar(twoBookMembers, named: "Too Many.rar", protected: false)
        let questions = ScriptedCollectionQuestions(passwords: [], handling: .separateBooks)
        // A budget of one entry: the extraction would refuse the archive's two.
        var limits = ArchiveLimits.standard
        limits.maximumEntries = 1
        XCTAssertThrowsError(try ArchiveLimits.$current.withValue(limits) {
            try CollectionArchive(of: url, questions: questions, standInLimit: 64, isCancelled: { false })
        }) {
            XCTAssertEqual($0 as? ArchiveBudgetError, .tooManyEntries(count: 2, limit: 1, withNestedArchives: false))
        }
        // Never asked a question whose answer could not be kept.
        XCTAssertTrue(questions.largeQuestions.isEmpty)
        XCTAssertEqual(questions.finishedCalls, [false])
    }

    func testALargeRARWithNoOneToAskImportsAsItsContentsSuggest() throws {
        let url = try rar(twoBookMembers, named: "Quiet Shelf.rar", protected: false)
        let collection = try CollectionArchive(of: url, questions: nil, standInLimit: 64, isCancelled: { false })
        guard case .largeArchive(_, let handling) = collection.form else { return XCTFail("a large archive") }
        XCTAssertEqual(handling, .separateBooks)
    }

    func testAStandInFitsByItsDeclaredSizesAndHeaders() throws {
        let archive = try RARSamples.open(volumeBytes: [RAR5Builder.archive(twoBookMembers.map { RAR5Builder.file($0.name, data: $0.data) })])
        // Every entry costs its bytes, two headers, a descriptor, and its name twice; the end record 22 bytes.
        // In steps: Xcode 26.0.1 on GitHub times out type-checking it as one expression.
        var exact: Int64 = 22
        for member in twoBookMembers {
            let headers: Int = 30 + 46 + 16 + 1
            let names: Int = 2 * member.name.utf8.count
            exact += Int64(headers + names + member.data.count)
        }
        XCTAssertTrue(ArchiveStandIn.fits(archive, limit: exact))
        XCTAssertFalse(ArchiveStandIn.fits(archive, limit: exact - 1))
        XCTAssertTrue(ArchiveStandIn.fits(archive))
    }

    // MARK: - The Pieces Shared With Books

    func testAPlainCopyWrittenToAFileIsTheOneMadeInMemory() throws {
        let zip = try protectedZip(twoBooks, named: "Same.zip")
        let file = folder.appendingPathComponent("plain.zip")
        try ZipDecryptor.writePlainArchive(ofFileAt: zip, password: Secret(password), to: file)
        XCTAssertEqual(try Data(contentsOf: file), try ZipDecryptor.decrypt(archiveAt: zip, password: Secret(password)))
    }

    func testAZIPPasswordIsCheckedWithoutMakingTheArchivePlain() throws {
        let zip = try protectedZip(twoBooks, named: "Checked.zip")
        XCTAssertNoThrow(try ZipDecryptor.check(password: Secret(password), forArchiveAt: zip))
        XCTAssertThrowsError(try ZipDecryptor.check(password: Secret("nope"), forArchiveAt: zip)) {
            XCTAssertEqual($0 as? ZipDecryptor.Failure, .wrongPassword)
        }
    }

    func testRememberedPasswordsAreTriedOwnFirstThenNewestFirst() {
        // A collection's key is the checksum of a file that may be gigabytes:
        // it is not read while nothing is remembered.
        var keysRead = 0
        func key() -> String? {
            keysRead += 1
            return "book"
        }
        XCTAssertTrue(store.candidates(forBook: key()).isEmpty)
        XCTAssertEqual(keysRead, 0)
        store.remember(Secret("own"), forBook: "book")
        store.remember(Secret("older"), forBook: "older book")
        store.remember(Secret("newest"), forBook: "newest book")
        store.remember(Secret("own"), forBook: "same password, other book")
        XCTAssertEqual(store.candidates(forBook: "book").map(\.text), ["own", "newest", "older"])
        XCTAssertEqual(store.candidates(forBook: nil).map(\.text), ["own", "newest", "older"])
    }

    func testAnAnswerCountsOnceAndACancelAnswersAWaitingQuestion() {
        let answer = CollectionAnswer<LargeCollectionHandling>()
        answer.give(.oneAudiobook)
        answer.give(.separateBooks)
        XCTAssertEqual(answer.wait(for: ImportCancellation()), .oneAudiobook)

        // A cancelled import answers nil at once, never waiting.
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertNil(CollectionAnswer<UnlockChoice>().wait(for: cancellation))
    }

    @MainActor
    func testTheLibrarysPanelStaysUpBetweenAttemptsAndGoesWhenDone() throws {
        let model = LibraryViewModel(initializeServices: false)
        let id = UUID()
        let first = CollectionAnswer<UnlockChoice>()
        model.askCollectionPassword(id: id, name: "Locked.zip", failure: nil, answer: first)
        model.submitCollectionPassword(typed("wrong"))
        guard case .password(let working, _) = model.collectionQuestion?.kind else { return XCTFail("the password panel") }
        XCTAssertTrue(working.isWorking)
        XCTAssertEqual(first.wait(for: ImportCancellation())?.password, Secret("wrong"))

        // The same panel says why, with the field cleared for a new try.
        model.askCollectionPassword(id: id, name: "Locked.zip", failure: ProtectionWording.wrongPassword, answer: CollectionAnswer())
        guard case .password(let again, _) = model.collectionQuestion?.kind else { return XCTFail("the password panel") }
        XCTAssertEqual(model.collectionQuestion?.id, id)
        XCTAssertEqual(again.wrongAttempts, 1)
        XCTAssertEqual(again.failure, ProtectionWording.wrongPassword)
        XCTAssertFalse(again.isWorking)

        // Another archive's end leaves it; its own end takes it away.
        model.endCollectionQuestion(id: UUID(), unlocked: true)
        XCTAssertNotNil(model.collectionQuestion)
        model.endCollectionQuestion(id: id, unlocked: true)
        XCTAssertNil(model.collectionQuestion)

        // Cancel while a password is tried is kept, though the answer was given.
        let tried = CollectionAnswer<UnlockChoice>()
        model.askCollectionPassword(id: id, name: "Locked.zip", failure: nil, answer: tried)
        model.submitCollectionPassword(typed(password))
        model.cancelCollectionQuestion()
        XCTAssertNil(model.collectionQuestion)
        XCTAssertEqual(tried.wait(for: ImportCancellation())?.password, Secret(password))
        XCTAssertTrue(tried.wasCancelled)
    }

    /// The overlay's Cancel takes an archive's question away, and nothing
    /// said that the import had ended (B85). The question's own Cancel, which
    /// the listener presses in its sheet, still adds no words.
    @MainActor
    func testTheOverlaysCancelAtAnArchivesQuestionIsToldOf() throws {
        let zip = try protectedZip(twoBooks, named: "Two Locked Books.zip")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()

        /// What is heard of the archive's import, which `cancel` ends as it asks for the password.
        func heard(after cancel: () -> Void) -> [String] {
            recordingAnnouncements {
                model.importZipAsync(from: zip, toFolder: "")
                XCTAssertTrue(eventually(within: 30) { model.collectionQuestion != nil }, "the archive never asked")
                cancel()
                waitForQueuedImports(in: model)
                waitForWordsAfterAnswers(in: model)
            }.announcements.map(\.message)
        }

        // The question says its title as it comes up.
        let asked = "Unlock “Two Locked Books.zip”"
        XCTAssertEqual(heard { model.cancelCollectionQuestion() }, [asked])
        XCTAssertEqual(heard { model.cancelImports() }, [asked, "Cancelling...", "Import cancelled."])
        XCTAssertNil(model.collectionQuestion)
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertTrue(model.library.books.isEmpty)
    }

    @MainActor
    func testTheLargeQuestionAnswersOnceAndCancelAnswersNil() {
        let model = LibraryViewModel(initializeServices: false)
        let answer = CollectionAnswer<LargeCollectionHandling>()
        model.askLargeCollection(id: UUID(), name: "Big.rar", unpackedSize: 5_000_000_000, suggested: .oneAudiobook, answer: answer)
        model.answerLargeCollection(.separateBooks)
        XCTAssertNil(model.collectionQuestion)
        XCTAssertEqual(answer.wait(for: ImportCancellation()), .separateBooks)

        let declined = CollectionAnswer<LargeCollectionHandling>()
        model.askLargeCollection(id: UUID(), name: "Big.rar", unpackedSize: 5_000_000_000, suggested: .oneAudiobook, answer: declined)
        model.cancelCollectionQuestion()
        XCTAssertNil(declined.wait(for: ImportCancellation()))
        // VoiceOver's escape in the sheet is the Cancel of the question it shows.
        let escaped = CollectionAnswer<LargeCollectionHandling>()
        model.askLargeCollection(id: UUID(), name: "Big.rar", unpackedSize: 5_000_000_000, suggested: .oneAudiobook, answer: escaped)
        model.cancelImportSheet()
        XCTAssertNil(model.collectionQuestion)
        XCTAssertTrue(escaped.wasCancelled)
        XCTAssertEqual(
            CollectionWording.largeQuestion(name: "Big.rar", size: 5_000_000_000),
            "“Big.rar” unpacks to 5 GB. Import it as separate books, or its tracks as one audiobook?")
    }
}

// MARK: - Answers Given by the Test

/// Answers a collection's questions from a script, in order, and records
/// what was asked: never waits, and answers Cancel once the script runs out.
final class ScriptedCollectionQuestions: CollectionQuestions {
    /// The passwords to give, in order; nil is Cancel.
    private var passwords: [UnlockChoice?]
    /// The answer to a large archive's question; nil is Cancel.
    private let handlingAnswer: LargeCollectionHandling?
    /// The failure shown with each password asked for (nil the first time).
    private(set) var failuresShown: [String?] = []
    /// The large archives' questions asked: their sizes and suggestions.
    private(set) var largeQuestions: [(size: Int64, suggested: LargeCollectionHandling)] = []
    /// What each `finished(unlocked:)` said.
    private(set) var finishedCalls: [Bool] = []
    /// Whether Cancel is pressed while the first password given is tried.
    private let cancelsWhileTrying: Bool

    init(passwords: [UnlockChoice?], handling: LargeCollectionHandling? = nil, cancelsWhileTrying: Bool = false) {
        self.passwords = passwords
        handlingAnswer = handling
        self.cancelsWhileTrying = cancelsWhileTrying
    }

    var wasCancelledAfterAnswering: Bool {
        cancelsWhileTrying && !failuresShown.isEmpty
    }

    func password(forCollection name: String, failure: String?) -> UnlockChoice? {
        failuresShown.append(failure)
        return passwords.isEmpty ? nil : passwords.removeFirst()
    }

    func handling(ofLargeCollection name: String, unpackedSize: Int64, suggested: LargeCollectionHandling) -> LargeCollectionHandling? {
        largeQuestions.append((unpackedSize, suggested))
        return handlingAnswer
    }

    func finished(unlocked: Bool) {
        finishedCalls.append(unlocked)
    }
}

extension CollectionArchive {
    /// The ZIP archive the import reads, or nil for a large RAR archive read as itself.
    var zipURL: URL? {
        if case .zip(let url) = form { return url }
        return nil
    }
}
#endif
