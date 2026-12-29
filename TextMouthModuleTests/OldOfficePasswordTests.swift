import XCTest
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Word 97-2003 and OpenDocument files with a password (FR41): public samples
/// of LibreOffice and Apache POI, each decrypted also by a second
/// implementation (openssl and Python's hashlib) with the same result, read
/// by the readers; the scheme this reader does not open; and damaged files,
/// each of which must end in an error and never a crash.
final class OldOfficePasswordTests: XCTestCase {

    // MARK: - Helpers

    /// The bytes of the sample `name` in `format-samples/protected`.
    private func sample(_ name: String) throws -> Data {
        try Data(contentsOf: formatSampleURL("protected/\(name)"))
    }

    /// The plain package of the OpenDocument sample `name`, written to a file of its own.
    private func plainPackage(of name: String, password: String) throws -> URL {
        let plain = try OpenDocumentDecryptor.decrypt(
            archiveAt: formatSampleURL("protected/\(name)"), password: Secret(password)
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OldOffice-\(UUID().uuidString).odt")
        try plain.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// The text of the entry `path` of the archive at `url`.
    private func entry(_ path: String, of url: URL) throws -> String {
        let archive = try XCTUnwrap(UnlockedSources.archiveOpenedForReading(at: url))
        let entry = try XCTUnwrap(archive.file(at: path))
        return String(decoding: try ArchiveEntryReader.read(entry, in: archive, limit: DocumentByteLimit.current).data, as: UTF8.self)
    }

    // MARK: - Word 97-2003

    /// Office 97's RC4 and RC4 CryptoAPI both open, and the plain file is read
    /// by the Word reader with no password anywhere.
    func testBothWordSchemesOpenAndRead() throws {
        for (name, password, words) in [
            ("poi-rc4.doc", "tika", "This is an encrypted Word 2007 File."),
            ("poi-cryptoapi.doc", "password", "This is a test")
        ] {
            let encrypted = try sample(name)
            XCTAssertTrue(LegacyWordEncryption.isOpenable(encrypted), name)
            XCTAssertFalse(LegacyWordEncryption.locksProperties(encrypted), name)
            let plain = try LegacyWordEncryption.decrypt(encrypted, password: Secret(password))
            XCTAssertEqual(plain.count, encrypted.count, "streams are written over in place: \(name)")
            XCTAssertFalse(LegacyWordEncryption.isOpenable(plain), name)
            XCTAssertTrue(try WordDocumentReader.html(from: plain, includesPages: false).contains(words), name)
            // Keep both summary streams and the application information. The
            // unused table header must no longer contain the password verifier.
            let original = try CompoundFile(encrypted)
            let saved = try CompoundFile(plain)
            let main = try XCTUnwrap(original.stream(named: "WordDocument"))
            let length = try OLEBytes(main).u32(14)
            let table = try XCTUnwrap(saved.stream(named: "1Table"))
            XCTAssertEqual(table.prefix(length), Data(repeating: 0, count: length))
            XCTAssertEqual(saved.rootEntries, original.rootEntries)
            for stream in ["\u{5}SummaryInformation", "\u{5}DocumentSummaryInformation", "\u{1}CompObj"] {
                XCTAssertEqual(try saved.stream(named: stream), try XCTUnwrap(original.stream(named: stream)))
            }
        }
    }

    /// Neither a flag alone nor a real verifier in front of a plain story
    /// makes that story encrypted. Reject the result before a caller holds it.
    func testAnEncryptionFlagCannotTurnAPlainStoryIntoAnUnlockedDocument() throws {
        let input = try sample("poi-cryptoapi.doc")
        let source = try CompoundFile(input)
        let clear = try CompoundFile(LegacyWordEncryption.decrypt(input, password: Secret("password")))
        let main = try XCTUnwrap(source.stream(named: "WordDocument"))
        let plain = try XCTUnwrap(clear.stream(named: "WordDocument"))
        let table = try XCTUnwrap(source.stream(named: "1Table"))
        let flags = try OLEBytes(main).u16(10)
        let claimed = plain.patched(at: 10, to: flags, width: 2)
        for document in [claimed, main.prefix(68) + plain.dropFirst(68)] {
            let file = CompoundFileBuilder(streams: [("WordDocument", Array(document)), ("1Table", Array(table))]).build().data
            XCTAssertThrowsError(try LegacyWordEncryption.decrypt(file, password: Secret("password")))
        }
    }

    /// A damaged header should not send the reader to the password panel.
    func testOnlyACompleteWordHeaderCanAskForAPassword() throws {
        let file = try CompoundFile(sample("poi-cryptoapi.doc"))
        let main = try XCTUnwrap(file.stream(named: "WordDocument"))
        let table = try XCTUnwrap(file.stream(named: "1Table"))
        let size = try OLEBytes(main).u32(14)
        let verifier = 12 + (try OLEBytes(table).u32(8))
        for (document, header) in [
            (main.patched(at: 0, to: 1, width: 2), table), (main.patched(at: 2, to: 1, width: 2), table),
            (main.patched(at: 14, to: size + 1), table), (main, table.patched(at: 4, to: 0x20)),
            (main, table.patched(at: 28, to: 0)), (main, table.patched(at: 28, to: 1_048_576)),
            (main, table.patched(at: verifier, to: 0)), (main, table.patched(at: verifier, to: 1_048_576))
        ] {
            let damaged = CompoundFileBuilder(streams: [("WordDocument", Array(document)), ("1Table", Array(header))]).build().data
            XCTAssertFalse(LegacyWordEncryption.isOpenable(damaged))
        }
    }

    func testAWrongWordPasswordIsSaid() throws {
        for name in ["poi-rc4.doc", "poi-cryptoapi.doc"] {
            XCTAssertThrowsError(try LegacyWordEncryption.decrypt(sample(name), password: Secret("wrong")), name) { error in
                XCTAssertEqual(error as? LegacyWordEncryption.Failure, .wrongPassword, name)
            }
        }
    }

    /// Without its password the document is refused in the password's words.
    func testTheReaderRefusesALockedWordDocument() throws {
        XCTAssertThrowsError(try WordDocumentReader.html(from: sample("poi-rc4.doc"), includesPages: false)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
    }

    // MARK: - OpenDocument

    /// The PBKDF2-HMAC-SHA1 of RFC 6070 (two rounds), which OpenDocument's keys are made with.
    func testTheKeyDerivationMatchesRFC6070() throws {
        let key = try ZipDecryptor.derivedKey(Array("password".utf8), salt: Array("salt".utf8), rounds: 2, length: 20)
        XCTAssertEqual(key.map { String(format: "%02x", $0) }.joined(), "ea6c014dc72d6f8ccd1ed92ace1d41f0d8de8957")
    }

    /// Both formats reach the same bounded derivation, even when called
    /// without a manifest. Reject bad lengths before allocating or casting.
    func testKeySizesSaltAndWorkAreBounded() {
        for (salt, rounds, length) in [(0, 2, 16), (1_048_576, 2, 16), (16, 2_000_000_000, 16), (16, 2, 0), (16, 2, 1_048_576)] {
            let bytes = [UInt8](repeating: 1, count: salt)
            XCTAssertThrowsError(try ZipDecryptor.derivedKey([1], salt: bytes, rounds: rounds, length: length)) {
                XCTAssertEqual($0 as? ZipDecryptor.Failure, .unsupported)
            }
        }
    }

    /// AES with a SHA-256 checksum, AES with many stored and deflated entries,
    /// and the old Blowfish, each opened to what the second implementation read.
    func testEachOpenDocumentCipherOpens() throws {
        for (name, password, path, words) in [
            ("libreoffice-aes-sha256.odt", "password", "content.xml", ">secret</text:p>"),
            ("libreoffice-aes.ods", "test", "content.xml", "<table:table table:name=\"Sheet3\""),
            ("libreoffice-blowfish.ods", "test", "content.xml", "<text:p>2</text:p>")
        ] {
            let url = try formatSampleURL("protected/\(name)")
            XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: url), .openable, name)
            let plain = try plainPackage(of: name, password: password)
            XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: plain), .none, name)
            XCTAssertTrue(try entry(path, of: plain).contains(words), name)
            XCTAssertTrue(try entry("mimetype", of: plain).hasPrefix("application/vnd.oasis.opendocument"), name)
            XCTAssertFalse(try entry("META-INF/manifest.xml", of: plain).contains("encryption-data"), name)
        }
    }

    /// The plain package is read by the OpenDocument reader as any other.
    func testAnUnlockedDocumentReads() throws {
        let url = try plainPackage(of: "libreoffice-aes-sha256.odt", password: "password")
        XCTAssertTrue(try ODTDocumentReader.html(of: url, includesPages: false).contains("secret"))
    }

    func testAWrongOpenDocumentPasswordIsSaid() throws {
        for name in ["libreoffice-aes-sha256.odt", "libreoffice-blowfish.ods"] {
            XCTAssertThrowsError(try plainPackage(of: name, password: "wrong"), name) { error in
                XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .wrongPassword, name)
            }
        }
    }

    /// The newer scheme is told apart, and its refusal says how to save the file without a password.
    func testArgon2idIsRefusedWithItsOwnWords() throws {
        let url = try formatSampleURL("protected/libreoffice-argon2.odt")
        XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: url), .newer)
        XCTAssertThrowsError(try DocumentSourceCheck.refuseEncryptedOpenDocument(at: url)) { error in
            XCTAssertEqual(error as? PasswordProtectedDocument, PasswordProtectedDocument(isNewerKind: true))
            XCTAssertTrue(error.localizedDescription.contains("LibreOffice"), error.localizedDescription)
        }
    }

    // MARK: - Damaged files

    /// Random changes of 2,000 bytes in each sample end in a result or an error, never a crash.
    func testDamagedFilesEndInAnError() throws {
        var generator = SeededBytes(seed: 41)
        for name in ["poi-rc4.doc", "poi-cryptoapi.doc"] {
            var bytes = [UInt8](try sample(name))
            for _ in 0..<2000 { bytes[generator.next(bytes.count)] = UInt8(generator.next(256)) }
            _ = try? LegacyWordEncryption.decrypt(Data(bytes), password: Secret("password"))
        }
        for name in ["libreoffice-aes-sha256.odt", "libreoffice-aes.ods", "libreoffice-blowfish.ods"] {
            var bytes = [UInt8](try sample(name))
            for _ in 0..<2000 { bytes[generator.next(bytes.count)] = UInt8(generator.next(256)) }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("OldOffice-\(UUID().uuidString).odt")
            try Data(bytes).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try? OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test"))
        }
    }
}

/// The same "random" numbers on every run, so a failure can be met again.
private struct SeededBytes {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// A number below `bound`.
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}
