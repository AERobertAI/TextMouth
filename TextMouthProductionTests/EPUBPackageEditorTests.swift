import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The package editor (FR90): Book Settings' title, author, publisher, and date
/// go into a package document's own bytes, and every other byte stays as it
/// was. Each test names the exact text that may change and compares the
/// whole document, then reads the result with the app's tree reader, which
/// is Foundation's `XMLDocument` on the Mac and the portable tree on the
/// iPhone. The iPhone's unit bundle shares this file.
final class EPUBPackageEditorTests: XCTestCase {

    // MARK: - Fixtures

    /// An EPUB 2 package: the package's namespace as the default, Dublin
    /// Core under `dc:`, a commented-out title before the real one, an
    /// illustrator listed before the author, a publisher in CDATA, entities,
    /// a `>` inside an attribute, single quotes, and spacing of its own.
    static let epub2 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- Made by hand:   keep   this   spacing <dc:title>Not this one</dc:title> -->
        <?reader-hint columns="2"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier='BookId'>
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
            <dc:title>Salt &amp; Iron</dc:title>
            <dc:creator opf:role="ill" opf:file-as="Okafor, Ngozi">Ngozi Okafor</dc:creator>
            <dc:creator   opf:role="aut"
                          opf:file-as="Brandt, Tove">Tove Brandt</dc:creator>
            <dc:publisher><![CDATA[Fenwick & Daughters <Leeds>]]></dc:publisher>
            <dc:date opf:event="publication">1998-04-02</dc:date>
            <dc:identifier id="BookId" opf:scheme="UUID">urn:uuid:6f1c2a34</dc:identifier>
            <dc:language>en</dc:language>
            <dc:description>A &lt;b&gt;bold&lt;/b&gt; tale &#169; 1998 <!-- inner --> &quot;quoted&quot;</dc:description>
            <meta name="cover" content="cover-image"/>
            <meta name="note" content="pages > 300"/>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml" />
            <item id="c1"  href="text/one.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx"><itemref idref="c1"/></spine>
        </package>

        """

    /// An EPUB 3 package: two creators whose roles are given by `refines`
    /// metas, the translator first, and no publisher or date.
    static let epub3 = """
        <?xml version="1.0" encoding="utf-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="pub-id" xml:lang="sv">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="pub-id">urn:isbn:9780000000002</dc:identifier>
            <dc:title id="t1">Mapmakers of Lund</dc:title>
            <meta refines="#t1" property="title-type">main</meta>
            <dc:creator id="c1">Ines Varga</dc:creator>
            <meta refines="#c1" property="role" scheme="marc:relators">trl</meta>
            <dc:creator id="c2">Oskar Lindqvist</dc:creator>
            <meta refines="#c2" property="role" scheme="marc:relators">aut</meta>
            <meta refines="#c2" property="file-as">Lindqvist, Oskar</meta>
            <dc:language>sv</dc:language>
            <meta property="dcterms:modified">2020-01-01T00:00:00Z</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
          </manifest>
          <spine><itemref idref="nav"/></spine>
        </package>

        """

    // MARK: - Helpers

    /// The metadata the app reads from the package document `source`.
    private func metadata(of source: String) throws -> EPUBMetadata {
        try EPUBParser.parseMetadata(source, file: "content.opf")
    }

    /// The package document `source` after the editor has given it its own
    /// metadata as changed by `change`, decoded as `encoding`.
    private func edited(
        _ source: String, encoding: String.Encoding = .utf8, _ change: (inout EPUBMetadata) -> Void
    ) throws -> String {
        var typed = try metadata(of: source)
        change(&typed)
        let data = try XCTUnwrap(source.data(using: encoding))
        let result = try EPUBPackageEditor.edited(data, file: "content.opf", taking: typed)
        return try XCTUnwrap(String(data: result, encoding: encoding))
    }

    /// Checks that changing `source`'s metadata by `change` rewrites exactly
    /// the texts in `replacing`, each of which `source` holds once, and that
    /// the result then reads as the metadata typed.
    private func assertEdit(
        of source: String,
        _ change: (inout EPUBMetadata) -> Void,
        replaces replacing: [(old: String, new: String)],
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var expected = source
        for (old, new) in replacing {
            XCTAssertEqual(source.components(separatedBy: old).count, 2, "The fixture should hold \(old) once", file: file, line: line)
            expected = expected.replacingOccurrences(of: old, with: new)
        }
        let result = try edited(source, change)
        XCTAssertEqual(result, expected, file: file, line: line)

        var typed = try metadata(of: source)
        change(&typed)
        let read = try metadata(of: result)
        XCTAssertEqual(read.title, typed.title, file: file, line: line)
        XCTAssertEqual(read.author, typed.author, file: file, line: line)
        XCTAssertEqual(read.publisher, typed.publisher, file: file, line: line)
        XCTAssertEqual(read.publicationDate, typed.publicationDate, file: file, line: line)
        // The fields Book Settings only shows are never touched.
        XCTAssertEqual(read.identifier, typed.identifier, file: file, line: line)
        XCTAssertEqual(read.language, typed.language, file: file, line: line)
        XCTAssertEqual(read.epubVersion, typed.epubVersion, file: file, line: line)
    }

    // MARK: - Authors

    /// Both XML readers keep a creator's whole name. One person can be
    /// both author and narrator, but a narrator alone is no coauthor.
    func testAuthorCreditsRespectRolesAndKeepNamesWhole() throws {
        let source = Self.holding(Self.epub3, """
            <dc:creator id="c3">Morin, Claire</dc:creator>
            <meta refines="#c3" property="role">nrt</meta>
            <meta refines="#c3" property="role"> AUT </meta>
            <dc:creator id="c4">L. Dahan</dc:creator>
            <meta refines="#c4" property="role">nrt</meta>
            <dc:creator>V. Abadi and Sons</dc:creator>
            <dc:creator>Morin,   Claire</dc:creator>
            <dc:creator>Unknown</dc:creator><dc:creator> </dc:creator>
            <meta property="dcterms:creator">Another form of the first name</meta>
            """)
        let expected = ["Oskar Lindqvist", "Morin, Claire", "V. Abadi and Sons"]
        let read = try metadata(of: source)
        XCTAssertEqual(read.author, expected.first)
        XCTAssertEqual(read.details.authors, expected)
        XCTAssertEqual(read.details.narrator, "Morin, Claire, L. Dahan")
        XCTAssertEqual(try EPUBParser.parseOPF(source).authors, expected)

        let second = Self.holding(Self.epub2, #"<dc:creator opf:role="aut">Morin, Claire</dc:creator>"#)
        XCTAssertEqual(try metadata(of: second).details.authors, ["Tove Brandt", "Morin, Claire"])
        XCTAssertNil(try metadata(of: Self.epub2).details.authors, "an illustrator is not a second author")
    }

    /// The first source naming an author supplies the whole list, without
    /// a second copy from a lower-priority fallback.
    func testMetaAndContributorFallbacksEachKeepEveryAuthor() throws {
        let contributors = """
            <dc:creator>Unknown</dc:creator>
            <dc:contributor id="a">V. Abadi</dc:contributor>
            <meta refines="#a" property="role">aut</meta>
            <dc:contributor opf:role="edt">E. Kohl</dc:contributor>
            <dc:contributor opf:role="aut">Morin, Claire</dc:contributor>
            """
        let terms = """
            <meta property="dcterms:creator">Unknown</meta>
            <meta property="dcterms:creator">F. Patil</meta>
            <meta property="dcterms:creator">D. Roque</meta>
            """
        for (credits, names) in [(contributors, ["V. Abadi", "Morin, Claire"]), (contributors + terms, ["F. Patil", "D. Roque"])] {
            let package = """
                <package xmlns:opf="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
                <metadata>\(credits)</metadata><spine><itemref idref="one"/></spine></package>
                """
            let read = try metadata(of: package)
            XCTAssertEqual(read.author, names.first)
            XCTAssertEqual(read.details.authors, names)
            XCTAssertEqual(try EPUBParser.parseOPF(package).authors, names)
        }
    }

#if os(macOS)
    /// The Mac tree writer must leave both text runs around an inline
    /// comment intact, even while it changes a different detail (B406).
    func testTitleEditPreservesTextAfterAnInlineDescriptionComment() throws {
        let source = Self.epub2
        var edited = try metadata(of: source)
        edited.title = "The Customs Ledger"
        let saved = try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: edited)
        let before = try XMLDocument(xmlString: source, options: [.nodeLoadExternalEntitiesNever])
        let after = try XMLDocument(xmlString: saved, options: [.nodeLoadExternalEntitiesNever])
        let path = "//*[local-name()='description']/text()"
        let original = try before.nodes(forXPath: path).compactMap(\.stringValue)
        XCTAssertEqual(original.count, 2)
        XCTAssertEqual(try after.nodes(forXPath: path).compactMap(\.stringValue), original)
        XCTAssertEqual(try metadata(of: saved).title, edited.title)
    }
#endif

    /// Exercise the byte writer on both platforms and the tree writer on
    /// the Mac, comparing the whole package as well as the names read back.
    private func checkAuthorEdit(_ source: String, to author: String, expected: String, names: [String]) throws {
        var typed = try metadata(of: source)
        typed.author = author
        let kept = try edited(source) { $0.author = author }
        XCTAssertEqual(kept, expected)
        var results = [kept]
#if os(macOS)
        let rebuilt = try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed)
        XCTAssertEqual(try PackageShapes.nodes(of: rebuilt), try PackageShapes.nodes(of: expected))
        results.append(rebuilt)
#endif
        for result in results {
            let read = try metadata(of: result)
            XCTAssertEqual(read.author, names.first ?? "")
            XCTAssertEqual(read.details.authors, names.count > 1 ? names : nil)
            XCTAssertEqual(read.details.narrator, typed.details.narrator)
            XCTAssertEqual(try EPUBParser.parseOPF(result).author, names.first ?? AuthorPlaceholder.unknownAuthor)
            XCTAssertEqual(try edited(result) { $0.author = author }, result)
        }
    }

    /// Clearing a language keeps the required Dublin Core element,
    /// including when the file began without one. Leave other tags alone.
    func testLanguageEditsOnlyChangeTheBooksFirstLanguage() throws {
        for source in [Self.holding(Self.epub3, "<dc:language>de</dc:language>"), "<package><metadata/></package>"] {
            var typed = try metadata(of: source)
            typed.fieldsToWrite = [.language]
            typed.language = "fr-CA"
            for result in try writing(typed, into: source) {
                XCTAssertEqual(try metadata(of: result).language, typed.language)
                if source.contains(">de<") { XCTAssertTrue(result.contains(">de<")) }
                var cleared = typed
                cleared.language = ""
                for next in try writing(cleared, into: result) {
                    XCTAssertTrue(next.contains(">und<"))
                    XCTAssertEqual(try metadata(of: next).language, "")
                    XCTAssertEqual(try metadata(of: next).identifier, typed.identifier)
                }
            }
        }
    }

    /// An edit goes where the first name was found. An explicit clear
    /// reaches every source, so no second name takes its place (B394).
    func testEditingAndClearingAuthorsInEverySource() throws {
        let creators = """
            <dc:creator>J. Portillo</dc:creator>
            <dc:creator opf:file-as="Morin, Claire">Claire Morin</dc:creator>
            <dc:creator>J.   Portillo</dc:creator>
            """
        let terms = """
            <meta property="dcterms:creator">J. Portillo</meta>
            <meta property="dcterms:creator">Claire Morin</meta>
            """
        let contributors = """
            <dc:contributor id="writer">J. Portillo</dc:contributor>
            <meta refines="#writer" property="role">aut</meta>
            <dc:contributor opf:role="aut">Claire Morin</dc:contributor>
            """
        for (source, fallback) in [(creators, ""), (terms, ""), (contributors, ""), (creators, terms + contributors)] {
            /// A package with two unrelated contributors beside its authors.
            func package(_ credits: String) -> String {
                """
                <package xmlns:opf="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
                <metadata><dc:title>Notes</dc:title>
                <dc:creator>Unknown</dc:creator>
                <dc:contributor opf:role="nrt">Ellis Baird</dc:contributor>
                \(credits)
                <dc:contributor opf:role="edt">S. Keane</dc:contributor>
                </metadata><spine><itemref idref="one"/></spine></package>
                """
            }
            /// Change only the text of the repeated first credit.
            func replacingFirst(in credits: String, with text: String) -> String {
                credits.replacingOccurrences(of: ">J. Portillo<", with: ">\(text)<")
                    .replacingOccurrences(of: ">J.   Portillo<", with: ">\(text)<")
            }
            let original = package(source + fallback)
            let renamed = replacingFirst(in: source, with: "José &amp; Co.") + fallback
            try checkAuthorEdit(original, to: "José & Co.", expected: package(renamed), names: ["José & Co.", "Claire Morin"])
            let cleared = replacingFirst(in: source + fallback, with: "Unknown")
                .replacingOccurrences(of: ">Claire Morin<", with: ">Unknown<")
            for empty in ["", AuthorPlaceholder.unknownAuthor] {
                try checkAuthorEdit(original, to: empty, expected: package(cleared), names: [])
            }
        }
    }

    /// Clearing the author must leave the translator, illustrator and
    /// narrator alone. A genuine name in a fallback source is still read.
    func testClearingAnAuthorDoesNotPromoteOtherRoles() throws {
        for (source, name) in [(Self.epub2, "Tove Brandt"), (Self.epub3, "Oskar Lindqvist")] {
            let withNarrator = Self.holding(source, ##"""
                <dc:creator id="n">Ellis Baird</dc:creator>
                <meta refines="#n" property="role">nrt</meta>
                """##)
            let cleared = withNarrator.replacingOccurrences(of: ">\(name)<", with: ">Unknown<")
            try checkAuthorEdit(withNarrator, to: "", expected: cleared, names: [])
            let fallback = Self.holding(cleared, #"<meta property="dcterms:creator">S. Keane</meta>"#)
            XCTAssertEqual(try metadata(of: fallback).author, "S. Keane")
            let later = Self.holding(cleared, ##"""
                <dc:creator id="later">T. Anders</dc:creator>
                <meta refines="#later" property="role">aut</meta>
                """##)
            XCTAssertEqual(try metadata(of: later).author, "T. Anders")
        }
    }

    /// A name credited once in both roles cannot be rewritten as an author
    /// without rewriting the narrator. A title edit is still safe.
    func testAnAuthorWhoAlsoNarratesKeepsBothCredits() throws {
        let shared = Self.holding(Self.epub3, ##"<meta refines="#c2" property="role">nrt</meta>"##)
        // A direct role may take precedence on import, but never license
        // an edit that would silently change a second, refined role.
        let mixed = Self.epub2.replacingOccurrences(of: #"opf:role="aut""#, with: #"id="c2" opf:role="aut""#)
        let refined = Self.holding(mixed, ##"<meta refines="#c2" property="role">nrt</meta>"##)
        for source in [shared, refined] {
            for change in ["", "T. Anders"] {
                XCTAssertThrowsError(try edited(source) { $0.author = change }) { error in
                    let reason = "Changing the author in this EPUB would also change other book details."
                    XCTAssertEqual(error.localizedDescription, reason)
                    XCTAssertEqual((error as? EPUBParserError)?.logDescription, reason)
                }
#if os(macOS)
                var typed = try metadata(of: source)
                typed.author = change
                XCTAssertThrowsError(try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed))
#endif
            }
        }
        let retitled = try edited(shared) { $0.title = "Names" }
        XCTAssertEqual(try metadata(of: retitled).details.narrator, "Oskar Lindqvist")
    }

    /// A second space or a line break inside the only author's name can
    /// be put right, by both writers, and the name keeps its role.
    func testTheBlanksInTheOnlyAuthorsNameCanBePutRight() throws {
        for written in ["J. K.  Poole", "J. K.\n    Poole"] {
            let source = """
                <package version="2.0" xmlns:opf="http://www.idpf.org/2007/opf"><metadata>
                <title>One</title><creator opf:role="aut">\(written)</creator>
                </metadata></package>
                """
            var typed = try metadata(of: source)
            XCTAssertEqual(typed.author, written)
            typed.author = "J. K. Poole"
            typed.fieldsToWrite = [.author]
            for result in try writing(typed, into: source) {
                XCTAssertEqual(try metadata(of: result).author, typed.author)
                XCTAssertEqual(count("role=\"aut\"", in: result), 1)
            }
        }
    }

    /// Ask both the portable and the Mac writers to make the same list
    /// edit. Each must preserve an unchanged credit and its sort name.
    func testOrderedCreditsKeepTheirOwnRolesAndSortNames() throws {
        for (source, kept, sortName, other) in [
            (Self.epub2, "Tove Brandt", "Brandt, Tove", "Ngozi Okafor"),
            (Self.epub3, "Oskar Lindqvist", "Lindqvist, Oskar", "Ines Varga")
        ] {
            let authors = ["Álvarez, J.", kept, "D. & G. <Press>"]
            let narrators = ["Romero, E.", "J. Banks"]
            var typed = try metadata(of: source)
            typed.author = try XCTUnwrap(authors.first)
            typed.details.setAuthors(authors)
            typed.details.setNarrators(narrators)
            typed.fieldsToWrite = [.author, .narrator]
            for result in try writing(typed, into: source) {
                let read = try metadata(of: result)
                XCTAssertEqual(read.details.authors, authors)
                XCTAssertEqual(read.details.narratorNames, narrators)
                XCTAssertTrue(result.contains(other))
                XCTAssertEqual(count(sortName, in: result), 1)
                XCTAssertEqual(try edited(result) { $0 = typed }, result)

                // Removing and renaming both drop the old sort name,
                // while leaving the other role beside the byline intact.
                var revised = typed
                revised.details.setAuthors([typed.author, "New name"])
                revised.details.setNarrators([])
                for next in try writing(revised, into: result) {
                    let reread = try metadata(of: next)
                    XCTAssertEqual(reread.details.authors, revised.details.authors)
                    XCTAssertEqual(reread.details.narratorNames, [])
                    XCTAssertFalse(next.contains(sortName))
                    XCTAssertFalse(next.contains(kept))
                    XCTAssertTrue(next.contains(other))
                }
            }
        }
    }

    /// Adding, moving and then clearing the other credits must leave
    /// the package ID, the first author's sort name and the text alone.
    func testOtherCreditsAndSubjectsUseTheirOwnElementsAndKeepRefiners() throws {
        let more = """
            <dc:subject id="places">Places, Sweden</dc:subject>
            <meta refines="#places" property="term">485</meta>
            <dc:contributor id="art">D. Holder</dc:contributor>
            <meta refines="#art" property="role">ill</meta>
            <meta refines="#art" property="file-as">Holder, D.</meta>
            <meta refines="#c1" property="file-as">Varga, Ines</meta>
            """
        let source = Self.holding(Self.epub3, more)
        var typed = try metadata(of: source)
        let original = typed
        typed.details.subjects = ["Atlases & charts", "Places, Sweden"]
        typed.details.bookDescription = "Maps of <Lund>.\n\nNotes & index."
        typed.details.setContributors([
            .init("R. Dale", role: "trl"), .init("Ines Varga", role: "trl"),
            .init("J. Costa", role: "edt"), .init("D. Holder", role: "Maps & plans"),
            .init("D. Holder", role: "ill"), .init("Friends of the Library"),
        ])
        typed.fieldsToWrite = [.translators, .editors, .contributors, .subjects, .bookDescription]
        for result in try writing(typed, into: source) {
            let read = try metadata(of: result)
            XCTAssertEqual(read.details, typed.details)
            XCTAssertEqual(read.identifier, original.identifier)
            XCTAssertEqual(read.author, original.author)
            for value in ["Holder, D.", "Varga, Ines", ">485<", "Lindqvist, Oskar"] {
                XCTAssertEqual(count(value, in: result), 1)
            }
            XCTAssertEqual(try edited(result) { $0 = typed }, result)

            var cleared = typed
            cleared.details = NamedDetails()
            for next in try writing(cleared, into: result) {
                let empty = try metadata(of: next)
                XCTAssertEqual(empty.details, NamedDetails())
                XCTAssertEqual(empty.author, original.author)
                XCTAssertEqual(empty.identifier, original.identifier)
                XCTAssertTrue(next.contains("Lindqvist, Oskar"))
                for value in ["Holder, D.", "Varga, Ines", ">485<", "Ines Varga", "Friends of the Library"] {
                    XCTAssertFalse(next.contains(value))
                }
            }
        }
    }

    /// EPUB 2 uses role attributes, including on an illustrator whose
    /// sort name must follow her when she moves below a new contributor.
    func testEPUB2RolesAndAnEditToAnExistingDescription() throws {
        var typed = try metadata(of: Self.epub2)
        XCTAssertEqual(typed.details.bookDescription?.hasPrefix("A bold tale \u{A9} 1998"), true, "The file's description is HTML")
        typed.fieldsToWrite = [.bookDescription, .contributors, .editors]
        typed.details.bookDescription = "A revised edition."
        typed.details.setContributors([
            .init("E. Rosario", role: "Charts & maps"), .init("Ngozi Okafor", role: "ill"), .init("A. Malik", role: "edt"),
        ])
        for result in try writing(typed, into: Self.epub2) {
            XCTAssertEqual(try metadata(of: result).details, typed.details)
            XCTAssertTrue(result.contains("Okafor, Ngozi"))
            XCTAssertTrue(result.contains("Brandt, Tove"))
            XCTAssertFalse(result.contains("bold"))
            XCTAssertFalse(result.contains("marc:relators"))
        }
    }

    /// Alternate sources become creators too. A new role's ID must not
    /// collide with one already in use, or a stale refinement survive.
    func testListEditOfFallbackAuthorsAndMediaNarrators() throws {
        let package = """
            <package version="3.0"><metadata>
            <title id="person-1">Sample</title>
            <meta property="dcterms:creator" id="a">A. Guest</meta>
            <meta property="file-as" refines="#a">Guest, A.</meta>
            <meta property="dcterms:creator" id="b">B. Guest</meta>
            <meta property="file-as" refines="#b" id="s">Guest, B.</meta>
            <link refines="#s" href="gone"/>
            <meta property="media:narrator">R. Jones</meta>
            </metadata></package>
            """
        var typed = try metadata(of: package)
        typed.author = "G. Aguiar"
        typed.details.setAuthors([typed.author, "A. Guest"])
        typed.details.setNarrators(["S. Pinto", "R. Jones"])
        typed.fieldsToWrite = [.author, .narrator]
        for result in try writing(typed, into: package) {
            let read = try metadata(of: result)
            XCTAssertEqual(read.details.authors, typed.details.authors)
            XCTAssertEqual(read.details.narratorNames, typed.details.narratorNames)
            XCTAssertTrue(result.contains("Guest, A."))
            XCTAssertFalse(result.contains("Guest, B."))
            XCTAssertFalse(result.contains("gone"))
            XCTAssertEqual(count("person-1", in: result), 1)
            XCTAssertEqual(try PackageMarkup(Array(result.utf8)).elements(named: "creator").count, 2)
        }
    }

    /// Adding, changing and clearing a secondary ISBN cannot replace
    /// the package's unique identifier or change its version.
    func testSecondaryISBNAndIdentifierStayIndependent() throws {
        let opened = try metadata(of: Self.epub2)
        var typed = opened
        typed.fieldsToWrite = [.isbn]
        var source = Self.epub2
        for value in ["0-8044-2957-X", "978-0-306-40615-7", ""] {
            typed.isbn = value
            let results = try writing(typed, into: source)
            for result in results {
                let read = try metadata(of: result)
                XCTAssertEqual(read.isbn, value)
                XCTAssertEqual(read.identifier, opened.identifier)
                XCTAssertEqual(read.epubVersion, opened.epubVersion)
                XCTAssertEqual(try PackageMarkup(Array(result.utf8)).elements(named: "identifier").count, value.isEmpty ? 1 : 2)
                XCTAssertEqual(try edited(result) { $0 = typed }, result)
            }
            source = try XCTUnwrap(results.first)
        }
    }

    /// A valid ISBN may itself be the unique identifier. Give another
    /// ISBN its own slot. Removing the required one must fail atomically.
    func testAnISBNUsedForIdentityCannotBeRemovedOrReplaced() throws {
        let opened = try metadata(of: Self.epub3)
        var typed = opened
        typed.fieldsToWrite = [.isbn]
        typed.isbn = "9780306406157"
        for result in try writing(typed, into: Self.epub3) {
            let read = try metadata(of: result)
            XCTAssertEqual(read.isbn, typed.isbn)
            XCTAssertEqual(read.identifier, opened.identifier)
            XCTAssertTrue(result.contains("urn:isbn:9780000000002"))
        }
        typed.isbn = ""
        XCTAssertThrowsError(try writing(typed, into: Self.epub3)) {
            XCTAssertEqual($0 as? EPUBDetailConflict, .identifier)
        }
    }

    /// A single author has no stored array. A changed name still gets
    /// its own element, and clearing removes even the old sorting credit.
    func testReplacingOrClearingASingleAuthorRetiresTheOldSortName() throws {
        for (source, previous, other) in [(Self.epub2, "Brandt", "Ngozi Okafor"), (Self.epub3, "Lindqvist", "Ines Varga")] {
            let original = try metadata(of: source)
            for name in ["G. Silva", ""] {
                var typed = original
                typed.author = name
                typed.fieldsToWrite = [.author]
                for result in try writing(typed, into: source) {
                    XCTAssertEqual(try metadata(of: result).author, name)
                    XCTAssertFalse(result.contains(previous))
                    XCTAssertTrue(result.contains(other))
                    // A second edit replaces the clearing placeholder,
                    // leaving just this author and the other creator.
                    var second = typed
                    second.author = "J. Paredes"
                    for again in try writing(second, into: result) {
                        XCTAssertEqual(try metadata(of: again).author, second.author)
                        XCTAssertEqual(try PackageMarkup(Array(again.utf8)).elements(named: "creator").count, 2)
                    }
                }
            }
        }
    }

    /// An older editor knew just the first name. Only a deliberate list
    /// change can drop the additional author still present in the file.
    func testMissingAndClearedListsMeanDifferentThingsToBothWriters() throws {
        let source = Self.holding(Self.epub3, "<dc:creator>J. Paredes</dc:creator>")
        var typed = try metadata(of: source)
        typed.author = "G. Silva"
        typed.fieldsToWrite = [.author]
        typed.details.authors = nil
        for result in try writing(typed, into: source) {
            XCTAssertEqual(try metadata(of: result).details.authors, [typed.author, "J. Paredes"])
        }
        typed.details.authors = []
        for result in try writing(typed, into: source) {
            let read = try metadata(of: result)
            XCTAssertEqual(read.author, typed.author)
            XCTAssertNil(read.details.authors)
            XCTAssertFalse(result.contains("J. Paredes"))
        }
    }

    /// Adding an author leaves a returning author's two roles and sort
    /// name exactly where a reader of the package can still find them.
    func testMovingAnUnchangedAuthorWhoAlsoNarrates() throws {
        let shared = Self.holding(Self.epub3, ##"<meta refines="#c2" property="role">nrt</meta>"##)
        var typed = try metadata(of: shared)
        let narrator = typed.author
        typed.author = "New author"
        typed.details.setAuthors([typed.author, narrator])
        typed.fieldsToWrite = [.author]
        for result in try writing(typed, into: shared) {
            let read = try metadata(of: result)
            XCTAssertEqual(read.details.authors, [typed.author, narrator])
            XCTAssertEqual(read.details.narratorNames, [narrator])
            XCTAssertEqual(count("Lindqvist, Oskar", in: result), 1)
            XCTAssertEqual(count("Oskar Lindqvist", in: result), 1)
        }
    }

    /// Refuse a save that would rename the narrator along with the author.
    func testRemovingASharedCreditLeavesTheFileAlone() throws {
        let shared = Self.holding(Self.epub3, ##"<meta refines="#c2" property="role">nrt</meta>"##)
        var typed = try metadata(of: shared)
        typed.fieldsToWrite = [.author]
        typed.author = "New author"
        typed.details.setAuthors([typed.author, "Second author"])
        XCTAssertThrowsError(try writing(typed, into: shared)) {
            XCTAssertEqual(($0 as? EPUBParserError)?.logDescription, EPUBParserError.sharedAuthorCredit.logDescription)
        }
    }

    /// Exercise both implementations on the Mac and the portable one
    /// on the phone, without needing a ZIP file for each permutation.
    private func writing(_ typed: EPUBMetadata, into source: String) throws -> [String] {
        var results = [try edited(source) { $0 = typed }]
#if os(macOS)
        results.append(try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed))
#endif
        return results
    }

    /// Removing a series can move a later author meta to a new ordinal.
    func testEditingAnAuthorMetaWhileRemovingTheSeries() throws {
        let source = """
            <package xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata>
            <meta name="calibre:series" content="Notes"/>
            <meta property="dcterms:creator">J. Portillo</meta>
            <meta property="dcterms:creator">Claire Morin</meta>
            </metadata></package>
            """
        let saved = try edited(source) {
            $0.author = "José Portillo"
            $0.seriesToWrite = EPUBSeries(name: "", number: "")
        }
        let read = try metadata(of: saved)
        XCTAssertTrue(read.details.series.isEmpty)
        XCTAssertEqual(read.details.authors, ["José Portillo", "Claire Morin"])
    }

    // MARK: - Nothing Changed

    /// A save that changed nothing returns the document's own bytes.
    func testAnUnchangedPackageComesBackByteForByte() throws {
        for source in [Self.epub2, Self.epub3] {
            XCTAssertEqual(try edited(source) { _ in }, source)
        }
    }

    /// A value that differs from what was typed only by the white space
    /// around it is left as written.
    func testAValueThatDiffersOnlyByWhiteSpaceAroundItIsLeftAlone() throws {
        let source = Self.epub3.replacingOccurrences(of: ">Mapmakers of Lund<", with: ">\n      Mapmakers of Lund\n    <")
        XCTAssertEqual(try edited(source) { $0.title = "Mapmakers of Lund" }, source)
    }

    // MARK: - Changed Values

    /// A title-only edit must leave every credit readable, also when
    /// adding a single creator would hide the entire fallback list (B393).
    func testATitleChangeLeavesAllAuthorsInTheirOriginalElements() throws {
        let names = ["F. Patil", "Morin, Claire"]
        let credits = [
            """
            <dc:creator opf:role="aut" opf:file-as="Patil, F.">F. Patil</dc:creator>
            <dc:creator id="a">Morin, Claire</dc:creator>
            <meta refines="#a" property="role">aut</meta>
            """,
            """
            <meta property="dcterms:creator">F. Patil</meta>
            <meta property="dcterms:creator">Morin, Claire</meta>
            """,
            """
            <dc:creator>Unknown</dc:creator>
            <dc:contributor opf:role="aut">F. Patil</dc:contributor>
            <dc:contributor opf:role="aut">Morin, Claire</dc:contributor>
            """
        ]
        for elements in credits {
            let source = """
                <package xmlns:opf="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">
                <metadata><dc:title>Errata</dc:title>\(elements)</metadata></package>
                """
            var typed = try metadata(of: source)
            typed.title = "Corrections"
            let expected = source.replacingOccurrences(of: "Errata", with: typed.title)
            let kept = try edited(source) { $0.title = typed.title }
            XCTAssertEqual(kept, expected)
            XCTAssertEqual(try metadata(of: kept).details.authors, names)
#if os(macOS)
            let rebuilt = try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed)
            XCTAssertEqual(try PackageShapes.nodes(of: rebuilt), try PackageShapes.nodes(of: expected))
            XCTAssertEqual(try metadata(of: rebuilt).details.authors, names)
#endif
        }
    }

    /// A title with `&`, `<`, `>`, and quotes is escaped as element content
    /// needs, and nothing else moves: not the commented-out title above it.
    func testATitleWithAmpersandAngleBracketsAndQuotesChangesOnlyItsValue() throws {
        try assertEdit(
            of: Self.epub2,
            { $0.title = "Salt & \"Iron\" <Revised> 'again'" },
            replaces: [("<dc:title>Salt &amp; Iron</dc:title>", "<dc:title>Salt &amp; \"Iron\" &lt;Revised&gt; 'again'</dc:title>")]
        )
    }

    /// The author goes into the creator with the author role (EPUB 2's
    /// `opf:role`), not the illustrator listed first, and the start tag's
    /// attributes and line break stay.
    func testTheAuthorGoesIntoTheCreatorWithTheAuthorRole() throws {
        try assertEdit(
            of: Self.epub2,
            { $0.author = "Tove Brandt-Åkesson" },
            replaces: [("opf:file-as=\"Brandt, Tove\">Tove Brandt</dc:creator>", "opf:file-as=\"Brandt, Tove\">Tove Brandt-Åkesson</dc:creator>")]
        )
    }

    /// In an EPUB 3 package the role comes from the meta that refines the
    /// creator, and the metas stay as they were.
    func testARefinedRoleChoosesTheCreatorInAnEPUB3Package() throws {
        try assertEdit(
            of: Self.epub3,
            { $0.author = "O. Lindqvist & Söner" },
            replaces: [("<dc:creator id=\"c2\">Oskar Lindqvist</dc:creator>", "<dc:creator id=\"c2\">O. Lindqvist &amp; Söner</dc:creator>")]
        )
    }

    /// A publisher held in a CDATA section is replaced by escaped text, and
    /// a date keeps its attribute.
    func testAPublisherInCDATAAndADateAreReplaced() throws {
        try assertEdit(
            of: Self.epub2,
            {
                $0.publisher = "Fenwick & Sons"
                $0.publicationDate = "2001"
            },
            replaces: [
                ("<![CDATA[Fenwick & Daughters <Leeds>]]>", "Fenwick &amp; Sons"),
                (">1998-04-02<", ">2001<"),
            ]
        )
    }

    /// All four fields at once: four values change and nothing else.
    func testEveryFieldAtOnceChangesFourValues() throws {
        try assertEdit(
            of: Self.epub2,
            {
                $0.title = "Iron"
                $0.author = "T. Brandt"
                $0.publisher = ""
                $0.publicationDate = "April 1998"
            },
            replaces: [
                (">Salt &amp; Iron<", ">Iron<"),
                (">Tove Brandt<", ">T. Brandt<"),
                ("<![CDATA[Fenwick & Daughters <Leeds>]]>", ""),
                (">1998-04-02<", ">April 1998<"),
            ]
        )
    }

    /// A carriage return is written as a reference, since a parser reads a
    /// bare one as a line feed; a character XML cannot hold is left out.
    func testACarriageReturnIsAReferenceAndAForbiddenCharacterIsLeftOut() throws {
        let result = try edited(Self.epub3) { $0.title = "Two\rLines\u{1}\u{FFFF} and a tab\there" }
        XCTAssertTrue(result.contains("<dc:title id=\"t1\">Two&#13;Lines and a tab\there</dc:title>"), result)
        XCTAssertEqual(try metadata(of: result).title, "Two\rLines and a tab\there")
    }

    // MARK: - New Elements

    /// A publisher and a date the package lacks go at the end of the
    /// metadata, each on a line of its own, indented as the line before.
    func testAMissingPublisherAndDateAreAddedOnLinesOfTheirOwn() throws {
        try assertEdit(
            of: Self.epub3,
            {
                $0.publisher = "Kvarn & Co"
                $0.publicationDate = "2021-03"
            },
            replaces: [(
                "2020-01-01T00:00:00Z</meta>\n  </metadata>",
                "2020-01-01T00:00:00Z</meta>\n    <dc:publisher>Kvarn &amp; Co</dc:publisher>\n    <dc:date>2021-03</dc:date>\n  </metadata>"
            )]
        )
    }

    /// A document with carriage-return line feeds and tabs keeps them, in
    /// the new lines too.
    func testCarriageReturnLineFeedsAndTabsAreKept() throws {
        let source = Self.epub3
            .replacingOccurrences(of: "    <", with: "\t\t<")
            .replacingOccurrences(of: "  <", with: "\t<")
            .replacingOccurrences(of: "\n", with: "\r\n")
        try assertEdit(
            of: source,
            { $0.publisher = "Kvarn" },
            replaces: [(
                "2020-01-01T00:00:00Z</meta>\r\n\t</metadata>",
                "2020-01-01T00:00:00Z</meta>\r\n\t\t<dc:publisher>Kvarn</dc:publisher>\r\n\t</metadata>"
            )]
        )
    }

    /// A package written on one line takes a new element straight before
    /// the metadata's end tag, with no white space added.
    func testAOneLinePackageTakesANewElementBeforeTheEndTag() throws {
        let source = "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\">"
            + "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Kiln</dc:title></metadata>"
            + "<manifest/><spine/></package>"
        try assertEdit(
            of: source,
            { $0.author = "Dagny Holt" },
            replaces: [("</dc:title></metadata>", "</dc:title><dc:creator>Dagny Holt</dc:creator></metadata>")]
        )
    }

    /// An empty-element tag opens up to hold a value, keeping its
    /// attributes, and stays as it is for an empty value.
    func testAnEmptyElementTagOpensUpForAValue() throws {
        let source = Self.epub3.replacingOccurrences(
            of: "    <dc:language>sv</dc:language>\n",
            with: "    <dc:language>sv</dc:language>\n    <dc:publisher/>\n    <dc:date id=\"d1\" />\n"
        )
        try assertEdit(
            of: source,
            { $0.publicationDate = "1977" },
            replaces: [("<dc:date id=\"d1\" />", "<dc:date id=\"d1\" >1977</dc:date>")]
        )
    }

    /// A new element is named as the document names Dublin Core: by the
    /// prefix it binds, by no prefix when Dublin Core is the default
    /// namespace there, and with a declaration of its own when the document
    /// declares none.
    func testANewElementIsNamedAsTheDocumentNamesDublinCore() throws {
        let otherPrefix = Self.epub3.replacingOccurrences(of: "dc:", with: "dcx:").replacingOccurrences(of: "xmlns:dc=", with: "xmlns:dcx=")
        XCTAssertTrue(try edited(otherPrefix) { $0.publisher = "Kvarn" }.contains("\n    <dcx:publisher>Kvarn</dcx:publisher>\n  </metadata>"))

        let asDefault = """
            <opf:package xmlns:opf="http://www.idpf.org/2007/opf" version="2.0">
              <opf:metadata xmlns="http://purl.org/dc/elements/1.1/">
                <title>Kiln</title>
              </opf:metadata>
            </opf:package>
            """
        try assertEdit(
            of: asDefault,
            { $0.publisher = "Kvarn" },
            replaces: [("<title>Kiln</title>\n", "<title>Kiln</title>\n    <publisher>Kvarn</publisher>\n")]
        )

        let undeclared = """
            <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
              <metadata>
                <title xmlns="http://purl.org/dc/elements/1.1/">Kiln</title>
              </metadata>
            </package>
            """
        try assertEdit(
            of: undeclared,
            { $0.publisher = "Kvarn" },
            replaces: [(
                "Kiln</title>\n",
                "Kiln</title>\n    <dc:publisher xmlns:dc=\"http://purl.org/dc/elements/1.1/\">Kvarn</dc:publisher>\n"
            )]
        )
    }

    /// An author named only by a `dcterms:creator` meta stays there,
    /// even when that name changes (B394).
    func testAnAuthorNamedOnlyInAMetaIsEditedInPlace() throws {
        let source = """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>Kiln</dc:title>
                <meta property="dcterms:creator">Dagny Holt</meta>
              </metadata>
            </package>
            """
        XCTAssertEqual(try metadata(of: source).author, "Dagny Holt")
        XCTAssertEqual(try edited(source) { _ in }, source)
        try assertEdit(
            of: source,
            { $0.author = "D. Holt" },
            replaces: [("Dagny Holt</meta>", "D. Holt</meta>")]
        )
    }

    /// A package in which no creator names anyone is left as written while
    /// the author stays the one it reads as: a creator holding the
    /// placeholder is not emptied, an empty one is not given the placeholder
    /// or the author a meta names. A new author takes an author slot.
    func testACreatorThatNamesNoOneIsLeftAloneUntilTheAuthorChanges() throws {
        let placeholder = Self.epub3
            .replacingOccurrences(of: ">Ines Varga<", with: ">Unknown<")
            .replacingOccurrences(of: ">Oskar Lindqvist<", with: "> <")
        XCTAssertEqual(try metadata(of: placeholder).author, "")
        for typed in ["", AuthorPlaceholder.unknownAuthor] {
            XCTAssertEqual(try edited(placeholder) { $0.author = typed }, placeholder, "typed “\(typed)”")
        }
        try assertEdit(
            of: placeholder,
            { $0.author = "Ines Varga" },
            replaces: [("<dc:creator id=\"c2\"> </dc:creator>", "<dc:creator id=\"c2\">Ines Varga</dc:creator>")]
        )

        let namedByAMeta = """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:title>Kiln</dc:title>
                <dc:creator/>
                <meta property="dcterms:creator">Dagny Holt</meta>
              </metadata>
            </package>
            """
        XCTAssertEqual(try metadata(of: namedByAMeta).author, "Dagny Holt")
        XCTAssertEqual(try edited(namedByAMeta) { $0.title = "Kiln" }, namedByAMeta)
        try assertEdit(
            of: namedByAMeta,
            { $0.author = "D. Holt" },
            replaces: [("Dagny Holt</meta>", "D. Holt</meta>")]
        )
    }

    // MARK: - Encodings

    /// A package that is not UTF-8 keeps its own bytes, and takes a
    /// character outside ASCII as a reference, which reads the same in any
    /// encoding.
    func testAPackageThatIsNotUTF8TakesCharacterReferences() throws {
        let source = Self.epub2
            .replacingOccurrences(of: "encoding=\"UTF-8\"", with: "encoding=\"ISO-8859-1\"")
            .replacingOccurrences(of: "Ngozi Okafor<", with: "Ngozi Okáfor<")
        let data = try XCTUnwrap(source.data(using: .isoLatin1))
        XCTAssertNil(String(data: data, encoding: .utf8), "The fixture should not be valid UTF-8")
        var typed = try EPUBParser.parseMetadata(TextFileDecoder.markupText(data), file: "content.opf")
        typed.title = "Café “Iron”"

        let result = try EPUBPackageEditor.edited(data, file: "content.opf", taking: typed)

        let expected = source.replacingOccurrences(of: ">Salt &amp; Iron<", with: ">Caf&#xE9; &#x201C;Iron&#x201D;<")
        XCTAssertEqual(result, expected.data(using: .isoLatin1))
        XCTAssertEqual(try EPUBParser.parseMetadata(TextFileDecoder.markupText(result), file: "content.opf").title, "Café “Iron”")
    }

    /// A UTF-8 package that begins with a byte-order mark keeps it.
    func testAByteOrderMarkIsKept() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(Self.epub3.utf8)
        var typed = try metadata(of: Self.epub3)
        typed.title = "Kartritarna i Lund"

        let result = try EPUBPackageEditor.edited(data, file: "content.opf", taking: typed)

        let expected = Self.epub3.replacingOccurrences(of: ">Mapmakers of Lund<", with: ">Kartritarna i Lund<")
        XCTAssertEqual(result, Data([0xEF, 0xBB, 0xBF]) + Data(expected.utf8))
    }

    /// A character outside the Basic Multilingual Plane (an emoji, a rare
    /// Han character) is written whole: as its four UTF-8 bytes in a UTF-8
    /// package, and as one character reference, never a pair of surrogates,
    /// in a package that is not UTF-8. Both read back as typed.
    func testACharacterOutsideTheBasicPlaneIsWrittenWholeOrAsOneReference() throws {
        let typedTitle = "Kiln \u{1F3FA} \u{20BB7}"
        try assertEdit(
            of: Self.epub3,
            {
                $0.title = typedTitle
                $0.author = "\u{1D4D0}da"
            },
            replaces: [
                (">Mapmakers of Lund<", ">Kiln \u{1F3FA} \u{20BB7}<"),
                (">Oskar Lindqvist<", ">\u{1D4D0}da<"),
            ]
        )

        let source = Self.epub2
            .replacingOccurrences(of: "encoding=\"UTF-8\"", with: "encoding=\"ISO-8859-1\"")
            .replacingOccurrences(of: "Ngozi Okafor<", with: "Ngozi Ok\u{E1}for<")
        let data = try XCTUnwrap(source.data(using: .isoLatin1))
        var typed = try EPUBParser.parseMetadata(TextFileDecoder.markupText(data), file: "content.opf")
        typed.title = typedTitle

        let result = try EPUBPackageEditor.edited(data, file: "content.opf", taking: typed)

        let expected = source.replacingOccurrences(of: ">Salt &amp; Iron<", with: ">Kiln &#x1F3FA; &#x20BB7;<")
        XCTAssertEqual(result, expected.data(using: .isoLatin1))
        XCTAssertEqual(try EPUBParser.parseMetadata(TextFileDecoder.markupText(result), file: "content.opf").title, typedTitle)
    }

    // MARK: - Every Shape of Package

    /// Across the package shapes of `PackageShapes` and every edit of
    /// `PackageShapes.edits`, about 3,000 cases:
    /// - a save that changes nothing returns the package's own bytes;
    /// - an edited package still reads, with the fields Book Settings only shows
    ///   as they were, and it never grows or loses an element it was not
    ///   meant to: the scanner counts what it did before, and at most one
    ///   more for each of the three elements a save can add.
    ///
    /// On the Mac, each result is also compared with what the Mac's writer
    /// (`EPUBParser.updateOPFMetadata`) makes of the same package and edit:
    /// the app reads the two alike, field for field, and Foundation reads
    /// them alike node for node, white space between elements apart.
    /// Every creator is compared too, even an empty one (B393).
    func testEveryShapeOfPackageTakesEveryEditAsTheMacsWriterDoes() throws {
        var cases = 0
        for shape in PackageShapes.all {
            let opened = try metadata(of: shape.source)
            let elementsBefore = try PackageMarkup(Array(shape.source.utf8)).elements.count
            for edit in PackageShapes.edits {
                cases += 1
                var typed = opened
                edit.change(&typed)
                let label = "\(shape.name) | \(edit.name)"
                let kept = try String(
                    decoding: EPUBPackageEditor.edited(Data(shape.source.utf8), file: "content.opf", taking: typed), as: UTF8.self
                )
                if edit.name == PackageShapes.unchanged {
                    XCTAssertEqual(kept, shape.source, label)
                }
                let read = try metadata(of: kept)
                XCTAssertEqual(
                    [read.isbn, read.language, read.identifier, read.epubVersion],
                    [opened.isbn, opened.language, opened.identifier, opened.epubVersion],
                    label
                )
                let added = try PackageMarkup(Array(kept.utf8)).elements.count - elementsBefore
                XCTAssertTrue((0...3).contains(added), "\(label): \(added) elements added")
#if os(macOS)
                let rebuilt = try EPUBParser.updateOPFMetadata(opfXML: shape.source, file: "content.opf", metadata: typed)
                XCTAssertEqual(PackageShapes.fields(of: read), PackageShapes.fields(of: try metadata(of: rebuilt)), label)
                XCTAssertEqual(try PackageShapes.nodes(of: rebuilt), try PackageShapes.nodes(of: kept), label)
#endif
            }
        }
        XCTAssertGreaterThan(cases, 2_500, "the matrix lost its shapes")
    }

#if os(macOS)
    /// Foundation's own tree reads the edited package as the original, node
    /// for node (elements, attributes, comments, processing instructions,
    /// and white space), except the four values typed.
    func testFoundationReadsTheEditedPackageAsTheOriginalButForTheValuesTyped() throws {
        var typed = try metadata(of: Self.epub2)
        typed.title = "Salt & \"Iron\" <Revised>"
        typed.author = "T. Brandt"
        typed.publisher = "Fenwick & Sons"
        typed.publicationDate = "2001"

        let result = try EPUBPackageEditor.edited(Data(Self.epub2.utf8), file: "content.opf", taking: typed)

        let before = try PackageShapes.nodes(of: Self.epub2, keepingWhiteSpace: true)
        let after = try PackageShapes.nodes(of: String(decoding: result, as: UTF8.self), keepingWhiteSpace: true)
        XCTAssertEqual(after.count, before.count)
        let changed = zip(before, after).filter { $0 != $1 }.map(\.1)
        XCTAssertEqual(changed.count, 4, "\(changed)")
        for value in [typed.title, typed.author, typed.publisher, typed.publicationDate] {
            XCTAssertTrue(changed.contains { $0.hasSuffix(": \(value)") }, "\(value) is not among \(changed)")
        }
    }
#endif

    // MARK: - The Series

    /// Packages that hold a series in each way, and one that holds none:
    /// the metadata lines put into the EPUB 3 or EPUB 2 fixture.
    private static let seriesShapes: [(name: String, source: String)] = [
        ("EPUB 3, none", epub3),
        ("EPUB 3, a collection and calibre's", holding(epub3, """
            <meta property="belongs-to-collection" id="c9">Old Tales</meta>
            <meta refines="#c9" property="collection-type">series</meta>
            <meta refines="#c9" property="group-position">7</meta>
            <meta name="calibre:series" content="Old Tales"/>
            <meta name="calibre:series_index" content="7.0"/>
        """)),
        ("EPUB 3, a collection of no type and no ID", holding(epub3, "<meta property=\"belongs-to-collection\">Old Tales</meta>")),
        ("EPUB 2, calibre's", holding(epub2, "<meta name=\"calibre:series\" content=\"Old Tales\"></meta>")),
        ("EPUB 2, none", epub2)
    ]

    /// `package` with `lines` at the end of its metadata.
    private static func holding(_ package: String, _ lines: String) -> String {
        package.replacingOccurrences(of: "  </metadata>", with: "\(lines)\n  </metadata>")
    }

    /// How often `text` stands in `source`.
    private func count(_ text: String, in source: String) -> Int {
        source.components(separatedBy: text).count - 1
    }

    /// A save writes the series so that it reads back, never as a second one,
    /// in an EPUB 3 as a collection and as calibre's meta, in an EPUB 2 as
    /// calibre's alone; saved again, nothing changes (FU100). The Mac's
    /// writer gives a package that reads the same.
    func testASavedSeriesReadsBackAndIsNeverASecondOne() throws {
        for shape in Self.seriesShapes {
            for number in ["2", "1.5", "IV", ""] {
                let label = "\(shape.name), number \(number)"
                var typed = try metadata(of: shape.source)
                typed.seriesToWrite = EPUBSeries(name: "Harbour \"& <Tales>", number: number)
                let kept = try String(
                    decoding: EPUBPackageEditor.edited(Data(shape.source.utf8), file: "content.opf", taking: typed), as: UTF8.self
                )
                let read = try metadata(of: kept).details
                XCTAssertEqual(read.series, "Harbour \"& <Tales>", label)
                XCTAssertEqual(read.seriesNumber, number == "IV" ? "" : number, label)
                XCTAssertEqual(count("name=\"calibre:series\"", in: kept), 1, label)
                XCTAssertEqual(count("belongs-to-collection", in: kept), shape.name.hasPrefix("EPUB 3") ? 1 : 0, label)
                XCTAssertFalse(kept.contains("Old Tales"), label)
                let again = try EPUBPackageEditor.edited(Data(kept.utf8), file: "content.opf", taking: typed)
                XCTAssertEqual(String(decoding: again, as: UTF8.self), kept, label)
#if os(macOS)
                let rebuilt = try EPUBParser.updateOPFMetadata(opfXML: shape.source, file: "content.opf", metadata: typed)
                XCTAssertEqual(try metadata(of: rebuilt).details, read, label)
#endif
            }
        }
    }

    /// A cleared series leaves the package with none; a series nothing has
    /// spoken of stays as it was.
    func testAClearedSeriesIsTakenOutAndAnUnknownOneStays() throws {
        for shape in Self.seriesShapes {
            var typed = try metadata(of: shape.source)
            let untouched = try EPUBPackageEditor.edited(Data(shape.source.utf8), file: "content.opf", taking: typed)
            XCTAssertEqual(String(decoding: untouched, as: UTF8.self), shape.source, shape.name)
            typed.seriesToWrite = EPUBSeries(name: "", number: "")
            let kept = try String(
                decoding: EPUBPackageEditor.edited(Data(shape.source.utf8), file: "content.opf", taking: typed), as: UTF8.self
            )
            XCTAssertEqual(try metadata(of: kept).details.series, "", shape.name)
            XCTAssertFalse(kept.contains("Old Tales"), shape.name)
        }
    }

    /// The package `source` after each writer has given it `series`, by the
    /// writer's name: the one that keeps the bytes, and on the Mac its own
    /// too. Each is checked to read back as `reads`, and to need no change
    /// when saved again.
    private func saved(
        _ series: EPUBSeries, in source: String, reads: NamedDetails, line: UInt = #line
    ) throws -> [(writer: String, package: String)] {
        var typed = try metadata(of: source)
        typed.seriesToWrite = series
        var results = [("keeping bytes", String(
            decoding: try EPUBPackageEditor.edited(Data(source.utf8), file: "content.opf", taking: typed), as: UTF8.self
        ))]
#if os(macOS)
        results.append(("rebuilding", try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed)))
#endif
        // A series edit also leaves all the newly readable credits,
        // description and subjects of the source intact.
        var expected = reads
        expected.translators = typed.details.translators
        expected.editors = typed.details.editors
        expected.contributors = typed.details.contributors
        expected.subjects = typed.details.subjects
        expected.bookDescription = typed.details.bookDescription
        for (writer, package) in results {
            XCTAssertEqual(try metadata(of: package).details, expected, writer, line: line)
            let left = try EPUBParser.readingXML(package, file: "content.opf") {
                EPUBParser.seriesEdits(for: series, in: XMLElementIndex($0))
            }
            XCTAssertEqual(left, [], "\(writer), saved again", line: line)
        }
        return results
    }

    /// Everything a reader could take for the series goes when it is
    /// cleared, a set too, with all that refines it, a `link` as well: what
    /// refines nothing is no valid EPUB. What refines something else stays.
    func testAClearedSeriesTakesASetAndWhatRefinesItWithIt() throws {
        let source = Self.holding(Self.epub3, """
            <meta property="belongs-to-collection" id="box">Old Box</meta>
            <meta refines="#box" property="collection-type">set</meta>
            <link refines="#box" rel="record" href="box.xml" media-type="application/xml"/>
            <meta property="belongs-to-collection" id="old">Old Tales</meta>
            <meta refines="#old" property="collection-type" id="kind">series</meta>
            <meta refines="#old" property="belongs-to-collection" id="all">Old World</meta>
            <link refines="#all" rel="dcterms:source" href="https://example.org/old"/>
            <meta property="belongs-to-collection">Old Room</meta>
            <link refines="" rel="record" href="whole.xml" media-type="application/xml"/>
            <link rel="record" href="book.xml" media-type="application/marc"/>
        """)
        for (writer, package) in try saved(EPUBSeries(name: "", number: ""), in: source, reads: NamedDetails()) {
            XCTAssertFalse(package.contains("Old "), writer)
            XCTAssertEqual(count("<link", in: package), 2, writer)
            for kept in ["whole.xml", "book.xml"] { XCTAssertTrue(package.contains(kept), "\(writer): \(kept)") }
            XCTAssertTrue(package.contains("Lindqvist, Oskar"), writer)
        }
    }

    /// Removing only the number must not strand a link to the removed
    /// position. A link to the series itself still has its target.
    func testClearingOnlyTheNumberRemovesItsRefinements() throws {
        let source = Self.holding(Self.epub3, """
            <meta property="belongs-to-collection" id="tales">The Tales</meta>
            <meta refines="#tales" property="collection-type">series</meta>
            <meta refines="#tales" property="group-position" id="number">7</meta>
            <link refines="#number" rel="dcterms:source" href="number.xml"/>
            <link refines="#tales" rel="dcterms:source" href="series.xml"/>
        """)
        let wanted = NamedDetails(series: "The Tales")
        for (writer, package) in try saved(EPUBSeries(name: "The Tales", number: ""), in: source, reads: wanted) {
            XCTAssertFalse(package.contains("group-position"), writer)
            XCTAssertFalse(package.contains("#number"), writer)
            XCTAssertTrue(package.contains("series.xml"), writer)
        }
    }

    /// Another series in place of the old one doesn't keep what was said of
    /// the old: how its name sorts, its identifier, and the collection it
    /// belongs to. The same series with another number keeps all of it.
    func testARenamedSeriesLosesWhatWasSaidOfTheOldOne() throws {
        let source = Self.holding(Self.epub3, """
            <meta property="belongs-to-collection" id="c9">The Old Tales</meta>
            <meta refines="#c9" property="collection-type">series</meta>
            <meta refines="#c9" property="group-position">7</meta>
            <meta refines="#c9" property="file-as">Old Tales, The</meta>
            <meta refines="#c9" property="dcterms:identifier">issn:0000-0000</meta>
            <meta refines="#c9" property="belongs-to-collection">Old World</meta>
        """)
        let renamed = NamedDetails(series: "Harbour Tales", number: "2")
        for (writer, package) in try saved(EPUBSeries(name: "Harbour Tales", number: "2"), in: source, reads: renamed) {
            for gone in ["Old", "file-as\">Old", "issn:"] { XCTAssertFalse(package.contains(gone), "\(writer): \(gone)") }
            XCTAssertEqual(count("refines=\"#c9\"", in: package), 2, writer)
        }
        let numbered = NamedDetails(series: "The Old Tales", number: "8")
        for (writer, package) in try saved(EPUBSeries(name: "The Old Tales", number: "8"), in: source, reads: numbered) {
            XCTAssertEqual(count("refines=\"#c9\"", in: package), 5, writer)
        }
    }

    /// calibre's meta elements keep everything but the value that changed:
    /// their other attributes, the order, and the quotes, of which the ones
    /// around the value are written as references in it.
    func testCalibresMetaKeepsItsOtherAttributes() throws {
        let source = Self.holding(Self.epub2, """
            <meta id='s' content='Old Tales' name='calibre:series' scheme="x"/>
            <meta content="7.0" name="calibre:series_index" id="n"/>
        """)
        let results = try saved(EPUBSeries(name: "Harbour's \"Tales\"", number: "2"), in: source,
                                reads: NamedDetails(series: "Harbour's \"Tales\"", number: "2"))
        XCTAssertEqual(results.first?.package, source
            .replacingOccurrences(of: "'Old Tales'", with: "'Harbour&apos;s \"Tales\"'")
            .replacingOccurrences(of: "7.0", with: "2"))
        for (writer, package) in results {
            for kept in ["id=\"n\"", "scheme=\"x\""] { XCTAssertTrue(package.contains(kept), "\(writer): \(kept)") }
        }
    }

    /// calibre's meta without a value, or with an empty one, is given one,
    /// and doesn't keep a collection of no type from being the series.
    func testCalibresEmptyMetaIsFilledIn() throws {
        for empty in ["<meta name=\"calibre:series\"/>", "<meta name=\"calibre:series\" content=\"\"/>"] {
            let source = Self.holding(Self.epub3, "    \(empty)\n    <meta property=\"belongs-to-collection\" id=\"c\">Old Tales</meta>")
            let wanted = NamedDetails(series: "Harbour Tales", number: "2")
            for (writer, package) in try saved(EPUBSeries(name: "Harbour Tales", number: "2"), in: source, reads: wanted) {
                XCTAssertEqual(count("belongs-to-collection", in: package), 1, "\(writer): \(empty)")
                XCTAssertEqual(count("\"calibre:series\"", in: package), 1, "\(writer): \(empty)")
            }
        }
    }

    /// A collection of no type that names the series calibre's meta names is
    /// that series, and is renamed with it; one that names another stays.
    func testACollectionOfNoTypeBesideCalibresMeta() throws {
        for (collection, left) in [("Old Tales", 1), ("Quay Library", 2)] {
            let source = Self.holding(Self.epub3, """
                <meta name="calibre:series" content="Old Tales"/>
                <meta property="belongs-to-collection">\(collection)</meta>
            """)
            let wanted = NamedDetails(series: "Harbour Tales")
            for (writer, package) in try saved(EPUBSeries(name: "Harbour Tales", number: ""), in: source, reads: wanted) {
                XCTAssertEqual(count("belongs-to-collection", in: package), left, "\(writer): \(collection)")
                XCTAssertFalse(package.contains("Old Tales"), "\(writer): \(collection)")
            }
        }
    }

    /// Changing the series leaves a set the book belongs to as it is.
    func testASetStaysBesideAnotherSeries() throws {
        let source = Self.holding(Self.epub3, """
            <meta property="belongs-to-collection" id="series">The Box</meta>
            <meta refines="#series" property="collection-type">set</meta>
        """)
        let wanted = NamedDetails(series: "Harbour Tales", number: "2")
        for (writer, package) in try saved(EPUBSeries(name: "Harbour Tales", number: "2"), in: source, reads: wanted) {
            XCTAssertTrue(package.contains("id=\"series\">The Box<"), writer)
            XCTAssertTrue(package.contains("refines=\"#series\" property=\"collection-type\">set<"), writer)
        }
    }

    /// A number with a decimal comma, which the Series sort reads as a
    /// number, is written with the point both forms ask for; one that is no
    /// number is written nowhere, and one of several parts only where EPUB 3
    /// allows it.
    func testTheNumbersAPackageCanHold() throws {
        for (typed, position, index) in [("1,5", "1.5", "1.5"), ("2.0", "2", "2"), ("1.2.3", "1.2.3", nil), ("1-3", nil, nil), ("IV", nil, nil)]
            as [(String, String?, String?)] {
            let results = try saved(EPUBSeries(name: "Harbour Tales", number: typed), in: Self.epub3,
                                    reads: NamedDetails(series: "Harbour Tales", number: position))
            for (writer, package) in results {
                XCTAssertEqual(position.map { count("\"group-position\">\($0)<", in: package) } ?? 0, count("group-position", in: package), "\(writer): \(typed)")
                XCTAssertEqual(count("calibre:series_index", in: package), index == nil ? 0 : 1, "\(writer): \(typed)")
                XCTAssertEqual(index.map { count("content=\"\($0)\"", in: package) } ?? 0, index == nil ? 0 : 1, "\(writer): \(typed)")
            }
        }
    }

    /// The series goes into a package whose elements have a prefix, whose
    /// lines end as Windows ends them, whose metadata is one line, that has a
    /// document type, or that is written in another encoding.
    func testTheSeriesInEveryShapeOfPackage() throws {
        let series = EPUBSeries(name: "Häfen", number: "2")
        let cleared = EPUBSeries(name: "", number: "")
        for shape in PackageShapes.all {
            // Two unqualified creators give the package a list of authors.
            // Editing and clearing the series must preserve that list.
            let authors = try metadata(of: shape.source).details.authors ?? []
            let wanted = NamedDetails(series: "Häfen", number: "2", authors: authors)
            for (_, package) in try saved(series, in: shape.source, reads: wanted) {
                _ = try saved(cleared, in: package, reads: NamedDetails(authors: authors))
            }
        }
        let latin1 = try XCTUnwrap(Self.epub2.replacingOccurrences(of: "UTF-8", with: "ISO-8859-1").data(using: .isoLatin1))
        var typed = try metadata(of: Self.epub2)
        typed.seriesToWrite = series
        let result = try EPUBPackageEditor.edited(latin1, file: "content.opf", taking: typed)
        XCTAssertNotNil(String(data: result, encoding: .ascii), "every other character as a reference")
        var expected = typed.details
        expected.series = "Häfen"
        expected.seriesNumber = "2"
        XCTAssertEqual(try metadata(of: TextFileDecoder.markupText(result)).details, expected)
    }

    /// A package that names an encoding of its own reads with its accented
    /// letters, and the Mac's writer, which writes UTF-8, keeps them for
    /// every other program.
    func testAPackageInAnotherEncodingKeepsItsLetters() throws {
        for declaration in ["encoding=\"ISO-8859-1\"", "encoding = 'windows-1252'", "encoding=\"us-ascii\"", "encoding=\"utf-8\"", ""] {
            let source = Self.epub2.replacingOccurrences(of: "encoding=\"UTF-8\"", with: declaration)
                .replacingOccurrences(of: "Salt &amp; Iron", with: "Häfen")
            XCTAssertEqual(try metadata(of: source).title, "Häfen", declaration)
#if os(macOS)
            let written = try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: try metadata(of: source))
            // Read as another program reads the file: by its bytes.
            let title = try XMLDocument(data: Data(written.utf8)).nodes(forXPath: "//*[local-name()='title']").first?.stringValue
            XCTAssertEqual(title, "Häfen", declaration)
#endif
        }
    }

    /// The row says what a save writes: nothing while nothing has named a
    /// series, the row's once something has, and an empty one once cleared.
    func testTheRowSaysWhichSeriesASaveWrites() throws {
        var book = Book(title: "T", format: .epub, filePath: "/nonexistent/t.epub", md5Hash: "series-row")
        var fromFile = try metadata(of: Self.epub3)
        fromFile.details = NamedDetails(series: "File Tales", number: "3")
        XCTAssertNil(book.mergingEditableEPUBMetadata(fromFile).seriesToWrite)
        book.details[.series] = "File Tales"
        XCTAssertEqual(book.mergingEditableEPUBMetadata(fromFile).seriesToWrite, EPUBSeries(name: "File Tales", number: "3"))
        book.details[.series] = ""
        XCTAssertEqual(book.mergingEditableEPUBMetadata(fromFile).seriesToWrite?.name, "")
        book.details[.series] = nil
        book.details[.seriesNumber] = "4"
        XCTAssertEqual(book.mergingEditableEPUBMetadata(fromFile).seriesToWrite, EPUBSeries(name: "File Tales", number: "4"))
    }

    // MARK: - Deep Packages (B300)

    /// A package nested as deep as `PortableXMLDocument.maximumDepth`, in its
    /// title or beside it, is read and saved by each writer; with one level
    /// more it is neither. Foundation gives an element's text, and writes a
    /// tree, by one call inside another for each level.
    func testAPackageIsReadAndSavedAsDeepAsTheLimitAndNoDeeper() throws {
        /// Each writer's save of `typed` into `source`.
        func saves(of typed: EPUBMetadata, into source: String) -> [() throws -> Data] {
            let keepingBytes = { try EPUBPackageEditor.edited(Data(source.utf8), file: "content.opf", taking: typed) }
#if os(macOS)
            return [keepingBytes, { Data(try EPUBParser.updateOPFMetadata(opfXML: source, file: "content.opf", metadata: typed).utf8) }]
#else
            return [keepingBytes]
#endif
        }
        // Where the nested elements begin, and how many elements hold them.
        for (place, levelsAround) in [("Mapmakers of Lund", 3), ("<dc:language>sv</dc:language>", 2)] {
            /// The EPUB 3 package with elements nested to `depth` after `place`.
            func nested(to depth: Int) -> String {
                let levels = depth - levelsAround
                let elements = String(repeating: "<x>", count: levels) + String(repeating: "</x>", count: levels)
                return Self.epub3.replacingOccurrences(of: place, with: place + elements)
            }
            let deepest = nested(to: PortableXMLDocument.maximumDepth)
            var typed = try metadata(of: deepest)
            XCTAssertEqual(typed.title, "Mapmakers of Lund", place)
            typed.publisher = "Harbour Press"
            for save in saves(of: typed, into: deepest) {
                XCTAssertEqual(try metadata(of: TextFileDecoder.markupText(save())).publisher, "Harbour Press", place)
            }

            let deeper = nested(to: PortableXMLDocument.maximumDepth + 1)
            XCTAssertThrowsError(try metadata(of: deeper), place) { XCTAssertEqual($0 as? PortableXMLError, .tooDeep, place) }
            for save in saves(of: typed, into: deeper) {
                XCTAssertThrowsError(try save(), place) { XCTAssertEqual($0 as? PortableXMLError, .tooDeep, place) }
            }
        }
    }

    // MARK: - The Scanner

    /// The scanner lists the elements the tree reader lists, in its order,
    /// and none from a comment, a CDATA section, or a processing instruction.
    func testTheScannerFindsTheElementsTheTreeReaderFinds() throws {
        let markup = try PackageMarkup(Array(Self.epub2.utf8))
        XCTAssertEqual(markup.elements(named: "title").count, 1)
        XCTAssertEqual(markup.elements(named: "creator").count, 2)
        XCTAssertEqual(markup.elements(named: "meta").count, 2)
        XCTAssertEqual(markup.elements(named: "item").count, 2)
        XCTAssertEqual(markup.elements.count, 17)
        let names = try EPUBParser.readingXML(Self.epub2, file: "content.opf") { document -> [String: Int] in
            let index = XMLElementIndex(document)
            return Dictionary(uniqueKeysWithValues: ["title", "creator", "meta", "item", "itemref", "package"].map { ($0, index.elements(named: $0).count) })
        }
        for (name, count) in names {
            XCTAssertEqual(markup.elements(named: name).count, count, name)
        }
    }

    /// Markup the scanner cannot follow is refused, so nothing is written.
    func testMarkupThatIsNotWellFormedIsRefused() {
        for broken in [
            "<package><metadata><title>Kiln</title></metadata>",
            "<package><metadata><title>Kiln</metadata></title></package>",
            "<package><!-- never ends <title>Kiln</title></package>",
            "<package><title>Kiln</title><![CDATA[ never ends </package>",
            "<package><title lang=en>Kiln</title></package>",
            "<package><title lang=\"en>Kiln</title></package>",
            "<package><title>Kiln</title></package",
        ] {
            XCTAssertThrowsError(try PackageMarkup(Array(broken.utf8)), broken)
        }
    }

    /// A document type declaration, with a `>` in its quoted literals, is
    /// stepped over.
    func testADocumentTypeDeclarationIsSteppedOver() throws {
        let source = "<!DOCTYPE package PUBLIC \"+//ISBN 0-9673008-1-9//DTD OEB 1.2 Package//EN\" \"http://openebook.org/dtds/oeb-1.2/oebpkg12.dtd?a>b\">\n"
            + "<package><metadata><title>Kiln</title></metadata></package>"
        let markup = try PackageMarkup(Array(source.utf8))
        XCTAssertEqual(markup.elements.count, 3)
        XCTAssertEqual(markup.elements(named: "title").count, 1)
    }

    /// What a new element is called under each set of namespaces in force.
    func testTheNameOfANewElement() {
        let dublinCore = EPUBPackageEditor.dublinCore
        XCTAssertEqual(EPUBPackageEditor.newElementName(in: ["dc": dublinCore, "": "http://www.idpf.org/2007/opf"]).prefix, "dc:")
        XCTAssertEqual(EPUBPackageEditor.newElementName(in: ["b": dublinCore, "a": dublinCore]).prefix, "a:")
        XCTAssertEqual(EPUBPackageEditor.newElementName(in: ["": dublinCore]).prefix, "")
        XCTAssertFalse(EPUBPackageEditor.newElementName(in: ["": dublinCore]).declaresDublinCore)
        XCTAssertFalse(EPUBPackageEditor.newElementName(in: ["dc": dublinCore]).declaresDublinCore)
        // A `dc` bound to something else is not Dublin Core: the new element
        // binds it for itself.
        let rebound = EPUBPackageEditor.newElementName(in: ["dc": "http://example.com/other"])
        XCTAssertEqual(rebound.prefix, "dc:")
        XCTAssertTrue(rebound.declaresDublinCore)
    }

    /// The encoding a document declares decides whether typed characters are
    /// written as themselves.
    func testWhichDocumentsDeclareUTF8() {
        func declares(_ head: String) -> Bool { EPUBPackageEditor.declaresUTF8(Array((head + "<package/>").utf8)) }
        XCTAssertTrue(declares(""))
        XCTAssertTrue(declares("<?xml version=\"1.0\"?>"))
        XCTAssertTrue(declares("<?xml version=\"1.0\" encoding=\"UTF-8\"?>"))
        XCTAssertTrue(declares("<?xml version='1.0' encoding = 'utf-8' standalone='yes'?>"))
        XCTAssertFalse(declares("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?>"))
        XCTAssertFalse(declares("<?xml version=\"1.0\" encoding=\"windows-1252\"?>"))
    }

    /// An edit that only changes how an accent is stored (decomposed to
    /// composed) plans a change and rewrites the package bytes for title,
    /// author, and series, while saving the identical spelling plans no change
    /// and returns the document untouched (B339).
    func testAccentFormOnlyEditChangesPackageBytesAndIdenticalFormDoesNot() throws {
        let composedTitle = "Caf\u{00E9}"
        let decomposedTitle = "Cafe\u{0301}"
        let composedAuthor = "Ren\u{00E9}"
        let decomposedAuthor = "Rene\u{0301}"
        let composedSeries = "S\u{00E9}rie"
        let decomposedSeries = "Se\u{0301}rie"
        let source = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                <dc:identifier id="id">urn:uuid:accent-test</dc:identifier>
                <dc:title>\(decomposedTitle)</dc:title>
                <dc:creator>\(decomposedAuthor)</dc:creator>
                <dc:language>fr</dc:language>
                <meta property="belongs-to-collection" id="series">\(decomposedSeries)</meta>
                <meta refines="#series" property="collection-type">series</meta>
                <meta name="calibre:series" content="\(decomposedSeries)"/>
              </metadata>
            </package>
            """

        var titleOnly = try metadata(of: source)
        titleOnly.title = composedTitle
        let titleChanges = try EPUBParser.readingXML(source, file: "content.opf") {
            try EPUBPackageEditor.plan(for: titleOnly, in: $0)
        }
        XCTAssertEqual(titleChanges.count, 1)
        XCTAssertEqual(titleChanges.first?.name, "title")
        XCTAssertTrue(titleChanges.first?.value.hasSameSpelling(as: composedTitle) == true)

        var allComposed = titleOnly
        allComposed.author = composedAuthor
        allComposed.seriesToWrite = EPUBSeries(name: composedSeries, number: nil)
        let originalData = Data(source.utf8)
        let writtenData = try EPUBPackageEditor.edited(originalData, file: "content.opf", taking: allComposed)
        XCTAssertNotEqual(writtenData, originalData)

        let writtenText = try XCTUnwrap(String(data: writtenData, encoding: .utf8))
        let readBack = try metadata(of: writtenText)
        XCTAssertTrue(readBack.title.hasSameSpelling(as: composedTitle))
        XCTAssertTrue(readBack.author.hasSameSpelling(as: composedAuthor))
        XCTAssertTrue(readBack.details.series.hasSameSpelling(as: composedSeries))
        XCTAssertNotNil(writtenData.range(of: Data("content=\"\(composedSeries)\"".utf8)))
        XCTAssertNil(writtenData.range(of: Data("content=\"\(decomposedSeries)\"".utf8)))

        let unchangedChanges = try EPUBParser.readingXML(writtenText, file: "content.opf") {
            try EPUBPackageEditor.plan(for: allComposed, in: $0)
        }
        XCTAssertTrue(unchangedChanges.isEmpty)
        XCTAssertEqual(try EPUBPackageEditor.edited(writtenData, file: "content.opf", taking: allComposed), writtenData)
    }
}

// MARK: - Package Shapes

/// The package documents a save is tried on, one for each way a real package
/// names its elements crossed with the ways it holds a title, an author, a
/// publisher, and a date, and the edits tried on each
/// (`testEveryShapeOfPackageTakesEveryEditAsTheMacsWriterDoes`).
enum PackageShapes {
    /// One package document.
    struct Shape: Sendable {
        /// What it is made of, for a failure's message.
        let name: String
        /// The document.
        let source: String
    }

    /// One edit of a package's metadata. Its change captures nothing, so
    /// the list of edits can be shared.
    struct Edit: Sendable {
        let name: String
        let change: @Sendable (inout EPUBMetadata) -> Void
    }

    /// One way a package holds a field: its name for a failure's message,
    /// and the lines it puts in the metadata.
    private typealias Way = (name: String, lines: [String])

    /// How a package names its elements.
    private struct Style: Sendable {
        let name: String
        /// The prefix of a Dublin Core element, with its colon, or none.
        let dc: String
        /// The prefix of a package element, with its colon, or none.
        let opf: String
        /// The attribute that names a creator's role.
        let role: String
        let packageStart: String
        let metadataStart: String
        let metadataEnd: String
        let packageEnd: String
    }

    private static let dublinCore = EPUBPackageEditor.dublinCore
    private static let packageNamespace = "http://www.idpf.org/2007/opf"

    /// The package's namespace as the default with `dc:`; every element
    /// prefixed; Dublin Core as the default inside the metadata; no
    /// namespaces at all; OEB 1.2's `dc-metadata`, which alone binds `dc:`;
    /// and a prefix of the package's own for Dublin Core.
    private static let styles: [Style] = [
        Style(
            name: "default package namespace", dc: "dc:", opf: "", role: "opf:role",
            packageStart: "<package xmlns=\"\(packageNamespace)\" version=\"2.0\">",
            metadataStart: "<metadata xmlns:dc=\"\(dublinCore)\" xmlns:opf=\"\(packageNamespace)\">",
            metadataEnd: "</metadata>", packageEnd: "</package>"
        ),
        Style(
            name: "every element prefixed", dc: "dc:", opf: "opf:", role: "opf:role",
            packageStart: "<opf:package xmlns:opf=\"\(packageNamespace)\" version=\"3.0\">",
            metadataStart: "<opf:metadata xmlns:dc=\"\(dublinCore)\">", metadataEnd: "</opf:metadata>", packageEnd: "</opf:package>"
        ),
        Style(
            name: "Dublin Core as the default", dc: "", opf: "opf:", role: "opf:role",
            packageStart: "<opf:package xmlns:opf=\"\(packageNamespace)\" version=\"2.0\">",
            metadataStart: "<opf:metadata xmlns=\"\(dublinCore)\">", metadataEnd: "</opf:metadata>", packageEnd: "</opf:package>"
        ),
        Style(
            name: "no namespaces", dc: "", opf: "", role: "role",
            packageStart: "<package version=\"2.0\">",
            metadataStart: "<metadata>", metadataEnd: "</metadata>", packageEnd: "</package>"
        ),
        Style(
            name: "OEB dc-metadata", dc: "dc:", opf: "", role: "role",
            packageStart: "<package version=\"1.2\">",
            metadataStart: "<metadata>\n  <dc-metadata xmlns:dc=\"\(dublinCore)\">",
            metadataEnd: "  </dc-metadata>\n  <x-metadata>\n    <meta name=\"price\" content=\"0\"/>\n  </x-metadata>\n</metadata>",
            packageEnd: "</package>"
        ),
        Style(
            name: "a prefix of its own", dc: "dcx:", opf: "", role: "opf:role",
            packageStart: "<package xmlns=\"\(packageNamespace)\" xmlns:opf=\"\(packageNamespace)\" xmlns:dcx=\"\(dublinCore)\" version=\"3.0\">",
            metadataStart: "<metadata>", metadataEnd: "</metadata>", packageEnd: "</package>"
        ),
    ]

    /// The ways a package holds its title.
    private static func titles(_ style: Style) -> [Way] {
        let title = "\(style.dc)title"
        return [
            ("a title", ["<\(title)>Kiln &amp; Ash</\(title)>"]),
            ("no title", []),
            ("two titles", ["<\(title) id=\"t1\">Kiln</\(title)>", "<\(title) id=\"t2\">A Second Title</\(title)>"]),
            ("a title in CDATA", ["<\(title)><![CDATA[Kiln <one> & two]]></\(title)>"]),
            ("a title with space around it", ["<\(title)>  Kiln  </\(title)>"]),
            ("an empty title tag", ["<\(title)/>"]),
        ]
    }

    /// How many of the ways a package names its author, the first ones of
    /// `creators(_:)`, have no `creator` element that names anyone.
    private static let waysNoCreatorNamesTheAuthor = 5

    /// The ways a package names its author, or names none: first those in
    /// which no `creator` names anyone, then those in which one does.
    private static func creators(_ style: Style) -> [Way] {
        let creator = "\(style.dc)creator"
        let contributor = "\(style.dc)contributor"
        let meta = "\(style.opf)meta"
        return [
            ("no creator", []),
            ("a creator that is the placeholder", ["<\(creator)>Unknown</\(creator)>"]),
            ("an empty creator and a meta naming the author", [
                "<\(creator)/>", "<\(meta) property=\"dcterms:creator\">Meta Author</\(meta)>",
            ]),
            ("only a meta naming the author", ["<\(meta) property=\"dcterms:creator\">Meta Author</\(meta)>"]),
            ("only a contributor with the author role", ["<\(contributor) \(style.role)=\"aut\">Contributing Author</\(contributor)>"]),
            ("one creator", ["<\(creator)>Dagny Holt</\(creator)>"]),
            ("an illustrator, then the author by role", [
                "<\(creator) \(style.role)=\"ill\">Ngozi Okafor</\(creator)>",
                "<\(creator) \(style.role)=\"aut\" file-as=\"Holt, Dagny\">Dagny Holt</\(creator)>",
            ]),
            ("a translator, then the author by a refining meta", [
                "<\(creator) id=\"c1\">Ines Varga</\(creator)>",
                "<\(meta) refines=\"#c1\" property=\"role\">trl</\(meta)>",
                "<\(creator) id=\"c2\">Dagny Holt</\(creator)>",
                "<\(meta) refines=\"#c2\" property=\"role\">aut</\(meta)>",
                "<\(meta) refines=\"#c2\" property=\"file-as\">Holt, Dagny</\(meta)>",
            ]),
            ("two creators without roles", ["<\(creator)>First One</\(creator)>", "<\(creator)>Second One</\(creator)>"]),
            ("the placeholder, then a named creator", ["<\(creator)>Unknown</\(creator)>", "<\(creator)>Dagny Holt</\(creator)>"]),
        ]
    }

    /// The ways a package holds its publisher.
    private static func publishers(_ style: Style) -> [Way] {
        let publisher = "\(style.dc)publisher"
        return [
            ("no publisher", []),
            ("a publisher", ["<\(publisher)>Fen &amp; Co</\(publisher)>"]),
            ("an empty publisher tag", ["<\(publisher) />"]),
        ]
    }

    /// The ways a package holds its date.
    private static func dates(_ style: Style) -> [Way] {
        let date = "\(style.dc)date"
        return [
            ("no date", []),
            ("a date", ["<\(date)>1998-04-02</\(date)>"]),
            ("two dates", ["<\(date) event=\"creation\">1990</\(date)>", "<\(date) event=\"publication\">1998</\(date)>"]),
        ]
    }

    /// The package document of `style` holding `lines` in its metadata, laid
    /// out in lines, or on one line when `onOneLine`.
    private static func document(_ style: Style, _ lines: [String], onOneLine: Bool) -> String {
        var all = ["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", style.packageStart, style.metadataStart]
        all += lines.map { "    " + $0 }
        all += ["    <!-- the last thing in the metadata -->", style.metadataEnd]
        all += ["<manifest><item id=\"a\" href=\"a.xhtml\"/></manifest>", style.packageEnd]
        let laidOut = all.joined(separator: "\n") + "\n"
        guard onOneLine else { return laidOut }
        return laidOut.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined()
    }

    /// Every shape: each style with each way of naming the author, the
    /// title, publisher, and date taking their ways in turn; and each style
    /// with each way of holding a title, a publisher, and a date, around one
    /// creator that names the author. Every third shape is on one line.
    static let all: [Shape] = {
        var shapes: [Shape] = []
        for style in styles {
            let titles = titles(style), creators = creators(style), publishers = publishers(style), dates = dates(style)
            /// Adds the shape made of one way of each.
            func add(_ title: Int, _ creator: Int, _ publisher: Int, _ date: Int) {
                let parts = [titles[title], creators[creator], publishers[publisher], dates[date]]
                shapes.append(Shape(
                    name: "\(style.name): " + parts.map(\.name).joined(separator: ", "),
                    source: document(style, parts.flatMap(\.lines), onOneLine: shapes.count % 3 == 2)
                ))
            }
            for creator in creators.indices {
                add(creator % titles.count, creator, creator % publishers.count, (creator / 2) % dates.count)
            }
            for title in titles.indices {
                for publisher in publishers.indices {
                    for date in dates.indices {
                        add(title, waysNoCreatorNamesTheAuthor, publisher, date)
                    }
                }
            }
        }
        return shapes
    }()

    /// The name of the edit that changes nothing.
    static let unchanged = "unchanged"

    /// The edits: none, each field alone, all four, all four cleared, and
    /// the author made the placeholder.
    static let edits: [Edit] = [
        Edit(name: unchanged) { _ in },
        Edit(name: "title") { $0.title = "T & <x> \"q\" 'a' \u{1F3FA}" },
        Edit(name: "author") { $0.author = "N\u{E9}w Author" },
        Edit(name: "publisher") { $0.publisher = "P & Co" },
        Edit(name: "date") { $0.publicationDate = "2001" },
        Edit(name: "all four") {
            $0.title = "All"
            $0.author = "Every One"
            $0.publisher = "Pub"
            $0.publicationDate = "1999-01"
        },
        Edit(name: "all four cleared") {
            $0.title = ""
            $0.author = ""
            $0.publisher = ""
            $0.publicationDate = ""
        },
        Edit(name: "author made the placeholder") { $0.author = AuthorPlaceholder.unknownAuthor },
    ]

    /// Every field the app reads from a package, in one order.
    static func fields(of metadata: EPUBMetadata) -> [String] {
        [
            metadata.title, metadata.author, metadata.publisher, metadata.publicationDate,
            metadata.isbn, metadata.language, metadata.identifier, metadata.epubVersion,
        ]
    }

#if os(macOS)
    /// Every node Foundation's `XMLDocument` reads from `xml`, in document
    /// order, one line each: an element by its name, attributes, namespace
    /// declarations, and namespace; any other node by its kind and text.
    /// The white space between elements is left out unless
    /// `keepingWhiteSpace`.
    static func nodes(of xml: String, keepingWhiteSpace: Bool = false) throws -> [String] {
        var options: Foundation.XMLNode.Options = [.nodeLoadExternalEntitiesNever]
        if keepingWhiteSpace { options.insert(.nodePreserveWhitespace) }
        let document = try Foundation.XMLDocument(xmlString: xml, options: options)
        var lines: [String] = []
        // The nodes still to visit, last first, so they come off in order.
        var stack: [Foundation.XMLNode] = (document.children ?? []).reversed()
        while let node = stack.popLast() {
            if let element = node as? Foundation.XMLElement {
                let attributes = (element.attributes ?? []).map { "\($0.name ?? "")=\($0.stringValue ?? "")" }.sorted()
                let declared = (element.namespaces ?? []).map { "xmlns:\($0.name ?? "")=\($0.stringValue ?? "")" }.sorted()
                lines.append("<\(element.name ?? "") \((attributes + declared).joined(separator: " "))> in \(element.uri ?? "no namespace")")
                stack += (element.children ?? []).reversed()
            } else {
                let text = node.stringValue ?? ""
                if !keepingWhiteSpace, node.kind == .text, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                lines.append("\(node.kind.rawValue): \(text)")
            }
        }
        return lines
    }
#endif
}
