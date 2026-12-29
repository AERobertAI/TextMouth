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
            XCTAssertTrue(LegacyWordEncryption.canRemovePassword(from: encrypted), name)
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
            // This sample reserves an unused Data stream filled with zeros.
            XCTAssertEqual(try saved.stream(named: "Data"), try original.stream(named: "Data"))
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
            (main, table.patched(at: 20, to: 0)), (main, table.patched(at: 24, to: 0)),
            (main, table.patched(at: 28, to: 1_048_576)), (main, table.patched(at: 32, to: 0)),
            (main, table.patched(at: verifier, to: 0)), (main, table.patched(at: verifier, to: 1_048_576))
        ] {
            let damaged = CompoundFileBuilder(streams: [("WordDocument", Array(document)), ("1Table", Array(header))]).build().data
            XCTAssertFalse(LegacyWordEncryption.isOpenable(damaged))
        }
    }

    /// Zero is a legal spelling of 40 bits here. Neither spelling may
    /// open this particular 128-bit document with a mismatched header.
    func testCryptoAPIRecognizesTheDefaultKeySizeButStillChecksTheVerifier() throws {
        let source = try CompoundFile(sample("poi-cryptoapi.doc"))
        let document = try XCTUnwrap(source.stream(named: "WordDocument"))
        let table = try XCTUnwrap(source.stream(named: "1Table"))
        XCTAssertEqual(try OLEBytes(table).u32(28), 128)
        for size in [0, 40] {
            let header = table.patched(at: 28, to: size)
            let file = CompoundFileBuilder(streams: [("WordDocument", Array(document)), ("1Table", Array(header))]).build().data
            XCTAssertTrue(LegacyWordEncryption.isOpenable(file))
            XCTAssertThrowsError(try LegacyWordEncryption.decrypt(file, password: Secret("password"))) {
                XCTAssertEqual($0 as? LegacyWordEncryption.Failure, .wrongPassword)
            }
        }
    }

    /// Both Word schemes distinguish a password mismatch from file damage.
    func testAWrongWordPasswordIsSaid() throws {
        for name in ["poi-rc4.doc", "poi-cryptoapi.doc"] {
            XCTAssertThrowsError(try LegacyWordEncryption.decrypt(sample(name), password: Secret("wrong")), name) { error in
                XCTAssertEqual(error as? LegacyWordEncryption.Failure, .wrongPassword, name)
            }
        }
    }

    /// Without its password the document is refused in the password's words, by the reader and by the look for its pictures.
    /// The counts in its FIB are encrypted too, and would pass for damage if they were read first.
    func testTheReaderRefusesALockedWordDocument() throws {
        XCTAssertThrowsError(try WordDocumentReader.html(from: sample("poi-rc4.doc"), includesPages: false)) { error in
            XCTAssertTrue(error is PasswordProtectedDocument, "\(error)")
        }
        XCTAssertThrowsError(try OfficeArtPictures(at: formatSampleURL("protected/poi-rc4.doc"))) { error in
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

    /// The public protected samples have no presentation. This one-page
    /// slide contains one draw:text-box with one paragraph. Python's zlib,
    /// hashlib and cryptography made its content.xml independently of Swift.
    func testAnEncryptedSlideReadsFromMemoryAndFromThePlainPackage() throws {
        let type = XCTestCase.odpMediaType
        let xml = """
        <m:manifest xmlns:m="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" m:version="1.2">
          <m:file-entry m:full-path="/" m:media-type="\(type)"/>
          <m:file-entry m:full-path="content.xml" m:media-type="text/xml" m:size="461">
            <m:encryption-data m:checksum-type="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0#sha256-1k"
                m:checksum="3NoCNME24jCVvBg26vHkghseF88VxGOriW5c2BvK38g=">
              <m:algorithm m:algorithm-name="http://www.w3.org/2001/04/xmlenc#aes256-cbc"
                  m:initialisation-vector="AQIDBAUGBwgJCgsMDQ4PEA=="/>
              <m:key-derivation m:key-derivation-name="PBKDF2" m:key-size="32" m:iteration-count="1024"
                  m:salt="AgMEBQYHCAkKCwwNDg8QEQ=="/>
              <m:start-key-generation m:start-key-generation-name="http://www.w3.org/2000/09/xmldsig#sha256" m:key-size="32"/>
            </m:encryption-data>
          </m:file-entry>
        </m:manifest>
        """
        let part = try XCTUnwrap(Data(base64Encoded: """
        JbYyCZeILNaIrEs4otgWX6uWSP/28malcxENwhjbX28jRjtQPMeXJPL7QPuoSoK1nIDDm/ZCKUVt9veUr/FH0jD1LIVEKRma\
        yvyNbpVy1Ouwayrsi4Sy2l245Zdi/VlBf5lqO4HaFiUYbdUEFA1wdBcOn9ud4YULaKOrDwvUTU7paILMr5dp+7iSmKclxFq8\
        X67w1d1W3k2EfAfPg+vIECNfVs0SfZy8oa8hsZQwRhOlk89Ay2N0Pzia+2AEo7pS2lmh1JTO5sjTlToI7RsjdA==
        """))
        let locked = try makeSlidePackage(parts: [
            "mimetype": Data(type.utf8), "content.xml": part, "META-INF/manifest.xml": Data(xml.utf8)
        ], named: "Meeting.odp")
        let plain = locked.deletingLastPathComponent().appendingPathComponent("Plain.odp")
        XCTAssertThrowsError(try SlideDeckReader.deck(at: locked)) { XCTAssertTrue($0 is PasswordProtectedDocument) }
        try UnlockedSources.unlock(fileAt: locked, format: .slides, password: Secret("test"))
        defer { UnlockedSources.release(locked) }
        try XCTUnwrap(UnlockedSources.plainArchiveData(for: locked)).write(to: plain)
        for url in [locked, plain] {
            let deck = try SlideDeckReader.deck(at: url)
            XCTAssertEqual(deck.slides.first?.blocks, [slideParagraph("Minutes from Tuesday")])
        }
    }

    /// A password mismatch must remain distinct from damage for either cipher.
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
            XCTAssertTrue(error.localizedDescription.contains("Argon2id"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("LibreOffice"), error.localizedDescription)
        }
    }

    /// Newer LibreOffice keeps the whole document in encrypted-package.
    /// There is no visible content.xml for the sheet or slide reader to find.
    func testArgon2idIsExplainedForSpreadsheetsAndSlides() throws {
        let source = try formatSampleURL("protected/libreoffice-argon2.odt")
        let archive = try XCTUnwrap(UnlockedSources.archiveOpenedForReading(at: source))
        let part = try XCTUnwrap(archive.file(at: "encrypted-package"))
        let encrypted = try ArchiveEntryReader.read(part, in: archive).data
        let manifest = try entry("META-INF/manifest.xml", of: source)
        let refusal = PasswordProtectedDocument(isNewerKind: true)
        for kind in ["spreadsheet", "presentation"] {
            let type = "application/vnd.oasis.opendocument.\(kind)"
            let xml = manifest.replacingOccurrences(of: "application/vnd.oasis.opendocument.text", with: type)
            let url = try makeODT(entries: [
                TestZIPEntry("mimetype", Data(type.utf8)),
                TestZIPEntry("encrypted-package", encrypted),
                TestZIPEntry("META-INF/manifest.xml", Data(xml.utf8))
            ])
            if kind == "spreadsheet" {
                XCTAssertThrowsError(try SpreadsheetReader.extractMarkdown(from: url)) {
                    XCTAssertEqual($0 as? PasswordProtectedDocument, refusal)
                }
            } else {
                XCTAssertThrowsError(try SlideDeckReader.deck(at: url)) {
                    XCTAssertEqual($0 as? PasswordProtectedDocument, refusal)
                }
            }
        }
    }

    // MARK: - The Manifest and the Other Parts

    /// Make one change to a real encrypted package. Keep the original
    /// ciphertext so a test of a later part reaches it with a valid password.
    private func changedPackage(
        from sample: String = "libreoffice-aes.ods",
        _ edit: (inout String, inout [TestZIPEntry]) throws -> Void
    ) throws -> URL {
        let source = try formatSampleURL("protected/\(sample)")
        let archive = try XCTUnwrap(UnlockedSources.archiveOpenedForReading(at: source))
        let path = "META-INF/manifest.xml"
        var manifest = try entry(path, of: source)
        var parts: [TestZIPEntry] = []
        for part in archive.entries where part.path != path {
            if part.path.hasSuffix("/") {
                parts.append(.folder(part.path))
            } else {
                parts.append(TestZIPEntry(part.path, try ArchiveEntryReader.read(part, in: archive).data))
            }
        }
        try edit(&manifest, &parts)
        parts.append(TestZIPEntry(path, Data(manifest.utf8)))
        return try makeODT(entries: parts)
    }

    /// ODF spells these algorithms both as short names and as complete
    /// identifiers. Either spelling must read the same sheet, with any prefix.
    func testLongOpenDocumentNamesAndAnotherManifestPrefixOpen() throws {
        let namespace = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"
        let url = try changedPackage(from: "libreoffice-blowfish.ods") { xml, _ in
            xml = xml.replacingOccurrences(of: "xmlns:manifest=", with: "xmlns:m=")
                .replacingOccurrences(of: "<manifest:", with: "<m:")
                .replacingOccurrences(of: "</manifest:", with: "</m:")
                .replacingOccurrences(of: " manifest:", with: " m:")
                .replacingOccurrences(of: "Blowfish CFB", with: namespace + "#blowfish")
                .replacingOccurrences(of: "PBKDF2", with: namespace + "#pbkdf2")
                .replacingOccurrences(of: "SHA1/1K", with: namespace + "#sha1-1k")
        }
        XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: url), .openable)
        let data = try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test"))
        let plain = try makeSandboxDirectory("OldOfficeAliases").appendingPathComponent("Sheet.ods")
        try data.write(to: plain)
        XCTAssertTrue(try SpreadsheetReader.extractMarkdown(from: plain).contains("2"))
    }

    /// An extension's field with the same name, or a different algorithm
    /// with the same suffix, cannot give directions for changing the file.
    func testOnlyManifestAlgorithmsAndAttributesDescribeAnEncryptedPart() throws {
        for (old, replacement) in [
            ("http://www.w3.org/2001/04/xmlenc#aes256-cbc", "urn:example:other#aes256-cbc"),
            ("<manifest:algorithm ", "<z:algorithm xmlns:z=\"urn:example:other\" "),
            ("manifest:key-derivation-name=", "xmlns:o=\"urn:example:other\" o:key-derivation-name="),
            ("manifest:media-type=\"text/xml\"", "")
        ] {
            let url = try changedPackage { xml, _ in
                let range = try XCTUnwrap(xml.range(of: old))
                xml.replaceSubrange(range, with: replacement)
            }
            XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test")), old)
        }
    }

    /// The manifest is untrusted even if the password is right. Bad sizes
    /// and work factors are refused before deriving a key.
    func testInvalidManifestParametersCannotOpen() throws {
        let tooMuchSalt = Data(repeating: 0, count: 1_048_576).base64EncodedString()
        for (field, value) in [
            ("iteration-count", "2000000000"), ("salt", ""), ("salt", tooMuchSalt),
            ("key-size", "0"), ("key-size", "1048576"), ("key-size", "x"), ("size", "0")
        ] {
            let url = try changedPackage { manifest, _ in
                let fieldStart = "manifest:\(field)=\""
                let position = try XCTUnwrap(manifest.range(of: fieldStart)).upperBound
                let end = try XCTUnwrap(manifest[position...].firstIndex(of: "\""))
                manifest.replaceSubrange(position..<end, with: value)
            }
            XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test")), field)
            if field != "size" { XCTAssertNotEqual(OpenDocumentDecryptor.protection(ofFileAt: url), .openable, field) }
        }
    }

    /// Neither a failed parse nor the last of two entries of the same
    /// name may supply instructions for rewriting a file.
    func testIncompleteAndDuplicateManifestsAreRefused() throws {
        let end = "</manifest:manifest>"
        let duplicate = #"<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>"#
        for tail in ["", duplicate + end] {
            let url = try changedPackage { manifest, _ in manifest = manifest.replacingOccurrences(of: end, with: tail) }
            XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test")))
        }
        let oversized = try changedPackage { _, _ in }
        try setRecordedSize(of: "META-INF/manifest.xml", in: oversized, to: 200_000_000)
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: oversized, password: Secret("test")))
        XCTAssertThrowsError(try DocumentSourceCheck.refuseEncryptedOpenDocument(at: oversized))
    }

    /// Keep comments intact, even those containing an apparent tag, and
    /// remove a real encryption element however far apart its tags stand.
    func testManifestRewriteOnlyRemovesEncryptionElements() throws {
        let comment = "<!-- <manifest:encryption-data/> -->"
        let url = try changedPackage { manifest, _ in
            let algorithm = try XCTUnwrap(manifest.range(of: "<manifest:algorithm ")).lowerBound
            manifest.insert(contentsOf: String(repeating: " ", count: 4200), at: algorithm)
            manifest = manifest.replacingOccurrences(of: "</manifest:manifest>", with: comment + "</manifest:manifest>")
        }
        let data = try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test"))
        let result = try makeSandboxDirectory("OldOfficeManifest").appendingPathComponent("Plain.ods")
        try data.write(to: result)
        let manifest = try entry("META-INF/manifest.xml", of: result)
        XCTAssertTrue(manifest.contains(comment))
        XCTAssertFalse(manifest.replacingOccurrences(of: comment, with: "").contains("encryption-data"))
        XCTAssertFalse(DocumentSourceCheck.isEncryptedOpenDocument(result))
    }

    /// A picture unneeded for reading still belongs to the listener. Its
    /// bytes must survive, with the stored mimetype back at the start.
    func testMixedEncryptionKeepsPlainAttachmentsAndStoresMimetypeFirst() throws {
        let path = "Pictures/diagram.bin"
        let picture = Data([0, 2, 8, 16, 255])
        let url = try changedPackage { manifest, parts in
            let end = "</manifest:manifest>"
            let item = "<manifest:file-entry manifest:full-path=\"\(path)\" manifest:media-type=\"application/octet-stream\"/>"
            manifest = manifest.replacingOccurrences(of: end, with: item + end)
            let mime = try XCTUnwrap(parts.first { $0.path == "mimetype" })
            parts.removeAll { $0.path == "mimetype" }
            parts.append(TestZIPEntry(path, picture))
            parts.append(mime)
        }
        let data = try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test"))
        let result = try makeSandboxDirectory("OldOfficeMixed").appendingPathComponent("Plain.ods")
        try data.write(to: result)
        let records = try XCTUnwrap(ZipCentralDirectory.records(ofFileAt: result))
        let mime = try XCTUnwrap(records.first)
        XCTAssertEqual(mime.name, "mimetype")
        XCTAssertEqual(mime.localHeaderOffset, 0)
        XCTAssertEqual(mime.method, 0)
        XCTAssertTrue(mime.extra.isEmpty)
        let archive = try XCTUnwrap(UnlockedSources.archiveOpenedForReading(at: result))
        let attachment = try XCTUnwrap(archive.file(at: path))
        XCTAssertEqual(try ArchiveEntryReader.read(attachment, in: archive).data, picture)
        XCTAssertTrue(try entry("content.xml", of: result).contains("Sheet3"))
    }

    /// An entry declared but missing, listed twice, or present with a bad
    /// checksum cannot be silently dropped, even if the book reads without it.
    func testAWholePackageIsRequiredBeforeRewritingIt() throws {
        let absent = try changedPackage { manifest, _ in
            let end = "</manifest:manifest>"
            let item = #"<manifest:file-entry manifest:full-path="note.bin" manifest:media-type="application/octet-stream"/>"#
            manifest = manifest.replacingOccurrences(of: end, with: item + end)
        }
        let duplicate = try changedPackage { _, entries in
            let copy = try XCTUnwrap(entries.first { $0.path == "mimetype" })
            entries.append(copy)
        }
        let broken = try changedPackage { _, _ in }
        try setRecordedChecksum(of: "mimetype", in: broken, to: 0)
        for url in [absent, duplicate, broken] {
            XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test")))
        }
    }

    /// The manifest and central directory call this part content.xml.
    /// A different name at the part itself leaves the rewrite ambiguous.
    func testAConflictingLocalNameCannotBeRewritten() throws {
        let url = try changedPackage { _, _ in }
        var data = try Data(contentsOf: url)
        // The helper writes the manifest last. The first occurrence of
        // this part's name is in its own local header.
        let name = try XCTUnwrap(data.range(of: Data("content.xml".utf8)))
        data.replaceSubrange(name, with: Data("content.bin".utf8))
        try data.write(to: url)
        let records = try XCTUnwrap(ZipCentralDirectory.records(ofFileAt: url))
        XCTAssertTrue(records.contains { $0.name == "content.xml" })
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret("test"))) {
            XCTAssertEqual($0 as? ZipDecryptor.Failure, .damaged)
        }
    }
}
