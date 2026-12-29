import Foundation
import TextMouthBase
import TextMouthParsers

/// What Search Library shows and says (LIBRARY-SEARCH-RESEARCH-2026-11-13.md),
/// in one place, so the words on screen and the words VoiceOver speaks agree
/// and tests can pin them. Every count sits inside its own whole sentence,
/// with English plural forms in the catalog, so each language counts by its
/// own rules (FR34).
enum LibrarySearchWording {
    // MARK: - Including texts in the cloud

    /// The first press for a placeholder with no list of files reads only
    /// that list. The size and count precede any request for text.
    static var checkSizes: String {
        // Translators: Search Library button; checks cloud text sizes first.
        InterfaceText.line("librarySearch.cloudCheck", "Check Text Sizes")
    }

    /// The offer is read both on the button and after the local tally.
    static var downloadText: String {
        // Translators: Search Library button. Downloads text only, never audio or original book.
        InterfaceText.line("librarySearch.cloudDownload", "Download Text and Search")
    }

    /// The provider cannot supply a separate text, for example when the
    /// whole package is one cloud item or a protected book has no cache.
    static var noSeparateText: String {
        // Translators: Search Library: some cloud books lack separate text.
        InterfaceText.line("librarySearch.cloudSeparate", "Some books have no separate text to download.")
    }

    /// One sentence covers a replacement, move or deletion during a wait.
    static var bookChanged: String {
        // Translators: Cloud book changed or left during a search.
        InterfaceText.line("librarySearch.cloudChanged", "A book changed or left the library during the search.")
    }

    /// A cancellation leaves all results already displayed.
    static var cloudStopped: String {
        // Translators: Search Library: stopped after Cancel or closing the screen.
        InterfaceText.line("librarySearch.cloudStopped", "The cloud search stopped. Your results are still here.")
    }

    /// Keep the limit in sync with the parser's input bound.
    static var tooLarge: String {
        let size = ImportProgressWording.size(LibrarySearchCloud.maximumBytes)
        // Translators: Reason a cloud text was skipped. %@: maximum size with units.
        return InterfaceText.line("librarySearch.cloudLarge", "A text exceeds the search download limit of \(size).")
    }

    /// Name the action and its cost on the button, also when heard alone.
    static func cloudAction(count: Int, bytes: Int64?) -> String {
        let books = CountWording.books(count)
        guard let bytes else { return SentenceWording.commaJoined([checkSizes, books]) }
        return SentenceWording.commaJoined([downloadText, books, ImportProgressWording.size(bytes)])
    }

    /// Common download failures already have spoken sentences. Never
    /// substitute a provider's raw error, which can contain a file path.
    static func cloudReason(_ failure: LibrarySearchCloud.Failure) -> String {
        switch failure {
        case .noText: return noSeparateText
        case .tooLarge: return tooLarge
        case .changed: return bookChanged
        case .offline: return BookCloudError.offline.explanation(in: nil)
        case .stalled: return StoreBookStorage.stalledSentence(onCostlyPath: SyncActivity.pathIsCostly)
        case .busy: return SyncWording.folderBusy
        case .syncOff: return SyncWording.statusOff
        case .missingFolder: return SyncWording.statusFolderMissing(device: SyncWording.thisDevice(isPhone: ThisDevice.isPhone))
        case .laterVersion: return SyncWording.statusLaterVersion
        case .full: return WebSourceWording.noRoom(bytes: nil)
        case .damaged: return SyncWording.fetchDamaged
        case .unavailable: return SyncWording.fetchIncomplete
        }
    }

    // MARK: - The Window

    /// The window's title, which VoiceOver names it by, and the command's
    /// name in the Edit menu's Find submenu, without its ellipsis.
    static var windowTitle: String {
        // Translators: Search Library window title and Edit > Find menu item.
        InterfaceText.line("librarySearch.windowTitle", "Search Library")
    }

    /// The search field's label.
    static var fieldLabel: String {
        // Translators: VoiceOver label of Search Library search field.
        InterfaceText.line("librarySearch.fieldLabel", "Search the library")
    }

    /// The search field's placeholder, shown while it is empty.
    static var fieldPrompt: String {
        // Translators: Placeholder of Search Library search field.
        InterfaceText.line("librarySearch.fieldPrompt", "Text to find in every book")
    }

    /// The search field's hint.
    static var fieldHint: String {
        // Translators: Hint of Search Library search field.
        InterfaceText.line("librarySearch.fieldHint", "Type to search the text of every book in the library")
    }

    /// The Regular Expression checkbox's title and label.
    static var regexLabel: String {
        // Translators: Title and VoiceOver label of Regular Expression checkbox in Search Library.
        InterfaceText.line("librarySearch.regexLabel", "Regular Expression")
    }

    /// The Regular Expression checkbox's hint.
    static var regexHint: String {
        // Translators: Hint of Regular Expression checkbox in Search Library. Keep "ICU" as written.
        InterfaceText.line("librarySearch.regexHint", "When checked, the search text is an ICU regular expression")
    }

    /// The label of the list of results.
    static var resultsLabel: String {
        // Translators: VoiceOver label of Search Library results list.
        InterfaceText.line("librarySearch.resultsLabel", "Results")
    }

    /// The name of the rotor that lists each book with matches.
    static var booksRotor: String {
        // Translators: Library and Search Library VoiceOver rotor; Folder Settings label; view filter checkbox.
        InterfaceText.line("common.books", "Books")
    }

    /// The name of the rotor that lists each match listed.
    static var matchesRotor: String {
        // Translators: VoiceOver rotor name for matches in Search Library.
        InterfaceText.line("librarySearch.matchesRotor", "Matches")
    }

    /// The Close button's hint.
    static var closeHint: String {
        // Translators: Hint of Search Library Close button. "Search Library" is the window name.
        InterfaceText.line("librarySearch.closeHint", "Closes Search Library; results stay for next time")
    }

    // MARK: - The Status

    /// Said before anything is typed.
    static var idle: String {
        // Translators: Search Library status before typing.
        InterfaceText.line("librarySearch.idle", "Type text to find in every book of the library.")
    }

    /// Said while a search runs, before any book is done: "Searching 750
    /// books…", or "Searching…" while typing pauses, before the books are
    /// counted.
    static func searching(books: Int) -> String {
        guard books != 0 else {
            // Translators: Status line while Search in Book or Search Library is running.
            return InterfaceText.line("common.searching", "Searching…")
        }
        // Translators: Search Library status before first book finishes. %lld: books being searched.
        return InterfaceText.line("librarySearch.searching", "Searching \(number: books) books…")
    }

    /// Said while a search runs, once some books are done: "Searched 120 of
    /// 750 books…". The number done is formatted; the total is a count of
    /// books with its noun, which a translation agrees with.
    static func searched(_ done: Int, of total: Int) -> String {
        // Translators: Running Search Library status. %1$@: books searched so far. %2$@: total with noun (like "750 books").
        InterfaceText.line("librarySearch.searched", "Searched \(done.interfaceFormatted()) of \(CountWording.books(total))…")
    }

    /// Said while a search runs that has had to prepare a book on its way,
    /// parsing its text because this Mac's search texts did not hold it (the
    /// first search after an installation or after macOS emptied the Caches
    /// folder, before the background preparation reached the book), so the
    /// listener knows why it takes longer: "Preparing 120 of 737 books…".
    static func preparing(_ done: Int, of total: Int) -> String {
        // Translators: Search Library status while preparing book text. %1$@: prepared count. %2$@: total books with noun (like "737 books").
        InterfaceText.line("librarySearch.preparing", "Preparing \(done.interfaceFormatted()) of \(CountWording.books(total))…")
    }

    /// The opening of a stopped search's status, before what it had found:
    /// "Stopped after 120 of 750 books:".
    static func stopped(searched: Int, of total: Int) -> String {
        // Translators: Start of stopped Search Library status; ends with colon. %1$@: searched count. %2$@: total with noun (like "750 books").
        InterfaceText.line("librarySearch.stopped", "Stopped after \(searched.interfaceFormatted()) of \(CountWording.books(total)):")
    }

    /// The Stop button's hint.
    static var stopHint: String {
        // Translators: Hint of Search Library Stop button.
        InterfaceText.line("librarySearch.stopHint", "Stops the search, keeping the matches found so far")
    }

    /// The label of the progress bar shown while a search runs.
    static var progressLabel: String {
        // Translators: VoiceOver label of Search Library progress bar.
        InterfaceText.line("librarySearch.progressLabel", "Search progress")
    }

    // MARK: - Where a Search Searched (DR02, DR03)

    /// The label of the control that chooses where to search.
    static var searchIn: String {
        // Translators: Label of "Search in" pop-up in Search Library.
        InterfaceText.line("librarySearch.searchIn", "Search in")
    }

    /// The "Search in" choice that searches every book.
    static var wholeLibrary: String {
        // Translators: "Search in" pop-up choice in Search Library.
        InterfaceText.line("librarySearch.scope.wholeLibrary", "Whole library")
    }

    /// The "Search in" choice that searches the folder the Library shows,
    /// with its subfolders: "Folder Trees and its subfolders".
    static func folderChoice(_ name: String) -> String {
        // Translators: "Search in" pop-up choice in Search Library. %@: shown folder name.
        InterfaceText.line("librarySearch.scope.folder", "Folder \(name) and its subfolders")
    }

    /// The "Search in" choice that searches the view the Library shows:
    /// "View Unopened".
    static func viewChoice(_ name: String) -> String {
        // Translators: "Search in" pop-up choice in Search Library. %@: shown library view name.
        InterfaceText.line("librarySearch.scope.view", "View \(name)")
    }

    /// The second "Search in" choice while the Library shows no folder or
    /// view a search can be kept to.
    static var shownPlaceChoice: String {
        // Translators: "Search in" choice when Library shows top Folders or feeds; searches later selection.
        InterfaceText.line("librarySearch.scope.shownPlace", "Folder or view the Library shows")
    }

    /// The "Search in" control's hint.
    static var searchInHint: String {
        // Translators: Hint of "Search in" pop-up in Search Library.
        InterfaceText.line("librarySearch.searchInHint", "Chooses the whole library, or the folder or view the Library shows")
    }

    /// The label of the checkbox, on the iPhone the switch, that adds the
    /// feeds' downloaded articles and episodes to a search.
    static var includeFeeds: String {
        // Translators: Search Library checkbox (iPhone switch) for downloaded feed items.
        InterfaceText.line("librarySearch.includeFeeds", "Include feeds")
    }

    /// The Include feeds control's hint.
    static var includeFeedsHint: String {
        // Translators: Hint of "Include feeds" checkbox in Search Library.
        InterfaceText.line("librarySearch.includeFeedsHint", "Also searches the downloaded articles and episodes of feeds")
    }

    /// A status that says where the search searched, before what it found:
    /// "In Trees: 12 matches in 3 books".
    static func inPlace(_ name: String, _ status: String) -> String {
        // Translators: Search status for one folder or view. %1$@: folder or view name. %2$@: status (like "12 matches in 3 books").
        InterfaceText.line("librarySearch.inPlace", "In \(name): \(status)")
    }

    /// Said before anything is typed, when the search is kept to a place.
    static func idleInPlace(_ name: String) -> String {
        // Translators: Search Library status before typing for one folder or view. %@: folder or view name.
        InterfaceText.line("librarySearch.idleInPlace", "Type text to find in \(name).")
    }

    /// Said when the place searched holds no book with a text to search.
    static func noBooksInPlace(_ name: String) -> String {
        // Translators: Search Library status when folder or view has no searchable text. %@: folder or view name.
        InterfaceText.line("librarySearch.noBooksInPlace", "No book in \(name) has text to search.")
    }

    /// Said before a status when "Search in" names the Library's place and
    /// the Library shows none a search can be kept to.
    static var placeUnavailable: String {
        // Translators: Start of Search Library status when Library shows top Folders or feeds; rest follows.
        InterfaceText.line("librarySearch.placeUnavailable", "The Library shows no folder or view to search in, so the whole library was searched.")
    }

    /// A feed item's title with its feed, which its heading and its matches
    /// say: "Episode 12, from Orchard Radio".
    static func titleFromFeed(_ title: String, feed: String) -> String {
        // Translators: Feed item title in search results. %1$@: article or episode title. %2$@: feed name.
        InterfaceText.line("librarySearch.titleFromFeed", "\(title), from \(feed)")
    }

    /// Said when the library holds no book with a text to search.
    static var noBooks: String {
        // Translators: Search Library status when no book has searchable text.
        InterfaceText.line("librarySearch.noBooks", "No book in the library has text to search.")
    }

    /// The opening of an invalid regular expression's status, as Search in
    /// Book words it: "Invalid regular expression: <reason>".
    static func invalidPattern(_ reason: String) -> String {
        // Translators: Status for invalid regular expression. %@: system reason (may be English).
        InterfaceText.line("librarySearch.invalidPattern", "Invalid regular expression: \(reason)")
    }

    /// How many matches were found in how many books: "No matches", "1
    /// match in 1 book", "212 matches in 31 books", or, when a book's count
    /// stopped at its limit, "More than 41,000 matches in 750 books".
    static func found(matches: Int, books: Int, isLowerBound: Bool) -> String {
        guard matches > 0 else {
            // Translators: Status line in Search in Book and Search Library when nothing matched.
            return InterfaceText.line("common.noMatches", "No matches")
        }
        let counted = CountWording.books(books)
        if isLowerBound {
            // Translators: Finished search status when a book hit match limit. %1$lld: match count. %2$@: books with noun (like "750 books").
            return InterfaceText.line("librarySearch.found.more", "More than \(number: matches) matches in \(counted)")
        }
        // Translators: Finished search status. %1$lld: match count. %2$@: books with noun (like "31 books").
        return InterfaceText.line("librarySearch.found.matches", "\(number: matches) matches in \(counted)")
    }

    /// The note added when the list shows fewer matches than were found:
    /// "showing up to 20 in each book", with ", and 1,000 in all" when the
    /// list stopped there.
    static func showing(perBook: Int, inAll: Int?) -> String {
        // Translators: Finished search status note; lowercase after semicolon. %lld: most matches shown per book.
        let each = InterfaceText.line("librarySearch.showing.each", "showing up to \(number: perBook) in each book")
        guard let inAll else { return each }
        // Translators: Finished search status note. %1$@: per-book limit (like "showing up to 20 in each book"). %2$lld: total matches shown.
        return InterfaceText.line("librarySearch.showing.value", "\(each), and \(number: inAll) in all")
    }

    /// The note added for books whose text is only in the cloud, which a
    /// search never downloads: "1 book in the cloud wasn't searched", "3
    /// books in the cloud weren't searched".
    static func inCloud(_ count: Int) -> String {
        // Translators: Finished search status note; follows a semicolon. %lld: cloud-only books (never downloaded).
        InterfaceText.line("librarySearch.inCloud", "\(number: count) books in the cloud weren't searched")
    }

    /// The note added for books that have a password, whose text is never
    /// kept: "1 book with a password wasn't searched" (FU10).
    static func locked(_ count: Int) -> String {
        // Translators: Finished search status note; follows a semicolon. %lld: password-protected books.
        InterfaceText.line("librarySearch.locked", "\(number: count) books with a password weren't searched")
    }

    /// The note added for books whose text could not be read: "1 book
    /// couldn't be read", "2 books couldn't be read".
    static func unreadable(_ count: Int) -> String {
        // Translators: Finished search status note; follows a semicolon. %lld: unreadable books.
        InterfaceText.line("librarySearch.unreadable", "\(number: count) books couldn't be read")
    }

    /// A finished search's status, which VoiceOver announces once: what it
    /// found, then, after semicolons, what the list leaves out and which
    /// books were not searched.
    static func finished(found: String, notes: [String]) -> String {
        SentenceWording.semicolonJoined([found] + notes)
    }

    // MARK: - The Results

    /// A book's heading over its matches: its title and author, then how
    /// many matches it holds: "Title, by Author: 12 matches", "...: more
    /// than 1,000 matches".
    static func bookHeading(title: String, author: String, matches: Int, isLowerBound: Bool) -> String {
        let byline = author.isEmpty || author == Book.unknownAuthor ? title : InterfaceText.line(
            // Translators: Search result heading or track with different performer; comma pauses VoiceOver. %1$@: title. %2$@: author/performer.
            "common.valueCommaByValue", "\(title), by \(author)")
        if isLowerBound {
            // Translators: Book heading over search matches at count limit. %1$@: title (with author if known). %2$lld: match count.
            return InterfaceText.line("librarySearch.bookHeading.more", "\(byline): more than \(number: matches) matches")
        }
        // Translators: Book heading over search matches. %1$@: title (with author if known). %2$lld: match count.
        return InterfaceText.line("librarySearch.bookHeading.matches", "\(byline): \(number: matches) matches")
    }

    /// A match's row, spoken: the match in its context, where it is, and
    /// the book's title, "…the fox ran…, Chapter 3, in The Long Road". The
    /// context comes first, so moving from row to row hears what differs
    /// first; the title ends it, so a row is never heard without its book.
    static func matchLabel(context: String, location: String?, bookTitle: String) -> String {
        guard let location else {
            // Translators: Braille table with language, or search match without position. %1$@: table or match. %2$@: language or book title.
            return InterfaceText.line("common.valueInValue", "\(context), in \(bookTitle)")
        }
        // Translators: VoiceOver label of search match. %1$@: match in context. %2$@: place (like chapter). %3$@: book title.
        return InterfaceText.line("librarySearch.matchLabel", "\(context), \(location), in \(bookTitle)")
    }

    /// A match row's hint.
    static var matchHint: String {
        // Translators: Hint of search match row in Search Library.
        InterfaceText.line("librarySearch.matchHint", "Opens the book at this match")
    }

    /// The row that lists the rest of a book's matches, kept to the first
    /// ones until asked for, where Show All lists up to `limit`: "Show all
    /// 212 matches in The Long Road" when that is every one, and otherwise
    /// how many it lists of how many the book holds, "Show the first 500 of
    /// 700 matches in The Long Road", "Show the first 500 of more than 1,000
    /// matches in The Long Road".
    static func showAll(matches: Int, isLowerBound: Bool, listing limit: Int, bookTitle: String) -> String {
        guard isLowerBound || matches > limit else {
            // Translators: Row showing all matches of a book in Search Library. %1$lld: match count. %2$@: book title.
            return InterfaceText.line("librarySearch.showAll.matches", "Show all \(number: matches) matches in \(bookTitle)")
        }
        // Translators: Row showing first matches of a book over limit. %1$lld: listed count. %2$@: book total (like "700", "more than 1,000"). %3$@: book title.
        return InterfaceText.line("librarySearch.showAll.first", "Show the first \(number: limit) of \(total(matches, isLowerBound: isLowerBound)) matches in \(bookTitle)")
    }

    /// The Show All row's hint.
    static var showAllHint: String {
        // Translators: Hint of Show All row in Search Library. 500 is the maximum listed.
        InterfaceText.line("librarySearch.showAllHint", "Lists up to 500 of this book's matches here")
    }

    /// The row under a book whose matches are more than even Show All lists,
    /// once it lists its most: "Listing 500 of 700 matches: refine the
    /// search to see the rest", "Listing 500 of more than 1,000 matches: …".
    static func listedPart(_ shown: Int, of matches: Int, isLowerBound: Bool) -> String {
        // Translators: Row under a book with more matches than shown after Show All. %1$lld: listed count. %2$@: book total (like "700", "more than 1,000").
        InterfaceText.line("librarySearch.listedPart", "Listing \(number: shown) of \(total(matches, isLowerBound: isLowerBound)) matches: refine the search to see the rest")
    }

    /// Said once Show All has listed a book's matches: "Listing 212 matches
    /// in The Long Road", or, when the book holds more than it lists,
    /// "Listing the first 500 of 700 matches in The Long Road".
    static func listedAll(_ count: Int, of matches: Int, isLowerBound: Bool, bookTitle: String) -> String {
        guard isLowerBound || matches > count else {
            // Translators: Announced after Show All lists all matches. %1$lld: match count. %2$@: book title.
            return InterfaceText.line("librarySearch.listedAll.listing", "Listing \(number: count) matches in \(bookTitle)")
        }
        // Translators: Announced after Show All lists first matches. %1$lld: listed count. %2$@: book total (like "700", "more than 1,000"). %3$@: book title.
        return InterfaceText.line("librarySearch.listedAll.first", "Listing the first \(number: count) of \(total(matches, isLowerBound: isLowerBound)) matches in \(bookTitle)")
    }

    /// A book's count of matches as a total: "700", or "more than 1,000"
    /// when the count stopped at its limit.
    private static func total(_ matches: Int, isLowerBound: Bool) -> String {
        guard isLowerBound else { return matches.interfaceFormatted() }
        // Translators: Book match total at count limit, used inside a sentence (like "Show the first 500 of ..."). %lld: limit reached.
        return InterfaceText.line("librarySearch.total", "more than \(number: matches)")
    }

    // MARK: - Opening a Match

    /// Said by the reader once it has moved to a match, naming where it is
    /// when the match is under a heading or in a chapter with a title:
    /// "Moved to the match, Chapter 3." or "Moved to the match."
    static func movedToMatch(location: String?) -> String {
        guard let location else {
            // Translators: Announced after moving to a match with unknown place.
            return InterfaceText.line("librarySearch.movedToMatch.alone", "Moved to the match.")
        }
        // Translators: Announced after moving to a match. %@: place (like chapter title).
        return InterfaceText.line("librarySearch.movedToMatch.atPlace", "Moved to the match, \(location).")
    }

    /// Said by the reader when the book's text changed since the search and
    /// the match was found again nearby.
    static var movedToMatchFoundAgain: String {
        // Translators: Announced after moving to nearest match in changed text.
        InterfaceText.line("librarySearch.movedToMatchFoundAgain", "The text changed since the search; moved to the nearest match.")
    }

    /// Said by the reader when the book no longer holds the match.
    static var matchGone: String {
        // Translators: Announced when a search match is gone.
        InterfaceText.line("librarySearch.matchGone", "That match is no longer in the book's text. Search again to find it.")
    }

    /// Said when a match's book has left the library since the search.
    static func bookGone(title: String) -> String {
        // Translators: Announced when a search match's book left the library. %@: book title.
        InterfaceText.line("librarySearch.bookGone", "\(title) is no longer in the library.")
    }
}
