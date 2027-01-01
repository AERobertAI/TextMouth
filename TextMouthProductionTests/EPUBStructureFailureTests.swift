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
/// A book whose encryption list encrypts a chapter of its reading order is
/// copy-protected (B28), and stops its import before any of it is kept.
/// Nothing else the list says stops a book. Every book here is made in the
/// test, an encrypted chapter being made-up bytes (`ciphertext`); none is a
/// real protected book.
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
        try assertRefused(try protectedBook(), throwing: .copyProtected, saying: Self.protectedSentence)
    }

    /// Add from URL has already saved the response in its own folder.
    /// Hand the import that file, without any network traffic.
    @MainActor
    func testAddFromURLReportsTheProtectionOfTheDownloadedBook() throws {
        let epub = try protectedBook()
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
        let epub = try protectedBook()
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
    /// readable cached text. A failed extraction must not replace that text,
    /// nor stamp the book with the page reader a successful one records.
    func testRedoTextExtractionRefusesProtectionAndKeepsThePreviousText() throws {
        let original = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument())
        var book = try FileImportService.importFile(from: original, toFolder: importFolder())
        let cache = MarkdownCacheService.cacheURL(for: book)
        let earlier = try Data(contentsOf: cache)
        let protected = try protectedBook()
        try Data(contentsOf: protected).write(to: URL(fileURLWithPath: book.filePath), options: .atomic)
        book.pageReaderVersion = "1.0.0"
        XCTAssertThrowsError(try MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(
            for: &book, replacingEditedText: true
        )) { error in
            XCTAssertEqual(Thrown(error), .copyProtected)
        }
        XCTAssertEqual(try Data(contentsOf: cache), earlier)
        XCTAssertEqual(book.pageReaderVersion, "1.0.0", "a refused reading stamped the book")
    }

    /// A folder in the hosted test library, removed even if an import
    /// which should fail unexpectedly publishes a package.
    private func importFolder() -> String {
        let name = "Protection \(UUID().uuidString)"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return name
    }

    /// The files an encryption list encrypts (B28) are named by their paths
    /// as the archive spells them, read from its root (EPUB 3.3, 4.2.6.2),
    /// and only when the archive holds them. A font obfuscation, by either
    /// algorithm and with white space around its name, spares only its own
    /// entry's file; an entry without a method counts; and a key's own
    /// entry, a stale reference, and a rights or license file beside one
    /// name nothing.
    func testTheListNamesTheFilesACipherEncrypts() throws {
        let firstChapter: Set<String> = ["OEBPS/ch1.xhtml"]
        let idpf = "http://www.idpf.org/2008/embedding"
        let adobe = "http://ns.adobe.com/pdf/enc#RC"
        let fonts = [TestZIPEntry("OEBPS/body.ttf", Data()), TestZIPEntry("OEBPS/title.otf", Data())]
        let licenses = [TestZIPEntry("META-INF/rights.xml", Data()), TestZIPEntry("META-INF/license.lcpl", Data())]
        // Adobe ADEPT's entry, which names its key by a resource of Adobe's
        // (as Readium's EPUB sniffer finds ADEPT), and LCP's, which takes its
        // key from the license (Readium LCP, 2.2), each in its own default
        // namespace as the real lists write them.
        let adept = """
        <EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#">
        <EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
        <KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#">
        <resource xmlns="http://ns.adobe.com/adept">urn:uuid:3f6e1c52-0a9d-4b7e-8c21-d54f0e9a6b13</resource>
        </KeyInfo>
        <CipherData><CipherReference URI="OEBPS/ch1.xhtml"/></CipherData>
        </EncryptedData>
        """
        let lcp = """
        <EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#">
        <EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/>
        <KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#">
        <RetrievalMethod URI="license.lcpl#/encryption/content_key" Type="http://readium.org/2014/01/lcp#EncryptedContentKey"/>
        </KeyInfo>
        <CipherData><CipherReference URI="OEBPS/ch1.xhtml"/></CipherData>
        <EncryptionProperties><EncryptionProperty xmlns:ns="http://www.idpf.org/2016/encryption#compression">
        <ns:Compression Method="8" OriginalLength="1450"/>
        </EncryptionProperty></EncryptionProperties>
        </EncryptedData>
        """
        let prefixed = """
        <ocf:encryption xmlns:ocf="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
        <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
        <enc:CipherData><enc:CipherReference URI="OEBPS/ch1.xhtml"/></enc:CipherData></enc:EncryptedData>
        </ocf:encryption>
        """
        let cases: [(shape: String, list: String, extras: [TestZIPEntry], expected: Set<String>)] = [
            ("a path from the root", Self.encryptionList(Self.encrypted("OEBPS/ch1.xhtml")), [], firstChapter),
            ("a path starting ./", Self.encryptionList(Self.encrypted("./OEBPS/ch1.xhtml")), [], firstChapter),
            ("a path starting /", Self.encryptionList(Self.encrypted("/OEBPS/ch1.xhtml")), [], firstChapter),
            ("a path climbing above the root", Self.encryptionList(Self.encrypted("../OEBPS/ch1.xhtml")), [], firstChapter),
            ("a path with a fragment", Self.encryptionList(Self.encrypted("OEBPS/ch1.xhtml#start")), [], firstChapter),
            ("a percent-encoded path", Self.encryptionList(Self.encrypted("OEBPS/fig%201.png")),
             [TestZIPEntry("OEBPS/fig 1.png", Data())], ["OEBPS/fig 1.png"]),
            ("a path in another case than the archive's", Self.encryptionList(Self.encrypted("oebps/CH1.XHTML")), [], firstChapter),
            ("Adobe ADEPT's entry", Self.encryptionList(adept), [], firstChapter),
            ("LCP's entry", Self.encryptionList(lcp), [TestZIPEntry("META-INF/license.lcpl", Data())], firstChapter),
            ("a list whose root and entries have prefixes of their own", prefixed, [], firstChapter),
            ("a font obfuscated before the chapter",
             Self.encryptionList(Self.encrypted("OEBPS/body.ttf", method: idpf) + Self.encrypted("OEBPS/ch1.xhtml")), fonts, firstChapter),
            ("fonts obfuscated by both algorithms",
             Self.encryptionList(Self.encrypted("OEBPS/body.ttf", method: idpf) + Self.encrypted("OEBPS/title.otf", method: adobe)),
             fonts, []),
            ("an obfuscation with white space around its name",
             Self.encryptionList(Self.encrypted("OEBPS/body.ttf", method: " \(idpf)\n")), fonts, []),
            ("an entry without a method", Self.encryptionList(Self.entryWithoutMethod("OEBPS/ch1.xhtml")), [], firstChapter),
            ("a stale reference", Self.encryptionList(Self.encrypted("OEBPS/gone.xhtml")), [], []),
            ("a stale reference beside rights and a license", Self.encryptionList(Self.encrypted("OEBPS/gone.xhtml")), licenses, []),
            ("a key's own entry", Self.encryptionList(Self.encryptedKey("OEBPS/ch1.xhtml")), [], []),
        ]
        var mismatches: [String] = []
        for testCase in cases {
            let epub = try makeEPUB(
                container: Self.container(), packageDocument: Self.packageDocument(),
                extras: testCase.extras + [TestZIPEntry(EPUBParser.encryptionListPath, Data(testCase.list.utf8))]
            )
            let found = try EPUBParser.encryptedMembers(of: IndexedArchive(try EPUBParser.openArchive(at: epub)))
            if found != testCase.expected {
                mismatches.append("\(testCase.shape): \(found.sorted()), expected \(testCase.expected.sorted())")
            }
        }
        XCTAssertEqual(mismatches, [])
    }

    /// Ciphertext is told from markup by the first byte that is not white
    /// space or a UTF-8 byte order mark (B28): markup's is `<`, and a UTF-16
    /// byte order mark or a document of no other bytes is markup too.
    func testCiphertextIsToldFromMarkup() {
        let markup: [(shape: String, bytes: [UInt8])] = [
            ("an XML declaration", Array(#"<?xml version="1.0"?><html/>"#.utf8)),
            ("a UTF-8 byte order mark", [0xEF, 0xBB, 0xBF] + Array("<html/>".utf8)),
            ("white space first", Array("\r\n\t <html/>".utf8)),
            ("UTF-16, little end first", [0xFF, 0xFE, 0x3C, 0x00]),
            ("UTF-16, big end first", [0xFE, 0xFF, 0x00, 0x3C]),
            ("nothing", []),
            ("only white space", Array(" \n".utf8)),
        ]
        for testCase in markup {
            XCTAssertFalse(EPUBParser.holdsCiphertext(Data(testCase.bytes)), testCase.shape)
        }
        XCTAssertTrue(EPUBParser.holdsCiphertext(Self.ciphertext))
        XCTAssertTrue(EPUBParser.holdsCiphertext(Data([0xEF, 0xBB, 0xBF, 0x00, 0x3C])), "a UTF-8 mark before ciphertext")
        XCTAssertTrue(EPUBParser.holdsCiphertext(Data([0x0A, 0x9D, 0x3C])), "white space before ciphertext")
    }

    /// A list can outlive the encryption it names: a book whose list
    /// encrypts its chapter, which holds markup, reads as it did before
    /// TextMouth read lists (B28), with or without a rights and a license
    /// file beside the list.
    func testAListThatOutlivedItsEncryptionReadsAsBefore() throws {
        let original = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument())
        let expected = try EPUBParser.parse(url: original).chapters.map(\.text)
        let licenses = [TestZIPEntry("META-INF/rights.xml", Data()), TestZIPEntry("META-INF/license.lcpl", Data())]
        for extras in [[], licenses] {
            let epub = try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"), extras: extras)
            XCTAssertEqual(try EPUBParser.parse(url: epub).chapters.map(\.text), expected, "\(extras.count) license files")
        }
    }

    /// An encrypted chapter stops the book in whatever case the list or the
    /// manifest names it, since each reference finds its file in another
    /// case too (ST09).
    func testAnEncryptedChapterIsFoundWhateverCaseNamesIt() throws {
        let books = [
            try encryptionBook(Self.encrypted("OEBPS/CH1.XHTML"), chapter: Self.ciphertext),
            try encryptionBook(
                Self.encrypted("OEBPS/ch1.xhtml"),
                packageDocument: Self.packageDocument(
                    spine: #"<itemref idref="upper"/>"#,
                    items: #"<item id="upper" href="CH1.XHTML" media-type="application/xhtml+xml"/>"#
                ),
                chapter: Self.ciphertext
            ),
        ]
        for epub in books {
            XCTAssertThrowsError(try EPUBParser.parse(url: epub)) { error in
                XCTAssertEqual(Thrown(error), .copyProtected)
            }
        }
    }

    /// A book whose list encrypts only files TextMouth doesn't read as text
    /// keeps all its text (B28): a font encrypted with a cipher rather than
    /// obfuscated, two pictures, one of them in the reading order, a
    /// stylesheet, a sound, the navigation document and an NCX, and a
    /// document outside the reading order, each holding ciphertext.
    func testEncryptedFilesTextMouthDoesNotReadLeaveTheBookReadable() throws {
        let items = """
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
        <item id="notes" href="notes.xhtml" media-type="application/xhtml+xml"/>
        <item id="plate" href="plate.png" media-type="image/png"/>
        <item id="figure" href="fig%201.png" media-type="image/png"/>
        <item id="font" href="body.otf" media-type="font/otf"/>
        <item id="style" href="style.css" media-type="text/css"/>
        <item id="bell" href="bell.mp3" media-type="audio/mpeg"/>
        """
        let files = ["nav.xhtml", "toc.ncx", "notes.xhtml", "plate.png", "fig 1.png", "body.otf", "style.css", "bell.mp3"]
            .map { "OEBPS/\($0)" }
        let epub = try encryptionBook(
            files.map { Self.encrypted($0.replacingOccurrences(of: " ", with: "%20")) }.joined(),
            packageDocument: Self.packageDocument(spine: #"<itemref idref="ch1"/><itemref idref="plate"/>"#, items: items),
            extras: files.map { TestZIPEntry($0, Self.ciphertext) }
        )
        XCTAssertEqual(
            try EPUBParser.encryptedMembers(of: IndexedArchive(try EPUBParser.openArchive(at: epub))), Set(files),
            "the list should name every file, so that only what each file is spares the book"
        )
        let imported = try FileImportService.importFileWithReport(from: epub, toFolder: importFolder())
        XCTAssertTrue(imported.report.isComplete, "\(imported.report)")
        let cache = try String(contentsOf: MarkdownCacheService.cacheURL(for: imported.book), encoding: .utf8)
        XCTAssertTrue(cache.contains("Unlay the strands"), cache)
    }

    /// Both font algorithms leave the chapter readable. A stale reference,
    /// a list that outlived a file it named, must likewise leave all the
    /// text in the imported book, even beside a rights and a license file,
    /// which prove nothing about a file the book doesn't hold.
    func testObfuscatedFontsAndStaleReferencesPreserveTheImportedText() throws {
        let original = try makeEPUB(container: Self.container(), packageDocument: Self.packageDocument())
        let expected = try EPUBParser.parse(url: original).chapters.map(\.text)
        XCTAssertTrue(expected.joined().contains("Unlay the strands"))
        let fonts = Self.encrypted("OEBPS/body.ttf", method: "http://www.idpf.org/2008/embedding")
            + Self.encrypted("OEBPS/title.otf", method: "http://ns.adobe.com/pdf/enc#RC")
        let resources = [
            TestZIPEntry("OEBPS/body.ttf", Data()), TestZIPEntry("OEBPS/title.otf", Data()),
            TestZIPEntry("META-INF/rights.xml", Data()), TestZIPEntry("META-INF/license.lcpl", Data()),
        ]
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

    // MARK: - Manifest Fallbacks (B442)

    /// The second spine item is a JPEG, but its accessible version is
    /// XHTML in another folder. The contents link names the JPEG and
    /// the page list names both versions of the document.
    func testSpineImageReadsItsTextAlternativeOnceWithNavigation() throws {
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch1"/><itemref idref="plate"/>"#,
            items: """
            <item id="plate" href="plate.jpg" media-type="image/jpeg" fallback="words"/>
            <item id="words" href="Text/plate.xhtml" media-type="application/xhtml+xml"/>
            <item id="toc" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            """
        )
        let text = "<html><body><p>Cut the twine.</p><p id=\"tie\">\(Self.secondChapterWords)</p></body></html>"
        let nav = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
        <nav epub:type="toc"><ol><li><a href="plate.jpg">Whipping</a></li></ol></nav>
        <nav epub:type="page-list"><ol><li><a href="plate.jpg">8</a></li>
        <li><a href="Text/plate.xhtml#tie">9</a></li></ol></nav>
        </body></html>
        """
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: [
            TestZIPEntry("OEBPS/plate.jpg", Data([0xFF, 0xD8, 0xFF, 0xD9])),
            TestZIPEntry("OEBPS/Text/plate.xhtml", Data(text.utf8)),
            TestZIPEntry("OEBPS/nav.xhtml", Data(nav.utf8))
        ])

        let book = try EPUBParser.prepareBook(url: epub)
        let paths = ["OEBPS/ch1.xhtml", "OEBPS/Text/plate.xhtml"]
        XCTAssertEqual(book.report, ExtractionReport(container: EPUBParser.bookNameInMessages, chapterCount: 2))
        XCTAssertEqual(book.chapters.map(\.path), paths)
        XCTAssertEqual(try EPUBPictures(url: epub).firstDocumentOfEachFolder(), paths)
        XCTAssertEqual(try EPUBParser.parse(url: epub).chapters.map(\.title), ["Splicing", "Whipping"])
        let plate = try XCTUnwrap(book.chapters.last)
        XCTAssertTrue(plate.chapter.text.contains(Self.secondChapterWords))
        XCTAssertEqual(plate.chapter.pages.map(\.label), ["8", "9"])
    }

    /// A JPEG and its Word alternative both exist. The text reader and
    /// the narration must reach the XHTML that follows them (B488).
    func testOfficePackageInFallbackChainLeadsToNarratedXHTML() throws {
        let wordType = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch1"/><itemref idref="plate"/>"#,
            items: """
            <item id="plate" href="plate.jpg" media-type="image/jpeg" fallback="word"/>
            <item id="word" href="plate.docx" media-type="\(wordType)" fallback="description"/>
            <item id="description" href="plate.xhtml" media-type="application/xhtml+xml" media-overlay="read"/>
            <item id="read" href="read.smil" media-type="application/smil+xml"/>
            """
        )
        // Use compressed Word bytes, since an absent member would be
        // passed over even if mistaken for a supported document.
        let document = docxDocumentXML(docxParagraph(docxRun("The Word version.")))
        let word = try makeTemporaryZip(
            prefix: "EPUBOfficeFallback", entries: [DOCXParser.Part.document: Data(document.utf8)], compressionMethod: .deflate
        )
        defer { try? FileManager.default.removeItem(at: word) }
        let text = NarratedEPUBFixture.xhtml("<p id=\"tie\">\(Self.secondChapterWords)</p>")
        let overlay = NarratedEPUBFixture.smil(
            #"<par><text src="plate.xhtml#tie"/><audio src="read.wav" clipBegin="0s" clipEnd="1s"/></par>"#
        )
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: [
            TestZIPEntry("OEBPS/plate.jpg", Data([0xFF, 0xD8, 0xFF, 0xD9])),
            TestZIPEntry("OEBPS/plate.docx", try Data(contentsOf: word)),
            TestZIPEntry("OEBPS/plate.xhtml", Data(text.utf8)),
            TestZIPEntry("OEBPS/read.smil", Data(overlay.utf8)),
            TestZIPEntry("OEBPS/read.wav", Data("unused audio".utf8))
        ])

        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.report, ExtractionReport(container: EPUBParser.bookNameInMessages, chapterCount: 2))
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/ch1.xhtml", "OEBPS/plate.xhtml"])
        XCTAssertEqual(book.chapters.last?.chapter.text, Self.secondChapterWords)
        let narration = try EPUBNarration(ofBookAt: epub, title: book.title)
        XCTAssertEqual(narration.phrases.flatMap(\.passages).map(\.text), [Self.secondChapterWords])
    }

    /// Plain HTML, XML and subtypes ending in +xml still take precedence
    /// over their alternatives, even in the image family (B488). So do the
    /// misspelled types that books have, and the one from before EPUB.
    func testMarkupTypesIncludingSVGStayInReadingOrder() throws {
        let types = [
            "Text/HTML; charset=utf-8", "text/xml", "application/xml", "application/example+XML", "image/svg+xml",
            "application/xhtml", "text/xhtml", "text/x-html", "application/x-xhtml", "application/xhtml-xml",
            "application/xhtml xml", "application/xhtml+xml,", "html", "text/x-oeb1-document",
        ]
        let items = types.enumerated().map { index, type in
            #"<item id="p\#(index)" href="part\#(index)" media-type="\#(type)" fallback="ch1"/>"#
        }
        let spine = types.indices.map { #"<itemref idref="p\#($0)"/>"# }
        let files = types.enumerated().map { index, type in
            let svg = #"<svg xmlns="http://www.w3.org/2000/svg"><text>Whipping</text></svg>"#
            let text = type == "image/svg+xml" ? svg : Self.secondChapter
            return TestZIPEntry("OEBPS/part\(index)", Data(text.utf8))
        }
        let package = Self.packageDocument(spine: spine.joined(), items: items.joined())
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: files)

        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), files.map(\.path))
        XCTAssertEqual(book.report, ExtractionReport(container: EPUBParser.bookNameInMessages, chapterCount: types.count))
    }

    /// A subtype containing "html" also needs a real text alternative.
    /// Without one the report names the unsupported file, even if its
    /// bytes could pass for markup.
    func testHTMLWithinAnUnrelatedSubtypeDoesNotMakeAChapter() throws {
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch1"/><itemref idref="other"/>"#,
            items: #"<item id="other" href="other.bin" media-type="application/x-html-cache"/>"#
        )
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: [
            TestZIPEntry("OEBPS/other.bin", Data(Self.secondChapter.utf8))
        ])
        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/ch1.xhtml"])
        XCTAssertEqual(book.report.omissions, [
            ExtractionOmission(chapterNumber: 2, member: "OEBPS/other.bin", reason: .unsupportedMediaType("application/x-html-cache"))
        ])
    }

    /// Reaching a readable item stops the walk even when it offers a
    /// further version. The spine lists that item itself, so it is read
    /// there alone, and not for the three entries that lead to it too. It
    /// keeps its own name in the contents, though the picture's comes first.
    func testAlternativeListedInTheSpineIsReadAtItsOwnPlaceAlone() throws {
        let package = Self.packageDocument(
            spine: """
            <itemref idref="scan"/><itemref idref="ch1"/><itemref idref="plate" linear="no"/>
            <itemref idref="scan"/><itemref idref="ch2"/>
            """,
            items: """
            <item id="scan" href="scan.pdf" media-type="application/pdf" fallback="plate"/>
            <item id="plate" href="plate.jpg" media-type="image/jpeg" fallback="ch2"/>
            <item id="ch2" href="ch2.xhtml" media-type="Application/XHTML+XML; charset=utf-8" fallback="ch1"/>
            <item id="toc" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            """
        )
        let nav = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
        <li><a href="plate.jpg">Plate</a></li><li><a href="ch2.xhtml">Seizing</a></li>
        </ol></nav></body></html>
        """
        let unnamed = Self.secondChapter.replacingOccurrences(of: "<h1>Whipping</h1>", with: "")
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: [
            TestZIPEntry("OEBPS/ch2.xhtml", Data(unnamed.utf8)), TestZIPEntry("OEBPS/nav.xhtml", Data(nav.utf8))
        ])

        let paths = ["OEBPS/ch1.xhtml", "OEBPS/ch2.xhtml"]
        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), paths)
        XCTAssertEqual(book.chapters.map(\.chapter.title), ["Splicing", "Seizing"])
        XCTAssertEqual(book.report, ExtractionReport(container: EPUBParser.bookNameInMessages, chapterCount: 2))
        let (archive, path, data) = try EPUBParser.openPackage(at: epub)
        let order = EPUBParser.readingOrderPaths(archive: archive, opfPath: path, opfData: data)
        XCTAssertEqual(order.map(\.path), paths)
        XCTAssertEqual(order.map(\.linear), [true, true])
    }

    /// The pages of a comic are pictures with one text between them. It is
    /// read for the first page alone, with the contents and page entries of
    /// them all, while a document the spine repeats is read each time.
    func testPicturesSharingOneAlternativeReadItOnce() throws {
        let plates = (1...3).map { #"<item id="p\#($0)" href="p\#($0).jpg" media-type="image/jpeg" fallback="words"/>"# }
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch1"/><itemref idref="p1"/><itemref idref="p2"/><itemref idref="ch1"/><itemref idref="p3"/>"#,
            items: plates.joined() + #"<item id="words" href="words.xhtml" media-type="application/xhtml+xml"/>"#
        )
        let epub = try makeEPUB(container: Self.container(), packageDocument: package, extras: [
            TestZIPEntry("OEBPS/words.xhtml", Data(Self.secondChapter.utf8))
        ])
        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), ["ch1", "words", "ch1"].map { "OEBPS/\($0).xhtml" })
        XCTAssertEqual(book.report, ExtractionReport(container: EPUBParser.bookNameInMessages, chapterCount: 3))
        let (_, _, data) = try EPUBParser.openPackage(at: epub)
        XCTAssertEqual(data.fallbackPaths, [
            "OEBPS/p1.jpg": "OEBPS/words.xhtml", "OEBPS/p2.jpg": "OEBPS/words.xhtml", "OEBPS/p3.jpg": "OEBPS/words.xhtml",
        ])
    }

    /// A damaged book can lack a chapter whose alternative is a chapter
    /// too. That one is read at its own place, and the loss is reported.
    func testMissingDocumentWhoseAlternativeIsListedIsReported() throws {
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch2"/><itemref idref="ch1"/>"#,
            items: #"<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml" fallback="ch1"/>"#
        )
        let book = try EPUBParser.prepareBook(url: makeEPUB(container: Self.container(), packageDocument: package))
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/ch1.xhtml"])
        XCTAssertEqual(book.report.omissions, [
            ExtractionOmission(chapterNumber: 1, member: "OEBPS/ch2.xhtml", reason: .missingMember)
        ])
    }

    /// A missing file need not lose a chapter when the manifest offers
    /// another document. A protected one still stops the whole import.
    func testMissingDocumentCanUseItsFallbackButProtectionStillStopsReading() throws {
        let package = Self.packageDocument(
            spine: #"<itemref idref="ch2"/>"#,
            items: #"<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml" fallback="ch1"/>"#
        )
        let epub = try makeEPUB(container: Self.container(), packageDocument: package)
        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/ch1.xhtml"])
        XCTAssertTrue(book.report.isComplete)

        let protected = try encryptionBook(
            Self.encrypted("OEBPS/ch2.xhtml"), packageDocument: package,
            extras: [TestZIPEntry("OEBPS/ch2.xhtml", Self.ciphertext)]
        )
        XCTAssertThrowsError(try EPUBParser.prepareBook(url: protected)) { error in
            XCTAssertEqual(Thrown(error), .copyProtected)
        }
    }

    /// A loop, an unsupported chain and an unknown ID each give one
    /// omission in spine order. A resource alone remains uncounted, and so
    /// does one whose alternative is an empty attribute.
    func testUnusableFallbacksReportEachLostChapterOnce() throws {
        let package = Self.packageDocument(
            spine: """
            <itemref idref="ch1"/><itemref idref="plate"/><itemref idref="scan"/>
            <itemref idref="notes"/><itemref idref="index"/><itemref idref="cover"/>
            """,
            items: """
            <item id="plate" href="plate.jpg" media-type="image/jpeg" fallback="scan"/>
            <item id="scan" href="scan.pdf" media-type="application/pdf" fallback="plate"/>
            <item id="notes" href="notes.txt" media-type="text/plain" fallback="cover"/>
            <item id="index" href="index.png" media-type="image/png" fallback="missing"/>
            <item id="cover" href="cover.jpg" media-type="image/jpeg" fallback=" "/>
            """
        )
        let epub = try makeEPUB(container: Self.container(), packageDocument: package)
        let book = try EPUBParser.prepareBook(url: epub)
        XCTAssertEqual(book.chapters.map(\.path), ["OEBPS/ch1.xhtml"])
        XCTAssertEqual(book.report.chapterCount, 5)
        XCTAssertEqual(book.report.omissions, [
            ExtractionOmission(chapterNumber: 2, member: "OEBPS/plate.jpg", reason: .unsupportedMediaType("image/jpeg")),
            ExtractionOmission(chapterNumber: 3, member: "OEBPS/scan.pdf", reason: .unsupportedMediaType("application/pdf")),
            ExtractionOmission(chapterNumber: 4, member: "OEBPS/notes.txt", reason: .unsupportedMediaType("text/plain")),
            ExtractionOmission(chapterNumber: 5, member: "missing", reason: .unlistedItem)
        ])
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

    /// An entry of an encryption list (`encryptionList`) saying `method`
    /// encrypts the file at `uri`, by default AES-256 in CBC mode, the
    /// cipher LCP uses (Readium LCP, 2.2).
    private static func encrypted(_ uri: String, method: String = "http://www.w3.org/2001/04/xmlenc#aes256-cbc") -> String {
        """
        <x:EncryptedData><x:EncryptionMethod Algorithm="\(method)"/>
        <x:CipherData><x:CipherReference URI="\(uri)"/></x:CipherData></x:EncryptedData>
        """
    }

    /// An entry naming the file at `uri` without a method, which XML
    /// Encryption allows when the method is known some other way.
    private static func entryWithoutMethod(_ uri: String) -> String {
        #"<x:EncryptedData><x:CipherData><x:CipherReference URI="\#(uri)"/></x:CipherData></x:EncryptedData>"#
    }

    /// A key's own entry, which XML Encryption may put beside the entries
    /// it unlocks, saying its encrypted value is kept at `uri`.
    private static func encryptedKey(_ uri: String) -> String {
        """
        <x:EncryptedKey><x:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#rsa-oaep-mgf1p"/>
        <x:CipherData><x:CipherReference URI="\(uri)"/></x:CipherData></x:EncryptedKey>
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

    /// A book whose encryption list holds `entries`, with `extras` (the
    /// files they name, a rights or license file) after its one chapter.
    /// Its package document is `packageDocument` and its chapter `chapter`,
    /// by default the readable ones (`makeEPUB`).
    private func encryptionBook(
        _ entries: String, packageDocument: String? = nil, chapter: Data? = nil, extras: [TestZIPEntry] = []
    ) throws -> URL {
        try makeEPUB(
            container: Self.container(), packageDocument: packageDocument ?? Self.packageDocument(), chapter: chapter,
            extras: extras + [TestZIPEntry(EPUBParser.encryptionListPath, Data(Self.encryptionList(entries).utf8))]
        )
    }

    /// A copy-protected book, as far as TextMouth can tell: its list
    /// encrypts its one chapter, which holds ciphertext.
    private func protectedBook() throws -> URL {
        try encryptionBook(Self.encrypted("OEBPS/ch1.xhtml"), chapter: Self.ciphertext)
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
