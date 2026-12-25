import Foundation

/// Counted words in what TextMouth shows and speaks: "0 books", "1 book",
/// "2 books" (TODO Q08).
///
/// Visible text, VoiceOver labels, and messages each used to spell out the
/// same choice between singular and plural wherever they counted something.
/// They now share these functions, so every count follows one rule, and the
/// words on screen agree with the words VoiceOver speaks.
package enum CountWording {
    /// `count` followed by the English words for that many, for the debug
    /// log: `singular` for exactly one and `plural` for every other count,
    /// zero included, as in "0 days", "1 day", "2 days". The words may
    /// include a verb that agrees with the count, as in "1 book has" and "2
    /// books have". What a listener meets is a line with plural forms.
    package static func phrase(_ count: Int, singular: String, plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }

    /// `count` seconds in English whatever the interface language, "1 second"
    /// and "62 seconds", for text that goes into the debug log, which stays
    /// English (`StopReason.words`). Never shown to a listener
    /// by itself; the localized `seconds(_:)` is the one to show.
    package static func englishSeconds(_ count: Int) -> String {
        phrase(count, singular: "second", plural: "seconds") // l10n: no (debug log text, which stays English)
    }

    // MARK: - Named Counts

    // Each named count is one localized string with its English plural
    // forms in the catalog (`l10n.py plural`), so every language counts by
    // its own rules. The number is formatted for the region ("1,000 books"),
    // as a count should be.

    /// `count` books: "0 books", "1 book", "2 books".
    package static func books(_ count: Int) -> String {
        // Translators: A count of books standing alone, such as a library summary. %lld is the number of books.
        InterfaceText.line("common.countBooks", "\(number: count) books")
    }

    /// `count` feeds: "1 feed", "2 feeds".
    package static func feeds(_ count: Int) -> String {
        // Translators: A count of podcast and news feeds standing alone, such as a library summary. %lld is the number of feeds.
        InterfaceText.line("count.feeds", "\(number: count) feeds")
    }

    /// `count` bookmarks: "1 bookmark", "2 bookmarks", as Speak Info and a
    /// feed's item row say them.
    package static func bookmarks(_ count: Int) -> String {
        // Translators: A count of bookmarks standing alone, as Speak Info and a feed item's row say it. %lld is the number of bookmarks.
        InterfaceText.line("count.bookmarks", "\(number: count) bookmarks")
    }

    /// `count` hours: "1 hour", "2 hours", as the settings that say how often
    /// feeds and web books are looked at count them. A length of time is
    /// said by `Duration.interfaceWords(fractionDigits:)`.
    package static func hours(_ count: Int) -> String {
        // Translators: A number of hours in a setting that says how often something happens, such as "Refresh feeds every 2 hours" or "Every 6 hours". %lld is the number of hours.
        InterfaceText.line("count.hours", "\(number: count) hours")
    }

    /// `count` minutes: "1 minute", "30 minutes", as the sleep timer counts
    /// them.
    package static func minutes(_ count: Int) -> String {
        // Translators: A sleep timer's length, as its preset button and the custom minutes' value say it, such as "10 minutes". %lld is the number of minutes.
        InterfaceText.line("common.countMinutes", "\(number: count) minutes")
    }

    /// `count` seconds: "1 second", "5 seconds".
    package static func seconds(_ count: Int) -> String {
        // Translators: A count of whole seconds, such as a setting's length: "10 seconds". %lld is the number of seconds.
        InterfaceText.line("count.seconds", "\(number: count) seconds")
    }

    /// `count` episodes: "1 episode", "5 episodes", as a list of audio feed
    /// items counts them beside its books.
    package static func episodes(_ count: Int) -> String {
        // Translators: A count of podcast episodes in a list, counted beside books. %lld is the number of episodes.
        InterfaceText.line("count.episodes", "\(number: count) episodes")
    }

    /// `count` articles: "1 article", "2 articles", as a list of text feed
    /// items counts them beside its books.
    package static func articles(_ count: Int) -> String {
        // Translators: A count of news articles in a list, counted beside books. %lld is the number of articles.
        InterfaceText.line("count.articles", "\(number: count) articles")
    }

    /// `value` seconds to the nearest tenth, as a setting kept in tenths of
    /// a second says it on screen and to VoiceOver alike: whole seconds
    /// counted as `seconds(_:)` counts them, "1 second" and "2 seconds",
    /// and tenths as a decimal, "0.5 seconds" and "1.5 seconds". The
    /// Miscellaneous tab's gesture time window and the Shortcuts tab's
    /// double press time both say their times this way (board #1552). The
    /// decimal follows the region's number format ("0,5" in Spain).
    package static func secondsToTheTenth(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        // Whole seconds that a whole number can hold are counted; any other
        // value, one no setting holds included, is written as a decimal,
        // which never traps.
        if tenths.truncatingRemainder(dividingBy: 10) == 0, let whole = Int(exactly: tenths / 10) {
            return seconds(whole)
        }
        // A decimal has no plural form that varies with it, so it is one
        // string of its own around the formatted number.
        let decimal = (tenths / 10).interfaceFormatted(fractionDigits: 1)
        // Translators: A length of time in seconds with one decimal digit, such as "0.5 seconds". %@ is the already formatted number.
        return InterfaceText.line("common.valueSeconds", "\(decimal) seconds")
    }

    /// `done` of a total that names what it counts, `total`: "3 of 10 books
    /// processed". The total is a whole phrase with its own plural forms,
    /// so each language agrees the noun with it. An import's lines count so
    /// (`ImportProgressWording`), as do the text extraction's and the audio
    /// conversion's, and a book of pictures its pages
    /// (`PageImageWording.pages(done:of:)`); the line keeps the import's ID.
    package static func part(_ done: Int, of total: String) -> String {
        // Translators: A count done, then "of", then a phrase that names the total and what is counted, such as "3 of 10 books processed" or "12 of 176 tracks". %lld is the number done and %@ the total's phrase, which has its own plural forms.
        InterfaceText.line("importProgress.part", "\(number: done) of \(total)")
    }

    /// The library's books and the feeds beside them, as the library counts
    /// them wherever it counts its books (FR11): "743 books, 2 feeds", "1
    /// book, 1 feed". A feed's episodes and articles are never counted as
    /// books; their feed is counted instead. The feeds are left out where
    /// there are none ("743 books"), and the books where there are feeds and
    /// no books ("2 feeds"), so nothing is said of a count of nothing but
    /// "0 books" where there is neither. The screen and VoiceOver say the
    /// same words.
    package static func booksAndFeeds(books bookCount: Int, feeds feedCount: Int) -> String {
        listItems(books: bookCount, feeds: feedCount)
    }

    /// The books of a list and the episodes and articles it shows beside
    /// them, each by its own noun, then the feeds, as Recently Opened and
    /// the Reading List count them, which list feed items beside books
    /// (FR11): "2 books, 5 episodes", "1 book, 2 episodes, 1 article", "3
    /// episodes". Each count of nothing is left out, and "0 books" is said
    /// where there is nothing at all, as `booksAndFeeds(books:feeds:)`, which
    /// is this without feed items, says it. The screen and VoiceOver say the
    /// same words.
    package static func listItems(books bookCount: Int, episodes: Int = 0, articles: Int = 0, feeds feedCount: Int = 0) -> String {
        var parts: [String] = []
        if bookCount > 0 || episodes + articles + feedCount == 0 {
            parts.append(books(bookCount))
        }
        if episodes > 0 {
            parts.append(Self.episodes(episodes))
        }
        if articles > 0 {
            parts.append(Self.articles(articles))
        }
        if feedCount > 0 {
            parts.append(feeds(feedCount))
        }
        return joinedCounts(parts)
    }

    /// Counts joined as a short run of figures reads in the region's
    /// language, as a narrow list: "743 books, 2 feeds", "2 books, 5
    /// episodes, 1 article" in English, where a sentence's "and" would only
    /// slow VoiceOver and braille down. Each count is already localized.
    package static func joinedCounts(_ counts: [String]) -> String {
        counts.formatted(.list(type: .and, width: .narrow).locale(InterfaceLanguage.current.locale))
    }

    // MARK: - Lists

    /// `items` joined as a sentence lists them, "A", "A and B", "A, B, and C"
    /// in en_US, the same in what TextMouth shows and what VoiceOver speaks;
    /// empty for no items, which each caller words for itself. The region's
    /// list style decides the commas and the word for "and", so en_GB writes
    /// "A, B and C" and Spanish "A, B y C". `locale` is the region whose
    /// style is used, the user's own unless a test names another.
    package static func list(_ items: [String], locale: Locale = InterfaceLanguage.current.locale) -> String {
        items.formatted(.list(type: .and).locale(locale))
    }

    /// The most names `firstNames(_:)` gives before it counts the rest.
    package static let namesGivenAtMost = 5

    /// `names`, of files, in curly quotes, listed as `firstNames(_:)` lists
    /// them: "“a.avi” and “b.wmv”".
    package static func quotedNames(_ names: [String]) -> String {
        firstNames(names.map { "“\($0)”" })
    }

    /// `names` listed as a sentence lists them. A long list stays short to
    /// hear: after `namesGivenAtMost` names it ends with the count of the
    /// others, "and 2 more".
    package static func firstNames(_ names: [String]) -> String {
        let given = Array(names.prefix(namesGivenAtMost))
        guard names.count > given.count else { return list(given) }
        // Translators: Last item of a list of file names, counting the files not named. %lld is how many more there are.
        return list(given + [InterfaceText.line("common.countMore", "\(number: names.count - given.count) more")])
    }
}
