import CryptoKit
import Foundation
import TextMouthParsers

// MARK: - Identity

/// How an item is told from the feed's other items, and found again at the
/// next refresh (FR03): by its guid (an Atom entry's id), else by its
/// enclosure's address, as for LibriVox's feeds, which give no guid, else by
/// its link and title together, else by a digest of its summary.
package enum FeedItemIdentity {
    /// The current guid or enclosure may differ from the one that first
    /// identified an episode. Use the same keys on both sides of a refresh.
    package static func key(guid: String?, enclosureURL: URL?) -> String? {
        if let guid = guid?.trimmingCharacters(in: .whitespacesAndNewlines), !guid.isEmpty {
            return "guid:" + guid
        }
        return enclosureURL.map { "enclosure:" + $0.absoluteString }
    }

    /// The identity of an item with these fields. Each kind of key has a
    /// prefix of its own, so a guid that happens to look like an address
    /// never matches an enclosure.
    package static func key(guid: String?, enclosureURL: URL?, link: URL?, title: String, summaryHTML: String?) -> String {
        if let key = key(guid: guid, enclosureURL: enclosureURL) { return key }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if link != nil || !trimmedTitle.isEmpty {
            // U+001F, the unit separator, which neither an address nor a
            // title holds, keeps "a" + "bc" apart from "ab" + "c".
            return "link:" + (link?.absoluteString ?? "") + "\u{1F}" + trimmedTitle
        }
        let digest = SHA256.hash(data: Data((summaryHTML ?? "").utf8))
        return "summary:" + digest.prefix(16).lowercaseHex
    }
}
