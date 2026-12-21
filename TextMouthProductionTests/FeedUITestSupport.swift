import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

// MARK: - FR03 Feed Interface Test Support
//
// What the feed interface's hosted tests share: finding the AppKit controls
// SwiftUI draws for a sheet or a settings pane, and the elements VoiceOver's
// focus requests look for.

extension XCTestCase {
    /// Hold a stub response so the sheet has disabled its picker but
    /// cannot yet have finished. Escape must cancel the actual work.
    @MainActor
    func pressEscapeDuringFeedWork(
        in hosting: NSView, world: FeedTestWorld, path: String,
        start: () -> Task<Void, Never>?, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let gate = WorkGate()
        gate.arm()
        defer { gate.release() }
        var response = StubResponse(status: 503)
        response.answerGate = gate
        world.server.serve(path, response)
        let work = try XCTUnwrap(start(), "No request started", file: file, line: line)
        defer { work.cancel() }
        guard waitUntil(timeout: 10, { gate.wasReached }) else {
            return XCTFail("The request never reached the server", file: file, line: line)
        }
        settleHostedView(hosting)
        XCTAssertTrue(pressKeyEquivalent(.escape, in: hosting), "Nothing took Escape", file: file, line: line)
        XCTAssertTrue(work.isCancelled, "Escape left the request running", file: file, line: line)
    }

    /// Starts `world`'s engine and turns the run loop until what it starts
    /// has finished, as `world.start()` awaits it; fails the test, and
    /// returns false, when that takes too long. The feed sheets' tests of
    /// the keyboard are synchronous: they turn the run loop while a hosted
    /// view is alive, and under an async test that turning cannot run the
    /// main actor's work, so a button's Task would never finish.
    @MainActor
    func startTurningTheRunLoop(_ world: FeedTestWorld, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let finished = CallLog<Bool>()
        Task {
            await world.start()
            finished.record(true)
        }
        let started = waitUntil(timeout: 10) { !finished.calls.isEmpty }
        XCTAssertTrue(started, "the engine's start did not finish", file: file, line: line)
        return started
    }

    /// The radio buttons of a radio-group picker in `view`, as an
    /// accessibility client such as VoiceOver finds them
    /// (`clientRadioButtons(in:)`): how many, and the place of the one
    /// chosen. From macOS 27 on, SwiftUI draws them itself, with no AppKit
    /// button for a test to find (TL33).
    @MainActor
    func feedRadioChoices(in view: NSView) -> (count: Int, chosen: Int?) {
        let radios = clientRadioButtons(in: view)
        return (radios.count, radios.firstIndex { $0.state == .on })
    }

    /// SwiftUI's checkboxes and radio buttons in `view`, in reading order,
    /// as an accessibility client such as VoiceOver finds, reads, and presses
    /// them (`ClientButton`); switches are left out. From macOS 27 on,
    /// SwiftUI draws them itself, with no AppKit button for a test to find
    /// (TL33), and a press reaches them as VoiceOver's does.
    @MainActor
    func feedCheckboxes(in view: NSView) -> [ClientButton] {
        let buttons = clientElements(in: view).filter { control in
            (control.role == "AXCheckBox" && control.subrole != "AXSwitch") || control.role == "AXRadioButton"
        }
        return clientInReadingOrder(buttons).map(ClientButton.init(control:))
    }
}

/// Every item of `menu` and of its submenus, depth first.
@MainActor
func feedMenuItems(of menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { item in [item] + (item.submenu.map(feedMenuItems(of:)) ?? []) }
}
