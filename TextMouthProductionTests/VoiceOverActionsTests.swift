import SwiftUI
import XCTest
@testable import TextMouth

/// A view's custom actions reach VoiceOver in the order the app gives them
/// (`View.voiceOverActions(_:)`), read as an accessibility client reads them,
/// as VoiceOver lists them in its Actions menu (VO-Command-Space), and each
/// runs its own command. SwiftUI on macOS 27 lists the actions a view defines
/// last first (train 1201-1119), so a listener would meet a row's Delete
/// before its Go To; these fail wherever the order VoiceOver gets is not the
/// order given. An action whose command has a key names it (FR22).
@MainActor
final class VoiceOverActionsTests: XCTestCase {
    /// The label of the probe row the tests host.
    private static let rowLabel = "Marker 1, at 3 seconds"

    /// Three actions are listed in the order given, Go To first.
    func testVoiceOverListsTheActionsInTheOrderGiven() throws {
        let names = ["Go To", "Rename", "Delete"]
        try withActionRow(names) { row, _ in
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), names)
        }
    }

    /// The first action VoiceOver lists runs the first command given, and
    /// the last the last: each name runs its own command.
    func testEachActionRunsItsOwnCommand() throws {
        let names = ["Go To", "Rename", "Delete"]
        try withActionRow(names) { row, ran in
            let listed = row.accessibilityCustomActions()
            XCTAssertTrue(listed.first?.perform() ?? false, "the server refused the first action")
            XCTAssertTrue(waitUntil { ran.names == ["Go To"] }, "the first action ran \(ran.names)")
            XCTAssertTrue(listed.last?.perform() ?? false, "the server refused the last action")
            XCTAssertTrue(waitUntil { ran.names == ["Go To", "Delete"] }, "the last action ran \(ran.names)")
        }
    }

    /// One action, and none, are listed as given.
    func testOneActionAndNoneAreListedAsGiven() throws {
        try withActionRow(["Reset to Default"]) { row, _ in
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), ["Reset to Default"])
        }
        try withActionRow([]) { row, _ in
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), [])
        }
    }

    /// An action whose command has keys in force in its window says them after
    /// its name, in the Shortcuts tab's words, and one that no key runs says
    /// its name alone; each follows a key given, changed, and removed at once.
    func testAnActionNamesItsKeysAndFollowsAChange() {
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("voiceover-action-keys"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter()
        )
        let row = Text(Self.rowLabel)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Self.rowLabel)
            .voiceOverActions([
                VoiceOverAction("Move Up", shortcut: .moveBookUp) {},
                VoiceOverAction("Add to Reading List", shortcut: .addToReadingList) {},
                VoiceOverAction("Rename") {},
            ])
            .namesShortcutKeys(of: manager, in: .library)
        withHostedView(row, until: { !self.accessibilityElements(labelled: Self.rowLabel, in: $0).isEmpty }) { hosting in
            /// The row's actions as VoiceOver is given them now.
            @MainActor func names() -> [String] {
                accessibilityElements(labelled: Self.rowLabel, in: hosting).first?.accessibilityCustomActions().map(\.name) ?? []
            }
            XCTAssertEqual(names(), ["Move Up, Shift + Command + Up Arrow", "Add to Reading List", "Rename"])

            manager.updateBindings(for: .moveBookUp, to: [KeyBinding(key: "u"), KeyBinding(key: "u", command: true, isDoublePress: true)])
            manager.updateBindings(for: .addToReadingList, to: [KeyBinding(key: "r", command: true, control: true)])
            // U alone finds a title in a Library window, so it runs nothing there.
            let changed = ["Move Up, Command + U twice", "Add to Reading List, Control + Command + R", "Rename"]
            XCTAssertTrue(waitUntil(timeout: 5) { names() == changed }, "VoiceOver hears \(names())")

            manager.updateBindings(for: .moveBookUp, to: [])
            manager.updateBindings(for: .addToReadingList, to: [])
            let removed = ["Move Up", "Add to Reading List", "Rename"]
            XCTAssertTrue(waitUntil(timeout: 5) { names() == removed }, "VoiceOver hears \(names())")
        }
    }

    // MARK: - Hosting

    /// The names of the commands the row's actions ran, in order.
    private final class RanCommands {
        var names: [String] = []
    }

    /// Hosts a row labelled `rowLabel` offering `names` as its VoiceOver
    /// actions, each recording its name when run, and passes the row, as an
    /// accessibility client finds it, and the record to `body`.
    private func withActionRow(_ names: [String], _ body: (ClientControl, RanCommands) throws -> Void) throws {
        let ran = RanCommands()
        let row = Text(Self.rowLabel)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Self.rowLabel)
            .voiceOverActions(names.map { name in VoiceOverAction(name) { ran.names.append(name) } })
        try withHostedView(row, until: { !self.accessibilityElements(labelled: Self.rowLabel, in: $0).isEmpty }) { hosting in
            let found = try XCTUnwrap(accessibilityElements(labelled: Self.rowLabel, in: hosting).first, "the row was not drawn")
            try body(found, ran)
        }
    }
}
