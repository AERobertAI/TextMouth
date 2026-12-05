import Foundation

// MARK: - Walking Folders

extension FileManager.DirectoryEnumerator {
    /// Finder's metadata folder, which it adds to the archives it makes.
    package static let finderMetadataFolderName = "__MACOSX"

    /// Skips the contents of `item`, the item this enumerator returned last,
    /// when it is Finder's metadata folder, and says whether it did.
    ///
    /// Only a folder is skipped. `skipDescendants()` is for the folder just
    /// returned, but on a file or a symbolic link it skips the contents of
    /// the next folder listed beside it (found on this Mac with a link
    /// listed before "Disc 2": the folder was listed, its tracks never
    /// were), so a walk that calls it for anything else loses the books or
    /// tracks beneath that folder.
    ///
    /// - Parameters:
    ///   - item: The item just returned.
    ///   - isDirectory: Whether it is a folder, as its resource values say;
    ///     nil (not known) counts as not a folder.
    @discardableResult
    package func skipFinderMetadataFolder(_ item: URL, isDirectory: Bool?) -> Bool {
        guard isDirectory == true, item.lastPathComponent == Self.finderMetadataFolderName else { return false }
        skipDescendants()
        return true
    }
}
