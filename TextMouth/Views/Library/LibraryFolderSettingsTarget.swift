import Foundation
import TextMouthBase

/// Every word the Library toolbar's "Feed Settings", "Folder Settings", and
/// "Reading List Settings" button says and speaks (FR19), and the line said
/// when its shortcut is pressed where there is nothing to set. One place, so a
/// test pins each string: the listener hears them through VoiceOver and reads
/// them in braille.
enum LibraryFolderSettingsWording {

    /// The button's title in a feed's folder.
    static var feedButtonTitle: String {
        // Translators: Name of the sheet with a feed's information and its own settings, of the commands that open it, and of the Library toolbar button in the feed's folder; a sentence names the sheet by it too. Title case.
        InterfaceText.line("libraryFolderSettings.feedButtonTitle", "Feed Settings")
    }

    /// The button's title in a plain folder.
    static var folderButtonTitle: String {
        // Translators: Title of the Library toolbar button, in a plain folder, that opens the folder's settings.
        InterfaceText.line("common.folderSettings", "Folder Settings")
    }

    /// The button's title, and what VoiceOver calls it, in the Reading List;
    /// also the heading of the sheet it opens.
    static var readingListButtonTitle: String {
        // Translators: Title of the Library toolbar button, in the Reading List, that opens the list's settings, and the heading of the sheet it opens. Title case.
        InterfaceText.line("libraryFolderSettings.readingListButtonTitle", "Reading List Settings")
    }

    /// What VoiceOver calls the button in the folder of the feed `title`.
    static func feedLabel(title: String) -> String {
        // Translators: Spoken label of the Library toolbar button, in the folder of a feed, that opens the feed's settings. %@ is the feed's title.
        InterfaceText.line("libraryFolderSettings.feedLabel", "Feed settings for \(title)")
    }

    /// What VoiceOver calls the button in the plain folder `name`.
    static func folderLabel(name: String) -> String {
        // Translators: Spoken label of the Library toolbar button, in a plain folder, that opens the folder's settings. %@ is the folder's name.
        InterfaceText.line("libraryFolderSettings.folderLabel", "Folder settings for \(name)")
    }

    /// The phone can now use the Mac's hint for podcasts. Keep the
    /// shorter hint where the list says articles or items, or where
    /// search results have replaced the list and its heading.
    static func feedHint(for noun: FeedWording.ItemNoun?) -> String {
        guard noun == .episode else {
            // Translators: Hint of the Feed Settings button on the iPhone's Library screen, in the folder of a feed, that opens the feed's settings.
            return InterfaceText.line("libraryFolderSettings.feedHintPhone", "Opens the feed's settings: where its downloads go, and what it lists and downloads")
        }
        // Translators: Hint of the Library toolbar button, in the folder of a feed, that opens the feed's settings.
        return InterfaceText.line("libraryFolderSettings.feedHint", "Opens the feed's settings: where its downloads go, what it lists and downloads, and what happens when an episode ends")
    }

    /// What VoiceOver says the button does, in a plain folder.
    static var folderHint: String {
        // Translators: Hint of the Library toolbar button, in a plain folder, that opens the folder's settings.
        InterfaceText.line("libraryFolderSettings.folderHint", "Opens the folder's settings: what it holds, and what happens when one of its books ends")
    }

    /// What VoiceOver says the button does, in the Reading List.
    static var readingListHint: String {
        // Translators: Hint of the Library toolbar button, in the Reading List, that opens the list's settings.
        InterfaceText.line("libraryFolderSettings.readingListHint", "Opens the Reading List's settings: the voice, speed, and pitch of the books opened from it")
    }

    /// The symbol every one of the buttons draws.
    static let systemImage = "slider.horizontal.3"

    /// Said when the Folder or Feed Settings shortcut is pressed where the
    /// window shows no folder: the top level, or a category but Folders and
    /// the Reading List.
    static var nothingToOpen: String {
        // Translators: VoiceOver announcement when the Folder Settings shortcut is pressed where the window shows no folder, at the top level or in a view other than Folders.
        InterfaceText.line("libraryFolderSettings.nothingToOpen", "Open a folder first to see its settings")
    }
}

/// What the Library toolbar's settings button opens (FR19): the settings of
/// the folder the window shows. A feed's folder opens the feed's Feed Settings
/// sheet, as Command-I on its row does; a plain folder opens the Folder
/// Settings sheet, and the Reading List its own settings (FR23). Nothing opens
/// at the library's top level, nor in the other categories, which show no one
/// folder.
enum LibraryFolderSettingsTarget: Equatable {
    /// The folder of the feed `feedID`, whose title is `title`.
    case feed(feedID: UUID, title: String)
    /// The plain folder `folderID`, named `name`.
    case folder(folderID: UUID, name: String)
    /// The Reading List.
    case readingList

    /// The target for a window showing `folderPath` of `category`, or nil
    /// when it shows no folder. `feedID` finds the feed whose downloads go
    /// to a folder, and `feedTitle` a feed's title; a feed whose record is
    /// gone falls back to its folder's name.
    static func of(
        category: LibraryCategory,
        folderPath: String,
        folders: [BookFolder],
        feedID: (UUID) -> UUID?,
        feedTitle: (UUID) -> String?
    ) -> LibraryFolderSettingsTarget? {
        if category == .readingList { return .readingList }
        // Only the Folders category shows a folder, and the top level, the
        // empty path, is no folder.
        guard category == .folders, !folderPath.isEmpty,
              let folder = folders.first(where: { $0.fullPath == folderPath }) else {
            return nil
        }
        guard let feed = feedID(folder.id) else {
            return .folder(folderID: folder.id, name: folder.name)
        }
        return .feed(feedID: feed, title: feedTitle(feed) ?? folder.name)
    }

    /// Opens the settings `target` names, by the one path the toolbar's
    /// button and the Folder or Feed Settings command share: a feed's goes
    /// through `showFeedInfo`, a plain folder's through `showFolderSettings`,
    /// the Reading List's through `showReadingListSettings`, and with no
    /// target (no folder is shown) `announce` says so.
    static func open(
        _ target: LibraryFolderSettingsTarget?,
        showFeedInfo: (UUID) -> Void,
        showFolderSettings: (UUID) -> Void,
        showReadingListSettings: () -> Void,
        announce: (String) -> Void
    ) {
        switch target {
        case .feed(let feedID, _): showFeedInfo(feedID)
        case .folder(let folderID, _): showFolderSettings(folderID)
        case .readingList: showReadingListSettings()
        case nil: announce(LibraryFolderSettingsWording.nothingToOpen)
        }
    }

    /// The button's title.
    var buttonTitle: String {
        switch self {
        case .feed: return LibraryFolderSettingsWording.feedButtonTitle
        case .folder: return LibraryFolderSettingsWording.folderButtonTitle
        case .readingList: return LibraryFolderSettingsWording.readingListButtonTitle
        }
    }

    /// What VoiceOver calls the button.
    var accessibilityLabel: String {
        switch self {
        case .feed(_, let title): return LibraryFolderSettingsWording.feedLabel(title: title)
        case .folder(_, let name): return LibraryFolderSettingsWording.folderLabel(name: name)
        case .readingList: return LibraryFolderSettingsWording.readingListButtonTitle
        }
    }

    /// The Mac toolbar's usual hint.
    var accessibilityHint: String { accessibilityHint(for: .episode) }

    /// The phone supplies the noun from its listing without recounting items.
    func accessibilityHint(for noun: FeedWording.ItemNoun?) -> String {
        switch self {
        case .feed: return LibraryFolderSettingsWording.feedHint(for: noun)
        case .folder: return LibraryFolderSettingsWording.folderHint
        case .readingList: return LibraryFolderSettingsWording.readingListHint
        }
    }

    /// The symbol the button draws.
    var systemImage: String { LibraryFolderSettingsWording.systemImage }
}
