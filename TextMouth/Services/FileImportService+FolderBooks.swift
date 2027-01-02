import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - A Folder of Books (FR79)

extension FileImportService {

    /// The folder that supplied this batch. A file provider can move it
    /// between any two books and put another folder at the same path.
    struct FolderSource: Sendable {
        let url: URL
        let identity: FileIdentity

        /// The listing still belongs to the folder at this name.
        var isCurrent: Bool { FileIdentity(of: url) == identity }
    }

    /// What a chosen folder holds, when it is not itself one book.
    struct FolderBooks {
        let source: FolderSource
        /// The books kept as folders: unpacked books, DAISY and BARD books,
        /// a loose book's folder, and folders of tracks.
        var unpacked: [URL] = []
        /// The single files TextMouth reads, among them what the Finder
        /// shows as one file (RTFD, iWork, a TextMouth package, a mailbox).
        var singles: [URL] = []
        /// The archives, each imported by itself after the others.
        var archives: [URL] = []
        /// The loose books among `unpacked`, by their folder, each limited
        /// to its own files.
        var loose: [URL: PublicationFolder] = [:]
        /// The books that can't be imported, and why.
        var failures: [ZipImportFailure] = []
        /// The files that are no book, a companion possibly among them.
        var nonBookFiles = NonBookFiles()
        var extras: [URL] = []

        /// How many single files and archives there are to ask about. A
        /// caption beside its audio, and a later volume, are not counted.
        var singleFileCount: Int {
            let later = RARVolumeNames.laterVolumes(amongFiles: archives).values.reduce(0) { $0 + $1.count }
            return TranscriptPairing.bookSources(singles).books.count + archives.count - later
        }

        /// The batch to import: the unpacked books, and with
        /// `includingSingles` the single files too.
        func batch(includingSingles: Bool) -> ImportCandidates {
            var batch = ImportCandidates()
            batch.books = unpacked + (includingSingles ? singles : [])
            batch.failures = failures
            batch.nonBookFiles = nonBookFiles
            FileImportService.settle(&batch, extras: extras)
            return batch
        }
    }

    /// What Import Folder looks through `folder` for; nil when the folder is
    /// imported as it always was (one book, a folder of tracks or refused as
    /// holding no book). Every subfolder is treated as if it had been chosen
    /// alone. A symbolic link is never followed, a hidden item or a Finder
    /// package (an app, a photo library) is never entered, and no file is
    /// read but the marker files that tell what a folder is.
    /// - Parameter looking: told when the folder is about to be looked through.
    /// - Throws: `ImportCancelled`, or the error listing a folder.
    static func folderBooks(in chosen: URL, looking: () -> Void = {}) throws -> FolderBooks? {
        let folder = resolvingLinkedFolder(chosen)
        // A document that is a folder, and a mailbox, are one book each.
        guard FolderContents.isFolder(folder), !isOneDocument(folder), EmailMailbox.exportedFile(in: folder) == nil,
              !BardBraillePackage.isPackage(at: folder) else { return nil }
        guard let identity = FileIdentity(of: folder) else { throw CocoaError(.fileReadNoSuchFile) }
        var found = FolderBooks(source: FolderSource(url: folder, identity: identity))
        if let publication = PublicationFolder.detect(at: folder) {
            guard let loose = PublicationIndexFile.looseBook(publication, at: folder) else { return nil }
            looking()
            try add(loose, at: folder, prefix: "", taken: [], to: &found)
            return found
        }
        let entries = DAISYParser.bookEntryPoints(in: folder)
        // Several package files at the top keep their own route.
        guard entries.count <= 1 else { return nil }
        if entries.count == 1 {
            // A DAISY book is that one book, unless it can't be copied alone.
            guard try wouldCopyOtherBooks(folder) else { return nil }
            refuseLooseBook(in: folder, &found)
            return found
        }
        looking()
        let holdsBooks = holdsBookBeneath(folder, where: isBookFolder)
        // A cancelled look is no answer.
        try ImportCancellation.throwIfCancelled()
        guard holdsBooks else { return nil }
        if isFolderOfTracks(folder) {
            try addTracks(folder, prefix: "", taken: [], to: &found)
        } else {
            try gather(folder, prefix: "", taken: [], into: &found)
        }
        // With no book and no refusal (the only book is out of reach, say),
        // the folder is as one that holds none.
        return found.unpacked.isEmpty && found.failures.isEmpty ? nil : found
    }

    /// What the books of a folder came to, in the app or for a command in Terminal (FR132).
    struct FolderImport {
        /// The folder they came from.
        let source: FolderSource
        /// The batch; nil for a folder of archives alone, which has none to sum up.
        let result: ZipImportResult?
        /// The folder's archives, each still to be imported by itself.
        let archives: [URL]
    }

    /// Looks through the folder `url` for books of their own, asks about its
    /// single files when it has any, and imports them as a batch.
    /// - Parameters:
    ///   - looking: told when the folder is about to be looked through.
    ///   - choice: what to import of a folder with so many unpacked books and
    ///     single files; nil when the listener cancels.
    ///   - existingBooks: the checksums and IDs of the books the library
    ///     holds, asked for once the books of the folder are known.
    /// - Returns: nil when the folder is imported as one item.
    /// - Throws: `CollectionImportDeclined` for a cancelled question, or why
    ///   the folder can't be imported.
    static func importBooks(
        inFolder url: URL,
        toFolder folderPath: String,
        looking: () -> Void,
        choice: (_ books: Int, _ files: Int) -> FolderChoice?,
        existingBooks: () -> (hashes: Set<String>, ids: Set<UUID>),
        match: (String) -> LibraryChecksumMatch,
        progress: @escaping (ZipImportProgress) -> Void,
        isCancelled: ImportCancellationCheck,
        chapterNames: (any ChapterNameTranscriber)?
    ) throws -> FolderImport? {
        guard let original = FileIdentity(of: url) else { throw CocoaError(.fileReadNoSuchFile) }
        try requireSeparateDestination(for: url, toFolder: folderPath)
        let scanned = try folderBooks(in: url, looking: looking)
        // A scan can take time even when it finds just one book.
        guard FileIdentity(of: url) == original else { throw OriginalFileChanged() }
        guard let found = scanned else { return nil }
        // With no unpacked book to bring in there is nothing to ask: the
        // refusal is told alone, and the other files stay where they are.
        var everything = !found.unpacked.isEmpty
        let singles = found.singleFileCount
        if everything, singles > 0 {
            guard let choice = choice(found.unpacked.count, singles) else { throw CollectionImportDeclined() }
            everything = choice == .everything
        }
        // Neither a replacement folder nor its files were chosen, even
        // if their names match the ones we asked about.
        guard FileIdentity(of: url) == original else { throw OriginalFileChanged() }
        try requireSeparateDestination(for: url, toFolder: folderPath)
        let books = found.batch(includingSingles: everything)
        let existing = existingBooks()
        let result = importFolderBooks(
            books,
            of: found,
            toFolder: folderPath,
            existingHashes: existing.hashes,
            existingBookIDs: existing.ids,
            match: match,
            progress: progress,
            isCancelled: isCancelled,
            chapterNames: chapterNames
        )
        // A move during this batch also invalidates the archives, which came
        // from the same listing.
        let archives = everything && found.source.isCurrent ? found.archives : []
        let hasBatch = !books.books.isEmpty || !books.failures.isEmpty || archives.isEmpty
        return FolderImport(source: found.source, result: hasBatch ? result : nil, archives: archives)
    }

    /// Imports `books`, a batch of what `found` holds, each as it would import
    /// alone, with the batch's duplicates, counts, progress, and Cancel.
    static func importFolderBooks(
        _ books: ImportCandidates,
        of found: FolderBooks,
        toFolder folderPath: String,
        existingHashes: Set<String> = [],
        existingBookIDs: Set<UUID> = [],
        match: (String) -> LibraryChecksumMatch = { _ in .held },
        progress: ((ZipImportProgress) -> Void)? = nil,
        isCancelled: ImportCancellationCheck = { false },
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) -> ZipImportResult {
        let imported = importSupportedFiles(
            books.books,
            companionFiles: books.books.isEmpty ? [] : books.companions,
            sourceFolder: found.source,
            toFolder: folderPath,
            existingHashes: existingHashes,
            existingBookIDs: existingBookIDs,
            match: match,
            progress: progress,
            isCancelled: isCancelled,
            checksum: { url in
                guard let loose = found.loose[url] else { return try importHash(of: url) }
                return try PublicationFolder.contentHash(of: url, only: loose.members)
            },
            importer: { url, folderPath, hash, observer in
                if let loose = found.loose[url] {
                    return try importPublicationFolder(loose, at: url, checksum: hash, toFolder: folderPath, observer: observer)
                }
                return try importFolderItem(
                    from: url, checksum: hash, toFolder: folderPath, observer: observer, chapterNames: chapterNames
                )
            }
        )
        // Keep the source kind through publication. Another file can
        // occupy this path by the time the library finishes the import.
        var result = batchResult(imported, of: books)
        result.isFolder = true
        DiagnosticLog.event(.import, result.logLine(archiveName: "folder"))
        return result
    }

    /// Imports `url`, an item of a folder chosen to import or that folder
    /// itself: a DAISY talking book's folder as the audiobook it is, as its
    /// ZIP imports, and anything else as `importFileWithReport` does.
    static func importFolderItem(
        from url: URL,
        checksum: String? = nil,
        toFolder folderPath: String,
        observer: ImportStepObserver? = nil,
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) throws -> ImportedBook {
        let folder = resolvingLinkedFolder(url)
        if let talkingBook = talkingBookInventory(of: folder) {
            return try importTalkingBookFolder(
                talkingBook, at: folder, toFolder: folderPath, observer: observer, chapterNames: chapterNames
            )
        }
        var imported = try importFileWithReport(from: url, checksum: checksum, toFolder: folderPath, observer: observer)
        // A folder import never offers to remove any of its files.
        imported.isFromFolder = true
        return imported
    }

    /// The files of the DAISY talking book `folder` is, a DAISY book whose
    /// own files hold audio; nil for any other folder. A book whose files
    /// can't be listed is left to the import's own route, which says why.
    static func talkingBookInventory(of folder: URL) -> DAISYPackageInventory? {
        guard FolderContents.isFolder(folder), BookFormat.detect(from: folder) == .daisy,
              let inventory = try? daisyPackage(of: folder, format: .daisy),
              DAISYAudioConverter.hasAudio(in: ListedFileProvider(inventory: inventory)) else { return nil }
        return inventory
    }

    // MARK: Looking Through

    /// Whether the folder `url` is one document to the Finder: a TextMouth
    /// package, a rich text document with attachments, or an iWork document.
    private static func isOneDocument(_ url: URL) -> Bool {
        let format = BookFormat.detect(from: url)
        return format == .rtfd || format?.isIWork == true || isTMBPackageFolder(url)
    }

    /// Whether `url` is the folder of an unpacked or DAISY book.
    private static func isBookFolder(_ url: URL) -> Bool {
        PublicationFolder.detect(at: url) != nil || DAISYParser.isDAISYDirectory(url: url)
    }

    /// Lists what `folder` holds into `found`. `prefix` is its path from the
    /// chosen folder, ending in a slash unless empty; `taken` are the paths
    /// from there, in lowercase, that belong to a book already counted.
    private static func gather(_ folder: URL, prefix: String, taken: Set<String>, into found: inout FolderBooks) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let lowercased = Set(names.map { $0.lowercased() })
        for name in names.sortedStably(by: { $0.localizedStandardCompare($1) == .orderedAscending })
        where !name.hasPrefix(".") && name != "__MACOSX" && !taken.contains((prefix + name).lowercased()) {
            try ImportCancellation.throwIfCancelled()
            let url = folder.appendingPathComponent(name)
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isPackageKey, .isHiddenKey])
            // A folder such as ~/Library is hidden by its flag alone.
            if values.isSymbolicLink == true || values.isHidden == true { continue }
            if values.isDirectory == true {
                // A saved web page's pictures and frames, beside its page.
                if name.lowercased().hasSuffix("_files") {
                    let page = name.dropLast("_files".count).lowercased()
                    if lowercased.contains("\(page).html") || lowercased.contains("\(page).htm") { continue }
                }
                try addFolder(url, prefix: prefix + name + "/", taken: taken, isPackage: values.isPackage == true, to: &found)
            } else if EmailMailbox.isPartOfExportedMailbox(url) || PublicationFolder.isDetailsRecord(url) {
                continue
            } else if ArchiveInspection.isArchiveOrCompressedFile(named: name) || RARVolumeNames.isLaterVolume(name) {
                found.archives.append(url)
            } else if BookFormat.detectBookAmongOtherFiles(from: url) != nil {
                found.singles.append(url)
            } else {
                found.nonBookFiles.add(url)
                found.extras.append(url)
            }
        }
    }

    /// Adds what the subfolder `url` is to `found`, as if it had been chosen
    /// alone.
    private static func addFolder(
        _ url: URL, prefix: String, taken: Set<String>, isPackage: Bool, to found: inout FolderBooks
    ) throws {
        if isOneDocument(url) {
            found.singles.append(url)
        } else if let publication = PublicationFolder.detect(at: url) {
            if let loose = PublicationIndexFile.looseBook(publication, at: url) {
                try add(loose, at: url, prefix: prefix, taken: taken, to: &found)
            } else {
                found.unpacked.append(url)
            }
        } else if isPackage {
            return
        } else if BardBraillePackage.isPackage(at: url) {
            found.unpacked.append(url)
        } else if EmailMailbox.exportedFile(in: url) != nil {
            found.singles.append(url)
            try gather(url, prefix: prefix, taken: taken, into: &found)
        } else {
            let entries = DAISYParser.bookEntryPoints(in: url)
            if entries.count == 1 {
                if try wouldCopyOtherBooks(url) {
                    refuseLooseBook(in: url, &found)
                } else {
                    found.unpacked.append(url)
                }
            } else if !entries.isEmpty {
                found.unpacked += entries
            } else if isFolderOfTracks(url), !taken.contains(where: { $0.hasPrefix(prefix.lowercased()) }) {
                // Not a disc of an audiobook already counted.
                try addTracks(url, prefix: prefix, taken: taken, to: &found)
            } else {
                try gather(url, prefix: prefix, taken: taken, into: &found)
            }
        }
    }

    /// Adds the audiobook the folder of tracks `folder` makes, and the books
    /// kept in folders beneath it, passing over what the audiobook takes.
    private static func addTracks(_ folder: URL, prefix: String, taken: Set<String>, to found: inout FolderBooks) throws {
        found.unpacked.append(folder)
        guard holdsBookBeneath(folder, where: isBookFolder) else { return }
        let own = try audioFolderPaths(in: folder).map { (prefix + $0).lowercased() }
        try gather(folder, prefix: prefix, taken: taken.union(own), into: &found)
    }

    /// Adds the loose book of `folder`, or why it can't be imported, then the
    /// folder's other files.
    private static func add(
        _ loose: PublicationIndexFile.LooseBook, at folder: URL, prefix: String, taken: Set<String>,
        to found: inout FolderBooks
    ) throws {
        if let book = loose.book {
            found.unpacked.append(folder)
            found.loose[folder] = book
        } else {
            refuseLooseBook(in: folder, &found)
        }
        let own = loose.ownNames.map { (prefix + $0).lowercased() }
        try gather(folder, prefix: prefix, taken: taken.union(own), into: &found)
    }

    /// Whether importing the DAISY book of `folder` would copy the whole
    /// folder, its files not being listable, with other books in it.
    private static func wouldCopyOtherBooks(_ folder: URL) throws -> Bool {
        // A book whose files can't be read fails on its own, and says why.
        let inventory = try ImportCancellation.attempt { try DAISYPackageInventory.make(for: folder) }
        guard let inventory, inventory.wholeFolderReason != nil else { return false }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { name in
            !name.hasPrefix(".") && name != inventory.entryPath && !isDAISYBooksKind(of: name)
                && BookFormat.detectBookAmongOtherFiles(from: folder.appendingPathComponent(name)) != nil
        }
    }

    /// Lists the loose book of `folder` among the failures, saying what to do.
    private static func refuseLooseBook(in folder: URL, _ found: inout FolderBooks) {
        found.failures.append(
            ZipImportFailure(fileName: folder.lastPathComponent, message: ImportProgressWording.looseBookUnsure)
        )
    }
}
