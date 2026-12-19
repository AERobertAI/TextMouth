import SwiftUI

extension View {
    /// For the root of a window, sheet or screen: tells the system which control VoiceOver should land on when it comes
    /// to this content, the one bound to `isOnTarget` (`InitialVoiceOverFocusModifier(isTarget:defaultFocus:)`), so that
    /// the system lands there by itself and the app has nothing to ask (B104).
    ///
    /// SwiftUI's `accessibilityDefaultFocus(_:_:)` is "evaluated when a scene appears and an accessibility technology
    /// like VoiceOver focuses on its content" (its documentation). It needs macOS 26 or iOS 26; on an older Mac the
    /// content is unchanged, and `VoiceOverLanding` asks VoiceOver to move after it has landed.
    @ViewBuilder
    func voiceOverDefaultFocus(_ isOnTarget: AccessibilityFocusState<Bool>.Binding) -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            accessibilityDefaultFocus(isOnTarget, true)
        } else {
            self
        }
    }
}
