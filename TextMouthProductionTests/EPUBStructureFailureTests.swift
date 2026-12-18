import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// EPUBs broken before any chapter can be found (audit U17): no container,
/// a container naming no package document, a package document that is
/// missing or is not XML, a reading order with nothing in it, and one that
/// names only items the manifest does not list. They are untrusted input,
/// which must fail by name: the direct reader throws the error it throws
/// today, and an import fails while reading the book's text with that
/// error's sentence, leaving no package, adding no row, and keeping the
/// original as it was (`assertImportRefused`).
///
/// Copy protection (B28) also stops the import before the first chapter.
/// Tests use ordinary readable text with synthetic encryption declarations.
final class EPUBStructureFailureTests: XCTestCase {

    // MARK: - Copy Protection

    /// The refusal follows Kindle's wording but must name the right format
    /// both in the import alert and in the English log.
    func testProtectionRefusalNamesEPUB() {
        XCTAssertEqual(EPUBParserError.copyProtected.localizedDescription, Self.protectedSentence)
        XCTAssertEqual(EPUBParserError.copyProtected.logDescription, Self.protectedSentence)
        XCTAssertEqual(MOBIError.copyProtected.localizedDescription, Self.protectedSentence.replacingOccurrences(of: "EPUB", with: "Kindle"))
    }

    private static let protectedSentence = "This EPUB book is copy-protected, and TextMouth can't read copy-protected books."

    /// Direct reading and both stages of a library import must refuse the
    /// whole book by name, leaving no row or package and keeping the source.
    @MainActor
    func testEncryptedChapterStopsTheImport() throws {
        let epub = try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"))
        try assertRefused(epub, throwing: .copyProtected, saying: Self.protectedSentence)
    }

    /// Add from URL has already saved the response in its own folder.
    /// Hand the import that file, without any network traffic.
    @MainActor
    func testAddFromURLReportsTheProtectionOfTheDownloadedBook() throws {
        let epub = try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"))
        let address = try XCTUnwrap(URL(string: "https://example.org/splice.epub"))
        let download = WebDownload(
            file: epub, folder: epub.deletingLastPathComponent(), source: WebSource(address: address),
            isPage: false, isArchive: false
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        library.importWebDownload(download, toFolder: importFolder())
        XCTAssertTrue(eventually(within: 20) { library.showError }, "No refusal for the downloaded EPUB")
        XCTAssertEqual(library.errorMessage, "Could not import “\(epub.lastPathComponent)”. Reading its text failed: \(Self.protectedSentence)")
        XCTAssertTrue(library.library.books.isEmpty)
    }

    /// The archive's summary lists this book as a failure, never among
    /// those added with missing chapters.
    func testZIPImportNamesTheProtectedBook() throws {
        let epub = try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"))
        let zip = try makeTemporaryZip(prefix: "ProtectedBook", entries: [epub.lastPathComponent: Data(contentsOf: epub)])
        defer { try? FileManager.default.removeItem(at: zip) }
        let result = try FileImportService.importZip(from: zip, toFolder: importFolder())
        XCTAssertTrue(result.books.isEmpty)
        XCTAssertTrue(result.incompleteBooks.isEmpty)
        XCTAssertEqual(result.failures, [
            ZipImportFailure(fileName: epub.lastPathComponent, message: "Reading its text failed: \(Self.protectedSentence)")
        ])
    }

    /// Give Redo Text Extraction's cache writer an old library copy with
    /// readable cached text. A failed extraction must not replace that text.
    func testRedoTextExtractionRefusesProtectionAndKeepsThePreviousText() throws {
        let original = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument())
        var book = try FileImportService.importFile(from: original, toFolder: importFolder())
        let cache = MarkdownCacheService.cacheURL(for: book)
        let earlier = try Data(contentsOf: cache)
        let protected = try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"))
        try Data(contentsOf: protected).write(to: URL(fileURLWithPath: book.filePath), options: .atomic)
        book.pageReaderVersion = "1.0.3"
        XCTAssertThrowsError(try MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(
            for: &book, replacingEditedText: true
        )) { error in
            XCTAssertEqual(Thrown(error), .copyProtected)
        }
        XCTAssertEqual(try Data(contentsOf: cache), earlier)
        XCTAssertEqual(book.pageReaderVersion, "1.0.3")
    }

    /// A folder in the hosted test library, removed even if an import
    /// which should fail unexpectedly publishes a package.
    private func importFolder() -> String {
        let name = "Protection \(UUID().uuidString)"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return name
    }

    /// A method belongs only to its own resource. A font may come first,
    /// and neither the navigation nor a picture has to be in the spine.
    func testEncryptionListRecognizesResourcesByTheirArchivePaths() throws {
        let font = Self.encrypted("OEBPS/font.otf", method: "http://www.idpf.org/2008/embedding")
        for (uri, member) in [
            ("./OEBPS/ch1.xhtml", "OEBPS/ch1.xhtml"),
            ("OEBPS/nav.xhtml", "OEBPS/nav.xhtml"),
            ("OEBPS/fig%201.png", "OEBPS/fig 1.png")
        ] {
            var extras = [TestZIPEntry("OEBPS/font.otf", Data())]
            if member != "OEBPS/ch1.xhtml" { extras.append(TestZIPEntry(member, Data())) }
            let epub = try encryptionBook(font + Self.encrypted(uri), extras: extras)
            let archive = IndexedArchive(try EPUBParser.openArchive(at: epub))
            XCTAssertTrue(try EPUBParser.isCopyProtected(archive), uri)
        }
    }

    /// A stale reference on its own is inconclusive. ADEPT or LCP rights
    /// beside it identify a protected book, even in an incomplete copy.
    func testOnlyALicenseAlongsideEncryptionConfirmsAMissingResource() throws {
        let stale = Self.encrypted("OEBPS/gone.xhtml")
        for license in ["META-INF/rights.xml", "META-INF/license.lcpl"] {
            let sidecar = TestZIPEntry(license, Data())
            let cases: [(String, [TestZIPEntry], Bool)] = [
                (stale, [], false), ("", [sidecar], false), (stale, [sidecar], true)
            ]
            for (list, extras, expected) in cases {
                let epub = try encryptionBook(list, extras: extras)
                let archive = IndexedArchive(try EPUBParser.openArchive(at: epub))
                XCTAssertEqual(try EPUBParser.isCopyProtected(archive), expected, "\(license), \(list)")
            }
        }
    }

    /// Both font algorithms leave the chapter readable. A stale reference
    /// alone must likewise leave all the text in the imported book.
    func testObfuscatedFontsAndStaleReferencesPreserveTheImportedText() throws {
        let original = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument())
        let expected = try EPUBParser.parse(url: original).chapters.map(\.text)
        XCTAssertTrue(expected.joined().contains("Unlay the strands"))
        let fonts = Self.encrypted("OEBPS/body.ttf", method: "http://www.idpf.org/2008/embedding")
            + Self.encrypted("OEBPS/title.otf", method: "http://ns.adobe.com/pdf/enc#RC")
        let resources = [TestZIPEntry("OEBPS/body.ttf", Data()), TestZIPEntry("OEBPS/title.otf", Data())]
        for list in [fonts, Self.encrypted("OEBPS/absent.xhtml")] {
            let epub = try encryptionBook(list, extras: resources)
            let imported = try FileImportService.importFileWithReport(from: epub, toFolder: importFolder())
            XCTAssertTrue(imported.report.isComplete, list)
            let cache = try String(contentsOf: MarkdownCacheService.cacheURL(for: imported.book), encoding: .utf8)
            XCTAssertTrue(cache.contains("Unlay the strands"), cache)
            XCTAssertEqual(try EPUBParser.parse(url: epub).chapters.map(\.text), expected, list)
        }
    }

    /// A list TextMouth can't read declares nothing: the book reads as it did
    /// before TextMouth read lists, and one line in the debug log says why
    /// (B28). Each list here would name the first chapter, which holds
    /// ciphertext, were it read: so a list read in part, or an entity
    /// expanded, would stop the book as copy-protected, and a list taken for
    /// damage would stop it as damaged. The second chapter is readable text,
    /// which every book here must keep. The list too large to read is
    /// measured against a text limit lowered to 4,096 bytes, which every
    /// other file of the book is under.
    func testAListTextMouthCannotReadDeclaresNothing() throws {
        let entries = Self.encrypted("OEBPS/ch1.xhtml")
        let deep = PortableXMLDocument.maximumDepth
        let unreadable: [(shape: String, list: String, textLimit: Int64?)] = [
            ("empty", "", nil),
            ("not well-formed", Self.encryptionList(entries + "<broken"), nil),
            ("larger than TextMouth reads from one file",
             Self.encryptionList(entries + String(repeating: " ", count: 4_096)), 4_096),
            ("nested too deep",
             Self.encryptionList(entries + String(repeating: "<e>", count: deep) + String(repeating: "</e>", count: deep)), nil),
            ("defining an entity of its own", """
             <!DOCTYPE encryption [<!ENTITY book "OEBPS/ch1.xhtml">]>
             \(Self.encryptionList(Self.encrypted("&book;")))
             """, nil),
            ("in an encoding the XML guard can't see through",
             #"<?xml version="1.0" encoding="UNICODE-1-1-UTF-7"?>"# + Self.encryptionList(entries), nil),
        ]
        for testCase in unreadable {
            let epub = try makeEPUB(
                container: Self.container(), packageDocument: Self.twoChapterPackage, chapter: Self.ciphertext,
                extras: [
                    TestZIPEntry("OEBPS/ch2.xhtml", Data(Self.secondChapter.utf8)),
                    TestZIPEntry(EPUBParser.encryptionListPath, Data(testCase.list.utf8)),
                ]
            )
            var limits = ArchiveEntryLimits.standard
            limits.text = testCase.textLimit ?? limits.text
            let ignoredBefore = debugLogLines(containing: "EPUB_ENCRYPTION_LIST_IGNORED: ").count
            ArchiveEntryLimits.$current.withValue(limits) {
                do {
                    let text = try EPUBParser.parse(url: epub).chapters.map(\.text).joined(separator: "\n")
                    XCTAssertTrue(text.contains(Self.secondChapterWords), "a list \(testCase.shape) lost the readable chapter: \(text)")
                } catch {
                    XCTFail("a list \(testCase.shape) stopped the book: \(error)")
                }
            }
            XCTAssertEqual(
                debugLogLines(containing: "EPUB_ENCRYPTION_LIST_IGNORED: ").count, ignoredBefore + 1,
                "a list \(testCase.shape) was not logged once as ignored"
            )
        }
    }

    // MARK: - The Container

    /// An EPUB without META-INF/container.xml says that file is missing.
    @MainActor
    func testAnEPUBWithoutItsContainerSaysTheContainerIsMissing() throws {
        let epub = try makeEPUB(container: nil, packageDocument: Self.packageDocument())

        try assertRefused(epub, throwing: .missingContainer, saying: "The EPUB is missing META-INF/container.xml.")
    }

    /// A container that names no rootfile says the package document is
    /// missing.
    @MainActor
    func testAContainerWithoutARootfileSaysThePackageDocumentIsMissing() throws {
        let epub = try makeEPUB(container: Self.container(rootfiles: ""), packageDocument: Self.packageDocument())

        try assertRefused(epub, throwing: .missingOPF, saying: Self.missingPackageDocument)
    }

    /// A rootfile without its `full-path` attribute names no package
    /// document, which is reported as missing too.
    @MainActor
    func testARootfileWithoutItsPathSaysThePackageDocumentIsMissing() throws {
        let rootfile = #"<rootfile media-type="application/oebps-package+xml"/>"#
        let epub = try makeEPUB(container: Self.container(rootfiles: rootfile), packageDocument: Self.packageDocument())

        try assertRefused(epub, throwing: .missingOPF, saying: Self.missingPackageDocument)
    }

    // MARK: - The Package Document

    /// A rootfile naming a package document the archive does not hold is
    /// reported as a package document that could not be parsed.
    @MainActor
    func testARootfileNamingAMissingPackageDocumentSaysItCouldNotBeParsed() throws {
        let epub = try makeEPUB(container: Self.container(), packageDocument: nil)

        // Doubtful, pinned as today: the document is missing, not unparsable (posted to bughunt-lead).
        try assertRefused(epub, throwing: .invalidOPF, saying: "The EPUB package document could not be parsed.")
    }

    // Mac only: Foundation's XML parser on iOS reports code 111 where the Mac's reports code 4 for this document.
    #if os(macOS)
    /// A package document that is not XML fails with the sentence of
    /// Foundation's XML reader, which the parser passes on as it is.
    @MainActor
    func testAPackageDocumentThatIsNotXMLGivesTheXMLReadersSentence() throws {
        let epub = try makeEPUB(container: Self.container(), packageDocument: "This is not a package document.")

        // Doubtful, pinned as today: libxml2's words name no file and end in a line break (posted to bughunt-lead).
        try assertRefused(
            epub,
            throwing: .foreign(domain: "NSXMLParserErrorDomain", code: 4),
            saying: "Line 1: Document is empty\n"
        )
    }
    #endif

    // MARK: - A Tag With Too Many Attributes

    /// A tag of more than 1,024 attributes (`XMLInputGuard.mostAttributesInATag`,
    /// 27 times the most in any of 3.98 million real start tags) in the container
    /// or the package document is refused as damage, naming the file, before
    /// the XML reader sees it: 200,000 attributes in one tag cost the reader
    /// seconds, and a hostile book could stall an import with them. The bound
    /// of five seconds is far above the refusal and below the reader's cost.
    @MainActor
    func testATagWithTooManyAttributesIsRefusedAsDamageNamingTheFile() throws {
        let many = (0..<200_000).map { "a\($0)=\"\"" }.joined(separator: " ")
        let hostileContainer = Self.container().replacingOccurrences(of: "<rootfiles>", with: "<rootfiles \(many)>")
        let hostilePackage = Self.packageDocument().replacingOccurrences(of: "<manifest>", with: "<manifest \(many)>")
        let cases: [(file: String, container: String, package: String)] = [
            ("META-INF/container.xml", hostileContainer, Self.packageDocument()),
            ("OEBPS/content.opf", Self.container(), hostilePackage),
        ]
        for testCase in cases {
            let epub = try makeEPUB(container: testCase.container, packageDocument: testCase.package)
            let clock = ContinuousClock()
            let start = clock.now
            try assertRefused(
                epub,
                throwing: .otherEPUBError(String(describing: EPUBParserError.damagedFile(
                    file: testCase.file, reason: XMLInputGuard.tooManyAttributesProblem))),
                saying: "The file “\(testCase.file)” in this book is damaged or incomplete: "
                    + "it has a tag with too many attributes for TextMouth to read safely. "
                    + "Get a fresh copy of the book, then import it again.")
            XCTAssertLessThan(clock.now - start, .seconds(5), "\(testCase.file) took too long")
        }
    }

    /// A container or package document with definitions of its own, or in an
    /// encoding the guard cannot see through, is refused (it is not damaged)
    /// naming the file, in the EPUB's own sentences, and one that names an
    /// external type is read.
    @MainActor
    func testAnEPUBFileWithOwnDefinitionsOrAStatefulEncodingIsRefused() throws {
        let subset = Self.container().replacingOccurrences(
            of: "<container", with: "<!DOCTYPE container [<!ENTITY e \"x>y<!--\">]><container")
        let epub = try makeEPUB(container: subset, packageDocument: Self.packageDocument())
        try assertRefused(
            epub,
            throwing: .otherEPUBError(String(describing: EPUBParserError.unsafeFile(
                file: "META-INF/container.xml", problem: .ownDefinitions))),
            saying: "TextMouth can't safely read the file \u{201C}META-INF/container.xml\u{201D} in this book, because it "
                + "defines entities of its own. Open the book in the program that made it, save it again, then import it again.")
        let stateful = Self.packageDocument().replacingOccurrences(
            of: "<?xml version=\"1.0\" encoding=\"UTF-8\"?>", with: "<?xml version=\"1.0\" encoding\n=\n\"UNICODE-1-1-UTF-7\"?>")
        XCTAssertNotEqual(stateful, Self.packageDocument())
        let statefulEPUB = try makeEPUB(container: Self.container(), packageDocument: stateful)
        try assertRefused(
            statefulEPUB,
            throwing: .otherEPUBError(String(describing: EPUBParserError.unsafeFile(
                file: "OEBPS/content.opf", problem: .encoding("UNICODE-1-1-UTF-7")))),
            saying: "TextMouth can't safely read the file \u{201C}OEBPS/content.opf\u{201D} in this book, because it is "
                + "written in the UNICODE-1-1-UTF-7 encoding. Save it as UTF-8, then import it again.")
        let external = Self.packageDocument().replacingOccurrences(
            of: "<package", with: "<!DOCTYPE package PUBLIC \"-//X//EN\" \"http://example.org/x.dtd\"><package")
        XCTAssertNoThrow(try EPUBParser.parseOPF(external))
    }

    // MARK: - The Reading Order

    /// A package document whose spine names nothing says the book has no
    /// reading order.
    @MainActor
    func testAnEmptySpineSaysTheBookHasNoReadingOrder() throws {
        let epub = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument(spine: ""))

        try assertRefused(epub, throwing: .missingSpine, saying: "The EPUB has no reading order (spine).")
    }

    /// A spine whose every itemref names an item the manifest does not list
    /// has no chapter to read, and the sentence names each chapter left out
    /// by the name the spine gives it.
    @MainActor
    func testItemrefsNamingNoManifestItemNameEveryChapterLeftOut() throws {
        let spine = #"<itemref idref="appendix"/><itemref idref="glossary"/>"#
        let epub = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument(spine: spine))
        let report = ExtractionReport(
            container: EPUBParser.bookNameInMessages,
            chapterCount: 2,
            omissions: [
                ExtractionOmission(chapterNumber: 1, member: "appendix", reason: .unlistedItem),
                ExtractionOmission(chapterNumber: 2, member: "glossary", reason: .unlistedItem)
            ]
        )

        try assertRefused(
            epub,
            throwing: .noReadableChapters(report),
            saying: "None of the 2 chapters could be read: chapter 1 (“appendix”) has no file listed in this EPUB book; "
                + "chapter 2 (“glossary”) has no file listed in this EPUB book. "
                + "Get a fresh copy of the book, then import it again."
        )
    }

    // MARK: - Assertions

    /// The sentence `missingOPF` gives.
    private static let missingPackageDocument = "The EPUB is missing its package document (OPF file)."

    /// The error a reader threw, reduced to what these tests compare: the
    /// `EPUBParserError` case, with the report `noReadableChapters` carries,
    /// or the domain and code of an error from outside the parser.
    private enum Thrown: Equatable {
        case copyProtected
        case missingContainer
        case missingOPF
        case invalidOPF
        case missingSpine
        case noReadableChapters(ExtractionReport)
        /// Another `EPUBParserError` case, as the error describes itself.
        case otherEPUBError(String)
        /// An error from outside the parser, such as Foundation's XML reader.
        case foreign(domain: String, code: Int)

        /// What `error` is, in these terms.
        init(_ error: Error) {
            guard let epubError = error as? EPUBParserError else {
                let nsError = error as NSError
                self = .foreign(domain: nsError.domain, code: nsError.code)
                return
            }
            switch epubError {
            case .copyProtected: self = .copyProtected
            case .missingContainer: self = .missingContainer
            case .missingOPF: self = .missingOPF
            case .invalidOPF: self = .invalidOPF
            case .missingSpine: self = .missingSpine
            case .noReadableChapters(let report): self = .noReadableChapters(report)
            default: self = .otherEPUBError(String(describing: epubError))
            }
        }
    }

    /// Asserts that `epub` is refused by name: the direct reader throws
    /// `expected`, whose sentence is `sentence`, and an import fails with
    /// that sentence and leaves everything as it was.
    @MainActor
    private func assertRefused(
        _ epub: URL,
        throwing expected: Thrown,
        saying sentence: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertThrowsError(try EPUBParser.parse(url: epub), file: file, line: line) { error in
            XCTAssertEqual(Thrown(error), expected, file: file, line: line)
            XCTAssertEqual(error.localizedDescription, sentence, file: file, line: line)
        }
        try assertImportRefused(epub, saying: sentence, file: file, line: line)
    }

    // MARK: - Fixtures

    /// A declaration only. The chapter stays readable so a missed check
    /// would import it successfully.
    private static func encrypted(_ uri: String, method: String = "http://www.w3.org/2001/04/xmlenc#aes256-cbc") -> String {
        """
        <x:EncryptedData><x:EncryptionMethod Algorithm="\(method)"/>
        <x:CipherData><x:CipherReference URI="\(uri)"/></x:CipherData></x:EncryptedData>
        """
    }

    /// An encryption list holding `entries` under its root, which declares
    /// the container's namespace and XML Encryption's as `x`.
    private static func encryptionList(_ entries: String) -> String {
        """
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:x="http://www.w3.org/2001/04/xmlenc#">
        \(entries)
        </encryption>
        """
    }

    /// Add the protection list and any resources or license files it needs.
    private func encryptionBook(_ list: String, extras: [TestZIPEntry] = []) throws -> URL {
        try makeEPUB(
            container: Self.container(), packageDocument: Self.packageDocument(),
            extras: extras + [TestZIPEntry(EPUBParser.encryptionListPath, Data(Self.encryptionList(list).utf8))]
        )
    }

    /// Bytes as an encrypted file holds them, an initialization vector and
    /// cipher blocks: they begin with no byte markup begins with. Made up
    /// for these tests, not any cipher's output; read as text, they make
    /// gibberish, as an encrypted chapter did before B28.
    private static let ciphertext = Data((0..<256).map { UInt8(truncatingIfNeeded: 0x9D &+ $0 &* 37) })

    /// The second chapter of a two-chapter book, readable text that stays
    /// whatever becomes of the first.
    private static let secondChapter = """
    <?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Whipping</title></head>
    <body><h1>Whipping</h1><p>\(secondChapterWords)</p></body></html>
    """

    /// The words of `secondChapter`'s paragraph.
    private static let secondChapterWords = "Bind the cut end with waxed twine so it cannot fray."

    /// A package document of two chapters, ch1 then ch2 (`secondChapter`).
    private static let twoChapterPackage = packageDocument(
        spine: #"<itemref idref="ch1"/><itemref idref="ch2"/>"#,
        items: #"<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>"#
    )

    /// A container document holding `rootfiles`, by default the one that
    /// names the package document at OEBPS/content.opf, as the container
    /// `ArchiveEntryReaderTests` builds its EPUBs with.
    private static func container(
        rootfiles: String = #"<rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>"#
    ) -> String {
        """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles>\(rootfiles)</rootfiles>
        </container>
        """
    }

    /// A package document whose manifest lists the one chapter, then
    /// `items`, and whose spine holds `spine`, by default an itemref naming
    /// that chapter.
    private static func packageDocument(spine: String = #"<itemref idref="ch1"/>"#, items: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">urn:uuid:5e0b7c1a-93d2-4f68-b0a4-2c7d91e3f856</dc:identifier>
        <dc:title>Rope and Splice</dc:title><dc:creator>Folasade Brandvold</dc:creator><dc:language>en</dc:language>
        </metadata>
        <manifest><item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>\(items)</manifest>
        <spine>\(spine)</spine>
        </package>
        """
    }

    /// The book's one chapter, which a book broken before its reading order
    /// never reaches.
    private static let chapter = """
    <?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Splicing</title></head>
    <body><h1>Splicing</h1><p>Unlay the strands a hand's width before tucking the first one.</p></body></html>
    """

    /// "Rope and Splice.epub" in a sandbox folder of its own: the mimetype,
    /// then `container` at META-INF/container.xml and `packageDocument` at
    /// OEBPS/content.opf (each left out when nil), then `chapter` at
    /// OEBPS/ch1.xhtml (when nil, the readable one), then `extras`, stored
    /// in that order with `TestZIPEntry`.
    private func makeEPUB(
        container: String?,
        packageDocument: String?,
        chapter: Data? = nil,
        extras: [TestZIPEntry] = []
    ) throws -> URL {
        var entries = [TestZIPEntry("mimetype", Data("application/epub+zip".utf8))]
        if let container {
            entries.append(TestZIPEntry("META-INF/container.xml", Data(container.utf8)))
        }
        if let packageDocument {
            entries.append(TestZIPEntry("OEBPS/content.opf", Data(packageDocument.utf8)))
        }
        entries.append(TestZIPEntry("OEBPS/ch1.xhtml", chapter ?? Data(Self.chapter.utf8)))
        entries += extras
        let zip = try makeTemporaryZip(prefix: "EPUBStructureFailure", orderedEntries: entries)
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        let epub = try makeSandboxDirectory("EPUBStructureFailure").appendingPathComponent("Rope and Splice.epub")
        try FileManager.default.moveItem(at: zip, to: epub)
        return epub
    }
}
