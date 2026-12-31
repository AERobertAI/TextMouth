import AppKit
import XCTest
@testable import TextMouth

/// A window opens where and as large as it was left (B385), although SwiftUI places it anew first and saves that place. These
/// windows never come on screen; `FormattedTextTreeMacUITests` looks at the app's own, on GitHub.
@MainActor
final class KeptWindowFrameTests: XCTestCase {
    /// The windows' identifier. AppKit saves a frame under it in the standard preferences, so it is one of this test's own.
    private let identifier = "kept-window-frame-tests-\(UUID().uuidString)"

    override func tearDown() async throws {
        NSWindow.removeFrame(usingName: identifier)
    }

    func testAWindowOpensAsTheLastOneWasLeft() {
        let first = window()
        let placed = first.frame
        first.show()
        XCTAssertEqual(first.frame, placed, "nothing is known of an earlier window")
        let left = NSRect(x: 140, y: 160, width: 610, height: 470)
        first.setFrame(left, display: false)
        quit(first)

        let next = window()
        XCTAssertEqual(next.frame.size, left.size, "SwiftUI places a window in the size it has")
        next.setFrameOrigin(NSPoint(x: 90, y: 90))
        next.saveFrame(usingName: identifier)
        next.show()
        XCTAssertEqual(next.frame, left)
        // Coming on screen once more changes nothing: the listener may have moved it since.
        let moved = NSRect(x: 60, y: 120, width: 700, height: 500)
        next.setFrame(moved, display: false)
        next.show()
        XCTAssertEqual(next.frame, moved)
        quit(next)

        let last = window()
        last.show()
        XCTAssertEqual(last.frame, moved)
        quit(last)
    }

    /// Where SwiftUI saves the frame itself, as on macOS 14, the window stays where SwiftUI put it.
    func testAWindowThatSwiftUISavesIsLeftAlone() {
        let first = window()
        first.show()
        quit(first)
        let next = window()
        XCTAssertTrue(next.setFrameAutosaveName(identifier))
        let placed = NSRect(x: 90, y: 90, width: 560, height: 420)
        next.setFrame(placed, display: false)
        next.show()
        XCTAssertEqual(next.frame, placed)
        quit(next)
    }

    /// The app that hosts the tests shows a Library too, and saves its size in the listener's own preferences.
    func testTheHostsLibraryHasAnotherName() {
        XCTAssertEqual(LibraryWindowView.windowID, "library-tests")
    }

    /// A window as SwiftUI makes it: named first, then given its content.
    private func window() -> StandInWindow {
        let window = StandInWindow(
            contentRect: NSRect(x: 200, y: 200, width: 500, height: 400), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(identifier)
        window.contentView?.addSubview(KeptWindowFrameView())
        return window
    }

    /// Lets go of the window and its name, as the end of the app does.
    private func quit(_ window: StandInWindow) {
        window.setFrameAutosaveName("")
        window.close()
    }
}

/// A window that says it is on screen without ever being there.
private final class StandInWindow: SilentTestWindow {
    private var isShown = false
    override var occlusionState: NSWindow.OcclusionState { isShown ? .visible : [] }

    func show() {
        isShown = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }
}
