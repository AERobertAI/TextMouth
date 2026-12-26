import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// `PhoneValueRow`, the row that shows a name and its value: beside each other
/// at the ordinary text sizes, and, at the five accessibility sizes, the value
/// under the name, so that each takes the whole width and a name never breaks
/// in the middle of a word beside its value (the largest size did that to
/// "Fade out duration" in the simulator's screenshot).
///
/// The row is measured, not drawn on a screen: a hosting controller is asked
/// how tall the row is at a width, with the text size set in its environment,
/// and that height is compared with the heights of the name alone and of the
/// value alone at the same width. Stacked, the row is the two heights and the
/// gap between them; side by side, it is the taller of the two. Nothing here
/// plays, types, or opens a screen.
@MainActor
final class PhoneValueRowTests: XCTestCase {

    /// Use the actual list action without ever delivering onDismiss. Losing
    /// the presenter must not lose an edit, even when nil means Library Root.
    func testChoosingWritesBeforeDismissalAndNeverReplaysAnOldSelection() {
        let folder = UUID()
        var selected: UUID? = folder
        var writes = 0
        let picker = ChoicePicker(
            "Folder", selection: Binding(get: { selected }, set: { selected = $0; writes += 1 }),
            choices: LibraryFolderChoices([LibraryFolderChoice(id: folder, path: "Talks")]).options(selected: folder)
        )
        let list = picker.phoneRow.list
        XCTAssertEqual(list.selected, .some(folder))
        // Another writer selects Root while the list is up. A redraw marks
        // that value. Choosing the old folder explicitly must still take.
        selected = nil
        XCTAssertEqual(picker.phoneRow.list.selected, .some(nil))
        XCTAssertEqual(writes, 0)
        list.onChoose(folder)
        XCTAssertEqual(selected, folder)
        XCTAssertEqual(writes, 1)
        picker.phoneRow.list.onChoose(nil)
        XCTAssertNil(selected)
        XCTAssertEqual(writes, 2)
    }

    /// Five closed Folder controls need only their five names. Making the
    /// sheet should build one list with all choices, including Library Root.
    func testClosedFolderRowsNeverBuildTheList() {
        let folders = LibraryFolderChoices([LibraryFolderChoice(id: UUID(), path: "Talks")])
        var lists = 0
        let picker = ChoicePicker("Folder", selection: .constant(nil), name: folders.name(of:)) { id in
            lists += 1
            return folders.options(selected: id)
        }
        for _ in 0..<5 {
            XCTAssertEqual(picker.phoneRow.value, "Library Root")
        }
        XCTAssertEqual(lists, 0)
        XCTAssertEqual(picker.phoneRow.list.groups.first?.choices.map(\.label), ["Library Root", "Talks"])
        XCTAssertEqual(lists, 1)
    }

    /// A long list opens with its current choice on screen, at the largest text size too, where a few rows fill it: VoiceOver
    /// can't be sent to a row below the screen (`voiceOverLands`, FR109). The row must still be there when VoiceOver is asked
    /// for it, which here is once the wait for its own landing has run out.
    func testALongListShowsItsCurrentChoiceAtTheLargestText() throws {
        let saved = VoiceOverLanding.voiceOverRuns
        defer {
            VoiceOverLanding.shared.listenerActed()
            VoiceOverLanding.voiceOverRuns = saved
        }
        VoiceOverLanding.voiceOverRuns = { true }
        let choices = (0..<60).map { PhoneChoice(id: $0, label: "Choice \($0)") }
        let sheet = PhoneChoiceSheet(title: "Choices", choices: choices, selected: 48) { _ in }
        let window = try phoneWindow(showing: sheet, at: .accessibility5)
        defer { window.isHidden = true }

        /// Whether the current choice's whole row shows between the title and the bottom of the screen.
        func showsTheChoice() -> Bool {
            guard let drawn = collection(in: window), let row = drawn.cellForItem(at: IndexPath(item: 48, section: 0)) else { return false }
            return drawn.bounds.inset(by: drawn.adjustedContentInset).contains(row.frame)
        }
        XCTAssertTrue(eventually(within: 10) { showsTheChoice() }, "The list opened away from its current choice")
        spinMainRunLoop(for: VoiceOverArrival.patience + 0.5)
        XCTAssertTrue(showsTheChoice(), "The current choice had left the screen when VoiceOver was asked for it")
    }

    /// The rows of an open list grow with the text size, the current choice's too. Apple's audit once called the Dynamic Type
    /// of that choice's words "partially unsupported" on this very list, for a cause not known (FU61, train 1221-1947), though
    /// the recording shows them growing at every size. `ScreenOrderUITests` accepts the finding because of this test.
    func testAnOpenListGrowsWithTheTextSize() throws {
        let choices = PhoneSettingsModel.feedItemPolicyChoices(newestCount: 5)
        let sheet = PhoneChoiceSheet(title: PhoneSettingsRow.feedItemPolicy.title, choices: choices, selected: choices.first?.id) { _ in }
        // Tall enough for every row at the largest size: a row below the window would have no height to read.
        let window = try phoneWindow(showing: sheet, at: .xSmall, height: 2000)
        defer { window.isHidden = true }

        /// How tall each row is, from the first choice on.
        func heights() -> [CGFloat] {
            guard let drawn = collection(in: window) else { return [] }
            return choices.indices.compactMap { drawn.cellForItem(at: IndexPath(item: $0, section: 0))?.bounds.height }
        }
        var smaller = choices.map { _ in CGFloat.zero }
        // iOS makes a line of 16 points as tall as one of 15, so the third size would show nothing.
        for size in DynamicTypeSize.allCases where size != .medium {
            // In place, as the audit does it: the list stays open while the text size changes.
            window.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(size)
            let grew = eventually(within: 10) {
                let now = heights()
                // The smallest steps make a row of one line a point taller.
                return now.count == choices.count && zip(now, smaller).allSatisfy { $0 > $1 + 0.5 }
            }
            guard grew else { return XCTFail("At \(size) the rows are \(heights()) points tall, after \(smaller) at the size before") }
            // Read once the list has come to rest, so that a height on the way is never what the next size is held to.
            spinMainRunLoop(for: 0.1)
            smaller = heights()
        }
    }

    /// A form owns the runner, separate from its lazy rows. A new callback supplied by
    /// SwiftUI when the field is redrawn must not replay the opening on a return.
    func testAFormRunnerCannotReplayTheOpening() {
        var starts = 0
        let controller = VoiceOverArrivalRunner.Controller(.init(asItBegins: true) { starts += 1 })
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        XCTAssertEqual(starts, 1)
        controller.beginAppearanceTransition(false, animated: false)
        controller.endAppearanceTransition()
        controller.appeared = { XCTFail("A returning form repeated the opening") }
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        XCTAssertEqual(starts, 1)
    }

    /// Search needs the keyboard after attachment but before the title lands.
    /// Returning from Display or redrawing a row must leave a listener's new focus alone.
    func testOpeningKeyboardRunsOnceBetweenListeningAndPresentation() {
        typealias Runner = VoiceOverArrivalRunner
        var actions: [String] = []
        let listener = Runner.Controller(.init(asItBegins: true) { actions.append("listen") })
        let keyboard = Runner.Controller(PhoneSearchSheet.openingKeyboard { actions.append("keyboard") })
        let ordinary = Runner.Controller(.init { actions.append("presented") })
        let openings = [listener, keyboard, ordinary]

        for controller in openings { controller.reached(.willAppear) }
        XCTAssertEqual(actions, ["listen"])
        for controller in openings { controller.reached(.isAppearing) }
        XCTAssertEqual(actions, ["listen", "keyboard"])
        keyboard.appeared = { XCTFail("Search took the keyboard again") }
        for controller in openings { controller.reached(.didAppear) }
        for phase in [Runner.Phase.willAppear, .isAppearing, .didAppear] {
            for controller in openings { controller.reached(phase) }
        }
        XCTAssertEqual(actions, ["listen", "keyboard", "presented"])
    }

    /// A key or touch can supersede a waiting row without a new focus notification.
    /// Neither cancellation nor a second input may release speech or repeat cleanup.
    func testListenerInputEndsOnlyThePendingArrival() {
        let landing = VoiceOverLanding.shared
        let saved = VoiceOverLanding.voiceOverRuns
        defer {
            landing.listenerActed()
            VoiceOverLanding.voiceOverRuns = saved
        }
        VoiceOverLanding.voiceOverRuns = { true }
        var cleanups = 0
        let target = VoiceOverLanding.Target(holds: { _ in false }, ask: { XCTFail("Unexpected move") })
        // Replace the first arrival, then interrupt the second before any deadline.
        let words: @MainActor () -> Void = { XCTFail("Unexpected words") }
        landing.arrive(at: target, waitForLanding: true, onLanding: words, whenOver: { cleanups += 1 })
        XCTAssertEqual(cleanups, 0)
        landing.arrive(at: target, waitForLanding: true, onLanding: words, whenOver: { cleanups += 1 })
        XCTAssertEqual(cleanups, 1)
        landing.listenerActed()
        landing.listenerActed()
        XCTAssertEqual(cleanups, 2)
    }

    /// The debug log is told of each of the two requests that VoiceOver didn't follow, once each, and the target is asked for twice (B240).
    func testRequestsThatAreNotFollowedAreWrittenToTheLog() async throws {
        let landing = VoiceOverLanding.shared
        let runs = VoiceOverLanding.voiceOverRuns, writer = VoiceOverLanding.missWriter
        let window = try phoneWindow(showing: Text("Contents"))
        // An arrival is for the window that has the keyboard, and ends when another takes it.
        let former = window.windowScene?.keyWindow
        window.makeKey()
        defer {
            landing.listenerActed()
            VoiceOverLanding.voiceOverRuns = runs
            VoiceOverLanding.missWriter = writer
            window.isHidden = true
            former?.makeKey()
        }
        VoiceOverLanding.voiceOverRuns = { true }
        var misses: [String] = [], requests = 0
        VoiceOverLanding.missWriter = { misses.append($0) }
        landing.arrive(at: .init(holds: { _ in false }, ask: { requests += 1 }), immediately: true)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(misses, [], "A request was called missed as it was made")

        // The second line comes two retry delays after the first request, and is the last thing the arrival does. One more
        // turn of the main queue shows a line written twice.
        let bothWritten = await eventually(timeout: 2 * VoiceOverArrival.phoneRetryDelay + 10) { misses.count >= 2 }
        XCTAssertTrue(bothWritten, "\(misses)")
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(misses.map { String($0.prefix(47)) }, [1, 2].map { "VOICEOVER_NOT_FOLLOWED: request=\($0) place=screen " }, "\(misses)")
    }

    /// Replacing a sheet over the same presenter changes the place. Neither a covered
    /// control nor a control in another window can count as a landing in the new sheet.
    func testAPlaceChecksTheTopControllerAndWindow() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let other = UIWindow(windowScene: scene)
        let root = UIView()
        let first = UIViewController()
        let next = UIViewController()
        window.addSubview(root)
        window.addSubview(first.view)
        other.addSubview(next.view)
        let place = VoiceOverLanding.Place(window: window, top: first, root: root, covered: [.init(view: root)])
        var replacement = place
        replacement.top = next
        XCTAssertTrue(place.matches(place, active: true))
        XCTAssertFalse(place.matches(place, active: false))
        XCTAssertFalse(place.matches(replacement, active: true))
        XCTAssertTrue(place.holds(first.view))
        XCTAssertFalse(place.holds(root))
        XCTAssertFalse(place.holds(next.view))
    }

    /// A return started from an alert over a sheet must wait for that sheet. Another
    /// sheet at the same depth cannot inherit the request. No controller is presented.
    func testAnAlertCallbackBelongsToItsPresenterOnlyAfterDismissal() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        let sheet = UIViewController()
        let alert = UIAlertController(title: nil, message: nil, preferredStyle: .alert)
        let stack = [root, sheet, alert]
        typealias Place = VoiceOverLanding.Place
        let destination = Place.place(in: window, showing: stack, forArrival: true)
        XCTAssertTrue(destination.leaving === alert)
        XCTAssertFalse(destination.canInspectOnArrival(waitForLanding: false))
        // After dismissal the reader can once again inspect its current element immediately.
        let returned = Place.place(in: window, showing: [root, sheet], forArrival: true)
        XCTAssertTrue(returned.canInspectOnArrival(waitForLanding: false))
        XCTAssertFalse(returned.canInspectOnArrival(waitForLanding: true))
        XCTAssertTrue(destination.matches(returned, active: true))
        XCTAssertFalse(destination.matches(Place.place(in: window, showing: stack, forArrival: false), active: true))
        XCTAssertTrue(destination.matches(Place.place(in: window, showing: [root, sheet], forArrival: false), active: true))
        XCTAssertFalse(destination.matches(Place.place(in: window, showing: [root], forArrival: false), active: true))
    }

    /// Add Bookmark is a bar destination even when the sheet opened on a real bookmark.
    func testAnEmptyBookmarkListReturnsToTheMarkedBarControl() {
        XCTAssertEqual(PhoneBookmarksSheet.Focus.addButton.barIdentifier, PhoneBookmarksSheet.addIdentifier)
        XCTAssertNil(PhoneBookmarksSheet.Focus.bookmark(UUID()).barIdentifier)
    }

    /// The empty list may target its own navigation title. A matching mark must win over
    /// the general rule treating navigation headers as the system's late title.
    func testAMarkedTitleCanBeTheDestination() {
        let bar = UINavigationBar()
        let title = UILabel()
        bar.addSubview(title)
        title.accessibilityTraits = .header
        title.accessibilityIdentifier = "kept-copies-title"
        let target = VoiceOverLanding.Target.marked("kept-copies-title", value: true) { _ in XCTFail("Unexpected write") }
        XCTAssertEqual(VoiceOverLanding.position(title, for: target), .target)
        title.accessibilityIdentifier = nil
        XCTAssertEqual(VoiceOverLanding.position(title, for: target), .title)
    }

    /// A navigation title may arrive late after a request. The same trait on a list heading
    /// means that the listener moved and the pending retry must stop.
    func testOnlyNavigationHeadersAreLateTitles() {
        let bar = UINavigationBar()
        let list = UIView()
        let title = UIAccessibilityElement(accessibilityContainer: bar)
        title.accessibilityTraits = .header
        XCTAssertTrue(VoiceOverLanding.isTitle(title))
        let heading = UIAccessibilityElement(accessibilityContainer: list)
        heading.accessibilityTraits = .header
        XCTAssertFalse(VoiceOverLanding.isTitle(heading))
        title.accessibilityTraits = .button
        XCTAssertFalse(VoiceOverLanding.isTitle(title))

        // The old row can still be in the binding when UIKit returns to Back.
        let row = PhoneListFocus.Row<Int>(wanted: { 2 }, read: { 2 }, write: { _ in XCTFail("Unexpected write") })
        let target = VoiceOverLanding.Target.row(row)
        XCTAssertFalse(target.holds(title))
        XCTAssertTrue(target.holds(heading))
    }

    /// WebKit reports a child of the text view. A request for the whole view after that
    /// landing would take VoiceOver away from the paragraph it reached.
    func testAParagraphCountsAsALandingInsideTheTextView() {
        let text = UIView()
        let child = UIView()
        text.addSubview(child)
        let paragraph = UIAccessibilityElement(accessibilityContainer: child)
        let target = VoiceOverLanding.Target.view { text }
        XCTAssertTrue(target.holds(paragraph))
        XCTAssertFalse(target.holds(UIView()))
    }

    /// A recovery launch keeps the identity of the take. An ordinary opening keeps Microphone.
    func testRecordingOpensOnExactlyTheNamedRow() {
        let take = URL(fileURLWithPath: "/recordings/take")
        XCTAssertEqual(PhoneRecordElement.opening(nil), .microphone)
        XCTAssertEqual(PhoneRecordElement.opening(take), .recovered(take))
    }

    // MARK: - Fixtures

    /// A narrow phone's row, in points: a Form's rows are inset from the
    /// screen, so the width a row has is less than the screen's.
    private let width: CGFloat = 300
    /// The gap `PhoneValueRow` puts between a stacked name and value.
    private let gap: CGFloat = 4

    /// The five accessibility sizes, where the row stacks.
    private var accessibilitySizes: [DynamicTypeSize] {
        DynamicTypeSize.allCases.filter(\.isAccessibilitySize)
    }

    /// The seven sizes below them, where the row stays side by side.
    private var ordinarySizes: [DynamicTypeSize] {
        DynamicTypeSize.allCases.filter { !$0.isAccessibilitySize }
    }

    /// How tall `view` is at `size`, in a space `width` wide and as tall as it
    /// likes.
    private func height(of view: some View, at size: DynamicTypeSize) -> CGFloat {
        let controller = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// How tall the row of `name` and `value` is at `size`, and how tall the
    /// two would be one above the other (each alone at the whole width, and
    /// the gap): what the row would measure if it stacked.
    private func measure(name: String, value: String, at size: DynamicTypeSize) -> (row: CGFloat, stacked: CGFloat) {
        let nameAlone = height(of: Text(name).frame(maxWidth: .infinity, alignment: .leading), at: size)
        let valueAlone = height(of: Text(value).frame(maxWidth: .infinity, alignment: .leading), at: size)
        let row = height(of: PhoneValueRow(name: name, value: value), at: size)
        return (row, nameAlone + gap + valueAlone)
    }

    // MARK: - The Accessibility Sizes

    /// There are five accessibility sizes and seven ordinary ones, and the
    /// tests below cover each: if SwiftUI gained or lost a size, the count
    /// says so.
    func testThereAreFiveAccessibilitySizesAndSevenOrdinaryOnes() {
        XCTAssertEqual(accessibilitySizes.count, 5, "\(accessibilitySizes)")
        XCTAssertEqual(ordinarySizes.count, 7, "\(ordinarySizes)")
    }

    /// At every accessibility size the row is the name's height, the gap, and
    /// the value's: one above the other, each at the whole width. The name is
    /// the one that was broken in the middle of a word.
    func testAtEveryAccessibilitySizeTheValueGoesUnderTheName() {
        var misses: [String] = []
        for size in accessibilitySizes {
            let measured = measure(name: "Fade out duration", value: "5 seconds", at: size)
            if abs(measured.row - measured.stacked) > 1.5 {
                misses.append("\(size): the row is \(measured.row) tall; stacked it would be \(measured.stacked)")
            }
        }
        XCTAssertEqual(misses, [], "The name and value do not stack at: \(misses)")
    }

    // MARK: - The Ordinary Sizes

    /// At every ordinary size the name and value share a line, so the row is
    /// shorter than the two stacked. A short pair, so that they fit one line
    /// at the largest ordinary size.
    func testAtEveryOrdinarySizeTheValueStaysBesideTheName() {
        var misses: [String] = []
        for size in ordinarySizes {
            let measured = measure(name: "Pitch", value: "Normal", at: size)
            if measured.row > measured.stacked - 1.5 {
                misses.append("\(size): the row is \(measured.row) tall, as tall as the \(measured.stacked) of a stacked pair")
            }
        }
        XCTAssertEqual(misses, [], "The value is under the name at an ordinary size: \(misses)")
    }
}
