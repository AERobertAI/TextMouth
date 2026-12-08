import Foundation

extension ReaderViewModel {
    /// Whether this reader takes the command `notification` carries: one
    /// from its own window or from a sheet attached to it
    /// (`WindowCommandRouting`), so a key pressed in one book's window never
    /// acts in another's. The reader's panels and its Book content
    /// (`ReaderPanelCommands`, `ReaderBookContent`) both ask here.
    func acceptsCommand(_ notification: Notification) -> Bool {
        WindowCommandRouting.shouldAccept(
            sourceWindow: notification.userInfo?["sourceWindow"] as? PlatformWindow, // l10n: no (a user-info key)
            hostWindow: hostWindow,
            keyWindow: PlatformApplication.keyWindow
        )
    }

    /// Go to Spoken Passage (FR78): where this reader shows formatted text,
    /// the view comes to the place speech is at and keyboard focus, which
    /// VoiceOver follows, goes to the paragraph there; anywhere else (plain
    /// text, no text, an audiobook) the command says where it works. The
    /// Mac's Navigate menu and shortcut and the iPhone's Book Actions menu
    /// both come here.
    func goToSpokenPassage() {
        let shown = settingsViewModel.bookContentMode.shown(forAudiobook: isAudioBook)
        guard shown == .formatted, let formattedText else {
            VoiceOverAnnouncer.announce(BookContentWording.spokenPassageNeedsFormattedText, from: hostWindow)
            return
        }
        formattedText.goToSpokenPassage()
    }
}
