import AppKit
import SwiftUI
import TextMouthBase

// The lists of a book's reader in the Mac app: Headings, Bookmarks and the results of Search in Book (B221, FU105).
//
// SwiftUI's own list of buttons served VoiceOver badly, however long it was. It makes an accessibility element for each row at
// VoiceOver's first question, and for each control that can take the keyboard's focus it searches the whole window. So the time
// grows with the square of the rows: 60 bookmarks took 3 seconds to open, and the Headings of a book with 2,912 of them stood
// still for over a minute. It also makes its rows anew after a Delete, and VoiceOver then began the next bookmark twice in 25
// of 25 (B240). A `LazyVStack` lets rows go as they leave the view, and VoiceOver loses its place with them; a `List` is a table.
//
// A `LongList` draws only the rows in view and has one light element for every row, drawn or not. An element lives as long as
// its row is listed, and makes its words only when it is asked for them. VoiceOver is given the elements around the row it is
// on, and more as it goes on (`LongListRule.rowsGiven`).
//
// Each row is as high as its words need, and nobody knows how high before it is drawn. So a row is measured as it comes into
// view, and the height of one that never did is guessed from the first ones (`LongListElementsView.settle(_:at:)`).

/// How much of a `LongList` VoiceOver has.
enum LongListRule {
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
        /// The command the button carries out: its picture, and its name, which the pointer shows.
        let command: VoiceOverAction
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

/// A list in a scroll view that draws only the rows in view, each as high as its words need, while VoiceOver and the keyboard
/// know the whole list. Up and Down Arrow, Page Up and Page Down, Home, and End move the keyboard through the rows, Return or
/// Space presses what it is on, and Control-Return opens the row's menu. With Keyboard Navigation on, Tab goes from a row to
/// the buttons beside it and then out of the list.
struct LongList<Item, ID: Hashable & Sendable, Row: View>: View {
    /// What the list shows, in order.
    let items: [Item]
    /// What tells an item from the others for as long as it is listed.
    let id: KeyPath<Item, ID>
    /// What VoiceOver calls the list, if it has a name.
    var name: String?
    /// Where VoiceOver lands.
    let landing: LongListLanding<ID>
    /// The name of the rotor that lists the rows, and what it calls an item.
    let rotorName: String
    let rotorLabel: (Item) -> String
    /// What an item's row says and does.
    let describe: (Item) -> LongListRow
    /// An item's row as it is drawn, but for its side buttons and the space around it.
    @ViewBuilder let row: (Item) -> Row

    /// Reaches the view that holds the rows and their elements.
    @State private var elements = LongListElements()
    /// The window's keys in force, which an action whose command has one names after its own name (FR22).
    @Environment(\.shortcutKeys) private var keys

    var body: some View {
        LongListHost(elements: elements, contents: contents)
            .background { if landing.row != nil { arrival.id(landing.request) } }
    }

    /// Brings VoiceOver, and the keyboard where it is to come too, to the marked element once the list is in a window.
    private var arrival: VoiceOverFocus {
        var arrival = VoiceOverFocus(returnsVoiceOverOnClose: landing.returnsVoiceOverOnClose)
        if landing.takesKeyboard { arrival.takesKeyboard = { [elements] in elements.view?.takeKeyboard() } }
        return arrival
    }

    /// What the list's view shows, as the list is now.
    private var contents: LongListContents {
        LongListContents(
            ids: items.map { AnyHashable($0[keyPath: id]) },
            name: name,
            sideButtonCount: items.first.map { describe($0).sideButtons.count } ?? 0,
            landingIndex: landing.row.flatMap { row in items.firstIndex { $0[keyPath: id] == row } },
            landingRequest: landing.request,
            landingScrollsEachTime: landing.scrollsEachTime,
            rotorName: rotorName,
            rotorLabel: { rotorLabel(items[$0]) },
            describe: { describe(items[$0]) },
            draw: { index, described, stop in AnyView(LongListDrawnRow(row: described, keyboardStop: stop) { row(items[index]) }) },
            actionName: { keys.title($0.name, naming: $0.shortcut) }
        )
    }
}

/// A row as the eye and the pointer have it: its own button, those beside it, and a line under them. The keyboard and VoiceOver
/// have the list's elements instead, so nothing here is a stop of theirs.
private struct LongListDrawnRow<Content: View>: View {
    /// What the row does.
    let row: LongListRow
    /// Which of the row's buttons the keyboard is on (`LongListElementsView.keyboardStop`), or nil when it isn't in the row.
    let keyboardStop: Int?
    /// What the row shows.
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button { row.press?() } label: {
                    content()
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .overlay { ring(atStop: 0) }
                ForEach(Array(row.sideButtons.enumerated()), id: \.offset) { number, button in
                    Button(action: button.command.perform) {
                        Label(button.command.name, systemImage: button.command.systemImage ?? "")
                            .labelStyle(.iconOnly)
                            .frame(width: LongListElement.sideButtonWidth)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .focusable(false)
                    .help(button.command.name)
                    .overlay { ring(atStop: number + 1) }
                }
            }
            .padding(.trailing, row.sideButtons.isEmpty ? 0 : LongListElement.spaceAfterButtons)
            .background(Color.accentColor.opacity(keyboardStop == nil ? 0 : 0.25))
            Divider()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The ring around the button the keyboard is on, in the system's colour for it, which follows Increase Contrast.
    @ViewBuilder private func ring(atStop stop: Int) -> some View {
        if stop == keyboardStop {
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3).padding(1)
        }
    }
}

/// What a `LongList` tells the view that holds its rows and their elements.
struct LongListContents {
    /// Each row's identity, in order.
    let ids: [AnyHashable]
    /// What VoiceOver calls the list.
    let name: String?
    /// How many buttons each row has beside its own.
    let sideButtonCount: Int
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
    /// The row at an index as it is drawn, given what it says and does, and which of its buttons the keyboard is on.
    let draw: (Int, LongListRow, Int?) -> AnyView
    /// What VoiceOver calls an action.
    let actionName: (VoiceOverAction) -> String

    /// One request for VoiceOver to land.
    struct Landing: Equatable {
        let row: AnyHashable
        let request: Int
    }
}

/// Reaches a `LongList`'s view from its other parts.
@MainActor
final class LongListElements {
    /// The view that holds the rows and their elements, while there is one.
    weak var view: LongListElementsView?
}

/// Puts a `LongList`'s scroll view among SwiftUI's views.
private struct LongListHost: NSViewRepresentable {
    let elements: LongListElements
    let contents: LongListContents

    func makeNSView(context: Context) -> LongListScrollView {
        let scrollView = LongListScrollView()
        elements.view = scrollView.list
        return scrollView
    }

    func updateNSView(_ scrollView: LongListScrollView, context: Context) {
        scrollView.list.show(contents, in: context.environment)
    }
}

/// The scroll view of a `LongList`.
///
/// It is AppKit's and not SwiftUI's, since every place in it must be known at once: where VoiceOver finds a row, where a click
/// falls and how far to scroll. SwiftUI's lazy stack guesses the places of the rows it has not drawn, and tells nobody.
final class LongListScrollView: NSScrollView {
    /// The view with the rows and their elements.
    let list = LongListElementsView()

    /// A list that shows nothing yet.
    init() {
        super.init(frame: .zero)
        verticalScroller = LongListScroller()
        hasVerticalScroller = true
        autohidesScrollers = true
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        list.autoresizingMask = [.width]
        documentView = list
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Never made from a file") }

    /// The element under a point of the screen, such as one VoiceOver's cursor follows the pointer to. AppKit asks on the main thread only, but
    /// doesn't declare it.
    nonisolated override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let found = MainActor.assumeIsolated { MainThreadBound(value: element(under: point)) }.value
        return found ?? super.accessibilityHitTest(point)
    }

    /// What lies under a point of the screen: a row's element, or the list itself where no row is; nil outside the rows' place.
    private func element(under point: NSPoint) -> Any? {
        guard let window, contentView.bounds.contains(contentView.convert(window.convertPoint(fromScreen: point), from: nil)) else { return nil }
        return list.element(atScreenPoint: point) ?? self
    }
}

/// The scroll bar of a `LongList`. With Keyboard Navigation on, AppKit's own is a stop of Tab's, between the list and the control after it.
private final class LongListScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override var acceptsFirstResponder: Bool { false }
}

/// A row of a `LongList` as it is drawn. The list has the keyboard for it, and its menu.
private final class LongListRowView: NSHostingView<AnyView> {
    /// The row's element, which outlives its drawing.
    weak var element: LongListElement?
    /// Whether it shows the row as it is now.
    var isCurrent = false

    override var acceptsFirstResponder: Bool { false }
    override var canBecomeKeyView: Bool { false }
    override func menu(for event: NSEvent) -> NSMenu? { element?.menu }
}

// MARK: - The Rows' View

/// Holds a `LongList`'s rows and their elements, and takes the keyboard for them.
///
/// The elements are given to the scroll view around it. As children of a view inside SwiftUI's, macOS sorted them all by their
/// places at every question, which took 0.4 seconds at 2,912 rows and a second at 6,000.
final class LongListElementsView: NSView, @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    /// What the list shows now, and what its rows inherit from the views around it, such as the language's direction.
    private(set) var contents: LongListContents?
    private var environment = EnvironmentValues()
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
    /// The latest request the rows have had their places for.
    private var shownRequest: Int?

    override var isFlipped: Bool { true }

    /// Shows `contents` from now on, in the `environment` of the views around the list.
    func show(_ contents: LongListContents, in environment: EnvironmentValues = EnvironmentValues()) {
        let previous = self.contents
        (self.contents, self.environment) = (contents, environment)
        describedRows = [:]
        userInterfaceLayoutDirection = environment.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        enclosingScrollView?.userInterfaceLayoutDirection = userInterfaceLayoutDirection
        enclosingScrollView?.setAccessibilityLabel(contents.name)
        for element in drawnElements { element.drawing?.isCurrent = false }
        let isRenewed = previous?.ids != contents.ids
        if isRenewed { renewElements(from: previous?.ids ?? []) }
        let bringsVoiceOver = contents.landing != nil && contents.landing != previous?.landing
        if bringsVoiceOver { (place, isArriving) = (contents.landingIndex, true) }
        giveRows(anew: isRenewed || bringsVoiceOver)
        needsLayout = true
    }

    /// Makes elements for the rows that are new, and keeps those of the rows that were listed, whose identities were
    /// `previous`. VoiceOver, the keyboard and the row at the top of the view stay on their rows, or near them once those rows
    /// have gone; where every row is new, as after another search, they begin anew.
    private func renewElements(from previous: [AnyHashable]) {
        let before = elements
        // Found while the places are still those of the rows before. A change that comes before the last one was laid out keeps the row
        // that one holds: the places are the new rows' by then, and the view still stands where the old ones were.
        let top = heldRow ?? topRow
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
            let earlier = before[...index].reversed().firstResult(\.index)
            let later = before[index...].firstResult(\.index)
            return kept.count == 1 ? later ?? earlier : earlier ?? later
        }
        // Once a row has gone the keyboard is on the next one's own button, or Return on Delete would delete that one too.
        if let keyboardIndex, before.indices.contains(keyboardIndex), before[keyboardIndex].index == nil { keyboardStop = 0 }
        keyboardIndex = keyboardIndex.flatMap(moved)
        place = place.flatMap(moved)
        heldRow = top.flatMap { top in moved(top.index).map { ($0, top.distance) } } ?? (elements.isEmpty ? nil : (0, 0))
        placeRows()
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

    /// How high a row is taken to be before any has been measured.
    private static let firstGuess: CGFloat = 32

    /// Where each row begins, from the top of the list, and, last, where the list ends.
    private var tops: [CGFloat] = [0]
    /// The mean height of the rows measured first, which every row that never came into view is taken to have.
    private var usualHeight: CGFloat?
    /// The elements whose rows are drawn now.
    private var drawnElements: [LongListElement] = []
    /// The width the rows are drawn for.
    private var drawnWidth: CGFloat = 0
    /// A row that stays where it is, `distance` below the top of the view, as the list is next laid out.
    private var heldRow: (index: Int, distance: CGFloat)?
    /// Whether the rows are being placed just now, and any scrolling is the list's own.
    private var isSettling = false

    /// What the scroll view shows of the list, in this view's places.
    private var shown: NSRect { enclosingScrollView?.contentView.bounds ?? bounds }

    /// Works out where each row begins from the heights known so far.
    private func placeRows() {
        if usualHeight == nil {
            let known = elements.compactMap(\.height)
            if !known.isEmpty { usualHeight = known.reduce(0, +) / CGFloat(known.count) }
        }
        let guess = usualHeight ?? Self.firstGuess
        tops = elements.reduce(into: [0]) { tops, element in tops.append(tops[tops.count - 1] + (element.height ?? guess)) }
    }

    /// Where the row at `index` is in this view.
    private func frame(ofRow index: Int) -> NSRect {
        NSRect(x: 0, y: tops[index], width: bounds.width, height: tops[index + 1] - tops[index])
    }

    /// Where the row at `index` is on the screen.
    func screenFrame(ofRow index: Int?) -> NSRect {
        guard let index, elements.indices.contains(index), let window else { return .zero }
        return window.convertToScreen(convert(frame(ofRow: index), to: nil))
    }

    /// The rows between two heights, also those of which only a part is.
    private func rows(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        guard !elements.isEmpty, bottom > top else { return 0..<0 }
        let first = max(0, firstRow(from: top.nextUp) - 1)
        return first..<max(first + 1, firstRow(from: bottom))
    }

    /// The first row that begins at a height or below it, or the number of rows when none does.
    private func firstRow(from height: CGFloat) -> Int {
        var (low, high) = (0, elements.count)
        while low < high {
            let middle = (low + high) / 2
            if tops[middle] < height { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The first row in view whose height is known, and how far below the top of the view it begins, which is less than nothing for
    /// a row that begins above it.
    private var topRow: (index: Int, distance: CGFloat)? {
        let inView = rows(from: shown.minY, to: shown.maxY)
        guard let index = inView.first(where: { elements[$0].height != nil }) ?? inView.first else { return nil }
        return (index, tops[index] - shown.minY)
    }

    /// Draws the row at `index`, unless it is drawn as it is now, and measures it.
    private func draw(_ index: Int) {
        let element = elements[index]
        guard element.drawing?.isCurrent != true, let contents, let row = row(at: index) else { return }
        let stop = isKeyboardHere && index == keyboardIndex ? keyboardStop : nil
        let content = AnyView(contents.draw(index, row, stop).frame(width: drawnWidth).environment(\.self, environment))
        let drawing: LongListRowView
        if let old = element.drawing {
            drawing = old
            drawing.rootView = content
        } else {
            drawing = LongListRowView(rootView: content)
            drawing.element = element
            element.drawing = drawing
            drawnElements.append(element)
            addSubview(drawing)
        }
        drawing.isCurrent = true
        element.height = drawing.fittingSize.height
    }

    /// Draws and measures the rows in view, with the row at `index` `distance` below the top of the view, as far as the list's ends
    /// let it be there.
    ///
    /// A row's height is known only once it is drawn, and then others may come into view, or go: so it goes on until all that are
    /// in view are drawn. The row that is held stays in its place meanwhile, and nothing jumps under the pointer.
    private func settle(_ index: Int, at distance: CGFloat) {
        guard let clipView = enclosingScrollView?.contentView, drawnWidth > 0, elements.indices.contains(index) else { return }
        isSettling = true
        defer { isSettling = false }
        heldRow = nil
        let height = clipView.bounds.height
        var top = clipView.bounds.minY
        // Pulled past an end with two fingers, the list springs back by itself.
        let isPulled = top < 0 || top > max(0, frame.height - height)
        var drawn = IndexSet()
        while true {
            let wanted = tops[index] - distance
            if !isPulled || abs(wanted - top) > 0.5 { top = min(max(wanted, 0), max(0, tops[elements.count] - height)) }
            // A few rows more to each side, so that scrolling finds them drawn.
            let missing = IndexSet(rows(from: top - height / 4, to: top + height * 5 / 4)).subtracting(drawn)
            guard !missing.isEmpty else { break }
            missing.forEach(draw)
            drawn.formUnion(missing)
            placeRows()
        }
        keepDrawings(ofRows: rows(from: top - height / 2, to: top + height * 3 / 2))
        guard abs(clipView.bounds.minY - top) > 0.01 else { return }
        clipView.scroll(to: NSPoint(x: clipView.bounds.minX, y: top))
        enclosingScrollView?.reflectScrolledClipView(clipView)
    }

    /// Draws what is in view now, and holds the row at the top of the view.
    private func settle() {
        if let held = heldRow ?? topRow {
            settle(held.index, at: held.distance)
        } else {
            keepDrawings(ofRows: 0..<0)
        }
    }

    /// Puts the drawings of `rows` in their places and does without the others, and makes this view as high as the list.
    private func keepDrawings(ofRows rows: Range<Int>) {
        drawnElements.removeAll { element in
            if let index = element.index, rows.contains(index) {
                element.drawing?.frame = frame(ofRow: index)
                return false
            }
            element.drawing?.removeFromSuperview()
            element.drawing = nil
            return true
        }
        setFrameSize(NSSize(width: drawnWidth, height: tops[elements.count]))
    }

    /// Scrolls just far enough to show the row at `index`, or, when `centered`, to the middle of the list.
    func scrollToRow(_ index: Int?, centered: Bool = false) {
        guard let index, elements.indices.contains(index), drawnWidth > 0 else { return }
        let (view, before) = (shown, frame(ofRow: index))
        // Drawn first, since its height says where it must begin to end at the bottom of the view.
        draw(index)
        placeRows()
        let height = tops[index + 1] - tops[index]
        if centered, height < view.height {
            settle(index, at: (view.height - height) / 2)
        } else if before.minY < view.minY || height > view.height {
            settle(index, at: 0)
        } else if before.minY + height > view.maxY {
            settle(index, at: view.height - height)
        } else {
            settle()
        }
    }

    /// The rows in view, once the row VoiceOver lands on has been brought there.
    private var rowsInView: Range<Int> {
        guard let contents, shownRequest == contents.landingRequest else { return 0..<0 }
        return rows(from: shown.minY, to: shown.maxY)
    }

    /// Watches the scroll view the list is in: other rows are to be drawn as it scrolls, and a client such as Voice Control asks
    /// about the rows in view.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        if window != nil, let clipView = enclosingScrollView?.contentView {
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clipView)
        }
        giveRows(anew: true)
    }

    /// Other rows are in view.
    @objc private func scrolled(_ notification: Notification) {
        guard !isSettling, shownRequest != nil else { return }
        settle()
        giveRows()
    }

    /// Lays the rows out, once the list has a size and after each change. As a list comes, the row VoiceOver lands on is in the
    /// middle of the view.
    ///
    /// So it is at a later request that `scrollsEachTime`, as Current Heading's does. For any other the list stays where it is until
    /// VoiceOver or the keyboard comes to the row (`bringRow`). Such a request follows a Delete: the next bookmark takes the
    /// place of the deleted one, under the pointer, and a second click on Delete deletes that one, not one that was scrolled there.
    override func layout() {
        super.layout()
        guard let contents, window != nil, shown.width > 0, shown.height > 0 else { return }
        let hasJustCome = shownRequest == nil, isNew = shownRequest != contents.landingRequest
        shownRequest = contents.landingRequest
        let landing = isNew && (hasJustCome || contents.landingScrollsEachTime) ? contents.landingIndex : nil
        drawRows(landingOn: landing)
        // A scroll bar that stands beside the rows comes once they are higher than the view, and goes once they aren't. The width changes
        // at once then, but from within this layout AppKit asks for no other, and the ends of the rows would stay under the bar.
        if drawnWidth != shown.width { drawRows(landingOn: landing) }
        giveRows()
    }

    /// Draws the rows in view as wide as the view is now, with the row at `landing`, if there is one, in its middle.
    private func drawRows(landingOn landing: Int?) {
        if drawnWidth != shown.width {
            drawnWidth = shown.width
            for element in drawnElements { element.drawing?.isCurrent = false }
        }
        if let landing { scrollToRow(landing, centered: true) } else { settle() }
    }

    // MARK: Accessibility

    /// What holds the elements for VoiceOver: the scroll view, or this view when it is in none.
    var accessibilityContainer: NSView { enclosingScrollView ?? self }

    /// VoiceOver has come to `element`. The keyboard, while the list has it, goes on from there.
    ///
    /// Not so where VoiceOver only follows it: while Down Arrow is held, VoiceOver comes to rows that the keyboard has left again,
    /// and would call it back.
    fileprivate func voiceOverCame(to element: LongListElement) {
        guard let index = element.index else { return }
        let isFollowing = followed.contains(element)
        if !isFollowing || element === keyboardElement { followed = [] }
        if isFollowing { giveRows() } else {
            bringRow(index)
            if window?.firstResponder === self { keyboardIsOn(index, stop: element.keyboardStop) }
        }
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

    /// The button at a point of the screen, or the row where it has none there.
    fileprivate func element(atScreenPoint point: NSPoint) -> LongListElement? {
        guard let window else { return nil }
        let height = convert(window.convertPoint(fromScreen: point), from: nil).y
        guard let index = rows(from: height, to: height.nextUp).first, height < tops[index + 1] else { return nil }
        return elements[index].element(at: point)
    }

    /// The next row in the direction the rotor goes whose name holds what the listener has typed, if anything, whichever
    /// kind of apostrophe, double quotation mark or space either has.
    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let contents else { return nil }
        let typed = parameters.filterString.foldingApostrophesAndSpaces()
        let step = parameters.searchDirection == .next ? 1 : -1
        let current = (parameters.currentItem?.targetElement as? LongListElement)?.index
        var index = current.map { $0 + step } ?? (step > 0 ? 0 : elements.count - 1)
        while elements.indices.contains(index) {
            let label = contents.rotorLabel(index)
            if typed.isEmpty || label.foldingApostrophesAndSpaces().localizedStandardContains(typed) {
                let result = NSAccessibilityCustomRotor.ItemResult(targetElement: elements[index].mainButton)
                result.customLabel = label
                return result
            }
            index += step
        }
        return nil
    }

    // MARK: The Keyboard

    /// The row the keyboard is on, or was on last.
    private(set) var keyboardIndex: Int?
    /// Which of the row's buttons the keyboard is on: 0 for the row's own, then those beside it from 1.
    private(set) var keyboardStop = 0
    /// Whether the list has the keyboard, for its drawing. The window says so only after it has asked.
    private var isKeyboardHere = false
    /// The elements the keyboard has gone to since VoiceOver last came to where it is: VoiceOver is still on its way to them.
    private var followed: Set<LongListElement> = []
    /// Whether an assistive tool is setting the keyboard to a row just now.
    private var isSetByTool = false
    /// Whether Tab goes to every button, as the Mac's Keyboard Navigation has it. A test says so itself.
    static var tabGoesToButtons: @MainActor () -> Bool = { NSApp.isFullKeyboardAccessEnabled }

    override var acceptsFirstResponder: Bool { !elements.isEmpty }

    /// A window that opens gives the keyboard to its first control, by its place, and a list scrolled far down lies far above
    /// the others. VoiceOver would then begin in the list, before the app brings it to its row, and say only half of it. So the
    /// list is one of Tab's stops only in a window that is open.
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && window?.isVisible == true }

    /// Takes the keyboard, at the row VoiceOver lands on.
    func takeKeyboard() {
        if let landing = contents?.landingIndex { place = landing }
        if window?.firstResponder === self { moveKeyboard(to: place ?? 0) } else { window?.makeFirstResponder(self) }
    }

    /// Takes the keyboard at `element`, a button that an assistive tool has set it to. VoiceOver does so on its way to every button
    /// it goes to, so the keys act on the one it is on.
    ///
    /// It is told so before it lands there, as SwiftUI tells it of every control of its own (1,088 of 1,088 moves), since it doesn't
    /// follow to the element that it was told of last. Not told of its own moves, it came back to the heading that the keyboard had
    /// come to as the sheet opened only by a second request, 1.8 seconds after Current Heading; told, after 0.1 to 0.3, 27 of 27.
    ///
    /// So it is with the buttons beside a row (B248). From a bookmark, of which it was told, the listener steps back to the Delete of
    /// the bookmark before it and presses it: the next bookmark is then the very one that VoiceOver was told of last, unless it was
    /// told of that Delete since.
    fileprivate func takeKeyboard(at element: LongListElement) {
        guard let index = element.index else { return }
        bringRow(index)
        isSetByTool = true
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        isSetByTool = false
        followed = [element]
        keyboardIsOn(index, stop: element.keyboardStop)
        VoiceOverLanding.shared.keyboardCame(to: element)
    }

    /// Coming back by Shift-Tab, the keyboard begins at the last of the row's buttons, as it does in any window.
    override func becomeFirstResponder() -> Bool {
        isKeyboardHere = true
        if !isSetByTool {
            let comesBack = window?.keyViewSelectionDirection == .selectingPrevious
            moveKeyboard(to: keyboardStart, stop: comesBack ? lastStop : 0)
        }
        return true
    }

    /// Where the keyboard begins: at the row that VoiceOver or the keyboard was on last, or that VoiceOver lands on, else at the
    /// first in view.
    private var keyboardStart: Int { place ?? firstRow(from: shown.minY) }

    /// The last of a row's buttons that Tab goes to.
    private var lastStop: Int { Self.tabGoesToButtons() ? contents?.sideButtonCount ?? 0 : 0 }

    override func resignFirstResponder() -> Bool {
        isKeyboardHere = false
        drawAnew(keyboardIndex)
        return true
    }

    /// Moves the keyboard to a button of the row at `index`, its own unless `stop` names another, or of the last row that way.
    /// VoiceOver's cursor follows the keyboard.
    private func moveKeyboard(to index: Int, stop: Int = 0) {
        guard !elements.isEmpty else { return }
        let index = min(max(index, 0), elements.count - 1)
        bringRow(index)
        keyboardIsOn(index, stop: stop)
        guard let element = elements[index].button(atStop: stop) else { return }
        followed.insert(element)
        VoiceOverLanding.shared.keyboardCame(to: element)
    }

    /// The keyboard is on a button of the row at `index` now, which is drawn so.
    private func keyboardIsOn(_ index: Int, stop: Int) {
        guard elements.indices.contains(index) else { return }
        let left = keyboardIndex
        (keyboardIndex, keyboardStop) = (index, stop)
        drawAnew(left)
        if left != index { drawAnew(index) }
    }

    /// Draws the row at `index` as it is now, if it is drawn at all.
    private func drawAnew(_ index: Int?) {
        guard let index, elements.indices.contains(index), let drawing = elements[index].drawing else { return }
        drawing.isCurrent = false
        draw(index)
    }

    /// The arrows and the keys for a page and an end go to a row's own button, wherever in its row the keyboard was: so Return never
    /// deletes a bookmark that somebody only came to. Tab goes through the row's buttons first, and leaves the list after the last.
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if let step = [.tab: 1, .backTab: -1][event.specialKey], modifiers.isSubset(of: .shift), let keyboardIndex,
           (0...lastStop).contains(keyboardStop + step) {
            return moveKeyboard(to: keyboardIndex, stop: keyboardStop + step)
        }
        guard modifiers.isEmpty else { return super.keyDown(with: event) }
        // Where the keyboard is on no row, as when another search has brought all other rows, a key begins at one.
        let start = keyboardStart, row = keyboardIndex
        switch event.specialKey {
        case .upArrow?: moveKeyboard(to: row.map { $0 - 1 } ?? start)
        case .downArrow?: moveKeyboard(to: row.map { $0 + 1 } ?? start)
        case .pageUp?: moveKeyboard(to: row.map { min($0 - 1, firstRow(from: tops[$0 + 1] - shown.height)) } ?? start)
        case .pageDown?: moveKeyboard(to: row.map { max($0 + 1, firstRow(from: (tops[$0] + shown.height).nextUp) - 2) } ?? start)
        case .home?: moveKeyboard(to: 0)
        case .end?: moveKeyboard(to: elements.count - 1)
        case .carriageReturn?, .enter?: press(with: event)
        default: event.charactersIgnoringModifiers == " " ? press(with: event) : super.keyDown(with: event)
        }
    }

    /// Presses the button the keyboard is on. A key held down presses it once.
    ///
    /// Where VoiceOver was on a button beside a row and has gone on to something that takes no keyboard, such as a text, the listener
    /// no longer has that button in mind. The key presses the row's own then, and deletes nothing.
    private func press(with event: NSEvent) {
        guard !event.isARepeat, let element = keyboardElement else { return }
        let hasLeft = !followed.contains(element) && VoiceOverLanding.shared.voiceOverElement.map { $0 !== element } == true
        if hasLeft { row(at: element.index)?.press?() } else { element.press?() }
    }

    /// The Mac's key for a context menu, Control-Return, opens the one of the row the keyboard is on.
    @available(macOS 15, *)
    override func showContextMenuForSelection(_ sender: Any?) { keyboardElement?.openMenu() }

    /// The button the keyboard is on, while the list has the keyboard.
    fileprivate var keyboardElement: LongListElement? {
        guard let keyboardIndex, elements.indices.contains(keyboardIndex), window?.firstResponder === self else { return nil }
        return elements[keyboardIndex].button(atStop: keyboardStop)
    }

    /// That button's element, for VoiceOver to follow. AppKit asks on the main thread, but doesn't declare it.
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

    /// How wide a button beside the row's own is drawn, and the space between the last one and the row's end, where a scroll bar that is
    /// laid over the list would cover it.
    static let sideButtonWidth: CGFloat = 28
    static let spaceAfterButtons: CGFloat = 8

    /// The list's view.
    private weak var list: LongListElementsView?
    /// What the element stands for.
    let part: Part
    /// The row's place in the list; nil once the row has gone.
    fileprivate(set) var index: Int? { didSet { for button in madeButtons { button.index = index } } }
    /// How high the row was when it was last drawn, or nil if it never was.
    fileprivate var height: CGFloat?
    /// The row as it is drawn, while it is. The list's view keeps it: VoiceOver can hold an element long after the list has closed, and
    /// the drawing's buttons hold the reader.
    fileprivate weak var drawing: LongListRowView?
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
    /// Which of its row's buttons the element is, as the keyboard counts them (`LongListElementsView.keyboardStop`). A group stands
    /// for the row's own.
    fileprivate var keyboardStop: Int { if case .sideButton(let number) = part { number + 1 } else { 0 } }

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

    /// The row's button at a `keyboardStop`; nil when it has none there.
    fileprivate func button(atStop stop: Int) -> LongListElement? {
        guard isGroup else { return stop == 0 ? self : nil }
        return buttons.indices.contains(stop) ? buttons[stop] : nil
    }

    /// The row's button at a point of the screen, or the row itself where none is.
    fileprivate func element(at point: NSPoint) -> LongListElement { buttons.first { $0.place.contains(point) } ?? self }

    /// VoiceOver has landed on the element.
    func voiceOverLanded() {
        list?.voiceOverCame(to: self)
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
        if case .sideButton = part { sideButton?.command.perform } else { row?.press }
    }

    /// Where the element is on the screen.
    private var place: NSRect {
        let wholeRow = list?.screenFrame(ofRow: index) ?? .zero
        var place = wholeRow
        let width = Self.sideButtonWidth, widthOfAll = sideButtonCount == 0 ? 0 : CGFloat(sideButtonCount) * width + Self.spaceAfterButtons
        switch part {
        case .row: break
        case .ownButton: place.size.width -= widthOfAll
        case .sideButton(let number):
            place.origin.x = place.maxX - widthOfAll + CGFloat(number) * width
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
    nonisolated override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? { answer { $0.buttons } }
    nonisolated override func accessibilityRole() -> NSAccessibility.Role? { answer { $0.isGroup ? .group : .button } }
    nonisolated override func accessibilityLabel() -> String? { answer { $0.sideButton?.label ?? $0.row?.label } }
    nonisolated override func accessibilityHelp() -> String? { answer { $0.isMainButton ? $0.row?.hint : $0.sideButton?.command.name } }
    nonisolated override func accessibilityFrame() -> NSRect { answer { $0.place } }
    nonisolated override func isAccessibilitySelected() -> Bool { answer { $0.isMainButton && $0.row?.isSelected == true } }
    nonisolated override func isAccessibilityFocused() -> Bool { answer { $0.list?.keyboardElement === $0 } }

    /// Takes the keyboard for the button (`LongListElementsView.takeKeyboard(at:)`).
    nonisolated override func setAccessibilityFocused(_ isFocused: Bool) {
        answer { if isFocused, !$0.isGroup { $0.list?.takeKeyboard(at: $0) } }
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

    /// Only what does something is offered: a group doesn't take the keyboard, and a button beside the row's own has no menu.
    nonisolated override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(accessibilityPerformPress): answer { $0.press != nil }
        case #selector(accessibilityPerformShowMenu): answer { !$0.actions.isEmpty }
        case #selector(setAccessibilityFocused(_:)): answer { !$0.isGroup && $0.index != nil }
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

    /// Brings the row into view for an assistive tool that asks for that (`AXScrollToVisible`), as Voice Control may; VoiceOver never did (FU101).
    /// AppKit has no method of its own for this action and hands it to this old one. All others go their usual way.
    @available(macOS, deprecated: 10.14)
    nonisolated override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        guard action.rawValue == "AXScrollToVisible" else { return super.accessibilityPerformAction(action) }
        answer { $0.list?.scrollToRow($0.index) }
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

    /// The row's context menu, for the pointer, the keyboard and VoiceOver alike; nil for a row without commands.
    var menu: NSMenu? {
        guard let actions = row?.actions, !actions.isEmpty else { return nil }
        let menu = NSMenu()
        for action in actions { menu.addItem(LongListMenuChoice(action).item) }
        return menu
    }

    /// Opens the row's context menu at the row.
    @objc fileprivate func openMenu() {
        guard let list, let window = list.window, let menu else { return }
        list.scrollToRow(index)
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

    /// The menu item for the action, with its picture; one that deletes is red.
    var item: NSMenuItem {
        let item = NSMenuItem(title: action.name, action: #selector(choose), keyEquivalent: "")
        item.target = self
        item.representedObject = self
        item.image = action.systemImage.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        if action.isDestructive {
            item.attributedTitle = NSAttributedString(
                string: action.name, attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.menuFont(ofSize: 0)]
            )
            item.image = item.image?.withSymbolConfiguration(.init(hierarchicalColor: .systemRed))
        }
        return item
    }

    @objc private func choose() { action.perform() }
}
