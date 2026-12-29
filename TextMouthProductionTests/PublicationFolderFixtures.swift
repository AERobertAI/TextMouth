import XCTest
@testable import TextMouth

/// Small books kept unpacked in folders (FR79), made in code for the tests of
/// `PublicationFolder` and of importing such a folder: an EPUB, a Word
/// document, a PowerPoint deck, an Excel workbook, and an OpenDocument text
/// file, each as the files an unzipped copy of it holds. No book is copied
/// from anywhere.
enum PublicationFolderFixtures {

    /// The one sentence of the fixture EPUB's chapter, which the imported
    /// book's text must hold.
    static let epubSentence = "Check the bilge pump before you leave the mooring"

    /// The container an EPUB names its package document in, at `packagePath`.
    static func epubContainer(packagePath: String) -> String {
        """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="\(packagePath)" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
    }

    /// A package document of EPUB's namespace, naming `format` as its
    /// `dc:format` when given, and a chapter at `chapterHref`.
    static func epubPackageDocument(chapterHref: String = "ch1.xhtml", format: String? = nil) -> String {
        let formatElement = format.map { "<dc:format>\($0)</dc:format>" } ?? ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">urn:uuid:5d1f8a4e-3b6c-4c1e-9a52-0d7e6b2f9c11</dc:identifier>
        <dc:title>Tidal Almanac for Small Boats</dc:title><dc:creator>Nkechi Valdivia</dc:creator>
        <dc:language>en</dc:language>\(formatElement)
        </metadata>
        <manifest><item id="ch1" href="\(chapterHref)" media-type="application/xhtml+xml"/></manifest>
        <spine><itemref idref="ch1"/></spine>
        </package>
        """
    }

    /// The chapter an EPUB folder holds.
    static let epubChapter = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Moorings</title></head>
        <body><h1>Moorings</h1><p>\(epubSentence)</p></body></html>
        """

    /// An unzipped EPUB: its `mimetype`, its container, and its package
    /// document and chapter in `OEBPS`, or at the top when `packageAtTop`.
    static func epub(packageAtTop: Bool = false) -> [String: String] {
        let prefix = packageAtTop ? "" : "OEBPS/"
        return [
            "mimetype": "application/epub+zip",
            "META-INF/container.xml": epubContainer(packagePath: "\(prefix)content.opf"),
            "\(prefix)content.opf": epubPackageDocument(),
            "\(prefix)ch1.xhtml": epubChapter
        ]
    }

    /// The sentence of the fixture Word document.
    static let wordSentence = "Rinse the salt from the winches after every crossing"

    /// An unzipped Word document: its content types, its relationships
    /// naming `word/document.xml`, and that part.
    static let wordDocument: [String: String] = officeDocument(
        mainPart: "word/document.xml",
        mainType: "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        content: """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
        <w:p><w:r><w:t>\(wordSentence)</w:t></w:r></w:p></w:body></w:document>
        """
    )

    /// The `[Content_Types].xml` of an Office Open XML package whose main
    /// part is `mainPart`, of content type `mainType`, which it names, as
    /// every Office file names its parts.
    static func contentTypes(mainPart: String, mainType: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/\(mainPart)" ContentType="\(mainType)"/></Types>
        """
    }

    /// The files of an unzipped Office Open XML document whose main part is
    /// `mainPart`, of content type `mainType`, holding `content`.
    static func officeDocument(mainPart: String, mainType: String, content: String) -> [String: String] {
        [
            "[Content_Types].xml": contentTypes(mainPart: mainPart, mainType: mainType),
            "_rels/.rels": """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId1" \
                Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
                Target="\(mainPart)"/></Relationships>
                """,
            mainPart: content
        ]
    }

    /// The sentence of the fixture OpenDocument text file.
    static let textSentence = "Oil the hinges of the chart table lid twice a season"

    /// The files of an unzipped OpenDocument file of `mediaType` whose
    /// content part is `content`.
    static func openDocument(mediaType: String, content: String) -> [String: String] {
        [
            "mimetype": mediaType,
            "META-INF/manifest.xml": """
                <?xml version="1.0" encoding="UTF-8"?>
                <manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" \
                manifest:version="1.3">
                <manifest:file-entry manifest:full-path="/" manifest:media-type="\(mediaType)"/>
                <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
                </manifest:manifest>
                """,
            "content.xml": content
        ]
    }
}

// MARK: - A Calibre Library (FR79)

extension PublicationFolderFixtures {
    /// The details Calibre keeps of a book beside its file, `metadata.opf`: a
    /// package document of EPUB's namespace with no manifest, so it lists
    /// none of the files beside it. Invented; no real library was read.
    static let calibreDetails = """
        <?xml version='1.0' encoding='utf-8'?>
        <package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uuid_id" version="2.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>The Salt Ledger</dc:title></metadata>
        <guide><reference type="cover" title="Cover" href="cover.jpg"/></guide>
        </package>
        """

    /// An invented library in Calibre's shape: a folder for each author, and
    /// in it one for each title with its details, cover, and book file.
    static let calibreLibrary: [String: String] = [
        "metadata.db": "SQLite format 3",
        "Odile Brannigan/The Salt Ledger (1)/metadata.opf": calibreDetails,
        "Odile Brannigan/The Salt Ledger (1)/cover.jpg": "an invented cover",
        "Odile Brannigan/The Salt Ledger (1)/The Salt Ledger.epub": "an invented book",
    ]
}

// MARK: - A Deck and a Workbook Kept Unpacked (FU39)

extension PublicationFolderFixtures {
    /// The sentence of the fixture PowerPoint deck's one slide.
    static let deckSentence = "Coil the mooring lines clockwise on the foredeck"
    /// The sentence in the first cell of the fixture Excel workbook.
    static let workbookSentence = "High water at the outer buoy"
}

extension XCTestCase {
    /// The files of an unzipped PowerPoint deck of one slide holding
    /// `PublicationFolderFixtures.deckSentence`, made from the slide tests'
    /// own parts (`pptxParts(slides:notes:overrides:)`), with content types
    /// that name its main part, as PowerPoint's do.
    func powerPointFolderFiles() -> [String: String] {
        let slide = pptxSlideXML(pptxShape(pptxParagraph(PublicationFolderFixtures.deckSentence)))
        var files = pptxParts(slides: [slide]).mapValues { String(decoding: $0, as: UTF8.self) }
        files["[Content_Types].xml"] = PublicationFolderFixtures.contentTypes(
            mainPart: "ppt/presentation.xml",
            mainType: "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"
        )
        return files
    }

    /// The files of an unzipped Excel workbook of one sheet, "Tides", whose
    /// cell A1 holds `PublicationFolderFixtures.workbookSentence`, made from
    /// the sheet tests' own parts (`xlsxParts(sheets:sharedStrings:styles:workbookProperties:)`),
    /// with content types that name its main part, as Excel's do.
    func excelFolderFiles() -> [String: String] {
        let row = "<row r=\"1\">\(xlsxText("A1", PublicationFolderFixtures.workbookSentence))</row>"
        var files = xlsxParts(sheets: [XLSXTestSheet(name: "Tides", rows: row)])
        files["[Content_Types].xml"] = PublicationFolderFixtures.contentTypes(
            mainPart: "xl/workbook.xml",
            mainType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"
        )
        return files
    }
}
