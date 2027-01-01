import XCTest
@testable import TextMouthParsers

/// The series and the narrator that an EPUB's and a DAISY book's own files
/// name (FR110, FR114), each where its specification keeps it.
final class PackageDetailsTests: XCTestCase {
    /// The metadata of a package document whose metadata element holds `metadata`.
    private func read(_ metadata: String, version: String = "3.0") throws -> EPUBMetadata {
        try EPUBParser.parseMetadata("""
            <package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf" version="\(version)">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Tide Tables</dc:title>\(metadata)</metadata>
            </package>
            """, file: "package.opf")
    }

    /// One package may mix old attributes with new refinements. A
    /// contributor can have several roles, and some have no code at all.
    func testDescriptionSubjectsAndPeopleWithTheirRoles() throws {
        let book = try read("""
            <dc:creator>J. Salas</dc:creator>
            <dc:creator opf:role="TRL">Díaz, Ana</dc:creator>
            <dc:contributor id="b">B. Meyers</dc:contributor>
            <meta refines="#b" property="role">edt</meta>
            <meta refines="#b" property="role">ill</meta>
            <dc:contributor>J. Apte</dc:contributor>
            <dc:subject>Maps, early</dc:subject><dc:subject> Travel </dc:subject>
            <dc:description>One &amp; two.

            Another paragraph.</dc:description>
            """)
        XCTAssertEqual(book.author, "J. Salas")
        XCTAssertEqual(book.details.translators, ["Díaz, Ana"])
        XCTAssertEqual(book.details.editors, ["B. Meyers"])
        XCTAssertEqual(book.details.subjects, ["Maps, early", "Travel"])
        XCTAssertEqual(book.details.contributors, [.init("B. Meyers", role: "ill"), .init("J. Apte")])
        XCTAssertEqual(book.details.bookDescription, "One & two.\n\nAnother paragraph.")
    }

    /// EPUB 3 names a series as a collection, whose type and the book's
    /// place refine it: one said to be a series comes before a set, and a
    /// larger collection that the series itself belongs to is not the book's.
    func testAnEPUB3SeriesIsACollection() throws {
        let set = ##"<meta property="belongs-to-collection" id="set">Boxed Set</meta><meta refines="#set" property="collection-type">set</meta>"##
        let series = """
            <meta property="belongs-to-collection" id="s">Harbour
              Notices</meta><meta refines="#s" property="collection-type">series</meta>
            <meta refines="#s" property="group-position">2.0</meta>
            <meta refines="#s" property="belongs-to-collection">All the Harbours</meta>
            """
        XCTAssertEqual(try read(set + series).details, NamedDetails(series: "Harbour Notices", number: "2"))
        XCTAssertEqual(try read(set).details, NamedDetails(series: "Boxed Set"))
        let untyped = #"<meta property="belongs-to-collection">Quay Library</meta>"#
        XCTAssertEqual(try read(set + untyped).details, NamedDetails(series: "Quay Library"))
        XCTAssertTrue(try read(#"<meta property="belongs-to-collection"> </meta>"#).details.isEmpty)
    }

    /// EPUB 2 has no place for a series but the custom its programs share,
    /// which comes after an EPUB 3 series and before a set.
    func testAnEPUB2SeriesIsTheCustomaryMeta() throws {
        let custom = #"<meta name="calibre:series" content="Harbour Notices"/><meta name="calibre:series_index" content="3.5"/>"#
        XCTAssertEqual(try read(custom, version: "2.0").details, NamedDetails(series: "Harbour Notices", number: "3.5"))
        let set = ##"<meta property="belongs-to-collection" id="c">Boxed Set</meta><meta refines="#c" property="collection-type">set</meta>"##
        XCTAssertEqual(try read(set + custom).details.series, "Harbour Notices")
        let series = ##"<meta property="belongs-to-collection" id="c">Quays</meta><meta refines="#c" property="collection-type">series</meta>"##
        XCTAssertEqual(try read(custom + series).details, NamedDetails(series: "Quays"))
    }

    /// The narrators are the creators and contributors of the role `nrt`, in
    /// either version's way of giving a role, one person's second role too;
    /// a book with recorded speech may name them as `media:narrator` alone.
    /// The author is another person where the package names one.
    func testTheNarratorsHaveTheirRole() throws {
        let second = try read("""
            <dc:creator opf:role="nrt">Benedikt Vandersloot</dc:creator><dc:creator>Odile Banerjee</dc:creator>
            <dc:contributor opf:role="NRT">Ute Halvorsen</dc:contributor><dc:contributor opf:role="trl">A Translator</dc:contributor>
            """, version: "2.0")
        XCTAssertEqual(second.details.narrator, "Benedikt Vandersloot, Ute Halvorsen")
        XCTAssertEqual(second.author, "Odile Banerjee")

        let third = try read("""
            <dc:creator id="a">Odile Banerjee</dc:creator>
            <meta refines="#a" property="role" scheme="marc:relators">aut</meta><meta refines="#a" property="role">nrt</meta>
            <meta property="media:narrator">Somebody Else</meta>
            """)
        XCTAssertEqual(third.details.narrator, "Odile Banerjee")
        XCTAssertEqual(third.author, "Odile Banerjee")

        let spoken = try read(#"<meta property="media:narrator">Ute Halvorsen</meta><meta property="media:narrator">Benedikt Vandersloot</meta>"#)
        XCTAssertEqual(spoken.details.narrator, "Ute Halvorsen, Benedikt Vandersloot")
        XCTAssertEqual(try read(#"<dc:creator opf:role="nrt">Ute Halvorsen</dc:creator>"#).author, "Ute Halvorsen", "the only name there is")
    }

    /// A loose DTBook and a DAISY 2.02 navigation file can name the same
    /// fields through their heads, including repeated subjects.
    func testDTBookAndNCCPublicationDetails() throws {
        let tags = """
            <meta name="dc:Publisher" content="Guide Press"/><meta name="DC:date" content="2012"/>
            <meta name="dc:subject" content="Ships"/><meta name="dc:subject" content="Ports"/>
            <meta name="dc:description" content="Passenger services."/>
            <meta name="dc:contributor" content="P. Jones" role="trl"/>
            <meta name="dc:contributor" content="College of Navigation"/>
            """
        let xml = "<dtbook><head>\(tags)</head><book/></dtbook>"
        let loose = try DAISYDTBookHeadParser(data: Data(xml.utf8), file: "book.xml").parse()
        let html = "<html><head>\(tags)</head><body><h1>One</h1></body></html>"
        let ncc = try DAISY202NCCParser(html: html, file: "ncc.html").parse()
        for value in [ncc.publication, loose.publication] {
            XCTAssertEqual(value.publisher, "Guide Press")
            XCTAssertEqual(value.date, "2012")
            let details = value.details(authors: [])
            XCTAssertEqual(details.translators, ["P. Jones"])
            XCTAssertEqual(details.contributors, [.init("College of Navigation")])
            XCTAssertEqual(details.subjects, ["Ships", "Ports"])
            XCTAssertEqual(details.bookDescription, "Passenger services.")
        }
    }

    /// A DAISY book names its narrators, as often as it has some: in its
    /// package (DAISY 3) or its NCC (DAISY 2.02).
    func testADAISYBookNamesItsNarrators() throws {
        let package = """
            <package><metadata><dc-metadata><dc:Title xmlns:dc="http://purl.org/dc/elements/1.1/">Tide Tables</dc:Title></dc-metadata>
            <x-metadata><meta name="dtb:Narrator" content=" Ute Halvorsen "/><meta name="dtb:narrator" content="Benedikt Vandersloot"/>
            <meta name="dtb:producer" content="Pierhead"/></x-metadata></metadata></package>
            """
        XCTAssertEqual(try DAISYOPFParser(data: Data(package.utf8), file: "package.opf").parse().narrators, ["Ute Halvorsen", "Benedikt Vandersloot"])
        let ncc = """
            <html><head><title>Tide Tables</title><meta name="dc:creator" content="Odile Banerjee">
            <meta name="ncc:narrator" content="Ute Halvorsen"><meta name="NCC:Narrator" content="Benedikt Vandersloot"></head>
            <body><h1><a href="a.smil#1">One</a></h1></body></html>
            """
        XCTAssertEqual(try DAISY202NCCParser(html: ncc, file: "ncc.html").parse().narrators, ["Ute Halvorsen", "Benedikt Vandersloot"])
    }
}
