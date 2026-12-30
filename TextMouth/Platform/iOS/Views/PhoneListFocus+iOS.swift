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
    /// Share the binding bridge across row types, like the corresponding Row methods.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func focus<ID: Hashable>(
        choosing row: @escaping @MainActor () -> ID?,
        state: AccessibilityFocusState<ID?>.Binding,
        onLanding: (@MainActor () -> Void)? = nil,
        unreached: (@MainActor () -> Void)? = nil,
        whenOver: (@MainActor () -> Void)? = nil
    ) {
        let target = Row(wanted: row, read: { state.wrappedValue }, write: { state.wrappedValue = $0 })
        VoiceOverLanding.shared.arrive(
            at: .row(target), waitForLanding: true, patience: settleDelay,
            onLanding: onLanding, unreached: unreached, whenOver: whenOver
        )
    }

    /// Sends VoiceOver to `row`, a line that says `words`, which VoiceOver reads as it lands there. Where it never lands, as
    /// when the listener moved it first, the app says them instead: so they are heard once either way.
    static func focus<ID: Hashable>(_ row: ID, saying words: String, state: AccessibilityFocusState<ID?>.Binding) {
        focus(choosing: { row }, state: state, unreached: {
            // The last request gets the time that one takes at most before VoiceOver's place is looked at.
            PhoneAnnouncer.schedule(VoiceOverArrival.phoneRetryDelay) {
                if !VoiceOverLanding.isOn(words) { PhoneLibraryEdit.announceResult(words) }
            }
        })
    }

    /// Sends VoiceOver to `row`, named `name`, for a command that may be given on that very row, as Current Heading on the
    /// heading being read. VoiceOver says nothing of a move to where it is, so the app says the name then: else the key would
    /// seem dead.
    static func focus<ID: Hashable>(_ row: ID, named name: String, state: AccessibilityFocusState<ID?>.Binding) {
        let start = VoiceOverLanding.current
        focus(row, state: state, onLanding: {
            if let start, start === VoiceOverLanding.current { PhoneAnnouncer.say(name) }
        })
    }

    /// A navigation bar button or title can take the place of an empty list.
    static func focusInBar<ID: Hashable>(_ value: ID, marked identifier: String, state: AccessibilityFocusState<ID?>.Binding) {
        VoiceOverLanding.shared.arrive(
            at: .barButton(marked: identifier, state, value), waitForLanding: true, patience: settleDelay
        )
    }

    /// A single button with a Boolean binding has the same stale-value problem as a row in a list.
    static func focus(_ state: AccessibilityFocusState<Bool>.Binding) {
        let target = Row(wanted: { true }, read: { state.wrappedValue }, write: { state.wrappedValue = $0 ?? false })
        VoiceOverLanding.shared.arrive(at: .row(target), waitForLanding: true, patience: settleDelay)
    }
}
