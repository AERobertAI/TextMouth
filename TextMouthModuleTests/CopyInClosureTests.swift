import XCTest

/// A change to a copy inside a closure leaves the original as it was, in the build that these tests run on.
///
/// A Debug build always does so. A release candidate's didn't (B374): a step of Swift's optimizer took the copy's own
/// hold on its storage away, and Scripts/size_settings.py now leaves that step out of every Release build.
final class CopyInClosureTests: XCTestCase {
    func testAChangeToACopyInAClosureLeavesTheOriginalAsItWas() async {
        // The compiler can't foresee how many words this process was started with.
        let wrong = await CopyInClosureWays.wrong(with: ProcessInfo.processInfo.arguments.count)
        XCTAssertEqual(wrong, [], "the original changed with its copy, or the copy didn't change")
    }
}
