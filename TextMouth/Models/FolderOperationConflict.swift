import Foundation
import TextMouthBase
import TextMouthParsers

/// Why the library refused a folder edit. Every case carries the paths
/// involved, so the message can tell a VoiceOver user exactly which folders
/// collided and where, instead of the edit failing silently.
enum FolderOperationConflict: Error, Equatable {
    /// The name is empty, "." or "..", ends in ".tmb", or is reserved.
    case invalidName
    /// A folder path is not a safe relative library path.
    case invalidPath(String)
    /// The folder being edited is no longer in the library.
    case folderNotFound
    /// The destination is neither the library root nor an existing folder.
    case destinationNotFound(String)
    /// The edit would leave the folder exactly as it is.
    case unchanged
    /// The result would name the same directory as an existing folder.
    case nameInUse(proposedPath: String, existingPath: String)
    /// Two folders moving together would land on the same name in `parentPath`.
    case namesCollide(firstPath: String, secondPath: String, parentPath: String)
    /// The destination is the folder itself or one of its subfolders.
    case destinationInsideFolder(folderPath: String, destinationPath: String)
    /// The edit would nest `path` deeper than `BookFolder.maxDepth`.
    case tooDeep(String)
}

extension FolderOperationConflict: LocalizedError {
    var errorDescription: String? { message }

    /// A complete sentence that names the folders involved. Folder names are
    /// quoted and locations are spelled out ("Library Root" for the top
    /// level), matching the folder pickers.
    var message: String {
        switch self {
        case .invalidName:
            // Translators: Invalid folder name error. Quoted pieces are literal text.
            return InterfaceText.line("folderOperationConflict.invalidName", "A folder name can't be empty, \".\" or \"..\", end in \".tmb\", or be reserved by TextMouth.")
        case .invalidPath(let path):
            if path.isEmpty {
                // Translators: Folder edit error.
                return InterfaceText.line("folderOperationConflict.invalidPath.changed", "This folder has no stored name, so it cannot be changed safely.")
            }
            // Translators: Folder edit error. %@: folder location, quoted.
            return InterfaceText.line("folderOperationConflict.invalidPath.location", "\(Self.quoted(path)) is not a valid library folder location.")
        case .folderNotFound:
            if ThisDevice.isPhone { return FolderSettingsWording.folderGone }
            // Translators: Folder edit error.
            return InterfaceText.line("folderOperationConflict.folderNotFound", "The folder is no longer in the library. It may have been moved, renamed, or deleted in another window.")
        case .destinationNotFound(let path):
            // Translators: Folder move error. %@: destination location, quoted.
            return InterfaceText.line("folderOperationConflict.destinationNotFound", "The destination folder \(Self.quoted(path)) is no longer in the library.")
        case .unchanged:
            // Translators: Folder edit error.
            return InterfaceText.line("folderOperationConflict.unchanged", "The folder already has that name and location.")
        case .nameInUse(let proposedPath, let existingPath):
            // Translators: Folder name conflict error. %1$@: quoted folder name. %2$@: quoted parent location or library top level.
            let sentence = InterfaceText.line("folderOperationConflict.nameInUse.already", "A folder named \(Self.quoted(Self.name(of: existingPath))) already exists in \(Self.place(Self.parent(of: existingPath))).")
            // Explain refusals whose spellings differ, which would otherwise
            // look like two different names.
            guard !BookFolder.spellingsMatch(proposedPath, existingPath) else { return sentence }
            return SentenceWording.joined([
                sentence,
                // Translators: Second sentence of folder name conflict error (case/accent mismatch).
                InterfaceText.line("folderOperationConflict.nameInUse.capitalization", "Names that differ only in capitalization or accent encoding refer to the same folder on this disk."),
            ])
        case .namesCollide(let firstPath, let secondPath, let parentPath):
            // Translators: Folder move collision error. %1$@ and %2$@: quoted folder names. %3$@: quoted target location or library top level.
            return InterfaceText.line("folderOperationConflict.namesCollide", "The folders \(Self.quoted(Self.name(of: firstPath))) and \(Self.quoted(Self.name(of: secondPath))) can't both move into \(Self.place(parentPath)): their names mean the same folder on this disk.")
        case .destinationInsideFolder(let folderPath, let destinationPath):
            return SentenceWording.joined([
                // Translators: First sentence of move-into-self error. %@: folder location, quoted.
                InterfaceText.line("folderOperationConflict.chooseOutsideFolder", "Choose a destination outside \(Self.quoted(folderPath))."),
                // Translators: Second sentence of move-into-self error. %@: destination location, quoted.
                InterfaceText.line("folderOperationConflict.insideFolder", "\(Self.quoted(destinationPath)) is that folder or one of its subfolders."),
            ])
        case .tooDeep(let path):
            let depth = FolderSubtree.components(of: path).count
            // Translators: Folder nesting error. %1$@: quoted folder location. %2$lld: resulting depth. %3$lld: maximum levels.
            return InterfaceText.line("folderOperationConflict.tooDeep", "That would put \(Self.quoted(path)) \(number: depth) levels deep, but folders nest at most \(number: BookFolder.maxDepth) levels.")
        }
    }

    // MARK: - Formatting

    /// Wraps a name or path in straight double quotes.
    private static func quoted(_ text: String) -> String {
        "\"\(text)\""
    }

    /// The name the library's top level goes by in a folder picker and in
    /// these messages. Every place that names it reads this one.
    nonisolated static var libraryRootName: String {
        // Translators: Top-level library name in folder choices, messages, and Find Duplicate Books spoken label.
        InterfaceText.line("common.libraryRoot", "Library Root")
    }

    /// Names a folder location, spelling out the library root.
    private static func place(_ folderPath: String) -> String {
        folderPath.isEmpty ? libraryRootName : quoted(folderPath)
    }

    /// The last folder name in a library path.
    private static func name(of path: String) -> String {
        FolderSubtree.components(of: path).last ?? ""
    }

    /// The library path of the folder containing `path`.
    private static func parent(of path: String) -> String {
        FolderSubtree.path(from: Array(FolderSubtree.components(of: path).dropLast()))
    }
}
