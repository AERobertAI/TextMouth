import Foundation

// MARK: - The Words of Add from URL…, Reload, and Reader Mode (FR67)

/// Every word of the Add from URL… sheet (FR67), kept together so a test
/// pins them. The sheet's title in the menus is its shortcut action's
/// (`ShortcutAction.addFromURL.title`); its Add button is the common "Add",
/// and what it says while it works is the feed sheet's "Checking the
/// address…" (`FeedWording.checkingAddress`).
enum AddFromURLWording {
    /// The sheet's heading (with the header trait) and its navigation title.
    static var sheetTitle: String {
        // Translators: Heading and navigation title of the sheet that adds a book or a web page to the library from its web address. Title case.
        InterfaceText.line("addFromURL.sheetTitle", "Add from URL")
    }

    /// The label of the field the address is typed or pasted into.
    static var addressLabel: String {
        // Translators: Label of the text field of the Add from URL sheet, where a web address is typed or pasted.
        InterfaceText.line("addFromURL.addressLabel", "Web address")
    }

    /// What the field takes: shown under it, and given as its hint.
    static var addressHelp: String {
        // Translators: Help text under the web address field of the Add from URL sheet, also its VoiceOver hint.
        InterfaceText.line("addFromURL.addressHelp", "Type or paste the address of a book, an audio file, or a web page.")
    }

    /// The one-line summary of the choice in the Add to Library sheet.
    static var summary: String {
        // Translators: One-line summary and VoiceOver hint of the Add from URL choice of the Add to Library sheet.
        InterfaceText.line("addFromURL.summary", "Adds a book or a web page from its web address.")
    }

    /// The Add button, which Return presses.
    static var addButton: String {
        // Translators: Button of the Add from URL sheet: fetches the address and adds it to the library.
        InterfaceText.line("common.add", "Add")
    }

    /// The Cancel button, which Escape presses.
    static var cancel: String { AddToLibraryWording.cancel }

    /// What the sheet says while the address is fetched.
    static var working: String { FeedWording.checkingAddress }

    /// The warning for an address fetched over plain http.
    static var insecureNote: String {
        // Translators: Warning in the Add from URL sheet for an address that starts with http, not https.
        InterfaceText.line("addFromURL.insecureNote", "This address isn't private (http): others on the network can see what you fetch.")
    }

    /// The warning for an address on the listener's own network.
    static var localNote: String {
        // Translators: Warning in the Add from URL sheet for an address on the home or office network, such as 192.168.1.5 or printer.local.
        InterfaceText.line("addFromURL.localNote", "This address is on your own network. The system may ask for permission to reach it.")
    }

    /// The warnings an address calls for, in the order the sheet shows
    /// them: plain http, then the listener's own network.
    static func notes(for address: URL) -> [String] {
        var notes: [String] = []
        if FeedTransport.isInsecure(address) {
            notes.append(insecureNote)
        }
        if WebAddressKind.isLocal(address) {
            notes.append(localNote)
        }
        return notes
    }
}

/// Which web addresses are on the listener's own network (FR67): reaching
/// one puts up the iPhone's Local Network permission prompt, so the sheet
/// says so first, and a redirect to one from beyond it is never followed
/// (`FeedNetwork`).
enum WebAddressKind {
    /// The web address `text` names, when a listener pastes or drops it onto
    /// the Library (FR69): one line without white space that is an http or
    /// https address written with its scheme, or a host with a dot in it,
    /// read as Add Feed reads an address (`FeedAddress.normalized`, https
    /// when no scheme is given). Nil for anything else, a sentence, a single
    /// word, or a file's path among them, so a paste of ordinary text opens
    /// nothing; a host on the listener's own network without a dot ("nas")
    /// is taken only with its scheme ("http://nas/book.epub").
    static func address(inPastedText text: String) -> URL? {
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
    static func isLocal(_ url: URL) -> Bool {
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

/// The words of a book's web address in Book Information, of Reload, and of
/// a fetch's own refusals (FR67).
enum WebSourceWording {

    // MARK: Refusals of a Fetch

    /// Why an address was not added or reloaded: it answered with a kind of
    /// file TextMouth does not read. The kind goes in the debug log.
    static func unreadableKind(_ kind: String?) -> String {
        // Translators: Why a web address could not be added: it holds a kind of file TextMouth does not read, such as a program or a font.
        InterfaceText.line("webSource.unreadableKind", "TextMouth can't read the kind of file at that address.")
    }

    /// Why an address was not added or reloaded: the disk lacks room for
    /// the file of `bytes` bytes.
    static func noRoom(bytes: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        // Translators: Why a web address could not be added: the device's storage lacks room. %@ is the file's size with its unit, such as 61 MB.
        return InterfaceText.line("webSource.noRoom", "There isn't enough free storage for this file (\(size)).")
    }

    // MARK: Book Information

    /// The label of the row that shows the address a book came from.
    static var addressRow: String {
        // Translators: Label of the row of Book Information that shows the web address a book was added from. Title case.
        InterfaceText.line("webSource.addressRow", "Web Address")
    }

    /// The button that reloads the book from its address.
    static var reloadButton: String {
        // Translators: Button of Book Information for a book added from a web address: asks the address again and updates the book if it changed. Title case.
        InterfaceText.line("webSource.reloadButton", "Reload from Web")
    }

    /// What Reload does, as its hint.
    static var reloadHint: String {
        // Translators: VoiceOver hint of the Reload from Web button of Book Information.
        InterfaceText.line("webSource.reloadHint", "Asks the web address whether this book changed, and updates it if so.")
    }

    /// What Book Information says while the address is asked.
    static var working: String { FeedWording.checkingAddress }

    // MARK: The Reload Pop-Up (FR69)

    /// The label of Book Information's Reload pop-up, which says how often
    /// TextMouth reloads the book by itself (`WebReloadChoice`).
    static var reloadScheduleLabel: String {
        // Translators: Label of a pop-up button in Book Information for a book added from a web address: how often TextMouth reloads the book from its address by itself. Its choices are "Only when I ask", "Every hour", "Every 6 hours", "Every 12 hours", "Every 24 hours", and "Weekly". A noun, as in "Reload: Every 6 hours"; Title case.
        InterfaceText.line("webSource.reloadSchedule", "Reload")
    }

    /// The VoiceOver hint of the Reload pop-up.
    static var reloadScheduleHint: String {
        // Translators: VoiceOver hint of the Reload pop-up button in Book Information, whose choices say how often TextMouth reloads a book from its web address by itself.
        InterfaceText.line("webSource.reloadScheduleHint", "How often TextMouth reloads the book from the web while it runs")
    }

    /// The name of `choice` in the Reload pop-up, which VoiceOver reads as
    /// the pop-up's value.
    static func reloadChoiceName(_ choice: WebReloadChoice) -> String {
        switch choice {
        case .onlyWhenAsked:
            // Translators: The first choice, and the default, of the Reload pop-up button in Book Information: TextMouth reloads the book from its web address only when the listener asks.
            return InterfaceText.line("webSource.reloadOnlyWhenAsked", "Only when I ask")
        case .everyHour:
            // Translators: A choice of the Reload pop-up button in Book Information: TextMouth reloads the book from its web address by itself once an hour.
            return InterfaceText.line("webSource.reloadEveryHour", "Every hour")
        case .every6Hours, .every12Hours, .every24Hours:
            let hours = CountWording.hours(choice.rawValue)
            // Translators: A choice of the Reload pop-up button in Book Information: how often TextMouth reloads the book from its web address by itself. %@ is a number of hours with its unit, as "6 hours", "12 hours", or "24 hours".
            return InterfaceText.line("webSource.reloadEveryHours", "Every \(hours)")
        case .weekly:
            // Translators: The last choice of the Reload pop-up button in Book Information: TextMouth reloads the book from its web address by itself once a week.
            return InterfaceText.line("webSource.reloadWeekly", "Weekly")
        }
    }

    // MARK: The Library Row's Notes (FR69)

    /// What the library row of `book` says of its web address, shown and
    /// spoken after its other notes, or nil for nothing: that this device
    /// has yet to fetch it, or that its last three scheduled reloads, or
    /// more, kept the copy for a problem.
    static func rowNote(for book: Book, isPhone: Bool = ThisDevice.isPhone) -> String? {
        guard let source = book.webSource, !book.isFeedItem else { return nil }
        if source.awaitsFirstLoad { return notLoadedYet(isPhone: isPhone) }
        return source.couldNotBeReloaded ? couldNotBeReloaded : nil
    }

    /// The row's note for a book whose scheduled reloads keep failing.
    static var couldNotBeReloaded: String {
        // Translators: Note on a library row, shown as a badge and read by VoiceOver after the book's title: TextMouth's own reloads of this book from its web address have failed several times in a row. Sentence case, no full stop.
        InterfaceText.line("webSource.couldNotBeReloaded", "Couldn't be reloaded")
    }

    /// The row's note for a book another device reloads from the web, which
    /// this device has yet to fetch from its address.
    static func notLoadedYet(isPhone: Bool = ThisDevice.isPhone) -> String {
        guard !isPhone else {
            // Translators: Note on a library row on an iPhone, shown as a badge and read by VoiceOver after the book's title: the book was added from a web address on another device, and this iPhone has not fetched it yet. Sentence case, no full stop.
            return InterfaceText.line("webSource.notLoadedYetPhone", "Not loaded on this iPhone yet")
        }
        // Translators: Note on a library row, shown as a badge and read by VoiceOver after the book's title: the book was added from a web address on another device, and this Mac has not fetched it yet. Sentence case, no full stop.
        return InterfaceText.line("webSource.notLoadedYet", "Not loaded on this Mac yet")
    }

    // MARK: Reload From a Menu (FR69)

    /// What Reload from Web says from a menu, or by its key, over a book it
    /// is not offered for (`Book.offersWebReload`).
    static var notFromWeb: String {
        // Translators: Said when the Reload from Web command is chosen for a book that was not added from a web address.
        InterfaceText.line("webSource.notFromWeb", "Reload from Web is for a book added from a web address.")
    }

    /// What follows a menu's reload that kept the book because the copy
    /// fetched is doubtful: where the listener can replace it all the same.
    static var askInBookInformation: String {
        // Translators: Said after the Reload from Web menu command kept a book because the page fetched looks wrong: the listener can still replace it from the Book Information sheet, whose Reload from Web button asks first.
        InterfaceText.line("webSource.askInBookInformation", "To replace it anyway, use Reload from Web in Book Information.")
    }

    // MARK: What a Reload Came To

    /// A reload found the book titled `bookTitle` unchanged.
    static func unchanged(bookTitle: String) -> String {
        // Translators: Said after Reload from Web when the web copy is the same as the book. %@ is the book's title.
        InterfaceText.line("webSource.unchanged", "“\(bookTitle)” hasn't changed.")
    }

    /// A reload replaced the book titled `bookTitle` with a changed copy.
    static func updated(bookTitle: String) -> String {
        // Translators: Said after Reload from Web when the web copy had changed and the book now holds it. %@ is the book's title.
        InterfaceText.line("webSource.updated", "“\(bookTitle)” was updated from the web.")
    }

    /// A reload kept the old copy of the book titled `bookTitle`, for
    /// `reason`, a whole sentence.
    static func notReloaded(bookTitle: String, reason: String) -> String {
        SentenceWording.joined([
            // Translators: First sentence said after Reload from Web when the book was not changed. %@ is the book's title. The reason follows as a sentence of its own.
            InterfaceText.line("webSource.notReloaded", "“\(bookTitle)” stays as it was."),
            reason,
        ])
    }

    /// Why a reload kept the old copy: the address now answers with another
    /// kind of file than the book's, `formatName`, as a captive portal, a
    /// sign-in page, or a moved file does.
    static func kindChanged(formatName: String) -> String {
        // Translators: Why Reload from Web changed nothing: the address now gives another kind of file than the book is. %@ is the book's format, such as EPUB or PDF.
        InterfaceText.line("webSource.kindChanged", "The address no longer gives a file of the same kind (\(formatName)).")
    }

    /// Why a reload kept the old copy: the book changed while the reload ran.
    static func changedWhileReloading(bookTitle: String) -> String {
        // Translators: Why Reload from Web changed nothing: something else changed the book meanwhile. %@ is the book's title.
        InterfaceText.line("webSource.changedWhileReloading", "“\(bookTitle)” changed while it was being reloaded. Try again.")
    }

    // MARK: The Question Before a Doubtful Copy Replaces the Book

    /// The title of the question asked before a copy that looks like a
    /// sign-in or error page replaces the book titled `bookTitle`.
    static func confirmTitle(bookTitle: String) -> String {
        // Translators: Title of the alert that asks before a reloaded web page replaces a book. %@ is the book's title.
        InterfaceText.line("webSource.confirmTitle", "Replace “\(bookTitle)” with the page as it is now?")
    }

    /// The question's message: why TextMouth asks.
    static var confirmMessage: String {
        // Translators: Message of the alert that asks before a reloaded web page replaces a book: the new page may not be the real one.
        InterfaceText.line("webSource.confirmMessage", "The page now holds far less text than your copy, or looks like a sign-in or error page.")
    }

    /// The answer that replaces the book's copy.
    static var replaceButton: String {
        // Translators: Button of the alert that asks before a reloaded web page replaces a book: replaces the book's text with the new page.
        InterfaceText.line("webSource.replaceButton", "Replace")
    }

    /// The answer that keeps the book's copy, which Escape and Return give.
    static var keepButton: String {
        // Translators: Button of the alert that asks before a reloaded web page replaces a book: keeps the book as it is.
        InterfaceText.line("webSource.keepButton", "Keep My Copy")
    }
}

/// The words of reader mode and Book Information's Reading pop-up (FR67).
/// The pop-up's confirmation and its re-read say what every re-read says
/// in the encoding's words (`TextEncodingWording`).
enum HTMLReadingWording {
    /// The label of Book Information's pop-up that names how an HTML
    /// book's page is read.
    static var bookInfoLabel: String {
        // Translators: Label of the pop-up of Book Information that chooses how much of a web page is read: the article only, or the whole page. Title case.
        InterfaceText.line("htmlReading.bookInfoLabel", "Reading")
    }

    /// What the pop-up does, as its hint.
    static var popUpHint: String {
        // Translators: VoiceOver hint of the Reading pop-up of Book Information.
        InterfaceText.line("htmlReading.popUpHint", "Choose how much of the page is read. The book's file is read again.")
    }

    /// The name of `reading`, as the pop-up lists it and VoiceOver says it.
    static func name(of reading: HTMLReading) -> String {
        switch reading {
        case .article:
            // Translators: Choice of the Reading pop-up of Book Information: reader mode, which reads only a web page's article, without its menus, sidebars, and comments.
            return InterfaceText.line("htmlReading.article", "Article only")
        case .wholePage:
            // Translators: Choice of the Reading pop-up of Book Information: everything on the web page is read.
            return InterfaceText.line("htmlReading.wholePage", "Whole page")
        }
    }

    /// What Book Information says under the pop-up of a book set to
    /// Article only in whose page no article is found.
    static var noArticleNote: String {
        // Translators: Note under the Reading pop-up of Book Information when the choice is Article only but the page holds no article TextMouth can find.
        InterfaceText.line("htmlReading.noArticleNote", "No article was found in this page, so the whole page is read.")
    }

    /// Why what would rewrite the text of the book titled `bookTitle` waits
    /// while TextMouth reads it again in another reading, or reloads it.
    static func readingAgainRefusal(bookTitle: String) -> String {
        // Translators: Why a book's text can't be changed now: TextMouth is reading its page again or reloading it from the web. %@ is the book's title.
        InterfaceText.line("htmlReading.readingAgainRefusal", "TextMouth is reading “\(bookTitle)” again. Try again when that finishes.")
    }

    /// The line under an article's title in reader mode: where it came from.
    static func fromHost(_ host: String) -> String {
        // Translators: Line under a web article's title as TextMouth reads it in reader mode. %@ is the web site's host name, such as example.com.
        InterfaceText.line("htmlReading.fromHost", "From \(host)")
    }

    /// The confirmation's message before a book is read again in another
    /// reading: what any re-read does to its text and its places, then that
    /// an edit of the text is kept and that Edit Text stops, where they do.
    static func confirmMessage(keepsText: Bool, stopsEditing: Bool) -> String {
        TextEncodingWording.confirmMessage(
            [TextEncodingWording.replacedNote, TextEncodingWording.placesSentence(example: nil)],
            keepsText: keepsText, stopsEditing: stopsEditing
        )
    }
}
