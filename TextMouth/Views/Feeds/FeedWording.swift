import Foundation
import TextMouthBase
import TextMouthFeeds
import TextMouthParsers

// MARK: - The Feed Reader's Words (FR03)

/// The words the feed reader's interface shows and VoiceOver speaks (FR03),
/// defined once here so a sheet, a row, a menu, and an announcement that
/// say the same thing say it the same way, and the hosted tests pin them.
///
/// SwiftUI builds the spoken labels of its own text and buttons only for a
/// connected assistive app, so every label is made by a function here and
/// tested through it.
enum FeedWording {
    // MARK: Add Feed

    // The Library menu's command is named by its action
    // (`ShortcutAction.addFeed.title`), one name for the menu, the Shortcuts
    // tab, and config.json.

    /// The Library menu's command that refreshes every feed now.
    static var refreshAllCommand: String {
        // Translators: Library menu command. Title case.
        InterfaceText.line("feed.refreshAllCommand", "Refresh All Feeds")
    }
    /// What Add Feed does, spoken as its hint in the Add to Library sheet.
    static var addFeedButtonHint: String {
        // Translators: Hint of Add Feed button in Add to Library sheet.
        InterfaceText.line("feed.addFeedButtonHint", "Opens a sheet to type a feed's address and choose its folder")
    }
    /// The Add Feed sheet's heading.
    static var addFeedTitle: String {
        // Translators: Heading of Add Feed sheet. Title case.
        InterfaceText.line("feed.addFeedTitle", "Add Feed")
    }
    /// The address field's visible caption and spoken label.
    static var addressLabel: String {
        // Translators: Caption and label of feed address field.
        InterfaceText.line("feed.addressLabel", "Feed or web page address")
    }
    /// The address field's spoken hint.
    static var addressHint: String {
        // Translators: Hint of feed address field. Return: Return key.
        InterfaceText.line("feed.addressHint", "Type or paste a feed or web page address, then press Return")
    }
    /// The line under the address field.
    static var addressHelp: String {
        // Translators: Help under address field in Add Feed sheet. .rss and .xml: file extensions.
        InterfaceText.line("feed.addressHelp", "A feed address, such as a link ending in .rss or .xml, or a web page that names its feed.")
    }
    /// The folder picker's visible caption.
    static var folderCaption: String {
        // Translators: Folder picker caption in Add Feed sheet.
        InterfaceText.line("feed.folderCaption", "Put the feed's folder in")
    }
    /// The folder picker's spoken label.
    static var folderLabel: String {
        // Translators: Label of folder picker in Add Feed sheet.
        InterfaceText.line("feed.folderLabel", "Folder to hold the feed's own folder")
    }
    /// The line under the folder picker, naming the folder chosen.
    static func folderHelp(parentPath: String) -> String {
        let place = parentPath.isEmpty ? LibraryFolderOption.rootLabel : parentPath
        // Translators: Help under Add Feed folder picker. %@: chosen folder or library top level.
        return InterfaceText.line("feed.folderHelp", "TextMouth makes a folder named after the feed in \(place), and its episodes and articles download into it.")
    }
    /// The Subscribe button's title.
    static var subscribeTitle: String {
        // Translators: Button in Add Feed sheet.
        InterfaceText.line("feed.subscribeTitle", "Subscribe")
    }
    /// What the sheet shows, and VoiceOver hears, while it reads the address.
    static var checkingAddress: String {
        // Translators: Shown and announced in Add Feed while checking address.
        InterfaceText.line("feed.checkingAddress", "Checking the address…")
    }

    /// What the sheet says, and VoiceOver hears, when the address is a web
    /// page naming `count` feeds, so the listener chooses one.
    static func choosePrompt(count: Int) -> String {
        // Translators: Prompt in Add Feed sheet. %lld: feeds found. Subscribe: button name.
        InterfaceText.line("feed.choosePrompt", "That page names \(number: count) feeds. Choose one, then Subscribe.")
    }
    /// The radio group's visible caption.
    static var chooseCaption: String {
        // Translators: Caption for feed list in Add Feed sheet.
        InterfaceText.line("feed.chooseCaption", "Feeds on this page")
    }
    /// The radio group's spoken label.
    static var chooseLabel: String { chooseCaption }
    /// The Back button's title, which returns to the address.
    static var backTitle: String {
        // Translators: Button in Add Feed sheet returning to address field.
        InterfaceText.line("feed.backTitle", "Back")
    }

    /// One feed a page names, as the radio group lists it: its title on the
    /// page and its address without the scheme, or the address alone when
    /// the page gives no title.
    static func linkTitle(_ link: FeedLink) -> String {
        let address = shortAddress(link.url)
        guard let title = link.title, !title.isEmpty else { return address }
        return SentenceWording.commaJoined([title, address])
    }

    /// `url` as a listener reads it: its host and path, without the scheme
    /// or a trailing slash, and with its query, which some feed addresses
    /// need.
    static func shortAddress(_ url: URL) -> String {
        var path = url.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let query = url.query.map { "?" + $0 } ?? "" // l10n: no (a web address's own punctuation)
        return (url.host ?? url.absoluteString) + path + query
    }

    // MARK: Search

    /// The Search field's visible caption and spoken label.
    static var searchLabel: String {
        // Translators: Caption and label of podcast search field.
        InterfaceText.line("feed.searchLabel", "Search for a podcast")
    }
    /// The Search field's spoken hint.
    static var searchHint: String {
        // Translators: Hint of podcast search field. Return: Return key.
        InterfaceText.line("feed.searchHint", "Type a podcast's title or publisher, then press Return to search Apple's directory")
    }
    /// The Search button's title.
    static var searchButtonTitle: String {
        // Translators: Button searching Apple's podcast directory; reader toolbar button opening book search.
        InterfaceText.line("common.search", "Search")
    }
    /// What the sheet shows, and VoiceOver hears, while it searches.
    static var searching: String {
        // Translators: Shown and announced in Add Feed during podcast search.
        InterfaceText.line("feed.searching", "Searching for podcasts…")
    }

    /// What VoiceOver hears when a search for `term` found `count` podcasts:
    /// "3 podcasts found for “braille”."
    static func podcastsFound(count: Int, term: String) -> String {
        // Translators: Announced on podcast search results. %lld: count. %@: search query.
        InterfaceText.line("feed.podcastsFound", "\(number: count) podcasts found for “\(term)”.")
    }

    /// What the sheet says, and VoiceOver hears, when a search for `term`
    /// found nothing.
    static func noPodcastsFound(term: String) -> String {
        // Translators: Empty podcast search result in Add Feed. %@: search query.
        InterfaceText.line("feed.noPodcastsFound", "No podcasts were found for “\(term)”. Try other words, or type the feed's address.")
    }

    /// The spoken label of the list of podcasts found: "Search results, 3
    /// podcasts".
    static func searchResultsLabel(count: Int) -> String {
        // Translators: Label of podcast search results list. %lld: count.
        InterfaceText.line("feed.searchResultsLabel", "Search results, \(number: count) podcasts")
    }

    /// The line under a podcast's title in the list: who publishes it and
    /// how many episodes it has, as far as the directory says ("by Small
    /// Hours Audio, 23 episodes"); nil when it says neither.
    static func searchResultDetails(_ result: FeedDirectoryResult) -> String? {
        var parts: [String] = []
        if let author = result.author {
            // Translators: Podcast publisher line in search results. %@: publisher name.
            parts.append(InterfaceText.line("feed.byPublisher", "by \(author)"))
        }
        if let count = result.episodeCount {
            parts.append(CountWording.episodes(count))
        }
        return parts.isEmpty ? nil : SentenceWording.commaJoined(parts)
    }

    /// A podcast found, as VoiceOver reads its row: its title, then the
    /// line under it ("Dots and Dashes, by Small Hours Audio, 23 episodes").
    static func searchResultLabel(_ result: FeedDirectoryResult) -> String {
        SentenceWording.commaJoined([result.title, searchResultDetails(result)].compactMap { $0 })
    }

    /// The spoken label of a podcast's own Subscribe button.
    static func subscribeToResultLabel(_ result: FeedDirectoryResult) -> String {
        // Translators: Label of Subscribe button on a search result. %@: podcast title.
        InterfaceText.line("feed.subscribeToResultLabel", "Subscribe to \(result.title)")
    }

    /// The spoken hint of a podcast's own Subscribe button.
    static var subscribeToResultHint: String {
        // Translators: Hint of Subscribe button on a podcast search result.
        InterfaceText.line("feed.subscribeToResultHint", "Subscribes to this podcast and fills the address field")
    }

    // MARK: Nouns

    /// What a feed's items are called: episodes when they all offer audio
    /// or video, articles when none do, and items when the feed mixes them.
    enum ItemNoun: Hashable, Sendable {
        case episode
        case article
        case item

        /// The noun for `items`: episodes for none, as for a podcast with no
        /// episodes yet.
        static func of(_ items: [FeedItem]) -> ItemNoun {
            let articles = items.filter(\.isArticle).count
            if articles == 0 { return .episode }
            return articles == items.count ? .article : .item
        }

    }

    /// `count` items of the kind `noun` names: "1 episode", "12 articles".
    static func count(_ count: Int, _ noun: ItemNoun) -> String {
        switch noun {
        case .episode: return CountWording.episodes(count)
        case .article: return CountWording.articles(count)
        case .item:
            // Translators: Count in feed conflict, mixed feed, export, or archive total (after "120 of"). %lld: count.
            return InterfaceText.line("common.countItems", "\(number: count) items")
        }
    }

    // MARK: A Feed's Size (October 7, 2026)

    /// The word that ends a feed's size when the library lists fewer of its
    /// entries than the feed does: "10 of 381 episodes listed". It is the
    /// "List and download" choice's own word, which decides how many are
    /// listed (FR11), so the words point at what changes the number; the
    /// user chose it over "kept" (question 10), since every record is kept
    /// now.

    /// The words before the size of a feed longer than TextMouth reads
    /// (`FeedEntryTotal.listsMore`): "10 of more than 2000 episodes listed".


    /// A feed's size as the library lists it, which every count of a feed
    /// starts with (`countsPhrase(_:)`): when the feed lists more entries
    /// than the library does (`FeedEntryTotal.exceeds(_:)`), the number
    /// listed of the feed's size, "10 of 381 episodes listed", "0 of 1
    /// episode listed", "10 of more than 2000 episodes listed", so the
    /// number listed is never taken for the feed's size; otherwise, or
    /// while the size is not known, the number listed alone, as it always
    /// read: "12 episodes", "1 article". The number comes first, as in
    /// every other count of a feed, and the noun agrees with the number
    /// before it. The screen and VoiceOver say the same words.
    static func sizePhrase(listed: Int, total: FeedEntryTotal?, noun: ItemNoun) -> String {
        guard let total, total.exceeds(listed) else { return count(listed, noun) }
        // Translators: Feed size (partial list). %lld: listed. %@: total with noun, such as "381 episodes" or "more than 2000 episodes".
        return InterfaceText.line("feed.sizePhrase", "\(number: listed) of \(entriesPhrase(total, noun: noun)) listed")
    }

    /// The size of the feed `counts` counts: its items listed of the
    /// entries it lists (`sizePhrase(listed:total:noun:)`).
    static func sizePhrase(_ counts: FeedItemCounts) -> String {
        sizePhrase(listed: counts.listed, total: counts.total, noun: counts.noun)
    }

    /// A feed's size as the words after "of" say it: its entries counted
    /// with `noun`, "381 episodes", "1 episode", or, without a noun, as a
    /// heading counts its rows, "381"; "more than" comes first for a feed
    /// longer than TextMouth reads.
    static func entriesPhrase(_ total: FeedEntryTotal, noun: ItemNoun?) -> String {
        let number = noun.map { count(total.count, $0) } ?? total.count.interfaceFormatted()
        guard total.listsMore else { return number }
        // Translators: Feed size above read limit. %@: count, such as "2000 episodes" or "2000".
        return InterfaceText.line("feed.entriesPhrase", "more than \(number)")
    }

    // MARK: After Subscribing

    /// What VoiceOver hears once a subscription is made: the feed's size as
    /// its row says it, "Subscribed to Planet Money: 10 of 381 episodes
    /// listed.", or, listing every entry, "Subscribed to Planet Money: 12
    /// episodes."
    static func subscribed(title: String, counts: FeedItemCounts) -> String {
        // Translators: Announced after subscribing. First %@: feed title; second: feed size ("10 of 381 episodes listed" or "12 episodes").
        InterfaceText.line("feed.subscribed", "Subscribed to \(title): \(sizePhrase(counts)).")
    }

    /// The plain-http warning's title.
    static var insecureTitle: String {
        // Translators: One-time unencrypted-feed warning title. Title case.
        InterfaceText.line("feed.insecureTitle", "This Feed Uses Plain http")
    }

    /// The plain-http warning shown once, right after subscribing to a feed
    /// that uses plain http (`Feed.usesInsecureTransport`), which also says
    /// the subscription was made.
    static func insecureMessage(title: String) -> String {
        // Translators: One-time plain http warning after subscribing. %@: feed title.
        InterfaceText.line("feed.insecureMessage", "Subscribed to \(title). This feed uses plain http, so others can read or change what it sends; TextMouth still loads it.")
    }
}
