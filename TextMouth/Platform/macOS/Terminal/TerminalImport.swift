import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// An import for a command in Terminal (FR132), in its turn among the app's
/// own, on the import queue. The books are read in by the functions that the
/// app's own imports call. Three things differ:
///
/// - What there is to ask or to tell goes to the command. No question and no
///   alert stands in the app's window, where nobody might look.
/// - A book has joined the library once the list with it is on the disk.
/// - The file or folder given is only read, whatever Settings say of
///   originals.
final class TerminalImport: CollectionQuestions, Sendable {
    private let order: ImportOrder
    private let library: LibraryViewModel
    private let talk: ImportTalk
    private let progress: ImportProgress
    private let queue: SerialImportQueue
    private let chapterNames: any ChapterNameTranscriber
    /// The library folder for the books, where it is now that the import's
    /// turn has come.
    private let folder: String

    /// Why something isn't in the library, or not as it was asked for.
    private struct LeftOut: Error {
        let refusal: AppRefusal
        /// The book that the library has of it.
        var book: FoundBook?
        /// The answers that would bring it in all the same.
        var options: [ImportChoice] = []

        init(_ refusal: AppRefusal, book: FoundBook? = nil, options: [ImportChoice] = []) {
            (self.refusal, self.book, self.options) = (refusal, book, options)
        }

        init(_ code: AppRefusal.Code, _ words: String) {
            self.init(AppRefusal(code: code, words: words))
        }
    }

    /// What becomes of a new copy of a book that the library has.
    private enum Verdict: Equatable {
        /// It joins that book.
        case beside
        /// It takes the place of the book with this ID, as `question` has it.
        case instead(of: UUID, question: String)
    }

    /// The library's book that a new copy is a copy of, as it is now.
    private struct Match {
        let book: FoundBook
        let package: URL
        /// The app's own question about the two copies.
        let question: String
        /// Whether both come from the same file.
        let isSameFile: Bool
        /// Why the book can't be replaced now.
        let refusal: AppRefusal?
    }

    /// Made on the import's thread, once its turn has come.
    init(_ order: ImportOrder, into library: LibraryViewModel, telling talk: ImportTalk) {
        (self.order, self.library, self.talk) = (order, library, talk)
        (progress, queue, chapterNames, folder) = DispatchQueue.main.sync {
            (library.importProgress, library.importOperationQueue, library.chapterNames, library.folderNow(at: order.folder))
        }
    }

    // MARK: - The Item

    /// Imports the file or folder, and tells the command how it ended.
    func run() {
        do {
            try attempt(talk.item, importItem)
        } catch {
            // Only a cancel comes this far. A batch says where it stopped.
            ImportCancellation.log(talk.item, stopped: "in its import for a command")
            talk.tellCancelled(saying: (error as? AppRefusal)?.words)
        }
        DispatchQueue.main.sync {
            library.endCancelledImport()
            progress.clear()
        }
        talk.finish()
    }

    /// Runs `work`, the import of what is called `name`, and tells the command
    /// why when it fails, so that the rest can still come in.
    /// - Throws: Only a cancel, in whatever error it shows.
    private func attempt(_ name: String, _ work: () throws -> Void) throws {
        do {
            try work()
        } catch let left as LeftOut {
            tell(left, of: name)
        } catch let error where !(error is ImportCancelled) && !talk.cancellation.isCancelled {
            guard !(error is CollectionImportDeclined) else {
                ImportCancellation.log(name, stopped: "at its question")
                return tell(LeftOut(.declined, ImportProgressWording.failed(name)), of: name)
            }
            let reason = error.localizedDescription
            tell(LeftOut(.failed, reason.contains(name) ? reason : SentenceWording.labelled(name, reason)), of: name)
        }
    }

    private func tell(_ left: LeftOut, of name: String) {
        talk.tell(.leftOut(left.refusal, file: name, book: left.book, options: left.options))
    }

    /// Imports the item by its kind, as the app does with one that the Finder
    /// opens (`LibraryViewModel.importAndOpenFiles`).
    private func importItem() throws {
        let file = order.file
        if FileImportService.isBookPackage(file) {
            try importPackage()
        } else if LibraryViewModel.importsAsArchive(file) {
            try importArchive(file, laterVolumes: order.laterVolumes, mayAsk: true)
        } else if try !FolderContents.isFolder(file) || !importFolder(file) {
            try importSources(of: file, mayAsk: true)
        }
    }

    /// Imports each book that `file` stands for (`LibraryViewModel.importPlan`).
    /// - Parameter mayAsk: Whether to ask about a book that the library has.
    ///   Where one item brings several books it is only named, or there would
    ///   be a question for each.
    private func importSources(of file: URL, mayAsk: Bool) throws {
        let plan = LibraryViewModel.importPlan(for: file)
        let mayAsk = mayAsk && plan.count == 1
        var hasLooseIndex = false
        for (source, asksIfIndexFile) in plan {
            try ImportCancellation.throwIfCancelled()
            // As in the app, an index file without its book is told of once.
            if !asksIfIndexFile, PublicationIndexFile.role(ofFileAt: source) == .packageDocument {
                hasLooseIndex = true
                continue
            }
            let name = source.lastPathComponent
            try attempt(name) {
                let earlier = try settleKnown(source, mayAsk: mayAsk)
                let imported = try LibraryViewModel.importSource(
                    source, asksIfIndexFile: asksIfIndexFile, toFolder: folder,
                    observer: progress.observeBook(name, then: queue.stepObserver),
                    pageFile: source == order.file ? order.pageFile : nil, chapterNames: chapterNames
                )
                try settle(imported, named: name, after: earlier, mayAsk: mayAsk)
            }
        }
        if hasLooseIndex { throw LeftOut(.failed, IndexFileWording.loosePackages(in: file.lastPathComponent)) }
    }

    /// Imports a TextMouth package, as `LibraryViewModel.openTMBPackage` does.
    /// It brings its book's ID along, so the library can't have it twice.
    private func importPackage() throws {
        let name = order.file.lastPathComponent
        let observer = progress.observeBook(name, startingAt: .checkingPackage, then: queue.stepObserver)
        let source = try FileImportService.identifyTMBPackage(at: order.file)
        // A book listed by its ID is known whatever its checksum is.
        if DispatchQueue.main.sync(execute: { library.bookByID(source.bookID) }) == nil {
            library.lookForFile(withChecksum: source.md5Hash)
        }
        if let listed = DispatchQueue.main.sync(execute: { library.listedBookID(for: source).flatMap { library.bookByID($0) } }) {
            throw inLibrary(FoundBook(listed), named: name)
        }
        try settle(FileImportService.importTMBPackage(source, observer: observer), named: name, mayAsk: false)
    }

    /// Imports an archive, as `LibraryViewModel.importZipAsync` does, and then
    /// by itself each of `laterVolumes` that isn't a part of it.
    /// - Parameter whole: The name of the archive that came in without `file`.
    private func importArchive(_ file: URL, laterVolumes: [URL] = [], leftOutOf whole: String? = nil, mayAsk: Bool) throws {
        let name = file.lastPathComponent
        // With an archive that didn't come in, its volumes stay out too.
        var others = laterVolumes.filter(OwnArchives.standsAlone)
        var hasComeIn = false
        try attempt(name) {
            try ImportCancellation.throwIfCancelled()
            // Only an archive that is one book is known by its own checksum.
            let isOneBook = DAISYParser.isDAISYZip(url: file) || LibraryViewModel.isAudioZip(url: file)
            let earlier = isOneBook ? try settleKnown(file, mayAsk: mayAsk) : nil
            DispatchQueue.main.async { self.show(ImportProgressWording.startingArchive) }
            let imported: CollectionImport
            do {
                let collection = try CollectionArchive(of: file, questions: self, isCancelled: talk.cancellation.check)
                defer { collection.remove() }
                imported = try FileImportService.importCollection(
                    collection, chosen: file, toFolder: folder,
                    observers: progress.observeCollection { [progress, queue] in
                        progress.observeBook(name, then: queue.stepObserver)
                    },
                    existingBooks: existingBooks, match: library.lookForFile(withChecksum:),
                    isCancelled: talk.cancellation.check, chapterNames: chapterNames
                )
                (others, hasComeIn) = (RARVolumeNames.files(laterVolumes, without: collection.laterFiles), true)
            } catch {
                throw ArchiveRefusal(error, ofFileNamed: name, leftOutOf: whole) ?? error
            }
            switch imported {
            case .book(let book): try settle(book, named: name, after: earlier, mayAsk: mayAsk)
            case .batch(let result): try settle(result, of: name)
            }
        }
        for other in others { try importArchive(other, leftOutOf: hasComeIn ? name : nil, mayAsk: false) }
    }

    /// Imports the books that the folder `url` holds, and then its archives.
    /// - Returns: False when the folder is imported as one item.
    private func importFolder(_ url: URL) throws -> Bool {
        let name = url.lastPathComponent
        let imported = try FileImportService.importBooks(
            inFolder: url, toFolder: folder,
            looking: { DispatchQueue.main.async { self.show(ImportProgressWording.lookingThroughFolder) } },
            choice: { books, files in
                switch choose([.unpackedBooks, .everything], CollectionWording.folderQuestion(name: name, books: books, files: files)) {
                case .unpackedBooks: .unpackedBooks
                case .everything: .everything
                default: nil
                }
            },
            existingBooks: existingBooks, match: library.lookForFile(withChecksum:),
            progress: { [progress] report in DispatchQueue.main.async { progress.receive(report) } },
            isCancelled: talk.cancellation.check, chapterNames: chapterNames
        )
        guard let imported else { return false }
        if let result = imported.result { try settle(result, of: name) }
        let archives = LibraryViewModel.bookSources(imported.archives)
        for file in archives.books {
            try attempt(file.lastPathComponent) {
                // The folder must still be the one that was looked through.
                guard imported.source.isCurrent else { throw OriginalFileChanged() }
                try FileImportService.requireSeparateDestination(for: url, toFolder: folder)
                if LibraryViewModel.importsAsArchive(file) {
                    try importArchive(file, laterVolumes: archives.laterVolumes[file] ?? [], mayAsk: false)
                } else {
                    try importSources(of: file, mayAsk: false)
                }
            }
        }
        return true
    }

    // MARK: - A Book That the Library Has

    /// What an archive or a folder of several books passes over: the books
    /// that the library has, by their checksums, unless an option says what
    /// becomes of them. A package's ID always counts.
    private func existingBooks() -> (hashes: Set<String>, ids: Set<UUID>) {
        let matches = DispatchQueue.main.sync { library.archiveMatches }
        return order.choices.isDisjoint(with: [.keepBoth, .replace]) ? matches : ([], matches.ids)
    }

    /// Looks whether the library has a book made from `file` before anything
    /// is read in, so that importing the same files again takes no time.
    /// - Returns: What becomes of the new copy. Nil when the library has no
    ///   such book, or only the finished copy can tell.
    private func settleKnown(_ file: URL, mayAsk: Bool) throws -> Verdict? {
        if order.choices.contains(.keepBoth) { return .beside }
        guard let checksum = try ImportCancellation.attempt({ try FileImportService.importHash(of: file) }),
              !checksum.isEmpty else { return nil }
        library.lookForFile(withChecksum: checksum)
        let name = file.lastPathComponent
        return try verdict(on: Self.outline(of: name, checksum: checksum, path: file.path), named: name, mayAsk: mayAsk)
    }

    /// What is known of a copy of the file `name` that isn't made yet. As a
    /// recording, it finds one that was edited since too.
    private static func outline(of name: String, checksum: String, path: String? = nil) -> Book {
        Book(title: name, format: .audio, filePath: "", md5Hash: checksum, sourceFilePath: path)
    }

    /// What becomes of `copy`, a new copy of a book or what is known of one
    /// that isn't made yet, by the options or the listener's answer.
    /// - Parameters:
    ///   - missing: What the copy lacks. Such a one replaces a book only when
    ///     the listener has heard of it.
    ///   - earlier: What was decided before the copy was made. It holds as
    ///     long as the question would still be the same.
    /// - Returns: Nil when the library has no book of it.
    /// - Throws: Why it doesn't come in.
    private func verdict(
        on copy: Book, named name: String, lacking missing: String? = nil, after earlier: Verdict? = nil, mayAsk: Bool
    ) throws -> Verdict? {
        let isPackage = Self.isPackage(name)
        if !isPackage, order.choices.contains(.keepBoth) || earlier == .beside { return .beside }
        var agreed = earlier
        while let match = DispatchQueue.main.sync(execute: { findMatch(for: copy, isPackage: isPackage, lacking: missing) }) {
            // The file given would go along with the package it lies in.
            let mayReplace = !isPackage && !FileImportService.lies(
                order.file.resolvingSymlinksInPath(), inside: match.package.resolvingSymlinksInPath()
            )
            let instead = Verdict.instead(of: match.book.id, question: match.question)
            if mayReplace, agreed == instead || (order.choices.contains(.replace) && missing == nil) {
                if let refusal = match.refusal { throw LeftOut(refusal, book: match.book) }
                return instead
            }
            let options: [ImportChoice] = isPackage ? [] : mayReplace ? [.keepBoth, .replace] : [.keepBoth]
            let isKnown = inLibrary(match.book, named: name, options: options, lacking: missing)
            guard mayAsk, mayReplace else { throw isKnown }
            // If the app quits now, its next launch takes the copy for no book.
            DispatchQueue.main.sync { library.markAwaitingAnswer(copy) }
            switch ask(.choice(options, words: match.question, book: match.book, isSameFile: match.isSameFile)) {
            case .choose(.keepBoth): return .beside
            case .choose(.replace): agreed = instead
            case nil: throw ImportCancelled()
            default: throw isKnown
            }
        }
        return nil
    }

    /// The library's book that `copy` is a copy of, or that has its ID in
    /// another package.
    /// - Parameter isPackage: Whether it came in a TextMouth package, which is
    ///   known by its ID and its content alone, as in the app. The file that
    ///   its book was once made from can be another book by now.
    @MainActor private func findExisting(for copy: Book, isPackage: Bool) -> Book? {
        if let listed = library.bookByID(copy.id), !FileImportService.isSameItem(listed.tmbDirectory, copy.tmbDirectory) { return listed }
        guard isPackage else { return library.duplicateMatch(for: copy) }
        return library.library.libraryBooks.first { $0.id != copy.id && $0.md5Hash == copy.md5Hash }
    }

    /// The library's book that `copy` is a copy of, with the app's question
    /// about the two.
    @MainActor private func findMatch(for copy: Book, isPackage: Bool, lacking missing: String?) -> Match? {
        guard let existing = findExisting(for: copy, isPackage: isPackage) else { return nil }
        var copy = copy
        // The kind of a copy that isn't made yet is most often the same.
        if copy.filePath.isEmpty { copy.format = existing.format }
        let question = ImportDecision(
            kind: .duplicate(ImportDecision.DuplicateBook(
                book: copy, existing: existing, originalURL: nil, warning: missing,
                transcriptOutcome: DuplicateReplacement.transcriptOutcome(replacing: existing, with: copy),
                isNarratedPair: NarratedPlaces.canFollow(from: existing, to: copy)
            )),
            request: ImportRequest()
        )
        let refusal = library.replacementRefusal(of: existing).map { refusal in
            let code: AppRefusal.Code = switch refusal {
            case .inUse(.openInReader, _): .open
            case .storageBusy: .unavailable
            default: .busy
            }
            return AppRefusal(code: code, words: refusal.sentence(toRepeat: ImportChoice.replace.option))
        }
        return Match(
            book: FoundBook(existing),
            package: existing.tmbDirectory,
            question: ImportDecisionWording(
                for: question, position: 1, total: 1, movesToTrash: library.removalPreferences.movesToTrash,
                existingFilesStay: library.allFilesStay(removing: [existing])
            ).message,
            isSameFile: !copy.md5Hash.isEmpty && [existing.md5Hash, existing.audioImportHash].contains(copy.md5Hash),
            refusal: refusal
        )
    }

    /// That the library has `book`, of which the file `name` is a copy.
    private func inLibrary(
        _ book: FoundBook?, named name: String, options: [ImportChoice] = [], lacking missing: String? = nil
    ) -> LeftOut {
        let words = [ImportProgressWording.alreadyInLibrary(name, listedAs: book?.title ?? name)]
            + (missing.map { [ImportDecisionWording.incomplete($0)] } ?? [])
        return LeftOut(AppRefusal(code: .inLibrary, words: SentenceWording.joined(words)), book: book, options: options)
    }

    // MARK: - Into the Library

    /// Brings `imported`, whose package is in the library's folder but not in
    /// its list, into the library, or takes the package away again.
    private func settle(_ imported: ImportedBook, named name: String, after earlier: Verdict? = nil, mayAsk: Bool) throws {
        let copy = imported.book
        let verdict: Verdict?
        do {
            try ImportCancellation.throwIfCancelled()
            library.lookForFile(withChecksum: copy.md5Hash)
            verdict = try self.verdict(
                on: copy, named: name, lacking: Self.missing(in: imported, named: name), after: earlier, mayAsk: mayAsk
            )
            if verdict == nil || verdict == .beside {
                try DispatchQueue.main.sync {
                    try DuplicateQuestionMarker.remove(from: copy.tmbDirectory)
                    try list([copy])
                }
            }
        } catch {
            giveUp(imported, named: name)
            throw error
        }
        guard case .instead(let known, _)? = verdict else { return tellAdded(imported, named: name) }
        // From here on the replacement takes care of the copy's package.
        switch replace(known, with: copy) {
        case .failure(let reason): throw LeftOut(.failed, reason)
        case .success(let words):
            tellAdded(imported, named: name, inPlaceOf: known)
            if let words { talk.tell(.note(words)) }
        }
    }

    /// Settles what an archive or a folder of several books, called `name`,
    /// came to, and tells the command of each of its files.
    private func settle(_ result: ZipImportResult, of name: String) throws {
        let copies: [(name: String, imported: ImportedBook)] = result.files.compactMap { name, outcome in
            guard case .imported(let imported) = outcome else { return nil }
            return (name, imported)
        }
        let joined: Set<UUID>
        do {
            joined = try join(copies)
        } catch {
            for copy in copies { giveUp(copy.imported, named: copy.name) }
            throw error
        }
        // To the end also after a cancel: a copy that hasn't joined has to go.
        var stop: (any Error)?
        for (name, outcome) in result.files {
            do {
                try attempt(name) {
                    switch outcome {
                    case .imported(let imported) where joined.contains(imported.book.id): tellAdded(imported, named: name)
                    case .imported(let imported): try settle(imported, named: name, mayAsk: false)
                    case .known(let checksum, let bookID):
                        let book = DispatchQueue.main.sync {
                            let outline = checksum.map { Self.outline(of: name, checksum: $0) }
                            return bookID.flatMap { library.bookByID($0) } ?? outline.flatMap { library.duplicateMatch(for: $0) }
                        }
                        // No option brings in a package twice, or a file that
                        // lies in there twice.
                        let isOneByOne = bookID == nil && checksum.map(result.skippedLibraryHashes.contains) == true
                        throw inLibrary(
                            book.map { FoundBook($0) }, named: name, options: isOneByOne ? [.keepBoth, .replace] : []
                        )
                    }
                }
            } catch {
                stop = stop ?? error
            }
        }
        for failure in result.failures where !failure.isCompanion {
            tell(LeftOut(.failed, SentenceWording.labelled(failure.fileName, failure.message)), of: failure.fileName)
        }
        let companions = result.failures.filter(\.isCompanion).map(\.fileName)
        if !companions.isEmpty { tell(LeftOut(.incomplete, ArchiveLeftoversWording.notImported(companions)), of: name) }
        if result.foundNoNewBook, result.skippedDuplicates == 0 {
            throw LeftOut(.failed, ImportProgressWording.nothingImported(from: name, result: result))
        }
        if let cancellation = result.cancellation { throw AppRefusal(code: .cancelled, words: cancellation.sentence) }
        if let stop { throw stop }
    }

    /// Adds those of `copies` that the library has no book of, with one save
    /// of its list, however many they are.
    /// - Returns: The IDs of those that joined.
    private func join(_ copies: [(name: String, imported: ImportedBook)]) throws -> Set<UUID> {
        let keepsBoth = order.choices.contains(.keepBoth)
        // One by one, so that the app can answer its listener in between.
        let new = copies.filter { copy in
            let isPackage = Self.isPackage(copy.name)
            return (keepsBoth && !isPackage)
                || DispatchQueue.main.sync { findExisting(for: copy.imported.book, isPackage: isPackage) } == nil
        }.map { $0.imported.book }
        return try DispatchQueue.main.sync {
            // A sync, for example, can have brought one of them meanwhile.
            let books = keepsBoth ? new.filter { library.bookByID($0.id) == nil } : library.booksNotListed(among: new)
            if !books.isEmpty { try list(books) }
            return Set(books.map(\.id))
        }
    }

    /// Adds `books` once the library's list with them is on the disk. One that
    /// the launch's repair found in its folder and listed first has joined.
    @MainActor private func list(_ books: [Book]) throws {
        var changed = library.library
        changed.books += books.filter { library.bookByID($0.id) == nil }
        do {
            try library.commitOnceSaved(changed)
        } catch {
            throw LeftOut(.notSaved, error.localizedDescription)
        }
        for book in books { library.followFolder(of: book) }
    }

    /// Puts `copy` in the place of the book `known`, as Replace Existing does,
    /// and waits for it. What has begun here isn't cancelled any more.
    private func replace(_ known: UUID, with copy: Book) -> OperationOutcome {
        let outcome = CollectionAnswer<OperationOutcome>()
        Task { @MainActor [library] in
            outcome.give(await library.replaceBook(known, with: copy, for: .terminal(option: ImportChoice.replace.option)) {
                // The import is storage work already. Another piece of it, on
                // another thread, would wait for a library move that waits for
                // this import.
                try DuplicateReplacement.prepare(replacing: $0, with: $1)
            })
        }
        return outcome.wait(for: ImportCancellation()) ?? .failure(TMouthWording.failed)
    }

    /// Takes the package of a copy that didn't join out of the library's
    /// folder. One that Remove from Library Only had kept there is the
    /// listener's: it stays, and is out of the library again.
    private func giveUp(_ imported: ImportedBook, named name: String) {
        let copy = imported.book
        DispatchQueue.main.sync {
            let isListed = library.library.books.contains {
                $0.tmbDirectoryName == copy.tmbDirectoryName && FileImportService.isSameItem($0.tmbDirectory, copy.tmbDirectory)
            }
            guard !isListed else { return }
            guard !Self.isPackage(name) || imported.packageIsOwnCopy else { return library.putBackRefusedPackages([imported]) }
            do {
                try FileImportService.deleteBookPackage(copy, movesToTrash: false)
            } catch {
                DiagnosticLog.event(.storage, "TERMINAL_IMPORT_LEFT: \(DiagnosticLog.loggablePath(copy.tmbDirectory)): "
                    + ErrorLogDescription.logDescription(of: error))
                // A launch then puts it aside.
                library.markAwaitingAnswer(copy)
            }
        }
    }

    /// Moves the TextMouth package of `book` to the folder asked for, as the
    /// app does, since one comes in at the top level or where it was kept. A
    /// move in the app's own way would wait for this import to end.
    /// - Returns: Why it couldn't be moved.
    @MainActor private func moveToFolder(_ book: Book) -> String? {
        var changed = library.library
        guard !folder.isEmpty, let index = changed.books.firstIndex(where: { $0.id == book.id }),
              !BookFolder.spellingsMatch(changed.books[index].folderPath, folder) else { return nil }
        changed.books[index].folderPath = folder
        do {
            try TextMouthPaths.ensureLibrarySubfolder(folder)
            try library.commitLibraryTransition(changed, affectedBookIDs: [book.id])
            return LibraryPersistenceService.saveAndWait(library.library) ? nil : library.reasonIndexWasNotSaved
        } catch {
            return SentenceWording.labelled(LibraryViewModelWording.couldNotMoveBooks, error.localizedDescription)
        }
    }

    // MARK: - Telling and Asking

    /// Tells the command that the library has `imported`, or has it in the
    /// place of the book `known`. Then what it lacks of its file, and what
    /// else there is to know.
    private func tellAdded(_ imported: ImportedBook, named name: String, inPlaceOf known: UUID? = nil) {
        let (book, problem) = DispatchQueue.main.sync {
            let problem = Self.isPackage(name) ? moveToFolder(imported.book) : nil
            return (FoundBook(library.bookByID(known ?? imported.book.id) ?? imported.book), problem)
        }
        talk.tell(.added(book, isInPlace: known != nil))
        if let problem { tell(LeftOut(AppRefusal(code: .failed, words: problem), book: book), of: name) }
        let missing = Self.missing(in: imported, named: name)
        if let missing {
            tell(LeftOut(AppRefusal(code: .incomplete, words: SentenceWording.labelled(name, missing)), book: book), of: name)
        }
        let notes = [
            imported.notice.flatMap { missing?.contains($0) == true ? nil : $0 },
            imported.chapterNaming.map(ImportProgressWording.chapterNaming),
            imported.isLocked ? ProtectionWording.addedLocked(titles: [book.title]) : nil,
        ]
        for note in notes.compactMap({ $0 }) { talk.tell(.note(note)) }
    }

    /// What the library lacks of the file `name` that `imported` came from.
    /// Nil only when the file could go without a loss. Of the other files in a
    /// folder nothing is said, as in the app.
    private static func missing(in imported: ImportedBook, named name: String) -> String? {
        let tellsOfLoss = imported.lacksSound || imported.leftOutCompanion || M3UPlaylist.isPlaylist(URL(fileURLWithPath: name))
        let sentences = [
            imported.report.isComplete ? nil : imported.report.message,
            imported.tookOnlyPartOfOriginal ? imported.originalKeptNotice : nil,
            tellsOfLoss ? imported.notice : nil,
        ].compactMap { $0 }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }

    /// Whether the file `name` is a TextMouth package, which has the ID of its
    /// book and can come from the library's own folder.
    private static func isPackage(_ name: String) -> Bool {
        FileImportService.isBookPackage(URL(fileURLWithPath: name))
    }

    /// Shows `line` as what the import does, unless Cancel was pressed in the
    /// Library window, whose end is still to be told there.
    @MainActor private func show(_ line: String) {
        if !talk.cancellation.isCancelled { progress.show(line) }
    }

    /// Asks the listener in Terminal, and waits for the answer. Meanwhile the
    /// Library window says what its imports wait for. Nil once cancelled.
    private func ask(_ question: ImportQuestion) -> ImportReply? {
        let line = DispatchQueue.main.sync {
            let line = progress.state.message
            library.waitsForTerminal = true
            show(TMouthWording.waitsForAnswer)
            return line
        }
        defer {
            DispatchQueue.main.sync {
                library.waitsForTerminal = false
                show(line)
            }
        }
        return talk.ask(question)
    }

    /// One of `answers`, by an option or by the listener. Nil for none.
    private func choose(_ answers: [ImportChoice], _ words: String) -> ImportChoice? {
        if let given = answers.first(where: order.choices.contains) { return given }
        let reply = ask(.choice(answers, words: words, book: nil, isSameFile: false))
        return answers.first { reply == .choose($0) }
    }

    /// The password typed in Terminal. It is neither remembered nor taken off.
    func password(forCollection name: String, failure: String?) -> UnlockChoice? {
        let words = failure ?? SentenceWording.labelled(name, CollectionWording.passwordExplanation)
        guard case .password(let typed)? = ask(.password(words)) else { return nil }
        return UnlockChoice(password: Secret(bytes: typed), remember: false, removePassword: false)
    }

    func handling(
        ofLargeCollection name: String, unpackedSize: Int64, suggested: LargeCollectionHandling
    ) -> LargeCollectionHandling? {
        switch choose([.separateBooks, .oneAudiobook], CollectionWording.largeQuestion(name: name, size: unpackedSize)) {
        case .separateBooks: .separateBooks
        case .oneAudiobook: .oneAudiobook
        default: nil
        }
    }

    /// There is no panel to close.
    func finished(unlocked: Bool) {}

    var wasCancelledAfterAnswering: Bool { talk.cancellation.isCancelled }
}

extension TMouthWording {
    static var waitsForAnswer: String {
        // Translators: Import overlay while Terminal asks a question about the import. Ends with three full stops.
        InterfaceText.line("tmouth.waitsForAnswer", "Waiting for an answer in Terminal...")
    }

    static func noFolder(_ name: String) -> String {
        // Translators: Terminal refusal of an import. %@: library folder name, as typed.
        InterfaceText.line("tmouth.noFolder", "Your library has no folder called “\(name)”.")
    }
}
