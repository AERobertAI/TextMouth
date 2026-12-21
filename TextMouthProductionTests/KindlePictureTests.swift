import XCTest
@testable import TextMouthParsers

/// The pictures of a Kindle book in the KF8 format (DR22): how the book's markup names one, and the record of the file that
/// holds it.
final class KindlePictureTests: XCTestCase {
    /// The reference that `source` makes, which a test needs to be one.
    private func reference(_ source: String) throws -> KindlePictures.Reference {
        try XCTUnwrap(KindlePictures.Reference(source), source)
    }

    /// The pictures of the book whose file is `bytes`.
    private func pictures(of bytes: [UInt8]) throws -> KindlePictures {
        try KindlePictures(data: Data(bytes), file: OwnAudioBytes(bytes))
    }

    /// A number is in base 32 and counts from 1, and it makes a name for the picture, with its type when the markup says it.
    /// An SVG picture is a part of the book's text, so it has a name and no number among the resources.
    func testASourceNamesAPictureByItsNumber() throws {
        for (source, number, name) in [
            ("kindle:embed:0001?mime=image/jpeg", 1, "0001.jpeg"), ("kindle:embed:000A?mime=image/png", 10, "000A.png"),
            ("kindle:embed:0010", 32, "0010"), ("KINDLE:Embed:001v?mime=image/svg+xml", 63, "001v.svg"),
            ("kindle:embed:0002?mime=", 2, "0002"), ("kindle:flow:0003?mime=image/svg+xml", nil, "0003.svg"),
        ] as [(String, Int?, String)] {
            let made = try reference(source)
            XCTAssertEqual(made.number, number, source)
            XCTAssertEqual(made.name, name, source)
        }
        for source in [
            "", "kindle:embed:", "kindle:embed:?mime=image/png", "kindle:embed:0000", "kindle:embed:00W1", "kindle:embed:-001",
            "kindle:embed:0001000100010001", "kindle:flow:0002?mime=text/css", "kindle:flow:0002", "kindle:pos:fid:0001:off:0",
            "images/0001.png", "https://example.org/1.png",
        ] {
            XCTAssertNil(KindlePictures.Reference(source), source)
        }
    }

    /// A picture is the record as many places after the first resource as its number says, whatever the records between
    /// hold; a number past the file's end, and a book without resources, give none.
    func testAPictureIsARecordOfTheFile() throws {
        var fixture = KF8Fixture(body: "<p>Words.</p>")
        XCTAssertNil(try pictures(of: fixture.data()).bytes(of: reference("kindle:embed:0001")))

        fixture.resources = [Array("first".utf8), Array("FONT".utf8), Array("third".utf8)]
        let found = try pictures(of: fixture.data())
        XCTAssertEqual(found.bytes(of: try reference("kindle:embed:0001?mime=image/png")), Data("first".utf8))
        XCTAssertEqual(found.bytes(of: try reference("kindle:embed:0003?mime=image/gif")), Data("third".utf8))
        XCTAssertNil(found.bytes(of: try reference("kindle:embed:0004?mime=image/gif")))
        XCTAssertNil(found.bytes(of: try reference("kindle:embed:VVVVVVVV")))
        XCTAssertNil(found.bytes(of: try reference("kindle:flow:0001?mime=image/svg+xml")), "a part of the text, not a record")
    }

    /// A hybrid file's KF8 half names the pictures the MOBI 6 half holds.
    func testAHybridsPicturesAreCountedFromItsFirstHeader() throws {
        var mobi6 = MOBIFixture()
        mobi6.resources = [Array("shared".utf8)]
        let found = try pictures(of: KF8Fixture(body: "<p>Words.</p>").hybrid(mobi6: mobi6))

        XCTAssertEqual(found.bytes(of: try reference("kindle:embed:0001?mime=image/png")), Data("shared".utf8))
    }

    /// A book whose file is cut short once it is open, as one on a server or another disk may be, gives nothing for the
    /// picture that went, and what is left of it still reads. Were the pictures read from the mapped file, one that went
    /// would end the app. (Here the file still ends in the same page of memory, so that mistake would fail this test, not
    /// end it.)
    func testAFileCutShortWhileItIsOpenGivesNoPicture() throws {
        var fixture = KF8Fixture(body: "<p>Words.</p>")
        fixture.resources = [Array("first".utf8), Array("second".utf8)]
        let bytes = Data(fixture.data())
        let url = try makeSandboxDirectory("Kindle Cut Short").appendingPathComponent("book.azw3")
        try bytes.write(to: url)
        let found = try KindlePictures(url: url)
        let second = try reference("kindle:embed:0002?mime=image/png")
        XCTAssertEqual(found.bytes(of: second), Data("second".utf8))

        let end = try XCTUnwrap(bytes.range(of: Data("second".utf8))).lowerBound + 1
        try FileHandle(forWritingTo: url).truncate(atOffset: UInt64(end))

        XCTAssertNil(found.bytes(of: second))
        XCTAssertEqual(found.bytes(of: try reference("kindle:embed:0001?mime=image/png")), Data("first".utf8))
    }

    /// A protected book gives nothing, and neither does a file that is no Kindle book.
    func testAProtectedOrDamagedFileIsRefused() {
        var fixture = KF8Fixture(body: "<p>Words.</p>")
        fixture.resources = [Array("first".utf8)]
        fixture.encryption = 2
        XCTAssertThrowsError(try pictures(of: fixture.data())) { XCTAssertEqual($0 as? MOBIError, .copyProtected) }
        fixture.encryption = 0
        fixture.drmOffset = 40
        XCTAssertThrowsError(try pictures(of: fixture.data())) { XCTAssertEqual($0 as? MOBIError, .copyProtected) }
        XCTAssertThrowsError(try pictures(of: Array("no book".utf8)))
    }
}
