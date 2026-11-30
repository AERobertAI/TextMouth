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

    /// Why nothing is added: the address is already the source of the book
    /// titled `bookTitle`.
    static func alreadyAdded(bookTitle: String) -> String {
        // Translators: Why the Add from URL sheet adds nothing: a book in the library already came from this address. %@ is that book's title. Reload is a button in the Book Information sheet.
        InterfaceText.line("addFromURL.alreadyAdded", "“\(bookTitle)” was already added from this address. Use Reload from Web in its Book Information to update it.")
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
/// says so first.
enum WebAddressKind {
    /// Whether `url`'s host is on the local network: "localhost", a name
    /// ending in ".local", a name without a dot, or an IPv4 address in a
    /// private, loopback, or link-local range.
    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host.hasSuffix(".local") || !host.contains(".") { // l10n: no (host names)
            return true
        }
        let parts = host.split(separator: ".").map { Int($0) }
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts.allSatisfy({ $0 != nil }) else { return false }
        switch (first, second) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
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
