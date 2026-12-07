import Foundation
import TextMouthBase

// MARK: - Naming a Server

/// The host a sentence or log line names for `url`: its host alone, never
/// its path or query, which can carry a private feed's token.
package enum FeedHost {
    /// `url`'s host, or "the server" when it has none.
    package static func of(_ url: URL) -> String {
        url.host ?? serverName
    }

    /// `url`'s host in English, for the debug log, which stays English.
    package static func logName(_ url: URL) -> String {
        url.host ?? "the server" // l10n: no (debug log text)
    }

    /// What a sentence calls a server whose address names no host.
    package static var serverName: String {
        // Translators: What a message calls a feed's server when its address names no host, as in "the server sent no answer". Lower case.
        InterfaceText.line("feedHost.serverName", "the server")
    }
}
