import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

final class AudioZIPClassificationTests: XCTestCase {
    func testZIPContainingOnlyAudioAndManifestIsClassifiedAsAudio() throws {
        let zip = try makeZIP(entries: [
            "track1.mp3": "first",
            "track2.m4a": "second",
            "manifest.json": "{}"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        XCTAssertTrue(LibraryViewModel.isAudioZip(url: zip))
    }

    /// An archive of Ogg tracks, under any of Ogg's three extensions, is one
    /// audiobook, as an archive of MP3s is. Before Ogg was an audio format,
    /// such an archive fell through to the batch import, which extracted
    /// it, found no book in it, and ended without a word on screen
    /// (October 13, 2026: 176 radio dramas as .ogg files in a 4.2 GB ZIP).
    func testZIPOfOggTracksIsClassifiedAsAudio() throws {
        let zip = try makeZIP(entries: [
            "spur_of_the_moment.ogg": "first",
            "elegy.oga": "second",
            "two.opus": "third"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        // ZIP routing checks DAISY before audio, as above.
        XCTAssertFalse(DAISYParser.isDAISYZip(url: zip))
        XCTAssertTrue(LibraryViewModel.isAudioZip(url: zip))
    }

    /// Finder's Compress command puts the tracks and a manifest made beside
    /// them inside a folder of the archive's own: still one audiobook, which
    /// the import arranges by the manifest found in that folder.
    func testZIPWhoseOneFolderHoldsTracksAndAManifestIsClassifiedAsAudio() throws {
        let zip = try makeZIP(entries: [
            "Radio Plays/manifest.json": #"{"title": "Harbor Plays"}"#,
            "Radio Plays/elegy.ogg": "first",
            "Radio Plays/two.opus": "second"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        XCTAssertFalse(DAISYParser.isDAISYZip(url: zip))
        XCTAssertTrue(LibraryViewModel.isAudioZip(url: zip))
    }

    func testZIPMixingAudioAndReadableBookContentIsNotClassifiedAsAudio() throws {
        let zip = try makeZIP(entries: [
            "track1.mp3": "audio",
            "book.epub": "not an epub, but still a supported content extension"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        XCTAssertFalse(LibraryViewModel.isAudioZip(url: zip))
    }

    func testAudioZIPWithMacOSMetadataIsNotMisclassifiedAsDAISY() throws {
        // Finder-created archives can contain AppleDouble metadata alongside
        // audio tracks. This mirrors the structure that exposed the import
        // regression without depending on a developer-local test fixture.
        let zip = try makeZIP(entries: [
            "Episode 01.mp3": "first",
            "Episode 02.mp3": "second",
            "__MACOSX/._Episode 02.mp3": "apple-double metadata"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        // ZIP routing checks DAISY before audio, so both classifications are
        // asserted to protect the complete decision made by the importer.
        XCTAssertFalse(DAISYParser.isDAISYZip(url: zip))
        XCTAssertTrue(LibraryViewModel.isAudioZip(url: zip))
    }

    func testZIPWithUnrelatedXMLIsNotClassifiedAsDAISY() throws {
        // Standalone DTBook XML is a valid DAISY fallback, but arbitrary XML
        // must not make an otherwise ordinary archive look like DAISY 3.
        let zip = try makeZIP(entries: [
            "metadata.xml": "<metadata><title>Ordinary archive</title></metadata>"
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        XCTAssertFalse(DAISYParser.isDAISYZip(url: zip))
    }

    /// The archive holds the only accessible copy of the loose books (B261).
    /// Their roots, unlike the DTBook's and a file of settings, name formats
    /// that cannot be the DAISY book's own XML. Both ways of taking it must
    /// name the others and keep the archive, including in the iPhone Inbox.
    func testDAISYArchiveNamesLooseXMLBooksByTheirRoots() throws {
        let zip = try makeZIP(entries: [
            "book.opf": "<package/>",
            "body.xml": "<dtbook/>",
            "settings.xml": "<settings/>",
            "Extras/directions.xml": #"<w:wordDocument xmlns:w="http://schemas.microsoft.com/office/word/2003/wordml"/>"#,
            "Extras/notes.XML": "<speak>First stop.</speak>" + String(repeating: " ", count: XMLDocumentSniffer.scanLength)
        ])
        defer { try? FileManager.default.removeItem(at: zip) }
        let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read))
        for audioOnly in [true, false] {
            let left = FileImportService.daisyArchiveLeftovers(
                of: provider, archiveName: zip.lastPathComponent, takingOnlyAudio: audioOnly
            )
            XCTAssertEqual(left.otherBooks, ["directions.xml", "notes.XML"], "Audio only: \(audioOnly)")
            XCTAssertEqual(left.holdsText, audioOnly)
            XCTAssertFalse(left.isEmpty)
        }
    }

    /// With no package file the reader takes only the first DTBook. A
    /// manifest can make both files one book, unless its spine selects
    /// just one. Only the file left unread keeps the ZIP (B261).
    func testDTBooksOutsideTheReadingOrderKeepTheirArchive() throws {
        let files = ["a.xml": "<dtbook/>", "b.xml": "<dtbook/>", "settings.xml": "<settings/>"]
        let manifest = """
        <manifest>
          <item id="a" href="a.xml" media-type="application/x-dtbook+xml"/>
          <item id="b" href="b.xml" media-type="application/x-dtbook+xml"/>
        </manifest>
        """
        let spine = #"<spine><itemref idref="b"/></spine>"#
        let bare = try makeZIP(entries: files)
        defer { try? FileManager.default.removeItem(at: bare) }
        XCTAssertTrue(DAISYParser.isDAISYZip(url: bare))
        let standalone = try ArchiveFileProvider(wholeArchive: Archive(url: bare, accessMode: .read))
        let second = try XCTUnwrap(standalone.listFiles().filter { $0 != "settings.xml" }.dropFirst().first)
        let left = FileImportService.daisyArchiveLeftovers(
            of: standalone, archiveName: bare.lastPathComponent, takingOnlyAudio: false
        )
        XCTAssertEqual(left.otherBooks, [second])

        for (order, extra) in [("", [String]()), (spine, ["a.xml"])] {
            var package = files
            package["book.opf"] = "<package>\(manifest)\(order)</package>"
            let zip = try makeZIP(entries: package)
            defer { try? FileManager.default.removeItem(at: zip) }
            let provider = try ArchiveFileProvider(wholeArchive: Archive(url: zip, accessMode: .read))
            let left = FileImportService.daisyArchiveLeftovers(
                of: provider, archiveName: zip.lastPathComponent, takingOnlyAudio: false
            )
            XCTAssertEqual(left.otherBooks, extra, order)
            XCTAssertEqual(left.isEmpty, extra.isEmpty, order)
        }
    }

    /// A file that cannot be opened as a ZIP archive, whether it holds
    /// something else or is not there at all, is never an audio archive:
    /// the check answers false rather than failing (TODO Q06 pins this
    /// before the archive is opened through another initializer).
    func testFileThatCannotBeOpenedAsAnArchiveIsNotAnAudioArchive() throws {
        let folder = try makeSandboxDirectory("audio-classification")
        let notAnArchive = folder.appendingPathComponent("Episode 01.zip")
        try Data("plain text, not a ZIP archive".utf8).write(to: notAnArchive)

        XCTAssertFalse(LibraryViewModel.isAudioZip(url: notAnArchive))
        XCTAssertFalse(LibraryViewModel.isAudioZip(url: folder.appendingPathComponent("Missing.zip")))
    }

    private func makeZIP(entries: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextMouthAudioClassification-\(UUID().uuidString).zip")
        let archive = try Archive(url: url, accessMode: .create)
        for (path, contents) in entries {
            let data = Data(contents.utf8)
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(data.count),
                provider: { position, size in
                    let start = Int(position)
                    let end = min(start + size, data.count)
                    return data[start..<end]
                }
            )
        }
        return url
    }
}
