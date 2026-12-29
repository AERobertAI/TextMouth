#if os(macOS)
import PDFKit
import Security
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Books unlocked for now (FR41): a protected book's plain form is held in
/// memory while a window has it open, the parsers read it from there, and
/// nothing is written. Fixtures: a PDF locked by PDFKit and a ZIP locked by
/// the `zip` tool macOS ships, each made in this test's own folder.
final class UnlockedSourcesTests: XCTestCase {

    /// The folder this test's files are made in.
    private var folder = FileManager.default.temporaryDirectory

    /// The words the fixtures hold.
    private let words = "The sluice gate opens at dawn."

    override func setUpWithError() throws {
        folder = try makeSandboxDirectory("UnlockedSourcesTests")
    }

    /// A PDF holding `words`, locked with the user password "secret".
    private func lockedPDF() throws -> URL {
        let open = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        let document = try XCTUnwrap(PDFDocument(url: open))
        let url = folder.appendingPathComponent("Locked.pdf")
        XCTAssertTrue(document.write(to: url, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "owner"]))
        return url
    }

    /// A ZIP holding `notes.txt`, locked with ZipCrypto and the password "secret".
    private func lockedZIP() throws -> URL {
        let tool = "/usr/bin/zip"
        guard FileManager.default.isExecutableFile(atPath: tool) else { throw XCTSkip("zip is not here") }
        try words.write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let url = folder.appendingPathComponent("Locked.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-q", "-P", "secret", url.path, "notes.txt"]
        process.currentDirectoryURL = folder
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw XCTSkip("zip could not make the fixture") }
        return url
    }

    /// The names of the files in the test folder, to prove nothing was written.
    private func folderListing() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    // MARK: - PDF

    /// A locked PDF is found, refused, unlocked with the password, read, and refused again once released.
    func testALockedPDFReadsOnlyWhileUnlocked() throws {
        let url = try lockedPDF()
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .pdf), .pdf)
        XCTAssertThrowsError(try PDFTextParser.extract(from: url, recognizer: nil)) {
            guard case .passwordProtected? = $0 as? PDFParserError else { return XCTFail("\($0)") }
        }
        let before = try folderListing()

        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: url, format: .pdf, password: Secret("wrong"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }
        XCTAssertFalse(UnlockedSources.isUnlocked(url))

        try UnlockedSources.unlock(fileAt: url, format: .pdf, password: Secret("secret"))
        let extraction = try PDFTextParser.extract(from: url, recognizer: nil)
        XCTAssertTrue(extraction.markdown.contains("sluice gate"), extraction.markdown)

        UnlockedSources.release(url)
        XCTAssertFalse(UnlockedSources.isUnlocked(url))
        XCTAssertThrowsError(try PDFTextParser.extract(from: url, recognizer: nil))
        XCTAssertEqual(try folderListing(), before, "nothing was written beside the book")
    }

    /// The owner password opens a PDF too.
    func testTheOwnerPasswordUnlocksAPDF() throws {
        let url = try lockedPDF()
        try UnlockedSources.unlock(fileAt: url, format: .pdf, password: Secret("owner"))
        UnlockedSources.release(url)
    }

    /// A PDF with no password has nothing to unlock.
    func testAnOpenPDFIsNotProtected() throws {
        let open = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText(words, size: 14, at: CGPoint(x: 72, y: 700), in: context)
        }
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: open, format: .pdf))
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: open, format: .pdf, password: Secret("x"))) {
            XCTAssertEqual($0 as? UnlockFailure, .notProtected)
        }
    }

    /// A PDF that PDFKit wrote only in part, as on a full disk, which it
    /// doesn't report, never takes the place of the book (FU09).
    func testAPDFCutShortIsNotWhole() throws {
        let document = try XCTUnwrap(PDFDocument(url: lockedPDF()))
        XCTAssertTrue(document.unlock(withPassword: "secret"))
        let copy = folder.appendingPathComponent("Copy.pdf")
        XCTAssertTrue(document.write(to: copy, withOptions: [.userPasswordOption: "", .ownerPasswordOption: ""]))
        XCTAssertTrue(ProtectionRemoval.isWhole(copy, copyOf: document))

        let bytes = try Data(contentsOf: copy)
        for share in [0, 0.05, 0.5, 0.9] {
            try bytes.prefix(Int(Double(bytes.count) * share)).write(to: copy)
            XCTAssertFalse(ProtectionRemoval.isWhole(copy, copyOf: document), "\(share) of the file")
        }
        XCTAssertFalse(ProtectionRemoval.isWhole(try lockedPDF(), copyOf: document), "a copy that still asks for a password")
    }

    // MARK: - ZIP

    /// A locked ZIP is refused, then read from memory once unlocked, and refused again once released.
    func testALockedZIPReadsFromMemoryOnlyWhileUnlocked() throws {
        let url = try lockedZIP()
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .epub), .zip)
        XCTAssertThrowsError(try UnlockedSources.refuseIfLocked(at: url)) { XCTAssertTrue($0 is EncryptedArchiveError) }
        let before = try folderListing()

        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("nope"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }

        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        XCTAssertNoThrow(try UnlockedSources.refuseIfLocked(at: url))
        let archive = try UnlockedSources.openArchive(at: url)
        let entry = try XCTUnwrap(archive.file(at: "notes.txt"))
        let bytes = try ArchiveEntryReader.read(entry, in: archive).data
        XCTAssertEqual(String(decoding: bytes, as: UTF8.self), words)

        UnlockedSources.release(url)
        XCTAssertThrowsError(try UnlockedSources.refuseIfLocked(at: url))
        XCTAssertEqual(try folderListing(), before, "nothing was written beside the book")
    }

    /// Two windows hold one book: it stays unlocked until the second lets go.
    func testTheLastWindowToCloseLocksTheBook() throws {
        let url = try lockedZIP()
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        UnlockedSources.release(url)
        XCTAssertTrue(UnlockedSources.isUnlocked(url))
        UnlockedSources.release(url)
        XCTAssertFalse(UnlockedSources.isUnlocked(url))
        // A release with nothing held is harmless.
        UnlockedSources.release(url)
    }

    /// Work that needs the plain form to its end holds it itself (FU09); a
    /// book that is not unlocked gives it nothing to hold.
    func testAHoldOutlastsTheWindowThatUnlocked() throws {
        let url = try lockedZIP()
        XCTAssertFalse(UnlockedSources.hold(url))
        XCTAssertFalse(UnlockedSources.isUnlocked(url))
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        XCTAssertTrue(UnlockedSources.hold(url))
        UnlockedSources.release(url)
        XCTAssertNotNil(UnlockedSources.plainArchiveData(for: url), "the plain form went with the window")
        UnlockedSources.release(url)
        XCTAssertFalse(UnlockedSources.isUnlocked(url))
    }

    /// Each window of a book takes its hold along when the book's file moves.
    func testHoldsFollowAFileThatMoves() throws {
        let url = try lockedZIP()
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        XCTAssertTrue(UnlockedSources.hold(url))
        let moved = folder.appendingPathComponent("Moved.zip")
        try FileManager.default.moveItem(at: url, to: moved)

        UnlockedSources.moveHold(from: url, to: moved)
        XCTAssertTrue(UnlockedSources.isUnlocked(url), "the second window's hold")
        XCTAssertNotNil(UnlockedSources.plainArchiveData(for: moved))
        UnlockedSources.moveHold(from: url, to: moved)
        XCTAssertFalse(UnlockedSources.isUnlocked(url))

        UnlockedSources.release(moved)
        XCTAssertTrue(UnlockedSources.isUnlocked(moved), "two windows hold it")
        UnlockedSources.release(moved)
        XCTAssertFalse(UnlockedSources.isUnlocked(moved))
        // Nothing held is nothing to move.
        UnlockedSources.moveHold(from: url, to: moved)
        XCTAssertFalse(UnlockedSources.isUnlocked(moved))
    }

    /// A file that took the place of the one unlocked, as another Mac that
    /// shares the library can put it there, is never overwritten with the
    /// words of the one before it (FU09).
    func testAPasswordIsNotTakenOffAFileThatReplacedTheUnlockedOne() throws {
        let url = try lockedZIP()
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        defer { UnlockedSources.release(url) }
        var newer = try Data(contentsOf: url)
        newer.append(contentsOf: Data("a later version".utf8))
        try newer.write(to: url, options: .atomic)
        let before = try folderListing()

        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: url, format: .epub))
        XCTAssertEqual(try Data(contentsOf: url), newer)
        XCTAssertEqual(try folderListing(), before, "a plain copy was left")
    }

    /// Sync can replace an archive without changing its length or date.
    /// Its directory still names a valid entry, but it now has a new name.
    func testRemovalRefusesAnArchiveReplacedWithTheSameSizeAndDate() throws {
        let url = try lockedZIP()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        defer { UnlockedSources.release(url) }
        let old = try Data(contentsOf: url)
        var arrived = old
        let name = Data("notes.txt".utf8)
        for _ in 0..<2 {
            let range = try XCTUnwrap(arrived.range(of: name))
            arrived.replaceSubrange(range, with: Data("parts.txt".utf8))
        }
        XCTAssertEqual(arrived.count, old.count)
        try arrived.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        XCTAssertNil(UnlockedSources.plainArchiveData(for: url))
        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: url, format: .epub))
        XCTAssertEqual(try Data(contentsOf: url), arrived)
    }

    /// The checksum a removal gives the book is its new file's.
    func testARemovalReturnsTheNewFilesChecksum() throws {
        let url = try lockedZIP()
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        defer { UnlockedSources.release(url) }
        XCTAssertEqual(
            try ProtectionRemoval.removePassword(fromFileAt: url, format: .epub),
            try FileImportService.md5Hash(of: url)
        )
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: .epub))
    }

    /// A format that no password locks is never reported protected.
    func testAFormatWithNoSchemeIsNeverProtected() throws {
        let url = try lockedZIP()
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: .txt))
        // A signature-only look under a guessed format must not prevent
        // the importer from asking again with the actual format.
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .epub), .zip)
    }

    /// A file provider can replace a source without changing the size
    /// or date supplied to the library.
    func testDetectorRechecksAnotherFileOfTheSameSizeAndDate() throws {
        let url = try lockedZIP()
        let length = try Data(contentsOf: url).count
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let manager = FileManager.default
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .epub), .zip)
        let prior = try XCTUnwrap(FileIdentity(of: url))
        try SavedFile.write(Data(repeating: 0, count: length), to: url)
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        XCTAssertNotEqual(FileIdentity(of: url), prior)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: .epub))
    }

    /// The detector sees a file that was rewritten: what it kept goes with the old size and date.
    func testTheDetectorFollowsARewrittenFile() throws {
        let url = try lockedZIP()
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .epub), .zip)
        let plain = try makeTemporaryZip(prefix: "rewritten", entries: ["notes.txt": Data(words.utf8)])
        defer { try? FileManager.default.removeItem(at: plain) }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: plain)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: .epub))
    }

    /// Write to File refuses a protected EPUB, even unlocked, and leaves the file byte for byte as it was.
    func testWriteToFileRefusesAProtectedEPUB() throws {
        let url = try lockedZIP()
        let before = try Data(contentsOf: url)
        try UnlockedSources.unlock(fileAt: url, format: .epub, password: Secret("secret"))
        defer { UnlockedSources.release(url) }
        let metadata = EPUBMetadata(title: "T", author: "A", publisher: "", publicationDate: "", isbn: "", language: "", identifier: "", epubVersion: "")
        XCTAssertThrowsError(try EPUBParser.writeMetadata(metadata, to: url)) { XCTAssertTrue($0 is PasswordProtectedDocument, "\($0)") }
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(try folderListing().filter { $0.hasSuffix(".epub") }, [], "no copy was left")
    }

    /// The detector's answer is kept by path, size, and date: asking for it without looking finds
    /// nothing before the first look, the kept answer after, and nothing once the answer is forgotten.
    func testTheDetectorKeepsItsAnswerWithoutLookingAgain() throws {
        let url = try lockedZIP()
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: url))
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .epub), .zip)
        XCTAssertEqual(ProtectionDetector.keptScheme(ofFileAt: url), .zip)
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: folder.appendingPathComponent("gone.zip")))
        // Publication renames the file. The row looks up the new path
        // without opening it, and the old path must keep no answer.
        let published = folder.appendingPathComponent("Added.zip")
        try FileManager.default.moveItem(at: url, to: published)
        ProtectionDetector.didMoveFile(from: url, to: published)
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: url))
        XCTAssertEqual(ProtectionDetector.keptScheme(ofFileAt: published), .zip)
        ProtectionDetector.forget(published)
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: published))
    }

    /// A copy a crash left in a package is deleted by its exact name, and nothing else is.
    func testALeftoverPlainCopyIsSweptAndNothingElse() throws {
        let leftover = folder.appendingPathComponent(ProtectionRemoval.temporaryPrefix + UUID().uuidString)
        let keeper = folder.appendingPathComponent("Book.pdf")
        try Data("plain".utf8).write(to: leftover)
        try Data("book".utf8).write(to: keeper)
        XCTAssertEqual(ProtectionRemoval.removeLeftovers(among: try folderListing(), inPackageAt: folder), 1)
        XCTAssertEqual(try folderListing(), ["Book.pdf"])
    }

    /// The Keychain's list query follows the documented rules, which the in-memory fake cannot check:
    /// it asks for attributes, never for data together with every match (errSecParam for a password item),
    /// and it stays on this device's items.
    func testTheKeychainListQueryFollowsTheDocumentedRules() {
        let query = KeychainCredentialStore.listQuery()
        XCTAssertEqual(query[kSecMatchLimit as String] as? String, kSecMatchLimitAll as String)
        XCTAssertEqual(query[kSecReturnAttributes as String] as? Bool, true)
        XCTAssertNil(query[kSecReturnData as String], "data with every match is not allowed for password items")
        XCTAssertEqual(query[kSecAttrService as String] as? String, KeychainCredentialStore.service)
        XCTAssertEqual(query[kSecAttrSynchronizable as String] as? Bool, false)
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
    }

    // MARK: - Secrets and the store

    /// A password never prints itself, however it is interpolated or dumped.
    func testASecretPrintsNothingOfItself() {
        let secret = Secret("hunter2")
        XCTAssertEqual("\(secret)", "redacted")
        XCTAssertFalse(String(reflecting: secret).contains("hunter2"))
        XCTAssertFalse("\(Optional(secret) as Any)".contains("hunter2"))
    }

    /// Wiping leaves nothing behind.
    func testWipingEmptiesASecret() {
        var secret = Secret("hunter2")
        secret.wipe()
        XCTAssertTrue(secret.isEmpty)
    }

    /// Hosted tests get the in-memory store, so none can reach the Keychain.
    func testHostedTestsUseTheInMemoryStore() {
        XCTAssertTrue(CredentialStores.current is InMemoryCredentialStore)
    }

    /// The store remembers by book, replaces, forgets, and lists newest first.
    func testTheStoreKeepsPasswordsNewestFirst() {
        let store = InMemoryCredentialStore()
        store.remember(Secret("one"), forBook: "a")
        store.remember(Secret("two"), forBook: "b")
        store.remember(Secret("three"), forBook: "a")
        XCTAssertEqual(store.password(forBook: "a"), Secret("three"))
        XCTAssertEqual(store.rememberedPasswords(), [Secret("three"), Secret("two")])
        store.forget(forBook: "a")
        XCTAssertNil(store.password(forBook: "a"))
        XCTAssertEqual(store.rememberedPasswords(), [Secret("two")])
    }

    /// The answers kept between launches drop files that are gone (FU10).
    func testKeptLooksDropMissingFiles() throws {
        let folder = try makeSandboxDirectory("KeptLooks")
        let here = folder.appendingPathComponent("here.pdf")
        try Data().write(to: here)
        let gone = folder.appendingPathComponent("gone.pdf")
        XCTAssertEqual(ProtectionDetector.existingFilesOnly([here.path: 1, gone.path: 2]), [here.path: 1])
    }

    /// A store's writes asked for off the main thread happen in order (FU10).
    func testForgettingLaterWaitsForItsTurn() {
        let mine = InMemoryCredentialStore()
        let restore = CredentialStores.use(mine)
        defer { restore() }
        CredentialStores.writes.async { mine.remember(Secret("one"), forBook: "a") }
        CredentialStores.forgetLater(forBook: "a")
        CredentialStores.waitForWrites()
        XCTAssertNil(mine.password(forBook: "a"))
    }

    /// Quitting, and leaving the iPhone's app, wait for the Keychain: a password still to be forgotten stayed for good (FU10).
    @MainActor
    func testQuittingWaitsForAPasswordToBeForgotten() {
        let mine = InMemoryCredentialStore()
        let restore = CredentialStores.use(mine)
        defer { restore() }
        mine.remember(Secret("one"), forBook: "a")
        CredentialStores.forgetLater(forBook: "a")
        UnsavedChangesTerminationGuard.flushPendingWrites()
        XCTAssertNil(mine.password(forBook: "a"))
    }

    /// A test's own store is used until it puts the default back.
    func testATestCanReplaceTheStore() {
        let mine = InMemoryCredentialStore()
        let restore = CredentialStores.use(mine)
        XCTAssertTrue(CredentialStores.current as AnyObject === mine)
        restore()
        XCTAssertFalse(CredentialStores.current as AnyObject === mine)
    }

    /// Each scheme gets the encodings it can use, composed and decomposed, without repeats.
    func testPasswordEncodingsCoverTheForms() {
        let secret = Secret("p\u{E4}ss")
        let zip = PasswordEncoding.candidates(for: secret, scheme: .zipCrypto)
        XCTAssertTrue(zip.contains(Array("p\u{E4}ss".utf8)))
        XCTAssertTrue(zip.contains(Array("pa\u{308}ss".utf8)))
        XCTAssertTrue(zip.contains([0x70, 0xE4, 0x73, 0x73]), "Latin-1")
        XCTAssertEqual(Set(zip).count, zip.count)
        XCTAssertEqual(PasswordEncoding.candidates(for: Secret("ab"), scheme: .utf16LittleEndian), [[0x61, 0x00, 0x62, 0x00]])
        XCTAssertEqual(PasswordEncoding.candidates(for: Secret("ab"), scheme: .utf8), [[0x61, 0x62]])
    }
}
#endif
