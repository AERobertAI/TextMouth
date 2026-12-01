import SwiftUI
import XCTest
@testable import TextMouth

/// A view's custom actions reach VoiceOver in the order the app gives them
/// (`View.voiceOverActions(_:)`), read as an accessibility client reads them,
/// as VoiceOver lists them in its Actions menu (VO-Command-Space), and each
/// runs its own command. SwiftUI on macOS 27 lists the actions a view defines
/// last first (train 1201-1119), so a listener would meet a row's Delete
/// before its Go To; these fail wherever the order VoiceOver gets is not the
/// order given.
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
