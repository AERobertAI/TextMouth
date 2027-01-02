import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// A damaged DAISY file must never turn silently into a shorter book (TODO T04).
/// Structure files (OPF, NCX, SMIL) that break off or are not well-formed
/// throw an error naming the file, and every caller propagates it. DTBook
/// content keeps the text read before any damage and reports the damage
/// beside that text; content damaged before any text throws like structure.
/// The DAISY 2.02 NCC is read as HTML, so ordinary HTML markup works, and a
/// copy cut short fails by name instead of becoming a shorter table of contents.
final class DAISYMalformedXMLTests: XCTestCase {

    // MARK: - Fixtures

    /// A DAISY 3 package document naming one DTBook content file.
    private static let opf = """
    <?xml version="1.0" encoding="UTF-8"?>
    <package xmlns="http://openebook.org/namespaces/oeb-package/1.0/">
    <metadata><dc-metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:Title>Harbor Soundings</dc:Title><dc:Creator>Odile Marchetti</dc:Creator>
    </dc-metadata></metadata>
    <manifest>
    <item id="text" href="book.xml" media-type="application/x-dtbook+xml"/>
    <item id="ncx" href="book.ncx" media-type="application/x-dtbncx+xml"/>
    </manifest>
    <spine><itemref idref="text"/></spine>
    </package>
    """

    /// A DAISY 3 navigation map with two top-level points.
    private static let ncx = """
    <?xml version="1.0" encoding="UTF-8"?>
    <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
    <navMap>
    <navPoint id="n1"><navLabel><text>Leadline Readings</text></navLabel><content src="part1.smil#p1"/></navPoint>
    <navPoint id="n2"><navLabel><text>Breakwater Survey</text></navLabel><content src="part2.smil#p3"/></navPoint>
    </navMap>
    </ncx>
    """

    /// DTBook content with a heading and two paragraphs.
    private static let dtbook = """
    <?xml version="1.0" encoding="UTF-8"?>
    <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3">
    <head><meta name="dc:Title" content="Harbor Soundings"/></head>
    <book><bodymatter><level1>
    <h1>Leadline Readings</h1>
    <p>The first sounding came up at nine fathoms.</p>
    <p>The second sounding struck gravel near the breakwater.</p>
    </level1></bodymatter></book></dtbook>
    """

    /// A DAISY 2.02 navigation file with two headings, one per SMIL file.
    private static let ncc = """
    <?xml version="1.0" encoding="utf-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml"><head>
    <meta name="dc:title" content="Harbor Soundings"/>
    <meta name="dc:creator" content="Odile Marchetti"/>
    </head><body>
    <h1 id="h1"><a href="part1.smil#p1">Leadline Readings</a></h1>
    <h1 id="h2"><a href="part2.smil#p3">Breakwater Survey</a></h1>
    </body></html>
    """

    /// The same navigation written as ordinary HTML rather than XHTML:
    /// upper-case tags, unquoted attributes, unclosed `<META>` and `<BR>`
    /// tags, and named entities, none of which an XML parser accepts.
    private static let htmlNCC = """
    <!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN">
    <HTML><HEAD>
    <META http-equiv="Content-Type" content="text/html; charset=utf-8">
    <META name="dc:title" content="Harbor&nbsp;Soundings">
    <META name=dc:creator content="Odile Marchetti">
    <TITLE>Harbor Soundings</TITLE>
    </HEAD><BODY>
    <H1 class=title id=h1><A href="part1.smil#p1">Leadline&nbsp;Readings</A></H1>
    <P>Produced for the harbor library<BR>reading room</P>
    <H2 id=h2><A href="part2.smil#p3">Breakwater &amp; Survey</A><BR></H2>
    </BODY></HTML>
    """

    /// The first chapter's synchronization: a heading, then a paragraph,
    /// each with its text fragment and its clip of the chapter's audio.
    private static let part1SMIL = """
    <?xml version="1.0" encoding="utf-8"?>
    <smil><body><seq>
    <par id="p1"><text src="text.html#t1"/><audio src="part1.mp3" clip-begin="npt=0.000s" clip-end="npt=4.500s"/></par>
    <par id="p2"><text src="text.html#t2"/><audio src="part1.mp3" clip-begin="npt=4.500s" clip-end="npt=12.250s"/></par>
    </seq></body></smil>
    """

    /// The second chapter's synchronization, shaped like the first.
    private static let part2SMIL = """
    <?xml version="1.0" encoding="utf-8"?>
    <smil><body><seq>
    <par id="p3"><text src="text.html#t3"/><audio src="part2.mp3" clip-begin="npt=0.000s" clip-end="npt=3.000s"/></par>
    <par id="p4"><text src="text.html#t4"/><audio src="part2.mp3" clip-begin="npt=3.000s" clip-end="npt=9.750s"/></par>
    </seq></body></smil>
    """

    /// Stand-in audio files: conversion copies them without decoding.
    private static let audioFiles = ["part1.mp3": "first chapter audio", "part2.mp3": "second chapter audio"]

    /// The DAISY 2.02 text content the SMIL files point into.
    private static let contentHTML = """
    <html><body>
    <h1 id="t1">Leadline Readings</h1>
    <p id="t2">The first sounding came up at nine fathoms.</p>
    <h1 id="t3">Breakwater Survey</h1>
    <p id="t4">The second sounding struck gravel near the breakwater.</p>
    </body></html>
    """

    /// A complete DAISY 2.02 package; each entry of `changes` adds a file or
    /// replaces the standard one at that path.
    private static func daisy202Package(_ changes: [String: String] = [:]) -> [String: String] {
        let files = [
            "ncc.html": ncc,
            "part1.smil": part1SMIL,
            "part2.smil": part2SMIL,
            "text.html": contentHTML
        ]
        return files.merging(changes) { _, change in change }
    }

    /// A complete DAISY 3 talking book: package, navigation map, SMIL files
    /// and audio; each entry of `changes` adds a file or replaces the
    /// standard one at that path.
    private static func daisy3AudioPackage(_ changes: [String: String] = [:]) -> [String: String] {
        let files = audioFiles.merging([
            "package.opf": opf,
            "book.ncx": ncx,
            "part1.smil": part1SMIL,
            "part2.smil": part2SMIL
        ]) { _, structure in structure }
        return files.merging(changes) { _, change in change }
    }

    /// Run `body`, which must throw `DAISYParserError.malformedXML` naming
    /// `expectedFile`, and return the error's reason ("" after a failure).
    @discardableResult
    private func malformedXMLReason<T>(
        naming expectedFile: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () throws -> T
    ) -> String {
        do {
            _ = try body()
            XCTFail("Expected a malformed-XML error naming \(expectedFile)", file: file, line: line)
        } catch let DAISYParserError.malformedXML(damagedFile, reason) {
            XCTAssertEqual(damagedFile, expectedFile, "The error must name the damaged file", file: file, line: line)
            return reason
        } catch {
            XCTFail("Expected a malformed-XML error naming \(expectedFile), got \(error)", file: file, line: line)
        }
        return ""
    }

    // MARK: - Error Description

    /// The message a reader hears names the file and says what to do next.
    func testMalformedXMLDescriptionNamesTheFileAndTheRemedy() {
        let error = DAISYParserError.malformedXML(file: "book/package.opf", reason: "the file is empty")

        XCTAssertEqual(
            error.errorDescription,
            "The file “book/package.opf” in this book is damaged or incomplete: the file is empty. "
                + "Get a fresh copy of the book, then import it again."
        )
    }

    /// The reason gives the first error's position, which XMLParser reports
    /// only while parsing, rather than its generic final "stopped" code.
    func testReasonDescribesWhereTheMarkupBreaksOff() {
        let data = Data("<?xml version=\"1.0\"?>\n<package><metadata><title>Harbor Sound".utf8)

        let reason = malformedXMLReason(naming: "book/package.opf") {
            try DAISYOPFParser(data: data, file: "book/package.opf").parse()
        }

        XCTAssertTrue(reason.hasPrefix("its markup breaks off early"), reason)
        XCTAssertTrue(reason.contains("(line 2, column "), reason)
        XCTAssertFalse(reason.contains("111"), "The generic stop code must not replace the cause: \(reason)")
    }

    /// An empty or blank file says so instead of citing a parser code.
    func testEmptyFileIsReportedAsEmpty() {
        for contents in ["", " \n\t\r\n"] {
            let reason = malformedXMLReason(naming: "package.opf") {
                try DAISYOPFParser(data: Data(contents.utf8), file: "package.opf").parse()
            }
            XCTAssertEqual(reason, "the file is empty")
        }
    }

    /// A byte that is not UTF-8 in a file declared as UTF-8 is described as
    /// an encoding problem, the usual damage in hand-edited DAISY files.
    func testMisencodedFileIsReportedAsAnEncodingProblem() {
        var data = Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<package><metadata><title>Caf".utf8)
        data.append(0xE9) // "é" in ISO Latin 1
        data.append(contentsOf: Data("</title></metadata></package>".utf8))

        let reason = malformedXMLReason(naming: "package.opf") {
            try DAISYOPFParser(data: data, file: "package.opf").parse()
        }

        XCTAssertTrue(reason.hasPrefix("it contains characters that are not valid in its declared text encoding"), reason)
    }

    // MARK: - OPF Package

    /// A package cut off inside its manifest throws rather than returning a
    /// manifest that silently omits the content files after the cut.
    func testTruncatedOPFThrowsErrorNamingTheFile() {
        let damaged = Self.truncated(Self.opf, before: "media-type=\"application/x-dtbook+xml\"")

        let reason = malformedXMLReason(naming: "book/package.opf") {
            try DAISYOPFParser(data: Data(damaged.utf8), file: "book/package.opf").parse()
        }

        XCTAssertTrue(reason.contains("(line 7, column "), reason)
    }

    /// Text extraction and metadata reading both refuse a damaged package
    /// instead of guessing at its content files.
    func testDAISY3BookWithTruncatedOPFReportsThePackageFile() throws {
        let zip = try makeTemporaryDAISYZip(entries: [
            "book/package.opf": Self.truncated(Self.opf, before: "<spine>"),
            "book/book.xml": Self.dtbook
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        malformedXMLReason(naming: "book/package.opf") { try DAISYParser.extractMarkdown(from: zip) }
        malformedXMLReason(naming: "book/package.opf") { try DAISYParser.readMetadata(from: zip) }
    }

    /// Audio import stops on a damaged package before copying any audio.
    func testDAISY3AudioImportWithTruncatedOPFReportsThePackageFile() throws {
        let package = InMemoryDAISYPackage([
            "package.opf": Self.truncated(Self.opf, before: "</manifest>"),
            "book.ncx": "<ncx><navMap/></ncx>"
        ])
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }

        malformedXMLReason(naming: "package.opf") {
            try DAISYAudioConverter.convertToAudioBook(from: package, version: .daisy3, toDirectory: audioDirectory)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path), [])
    }

    // MARK: - NCX Navigation

    /// A map cut off after its first point used to parse as a one-point map,
    /// turning a whole audio book into its first chapter without a word.
    func testTruncatedNCXThrowsErrorNamingTheFile() throws {
        let complete = try DAISYNCXParser(data: Data(Self.ncx.utf8), file: "book.ncx").parse()
        XCTAssertEqual(complete.map(\.label), ["Leadline Readings", "Breakwater Survey"])

        let damaged = Self.truncated(Self.ncx, before: "<navPoint id=\"n2\"")
        malformedXMLReason(naming: "book.ncx") {
            try DAISYNCXParser(data: Data(damaged.utf8), file: "book.ncx").parse()
        }
    }

    /// Audio import stops on a damaged navigation map before copying audio.
    func testDAISY3AudioImportWithTruncatedNCXReportsTheNavigationFile() throws {
        let package = InMemoryDAISYPackage([
            "package.opf": Self.opf,
            "book.ncx": Self.truncated(Self.ncx, before: "</navMap>")
        ])
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }

        malformedXMLReason(naming: "book.ncx") {
            try DAISYAudioConverter.convertToAudioBook(from: package, version: .daisy3, toDirectory: audioDirectory)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path), [])
    }

    // MARK: - SMIL Text References

    /// A synchronization file cut off after its first reference throws
    /// instead of returning the references read before the cut.
    func testTruncatedTextSMILThrowsErrorNamingTheFile() throws {
        let complete = try DAISYSMILParser(data: Data(Self.part1SMIL.utf8), file: "part1.smil").parseTextReferences()
        XCTAssertEqual(complete, ["text.html#t1", "text.html#t2"])

        let damaged = Self.truncated(Self.part1SMIL, before: "<par id=\"p2\"")
        malformedXMLReason(naming: "part1.smil") {
            try DAISYSMILParser(data: Data(damaged.utf8), file: "part1.smil").parseTextReferences()
        }
    }

    /// The package reads in full while intact; with a damaged SMIL file the
    /// book fails, naming that file, rather than losing a paragraph. (The
    /// sentences are checked as read: the cache escapes their punctuation.)
    func testDAISY202BookWithTruncatedSMILReportsTheSynchronizationFile() throws {
        let intact = try makeTemporaryDAISYZip(entries: Self.daisy202Package())
        defer { try? FileManager.default.removeItem(at: intact) }
        let markdown = try DAISYParser.extractMarkdown(from: intact)
        let spoken = try Self.spokenText(of: markdown)
        XCTAssertTrue(spoken.contains("The first sounding came up at nine fathoms."), markdown)
        XCTAssertTrue(spoken.contains("The second sounding struck gravel near the breakwater."), markdown)

        let damaged = try makeTemporaryDAISYZip(entries: Self.daisy202Package([
            "part1.smil": Self.truncated(Self.part1SMIL, before: "<par id=\"p2\"")
        ]))
        defer { try? FileManager.default.removeItem(at: damaged) }
        malformedXMLReason(naming: "part1.smil") { try DAISYParser.extractMarkdown(from: damaged) }
    }

    // MARK: - ZIP Damage

    /// A file of the archive whose compressed data cannot be decoded is
    /// named as damaged in the DAISY sentence, read or copied, instead of
    /// surfacing ZIPFoundation's own error; the copy leaves nothing behind,
    /// and the files beside it still read.
    func testAFileWhoseCompressedDataCannotBeDecodedIsNamedAsDamaged() throws {
        let zip = try makeTemporaryZip(
            prefix: "TextMouthDAISYTest",
            entries: Self.daisy202Package().mapValues { Data($0.utf8) },
            compressionMethod: .deflate
        )
        defer { try? FileManager.default.removeItem(at: zip) }
        try damageData(of: "text.html", in: zip)
        let provider = ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))
        let expected = "The file “text.html” in this book is damaged or incomplete: "
            + "its compressed data could not be decoded. Get a fresh copy of the book, then import it again."

        XCTAssertThrowsError(try provider.readFile(at: "text.html")) { error in
            XCTAssertEqual(error.localizedDescription, expected, "reading the file")
        }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("TextMouthDAISYCopy-\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertThrowsError(try provider.copyFile(at: "text.html", to: copy)) { error in
            XCTAssertEqual(error.localizedDescription, expected, "copying the file")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), "the failed copy was left behind")
        XCTAssertEqual(try provider.readFile(at: "ncc.html"), Data(Self.ncc.utf8), "a file beside it")
    }

    /// `readFileIfPresent(at:)` returns nil only when the provider reports a
    /// missing file; any other error (such as compressed data that cannot be
    /// decoded) is rethrown so callers never mistake archive damage for an
    /// absent member.
    func testReadFileIfPresentReturnsNilOnlyForMissingFileAndRethrowsDamage() throws {
        let zip = try makeTemporaryZip(
            prefix: "TextMouthDAISYTest",
            entries: Self.daisy202Package().mapValues { Data($0.utf8) },
            compressionMethod: .deflate
        )
        defer { try? FileManager.default.removeItem(at: zip) }
        try damageData(of: "text.html", in: zip)
        let provider = ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))

        XCTAssertEqual(try provider.readFileIfPresent(at: "ncc.html"), Data(Self.ncc.utf8), "an intact file reads")
        XCTAssertNil(try provider.readFileIfPresent(at: "absent.html"), "a missing archive entry returns nil")
        let reason = malformedXMLReason(naming: "text.html") {
            try provider.readFileIfPresent(at: "text.html")
        }
        XCTAssertEqual(reason, "its compressed data could not be decoded")

        let folder = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let directoryProvider = DirectoryFileProvider(baseURL: folder)
        XCTAssertNil(try directoryProvider.readFileIfPresent(at: "absent.html"), "a missing folder file returns nil")
    }

    /// A DAISY 2.02 text book whose content HTML cannot be inflated is refused
    /// with the damaged-book sentence naming that file, both at extraction and
    /// at import, rather than falling back to its NCC headings (B71).
    func testDAISY202BookWithTextFileThatWillNotInflateIsRefusedNotImportedAsHeadings() throws {
        let zip = try makeTemporaryZip(
            prefix: "TextMouthDAISYTest",
            entries: Self.daisy202Package().mapValues { Data($0.utf8) },
            compressionMethod: .deflate
        )
        defer { try? FileManager.default.removeItem(at: zip) }
        try damageData(of: "text.html", in: zip)

        try assertDAISYArchiveRefusedAsDamaged(
            at: zip,
            naming: "text.html",
            reason: "its compressed data could not be decoded",
            "text.html that will not inflate"
        )
    }

    /// A DAISY 2.02 book whose SMIL file cannot be inflated is refused with
    /// the damaged-book sentence naming that SMIL file — whether one or every
    /// SMIL file is damaged, and in audio conversion too — rather than losing
    /// its references, copying partial audio, or importing only NCC headings (B71).
    func testDAISY202BookWithSMILFileThatWillNotInflateIsRefusedNotImportedAsHeadings() throws {
        for (label, damagedMembers) in [
            ("one SMIL file that will not inflate", ["part1.smil"]),
            ("all SMIL files unable to inflate", ["part1.smil", "part2.smil"])
        ] {
            let zip = try makeTemporaryZip(
                prefix: "TextMouthDAISYTest",
                entries: Self.daisy202Package().mapValues { Data($0.utf8) },
                compressionMethod: .deflate
            )
            defer { try? FileManager.default.removeItem(at: zip) }
            for member in damagedMembers {
                try damageData(of: member, in: zip)
            }
            try assertDAISYArchiveRefusedAsDamaged(
                at: zip,
                naming: "part1.smil",
                reason: "its compressed data could not be decoded",
                label
            )
        }

        // Audio conversion also refuses an uninflatable SMIL file before copying any audio.
        try assertAudioConversionRefusesUninflatable(
            "part2.smil", in: Self.daisy202Package(Self.audioFiles), version: .daisy202
        )
    }

    /// A DAISY 3 talking book whose SMIL file cannot be inflated is refused
    /// the same way, naming that file before any audio is copied. Both
    /// versions' audio converters read their SMIL files through one helper,
    /// so B71's refusal reaches DAISY 3 too, where such a file used to be
    /// passed over and its sections' audio left out of the book unannounced.
    func testDAISY3AudioImportWithSMILFileThatWillNotInflateIsRefused() throws {
        try assertAudioConversionRefusesUninflatable("part2.smil", in: Self.daisy3AudioPackage(), version: .daisy3)
    }

    /// A DAISY 2.02 book whose text file is simply absent still falls back to
    /// its NCC headings at extraction and import, and a book missing one SMIL
    /// file still reads the intact one (B71). The import names the missing
    /// file and keeps the original; a whole book says nothing (B514).
    func testDAISY202BookWithMissingTextOrSMILFileStillFallsBackAndImports() throws {
        var withoutText = Self.daisy202Package()
        withoutText["text.html"] = nil
        let missingTextZip = try makeTemporaryDAISYZip(entries: withoutText)
        defer { try? FileManager.default.removeItem(at: missingTextZip) }

        // The NCC's headings alone, in order; how many blank lines the
        // fallback leaves between them is no part of what is tested here.
        let fallback = try DAISYParser.extractMarkdown(from: missingTextZip)
        XCTAssertEqual(
            fallback.split(separator: "\n").map(String.init),
            ["# Leadline Readings", "# Breakwater Survey"],
            fallback
        )

        let sandbox = try LibraryIndexSandbox.capture()
        let folderPath = "DAISY Missing Fallback \(UUID().uuidString.prefix(8))"
        let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer {
            sandbox.restore()
            try? FileManager.default.removeItem(at: folderURL)
        }
        let imported = try FileImportService.importFileWithReport(from: missingTextZip, toFolder: folderPath)
        let loaded = try BookContentAnalysisService.load(book: imported.book).content
        XCTAssertEqual(loaded.chapters.flatMap(\.headings).map(\.text), ["Leadline Readings", "Breakwater Survey"])
        XCTAssertTrue(imported.keepsOriginal)
        XCTAssertEqual(
            imported.report.message, PackageDamage.message(file: "text.html", reason: PackageDamage.missingFile, container: .daisyBook)
        )

        var withoutFirstSMIL = Self.daisy202Package()
        withoutFirstSMIL["part1.smil"] = nil
        let missingSMILZip = try makeTemporaryDAISYZip(entries: withoutFirstSMIL)
        defer { try? FileManager.default.removeItem(at: missingSMILZip) }
        let partialMarkdown = try DAISYParser.extractMarkdown(from: missingSMILZip)
        let partialSpoken = try Self.spokenText(of: partialMarkdown)
        XCTAssertTrue(partialSpoken.contains("The second sounding struck gravel near the breakwater."), partialMarkdown)
        XCTAssertFalse(partialSpoken.contains("The first sounding came up at nine fathoms."), partialMarkdown)
        let partial = try FileImportService.importFileWithReport(from: missingSMILZip, toFolder: folderPath)
        XCTAssertTrue(partial.keepsOriginal)
        XCTAssertEqual(
            partial.report.message, PackageDamage.message(file: "part1.smil", reason: PackageDamage.missingFile, container: .daisyBook)
        )
    }

    /// Each file that a DAISY 2.02 book lacks is told once, however many
    /// headings, pages and references lead to it: the SMIL files first. An
    /// empty text file is told as one, and a whole book tells nothing (B514).
    func testEachFileADAISY202BookLacksIsToldOnce() throws {
        // A third heading and a page, both of the first SMIL file.
        let ncc = Self.ncc.replacingOccurrences(
            of: "</body>",
            with: "<h1 id=\"h3\"><a href=\"part1.smil#p1\">Once More</a></h1>\n"
                + "<span class=\"page-normal\" id=\"pg1\"><a href=\"part1.smil#p1\">1</a></span>\n</body>"
        )
        XCTAssertNotEqual(ncc, Self.ncc, "the fixture's end is not where this test looks")
        let whole = Self.daisy202Package().merging(["ncc.html": ncc]) { $1 }
        let missing = PackageDamage.missingFile
        /// Checks what the book says with `changed` in place of its files, a nil one left out.
        func check(_ changed: [String: String?], tells expected: [String], line: UInt = #line) throws {
            var files = whole
            for (name, text) in changed { files[name] = text }
            let zip = try makeTemporaryDAISYZip(entries: files)
            defer { try? FileManager.default.removeItem(at: zip) }
            var told: [String] = []
            _ = try DAISYParser.extractMarkdown(from: zip) { problem in
                guard case let .malformedXML(file, reason) = problem else { return XCTFail("\(problem)", line: line) }
                told.append("\(file): \(reason)")
            }
            XCTAssertEqual(told, expected, line: line)
        }
        try check([:], tells: [])
        try check(["part1.smil": nil], tells: ["part1.smil: \(missing)"])
        try check(["text.html": nil], tells: ["text.html: \(missing)"])
        try check(["text.html": ""], tells: ["text.html: the file is empty"])
        try check(["part2.smil": nil, "text.html": nil], tells: ["part2.smil: \(missing)", "text.html: \(missing)"])
    }

    /// A DAISY 3 book that lacks one of its DTBook files is refused, and the
    /// refusal names the file (B514).
    func testADAISY3BookLackingADTBookIsRefusedByItsName() throws {
        let item = #"<item id="lost" href="lost.xml" media-type="application/x-dtbook+xml"/></manifest>"#
        let opf = Self.opf.replacingOccurrences(of: "</manifest>", with: item)
            .replacingOccurrences(of: "</spine>", with: #"<itemref idref="lost"/></spine>"#)
        XCTAssertTrue(opf.contains(item) && opf.contains(#"idref="lost""#), opf)
        let zip = try makeTemporaryDAISYZip(entries: ["package.opf": opf, "book.xml": Self.dtbook])
        defer { try? FileManager.default.removeItem(at: zip) }
        XCTAssertThrowsError(try DAISYParser.extractMarkdown(from: zip)) {
            XCTAssertEqual($0.localizedDescription, "Missing DAISY content: File not found in archive: lost.xml")
        }
    }

    /// In a book kept as loose files, a link that leads to a folder names a
    /// missing file, passed over as a missing SMIL file is, and never a file
    /// that could not be opened, which refuses the whole book once such
    /// errors are no longer swallowed (B71). A heading with no link, and a
    /// page whose link is a fragment alone, both lead to the book's own
    /// folder; the text and the audio still read in full.
    func testALinkToAFolderInABookOfLooseFilesIsAMissingFile() throws {
        // A heading with no link, then a page whose link is "#p1", before the second heading.
        let secondHeading = "<h1 id=\"h2\">"
        let ncc = Self.ncc.replacingOccurrences(
            of: secondHeading,
            with: "<h1 id=\"h0\">Soundings Log</h1>\n<span class=\"page-normal\" id=\"pg1\"><a href=\"#p1\">1</a></span>\n"
                + secondHeading
        )
        XCTAssertNotEqual(ncc, Self.ncc, "the fixture's second heading is not where this test looks")
        let folder = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (path, contents) in Self.daisy202Package(Self.audioFiles.merging(["ncc.html": ncc]) { _, new in new }) {
            try Data(contents.utf8).write(to: folder.appendingPathComponent(path))
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("notes"), withIntermediateDirectories: false)

        // The book's own folder, and a folder inside it, are no file.
        let provider = DirectoryFileProvider(baseURL: folder)
        XCTAssertNil(try provider.readFileIfPresent(at: ""), "the book's own folder")
        XCTAssertNil(try provider.readFileIfPresent(at: "notes"), "a folder inside the book")

        let extracted = try DAISYParser.extract(from: folder, includesPages: true)
        let spoken = try Self.spokenText(of: extracted.markdown)
        XCTAssertTrue(spoken.contains("The first sounding came up at nine fathoms."), spoken)
        XCTAssertTrue(spoken.contains("The second sounding struck gravel near the breakwater."), spoken)
        XCTAssertTrue(extracted.report.isComplete, "no link names a file that is missing (B514): \(extracted.report.message)")

        // The heading with no link has no audio, so it makes no section.
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }
        let manifest = try DAISYAudioConverter.convertToAudioBook(from: provider, version: .daisy202, toDirectory: audioDirectory)
        XCTAssertEqual(manifest.segments?.map(\.title), ["Leadline Readings", "Breakwater Survey"])
        // No link names a file that is missing. One that does is told, and only its section is left out (B514).
        for lost in [nil, "part1.smil"] {
            if let lost { try FileManager.default.removeItem(at: folder.appendingPathComponent(lost)) }
            let audio = try Self.makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: audio) }
            let conversion = try DAISYAudioConverter.convert(from: provider, version: .daisy202, toDirectory: audio)
            XCTAssertEqual(conversion.missingFiles, lost.map { [$0] } ?? [])
            XCTAssertEqual(conversion.manifest.segments?.count, lost == nil ? 2 : 1)
        }
    }

    /// A DAISY 2.02 book whose text or SMIL file declares 2^63 bytes (either
    /// uncompressed or compressed) is refused with the damaged-book sentence
    /// naming that file and never imported as NCC headings. Runs only on
    /// GitHub because an unguarded read of a 2^63-byte size traps ZIPFoundation.
    func testDAISY202BookWithMemberDeclaring2ToThe63BytesIsRefusedNeverImportedAsHeadings() throws {
        try TestMachine.skipUnlessGitHubRunner("A ZIP64 size of 2^63 bytes can trap ZIPFoundation if unguarded")
        for member in ["text.html", "part1.smil"] {
            let uncompressedZip = try makeTemporaryZip(
                prefix: "TextMouthDAISYTest",
                entries: Self.daisy202Package().mapValues { Data($0.utf8) },
                compressionMethod: .deflate
            )
            defer { try? FileManager.default.removeItem(at: uncompressedZip) }
            try setRecordedZIP64Values(sizes: [member: 1 << 63], in: uncompressedZip)
            let limitReason = ArchiveEntryOverflow.pastLimit(path: member, limit: ArchiveEntryLimits.standard.text).reason
            try assertDAISYArchiveRefusedAsDamaged(
                at: uncompressedZip,
                naming: member,
                reason: limitReason,
                "\(member) declaring 2^63 uncompressed bytes"
            )

            let compressedZip = try makeTemporaryZip(
                prefix: "TextMouthDAISYTest",
                entries: Self.daisy202Package().mapValues { Data($0.utf8) },
                compressionMethod: .deflate
            )
            defer { try? FileManager.default.removeItem(at: compressedZip) }
            try setRecordedZIP64Values(compressed: [member: 1 << 63], in: compressedZip)
            try assertDAISYArchiveRefusedAsDamaged(
                at: compressedZip,
                naming: member,
                reason: "its compressed data could not be decoded",
                "\(member) declaring 2^63 compressed bytes"
            )
        }
    }

    /// Checks that the DAISY archive at `zip` is refused as damaged, naming
    /// `member` with `expectedReason`, both by `DAISYParser.extractMarkdown`
    /// and by `FileImportService.importFileWithReport`, leaving nothing in
    /// the library folder, such as a DAISY 2.02 book of its NCC's headings.
    private func assertDAISYArchiveRefusedAsDamaged(
        at zip: URL,
        naming member: String,
        reason expectedReason: String,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let expectedDamage = DAISYParserError.malformedXML(file: member, reason: expectedReason).localizedDescription
        let extractReason = malformedXMLReason(naming: member, file: file, line: line) {
            try DAISYParser.extractMarkdown(from: zip)
        }
        XCTAssertEqual(extractReason, expectedReason, "extractMarkdown (\(label))", file: file, line: line)

        let sandbox = try LibraryIndexSandbox.capture()
        let folderPath = "DAISY Damaged \(UUID().uuidString.prefix(8))"
        let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer {
            sandbox.restore()
            try? FileManager.default.removeItem(at: folderURL)
        }

        XCTAssertThrowsError(
            try FileImportService.importFileWithReport(from: zip, toFolder: folderPath),
            "importFileWithReport must refuse \(label)",
            file: file,
            line: line
        ) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.step, .readingText, "step (\(label))", file: file, line: line)
            XCTAssertEqual(
                error.localizedDescription,
                "Could not import “\(zip.lastPathComponent)”. Reading its text failed: \(expectedDamage)",
                "sentence (\(label))",
                file: file,
                line: line
            )
        }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
        XCTAssertEqual(entries, [], "refused import must leave nothing in the library (\(label))", file: file, line: line)
    }

    /// Checks that converting the audio of a `version` book holding `files`,
    /// zipped with the compressed data of `damagedMember` spoiled, is refused
    /// with the damaged-book sentence naming that member before any audio is
    /// copied, rather than passing the file over and leaving its sections'
    /// audio out of the book (B71).
    private func assertAudioConversionRefusesUninflatable(
        _ damagedMember: String,
        in files: [String: String],
        version: DAISYVersion,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let zip = try makeTemporaryZip(
            prefix: "TextMouthDAISYTest",
            entries: files.mapValues { Data($0.utf8) },
            compressionMethod: .deflate
        )
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: zip)
            try? FileManager.default.removeItem(at: audioDirectory)
        }
        try damageData(of: damagedMember, in: zip)
        let provider = ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))
        let reason = malformedXMLReason(naming: damagedMember, file: file, line: line) {
            try DAISYAudioConverter.convertToAudioBook(from: provider, version: version, toDirectory: audioDirectory)
        }
        XCTAssertEqual(reason, "its compressed data could not be decoded", file: file, line: line)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path), [],
            "audio copied before the refusal", file: file, line: line
        )
    }

    /// What `withinBounds` makes of each thing that can go wrong while a file
    /// is read or copied: a failed write (a full disk) is the error it was and
    /// never called damage in the book; an error of ZIPFoundation's is the
    /// damage sentence, with the raw error logged as DAISY_ZIP_ERROR; and a
    /// file past its limit keeps its own size refusal.
    func testAFailedWriteIsNotCalledDamageButAnArchiveErrorIs() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let zip = try makeTemporaryZip(
            prefix: "TextMouthDAISYTest",
            entries: Self.daisy202Package().mapValues { Data($0.utf8) },
            compressionMethod: .deflate
        )
        defer { try? FileManager.default.removeItem(at: zip) }
        let archive = try Archive(url: zip, accessMode: .read)
        let provider = ArchiveFileProvider(archive: archive)
        let entry = try XCTUnwrap(archive.file(at: "text.html"), "the fixture has no text.html")

        // A write that fails: the error comes out as it went in.
        XCTAssertThrowsError(
            try provider.withinBounds(of: entry, { () throws -> Void in
                throw ArchiveFileProvider.WriteFailure(underlying: CocoaError(.fileWriteOutOfSpace))
            })
        ) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace, "a full disk was called \(error)")
            XCTAssertFalse(error is DAISYParserError, "a full disk was called damage in the book: \(error)")
        }

        // An error of the archive's own: damage, named, with the raw error logged.
        var thrown: Error?
        let marker = "text.html"
        let lines = debugLogLinesWritten {
            do {
                try provider.withinBounds(of: entry, { () throws -> Void in throw Archive.ArchiveError.invalidCRC32 })
            } catch { thrown = error }
        }
        XCTAssertEqual(
            thrown?.localizedDescription,
            "The file “\(marker)” in this book is damaged or incomplete: its contents do not match the checksum stored "
                + "with them. Get a fresh copy of the book, then import it again."
        )
        XCTAssertEqual(
            lines.filter { $0.contains("DAISY_ZIP_ERROR: \(marker): invalidCRC32") }.count, 1,
            "ZIPFoundation's own error is logged once: \(lines)"
        )

        // A file past its limit keeps its own error, with nothing logged as ZIP damage.
        let overflow = ArchiveEntryOverflow.pastLimit(path: marker, limit: 10)
        XCTAssertThrowsError(try provider.withinBounds(of: entry, { () throws -> Void in throw overflow })) { error in
            XCTAssertEqual(error as? ArchiveEntryOverflow, overflow)
        }
    }

    /// A copy whose file cannot be made gives the system's own reason, so a
    /// full disk is told as one and never taken for a missing track (B78).
    /// A test cannot fill a disk: a folder that is not there stands in for
    /// one. Into a folder that is there, the same file copies.
    func testACopyWhoseFileCannotBeMadeGivesTheSystemsReason() throws {
        let zip = try makeTemporaryDAISYZip(entries: Self.daisy202Package())
        defer { try? FileManager.default.removeItem(at: zip) }
        let folder = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = ArchiveFileProvider(archive: try Archive(url: zip, accessMode: .read))

        let nowhere = folder.appendingPathComponent("absent/text.html")
        XCTAssertThrowsError(try provider.copyFile(at: "text.html", to: nowhere)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile, "\(error)")
        }
        let copy = folder.appendingPathComponent("text.html")
        try provider.copyFile(at: "text.html", to: copy)
        XCTAssertEqual(try Data(contentsOf: copy), Data(Self.contentHTML.utf8))
    }

    /// The debug-log lines written while `body` runs.
    private func debugLogLinesWritten(during body: () -> Void) -> [String] {
        let log = TextMouthPaths.debugLogFile
        TextMouthPaths.flushLogs()
        let before = (try? Data(contentsOf: log)) ?? Data()
        body()
        TextMouthPaths.flushLogs()
        let after = (try? Data(contentsOf: log)) ?? Data()
        let written = after.starts(with: before) ? after.dropFirst(before.count) : after
        return String(decoding: written, as: UTF8.self).components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    // MARK: - Text Beyond the Audio

    /// An archive's SMIL file that the XML guard refuses (1,025 attributes on
    /// a tag) still tells that the book holds text of its own beyond the
    /// audio: the archive is then the only copy of that text and is kept,
    /// as it is when the same SMIL file is ordinary. With no text file for
    /// it to name, the refused file adds nothing.
    func testARefusedSMILStillShowsThatTheArchiveHoldsText() {
        let many = (0..<1_025).map { "a\($0)=\"\"" }.joined(separator: " ")
        let refused = Self.part1SMIL.replacingOccurrences(
            of: "<text src=\"text.html#t1\"/>", with: "<text src=\"text.html#t1\" \(many)/>"
        )
        XCTAssertNotEqual(refused, Self.part1SMIL, "the fixture's text element is not where this test looks")
        XCTAssertNotNil(XMLInputGuard.problem(with: Data(refused.utf8)), "the guard does not refuse the SMIL file")

        for (label, smil, expectsText) in [
            ("ordinary SMIL", Self.part1SMIL, true), ("refused SMIL", refused, true)
        ] {
            let package = InMemoryDAISYPackage(Self.daisy202Package(["part1.smil": smil, "part2.smil": "<smil/>"]))
            XCTAssertEqual(
                FileImportService.daisyArchiveLeftovers(of: package, archiveName: "Soundings.zip").holdsText,
                expectsText, label
            )
        }
        // Without the text file the SMIL file names, there is no text to keep.
        var files = Self.daisy202Package(["part1.smil": refused, "part2.smil": "<smil/>"])
        files["text.html"] = nil
        XCTAssertFalse(
            FileImportService.daisyArchiveLeftovers(of: InMemoryDAISYPackage(files), archiveName: "Soundings.zip").holdsText,
            "a refused SMIL file named a text file the archive does not hold"
        )
        // One that can't be read may name text, which the archive may then hold the only copy of.
        let unreadable = OneUnreadableFile(package: InMemoryDAISYPackage(files), path: "part1.smil")
        XCTAssertTrue(FileImportService.daisyArchiveLeftovers(of: unreadable, archiveName: "Soundings.zip").holdsText)
    }

    /// `package`, whose file at `path` can't be read, as one damaged in its archive.
    private struct OneUnreadableFile: DAISYFileProvider {
        let package: InMemoryDAISYPackage
        let path: String

        func listFiles() -> [String] { package.listFiles() }
        func readFile(at path: String) throws -> Data {
            guard path != self.path else { throw CocoaError(.fileReadCorruptFile) }
            return try package.readFile(at: path)
        }
        func copyFile(at path: String, to destination: URL) throws { try package.copyFile(at: path, to: destination) }
        func byteCount(of path: String) -> Int64? { package.byteCount(of: path) }
    }

    // MARK: - SMIL Audio Clips

    /// A clip list cut off after its first clip throws instead of returning
    /// the clips before the cut, which would end the chapter early.
    func testTruncatedAudioSMILThrowsErrorNamingTheFile() throws {
        let complete = try DAISYAudioSMILParser(data: Data(Self.part1SMIL.utf8), file: "part1.smil").parse()
        XCTAssertEqual(complete.map(\.parID), ["p1", "p2"])

        let damaged = Self.truncated(Self.part1SMIL, before: "<par id=\"p2\"")
        malformedXMLReason(naming: "part1.smil") {
            try DAISYAudioSMILParser(data: Data(damaged.utf8), file: "part1.smil").parse()
        }
    }

    /// An intact DAISY 2.02 audio package still yields one segment per
    /// heading, each spanning its own clips, with the audio copied.
    func testIntactDAISY202AudioPackageBuildsOneSegmentPerHeading() throws {
        let package = InMemoryDAISYPackage(Self.daisy202Package(Self.audioFiles))
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }

        let manifest = try DAISYAudioConverter.convertToAudioBook(
            from: package, version: .daisy202, toDirectory: audioDirectory
        )

        XCTAssertEqual(manifest.title, "Harbor Soundings")
        XCTAssertEqual(manifest.author, "Odile Marchetti")
        let segments = try XCTUnwrap(manifest.segments)
        XCTAssertEqual(segments.map(\.title), ["Leadline Readings", "Breakwater Survey"])
        XCTAssertEqual(segments.map(\.file), ["part1.mp3", "part2.mp3"])
        XCTAssertEqual(segments.map(\.startTime), [0, 0])
        XCTAssertEqual(segments.map(\.endTime), [12.25, 9.75])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path).sorted(),
                       ["part1.mp3", "part2.mp3"])
    }

    /// DAISY 2.02 audio import stops on a damaged SMIL file before copying.
    func testDAISY202AudioImportWithTruncatedSMILReportsTheSynchronizationFile() throws {
        let package = InMemoryDAISYPackage(Self.daisy202Package(Self.audioFiles.merging([
            "part2.smil": Self.truncated(Self.part2SMIL, before: "<par id=\"p4\"")
        ]) { _, override in override }))
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }

        malformedXMLReason(naming: "part2.smil") {
            try DAISYAudioConverter.convertToAudioBook(from: package, version: .daisy202, toDirectory: audioDirectory)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path), [])
    }

    /// DAISY 3 audio import stops on a damaged SMIL file before copying.
    func testDAISY3AudioImportWithTruncatedSMILReportsTheSynchronizationFile() throws {
        let package = InMemoryDAISYPackage(Self.daisy3AudioPackage([
            "part2.smil": Self.truncated(Self.part2SMIL, before: "</seq>")
        ]))
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: audioDirectory) }

        malformedXMLReason(naming: "part2.smil") {
            try DAISYAudioConverter.convertToAudioBook(from: package, version: .daisy3, toDirectory: audioDirectory)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: audioDirectory.path), [])
    }

    // MARK: - DTBook Content

    /// Content cut off mid-paragraph keeps every word read before the cut
    /// and reports the damage beside the text, never inside it.
    func testTruncatedDTBookKeepsTheTextReadBeforeTheCut() throws {
        let intact = try DTBookToMarkdownConverter(data: Data(Self.dtbook.utf8), file: "book.xml").convert()
        XCTAssertNil(intact.diagnostic)

        let damaged = Self.truncated(Self.dtbook, before: "gravel near")
        let conversion = try DTBookToMarkdownConverter(data: Data(damaged.utf8), file: "book.xml").convert()

        XCTAssertTrue(conversion.markdown.hasPrefix("# Leadline Readings\n"), conversion.markdown)
        XCTAssertEqual(
            try Self.spokenText(of: conversion.markdown),
            "Leadline Readings\n\nThe first sounding came up at nine fathoms.\n\nThe second sounding struck"
        )
        guard case let .malformedXML(file, reason)? = conversion.diagnostic else {
            return XCTFail("Expected a diagnostic describing the damage")
        }
        XCTAssertEqual(file, "book.xml")
        XCTAssertFalse(conversion.markdown.contains(reason), "The diagnostic must stay out of the spoken text")
    }

    /// Markup left open by the cut is closed as its end tags would have
    /// closed it, so no emphasis or link syntax is read aloud as symbols.
    func testTruncatedDTBookClosesMarkupLeftOpenByTheCut() throws {
        let damaged = """
        <?xml version="1.0" encoding="UTF-8"?>
        <dtbook><book><bodymatter><level1>
        <p>Soundings were <em>unusually shallow</em> near the pier.</p>
        <p>See <a href="#chart">the harbor <strong>chart
        """

        let conversion = try DTBookToMarkdownConverter(data: Data(damaged.utf8), file: "book.xml").convert()

        XCTAssertNotNil(conversion.diagnostic)
        XCTAssertEqual(
            try Self.spokenText(of: conversion.markdown),
            "Soundings were unusually shallow near the pier.\n\nSee the harbor chart"
        )
    }

    /// Damage before any text leaves nothing worth reading, so the file
    /// fails like a damaged structure file, whether it breaks off in its
    /// head or before its first words.
    func testDTBookDamagedBeforeAnyTextThrows() {
        for marker in ["</head>", "<h1>"] {
            let damaged = Self.truncated(Self.dtbook, before: marker)
            malformedXMLReason(naming: "book.xml") {
                try DTBookToMarkdownConverter(data: Data(damaged.utf8), file: "book.xml").convert()
            }
        }
    }

    /// A DAISY 3 book whose content breaks off still opens with the text that
    /// was recovered, and the damaged file is reported once, by name.
    func testDAISY3BookKeepsTextBeforeDamageAndReportsTheContentFile() throws {
        let zip = try makeTemporaryDAISYZip(entries: [
            "book/package.opf": Self.opf,
            "book/book.xml": Self.truncated(Self.dtbook, before: "The second sounding")
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        var diagnostics: [DAISYParserError] = []
        let markdown = try DAISYParser.extractMarkdown(from: zip) { diagnostics.append($0) }

        XCTAssertEqual(
            try Self.spokenText(of: markdown),
            "Leadline Readings\n\nThe first sounding came up at nine fathoms."
        )
        XCTAssertEqual(diagnostics.count, 1)
        guard case let .malformedXML(file, _)? = diagnostics.first else {
            return XCTFail("Expected one malformed-XML diagnostic, got \(diagnostics)")
        }
        XCTAssertEqual(file, "book/book.xml")
    }

    /// Adding a DAISY book whose content breaks off names the damaged file and
    /// keeps the original, and a whole book says nothing (B505).
    func testImportOfADAISYBookSaysThatItsContentBreaksOff() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        let folderPath = "DAISY Breaks Off \(UUID().uuidString.prefix(8))"
        let folderURL = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer {
            sandbox.restore()
            try? FileManager.default.removeItem(at: folderURL)
        }
        /// Imports the book of `files` whole, with a byte after the end of its text in `name`, and with that text
        /// cut off inside the tag before the second sounding.
        func check(_ name: String, of files: [String: String]) throws {
            let text = try XCTUnwrap(files[name])
            let end = try XCTUnwrap(text.range(of: "The second sounding")).lowerBound
            for (content, isWhole) in [(text, true), (text + "\u{1A}", true), (String(text[..<end].dropLast()), false)] {
                let zip = try makeTemporaryDAISYZip(entries: files.merging([name: content]) { $1 })
                defer { try? FileManager.default.removeItem(at: zip) }
                let imported = try FileImportService.importFileWithReport(from: zip, toFolder: folderPath)
                let said = imported.report.message
                XCTAssertEqual(imported.keepsOriginal, !isWhole, said)
                XCTAssertEqual(said.contains(name), !isWhole, said)
                let loaded = try BookContentAnalysisService.load(book: imported.book).content
                XCTAssertTrue(loaded.chapters.contains { $0.text.contains("nine fathoms") }, "the text before the cut is kept")
            }
        }
        try check("book/book.xml", of: ["book/package.opf": Self.opf, "book/book.xml": Self.dtbook])
        try check("text.html", of: Self.daisy202Package())
    }

    /// Content damaged before any text fails the book, whether the package
    /// names it in an OPF or holds it as a standalone DTBook file.
    func testDAISY3BookWithContentDamagedBeforeAnyTextFails() throws {
        let damagedContent = Self.truncated(Self.dtbook, before: "<h1>")
        let packaged = try makeTemporaryDAISYZip(entries: [
            "book/package.opf": Self.opf,
            "book/book.xml": damagedContent
        ])
        let standalone = try makeTemporaryDAISYZip(entries: ["book.xml": damagedContent])
        defer {
            try? FileManager.default.removeItem(at: packaged)
            try? FileManager.default.removeItem(at: standalone)
        }

        malformedXMLReason(naming: "book/book.xml") { try DAISYParser.extractMarkdown(from: packaged) }
        malformedXMLReason(naming: "book.xml") { try DAISYParser.extractMarkdown(from: standalone) }
    }

    /// A DTBook whose compressed data will not inflate is named in the damage
    /// sentence, never called absent: in a book with no package file, and in
    /// one whose package file lists no DTBook. Beside a sound DTBook it is
    /// passed over, as a file that is not the book's text (B86).
    func testADTBookThatWillNotInflateIsNamedNotCalledAbsent() throws {
        /// A `.daisy` archive of `files`, in their order, with the data of
        /// `damaged.xml` spoiled; removed when the test ends.
        func book(_ files: KeyValuePairs<String, String>) throws -> URL {
            let zip = try makeTemporaryZip(
                prefix: "TextMouthDAISYTest",
                orderedEntries: files.map { TestZIPEntry($0.key, Data($0.value.utf8)) },
                compressionMethod: .deflate
            )
            let book = zip.deletingPathExtension().appendingPathExtension("daisy")
            try FileManager.default.moveItem(at: zip, to: book)
            addTeardownBlock { try? FileManager.default.removeItem(at: book) }
            try damageData(of: "damaged.xml", in: book)
            return book
        }
        let listsNoDTBook = Self.opf.replacingOccurrences(of: "application/x-dtbook+xml", with: "text/xml")
        XCTAssertNotEqual(listsNoDTBook, Self.opf, "the fixture's package file does not list its DTBook as this test expects")

        for (label, damaged) in [
            ("no package file", try book(["damaged.xml": Self.dtbook])),
            ("a package file listing no DTBook", try book(["package.opf": listsNoDTBook, "damaged.xml": Self.dtbook]))
        ] {
            try assertDAISYArchiveRefusedAsDamaged(
                at: damaged, naming: "damaged.xml", reason: "its compressed data could not be decoded", label
            )
        }
        for sound in [
            try book(["damaged.xml": Self.dtbook, "sound.xml": Self.dtbook]),
            try book(["sound.xml": Self.dtbook, "damaged.xml": Self.dtbook])
        ] {
            let spoken = try Self.spokenText(of: DAISYParser.extractMarkdown(from: sound))
            XCTAssertTrue(spoken.contains("The second sounding struck gravel near the breakwater."), spoken)
        }
    }

    /// With no reporter supplied, as when the Markdown cache is built, the
    /// damaged file is recorded in the debug log.
    func testIncompleteContentIsWrittenToTheDebugLogByDefault() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let folder = "logged-\(UUID().uuidString)"
        let zip = try makeTemporaryDAISYZip(entries: [
            "\(folder)/package.opf": Self.opf,
            "\(folder)/book.xml": Self.truncated(Self.dtbook, before: "The second sounding")
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        _ = try DAISYParser.extractMarkdown(from: zip)
        TextMouthPaths.flushLogs()

        let log = try String(contentsOf: TextMouthPaths.debugLogFile, encoding: .utf8)
        let entry = try XCTUnwrap(log.components(separatedBy: "\n").first { $0.contains(folder) })
        XCTAssertTrue(entry.contains("DAISY_INCOMPLETE_CONTENT: The file “\(folder)/book.xml”"), entry)
    }

    // MARK: - NCC Navigation

    /// An NCC in ordinary HTML yields its metadata and headings. Forcing it
    /// through an XML parser stopped at the first unclosed `<META>`, before
    /// any heading, and left the book without navigation or text.
    func testNCCWrittenAsOrdinaryHTMLParses() throws {
        let result = try DAISY202NCCParser(html: Self.htmlNCC, file: "ncc.html").parse()

        XCTAssertEqual(result.title, "Harbor Soundings")
        XCTAssertEqual(result.author, "Odile Marchetti")
        XCTAssertEqual(Self.outline(result), [
            "h1 Leadline Readings → part1.smil#p1",
            "h2 Breakwater & Survey → part2.smil#p3"
        ])
    }

    /// A DAISY 2.02 book whose NCC is ordinary HTML opens with its full text
    /// and its title and author. (The sentences are checked as read: the
    /// cache escapes their punctuation.)
    func testDAISY202BookWithHTMLNCCReadsItsTextAndMetadata() throws {
        let zip = try makeTemporaryDAISYZip(entries: Self.daisy202Package(["ncc.html": Self.htmlNCC]))
        defer { try? FileManager.default.removeItem(at: zip) }

        let markdown = try DAISYParser.extractMarkdown(from: zip)
        let spoken = try Self.spokenText(of: markdown)
        let metadata = try XCTUnwrap(DAISYParser.readMetadata(from: zip))

        XCTAssertTrue(spoken.contains("The first sounding came up at nine fathoms."), markdown)
        XCTAssertTrue(spoken.contains("The second sounding struck gravel near the breakwater."), markdown)
        XCTAssertEqual(metadata.title, "Harbor Soundings")
        XCTAssertEqual(metadata.author, "Odile Marchetti")
    }

    /// A DAISY 2.02 book is read in the encoding its files declare, as older
    /// ones in Windows' encodings are (B353): the names of its chapters, its
    /// title and its text.
    func testDAISY202BookIsReadInTheEncodingItsFilesDeclare() throws {
        let start = "<?xml version=\"1.0\" encoding=\"windows-1250\"?>"
        let ncc = Self.ncc.replacingOccurrences(of: "Harbor Soundings", with: "Přístav – “hlubiny”")
            .replacingOccurrences(of: "Leadline Readings", with: "Měření")
            .replacingOccurrences(of: "<?xml version=\"1.0\" encoding=\"utf-8\"?>", with: start)
        let text = start + Self.contentHTML.replacingOccurrences(of: "Leadline Readings", with: "Měření")
            .replacingOccurrences(of: "nine fathoms", with: "devět sáhů")
        var entries = Self.daisy202Package().mapValues { Data($0.utf8) }
        entries["ncc.html"] = try XCTUnwrap(ncc.data(using: .windowsCP1250))
        entries["text.html"] = try XCTUnwrap(text.data(using: .windowsCP1250))
        let zip = try makeTemporaryZip(prefix: "TextMouthDAISYTest", entries: entries, compressionMethod: .deflate)
        defer { try? FileManager.default.removeItem(at: zip) }

        XCTAssertEqual(try XCTUnwrap(DAISYParser.readMetadata(from: zip)).title, "Přístav – “hlubiny”")
        let spoken = try Self.spokenText(of: DAISYParser.extractMarkdown(from: zip))
        XCTAssertTrue(spoken.contains("Měření"), spoken)
        XCTAssertTrue(spoken.contains("The first sounding came up at devět sáhů."), spoken)
    }

    /// The bundled NCC fixtures keep exactly the navigation the XML parser
    /// gave them: every title, author, level, label, and destination.
    func testNCCFixturesKeepTheirNavigation() throws {
        let tides = try Self.parseFixtureNCC("daisy202_test.zip", path: "ncc.html")
        XCTAssertEqual(tides.title, "The Manual of Tide Prediction")
        XCTAssertEqual(tides.author, "Josephine Halford")
        XCTAssertEqual(Self.outline(tides), [
            "h1 The Manual of Tide Prediction → content001.smil#txt_1",
            "h1 Chapter 1: Gravitational Forces → content001.smil#txt_2",
            "h2 The Moon's Influence → content001.smil#txt_3",
            "h1 Chapter 2: Tidal Patterns → content002.smil#txt_10",
            "h2 Spring and Neap Tides → content002.smil#txt_11"
        ])

        let treaty = try Self.parseFixtureNCC("wipo-treaty-d202-text-only.zip", path: "WIPO-Treaty-D202Fileset/ncc.html")
        XCTAssertEqual(treaty.title, "WIPO Treaty for the Visually Impaired")
        XCTAssertEqual(treaty.author, "WBU")
        XCTAssertEqual(Self.outline(treaty), [
            "h1 WIPO Treaty for the Visually Impaired → d202_1.smil#txt_1",
            "h1 WIPO Treaty for Visually Impaired → d202_2.smil#txt_4",
            "h1 Preamble → d202_3.smil#txt_11",
            "h1 Article 1. Purpose → d202_4.smil#txt_40",
            "h1 Article 2. Nature and Scope of Obligations → d202_5.smil#txt_42",
            "h1 Article 3. Relations to Other Agreements → d202_6.smil#txt_51",
            "h1 Article 4. Limitations and Exceptions to Exclusive Rights under Copyright → d202_7.smil#txt_65",
            "h1 Article 5. Acknowledgment and Moral Rights → d202_8.smil#txt_85",
            "h1 Article 6. Circumvention of Technological Measures → d202_9.smil#txt_90",
            "h1 Article 7. Relationship with Contracts → d202_10.smil#txt_92",
            "h1 Article 8. Imports and Exports of Works → d202_11.smil#txt_94",
            "h1 Article 9. Notice to Right Owners for Commercial Reproduction and Distribution of Works"
                + " → d202_12.smil#txt_105",
            "h1 Article 10. Database on Availability of Works → d202_13.smil#txt_110",
            "h1 Article 11. Remuneration for Commercial Exploitation of Works. → d202_14.smil#txt_113",
            "h1 Article 12. Orphaned Works. → d202_15.smil#txt_119",
            "h1 Article 13. Respect for Privacy. → d202_16.smil#txt_122",
            "h1 Article 14. Limitations and Exceptions Applied to Non-Copyrighted Elements of Databases"
                + " → d202_17.smil#txt_125",
            "h1 Article 15. Disabilities Covered → d202_18.smil#txt_129",
            "h1 Article 16. Additional Definitions → d202_19.smil#txt_134",
            "h1 Article 17. Conference of Parties → d202_20.smil#txt_144",
            "h1 Article 18. Optional Protocols → d202_21.smil#txt_152",
            "h1 Article 19. Reservations → d202_22.smil#txt_157",
            "h1 Article 20. Monitoring and Implementation → d202_23.smil#txt_159"
        ])
    }

    /// An NCC's headings and pages come in document order however deeply
    /// each is nested, and a heading's destination is the first link inside
    /// it in document order that has one: here a link deep in its first
    /// words, past an empty one, rather than a later link beside them.
    func testNCCEntriesKeepDocumentOrderHoweverTheyNest() throws {
        let html = """
        <html><head><meta name="dc:title" content="Harbor Soundings"/></head><body>
        <div><h1><a href="part1.smil#p1">Leadline Readings</a></h1>
          <div><span class="page-normal"><a href="part1.smil#pg1">1</a></span>
            <div><h2><span><span><a href="">Dawn</a> <a href="part1.smil#p2">soundings</a></span></span>
              <a href="part1.smil#later">at the jetty</a></h2></div>
          </div>
          <h3><span><span><a href="part1.smil#p3">Gravel Bars</a></span></span></h3>
        </div>
        <div><div><h1><a href="part2.smil#p4">Breakwater Survey</a></h1></div>
          <span class="page-front"><a href="part2.smil#pg2">ii</a></span></div>
        </body></html>
        """
        let result = try DAISY202NCCParser(html: html, file: "ncc.html").parse()

        XCTAssertEqual(result.title, "Harbor Soundings")
        XCTAssertEqual(Self.outline(result), [
            "h1 Leadline Readings → part1.smil#p1",
            "h2 Dawn soundings at the jetty → part1.smil#p2",
            "h3 Gravel Bars → part1.smil#p3",
            "h1 Breakwater Survey → part2.smil#p4"
        ])
        XCTAssertEqual(result.pages.map { "\($0.label) → \($0.href)" }, ["1 → part1.smil#pg1", "ii → part2.smil#pg2"])
    }

    /// Emphasis can split a word. Inserted text has a space on each
    /// side. Hidden links and ruby notes supply neither words nor targets.
    func testNCCLabelsKeepTheirBoundariesAndFirstReadableLinks() throws {
        let html = """
        <html><body>
        <h2><span HIDDEN><a href="omit.smil">Omit</a></span>Re<em>pair</em><br>
        <a href="map.smil#h"><img alt="route" src="map.png"></a>&nbsp;  <b>12</b></h2>
        <span class="page-front"><a href="skip.smil" hidden="">Skip</a>\
        <a href="map.smil#p"><ruby>十<rt>じゅう</rt></ruby><ins>bis</ins>A</a></span>
        </body></html>
        """
        let result = try DAISY202NCCParser(html: html, file: "ncc.html").parse()
        XCTAssertEqual(Self.outline(result), ["h2 Repair route 12 → map.smil#h"])
        XCTAssertEqual(result.pages.map(\.label), ["十 bis A"])
        XCTAssertEqual(result.pages.map(\.href), ["map.smil#p"])
    }

    /// An NCC nesting 5,000 divisions around a heading is read on a worker
    /// thread's 512 KiB stack, where an import reads it, and gives that
    /// heading. A recursive walk using even 128 bytes per level would fit
    /// at 3,000 divisions and overflow here.
    ///
    /// `</body>` closes the heading and the divisions: SwiftSoup itself calls
    /// itself once for every level above an `</h1>` or `</span>` it reads,
    /// which would overflow the stack in SwiftSoup before TextMouth's walk.
    /// `MarkupGuard` refuses such a file before any of this, so its limit is
    /// lifted here, to hold the walk to itself.
    func testNCCNestedThousandsDeepIsReadOnAWorkerStack() throws {
        try TestMachine.skipUnlessGitHubRunner("A recursive NCC walk can overflow the worker's stack")
        let html = "<html><head><meta name=\"dc:title\" content=\"Harbor Soundings\"/></head><body>"
            + String(repeating: "<div>", count: 5_000)
            + "<h1><a href=\"part1.smil#p1\">Leadline Readings</a></body></html>"
        let outline = onWorkerSizedStack {
            MarkupGuard.$limits.withValue(.withoutDepthLimit) { DAISYMalformedXMLTests.outlineOfNCC(html) }
        }
        XCTAssertEqual(outline, ["h1 Leadline Readings → part1.smil#p1"])
    }

    /// A heading whose link lies inside 20,000 nested spans is read on a
    /// worker thread's 512 KiB stack and keeps that link as its destination.
    /// The search for a heading's first link once called itself for every
    /// element, which overflowed that stack. `</body>` closes the spans, and
    /// `MarkupGuard`'s limit is lifted, as in
    /// `testNCCNestedThousandsDeepIsReadOnAWorkerStack`.
    func testAHeadingsLinkNestedThousandsDeepIsFoundOnAWorkerStack() throws {
        try TestMachine.skipUnlessGitHubRunner("A recursive NCC label or link search can overflow the worker's stack")
        let html = "<html><head></head><body><h1>"
            + String(repeating: "<span>", count: 20_000)
            + "<a href=\"part1.smil#p1\">Leadline Readings</a></body></html>"
        let outline = onWorkerSizedStack {
            MarkupGuard.$limits.withValue(.withoutDepthLimit) { DAISYMalformedXMLTests.outlineOfNCC(html) }
        }
        XCTAssertEqual(outline, ["h1 Leadline Readings → part1.smil#p1"])
    }

    /// A page needs its class before reading the label. An unrelated
    /// attribute on a visible span must not send a missing hidden lookup
    /// back up the tree on the worker stack (Q98).
    func testDeepNCCPageKeepsVisibleWordsAndSkipsTheHiddenLink() throws {
        try TestMachine.skipUnlessGitHubRunner("A deferred attribute lookup can overflow the worker's stack")
        let html = "<html><body>" + String(repeating: "<div>", count: 5_000)
            + """
            <span class="page-normal"><a hidden href="wrong.smil">Wrong</a>\
            <span id="number"><a href="part.smil#page">14</a></body></html>
            """
        let pages = try XCTUnwrap(onWorkerSizedStack {
            Result {
                try MarkupGuard.$limits.withValue(.withoutDepthLimit) {
                    try DAISY202NCCParser(html: html, file: "ncc.html").parse().pages.map { "\($0.label) → \($0.href)" }
                }
            }
        })
        XCTAssertEqual(try pages.get(), ["14 → part.smil#page"])
    }

    /// The ordinary limit holds both during an import and when a test
    /// requests more depth but the parser thread cannot start.
    func testNCCRefusesExcessNestingOnTheCallerStack() throws {
        try TestMachine.skipUnlessGitHubRunner("A regression could parse deep HTML on the caller's stack")
        let limit = MarkupGuard.Limits.standard.deepestNesting
        let html = "<html><body>" + String(repeating: "<div>", count: limit + 1)
            + "<h1><a href=\"part.smil\">Index</a></body></html>"
        let parser = DAISY202NCCParser(html: html, file: "ncc.html")
        XCTAssertThrowsError(try parser.parse()) {
            XCTAssertEqual($0 as? MarkupRefusal, .nestedTooDeeply(limit: limit))
        }
        var limits = MarkupGuard.Limits.withoutDepthLimit
        limits.allowsParserThread = false
        try MarkupGuard.$limits.withValue(limits) {
            let shallow = try DAISY202NCCParser(html: Self.htmlNCC, file: "ncc.html").parse()
            XCTAssertEqual(shallow.headings.count, 2)
            XCTAssertThrowsError(try parser.parse()) {
                XCTAssertEqual($0 as? MarkupRefusal, .nestedTooDeeply(limit: limit))
            }
        }
    }

    /// An NCC cut off partway, in XHTML or in HTML, fails by name instead of
    /// becoming a table of contents that silently ends early.
    func testTruncatedNCCThrowsErrorNamingTheFile() {
        for source in [Self.ncc, Self.htmlNCC] {
            let damaged = Self.truncated(source, before: "Survey")
            let reason = malformedXMLReason(naming: "ncc.html") {
                try DAISY202NCCParser(html: damaged, file: "ncc.html").parse()
            }
            XCTAssertTrue(reason.contains("closing body and html tags"), reason)
        }
    }

    /// A copy that lost only its final `</html>` tag lost no navigation, so
    /// it still reads in full.
    func testNCCMissingOnlyItsFinalTagKeepsItsNavigation() throws {
        let result = try DAISY202NCCParser(html: Self.truncated(Self.ncc, before: "</html>"), file: "ncc.html").parse()

        XCTAssertEqual(Self.outline(result), [
            "h1 Leadline Readings → part1.smil#p1",
            "h1 Breakwater Survey → part2.smil#p3"
        ])
    }

    /// Text extraction, metadata reading, and audio import all refuse a
    /// truncated NCC, naming it.
    func testDAISY202BookWithTruncatedNCCReportsTheNavigationFile() throws {
        let files = Self.daisy202Package(["ncc.html": Self.truncated(Self.ncc, before: "<h1 id=\"h2\"")])
        let zip = try makeTemporaryDAISYZip(entries: files)
        let audioDirectory = try Self.makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: zip)
            try? FileManager.default.removeItem(at: audioDirectory)
        }

        malformedXMLReason(naming: "ncc.html") { try DAISYParser.extractMarkdown(from: zip) }
        malformedXMLReason(naming: "ncc.html") { try DAISYParser.readMetadata(from: zip) }
        malformedXMLReason(naming: "ncc.html") {
            try DAISYAudioConverter.convertToAudioBook(
                from: InMemoryDAISYPackage(files.merging(Self.audioFiles) { current, _ in current }),
                version: .daisy202,
                toDirectory: audioDirectory
            )
        }
    }

    // MARK: - Helpers

    /// An NCC's headings as "h<level> <label> → <destination>" lines, which
    /// compare and read clearly in a failure message.
    private static func outline(_ result: DAISY202NCCResult) -> [String] {
        result.headings.map { "h\($0.level) \($0.text) → \($0.href)" }
    }

    /// The outline (`outline(_:)`) of the NCC `html`; none when it cannot
    /// be parsed.
    private static func outlineOfNCC(_ html: String) -> [String] {
        (try? DAISY202NCCParser(html: html, file: "ncc.html").parse()).map(outline) ?? []
    }

    /// Parse the NCC at `path` inside the bundled test fixture `name`.
    private static func parseFixtureNCC(_ name: String, path: String) throws -> DAISY202NCCResult {
        let archive = try Archive(url: try requireFile(name), accessMode: .read)
        return try DAISY202NCCParser(path: path, in: ArchiveFileProvider(archive: archive)).parse()
    }

    /// The words a reader hears for `markdown`: its plain text as the
    /// Markdown parser extracts it for speech and display.
    private static func spokenText(of markdown: String) throws -> String {
        let content = try MarkdownDocParser.parse(markdown: markdown)
        return try XCTUnwrap(content.chapters.first, "The spoken text has no first chapter").text
    }

    /// A new, empty directory under the temporary directory.
    private static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextMouthDAISYAudio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
