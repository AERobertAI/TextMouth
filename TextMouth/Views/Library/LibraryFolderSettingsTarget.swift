import Foundation
import TextMouthBase

/// Every word the Library toolbar's "Feed Settings" and "Folder Settings"
/// button says and speaks (FR19), and the line said when its shortcut is
/// pressed where no folder is shown. One place, so a test pins each string:
/// the listener hears them through VoiceOver and reads them in braille.
enum LibraryFolderSettingsWording {

    /// The button's title in a feed's folder.
    static var feedButtonTitle: String {
        // Translators: Title of the Library toolbar button, in the folder of a feed, that opens the feed's settings.
        InterfaceText.line("libraryFolderSettings.feedButtonTitle", "Feed Settings")
    }

    /// The button's title in a plain folder.
    static var folderButtonTitle: String {
        // Translators: Title of the Library toolbar button, in a plain folder, that opens the folder's settings.
        InterfaceText.line("common.folderSettings", "Folder Settings")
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

    /// The symbol both buttons draw.
    static let systemImage = "slider.horizontal.3"

    /// Said when the Folder or Feed Settings shortcut is pressed where the
    /// window shows no folder: the top level, or a category but Folders.
    static var nothingToOpen: String {
        // Translators: VoiceOver announcement when the Folder Settings shortcut is pressed where the window shows no folder, at the top level or in a view other than Folders.
        InterfaceText.line("libraryFolderSettings.nothingToOpen", "Open a folder first to see its settings")
    }
}

/// What the Library toolbar's settings button opens (FR19): the settings of
/// the folder the window shows. A feed's folder opens the feed's Feed Info
/// sheet, as Command-I on its row does; a plain folder opens the Folder
/// Settings sheet. Nothing opens at the library's top level, nor in any
/// category but Folders, which show no one folder.
enum LibraryFolderSettingsTarget: Equatable {
    /// The folder of the feed `feedID`, whose title is `title`.
    case feed(feedID: UUID, title: String)
    /// The plain folder `folderID`, named `name`.
    case folder(folderID: UUID, name: String)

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
    /// and with no target (no folder is shown) `announce` says so.
    static func open(
        _ target: LibraryFolderSettingsTarget?,
        showFeedInfo: (UUID) -> Void,
        showFolderSettings: (UUID) -> Void,
        announce: (String) -> Void
    ) {
        switch target {
        case .feed(let feedID, _): showFeedInfo(feedID)
        case .folder(let folderID, _): showFolderSettings(folderID)
        case nil: announce(LibraryFolderSettingsWording.nothingToOpen)
        }
    }

    /// The button's title.
    var buttonTitle: String {
        switch self {
        case .feed: return LibraryFolderSettingsWording.feedButtonTitle
        case .folder: return LibraryFolderSettingsWording.folderButtonTitle
        }
    }

    /// What VoiceOver calls the button.
    var accessibilityLabel: String {
        switch self {
        case .feed(_, let title): return LibraryFolderSettingsWording.feedLabel(title: title)
        case .folder(_, let name): return LibraryFolderSettingsWording.folderLabel(name: name)
        }
    }

    /// The Mac toolbar's usual hint.
    var accessibilityHint: String { accessibilityHint(for: .episode) }

    /// The phone supplies the noun from its listing without recounting items.
    func accessibilityHint(for noun: FeedWording.ItemNoun?) -> String {
        switch self {
        case .feed: return LibraryFolderSettingsWording.feedHint(for: noun)
        case .folder: return LibraryFolderSettingsWording.folderHint
        }
    }

    /// The symbol the button draws.
    var systemImage: String { LibraryFolderSettingsWording.systemImage }
}
