import XCTest
@testable import TextMouth

/// What an unpacked book is (FR79): the folder an EPUB, a Word, PowerPoint,
/// or Excel file, or an OpenDocument file unzips to, told by its marker
/// files and never by its name (`PublicationFolder`), and how
/// `BookFormat.detect(from:)` answers for such a folder.
final class PublicationFolderTests: XCTestCase {
    private typealias Fixtures = PublicationFolderFixtures

    /// Where this test's folders are written, outside the library.
    private var sources: URL!

    override func setUpWithError() throws {
        sources = try makeSandboxDirectory("publication-folders")
    }

    // MARK: - The Old Mistake

    /// An unzipped EPUB whose package document sits at its top is an EPUB.
    /// It was taken for a DAISY 3 book, since a package document is a DAISY
    /// book's entry file (`DAISYParser.isDAISYDirectory`), and so imported
    /// as one and read by the wrong reader.
    func testAnEPUBFolderWithItsPackageDocumentAtTheTopIsNotADAISYBook() throws {
        let folder = try DAISYPackageFixtures.writeFolder(Fixtures.epub(packageAtTop: true), named: "Tidal Almanac", in: sources)

        XCTAssertEqual(BookFormat.detect(from: folder), .epub)
    }
}
