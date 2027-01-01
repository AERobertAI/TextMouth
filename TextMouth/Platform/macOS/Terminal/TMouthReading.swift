import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthExport
import TextMouthParsers

extension TMouth {
    /// Common to standalone files and saved library records. A missing
    /// measurement stays unknown, distinct from a count of zero.
    struct Info {
        var title: String
        var author: String
        /// Separate credits, including the first name kept in `author`.
        /// A single name can contain a comma, so never split it (B403).
        var authors: [String]?
        var format: BookFormat
        var language: String?
        var headings: [Heading]
        var pages: Int?
        var pictures: Int?
        var duration: String?
        var id: UUID?
        var bookmarks: [Bookmark]?

        /// A saved primary name can have changed since the file was read.
        /// A cleared author must still suppress every previous credit.
        var authorNames: [String] {
            Book.authorNames(first: author, listed: authors)
        }
    }

    /// The writer needs the original markup, the reader its spoken text.
    /// Audio has headings and a duration but no text to synthesize.
    struct Reading {
        let info: Info
        var chapters: [Chapter] = []
        var markdown: String?

        /// Standalone documents and saved reading text go through the
        /// same chapter parser, including its nesting limit and page marks.
        static func text(
            _ markdown: String, title: String, author: String, authors: [String]? = nil, format: BookFormat, language: String?
        ) throws -> Self {
            try DocumentByteLimit.check(byteCount: Int64(markdown.utf8.count))
            let content = try ContentMarkdown.parseMultiChapterMarkdownRefusing(markdown, bookTitle: title, bookAuthor: author)
            let info = Info(title: title, author: author, authors: authors, format: format, language: language,
                            headings: content.allHeadings, pages: content.pages.count)
            return Reading(info: info, chapters: content.chapters, markdown: markdown)
        }

        /// Count pictures only for info. Search need not scan every book
        /// twice. In converted text one note may stand for several images.
        func details() throws -> Info {
            guard let markdown else { return info }
            var result = info
            if info.format == .markdown, markdown.contains("![") {
                // A Markdown author's own image syntax need not match
                // the converter's. Count even an image with no words,
                // skipping examples in code without following any link.
                let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown)
                var count = 0
                for case .open(.image) in parsed.structure.events { count += 1 }
                result.pictures = count
            } else {
                result.pictures = PictureMarkdown.count(in: markdown, wordless: []).all
            }
            return result
        }
    }

    /// Refuse devices, sockets, pipes and empty files before any reader
    /// tries to sniff their contents. Size a link by its target.
    static func regularFile(_ file: URL) throws {
        let values = try file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) > 0 else { throw Failure(message: TMouthWording.unreadable) }
    }

    /// Use the importer's file checks, including a Kindle voucher beside
    /// the book. Unlock exclusively in memory and release even on failure.
    func book(at url: URL, pipedAs format: BookFormat? = nil) throws -> Reading {
        try book(at: url, pipedAs: format) { reading, _ in reading }
    }

    /// The same, handing it to `use` with the file it was read from while that file can still be read again: what was
    /// unpacked or unlocked for this is gone afterwards (FU141). `use` throws nothing itself, or its error would pass for
    /// the file's.
    func book<Output>(at url: URL, pipedAs format: BookFormat? = nil, use: (Reading, URL) -> Output) throws -> Output {
        do {
            if let format {
                // A binary pipe must not become a plausible book through
                // the file decoder's single-byte encoding fallback.
                let data = try pipedData()
                guard !data.contains(where: { $0 < 32 && !(9...13).contains($0) }),
                      let text = try? TextFileDecoder.decode(data, fileName: "-", format: format,
                                                             policy: .chosen(TextFileDecoder.utf8Identifier))
                else { throw Failure(message: TMouthWording.unreadable) }
                return use(try Self.document(at: url, format: format, suppliedText: text), url)
            }
            let folder = url.isFolder
            if !folder {
                try Self.regularFile(url)
                // A wrapper can keep the original extension. Inspect it
                // before the file reader interprets the encrypted bytes.
                if SealedFile.recognizes(url) {
                    let file = try withPassword { try SealedFile.unlock(url, password: $0) }
                    return try WorkingFolder.temporary { directory in
                        let plan = try SealedBook.unpack(file, at: url, into: directory)
                        let source = directory.appendingPathComponent(plan.source)
                        let text = TextMouthPaths.contentMarkdownPath(in: directory)
                        guard source != text, FileIdentity(itemAt: text) != nil else {
                            return use(try Self.document(at: source, format: plan.format), source)
                        }
                        // An edited reading belongs to the listener. Use
                        // it in preference to converting the source again.
                        let record = TextMouthPaths.bookInfoPath(in: directory)
                        let names = try BookInfo.decodeRecordFile(DocumentByteLimit.contents(of: record)).metadata
                        var markdown = try ContentMarkdown.cacheText(from: DocumentByteLimit.contents(of: text), at: text,
                                                                    tables: names.tableReading)
                        // To keep the pictures, find those that a saved reading doesn't name in the book itself (FU141).
                        if PictureMarkdown.includeNames,
                           let named = try? MarkdownCacheService.standaloneText(at: source, format: plan.format).markdown {
                            markdown = PictureMarkdown.restoringAddresses(in: markdown, from: named, format: plan.format) ?? markdown
                        }
                        return use(try Reading.text(markdown, title: names.title, author: names.author, authors: names.details?.authors,
                                                    format: plan.format, language: names.language), source)
                    }
                }
            } else if let messages = EmailMailbox.exportedFile(in: url) {
                // Give the reader Mail's folder name without staging a
                // copy of the messages on the library's disk.
                return try WorkingFolder.temporary { directory in
                    try book(at: FileImportService.mailboxLink(to: messages, in: directory), use: use)
                }
            } else if let publication = PublicationFolder.detect(at: url) {
                // Only recognized books are packed. Use a private copy
                // for the file reader without making a library package.
                let checksum = try PublicationFolder.contentHash(of: url, only: publication.members)
                return try WorkingFolder.temporary { directory in
                    let packed = try FileImportService.packPublication(publication, at: url, checksum: checksum, into: directory)
                    return try book(at: packed, use: use)
                }
            }
            guard let detected = BookFormat.detect(from: url) else { throw Failure(message: TMouthWording.unreadable) }
            if folder {
                // DAISY, BARD and RTFD already have folder readers.
                guard detected.canBeKeptAsFolder else { throw Failure(message: TMouthWording.unreadable) }
                if detected == .rtfd { try Self.regularFile(RTFDocumentReader.documentFile(at: url, as: .rtfd)) }
            }
            let format = BookFormat.promotingEBraille(detected, at: url)
            if format.isAudio { return use(try audio(at: url), url) }
            if format.usesTextFileDecoder { _ = try DocumentByteLimit.size(ofFileAt: url) }
            try FileImportService.refuseProtectedKindleBook(at: url, format: format)
            let locked = ProtectionDetector.scheme(ofFileAt: url, format: format) != nil
            if locked {
                try withPassword { try UnlockedSources.unlock(fileAt: url, format: format, password: $0) }
            }
            defer { if locked { UnlockedSources.release(url) } }
            return use(try Self.document(at: url, format: format), url)
        } catch let known as Failure { throw known }
        catch let large as DocumentTooLargeError { throw large }
        catch let locked as UnlockFailure { throw locked }
        // Copy protection is a different refusal from a missing or
        // incorrect password. Both readers supply a path-free sentence.
        catch MOBIError.copyProtected { throw Failure(message: MOBIError.copyProtected.localizedDescription) }
        catch EPUBParserError.copyProtected { throw Failure(message: EPUBParserError.copyProtected.localizedDescription) }
        catch FileImportError.noTextToRead { throw FileImportError.noTextToRead }
        catch { throw Failure(message: TMouthWording.unreadable) }
    }

    /// A file, the authenticated original in a private folder or text
    /// already decoded from a pipe. All share the same chapter reader.
    private static func document(at url: URL, format: BookFormat, suppliedText: DecodedText? = nil) throws -> Reading {
        let (markdown, names) = try MarkdownCacheService.standaloneText(at: url, format: format, suppliedText: suppliedText)
        let reading = try Reading.text(markdown, title: names.title, author: names.author, authors: names.details.authors,
                                       format: format, language: names.language)
        guard reading.chapters.contains(where: \.holdsText) else { throw FileImportError.noTextToRead }
        return reading
    }

    /// Use the app's guarded tag and chapter readers, including the Ogg
    /// header reader and the bundled helper. No player or conversion job.
    private func audio(at url: URL) throws -> Reading {
        try AsyncBridge.waitForResult(reading: url, timeLimit: AsyncBridge.audioAnalysisTimeLimit) {
            let tags = await AudioPlaybackService.extractFullMetadata(from: url)
            guard !tags.duration.isEmpty else { throw Failure(message: TMouthWording.unreadable) }
            let title = tags.title.nonBlank ?? url.deletingPathExtension().lastPathComponent
            let markers = await AudioFileMetadata.chapters(of: url)
            var headings = markers.enumerated().map { number, marker in
                Heading(level: 1, text: marker.title, chapterIndex: number)
            }
            if headings.isEmpty { headings = [Heading(level: 1, text: title)] }
            return Reading(info: Info(title: title, author: tags.artist.nonBlank ?? Book.unknownAuthor,
                                      format: .audio, headings: headings, pages: 0, pictures: 0, duration: tags.duration))
        }
    }

    /// Chapter numbers start at one, both in the output and after --chapter.
    func read(_ request: Request, _ file: Input) throws {
        let wanted = request.chapterIndex
        let source = try book(at: file.url, pipedAs: file.pipedAs)
        let count = source.info.format.isAudio ? source.info.headings.count : source.chapters.count
        if let wanted, wanted >= count { throw Failure(message: TMouthWording.chapter) }
        if request.options["--headings"] != nil {
            try headings(source.info.headings.filter { wanted == nil || $0.chapterIndex == wanted })
            return
        }
        guard !source.chapters.isEmpty else { throw FileImportError.noTextToRead }
        for (number, chapter) in source.chapters.enumerated() where wanted == nil || number == wanted {
            if wanted == nil, number > 0 { try line("") }
            try line(Self.field(Self.marked(chapter), lines: true))
        }
    }

    /// Mark headings in place, walking the reader's UTF-16 offsets once.
    /// Navigation-only entries get their own line instead of replacing text.
    static func marked(_ chapter: Chapter) -> String {
        let text = chapter.text
        var cursor = text.startIndex
        var offset = 0
        var result = ""
        for heading in chapter.headings {
            guard heading.characterOffset >= offset,
                  let index = text.utf16.index(cursor, offsetBy: heading.characterOffset - offset, limitedBy: text.endIndex),
                  let start = index.samePosition(in: text) else { continue }
            result += text[cursor..<start]
            if !result.isEmpty, !result.hasSuffix("\n") { result += "\n" }
            result += marker(heading)
            // Compare whole lines. A short title can start a longer word
            // in the paragraph that follows it. Count whole graphemes so
            // composed and decomposed spellings occupy the same place.
            let rest = text[start...]
            if !rest.hasPrefix(heading.text) || rest.dropFirst(heading.text.count).first?.isNewline == false {
                result += field(heading.text) + "\n"
            }
            offset = heading.characterOffset
            cursor = start
        }
        result += text[cursor...]
        return result
    }

    /// A level outside the display range must never size an allocation.
    private static func marker(_ heading: Heading) -> String {
        String(repeating: "#", count: min(6, max(1, heading.level))) + " "
    }

    /// Give the chapter first so a listener can use it in the next command.
    private func headings(_ entries: [Heading]) throws {
        for heading in entries {
            try line("\(heading.chapterIndex + 1). " + Self.marker(heading) + Self.field(heading.text))
        }
    }

    /// Localize field names only in the human-readable form. Preserve
    /// nulls in JSON so a missing field never means a measured zero.
    func show(_ info: Info, json: Bool) throws {
        let names = info.authorNames
        if json {
            let headings: [[String: Any]] = info.headings.map {
                ["chapter": $0.chapterIndex + 1, "level": $0.level, "offset": $0.characterOffset, "text": $0.text]
            }
            var values: [String: Any] = [
                "title": info.title, "author": names.first as Any, "format": info.format.rawValue,
                "language": info.language as Any, "duration": info.duration as Any, "pages": info.pages as Any,
                "pictures": info.pictures as Any, "headings": headings
            ]
            // Keep the old JSON shape for a single or missing author,
            // just as list and search do.
            if names.count > 1 { values["authors"] = names }
            values["id"] = info.id?.uuidString
            values["bookmarks"] = info.bookmarks?.map {
                ["number": $0.number, "chapter": $0.chapterIndex + 1, "offset": $0.characterOffset, "label": $0.label] as [String: Any]
            }
            try self.json(values)
            return
        }
        let unknown = Book.displayAuthor(Book.unknownAuthor)
        let labels = MetadataEditorWording.self
        let byline = names.count > 1 ? CountWording.list(names) : names.first ?? unknown
        let fields = [(labels.titleField, info.title), (labels.authorField, byline),
                      (labels.formatRow, info.format.displayName), (labels.languageRow, info.language ?? unknown),
                      (BookExportWording.pagesHeading, info.pages.map(String.init) ?? unknown),
                      (PictureWording.countRow, info.pictures.map(String.init) ?? unknown),
                      (labels.durationRow, info.duration ?? unknown),
                      (BookExportWording.name(of: .headings), String(info.headings.count))]
        for (key, value) in fields { try line(Self.labelled(key, value)) }
        if let marks = info.bookmarks {
            try line(Self.labelled(MenuWording.bookmarks, String(marks.count)))
            for mark in marks {
                let place = AudioEditorWording.chapterSubject(mark.chapterIndex + 1)
                try line([mark.name, place, Self.field(mark.label)].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        try headings(info.headings)
        if let id = info.id { try line(id.uuidString) }
    }
}
