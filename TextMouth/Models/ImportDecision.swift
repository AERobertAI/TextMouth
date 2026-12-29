import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - Where an Import Started

/// The Library window an import started in, named by its window number
/// (`NSWindow.windowNumber`), so the questions the import raises are asked
/// in that window (TODO I01). A window number is unique among the windows
/// open at one time.
struct ImportOrigin: Hashable, Sendable {
    /// The window's number.
    let windowNumber: Int
}

// MARK: - What an Import Was Asked to Do

/// What the user asked of one import, carried by every question the import
/// raises (TODO I01), so each answer acts as that import was asked to, however
/// many other imports finish before the user gives it.
struct ImportRequest: Sendable {
    /// The Library window the import started in, which asks its questions;
    /// nil when no window started it.
    var origin: ImportOrigin?
    /// Whether the book the import adds opens in a reader once it is in the
    /// library and every question about it is answered, as for a book opened
    /// from Finder.
    var opensAfterImport = false
    /// Whether the books the import adds join the end of the reading list,
    /// as an import made at the Reading List asks (FR09): Import Book, Open
    /// Book..., Import Folder…, or New from Text while the window
    /// shows it. The books themselves go to the folder the window showed
    /// last, as they would anywhere.
    var addsToReadingList = false
    /// Whether the "After Importing a Book" setting acts on the imported
    /// files once their books are in the library: true for files the
    /// listener chose, false for working copies TextMouth made itself, such
    /// as Add from URL's downloads or the iPhone's scratch copies (B43).
    var appliesAfterImportingBehavior = true
    /// Whether the books this import adds locked are asked about once it has
    /// ended (FU10): false when the listener was asked before, or chose not
    /// to be.
    var asksAboutLockedBooks = true
    /// The cancellation the import shares with every import queued with it
    /// (`SerialImportQueue.currentCancellation`). The progress overlay's
    /// Cancel sets it, which withdraws the questions of the whole batch too
    /// (`LibraryViewModel.cancelImports()`). A request made outside the
    /// import queue has a batch of its own, which nothing cancels.
    var batch = ImportCancellation()
    /// Which file was chosen, its size and when it last changed, before the
    /// import read it. "After Importing a Book" may delete the original hours
    /// later, once a question is answered. Another file can lie at its path
    /// by then: a new edition, or a download that had only begun (B265). Nil
    /// when nobody looked, and for a folder, which is never deleted.
    var originalStamp: OriginalFileStamp?
    /// The later volumes that the archive imported was read from, which share
    /// the fate of the file it was chosen by (B281).
    var laterVolumes: [URL] = []
    /// The stamps of `laterVolumes` from before the archive read them, as
    /// `originalStamp` is of the first.
    var laterStamps: [URL: OriginalFileStamp] = [:]

    /// A typed book or recording has no other source. Its owner keeps
    /// the draft or take until this reports the actual, indexed copy.
    var authoredResult: (@MainActor @Sendable (Result<Book, Error>) -> Void)?

    /// The later volumes with their stamps, for their deletion with the first.
    var laterOriginals: [(url: URL, stamp: OriginalFileStamp?)] {
        laterVolumes.map { ($0, laterStamps[$0]) }
    }

    /// Whether the batch the import belongs to was cancelled.
    var isCancelled: Bool { batch.isCancelled }

    /// This request for the import of the file at `url`, which begins now.
    ///
    /// A file that can't be examined now could never be told from another one
    /// at its path later. It is kept, whatever "After Importing a Book" says.
    func importing(_ url: URL) -> ImportRequest {
        var request = self
        request.originalStamp = OriginalFileStamp(of: url)
        if request.originalStamp == nil, !FolderContents.isFolder(url) {
            request.appliesAfterImportingBehavior = false
        }
        return request
    }

    /// This request once the archive it imports was read from its first file
    /// and `laterVolumes`, whose stamps `stamps` are. A volume without one
    /// could never be told from another at its path later, so then "After
    /// Importing a Book" leaves every file of the set.
    func reading(laterVolumes: [URL], stamps: [URL: OriginalFileStamp]) -> ImportRequest {
        var request = self
        request.laterVolumes = laterVolumes
        request.laterStamps = stamps
        if !laterVolumes.allSatisfy({ stamps[$0] != nil }) {
            request.appliesAfterImportingBehavior = false
        }
        return request
    }

    /// This request for an archive that was not read, with the files chosen
    /// with it: they share its fate on the iPhone, and none is deleted.
    func reading(unread files: [URL]) -> ImportRequest {
        var request = self
        request.laterVolumes = files
        request.appliesAfterImportingBehavior = false
        return request
    }
}

// MARK: - One Question

/// One question an import is waiting to ask the user (TODO I01), holding
/// everything its answer acts on, captured when the import finished: the
/// books and files it is about, and the request the import was made with.
/// Answering it can never act on another import's book or file.
struct ImportDecision: Identifiable {
    /// What a question is about, and what its answer acts on.
    enum Kind {
        /// The book just imported matches one already in the library:
        /// replace that copy, keep both, or discard the new copy.
        case duplicate(DuplicateBook)
        /// A book was imported from a file that "After Importing a Book"
        /// says to ask about: delete the file, to the Trash or permanently
        /// as "Move to Trash instead of deleting" says, or keep it.
        case originalFile(OriginalFile)
        /// A ZIP archive added several books: put them in a new folder, or
        /// leave them where they are.
        case zipFolder(ZipBatch)
        /// An audiobook was imported while "Offer to transcribe after
        /// importing an audiobook" is on (FR05): transcribe it, or not now.
        /// Asked after the import's own questions, as the last of them.
        case transcriptionOffer(TranscriptionOffer)
        /// Texts typed in New from Text and never added: continue them, or
        /// not now. One question, however many there are, asked at launch
        /// and, after Not Now, as New from Text is chosen (Q30), before the
        /// empty screen it was chosen for opens.
        case textDrafts([TextDraft], before: NewFromTextModel? = nil)
    }

    /// An audiobook just imported, which TextMouth offers to transcribe
    /// (FR05).
    struct TranscriptionOffer {
        /// The book, by ID, as the library lists it: Transcribe opens the
        /// Transcribe Audio sheet for the book as the library holds it then.
        let bookID: UUID
        /// Its title, which the question names.
        let bookTitle: String
        /// How long its audio plays, in seconds, for the estimate, or nil
        /// when not known.
        let audioSeconds: TimeInterval?
    }

    /// A book imported as a copy of one already in the library.
    struct DuplicateBook {
        /// The new copy, already in a package of its own but not yet in the
        /// library.
        let book: Book
        /// The library's copy the new one matched when it was imported.
        /// Answers act on whichever copy matches when they are given
        /// (`LibraryViewModel.duplicateMatch(for:)`), since an earlier answer
        /// may have replaced this one; it names the copy only when none does.
        let existing: Book
        /// The file the new copy was imported from, when the preference may
        /// delete it once the copy is kept; nil when it must stay.
        let originalURL: URL?
        /// What the new copy is missing, told with the question so it never
        /// needs an alert of its own.
        let warning: String?
        /// What replacing does with the two copies' transcripts, when the
        /// new copy brought one from a file beside its audio (FMT23), as
        /// the question says it (`DuplicateReplacement.transcriptOutcome`).
        var transcriptOutcome: DuplicateReplacement.TranscriptOutcome = .asBefore
        /// Whether one copy is a recording of the other's words, so places
        /// move between them (`NarratedPlaces.canFollow(from:to:)`).
        var isNarratedPair = false
        /// What VoiceOver hears as the import ends, held until the new copy
        /// is really in the library (B69): said when Replace Existing or Keep
        /// Both keeps the copy, never when Cancel discards it, since an
        /// import that added no book did not "finish importing" one
        /// (`ImportProgress.endHoldingAnnouncement(_:chapterNaming:)`).
        var finishedWords: ImportEndWords?
    }

    /// The original file of a book, or of a ZIP archive's books, just added
    /// to the library.
    struct OriginalFile {
        /// The file the question offers to delete.
        let url: URL
        /// The book imported from it; nil for a ZIP archive, which can hold
        /// many.
        let bookID: UUID?
    }

    /// The books one ZIP archive added to the library.
    struct ZipBatch {
        /// The archive they came from.
        let archiveURL: URL
        /// The books, as they were added.
        let books: [Book]
        /// The library folder they were imported into, which would hold
        /// their new folder.
        let folderPath: String
        /// Whether `archiveURL` is a folder, whose whole name the new folder takes.
        var isFolder = false
    }

    /// Tells this question from every other, so an answer meant for it is
    /// never applied to the question asked after it.
    let id = UUID()
    /// What the question is about. Only `mappingBooks(_:)` changes it.
    private(set) var kind: Kind
    /// What its import was asked to do.
    let request: ImportRequest

    /// This question, the same one, with every book it holds passed through
    /// `transform`: a duplicate's new copy and the library's copy it
    /// matched, or a ZIP archive's books. A data-directory move gives them
    /// their file paths in the new data directory this way (TODO S04).
    func mappingBooks(_ transform: (Book) -> Book) -> ImportDecision {
        var mapped = self
        switch kind {
        case .duplicate(let duplicate):
            mapped.kind = .duplicate(DuplicateBook(
                book: transform(duplicate.book),
                existing: transform(duplicate.existing),
                originalURL: duplicate.originalURL,
                warning: duplicate.warning,
                transcriptOutcome: duplicate.transcriptOutcome,
                isNarratedPair: duplicate.isNarratedPair,
                finishedWords: duplicate.finishedWords
            ))
        case .originalFile, .transcriptionOffer, .textDrafts:
            // Neither holds a book's paths: an original file is outside
            // the library, and an offer names its book by ID.
            break
        case .zipFolder(let batch):
            mapped.kind = .zipFolder(ZipBatch(
                archiveURL: batch.archiveURL,
                books: batch.books.map(transform),
                folderPath: batch.folderPath,
                isFolder: batch.isFolder
            ))
        }
        return mapped
    }

    /// The book the question is about, which opens once the question is
    /// settled with the book in the library, when its import asked for that;
    /// nil for a ZIP archive's books.
    var bookID: UUID? {
        switch kind {
        case .duplicate(let duplicate):
            return duplicate.book.id
        case .originalFile(let original):
            return original.bookID
        case .zipFolder, .textDrafts:
            return nil
        case .transcriptionOffer(let offer):
            return offer.bookID
        }
    }
}

// MARK: - Answers

/// An answer to an import question (TODO I01). Each kind of question takes
/// answers of its own, and every kind takes Cancel.
enum ImportDecisionAnswer: Equatable {
    /// A duplicate: replace the library's copy with the new one.
    case replaceExisting
    /// A duplicate: keep both copies as separate books.
    case keepBoth
    /// An original file: delete it.
    case deleteOriginal
    /// A ZIP archive's books: put them in a new folder of this name, inside
    /// the folder they were imported into.
    case createFolder(named: String)
    /// An audiobook just imported: transcribe it (FR05).
    case transcribe
    /// Texts never added: return to their editors, newest first.
    case continueDrafts
    /// Any question: the sheet's Cancel, Keep, No Thanks, or Not Now, which
    /// Escape presses too. A duplicate's new copy is discarded, an original
    /// file is kept, a ZIP archive's books stay where they are, and an
    /// audiobook is left untranscribed.
    case cancel

    /// Whether this answer is one a question of `kind` takes.
    func fits(_ kind: ImportDecision.Kind) -> Bool {
        switch (self, kind) {
        case (.cancel, _),
             (.replaceExisting, .duplicate), (.keepBoth, .duplicate),
             (.deleteOriginal, .originalFile),
             (.createFolder, .zipFolder),
             (.transcribe, .transcriptionOffer), (.continueDrafts, .textDrafts):
            return true
        default:
            return false
        }
    }
}

// MARK: - Wording

/// What Replace Existing keeps of the library's copy of a duplicate, as the
/// question and its button's hint both say.
enum ReplacementKeeps {
    /// Its places and its settings: both copies are read from text, or both
    /// are recordings.
    case placesAndSettings
    /// Its places, moved to where the new copy, a recording of its words,
    /// reads them (`NarratedPlaces`).
    case placesInRecording
    /// The recording's places, now found in the text.
    case placesInText
    /// Only its place in the library: one copy is a recording and the other
    /// is read from text, and nothing leads from one to the other.
    case libraryPlace

    /// What a new copy keeps, including a switch in either direction
    /// between a text and its recording.
    init(existing: BookFormat, new: BookFormat, isNarratedPair: Bool) {
        if existing.isAudio == new.isAudio {
            self = .placesAndSettings
        } else if isNarratedPair {
            self = new.isAudio ? .placesInRecording : .placesInText
        } else {
            self = .libraryPlace
        }
    }
}

/// What the import question sheet shows, and VoiceOver speaks, for one
/// question (TODO I01), built in one place so the two always agree.
struct ImportDecisionWording: Equatable {
    /// The question's title, followed by its place among the questions
    /// asked since none was waiting when there is more than one, as in
    /// "Duplicate Book Found, 1 of 3".
    let title: String
    /// What the question asks, naming the books and files it is about.
    let message: String
    /// For a question about an original file, the words of its deletion,
    /// including its deleting button's title; nil for every other question.
    let originalFile: OriginalFileDeletionWording?
    /// For a duplicate, what replacing keeps of the existing copy, which
    /// Replace Existing's hint says too
    /// (`ImportDecisionChoiceWording.replaceExisting(keeping:)`); nil for
    /// every other question.
    let replacingKeeps: ReplacementKeeps?

    /// The title of a duplicate's question.
    static var duplicateTitle: String {
        // Translators: Title of the question asked when a book just imported matches one already in the library. Title case.
        InterfaceText.line("importDecision.duplicateTitle", "Duplicate Book Found")
    }
    /// The title of a ZIP archive's folder question.
    static var zipFolderTitle: String {
        // Translators: Title of the question asked when a ZIP archive added several books: whether to put them in a new folder. Title case.
        InterfaceText.line("importDecision.zipFolderTitle", "Create Folder for Imported Books?")
    }

    /// The wording of `decision`, the question at `position` of the `total`
    /// asked since none was waiting.
    ///
    /// - Parameters:
    ///   - matchingTitle: For a duplicate, the title of the library's copy
    ///     it matches now; nil to name the copy it matched on import.
    ///   - matchingFormat: For a duplicate, the format of the library's copy
    ///     it matches now, which with the new copy's decides what replacing
    ///     keeps; nil for the copy it matched on import.
    ///   - movesToTrash: Whether "Move to Trash instead of deleting" is on,
    ///     which decides the words of an original file's question, as it
    ///     decides where the file goes.
    ///   - existingFilesStay: For a duplicate, whether another book uses the
    ///     files of the library's copy, which then stay for it.
    init(
        for decision: ImportDecision,
        position: Int,
        total: Int,
        matchingTitle: String? = nil,
        matchingFormat: BookFormat? = nil,
        movesToTrash: Bool,
        existingFilesStay: Bool = false
    ) {
        var keeps: ReplacementKeeps?
        switch decision.kind {
        case .duplicate(let duplicate):
            title = Self.counted(Self.duplicateTitle, position: position, total: total)
            let existingFormat = matchingFormat ?? duplicate.existing.format
            keeps = ReplacementKeeps(
                existing: existingFormat, new: duplicate.book.format, isNarratedPair: duplicate.isNarratedPair
            )
            message = Self.duplicateMessage(
                duplicate,
                matchingTitle: matchingTitle ?? duplicate.existing.title,
                matchingFormat: existingFormat,
                replacedCopy: Self.replacedCopySentence(movesToTrash: movesToTrash, filesStay: existingFilesStay)
            )
            originalFile = nil
        case .originalFile(let original):
            let deletion = OriginalFileDeletionWording(
                movesToTrash: movesToTrash,
                fileName: original.url.lastPathComponent,
                otherFileNames: decision.request.laterVolumes.map(\.lastPathComponent)
            )
            title = Self.counted(deletion.confirmationTitle, position: position, total: total)
            message = deletion.confirmationMessage
            originalFile = deletion
        case .zipFolder(let batch):
            title = Self.counted(Self.zipFolderTitle, position: position, total: total)
            message = Self.zipFolderMessage(count: batch.books.count, archive: batch.archiveURL.lastPathComponent)
            originalFile = nil
        case .textDrafts:
            title = Self.counted(TextInputWording.windowTitle, position: position, total: total)
            message = TextInputWording.continueQuestion
            originalFile = nil
        case .transcriptionOffer(let offer):
            title = Self.counted(TranscriptionWording.offerQuestionTitle, position: position, total: total)
            message = TranscriptionWording.offerMessage(bookTitle: offer.bookTitle, audioSeconds: offer.audioSeconds)
            originalFile = nil
        }
        replacingKeeps = keeps
    }

    /// What VoiceOver announces when the question appears: its title, then
    /// what it asks.
    var announcement: String {
        SentenceWording.joined([SentenceWording.endingSentence(title), message])
    }

    /// What the question about a ZIP archive's books asks: how many books
    /// came from the archive named `archive`, and whether to put them in a
    /// new folder.
    private static func zipFolderMessage(count: Int, archive: String) -> String {
        // Translators: First sentence of the question asked when a ZIP archive added several books. %1$lld is the number of books and %2$@ the archive's file name.
        let imported = InterfaceText.line("importDecision.zipFolderMessage.imported", "\(number: count) books were imported from “\(archive)”.")
        // Translators: Second sentence of the question asked when a ZIP archive added several books: whether to put them in a new folder. "Them" is the books.
        let ask = InterfaceText.line("importDecision.zipFolderMessage.create", "Create a new folder to hold them?")
        return SentenceWording.joined([imported, ask])
    }

    /// `title` followed by the question's place, as in "Duplicate Book
    /// Found, 2 of 3", or `title` alone when it is the only question. A
    /// title that ends in a question mark already pauses there.
    static func counted(_ title: String, position: Int, total: Int) -> String {
        guard total > 1 else { return title }
        // A title with its own pause needs no comma, whether the question mark is ?, ؟ or ？.
        if title.endsSentence {
            // Translators: A question's title followed by its place among the questions waiting, when the title ends in a question mark. %1$@ is the title, %2$lld the question's place and %3$lld the number of questions, such as "Create Folder for Imported Books? 2 of 3".
            return InterfaceText.line("importDecision.counted", "\(title) \(number: position) of \(number: total)")
        }
        // Translators: A question's title, a comma, then its place among the questions waiting. %1$@ is the title, %2$lld the question's place and %3$lld the number of questions, such as "Duplicate Book Found, 2 of 3".
        return InterfaceText.line("common.valueCountOfCount", "\(title), \(number: position) of \(number: total)")
    }

    /// What Replace Existing keeps of the library's copy of a text book, and
    /// what it does not (ST04): the new copy takes the old one's place, its
    /// places moved to their words where those are found (a place whose
    /// words nothing finds keeps its place in the text), and an edit of the
    /// old text is kept as a copy, never laid over the new text
    /// (`DuplicateReplacement`).
    static var replacingKeepsTextSentence: String {
        // Translators: Part of the question asked about a duplicate book that is read from text: what Replace Existing keeps of the library's copy. "The existing copy" is the library's copy. A sentence about edits follows.
        let kept = InterfaceText.line("keptCopy.replacing", "Replacing keeps the existing copy's reading position and bookmarks, moved to their words in the new text where found, and its settings, folder, and place on the reading list.")
        return SentenceWording.joined([kept, KeptCopyWording.keeps])
    }

    /// What Replace Existing keeps of the library's copy of an audiobook,
    /// and what it does not (ST04): its transcript only for the same audio,
    /// and never its audio edits or an edit of its manifest (FR17), which
    /// are edits of the old copy's files; its places follow their tracks, or
    /// their times (`DuplicateReplacement.movedAudioPlaces`).
    static var replacingKeepsAudioSentence: String {
        // Translators: Part of the question asked about a duplicate audiobook: what Replace Existing keeps of the library's copy. "The existing copy" is the library's copy. A sentence about what is not kept follows.
        let kept = InterfaceText.line("importDecision.replacingKeepsAudioSentence", "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list, and its transcript when the audio is the same.")
        return SentenceWording.joined([kept, audioEditsNotKept])
    }

    /// What Replace Existing keeps of an audiobook when the new copy brought
    /// a transcript from a file beside its audio (FMT23) and the existing
    /// copy's transcript is kept over it (`DuplicateReplacement.TranscriptOutcome.keepsExisting`).
    static var replacingKeepsAudioOverBroughtTranscriptSentence: String {
        // Translators: Part of the question asked about a duplicate audiobook whose new copy came with a transcript file beside its audio: Replace Existing keeps the library copy's own transcript over that file. "The existing copy" is the library's copy. A sentence about what is not kept follows.
        let kept = InterfaceText.line("importDecision.keepsAudioOverTranscript", "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list, and its transcript when the audio is the same, rather than the transcript file found beside the new copy's audio.")
        return SentenceWording.joined([kept, audioEditsNotKept])
    }

    /// What Replace Existing keeps of an audiobook when the transcript the
    /// new copy brought from a file beside its audio takes the place of the
    /// existing copy's (`DuplicateReplacement.TranscriptOutcome.broughtReplacesExisting`).
    static var replacingWithBroughtTranscriptSentence: String {
        // Translators: Part of the question asked about a duplicate audiobook whose new copy came with a transcript file beside its audio: what Replace Existing keeps of the library's copy. "The existing copy" is the library's copy. Sentences about the transcript and what is not kept follow.
        let kept = InterfaceText.line("importDecision.replacingWithTranscriptKeeps", "Replacing keeps the existing copy's reading position, bookmarks, settings, folder, and place on the reading list.")
        // Translators: Part of the question asked about a duplicate audiobook: the transcript file found beside the new copy's audio takes the place of the library copy's transcript.
        let transcript = InterfaceText.line("importDecision.replacingWithTranscriptReplaces", "The transcript file found beside the new copy's audio replaces the existing copy's transcript.")
        return SentenceWording.joined([kept, transcript, audioEditsNotKept])
    }

    /// What every sentence of what Replace Existing keeps of an audiobook
    /// ends with.
    private static var audioEditsNotKept: String {
        // Translators: Last sentence of what Replace Existing keeps of a duplicate audiobook: the library copy's edits of its audio or of its manifest are lost.
        InterfaceText.line("importDecision.audioEditsNotKept", "Edits of its audio or of its manifest are not kept.")
    }

    /// What Replace Existing keeps when one copy is an audiobook and the
    /// other is not (ST04): only the book's place in the library. A place in
    /// a text means nothing in a recording, and a recording's speed nothing
    /// to a voice, so the position, the bookmarks with the notes the user
    /// wrote in them, and the settings stay behind (`DuplicateReplacement.carriedBook`),
    /// and the question says so plainly, so Keep Both can keep them. It
    /// tells the copies apart by how TextMouth reads them, never calling one
    /// "not an audiobook": a DAISY talking book, which TextMouth reads from
    /// its text, is an audiobook to its owner (ST04 verify, finding 2).
    static var replacingAcrossKindsSentence: String {
        // Translators: Part of the question asked about a duplicate where one copy is an audiobook played from a recording and the other is read aloud from text: what Replace Existing keeps of the library's copy. "The existing copy" is the library's copy.
        InterfaceText.line("importDecision.replacingAcrossKindsSentence", "One copy is played from a recording and the other is read aloud from text, so replacing keeps only the existing copy's folder and place on the reading list, not its reading position, bookmarks and their notes, or settings.")
    }

    /// What Replace Existing keeps of a copy read from text when the new one
    /// is a recording of its words, as a narrated EPUB is (FU83): its places,
    /// moved to where they are read or to an estimated time (`NarratedPlaces`), but not its voice and speed.
    static var replacingWithNarrationSentence: String {
        // Translators: What Replace Existing keeps when an audiobook replaces its text version. A bookmark or reading position may move to an estimated time if TextMouth can't match the words.
        InterfaceText.line("importDecision.replacingWithNarrationSentence", "The new copy plays the book's recording. Replacing the text copy moves your reading position and bookmarks to matching words or estimated times. You keep your bookmark notes, folder and place on the reading list. Settings for this book don't carry over.")
    }

    /// Both the question and the Replace Existing hint say how a time in
    /// the recording becomes a place in the text.
    static var movesToText: String {
        // Translators: When the listener replaces a narrated book with its text, some words may be missing.
        InterfaceText.line("importDecision.movesToText", "Your reading position and bookmarks move to matching words or estimated places in the text.")
    }

    /// What the listener keeps when choosing text in place of a recording.
    static var replacingRecordingSentence: String {
        // Translators: What Replace Existing keeps when the incoming text replaces an audiobook. The next sentence describes how the places move.
        let kept = InterfaceText.line("importDecision.replacingRecording", "The text replaces the recording. You keep your bookmark notes, folder and place on the reading list. Settings for this book don't carry over.")
        return SentenceWording.joined([kept, movesToText])
    }

    /// What Replace Existing keeps of the library's copy, in the format
    /// `existing`, for a new copy in the format `new`: chosen from both
    /// kinds, never promising what `DuplicateReplacement.carriedBook` drops.
    /// For two audiobooks, `transcript` says what becomes of a transcript
    /// the new copy brought from a file beside its audio (B1).
    /// `isNarratedPair` is `DuplicateBook.isNarratedPair`.
    static func replacingKeepsSentence(
        existing: BookFormat,
        new: BookFormat,
        transcript: DuplicateReplacement.TranscriptOutcome = .asBefore,
        isNarratedPair: Bool = false
    ) -> String {
        switch ReplacementKeeps(existing: existing, new: new, isNarratedPair: isNarratedPair) {
        case .libraryPlace: return replacingAcrossKindsSentence
        case .placesInRecording: return replacingWithNarrationSentence
        case .placesInText: return replacingRecordingSentence
        case .placesAndSettings: break
        }
        guard new.isAudio else { return replacingKeepsTextSentence }
        switch transcript {
        case .asBefore: return replacingKeepsAudioSentence
        case .keepsExisting: return replacingKeepsAudioOverBroughtTranscriptSentence
        case .broughtReplacesExisting: return replacingWithBroughtTranscriptSentence
        }
    }

    /// Where the library's copy goes once replaced. In the Trash its files
    /// can be put back, but never as a book of the library again: its
    /// record names the book the new copy now is, which no launch adopts a
    /// second time (`FileImportService.adoptOrphanedTMBPackages`), so the
    /// Trash's sentence says so rather than promise a recovery. Deleted,
    /// the files go in a removal's own words (`RemovalMode`). Files that
    /// another book uses stay for it (`filesStay`), whatever the setting.
    static func replacedCopySentence(movesToTrash: Bool, filesStay: Bool = false) -> String {
        guard !filesStay else {
            // Translators: Part of the question asked about a duplicate book, when replacing the library's copy leaves its files on the disk: two books in the library are kept in one folder there, and the other one still needs them.
            return InterfaceText.line("importDecision.replacedCopySentence.stay", "The existing copy's files stay because another book in your library uses them.")
        }
        guard !movesToTrash else {
            // Translators: Part of the question asked about a duplicate book: where the library's copy goes when replaced and files go to the Trash.
            return InterfaceText.line("importDecision.replacedCopySentence.putting", "The existing copy's files go to the Trash, but putting them back won't return that copy to your library.")
        }
        // Translators: Part of the question asked about a duplicate book: where the library's copy goes when replaced and files are deleted permanently.
        return InterfaceText.line("importDecision.replacedCopySentence.permanently", "The existing copy's files are deleted permanently and cannot be recovered.")
    }

    /// What a duplicate's question asks: which file matches which book, the
    /// choice, what Replace Existing keeps and does not (ST04), in the words
    /// of both copies' kinds (the matching copy's is `matchingFormat`),
    /// where the old copy goes (`replacedCopy`), and, for an incomplete copy,
    /// what it lacks, so it never replaces a complete copy unannounced. The
    /// new copy is named by the file it came from, or by its title when it
    /// came from no file.
    private static func duplicateMessage(
        _ duplicate: ImportDecision.DuplicateBook,
        matchingTitle: String,
        matchingFormat: BookFormat,
        replacedCopy: String
    ) -> String {
        let newCopy = duplicate.book.sourceFilePath
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent }
            ?? duplicate.book.title
        // Translators: First paragraph of the question asked when a book just imported matches one in the library. %1$@ is the new copy's file name (or its title when it came from no file) and %2$@ the title of the library's copy.
        let choice = InterfaceText.line("importDecision.choice", "“\(newCopy)” matches “\(matchingTitle)”, already in your library. Replace the existing copy, or keep both as separate books?")
        let kept = replacingKeepsSentence(
            existing: matchingFormat,
            new: duplicate.book.format,
            transcript: duplicate.transcriptOutcome,
            isNarratedPair: duplicate.isNarratedPair
        )
        // Paragraphs: the choice, what is kept and where the old copy goes,
        // and, for an incomplete copy, what it lacks.
        var paragraphs = [choice, SentenceWording.joined([kept, replacedCopy])]
        if let warning = duplicate.warning {
            // Translators: First sentence of the last paragraph of the question asked about a duplicate book whose new copy is missing chapters, pages, pictures, or its contents list. What it lacks follows.
            let incomplete = InterfaceText.line("importDecision.incomplete", "The copy just imported is incomplete.")
            paragraphs.append(SentenceWording.joined([incomplete, warning]))
        }
        return paragraphs.joined(separator: "\n\n")
    }
}

/// What the library says about the new copies of duplicates, apart from the
/// question itself (`ImportDecisionWording`): the launch's discard of a copy
/// whose question was never answered, and the refusals of an answer that
/// cannot keep a copy. Every sentence names the book, so several in a row
/// are told apart, and none names a file the listener has never seen.
enum DuplicateCopyWording {
    /// A recording has room for just one original take. Both can stay in
    /// the library if the listener keeps the two books separately.
    static func differentTakes(bookTitle: String) -> String {
        let keepBoth = ImportDecisionChoiceWording.keepBoth.title
        // Translators: Replace Existing stopped. %1$@ is the book title. The original takes are the recordings before editing. %2$@ is the Keep Both button.
        return InterfaceText.line("duplicateCopy.differentTakes", "The two copies of “\(bookTitle)” have different original takes. Choose \(keepBoth) to keep both books.")
    }

    /// What Keep Both and Replace Existing say, keeping the question, while
    /// the library can't be reached (its drive dropped off while the question
    /// waited): "The library can't be reached right now, so TextMouth can't
    /// keep the new copy of “Atlas of Tides”. Answer again once the library
    /// is back." The copy is intact, so Cancel is not offered.
    static func libraryUnreachable(bookTitle: String) -> String {
        // Translators: What the duplicate question says when Keep Both or Replace Existing is chosen while the library cannot be reached. %@ is the new copy's title.
        InterfaceText.line("duplicateCopy.libraryUnreachable", "The library can't be reached, so TextMouth can't keep the new copy of “\(bookTitle)”. Answer again once it is back.")
    }

    /// What they say when the new copy's package is gone while its question
    /// waited (taken by the launch of another Mac sharing the library, or in
    /// Finder): "The files of the new copy of “Atlas of Tides” are no longer
    /// in the library, so it can't be kept. Choose Cancel, then import the
    /// file again." The file the copy came from, which an unanswered copy
    /// never deletes, can be imported again.
    static func copyGone(bookTitle: String) -> String {
        // Translators: What the duplicate question says when the new copy's files are gone while the question waited. %@ is the new copy's title. "Cancel" is the sheet's Cancel button.
        InterfaceText.line("duplicateCopy.copyGone", "The files of the new copy of “\(bookTitle)” are no longer in the library, so it can't be kept. Choose Cancel, then import the file again.")
    }

    /// What Keep Both says when the mark that the copy waits for an answer
    /// could not be taken off it: "TextMouth could not keep the new copy of
    /// “Atlas of Tides”. Choose Cancel to discard the copy, then import the
    /// file again."
    static func markerStays(bookTitle: String) -> String {
        // Translators: What the duplicate question says when Keep Both could not take the waiting mark off the new copy. %@ is the new copy's title. "Cancel" is the sheet's Cancel button.
        InterfaceText.line("duplicateCopy.markerStays", "TextMouth could not keep the new copy of “\(bookTitle)”. Choose Cancel to discard the copy, then import the file again.")
    }

    /// What an answer says, keeping its question, while the answer to a
    /// question is being carried out off the main actor (Replace Existing of
    /// a book that takes a while to read again): no other answer acts
    /// meanwhile.
    static var answerUnderWay: String {
        // Translators: What an import question says when it is answered again while the previous answer is still being carried out.
        InterfaceText.line("duplicateCopy.answerUnderWay", "TextMouth is still carrying out your last answer. Wait until it finishes.")
    }

    /// What VoiceOver hears as Replace Existing begins for the book titled
    /// `bookTitle`, which can take a moment (a long braille book is read
    /// again in the braille file characters it was read in): the sheet's
    /// buttons are dimmed until the answer is done.
    static func replacing(bookTitle: String) -> String {
        // Translators: VoiceOver announcement as Replace Existing begins for a duplicate book; the sheet's buttons are dimmed until it is done. %@ is the book's title.
        InterfaceText.line("duplicateCopy.replacing", "Replacing “\(bookTitle)”. This can take a moment.")
    }

    /// Why what would rewrite the text of the book titled `bookTitle`, or
    /// replace it again, waits while Replace Existing makes the new copy
    /// ready to take its place (`LibraryViewModel.readingAgainRefusal(of:)`):
    /// a second re-read of it, Edit Text, Redo Text Extraction, a second
    /// replacement, and a reader opening it.
    static func replacingRefusal(bookTitle: String) -> String {
        // Translators: Why an action on a book is refused while Replace Existing makes the new copy ready, such as Edit Text or opening the book. %@ is the book's title.
        InterfaceText.line("duplicateCopy.replacingRefusal", "TextMouth is replacing “\(bookTitle)” with the new copy. Try again when that finishes.")
    }

    /// What Replace Existing says, keeping the question, when the library's
    /// copy of the book titled `bookTitle` changed while the new copy was
    /// being made ready to take its place: what the replacement carried over
    /// would be out of date. Both copies are left as they are.
    static func changedWhileReplacing(bookTitle: String) -> String {
        // Translators: What the duplicate question says when the library's copy changed while the new copy was being made ready. %@ is the book's title. "Replace Existing" is a button of the question.
        InterfaceText.line("duplicateCopy.changedWhileReplacing", "“\(bookTitle)” changed while it was being replaced, so TextMouth left both copies as they are. Choose Replace Existing again.")
    }

    /// The title of the alert that tells of copies the launch moved to the
    /// Trash.
    static var unansweredTrashedTitle: String {
        // Translators: Title of the alert that tells of new copies of duplicate books that the launch moved to the Trash. Title case.
        InterfaceText.line("duplicateCopy.unansweredTrashedTitle", "Duplicate Copies Moved to the Trash")
    }

    /// What the launch says once it has moved the new copies of `titles`
    /// to the Trash, because the question whether to keep each as a
    /// duplicate was never answered: "TextMouth moved the new copy of Atlas
    /// to the Trash, because the question whether to keep it as a duplicate
    /// was never answered before TextMouth closed. To get it back, open the
    /// Trash and choose Put Back." Up to three books are named; more are
    /// counted.
    static func unansweredTrashed(titles: [String]) -> String {
        switch titles.count {
        case 1:
            // Translators: Alert after the launch moved the new copy of one duplicate book to the Trash, because its question was never answered. %@ is the book's title. "Put Back" is Finder's command in the Trash.
            return InterfaceText.line("duplicateCopy.unansweredTrashed.question", "TextMouth moved the new copy of “\(titles[0])” to the Trash, because the question whether to keep it as a duplicate was never answered before TextMouth closed. To get it back, open the Trash and choose Put Back.")
        case 2...3:
            let listed = CountWording.list(titles.map { "“\($0)”" })
            // Translators: Alert after the launch moved the new copies of two or three duplicate books to the Trash, because their questions were never answered. %@ is their titles in curly quotes, listed as a sentence lists them. "Put Back" is Finder's command in the Trash.
            return InterfaceText.line("duplicateCopy.unansweredTrashed.questions", "TextMouth moved the new copies of \(listed) to the Trash, because the questions whether to keep them as duplicates were never answered before TextMouth closed. To get them back, open the Trash and choose Put Back.")
        default:
            // Translators: Alert after the launch moved the new copies of four or more duplicate books to the Trash, because their questions were never answered. %lld is the number of books. "Put Back" is Finder's command in the Trash.
            return InterfaceText.line("duplicateCopy.unansweredTrashed.other", "TextMouth moved \(number: titles.count) new copies of duplicate books to the Trash, because the questions whether to keep them as duplicates were never answered before TextMouth closed. To get them back, open the Trash and choose Put Back.")
        }
    }
}

/// What an import tells the listener of an archive from which it made one
/// book, a DAISY book or an audiobook, while the archive keeps something the
/// book lacks. The lines' IDs are from when only a DAISY archive did (B268).
enum ArchiveLeftoversWording {
    /// Say why the archive stayed when the preference would have deleted
    /// it or asked. A DAISY transcript may cover only part of the text.
    /// Name any other books separately, whichever sentence came first.
    static func originalKept(bookTitle: String, leftovers: ArchiveLeftovers) -> String {
        let name = leftovers.archiveName
        let lead = if leftovers.importedTimedText {
            // Translators: TextMouth saved the words timed to the recording of a DAISY book. The archive may also contain passages without audio. %1$@ is the book's title and %2$@ the archive's file name.
            InterfaceText.line("daisyArchive.originalKept.timedText", "TextMouth imported the audio of “\(bookTitle)” with its timed text and kept the archive “\(name)” in case it holds more text.")
        } else if leftovers.holdsText {
            // Translators: Notice after the audio of a DAISY book was imported from an archive that keeps its text, so the original file was kept. %1$@ is the book's title and %2$@ the archive's file name.
            InterfaceText.line("daisyArchive.originalKept.audio", "The original file was kept: TextMouth imported the audio of “\(bookTitle)” from the archive “\(name)”, and the archive is the only copy of its text.")
        } else if let list = leftovers.trackList {
            // Translators: A spreadsheet supplied the audiobook's track list. The original archive was kept so the listener can still read the entire spreadsheet. %1$@ is the spreadsheet file, %2$@ the book title and %3$@ the archive file.
            InterfaceText.line("audioArchive.originalKept.trackList", "TextMouth used “\(list)” as the track list for “\(bookTitle)” and kept the archive “\(name)” so you can read the whole spreadsheet.")
        } else if leftovers.isOfDAISYBook {
            // Translators: Notice after one DAISY book was imported from an archive of other books, so the original file was kept. %1$@ is the book's title and %2$@ the archive's file name. A sentence about the other books follows.
            InterfaceText.line("daisyArchive.originalKept.book", "The original file was kept: TextMouth imported only the DAISY book “\(bookTitle)” from the archive “\(name)”.")
        } else {
            // Translators: Notice after the audio tracks in an archive were imported as one audiobook, so the original file was kept: the archive also holds another book, or a transcript that wasn't attached to the audiobook. %1$@ is the audiobook's title and %2$@ the archive's file name. A sentence about the other books or the transcript follows.
            InterfaceText.line("daisyArchive.originalKept.tracks", "The original file was kept: TextMouth imported only the audiobook “\(bookTitle)” from the archive “\(name)”.")
        }
        return SentenceWording.joined(leftovers.otherBooks.isEmpty ? [lead] : [lead, notImported(leftovers.otherBooks)])
    }

    /// What an archive, a ZIP or any other, holds beside the one book imported from it and
    /// TextMouth didn't import, by `names`, the first few by name (`CountWording.quotedNames(_:)`).
    static func notImported(_ names: [String]) -> String {
        // Translators: Two sentences about an archive (a ZIP, RAR, 7z or tar file) that holds other files than the DAISY book or audiobook that was imported from it. %@ is one or more names of files or folders in curly quotes, listed as a sentence lists them. After importing one book, they follow the sentence that the original file was kept; in the alert about a batch of books, the name of the book's folder or file and a colon come first. Unpacking takes the files out of the archive.
        InterfaceText.line("daisyArchive.notImported", "Not imported from the archive: \(CountWording.quotedNames(names)). To import the rest, unpack the archive.")
    }
}
