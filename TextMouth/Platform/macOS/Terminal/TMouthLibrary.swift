import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

extension TMouth {
    /// A single read of the saved index. Do not call the app's loader,
    /// which can repair records, move old files and schedule another save.
    func library(_ request: Request, name: String? = nil) throws {
        let searching = request.command == "search"
        if name == nil { try request.check(searching ? request.words.count : 0) }
        let query = request.words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if searching, query.isEmpty { throw Failure.usage }
        let limit = try request.options["--limit"].map { value in
            guard let count = Int(value), count > 0 else { throw Failure.usage }
            return count
        }
        try DatalessFiles.withoutDownloading {
            let shelf = Shelf(root: request.libraryRoot.resolvingSymlinksInPath())
            let books = try shelf.books(in: request.options["--folder"])
            if let name {
                let matches = Self.books(named: name, in: books)
                guard matches.count == 1, let book = matches.first else { throw Failure(message: TMouthWording.whichBook) }
                try show(shelf.info(book), json: request.json)
                return
            }
            // Finish reading before printing, so a damaged file cannot
            // leave a partial list or half a JSON document.
            let typed = query.foldingApostrophesAndSpaces()
            var rows: [(Book, BookSearchResult?)] = []
            for row in books {
                let (book, hit) = try shelf.listing(row, matching: searching ? query : nil)
                let names = [book.title] + book.authorNames
                if !searching || hit != nil || names.contains(where: { $0.foldingApostrophesAndSpaces().localizedStandardContains(typed) }) {
                    rows.append((book, hit))
                    // Count matches, not books examined. Do not open
                    // another package once the listener has enough.
                    if rows.count == limit { break }
                }
            }
            try list(rows, json: request.json)
        }
    }

    /// The books of `books` that the listener can mean by `name`.
    static func books(named name: String, in books: [Book]) -> [Book] {
        let fits = matcher(for: name)
        return books.filter { fits($0.title, $0.id) }
    }

    /// Tells of a book's title and ID whether `name` stands for it: `name`
    /// is the ID, or else the whole title, in capitals or not. A shell's
    /// keyboard types a straight apostrophe, and a title has any kind.
    static func matcher(for name: String) -> (_ title: String, _ id: UUID) -> Bool {
        if let typed = UUID(uuidString: name) { return { _, id in id == typed } }
        let typed = name.foldingApostrophesAndSpaces()
        return { title, _ in title.foldingApostrophesAndSpaces().localizedCaseInsensitiveCompare(typed) == .orderedSame }
    }

    /// Put the book and its first matching passage before its reusable ID.
    private func list(_ rows: [(Book, BookSearchResult?)], json: Bool) throws {
        if json {
            try self.json(rows.map { book, hit -> [String: Any] in
                var row: [String: Any] = ["id": book.id.uuidString, "title": book.title, "format": book.format.rawValue,
                                          "author": Book.isUnknownAuthor(book.author) ? NSNull() : book.author as Any]
                // Keep the original field for scripts that read one name.
                if book.authorNames.count > 1 { row["authors"] = book.authorNames }
                if let hit {
                    row["match"] = ["chapter": hit.chapterIndex + 1, "offset": hit.characterOffset, "text": hit.contextSnippet] as [String: Any]
                }
                return row
            })
            return
        }
        for (book, hit) in rows {
            let author = Book.isUnknownAuthor(book.author) ? nil : book.briefAuthor
            try line(Self.field(FoundBook.credit(title: book.title, author: author)))
            if let hit { try line("\(hit.chapterIndex + 1). " + Self.field(hit.contextSnippet)) }
            try line(book.id.uuidString)
        }
    }

    /// Only read files under the chosen root. In particular, an old absolute
    /// filePath in a copied index never directs a read to the original Mac.
    private struct Shelf {
        let root: URL

        /// Require both saved text and the source inspected for a password
        /// to be under the selected root. Never follow the index's old path.
        func exists(_ file: URL) throws -> Bool {
            let target = file.resolvingSymlinksInPath()
            guard target.pathComponents.starts(with: root.pathComponents),
                  target.pathComponents == file.standardizedFileURL.pathComponents else { throw Failure.failed }
            return FileIdentity(itemAt: file) != nil
        }

        /// Package files are optional. A cold cloud copy stays in the
        /// cloud. A link to a different folder cannot supply reading text.
        func bytes(_ file: URL) throws -> Data? {
            guard try exists(file) else { return nil }
            do {
                try TMouth.regularFile(file)
                return try DocumentByteLimit.contents(of: file)
            } catch where DatalessFiles.isDownloadRefusal(error) { return nil }
        }

        /// Decode only the bytes seen at open, even during an atomic save.
        func books(in folder: String?) throws -> [Book] {
            let limit = min(DocumentByteLimit.current, Int64(LibraryPersistenceService.indexInspectionLimit))
            return try DocumentByteLimit.$current.withValue(limit) {
                guard let data = try bytes(LibraryFileAwaited.index.url(in: root)) else {
                    throw Failure(message: TMouthWording.noLibrary)
                }
                let library = try LibraryPersistenceService.decodeIndex(from: data)
                guard let folder else { return library.books }
                // Like booksInFolderTree, leave feed items to their feeds.
                // Split on the slash even if a leading mark joins it into
                // one Character. No library name becomes a URL to open.
                let parts = (folder as NSString).pathComponents
                return library.books.filter { !$0.isFeedItem && ($0.folderPath as NSString).pathComponents.starts(with: parts) }
            }
        }

        /// Validate untrusted index components before constructing a URL.
        func package(_ book: Book) throws -> URL? {
            let name = book.tmbDirectoryName
            guard !name.isEmpty else { return nil }
            let components = book.folderPath.split(separator: "/").map(String.init) + [name]
            guard !name.contains("/"), !book.folderPath.hasPrefix("/"),
                  components.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains("\0") }) else { throw Failure.failed }
            return book.packageDirectory(inDataDirectory: root)
        }

        /// Decode the saved text exactly once. No preparation, repair or
        /// removal of a search cache, even when the package has none.
        func reading(of book: Book, in folder: URL) throws -> Reading? {
            let url = TextMouthPaths.contentMarkdownPath(in: folder)
            guard let data = try bytes(url) else { return nil }
            let markdown = try ContentMarkdown.cacheText(from: data, at: url, tables: book.tableReading)
            return try Reading.text(markdown, title: book.title, author: book.author, format: book.format, language: book.epubLanguage)
        }

        /// A package name can be reused before the next index save. Never
        /// attribute another book's words or bookmarks to this row.
        func record(for row: Book, in folder: URL) throws -> BookInfo? {
            guard let data = try bytes(TextMouthPaths.bookInfoPath(in: folder)) else { return nil }
            let record = try BookInfo.decodeRecordFile(data)
            guard record.metadata.bookID == row.id else { throw Failure.failed }
            return record
        }

        /// A replacement can reach the package before the index or before
        /// the old reading is retired. Never read notes or text through it.
        func locked(_ row: Book, record: BookInfo?, in folder: URL) throws -> Bool {
            let format = record?.metadata.format ?? row.format
            guard !format.isAudio else { return false }
            let recorded = record?.metadata.originalFileName ?? ""
            let name = recorded.isEmpty ? row.bookFileURL.lastPathComponent : recorded
            guard !name.contains("/"), !name.contains("\0"), name != ".", name != ".." else { throw Failure.failed }
            let source = folder.appendingPathComponent(name)
            guard try exists(source) else {
                // The wrapper can be offline, or have reached this
                // package before either the index or the record.
                if format == .comic, SealedFile.libraryFormat(of: source, for: row.id) != nil { return true }
                let replacement = SealedFile.libraryName(for: row.id, format: format)
                return try exists(folder.appendingPathComponent(replacement))
            }
            guard !source.isFolder else { return false }
            if DatalessFiles.isDataless(source) { return true }
            guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Failure.failed }
            return ProtectionDetector.scheme(ofFileAt: source, format: format) != nil
        }

        /// A protected file can arrive before its public row. Check once
        /// before using either a stale list of authors or an excerpt (B405).
        /// A title and a primary author alone need no package for a list.
        func listing(_ book: Book, matching query: String?) throws -> (Book, BookSearchResult?) {
            let hasPrivateNames = !book.format.isAudio && book.details.authors != nil
            guard hasPrivateNames || query != nil, let folder = try package(book) else { return (book, nil) }
            let hasText = query != nil ? try exists(TextMouthPaths.contentMarkdownPath(in: folder)) : false
            guard hasPrivateNames || hasText else { return (book, nil) }
            if try locked(book, record: record(for: book, in: folder), in: folder) {
                return (book.withoutPrivateDetails(), nil)
            }
            // Only search reads the saved text, and only one excerpt is
            // needed even when a short word occurs often.
            guard let query, hasText, let text = try reading(of: book, in: folder) else { return (book, nil) }
            let corpus = BookSearchCorpus(chapterTexts: text.chapters.map(\.text), chapterTitles: text.chapters.map(\.title),
                                          headings: text.info.headings, bookTitle: book.title)
            let result = try BookSearchEngine.search(query: query, useRegex: false, in: corpus, limit: 1)
            guard case .matches(let hits, _) = result else { throw Failure.failed }
            return (book, hits.first)
        }

        /// The package can be one save ahead of library.json. Use its
        /// bookmarks only when the record belongs to this row. An audio
        /// book often has an index and no content.md.
        func info(_ row: Book) throws -> Info {
            var book = row
            var index: BookContentIndex?
            let folder = try package(book)
            let saved = try folder.flatMap { try record(for: row, in: $0) }
            if let record = saved {
                book = Book(
                    record: record, filePath: row.filePath, folderPath: row.folderPath, tmbDirectoryName: row.tmbDirectoryName, home: row.home
                )
                index = record.contentIndex
            }
            var info = Info(title: book.title, author: book.author, format: book.format, language: book.epubLanguage, headings: [])
            if let folder, try locked(book, record: saved, in: folder) {
                info.id = book.id
                info.language = nil
                return info
            }
            var duration = book.audioDuration
            // An audiobook's content.md is its transcript. Its headings
            // and page count describe the text, not the recording.
            if !book.format.isAudio, let folder, let reading = try reading(of: book, in: folder) {
                info = try reading.details()
            } else if let folder {
                if index == nil, let data = try bytes(TextMouthPaths.contentIndexPath(in: folder)) {
                    index = try LibraryPersistenceService.makeIndexDecoder().decode(BookContentIndex.self, from: data)
                }
                if let index, index.isCurrent {
                    // Use the reader's checks without touching any track.
                    guard index.isValid(for: book.format, audioBaseURL: nil) else { throw Failure.failed }
                    info.headings = index.allHeadings
                    if book.format.isAudio {
                        info.pages = index.chapters.reduce(0) { $0 + ($1.audio?.pages?.count ?? 0) }
                        duration = duration ?? index.totalAudioDuration
                    }
                }
            }
            guard book.bookmarks.allSatisfy({ $0.chapterIndex >= 0 && $0.chapterIndex < Int.max }) else { throw Failure.failed }
            info.id = book.id
            // Only a public reading may add the full list. A protected
            // source above can still have an older, plain record beside it.
            info.authors = book.details.authors
            info.bookmarks = book.bookmarks
            info.duration = duration.map(TimeFormatting.format)
            return info
        }
    }
}

extension TMouthWording {
    static var list: String {
        // Translators: Terminal help for list.
        InterfaceText.line("tmouth.list", "List books and their IDs in the saved library.")
    }

    static var search: String {
        // Translators: Terminal help for search.
        InterfaceText.line("tmouth.search", "Search titles, authors and saved reading text.")
    }

    static var whichBook: String {
        // Translators: Missing or ambiguous book. Keep tmouth list.
        InterfaceText.line("tmouth.whichBook", "Choose a unique title or a book ID from tmouth list.")
    }

    static var noLibrary: String {
        // Translators: Library unavailable. Keep --data-dir.
        InterfaceText.line("tmouth.noLibrary", "Choose a downloaded TextMouth data folder with --data-dir.")
    }
}
