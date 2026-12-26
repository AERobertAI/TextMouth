import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Pictures and other files attached to a rich text package (.rtfd, DR17),
/// read at their places. The documents are written as Cocoa writes them
/// (`\NeXTGraphic`, the name as UTF-8, one character standing for the file),
/// and nothing here needs more than Foundation, so the iPhone runs these too.
final class RTFDAttachmentTests: XCTestCase {

    /// The attachment Cocoa writes for the file `name`, its name's braces and
    /// backslashes escaped.
    private func attachment(_ name: String) -> String {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "{", with: "\\{")
            .replacingOccurrences(of: "}", with: "\\}")
        return "{{\\NeXTGraphic \(escaped) \\width80 \\height80 \\appleattachmentpadding0 \\appleaqc\n}¬}"
    }

    /// The bytes of a document that holds `body`, as Cocoa writes one: names
    /// in UTF-8, and the character that stands for a file as the one byte of
    /// the code page the document names.
    private func document(_ body: String) -> Data {
        let source = "{\\rtf1\\ansi\\ansicpg1252\\cocoartf2908\n\\f0\\fs24 \(body)}"
        let pieces = source.components(separatedBy: "¬").map { Data($0.utf8) }
        return Data(pieces.joined(separator: [0xAC]))
    }

    /// A package in its own sandbox, so a link target can sit outside it.
    private func package(_ body: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Notes.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try document(body).write(to: folder.appendingPathComponent("TXT.rtf"))
        return folder
    }

    /// The HTML the reader makes of a package whose TXT.rtf holds `body`.
    private func packageHTML(_ body: String) throws -> String {
        try RTFDocumentReader.html(of: package(body), as: .rtfd, includesPages: false)
    }

    /// An attached link gets its own name. Neither the target's name nor
    /// its contents belong to the text, even for a plain text attachment.
    func testAPlainFileLinkNamesOnlyTheAttachment() throws {
        let folder = try package("Before {{\\NeXTPlainFile list.txt }¬} after.")
        let outside = folder.deletingLastPathComponent().appendingPathComponent("outside.txt")
        try Data("Unrelated words".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("list.txt"), withDestinationURL: outside)
        let html = try RTFDocumentReader.html(of: folder, as: .rtfd, includesPages: false)
        XCTAssertTrue(html.contains("Attached file: list.txt."), html)
        XCTAssertFalse(html.contains("outside.txt"), html)
        XCTAssertFalse(html.contains("Unrelated words"), html)
    }

    /// A picture is a picture without a description at its place, and a file
    /// that is none is named at its place, its name read as UTF-8 whatever the
    /// document's code page, braces and backslashes included.
    func testPicturesAreReadAsPicturesAndOtherFilesAreNamed() throws {
        let html = try packageHTML(
            "Before " + attachment("Pasted Graphic.png") + " after.\\\nThen " + attachment("Résumé {1}\\x.pdf")
                + " and " + attachment("notes.txt") + " done.\\\n"
        )
        XCTAssertTrue(html.contains("Before <img src=\"Pasted Graphic.png\"> after."), html)
        XCTAssertTrue(html.contains("Then  Attached file: Résumé {1}\\x.pdf.  and  Attached file: notes.txt.  done."), html)
        XCTAssertFalse(html.contains("NeXT"), html)
        XCTAssertFalse(html.contains("¬"), html)
        XCTAssertFalse(html.contains("width"), html)
    }

    /// A name is its last part alone, without Cocoa's prefix for a second file
    /// of one name, so that a name can say nothing of where a file is.
    func testANameIsItsLastPartWithoutCocoasPrefix() throws {
        let html = try packageHTML(
            attachment("../../private/secret.pdf") + " " + attachment("1__#$!@%!#__plan.pdf")
        )
        XCTAssertTrue(html.contains("Attached file: secret.pdf."), html)
        XCTAssertTrue(html.contains("Attached file: plan.pdf."), html)
        XCTAssertFalse(html.contains("private"), html)
        XCTAssertFalse(html.contains("__#"), html)
        XCTAssertTrue(try packageHTML(attachment("../../private/photo.png")).contains("<img src=\"photo.png\">"))
    }

    /// Cocoa keeps two different pictures pasted under one name apart by a
    /// prefix: each stays a picture of its own, so none is taken for an
    /// ornament shown again and again.
    func testPicturesOfOneShownNameStayApart() throws {
        let names = ["Pasted Graphic.png", "1__#$!@%!#__Pasted Graphic.png", "2__#$!@%!#__Pasted Graphic.png"]
        let html = try packageHTML(names.map(attachment).joined(separator: " word "))
        let sources = html.components(separatedBy: "<img src=\"").dropFirst().map { $0.prefix { $0 != "\"" } }
        XCTAssertEqual(Set(sources).count, 3, html)
    }

    /// A file attached in hidden or deleted text is not read, and a flat .rtf
    /// file, which holds no files, reads nothing for a reference to one.
    func testHiddenTextAndAFlatFileNameNoAttachment() throws {
        let hidden = try packageHTML("Shown. {\\v " + attachment("hidden.pdf") + "} {\\deleted " + attachment("gone.png") + "}")
        XCTAssertFalse(hidden.contains("hidden.pdf"), hidden)
        XCTAssertFalse(hidden.contains("<img"), hidden)

        let flat = try RTFDocumentReader.html(from: document("Words " + attachment("notes.txt")), includesPages: false)
        XCTAssertFalse(flat.contains("notes"), flat)
    }

    /// Follow the image through the cache's conversion and note pass. A
    /// plain sentence in the HTML would have no picture for speech to skip.
    func testAPackageOfOnePictureIsNotEmpty() throws {
        let html = try packageHTML(attachment("scan.png"))
        let markdown = try HTMLToMarkdownConverter.convert(html)
        let noted = PictureMarkdown.notingUndescribed(markdown, words: PictureWording.noDescription(ofPictures:))
        let chapter = try MarkdownDocParser.parseChapter(markdown: noted.markdown, includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text, PictureWording.noDescription)
        XCTAssertEqual(chapter.pictures.count, 1)
        let picture = try XCTUnwrap(chapter.pictures.first)
        XCTAssertEqual(picture.source, .undescribed)
        XCTAssertTrue(PictureReading.all.speaks(picture.source))
        XCTAssertFalse(PictureReading.authorOnly.speaks(picture.source))
        XCTAssertFalse(PictureReading.none.speaks(picture.source))
    }

    /// A package read before attachments needs one upgrade. The exact stamps
    /// of both rich text readers are pinned in OnDiskContractTests.
    func testAnOlderPackageIsReadAgainOnce() {
        XCTAssertTrue(PageReaderVersions.isOutdated(format: .rtfd, stored: "1.3.0", tables: nil))
        let current = PageReaderVersions.current(for: .rtfd)
        XCTAssertFalse(PageReaderVersions.isOutdated(format: .rtfd, stored: current, tables: nil))
    }
}
