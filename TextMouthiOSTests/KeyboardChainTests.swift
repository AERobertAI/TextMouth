import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// The containers the iPhone's text fields sit in answer the keyboard at once,
/// whatever SwiftUI is drawing (B145).
///
/// As the keyboard comes up, UIKit asks every view around the field for its
/// next responder while it holds Core Animation's lock. A view that needs
/// SwiftUI's lock to answer can stop the app for good, since the thread that
/// draws SwiftUI's animations holds that lock and may be waiting for Core
/// Animation's. The freeze itself comes too seldom to test for. What makes it
/// possible is there every time: a view that waits for the drawing thread. So
/// these tests ask each view around a field for its next responder while the
/// drawing thread keeps the lock (`RendererHold`), and note which ones wait.
///
/// `make lint-tests` keeps the fields of the iPhone's screens out of SwiftUI's
/// `ScrollView` (Scripts/test/scroll_fields.py); what it lets pass is held to
/// here. The way up from each field is printed, on lines that begin with
/// KEYBOARDCHAIN. Nothing is typed or spoken, and no field in a `ScrollView`
/// asks for the keyboard, which could freeze the test host.
@MainActor
final class KeyboardChainTests: XCTestCase {
    private let windows = PhoneTestWindows()
    private let hold = RendererHold()

    override func tearDown() async throws {
        windows.closeAll()
        try await super.tearDown()
    }

    /// A form, a list, a search field in a bar, a sheet, and the app's own
    /// container, which the password panel and the audio editor's question are
    /// in, never wait.
    func testNoContainerOfTheAppsFieldsWaitsForTheDrawingThread() throws {
        try windows.showPulsingMark(hold)
        try assertAWaitIsSeen()
        for container in FieldContainer.allCases where container != .scrollView {
            let waiting = try waitingViews(around: container)
            XCTAssertEqual(waiting, [], "The keyboard can freeze the app from a field in \(container): these views wait")
        }
    }

    /// SwiftUI's `ScrollView` still waits. On an iOS where it no longer does,
    /// this is skipped, and says so: once that is the oldest iOS the app runs
    /// on, `PhoneFieldScrollView` and the lint can go.
    func testAScrollViewStillWaitsForTheDrawingThread() throws {
        try windows.showPulsingMark(hold)
        try assertAWaitIsSeen()
        let waiting = try waitingViews(around: .scrollView)
        try XCTSkipIf(
            waiting.isEmpty,
            "SwiftUI's ScrollView no longer waits on iOS \(UIDevice.current.systemVersion): Apple has cured FB22832280 there (B145)"
        )
    }

    /// The app's two questions scroll in a list's row, a hosting view of its own. Command-Period still presses Cancel from
    /// there, and Return the other button.
    func testTheQuestionsButtonsKeepTheirShortcuts() throws {
        for container in [FieldContainer.panel, .audioEditorQuestion] {
            let screen = try windows.show(container.view())
            /// Whether the screen answers to `input` pressed with `modifiers`.
            func answers(to input: String, _ modifiers: UIKeyModifierFlags) -> Bool {
                (screen.keyCommands ?? []).contains { $0.input == input && $0.modifierFlags == modifiers }
            }
            let kept = runMainLoop(for: 10) { answers(to: ".", .command) && answers(to: "\r", []) }
            XCTAssertTrue(kept, "\(container) answers only to \(screen.keyCommands ?? [])")
            windows.closeLast()
        }
    }

    // MARK: - Helpers

    /// Shows `container` and returns the views on the way from its field to the
    /// app that wait for the drawing thread, by class.
    private func waitingViews(around container: FieldContainer) throws -> [String] {
        let window = try XCTUnwrap(windows.show(container.view()).view.window)
        defer { windows.closeLast() }
        var field: UIView?
        // A sheet takes a moment to come up over its window's screen.
        _ = runMainLoop(for: 10) {
            field = ResponderChain.textInputs(under: window).first
            return field != nil
        }
        let steps = try ResponderChain.climb(from: XCTUnwrap(field, "\(container) shows no text field"), against: hold)
        print("KEYBOARDCHAIN \(container): \(steps.map(\.description).joined(separator: " > "))")
        XCTAssertTrue(
            steps.contains { $0.name == String(describing: type(of: UIApplication.shared)) },
            "The way from the field in \(container) ends before the app: \(steps)"
        )
        return steps.filter(\.waitsForSwiftUI).map(\.name)
    }

    /// Fails unless a view that needs SwiftUI's lock to answer is seen to wait,
    /// without which no answer here would mean anything.
    private func assertAWaitIsSeen() throws {
        let steps = try ResponderChain.climb(from: WaitingView(), against: hold)
        XCTAssertEqual(steps.map(\.waitsForSwiftUI), [true], "A view that needs SwiftUI's lock was not seen to wait: \(steps)")
    }
}

/// A view that measures a SwiftUI view before it answers for its next
/// responder, which takes SwiftUI's lock.
private final class WaitingView: UIView {
    private let measured = UIHostingController(rootView: Text(verbatim: "Harbour Dues"))

    override var next: UIResponder? {
        _ = measured.sizeThatFits(in: CGSize(width: 200, height: 200))
        return super.next
    }
}
