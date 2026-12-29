import Foundation

/// Which row of a list VoiceOver's focus should go to, for every list of the
/// iPhone app (the engineering review's F12).
///
/// Lists keep their original 350 ms limit, also used on return to the reader. There a request
/// at this limit preceded speech on Back in 38 of 38 trials. List returns are still unmeasured.
enum PhoneListFocus {
    static let settleDelay: TimeInterval = 0.35

    /// A returning row has no permanent identifier. Leave its binding untouched while listening:
    /// SwiftUI dismisses accessibility focus when set to nil. After our own write the binding can
    /// be stale, so the element we asked from cannot prove that VoiceOver moved.
    /// Keep the checks and requests generic, as StableSort does. Every screen
    /// has its own row type but the same rule for waiting and asking again.
    @MainActor
    final class Row<Value: Equatable> {
        let wanted: @MainActor () -> Value?
        let read: @MainActor () -> Value?
        let write: @MainActor (Value?) -> Void
        private var askedFrom: ObjectIdentifier?

        /// Keep the target live for a progressing export, which can finish during the wait.
        init(
            wanted: @escaping @MainActor () -> Value?,
            read: @escaping @MainActor () -> Value?,
            write: @escaping @MainActor (Value?) -> Void
        ) {
            self.wanted = wanted
            self.read = read
            self.write = write
        }

        /// UIKit can return to a row unaided, including a different row after a deletion.
        @inline(never)
        @_semantics("optimize.sil.specialize.generic.never")
        func holds(_ element: ObjectIdentifier) -> Bool {
            guard element != askedFrom, let value = wanted() else { return false }
            return read() == value
        }

        /// A request needs a distinct state change, even on the retry.
        @inline(never)
        @_semantics("optimize.sil.specialize.generic.never")
        func ask(from element: ObjectIdentifier?, afterATurn: (@escaping @MainActor () -> Void) -> Void) {
            guard let value = wanted() else { return }
            askedFrom = element
            VoiceOverFocusStateRule.request(value, write: { [write, wanted] next in
                // A short export may finish or a later keystroke may invalidate the row during the turn.
                if next == nil { write(nil) }
                else if let live = wanted() { write(live) }
            }, afterATurn: afterATurn)
        }
    }

    /// Only an offered current choice is a destination. New sheets that defer to iOS do no scrolling either.
    static func openingChoice<ID: Hashable>(_ selected: ID?, offered: [ID], systemFocus: Bool) -> ID? {
        guard !systemFocus, let selected, offered.contains(selected) else { return nil }
        return selected
    }

    /// The row to focus: `wanted` while the list holds it, else `fallback`
    /// while the list holds that, else none.
    static func row<ID: Hashable>(_ wanted: ID, in rows: [ID], fallback: ID?) -> ID? {
        if rows.contains(wanted) { return wanted }
        if let fallback, rows.contains(fallback) { return fallback }
        return nil
    }

    /// The row to fall back to for `gone`, a row no longer in the list: the
    /// first of the rows after it in the old list that the new one still
    /// holds, else the nearest before it, else `otherwise`, such as the
    /// Continue row.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func fallback<ID: Hashable>(forGone gone: ID, oldRows: [ID], newRows: [ID], otherwise: ID?) -> ID? {
        let remaining = Set(newRows)
        guard let index = oldRows.firstIndex(of: gone) else { return otherwise }
        if let after = oldRows[oldRows.index(after: index)...].first(where: remaining.contains) {
            return after
        }
        if let before = oldRows[..<index].last(where: remaining.contains) {
            return before
        }
        return otherwise
    }
}

/// Whether a list shows the row that VoiceOver is to land on, and what waits for it to: the one request for the row,
/// held back while the row is below the screen (`voiceOverLands(on:_:row:reveal:)`). A sheet keeps one in a `@State`.
@MainActor
final class VoiceOverLandingRow {
    /// What waits for the row to be shown; only the latest.
    private var waiting: (@MainActor () -> Void)?

    /// Whether the list shows the row. What waited runs as it comes.
    var isShown = false {
        didSet {
            guard isShown, let due = waiting else { return }
            waiting = nil
            due()
        }
    }

    /// Runs `work` now if the row is shown, else once when it is; never, if it never is.
    func whenShown(_ work: @escaping @MainActor () -> Void) {
        if isShown {
            work()
        } else {
            waiting = work
        }
    }
}
