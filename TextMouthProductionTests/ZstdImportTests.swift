#if os(macOS)
import XCTest
@testable import TextMouth

/// Zstandard in the app (FMT62): the decoder's refusals in words, and
/// Zstandard files on the paths tar archives and compressed files take.
final class ZstdImportTests: XCTestCase {

    // MARK: - Words

    func testEveryRefusalHasASentenceAndALogLineWithoutNames() {
        let refusals: [ZstdError] = [
            .notZstandard, .damaged(.offset), .damaged(.trailingData), .truncated, .checksumMismatch,
            .needsDictionary, .oldFormat, .tooLarge(.window), .tooLarge(.output)
        ]
        for refusal in refusals {
            XCTAssertFalse((refusal.errorDescription ?? "").isEmpty, "\(refusal)")
            XCTAssertTrue(refusal.logDescription.hasPrefix("Zstandard stream: "), "\(refusal)")
        }
        // Damage and size say what a compressed file's refusals say.
        XCTAssertEqual(ZstdError.checksumMismatch.errorDescription, TarWording.compressedDamaged)
        XCTAssertEqual(ZstdError.truncated.errorDescription, "The compressed file is damaged or incomplete.")
        XCTAssertEqual(ZstdError.tooLarge(.window).errorDescription, "The file is too large for TextMouth to open.")
        // What only Zstandard refuses has its own sentences.
        XCTAssertEqual(ZstdError.needsDictionary.errorDescription, "The file needs a Zstandard dictionary, which TextMouth doesn't have.")
        XCTAssertEqual(
            ZstdError.oldFormat.errorDescription, "The file is compressed with an early version of Zstandard, which TextMouth can't read.")
    }
}
#endif
