import AppKit
import SwiftUI

// A list of hundreds or thousands of rows in a sheet of the Mac app (B221).
//
// SwiftUI makes an accessibility element for every row of a list whose rows are all kept alive, and for each row that can
// take the keyboard's focus it searches the whole window. Headings of a book with 2,912 of them froze for over a minute
// as VoiceOver asked for the first of them. A `LazyVStack` alone loses VoiceOver's place in long lists, and a `List` is a
// table to VoiceOver. So a list this long draws only the rows in view, and gives VoiceOver one light element for every
// row, drawn or not. The elements live as long as their rows do, and answer in no time.

/// Which lists are drawn as a `LongList`.
enum LongListRule {
    /// How many controls the rows of a list may hold together and still all be made at once, as a short list's are. Its
    /// cost grows with the square of this: at 250 VoiceOver waits about 0.4 seconds, at 500 about 1.5 (measured with
    /// made-up rows on macOS 27.2, December 22, 2026).
    static let controlLimit = 250

    /// Whether a list of `rows` rows, each holding `controlsInEach` controls, is one to draw as a `LongList`.
    static func applies(rows: Int, controlsInEach: Int) -> Bool {
        rows * controlsInEach > controlLimit
    }
}

/// What VoiceOver finds in one row of a `LongList`.
struct LongListRow {
    /// A button beside the row's own, such as a bookmark's Delete.
    struct SideButton {
        /// What VoiceOver calls it.
        let label: String
        /// What pressing it does.
        let perform: () -> Void
    }

    /// What VoiceOver reads for the row.
    let label: String
    /// What pressing the row does, in words.
    let hint: String
    /// Whether the row is the current one, such as the heading being read.
    var isSelected = false
    /// VoiceOver's actions on the row, which its context menu lists too. The first is what pressing the row does.
    let actions: [VoiceOverAction]
    /// The buttons beside the row's own. A row with any is a group named by `label`, holding its own button and these.
    var sideButtons: [SideButton] = []
}

/// Where VoiceOver lands in a `LongList`.
struct LongListLanding<ID: Hashable> {
    /// The row, or nil for none.
    let row: ID?
    /// Counts the requests: VoiceOver is brought to the row as the list comes, and again whenever this changes.
    var request = 0
    /// Whether the keyboard comes to the row too.
    var takesKeyboard = false
    /// Whether VoiceOver returns to where it stood once the list's sheet has closed.
    var returnsVoiceOverOnClose = false
}

/// A list in a scroll view that draws only the rows in view, each on lines cut to one height, and that VoiceOver and the
/// keyboard know whole. The keyboard has the list as one stop: Up and Down Arrow, Page Up and Page Down, Home, and End
/// move through the rows, and Return or Space presses the one it is on.
struct LongList<Item, ID: Hashable & Sendable, Row: View>: View {
    /// What the list shows, in order.
    let items: [Item]
    /// What tells an item from the others, for as long as it is listed.
    let id: KeyPath<Item, ID>
    /// The height of each row, with the line under it.
    let rowHeight: CGFloat
    /// The row VoiceOver lands on.
    let landing: LongListLanding<ID>
    /// The name of the rotor that lists the rows.
    let rotorName: String
    /// What the rotor calls an item.
    let rotorLabel: (Item) -> String
    /// What VoiceOver finds in an item's row.
    let describe: (Item) -> LongListRow
    /// An item's row, as it is drawn.
    @ViewBuilder let row: (Item) -> Row

    /// The row the keyboard is on, while the list has the keyboard.
    @State private var keyboardRow: ID?
    /// Reaches the view that holds the elements.
    @State private var elements = LongListElements()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items, id: id) { item in drawnRow(item) }
            }
            // VoiceOver has the elements behind the rows instead.
            .accessibilityHidden(true)
            .background(LongListElementsHost(elements: elements, contents: contents))
        }
        .background(arrival.id(landing.request))
    }

    /// Brings VoiceOver, and the keyboard where it is to come too, to the marked row once the list is in a window.
    private var arrival: VoiceOverFocus {
        var arrival = VoiceOverFocus(returnsVoiceOverOnClose: landing.returnsVoiceOverOnClose)
        if landing.takesKeyboard { arrival.takesKeyboard = { [elements] in elements.view?.takeKeyboard() } }
        return arrival
    }

    /// An item's row at the list's height, with the line under it, tinted while the keyboard is on it.
    private func drawnRow(_ item: Item) -> some View {
        VStack(spacing: 0) {
            row(item)
                .lineLimit(1)
                // The list is the keyboard's one stop, not each control in it.
                .focusable(false)
                .frame(maxHeight: .infinity)
            Divider()
        }
        .frame(height: rowHeight)
        .background(Color.accentColor.opacity(item[keyPath: id] == keyboardRow ? 0.25 : 0))
    }

    /// What the elements stand for, as the list is now.
    private var contents: LongListContents {
        LongListContents(
            ids: items.map { AnyHashable($0[keyPath: id]) },
            rowHeight: rowHeight,
            landingRow: landing.row.map(AnyHashable.init),
            landingRequest: landing.request,
            rotorName: rotorName,
            rotorLabel: { rotorLabel(items[$0]) },
            describe: { describe(items[$0]) },
            keyboardMoved: { keyboardRow = $0.flatMap { $0.base as? ID } }
        )
    }
}

/// What a `LongList` tells the view that holds its elements.
struct LongListContents {
    /// Each row's identity, in order.
    let ids: [AnyHashable]
    /// The height of each row.
    let rowHeight: CGFloat
    /// The row VoiceOver lands on, and the number of the request.
    let landingRow: AnyHashable?
    let landingRequest: Int
    /// The rotor's name, and what it calls the row at an index.
    let rotorName: String
    let rotorLabel: (Int) -> String
    /// What VoiceOver finds in the row at an index, asked for as VoiceOver asks.
    let describe: (Int) -> LongListRow
    /// Told which row the keyboard is on, or nil once it has left the list.
    let keyboardMoved: (AnyHashable?) -> Void
}

/// Reaches a `LongList`'s elements from its other parts.
@MainActor
final class LongListElements {
    /// The view that holds them, while there is one.
    weak var view: LongListElementsView?
}

/// Puts the view that holds a `LongList`'s elements behind its rows, as large as all of them together.
private struct LongListElementsHost: NSViewRepresentable {
    let elements: LongListElements
    let contents: LongListContents

    func makeNSView(context: Context) -> LongListElementsView {
        let view = LongListElementsView()
        elements.view = view
        view.show(contents)
        return view
    }

    func updateNSView(_ view: LongListElementsView, context: Context) {
        view.show(contents)
    }
}

// MARK: - The Elements' View

/// Holds a `LongList`'s elements and takes the keyboard for it. It draws nothing, and the pointer goes past it to the rows.
///
/// The scroll view around it answers for the elements itself. Asked through SwiftUI, macOS sorts them all by their
/// places each time, which took 0.4 to 1 second at 2,912 rows, and every step of VoiceOver's waits for that.
final class LongListElementsView: NSView, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    /// What the list shows now.
    private(set) var contents: LongListContents?
    /// The rows' elements, in order. Each stays with its row while other rows come and go, so VoiceOver keeps its place.
    private(set) var elements: [LongListElement] = []
    /// The row the keyboard is on, or was on last.
    private var keyboardIndex: Int?
    /// The request whose row has been brought into view.
    private var shownRequest: Int?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `contents` from now on.
    func show(_ contents: LongListContents) {
        let previous = self.contents
        self.contents = contents
        if previous?.ids != contents.ids {
            renewElements(from: previous?.ids ?? [])
        }
        if previous?.landingRequest != contents.landingRequest { shownRequest = nil }
        giveElementsToScrollView()
        needsLayout = true
    }

    /// Makes the elements of the rows that are new, and keeps those of the rows that were there, whose identities were
    /// `previous`. The keyboard stays with its row, or, once that has gone, at its place.
    private func renewElements(from previous: [AnyHashable]) {
        let ids = contents?.ids ?? []
        let keyboardID = keyboardIndex.flatMap { previous.indices.contains($0) ? previous[$0] : nil }
        var kept = Dictionary(zip(previous, elements)) { first, _ in first }
        elements = ids.enumerated().map { index, id in
            let element = kept.removeValue(forKey: id) ?? LongListElement(list: self)
            element.index = index
            return element
        }
        // What is left stands for no row any longer.
        for element in kept.values { element.index = nil }
        keyboardIndex = keyboardIndex.flatMap { place in
            ids.isEmpty ? nil : keyboardID.flatMap(ids.firstIndex(of:)) ?? min(place, ids.count - 1)
        }
        if window != nil { NSAccessibility.post(element: accessibilityContainer, notification: .layoutChanged) }
    }

    /// What VoiceOver finds in the row at `index`; nil once there is no such row.
    func description(ofRow index: Int?) -> LongListRow? {
        guard let contents, let index, contents.ids.indices.contains(index) else { return nil }
        return contents.describe(index)
    }

    /// Whether the row at `index` is the one VoiceOver is to land on.
    func isLandingRow(_ index: Int?) -> Bool {
        guard let contents, let index, contents.ids.indices.contains(index) else { return false }
        return contents.ids[index] == contents.landingRow
    }

    // MARK: Places

    /// Where the row at `index` is in this view.
    private func frame(ofRow index: Int) -> NSRect {
        let height = contents?.rowHeight ?? 0
        return NSRect(x: 0, y: CGFloat(index) * height, width: bounds.width, height: height)
    }

    /// Where the row at `index` is on the screen.
    func screenFrame(ofRow index: Int?) -> NSRect {
        guard let index, let window else { return .zero }
        return window.convertToScreen(convert(frame(ofRow: index), to: nil))
    }

    /// Scrolls just far enough to show the row at `index`; to the middle of the list with `centered`.
    func scrollToRow(_ index: Int?, centered: Bool = false) {
        guard let index, elements.indices.contains(index) else { return }
        var place = frame(ofRow: index)
        if centered, let shown = enclosingScrollView?.documentVisibleRect.height, shown > place.height {
            place = place.insetBy(dx: 0, dy: (place.height - shown) / 2)
        }
        scrollToVisible(place)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        giveElementsToScrollView()
    }

    /// Brings the row VoiceOver lands on into view once the rows have their places, once for each request.
    override func layout() {
        super.layout()
        guard let contents, shownRequest != contents.landingRequest, window != nil, bounds.height > 0 else { return }
        shownRequest = contents.landingRequest
        scrollToRow(contents.landingRow.flatMap(contents.ids.firstIndex(of:)), centered: true)
    }

    // MARK: Accessibility

    /// What holds the elements for VoiceOver: the scroll view, or this view where there is none.
    var accessibilityContainer: NSView { enclosingScrollView ?? self }

    /// Has the scroll view answer with the elements, after which comes its scroll bar, as in any scroll view.
    private func giveElementsToScrollView() {
        guard let scrollView = enclosingScrollView, let contents else { return }
        scrollView.setAccessibilityChildren(elements + [scrollView.verticalScroller].compactMap { $0 })
        scrollView.setAccessibilityChildrenInNavigationOrder(elements)
        scrollView.setAccessibilityContents(elements)
        scrollView.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(label: contents.rotorName, itemSearchDelegate: self)])
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { elements }

    /// The next row in the direction VoiceOver's rotor goes whose name holds what the listener typed, if anything.
    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let contents else { return nil }
        let step = parameters.searchDirection == .next ? 1 : -1
        let filter = parameters.filterString
        let current = (parameters.currentItem?.targetElement as? LongListControl)?.row?.index
        var index = current.map { $0 + step } ?? (step > 0 ? 0 : elements.count - 1)
        while elements.indices.contains(index) {
            let label = contents.rotorLabel(index)
            if filter.isEmpty || label.localizedStandardContains(filter) {
                let result = NSAccessibilityCustomRotor.ItemResult(targetElement: elements[index].landingControl)
                result.customLabel = label
                return result
            }
            index += step
        }
        return nil
    }

    // MARK: The Keyboard

    override var acceptsFirstResponder: Bool { !elements.isEmpty }

    /// Takes the keyboard at the row VoiceOver lands on.
    func takeKeyboard() {
        keyboardIndex = contents.flatMap { contents in contents.landingRow.flatMap(contents.ids.firstIndex(of:)) }
        window?.makeFirstResponder(self)
    }

    /// Begins at the row the keyboard was on last, else at the one VoiceOver lands on, else at the first in view.
    override func becomeFirstResponder() -> Bool {
        let landing = contents.flatMap { contents in contents.landingRow.flatMap(contents.ids.firstIndex(of:)) }
        let firstInView = contents.map { Int((visibleRect.minY / max($0.rowHeight, 1)).rounded(.up)) }
        moveKeyboard(to: keyboardIndex ?? landing ?? firstInView ?? 0)
        return true
    }

    override func resignFirstResponder() -> Bool {
        contents?.keyboardMoved(nil)
        return true
    }

    /// Moves the keyboard to the row at `index`, or as far as the list goes, and VoiceOver with it, whose cursor follows
    /// the keyboard's focus.
    private func moveKeyboard(to index: Int) {
        guard let contents, !elements.isEmpty else { return }
        let index = min(max(index, 0), elements.count - 1)
        keyboardIndex = index
        scrollToRow(index)
        contents.keyboardMoved(contents.ids[index])
        NSAccessibility.post(element: elements[index].landingControl, notification: .focusedUIElementChanged)
    }

    override func keyDown(with event: NSEvent) {
        guard let index = keyboardIndex, let contents, elements.indices.contains(index),
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return super.keyDown(with: event) }
        let rowsInView = max(1, Int(visibleRect.height / max(contents.rowHeight, 1)) - 1)
        switch event.specialKey {
        case .upArrow?: moveKeyboard(to: index - 1)
        case .downArrow?: moveKeyboard(to: index + 1)
        case .pageUp?: moveKeyboard(to: index - rowsInView)
        case .pageDown?: moveKeyboard(to: index + rowsInView)
        case .home?: moveKeyboard(to: 0)
        case .end?: moveKeyboard(to: elements.count - 1)
        case .carriageReturn?, .enter?: press(event)
        default: event.charactersIgnoringModifiers == " " ? press(event) : super.keyDown(with: event)
        }
    }

    /// Presses the row the keyboard is on. A key held down presses it once.
    private func press(_ event: NSEvent) {
        if !event.isARepeat { description(ofRow: keyboardIndex)?.actions.first?.perform() }
    }

    /// What has the keyboard's focus in the list, for VoiceOver to follow.
    nonisolated override var accessibilityFocusedUIElement: Any? {
        onMain {
            guard window?.firstResponder === self, let keyboardIndex, elements.indices.contains(keyboardIndex) else { return nil }
            return elements[keyboardIndex].landingControl
        }
    }

    /// Whether the keyboard is on the row at `index`.
    func hasKeyboard(atRow index: Int?) -> Bool {
        index != nil && index == keyboardIndex && window?.firstResponder === self
    }
}

// MARK: - The Elements

/// Reads an answer for AppKit, which asks an accessibility element only on the main thread but doesn't declare it.
private nonisolated func onMain<Answer>(_ read: @MainActor () -> Answer) -> Answer {
    MainActor.assumeIsolated { MainThreadBound(value: read()) }.value
}

/// An element of a `LongList`: a row, or a button in one.
@MainActor
class LongListControl: NSAccessibilityElement, NSAccessibilityElementProtocol {
    /// The row the element is, or is in.
    var row: LongListElement? { nil }
    /// The element's name, what pressing it does in words, and whether it carries the mark that VoiceOver lands on.
    var words: (label: String, hint: String?)? { nil }
    var isLandingControl: Bool { false }
    /// Where the element is on the screen.
    var place: NSRect { row?.list?.screenFrame(ofRow: row?.index) ?? .zero }
    /// What pressing the element does; nil when it can't be pressed.
    var press: (() -> Void)? { nil }

    /// Brings the element's row into view, as VoiceOver lands on it.
    func scrollIntoView() { row?.list?.scrollToRow(row?.index) }

    nonisolated override func isAccessibilityElement() -> Bool { true }
    nonisolated override func isAccessibilityEnabled() -> Bool { true }
    nonisolated override func accessibilityRole() -> NSAccessibility.Role? { .button }
    nonisolated override func accessibilityWindow() -> Any? { onMain { row?.list?.window } }
    nonisolated override func accessibilityTopLevelUIElement() -> Any? { accessibilityWindow() }
    nonisolated override func accessibilityFrame() -> NSRect { onMain { place } }
    nonisolated override func accessibilityLabel() -> String? { onMain { words?.label } }
    nonisolated override func accessibilityHelp() -> String? { onMain { words?.hint } }

    /// The mark `VoiceOverLanding` finds the element by.
    nonisolated override func accessibilityIdentifier() -> String {
        onMain { isLandingControl } ? voiceOverFocusID : ""
    }

    /// Presses the element once VoiceOver has its answer, since that may close the list.
    nonisolated override func accessibilityPerformPress() -> Bool {
        onMain {
            guard press != nil else { return false }
            DispatchQueue.main.async { [weak self] in self?.press?() }
            return true
        }
    }
}

/// A row of a `LongList` as VoiceOver finds it, whether it is drawn or not: a button, or, with buttons beside its own, a
/// group of them all. It asks the list for its words each time, so nothing is made for the rows VoiceOver never reads.
final class LongListElement: LongListControl {
    /// The list's view.
    private(set) weak var list: LongListElementsView?
    /// The row's place in the list; nil once it has left it.
    fileprivate(set) var index: Int?
    /// The buttons of a row with buttons beside its own, made when VoiceOver first asks for them.
    private var buttons: [LongListButton] = []

    fileprivate init(list: LongListElementsView) {
        self.list = list
        super.init()
    }

    /// What VoiceOver finds in the row now.
    var contents: LongListRow? { list?.description(ofRow: index) }
    /// Whether the row holds buttons beside its own.
    private var isGroup: Bool { contents?.sideButtons.isEmpty == false }
    /// The element VoiceOver lands on in the row: its own button.
    var landingControl: LongListControl { controls.first ?? self }
    /// The row's own button and those beside it, in that order; none when the row is itself the button.
    private var controls: [LongListButton] {
        let count = contents.map { $0.sideButtons.isEmpty ? 0 : $0.sideButtons.count + 1 } ?? 0
        if buttons.count != count { buttons = (0..<count).map { LongListButton(in: self, at: $0) } }
        return buttons
    }

    override var row: LongListElement? { self }
    override var words: (label: String, hint: String?)? { contents.map { ($0.label, isGroup ? nil : $0.hint) } }
    override var isLandingControl: Bool { !isGroup && list?.isLandingRow(index) == true }
    override var press: (() -> Void)? { isGroup ? nil : contents?.actions.first?.perform }

    nonisolated override func accessibilityParent() -> Any? { onMain { list?.accessibilityContainer } }
    nonisolated override func accessibilityRole() -> NSAccessibility.Role? { onMain { isGroup } ? .group : .button }
    nonisolated override func accessibilityChildren() -> [Any]? { onMain { controls } }
    nonisolated override func isAccessibilitySelected() -> Bool { onMain { contents?.isSelected ?? false } }
    nonisolated override func isAccessibilityFocused() -> Bool { onMain { list?.hasKeyboard(atRow: index) ?? false } }

    nonisolated override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        onMain {
            contents?.actions.map { action in NSAccessibilityCustomAction(name: action.name) { action.perform(); return true } }
        }
    }

    /// Opens the row's context menu where the row is, once VoiceOver has its answer: the menu waits for a choice.
    nonisolated override func accessibilityPerformShowMenu() -> Bool {
        onMain {
            guard contents?.actions.isEmpty == false else { return false }
            DispatchQueue.main.async { [weak self] in self?.openMenu() }
            return true
        }
    }

    /// Opens the row's context menu.
    private func openMenu() {
        guard let list, let window = list.window, let actions = contents?.actions else { return }
        scrollIntoView()
        let menu = NSMenu()
        for action in actions { menu.addItem(LongListMenuChoice(action).item) }
        let place = window.convertFromScreen(place)
        menu.popUp(positioning: nil, at: list.convert(NSPoint(x: place.minX + 20, y: place.midY), from: nil), in: list)
    }
}

/// A button in a row that has several: the row's own, at 0, or one beside it.
final class LongListButton: LongListControl {
    /// The row, which holds this button.
    private weak var owner: LongListElement?
    /// The button's number in the row.
    private let number: Int

    fileprivate init(in owner: LongListElement, at number: Int) {
        self.owner = owner
        self.number = number
        super.init()
    }

    /// The button beside the row's own that this is; nil for the row's own.
    private var sideButton: LongListRow.SideButton? {
        guard number > 0, let buttons = owner?.contents?.sideButtons, buttons.indices.contains(number - 1) else { return nil }
        return buttons[number - 1]
    }

    override var row: LongListElement? { owner }
    override var isLandingControl: Bool { number == 0 && owner?.list?.isLandingRow(owner?.index) == true }
    override var press: (() -> Void)? { number == 0 ? owner?.contents?.actions.first?.perform : sideButton?.perform }
    override var words: (label: String, hint: String?)? {
        number == 0 ? owner?.contents.map { ($0.label, $0.hint) } : sideButton.map { ($0.label, nil) }
    }

    /// The buttons beside the row's own are drawn at its end, each about as wide as the row is high.
    override var place: NSRect {
        var place = super.place
        let beside = CGFloat(owner?.contents?.sideButtons.count ?? 0)
        let width = min(place.height, 32)
        if number == 0 {
            place.size.width -= beside * width
        } else {
            place.origin.x = place.maxX - (beside - CGFloat(number) + 1) * width
            place.size.width = width
        }
        return place
    }

    nonisolated override func accessibilityParent() -> Any? { onMain { owner } }
    nonisolated override func isAccessibilityFocused() -> Bool {
        onMain { number == 0 && owner?.isAccessibilityFocused() == true }
    }
    nonisolated override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        onMain { number == 0 ? owner?.accessibilityCustomActions() : nil }
    }
}

/// What an item of a row's context menu does; the item keeps it.
@MainActor
private final class LongListMenuChoice: NSObject {
    /// One of the row's actions.
    private let action: VoiceOverAction

    init(_ action: VoiceOverAction) { self.action = action }

    /// The menu item for the action.
    var item: NSMenuItem {
        let item = NSMenuItem(title: action.name, action: #selector(choose), keyEquivalent: "")
        item.target = self
        item.representedObject = self
        return item
    }

    @objc private func choose() { action.perform() }
}
