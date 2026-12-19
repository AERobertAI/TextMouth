import UIKit

/// VoiceOver's focus on a button SwiftUI puts in a bottom bar, such as Folder Settings in the Library's.
///
/// UIKit draws such a button from an item of the bar's, and SwiftUI's focus state never reaches it: on GitHub's simulator,
/// December 19, 2026, VoiceOver went to Back once the sheet the button had opened was closed, with the state set or not.
/// So the button carries an identifier, which SwiftUI gives the bar's item, and the control UIKit draws for that item is
/// handed to VoiceOver, as the reader's controls are (`PhoneFocusRegistry`).
@MainActor
enum PhoneBarButtonFocus {
    /// Sends VoiceOver's focus to the bar button marked `identifier`, a moment after the sheet over it has gone, when
    /// VoiceOver has settled. Does nothing if no bar shows the button then.
    static func focus(on identifier: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + PhoneListFocus.settleDelay) {
            guard let control = control(marked: identifier) else { return }
            UIAccessibility.post(notification: .layoutChanged, argument: control)
        }
    }

    /// The control of the bar button marked `identifier`, in whichever of the app's windows shows it.
    static func control(marked identifier: String) -> UIControl? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .lazy
            .compactMap { control(marked: identifier, in: $0) }
            .first
    }

    /// The control under the middle of `window`'s bar item marked `identifier`: the one a finger there would press.
    private static func control(marked identifier: String, in window: UIWindow) -> UIControl? {
        let items = toolbars(under: window).flatMap { $0.items ?? [] }
        guard let frame = items.first(where: { $0.accessibilityIdentifier == identifier })?.frame(in: window),
              let touched = window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)
        else { return nil }
        return sequence(first: touched, next: \.superview).lazy.compactMap { $0 as? UIControl }.first
    }

    /// Every bottom bar under `view`.
    private static func toolbars(under view: UIView) -> [UIToolbar] {
        view.subviews.flatMap { subview in
            (subview as? UIToolbar).map { [$0] } ?? toolbars(under: subview)
        }
    }
}
