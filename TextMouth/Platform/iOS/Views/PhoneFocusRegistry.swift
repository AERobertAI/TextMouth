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
    /// should be on the control `kind`. Its arrival there begins now (`VoiceOverLanding`): where it comes back by
    /// itself nothing is asked, and where it lands elsewhere it is asked once. While `skip` answers true the control is
    /// not wanted, and nothing is asked.
    func returnVoiceOver(to kind: PhoneControlKind, unless skip: @escaping @MainActor () -> Bool = { false }) {
        VoiceOverLanding.shared.arrive(at: .view { [weak self] in skip() ? nil : self?.view(for: kind) })
    }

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
