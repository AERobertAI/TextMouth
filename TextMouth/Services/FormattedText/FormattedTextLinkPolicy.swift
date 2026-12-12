import Foundation

// MARK: - Web Links in Formatted Text (FR78's phase 4)

/// The rules of a link in the formatted Book content, and in a feed's notes
/// shown the same way: which links are links at all, what the question
/// about one names, and whether it is asked.
///
/// - A link is a web link when its destination is an `http` or `https`
///   address with a host, or a `mailto` address with someone to write to.
///   Only a web link is written as a link (`FormattedMarkdownWriter`) and
///   only a web link is ever opened; every other link (one within the book,
///   a file, a script, any other scheme) stays its text until phase 5.
/// - The page never goes anywhere: the navigation a pressed link asks for is
///   cancelled, and its address is read again by these rules, so nothing
///   the page holds is trusted to be a web link.
/// - A web link opens outside TextMouth, in the browser or the mail app,
///   after a question that names its host or its addressee, unless the
///   person turned Ask before opening web links off.
enum FormattedTextLinkPolicy {
    /// What a web link opens in.
    enum Kind: Equatable, Sendable {
        /// The browser: an `http` or `https` address.
        case web
        /// The mail app: a `mailto` address.
        case mail
    }

    /// A link that may be opened outside TextMouth.
    struct WebLink: Equatable, Sendable {
        /// The address opened.
        var url: URL
        /// What opens it.
        var kind: Kind
        /// What the question names: a web address's host, as the address
        /// is sent (in ASCII, and never the name and password an address
        /// may put before its host), or the addressee of a mail link.
        var name: String

        /// The question asked before the link is opened.
        var question: String {
            switch kind {
            case .web: return BookContentWording.openWebLinkQuestion(host: name)
            case .mail: return BookContentWording.openMailLinkQuestion(address: name)
            }
        }
    }

    /// The longest host a web link may name, in characters: the longest
    /// name the domain name system allows. A longer one is no web link, so
    /// a question never names a host cut short, which could show the
    /// trusted-looking start of a name that ends elsewhere.
    static let longestHost = 253

    /// The longest addressee a mail link may name, in characters: the
    /// longest address mail's own rules allow (RFC 5321's path, less its
    /// brackets).
    static let longestAddressee = 254

    /// The web link `destination` names, as a link of a book's Markdown or
    /// an address the page asked to go to gives it; nil for anything else,
    /// which stays text: no destination, a relative address, an address of
    /// another scheme, one with no host or addressee, one that holds a
    /// control character (or an addressee that does once its percent
    /// escapes are undone), and one whose host or addressee is too long.
    static func webLink(to destination: String?) -> WebLink? {
        guard let destination else { return nil }
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !holdsControlCharacter(trimmed),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let url = components.url else { return nil }
        switch scheme {
        case "http", "https": // l10n: no (URL schemes)
            // The host as the address is sent, so a name in another
            // script is named in its ASCII form ("xn--…"), which cannot
            // pass for a name it only looks like; in lowercase, since a
            // host's capitals mean nothing.
            guard let host = components.encodedHost, !host.isEmpty, host.count <= longestHost else { return nil }
            return WebLink(url: url, kind: .web, name: host.lowercased())
        case "mailto": // l10n: no (a URL scheme)
            // The addressee is the address's path, before any subject or
            // body it carries; a mail link is never written with slashes.
            // The path comes with its percent escapes undone, so it is
            // checked again: an escaped line break or right-to-left mark
            // would break the question's line or turn its words around.
            let addressee = components.path
            guard components.host == nil, addressee.contains("@"), addressee.count <= longestAddressee,
                  !holdsControlCharacter(addressee) else { return nil }
            return WebLink(url: url, kind: .mail, name: addressee)
        default:
            return nil
        }
    }

    /// Whether `text` holds a control or format character (Unicode's Cc
    /// and Cf), none of which belongs in an address or in a question's
    /// words.
    private static func holdsControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// How long after a link opened at once, with the question off, a
    /// second press of it is taken for the second click of a double click,
    /// or the second tap of a double tap, and passed over: the double click
    /// would otherwise open the page twice. (With the question on, the
    /// question being asked passes the second click over.) One second is a
    /// guess, twice the system's usual double-click time.
    static let repeatedPressSeconds: TimeInterval = 1

    /// Whether a press of a link is passed over, as the second of a double
    /// click: the same address pressed again within `repeatedPressSeconds`.
    static func isRepeatedPress(of url: URL, after last: (url: URL, at: Date)?, now: Date) -> Bool {
        guard let last, last.url == url else { return false }
        return now.timeIntervalSince(last.at) < repeatedPressSeconds
    }

    // MARK: The Setting

    /// The preference that holds Ask before opening web links, which
    /// config.json carries under the same name.
    static let asksFirstKey = "asksBeforeOpeningWebLinks" // l10n: no (a preference's key)

    /// Whether `preferences` has the question asked: on until the person
    /// turns it off.
    static func asksFirst(in preferences: UserDefaults) -> Bool {
        preferences.object(forKey: asksFirstKey) as? Bool ?? true
    }

    /// The preference that holds Use the book's style (FR78's phase 5),
    /// which config.json carries under the same name: on until the person
    /// turns it off.
    static let usesBookStyleKey = "usesBookStyle" // l10n: no (a preference's key)
}
