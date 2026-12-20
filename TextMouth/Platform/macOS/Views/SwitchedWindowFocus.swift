import AppKit

/// Seeing to VoiceOver's and the keyboard's focus in a reader window that was
/// switched to another book (0.2.5).
///
/// A new reader window gets its first focus from the views it makes: the play
/// button and the loading and error states (`InitialVoiceOverFocusModifier`)
/// mark one element with `voiceOverFocusID`, and `VoiceOverLanding` sends
/// VoiceOver to it when it reaches the window. A switched window makes the
/// same views, so the same happens; this is the guarantee behind it, and it
/// acts only when that did not happen: the views were kept, so no marked
/// element came anew. VoiceOver is never told twice to read the play button.
///
/// It starts once the book has loaded, notes how many arrivals the window has
/// had (`VoiceOverLanding.arrivalCount(of:)`), and looks `checkDelay` later.
/// If a marked element came meanwhile it does nothing. Otherwise, only in the
/// key window, it moves VoiceOver to the marked element once; "Loading
/// book..." has no marked element, and then it does nothing.
@MainActor
enum SwitchedWindowFocus {
    /// How long to wait after the book has loaded before looking: the new
    /// book's views have been drawn by then. Not measured (B104 left this
    /// place as it was).
    static let checkDelay: TimeInterval = 1.6

    /// Whether the check puts focus in the window: only in the key window, and
    /// only if no marked element came into it since the book loaded. The count
    /// at the load need not be zero, since an earlier book in the same window
    /// brought one before (W8), so the check compares counts and never reads
    /// a count as a yes or a no.
    nonisolated static func shouldPlace(postsAtTheLoad: Int, postsNow: Int, windowIsKey: Bool) -> Bool {
        windowIsKey && postsNow == postsAtTheLoad
    }

    /// Sees to the focus of `window`, which now shows a book that has loaded,
    /// once, `checkDelay` from now.
    static func place(in window: NSWindow) {
        let mayMove = VoiceOverLanding.shared.delayedMove(in: window)
        let postsAtTheLoad = VoiceOverLanding.shared.arrivalCount(of: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + checkDelay) { [weak window] in
            guard mayMove(), let window else { return }
            guard shouldPlace(
                postsAtTheLoad: postsAtTheLoad,
                postsNow: VoiceOverLanding.shared.arrivalCount(of: window),
                windowIsKey: window.isKeyWindow
            ) else { return }
            if !VoiceOverLanding.shared.moveToMarkedElement(in: window) {
                voiceOverFocusLog("switched window: no focus target found")
            }
        }
    }
}
