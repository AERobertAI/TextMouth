import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

/// Which name a package document gives a book's author
/// (`EPUBParser.authorName(in:)`): read for the direct reader and the text
/// cache by `parseOPF`, and for imports and Book Settings by `readMetadata`,
/// which every test here asks together.
final class EPUBAuthorNameTests: XCTestCase {

    func testACreatorNamesTheAuthor() throws {
        XCTAssertEqual(try author(metadata: "<dc:creator>Wilhelmina Achterberg</dc:creator>"), "Wilhelmina Achterberg")
    }

    /// A real archive, read for the text cache and for import, must keep
    /// the complete list as well as the familiar first name (B390).
    func testThirteenCreatorsSurviveBothReadingsAndImport() throws {
        let names = (1...13).map { "Author \($0), A." }
        let credits = names.map { "<dc:creator>\($0)</dc:creator>" }.joined()
        let file = try writtenEPUB(opf: package(metadata: "<dc:title>Contributions</dc:title>" + credits))
        let direct = try EPUBParser.prepareBook(url: file)
        let read = try EPUBParser.readMetadata(url: file)
        let imported = ImportedFileMetadata.read(from: file, format: .epub)
        XCTAssertEqual(direct.author, names.first)
        XCTAssertEqual(direct.authors, names)
        XCTAssertEqual(read.author, names.first)
        XCTAssertEqual(read.details.authors, names)
        XCTAssertEqual(imported.author, names.first)
        XCTAssertEqual(imported.details.authors, names)
    }

    /// The name is read without the line breaks and indentation a
    /// pretty-printed package puts around it.
    func testTheNameIsReadWithoutTheSpaceAroundIt() throws {
        let metadata = "<dc:creator>\n          Wilhelmina Achterberg\n        </dc:creator>"
        XCTAssertEqual(try author(metadata: metadata), "Wilhelmina Achterberg")
    }

    /// An EPUB 2 package listing its illustrator before its author names the
    /// author: the creator with the role `aut`.
    func testTheCreatorWithTheAuthorRoleIsPreferredToAnEarlierOne() throws {
        let metadata = """
        <dc:creator opf:role="ill">Pieter Vandenbroucke</dc:creator>
        <dc:creator opf:role="aut">Wilhelmina Achterberg</dc:creator>
        """
        XCTAssertEqual(try author(metadata: metadata), "Wilhelmina Achterberg")
    }

    /// An EPUB 3 package gives a creator its role in a meta element refining it.
    func testARoleRefiningACreatorCountsAsItsRole() throws {
        let metadata = """
        <dc:creator id="ill">Pieter Vandenbroucke</dc:creator>
        <meta refines="#ill" property="role" scheme="marc:relators">ill</meta>
        <dc:creator id="aut">Wilhelmina Achterberg</dc:creator>
        <meta refines="#aut" property="role" scheme="marc:relators">aut</meta>
        """
        XCTAssertEqual(try author(metadata: metadata), "Wilhelmina Achterberg")
    }

    /// Without any author role, the first creator naming anyone is the
    /// author, as it always was; one holding only spaces names no one.
    func testWithoutAnAuthorRoleTheFirstNamedCreatorIsTheAuthor() throws {
        let metadata = """
        <dc:creator opf:role="edt">   </dc:creator>
        <dc:creator opf:role="edt">Gardner Dozois</dc:creator>
        """
        XCTAssertEqual(try author(metadata: metadata), "Gardner Dozois")
    }

    /// A package with no `dc:creator` names the author in a
    /// `dcterms:creator` meta element, the generic EPUB 3.0 form some
    /// converters write, which listed a fifth of the user's library under
    /// an unknown author.
    func testADCTermsCreatorMetaNamesTheAuthorWhenNoCreatorElementDoes() throws {
        let metadata = """
        <dc:title>Century Rain</dc:title>
        <meta property="dcterms:creator">Alastair Reynolds</meta>
        <meta property="dcterms:modified">2022-03-19T06:29:56Z</meta>
        """
        XCTAssertEqual(try author(metadata: metadata), "Alastair Reynolds")
    }

    /// A creator holding only the placeholder, as calibre writes for a book
    /// with no author, names no one, so the next place is read.
    func testACreatorHoldingThePlaceholderNamesNoOne() throws {
        let metadata = """
        <dc:creator opf:role="aut">Unknown</dc:creator>
        <meta property="dcterms:creator">Alastair Reynolds</meta>
        """
        XCTAssertEqual(try author(metadata: metadata), "Alastair Reynolds")
    }

    /// A contributor with the author role names the author when nothing
    /// else does; one with another role, such as calibre's book producer,
    /// never does, and one with the author role but no name is passed over.
    func testAContributorWithTheAuthorRoleNamesTheAuthorLast() throws {
        let metadata = """
        <dc:contributor opf:role="bkp">calibre (5.36.0) [http://calibre-ebook.com]</dc:contributor>
        <dc:contributor opf:role="aut"> </dc:contributor>
        <dc:contributor opf:role="aut">Russell Hoban</dc:contributor>
        """
        XCTAssertEqual(try author(metadata: metadata), "Russell Hoban")
        let producerOnly = "<dc:contributor opf:role=\"bkp\">calibre (5.36.0) [http://calibre-ebook.com]</dc:contributor>"
        XCTAssertNil(try author(metadata: producerOnly))
    }

    /// A package naming no author gives the reader the placeholder and an
    /// import an empty author, which the import lists under the placeholder.
    func testAPackageNamingNoAuthorGivesEachReaderItsFallback() throws {
        let opf = package(metadata: "<dc:title>Quick Start</dc:title>")

        XCTAssertEqual(try EPUBParser.parseOPF(opf).author, Book.unknownAuthor)
        XCTAssertEqual(try EPUBParser.readMetadata(url: try writtenEPUB(opf: opf)).author, "")
        let imported = ImportedFileMetadata.read(from: try writtenEPUB(opf: opf), format: .epub)
        XCTAssertEqual(imported.author, Book.unknownAuthor)
    }

    // MARK: - Writing an Edited Author

    /// A name held in a meta is edited there, and both readers see it.
    func testSavingAnAuthorNamedByAMetaEditsThatMeta() throws {
        let metadata = "<dc:title>Century Rain</dc:title><meta property=\"dcterms:creator\">Alastair Reynolds</meta>"
        let file = try writtenEPUB(opf: package(metadata: metadata))
        var edited = try EPUBParser.readMetadata(url: file)
        edited.author = "A. Reynolds"

        _ = try EPUBParser.writeMetadata(edited, to: file)

        XCTAssertEqual(try EPUBParser.readMetadata(url: file).author, "A. Reynolds")
        XCTAssertTrue(try packageDocument(of: file).contains(">A. Reynolds</meta>"))
        XCTAssertEqual(try EPUBParser.parseOPF(try packageDocument(of: file)).author, "A. Reynolds")
    }

    /// An earlier illustrator must neither take the first author's place
    /// nor block a safe change to that author's name (B400).
    func testUnqualifiedAuthorsBeforeAndAfterEditingWithAnIllustratorFirst() throws {
        let metadata = """
        <dc:creator opf:role="ill">Pieter Vandenbroucke</dc:creator>
        <dc:creator>Wilhelmina Achterberg</dc:creator>
        <dc:creator>Pilar Solís</dc:creator>
        """
        let file = try writtenEPUB(opf: package(metadata: metadata))
        var edited = try EPUBParser.readMetadata(url: file)
        XCTAssertEqual(edited.details.authors, ["Wilhelmina Achterberg", "Pilar Solís"])
        edited.author = "W. Achterberg"
        _ = try EPUBParser.writeMetadata(edited, to: file)
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).details.authors, ["W. Achterberg", "Pilar Solís"])
        XCTAssertTrue(try packageDocument(of: file).contains(">Pieter Vandenbroucke<"))
    }

    /// Both alternate author sources outrank an illustrator, even after
    /// the user explicitly clears the last author in the file (B402).
    func testAuthorOutsideCreatorsOutranksIllustrator() throws {
        for source in [
            "<meta property=\"dcterms:creator\">Pilar Solís</meta>",
            "<dc:contributor opf:role=\"aut\">Pilar Solís</dc:contributor>"
        ] {
            let metadata = "<dc:creator opf:role=\"ill\">Koh, Lin</dc:creator>" + source
            let file = try writtenEPUB(opf: package(metadata: metadata))
            var edited = try EPUBParser.readMetadata(url: file)
            XCTAssertEqual(edited.author, "Pilar Solís")
            edited.author = Book.unknownAuthor
            _ = try EPUBParser.writeMetadata(edited, to: file)
            XCTAssertEqual(try EPUBParser.readMetadata(url: file).author, "")
            XCTAssertTrue(try packageDocument(of: file).contains(">Koh, Lin<"))
        }
    }

    /// An author saved into a package listing its illustrator first goes
    /// into the creator with the author role; the illustrator keeps its name.
    func testSavingAnAuthorWritesIntoTheCreatorWithTheAuthorRole() throws {
        let metadata = """
        <dc:creator opf:role="ill">Pieter Vandenbroucke</dc:creator>
        <dc:creator opf:role="aut">Wilhelmina Achterberg</dc:creator>
        """
        let file = try writtenEPUB(opf: package(metadata: metadata))
        var edited = try EPUBParser.readMetadata(url: file)
        edited.author = "W. Achterberg"

        _ = try EPUBParser.writeMetadata(edited, to: file)

        let document = try packageDocument(of: file)
        XCTAssertTrue(document.contains(">Pieter Vandenbroucke<"), "the illustrator was renamed")
        XCTAssertTrue(document.contains(">W. Achterberg<"))
        XCTAssertFalse(document.contains(">Wilhelmina Achterberg<"))
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).author, "W. Achterberg")
    }

    /// Saving the placeholder into a package without a creator adds no
    /// element: the package still names no one.
    func testSavingThePlaceholderIntoAPackageWithoutACreatorAddsNone() throws {
        let file = try writtenEPUB(opf: package(metadata: "<dc:title>Quick Start</dc:title>"))
        var edited = try EPUBParser.readMetadata(url: file)
        edited.author = Book.unknownAuthor

        _ = try EPUBParser.writeMetadata(edited, to: file)

        XCTAssertFalse(try packageDocument(of: file).contains("creator"))
        XCTAssertEqual(try EPUBParser.readMetadata(url: file).author, "")
    }

    // MARK: - Fixtures

    /// The package document of the EPUB at `file`, as written there.
    private func packageDocument(of file: URL) throws -> String {
        let archive = try Archive(url: file, accessMode: .read)
        return try EPUBParser.extractString(archive: archive, path: "OEBPS/package.opf")
    }

    /// The author both `parseOPF` and `readMetadata` read from a package
    /// whose metadata element holds `metadata`, or nil when it names no
    /// one; the two must agree.
    private func author(metadata: String) throws -> String? {
        let opf = package(metadata: metadata)
        let direct = try EPUBParser.parseOPF(opf).author
        let read = try EPUBParser.readMetadata(url: try writtenEPUB(opf: opf)).author
        let named: String? = direct == Book.unknownAuthor ? nil : direct
        XCTAssertEqual(read, named ?? "", "readMetadata and parseOPF read different authors")
        return named
    }

    /// A package document whose metadata element holds `metadata` beside
    /// the identifier, with one chapter in its reading order.
    private func package(metadata: String) -> String {
        TextPipelineFixtures.packageDocument(metadata: metadata)
    }

    /// An EPUB file holding `opf` as its package document and one short
    /// chapter, in a folder removed when the test ends.
    private func writtenEPUB(opf: String) throws -> URL {
        try TextPipelineFixtures.writeEPUB(TextPipelineFixtures.minimalEPUB(packageDocument: opf), named: "author.epub", for: self)
    }
}
