import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Cancel must reach the import as ImportCancelled, the one error the library
/// dismisses quietly. Exercise each reader before a later check can hide a miss.
final class PackageImportCancellationTests: XCTestCase {
    /// Run a fresh read with Cancel already pressed. Report both a swallowed
    /// cancellation and a cancellation mistaken for damage at the calling line.
    private func assertCancelled<Value>(
        _ read: () throws -> Value, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertThrowsError(try read(), file: file, line: line) { error in
                XCTAssertTrue(error is ImportCancelled, "Expected ImportCancelled, got \(error)", file: file, line: line)
            }
        }
    }

    /// A part that crosses the parser's 1,024 starts but stays below the
    /// guard's 4,096. Even elements a reader ignores have to count.
    private func parserPart(root: String) throws -> Data {
        let children = String(repeating: "<extra/>", count: 1_024)
        let part = Data("<\(root)>\(children)</\(root)>".utf8)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        try ImportCancellation.$current.withValue(cancellation) {
            XCTAssertNil(try XMLInputGuard.problem(throwingWhenCancelled: part), "The guard must let the parser run")
        }
        return part
    }

    /// Each Word part gets its own parser. Calling each directly avoids the
    /// checks between parts in the full conversion.
    func testEveryWordPartHearsCancelDuringParsing() throws {
        let part = try parserPart(root: "part")
        try assertCancelled { try DOCXStylesParser(data: part, file: DOCXParser.Part.styles).parse() }
        try assertCancelled { try DOCXFontTableParser(data: part, file: DOCXParser.Part.fontTable).parse() }
        try assertCancelled { try DOCXNumberingParser(data: part, file: DOCXParser.Part.numbering).parse() }
        try assertCancelled { try DOCXRelationshipsParser(data: part, file: DOCXParser.Part.documentRelationships).parse() }
        try assertCancelled { try DOCXMetadataParser(data: part, file: DOCXParser.Part.coreProperties).parse() }
    }

    /// A damaged description is optional. A cancelled description ends the
    /// import, whether the guard or the parser is the first to notice.
    func testComicInfoPreservesCancelFromBothGuardAndParser() throws {
        let small = try parserPart(root: "ComicInfo")
        let large = Data(("<ComicInfo>" + String(repeating: "<extra/>", count: 4_096) + "</ComicInfo>").utf8)
        XCTAssertNotNil(try PageImageComicInfo(data: small))
        XCTAssertNil(try PageImageComicInfo(data: Data("<ComicInfo>".utf8)))
        try assertCancelled { try PageImageComicInfo(data: small) }
        try assertCancelled { try XMLInputGuard.problem(throwingWhenCancelled: large) }
        try assertCancelled { try PageImageComicInfo(data: large) }
    }

    /// Only counting both starts and ends reaches DTBook's 256 events here.
    /// The text before Cancel must not be offered as a partial conversion.
    func testDTBookStillChecksEvery256Events() throws {
        let body = String(repeating: "<p>Schedule</p>", count: 128)
        let data = Data("<dtbook>\(body)</dtbook>".utf8)
        try assertCancelled { try DTBookToMarkdownConverter(data: data, file: "book.xml").convert() }
    }
}
