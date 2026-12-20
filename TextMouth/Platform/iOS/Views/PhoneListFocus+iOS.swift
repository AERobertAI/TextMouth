import SwiftUI

@MainActor
extension PhoneListFocus {
    /// Start listening as soon as the row is revealed. A row the system returns to unaided needs no request.
    static func focus<ID: Hashable>(
        _ row: ID,
        proxy: ScrollViewProxy? = nil,
        state: AccessibilityFocusState<ID?>.Binding,
        onLanding: (@MainActor () -> Void)? = nil,
        whenOver: (@MainActor () -> Void)? = nil
    ) {
        proxy?.scrollTo(row)
        focus(choosing: { row }, state: state, onLanding: onLanding, whenOver: whenOver)
    }

    /// Resolve a replacement only when it is needed, since export progress can change during the wait.
    static func focus<ID: Hashable>(
        choosing row: @escaping @MainActor () -> ID?,
        state: AccessibilityFocusState<ID?>.Binding,
        onLanding: (@MainActor () -> Void)? = nil,
        whenOver: (@MainActor () -> Void)? = nil
    ) {
        let target = Row(wanted: row, read: { state.wrappedValue }, write: { state.wrappedValue = $0 })
        VoiceOverLanding.shared.arrive(
            at: .row(target), waitForLanding: true, patience: settleDelay, onLanding: onLanding, whenOver: whenOver
        )
    }

    /// A single button with a Boolean binding has the same stale-value problem as a row in a list.
    static func focus(_ state: AccessibilityFocusState<Bool>.Binding) {
        let target = Row(wanted: { true }, read: { state.wrappedValue }, write: { state.wrappedValue = $0 ?? false })
        VoiceOverLanding.shared.arrive(at: .row(target), waitForLanding: true, patience: settleDelay)
    }
}
