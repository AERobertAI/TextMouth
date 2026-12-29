import Foundation
import TextMouthBase

/// Every word the listening options' controls say and speak (FR19): the
/// three controls of a feed's Feed Settings and of a folder's settings sheet,
/// their choices, and their hints. One place, so the two sheets say the
/// same thing and a test pins each string, since the listener hears them
/// through VoiceOver and reads them in braille.
///
/// Each sentence is written whole for each noun (FR34), since the article
/// before a noun ("an episode", "a book"), its plural, and its owner differ
/// by language, and no sentence is built from pieces.
enum ListeningOptionsWording {

    // MARK: Nouns

    /// What the items that follow one another are called: a feed's episodes,
    /// articles, or items, or a plain folder's books.
    enum Noun: Hashable, Sendable {
        case episode
        case article
        case item
        case book

        /// The noun for a feed whose items are called `feedNoun`
        /// (`FeedWording.ItemNoun`).
        init(_ feedNoun: FeedWording.ItemNoun) {
            switch feedNoun {
            case .episode: self = .episode
            case .article: self = .article
            case .item: self = .item
            }
        }
    }

    // MARK: When an Item Ends

    /// The label of the choice of what happens when an item ends: "When an
    /// episode ends", "When a book ends".
    static func continuationLabel(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Label of podcast feed Feed Settings pop-up for when an episode ends.
            return InterfaceText.line("listeningOptions.continuationLabel.episode", "When an episode ends")
        case .article:
            // Translators: Label of news feed Feed Settings pop-up for when an article ends.
            return InterfaceText.line("listeningOptions.continuationLabel.article", "When an article ends")
        case .item:
            // Translators: Label of Feed Settings pop-up for when a feed item ends.
            return InterfaceText.line("listeningOptions.continuationLabel.item", "When an item ends")
        case .book:
            // Translators: Pop-up label in Reading List options bar and Folder Settings.
            return InterfaceText.line("common.whenABookEnds", "When a book ends")
        }
    }

    /// The name of one choice of what happens when an item ends. The choice
    /// of nil is "Use the global setting", which names the global
    /// setting's own value in parentheses, since the choice means whatever
    /// that is: "Use the global setting (Continue to Next Book)".
    static func continuationTitle(
        _ choice: ReadingList.Continuation?,
        noun: Noun,
        global: EndOfBookBehavior
    ) -> String {
        switch choice {
        case nil:
            // Translators: Pop-up choice or checkbox following global setting (Feed/Folder/Reading List/Audio Info). %@: global value.
            return InterfaceText.line("common.useTheGlobalSettingValue", "Use the global setting (\(global.title))")
        case .playBookBelow: return playBelow(noun)
        case .playBookAbove: return playAbove(noun)
        case .stop:
            return CommonWording.stop
        }
    }

    /// The choice that plays the item below the finished one.
    private static func playBelow(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Pop-up choice for when a podcast episode ends: play the one below in list.
            return InterfaceText.line("listeningOptions.playBelow.episode", "Play the episode below")
        case .article:
            // Translators: Pop-up choice for when a news article ends: play the one below in list.
            return InterfaceText.line("listeningOptions.playBelow.article", "Play the article below")
        case .item:
            // Translators: Pop-up choice for when a feed item ends: play the one below in list.
            return InterfaceText.line("listeningOptions.playBelow.item", "Play the item below")
        case .book:
            // Translators: When a book ends pop-up choice (Reading List and folder): play next book in list/folder.
            return InterfaceText.line("common.playTheBookBelow", "Play the book below")
        }
    }

    /// The choice that plays the item above the finished one.
    private static func playAbove(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Pop-up choice for when a podcast episode ends: play the one above in list.
            return InterfaceText.line("listeningOptions.playAbove.episode", "Play the episode above")
        case .article:
            // Translators: Pop-up choice for when a news article ends: play the one above in list.
            return InterfaceText.line("listeningOptions.playAbove.article", "Play the article above")
        case .item:
            // Translators: Pop-up choice for when a feed item ends: play the one above in list.
            return InterfaceText.line("listeningOptions.playAbove.item", "Play the item above")
        case .book:
            // Translators: When a book ends pop-up choice (Reading List and folder): play previous book in list/folder.
            return InterfaceText.line("common.playTheBookAbove", "Play the book above")
        }
    }

    /// The hint of the choice of what happens when an item ends.
    static func continuationHint(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Hint of podcast feed Feed Settings pop-up for when an episode ends.
            return InterfaceText.line("listeningOptions.continuationHint.episode", "Chooses what happens when one of this feed's episodes ends")
        case .article:
            // Translators: Hint of news feed Feed Settings pop-up for when an article ends.
            return InterfaceText.line("listeningOptions.continuationHint.article", "Chooses what happens when one of this feed's articles ends")
        case .item:
            // Translators: Hint of Feed Settings pop-up for when a feed item ends.
            return InterfaceText.line("listeningOptions.continuationHint.item", "Chooses what happens when one of this feed's items ends")
        case .book:
            // Translators: Hint of folder settings pop-up for when a book ends.
            return InterfaceText.line("listeningOptions.continuationHint.book", "Chooses what happens when one of this folder's books ends")
        }
    }

    // MARK: Skipping Finished Items

    /// The label of the switch that passes over finished items: "Skip
    /// finished episodes".
    static func skipFinishedLabel(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Switch label in podcast Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedLabel.episode", "Skip finished episodes")
        case .article:
            // Translators: Switch label in news feed Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedLabel.article", "Skip finished articles")
        case .item:
            // Translators: Switch label in Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedLabel.item", "Skip finished items")
        case .book:
            // Translators: Checkbox in Reading List options and switch in Folder Settings.
            return InterfaceText.line("common.skipFinishedBooks", "Skip finished books")
        }
    }

    /// The hint of the switch that passes over finished items.
    static func skipFinishedHint(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Hint of Skip finished episodes switch in podcast Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedHint.episode", "Applies when listening goes on to another episode")
        case .article:
            // Translators: Hint of Skip finished articles switch in news feed Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedHint.article", "Applies when listening goes on to another article")
        case .item:
            // Translators: Hint of Skip finished items switch in Feed Settings.
            return InterfaceText.line("listeningOptions.skipFinishedHint.item", "Applies when listening goes on to another item")
        case .book:
            // Translators: Hint of Skip finished books switch in folder settings.
            return InterfaceText.line("listeningOptions.skipFinishedHint.book", "Applies when listening goes on to another book")
        }
    }

    // MARK: Downloading the Next Item

    /// The label of the switch that downloads the next item before the
    /// playing one ends: "Download the next episode before this one ends".
    static func predownloadLabel(_ noun: Noun) -> String {
        switch noun {
        case .episode:
            // Translators: Switch label in podcast Feed Settings.
            return InterfaceText.line("listeningOptions.predownloadLabel.episode", "Download the next episode before this one ends")
        case .article:
            // Translators: Switch label in news feed Feed Settings.
            return InterfaceText.line("listeningOptions.predownloadLabel.article", "Download the next article before this one ends")
        case .item:
            // Translators: Switch label in Feed Settings.
            return InterfaceText.line("listeningOptions.predownloadLabel.item", "Download the next item before this one ends")
        case .book:
            // Translators: Switch label for predownloading next book (unused in folder settings today).
            return InterfaceText.line("listeningOptions.predownloadLabel.book", "Download the next book before this one ends")
        }
    }

    /// The hint of the switch that downloads the next item. While listening
    /// does not go on from one item to another, the switch can do nothing,
    /// and the hint says when it is available instead of what it does: word
    /// for word the sentence of the Open the next book in pop-up button
    /// beside it (`NextBookWindowWording.unavailableHint`), so the two read
    /// alike and share one translation.
    /// Only the enabled hint names the device. A folder offers no download.
    static func predownloadHint(_ noun: Noun, enabled: Bool, isPhone: Bool = ThisDevice.isPhone) -> String {
        guard enabled else { return NextBookWindowWording.unavailableHint(noun) }
        // The lead time in whole minutes: a count inside the sentence.
        let lead = Int(ListeningOptions.predownloadLeadTime / 60)
        switch noun {
        case .episode:
            if isPhone {
                // Translators: Hint of predownload switch in iPhone Feed Settings. %lld: minutes left.
                return InterfaceText.line("listeningOptions.predownloadHint.episodePhone", "When \(number: lead) minutes or less are left, downloads the next episode if it is not on this iPhone yet")
            }
            // Translators: Hint of predownload switch in podcast Feed Settings. %lld: minutes left.
            return InterfaceText.line("listeningOptions.predownloadHint.episode", "When \(number: lead) minutes or less are left, downloads the next episode if it is not on this Mac yet")
        case .article:
            if isPhone {
                // Translators: Hint of predownload switch in iPhone Feed Settings. %lld: minutes left.
                return InterfaceText.line("listeningOptions.predownloadHint.articlePhone", "When \(number: lead) minutes or less are left, downloads the next article if it is not on this iPhone yet")
            }
            // Translators: Hint of predownload switch in news feed Feed Settings. %lld: minutes left.
            return InterfaceText.line("listeningOptions.predownloadHint.article", "When \(number: lead) minutes or less are left, downloads the next article if it is not on this Mac yet")
        case .item:
            if isPhone {
                // Translators: Hint of predownload switch in iPhone Feed Settings. %lld: minutes left.
                return InterfaceText.line("listeningOptions.predownloadHint.itemPhone", "When \(number: lead) minutes or less are left, downloads the next item if it is not on this iPhone yet")
            }
            // Translators: Hint of predownload switch in Feed Settings. %lld: minutes left.
            return InterfaceText.line("listeningOptions.predownloadHint.item", "When \(number: lead) minutes or less are left, downloads the next item if it is not on this Mac yet")
        case .book:
            // Translators: Hint of book predownload switch (unused in folder settings today). %lld: minutes left.
            return InterfaceText.line("listeningOptions.predownloadHint.book", "When \(number: lead) minutes or less are left, downloads the next book if it is not on this Mac yet")
        }
    }
}
