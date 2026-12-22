import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - FR115: Reading the Text TextMouth Saved, Without the Book's File

/// What a text book lacks on this device while its reader shows the text
/// TextMouth saved from its file (FR115).
enum MissingBookFiles: Equatable, Sendable {
    /// Its file (its EPUB, its PDF), and nothing here could download it: sync
    /// is off, or never knew the book.
    case file
    /// Its file, which couldn't be downloaded.
    case undownloadedFile
    /// Some of its files, which couldn't be downloaded; its own file is here.
    case part
}

/// Why a text book whose file couldn't be downloaded can't be read from its
/// saved text either (FR115).
enum SavedTextRefusal: Error, Equatable {
    /// None of its text can be read on this device: the book was never
    /// fetched here, or has a password, whose text TextMouth never saves.
    case notSaved
    /// The words at the reading position aren't in the saved text, or not
    /// for certain: it is the text of another version of the book.
    case placeNotFound

    /// Why, for a debug log line.
    var logReason: String {
        switch self {
        case .notSaved: return "no saved text here" // l10n: no (debug log text)
        case .placeNotFound: return "the reading position isn't in the saved text" // l10n: no (debug log text)
        }
    }
}

/// What a reader shows and speaks about reading a book's saved text (FR115).
enum SavedTextWording {
    /// Shown while the reader does without `missing`, and spoken once as the
    /// book, titled `title`, opens.
    static func note(for missing: MissingBookFiles, title: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        // Translators: Shown in a book's reader and spoken as the book opens, after the sentence that says the book's file isn't on this device: TextMouth reads the text it saved when the file was here.
        let reading = InterfaceText.line("savedText.reading", "TextMouth is reading the text it saved.")
        return SentenceWording.joined([lacking(missing, title: title, isPhone: isPhone), reading])
    }

    /// The sentence of `note` that says what isn't on this device.
    private static func lacking(_ missing: MissingBookFiles, title: String, isPhone: Bool) -> String {
        switch missing {
        case .file:
            return fileIsNotHere(isPhone: isPhone)
        case .undownloadedFile:
            return isPhone
                // Translators: Shown in a book's reader on an iPhone and spoken as the book opens. The file is the EPUB, PDF or other file the book was added from.
                ? InterfaceText.line("savedText.undownloadedFile.phone", "This book's file isn't on this iPhone and couldn't be downloaded.")
                // Translators: Shown in a book's reader and spoken as the book opens. The file is the EPUB, PDF or other file the book was added from.
                : InterfaceText.line("savedText.undownloadedFile.mac", "This book's file isn't on this Mac and couldn't be downloaded.")
        case .part:
            return ReaderCloudWording.partNotOnThisMac(title: title, isPhone: isPhone)
        }
    }

    /// That the book's file isn't on this device, where nothing here could
    /// download it: in the note, and as why a command that reads the file
    /// can't go on (`MaintenanceFileAccess.missingFileRefusal`).
    static func fileIsNotHere(isPhone: Bool = ThisDevice.isPhone) -> String {
        isPhone
            // Translators: Shown in a book's reader on an iPhone and spoken as the book opens; also why a command that needs the file can't go on. The file is the EPUB, PDF or other file the book was added from.
            ? InterfaceText.line("savedText.file.phone", "This book's file isn't on this iPhone.")
            // Translators: Shown in a book's reader and spoken as the book opens; also why a command that needs the file can't go on. The file is the EPUB, PDF or other file the book was added from.
            : InterfaceText.line("savedText.file.mac", "This book's file isn't on this Mac.")
    }

    /// Shown after the note for a book whose pictures TextMouth shows from
    /// its file.
    static var picturesNeedTheFile: String {
        // Translators: Shown in a book's reader after the sentences that say the book's file isn't on this device.
        InterfaceText.line("savedText.pictures", "Pictures show only when the file is here.")
    }

    /// Added to why the book's download failed when its saved text can't be
    /// read either.
    static func explanation(of refusal: SavedTextRefusal) -> String {
        switch refusal {
        case .notSaved:
            // Translators: Last sentence of why a book can't open, after why its file couldn't be downloaded. "Here" is this Mac or iPhone.
            return InterfaceText.line("savedText.refusal.notSaved", "TextMouth can't open the book without its file, because its text isn't saved here.")
        case .placeNotFound:
            // Translators: Last sentence of why a book can't open, after why its file couldn't be downloaded. "Your place" is where the listener was reading. "Here" is this Mac or iPhone.
            return InterfaceText.line("savedText.refusal.placeNotFound", "TextMouth can't open the book without its file, because your place isn't in the text saved here.")
        }
    }
}

// MARK: - The Reader

/// How a reader opens a text book whose file couldn't be downloaded (FR115):
/// from the text TextMouth saved in the book's package, which Remove
/// Download leaves there, as does deleting the book's file in Finder.
///
/// The text is read as it is, and never rebuilt or indexed anew on disk
/// (`BookContentAnalysisService.loadSavedText`). The reading position must be
/// in it (`PlaceRelocator.relocateForCertain`): another device can have read
/// the book on in another version of its text. TextMouth says once that the
/// file isn't here, and the reader's screen says so until it is. An
/// audiobook plays from its file, so none of this is for one.
extension ReaderViewModel {
    /// What the reader's screen says of the files it does without; nil while
    /// the book's files are here. Of a book whose own pages the formatted
    /// text shows, it says that pictures need the file: without it, each
    /// chapter shows as TextMouth writes it.
    var savedTextNote: String? {
        guard let missingFiles else { return nil }
        let note = SavedTextWording.note(for: missingFiles, title: book.title)
        guard missingFiles != .part, FormattedBookSource.kind(of: book.format) != nil else { return note }
        return SentenceWording.joined([note, SavedTextWording.picturesNeedTheFile])
    }

    /// Opens the book from its saved text, its download having failed with
    /// `error`, or says why it can't. Loading shows meanwhile, once a saved
    /// text is found, so a book without one goes straight to the reason.
    func openSavedText(insteadOf error: BookCloudError) {
        guard beginReadingForLoad() else {
            // The move or the re-read under way opens the book from the start.
            cloudPhase = nil
            return
        }
        let bookCopy = book
        let isDataless = cloudServices.isDataless
        // Only the opening load weighs the book's record (risk 2).
        let opening = !hasOpened
        loadQueue.async { [weak self] in
            func isHere(_ url: URL) -> Bool { LocalBookFiles.availability(of: url, isDataless: isDataless) == .onThisMac }
            let read = Result<LoadedContent, Error> {
                guard isHere(MarkdownCacheService.cacheURL(for: bookCopy)) else { throw SavedTextRefusal.notSaved }
                DispatchQueue.main.async { [weak self] in self?.cloudPhase = nil }
                var loaded = try DatalessFiles.withoutDownloading {
                    try ReaderViewModel.readContent(of: bookCopy, weighingRecordedState: opening, fromSavedText: true)
                }
                loaded.missingFiles = isHere(bookCopy.bookFileURL) ? .part : .undownloadedFile
                return loaded
            }
            DispatchQueue.main.async { [weak self] in
                self?.finishOpeningSavedText(read, insteadOf: error, readFrom: bookCopy.filePath)
            }
        }
    }

    /// Shows the book once `openSavedText` has read its saved text, or why it
    /// can't open.
    private func finishOpeningSavedText(_ read: Result<LoadedContent, Error>, insteadOf error: BookCloudError, readFrom filePath: String) {
        guard !hasClosed else { return }
        switch read {
        case .success(let loaded):
            showLoadedContent(loaded, readFrom: filePath)
        case .failure(let failure) where failure is BookTextEditPending:
            // An edit under way says itself why it holds the text.
            showLoadFailure(failure, readFrom: filePath)
        case .failure(let failure):
            guard !loadAgainAfterMove(ofFilesReadAt: filePath) else { return }
            let refusal = failure as? SavedTextRefusal
            DiagnosticLog.event(
                .storage, "READER_SAVED_TEXT_REFUSED: \(book.title): \(refusal?.logReason ?? failure.localizedDescription)"
            )
            let reason = ReaderCloudFailure.download(error, savedText: refusal ?? .notSaved)
            stopOpening(
                at: .failed(reason),
                announcing: ReaderCloudWording.message(for: reason, title: book.title, provider: cloudProvider)
            )
        }
    }

    /// Takes note of what the book now shown was read without: the screen
    /// says it from now on, and it is said once. A load that found every file
    /// takes the note away.
    func noteMissingFiles(_ missing: MissingBookFiles?) {
        guard missing != missingFiles else { return }
        missingFiles = missing
        cloudSession.missingFilesWatch = nil
        guard let missing else { return }
        DiagnosticLog.event(.storage, "READER_SAVED_TEXT: \(book.title): missing \(missing)")
        if missing != .file { watchForMissingFiles() }
        saySavedTextNote()
    }

    /// Takes the note away once the book's files are on this device: Download
    /// Now or a sync brought them. The reader goes on with the text it
    /// holds, so nothing moves the listener's place.
    private func watchForMissingFiles() {
        let bookID = book.id
        cloudSession.missingFilesWatch = cloudServices.states.$states.sink { [weak self] states in
            guard let state = states[bookID], Self.isWhollyOnThisMac(state) else { return }
            self?.noteMissingFiles(nil)
        }
    }

    /// Says the note once, when the book has opened: after a moment, since
    /// VoiceOver moving into the reader's new screen would cut it off, and
    /// after what VoiceOver is saying then.
    private func saySavedTextNote() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.libraryJumpWordsDelay) { [weak self] in
            guard let self, !self.hasClosed, let missing = self.missingFiles else { return }
            let note = SavedTextWording.note(for: missing, title: self.book.title)
            #if os(iOS)
            // A result is said again when VoiceOver's own move cuts it off,
            // and never while a book plays, as one does that a finished book
            // went on to: the note is said over that one.
            guard VoiceOverAnnouncer.audioIsBusy else {
                return PhoneAnnouncer.sayResult(note, after: 0) { [weak self] in PhoneAnnouncer.canHearReader(self) }
            }
            self.announceToVoiceOverWhenQuiet(note)
            #else
            self.announceToVoiceOverAfterCurrentSpeech(note)
            #endif
        }
    }
}

// MARK: - Places in a Saved Text

extension PlaceRelocator {
    /// `relocate(_:within:movedAt:)` for a text that may not be the one the
    /// places belong to, a book's saved text read without its file (FR115),
    /// or the text of an open reader that a sync gives another device's
    /// places: a place moves only where its words are found for certain.
    ///
    /// A bookmark that only a guess would place stays as saved: the guess
    /// would be saved and synced in its stead, and the words that find it in
    /// the book's own text lost. A position that moves keeps its date, since
    /// nobody has read since; dated now, it would win over a place reached
    /// later on another device.
    /// - Throws: `SavedTextRefusal.placeNotFound` when only a guess would
    ///   place the reading position.
    static func relocateForCertain(_ places: Places, within content: DocumentContent) throws -> Outcome? {
        guard let outcome = relocate(places, within: content, movedAt: places.position?.lastUpdated ?? Date()) else { return nil }
        // A position saved without words can't be looked for: it opens at its
        // numbers, as in any text.
        if places.position?.anchor != nil, outcome.positionFinding?.isGuess == true { throw SavedTextRefusal.placeNotFound }
        var certain = outcome.places
        for (index, finding) in outcome.bookmarkFindings.enumerated() where finding.isGuess {
            certain.bookmarks[index] = places.bookmarks[index]
        }
        return Outcome(
            places: certain,
            positionFinding: outcome.positionFinding,
            bookmarkFindings: outcome.bookmarkFindings,
            skippedHeadingFindings: outcome.skippedHeadingFindings,
            counts: outcome.counts
        )
    }
}
