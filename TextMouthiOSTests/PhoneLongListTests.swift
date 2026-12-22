import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// Headings and Bookmarks of the iPhone app in a book that has thousands of them (B221).
@MainActor
final class PhoneLongListTests: XCTestCase {
    /// The most seconds a sheet may take to show its row, on a busy simulator too.
    private static let patience: TimeInterval = 30

    /// A list whose rows are all one kind of view, known by its `ForEach`, makes those near the screen as it opens. While the
    /// mark for VoiceOver made one row another kind of view, a list made each of its rows, twice, and an `.id` on the row did
    /// the same. The marked row still says that the list shows it, which VoiceOver's landing waits for.
    func testALongListMakesOnlyTheRowsNearTheScreen() throws {
        let count = 3_000, target = 1_500
        let landing = VoiceOverLandingRow()
        var made = 0
        /// A row with the sheets' mark on it, counted.
        @MainActor func row(_ index: Int) -> some View {
            made += 1
            return Button("Row \(index)") {}.voiceOverLandingRow(landing, isTarget: index == target)
        }
        let list = ScrollViewReader { proxy in
            List { ForEach(0..<count, id: \.self) { row($0) } }
                .onAppear { DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) } }
        }
        let window = try phoneWindow(showing: list)
        defer { window.isHidden = true }
        XCTAssertTrue(eventually(within: Self.patience) { landing.isShown }, "The list never showed the marked row")
        XCTAssertLessThan(made, count / 2, "The list made \(made) rows as it opened, of its \(count)")
    }

    /// Among thousands of rows, Headings opens at the current heading and Bookmarks at the bookmark at the place being read. The
    /// row must be on screen when VoiceOver is asked for it, since VoiceOver can't be sent to one below it.
    func testHeadingsAndBookmarksOpenAtTheirPlace() throws {
        let saved = VoiceOverLanding.voiceOverRuns
        defer {
            VoiceOverLanding.shared.listenerActed()
            VoiceOverLanding.voiceOverRuns = saved
        }
        VoiceOverLanding.voiceOverRuns = { true }
        let place = 500
        let reader = makeLongBookReader(openAt: place, bookmarks: 1_000)
        defer { reader.close() }
        let farewell = PhoneSheetFarewell()
        // Headings has its filters in a section above the headings.
        let sheets = [
            ("Headings", IndexPath(item: place, section: 1), AnyView(PhoneHeadingsSheet(reader: reader, farewell: farewell) {})),
            ("Bookmarks", IndexPath(item: place, section: 0), AnyView(PhoneBookmarksSheet(reader: reader, farewell: farewell) {}))
        ]
        for (name, path, sheet) in sheets {
            let window = try phoneWindow(showing: sheet)
            defer { window.isHidden = true }
            /// Whether the whole row of the place shows between the title and the bottom of the screen.
            @MainActor func showsThePlace() -> Bool {
                guard let list = collection(in: window), let row = list.cellForItem(at: path) else { return false }
                return list.bounds.inset(by: list.adjustedContentInset).contains(row.frame)
            }
            XCTAssertTrue(eventually(within: Self.patience) { showsThePlace() }, "\(name) opened away from its place")
        }
    }
}
