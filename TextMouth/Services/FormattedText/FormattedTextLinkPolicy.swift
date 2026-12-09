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
    /// control character, and one whose host or addressee is too long.
    static func webLink(to destination: String?) -> WebLink? {
        guard let destination else { return nil }
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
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
            let addressee = components.path
            guard components.host == nil, addressee.contains("@"), addressee.count <= longestAddressee else {
                return nil
            }
            return WebLink(url: url, kind: .mail, name: addressee)
        default:
            return nil
        }
    }

    /// What is done about a web link the person pressed.
    enum Step: Equatable, Sendable {
        /// Ask first, with the link's question.
        case ask(WebLink)
        /// Open it at once.
        case open(WebLink)
    }

    /// What is done about `link`, pressed while Ask before opening web
    /// links is `asksFirst`.
    static func step(for link: WebLink, asksFirst: Bool) -> Step {
        asksFirst ? .ask(link) : .open(link)
    }

    /// How long after a press of a link a second press of the same link is
    /// taken for the second click of a double click, or the second tap of a
    /// double tap, and passed over: with the question off, a double click
    /// would otherwise open the page twice. One second is a guess, twice the
    /// system's usual double-click time.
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
}
