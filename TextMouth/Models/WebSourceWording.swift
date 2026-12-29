import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - The Words of Add from URL…, Reload, and Reader Mode (FR67)

/// Every word of the Add from URL… sheet (FR67), kept together so a test
/// pins them. The sheet's title in the menus is its shortcut action's
/// (`ShortcutAction.addFromURL.title`); its Add button is the common "Add",
/// and what it says while it works is the feed sheet's "Checking the
/// address…" (`FeedWording.checkingAddress`).
enum AddFromURLWording {
    /// The sheet's heading (with the header trait) and its navigation title.
    static var sheetTitle: String {
        // Translators: Heading and navigation title of Add from URL sheet. Title case.
        InterfaceText.line("addFromURL.sheetTitle", "Add from URL")
    }

    /// The label of the field the address is typed or pasted into.
    static var addressLabel: String {
        // Translators: Add from URL sheet: web address field label.
        InterfaceText.line("addFromURL.addressLabel", "Web address")
    }

    /// The Library's Paste command accepts only a web address.
    static var pasteAddress: String {
        // Translators: iPhone Library action opening Add from URL.
        InterfaceText.line("addFromURL.pasteAddress", "Paste Web Address")
    }

    /// The clipboard may be empty, unreadable or contain something else.
    static var noAddressPasted: String {
        // Translators: Spoken after Paste Web Address found no usable address.
        InterfaceText.line("addFromURL.noAddressPasted", "No web address was pasted.")
    }

    /// What the field takes: shown under it, and given as its hint.
    static var addressHelp: String {
        // Translators: Help text and VoiceOver hint under Add from URL address field.
        InterfaceText.line("addFromURL.addressHelp", "Type or paste the address of a book, an audio file, or a web page.")
    }

    /// The one-line summary of the choice in the Add to Library sheet.
    static var summary: String {
        // Translators: Summary and VoiceOver hint of Add from URL in Add to Library.
        InterfaceText.line("addFromURL.summary", "Adds a book or a web page from its web address.")
    }

    /// The Add button, which Return presses.
    static var addButton: String {
        // Translators: Button in Add from URL, Add Bookmark, and substitution rule editor.
        InterfaceText.line("common.add", "Add")
    }

    /// What the sheet says while the address is fetched.
    static var working: String { FeedWording.checkingAddress }

    /// The warning for an address fetched over plain http.
    static var insecureNote: String {
        // Translators: Warning in Add from URL sheet for an http (not https) address.
        InterfaceText.line("addFromURL.insecureNote", "This address isn't private (http): others on the network can see what you fetch.")
    }

    /// The warning for an address on the listener's own network.
    static var localNote: String {
        // Translators: Warning in Add from URL sheet for a local network address.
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

/// The words of a book's web address in Book Settings, of Reload, and of
/// a fetch's own refusals (FR67).
enum WebSourceWording {

    // MARK: Refusals of a Fetch

    /// Why an address was not added or reloaded: it answered with a kind of
    /// file TextMouth does not read. The kind goes in the debug log.
    static func unreadableKind(_ kind: String?) -> String {
        // Translators: Web add error: unsupported file type, such as a program or font.
        InterfaceText.line("webSource.unreadableKind", "TextMouth can't read the kind of file at that address.")
    }

    /// Why an address was not added or reloaded: the file (not a web page)
    /// at `host` is larger than TextMouth reads (`WebFetcher.maximumFileBytes`).
    static func fileTooLarge(host: String) -> String {
        // Translators: Web add or reload error for non-webpage file. %@: server host name.
        InterfaceText.line("webSource.fileTooLarge", "The file at \(host) is larger than TextMouth reads.")
    }

    /// Why an address was not added or reloaded: the disk lacks room for
    /// the file, naming `bytes` when a positive size is known (B45).
    static func noRoom(bytes: Int64?) -> String {
        guard let bytes, bytes > 0 else {
            // Translators: Web add or reload error: not enough storage, size unknown.
            return InterfaceText.line("webSource.noRoomUnknownSize", "There isn't enough free storage for this file.")
        }
        let size = bytes.interfaceFileSize()
        // Translators: Web add error: not enough storage. %@: file size with unit, such as 61 MB.
        return InterfaceText.line("webSource.noRoom", "There isn't enough free storage for this file (\(size)).")
    }

    // MARK: Book Settings

    /// The label of the row that shows the address a book came from.
    static var addressRow: String {
        // Translators: Book Settings row label: book's source web address. Title case.
        InterfaceText.line("webSource.addressRow", "Web Address")
    }

    /// The button that reloads the book from its address.
    static var reloadButton: String {
        // Translators: Button in Book Settings for web-sourced book. Title case.
        InterfaceText.line("webSource.reloadButton", "Reload from Web")
    }

    /// The same button stops the transfer while the address is answering.
    static var cancelDownload: String {
        // Translators: Button/command stopping a speech model, book, or feed item download. Title case.
        InterfaceText.line("common.cancelDownload", "Cancel Download")
    }

    /// A menu or keyboard command has no visible progress control. Say
    /// how to stop this request in the announcement that starts it.
    static var menuWorking: String {
        // Translators: VoiceOver instruction while checking web address. %@: “Reload from Web” command.
        let stop = InterfaceText.line("webSource.cancelReload", "To stop the download, choose \(reloadButton) again.")
        return SentenceWording.joined([working, stop])
    }

    /// What Reload does, as its hint.
    static var reloadHint: String {
        // Translators: Hint of Reload from Web in Book Settings.
        InterfaceText.line("webSource.reloadHint", "Asks the web address whether this book changed, and updates it if so.")
    }

    /// What Book Settings says while the address is asked.
    static var working: String { FeedWording.checkingAddress }

    // MARK: The Reload Pop-Up (FR69)

    /// The label of Book Settings' Reload pop-up, which says how often
    /// TextMouth reloads the book by itself (`WebReloadChoice`).
    static var reloadScheduleLabel: String {
        // Translators: Book Settings pop-up label: reload schedule. Noun ("Reload: Every 6 hours"). Title case.
        InterfaceText.line("webSource.reloadSchedule", "Reload")
    }

    /// The VoiceOver hint of the Reload pop-up.
    static var reloadScheduleHint: String {
        // Translators: Hint of Reload pop-up in Book Settings.
        InterfaceText.line("webSource.reloadScheduleHint", "How often TextMouth reloads the book from the web while it runs")
    }

    /// The name of `choice` in the Reload pop-up, which VoiceOver reads as
    /// the pop-up's value.
    static func reloadChoiceName(_ choice: WebReloadChoice) -> String {
        switch choice {
        case .onlyWhenAsked:
            // Translators: Default choice of Reload pop-up in Book Settings.
            return InterfaceText.line("webSource.reloadOnlyWhenAsked", "Only when I ask")
        case .everyHour:
            // Translators: Choice of Reload pop-up in Book Settings.
            return InterfaceText.line("webSource.reloadEveryHour", "Every hour")
        case .every6Hours, .every12Hours, .every24Hours:
            let hours = CountWording.hours(choice.rawValue)
            // Translators: Choice of Reload pop-up in Book Settings. %@: hours with unit, such as "6 hours", "12 hours", "24 hours".
            return InterfaceText.line("webSource.reloadEveryHours", "Every \(hours)")
        case .weekly:
            // Translators: Last choice of Reload pop-up in Book Settings.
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
        // Translators: Library row badge and VoiceOver note: repeated web reloads failed. Sentence case, no full stop.
        InterfaceText.line("webSource.couldNotBeReloaded", "Couldn't be reloaded")
    }

    /// The row's note for a book another device reloads from the web, which
    /// this device has yet to fetch from its address.
    static func notLoadedYet(isPhone: Bool = ThisDevice.isPhone) -> String {
        guard !isPhone else {
            // Translators: iPhone library badge and VoiceOver note: web book not fetched yet. Sentence case, no full stop.
            return InterfaceText.line("webSource.notLoadedYetPhone", "Not loaded on this iPhone yet")
        }
        // Translators: Mac library badge and VoiceOver note: web book not fetched yet. Sentence case, no full stop.
        return InterfaceText.line("webSource.notLoadedYet", "Not loaded on this Mac yet")
    }

    // MARK: Reload From a Menu (FR69)

    /// What Reload from Web says from a menu, or by its key, over a book it
    /// is not offered for (`Book.offersWebReload`).
    static var notFromWeb: String {
        // Translators: Notice when Reload from Web runs on non-web book.
        InterfaceText.line("webSource.notFromWeb", "Reload from Web is for a book added from a web address.")
    }

    /// What follows a menu's reload that kept the book because the copy
    /// fetched is doubtful: where the listener can replace it all the same.
    static var askInBookInformation: String {
        // Translators: Follows refused Reload from Web menu command; Book Settings button asks first.
        InterfaceText.line("webSource.askInBookSettings", "To replace it anyway, use Reload from Web in Book Settings.")
    }

    // MARK: What a Reload Came To

    /// A book has moved, gone, or become a different kind of collection (FU37).
    static var missingArchiveBook: String {
        // Translators: Reload from Web error: book missing from new archive.
        InterfaceText.line("webSource.missingArchiveBook", "TextMouth couldn't find this book in the new archive.")
    }

    /// A reload found the book titled `bookTitle` unchanged.
    static func unchanged(bookTitle: String) -> String {
        // Translators: Announced after Reload from Web when unchanged. %@: book title.
        InterfaceText.line("webSource.unchanged", "“\(bookTitle)” hasn't changed.")
    }

    /// A reload replaced the book titled `bookTitle` with a changed copy.
    static func updated(bookTitle: String) -> String {
        // Translators: Announced after Reload from Web updates book. %@: book title.
        InterfaceText.line("webSource.updated", "“\(bookTitle)” was updated from the web.")
    }

    /// A reload kept the old copy of the book titled `bookTitle`, for
    /// `reason`, a whole sentence.
    static func notReloaded(bookTitle: String, reason: String) -> String {
        SentenceWording.joined([
            // Translators: First sentence when Reload from Web skips book; reason follows. %@: book title.
            InterfaceText.line("webSource.notReloaded", "“\(bookTitle)” stays as it was."),
            reason,
        ])
    }

    /// Why a reload kept the old copy: the address now answers with another
    /// kind of file than the book's, `formatName`, as a captive portal, a
    /// sign-in page, or a moved file does.
    static func kindChanged(formatName: String) -> String {
        // Translators: Reload from Web error: file format changed. %@: book format, such as EPUB or PDF.
        InterfaceText.line("webSource.kindChanged", "The address no longer gives a file of the same kind (\(formatName)).")
    }

    /// Why a reload kept the old copy: the book changed while the reload ran.
    static func changedWhileReloading(bookTitle: String) -> String {
        // Translators: Reload from Web error: book changed concurrently. %@: book title.
        InterfaceText.line("webSource.changedWhileReloading", "“\(bookTitle)” changed while it was being reloaded. Try again.")
    }

    // MARK: The Question Before a Doubtful Copy Replaces the Book

    /// The title of the question asked before a copy that looks like a
    /// sign-in or error page replaces the book titled `bookTitle`.
    static func confirmTitle(bookTitle: String) -> String {
        // Translators: Confirmation title before reloaded web page replaces book. %@: book title.
        InterfaceText.line("webSource.confirmTitle", "Replace “\(bookTitle)” with the page as it is now?")
    }

    /// The question's message: why TextMouth asks.
    static var confirmMessage: String {
        // Translators: Confirmation message before reloaded web page replaces book.
        InterfaceText.line("webSource.confirmMessage", "The page now holds far less text than your copy, or looks like a sign-in or error page.")
    }

    /// The question's message for a book whose own page is gone from this
    /// device, when nothing says that the page at its address is still the
    /// same one (FU111).
    static var mayBeAnotherPage: String {
        // Translators: Web reload confirmation and Book Settings reason when local page is gone.
        InterfaceText.line("webSource.mayBeAnotherPage", "The book's page is no longer on this device, and the page at its address now has neither the same title nor the same text. It may be another page.")
    }

    /// The answer that replaces the book's copy.
    static var replaceButton: String {
        // Translators: Confirm button in web reload alert: replaces book text.
        InterfaceText.line("webSource.replaceButton", "Replace")
    }

    /// The answer that keeps the book's copy, which Escape and Return give. For a book whose copy is gone it is Cancel.
    static var keepButton: String {
        // Translators: Button in web reload confirmation: keeps existing copy.
        InterfaceText.line("webSource.keepButton", "Keep My Copy")
    }
}

/// The words of reader mode and Book Settings' Reading pop-up (FR67).
/// The pop-up's confirmation and its re-read say what every re-read says
/// in the encoding's words (`TextEncodingWording`).
enum HTMLReadingWording {
    /// The label of Book Settings' pop-up that names how an HTML
    /// book's page is read.
    static var bookInfoLabel: String {
        // Translators: Book Settings pop-up label: how much of web page to read. Title case.
        InterfaceText.line("htmlReading.bookInfoLabel", "Reading")
    }

    /// What the pop-up does, as its hint.
    static var popUpHint: String {
        // Translators: VoiceOver hint of the Reading pop-up of Book Settings.
        InterfaceText.line("htmlReading.popUpHint", "Choose how much of the page is read. The book's file is read again.")
    }

    /// The name of `reading`, as the pop-up lists it and VoiceOver says it.
    static func name(of reading: HTMLReading) -> String {
        switch reading {
        case .article:
            // Translators: Book Settings Reading pop-up choice: web article only (reader mode).
            return InterfaceText.line("htmlReading.article", "Article only")
        case .wholePage:
            // Translators: Book Settings Reading pop-up choice: entire web page.
            return InterfaceText.line("htmlReading.wholePage", "Whole page")
        }
    }

    /// What Book Settings says under the pop-up of a book set to
    /// Article only in whose page no article is found.
    static var noArticleNote: String {
        // Translators: Note under Book Settings Reading pop-up when no article is found.
        InterfaceText.line("htmlReading.noArticleNote", "No article was found in this page, so the whole page is read.")
    }

    /// Why what would rewrite the text of the book titled `bookTitle` waits
    /// while TextMouth reads it again in another reading, or reloads it.
    static func readingAgainRefusal(bookTitle: String) -> String {
        // Translators: Error: book text locked while rereading or reloading. %@: book title.
        InterfaceText.line("htmlReading.readingAgainRefusal", "TextMouth is reading “\(bookTitle)” again. Try again when that finishes.")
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
