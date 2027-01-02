import Foundation
import TextMouthFeeds

/// The link by which another program, such as a shortcut in the share sheet,
/// hands TextMouth a web address (FR73): `textmouth://add?url=ADDRESS`, the
/// address percent-encoded. It opens Add from URL with the address filled in
/// and does no more: nothing is fetched or added until the listener presses
/// Add.
///
/// Any program and any web page can send such a link, so its address is
/// taken for hostile. Whatever is not exactly this form, with an http or
/// https address of a sane length in it, fills in nothing, and the sheet
/// says why (`refusal`).
enum AddLink {
    /// The scheme of TextMouth's links, which both apps' Info.plists name.
    static let scheme = "textmouth" // l10n: no (a URL scheme)
    /// What stands where a web address has its host: what the link asks for.
    private static let command = "add" // l10n: no (part of a URL)
    /// The name of the link's one value, the address.
    private static let addressName = "url" // l10n: no (part of a URL)

    /// The longest address taken, in UTF-16 units. Browsers and servers
    /// commonly stop at about 2,000 characters.
    static let longestAddress = 2048
    /// The longest link read at all: an address of that length with every
    /// unit of it percent-encoded, and the link's own beginning.
    private static let longestLink = 3 * longestAddress + 64

    /// What the sheet shows and VoiceOver says for a link that fills in
    /// nothing: the sentence for an address that Add itself refuses. It names
    /// nothing of the link.
    static var refusal: String {
        WebFetchError.fetch(.notAWebAddress).message(about: "")
    }

    /// The schemes of a web address.
    private static let webSchemes = ["http", "https"] // l10n: no (URL schemes)

    /// Whether `url` is a link of TextMouth's own.
    private static func isOwn(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme
    }

    /// Whether `url` is for Add from URL, and so no file to import: a link of
    /// TextMouth's own, or a web address itself, which the Mac is sent by
    /// `open -a TextMouth https://…` and the like.
    static func isLink(_ url: URL) -> Bool {
        isOwn(url) || webSchemes.contains(url.scheme?.lowercased() ?? "")
    }

    /// `urls`, as another program sent them, apart: the links for Add from
    /// URL, and the files, each in the order they came in.
    static func sorted(_ urls: [URL]) -> (links: [URL], files: [URL]) {
        (urls.filter(isLink), urls.filter { !isLink($0) })
    }

    /// The web address that `link` hands over, or nil for a link of
    /// TextMouth's that is not `textmouth://add?url=ADDRESS` alone, and for
    /// an address that is refused (`webAddress(_:)`), whether it came in such
    /// a link or by itself.
    static func address(in link: URL) -> URL? {
        guard isOwn(link) else { return webAddress(link.absoluteString) }
        // The length first, so that nothing long is taken apart. A second
        // value, a port, a name, or a fragment is no part of the form: an
        // address that was not encoded ends at its own "&" or "#", and what
        // is left of it would be another address than the sender meant.
        guard link.absoluteString.utf16.count <= longestLink,
              let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.host?.lowercased() == command, parts.path.isEmpty || parts.path == "/",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let values = parts.queryItems, values.count == 1, values[0].name == addressName,
              let address = values[0].value else { return nil }
        return webAddress(address)
    }

    /// `text` as a web address that Add from URL may be filled in with: an
    /// http or https address written with its scheme, as a pasted one is read
    /// (`WebAddressKind.address(inPastedText:)`), no longer than
    /// `longestAddress`, with no space or control character in it, and with
    /// no name or password before its host, which a link could use to make
    /// one server look like another.
    static func webAddress(_ text: String) -> URL? {
        let lower = text.lowercased()
        let unwanted = CharacterSet.controlCharacters.union(.whitespacesAndNewlines)
        guard text.utf16.count <= longestAddress,
              webSchemes.contains(where: { lower.hasPrefix($0 + "://") }),
              !text.unicodeScalars.contains(where: unwanted.contains),
              let url = WebAddressKind.address(inPastedText: text),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.host?.isEmpty == false else { return nil }
        return url
    }
}
