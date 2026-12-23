import XCTest
import ZIPFoundation
@testable import TextMouthArchives
@testable import TextMouthParsers

/// The names of a ZIP archive's entries, in each way that writers store one
/// with accents (`ZIPNaming`, B188). The Mac's `zip` and `ditto` write UTF-8
/// and don't say so. ZIPFoundation then reads each name in the DOS encoding,
/// and a sound book was refused for lacking the files that it holds.
final class ArchiveEntryNameTests: XCTestCase {

    // MARK: - The Rule

    /// The name TextMouth reads for an entry that stores `name`, as scalars:
    /// two strings are equal in Swift whether an accent stands apart or not.
    private func scalars(of name: StoredZIPName) -> [Unicode.Scalar] {
        Array(ZipCentralDirectory.name(from: Data(name.bytes), isMarkedUTF8: name.isMarkedUTF8, extra: Data(name.extra)).unicodeScalars)
    }

    /// A name in UTF-8 is read as it is spelled, marked or not. Only a name
    /// that is not valid UTF-8 is read in the DOS encoding, the mark aside.
    func testANameIsUTF8WheneverItCanBe() throws {
        for name in ["Caf\u{E9}.xhtml", "Cafe\u{301}.xhtml", "\u{672C}/\u{7B2C}1\u{7AE0}.xhtml", "plain.xhtml"] {
            for isMarked in [true, false] {
                let stored = StoredZIPName(bytes: Array(name.utf8), isMarkedUTF8: isMarked)
                XCTAssertEqual(scalars(of: stored), Array(name.unicodeScalars), "\(name), marked: \(isMarked)")
            }
        }
        for name in ["Caf\u{E9}.xhtml", "\u{C9}t\u{E9}/\u{BD} \u{F1}and\u{FA}.txt"] {
            var stored = try StoredZIPName.dos(name)
            XCTAssertEqual(scalars(of: stored), Array(name.unicodeScalars))
            stored.isMarkedUTF8 = true
            XCTAssertEqual(scalars(of: stored), Array(name.unicodeScalars), "marked, but not UTF-8")
        }
    }

    /// A Unicode path field gives the name when it goes with the stored one.
    /// One of another version, for another name, or cut short is passed over,
    /// and so is any field when the stored name is marked as UTF-8.
    func testAUnicodePathFieldGivesTheNameItGoesWith() {
        let name = "Caf\u{E9}.xhtml", stored = "Caf#U00e9.xhtml"
        var field = StoredZIPName.unicodePath(name, besides: stored)
        XCTAssertEqual(scalars(of: field), Array(name.unicodeScalars))
        // Another field in front of it, as `zip` writes a file's times.
        field.extra = [0x55, 0x54, 5, 0, 3, 0, 0, 0, 0] + field.extra
        XCTAssertEqual(scalars(of: field), Array(name.unicodeScalars))
        field.isMarkedUTF8 = true
        XCTAssertEqual(scalars(of: field), Array(stored.unicodeScalars))

        var broken = StoredZIPName.unicodePath(name, besides: stored)
        broken.extra.removeLast()
        var notUTF8 = StoredZIPName.unicodePath(name, besides: stored)
        notUTF8.extra[notUTF8.extra.count - 1] = 0xFF
        let passedOver: [StoredZIPName] = [
            .unicodePath(name, besides: stored, version: 2), .unicodePath(name, besides: stored, checksumOf: "Coffee.xhtml"),
            .unicodePath("", besides: stored), broken, notUTF8
        ]
        for field in passedOver {
            XCTAssertEqual(scalars(of: field), Array(stored.unicodeScalars))
        }
    }

    // MARK: - Looking an Entry Up

    /// An entry is found by its name with composed and with separate accents,
    /// by either in other capitals, and last by the name TextMouth read before,
    /// which a text saved then, or a book whose maker misread it too, may hold.
    /// The one read before can be told from the right one.
    func testAnEntryIsFoundByItsNameAndByTheOneReadBefore() throws {
        let path = "Reli\u{E9}s/Caf\u{E9}.xhtml"
        for naming in ZIPNaming.allCases {
            let archive = try Archive(url: pack([(path, "accented"), ("plain.xhtml", "plain")], as: naming), accessMode: .read)
            let index = IndexedArchive(archive)
            XCTAssertEqual(index.entries.map(\.path), [path, "plain.xhtml"], naming.rawValue)
            XCTAssertEqual(index.entries.map(\.formerPath), archive.map(\.path), naming.rawValue)
            let entry = try XCTUnwrap(index.entries.first)
            // Of the four, only a DOS name was read right.
            XCTAssertEqual(entry.formerPath == path, naming == .dos, naming.rawValue)
            if naming == .zip || naming == .ditto {
                XCTAssertTrue(ZipCentralDirectory.misreadings(of: path).contains(entry.formerPath), naming.rawValue)
            }
            for spelling in [path, path.decomposedStringWithCanonicalMapping, path.uppercased(), entry.formerPath] {
                XCTAssertEqual(index.file(at: spelling)?.entry, entry.entry, "\(naming): \(spelling)")
                XCTAssertEqual(archive.file(at: spelling)?.entry, entry.entry, "\(naming): \(spelling)")
            }
            XCTAssertNil(index.file(at: "Reli\u{E9}s/Cafe.xhtml"), naming.rawValue)
            XCTAssertNil(archive.file(at: "Reli\u{E9}s/Cafe.xhtml"), naming.rawValue)
        }
    }

    /// The right name wins over one that was misread as it: the garbled name
    /// of the first entry is the name of the second.
    func testTheRightNameWinsOverOneReadBefore() throws {
        let misread = try XCTUnwrap(String(data: Data("Caf\u{E9}.txt".utf8), encoding: .dosLatinUS))
        let zip = try pack([("Caf\u{E9}.txt", "misread"), (misread, "right")])
        try rewriteNames(in: zip) { StoredZIPName(bytes: Array($0.utf8), isMarkedUTF8: $0 == misread) }
        let index = IndexedArchive(try Archive(url: zip, accessMode: .read))
        XCTAssertEqual(index.file(at: misread)?.path, misread)
        XCTAssertEqual(index.entries.map(\.formerPath), [misread, misread])
    }

    // MARK: - Books

    /// An EPUB whose package document, contents list, chapters, and picture all
    /// have accents in their names, some of them escaped in the links.
    private static let epub: [PackedFile] = [
        ("mimetype", "application/epub+zip"),
        ("META-INF/container.xml", """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
        <rootfile full-path="Reli\u{E9}s/Pr\u{E9}sentation.opf" media-type="application/oebps-package+xml"/>
        </rootfiles></container>
        """),
        ("Reli\u{E9}s/Pr\u{E9}sentation.opf", """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="id">carnet-1</dc:identifier><dc:title>Le carnet de reliure</dc:title>
        <dc:creator>Casimir Oyelaran</dc:creator><dc:language>fr</dc:language>
        </metadata>
        <manifest>
        <item id="nav" href="Table d\u{E9}taill\u{E9}e.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="c1" href="Pli\u{E9}.xhtml" media-type="application/xhtml+xml"/>
        <item id="c2" href="%C3%89pilogue.xhtml" media-type="application/xhtml+xml"/>
        <item id="p1" href="Images/Presse%20%C3%A0%20relier.png" media-type="image/png"/>
        </manifest>
        <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
        </package>
        """),
        ("Reli\u{E9}s/Table d\u{E9}taill\u{E9}e.xhtml", """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
        <li><a href="Pli\u{E9}.xhtml">Plier les cahiers</a></li><li><a href="%C3%89pilogue.xhtml">Presser le livre</a></li>
        </ol></nav></body></html>
        """),
        ("Reli\u{E9}s/Pli\u{E9}.xhtml", chapter("On plie chaque feuille en deux. <img src=\"Images/Presse \u{E0} relier.png\" alt=\"\"/>")),
        ("Reli\u{E9}s/\u{C9}pilogue.xhtml", chapter("Le livre reste une nuit sous la presse.")),
        ("Reli\u{E9}s/Images/Presse \u{E0} relier.png", "picture")
    ]

    /// A document of one paragraph, `body`.
    private static func chapter(_ body: String) -> String {
        "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>-</title></head><body><p>\(body)</p></body></html>"
    }

    /// Such an EPUB reads whole, with the titles of its contents list and its
    /// picture, however its names are stored.
    func testAnEPUBReadsWhole() throws {
        for naming in ZIPNaming.allCases {
            let url = try pack(Self.epub, as: naming)
            let book = try EPUBParser.prepareBook(url: url)
            XCTAssertEqual(book.title, "Le carnet de reliure", naming.rawValue)
            XCTAssertTrue(book.report.isComplete, "\(naming): \(book.report)")
            XCTAssertEqual(book.chapters.map(\.chapter.title), ["Plier les cahiers", "Presser le livre"], naming.rawValue)
            let (pictures, places) = try EPUBPictures.undescribedPictures(inBookAt: url)
            XCTAssertEqual(places.compactMap(pictures.picture(at:)).map(\.bytes), [Data("picture".utf8)], naming.rawValue)
        }
    }

    /// New details written into such an EPUB replace its package document, and
    /// leave every other entry as it was: none is lost, and none is there twice.
    func testDetailsWrittenIntoAnEPUBLoseAndDoubleNothing() throws {
        for naming in ZIPNaming.allCases {
            let url = try pack(Self.epub, as: naming)
            let before = Array(try Archive(url: url, accessMode: .read).entries)
            var details = try EPUBParser.readMetadata(url: url)
            details.title = "Le carnet, revu"
            _ = try EPUBParser.writeMetadata(details, to: url)

            let after = Array(try Archive(url: url, accessMode: .read).entries)
            XCTAssertEqual(after.map(\.path).sorted(), before.map(\.path).sorted(), naming.rawValue)
            // The others keep their stored names as well.
            let isPackage = { (entry: ArchiveEntry) in entry.path.hasSuffix(".opf") }
            XCTAssertEqual(after.filter { !isPackage($0) }.map(\.formerPath), before.filter { !isPackage($0) }.map(\.formerPath), naming.rawValue)
            XCTAssertEqual(try EPUBParser.readMetadata(url: url).title, "Le carnet, revu", naming.rawValue)
            XCTAssertTrue(try EPUBParser.prepareBook(url: url).report.isComplete, naming.rawValue)
        }
    }

    /// A DAISY 2.02 and a DAISY 3 book in a ZIP read whole, from a folder of
    /// the archive and with text files whose names have accents.
    func testADAISYBookReadsWhole() throws {
        let navigation: [PackedFile] = [
            ("Num\u{E9}ro 4/ncc.html", """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Le carnet</title><meta name="dc:title" content="Le carnet"/></head><body>
            <h1 class="title" id="h1"><a href="%C3%89tape.smil#p1">Plier les cahiers</a></h1></body></html>
            """),
            ("Num\u{E9}ro 4/\u{C9}tape.smil", """
            <smil><body><seq><par id="p1"><text src="\u{C9}tape.html#t1"/></par>\
            <par id="p2"><text src="\u{C9}tape.html#t2"/></par></seq></body></smil>
            """),
            ("Num\u{E9}ro 4/\u{C9}tape.html", """
            <html><body><h1 id="t1">Plier les cahiers</h1><p id="t2">On plie chaque feuille en deux.</p></body></html>
            """)
        ]
        let package: [PackedFile] = [
            ("Num\u{E9}ro 4/Pr\u{E9}sentation.opf", """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://openebook.org/namespaces/oeb-package/1.0/" unique-identifier="id"><metadata><dc-metadata \
            xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:Title>Le carnet</dc:Title><dc:Format>ANSI/NISO Z39.86-2005</dc:Format>\
            </dc-metadata></metadata><manifest><item id="text" href="\u{C9}tape.xml" media-type="application/x-dtbook+xml"/></manifest>\
            <spine/></package>
            """),
            ("Num\u{E9}ro 4/\u{C9}tape.xml", """
            <?xml version="1.0" encoding="UTF-8"?>
            <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" version="2005-3"><book><bodymatter><level1><h1>Plier les cahiers</h1>\
            <p>On plie chaque feuille en deux.</p></level1></bodymatter></book></dtbook>
            """)
        ]
        for files in [navigation, package] {
            for naming in ZIPNaming.allCases {
                let zip = try pack(files, as: naming)
                XCTAssertTrue(DAISYParser.isDAISYZip(url: zip), naming.rawValue)
                // A DAISY 2.02 book's Markdown escapes the full stop, and a DAISY 3 book's doesn't; both read alike.
                let words = try DAISYParser.extractMarkdown(from: zip).replacingOccurrences(of: "\\", with: "")
                XCTAssertTrue(words.contains("Plier les cahiers"), "\(naming): \(words)")
                XCTAssertTrue(words.contains("On plie chaque feuille en deux."), "\(naming): \(words)")
            }
        }
    }

    /// A comic's pages come in the order of their names: a misread "\u{C9}t\u{E9}"
    /// stood before every letter.
    func testAComicsPagesComeInTheOrderOfTheirNames() throws {
        let names = ["Dimanche.png", "\u{C9}t\u{E9} 2.png", "\u{C9}t\u{E9} 10.png", "Fin.png"]
        for naming in ZIPNaming.allCases {
            let comic = try pack(names.reversed().map { ($0, "picture") }, as: naming)
            XCTAssertEqual(try PageImageArchive(url: comic).pages.map(\.entry.path), names, naming.rawValue)
        }
    }

    // MARK: - Helpers

    /// A file of a book, or of any other archive: its path and the text it holds.
    private typealias PackedFile = (path: String, text: String)

    /// A ZIP archive of `files` whose names are stored as `naming` says, or
    /// marked as UTF-8 when it is nil.
    private func pack(_ files: [PackedFile], as naming: ZIPNaming? = nil) throws -> URL {
        let zip = try makeTemporaryZip(prefix: "EntryNames", orderedEntries: files.map { TestZIPEntry($0.path, Data($0.text.utf8)) })
        addTeardownBlock { try? FileManager.default.removeItem(at: zip) }
        try naming?.repack(zip)
        return zip
    }
}
