import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

// MARK: - A Folder of Books (FR79)

extension FileImportService {

    /// The books a chosen folder holds, to be imported one by one, when the
    /// folder is not itself one book: unpacked books in folders of their own,
    /// or one lying loose among other files.
    struct FolderBooks {
        /// The books, the files passed over, and the books refused, in the
        /// shape a batch import takes.
        var candidates = ImportCandidates()
        /// The loose books among them, by their folder, each limited to its
        /// own files.
        var loose: [URL: PublicationFolder] = [:]
        /// The loose files that are no book, a companion possibly among them.
        var extras: [URL] = []
    }

    /// What Import Folder looks through `folder` for; nil when the folder is
    /// imported as it always was (one book, a folder of tracks, mailboxes, or
    /// refused as holding no book). Every subfolder is treated as if it had
    /// been chosen alone; loose files import as the files they are. A
    /// symbolic link is never followed, a hidden item or a Finder package
    /// (an app, a photo library) is never entered, and nothing is written.
    /// - Parameter unpacking: how archives found among the files are read.
    /// - Throws: `ImportCancelled`, or the error listing a folder.
    static func folderBooks(in chosen: URL, unpacking: NestedArchiveUnpacking) throws -> FolderBooks? {
        let folder = resolvingLinkedFolder(chosen)
        // A package of TextMouth's, a document that is a folder, and a
        // mailbox are each one book of their own.
        guard FolderContents.isFolder(folder), !isOneDocument(folder), EmailMailbox.exportedFile(in: folder) == nil,
              !BardBraillePackage.isPackage(at: folder) else { return nil }
        var found = FolderBooks()
        if let publication = PublicationFolder.detect(at: folder) {
            guard let loose = PublicationIndexFile.looseBook(publication, at: folder) else { return nil }
            try add(loose, at: folder, to: &found, unpacking: unpacking)
        } else {
            let entries = DAISYParser.packageEntryPoints(in: folder)
            // Several package files at the top keep their own route.
            guard entries.count <= 1 else { return nil }
            if entries.count == 1 {
                try addDAISYBook(at: folder, to: &found, unpacking: unpacking)
                // A folder that holds nothing else is the one book.
                guard found.candidates.books != [folder] || !found.candidates.failures.isEmpty else { return nil }
            } else {
                let holdsBooks = holdsBookBeneath(folder, where: isBookFolder)
                // A cancelled look is no answer.
                try ImportCancellation.throwIfCancelled()
                guard holdsBooks else { return nil }
                try gather(folder, into: &found, unpacking: unpacking)
            }
        }
        settle(&found.candidates, extras: found.extras)
        return found
    }

    /// Imports the books `found` in a folder, each as it would import alone,
    /// with the batch's duplicates, counts, progress, and Cancel.
    static func importFolderBooks(
        _ found: FolderBooks,
        toFolder folderPath: String,
        existingHashes: Set<String> = [],
        existingBookIDs: Set<UUID> = [],
        match: (String) -> LibraryChecksumMatch = { _ in .held },
        progress: ((ZipImportProgress) -> Void)? = nil,
        isCancelled: ImportCancellationCheck = { false },
        chapterNames: (any ChapterNameTranscriber)? = nil
    ) -> ZipImportResult {
        let imported = importSupportedFiles(
            found.candidates.books,
            companionFiles: found.candidates.books.isEmpty ? [] : found.candidates.companions,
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
                    return try importPublicationFolder(loose, at: url, toFolder: folderPath, observer: observer)
                }
                return try importFolderItem(
                    from: url, checksum: hash, toFolder: folderPath, observer: observer, chapterNames: chapterNames
                )
            }
        )
        let result = batchResult(imported, of: found.candidates)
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

    /// Lists what `folder` holds into `found`, passing over the names, in
    /// lowercase, of `ownNames`, which belong to a book already counted.
    private static func gather(
        _ folder: URL, skipping ownNames: Set<String> = [], into found: inout FolderBooks, unpacking: NestedArchiveUnpacking
    ) throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let lowercased = Set(names.map { $0.lowercased() })
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending })
        where !name.hasPrefix(".") && name != "__MACOSX" && !ownNames.contains(name.lowercased()) {
            try ImportCancellation.throwIfCancelled()
            let url = folder.appendingPathComponent(name)
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isPackageKey])
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                // A saved web page's pictures and frames, beside its page.
                if name.lowercased().hasSuffix("_files") {
                    let page = name.dropLast("_files".count).lowercased()
                    if lowercased.contains("\(page).html") || lowercased.contains("\(page).htm") { continue }
                }
                try addFolder(url, isPackage: values.isPackage == true, to: &found, unpacking: unpacking)
            } else if EmailMailbox.isPartOfExportedMailbox(url) {
                continue
            } else if ArchiveInspection.isArchiveOrCompressedFile(named: name) {
                if DAISYParser.isDAISYZip(url: url) {
                    found.candidates.books.append(url)
                } else {
                    found.candidates += try unpacking.candidates(inArchive: url, inside: folder)
                }
            } else if BookFormat.detectBookAmongOtherFiles(from: url) != nil {
                found.candidates.books.append(url)
            } else {
                found.candidates.nonBookFiles.add(url)
                found.extras.append(url)
            }
        }
    }

    /// Adds what the subfolder `url` is to `found`, as if it had been chosen
    /// alone.
    private static func addFolder(
        _ url: URL, isPackage: Bool, to found: inout FolderBooks, unpacking: NestedArchiveUnpacking
    ) throws {
        if isOneDocument(url) {
            found.candidates.books.append(url)
        } else if let publication = PublicationFolder.detect(at: url) {
            if let loose = PublicationIndexFile.looseBook(publication, at: url) {
                try add(loose, at: url, to: &found, unpacking: unpacking)
            } else {
                found.candidates.books.append(url)
            }
        } else if isPackage {
            return
        } else if BardBraillePackage.isPackage(at: url) {
            found.candidates.books.append(url)
        } else if EmailMailbox.exportedFile(in: url) != nil {
            found.candidates.books.append(url)
            try gather(url, into: &found, unpacking: unpacking)
        } else {
            let entries = DAISYParser.packageEntryPoints(in: url)
            if entries.count == 1 {
                try addDAISYBook(at: url, to: &found, unpacking: unpacking)
            } else if !entries.isEmpty {
                found.candidates.books += entries
                found.candidates.failures += try leftBeside(entries, in: url, named: url.lastPathComponent)
            } else if isFolderOfTracks(url), !holdsBookBeneath(url, where: isBookFolder) {
                found.candidates.books.append(url)
            } else {
                try gather(url, into: &found, unpacking: unpacking)
            }
        }
    }

    /// Adds the loose book of `folder`, or why it can't be imported, then the
    /// folder's other files.
    private static func add(
        _ loose: PublicationIndexFile.LooseBook, at folder: URL, to found: inout FolderBooks, unpacking: NestedArchiveUnpacking
    ) throws {
        if let book = loose.book {
            found.candidates.books.append(folder)
            found.loose[folder] = book
        } else {
            refuseLooseBook(in: folder, &found)
        }
        try gather(folder, skipping: loose.ownNames, into: &found, unpacking: unpacking)
    }

    /// Adds the DAISY book of `folder`, then the files that are not its own.
    /// When its files can't be listed, a folder that also holds other books
    /// is refused rather than packed whole.
    private static func addDAISYBook(
        at folder: URL, to found: inout FolderBooks, unpacking: NestedArchiveUnpacking
    ) throws {
        // A book whose files can't be read fails on its own, and says why.
        let inventory = try ImportCancellation.attempt { try DAISYPackageInventory.make(for: folder) }
        guard let inventory else {
            found.candidates.books.append(folder)
            return
        }
        guard inventory.wholeFolderReason == nil else {
            let holdsOtherBooks = try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { name in
                !name.hasPrefix(".") && !isDAISYBooksKind(of: name)
                    && BookFormat.detectBookAmongOtherFiles(from: folder.appendingPathComponent(name)) != nil
                    && name != inventory.entryPath
            }
            if holdsOtherBooks {
                refuseLooseBook(in: folder, &found)
            } else {
                found.candidates.books.append(folder)
            }
            return
        }
        found.candidates.books.append(folder)
        let own = Set(inventory.paths.compactMap { $0.split(separator: "/").first.map { $0.lowercased() } })
        try gather(folder, skipping: own, into: &found, unpacking: unpacking)
    }

    /// Lists the loose book of `folder` among the failures, saying what to do.
    private static func refuseLooseBook(in folder: URL, _ found: inout FolderBooks) {
        found.candidates.failures.append(
            ZipImportFailure(fileName: folder.lastPathComponent, message: ImportProgressWording.looseBookUnsure)
        )
    }
}
