import Foundation
import TextMouthBase

/// The package of a book another device has and this one has not fetched yet
/// (FR43, section 6 of the build plan): its bookInfo.json, made from the
/// row the merge gave it, and its `.storeCopy.json` pointer, which names the
/// store, the book's manifest, and which files are here. It holds no book
/// file, so every file-level check reads it as a book not downloaded: the
/// library lists it as In Cloud, and Download Now fetches it (`StoreBookStorage`).
///
/// This file makes and reads the placeholder; the fetch that fills it in
/// belongs to sync-store. Both platforms use it.
enum SyncPlaceholder {
    /// Why a placeholder could not be made.
    enum Failure: Error, Equatable {
        /// The row names a library folder path the library refuses.
        case invalidFolderPath
        /// The row's package name is not one the library manages.
        case invalidPackageName
    }

    /// Makes the package of `newBook` in the library directory and returns
    /// its row, ready to join the library: the package's name, the content
    /// file's place in it, and what the content describes (hash, format,
    /// date added, counts) filled in. Making it again, as after a crash,
    /// writes the same files over each other and changes nothing else.
    /// - Parameters:
    ///   - storeID: The sync folder's store, which the pointer names.
    ///   - libraryDirectory: Where the library's folders are; the data
    ///     directory's by default, a scratch folder in tests.
    /// - Throws: `Failure` for a name or folder the library refuses, or the
    ///   file system's error.
    static func makePackage(
        for newBook: SyncNewBook,
        storeID: UUID,
        libraryDirectory: URL = TextMouthPaths.libraryDir
    ) throws -> Book {
        var book = newBook.book
        let content = newBook.content
        book.dateAdded = content.dateAdded
        let package = try checkedPackage(for: &book, in: libraryDirectory)
        book.nameFile(in: package)
        book.takeFiles(of: content)
        try write(book, holding: content, storeID: storeID, at: package)
        return book
    }

    /// Check the folder before looking for a free name. Both kinds of
    /// placeholder must stay inside the library, even on a repeated merge.
    private static func checkedPackage(for book: inout Book, in libraryDirectory: URL) throws -> URL {
        guard BookFolder.isValidLibraryPath(book.folderPath) else { throw Failure.invalidFolderPath }
        if book.tmbDirectoryName.isEmpty { book.tmbDirectoryName = packageName(for: book, in: libraryDirectory) }
        guard FileImportService.isManagedPackageName(book.tmbDirectoryName) else { throw Failure.invalidPackageName }
        return packageDirectory(of: book, in: libraryDirectory)
    }

    /// Both packages need the same record before the pointer or web marker.
    private static func writeRecord(_ book: Book, at package: URL) throws {
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try book.saveBookInfoThrowing(inPackageAt: package)
    }

    /// Writes the placeholder of `book`, whose files are `content` in the store `storeID`, at `package`: the record of
    /// the row, and the pointer, which says that none of the files is here.
    static func write(_ book: Book, holding content: SyncContent, storeID: UUID, at package: URL) throws {
        try writeRecord(book, at: package)
        let pointer = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: book.id, manifest: content.manifest, uploaded: nil, files: []
        )
        try StoreFetch.write(pointer, in: package)
    }

    // MARK: A Book Fetched From Its Web Address (FR69)

    /// The name of the marker in the package of a book this device has yet to fetch from its web address
    /// (`makeWebPackage`). Its dot keeps it out of what a package's contents list, as the pointer's does.
    static let webMarkerName = ".webNotLoaded"

    /// Makes the package of `book`, a book another device reloads from the web on a schedule
    /// (`SyncApplication.webBooksToAdd`), or one whose package is gone (`LibraryViewModel.lookForWebBook(_:)`,
    /// B196), in the library directory, and returns its row, ready to join the library: its bookInfo.json, and a marker saying its file is still to be fetched from its
    /// address. It holds no pointer: the sync's store has no copy of it. The first fetch replaces the
    /// whole package (`LibraryViewModel.reloadFromWeb`). Making it again writes the same files.
    /// - Throws: `Failure` for a name or folder the library refuses, or the file system's error.
    static func makeWebPackage(for book: Book, libraryDirectory: URL = TextMouthPaths.libraryDir) throws -> Book {
        var book = book
        let package = try checkedPackage(for: &book, in: libraryDirectory)
        book.filePath = package.appendingPathComponent(defaultContentName).path
        try writeRecord(book, at: package)
        try SavedFile.write(Data(), to: package.appendingPathComponent(webMarkerName))
        return book
    }

    /// Whether the package at `package` is of a book this device has yet to fetch from its web address.
    static func awaitsWebLoad(_ package: URL) -> Bool {
        FileManager.default.fileExists(atPath: package.appendingPathComponent(webMarkerName).path)
    }

    /// Whether the files of the book at `package` are away: in the sync's store (`StoreFetch.isMissingFiles`), also
    /// when someone deleted them here outside TextMouth, or still to be fetched from the book's web address. Either
    /// way the book reads as not downloaded, and Download Now and the reader's download view bring it
    /// (`StoreBookStorage`).
    static func filesAreAway(_ package: URL) -> Bool {
        StoreFetch.isMissingFiles(package) || awaitsWebLoad(package)
    }

    /// The first of the book's own files at `package` that is still to be fetched here and isn't there, or nil when
    /// every one is (FR115). `contentFile`, the file the book's row names, stands for them all while the pointer lists
    /// none. It goes by what the package holds: a file put back by hand is here, though a download would still be due
    /// (`filesAreAway`).
    static func missingContent(at package: URL, contentFile: URL) -> URL? {
        let listed = StoreFetch.pointer(in: package)?.files
        guard listed != nil || awaitsWebLoad(package) else { return nil }
        let away = (listed ?? []).filter { $0.role == "content" && !$0.onThisDevice }
        return DatalessFiles.withoutDownloading {
            ([contentFile] + away.map { package.appendingPathComponent($0.path) })
                .first { !FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    /// The name for the package of `book`, which has none here: its usual one, unless a package of that name isn't its
    /// own any more (`isTaken`). A book that another device brings back then gets a package beside it. Its name counts
    /// the time added a second later for each such package, so a merge that is made again finds the same name.
    private static func packageName(for book: Book, in libraryDirectory: URL) -> String {
        DatalessFiles.withoutDownloading {
            var row = book
            var added = book.dateAdded
            repeat {
                row.tmbDirectoryName = TextMouthPaths.tmbName(title: book.title, author: book.author, dateAdded: added, bookID: book.id)
                added += 1
            } while isTaken(packageDirectory(of: row, in: libraryDirectory), from: book.id)
            return row.tmbDirectoryName
        }
    }

    /// Whether the package at `package`, which has the usual name of the book `id`, isn't that book's any more:
    /// - Remove from Library Only kept it. Its files are the listener's, and its marker would take the book out of the
    ///   library again at every launch.
    /// - Its record names another book, which shared the package and has it to itself since this one was removed (B328).
    ///   A placeholder's record and pointer would take the place of that book's. So they could where the record can't be
    ///   read.
    private static func isTaken(_ package: URL, from id: UUID) -> Bool {
        if RemovedFromLibraryMarker.retires(id, in: package) { return true }
        return MaintenanceFileAccess.hasItem(at: TextMouthPaths.bookInfoPath(in: package))
            && (try? StoredBookRecord.read(from: package))?.info.metadata.bookID != id
    }

    /// The name given to a content file when the row names none.
    static let defaultContentName = "book"

    /// Where `book`'s package is in the library at `libraryDirectory`.
    static func packageDirectory(of book: Book, in libraryDirectory: URL) -> URL {
        let folder = book.folderPath.isEmpty
            ? libraryDirectory
            : libraryDirectory.appendingPathComponent(book.folderPath, isDirectory: true)
        return folder.appendingPathComponent(book.tmbDirectoryName, isDirectory: true)
    }

    /// When the files of the book at `package` last arrived on this device: the date the pointer was last
    /// written, which a fetch does after each file it brings in and a backup does when a book's copy has
    /// uploaded (FR45). Nil when the package has no pointer, or it cannot be read.
    static func arrivedAt(_ package: URL) -> Date? {
        let pointer = package.appendingPathComponent(StorePointer.fileName)
        return DatalessFiles.withoutDownloading {
            try? pointer.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
    }

    /// Whether the package at `package` is a placeholder: it holds a pointer
    /// and the book's file is not on this device. A package with a pointer
    /// and its file is a fetched book, which keeps the pointer.
    static func isPlaceholder(package: URL, contentFile: URL) -> Bool {
        (StoreFetch.pointer(in: package) != nil || awaitsWebLoad(package)) && !FileManager.default.fileExists(atPath: contentFile.path)
    }
}

// MARK: - The Row of a Placeholder

extension Book {
    /// Names the book's file in `package`, its package on this device: by the name the row has, wherever it said the file
    /// was, or by `SyncPlaceholder.defaultContentName` for none. The fetch gives the row the file's name in the sync folder.
    mutating func nameFile(in package: URL) {
        let name = filePath.isEmpty ? "" : bookFileURL.lastPathComponent
        filePath = package.appendingPathComponent(name.isEmpty ? SyncPlaceholder.defaultContentName : name).path
    }

    /// Takes what `content`, the book's files as a sync has them, says of them: the format, the checksum, and the counts
    /// it gives. Another book of the library may have that checksum, as Keep Both allows: with its old file's, this one
    /// passed in Find Duplicate Books for a copy of a book that holds the old file, perhaps the last one (B218).
    ///
    /// Where a text turns into a recording or back, the voice, speed, and pitch go, which mean something else there, and so
    /// does a reading position without words, which counted the other's letters or time (B250). The merge that follows
    /// gives the row the other devices' (`SyncEngine.didTurn`).
    mutating func takeFiles(of content: SyncContent) {
        if format.isAudio != content.format.isAudio {
            localVoiceID = nil
            localWPM = nil
            localPitch = nil
            if readingPosition?.anchor == nil { readingPosition = nil }
        }
        // Book Settings fills only missing fields. Leave the editable publisher
        // and date to sync, but never pass off another edition's details as
        // this file's, including its ISBN in Find Duplicate Books.
        if format != content.format || content.md5Hash.isEmpty || md5Hash != content.md5Hash {
            if !fieldsEditedByHand.contains(.isbn) { epubISBN = nil }
            if !fieldsEditedByHand.contains(.language) { epubLanguage = nil }
            epubIdentifier = nil
            epubVersion = nil
        }
        format = content.format
        // An older device can send these same files without the original's checksum.
        if !format.isAudio || md5Hash != content.md5Hash || content.audioImportHash != nil {
            audioImportHash = format.isAudio ? content.audioImportHash : nil
        }
        if !content.md5Hash.isEmpty { md5Hash = content.md5Hash }
        totalWordCount = content.totalWordCount ?? totalWordCount
        audioDuration = content.audioDuration ?? audioDuration
    }
}
