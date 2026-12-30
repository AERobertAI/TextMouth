import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers
@testable import TextMouthSearch

/// The lists of a book's headings (B221), bookmarks and search results (B222), from one row to thousands (FU105).
/// SwiftUI's own rows took over a minute to answer VoiceOver's first question about 2,912 headings. A `LongList` is read,
/// pressed, clicked and typed in here as VoiceOver, the pointer and the keyboard do it, in windows that nobody sees. Where
/// VoiceOver would land, the tests say that it did.
@MainActor
final class LongListTests: XCTestCase {
    /// The most seconds a long list may take to answer about all its rows, on a busy Mac too. SwiftUI's rows took 66 seconds
    /// for the first of these answers alone.
    private static let patience: TimeInterval = 15

    // MARK: - Which Lists

    /// Headings are a `LongList` from the first one on, and VoiceOver has every one.
    func testOneHeadingIsALongListToo() throws {
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let title = HeadingNavigatorView.filterChoiceTitle(maximumLevel: 1)
            try XCTUnwrap(clientRadioButtons(in: hostingView).first { $0.label == title }, title).performClick(nil)
            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 1 }, "\(view.elements.count) rows")
            let (list, rows) = try readList(in: hostingView)
            XCTAssertEqual(list.accessibilityLabel(), HeadingNavigatorView.listLabel(headingCount: 1))
            XCTAssertEqual(rows.values.map(\.role), ["AXButton"])
        }
    }

    /// Bookmarks are a `LongList` however few they are, and VoiceOver has every one (B240). Deleted one by one, each gives
    /// VoiceOver and the keyboard to the next, whose element stays the one it was, and the last one to Add Bookmark.
    func testAFewBookmarksAreALongListDownToTheLast() throws {
        let reader = makeLongBookReader(parts: 1, bookmarks: 3)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            for left in [2, 1] {
                XCTAssertEqual(try readList(in: hostingView).rows.count, left + 1)
                let next = view.elements[1]
                let delete = try XCTUnwrap(try row(0, in: hostingView).accessibilityChildren().last)
                XCTAssertTrue(delete.perform(kAXPressAction))
                XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == left && view.contents?.landingIndex == 0 })
                XCTAssertTrue(view.elements[0] === next)
                XCTAssertEqual(next.mainButton.accessibilityIdentifier(), voiceOverFocusID)
            }
            XCTAssertTrue(try XCTUnwrap(try row(0, in: hostingView).accessibilityChildren().last).perform(kAXPressAction))
            XCTAssertTrue(waitUntil(timeout: 10) { self.listView(in: hostingView) == nil }, "The list of no bookmarks stayed")
            let marked = clientElements(in: hostingView).filter { $0.accessibilityIdentifier() == voiceOverFocusID }
            XCTAssertEqual(marked.map(\.label), [BookmarkPanelView.addBookmarkTitle])
        }
    }

    // MARK: - Which Rows VoiceOver Has

    /// VoiceOver has the rows around the one it is on and those in view, and both ends of the list.
    func testVoiceOverHasTheRowsAroundItsPlace() {
        XCTAssertEqual(LongListRule.rowsGiven(around: 1_000, inView: 995..<1_010, of: 3_000), IndexSet([0, 2_999]).union(IndexSet(900...1_100)))
        XCTAssertEqual(LongListRule.rowsNeeded(around: 1_000, inView: 995..<1_010, of: 3_000), IndexSet([0, 2_999]).union(IndexSet(970...1_030)))
        XCTAssertEqual(LongListRule.rowsGiven(around: 2_990, inView: 0..<16, of: 3_000), IndexSet(0..<16).union(IndexSet(2_890..<3_000)))
        XCTAssertEqual(LongListRule.rowsGiven(around: nil, inView: 0..<0, of: 3_000), [0, 2_999])
        XCTAssertEqual(LongListRule.rowsGiven(around: 0, inView: 0..<16, of: 1), [0])
        XCTAssertEqual(LongListRule.rowsGiven(around: 5, inView: 0..<16, of: 0), [])
        XCTAssertEqual(LongListRule.rowsGiven(around: 7, inView: 4..<9, of: 3), [0, 2], "A place that is gone counts for nothing")
        // On its way to a row it has only the few around it.
        for rows in [LongListRule.rowsGiven, LongListRule.rowsNeeded] {
            XCTAssertEqual(rows(1_000, 995..<1_010, 3_000, true), IndexSet([0, 2_999]).union(IndexSet(990...1_010)))
        }
    }

    /// From row to row through a whole list, VoiceOver has the next ones long before it comes to them.
    func testVoiceOverNeverMeetsAGap() {
        for count in [1, 2, 60, 251, 700] {
            var given = IndexSet()
            for place in Array(0..<count) + Array((0..<count).reversed()) {
                if !given.isSuperset(of: LongListRule.rowsNeeded(around: place, inView: 0..<0, of: count)) {
                    given = LongListRule.rowsGiven(around: place, inView: 0..<0, of: count)
                }
                let around = max(0, place - LongListRule.margin)...min(count - 1, place + LongListRule.margin)
                XCTAssertTrue(given.contains(integersIn: around), "At row \(place) of \(count)")
            }
        }
    }

    // MARK: - Headings

    /// VoiceOver has the headings around the current one in order, with the words, the hint and the commands of a short list's
    /// row, and lands on the current one, which stands in the middle of the list. They are few until a moment after it has come,
    /// so that it is there at once and can say the heading whole.
    func testVoiceOverFindsTheHeadingsAroundTheCurrentOne() throws {
        let place = 1_550
        let reader = makeLongBookReader(openAt: place)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let asked = Date()
            let (list, rows) = try readList(in: hostingView)
            let labels = rows.mapValues { $0.accessibilityLabel() ?? "" }
            XCTAssertLessThan(Date().timeIntervalSince(asked), Self.patience, "The list answers slowly")

            let items = HeadingNavigatorView.headingItems(
                for: reader, displayed: reader.headings, allHeadings: reader.headings, skippedIDs: [], mode: .timeEstimate
            )
            XCTAssertEqual(IndexSet(rows.keys), LongListRule.rowsGiven(around: place, inView: 0..<0, of: 3_000, arriving: true))
            for (index, label) in labels { XCTAssertEqual(label, items[index].accessibilityDescription(isCurrent: index == place)) }
            XCTAssertEqual(list.accessibilityLabel(), HeadingNavigatorView.listLabel(headingCount: 3_000))
            XCTAssertEqual(Set(rows.values.map(\.role)), ["AXButton"])

            XCTAssertEqual(rows.keys.filter { rows[$0]?.accessibilityIdentifier() == voiceOverFocusID }, [place])
            let current = try XCTUnwrap(rows[place])
            XCTAssertEqual(current.accessibilityHelp(), HeadingRow.hint)
            XCTAssertEqual(current.accessibilityCustomActions().map(\.name), ["Go To", "Skip Section"])
            XCTAssertEqual(current.attribute(kAXSelectedAttribute) as? Bool, true)
            XCTAssertEqual(current.frame.midY, list.frame.midY, accuracy: current.frame.height)

            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[place])
            XCTAssertEqual(view.givenRows, IndexSet(rows.keys), "VoiceOver got more rows while it still says the heading")
            XCTAssertTrue(waitUntil(timeout: 10) { view.givenRows == LongListRule.rowsGiven(around: place, inView: 0..<0, of: 3_000) })
        }
    }

    /// VoiceOver goes on from the current heading to the next one each time, past the rows it had at first, and back, and each
    /// is in view once it is there. The keyboard, which the list has, goes along.
    func testVoiceOverGoesFromHeadingToHeading() throws {
        let place = 1_550, steps = LongListRule.reach * 2
        let reader = makeLongBookReader(openAt: place)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            settle(hostingView, seconds: 0.2)
            XCTAssertTrue(hostingView.window?.makeFirstResponder(view) == true)
            for direction in [1, -1] {
                for number in 0..<steps {
                    let from = direction == 1 ? place + number : place + steps - number
                    try stepFromRow(from, by: direction, in: view)
                    XCTAssertEqual(view.keyboardIndex, from + direction)
                }
                if direction == 1 { XCTAssertFalse(view.givenRows.contains(place), "VoiceOver keeps the rows it left far behind") }
            }
        }
    }

    /// Jumps to the list's last heading and to its first arrive there, and VoiceOver goes on from both.
    func testVoiceOverGoesToBothEnds() throws {
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            settle(hostingView, seconds: 0.2)
            for (index, direction) in [(2_999, -1), (0, 1)] {
                let end = try XCTUnwrap(direction == 1 ? givenElements(of: view).first : givenElements(of: view).last)
                XCTAssertEqual(end.index, index)
                VoiceOverLanding.shared.voiceOverLanded(on: end)
                XCTAssertTrue(isInView(index, of: view), "Row \(index) is out of view")
                for number in 0..<5 { try stepFromRow(index + number * direction, by: direction, in: view) }
            }
        }
    }

    /// The rows in view are there for a client that asks about them, such as Voice Control, wherever the pointer scrolled to,
    /// and VoiceOver keeps those around its place.
    func testScrollingBringsTheRowsInView() throws {
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            settle(hostingView, seconds: 0.2)
            view.scrollToRow(400, centered: true)
            settle(hostingView, seconds: 0.2)
            XCTAssertTrue(isInView(400, of: view))
            XCTAssertTrue(view.givenRows.contains(integersIn: 395...405), "\(view.givenRows)")
            XCTAssertTrue(view.givenRows.contains(integersIn: (1_550 - LongListRule.arrivalReach)...(1_550 + LongListRule.arrivalReach)))
            XCTAssertEqual(try readList(in: hostingView).rows.count, view.givenRows.count)
        }
    }

    /// Where the system doesn't tell the app where VoiceOver is, VoiceOver has every row.
    func testVoiceOverHasEveryRowWhereItsPlaceIsUnknown() throws {
        let hears = VoiceOverLanding.hearsLandings
        VoiceOverLanding.hearsLandings = false
        defer { VoiceOverLanding.hearsLandings = hears }
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { _, view in
            XCTAssertEqual(view.givenRows, IndexSet(0..<3_000))
        }
    }

    /// Pressing a heading far down goes to it.
    func testPressingAHeadingGoesToIt() throws {
        let reader = makeLongBookReader()
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            XCTAssertTrue(try row(2_440, in: hostingView).perform(kAXPressAction))
            let heading = reader.headings[2_440]
            XCTAssertTrue(waitUntil(timeout: 10) {
                reader.currentChapterIndex == heading.chapterIndex && reader.currentCharacterOffset == heading.characterOffset
            }, "Went to chapter \(reader.currentChapterIndex), offset \(reader.currentCharacterOffset)")
        }
    }

    /// Skipping a section renames its row and its command, and VoiceOver's element stays the same.
    func testSkippingASectionKeepsItsRow() throws {
        let reader = makeLongBookReader()
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            let row = try row(7, in: hostingView)
            let skip = try XCTUnwrap(row.accessibilityCustomActions().last)
            XCTAssertTrue(skip.perform())
            XCTAssertTrue(waitUntil(timeout: 10) { row.accessibilityLabel()?.hasPrefix("Skipped, Page 7 of part 1") == true })
            XCTAssertEqual(row.accessibilityCustomActions().map(\.name), ["Go To", "Include Section"])
            XCTAssertEqual(reader.skippedHeadingIDs, [reader.headings[7].id])
        }
    }

    /// The level filter shows fewer rows in the same list, and VoiceOver, which is on the filter, isn't called to a row again.
    func testTheLevelFilterKeepsTheList() throws {
        let reader = makeLongBookReader(openAt: 1_500)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            for (level, count) in [(1, 30), (HeadingNavigatorView.deepestFilterLevel, 3_000)] {
                let title = HeadingNavigatorView.filterChoiceTitle(maximumLevel: level)
                let choice = try XCTUnwrap(clientRadioButtons(in: hostingView).first { $0.label == title }, title)
                choice.performClick(nil)
                XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == count }, "\(title) shows \(view.elements.count) rows")
                let (list, rows) = try readList(in: hostingView)
                XCTAssertTrue(IndexSet(rows.keys).isSuperset(of: [0, count - 1]))
                XCTAssertEqual(list.accessibilityLabel(), HeadingNavigatorView.listLabel(headingCount: count))
                XCTAssertTrue(listView(in: hostingView) === view, "\(title) made another list")
                XCTAssertEqual(rows.values.filter { $0.accessibilityIdentifier() == voiceOverFocusID }.count, 0)
            }
        }
    }

    /// Current Heading brings the list, VoiceOver and the keyboard back to the heading being read, where the book has got to since
    /// the sheet opened, each time it is chosen (FR119). Under a level filter that is the last heading shown before the place.
    func testCurrentHeadingReturnsToTheHeadingBeingRead() throws {
        let asked = askedElements()
        defer { asked.end() }
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[1_550])
            reader.navigateToHeading(reader.headings[1_720])
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == 17 })
            settle(hostingView, seconds: 0.3)
            XCTAssertEqual(asked.elements, [], "The book moved VoiceOver")

            /// Chooses Current Heading, VoiceOver having gone off to the list's row `far`, and checks that all come to row `index`.
            @MainActor func choose(from far: Int, expecting index: Int, _ line: UInt = #line) throws {
                VoiceOverLanding.shared.voiceOverLanded(on: view.elements[far])
                let button = try currentHeadingButton(in: hostingView)
                asked.elements = []
                button.perform(kAXPressAction)
                XCTAssertTrue(waitUntil(timeout: 10) { !asked.elements.isEmpty }, "VoiceOver was never asked", line: line)
                XCTAssertEqual(asked.elements.map { ($0 as? LongListElement)?.index }, [index], line: line)
                // Before VoiceOver comes, for whoever reads by sight.
                XCTAssertTrue(waitUntil(timeout: 10) { isInView(index, of: view) }, "Row \(index) is out of view", line: line)
                VoiceOverLanding.shared.voiceOverLanded(on: view.elements[index])
                XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view && view.keyboardIndex == index }, line: line)
            }
            try choose(from: 2_999, expecting: 1_720)
            try choose(from: 0, expecting: 1_720)
            try expectTheNameAgain(from: currentHeadingButton(in: hostingView), asked)
            let title = HeadingNavigatorView.filterChoiceTitle(maximumLevel: 1)
            try XCTUnwrap(clientRadioButtons(in: hostingView).first { $0.label == title }, title).performClick(nil)
            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 30 })
            try choose(from: 29, expecting: 17)
        }
    }

    /// The same in a book with a few headings, where the element VoiceOver was on stays the one it was.
    func testCurrentHeadingReturnsInAShortListToo() throws {
        let asked = askedElements()
        defer { asked.end() }
        let reader = makeLongBookReader(parts: 2, openAt: 3)
        defer { reader.close() }
        try withSheet(HeadingNavigatorView(viewModel: reader)) { hostingView in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(waitUntil(timeout: 10) { !clientElements(in: hostingView).isEmpty && VoiceOverLanding.markedElement(in: window) != nil })
            let openingRow = try XCTUnwrap(VoiceOverLanding.markedElement(in: window) as? NSObject)
            VoiceOverLanding.shared.voiceOverLanded(on: openingRow)
            reader.navigateToHeading(reader.headings[150])
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == 1 })
            // The sheet hears of the book's place a turn later.
            settle(hostingView, seconds: 0.3)
            for time in 1...2 {
                let button = try currentHeadingButton(in: hostingView)
                asked.elements = []
                button.perform(kAXPressAction)
                XCTAssertTrue(waitUntil(timeout: 10) { !asked.elements.isEmpty }, "VoiceOver was never asked, time \(time)")
                let row = try XCTUnwrap(asked.elements.first as AnyObject?)
                let label = row.accessibilityLabel?() ?? ""
                XCTAssertTrue(label.hasPrefix("Page 50 of part 2"), label)
                let list = try XCTUnwrap(clientElements(in: hostingView).first { $0.role == "AXScrollArea" })
                let shown = clientElements(in: hostingView).first { $0.accessibilityLabel() == label }
                XCTAssertTrue(waitUntil(timeout: 10) { list.frame.contains(shown?.frame ?? .null) }, "The row isn't in view, time \(time)")
            }
            XCTAssertTrue(VoiceOverLanding.window(of: openingRow) === window, "The row VoiceOver was on was made anew under it")
            VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(asked.elements.first))
            try expectTheNameAgain(from: currentHeadingButton(in: hostingView), asked)
        }
    }

    /// A sheet that opens doesn't begin in the list, which lies above its other controls once it is scrolled far down: VoiceOver
    /// would begin there too, before it is brought to the current heading, and break off as it says it. Tab goes there later.
    func testASheetDoesntBeginInTheList() throws {
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(view.acceptsFirstResponder)
            XCTAssertFalse(view.canBecomeKeyView)

            let shown = ShownWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
            shown.isReleasedWhenClosed = false
            view.removeFromSuperview()
            shown.contentView?.addSubview(view)
            XCTAssertTrue(view.canBecomeKeyView)
        }
    }

    /// The keyboard comes into the list at the row VoiceOver is on, which VoiceOver isn't told of, or it would say the row again
    /// from its start. It hears of every other row the keyboard goes to.
    func testTheKeyboardDoesntMakeVoiceOverRepeatItsRow() throws {
        var told: [NSObject] = []
        let teller = VoiceOverLanding.keyboardTeller
        VoiceOverLanding.keyboardTeller = { told.append($0) }
        defer { VoiceOverLanding.keyboardTeller = teller }
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[1_553])
            XCTAssertTrue(window.makeFirstResponder(view))
            XCTAssertEqual(view.keyboardIndex, 1_553)
            view.takeKeyboard()
            XCTAssertEqual(view.keyboardIndex, 1_550)
            window.sendEvent(try XCTUnwrap(keyDown(.downArrow, in: window)))
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[1_551])
            view.takeKeyboard()
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[1_550])
            view.takeKeyboard()
            XCTAssertEqual(told.map { ($0 as? LongListElement)?.index }, [1_550, 1_551, 1_550])
        }
    }

    /// VoiceOver sets the keyboard to each row on its way there, in a short list too. From then on the keys act on that row.
    /// VoiceOver is told of each, as of a row that a key moves the keyboard to, or it wouldn't follow back to the last row it was told of (B240).
    func testTheKeyboardGoesAlongWithVoiceOver() throws {
        var told: [NSObject] = []
        let teller = VoiceOverLanding.keyboardTeller
        VoiceOverLanding.keyboardTeller = { told.append($0) }
        defer { VoiceOverLanding.keyboardTeller = teller }
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertFalse(window.firstResponder === view)
            for index in [1_551, 1_552, 2_999] {
                let row = try row(index, in: hostingView)
                XCTAssertTrue(row.set(kAXFocusedAttribute, to: kCFBooleanTrue), "Row \(index) can't take the keyboard")
                XCTAssertTrue(window.firstResponder === view)
                XCTAssertEqual(view.keyboardIndex, index)
                XCTAssertEqual(row.attribute(kAXFocusedAttribute) as? Bool, true)
                XCTAssertTrue(isInView(index, of: view), "Row \(index) is out of view")
            }
            let ownRows = [1_551, 1_552, 2_999].map { view.elements[$0].mainButton }
            XCTAssertEqual(told, ownRows)
            window.sendEvent(try XCTUnwrap(keyDown(.upArrow, in: window)))
            XCTAssertEqual(view.keyboardIndex, 2_998)
            XCTAssertEqual(told, ownRows + [view.elements[2_998].mainButton])
            window.sendEvent(try XCTUnwrap(keyDown(.return, in: window)))
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == 29 })
        }
    }

    /// Where VoiceOver came into the sheet over the window beneath, the app gives the row the keyboard to bring VoiceOver there
    /// (B240). It is told then, and again where the row has lost the keyboard and gets it back.
    func testTheAppsMoveOfTheKeyboardBringsVoiceOver() throws {
        var told: [NSObject] = []
        let teller = VoiceOverLanding.keyboardTeller
        VoiceOverLanding.keyboardTeller = { told.append($0) }
        defer { VoiceOverLanding.keyboardTeller = teller }
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            // SwiftUI shows its elements once a client has asked for them, which no earlier test need have done.
            XCTAssertTrue(waitUntil(timeout: 10) { !clientElements(in: hostingView).isEmpty && VoiceOverLanding.markedElement(in: window) != nil })
            let marked = try XCTUnwrap(VoiceOverLanding.markedElement(in: window))
            VoiceOverLanding.placeKeyboard(on: marked, in: window)
            XCTAssertEqual(view.keyboardIndex, 1_550)
            XCTAssertEqual(told, [view.elements[1_550].mainButton])

            let row = view.elements[1_550].mainButton
            XCTAssertTrue(row.isAccessibilityFocused(), "The row doesn't say that it has the keyboard")
            window.makeFirstResponder(nil)
            XCTAssertFalse(row.isAccessibilityFocused(), "The row still says that it has the keyboard")
            VoiceOverLanding.placeKeyboard(on: marked, in: window)
            XCTAssertTrue(row.isAccessibilityFocused(), "The row did not get the keyboard back")
            XCTAssertEqual(told, [row, row])
        }
    }

    /// Current Heading, once VoiceOver has gone on through the rows, the keyboard with it. VoiceOver never followed to the row that it was
    /// told of last, here the heading as the sheet opened (B240). So it is told of each row that it takes the keyboard to.
    func testVoiceOverIsToldOfItsRowBeforeTheKeyboardBringsItToTheHeadingAgain() {
        withListWhoseHeadingWasTold { window, view, told in
            view.elements[8].setAccessibilityFocused(true)
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[8])
            XCTAssertEqual(told(), ["Row 5", "Row 8"])

            VoiceOverLanding.shared.markedElementAppeared(in: window, takesKeyboard: {})
            XCTAssertEqual(told(), ["Row 5", "Row 8", "Row 5"])
            XCTAssertEqual(view.keyboardIndex, 5)
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[5])
        }
    }

    /// After a Delete the keyboard is on the next row already, the one that VoiceOver is to come to. It stays there, and VoiceOver is told of
    /// the row at once, and only once (B240).
    func testVoiceOverIsToldOnceOfTheRowAfterADeletedOne() {
        withListWhoseHeadingWasTold { window, view, told in
            view.show(bareContents((0..<300).filter { $0 != 5 }.map { "Row \($0)" }, landingIndex: 5))
            VoiceOverLanding.shared.markedElementAppeared(in: window, takesKeyboard: {})
            XCTAssertTrue(window.firstResponder === view, "The keyboard left the list, whose next row has it already")
            XCTAssertEqual(told(), ["Row 5", "Row 6"])
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[5])
        }
    }

    /// Runs `body` with a bare list whose sixth row, "Row 5", is the one that VoiceOver is to come to. The keyboard has brought it there, as in a
    /// sheet that it entered from beneath. The last value given to `body` tells the names of the rows that VoiceOver was told of so far.
    private func withListWhoseHeadingWasTold(_ body: (_ window: SilentTestWindow, _ view: LongListElementsView, _ told: () -> [String?]) -> Void) {
        let (front, runs, mover, teller) = (
            VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.keyboardMover, VoiceOverLanding.keyboardTeller
        )
        defer {
            (VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns, VoiceOverLanding.keyboardMover, VoiceOverLanding.keyboardTeller) =
                (front, runs, mover, teller)
        }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.voiceOverRuns = { true }
        VoiceOverLanding.keyboardMover = VoiceOverLanding.placeKeyboard
        var told: [String?] = []
        VoiceOverLanding.keyboardTeller = { told.append(($0 as? LongListElement)?.accessibilityLabel()) }
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        view.show(bareContents((0..<300).map { "Row \($0)" }, landingIndex: 5))
        VoiceOverLanding.placeKeyboard(on: view.elements[5], in: window)
        VoiceOverLanding.shared.voiceOverLanded(on: view.elements[5])
        body(window, view) { told }
    }

    /// In Bookmarks VoiceOver sets the keyboard to each button on its way there, Edit Note and Delete too, and is told of that very button: told
    /// of the row, it could be taken off Delete (B240). A row's group takes no keyboard, and VoiceOver is told nothing there.
    func testVoiceOverIsToldOfEachOfABookmarksButtons() throws {
        var told: [NSObject] = []
        let teller = VoiceOverLanding.keyboardTeller
        VoiceOverLanding.keyboardTeller = { told.append($0) }
        defer { VoiceOverLanding.keyboardTeller = teller }
        let reader = makeLongBookReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            told = []
            let group = view.elements[501], buttons = try XCTUnwrap(group.accessibilityChildren() as? [LongListElement])
            XCTAssertEqual(buttons.count, BookmarkCommand.allCases.count)
            group.setAccessibilityFocused(true)
            XCTAssertEqual(told, [], "Told at the group")
            XCTAssertEqual(view.keyboardIndex, 500)
            for (stop, button) in buttons.enumerated() {
                button.setAccessibilityFocused(true)
                XCTAssertEqual(told.last, button, "Not told at \(button.accessibilityLabel() ?? "nothing")")
                XCTAssertTrue(button.isAccessibilityFocused())
                XCTAssertTrue(view.accessibilityFocusedUIElement as? NSObject === button)
                XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [501, stop])
            }
            XCTAssertEqual(told, buttons)
        }
    }

    /// From a bookmark the listener steps back to the Delete of the one before it and presses it. The next bookmark is the one they came
    /// from, of which VoiceOver was told before. It is told of Delete in between, or it would come back late (B248).
    func testAStepBackToDeleteLeavesVoiceOverFreeToReturn() throws {
        var told: [NSObject] = []
        let teller = VoiceOverLanding.keyboardTeller
        VoiceOverLanding.keyboardTeller = { told.append($0) }
        defer { VoiceOverLanding.keyboardTeller = teller }
        let reader = makeLongBookReader(openAt: 3, bookmarks: 5)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            told = []
            let rows = view.elements
            guard rows.count == 5 else { return XCTFail("\(rows.count) bookmarks are listed") }
            let next = rows[3].mainButton, delete = try XCTUnwrap(rows[2].accessibilityChildren()?.last as? LongListElement)
            for element in [next, delete] {
                element.setAccessibilityFocused(true)
                VoiceOverLanding.shared.voiceOverLanded(on: element)
            }
            XCTAssertTrue(delete.accessibilityPerformPress())
            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 4 && told.last === next }, "VoiceOver wasn't told of the next bookmark")
            XCTAssertEqual(told, [next, delete, next])
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [2, 0])
        }
    }

    /// As VoiceOver, which is in the sheet, is led to a bookmark by the keyboard, the bookmark is listed under the number that it has from then
    /// on. The panel's copy of the reader comes a turn after the request (`ReaderSnapshot`): after a Delete the next bookmark still had its old
    /// number then, and one just added wasn't listed, so VoiceOver was led nowhere and nothing asked it again.
    func testVoiceOverIsLedToABookmarkAsItIsListedNow() throws {
        let asked = askedElements(), mover = VoiceOverLanding.keyboardMover
        var led: [String] = []
        VoiceOverLanding.keyboardMover = { target, _ in led.append(((target as AnyObject).accessibilityLabel?() ?? nil) ?? "a control without a name") }
        defer {
            VoiceOverLanding.keyboardMover = mover
            asked.end()
        }
        let reader = makeLongBookReader(openAt: 3, bookmarks: 5)
        defer { reader.close() }
        try recordingAnnouncements {
            try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
                /// Waits until VoiceOver has been led somewhere, and checks that it was to bookmark `number` first.
                @MainActor func expectToBeLed(toBookmark number: Int, after deed: String) {
                    XCTAssertTrue(waitUntil(timeout: 10) {
                        hostingView.layoutSubtreeIfNeeded()
                        return !led.isEmpty
                    }, "\(deed): VoiceOver was led nowhere")
                    XCTAssertEqual(led.first?.hasPrefix("Bookmark \(number),"), true, "\(deed): \(led)")
                }
                // SwiftUI makes its elements at a client's question, as VoiceOver's.
                _ = clientElements(in: hostingView)
                let delete = try XCTUnwrap(view.elements.dropFirst().first?.accessibilityChildren()?.last as? LongListElement)
                settle(hostingView, seconds: 0.3)
                // On the marked row VoiceOver has come into the sheet, and the keyboard leads at once from then on.
                VoiceOverLanding.shared.voiceOverLanded(on: view.elements[3].mainButton)
                VoiceOverLanding.shared.voiceOverLanded(on: delete)
                led = []
                XCTAssertTrue(delete.accessibilityPerformPress())
                expectToBeLed(toBookmark: 2, after: "Delete")

                VoiceOverLanding.shared.voiceOverLanded(on: hostingView)
                try pressButton(named: BookmarkPanelView.addBookmarkTitle, in: hostingView)
                XCTAssertTrue(waitUntil(timeout: 10) {
                    hostingView.layoutSubtreeIfNeeded()
                    return self.listView(in: hostingView) == nil && !self.editableTextFields(in: hostingView).isEmpty
                }, "The note's field never came")
                VoiceOverLanding.shared.voiceOverLanded(on: hostingView)
                led = []
                try pressButton(named: BookmarkPanelView.addTitle, in: hostingView)
                expectToBeLed(toBookmark: 5, after: "Add")
            }
        }
    }

    /// While Down Arrow is held, VoiceOver lands on rows that the keyboard has left again. The keyboard doesn't go back to them.
    func testVoiceOverComingLateDoesntCallTheKeyboardBack() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        view.show(bareContents((0..<300).map { "Row \($0)" }))
        XCTAssertTrue(window.makeFirstResponder(view))
        let down = try XCTUnwrap(keyDown(.downArrow, in: window))
        for _ in 0..<4 { window.sendEvent(down) }
        VoiceOverLanding.shared.voiceOverLanded(on: view.elements[2])
        XCTAssertEqual(view.keyboardIndex, 4)
        VoiceOverLanding.shared.voiceOverLanded(on: view.elements[4])
        // From here on VoiceOver goes its own way, and the keyboard with it.
        VoiceOverLanding.shared.voiceOverLanded(on: view.elements[2])
        XCTAssertEqual(view.keyboardIndex, 2)
    }

    // MARK: - The Keyboard

    /// With Keyboard Navigation on, Tab goes from a bookmark to its Edit Note and its Delete, and Shift-Tab goes back, without VoiceOver too.
    /// Return presses the one the keyboard is on. An arrow goes to the next bookmark itself, so that Return deletes nothing after it.
    func testTabGoesToTheButtonsBesideABookmark() throws {
        let goes = LongListElementsView.tabGoesToButtons
        defer { LongListElementsView.tabGoesToButtons = goes }
        let reader = makeLongBookReader(openAt: 3, bookmarks: 6)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(waitUntil(timeout: 10) { window.firstResponder === view }, "The keyboard never came")
            @MainActor func press(_ key: KeyEquivalent, isShifted: Bool = false) throws {
                window.sendEvent(try XCTUnwrap(keyDown(key, in: window, isShifted: isShifted)))
            }
            LongListElementsView.tabGoesToButtons = { true }
            for stop in [1, 2] {
                try press(.tab)
                XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [3, stop])
            }
            try press(.tab, isShifted: true)
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [3, 1])
            try press(.tab)
            let kept = reader.bookmarks.map(\.id).enumerated().filter { $0.offset != 3 }.map(\.element)
            try press(.return)
            XCTAssertTrue(waitUntil(timeout: 10) { reader.bookmarks.map(\.id) == kept && view.elements.count == 5 })
            XCTAssertEqual(view.keyboardStop, 0, "Another Return would delete the next bookmark too")

            try press(.tab)
            try press(.downArrow)
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [4, 0])
            XCTAssertEqual((window as? SilentTestWindow)?.keysNoViewTook, 0)
        }
    }

    /// Without Keyboard Navigation, Tab leaves the list, whose menu has the row's commands, and so it does after a row's last button and
    /// from a list whose rows have no other.
    func testTabLeavesTheListAfterTheLastButton() throws {
        let goes = LongListElementsView.tabGoesToButtons
        defer { LongListElementsView.tabGoesToButtons = goes }
        for (reaches, buttons, tabs) in [(false, 2, 0), (true, 2, 2), (true, 0, 0)] {
            LongListElementsView.tabGoesToButtons = { reaches }
            let (window, view) = makeBareList()
            defer { takeDown(window) }
            view.show(bareContents(["Row 0", "Row 1"], sideButtons: buttons))
            XCTAssertTrue(window.makeFirstResponder(view))
            let tab = try XCTUnwrap(keyDown(.tab, in: window))
            for _ in 0..<tabs { window.sendEvent(tab) }
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [0, tabs])
            let taken = KeyTaker()
            view.nextResponder = taken
            view.keyDown(with: tab)
            XCTAssertEqual(taken.count, 1, "Tab stayed in the list, with \(buttons) buttons beside a row")
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [0, tabs])
        }
    }

    /// Coming back by Shift-Tab, the keyboard begins at the last of a row's buttons, as in any window, and by Tab at the row's own.
    func testShiftTabComesInAtTheRowsLastButton() {
        let goes = LongListElementsView.tabGoesToButtons
        defer { LongListElementsView.tabGoesToButtons = goes }
        LongListElementsView.tabGoesToButtons = { true }
        for (comesBack, stop) in [(false, 0), (true, 2)] {
            let window = ShownWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 340), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { takeDown(window) }
            let (scrollView, field) = (LongListScrollView(), NSTextField(string: "Another control"))
            scrollView.frame = NSRect(x: 0, y: 0, width: 300, height: 300)
            field.frame = NSRect(x: 0, y: 310, width: 300, height: 24)
            window.contentView?.addSubview(scrollView)
            window.contentView?.addSubview(field)
            let view = scrollView.list
            view.show(bareContents(["Row 0", "Row 1"], sideButtons: 2))
            (field.nextKeyView, view.nextKeyView) = (view, field)
            XCTAssertTrue(window.makeFirstResponder(field))
            if comesBack { window.selectKeyView(preceding: field) } else { window.selectKeyView(following: field) }
            XCTAssertTrue(window.firstResponder === view, "The keyboard went to \(String(describing: window.firstResponder))")
            XCTAssertEqual([view.keyboardIndex, view.keyboardStop], [0, stop])
        }
    }

    /// Tab leaves the list for a control. It went to the scroll bar first, where a listener hears nothing of use (FU105).
    func testTabDoesntStopAtTheScrollBar() throws {
        let reader = makeLongBookReader(openAt: 3)
        defer { reader.close() }
        try withOpenWindow(HeadingNavigatorView(viewModel: reader)) { view in
            let window = try XCTUnwrap(view.window)
            for goes in [window.selectKeyView(following:), window.selectKeyView(preceding:)] {
                XCTAssertTrue(window.makeFirstResponder(view))
                goes(view)
                XCTAssertFalse(window.firstResponder is NSScroller, "Tab went to the scroll bar")
            }
            XCTAssertEqual(view.enclosingScrollView?.verticalScroller?.acceptsFirstResponder, false)
        }
    }

    /// An assistive tool other than VoiceOver asks for a row to be brought into view, as Voice Control may. AppKit said yes and did nothing (FU101).
    func testAnAssistiveToolScrollsToARow() throws {
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let rows = try readList(in: hostingView).rows
            for index in [2_999, 0, 1_560] {
                XCTAssertFalse(isInView(index, of: view), "Row \(index) is in view before")
                XCTAssertEqual(rows[index]?.perform("AXScrollToVisible"), true, "Row \(index)")
                XCTAssertTrue(waitUntil(timeout: 10) { self.isInView(index, of: view) }, "Row \(index) is out of view")
            }
        }
    }

    /// The keys go through every row, bring it into view, and press it.
    func testTheKeysGoThroughEveryRow() throws {
        let reader = makeLongBookReader(openAt: 1_550)
        defer { reader.close() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, view in
            let window = try XCTUnwrap(hostingView.window)
            XCTAssertTrue(window.makeFirstResponder(view))
            XCTAssertEqual(view.keyboardIndex, 1_550, "The keyboard begins where VoiceOver lands")

            // Down to the last row that is still wholly in view with the first one at the top.
            let top = view.screenFrame(ofRow: 1_550).maxY
            let page = try XCTUnwrap((1...100).last { top - view.screenFrame(ofRow: 1_550 + $0).minY <= view.visibleRect.height })
            let steps: [(key: KeyEquivalent, row: Int)] = [
                (.downArrow, 1_551), (.upArrow, 1_550), (.pageDown, 1_550 + page), (.pageUp, 1_550),
                (.home, 0), (.upArrow, 0), (.end, 2_999), (.downArrow, 2_999),
            ]
            for step in steps {
                window.sendEvent(try XCTUnwrap(keyDown(step.key, in: window)))
                XCTAssertEqual(view.keyboardIndex, step.row)
                hostingView.layoutSubtreeIfNeeded()
                XCTAssertTrue(isInView(step.row, of: view), "Row \(step.row) is out of view")
                XCTAssertTrue(givenElements(of: view).contains { $0 === view.elements[step.row] }, "VoiceOver has no row \(step.row)")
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
        let reader = makeLongBookReader()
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
            XCTAssertEqual(step(.next, from: 0, typed: "page\u{A0}40 of part 25"), 2_440, "Any kind of space or mark finds it")
        }
    }

    // MARK: - Bookmarks

    /// VoiceOver finds every bookmark as a group of its three buttons, with a short list's words and commands, and the keyboard
    /// comes to the one nearest the place.
    func testVoiceOverFindsEveryBookmarkAndItsButtons() throws {
        let reader = makeLongBookReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            let asked = Date()
            let rows = try readList(in: hostingView).rows
            let labels = rows.mapValues { $0.accessibilityChildren().map { $0.accessibilityLabel() ?? "" } }
            XCTAssertLessThan(Date().timeIntervalSince(asked), Self.patience, "The list answers slowly")

            let panel = BookmarkPanelView(viewModel: reader)
            XCTAssertEqual(IndexSet(rows.keys), LongListRule.rowsGiven(around: 500, inView: 0..<0, of: 1_000, arriving: true))
            XCTAssertEqual(Set(rows.values.map(\.role)), ["AXGroup"])
            for (index, row) in rows {
                let bookmark = reader.bookmarks[index], label = panel.bookmarkRow(for: bookmark).bookmarkAccessibilityLabel
                XCTAssertEqual(row.accessibilityLabel(), label)
                XCTAssertEqual(labels[index], [label] + BookmarkCommand.rowButtons.map { $0.buttonLabel(forBookmarkNumber: bookmark.number) })
            }
            XCTAssertEqual(rows[501]?.accessibilityCustomActions().map(\.name), BookmarkCommand.allCases.map(\.title))
            let landing = try XCTUnwrap(rows[500]?.accessibilityChildren().first)
            XCTAssertEqual(landing.accessibilityIdentifier(), voiceOverFocusID)
            XCTAssertEqual(landing.accessibilityHelp(), BookmarkRow.hint)
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            XCTAssertEqual(view.keyboardIndex, 500)
        }
    }

    /// VoiceOver stays inside a group, at its last button too, until the listener leaves it (VO-Shift-Up Arrow), and then goes from group to
    /// group. So each bookmark's group lies in the list itself, right above the next one's, and its buttons in it from the first to the last:
    /// with a gap in that, a listener would be stuck in one bookmark (FU105).
    func testVoiceOverHasAWayFromEachBookmarkToTheNext() throws {
        let reader = makeLongBookReader(openAt: 3, bookmarks: 5)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { _, view in
            let list = try XCTUnwrap(view.enclosingScrollView), groups = givenElements(of: view)
            XCTAssertEqual(groups, view.elements)
            XCTAssertEqual(list.accessibilityChildren()?.compactMap { $0 as? LongListElement }, groups)
            for (group, next) in zip(groups, groups.dropFirst()) {
                XCTAssertEqual(group.accessibilityFrame().minY, next.accessibilityFrame().maxY, accuracy: 0.01)
            }
            for group in groups {
                let name = group.accessibilityLabel() ?? "nothing"
                XCTAssertTrue(group.accessibilityParent() as? NSObject === list, name)
                let buttons = try XCTUnwrap(group.accessibilityChildren() as? [LongListElement], name)
                XCTAssertEqual(buttons.map { $0.accessibilityRole() }, Array(repeating: .button, count: BookmarkCommand.allCases.count), name)
                for (button, next) in zip(buttons, buttons.dropFirst()) {
                    XCTAssertEqual(button.accessibilityFrame().maxX, next.accessibilityFrame().minX, accuracy: 0.01, name)
                }
                for button in buttons {
                    XCTAssertTrue(button.accessibilityParent() as? NSObject === group, name)
                    XCTAssertEqual(button.accessibilityChildren()?.count, 0, name)
                    XCTAssertTrue(group.accessibilityFrame().contains(button.accessibilityFrame()), name)
                }
            }
        }
    }

    /// VoiceOver goes from one bookmark to the next on their groups. A press there goes to the bookmark, as one of its row's button
    /// does.
    func testPressingABookmarksGroupGoesToTheBookmark() {
        for count in [1_000, 5] {
            let reader = makeLongBookReader(bookmarks: count)
            defer { reader.close() }
            let bookmark = reader.bookmarks[3]
            let name = BookmarkPanelView(viewModel: reader).bookmarkRow(for: bookmark).bookmarkAccessibilityLabel
            withSheet(BookmarkPanelView(viewModel: reader)) { hostingView in
                /// The bookmark's group, once the list has it.
                @MainActor func group() -> ClientControl? {
                    clientElements(in: hostingView).first { $0.role == "AXGroup" && $0.accessibilityLabel() == name }
                }
                XCTAssertTrue(waitUntil(timeout: 10) { group() != nil }, "\(count) bookmarks")
                XCTAssertEqual(group()?.perform(kAXPressAction), true, "\(count) bookmarks")
                XCTAssertTrue(waitUntil(timeout: 10) { reader.currentCharacterOffset == bookmark.characterOffset }, "\(count) bookmarks")
            }
        }
    }

    /// Deleting a bookmark brings VoiceOver and the keyboard to the next one, whose element is the one it had, and the element
    /// of the deleted one stands for nothing.
    func testDeletingABookmarkGoesToTheNext() throws {
        let reader = makeLongBookReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            let (deleted, next) = (view.elements[500], view.elements[501])
            let delete = try XCTUnwrap(try row(500, in: hostingView).accessibilityChildren().last)
            XCTAssertEqual(delete.accessibilityLabel(), BookmarkCommand.delete.buttonLabel(forBookmarkNumber: 501))
            XCTAssertTrue(delete.perform(kAXPressAction))

            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 999 && view.contents?.landingIndex == 500 })
            XCTAssertEqual(reader.bookmarks.count, 999)
            XCTAssertTrue(view.elements[500] === next)
            XCTAssertNil(deleted.index)
            XCTAssertNil(deleted.accessibilityLabel())
            let row = try row(500, in: hostingView)
            XCTAssertEqual(row.accessibilityChildren().first?.accessibilityIdentifier(), voiceOverFocusID)
            XCTAssertTrue(waitUntil(timeout: 10) { view.keyboardIndex == 500 })
            XCTAssertTrue(hostingView.window?.firstResponder === view)
        }
    }

    /// After a note has been edited the list comes back at its bookmark, with the keyboard on it.
    func testTheListReturnsToAnEditedBookmark() throws {
        let reader = makeLongBookReader(bookmarks: 1_000)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, _ in
            let edit = try row(700, in: hostingView).accessibilityChildren()[1]
            XCTAssertEqual(edit.accessibilityLabel(), BookmarkCommand.editNote.buttonLabel(forBookmarkNumber: 701))
            XCTAssertTrue(edit.perform(kAXPressAction))
            XCTAssertTrue(waitUntil(timeout: 10) { clientElements(in: hostingView).contains { $0.role == "AXTextField" } })
            let cancel = try XCTUnwrap(clientControls(in: hostingView).first { $0.label == CommonWording.cancel })
            XCTAssertTrue(cancel.perform(kAXPressAction))

            XCTAssertTrue(waitUntil(timeout: 10) { self.listView(in: hostingView)?.contents?.landingIndex == 700 })
            let view = try XCTUnwrap(listView(in: hostingView))
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            XCTAssertEqual(view.keyboardIndex, 700)
            let (list, edited) = (try readList(in: hostingView).list, try row(700, in: hostingView))
            XCTAssertTrue(list.frame.contains(edited.frame), "\(edited.frame) isn't in \(list.frame)")
        }
    }

    // MARK: - Search in Book

    /// Hundreds of results are a long list too (B222), with a short list's words and no commands, and pressing one goes there.
    func testSearchInBookShowsHundredsOfResults() throws {
        let matches = 400
        var place: (chapter: Int, offset: Int)?
        let sheet = BookSearchView(
            chapterTexts: [String(repeating: "ferry boat ", count: matches)],
            chapterTitles: ["Crossings"],
            headings: [],
            bookTitle: "Ferry Timetables",
            totalCharacterCount: 11 * matches,
            totalWordCount: 2 * matches,
            currentWPM: 200,
            announce: { _ in },
            onNavigate: { place = ($0, $1) }
        )
        try withSheet(sheet) { hostingView in
            let field = try XCTUnwrap(descendants(of: hostingView, as: NSTextField.self).first { $0.isEditable })
            try typeReplacingText("boat", in: field, of: hostingView)
            XCTAssertTrue(waitUntil(timeout: 10) {
                hostingView.layoutSubtreeIfNeeded()
                return self.listView(in: hostingView)?.elements.count == matches
            })
            // The results in view are there before VoiceOver, which is in the field, comes to them.
            let view = try XCTUnwrap(listView(in: hostingView))
            XCTAssertTrue(waitUntil(timeout: 10) { view.givenRows.contains(integersIn: 0...2) }, "\(view.givenRows)")

            // VoiceOver goes far down, and after another search the list begins anew.
            VoiceOverLanding.shared.voiceOverLanded(on: view.elements[200])
            let former = view.elements[200]
            try typeReplacingText("ferry", in: field, of: hostingView)
            XCTAssertTrue(waitUntil(timeout: 10) { former.index == nil && view.elements.count == matches })
            XCTAssertNil(view.place)
            hostingView.layoutSubtreeIfNeeded()
            XCTAssertTrue(isInView(0, of: view), "The first result is out of view")

            try typeReplacingText("boat", in: field, of: hostingView)
            XCTAssertTrue(waitUntil(timeout: 10) { result(300, of: view)?.hasSuffix("at 75.1 percent of book") == true })
            let result = try row(300, in: hostingView)
            XCTAssertEqual(result.role, "AXButton")
            XCTAssertEqual(result.accessibilityLabel()?.hasSuffix("at 75.1 percent of book"), true, result.summary)
            XCTAssertEqual(result.accessibilityHelp(), BookSearchWording.resultHint)
            XCTAssertEqual(result.accessibilityCustomActions().count, 0)
            XCTAssertTrue(result.perform(kAXPressAction))
            XCTAssertTrue(waitUntil(timeout: 10) { place != nil })
            XCTAssertEqual(place?.chapter, 0)
            XCTAssertEqual(place?.offset, 300 * 11 + 6)
        }
    }

    // MARK: - Rows of Their Own Height

    /// A row is as high as its words need, however many lines that is, and the rows lie one under another where VoiceOver has them. So it
    /// is where the list opens, at both its ends, and after a scroll to anywhere.
    func testEachRowIsAsHighAsItsWordsNeed() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        let long = String(repeating: "The ferry is late again. ", count: 12)
        view.show(bareContents((0..<3_000).map { $0 % 5 == 0 ? "Row \($0). \(long)" : "Row \($0)" }, landingIndex: 1_500))
        /// Checks the drawn rows, which must fill the view.
        @MainActor func check(_ place: String) {
            window.contentView?.layoutSubtreeIfNeeded()
            let drawings = view.subviews.sorted { $0.frame.minY < $1.frame.minY }
            for (upper, lower) in zip(drawings, drawings.dropFirst()) { XCTAssertEqual(upper.frame.maxY, lower.frame.minY, accuracy: 0.01, place) }
            for drawing in drawings { XCTAssertEqual(drawing.frame.height, drawing.fittingSize.height, accuracy: 0.01, place) }
            XCTAssertGreaterThan(Set(drawings.map(\.frame.height)).count, 1, "\(place): the long rows are cut")
            XCTAssertLessThan(drawings.count, 60, place)
            let shown = view.visibleRect
            XCTAssertLessThanOrEqual(drawings.first?.frame.minY ?? .infinity, shown.minY, place)
            XCTAssertGreaterThanOrEqual(drawings.last?.frame.maxY ?? 0, min(shown.maxY, view.frame.maxY), place)
        }
        check("The opening")
        XCTAssertEqual(view.screenFrame(ofRow: 1_500).midY, window.convertToScreen(view.convert(view.visibleRect, to: nil)).midY, accuracy: 1)
        for index in [0, 2_999, 700, 705, 3] {
            view.scrollToRow(index)
            check("Row \(index)")
            XCTAssertTrue(isInView(index, of: view), "Row \(index) is out of view")
        }
        view.scrollToRow(2_999)
        XCTAssertEqual(view.visibleRect.maxY, view.frame.maxY, accuracy: 1, "The list goes on after its last row")
        view.scrollToRow(0)
        XCTAssertEqual(view.visibleRect.minY, 0, accuracy: 1)
    }

    /// Rows that prove higher than they were taken to be push nothing in view away: scrolled up from far down, each row that was in view
    /// moves by as much as the list was scrolled.
    func testRowsInViewStayWhileOthersAreMeasured() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        let long = String(repeating: "The ferry is late again. ", count: 12)
        view.show(bareContents((0..<3_000).map { $0 < 1_490 ? "Row \($0). \(long)" : "Row \($0)" }, landingIndex: 1_500))
        window.contentView?.layoutSubtreeIfNeeded()
        let clipView = try XCTUnwrap(view.enclosingScrollView?.contentView)
        for _ in 0..<20 {
            let before = view.screenFrame(ofRow: 1_495).maxY
            clipView.scroll(to: NSPoint(x: 0, y: clipView.bounds.minY - 20))
            XCTAssertEqual(view.screenFrame(ofRow: 1_495).maxY, before - 20, accuracy: 0.6)
        }
    }

    /// A scroll bar that stands beside the rows, as macOS has it with a mouse, takes its width from them as soon as they need it, and gives
    /// it back once they don't. So nothing of a row, such as Delete at its end, lies under the bar.
    func testTheRowsLeaveRoomForTheScrollBarBesideThem() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        let scrollView = try XCTUnwrap(view.enclosingScrollView)
        scrollView.scrollerStyle = .legacy
        for count in [300, 3, 300] {
            view.show(bareContents((0..<count).map { "Row \($0)" }))
            window.contentView?.layoutSubtreeIfNeeded()
            let width = scrollView.contentView.bounds.width
            XCTAssertEqual(width < scrollView.bounds.width, count == 300, "\(count) rows beside a bar: the view is \(width) wide")
            XCTAssertEqual(view.frame.width, width, "\(count) rows")
            XCTAssertEqual(Set(view.subviews.map(\.frame.width)), [width], "\(count) rows")
            view.scrollToRow(1)
            XCTAssertTrue(isInView(1, of: view), "\(count) rows: row 1 is out of view")
        }
    }

    /// A long note wraps in Bookmarks, a long heading in Headings, and a search result has its two lines.
    func testLongWordsWrapInEveryList() throws {
        let long = String(repeating: "The ferry is late again. ", count: 12)
        let heading = HeadingRow(heading: Heading(level: 3, text: long), isCurrent: false, infoText: "1:00")
        let bookmark = BookmarkRow(bookmark: Bookmark(number: 1, chapterIndex: 0, characterOffset: 0, label: long), headingText: "Crossings")
        let result = SearchResultRow(
            result: BookSearchResult(
                chapterIndex: 0, characterOffset: 0, matchedText: "ferry", contextSnippet: long, globalOffset: 0, locationTitle: "Crossings"
            ),
            displayMode: .percentage, totalCharacterCount: 10, totalWordCount: 2, currentWPM: 200
        )
        for (name, row, lowest) in [("Heading", AnyView(heading), 60.0), ("Bookmark", AnyView(bookmark), 90), ("Result", AnyView(result), 50)] {
            let list = LongList(
                items: [0], id: \.self, landing: LongListLanding(row: nil), rotorName: name, rotorLabel: { _ in name },
                describe: { _ in LongListRow(label: name, hint: "") }, row: { _ in row }
            )
            try withLongList(list) { hostingView, view in
                settle(hostingView, seconds: 0.1)
                XCTAssertGreaterThan(view.screenFrame(ofRow: 0).height, lowest, name)
                XCTAssertEqual(view.subviews.count, 1, name)
            }
        }
    }

    // MARK: - Rows That Come and Go

    /// Where the row that has the keyboard goes, the keyboard is on the one that took its place, and that one is drawn so:
    /// Return would press it.
    func testTheKeyboardsNextRowIsDrawnOnceItsOwnHasGone() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        var (names, drawn) = ((0..<300).map { "Row \($0)" }, String?.none)
        view.show(bareContents(names, drawn: { drawn = $0 }))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(view))
        window.sendEvent(try XCTUnwrap(keyDown(.downArrow, in: window)))
        XCTAssertEqual(drawn, "Row 1")

        names.remove(at: 1)
        view.show(bareContents(names, drawn: { drawn = $0 }))
        XCTAssertEqual(view.keyboardIndex, 1)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(drawn, "Row 2")
    }

    /// Where every row is a new one, as after another search, the keyboard is on none, and Return presses none. The next arrow
    /// key begins at the first row in view, and the keys go on from there.
    func testTheKeysGoOnWhereEveryRowIsNew() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        var (pressed, drawn) = ([String](), String?.none)
        view.show(bareContents((0..<300).map { "First \($0)" }))
        XCTAssertTrue(window.makeFirstResponder(view))
        view.show(bareContents((0..<300).map { "Second \($0)" }, pressed: { pressed.append($0) }, drawn: { drawn = $0 }))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertNil(view.keyboardIndex)
        XCTAssertNil(drawn)
        for key in [KeyEquivalent.return, .downArrow, .downArrow, .return] {
            window.sendEvent(try XCTUnwrap(keyDown(key, in: window)))
        }
        XCTAssertEqual(pressed, ["Second 1"])
        XCTAssertEqual(drawn, "Second 1")
        XCTAssertEqual(window.keysNoViewTook, 0)
    }

    /// Where a filter takes the row the list was at, the list is at the heading that row was under, and it is still there once
    /// every row is back: Tab comes in there. Where one row goes, as by a Delete, the next one has its place.
    func testTheListStaysWhereItWasWhenRowsGo() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        let all = (1...3).flatMap { part in ["Part \(part)"] + (1...99).map { "Page \($0) of part \(part)" } }
        /// Shows only the rows that `isShown` lets through, and says which one the list is at then.
        func placeShowing(_ isShown: (String) -> Bool) -> String? {
            let names = all.filter(isShown)
            view.show(bareContents(names))
            return view.place.map { names[$0] }
        }
        XCTAssertNil(placeShowing { _ in true })
        try XCTUnwrap(view.elements.dropFirst(150).first).voiceOverLanded()
        XCTAssertEqual(placeShowing { _ in true }, "Page 50 of part 2")
        XCTAssertEqual(placeShowing { $0.hasPrefix("Part") }, "Part 2")
        XCTAssertEqual(placeShowing { _ in true }, "Part 2")
        XCTAssertEqual(placeShowing { $0 != "Part 2" }, "Page 1 of part 2")

        // The last row has none after it.
        XCTAssertEqual(placeShowing { _ in true }, "Page 1 of part 2")
        try XCTUnwrap(view.elements.last).voiceOverLanded()
        XCTAssertEqual(placeShowing { $0 != "Page 99 of part 3" }, "Page 98 of part 3")
    }

    /// Another search brings other rows alone. The list begins anew then: its first row is in view, and Tab comes in there, however far
    /// down the list before had been scrolled.
    func testAListOfOtherRowsBeginsAtItsFirst() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        view.show(bareContents((0..<300).map { "First \($0)" }))
        window.contentView?.layoutSubtreeIfNeeded()
        view.scrollToRow(200)
        XCTAssertFalse(isInView(0, of: view))
        view.show(bareContents((0..<300).map { "Second \($0)" }))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue(isInView(0, of: view), "The list stayed scrolled down")
        XCTAssertTrue(window.makeFirstResponder(view))
        XCTAssertEqual(view.keyboardIndex, 0)
    }

    /// Changes that follow each other before the list is laid out, as a sync may bring them, move nothing that is in view.
    func testChangesBeforeALayoutMoveNothingInView() throws {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        var names = (0..<300).map { "Row \($0)" }
        view.show(bareContents(names))
        window.contentView?.layoutSubtreeIfNeeded()
        view.scrollToRow(100, centered: true)
        let before = view.screenFrame(ofRow: 100).minY
        for gone in ["Row 3", "Row 4", "Row 5"] {
            names.removeAll { $0 == gone }
            view.show(bareContents(names))
        }
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.screenFrame(ofRow: 97).minY, before, accuracy: 1)
    }

    /// VoiceOver can hold a row's element long after the list has closed. It keeps nothing of the list alive with it, such as the drawing,
    /// whose buttons hold the reader and its book.
    func testAnElementThatIsHeldKeepsNothingOfAClosedList() {
        weak var list: LongListElementsView?
        weak var drawing: NSView?
        var held: [LongListElement] = []
        autoreleasepool {
            let (window, view) = makeBareList()
            view.show(bareContents(["Row 0", "Row 1"]))
            window.contentView?.layoutSubtreeIfNeeded()
            (list, drawing, held) = (view, view.subviews.first, view.elements)
            XCTAssertNotNil(drawing)
            takeDown(window)
        }
        XCTAssertTrue(waitUntil(timeout: 10) { list == nil && drawing == nil }, "The list: \(list == nil), the drawing: \(drawing == nil)")
        XCTAssertEqual(held.count, 2)
    }

    /// A list that is out of its scroll view, as one that is being closed, answers with no row that has gone.
    func testAListOutOfItsScrollViewHasNoRowThatHasGone() {
        let (window, view) = makeBareList()
        defer { takeDown(window) }
        view.show(bareContents((0..<300).map { "Row \($0)" }))
        XCTAssertEqual(view.givenRows.last, 299)
        view.removeFromSuperview()
        view.show(bareContents(["Row 0", "Row 1"]))
        // Asked only then: without its rows in order, an answer would end the app.
        if view.givenRows.allSatisfy(view.elements.indices.contains) {
            XCTAssertEqual(view.accessibilityChildren()?.count, 0)
        } else {
            XCTFail("The list has \(view.elements.count) rows and still gives the rows \(Array(view.givenRows))")
        }
    }

    // MARK: - The Pointer

    /// A click on a row presses it, and a click on a picture beside it presses that button.
    func testAClickPressesARowOrAButtonBesideIt() throws {
        let reader = makeLongBookReader(openAt: 1_550, bookmarks: 1_000)
        defer { reader.close() }
        try withOpenWindow(HeadingNavigatorView(viewModel: reader)) { view in
            try click(at: 100, inRow: 1_552, of: view)
            let heading = try XCTUnwrap(reader.content?.chapters[15].headings[52])
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentCharacterOffset == heading.characterOffset }, "\(reader.currentCharacterOffset)")
            XCTAssertEqual(reader.currentChapterIndex, 15)
        }
        try withOpenWindow(BookmarkPanelView(viewModel: reader)) { view in
            // The nearest bookmark is the last of the thousand. Delete is the last button of a row.
            let deleted = reader.bookmarks[997]
            try click(at: -LongListElement.sideButtonWidth / 2 - LongListElement.spaceAfterButtons, inRow: 997, of: view)
            XCTAssertTrue(waitUntil(timeout: 10) { reader.bookmarks.count == 999 }, "\(reader.bookmarks.count)")
            XCTAssertFalse(reader.bookmarks.contains { $0.id == deleted.id })

            settle(view.window?.contentView, seconds: 0.2)
            let chosen = reader.bookmarks[996]
            try click(at: 100, inRow: 996, of: view)
            XCTAssertTrue(waitUntil(timeout: 10) { reader.currentCharacterOffset == chosen.characterOffset }, "\(reader.currentCharacterOffset)")
            XCTAssertEqual(reader.currentChapterIndex, chosen.chapterIndex)
            XCTAssertEqual(reader.bookmarks.count, 999)
        }
    }

    /// A click on Delete leaves the list where it is. The next bookmark comes under the pointer, as in a short list, so that a
    /// second click there deletes that one, and no other that was scrolled there.
    func testASecondClickOnDeleteDeletesTheNextBookmark() throws {
        let reader = makeLongBookReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        try withOpenWindow(BookmarkPanelView(viewModel: reader)) { view in
            let (place, deleted) = (view.screenFrame(ofRow: 501), reader.bookmarks.dropFirst(501).prefix(2).map(\.id))
            for count in [999, 998] {
                try click(at: -LongListElement.sideButtonWidth / 2 - LongListElement.spaceAfterButtons, inRow: 501, of: view)
                XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == count }, "\(view.elements.count) rows")
                settle(view.window?.contentView, seconds: 0.3)
                XCTAssertEqual(view.screenFrame(ofRow: 501), place, "Another row is under the pointer")
            }
            XCTAssertTrue(reader.bookmarks.allSatisfy { !deleted.contains($0.id) })
        }
    }

    /// VoiceOver has a row's buttons where they are drawn, also in a language written from right to left, whose rows end at the
    /// left: a click in the middle of the place it has for Delete deletes the bookmark.
    func testVoiceOverHasTheButtonsWhereTheyAreDrawn() throws {
        let reader = makeLongBookReader(openAt: 500, bookmarks: 1_000)
        defer { reader.close() }
        for (direction, count) in [(LayoutDirection.leftToRight, 999), (.rightToLeft, 998)] {
            try withOpenWindow(BookmarkPanelView(viewModel: reader).environment(\.layoutDirection, direction)) { view in
                let row = view.screenFrame(ofRow: 501)
                let element = try XCTUnwrap(view.elements.dropFirst(501).first)
                let buttons = try XCTUnwrap(element.accessibilityChildren() as? [LongListElement]).map { $0.accessibilityFrame() }
                let space = LongListElement.spaceAfterButtons
                XCTAssertEqual(buttons.map(\.width).reduce(space, +), row.width)
                let deletion = try XCTUnwrap(buttons.last)
                let isOutermost = direction == .rightToLeft ? deletion.minX == row.minX + space : deletion.maxX == row.maxX - space
                XCTAssertTrue(isOutermost, "\(direction): Delete is at \(deletion), its row at \(row)")
                try click(at: deletion.midX - row.minX, inRow: 501, of: view)
                XCTAssertTrue(waitUntil(timeout: 10) { reader.bookmarks.count == count }, "\(direction): \(reader.bookmarks.count) bookmarks")
            }
        }
    }

    /// A right click on a row offers the row's commands.
    func testARightClickOffersTheRowsCommands() throws {
        let reader = makeLongBookReader(openAt: 1_550, bookmarks: 1_000)
        defer { reader.close() }
        for (sheet, commands) in [
            (AnyView(HeadingNavigatorView(viewModel: reader)), ["Go To", "Skip Section"]),
            (AnyView(BookmarkPanelView(viewModel: reader)), BookmarkCommand.allCases.map(\.title)),
        ] {
            try withLongList(sheet) { hostingView, _ in
                settle(hostingView, seconds: 0.2)
                XCTAssertEqual(ShownMenuKeys.contextMenuItems(in: hostingView), commands)
            }
        }
    }

    /// The menu shows each command's picture, as the button beside the row does, and Delete in red.
    func testTheMenuHasPicturesAndARedDelete() throws {
        let reader = makeLongBookReader(bookmarks: 3)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { _, view in
            let items = try XCTUnwrap(view.elements[1].menu).items
            XCTAssertEqual(items.map(\.title), BookmarkCommand.allCases.map(\.title))
            XCTAssertTrue(items.allSatisfy { $0.image != nil }, "An item has no picture")
            let colours = items.map { $0.attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor }
            XCTAssertEqual(colours, [nil, nil, .systemRed])
        }
    }

    /// The menu that VoiceOver opens on a row offers the row's commands and does the one chosen, and while it waits for the
    /// choice the app's other work goes on, such as speech.
    func testTheMenuVoiceOverOpensHoldsUpNothing() throws {
        let reader = makeLongBookReader()
        defer { reader.close() }
        var workWentOn = false
        let menus = shownMenus(choosing: 1) {
            var ran = false
            DispatchQueue.main.async { ran = true }
            workWentOn = self.waitUntil { ran }
        }
        defer { menus.end() }
        try withLongList(HeadingNavigatorView(viewModel: reader)) { hostingView, _ in
            let heading = try XCTUnwrap(reader.headings.dropFirst(7).first)
            XCTAssertTrue(try row(7, in: hostingView).perform(kAXShowMenuAction))
            XCTAssertTrue(waitUntil(timeout: 10) { reader.skippedHeadingIDs == [heading.id] }, "The choice did nothing")
            XCTAssertEqual(menus.titles, [["Go To", "Skip Section"]])
            XCTAssertTrue(workWentOn, "The main queue waited for the menu")
        }
    }

    /// The Mac's key for a context menu opens the one of the row the keyboard is on. Without Keyboard Navigation, Tab comes to no
    /// button beside a row, and the keyboard alone deletes a bookmark by it.
    func testTheKeyForMenusOpensTheRowsOwn() throws {
        guard #available(macOS 15, *) else { throw XCTSkip("This macOS has no key for context menus") }
        let reader = makeLongBookReader(bookmarks: 400)
        defer { reader.close() }
        let delete = try XCTUnwrap(BookmarkCommand.allCases.firstIndex(of: .delete)), menus = shownMenus(choosing: delete)
        defer { menus.end() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            view.showContextMenuForSelection(nil)
            XCTAssertEqual(menus.titles, [], "The keyboard is on no row yet")

            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            hostingView.window?.sendEvent(try XCTUnwrap(keyDown(.downArrow, in: XCTUnwrap(hostingView.window))))
            let chosen = try XCTUnwrap(reader.bookmarks.dropFirst().first)
            view.showContextMenuForSelection(nil)
            XCTAssertEqual(menus.titles, [BookmarkCommand.allCases.map(\.title)])
            XCTAssertEqual(reader.bookmarks.count, 399)
            XCTAssertFalse(reader.bookmarks.contains { $0.id == chosen.id })
        }
    }

    /// With VoiceOver on a bookmark's Delete, Space deletes it, as pressing that button does. Once VoiceOver or the keyboard has
    /// moved on, Return goes to the bookmark the keyboard is on and deletes none.
    func testSpaceAndReturnPressTheButtonVoiceOverIsOn() throws {
        let runs = VoiceOverLanding.voiceOverRuns
        defer { VoiceOverLanding.voiceOverRuns = runs }
        VoiceOverLanding.voiceOverRuns = { true }
        let reader = makeLongBookReader(bookmarks: 400)
        defer { reader.close() }
        try withLongList(BookmarkPanelView(viewModel: reader)) { hostingView, view in
            XCTAssertTrue(waitUntil(timeout: 10) { hostingView.window?.firstResponder === view }, "The keyboard never came")
            /// Lets VoiceOver land on Delete of the row at `index`.
            @MainActor func landOnDelete(ofRow index: Int) throws {
                let buttons = try XCTUnwrap(view.elements.dropFirst(index).first?.accessibilityChildren())
                VoiceOverLanding.shared.voiceOverLanded(on: try XCTUnwrap(buttons.last as? LongListElement))
            }
            @MainActor func press(_ key: KeyEquivalent) throws {
                hostingView.window?.sendEvent(try XCTUnwrap(keyDown(key, in: XCTUnwrap(hostingView.window))))
            }
            /// Presses Return, which should go to the bookmark at `index`.
            @MainActor func returnGoes(toBookmark index: Int, _ line: UInt = #line) throws {
                let bookmark = reader.bookmarks[index]
                XCTAssertNotEqual(reader.currentChapterIndex, bookmark.chapterIndex, line: line)
                try press(.return)
                XCTAssertTrue(waitUntil(timeout: 10) { reader.currentChapterIndex == bookmark.chapterIndex }, "Return went nowhere", line: line)
                XCTAssertEqual(reader.bookmarks.count, 399, "Return deleted a bookmark", line: line)
            }
            let bookmarks = reader.bookmarks
            try landOnDelete(ofRow: 5)
            try press(.space)
            XCTAssertEqual(reader.bookmarks.map(\.id), bookmarks.map(\.id).filter { $0 != bookmarks[5].id })
            XCTAssertTrue(waitUntil(timeout: 10) { view.elements.count == 399 }, "\(view.elements.count) rows")

            // The keyboard goes on to the next row.
            try landOnDelete(ofRow: 250)
            try press(.downArrow)
            try returnGoes(toBookmark: 251)
            // VoiceOver goes on to another control of the sheet, while the keyboard stays in the list.
            try landOnDelete(ofRow: 100)
            VoiceOverLanding.shared.voiceOverLanded(on: NSButton(title: "Add Bookmark", target: nil, action: nil))
            try returnGoes(toBookmark: 100)
        }
    }

    // MARK: - Helpers

    /// Notes which elements VoiceOver is asked to go to from now on, as if it ran and each window were in front, until its
    /// `end()`.
    private func askedElements() -> AskedElements { AskedElements() }

    /// Presses `button`, Current Heading, while VoiceOver is on the heading being read, and checks that its name is said once
    /// more: VoiceOver itself says nothing of a move to where it is.
    private func expectTheNameAgain(from button: ClientControl, _ asked: AskedElements, _ line: UInt = #line) throws {
        let name = try XCTUnwrap(VoiceOverLanding.shared.voiceOverElement?.accessibilityLabel?(), line: line)
        let count = VoiceOverAnnouncer.recordedAnnouncements.count
        asked.elements = []
        button.perform(kAXPressAction)
        XCTAssertTrue(waitUntil(timeout: 10) { VoiceOverAnnouncer.recordedAnnouncements.count > count }, "Nothing was said", line: line)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(count).map(\.message), [name], line: line)
        XCTAssertEqual(asked.elements, [], line: line)
    }

    /// The Current Heading button of the Headings sheet in `hostingView`.
    private func currentHeadingButton(in hostingView: NSView) throws -> ClientControl {
        try XCTUnwrap(clientControls(in: hostingView).first { $0.label == HeadingNavigatorView.currentHeadingTitle }, "There is no button")
    }

    /// Catches the menus that rows open from now on, until its `end()`, so that none is seen: each is open while `meanwhile`
    /// runs, and then the item at `choice` is chosen.
    private func shownMenus(choosing choice: Int, meanwhile: @escaping @MainActor () -> Void = {}) -> ShownMenus {
        let menus = ShownMenus()
        LongListElement.showMenu = { menu, _, _ in
            menus.titles.append(menu.items.map(\.title))
            meanwhile()
            menu.performActionForItem(at: choice)
        }
        return menus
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

    /// Hosts `sheet` in an `UnseenWindow`, and passes the view of its long list to `body` once the list has its rows and has
    /// scrolled to the one VoiceOver lands on.
    private func withOpenWindow(_ sheet: some View, _ body: (LongListElementsView) throws -> Void) throws {
        let size = NSSize(width: 550, height: 500)
        let window = UnseenWindow(
            contentRect: NSRect(origin: NSPoint(x: -9_000, y: -9_000), size: size), styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        // An untitled window is taken for a sheet, which the app may bring forward.
        window.title = "Hosted long list test"
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        let hostingView = NSHostingView(rootView: sheet.frame(width: size.width, height: size.height))
        window.contentView = hostingView
        window.orderFrontRegardless()
        defer { takeDown(window) }
        _ = waitUntil(timeout: 10) {
            hostingView.layoutSubtreeIfNeeded()
            return self.listView(in: hostingView)?.elements.isEmpty == false
        }
        settle(hostingView, seconds: 0.3)
        try body(XCTUnwrap(listView(in: hostingView), "The sheet shows no long list"))
    }

    /// Clicks on the row at `index` of the list of `view`, `x` points from its left end, or from its right end when `x` is
    /// negative.
    private func click(at x: CGFloat, inRow index: Int, of view: LongListElementsView) throws {
        XCTAssertTrue(isInView(index, of: view), "Row \(index) is out of view")
        let window = try XCTUnwrap(view.window)
        let row = window.convertFromScreen(view.screenFrame(ofRow: index))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x < 0 ? row.maxX + x : row.minX + x, y: row.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
            )
            window.sendEvent(try XCTUnwrap(event))
            settle(window.contentView, seconds: 0.05)
        }
    }

    /// The view of a long list without a sheet, in the scroll view and the window it needs. Nobody sees it.
    private func makeBareList() -> (window: SilentTestWindow, view: LongListElementsView) {
        let bounds = NSRect(x: 0, y: 0, width: 300, height: 300)
        let window = SilentTestWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let scrollView = LongListScrollView()
        scrollView.frame = bounds
        window.contentView = scrollView
        return (window, scrollView.list)
    }

    /// What such a list tells its view of the rows `names`, with so many `sideButtons` beside each. `drawn` hears which row is drawn as
    /// having the keyboard, and `pressed` which one is pressed.
    private func bareContents(
        _ names: [String], sideButtons: Int = 0, landingIndex: Int? = nil, pressed: @escaping (String) -> Void = { _ in },
        drawn: @escaping (String?) -> Void = { _ in }
    ) -> LongListContents {
        LongListContents(
            ids: names, name: nil, sideButtonCount: sideButtons, landingIndex: landingIndex, landingRequest: 0, landingScrollsEachTime: false,
            rotorName: "Rows", rotorLabel: { names[$0] },
            describe: { index in
                LongListRow(
                    label: names[index], hint: "",
                    sideButtons: (0..<sideButtons).map { .init(label: "Button \($0)", command: VoiceOverAction("Button \($0)") {}) },
                    ownPress: { pressed(names[index]) }
                )
            },
            draw: { index, _, keyboardStop in
                if keyboardStop != nil { drawn(names[index]) }
                return AnyView(Text(names[index]).fixedSize(horizontal: false, vertical: true))
            },
            actionName: { $0.name }
        )
    }

    /// The view of the long list in `hostingView`, if it shows one.
    private func listView(in hostingView: NSView) -> LongListElementsView? {
        descendants(of: hostingView, as: LongListElementsView.self).first
    }

    /// The list in `hostingView` and the rows VoiceOver has of it, without its scroll bar, each by its place in the list.
    private func readList(in hostingView: NSView) throws -> (list: ClientControl, rows: [Int: ClientControl]) {
        hostingView.layoutSubtreeIfNeeded()
        let list = try XCTUnwrap(clientElements(in: hostingView).first { $0.role == "AXScrollArea" }, "There is no list")
        let rows = list.accessibilityChildren().filter { $0.role != "AXScrollBar" }
        let given = try XCTUnwrap(listView(in: hostingView)).givenRows
        XCTAssertEqual(rows.count, given.count)
        return (list, Dictionary(uniqueKeysWithValues: zip(given, rows)))
    }

    /// The row at `index` in `hostingView`'s list. VoiceOver goes there first when it doesn't have it.
    private func row(_ index: Int, in hostingView: NSView) throws -> ClientControl {
        let view = try XCTUnwrap(listView(in: hostingView))
        if !view.givenRows.contains(index) { VoiceOverLanding.shared.voiceOverLanded(on: view.elements[index].mainButton) }
        return try XCTUnwrap(try readList(in: hostingView).rows[index], "VoiceOver has no row \(index)")
    }

    /// What VoiceOver reads for the row at `index` of the list of `view`.
    private func result(_ index: Int, of view: LongListElementsView) -> String? {
        view.elements.indices.contains(index) ? view.elements[index].accessibilityLabel() : nil
    }

    /// The elements VoiceOver goes through in the list of `view`, in order.
    private func givenElements(of view: LongListElementsView) -> [LongListElement] {
        view.enclosingScrollView?.accessibilityChildrenInNavigationOrder()?.compactMap { $0 as? LongListElement } ?? []
    }

    /// Goes with VoiceOver from the row at `index` to the element before or after it, which must be the neighbouring row's, and
    /// checks that the list shows it.
    private func stepFromRow(_ index: Int, by direction: Int, in view: LongListElementsView) throws {
        let given = givenElements(of: view)
        let place = try XCTUnwrap(given.firstIndex { $0 === view.elements[index] }, "VoiceOver has no row \(index)")
        let next = try XCTUnwrap(given.indices.contains(place + direction) ? given[place + direction] : nil, "Nothing follows row \(index)")
        XCTAssertEqual(next.index, index + direction)
        VoiceOverLanding.shared.voiceOverLanded(on: next)
        XCTAssertTrue(isInView(index + direction, of: view), "Row \(index + direction) is out of view")
    }

    /// Whether the list of `view` shows the whole row at `index`.
    private func isInView(_ index: Int, of view: LongListElementsView) -> Bool {
        guard let window = view.window else { return false }
        return window.convertToScreen(view.convert(view.visibleRect, to: nil)).insetBy(dx: -1, dy: -1).contains(view.screenFrame(ofRow: index))
    }
}

/// Counts the keys that a view passes on, in the window's place.
private final class KeyTaker: NSResponder {
    /// How many came.
    private(set) var count = 0
    override func keyDown(with event: NSEvent) { count += 1 }
}

/// The elements VoiceOver was asked to go to, in a test's own windows.
@MainActor
private final class AskedElements {
    /// The elements, in order.
    var elements: [NSObject] = []
    /// What answers outside this test.
    private let saved = (VoiceOverLanding.mover, VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns)

    init() {
        VoiceOverLanding.mover = { [weak self] target, _ in if let element = target as? NSObject { self?.elements.append(element) } }
        VoiceOverLanding.isFront = { _ in true }
        VoiceOverLanding.voiceOverRuns = { true }
    }

    /// Nothing is noted from now on.
    func end() { (VoiceOverLanding.mover, VoiceOverLanding.isFront, VoiceOverLanding.voiceOverRuns) = saved }
}

/// The menus a test caught in place of the screen.
@MainActor
private final class ShownMenus {
    /// Each menu's items, by title.
    var titles: [[String]] = []
    /// What shows a menu outside this test.
    private let showMenu = LongListElement.showMenu

    /// Menus are shown again.
    func end() { LongListElement.showMenu = showMenu }
}

/// A window that is open, since SwiftUI takes clicks in no other, but that nobody sees: its test makes it transparent and puts
/// it outside every screen. Nothing can make it the key window, so the app never brings VoiceOver to it.
private final class UnseenWindow: SilentTestWindow {
    override var canBecomeKey: Bool { false }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func makeKey() {}
}

/// A window that says it is on the screen, and never is.
private final class ShownWindow: SilentTestWindow {
    override var isVisible: Bool { true }
}
