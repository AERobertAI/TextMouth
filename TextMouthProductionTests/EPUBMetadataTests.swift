import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

/// Regression coverage for safe EPUB metadata persistence.
final class EPUBMetadataTests: XCTestCase {
    func testLegacyAliceFixtureExtractsCoreMetadataThroughProductionParser() throws {
        let metadata = try EPUBParser.readMetadata(url: requireFile("alice.epub"))

        XCTAssertEqual(metadata.title, "Alice's Adventures in Wonderland")
        XCTAssertEqual(metadata.author, "Lewis Carroll")
        XCTAssertEqual(metadata.language, "en")
        XCTAssertEqual(metadata.identifier, "http://www.gutenberg.org/11")
        XCTAssertEqual(metadata.epubVersion, "2.0")
    }

    func testLegacyAliceFixtureExtractsOptionalPublisherAndPublicationDate() throws {
        let metadata = try EPUBParser.readMetadata(url: requireFile("alice.epub"))

        XCTAssertEqual(metadata.publisher, "")
        XCTAssertEqual(metadata.publicationDate, "2008-06-27")
    }

    /// The identifier a package names as its own is the main one, wherever
    /// it stands beside the ISBN. A package that names none, one it doesn't
    /// have, or an empty one gives its last (B441).
    func testTheMainIdentifierIsTheOneThePackageNames() throws {
        let uuid = "urn:uuid:8e3b2a71-4c5d-4f6e-9a0b-1c2d3e4f5a6b", isbn = "urn:isbn:978-0-306-40615-7"
        let own = "<dc:identifier id=\"uid\">\(uuid)</dc:identifier>", other = "<dc:identifier id=\"isbn\">\(isbn)</dc:identifier>"
        for (attribute, identifiers, expected) in [
            ("unique-identifier=\"uid\"", own + other, uuid), ("unique-identifier=\"uid\"", other + own, uuid),
            ("unique-identifier=\"isbn\"", other + own, isbn),
            ("", own + other, isbn), ("unique-identifier=\"lost\"", own + other, isbn),
            ("unique-identifier=\"uid\"", "<dc:identifier id=\"uid\"> </dc:identifier>" + other, isbn),
        ] {
            let package = """
                <package xmlns="http://www.idpf.org/2007/opf" version="3.0" \(attribute)>
                <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\(identifiers)</metadata></package>
                """
            let metadata = try EPUBParser.parseMetadata(package, file: "package.opf")
            XCTAssertEqual(metadata.identifier, expected, package)
            XCTAssertEqual(metadata.isbn, "978-0-306-40615-7", package)
        }
    }

    func testReplacementFailureLeavesOriginalEPUBUnchanged() throws {
        let workingCopy = try makeWorkingCopy()
        defer { try? FileManager.default.removeItem(at: workingCopy) }
        let originalData = try Data(contentsOf: workingCopy)
        var metadata = try EPUBParser.readMetadata(url: workingCopy)
        metadata.title = "Prepared but Not Replaced"

        XCTAssertThrowsError(
            try EPUBParser.writeMetadata(
                metadata,
                to: workingCopy,
                replacingWith: { _, _ in throw SimulatedReplacementError() }
            )
        )

        XCTAssertEqual(try Data(contentsOf: workingCopy), originalData)
        XCTAssertEqual(try EPUBParser.readMetadata(url: workingCopy).title, "Alice's Adventures in Wonderland")
    }

    /// Writing metadata into an EPUB that is not there says the file is
    /// missing, not that it "could not be opened as a ZIP archive".
    func testWritingMetadataIntoAMissingFileSaysItIsMissing() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-\(UUID().uuidString).epub")

        XCTAssertThrowsError(try EPUBParser.writeMetadata(EPUBMetadata(
            title: "", author: "", publisher: "", publicationDate: "",
            isbn: "", language: "", identifier: "", epubVersion: ""
        ), to: missing)) { error in
            guard case EPUBParserError.fileNotFound(let path) = error else {
                return XCTFail("Expected fileNotFound, got \(error)")
            }
            XCTAssertEqual(path, missing.path)
        }
    }

    func testAtomicReplacementPersistsPreparedMetadata() throws {
        let workingCopy = try makeWorkingCopy()
        defer { try? FileManager.default.removeItem(at: workingCopy) }
        var metadata = try EPUBParser.readMetadata(url: workingCopy)
        metadata.title = "Atomically Updated Title"

        let hash = try EPUBParser.writeMetadata(metadata, to: workingCopy)

        XCTAssertTrue(FileManager.default.fileExists(atPath: workingCopy.path))
        XCTAssertEqual(try EPUBParser.readMetadata(url: workingCopy).title, "Atomically Updated Title")
        XCTAssertEqual(hash, try FileImportService.md5Hash(of: workingCopy))
    }

    /// The hash returned describes the bytes the replacement installs, and
    /// is taken before the original is replaced, so a write that has
    /// replaced the file cannot then report a failure (TODO A09). Here the
    /// replaced file is made unreadable at once; reading it back afterwards,
    /// as the write once did, would throw.
    func testHashIsTakenFromThePreparedCopyBeforeReplacing() throws {
        let workingCopy = try makeWorkingCopy()
        defer {
            _ = chmod(workingCopy.path, 0o644)
            try? FileManager.default.removeItem(at: workingCopy)
        }
        var metadata = try EPUBParser.readMetadata(url: workingCopy)
        metadata.title = "Hashed Before Replacing"
        var preparedHash: String?

        let hash = try EPUBParser.writeMetadata(
            metadata,
            to: workingCopy,
            replacingWith: { original, prepared in
                preparedHash = try FileImportService.md5Hash(of: prepared)
                _ = try FileManager.default.replaceItemAt(original, withItemAt: prepared)
                XCTAssertEqual(chmod(original.path, 0o000), 0, "could not make the replaced file unreadable")
            }
        )

        XCTAssertEqual(hash, preparedHash)
        XCTAssertEqual(chmod(workingCopy.path, 0o644), 0)
        XCTAssertEqual(hash, try FileImportService.md5Hash(of: workingCopy))
        XCTAssertEqual(try EPUBParser.readMetadata(url: workingCopy).title, "Hashed Before Replacing")
    }

    func testStoredPublisherAndDateOverrideUnchangedEPUBFile() throws {
        let workingCopy = try makeWorkingCopy()
        defer { try? FileManager.default.removeItem(at: workingCopy) }
        let extracted = try EPUBParser.readMetadata(url: workingCopy)
        let book = Book(
            title: "Library Title",
            author: "Library Author",
            format: .epub,
            filePath: workingCopy.path,
            md5Hash: "hash",
            epubPublisher: "Library Publisher",
            epubPublicationDate: "2026-07-12"
        )

        let merged = book.mergingEditableEPUBMetadata(extracted)

        XCTAssertEqual(merged.title, "Library Title")
        XCTAssertEqual(merged.author, "Library Author")
        XCTAssertEqual(merged.publisher, "Library Publisher")
        XCTAssertEqual(merged.publicationDate, "2026-07-12")
    }

    func testBookInfoRoundTripPreservesEPUBMetadata() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let packageName = "\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: packageName)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent("book.epub")
        try Data().write(to: file)
        let book = Book(
            title: "Stored EPUB",
            format: .epub,
            filePath: file.path,
            md5Hash: "hash",
            tmbDirectoryName: packageName,
            epubPublisher: "Publisher",
            epubPublicationDate: "2026",
            epubISBN: "9780000000001",
            epubLanguage: "en",
            epubIdentifier: "identifier",
            epubVersion: "3.0"
        )

        book.saveBookInfo()
        let info = try BookInfo.load(from: package)

        XCTAssertEqual(info.metadata.publisher, "Publisher")
        XCTAssertEqual(info.metadata.publicationDate, "2026")
        XCTAssertEqual(info.metadata.isbn, "9780000000001")
        XCTAssertEqual(info.metadata.language, "en")
        XCTAssertEqual(info.metadata.epubIdentifier, "identifier")
        XCTAssertEqual(info.metadata.epubVersion, "3.0")
    }

    // MARK: - The Metadata a Book's Row Keeps

    /// An imported EPUB's row keeps its package metadata, which the reader
    /// shows without reading the file: every field exactly as reading the
    /// file and laying the book's own edits over it gives.
    func testTheRowKeepsAnImportedEPUBsMetadataAsReadingTheFileGivesIt() throws {
        let book = try importedWorkingCopy()

        let kept = try XCTUnwrap(book.keptEPUBMetadata, "the imported book's row keeps no EPUB metadata")

        let read = book.mergingEditableEPUBMetadata(try EPUBParser.readMetadata(url: book.bookFileURL))
        XCTAssertEqual(kept.allFields, read.allFields)
        XCTAssertEqual(kept.title, "Alice's Adventures in Wonderland")
        XCTAssertEqual(kept.author, "Lewis Carroll")
        XCTAssertEqual(kept.language, "en")
    }

    /// An edit written into the library's copy of the file, as the metadata
    /// editor writes it (TODO A09), changes only the fields the row keeps
    /// the edit in, so the row's metadata is still what reading the file
    /// and laying the book's edits over it gives.
    func testTheRowsMetadataStaysTheFilesOnceAnEditIsWrittenIntoIt() throws {
        var book = try importedWorkingCopy()
        var edited = try XCTUnwrap(book.keptEPUBMetadata)
        edited.title = "Under the Hill"
        edited.author = "Ottoline Pryce-Mbeki"
        edited.publisher = "Harbour Steps Press"
        edited.publicationDate = "1907-03-02"

        _ = try EPUBParser.writeMetadata(edited, to: book.bookFileURL)
        book.title = edited.title
        book.author = edited.author
        book.epubPublisher = edited.publisher
        book.epubPublicationDate = edited.publicationDate

        let read = book.mergingEditableEPUBMetadata(try EPUBParser.readMetadata(url: book.bookFileURL))
        XCTAssertEqual(book.keptEPUBMetadata?.allFields, read.allFields)
        XCTAssertEqual(book.keptEPUBMetadata?.allFields, edited.allFields)
    }

    /// A row without any one of the fields, as the row of a book imported
    /// before rows kept them is, keeps no metadata, so the reader reads it
    /// from the file; nor does the row of a book of another format.
    func testARowWithoutEveryFieldKeepsNoMetadata() throws {
        let book = try importedWorkingCopy()
        XCTAssertNotNil(book.keptEPUBMetadata, "the imported book's row keeps no EPUB metadata")
        let fields: [(name: String, field: WritableKeyPath<Book, String?>)] = [
            ("publisher", \.epubPublisher),
            ("publication date", \.epubPublicationDate),
            ("ISBN", \.epubISBN),
            ("language", \.epubLanguage),
            ("identifier", \.epubIdentifier),
            ("EPUB version", \.epubVersion),
        ]

        for (name, field) in fields {
            var missing = book
            missing[keyPath: field] = nil
            XCTAssertNil(missing.keptEPUBMetadata, "a row without the \(name)")
        }
        var text = book
        text.format = .txt
        XCTAssertNil(text.keptEPUBMetadata, "a book that is not an EPUB")
    }

    // MARK: - Deep XML

    /// A package document nested 5,000 elements deep, which XMLDocument
    /// reads without complaint, is refused (B300) and released on a worker
    /// thread's 512 KiB stack, where an import reads it. Foundation releases
    /// a tree one nested call per level, so such a package once ended
    /// TextMouth as soon as it had been read.
    func testAPackageDocumentNestedThousandsDeepIsRefusedOnAWorkerStack() {
        let nesting = String(repeating: "<x>", count: 5_000) + String(repeating: "</x>", count: 5_000)
        let opf = TextPipelineFixtures.packageDocument(metadata: "<dc:title>Deep Package</dc:title>\(nesting)")
        let outcome = onWorkerSizedStack { () -> String in
            do { return try EPUBParser.parseOPF(opf).title } catch { return error.localizedDescription }
        }
        XCTAssertEqual(outcome, PortableXMLError.tooDeep.localizedDescription)
    }

    // MARK: - External Entities (U01)

    /// The text of the file on this Mac that the crafted EPUB below names.
    private static let secretText = "SECRET-FILE-TEXT"

    /// An EPUB whose package document and NCX declare an external entity
    /// naming a file on this Mac, and use it in the title, the author, a
    /// description, and a heading's label, is refused naming the package
    /// document: the guard (`XMLInputGuard`) refuses a document type
    /// with definitions of its own in any XML file of a book, so no reading
    /// (the metadata for the library, the book for the reader, nor the
    /// package Edit Metadata would write back into the EPUB) holds the file's
    /// text, and the EPUB is left as it was. XMLDocument once loaded such
    /// entities, so a crafted EPUB put a local file's text into the library
    /// and, on Edit Metadata, into the EPUB itself; since U01 the entity read
    /// as nothing and the book read; now the book is not read, because an
    /// internal subset can hide a tag that stalls the parser for 39 s.
    func testAnExternalEntityNeverBringsAFilesTextIntoTheBook() throws {
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let secret = folder.appendingPathComponent("secret.txt")
        try Data(Self.secretText.utf8).write(to: secret)
        let epub = try makeEPUBNamingAnEntity(for: secret)
        let before = try Data(contentsOf: epub)

        func assertRefused(_ label: String, _ body: () throws -> Void) {
            XCTAssertThrowsError(try body(), label) { error in
                guard case let EPUBParserError.unsafeFile(file, problem)? = error as? EPUBParserError else {
                    return XCTFail("\(label): \(error)")
                }
                XCTAssertEqual(file, "OEBPS/package.opf", label)
                XCTAssertEqual(problem, .ownDefinitions, label)
                XCTAssertFalse(error.localizedDescription.contains(Self.secretText), label)
            }
        }
        assertRefused("the metadata read for the library") { _ = try EPUBParser.readMetadata(url: epub) }
        assertRefused("the book read for the reader") { _ = try EPUBParser.parse(url: epub) }
        let metadata = EPUBMetadata(
            title: "Harbour Lamps", author: "A. Keeper", publisher: "", publicationDate: "",
            isbn: "", language: "en", identifier: "", epubVersion: "2.0")
        assertRefused("Edit Metadata") { _ = try EPUBParser.writeMetadata(metadata, to: epub) }
        XCTAssertEqual(try Data(contentsOf: epub), before, "the EPUB was changed")
    }

    /// An EPUB in the test's own temporary folder whose package document and
    /// NCX each declare the entity `leak` as the file at `secret`, using it
    /// in the title, the author, the publisher, a description, and the label
    /// of the NCX's one entry, which names the start of its one chapter.
    private func makeEPUBNamingAnEntity(for secret: URL) throws -> URL {
        let entity = "[<!ENTITY leak SYSTEM \"\(secret.absoluteString)\">]"
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE package \(entity)>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="uid">urn:uuid:8e3b2a71-4c5d-4f6e-9a0b-1c2d3e4f5a6b</dc:identifier>
        <dc:title>&leak;</dc:title><dc:creator>&leak;</dc:creator><dc:publisher>&leak;</dc:publisher>
        <dc:description>&leak;</dc:description>
        </metadata>
        <manifest><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        <item id="c1" href="chapter.xhtml" media-type="application/xhtml+xml"/></manifest>
        <spine toc="ncx"><itemref idref="c1"/></spine>
        </package>
        """
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE ncx \(entity)>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
        <navPoint id="n1"><navLabel><text>Lamps &leak;</text></navLabel><content src="chapter.xhtml"/></navPoint>
        </navMap></ncx>
        """
        let container = """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        let chapter = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Harbour</title></head>
        <body><p>Harbour lamps were lit at dusk.</p></body></html>
        """
        let files = [
            ("mimetype", "application/epub+zip"),
            ("META-INF/container.xml", container),
            ("OEBPS/package.opf", opf),
            ("OEBPS/toc.ncx", ncx),
            ("OEBPS/chapter.xhtml", chapter),
        ]
        return try TextPipelineFixtures.writeEPUB(
            files.map { TestZIPEntry($0.0, Data($0.1.utf8)) }, named: "entity.epub", for: self
        )
    }

    /// A working copy of the Alice EPUB, imported as the developer imports a
    /// book into the hosted tests' library. The copy and the book's package
    /// are removed when the test ends.
    private func importedWorkingCopy() throws -> Book {
        let copy = try makeWorkingCopy()
        addTeardownBlock { try? FileManager.default.removeItem(at: copy) }
        return try TextPipelineFixtures.imported(copy, for: self)
    }

    private func makeWorkingCopy() throws -> URL {
        let fixture = try requireFile("alice.epub")
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).epub")
        try FileManager.default.copyItem(at: fixture, to: copy)
        return copy
    }

    // MARK: - ISBN Recognition and Normalization (B179)

    /// `ISBN.canonical` normalizes ISBN-10 (including trailing X) and ISBN-13
    /// (978 and 979) across prefixes, hyphens, and spaces; rejects wrong check
    /// digits, non-ASCII digits, and repeated-digit placeholders.
    func testISBNNormalizationAndValidation() {
        // ISBN-10 and its ISBN-13 share one canonical form.
        XCTAssertEqual(ISBN.canonical("0-306-40615-2"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("978-0-306-40615-7"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("urn:isbn:978-0-306-40615-7"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("URN:ISBN: 978\u{2013}0\u{00A0}306\u{2010}40615-7"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("ISBN-13: 978 0 306 40615 7"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("ISBN-10: 0-306-40615-2"), "9780306406157")
        XCTAssertEqual(ISBN.canonical("isbn 0306406152"), "9780306406157")

        // ISBN-10 with check digit X (upper or lower) converts to ISBN-13.
        XCTAssertEqual(ISBN.canonical("0-8044-2957-X"), "9780804429573")
        XCTAssertEqual(ISBN.canonical("urn:isbn:0-8044-2957-x"), "9780804429573")
        XCTAssertEqual(ISBN.canonical("9780804429573"), "9780804429573")

        // 979 ISBN-13 numbers have no ISBN-10 and stay 979.
        XCTAssertEqual(ISBN.canonical("979-10-323-0569-0"), "9791032305690")
        XCTAssertEqual(ISBN.canonical("urn:isbn:9791032305690"), "9791032305690")

        // Wrong check digits, non-978/979 prefixes, non-ASCII digits, and placeholders are rejected.
        XCTAssertNil(ISBN.canonical("978-0-306-40615-8"))
        XCTAssertNil(ISBN.canonical("0-306-40615-3"))
        XCTAssertNil(ISBN.canonical("977-0-306-40615-0"))
        XCTAssertNil(ISBN.canonical("0-8044-295X-7"))
        XCTAssertNil(ISBN.canonical("\u{0669}\u{0667}\u{0668}\u{0660}\u{0663}\u{0660}\u{0666}\u{0664}\u{0660}\u{0666}\u{0661}\u{0665}\u{0667}"))
        XCTAssertNil(ISBN.canonical("0000000000"))
        XCTAssertNil(ISBN.canonical("0-000-00000-0"))
        XCTAssertNil(ISBN.canonical("0000000000000"))
        XCTAssertNil(ISBN.canonical("1111111111"))
        XCTAssertTrue(ISBN.isPlaceholder("0000000000"))
        XCTAssertTrue(ISBN.isPlaceholder("urn:isbn:0-000-00000-0"))
        XCTAssertTrue(ISBN.isPlaceholder("1111111111"))
        XCTAssertFalse(ISBN.isPlaceholder("978-0-306-40615-7"))
    }

    /// `EPUBParser.parseMetadata` recognizes prefixed and hyphenated ISBNs,
    /// keeps the publisher's punctuation without the prefix for Book
    /// Settings, and leaves invalid or placeholder identifiers out.
    func testParseMetadataRecognizesPrefixedISBNAndDropsOnlyThePrefix() throws {
        let opf = TextPipelineFixtures.packageDocument(metadata: """
            <dc:title>Signals</dc:title>
            <dc:identifier>urn:isbn:978-0-306-40615-7</dc:identifier>
            """)
        let metadata = try EPUBParser.parseMetadata(opf, file: "package.opf")
        XCTAssertEqual(metadata.isbn, "978-0-306-40615-7")
        // The fixture's package names its UUID as the book's own, so the ISBN after it no longer takes that place (B441).
        XCTAssertEqual(metadata.identifier, "urn:uuid:5d1c0e7a-2b4f-4c8e-9a6d-3f2e1b0c9d8e")

        let isbn10OPF = TextPipelineFixtures.packageDocument(metadata: """
            <dc:title>Signals</dc:title>
            <dc:identifier>ISBN-10: 0-8044-2957-X</dc:identifier>
            """)
        XCTAssertEqual(try EPUBParser.parseMetadata(isbn10OPF, file: "package.opf").isbn, "0-8044-2957-X")

        let badCheckOPF = TextPipelineFixtures.packageDocument(metadata: """
            <dc:title>Signals</dc:title>
            <dc:identifier>urn:isbn:978-0-306-40615-8</dc:identifier>
            """)
        XCTAssertEqual(try EPUBParser.parseMetadata(badCheckOPF, file: "package.opf").isbn, "")

        let zerosOPF = TextPipelineFixtures.packageDocument(metadata: """
            <dc:title>Signals</dc:title>
            <dc:identifier opf:scheme="ISBN">0000000000</dc:identifier>
            """)
        XCTAssertEqual(try EPUBParser.parseMetadata(zerosOPF, file: "package.opf").isbn, "")
    }
}

private struct SimulatedReplacementError: Error {}

extension EPUBMetadata {
    /// Every field, by name, so that comparing two metadata names each field
    /// that differs.
    var allFields: [String: String] {
        [
            "title": title,
            "author": author,
            "publisher": publisher,
            "publicationDate": publicationDate,
            "isbn": isbn,
            "language": language,
            "identifier": identifier,
            "epubVersion": epubVersion,
            "series": details.series,
            "seriesNumber": details.seriesNumber,
            "narrator": details.narrator,
        ]
    }
}
