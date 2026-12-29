import SwiftUI

/// A folder sheet the Library presents: each one of Slice 2b's
/// `PhoneFolderSheet` initializers, over the library and what it acts on.
enum PhoneLibraryFolderSheet: Hashable {
    /// New Folder, inside the folder at this path ("" is the top).
    case newFolder(parentPath: String)
    /// A plain folder's listening options and facts.
    case settings(UUID)
    /// Rename Folder... of this folder.
    case rename(BookFolder)
    /// Move Folder... of this folder.
    case move(BookFolder)
    /// Delete Folder... of this folder.
    case delete(BookFolder)
    /// Move to Folder... of the book with this ID.
    case moveBook(UUID)
}

/// A sheet a Library screen presents.
enum PhoneLibrarySheet: Identifiable {
    /// Library view's choices.
    case libraryView(LibraryViewDefinitionList)
    /// Sort's choices.
    case sort(PhoneLibraryChoices.SortOffer)
    /// The Reading List's options (FR88).
    case readingListOptions
    /// The local list of books still recoverable on this phone.
    case recentlyDeleted
    /// Book Settings of the book with this ID.
    case bookInfo(UUID)
    /// Hold the choice made in the row even when the library changes.
    case setPassword(BookPasswordRequest)
    /// One of the folder sheets.
    case folder(PhoneLibraryFolderSheet)
    /// Edit Mode keeps the original request while sync changes the list.
    case moveSelection(PhoneFolderSheetModel)
    /// The Export sheet of the book with this ID.
    case export(UUID)
    /// Keep the folder's identity and the books chosen at the press.
    case exportFolder(LibraryFolderExport)
    /// Keep the named books even when the list changes under Export.
    case exportSelection([Book])

    /// One sheet at a time, told apart by what it is for.
    var id: String {
        switch self {
        case .moveSelection: "moveSelection"
        case .exportSelection: "exportSelection"
        case .libraryView: "libraryView"
        case .sort: "sort"
        case .readingListOptions: "readingListOptions"
        case .recentlyDeleted: "recentlyDeleted"
        case .bookInfo(let bookID): "bookInfo-\(bookID.uuidString)"
        case .setPassword(let request): "setPassword-\(request.id.uuidString)"
        case .folder(let sheet): "folder-\(sheet.hashValue)"
        case .export(let bookID): "export-\(bookID.uuidString)"
        case .exportFolder(let selection): "exportFolder-\(selection.offer.id.uuidString)"
        }
    }
}
