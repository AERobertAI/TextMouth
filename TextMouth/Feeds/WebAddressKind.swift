import Foundation

// MARK: - Addresses on the Listener's Own Network (FR67)

/// Which web addresses are on the listener's own network (FR67): reaching
/// one puts up the iPhone's Local Network permission prompt, so the sheet
/// says so first, and a redirect to one from beyond it is never followed
/// (`FeedNetwork`).
package enum WebAddressKind {
    /// The web address `text` names, when a listener pastes or drops it onto
    /// the Library (FR69): one line without white space that is an http or
    /// https address written with its scheme, or a host with a dot in it,
    /// read as Add Feed reads an address (`FeedAddress.normalized`, https
    /// when no scheme is given). Nil for anything else, a sentence, a single
    /// word, or a file's path among them, so a paste of ordinary text opens
    /// nothing; a host on the listener's own network without a dot ("nas")
    /// is taken only with its scheme ("http://nas/book.epub").
    package static func address(inPastedText text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        // A word alone reads as a host without a dot, so only a scheme written out makes such a host an address.
        let namesItsScheme = lower.hasPrefix("http://") || lower.hasPrefix("https://") // l10n: no (URL schemes)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !trimmed.hasPrefix("/"), !lower.hasPrefix("file:"), // l10n: no (a URL scheme)
              let url = FeedAddress.normalized(trimmed), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, host.contains(".") || namesItsScheme else { return nil } // l10n: no (URL schemes)
        return url
    }

    /// Whether `url`'s host is on the local network: "localhost" or a name
    /// under it, a name ending in ".local", a name without a dot, or an
    /// address in a range that never leaves it, written in any form the
    /// system reads (`ipv4Address(_:)`), IPv4 or IPv6.
    package static func isLocal(_ url: URL) -> Bool {
        guard var host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        // A name written with the root's dot, as "nas.local.", is the same name.
        if host.hasSuffix(".") {
            host.removeLast()
        }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { // l10n: no (host names)
            return true
        }
        if host.contains(":") {
            return isLocalIPv6(host)
        }
        if let address = ipv4Address(host) {
            return isLocalIPv4(address)
        }
        return !host.contains(".")
    }

    /// The IPv4 address `host` writes, in host byte order, in every form the
    /// system's resolver reads as one (`inet_aton`): "127.0.0.1", and also
    /// "127.1", "0x7f.1", or "2130706433", which a hostile redirect may use
    /// to pass for a name. Nil for a name.
    private static func ipv4Address(_ host: String) -> UInt32? {
        var address = in_addr()
        guard inet_aton(host, &address) != 0 else { return nil }
        return UInt32(bigEndian: address.s_addr)
    }

    /// The IPv4 ranges that never leave the listener's own network, by their
    /// first address and the bits of their prefix: this network (0/8),
    /// private (10/8, 172.16/12, 192.168/16), shared with a carrier or a
    /// private overlay network (100.64/10), loopback (127/8), and link-local
    /// (169.254/16).
    private static let localIPv4Ranges: [(base: UInt32, bits: UInt32)] = [
        (0x0000_0000, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8),
        (0xA9FE_0000, 16), (0xAC10_0000, 12), (0xC0A8_0000, 16),
    ]

    /// Whether the IPv4 `address` is in one of `localIPv4Ranges`.
    private static func isLocalIPv4(_ address: UInt32) -> Bool {
        localIPv4Ranges.contains { address >> (32 - $0.bits) == $0.base >> (32 - $0.bits) }
    }

    /// Whether the IPv6 address `host` never leaves the listener's own
    /// network: unspecified or loopback (::, ::1), link-local or site-local
    /// (fe80::/9), unique local (fc00::/7), or an IPv4 address carried in
    /// IPv6 (::ffff:0:0/96) that is local itself. False for any other
    /// address, and for a host that is no IPv6 address at all.
    private static func isLocalIPv6(_ host: String) -> Bool {
        // A zone, as in fe80::1%en0, names an interface of this device.
        let written = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        var address = in6_addr()
        guard inet_pton(AF_INET6, written, &address) == 1 else { return false }
        let bytes = withUnsafeBytes(of: address) { Array($0) }
        guard bytes.count == 16 else { return false }
        if bytes[0..<15].allSatisfy({ $0 == 0 }), bytes[15] <= 1 {
            return true
        }
        if bytes[0] == 0xFE, bytes[1] & 0x80 == 0x80 {
            return true
        }
        if bytes[0] & 0xFE == 0xFC {
            return true
        }
        if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
            return isLocalIPv4(bytes[12...15].reduce(0) { $0 << 8 | UInt32($1) })
        }
        return false
    }
}
