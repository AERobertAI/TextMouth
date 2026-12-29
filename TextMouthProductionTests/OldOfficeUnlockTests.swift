#if os(macOS)
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Word 97-2003 and OpenDocument files with a password take the same path as a
/// .docx (FR41): they are found protected without their password, held in
/// memory while unlocked, read from there, and rewritten only when the
/// password is removed. Every test works on a copy of a sample in its own folder.
final class OldOfficeUnlockTests: XCTestCase {

    /// The detector's answer for the sample `name`, read as `format`.
    private func scheme(_ name: String, _ format: BookFormat) throws -> ProtectionScheme? {
        ProtectionDetector.scheme(ofFileAt: try copyOfFormatSample("protected/\(name)"), format: format)
    }

    /// A format the reader cannot open must not offer a password question.
    func testEachKindIsFoundByItsOwnScheme() throws {
        XCTAssertEqual(try scheme("poi-rc4.doc", .doc), .wordBinary)
        XCTAssertEqual(try scheme("poi-cryptoapi.doc", .doc), .wordBinary)
        XCTAssertEqual(try scheme("libreoffice-aes-sha256.odt", .odt), .openDocument)
        XCTAssertEqual(try scheme("libreoffice-aes.ods", .spreadsheet), .openDocument)
        XCTAssertEqual(try scheme("libreoffice-argon2.odt", .odt), .openDocument)
        let overLimit = try makeArgon2ODFPackage(
            innerPackage: Data(contentsOf: try makeODT(body: "<text:p>Too heavy</text:p>")),
            memoryKiB: Argon2id.maxMemoryKiB + 1
        )
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: overLimit, format: .odt), "parameters past the limit are refused, not asked about")
    }

    /// A ZIP-only look, like one saved by an earlier TextMouth, cannot rule out
    /// manifest encryption. A second look must still see the locked file on disk.
    func testAPlainZIPAnswerAndAnOpenCopyCannotHideManifestProtection() throws {
        let url = try copyOfFormatSample("protected/libreoffice-aes.ods")
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: .epub))
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .spreadsheet), .openDocument)
        try UnlockedSources.unlock(fileAt: url, format: .spreadsheet, password: Secret("test"))
        defer { UnlockedSources.release(url) }
        ProtectionDetector.forget(url)
        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: url, format: .spreadsheet), .openDocument)
        XCTAssertEqual(ProtectionDetector.keptScheme(ofFileAt: url), .openDocument)
    }

    /// Unlocked, the document is read from memory and the file is as it was.
    func testUnlockingReadsFromMemoryAndWritesNothing() throws {
        let url = try copyOfFormatSample("protected/poi-rc4.doc")
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: url, format: .doc, password: Secret("wrong"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }
        try UnlockedSources.unlock(fileAt: url, format: .doc, password: Secret("tika"))
        defer { UnlockedSources.release(url) }
        XCTAssertTrue(try WordDocumentReader.html(of: url, includesPages: false).contains("encrypted Word 2007"))
        XCTAssertTrue(try DocumentHTMLReader.extract(from: url, bookFormat: .doc, includesPages: false).markdown.contains("encrypted Word 2007"))
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    /// A sync can preserve the modification time even when the contents
    /// change. A held story must never replace this other version.
    func testAReplacementWithTheSameDateAndSizeIsLeftAlone() throws {
        let url = try copyOfFormatSample("protected/poi-rc4.doc")
        let time = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
        let original = try Data(contentsOf: url)
        try UnlockedSources.unlock(fileAt: url, format: .doc, password: Secret("tika"))
        defer { UnlockedSources.release(url) }
        // Change only the compound file's transaction signature.
        let received = original.patched(at: 40, to: 71)
        XCTAssertNotEqual(received, original)
        try received.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: url, format: .doc))
        XCTAssertEqual(try Data(contentsOf: url), received)
    }

    /// Remove Password writes the whole plain file in place of the locked
    /// one. Check both readers before and after the held bytes are released.
    func testRemovingThePasswordLeavesAFileThatOpens() throws {
        for (name, format, password, words) in [
            ("poi-rc4.doc", BookFormat.doc, "tika", "encrypted Word 2007"),
            ("poi-cryptoapi.doc", .doc, "password", "This is a test"),
            ("libreoffice-blowfish.ods", .spreadsheet, "test", "2")
        ] {
            let url = try copyOfFormatSample("protected/\(name)")
            let checksum: String
            do {
                try UnlockedSources.unlock(fileAt: url, format: format, password: Secret(password))
                defer { UnlockedSources.release(url) }
                let held = try XCTUnwrap(UnlockedSources.plainArchiveData(for: url))
                checksum = try ProtectionRemoval.removePassword(fromFileAt: url, format: format)
                XCTAssertEqual(try Data(contentsOf: url), held, name)
            }
            XCTAssertEqual(try FileImportService.contentChecksum(of: url, format: format), checksum)
            XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: format), name)
            let text = format == .doc
                ? try WordDocumentReader.html(of: url, includesPages: false)
                : try SpreadsheetReader.extractMarkdown(from: url)
            XCTAssertTrue(text.contains(words), name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [url.lastPathComponent])
        }
    }

    /// A refusal must leave both the original file and the open reader alone.
    private func assertRemovalRefused(at url: URL, format: BookFormat, original: Data, _ context: String = "") throws {
        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: url, format: format), context) {
            XCTAssertEqual($0 as? ProtectionRemoval.Failure, .wouldChangeDocument, context)
        }
        XCTAssertEqual(try Data(contentsOf: url), original, context)
        XCTAssertTrue(UnlockedSources.isUnlocked(url), context)
    }

    /// Several signatures in this fixture cover the encrypted macro bytes.
    /// All parts can be read, but saving them plain would invalidate the signatures.
    func testSignedOpenDocumentOpensButKeepsItsPassword() throws {
        let url = try copyOfFormatSample("protected/libreoffice-aes-sha256.odt")
        let before = try Data(contentsOf: url)
        try UnlockedSources.unlock(fileAt: url, format: .odt, password: Secret("password"))
        defer { UnlockedSources.release(url) }
        XCTAssertTrue(try ODTDocumentReader.html(of: url, includesPages: false).contains("secret"))
        try assertRemovalRefused(at: url, format: .odt, original: before)
    }

    /// A ZIP comment belongs to the listener even though it is outside
    /// the manifest. The plain ZIP writer would otherwise discard it.
    func testASheetWithAZipCommentOpensButKeepsItsPassword() throws {
        let url = try copyOfFormatSample("protected/libreoffice-blowfish.ods")
        var before = try Data(contentsOf: url)
        // This sample ends in an empty two-byte ZIP comment length.
        guard before.suffix(2) == Data([0, 0]) else { return XCTFail("The sample already has a ZIP comment") }
        before.removeLast(2)
        before.append(contentsOf: [4, 0])
        before.append(Data("Note".utf8))
        try before.write(to: url)
        try UnlockedSources.unlock(fileAt: url, format: .spreadsheet, password: Secret("test"))
        defer { UnlockedSources.release(url) }
        XCTAssertTrue(try SpreadsheetReader.extractMarkdown(from: url).contains("2"))
        try assertRemovalRefused(at: url, format: .spreadsheet, original: before)
    }

    /// An unrecognized stream, a signature, a macro or an OLE object could
    /// need more than the main story rewritten. Keep the original in each case.
    func testAWordDocumentWithOtherProtectedOrEmbeddedPartsKeepsItsPassword() throws {
        let original = try CompoundFile(Data(contentsOf: formatSampleURL("protected/poi-cryptoapi.doc")))
        for extra in ["encryption", "ObjectPool", "Macros", "Signatures", "XML Signatures", "Other", "Data", "Properties"] {
            var builder = CompoundFileBuilder()
            for entry in original.rootEntries where entry.isStream {
                var part = try XCTUnwrap(original.stream(named: entry.name))
                if extra == "Data", entry.name == "Data" { part = part.patched(at: 0, to: 42) }
                // Signal encrypted properties even if the separate stream is missing.
                if extra == "Properties", entry.name == "1Table" {
                    part = part.patched(at: 4, to: 4).patched(at: 12, to: 4)
                }
                builder.streams.append((entry.name, [UInt8](part)))
            }
            if extra != "Data", extra != "Properties" { builder.streams.append((extra, [1, 2, 3])) }
            let url = try makeSandboxDirectory("OldOfficeUnlockTests").appendingPathComponent("Titled.doc")
            let before = builder.build().data
            try before.write(to: url)
            try UnlockedSources.unlock(fileAt: url, format: .doc, password: Secret("password"))
            defer { UnlockedSources.release(url) }
            try assertRemovalRefused(at: url, format: .doc, original: before, extra)
        }
    }

    /// An Argon2id + AES-GCM wholesome OpenDocument package unlocks into memory
    /// without touching the file on disk, and Remove Password writes the inner
    /// package verbatim unless an outer signature is present.
    func testArgon2idUnlocksIntoMemoryAndRemovesPassword() throws {
        let innerBytes = try Data(contentsOf: try makeODT(body: "<text:p>Argon2id unlocked text</text:p>"))
        let sandbox = try makeSandboxDirectory("Argon2idUnlock")
        let locked = sandbox.appendingPathComponent("Book.odt")
        try Data(contentsOf: try makeArgon2ODFPackage(innerPackage: innerBytes)).write(to: locked)
        let original = try Data(contentsOf: locked)

        XCTAssertEqual(ProtectionDetector.scheme(ofFileAt: locked, format: .odt), .openDocument)
        XCTAssertThrowsError(try UnlockedSources.unlock(fileAt: locked, format: .odt, password: Secret("wrong"))) {
            XCTAssertEqual($0 as? UnlockFailure, .wrongPassword)
        }

        let checksum: String
        do {
            try UnlockedSources.unlock(fileAt: locked, format: .odt, password: Secret(Self.argon2TestPassword))
            defer { UnlockedSources.release(locked) }
            XCTAssertTrue(try ODTDocumentReader.html(of: locked, includesPages: false).contains("Argon2id unlocked text"))
            XCTAssertEqual(try Data(contentsOf: locked), original, "unlocking must never write plain bytes to disk")
            checksum = try ProtectionRemoval.removePassword(fromFileAt: locked, format: .odt)
            XCTAssertEqual(try Data(contentsOf: locked), innerBytes, "Remove Password writes the inner package")
        }

        XCTAssertEqual(try FileImportService.contentChecksum(of: locked, format: .odt), checksum)
        XCTAssertNil(ProtectionDetector.scheme(ofFileAt: locked, format: .odt))
        XCTAssertEqual(OpenDocumentDecryptor.protection(ofFileAt: locked), .none)
        XCTAssertTrue(try ODTDocumentReader.html(of: locked, includesPages: false).contains("Argon2id unlocked text"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sandbox.path), [locked.lastPathComponent])

        // An outer signature in META-INF keeps the password in place.
        let signed = sandbox.appendingPathComponent("SignedOuter.odt")
        let signedSource = try makeArgon2ODFPackage(
            innerPackage: innerBytes,
            extraOuterEntries: [TestZIPEntry("META-INF/documentsignatures.xml", Data("<sigs/>".utf8))]
        )
        try Data(contentsOf: signedSource).write(to: signed)
        let signedBefore = try Data(contentsOf: signed)
        try UnlockedSources.unlock(fileAt: signed, format: .odt, password: Secret(Self.argon2TestPassword))
        defer { UnlockedSources.release(signed) }
        XCTAssertTrue(try ODTDocumentReader.html(of: signed, includesPages: false).contains("Argon2id unlocked text"))
        try assertRemovalRefused(at: signed, format: .odt, original: signedBefore)
    }
}
#endif
