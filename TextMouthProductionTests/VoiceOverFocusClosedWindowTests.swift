import AppKit
import XCTest
@testable import TextMouth

/// A marked control's hidden view tells `VoiceOverLanding` of its window a turn after it joins it. A window closed or
/// emptied meanwhile, as SwiftUI and the tests take windows down, must neither crash the app nor be kept alive by the
/// view (PERF33).
///
/// Every window here is titled and never shown, and has nothing marked, so no test window ever comes forward.
@MainActor
final class VoiceOverFocusClosedWindowTests: XCTestCase {

    /// A view whose window lost its content view entirely before its turn came gives up, and leaves the window as it
    /// was. The request it replaced once force-unwrapped the missing content view and crashed the app.
    func testAWindowWithoutAContentViewIsLeftAlone() {
        let window = makeWindow()
        defer { window.close() }
        let content = NSView()
        window.contentView = content
        content.addSubview(VoiceOverFocusTriggerView())
        window.contentView = nil

        // Long enough for the view's turn to have come.
        spinMainRunLoop(for: 0.2)

        XCTAssertNil(window.contentView)
        XCTAssertFalse(window.isVisible, "A window with nothing to land on was brought forward")
        XCTAssertFalse(window.isKeyWindow, "A window with nothing to land on was made key")
    }

    /// The view holds its window weakly while it waits for its turn: a window closed and let go meanwhile is freed, and
    /// the turn then finds no window and does nothing.
    func testAWaitingViewDoesNotKeepAClosedWindowAlive() {
        weak var closedWindow: NSWindow?
        autoreleasepool {
            let window = makeWindow()
            let content = NSView()
            window.contentView = content
            content.addSubview(VoiceOverFocusTriggerView())
            // Emptied rather than removed, as the app takes a window's content down, then closed and let go.
            window.contentView = NSView()
            window.close()
            closedWindow = window
        }

        spinMainRunLoop(for: 0.2)
        XCTAssertNil(closedWindow, "The waiting view, or the arrival it began, kept the closed window alive")
    }

    /// What every waiting request checks before it searches: a window with
    /// no content view, or an empty one, has nothing to search.
    func testOnlyAWindowShowingContentHasContentForFocus() {
        let window = makeWindow()
        defer { window.close() }

        window.contentView = nil
        XCTAssertFalse(window.hasContentForVoiceOverFocus, "no content view")

        window.contentView = NSView()
        XCTAssertFalse(window.hasContentForVoiceOverFocus, "an empty content view")

        let content = NSView()
        content.addSubview(NSView())
        window.contentView = content
        XCTAssertTrue(window.hasContentForVoiceOverFocus, "a content view showing something")
    }

    // MARK: - Helpers

    /// A titled window that is never shown.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        // The test owns the window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        window.title = "VoiceOver focus test"
        return window
    }
}
