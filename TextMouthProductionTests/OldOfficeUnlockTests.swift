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

    func testEachKindIsFoundByItsOwnScheme() throws {
        XCTAssertEqual(try scheme("poi-rc4.doc", .doc), .wordBinary)
        XCTAssertEqual(try scheme("poi-cryptoapi.doc", .doc), .wordBinary)
        XCTAssertEqual(try scheme("libreoffice-aes-sha256.odt", .odt), .openDocument)
        XCTAssertEqual(try scheme("libreoffice-aes.ods", .spreadsheet), .openDocument)
        XCTAssertNil(try scheme("libreoffice-argon2.odt", .odt), "a kind that can't be opened is refused, not asked about")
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

    /// Remove Password writes the whole plain file in place of the locked one.
    func testRemovingThePasswordLeavesAFileThatOpens() throws {
        for (name, format, password, words) in [
            ("poi-cryptoapi.doc", BookFormat.doc, "password", "This is a test"),
            ("libreoffice-aes-sha256.odt", .odt, "password", "secret")
        ] {
            let url = try copyOfFormatSample("protected/\(name)")
            try UnlockedSources.unlock(fileAt: url, format: format, password: Secret(password))
            try ProtectionRemoval.removePassword(fromFileAt: url, format: format)
            UnlockedSources.release(url)
            XCTAssertNil(ProtectionDetector.scheme(ofFileAt: url, format: format), name)
            let html = format == .doc
                ? try WordDocumentReader.html(of: url, includesPages: false)
                : try ODTDocumentReader.html(of: url, includesPages: false)
            XCTAssertTrue(html.contains(words), name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path), [url.lastPathComponent])
        }
    }

    /// A document whose title and author are encrypted too keeps its password:
    /// the plain file could not carry them.
    func testADocumentWhoseTitleIsLockedKeepsItsPassword() throws {
        let original = try CompoundFile(Data(contentsOf: formatSampleURL("protected/poi-cryptoapi.doc")))
        var builder = CompoundFileBuilder()
        for entry in original.rootEntries where entry.isStream {
            builder.streams.append((entry.name, [UInt8](try XCTUnwrap(original.stream(named: entry.name)))))
        }
        builder.streams.append(("encryption", [UInt8](repeating: 1, count: 100)))
        let url = try makeSandboxDirectory("OldOfficeUnlockTests").appendingPathComponent("Titled.doc")
        try builder.build().data.write(to: url)
        let before = try Data(contentsOf: url)
        try UnlockedSources.unlock(fileAt: url, format: .doc, password: Secret("password"))
        defer { UnlockedSources.release(url) }
        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: url, format: .doc)) {
            XCTAssertEqual($0 as? ProtectionRemoval.Failure, .wouldLoseProperties)
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }
}
#endif
