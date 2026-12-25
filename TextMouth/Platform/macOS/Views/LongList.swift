import AppKit
import SwiftUI

// A list of hundreds or thousands of rows in a sheet of the Mac app (B221).
//
// Where a list keeps every row alive, SwiftUI makes an accessibility element for each row at VoiceOver's first question, and
// for each control that can take the keyboard's focus it searches the whole window. So the time grows with the square of the
// rows: the Headings of a book with 2,912 of them stood still for over a minute. The two obvious cures are no cures here. A
// `LazyVStack` lets rows go as they leave the view, and VoiceOver loses its place with them; a `List` is a table to VoiceOver.
//
// A `LongList` draws only the rows in view and has one light element for every row, drawn or not. An element lives as long as
// its row is listed, and makes its words only when it is asked for them. VoiceOver is given the elements around the row it is
// on, and more as it goes on (`LongListRule.rowsGiven`).

/// Which lists are drawn as a `LongList`.
enum LongListRule {
    /// The most controls the rows of a list hold together for all of them to be made at once, as a short list's are. At 250
    /// VoiceOver waits about 0.4 seconds for them, and at 500 about 1.5 (measured on macOS 27.2 with made-up rows).
    static let controlLimit = 250

    /// Whether a list of `rows` rows, each holding `controlsInEach` controls, is drawn as a `LongList`.
    static func applies(rows: Int, controlsInEach: Int) -> Bool {
        rows * controlsInEach > controlLimit
    }

    /// How many rows VoiceOver has to each side of the one it is on.
    static let reach = 100
    /// VoiceOver gets the next rows once it has fewer than this many before it in one direction.
    static let margin = 30
    /// How many it has to each side while it is on its way to the row it lands on. It asks about every row it has before it
    /// goes there, and once more as it begins to speak; with 203 rows the second time broke off what it said, after 0.2
    /// seconds, in 16 of 16 openings (the focus bench, December 22, run 51025154133).
    static let arrivalReach = 10
    /// How long after VoiceOver's landing on that row it gets the others.
    static let arrivalTime: TimeInterval = 1

    /// The rows of a list of `count` that VoiceOver has while it is at the row `place`, or on its way there, and those of
    /// `inView` are in view: the rows around both, and the list's first and last, so that a jump to either end goes there.
    static func rowsGiven(around place: Int?, inView: Range<Int>, of count: Int, arriving: Bool = false) -> IndexSet {
        rows(within: arriving ? arrivalReach : reach, of: place, inView: inView, count: count)
    }

    /// Those of them that VoiceOver must have, or it gets new ones.
    static func rowsNeeded(around place: Int?, inView: Range<Int>, of count: Int, arriving: Bool = false) -> IndexSet {
        rows(within: arriving ? arrivalReach : margin, of: place, inView: inView, count: count)
    }

    /// The rows up to `distance` from the row `place`, those of `inView`, and both ends of a list of `count`.
    private static func rows(within distance: Int, of place: Int?, inView: Range<Int>, count: Int) -> IndexSet {
        guard count > 0 else { return [] }
        let all = 0..<count
        var rows = IndexSet([0, count - 1])
        rows.insert(integersIn: inView.clamped(to: all))
        if let place, all.contains(place) { rows.insert(integersIn: max(0, place - distance)..<min(count, place + distance + 1)) }
        return rows
    }
}

/// One row of a `LongList`: what VoiceOver finds in it, and what the pointer and the keyboard do with it.
struct LongListRow {
    /// A button at the end of a row, beside the row's own, such as a bookmark's Delete.
    struct SideButton {
        /// What VoiceOver calls the button.
        let label: String
        /// Its picture, a system symbol, and what the pointer shows for it.
        let systemImage: String
        let help: String
        /// What pressing it does.
        let perform: () -> Void
    }

    /// What VoiceOver reads for the row.
    let label: String
    /// What pressing the row does, in words.
    let hint: String
    /// Whether the row is the current one, such as the heading being read.
    var isSelected = false
    /// The row's commands, which are VoiceOver's actions on it and its context menu.
    var actions: [VoiceOverAction] = []
    /// The buttons beside the row's own, as many in every row of a list. With any, the row is a group to VoiceOver, named by
    /// `label`, that holds its own button and these.
    var sideButtons: [SideButton] = []
    /// What pressing a row without commands does.
    var ownPress: (() -> Void)?

    /// What pressing the row does: the first of its commands, if it has any.
    var press: (() -> Void)? { actions.first?.perform ?? ownPress }
}

/// Where VoiceOver lands in a `LongList`.
struct LongListLanding<ID: Hashable> {
    /// The row, or nil for none.
    let row: ID?
    /// Counts the requests: VoiceOver is brought to the row as the list comes, and again whenever this changes.
    var request = 0
    /// Whether each request brings the row to the middle of the list, as the first one does; else the list stays where it is
    /// until VoiceOver or the keyboard comes to the row.
    var scrollsEachTime = false
    /// Whether the keyboard comes to the row too.
    var takesKeyboard = false
    /// Whether VoiceOver returns to where it stood once the list's sheet has closed.
    var returnsVoiceOverOnClose = false
}

/// A list in a scroll view that draws only the rows in view, all of one height, while VoiceOver and the keyboard know the
/// whole list. The keyboard has it as one stop: Up and Down Arrow, Page Up and Page Down, Home, and End move through the rows,
/// Return or Space presses the one it is on, and Control-Return opens its menu.
struct LongList<Item, ID: Hashable & Sendable, Row: View>: View {
    /// What the list shows, in order.
    let items: [Item]
    /// What tells an item from the others for as long as it is listed.
    let id: KeyPath<Item, ID>
    /// The height of a row, with the line under it.
    let rowHeight: CGFloat
    /// Where VoiceOver lands.
    let landing: LongListLanding<ID>
    /// The name of the rotor that lists the rows, and what it calls an item.
    let rotorName: String
    let rotorLabel: (Item) -> String
    /// What an item's row says and does.
    let describe: (Item) -> LongListRow
    /// An item's row as it is drawn, but for its side buttons.
    @ViewBuilder let row: (Item) -> Row

    /// The row the keyboard is on, while the list has the keyboard.
    @State private var keyboardRow: ID?
    /// Reaches the view that holds the elements.
    @State private var elements = LongListElements()
    /// The window's keys in force, which an action whose command has one names after its own name (FR22).
    @Environment(\.shortcutKeys) private var keys

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items, id: id) { item in drawnRow(item) }
            }
            // VoiceOver has the elements behind the rows instead.
            .accessibilityHidden(true)
            .background(LongListElementsHost(elements: elements, contents: contents))
        }
        .background { if landing.row != nil { arrival.id(landing.request) } }
    }

    /// Brings VoiceOver, and the keyboard where it is to come too, to the marked element once the list is in a window.
    private var arrival: VoiceOverFocus {
        var arrival = VoiceOverFocus(returnsVoiceOverOnClose: landing.returnsVoiceOverOnClose)
        if landing.takesKeyboard { arrival.takesKeyboard = { [elements] in elements.view?.takeKeyboard() } }
        return arrival
    }

    /// An item's row for the eye and the pointer, tinted while the keyboard is on it. Nothing in it takes the keyboard, whose
    /// stop is the list.
    private func drawnRow(_ item: Item) -> some View {
        let content = describe(item)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                row(item)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { content.press?() } // lint-ok: for the pointer; the row's element is the button
                ForEach(Array(content.sideButtons.enumerated()), id: \.offset) { _, button in
                    Image(systemName: button.systemImage) // lint-ok: hidden with all the rows; its element has the name
                        .frame(width: LongListElement.sideButtonWidth)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: button.perform) // lint-ok: for the pointer; its element is the button
                        .help(button.help)
                }
            }
            Divider()
        }
        .frame(height: rowHeight)
        .background(Color.accentColor.opacity(item[keyPath: id] == keyboardRow ? 0.25 : 0))
        .contextMenu {
            ForEach(Array(content.actions.enumerated()), id: \.offset) { _, action in
                Button(action.name, action: action.perform)
            }
        }
    }

    /// What the elements stand for, as the list is now.
    private var contents: LongListContents {
        LongListContents(
            ids: items.map { AnyHashable($0[keyPath: id]) },
            sideButtonCount: items.first.map { describe($0).sideButtons.count } ?? 0,
            rowHeight: rowHeight,
            landingIndex: landing.row.flatMap { row in items.firstIndex { $0[keyPath: id] == row } },
            landingRequest: landing.request,
            landingScrollsEachTime: landing.scrollsEachTime,
            rotorName: rotorName,
            rotorLabel: { rotorLabel(items[$0]) },
            describe: { describe(items[$0]) },
            actionName: { keys.title($0.name, naming: $0.shortcut) },
            keyboardMoved: { keyboardRow = $0?.base as? ID }
        )
    }
}

/// What a `LongList` tells the view that holds its elements.
struct LongListContents {
    /// Each row's identity, in order.
    let ids: [AnyHashable]
    /// How many buttons each row has beside its own.
    let sideButtonCount: Int
    /// The height of each row.
    let rowHeight: CGFloat
    /// The index of the row VoiceOver lands on, if it is listed, and the number of the request for it.
    let landingIndex: Int?
    let landingRequest: Int
    /// Whether each such request scrolls the list (`LongListLanding.scrollsEachTime`).
    let landingScrollsEachTime: Bool
    /// The two together, to tell one landing from the next.
    var landing: Landing? { landingIndex.map { Landing(row: ids[$0], request: landingRequest) } }
    /// The rotor's name, and what it calls the row at an index.
    let rotorName: String
    let rotorLabel: (Int) -> String
    /// What the row at an index says and does.
    let describe: (Int) -> LongListRow
    /// What VoiceOver calls an action.
    let actionName: (VoiceOverAction) -> String
    /// Told which row the keyboard is on, or nil once it has left the list.
    let keyboardMoved: (AnyHashable?) -> Void

    /// One request for VoiceOver to land.
    struct Landing: Equatable {
        let row: AnyHashable
        let request: Int
    }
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
        return view
    }

    func updateNSView(_ view: LongListElementsView, context: Context) {
        view.show(contents)
    }
}

// MARK: - The Elements' View

/// Holds a `LongList`'s elements and takes the keyboard for it. It draws nothing, and the pointer goes past it to the rows.
///
/// The elements are given to the scroll view around it. As children of a view inside SwiftUI's, macOS sorted them all by their
/// places at every question, which took 0.4 seconds at 2,912 rows and a second at 6,000.
final class LongListElementsView: NSView, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    /// What the list shows now.
    private(set) var contents: LongListContents?
    /// The rows' elements, in order. Each stays with its row while others come and go, so VoiceOver keeps its place.
    private(set) var elements: [LongListElement] = []
    /// The rows whose elements VoiceOver has now.
    private(set) var givenRows = IndexSet()
    /// The row that VoiceOver or the keyboard came to last, or that VoiceOver is asked to land on.
    private(set) var place: Int?
    /// Whether VoiceOver is on its way to the row it lands on, or came there a moment ago.
    private var isArriving = false
    /// What the rows asked about say and do, until the list shows something else. VoiceOver asks for each row's words five
    /// times as a list opens, and making them took most of the time the list took to answer.
    private var describedRows: [Int: LongListRow] = [:]
    /// The row the keyboard is on, or was on last.
    private(set) var keyboardIndex: Int?
    /// The latest request the rows have had their places for.
    private var shownRequest: Int?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `contents` from now on.
    func show(_ contents: LongListContents) {
        let previous = self.contents
        self.contents = contents
        describedRows = [:]
        let isRenewed = previous?.ids != contents.ids
        if isRenewed { renewElements(from: previous?.ids ?? []) }
        let bringsVoiceOver = contents.landing != nil && contents.landing != previous?.landing
        if bringsVoiceOver { (place, isArriving) = (contents.landingIndex, true) }
        giveRows(anew: isRenewed || bringsVoiceOver)
        needsLayout = true
    }

    /// Makes elements for the rows that are new, and keeps those of the rows that were listed, whose identities were
    /// `previous`. VoiceOver and the keyboard stay on their rows, or near them once those rows have gone; where every row is
    /// new, as after another search, they begin anew.
    private func renewElements(from previous: [AnyHashable]) {
        let before = elements
        var kept = Dictionary(zip(previous, before)) { first, _ in first }
        // An element that isn't kept stands for no row any more.
        for element in before { element.index = nil }
        elements = (contents?.ids ?? []).enumerated().map { index, id in
            let element = kept.removeValue(forKey: id) ?? LongListElement(.row, in: self)
            element.index = index
            return element
        }
        // `giveRows` gives the rows anew, but none without a scroll view, and those it gave before may have gone.
        givenRows = []
        /// Where the row that was at `index` is now. Once it has gone: where one row went, as by a Delete, the row after it, which
        /// took its place; where many did, as by the level filter, the row before it, the heading it was under.
        func moved(_ index: Int) -> Int? {
            guard before.indices.contains(index) else { return nil }
            // Both begin at the row itself.
            let earlier = before[...index].lazy.reversed().compactMap(\.index).first
            let later = before[index...].lazy.compactMap(\.index).first
            return kept.count == 1 ? later ?? earlier : earlier ?? later
        }
        keyboardIndex = keyboardIndex.flatMap(moved)
        place = place.flatMap(moved)
        // Where the keyboard's row has gone, the one it is on now must be drawn so, or Return would press a row nobody can tell.
        // SwiftUI takes no such word amid its update, so it comes a turn later.
        DispatchQueue.main.async { [weak self] in
            if let self, let index = self.keyboardIndex, self.window?.firstResponder === self { self.keyboardIsOn(index) }
        }
    }

    /// What the row at `index` says and does; nil when there is no such row.
    func row(at index: Int?) -> LongListRow? {
        guard let contents, let index, contents.ids.indices.contains(index) else { return nil }
        if let known = describedRows[index] { return known }
        let row = contents.describe(index)
        describedRows[index] = row
        return row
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

    /// Scrolls just far enough to show the row at `index`, or, when `centered`, to the middle of the list.
    func scrollToRow(_ index: Int?, centered: Bool = false) {
        guard let index, elements.indices.contains(index) else { return }
        var place = frame(ofRow: index)
        if centered, let shown = enclosingScrollView?.documentVisibleRect.height, shown > place.height {
            place = place.insetBy(dx: 0, dy: (place.height - shown) / 2)
        }
        scrollToVisible(place)
    }

    /// The rows in view, once the row VoiceOver lands on has been brought there.
    private var rowsInView: Range<Int> {
        guard let contents, shownRequest == contents.landingRequest, contents.rowHeight > 0, !visibleRect.isEmpty else { return 0..<0 }
        return Int(visibleRect.minY / contents.rowHeight)..<Int((visibleRect.maxY / contents.rowHeight).rounded(.up))
    }

    /// Watches the scroll view the list is in, since a client such as Voice Control asks about the rows in view.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        if window != nil, let shown = enclosingScrollView?.contentView {
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: shown)
        }
        giveRows(anew: true)
    }

    /// Other rows are in view.
    @objc private func scrolled(_ notification: Notification) { giveRows() }

    /// Once the rows of a list that comes have their places, brings the one VoiceOver lands on to the middle of the view.
    ///
    /// So does a later request that `scrollsEachTime`, as Current Heading's does. For any other the list stays where it is until
    /// VoiceOver or the keyboard comes to the row (`bringRow`). Such a request follows a Delete: the next bookmark takes the
    /// place of the deleted one, under the pointer, as in a short list, and a second click on Delete deletes that one, not one
    /// that was scrolled there.
    override func layout() {
        super.layout()
        guard let contents, shownRequest != contents.landingRequest, window != nil, bounds.height > 0 else { return }
        let hasJustCome = shownRequest == nil
        shownRequest = contents.landingRequest
        if hasJustCome || contents.landingScrollsEachTime { scrollToRow(contents.landingIndex, centered: true) }
        giveRows()
    }

    // MARK: Accessibility

    /// What holds the elements for VoiceOver: the scroll view, or this view when it is in none.
    var accessibilityContainer: NSView { enclosingScrollView ?? self }

    /// VoiceOver has come to the row at `index`. The keyboard, while the list has it, goes on from there.
    fileprivate func voiceOverCame(toRow index: Int) {
        bringRow(index)
        if window?.firstResponder === self { keyboardIsOn(index) }
        if isArriving, let landing = contents?.landing {
            DispatchQueue.main.asyncAfter(deadline: .now() + LongListRule.arrivalTime) { [weak self] in
                guard let self, self.contents?.landing == landing else { return }
                self.isArriving = false
                self.giveRows()
            }
        }
    }

    /// VoiceOver or the keyboard comes to the row at `index`: it is brought into view, and VoiceOver gets the rows after it in
    /// good time.
    private func bringRow(_ index: Int) {
        if index != contents?.landingIndex { isArriving = false }
        place = index
        scrollToRow(index)
        giveRows()
    }

    /// Gives VoiceOver the elements of the rows it needs, if it lacks any or they are to be given `anew`: the scroll view
    /// answers with them, and after them with its scroll bar, as any scroll view does.
    ///
    /// VoiceOver isn't told. It asks for the rows again as it goes on, and SwiftUI tells it of every change in the sheet; told
    /// of more rows, it would ask about each of them at once.
    private func giveRows(anew: Bool = false) {
        guard let scrollView = enclosingScrollView, let contents else { return }
        let (inView, count) = (rowsInView, elements.count)
        // Where the system doesn't tell the app where VoiceOver is, VoiceOver has every row.
        let needed = VoiceOverLanding.hearsLandings
            ? LongListRule.rowsNeeded(around: place, inView: inView, of: count, arriving: isArriving) : IndexSet(elements.indices)
        guard anew || !givenRows.isSuperset(of: needed) else { return }
        givenRows = needed.union(LongListRule.rowsGiven(around: place, inView: inView, of: count, arriving: isArriving))
        let given = givenRows.map { elements[$0] }
        let bars: [Any] = scrollView.verticalScroller.map { [$0] } ?? []
        scrollView.setAccessibilityChildren(given + bars)
        scrollView.setAccessibilityChildrenInNavigationOrder(given)
        scrollView.setAccessibilityContents(given)
        scrollView.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(label: contents.rotorName, itemSearchDelegate: self)])
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { givenRows.map { elements[$0] } }

    /// The next row in the direction the rotor goes whose name holds what the listener has typed, if anything.
    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let contents else { return nil }
        let step = parameters.searchDirection == .next ? 1 : -1
        let current = (parameters.currentItem?.targetElement as? LongListElement)?.index
        var index = current.map { $0 + step } ?? (step > 0 ? 0 : elements.count - 1)
        while elements.indices.contains(index) {
            let label = contents.rotorLabel(index)
            if parameters.filterString.isEmpty || label.localizedStandardContains(parameters.filterString) {
                let result = NSAccessibilityCustomRotor.ItemResult(targetElement: elements[index].mainButton)
                result.customLabel = label
                return result
            }
            index += step
        }
        return nil
    }

    // MARK: The Keyboard

    override var acceptsFirstResponder: Bool { !elements.isEmpty }

    /// A window that opens gives the keyboard to its first control, by its place, and a list scrolled far down lies far above
    /// the others. VoiceOver would then begin in the list, before the app brings it to its row, and say only half of it. So the
    /// list is one of Tab's stops only in a window that is open, and the sheet opens as it does with a short list.
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && window?.isVisible == true }

    /// Takes the keyboard, at the row VoiceOver lands on.
    func takeKeyboard() {
        if let landing = contents?.landingIndex { place = landing }
        if window?.firstResponder === self { moveKeyboard(to: place ?? 0) } else { window?.makeFirstResponder(self) }
    }

    /// Takes the keyboard at the row at `index`, which an assistive tool has set it to. VoiceOver does so on its way to every row
    /// it goes to, in a short list too, so the keys act on the row it is on.
    ///
    /// It is told so before it lands there, as SwiftUI tells it of every control of its own (1,088 of 1,088 moves), since it doesn't
    /// follow to the row that it was told of last. Not told of its own moves, it came back to the heading that the keyboard had come
    /// to as the sheet opened only by a second request, 1.8 seconds after Current Heading; told, after 0.1 to 0.3, 27 of 27.
    fileprivate func takeKeyboard(atRow index: Int) {
        bringRow(index)
        isSetByTool = true
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        isSetByTool = false
        keyboardIsOn(index)
        if elements.indices.contains(index) { VoiceOverLanding.shared.keyboardCame(to: elements[index].mainButton) }
    }

    /// Whether an assistive tool is setting the keyboard to a row just now.
    private var isSetByTool = false

    override func becomeFirstResponder() -> Bool {
        if !isSetByTool { moveKeyboard(to: keyboardStart) }
        return true
    }

    /// Where the keyboard begins: at the row that VoiceOver or the keyboard was on last, or that VoiceOver lands on, else at the
    /// first in view.
    private var keyboardStart: Int {
        place ?? contents.map { Int((visibleRect.minY / max($0.rowHeight, 1)).rounded(.up)) } ?? 0
    }

    override func resignFirstResponder() -> Bool {
        contents?.keyboardMoved(nil)
        return true
    }

    /// Moves the keyboard `rows` rows on. Where it is on none, as when another search has brought all other rows, it begins.
    private func moveKeyboard(by rows: Int) {
        moveKeyboard(to: keyboardIndex.map { $0 + rows } ?? keyboardStart)
    }

    /// Moves the keyboard to the row at `index`, or as far as the list goes. VoiceOver's cursor follows the keyboard.
    private func moveKeyboard(to index: Int) {
        guard !elements.isEmpty else { return }
        let index = min(max(index, 0), elements.count - 1)
        bringRow(index)
        keyboardIsOn(index)
        VoiceOverLanding.shared.keyboardCame(to: elements[index].mainButton)
    }

    /// The keyboard is on the row at `index` now, which is drawn so.
    private func keyboardIsOn(_ index: Int) {
        guard let contents, contents.ids.indices.contains(index) else { return }
        keyboardIndex = index
        contents.keyboardMoved(contents.ids[index])
    }

    override func keyDown(with event: NSEvent) {
        guard let contents, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else {
            return super.keyDown(with: event)
        }
        let page = max(1, Int(visibleRect.height / max(contents.rowHeight, 1)) - 1)
        switch event.specialKey {
        case .upArrow?: moveKeyboard(by: -1)
        case .downArrow?: moveKeyboard(by: 1)
        case .pageUp?: moveKeyboard(by: -page)
        case .pageDown?: moveKeyboard(by: page)
        case .home?: moveKeyboard(to: 0)
        case .end?: moveKeyboard(to: elements.count - 1)
        case .carriageReturn?, .enter?: pressRow(with: event)
        default: event.charactersIgnoringModifiers == " " ? pressRow(with: event) : super.keyDown(with: event)
        }
    }

    /// Presses the row the keyboard is on, or the button beside it that VoiceOver is on. A key held down presses it once.
    private func pressRow(with event: NSEvent) {
        guard !event.isARepeat, let keyboardIndex else { return }
        let element = VoiceOverLanding.shared.voiceOverElement as? LongListElement
        let button = element.flatMap { $0.isBeside(row: keyboardIndex, of: self) ? $0 : nil }
        if let button { button.press?() } else { row(at: keyboardIndex)?.press?() }
    }

    /// The Mac's key for a context menu, Control-Return, opens the one of the row the keyboard is on. Tab never comes to the
    /// buttons beside a row here, so without VoiceOver or the pointer this is the way to what they do.
    @available(macOS 15, *)
    override func showContextMenuForSelection(_ sender: Any?) { keyboardElement?.openMenu() }

    /// Whether the keyboard is on the row at `index`.
    func hasKeyboard(atRow index: Int?) -> Bool {
        index != nil && index == keyboardIndex && window?.firstResponder === self
    }

    /// The element of the row the keyboard is on, while the list has the keyboard.
    private var keyboardElement: LongListElement? {
        guard let keyboardIndex, elements.indices.contains(keyboardIndex), hasKeyboard(atRow: keyboardIndex) else { return nil }
        return elements[keyboardIndex].mainButton
    }

    /// That element, for VoiceOver to follow. AppKit asks on the main thread, but doesn't declare it.
    nonisolated override var accessibilityFocusedUIElement: Any? {
        MainActor.assumeIsolated { MainThreadBound(value: keyboardElement) }.value
    }
}

// MARK: - The Elements

/// A row of a `LongList` as VoiceOver finds it, or a button in one. It asks the list for its words each time, so nothing is
/// made for the rows that VoiceOver never reads.
@MainActor
final class LongListElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    /// What an element stands for.
    enum Part: Equatable {
        /// The whole row: a button, or a group in a list whose rows hold several.
        case row
        /// The row's own button in such a group.
        case ownButton
        /// The button beside it with this number, from 0.
        case sideButton(Int)
    }

    /// How wide a button beside the row's own is drawn.
    static let sideButtonWidth: CGFloat = 32

    /// The list's view.
    private weak var list: LongListElementsView?
    /// What the element stands for.
    let part: Part
    /// The row's place in the list; nil once the row has gone.
    fileprivate(set) var index: Int? { didSet { for button in madeButtons { button.index = index } } }
    /// The group a button is in.
    private weak var group: LongListElement?
    /// A group's buttons, made when they are first asked for.
    private var madeButtons: [LongListElement] = []

    fileprivate init(_ part: Part, in list: LongListElementsView?, group: LongListElement? = nil) {
        self.part = part
        self.list = list
        self.group = group
        index = group?.index
        super.init()
    }

    // MARK: What It Stands For

    /// What the element's row says and does now.
    private var row: LongListRow? { list?.row(at: index) }
    /// Whether the element is a row that holds several buttons.
    private var isGroup: Bool { part == .row && sideButtonCount > 0 }
    private var sideButtonCount: Int { list?.contents?.sideButtonCount ?? 0 }
    /// Whether the element is what a press of the row presses, where VoiceOver lands and the keyboard is.
    private var isMainButton: Bool { part == .ownButton || (part == .row && !isGroup) }
    /// Whether the element is a button beside the row at `index` of `list`.
    fileprivate func isBeside(row index: Int, of list: LongListElementsView) -> Bool {
        self.list === list && self.index == index && part != .row && part != .ownButton
    }

    /// A group's buttons: the row's own, then those beside it.
    private var buttons: [LongListElement] {
        guard isGroup else { return [] }
        if madeButtons.count != sideButtonCount + 1 {
            let parts = [Part.ownButton] + (0..<sideButtonCount).map(Part.sideButton)
            madeButtons = parts.map { LongListElement($0, in: list, group: self) }
        }
        return madeButtons
    }

    /// The row's own button: the row itself, unless it is a group.
    var mainButton: LongListElement { buttons.first ?? self }

    /// VoiceOver has landed on the element.
    func voiceOverLanded() {
        if let index { list?.voiceOverCame(toRow: index) }
    }

    /// The button beside the row's own that the element is, if it is one.
    private var sideButton: LongListRow.SideButton? {
        guard case .sideButton(let number) = part, let all = row?.sideButtons, all.indices.contains(number) else { return nil }
        return all[number]
    }

    /// What VoiceOver offers as actions on the element, and in its menu: the row's commands, but for a button beside its own.
    private var actions: [VoiceOverAction] { isGroup || isMainButton ? row?.actions ?? [] : [] }

    /// What pressing the element does: the row's own for a group too, where VoiceOver goes from row to row. Nil once the row
    /// has gone.
    fileprivate var press: (() -> Void)? {
        if case .sideButton = part { sideButton?.perform } else { row?.press }
    }

    /// Where the element is on the screen.
    private var place: NSRect {
        let wholeRow = list?.screenFrame(ofRow: index) ?? .zero
        var place = wholeRow
        let width = Self.sideButtonWidth
        switch part {
        case .row: break
        case .ownButton: place.size.width -= CGFloat(sideButtonCount) * width
        case .sideButton(let number):
            place.origin.x = place.maxX - CGFloat(sideButtonCount - number) * width
            place.size.width = width
        }
        // In a language written from right to left the row is drawn the other way round.
        if list?.userInterfaceLayoutDirection == .rightToLeft { place.origin.x = wholeRow.minX + wholeRow.maxX - place.maxX }
        return place
    }

    // MARK: What VoiceOver Asks

    /// Reads an answer for AppKit, which asks an element on the main thread only, but doesn't declare it.
    private nonisolated func answer<Answer>(_ read: @MainActor (LongListElement) -> Answer) -> Answer {
        let element = MainThreadBound(value: self)
        return MainActor.assumeIsolated { MainThreadBound(value: read(element.value)) }.value
    }

    nonisolated override func isAccessibilityElement() -> Bool { true }
    nonisolated override func isAccessibilityEnabled() -> Bool { true }
    nonisolated override func accessibilityParent() -> Any? { answer { $0.group ?? $0.list?.accessibilityContainer } }
    nonisolated override func accessibilityWindow() -> Any? { answer { $0.list?.window } }
    nonisolated override func accessibilityTopLevelUIElement() -> Any? { answer { $0.list?.window } }
    nonisolated override func accessibilityChildren() -> [Any]? { answer { $0.buttons } }
    nonisolated override func accessibilityRole() -> NSAccessibility.Role? { answer { $0.isGroup ? .group : .button } }
    nonisolated override func accessibilityLabel() -> String? { answer { $0.sideButton?.label ?? $0.row?.label } }
    nonisolated override func accessibilityHelp() -> String? { answer { $0.isMainButton ? $0.row?.hint : $0.sideButton?.help } }
    nonisolated override func accessibilityFrame() -> NSRect { answer { $0.place } }
    nonisolated override func isAccessibilitySelected() -> Bool { answer { $0.isMainButton && $0.row?.isSelected == true } }
    nonisolated override func isAccessibilityFocused() -> Bool { answer { $0.isMainButton && $0.list?.hasKeyboard(atRow: $0.index) == true } }

    /// Takes the keyboard for the row (`LongListElementsView.takeKeyboard(atRow:)`).
    nonisolated override func setAccessibilityFocused(_ isFocused: Bool) {
        answer { element in
            if isFocused, element.isMainButton, let index = element.index { element.list?.takeKeyboard(atRow: index) }
        }
    }

    /// The mark `VoiceOverLanding` finds its target by.
    nonisolated override func accessibilityIdentifier() -> String {
        answer { $0.isMainButton && $0.index != nil && $0.index == $0.list?.contents?.landingIndex ? voiceOverFocusID : "" }
    }

    nonisolated override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        answer { element in
            guard let name = element.list?.contents?.actionName else { return nil }
            return element.actions.map { action in
                NSAccessibilityCustomAction(name: name(action)) { action.perform(); return true }
            }
        }
    }

    /// Only what does something is offered: a group doesn't take the keyboard, nor a button beside the row's own, which has no
    /// menu either.
    nonisolated override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(accessibilityPerformPress): answer { $0.press != nil }
        case #selector(accessibilityPerformShowMenu): answer { !$0.actions.isEmpty }
        case #selector(setAccessibilityFocused(_:)): answer { $0.isMainButton && $0.index != nil }
        default: super.isAccessibilitySelectorAllowed(selector)
        }
    }

    /// Presses the element once VoiceOver has its answer, since a press may close the list.
    nonisolated override func accessibilityPerformPress() -> Bool {
        answer { element in
            guard element.press != nil else { return false }
            DispatchQueue.main.async { [weak element] in element?.press?() }
            return true
        }
    }

    /// Opens the row's context menu once VoiceOver has its answer, since the menu waits for a choice. The run loop opens it: in a
    /// block of the main queue it would hold up every other block, and speech and playback with them, until the choice is made.
    nonisolated override func accessibilityPerformShowMenu() -> Bool {
        answer { element in
            guard !element.actions.isEmpty else { return false }
            element.perform(#selector(openMenu), with: nil, afterDelay: 0)
            return true
        }
    }

    /// Shows a menu at a point of a view, and returns once it has closed. A test shows none.
    static var showMenu: @MainActor (NSMenu, NSPoint, NSView) -> Void = { $0.popUp(positioning: nil, at: $1, in: $2) }

    /// Opens the row's context menu at the row.
    @objc fileprivate func openMenu() {
        guard let list, let window = list.window else { return }
        list.scrollToRow(index)
        let menu = NSMenu()
        for action in actions { menu.addItem(LongListMenuChoice(action).item) }
        let place = window.convertFromScreen(place)
        Self.showMenu(menu, list.convert(NSPoint(x: place.minX + 20, y: place.midY), from: nil), list)
    }
}

/// What an item of a row's context menu does. The item keeps it.
@MainActor
private final class LongListMenuChoice: NSObject {
    /// The row's action.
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
