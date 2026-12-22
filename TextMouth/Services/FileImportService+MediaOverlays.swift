import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - A Narrated EPUB (FMT46)

extension FileImportService {
    /// An EPUB whose package document names Media Overlays, as an import has
    /// read it so far.
    struct NarratedEPUB {
        /// The book's file.
        let file: URL
        /// The file the listener chose, which the book's source names.
        let shown: URL
        let metadata: ImportedFileMetadata
        let md5Hash: String
        let folderPath: String
        /// For a file fetched from a web address, that address, which the
        /// book records in place of a source file.
        let web: WebImportOrigin?
    }

    /// What the import of an EPUB's narration came to.
    enum NarrationImport {
        /// The book is in the library folder, an audiobook of its narration.
        case audiobook(ImportedBook)
        /// The narration makes no audiobook, so the book is imported as its
        /// text, as every other EPUB is; `notice` tells the listener why, but
        /// for a book that has no narration after all.
        case text(notice: String?)
    }

    /// Imports `epub` as an audiobook of its publisher's narration (FMT46):
    /// the audio its overlays play, in their order, under the headings of the
    /// book's navigation, with the text they read as its transcript
    /// (`NarrationTranscript`).
    ///
    /// Anything that keeps the narration from being read, copied, converted,
    /// or played, a reference out of the book included, leaves the book to
    /// be imported as its text, with the reason told and logged: the text is
    /// whole without its audio.
    ///
    /// Cancel is heard only while the audio is converted, where the overlay
    /// says that it stops the book; at every other step it says that the
    /// import stops after this book (`ImportProgress`).
    /// - Throws: `ImportCancelled`, and no other error.
    static func importNarration(of epub: NarratedEPUB, run: inout ImportRun) throws -> NarrationImport {
        let title = epub.metadata.title
        do {
            try run.begin(.readingText)
            let narration = try ImportCancellation.$current.withValue(nil) {
                try EPUBNarration(ofBookAt: epub.file, title: title)
            }
            guard narration.namesRecordings else { return .text(notice: nil) }
            let counts = "\(narration.phrases.count) phrases, \(narration.sections.count) sections, " // l10n: no (debug log)
                + "\(narration.narratedLetters) letters read, \(narration.unnarratedLetters) not" // l10n: no (debug log)
            guard narration.readsTheBook else {
                DiagnosticLog.event(.import, "EPUB_NARRATION_UNUSED: \(title): \(counts)")
                // Without a phrase, the book lacks the audio its overlays name.
                return .text(notice: narration.phrases.isEmpty
                    ? NarrationImportWording.notUsed(bookTitle: title) : NarrationImportWording.readsTooLittle(bookTitle: title))
            }
            var imported = try publishAudiobook(of: narration, from: epub, run: &run)
            DiagnosticLog.event(.import, "EPUB_NARRATION: \(title): \(counts)")
            if narration.leavesMuchOut {
                imported.notice = joinedNotices(imported.notice, NarrationImportWording.leavesTextOut(bookTitle: title))
            }
            return .audiobook(imported)
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            let failure = ImportFailure(fileName: run.fileName, step: run.step, underlying: error)
            DiagnosticLog.event(.import, "EPUB_NARRATION_UNUSED: \(title): \(failure.logReason)")
            // The text's package holds the EPUB whole, its audio included, so
            // what the conversion of that audio lost is not lost to the book.
            run.lacksSound = false
            run.audioNotice = nil
            return .text(notice: SentenceWording.joined([
                NarrationImportWording.notUsed(bookTitle: title), failure.reason,
            ]))
        }
    }

    /// Makes the audiobook of `narration`, the narration of `epub`, as
    /// `importNarration(of:run:)` describes, and publishes it, staged as
    /// every import is.
    private static func publishAudiobook(
        of narration: EPUBNarration, from epub: NarratedEPUB, run: inout ImportRun
    ) throws -> ImportedBook {
        let metadata = epub.metadata
        let bookID = UUID()
        let dateAdded = Date()
        try run.begin(.preparingPackage)
        let staging = try ImportStaging.makeEmpty(publishingTo: try destinationPackageURL(
            title: metadata.title,
            author: metadata.author,
            dateAdded: dateAdded,
            bookID: bookID,
            folderPath: epub.folderPath
        ))
        defer { staging.discard() }

        try run.begin(.copying, in: staging.directory)
        let audioDirectory = try makeAudioDirectory(in: staging)
        let names = try ImportCancellation.$current.withValue(nil) {
            try narration.copyAudio(ofBookAt: epub.file, to: audioDirectory)
        }
        let sections = narration.sections.map { section in
            section.mappingClips { clip in
                var named = clip
                named.file = names[clip.file] ?? clip.file
                return named
            }
        }
        try BookManifestFile
            .encoded(AudioManifest(title: metadata.title, author: metadata.author, segments: sections))
            .write(to: AudioManifestLocation.forNewManifest(in: audioDirectory).url)

        var staged = stagedAudioBook(
            id: bookID,
            title: metadata.title,
            author: metadata.author,
            audioDirectory: audioDirectory,
            md5Hash: epub.md5Hash,
            folderPath: epub.folderPath,
            dateAdded: dateAdded,
            staging: staging,
            source: epub.shown
        )
        staged.epubLanguage = metadata.language
        if let web = epub.web {
            staged.sourceFilePath = nil
            staged.webSource = web.source
        }
        // A Cancel pressed by now stops the import after this book.
        let cancellation = ImportCancellation.current.flatMap { $0.isCancelled ? nil : $0 }
        var imported = try ImportCancellation.$current.withValue(cancellation) {
            // The publish would convert the audio itself, but it may run
            // twice, and the converter tells of a damaged track only once.
            let conversionNotice = try convertImportedAudio(
                of: &staged, in: staging, keepingOriginals: keepsOriginalsOfConvertedAudio(feedLink: nil), run: &run
            )
            let publish = { (run: inout ImportRun) in
                try publishReadableBook(staged, from: staging, run: &run, attachingTranscript: { book, index in
                    try NarrationTranscript.attach(narration, to: book, index: index)
                })
            }
            var imported: ImportedBook
            do {
                imported = try publish(&run)
            } catch let mismatch as AudioParseError {
                guard case .sectionEndsPastEnd(_, let file, _, _) = mismatch,
                      try endClipsWithTheirFiles(of: narration, in: audioDirectory) else { throw mismatch }
                DiagnosticLog.event(.import, "EPUB_NARRATION: \(metadata.title): a clip ends past the end of \(file)")
                imported = try publish(&run)
            }
            imported.notice = joinedNotices(conversionNotice, imported.notice)
            return imported
        }
        // The EPUB alone still holds the pictures, the layout, and whatever
        // the narration leaves out.
        imported.tookOnlyPartOfOriginal = true
        imported.isFromWeb = epub.web != nil
        return imported
    }

    /// Lets each clip of the manifest in `audioDirectory` that ends past its
    /// file's end play to that end, as the standard asks of a reader (EPUB
    /// Reading Systems 3.3, section 9.2.2). The files are measured only for a
    /// book that needs it, once its audio is converted.
    /// - Returns: False, with nothing changed, when a phrase of `narration`
    ///   begins past its file's end, by more than the parser allows for. The
    ///   narration was made for a longer recording, and the listener would
    ///   lose the phrase.
    private static func endClipsWithTheirFiles(of narration: EPUBNarration, in audioDirectory: URL) throws -> Bool {
        guard let found = AudioManifest.read(inAudioFolder: audioDirectory), let sections = found.manifest.segments else { return false }
        var lengths: [String: TimeInterval] = [:]
        for case (let file?, let phrases) in NarrationTranscript.phrases(of: narration, inFilesOf: sections) {
            let length = try TranscriptionPlan.duration(ofAudioFileAt: audioDirectory.appendingPathComponent(file))
            let latestStart = length + AudioBookParser.endTolerance(forFileLasting: length)
            guard phrases.allSatisfy({ $0.clip.startTime <= latestStart }) else { return false }
            lengths[file] = length
        }
        var manifest = found.manifest
        manifest.segments = sections.map { section in
            section.mappingClips { clip in
                var ended = clip
                if clip.endTime > lengths[clip.file, default: .infinity] { ended.endTime = 0 }
                return ended
            }
        }
        try BookManifestFile.encoded(manifest).write(to: found.location.url)
        return true
    }
}

// MARK: - Wording

/// What the listener is told of a narrated EPUB's import (FMT46).
enum NarrationImportWording {
    /// Said when the narration failed, before the sentence that says why, or
    /// alone when the book holds none of its audio.
    static func notUsed(bookTitle: String) -> String {
        // Translators: Notice after an EPUB book with a recorded narration was imported as an ordinary text book, since the recording is missing or failed to import. %@ is the book's title. A sentence that says why may follow.
        InterfaceText.line("narrationImport.notUsed", "“\(bookTitle)” was imported as text, because its recorded narration couldn't be used.")
    }

    /// Said when the narration reads only a small part of the book.
    static func readsTooLittle(bookTitle: String) -> String {
        // Translators: Notice after an EPUB book with a recorded narration of only a small part of its text was imported as an ordinary text book. %@ is the book's title.
        InterfaceText.line("narrationImport.readsTooLittle", "“\(bookTitle)” was imported as text, because its recorded narration reads less than half of it.")
    }

    /// Said when the audiobook lacks a good deal of the book's text.
    static func leavesTextOut(bookTitle: String) -> String {
        // Translators: Notice after an EPUB book was imported as an audiobook of the publisher's recorded narration, which doesn't read all of the book. %@ is the book's title.
        InterfaceText.line("narrationImport.leavesTextOut", "“\(bookTitle)” was imported as an audiobook of its recorded narration, which leaves out some of the text.")
    }

    /// Said when "After Importing a Book" would have deleted the EPUB, or
    /// asked, and it was kept.
    static func originalKept(bookTitle: String) -> String {
        // Translators: Notice after an EPUB book was imported as an audiobook of its recorded narration: the EPUB file was kept, though a setting would have deleted it. %@ is the book's title.
        InterfaceText.line("narrationImport.originalKept", "The original file was kept: TextMouth imported the recorded narration of “\(bookTitle)” with its words, and the file is the only copy of its pictures and layout.")
    }
}
