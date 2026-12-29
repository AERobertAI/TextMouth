import XCTest
import TextMouthBase

/// `firstResult(_:)`, the search that asks about each element once.
final class FirstResultTests: XCTestCase {
    /// An answer that is there once only, as about a file deleted right after the look at it, is the result. The lazy way
    /// asked again for it, and the missing second answer stopped the app.
    func testAnAnswerThatIsThereOnlyOnceIsTheResult() {
        var kept = ["b": 2, "c": 3]
        var asked: [String] = []
        let found = ["a", "b", "c"].firstResult { name in
            asked.append(name)
            return kept.removeValue(forKey: name)
        }
        XCTAssertEqual(found, 2)
        XCTAssertEqual(asked, ["a", "b"])
    }

    /// Without an answer there is no result, and each element was asked about once.
    func testNoAnswerIsNoResult() {
        var asked = 0
        let found: Int? = (1...4).firstResult { _ in
            asked += 1
            return nil
        }
        XCTAssertNil(found)
        XCTAssertEqual(asked, 4)
        XCTAssertNil([Int]().firstResult { $0 })
    }

    /// A search that calls itself, as for a view in a window, visits each level once, however deep it goes.
    func testASearchThatCallsItselfVisitsEachLevelOnce() {
        var visits = 0
        func search(_ level: Int) -> Int? {
            visits += 1
            return level == 24 ? level : [level + 1].firstResult(search)
        }
        XCTAssertEqual(search(0), 24)
        XCTAssertEqual(visits, 25)
    }

    /// An error of the question ends the search.
    func testAnErrorEndsTheSearch() {
        XCTAssertThrowsError(try [1, 2].firstResult { _ -> Int? in throw CancellationError() })
    }
}
