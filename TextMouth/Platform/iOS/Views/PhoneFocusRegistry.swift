import UIKit

/// The views of the reader's controls, by kind, so that VoiceOver can be sent to one (a layout change wants the view)
/// and a landing can be told for what it is. Each control registers its view in its `makeUIView`. Views are held
/// weakly: a screen that goes takes its views, and the one still there has its own again.
@MainActor
final class PhoneFocusRegistry {
    /// The app's one registry: the reader's screen is shown once at a time, but for the moment in which one closes as
    /// the next opens.
    static let shared = PhoneFocusRegistry()

    private init() {}

    /// A sheet, an alert or a cover over the reader has closed, or a control has gone from under VoiceOver: VoiceOver
    /// should be on the control `kind`. Its arrival there begins now (`VoiceOverLanding`): where it is back already
    /// nothing is asked, and otherwise the first request comes at its landing elsewhere or after `returnPatience`. While
    /// `skip` answers true the control is not wanted, and nothing is asked.
    func returnVoiceOver(to kind: PhoneControlKind, unless skip: @escaping @MainActor () -> Bool = { false }) {
        VoiceOverLanding.shared.arrive(
            at: .view { [weak self] in skip() ? nil : self?.view(for: kind) }, patience: Self.returnPatience
        )
    }

    /// How long a return waits for VoiceOver's own landing before it asks, in seconds. Measured in round 1 of B104's
    /// focus bench: left alone, VoiceOver lands on Back about 1.5 seconds after a sheet has gone and starts to say it,
    /// while a request 0.35 seconds after the sheet's `onDismiss` comes before that landing and was followed 38 times
    /// of 38, with nothing begun and cut off.
    static let returnPatience: TimeInterval = PhoneListFocus.settleDelay

    /// A view held without keeping it.
    private final class WeakView {
        weak var view: UIView?
        init(_ view: UIView) { self.view = view }
    }

    /// Each control's views, the newest last. More than one is there while a screen closes, or while the plain text
    /// stands in for a page.
    private var views: [PhoneControlKind: [WeakView]] = [:]

    /// Keeps `view` as the view of the control `kind`, before any other for as long as it is on a screen.
    func register(_ view: UIView, as kind: PhoneControlKind) {
        let others = (views[kind] ?? []).filter { $0.view != nil && $0.view !== view }
        views[kind] = others + [WeakView(view)]
    }

    /// The view of the control `kind`: the newest on a screen. A screen that closes can make one more as it goes, which
    /// would otherwise keep the next screen's out for good (B389).
    func view(for kind: PhoneControlKind) -> UIView? {
        views[kind]?.last { $0.view?.window != nil }?.view
    }
}
