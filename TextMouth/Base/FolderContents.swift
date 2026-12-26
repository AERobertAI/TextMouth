import Foundation

/// What the file system says of an item without reading its content: whether it
/// is a folder, whether it is an RTFD, and which regular files a folder holds.
/// A file's stamp (`FileStamp`) and an import's checksum
/// (`ContentChecksum.contentChecksum(of:format:)`) ask the same questions, so
/// they ask them here, below both (FR76); `FileImportService` passes its own
/// calls on to these.
package enum FolderContents {
    /// Whether the item at `url` is a folder (a package such as an .rtfd
    /// included).
    package static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Whether the item at `url` is an RTFD: a folder named .rtfd, the one
    /// kind of folder, besides a folder of audio tracks, that a book's
    /// content can be. A plain file with that name is not (it is read and
    /// measured as a file), and no other folder is.
    package static func isRTFDFolder(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "rtfd" && isFolder(url)
    }

    /// The paths, inside `folder`, of the regular files anywhere in it, by
    /// their relative paths. A symbolic link is never followed (the
    /// enumerator reports it as a link, which is not a regular file), and a
    /// hidden file or folder (a Finder's .DS_Store) is passed over, so
    /// browsing a folder in Finder never changes its checksum. An RTFD's
    /// stamp (`FileStamp`) measures exactly the files its checksum reads.
    ///
    /// - Parameter keepsHidden: whether a hidden file at the relative path
    ///   it is given belongs to the book all the same; none does by default.
    ///   An unpacked Office Open XML book's `_rels/.rels` is hidden by its
    ///   name and is the part that names the book's main part
    ///   (`PublicationFolder.keepsHidden(_:)`).
    package static func regularFilePaths(in folder: URL, keepsHidden: (String) -> Bool = { _ in false }) -> [String] {
        guard let walk = FileManager.default.enumerator(atPath: folder.path) else { return [] }
        var paths: [String] = []
        while let path = walk.nextObject() as? String {
            if (path as NSString).lastPathComponent.hasPrefix("."), !keepsHidden(path) {
                walk.skipDescendants()
                continue
            }
            if (walk.fileAttributes?[.type] as? FileAttributeType) == .typeRegular {
                paths.append(path)
            }
        }
        return paths
    }

    /// `regularFilePaths(in:)`, or an error where a folder inside can't be
    /// listed. That one passes over such a folder without a word, and an
    /// audiobook whose second disc can't be read now would be the same as one
    /// that never had it (B254).
    package static func allRegularFilePaths(in folder: URL) throws -> [String] {
        _ = try FileManager.default.subpathsOfDirectory(atPath: folder.path)
        return regularFilePaths(in: folder)
    }

    // MARK: - Removing an empty folder

    /// Removes the folder at `folder` if it is certainly empty (B253).
    ///
    /// rmdir(2) looks and removes in one step, so nothing can come in between, and it refuses everything else: a
    /// folder that holds any item, a hidden one too, a file, and a link. Listing the folder first and then removing it
    /// with `FileManager.removeItem`, which deletes whatever is inside, could take books with it: a listing that fails
    /// looks like an empty one, and a file may come after it. A folder that is only in the cloud stays, since this
    /// device doesn't know what it holds.
    /// - Returns: Whether the folder went.
    @discardableResult
    package static func removeIfEmpty(_ folder: URL) -> Bool {
        guard !DatalessFiles.isDataless(folder) else { return false }
        return DatalessFiles.withoutDownloading { rmdir(folder.path) == 0 }
    }
}
