import Foundation
import TextMouthBase
import TextMouthParsers

/// Why an edit of a transcribed audiobook's text could not be taken into its
/// transcript (FR05).
enum TranscriptEditError: Error, Equatable {
    /// transcript.json cannot be read now: it is gone, only in the cloud,
    /// unusable, or of a layout this TextMouth does not read.
    case transcriptUnavailable
    /// Another device or editor saved transcript.json while the edit
    /// was being parsed or aligned to the recording.
    case transcriptChanged
    /// The edited text holds `found` chapters, where the audiobook has
    /// `expected`: a transcript's text keeps one chapter for each of the
    /// audio's.
    case chaptersChanged(found: Int, expected: Int)
    /// A chapter's heading in the edited text is not the one the transcript
    /// gives that chapter, or a heading was removed or added: a heading comes
    /// from the audio, so the transcript has nowhere to keep another.
    case headingChanged
    /// A chapter the transcript heard no speech in holds words besides its
    /// heading in the edited text: with no sentence to take them, they
    /// could not be kept.
    case wordsWithoutSentences
    /// The book's audio is not the audio transcribed any more, for the
    /// reason given (`TranscriptTextLoader.audioCheck`).
    case audioChanged(String)
    /// The edited text could not be indexed against the audio, for the
    /// reason given, which names a field and never quotes the text.
    case unindexable(String)
}

/// Takes the user's edit of a transcribed audiobook's text into its
/// transcript (FR05), so the edit is what the transcript says from then on.
///
/// The book's text, content.md, is written from transcript.json, and the
/// text's loader writes it again from there whenever the two disagree. So
/// an edit of content.md is laid over the transcript's sentences
/// (`TranscriptEditAlignment`): each sentence takes the words that stand for
/// it in the edit and keeps its time in the audio; a sentence whose text
/// changed drops its words' timings, which no longer fit it; a sentence the
/// edit deleted is gone; and the transcript is marked edited by the user,
/// with the date. A passage that no audio reads (FR113) is edited as a
/// sentence is.
enum TranscriptEditing {
    /// `transcript` with the edit `chapters` taken, content.md as the user
    /// saved it and parsed, laid over the book's audio index `audioIndex`
    /// (without the text's layer), whose single file, for a book of one, is
    /// `bookFileName`; and each chapter's sentences, where each lies in the
    /// edited chapter's text and when it is heard in the chapter's audio.
    /// The transcript is marked edited at `editedAt`.
    /// - Throws: `TranscriptEditError.chaptersChanged` when the edit does not
    ///   keep one chapter for each of the audio's; `.headingChanged` when a
    ///   chapter's heading is not the transcript's (renamed, removed, or
    ///   another added); `.wordsWithoutSentences` when a chapter without
    ///   sentences holds words besides its heading. Each is thrown before
    ///   any sentence is aligned, as the transcript has nowhere to keep
    ///   what these edits changed.
    static func apply(
        _ chapters: [Chapter],
        to transcript: Transcript,
        over audioIndex: BookContentIndex,
        bookFileName: String,
        editedAt: Date
    ) throws -> (transcript: Transcript, sentences: [[BookContentSentenceIndex]]) {
        let placed = TranscriptTextBuilder.placedSentences(of: transcript, over: audioIndex, bookFileName: bookFileName)
        guard chapters.count == placed.count else {
            throw TranscriptEditError.chaptersChanged(found: chapters.count, expected: placed.count)
        }
        try checkOutsideSentences(chapters, placed: placed, over: audioIndex)
        var edited = transcript
        var removed = Set<TranscriptTextBuilder.SentenceAddress>()
        var located: [[BookContentSentenceIndex]] = []
        for (chapter, sentences) in zip(chapters, placed) {
            let text = chapter.text as NSString
            // The opening passage can be the chapter title itself. Keep
            // its checked range, aligning only the body against the edit.
            let headings = headingRanges(in: chapter)
            let sharesTitle = TranscriptTextBuilder.usesTitle(sentences.first?.sentence, title: chapter.headings.first?.text ?? "")
            var ranges = TranscriptEditAlignment.ranges(
                of: sentences.dropFirst(sharesTitle ? 1 : 0).map(\.sentence.text),
                in: chapter.text,
                excluding: headings
            )
            if sharesTitle { ranges.insert(headings.first, at: 0) }
            var chapterSentences: [BookContentSentenceIndex] = []
            for (sentence, range) in zip(sentences, ranges) {
                let address = sentence.address
                guard let range else {
                    removed.insert(address)
                    continue
                }
                // A transcript's sentence is one line, a space between each
                // two words: an edit's line or paragraph break inside it
                // reads as one.
                let words = text.substring(with: range).whitespaceCollapsed
                // The offsets describe only the original passage.
                let marks = sentence.sentence.equations.flatMap { words.utf8.elementsEqual(sentence.sentence.text.utf8) ? $0 : nil }
                switch address {
                case .recorded(let file, let number): edited.files[file].sentences[number].rewrite(as: words)
                case .passage(let number):
                    edited.passages?[number].text = words
                    edited.passages?[number].equations = marks
                }
                chapterSentences.append(BookContentSentenceIndex(
                    characterOffset: range.location,
                    characterCount: range.length,
                    startMilliseconds: sentence.sentence.startMilliseconds,
                    endMilliseconds: max(sentence.sentence.endMilliseconds, sentence.sentence.startMilliseconds),
                    unrecorded: sentence.sentence.unrecorded,
                    equations: marks
                ))
            }
            located.append(chapterSentences)
        }
        if !removed.isEmpty {
            for file in edited.files.indices {
                edited.files[file].sentences = edited.files[file].sentences.enumerated()
                    .filter { !removed.contains(.recorded(file: file, sentence: $0.offset)) }
                    .map(\.element)
            }
            let passages = (edited.passages ?? []).enumerated()
                .filter { !removed.contains(.passage($0.offset)) }
                .map(\.element)
            edited.passages = passages.isEmpty ? nil : passages
        }
        edited.editedAt = editedAt
        return (edited, located)
    }

    /// Throws when `chapters`, the edited text, changes what the transcript
    /// cannot hold: text outside its sentences. Only the sentences are laid
    /// over the transcript, so a chapter's heading, which is written from the
    /// audio's chapter title, and words typed into a chapter with no
    /// sentences would be announced as taken and then lost the next time the
    /// text is written from transcript.json.
    /// - Parameters:
    ///   - chapters: The edited text's chapters, one for each of the audio's.
    ///   - placed: The transcript's sentences in each of the audio's chapters.
    ///   - audioIndex: The book's audio index, which names each chapter.
    private static func checkOutsideSentences(
        _ chapters: [Chapter],
        placed: [[TranscriptTextBuilder.PlacedSentence]],
        over audioIndex: BookContentIndex
    ) throws {
        for (number, ((chapter, sentences), audioChapter)) in zip(zip(chapters, placed), audioIndex.chapters).enumerated() {
            let ranges = headingRanges(in: chapter)
            // The one heading content.md gives the chapter, as the text
            // builder writes it.
            let expected = TranscriptTextBuilder.headingTitle(
                of: TranscriptTextBuilder.ChapterTranscript(title: audioChapter.title, sentences: []),
                number: number
            )
            // Every heading found must be that one, with white space taken as
            // one space: a heading gone (the parser then makes one up, which
            // headingRanges leaves out) or added differs from [expected].
            let found = ranges.map { range in
                (chapter.text as NSString).substring(with: range).whitespaceCollapsed
            }
            guard found == [expected] else { throw TranscriptEditError.headingChanged }
            let sharesTitle = TranscriptTextBuilder.usesTitle(sentences.first?.sentence, title: expected)
            guard sentences.count == (sharesTitle ? 1 : 0) else { continue }
            // No sentence to take words: all that is left outside the heading
            // must be white space.
            if hasWordsOutside(ranges, in: chapter.text) { throw TranscriptEditError.wordsWithoutSentences }
        }
    }

    /// Whether `text` holds anything but white space outside `ranges`.
    private static func hasWordsOutside(_ ranges: [NSRange], in text: String) -> Bool {
        var rest = text as NSString
        // Cut the ranges out from the last, so each earlier range still lies
        // where it did.
        for range in ranges.sortedStably(by: { $0.location > $1.location }) {
            rest = rest.replacingCharacters(in: range, with: "") as NSString
        }
        return rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    /// Where the headings of `chapter` lie in its text: each heading's own
    /// words, at its place, when they are there. A heading the parser made
    /// up for a chapter without one is not in the text, and is left out.
    static func headingRanges(in chapter: Chapter) -> [NSRange] {
        let text = chapter.text as NSString
        return chapter.headings.compactMap { heading in
            let length = (heading.text as NSString).length
            guard length > 0, heading.characterOffset >= 0, heading.characterOffset <= text.length - length else {
                return nil
            }
            let range = NSRange(location: heading.characterOffset, length: length)
            return text.substring(with: range) == heading.text ? range : nil
        }
    }
}

// MARK: - Taking an Edit into the Package

extension TranscriptStore {
    /// What taking an edit of a transcribed audiobook's text did (`takeEdit`).
    struct TakenEdit {
        /// The book as its record holds it now, its audio index carrying the
        /// edited text's layer.
        let committed: Book
        /// The edited text, as a reader shows it.
        let text: TranscriptText
        /// transcript.json as written with the edit: the source the next
        /// check of the text compares with.
        let source: FileFingerprint
        /// The new cache bytes if the save needed its time comments refreshed.
        let markedBytes: Data?
        /// The text cache as the listener's edit left it, before its time
        /// comments were refreshed: what a save compares its own bytes with.
        let edited: FileFingerprint
    }

    /// Takes the edit `chapters`, content.md as the user saved it, holding
    /// `markdown`, parsed, and fingerprinted as `cache`, as `book`'s
    /// transcript text (FR05): transcript.json takes the edit, laid over its
    /// sentences (`TranscriptEditing`) and marked edited `now`; the book's
    /// audio index takes the text's layer, fingerprinted with the new
    /// transcript.json as its source and the user's content.md as its cache,
    /// so no load writes the text again over the edit; and the record is
    /// saved. Only the generated time lines may change in content.md. When
    /// the record cannot take the index, undo only our own writes.
    ///
    /// Runs inside the storage work of the edit's check, and blocks while it
    /// reads and writes. `expectedSource` identifies the transcript the
    /// editor started from, when its fingerprint was available.
    /// - Returns: What was taken; nil when the book's record could not take
    ///   the index now (it is only in the cloud, or the book moved).
    /// - Throws: `TranscriptEditError`, or why a file or the record could
    ///   not be written.
    static func takeEdit(
        _ chapters: [Chapter],
        markdown: String,
        cache: FileFingerprint,
        of book: Book,
        expectedSource: FileFingerprint? = nil,
        now: Date = Date(),
        isDataless: (URL) -> Bool = DatalessFiles.isDataless,
        hasher: FingerprintHasher = .md5
    ) throws -> TakenEdit? {
        // Refuse before alignment or any file write. The editing session
        // keeps the person's full Markdown beside the book for correction.
        guard !MarkdownTranscriptTime.hasUnclosedMarker(in: markdown) else {
            throw TranscriptEditError.unindexable("unclosed time comment")  // l10n: no (debug log)
        }
        // Use one snapshot for decoding, the exchange and any rollback.
        // A save can keep the original stamp or arrive during parsing.
        let transcriptURL = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let before = PackageFileBeforeInstall(transcriptURL)
        guard let earlier = before.keptFile else { throw TranscriptEditError.transcriptUnavailable }
        if let expectedSource, hasher.digestOfData(earlier.bytes) != expectedSource.digest {
            throw TranscriptEditError.transcriptChanged
        }
        guard case .found(let transcript) = read(from: book.tmbDirectory, using: { _ in earlier.bytes }) else {
            throw TranscriptEditError.transcriptUnavailable
        }
        var audioIndex = try BookContentAnalysisService.load(book: book).index
        audioIndex.transcript = nil
        if case .changed(let reason) = TranscriptTextLoader.audioCheck(
            of: transcript.audioFiles,
            for: book,
            audioIndex: audioIndex,
            isDataless: isDataless,
            hasher: hasher
        ) {
            throw TranscriptEditError.audioChanged(reason)
        }
        // Whole seconds, as transcript.json keeps its dates.
        let editedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        let edit = try TranscriptEditing.apply(
            chapters,
            to: transcript,
            over: audioIndex,
            bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: editedAt
        )

        // An edit arriving while the audio was checked or the sentences
        // were aligned must not be overwritten by this older transcript.
        let written = try encoded(edit.transcript)
        guard let stamp = try installText(written, replacing: earlier, for: book, at: transcriptURL) else {
            throw TranscriptEditError.transcriptChanged
        }
        // The record can refuse this edit even after validation. Another
        // writer's transcript must survive either failure.
        var saved = false
        var replacement: (before: PackageFileBeforeInstall, bytes: Data)?
        defer {
            if !saved {
                if let replacement {
                    replacement.before.putBack(overDigest: FingerprintHasher.md5.digestOfData(replacement.bytes), of: book, logTag: logTag)
                }
                before.putBack(overDigest: FingerprintHasher.md5.digestOfData(written), of: book, logTag: logTag)
            }
        }
        let source = FileFingerprint(stamp: stamp, digest: hasher.digestOfData(written))
        var fingerprint = cache
        let marked = TranscriptTextBuilder.refreshingTimes(in: markdown, chapters: chapters, sentences: edit.sentences, audio: audioIndex)
        if !marked.utf8.elementsEqual(markdown.utf8) {
            // A second save made during alignment belongs to the next
            // check. Don't overwrite it, or replace a BOM the decoder hid.
            let url = MarkdownCacheService.cacheURL(for: book)
            let original = PackageFileBeforeInstall(url)
            let bytes = Data(marked.utf8)
            if let edited = original.keptBytes, edited.elementsEqual(markdown.utf8),
               let stamp = try installText(bytes, replacing: (edited, cache.stamp), for: book) {
                replacement = (original, bytes)
                fingerprint = FileFingerprint(stamp: stamp, digest: hasher.digestOfData(bytes))
            }
        }
        let text = TranscriptTextBuilder.Text(
            markdown: markdown,
            chapters: chapters,
            readingIndex: BookContentIndex.build(fromChapters: chapters, format: .markdown),
            sentences: edit.sentences
        )
        let layer = TranscriptTextBuilder.index(
            of: text,
            from: edit.transcript,
            fingerprint: TextCacheFingerprint(source: source, cache: fingerprint)
        )
        var index = audioIndex
        index.transcript = layer
        if let failure = layer.validationFailure(against: index) {
            throw TranscriptEditError.unindexable(failure)
        }
        guard let committed = try LibraryPersistenceService.saveContentAnalysis(
            for: book, index: index, cacheFormatVersion: nil
        ) else { return nil }
        saved = true
        return TakenEdit(committed: committed, text: TranscriptText(chapters: chapters, index: layer),
                         source: source, markedBytes: replacement?.bytes, edited: cache)
    }

    /// Install the transcript's text (content.md by default, or the timed
    /// transcript itself at `destination`). Write to a free name or exchange
    /// the complete file for the earlier text and check what we displaced.
    /// A save during the exchange goes right back for the next check.
    /// Stamp the staged bytes so a later save can never acquire their digest.
    /// Returns nil when the earlier text changed. A failure to write or
    /// exchange the files throws the underlying error.
    static func installText(
        _ marked: Data, replacing previous: (bytes: Data, stamp: FileStamp)?, for book: Book,
        at destination: URL? = nil,
        write: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .withoutOverwriting) },
        flush: (URL) throws -> Void = SavedFile.flushToDisk,
        swap: (URL, URL) -> Int32? = SavedFile.swapItems
    ) throws -> FileStamp? {
        let url = destination ?? MarkdownCacheService.cacheURL(for: book)
        // The swap would move a link itself. Check before and after the
        // swap in case an editor changed the item while we wrote.
        let regularStamp = PackageFileBeforeInstall.regularFileStamp
        guard previous == nil || regularStamp(url) == previous?.stamp else { return nil }
        /// A save can keep a file's size and date. Check its bytes too
        /// before undoing the exchange or removing a staged copy.
        func confirmedStamp(of bytes: Data, at file: URL) -> FileStamp? {
            PackageFileBeforeInstall.checkWrite(at: file, matching: { $0 == bytes }).confirmedStamp
        }
        // A stop just after the exchange leaves a normal local kept copy,
        // never a loose file that sync might publish as part of the book.
        let name = url.lastPathComponent + TextMouthPaths.keptTextCopyMarker + UUID().uuidString
        let staged = url.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try write(marked, staged)
        } catch {
            // A full disk leaves what fit, and Kept Copies would list it.
            // The name is new, so nobody else's file can be there.
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        var moved = false
        var disposable: Data? = marked
        defer {
            // After an exchange back, even a return to the original
            // wording can be a new save. Only our marked text may go.
            if !moved, let disposable, confirmedStamp(of: disposable, at: staged) != nil {
                try? FileManager.default.removeItem(at: staged)
            } else if !moved {
                Task { @MainActor [title = book.title] in
                    VoiceOverAnnouncer.announce(SentenceWording.labelled(title, KeptCopyWording.kept))
                }
            }
        }
        // Surface delayed write errors before replacing the editor's only
        // copy. A stop after the swap must leave the whole file on disk.
        try flush(staged)
        guard let written = regularStamp(staged) else { return nil }
        guard let previous else {
            // The file was missing at the read. Never replace an edit
            // that arrived while the transcript was being written.
            do {
                try BookExportService.moveExclusively(staged, to: url)
            } catch {
                // The exclusive move can throw an NSError that does not
                // cast to CocoaError. Only a name collision means a new
                // file arrived during this write.
                let failure = error as NSError
                guard failure.domain == NSCocoaErrorDomain, failure.code == NSFileWriteFileExistsError else {
                    throw error
                }
                return nil
            }
            moved = true
            return written
        }
        guard regularStamp(url) == previous.stamp else { return nil }
        if let code = swap(staged, url) {
            // The old file can disappear just before the exchange. A
            // full disk or locked file needs its own explanation.
            if code == ENOENT { return nil }
            throw POSIXError(errno: code)
        }
        if confirmedStamp(of: previous.bytes, at: staged) != nil {
            disposable = previous.bytes
            return written
        }
        // We displaced a competing edit. Keep it beside any newer save.
        // Exchange back only while our own version still occupies the name.
        disposable = nil
        guard confirmedStamp(of: marked, at: url) == written else { return nil }
        // If the exchange back fails, our write stands and the displaced
        // version stays as a kept copy, announced above.
        guard swap(staged, url) == nil else { return written }
        disposable = marked
        return nil
    }
}
