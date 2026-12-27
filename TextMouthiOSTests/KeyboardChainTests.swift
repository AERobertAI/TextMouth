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
/// possible is there every time: a view that waits for SwiftUI's lock. So these
/// tests ask each view around a field for its next responder while another
/// thread has that lock (`SwiftUILock`), and note which ones wait.
///
/// `make lint-tests` keeps the fields of the iPhone's screens out of SwiftUI's
/// `ScrollView` (Scripts/test/scroll_fields.py); what it lets pass is held to
/// here. The way up from each field is printed, on lines that begin with
/// KEYBOARDCHAIN. Nothing is typed or spoken, and no field in a `ScrollView`
/// asks for the keyboard, which could freeze the test host.
@MainActor
final class KeyboardChainTests: XCTestCase {
    private let windows = PhoneTestWindows()

    override func tearDown() async throws {
        windows.closeAll()
        try await super.tearDown()
    }

    /// A form, a list, a search field in a bar, a sheet, and the app's own
    /// container, which the password panel and the audio editor's question are
    /// in, never wait.
    func testNoContainerOfTheAppsFieldsWaitsForTheDrawingThread() throws {
        try assertAWaitIsSeen()
        for container in FieldContainer.allCases where container != .scrollView {
            let waiting = try waitingViews(around: container)
            XCTAssertEqual(waiting, [], "The keyboard can freeze the app from a field in \(container): these views wait")
        }
    }

    /// SwiftUI's `ScrollView` does wait, so these tests see what freezes the
    /// app. The newest iOS it was seen to freeze on is 27.2. On a newer one this
    /// is skipped when no wait is seen, and the probe has to tell whether Apple
    /// has cured it: once the oldest iOS the app runs on is one that is cured,
    /// `PhoneFieldScrollView` and the lint can go.
    func testAScrollViewStillWaitsForTheDrawingThread() throws {
        try assertAWaitIsSeen()
        guard try waitingViews(around: .scrollView).isEmpty else { return }
        let seen = "No view around a field in SwiftUI's ScrollView was seen to wait on iOS \(UIDevice.current.systemVersion)"
        if #available(iOS 27.3, *) {
            throw XCTSkip("\(seen). Whether the keyboard can still freeze the app there, only KeyboardFreezeProbeTests shows (B145)")
        }
        XCTFail("\(seen), where the keyboard is known to freeze the app: these tests no longer see what they are for")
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

    /// One list row is taller than the room above the keyboard. A landing
    /// inside it should reveal that control, in either direction. A control
    /// already visible, or in another panel, must leave this list still.
    func testThePanelScrollsToTheControlVoiceOverReached() throws {
        let top = PhoneButtonPlace(), bottom = PhoneButtonPlace()
        let panel = PhoneFieldScrollView {
            VStack {
                TextField("Name", text: .constant("Index"))
                    .frame(height: 44)
                    .background(PhoneButtonPlaceReader(place: top).frame(width: 44, height: 44))
                Color.clear.frame(height: 360)
                Button("Cancel") {}
                    .frame(height: 44)
                    .background(PhoneButtonPlaceReader(place: bottom).frame(width: 44, height: 44))
            }
        }
        .frame(height: 160)
        let host = try windows.show(panel)
        let window = try XCTUnwrap(host.view.window)
        let screen = try XCTUnwrap(window.windowScene?.screen)

        /// The list hosting the real row, after SwiftUI attaches its views.
        @MainActor
        func panelList() -> UIScrollView? {
            guard let last = bottom.view else { return nil }
            return sequence(first: last, next: { $0.superview }).first { $0 is UIScrollView } as? UIScrollView
        }

        // A view joins its window before the list finishes sizing the row.
        // A landing needs a real frame inside the scrollable content.
        window.layoutIfNeeded()
        XCTAssertTrue(runMainLoop(for: 10) {
            guard let last = bottom.view, let first = top.view, last.window === window, first.window === window,
                  !first.bounds.isEmpty, !last.bounds.isEmpty, let list = panelList()
            else { return false }
            return list.contentSize.height > list.bounds.height && last.convert(last.bounds, to: list).midY < list.contentSize.height
        }, "The panel never laid out the whole row")
        let last = try XCTUnwrap(bottom.view)
        let list = try XCTUnwrap(panelList())

        /// Send the same frame from inside this panel and from outside it.
        @MainActor
        func focus(_ control: UIView, in container: UIView) {
            let element = UIAccessibilityElement(accessibilityContainer: container)
            // UIAccessibility.convertToScreenCoordinates gives the bounds back as they are in this test host.
            element.accessibilityFrame = control.convert(control.bounds, to: screen.coordinateSpace)
            XCTAssertTrue(VoiceOverLanding.containingView(of: element) === container)
            let frame = list.convert(element.accessibilityFrame, from: screen.coordinateSpace)
            XCTAssertFalse(frame.isEmpty, "Empty landing in \(control.bounds)")
            XCTAssertEqual(frame.midY, control.convert(control.bounds, to: list).midY, accuracy: 1)
            NotificationCenter.default.post(
                name: UIAccessibility.elementFocusedNotification, object: nil, userInfo: [UIAccessibility.focusedElementUserInfoKey: element]
            )
        }

        for control in [last, try XCTUnwrap(top.view)] {
            /// Test the control's centre to ignore fractional edges at the inset.
            @MainActor
            func inSight() -> Bool {
                let visible = list.bounds.inset(by: list.adjustedContentInset)
                return visible.contains(CGPoint(x: list.bounds.midX, y: control.convert(control.bounds, to: list).midY))
            }
            XCTAssertFalse(inSight(), "The test needs a hidden control")
            let before = list.contentOffset
            focus(control, in: window)
            XCTAssertEqual(list.contentOffset, before, "Another panel moved the list")
            focus(control, in: control)
            XCTAssertTrue(runMainLoop(for: 2) { inSight() },
                          "Control \(control.convert(control.bounds, to: list)), visible \(list.bounds), content \(list.contentSize), started at \(before)")
            let revealed = list.contentOffset
            focus(control, in: control)
            XCTAssertEqual(list.contentOffset, revealed, "A second landing moved a visible control")
        }
    }

    // MARK: - Helpers

    /// Shows `container` and returns the views on the way from its field to the
    /// app that wait for SwiftUI's lock, by class.
    private func waitingViews(around container: FieldContainer) throws -> [String] {
        let window = try XCTUnwrap(windows.show(container.view()).view.window)
        defer { windows.closeLast() }
        var found: UIView?
        // A sheet takes a moment to come up over its window's screen.
        _ = runMainLoop(for: 10) {
            found = ResponderChain.textInputs(under: window).first
            return found != nil
        }
        let field = try XCTUnwrap(found, "\(container) shows no text field")
        // SwiftUI makes its own responders of a screen only once it needs them,
        // for a touch or for a field's focus, and its scroll view waits only
        // from then on. So iOS is asked what a touch on the field would meet.
        let touched = window.hitTest(field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: window), with: nil)
        let steps = try ResponderChain.climb(from: field, against: SwiftUILock())
        print("KEYBOARDCHAIN \(container), touched at \(touched.map { "\(type(of: $0))" } ?? "nothing"): "
            + steps.map(\.description).joined(separator: " > "))
        XCTAssertTrue(
            steps.contains { $0.name == String(describing: type(of: UIApplication.shared)) },
            "The way from the field in \(container) ends before the app: \(steps)"
        )
        return steps.filter(\.waitsForSwiftUI).map(\.name)
    }

    /// Fails unless a view that needs SwiftUI's lock to answer is seen to wait,
    /// without which no answer here would mean anything.
    private func assertAWaitIsSeen() throws {
        let steps = try ResponderChain.climb(from: WaitingView(), against: SwiftUILock())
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
