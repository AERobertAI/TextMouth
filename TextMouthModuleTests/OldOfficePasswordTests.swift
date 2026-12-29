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

    /// LibreOffice's Argon2id + AES-256-GCM wholesome encryption is recognized
    /// as openable, and decrypts cleanly for both LibreOffice's experimental
    /// `loext` spelling and ODF 1.5's `manifest` spelling. An unknown scheme
    /// (such as PGP) stays refused in the standard password-protected words.
    func testArgon2idOpensAndUnknownSchemeStaysRefused() throws {
        // Real LibreOffice 24.2 fixture is detected as openable from its manifest.
        let sampleURL = try formatSampleURL("protected/libreoffice-argon2.odt")
        XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: sampleURL), .openable)
        XCTAssertThrowsError(try DocumentSourceCheck.refuseEncryptedOpenDocument(at: sampleURL)) { error in
            XCTAssertEqual(error as? PasswordProtectedDocument, PasswordProtectedDocument())
        }

        // Open both the loext and ODF 1.5 manifest spellings using CryptoKit-sealed packages.
        let innerURL = try makeODT(body: "<text:p>Wholesome secret</text:p>")
        let innerBytes = try Data(contentsOf: innerURL)
        for useODF15 in [false, true] {
            let locked = try makeArgon2ODFPackage(innerPackage: innerBytes, useODF15Names: useODF15)
            XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: locked), .openable)
            let plain = try OpenDocumentDecryptor.decrypt(archiveAt: locked, password: Secret(Self.argon2TestPassword))
            XCTAssertEqual(plain, innerBytes)
            let plainURL = locked.deletingLastPathComponent().appendingPathComponent("Argon2Plain-\(useODF15).odt")
            try plain.write(to: plainURL)
            addTeardownBlock { try? FileManager.default.removeItem(at: plainURL) }
            XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: plainURL), .none)
            XCTAssertTrue(try ODTDocumentReader.html(of: plainURL, includesPages: false).contains("Wholesome secret"))
        }

        // An unknown KDF (PGP) remains .unknown and refuses with the standard words.
        let pgpManifest = """
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">
         <manifest:file-entry manifest:full-path="encrypted-package" manifest:media-type="application/vnd.oasis.opendocument.text" manifest:size="64">
          <manifest:encryption-data>
           <manifest:algorithm manifest:algorithm-name="http://www.w3.org/2009/xmlenc11#aes256-gcm" manifest:initialisation-vector="\(Self.argon2TestNonce.base64EncodedString())"/>
           <manifest:key-derivation manifest:key-derivation-name="PGP" manifest:key-size="32"/>
          </manifest:encryption-data>
         </manifest:file-entry>
        </manifest:manifest>
        """
        let pgpURL = try makeODT(entries: [
            TestZIPEntry("mimetype", Data("application/vnd.oasis.opendocument.text".utf8)),
            TestZIPEntry("encrypted-package", Data(repeating: 0, count: 64)),
            TestZIPEntry("META-INF/manifest.xml", Data(pgpManifest.utf8))
        ])
        XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: pgpURL), .unknown)
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: pgpURL, password: Secret("test"))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .unsupported)
        }
        XCTAssertThrowsError(try DocumentSourceCheck.refuseEncryptedOpenDocument(at: pgpURL)) { error in
            XCTAssertEqual(error as? PasswordProtectedDocument, PasswordProtectedDocument())
        }
    }

    /// Wholesome Argon2id spreadsheets and presentations refuse while locked
    /// and read through their normal readers once decrypted.
    func testArgon2idWorksForSpreadsheetsAndSlides() throws {
        // Spreadsheet (.ods)
        let odsType = "application/vnd.oasis.opendocument.spreadsheet"
        let odsContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.3">
         <office:body><office:spreadsheet>
          <table:table table:name="Budget"><table:table-row><table:table-cell office:value-type="string">\
        <text:p>Quarterly total</text:p></table:table-cell></table:table-row></table:table>
         </office:spreadsheet></office:body>
        </office:document-content>
        """
        let innerODS = try Data(contentsOf: try makeODT(entries: [
            TestZIPEntry("mimetype", Data(odsType.utf8)),
            TestZIPEntry("content.xml", Data(odsContent.utf8))
        ]))
        let lockedODS = try makeArgon2ODFPackage(innerPackage: innerODS, mediaType: odsType)
        XCTAssertThrowsError(try SpreadsheetReader.extractMarkdown(from: lockedODS)) {
            XCTAssertEqual($0 as? PasswordProtectedDocument, PasswordProtectedDocument())
        }
        try UnlockedSources.unlock(fileAt: lockedODS, format: .spreadsheet, password: Secret(Self.argon2TestPassword))
        defer { UnlockedSources.release(lockedODS) }
        XCTAssertTrue(try SpreadsheetReader.extractMarkdown(from: lockedODS).contains("Quarterly total"))

        // Presentation (.odp)
        let odpType = XCTestCase.odpMediaType
        let odpContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:version="1.3">
         <office:body><office:presentation>
          <draw:page draw:name="page1"><draw:frame><draw:text-box><text:p>Board agenda</text:p></draw:text-box></draw:frame></draw:page>
         </office:presentation></office:body>
        </office:document-content>
        """
        let innerODP = try Data(contentsOf: try makeSlidePackage(parts: [
            "mimetype": Data(odpType.utf8),
            "content.xml": Data(odpContent.utf8)
        ], named: "Inner.odp"))
        let lockedODP = try makeArgon2ODFPackage(innerPackage: innerODP, mediaType: odpType)
        XCTAssertThrowsError(try SlideDeckReader.deck(at: lockedODP)) {
            XCTAssertEqual($0 as? PasswordProtectedDocument, PasswordProtectedDocument())
        }
        try UnlockedSources.unlock(fileAt: lockedODP, format: .slides, password: Secret(Self.argon2TestPassword))
        defer { UnlockedSources.release(lockedODP) }
        let deck = try SlideDeckReader.deck(at: lockedODP)
        XCTAssertEqual(deck.slides.first?.blocks, [slideParagraph("Board agenda")])
    }

    /// Wrong password, tampered GCM authentication tag, and inconsistent
    /// leading nonce are each refused without revealing plaintext.
    func testArgon2idWrongPasswordDamagedTagAndBadNonceAreRefused() throws {
        let innerBytes = try Data(contentsOf: try makeODT(body: "<text:p>Private</text:p>"))
        let valid = try makeArgon2ODFPackage(innerPackage: innerBytes)
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: valid, password: Secret("wrong"))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .wrongPassword)
        }

        // Flip one bit in the 16-byte GCM authentication tag at the end.
        let badTag = try makeArgon2ODFPackage(innerPackage: innerBytes, mutateEncryptedBlob: { blob in
            let last = blob.index(before: blob.endIndex)
            blob[last] ^= 0x01
        })
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: badTag, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .wrongPassword)
        }

        // Flip one bit in the leading 12-byte nonce copy: fails as damaged before KDF.
        let badNonce = try makeArgon2ODFPackage(innerPackage: innerBytes, mutateEncryptedBlob: { blob in
            blob[blob.startIndex] ^= 0x80
        })
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: badNonce, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .damaged)
        }
    }

    /// Claims over each Argon2id limit or below RFC 9106's minimums are refused
    /// before deriving a key, with `.unknown` / `.unsupported`.
    func testArgon2idParameterLimitsInManifestAreRefusedBeforeWork() throws {
        let innerBytes = try Data(contentsOf: try makeODT(body: "<text:p>Bounded</text:p>"))
        let cases: [(label: String, iterations: Int, memoryKiB: Int, lanes: Int)] = [
            ("memory over 256 MiB", 3, Argon2id.maxMemoryKiB + 1, 4),
            ("memory below 8*p", 3, 31, 4),
            ("lanes over 16", 3, 256, Argon2id.maxLanes + 1),
            ("zero lanes", 3, 64, 0),
            ("passes over 10", Argon2id.maxIterations + 1, 64, 4),
            ("zero passes", 0, 64, 4)
        ]
        for entry in cases {
            let url = try makeArgon2ODFPackage(
                innerPackage: innerBytes,
                iterations: entry.iterations,
                memoryKiB: entry.memoryKiB,
                lanes: entry.lanes
            )
            XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: url), .unknown, entry.label)
            XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: url, password: Secret(Self.argon2TestPassword)), entry.label) { error in
                XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .unsupported, entry.label)
            }
            XCTAssertThrowsError(try DocumentSourceCheck.refuseEncryptedOpenDocument(at: url), entry.label) { error in
                XCTAssertEqual(error as? PasswordProtectedDocument, PasswordProtectedDocument(), entry.label)
            }
        }
    }

    /// An inner package that is itself protected (ODF manifest encryption or
    /// ZIP encryption), claims a different mimetype, or is not a ZIP is refused.
    func testArgon2idRefusesProtectedOrMismatchedInnerPackage() throws {
        // 1. Nested ODF manifest-encrypted package inside encrypted-package.
        let nestedODF = try sample("libreoffice-aes.ods")
        let nestedODFURL = try makeArgon2ODFPackage(
            innerPackage: nestedODF,
            mediaType: "application/vnd.oasis.opendocument.spreadsheet"
        )
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: nestedODFURL, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .unsupported)
        }

        // 2. Nested wholesome Argon2id package inside encrypted-package.
        let plainInner = try Data(contentsOf: try makeODT(body: "<text:p>Double</text:p>"))
        let onceWrapped = try Data(contentsOf: try makeArgon2ODFPackage(innerPackage: plainInner))
        let twiceWrapped = try makeArgon2ODFPackage(innerPackage: onceWrapped)
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: twiceWrapped, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .unsupported)
        }

        // 3. Nested ZIP-level encrypted inner package (general purpose bit 0 set).
        let baseInnerURL = try makeODT(body: "<text:p>ZipBit</text:p>")
        var zipEncryptedInner = try Data(contentsOf: baseInnerURL)
        // Set bit 0 (encrypted) in the central directory record of content.xml.
        let cdSig = Data([0x50, 0x4B, 0x01, 0x02])
        let contentName = Data("content.xml".utf8)
        var searchStart = zipEncryptedInner.startIndex
        var patched = false
        while let headerRange = zipEncryptedInner.range(of: cdSig, in: searchStart..<zipEncryptedInner.endIndex) {
            let base = headerRange.lowerBound
            let nameLen = Int(zipEncryptedInner[base + 28]) | (Int(zipEncryptedInner[base + 29]) << 8)
            let nameRange = (base + 46)..<min(base + 46 + nameLen, zipEncryptedInner.endIndex)
            if zipEncryptedInner[nameRange] == contentName {
                zipEncryptedInner[base + 8] |= 0x01
                patched = true
                break
            }
            searchStart = headerRange.upperBound
        }
        XCTAssertTrue(patched)
        let zipEncryptedOuter = try makeArgon2ODFPackage(innerPackage: zipEncryptedInner)
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: zipEncryptedOuter, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? ZipDecryptor.Failure, .unsupported)
        }

        // 4. Inner package claims a different mimetype than the outer package.
        let mismatchedOuter = try makeArgon2ODFPackage(
            innerPackage: plainInner,
            mediaType: "application/vnd.oasis.opendocument.spreadsheet"
        )
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: mismatchedOuter, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? OpenDocumentDecryptor.Failure, .damaged)
        }

        // 5. Inner payload is not a ZIP archive.
        let notAZipOuter = try makeArgon2ODFPackage(innerPackage: Data("plain text, not a zip".utf8))
        XCTAssertThrowsError(try OpenDocumentDecryptor.decrypt(archiveAt: notAZipOuter, password: Secret(Self.argon2TestPassword))) { error in
            XCTAssertEqual(error as? ZipDecryptor.Failure, .damaged)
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
