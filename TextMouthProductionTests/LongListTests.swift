import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Headings and Bookmarks of a book that has hundreds or thousands of them (B221). SwiftUI's own rows took over a minute to
/// answer VoiceOver's first question about 2,912 headings. A `LongList` is read, pressed and typed in here as VoiceOver and the
/// keyboard do it, in windows that never come on the screen.
@MainActor
final class LongListTests: XCTestCase {
    /// The most seconds a long list may take to answer about all its rows, on a busy Mac too. SwiftUI's rows took 66 seconds
    /// for the first of these answers alone.
    private static let patience: TimeInterval = 15

    // MARK: - Which Lists

    /// A list's rows are all made at once up to 250 controls, counting each row's buttons.
    func testAListIsLongByItsControls() {
        XCTAssertFalse(LongListRule.applies(rows: 250, controlsInEach: 1))
        XCTAssertTrue(LongListRule.applies(rows: 251, controlsInEach: 1))
        XCTAssertFalse(LongListRule.applies(rows: 83, controlsInEach: 3))
        XCTAssertTrue(LongListRule.applies(rows: 84, controlsInEach: 3))
    }

    /// The lists of a book with few headings and bookmarks stay SwiftUI's own.
    func testAShortListIsNoLongList() {
        let reader = makeReader(parts: 2, bookmarks: 83)
        defer { reader.close() }
        for sheet in [AnyView(HeadingNavigatorView(viewModel: reader)), AnyView(BookmarkPanelView(viewModel: reader))] {
            withSheet(sheet) { hostingView in
                XCTAssertTrue(waitUntil { !clientElements(in: hostingView).filter { $0.role == "AXButton" }.isEmpty })
                XCTAssertNil(listView(in: hostingView))
            }
        }
    }

    // MARK: - Headings

    /// VoiceOver finds every heading in order, with the words, the hint and the commands of a short list's row, and lands on
    /// the current one, which stands in the middle of the list.
    func testVoiceOverFindsEveryHeadingOfALongBook() throws {
        let place = 1_550
        let reader = makeReader(openAt: place)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            let asked = Date()
            let (list, rows) = try readList(in: hostingView)
            let labels = rows.map { $0.accessibilityLabel() ?? "" }
            XCTAssertLessThan(Date().timeIntervalSince(asked), Self.patience, "The list answers slowly")

            let items = HeadingNavigatorView.headingItems(
                for: reader, displayed: reader.headings, allHeadings: reader.headings, skippedIDs: [], mode: .timeEstimate
            )
            XCTAssertEqual(rows.count, 3_000)
            XCTAssertEqual(labels, items.enumerated().map { $1.accessibilityDescription(isCurrent: $0 == place) })
            XCTAssertEqual(list.accessibilityLabel(), HeadingNavigatorView.listLabel(headingCount: 3_000))
            XCTAssertEqual(Set(rows.map(\.role)), ["AXButton"])

            XCTAssertEqual(rows.indices.filter { rows[$0].accessibilityIdentifier() == voiceOverFocusID }, [place])
            let current = rows[place]
            XCTAssertEqual(current.accessibilityHelp(), HeadingRow.hint)
            XCTAssertEqual(current.accessibilityCustomActions().map(\.name), ["Go To", "Skip Section"])
            XCTAssertEqual(current.attribute(kAXSelectedAttribute) as? Bool, true)
            XCTAssertEqual(current.frame.midY, list.frame.midY, accuracy: current.frame.height)
        }
    }

    /// Pressing a heading far down goes to it.
    func testPressingAHeadingGoesToIt() throws {
        let reader = makeReader()
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            let rows = try readList(in: hostingView).rows
            XCTAssertTrue(rows[2_440].perform(kAXPressAction))
            let heading = reader.headings[2_440]
            XCTAssertTrue(waitUntil(timeout: 10) {
                reader.currentChapterIndex == heading.chapterIndex && reader.currentCharacterOffset == heading.characterOffset
            }, "Went to chapter \(reader.currentChapterIndex), offset \(reader.currentCharacterOffset)")
        }
    }

    /// Skipping a section renames its row and its command, and VoiceOver's element stays the same.
    func testSkippingASectionKeepsItsRow() throws {
        let reader = makeReader()
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            let row = try readList(in: hostingView).rows[7]
            let skip = try XCTUnwrap(row.accessibilityCustomActions().last)
            XCTAssertTrue(skip.perform())
            XCTAssertTrue(waitUntil(timeout: 10) { row.accessibilityLabel()?.hasPrefix("Skipped, Page 7 of part 1") == true })
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), ["Go To", "Include Section"])
            XCTAssertEqual(reader.skippedHeadingIDs, [reader.headings[7].id])
        }
    }

    /// The level filter shows fewer rows in the same list, and VoiceOver, which is on the filter, isn't called to a row again.
    func testTheLevelFilterKeepsTheList() throws {
        let reader = makeReader(openAt: 1_500)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            for (level, count) in [(1, 30), (HeadingNavigatorView.deepestFilterLevel, 3_000)] {
                let title = HeadingNavigatorView.filterChoiceTitle(maximumLevel: level)
                let choice = try XCTUnwrap(clientRadioButtons(in: hostingView).first { $0.label == title }, title)
                choice.performClick(nil)
                XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == count }, "\(title) shows \(view.elements.count) rows")
                let (list, rows) = try readList(in: hostingView)
                XCTAssertEqual(rows.count, count)
                XCTAssertEqual(list.accessibilityLabel(), HeadingNavigatorView.listLabel(headingCount: count))
                XCTAssertTrue(listView(in: hostingView) === view, "\(title) made another list")
                XCTAssertEqual(rows.filter { $0.accessibilityIdentifier() == voiceOverFocusID }.count, 0)
            }
        }
    }

    /// The keyboard has the list as one stop. The keys go through every row, bring it into view, and press it.
    func testTheKeysGoThroughEveryRow() throws {
        let reader = makeReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(window.makeFirstResponder(view))
            XCTAssertEqual(view.keyboardIndex, 1_550, "The keyboard begins where VoiceOver lands")

            let page = Int(view.visibleRect.height / (view.contents?.rowHeight ?? 1)) - 1
            let steps: [(key: KeyEquivalent, row: Int)] = [
                (.downArrow, 1_551), (.upArrow, 1_550), (.pageDown, 1_550 + page), (.pageUp, 1_550),
                (.home, 0), (.upArrow, 0), (.end, 2_999), (.downArrow, 2_999),
            ]
            for step in steps {
                window.sendEvent(try XCTUnwrap(keyDown(step.key, in: window)))
                XCTAssertEqual(view.keyboardIndex, step.row)
                hostingView.layoutSubtreeIfNeeded()
                XCTAssertTrue(
                    window.convertToScreen(view.convert(view.visibleRect, to: nil)).insetBy(dx: -1, dy: -1)
                        .contains(view.screenFrame(ofRow: step.row)),
                    "Row \(step.row) is out of view"
                )
                let focused = view.accessibilityFocusedUIElement as? LongListElement
                XCTAssertTrue(focused === view.elements[step.row], "VoiceOver isn't told of row \(step.row)")
            }
            window.sendEvent(try XCTUnwrap(keyDown(.return, in: window)))
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == 29 })
            XCTAssertEqual((window as? SilentTestWindow)?.keysNoViewTook, 0)
        }
    }

    /// VoiceOver's rotor goes through every row in both directions, and finds a row by what is typed.
    func testTheRotorGoesThroughEveryRow() throws {
        let reader = makeReader()
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { _, view in
            let rotor = try XCTUnwrap(view.enclosingScrollView?.accessibilityCustomRotors().first)
            XCTAssertEqual(rotor.label, HeadingNavigatorView.levelsRotorName)
            /// The row the rotor goes to from the row at `index`, or from none, among those whose name holds `typed`.
            @MainActor func step(_ direction: NSAccessibilityCustomRotor.SearchDirection, from index: Int?, typed: String = "") -> Int? {
                let search = NSAccessibilityCustomRotor.SearchParameters()
                search.searchDirection = direction
                search.filterString = typed
                search.currentItem = index.map { NSAccessibilityCustomRotor.ItemResult(targetElement: view.elements[$0]) }
                let found = rotor.itemSearchDelegate?.rotor(rotor, resultFor: search)
                return (found?.targetElement as? LongListElement)?.index
            }
            XCTAssertEqual(step(.next, from: nil), 0)
            XCTAssertEqual(step(.next, from: 1_499), 1_500)
            XCTAssertEqual(step(.previous, from: 1_500), 1_499)
            XCTAssertNil(step(.previous, from: 0))
            XCTAssertNil(step(.next, from: 2_999))
            XCTAssertEqual(step(.next, from: 0, typed: "page 40 of part 25"), 2_440)
        }
    }

    // MARK: - Bookmarks

    /// VoiceOver finds every bookmark as a group of its three buttons, with a short list's words and commands, and the keyboard
    /// comes to the one nearest the place.
    func testVoiceOverFindsEveryBookmarkAndItsButtons() throws {
        let reader = makeReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            let asked = Date()
            let rows = try readList(in: hostingView).rows
            let buttons = rows.map { $0.accessibilityChildren() }
            let labels = buttons.map { $0.map { $0.accessibilityLabel() ?? "" } }
            XCTAssertLessThan(Date().timeIntervalSince(asked), Self.patience, "The list answers slowly")

            let panel = BookmarkPanelView(viewModel: reader)
            XCTAssertEqual(rows.count, 1_000)
            XCTAssertEqual(Set(rows.map(\.role)), ["AXGroup"])
            for (bookmark, row) in zip(reader.bookmarks, zip(rows, labels)).filter({ [1, 501, 1_000].contains($0.0.number) }) {
                let label = panel.bookmarkRow(for: bookmark).bookmarkAccessibilityLabel
                XCTAssertEqual(row.0.accessibilityLabel(), label)
                XCTAssertEqual(row.1, [label] + BookmarkCommand.rowButtons.map { $0.buttonLabel(forBookmarkNumber: bookmark.number) })
                XCTAssertEqual(row.0.accessibilityCustomActions().map(\.name), BookmarkCommand.allCases.map(\.title))
            }
            XCTAssertEqual(buttons[500].first?.accessibilityIdentifier(), voiceOverFocusID)
            XCTAssertEqual(buttons[500].first?.accessibilityHelp(), BookmarkRow.hint)
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            XCTAssertEqual(view.keyboardIndex, 500)
        }
    }

    /// Deleting a bookmark brings VoiceOver and the keyboard to the next one, whose element is the one it had, and the element
    /// of the deleted one stands for nothing.
    func testDeletingABookmarkGoesToTheNext() throws {
        let reader = makeReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            let (deleted, next) = (view.elements[500], view.elements[501])
            let delete = try XCTUnwrap(try readList(in: hostingView).rows[500].accessibilityChildren().last)
            XCTAssertEqual(delete.accessibilityLabel(), BookmarkCommand.delete.buttonLabel(forBookmarkNumber: 501))
            XCTAssertTrue(delete.perform(kAXPressAction))

            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 999 && view.contents?.landingIndex == 500 })
            XCTAssertEqual(reader.bookmarks.count, 999)
            XCTAssertTrue(view.elements[500] === next)
            XCTAssertNil(deleted.index)
            XCTAssertNil(deleted.accessibilityLabel())
            let row = try readList(in: hostingView).rows[500]
            XCTAssertEqual(row.accessibilityChildren().first?.accessibilityIdentifier(), voiceOverFocusID)
            XCTAssertTrue(waitUntil(timeout: 10) { view.keyboardIndex == 500 })
            XCTAssertTrue(hostingView.window?.firstResponder === view)
        }
    }

    /// Once the bookmarks are few enough for a short list, the list stays the one VoiceOver knows until the window closes.
    func testDeletingBookmarksKeepsTheList() throws {
        let reader = makeReader(parts: 1, bookmarks: 84)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            for count in [83, 82] {
                let delete = try XCTUnwrap(try readList(in: hostingView).rows[0].accessibilityChildren().last)
                XCTAssertTrue(delete.perform(kAXPressAction))
                XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == count })
            }
            XCTAssertTrue(listView(in: hostingView) === view)
        }
    }

    /// After a note has been edited the list comes back at its bookmark, with the keyboard on it.
    func testTheListReturnsToAnEditedBookmark() throws {
        let reader = makeReader(bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, _ in
            let edit = try readList(in: hostingView).rows[700].accessibilityChildren()[1]
            XCTAssertEqual(edit.accessibilityLabel(), BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 701))
            XCTAssertTrue(edit.perform(kAXPressAction))
            XCTAssertTrue(waitUntil(timeout: 10) { clientElements(in: hostingView).contains { $0.role == "AXTextField" } })
            let cancel = try XCTUnwrap(clientControls(in: hostingView).first { $0.label == BookmarkPanelView.cancelTitle })
            XCTAssertTrue(cancel.perform(kAXPressAction))

            XCTAssertTrue(waitUntil(timeout: 10) { self.listView(in: hostingView)?.contents?.landingIndex == 700 })
            let view = try XCTUnwrap(listView(in: hostingView))
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            XCTAssertEqual(view.keyboardIndex, 700)
            let (list, rows) = try readList(in: hostingView)
            XCTAssertTrue(list.frame.contains(rows[700].frame), "\(rows[700].frame) isn't in \(list.frame)")
        }
    }

    // MARK: - The Pointer

    /// A click on a row drawn deep in the list goes to its heading, and a right click offers the row's commands.
    func testAClickGoesToTheHeadingUnderThePointer() throws {
        let reader = makeReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            settle(hostingView, seconds: 0.2)
            XCTAssertEqual(ShownMenuKeys.contextMenuItems(in: hostingView), ["Go To", "Skip Section"])
            let row = view.screenFrame(ofRow: 1_552)
            try click(NSPoint(x: row.midX, y: row.midY), in: window)
            let heading = reader.headings[1_552]
            XCTAssertTrue(waitUntil(timeout: 10) {
                reader.currentChapterIndex == heading.chapterIndex && reader.currentCharacterOffset == heading.characterOffset
            }, "Went to chapter \(reader.currentChapterIndex), offset \(reader.currentCharacterOffset)")
        }
    }

    /// A click on the last picture of a bookmark's row deletes that bookmark, and no other.
    func testAClickOnDeleteDeletesItsBookmark() throws {
        let reader = makeReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(waitUntil(timeout: 10) { window.firstResponder === view }, "The list never settled")
            let row = view.screenFrame(ofRow: 502)
            try click(NSPoint(x: row.maxX - LongListElement.sideButtonWidth / 2, y: row.midY), in: window)
            XCTAssertTrue(waitUntil(timeout: 10) { reader.bookmarks.count == 999 }, "\(reader.bookmarks.count) bookmarks")
            XCTAssertFalse(reader.bookmarks.contains { $0.number == 503 })
        }
    }

    // MARK: - Helpers

    /// Presses the pointer's button at `point`, a place on the screen, in `window`, and lets it go.
    private func click(_ point: NSPoint, in window: NSWindow) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: window.convertPoint(fromScreen: point), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
            )))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// A reader of a made-up book of `parts` parts, each a chapter with a heading of level 1 and 99 pages with one of level 3,
    /// open at the heading numbered `place` from 0, with bookmarks at its first `bookmarks` headings. The book has no file, so
    /// nothing plays.
    private func makeReader(parts: Int = 30, openAt place: Int = 0, bookmarks: Int = 0) -> ReaderViewModel {
        let chapters = (1...parts).map { part in
            var (text, headings) = ("", [Heading]())
            for page in 0..<100 {
                let name = page == 0 ? "Part \(part)" : "Page \(page) of part \(part)"
                headings.append(Heading(level: page == 0 ? 1 : 3, text: name, characterOffset: text.utf16.count))
                text += "\(name)\nA few words stand on this page.\n"
            }
            return Chapter(title: "Part \(part)", text: text, headings: headings)
        }
        /// Three characters into the heading numbered `index`.
        func position(_ index: Int) -> (chapter: Int, offset: Int) {
            (index / 100, chapters[index / 100].headings[index % 100].characterOffset + 3)
        }
        let start = position(place)
        let book = Book(
            title: "Many Pages",
            format: .txt,
            filePath: TextMouthPaths.root.appendingPathComponent("missing-\(UUID().uuidString).txt").path,
            md5Hash: UUID().uuidString,
            readingPosition: ReadingPosition(chapterIndex: start.chapter, characterOffset: start.offset),
            bookmarks: (0..<bookmarks).map {
                Bookmark(number: $0 + 1, chapterIndex: position($0).chapter, characterOffset: position($0).offset)
            }
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("long-list")
        )
        settings.autoPlayOnNavigate = false
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings, notificationCenter: NotificationCenter()
        )
        // The load finds no file; the book's words are given after it.
        _ = waitUntil(timeout: 10) { !reader.isLoading }
        reader.content = DocumentContent(title: "Many Pages", author: "Tester", chapters: chapters)
        // A load shows the reading place once the words are there, and the sheets open at the place shown.
        reader.refreshPlaybackUI()
        return reader
    }

    /// Hosts `sheet` off the screen in a window of its size, for `body`.
    private func withSheet(_ sheet: some View, _ body: (NSView) throws -> Void) rethrows {
        let hosted = hostOffscreen(sheet, size: NSSize(width: 550, height: 500))
        defer { takeDown(hosted.window) }
        try body(hosted.hostingView)
    }

    /// Hosts `sheet`, waits until its long list has its rows, and passes the hosting view and the list's view to `body`.
    private func withLongList(_ sheet: some View, _ body: (NSView, LongListElementsView) throws -> Void) throws {
        try withSheet(sheet) { hostingView in
            _ = waitUntil(timeout: 10) {
                hostingView.layoutSubtreeIfNeeded()
                return self.listView(in: hostingView)?.elements.isEmpty == false
            }
            try body(hostingView, XCTUnwrap(listView(in: hostingView), "The sheet shows no long list"))
        }
    }

    /// The view of the long list in `hostingView`, if it shows one.
    private func listView(in hostingView: NSView) -> LongListElementsView? {
        descendants(of: hostingView, as: LongListElementsView.self).first
    }

    /// The list in `hostingView` and its rows, without its scroll bar, as VoiceOver finds them.
    private func readList(in hostingView: NSView) throws -> (list: ClientControl, rows: [ClientControl]) {
        hostingView.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(clientElements(in: hostingView).first { $0.role == "AXScrollArea" }, "There is no list")
        return (list, list.accessibilityChildren().filter { $0.role != "AXScrollBar" })
    }
}
