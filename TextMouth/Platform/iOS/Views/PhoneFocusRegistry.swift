import UIKit

/// The views of the reader's controls, by kind, so that VoiceOver can be sent to one (a layout change wants the view)
/// and a landing can be told for what it is. Each control registers its view in its `makeUIView`. Views are held
/// weakly: a screen that goes takes its views.
@MainActor
final class PhoneFocusRegistry {
    /// The app's one registry: the reader's screen is shown once at a time.
    static let shared = PhoneFocusRegistry()

    private init() {}

    /// A sheet, an alert or a cover over the reader has closed, or a control has gone from under VoiceOver: VoiceOver
    /// should be on the control `kind`. Its arrival there begins now (`VoiceOverLanding`): where it is back already
    /// nothing is asked, and otherwise it is asked once, at its landing elsewhere or after `returnPatience`. While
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
    static let returnPatience: TimeInterval = PhoneFocusPolicy.screenChangedDelay

    /// A view held without keeping it.
    private final class WeakView {
        weak var view: UIView?
        init(_ view: UIView) { self.view = view }
    }

    /// Each control's view.
    private var views: [PhoneControlKind: WeakView] = [:]

    /// Keeps `view` as the view of the control `kind`, in place of any before.
    func register(_ view: UIView, as kind: PhoneControlKind) {
        views[kind] = WeakView(view)
    }

    /// The view of the control `kind`, while it exists.
    func view(for kind: PhoneControlKind) -> UIView? {
        views[kind]?.view
    }
}
