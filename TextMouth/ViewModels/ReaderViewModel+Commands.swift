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
}
