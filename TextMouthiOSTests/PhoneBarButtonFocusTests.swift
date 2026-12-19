import UIKit
import XCTest
@testable import TextMouth

/// `PhoneBarButtonFocus`, VoiceOver's way back to a button of the Library's bottom bar once the sheet it opened has
/// closed, over the bar the app itself draws: the test host is the app, whose window shows the top of the Library.
///
/// Where VoiceOver lands is heard only with VoiceOver on, by a run sent by hand (`PhoneFolderSettingsVoiceOverUITests`).
/// What can be told here is whether each button is found: one that isn't leaves VoiceOver on another control, and nothing
/// says so. Nothing here presses, plays, or speaks.
@MainActor
final class PhoneBarButtonFocusTests: XCTestCase {
    /// Settings, New Folder and Sort are each found by their own identifier, as three controls in the bar's order, and an
    /// identifier no button has finds none.
    func testEachButtonASheetReturnsToIsFoundInTheLibrarysBar() async throws {
        let buttons: [PhoneLibraryFocus.BarButton] = [.settings, .newFolder, .sort]
        var places: [CGFloat] = []
        // The app may still be laying out its first screen.
        for _ in 0..<50 where places.count < buttons.count {
            try await Task.sleep(for: .milliseconds(100))
            places = buttons
                .compactMap { PhoneBarButtonFocus.control(marked: $0.rawValue) }
                .map { $0.convert($0.bounds, to: nil).midX }
        }
        XCTAssertEqual(places.count, buttons.count, "A button of the bar isn't found:\n\(describeWindows())")
        XCTAssertTrue(zip(places, places.dropFirst()).allSatisfy(<), "The buttons aren't in the bar's order, left to right: \(places)")
        XCTAssertNil(PhoneBarButtonFocus.control(marked: "no-such-button"))
    }

    // MARK: - For a Failure's Message

    /// Every view of the app's windows, each on a line of its own, indented by its depth.
    private func describeWindows() -> String {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .flatMap { describe($0) }
            .joined(separator: "\n")
    }

    /// `view` and the views under it: each one's class, identifier, and place on the screen, and a bar's items by their
    /// identifiers.
    private func describe(_ view: UIView, depth: Int = 0) -> [String] {
        let items = (view as? UIToolbar)?.items?.map { $0.accessibilityIdentifier ?? "none" }
        let line = String(repeating: " ", count: depth)
            + "\(type(of: view)) id \(view.accessibilityIdentifier ?? "none") \(view.convert(view.bounds, to: nil))"
            + (items.map { " items \($0)" } ?? "")
        return [line] + view.subviews.flatMap { describe($0, depth: depth + 1) }
    }
}
