import Foundation

extension URL {
    /// Whether the path leads to a folder, following symbolic links. To
    /// test a directory entry itself, use `FolderContents.isFolder(_:)`.
    package nonisolated var isFolder: Bool { FolderContents.exists(atPath: path, asFolder: true) }

    /// Whether the path leads to an existing item other than a folder.
    /// This follows links and does not require a regular file.
    package nonisolated var isExistingFile: Bool { FolderContents.exists(atPath: path, asFolder: false) }
}

/// What the file system says of an item without reading its content: whether it
/// is a folder, whether it is an RTFD, and which regular files a folder holds.
/// A file's stamp (`FileStamp`) and an import's checksum
/// (`ContentChecksum.contentChecksum(of:format:)`) ask the same questions, so
/// they ask them here, below both (FR76); `FileImportService` passes its own
/// calls on to these.
package enum FolderContents {
    /// Follows links for `URL.isFolder` and `URL.isExistingFile`. An empty
    /// path stays empty, and a missing item or dangling link matches neither.
    package nonisolated static func exists(atPath path: String, asFolder expected: Bool) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue == expected
    }

    /// Whether the item at `url` is a folder (a package such as an .rtfd
    /// included), without following a symbolic link at that name.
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

    /// `regularFilePaths(in:keepsHidden:)`, or an error where `folder` or a
    /// visible folder inside it can't be listed. `regularFilePaths` passes
    /// over such a folder without a word, so an audiobook whose second disc
    /// can't be read now would match one that never had it (B254), and an
    /// unpacked book would be imported short (B341). A hidden folder that
    /// `keepsHidden` passes over, such as a USB stick's `.Trashes`, is never
    /// opened (FU39). A caller with limits can check each regular file
    /// against the attributes already read and stop the walk early.
    package static func allRegularFilePaths(
        in folder: URL, keepsHidden: (String) -> Bool = { _ in false },
        checkingFile: ([FileAttributeKey: Any]) throws -> Void = { _ in }
    ) throws -> [String] {
        var paths: [String] = []
        var pending: [(url: URL, prefix: String)] = [(folder, "")]
        while let current = pending.popLast() {
            let names = try FileManager.default.contentsOfDirectory(atPath: current.url.path)
            for name in names {
                let relative = current.prefix.isEmpty ? name : "\(current.prefix)/\(name)"
                if name.hasPrefix("."), !keepsHidden(relative) { continue }
                let child = current.url.appendingPathComponent(name)
                let attributes = try FileManager.default.attributesOfItem(atPath: child.path)
                let type = attributes[.type] as? FileAttributeType
                if type == .typeRegular {
                    try checkingFile(attributes)
                    paths.append(relative)
                } else if type == .typeDirectory {
                    pending.append((child, relative))
                }
            }
        }
        return paths
    }

    // MARK: - Backups

    /// Keeps the folder at `folder` out of Time Machine's and iCloud's backups, with all that is ever made inside it.
    package static func excludeFromBackup(_ folder: URL) throws {
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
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
