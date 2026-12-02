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

    /// Every accessibility element below `root` whose identifier is
    /// `identifier`, such as the one a VoiceOver focus request looks for.
    @MainActor
    func feedElements(identified identifier: String, in root: Any) -> [NSAccessibilityProtocol] {
        guard let node = root as? NSAccessibilityProtocol else { return [] }
        let match = node.accessibilityIdentifier() == identifier ? [node] : []
        return match + (node.accessibilityChildren() ?? []).flatMap {
            feedElements(identified: identifier, in: $0)
        }
    }
}

/// Every item of `menu` and of its submenus, depth first.
@MainActor
func feedMenuItems(of menu: NSMenu) -> [NSMenuItem] {
    menu.items.flatMap { item in [item] + (item.submenu.map(feedMenuItems(of:)) ?? []) }
}
