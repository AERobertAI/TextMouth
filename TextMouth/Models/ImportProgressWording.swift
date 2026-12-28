import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the imports under way (FR10), kept in one place so the
/// Library window's import overlay, VoiceOver, and the tests say the same
/// thing.
///
/// Every text is localized (FR34): a whole sentence for each case, a count
/// inside a sentence with its own plural forms, and a total that names what
/// it counts is a phrase of its own ("10 books processed") that the
/// "3 of ..." line carries whole.
enum ImportProgressWording {
    /// The import overlay's title, which VoiceOver reads first.
    static var title: String {
        // Translators: Title of the overlay that shows the imports under way. VoiceOver reads it first.
        InterfaceText.line("importProgress.title", "Importing Books")
    }

    /// What the overlay says as a ZIP import starts, before its archive is
    /// opened.
    static var startingArchive: String {
        // Translators: Line of the import overlay as a ZIP import starts, before its archive is opened. Ends with an ellipsis written as three full stops, which says the work goes on.
        InterfaceText.line("importProgress.startingArchive", "Extracting archive...")
    }

    /// The overlay's line while a chosen folder is looked through for books.
    static var lookingThroughFolder: String {
        // Translators: Line of the import overlay while TextMouth looks through a folder chosen to import, to find the books in it. Ends with an ellipsis written as three full stops, which says the work goes on.
        InterfaceText.line("importProgress.lookingThroughFolder", "Looking through the folder...")
    }

    /// Why a book that lies loose in a folder among other files was left out.
    static var looseBookUnsure: String {
        // Translators: Why a book was not imported: its unpacked files lie in a folder among other files, and the app can't tell which files are the book's. Follows the folder's name and a colon. A second sentence says what to do.
        let unsure = InterfaceText.line("importProgress.looseBookUnsure", "An unpacked book lies among other files here, and TextMouth can’t tell which files are its own.")
        // Translators: What to do about an unpacked book that lies among other files: the folder is a folder on the disk.
        let advice = InterfaceText.line("importProgress.looseBookAdvice", "Put the book’s files into a folder of their own, then import that folder.")
        return SentenceWording.joined([unsure, advice])
    }

    // MARK: - The Overlay's Lines

    /// `done` of a total that names what it counts, `total`: "3 of 10 books
    /// processed" (`CountWording.part(_:of:)`, in TextMouthBase).
    static func part(_ done: Int, of total: String) -> String {
        CountWording.part(done, of: total)
    }

    /// The books done of the total, as the overlay's count says it:
    /// "3 of 10 books processed", and for one book "0 of 1 book processed"
    /// (REV13; it said "0 of 1 books processed"). A book skipped as a
    /// duplicate, or one that failed, is processed too.
    static func count(done: Int, of total: Int) -> String {
        // Translators: The total of the import overlay's count: how many books are being imported, whether each is done, skipped as a duplicate, or failed. %lld is the number of books. Follows "3 of".
        part(done, of: InterfaceText.line("importProgress.count", "\(number: total) books processed"))
    }

    /// How far the extraction of the archive named `archive`, the archive
    /// imported or one found inside it, has got, by its items and by the
    /// bytes they declare: "Extracting “Library Export.zip”: 120 of 300
    /// items, 1.2 GB of 3.4 GB...".
    static func extracting(archive: String, progress: ArchiveExtractionProgress) -> String {
        // Translators: Line of the import overlay while an archive is extracted. %1$@ is the archive's name and %2$@ how far the extraction has got, such as "120 of 300 items, 1.2 GB of 3.4 GB". Ends with an ellipsis written as three full stops.
        InterfaceText.line("importProgress.extracting", "Extracting “\(archive)”: \(extracted(progress))...")
    }

    /// How far an extraction has got, by its items and by the bytes they
    /// declare: "120 of 300 items, 1.2 GB of 3.4 GB". An archive declaring
    /// no bytes, folders and empty files alone, is counted by its items
    /// alone.
    static func extracted(_ progress: ArchiveExtractionProgress) -> String {
        // Translators: The total of an archive extraction's count: how many items (files and folders) the archive holds. %lld is the number of items. Follows "120 of".
        let items = part(progress.entriesDone, of: InterfaceText.line("common.countItems", "\(number: progress.entries) items"))
        guard progress.bytes > 0 else { return items }
        // Translators: How many bytes of an archive's declared total have been extracted. %1$@ is the size done and %2$@ the total size, each with its unit, such as "1.2 GB of 3.4 GB".
        let bytes = InterfaceText.line("common.valueOfValue", "\(size(progress.bytesDone)) of \(size(progress.bytes))")
        return SentenceWording.commaJoined([items, bytes])
    }

    /// `bytes` as a size, as the archive messages write sizes, in decimal
    /// units as Finder does (`ArchiveFigures.size`), but in figures from the
    /// start: "0 bytes" rather than "Zero KB", since the size counts up
    /// from nothing. VoiceOver reads "1.2 GB" as gigabytes.
    static func size(_ bytes: Int64) -> String {
        bytes.interfaceFileSize(spellsOutZero: false)
    }

    /// The book a ZIP batch is importing and the step it is at: "Book 3 of
    /// 100: “Moby Dick.epub”, reading its text". `name` is the book's file,
    /// or a DAISY book's folder, as the archive names it.
    static func book(_ name: String, number: Int, of total: Int, step: ImportStep) -> String {
        // Translators: Line of the import overlay for one book of a ZIP batch. %1$lld is the book's place in the batch, %2$lld the number of books, %3$@ the book's file name, and %4$@ what is being done to it, such as "reading its text".
        InterfaceText.line("importProgress.book.numberOfTotal", "Book \(number: number) of \(number: total): “\(name)”, \(self.step(step))")
    }

    /// The one book an import is bringing in, a file or an archive holding
    /// one book, and the step it is at: "“Moby Dick.epub”, reading its text";
    /// with how far the extraction of an archive holding one audiobook has
    /// got, while it is extracted: "“Harbor Talks.zip”, extracting the
    /// archive: 12 of 30 items, 120 MB of 340 MB" (FR10).
    static func book(_ name: String, step: ImportStep, extraction: ArchiveExtractionProgress? = nil) -> String {
        guard let extraction else {
            // Translators: Line of the import overlay for the one book being imported. %1$@ is the book's file name and %2$@ what is being done to it, such as "reading its text".
            return InterfaceText.line("importProgress.book.quote", "“\(name)”, \(self.step(step))")
        }
        // Translators: Line of the import overlay for an archive holding one audiobook, while it is extracted. %1$@ is the archive's file name, %2$@ the step, such as "extracting the archive", and %3$@ how far the extraction has got, such as "12 of 30 items, 120 MB of 340 MB".
        return InterfaceText.line("importProgress.book.colon", "“\(name)”, \(self.step(step)): \(extracted(extraction))")
    }

    /// How long a book must have been under way before the overlay says how
    /// long: most books take a second or two, and the time on them would
    /// only flash by (FR10).
    static let timeOnBookShownAfter: TimeInterval = 10
    /// The step the time on a book moves in, so what VoiceOver reads and a
    /// braille display shows changes every few seconds rather than every
    /// second, as the reader's cloud download counts its wait.
    static let timeOnBookStep: TimeInterval = 5

    /// How long the book under way has taken, once that is long enough to
    /// say: "1 minute, 5 seconds on this book", counted down to whole
    /// `timeOnBookStep`s; nil before `timeOnBookShownAfter`. A book that
    /// never leaves its step shows here as a time that keeps growing.
    static func timeOnBook(_ seconds: TimeInterval) -> String? {
        guard seconds.isFinite, seconds >= timeOnBookShownAfter else { return nil }
        let stepped = (seconds / timeOnBookStep).rounded(.down) * timeOnBookStep
        // Translators: Line of the import overlay: how long the book under way has taken. %@ is the time in words, such as "1 minute, 5 seconds".
        return InterfaceText.line("importProgress.timeOnBook", "\(TimeFormatting.spoken(stepped)) on this book")
    }

    /// `step` as the phrase that follows a book's name: the words a failure
    /// names the step by (`ImportStep.activity`), begun in lowercase, as in
    /// "reading its text" or "copying it into the library".
    static func step(_ step: ImportStep) -> String {
        let phrase = step.phrase
        switch step {
        // Converting a book of several tracks counts them, as in
        // "converting its audio: 12 of 176 tracks"; one file needs no count.
        case let .convertingImportedAudio(done, total) where total > 1:
            return SentenceWording.labelled(phrase, tracks(done: done, of: total))
        // Naming a talking book's chapters from its audio counts them as
        // well, as in "naming its chapters from the audio: 12 of 40 chapters"
        // (FMT63); one chapter needs no count.
        case let .namingChapters(done, total) where total > 1:
            return SentenceWording.labelled(phrase, chapters(done: done, of: total))
        // Reading a book of several pictured pages counts them the same way,
        // as in "reading its text: 3 of 12 pages" (FMT34); one picture needs
        // no count.
        case let .readingPages(done, total) where total > 1:
            return SentenceWording.labelled(phrase, pages(done: done, of: total))
        default:
            return phrase
        }
    }

    /// The tracks converted of a book's total: "12 of 176 tracks", or "0 of
    /// 1 track", as an import's line and the library's conversion say it.
    static func tracks(done: Int, of total: Int) -> String {
        // Translators: The total of a count of audio tracks, such as the tracks of a book converted at import. %lld is the number of tracks. Follows "12 of".
        part(done, of: InterfaceText.line("importProgress.tracks", "\(number: total) tracks"))
    }

    /// The chapters named of a talking book's total: "12 of 40 chapters", as
    /// an import's line says it while the chapters are named from the audio.
    static func chapters(done: Int, of total: Int) -> String {
        part(done, of: BookTextEditWording.chapters(total))
    }

    /// The pages read of a book's total: "3 of 12 pages", as an import's line
    /// says it (`PageImageWording.pages(done:of:)`, with the parsers).
    static func pages(done: Int, of total: Int) -> String {
        PageImageWording.pages(done: done, of: total)
    }

    /// `words` with their first letter in lowercase, to follow other words
    /// in a sentence, as the feed downloads' announcements use it too.
    static func lowercasedFirst(_ words: String) -> String {
        words.lowercasingFirstLetter
    }

    /// The time a batch has left, as the overlay says it once a book is
    /// done, and the feed downloads section once a download is: "About 4
    /// minutes left", or "Less than a minute left". The estimate is rounded
    /// first (`TimeLeftEstimate.rounded(_:)`).
    static func timeLeft(_ seconds: TimeInterval) -> String {
        let rounded = TimeLeftEstimate.rounded(seconds)
        guard rounded > 0 else {
            // Translators: Line of the import overlay and the feed downloads: the time left is under a minute.
            return InterfaceText.line("importProgress.timeLeft.minute", "Less than a minute left")
        }
        // Translators: Line of the import overlay and the feed downloads: the estimated time left. %@ is the time in words, such as "4 minutes".
        return InterfaceText.line("importProgress.timeLeft.about", "About \(TimeFormatting.spoken(rounded)) left")
    }

    /// When Cancel, pressed now, stops what the overlay shows (B60).
    enum CancelEffect: Equatable {
        /// Before a book starts or while its reader is still unknown.
        case atNextStep
        /// A book is under way that finishes first, as a batch's book does:
        /// the import stops after it.
        case afterThisBook
        /// The book under way is stopped at once and discarded, as a
        /// conversion's is, and the import ends with it.
        case stopsNow
    }

    /// What the overlay says once Cancel is pressed, in place of the time
    /// left: when the import stops (`CancelEffect`), which the book under
    /// way decides (`ImportProgressState.cancelEffect`).
    static func cancelling(_ effect: CancelEffect) -> String {
        switch effect {
        case .atNextStep:
            return cancellingLine
        case .afterThisBook:
            // Translators: Line of the import overlay once Cancel is pressed while a book is under way: the import stops after that book. Ends with an ellipsis written as three full stops.
            return InterfaceText.line("importProgress.cancelling", "Cancelling after this book...")
        case .stopsNow:
            // Translators: Line of the import overlay once Cancel is pressed while a book is under way that Cancel stops at once, so the book is not imported and the import ends now. Ends with an ellipsis written as three full stops.
            return InterfaceText.line("importProgress.cancellingNow", "Cancelling now...")
        }
    }

    /// What VoiceOver calls the import overlay's Cancel button, on the Mac
    /// and the iPhone: the name says what it cancels.
    static var cancelButtonLabel: String {
        // Translators: VoiceOver label of the import overlay's Cancel button. Title case.
        InterfaceText.line("importProgress.cancelButtonLabel", "Cancel Import")
    }

    /// What VoiceOver says the import overlay's Cancel button does
    /// (`LibraryViewModel.cancelImports()`): the import under way stops at
    /// its next step (a ZIP batch before its next book, a conversion by a
    /// helper at once, a book of pictures before its next page, FMT34), the
    /// imports waiting behind it never start, and every book already
    /// imported stays.
    static var cancelButtonHint: String {
        // Translators: VoiceOver hint of the import overlay's Cancel button.
        InterfaceText.line("importProgress.cancelButtonHint", "Stops the import under way and those waiting. Books already imported stay.")
    }

    /// What a progress display says once Cancel is pressed while what it
    /// shows stops at its next step: the import overlay before any book,
    /// and the feed downloads section while a download already being added
    /// to the library finishes (`FeedDownloadProgressWording.cancelling`).
    static var cancellingLine: String {
        // Translators: Line of a progress display once Cancel is pressed: the work stops at its next step. Ends with an ellipsis written as three full stops.
        InterfaceText.line("importProgress.cancellingLine", "Cancelling...")
    }

    /// How many imports wait their turn behind the one the overlay shows:
    /// "1 more import waiting", "2 more imports waiting". Each file chosen
    /// or opened, each archive, each text made with New from Text, and each
    /// recording saved is an import of its own on the import queue.
    static func waiting(_ count: Int) -> String {
        // Translators: Line of the import overlay: how many imports wait their turn behind the one shown. %lld is the number of imports waiting.
        InterfaceText.line("importProgress.waiting", "\(number: count) more imports waiting")
    }

    // MARK: - What VoiceOver Reads

    /// What VoiceOver reads for the overlay: the title, then each line it
    /// shows, as sentences: "Importing Books: 2 of 100 books processed. Book
    /// 3 of 100: “Moby Dick.epub”, reading its text. 15 seconds on this
    /// book. About 4 minutes left." Empty lines are left out, and with none
    /// the title is read alone.
    static func spokenStatus(_ lines: [String]) -> String {
        spokenStatus(title: title, lines: lines)
    }

    /// What VoiceOver reads for a progress display titled `title` that
    /// shows `lines`: the title, then each line as a sentence, empty lines
    /// left out, or the title alone with none. The import overlay and the
    /// feed downloads section (`FeedDownloadProgressWording`) both read
    /// their lines this way.
    static func spokenStatus(title: String, lines: [String]) -> String {
        let shown = lines.filter { !$0.isEmpty }
        guard !shown.isEmpty else { return title }
        return SentenceWording.labelled(title, SentenceWording.joined(shown.map(SentenceWording.endingSentence)))
    }

    // MARK: - What VoiceOver Hears Unasked

    /// Announced as a ZIP batch that has run long passes a quarter of its
    /// books: "Importing “Library Export.zip”: 25 of 100 books processed,
    /// about 4 minutes left." `subject` is the archive's name; the time
    /// left is said when there is an estimate.
    static func quarter(of subject: String, done: Int, total: Int, secondsLeft: TimeInterval?) -> String {
        let progress = count(done: done, of: total)
        guard let secondsLeft else {
            // Translators: VoiceOver announcement as a ZIP batch that has run long passes a quarter of its books, with no estimate of the time left. %1$@ is the archive's name and %2$@ how far it has got, such as "25 of 100 books processed".
            return InterfaceText.line("importProgress.quarter.withoutTimeLeft", "Importing “\(subject)”: \(progress).")
        }
        // Translators: VoiceOver announcement as a ZIP batch that has run long passes a quarter of its books. %1$@ is the archive's name, %2$@ how far it has got, such as "25 of 100 books processed", and %3$@ the time left, such as "about 4 minutes left", starting with a lowercase letter.
        return InterfaceText.line("importProgress.quarter.withTimeLeft", "Importing “\(subject)”: \(progress), \(lowercasedFirst(timeLeft(secondsLeft))).")
    }

    /// Announced once a ZIP batch has ended: "Finished importing “Library
    /// Export.zip”: 97 books imported, 2 skipped as duplicates, 1 failed."
    /// Only the counts that are not 0 follow the books imported.
    /// A batch that imported no book and in which nothing failed says what
    /// it found instead (`noNewBooks(in:alreadyInLibrary:)`). The library's
    /// alert names each file that failed.
    static func finished(batch subject: String, imported: Int, skippedDuplicates: Int, failed: Int) -> String {
        guard imported + failed > 0 else {
            return noNewBooks(in: subject, alreadyInLibrary: skippedDuplicates)
        }
        // Translators: Part of the announcement that a ZIP batch ended: how many books were imported. %lld is the number of books.
        var counts = [InterfaceText.line("importProgress.finished.imported", "\(number: imported) books imported")]
        if skippedDuplicates > 0 {
            // Translators: Part of the announcement that a ZIP batch ended: how many books were skipped because the library already held them. %lld is the number of books.
            counts.append(InterfaceText.line("importProgress.finished.duplicates", "\(number: skippedDuplicates) skipped as duplicates"))
        }
        if failed > 0 {
            // Translators: Part of the announcement that a ZIP batch ended: how many books failed to import. %lld is the number of books.
            counts.append(InterfaceText.line("common.countFailed", "\(number: failed) failed"))
        }
        // Translators: VoiceOver announcement once a ZIP batch has ended. %1$@ is the archive's name and %2$@ the counts, such as "97 books imported, 2 skipped as duplicates, 1 failed".
        return InterfaceText.line("importProgress.finished.zipBatch", "Finished importing “\(subject)”: \(counts.formatted(.list(type: .and, width: .narrow).locale(InterfaceLanguage.current.locale))).")
    }

    /// What a ZIP batch that brought no new book into the library, and in
    /// which nothing failed, found: "No new books in “Library
    /// Export.zip”: all 24 were already in your library.", "…: both were
    /// already in your library.", "…: its one book was already in your
    /// library.", or, for an archive holding no book TextMouth reads, "No
    /// books were found in “Empty.zip”." `duplicates` counts the books it
    /// found, each skipped as already in the library. The library's alert
    /// says it as the batch ends (`nothingImported(from:result:)`).
    static func noNewBooks(in subject: String, alreadyInLibrary duplicates: Int) -> String {
        switch duplicates {
        case ...0:
            // Translators: What the library says as an archive holds no book TextMouth reads. %@ is the archive's name. A sentence about what it holds may follow.
            return InterfaceText.line("importProgress.noNewBooks.found", "No books were found in “\(subject)”.")
        case 1:
            // Translators: What the library says as an archive holds one book, which the library already has. %@ is the archive's name.
            return InterfaceText.line("importProgress.noNewBooks.book", "No new books in “\(subject)”: its one book was already in your library.")
        case 2:
            // Translators: What the library says as an archive holds two books, both of which the library already has. %@ is the archive's name.
            return InterfaceText.line("importProgress.noNewBooks.both", "No new books in “\(subject)”: both were already in your library.")
        default:
            // Translators: What the library says as an archive holds three or more books, all of which the library already has. %1$@ is the archive's name and %2$lld the number of books.
            return InterfaceText.line("importProgress.noNewBooks.other", "No new books in “\(subject)”: all \(number: duplicates) were already in your library.")
        }
    }

    // MARK: - A Book Imported With Something To Tell

    /// The title of the library's alert as an import that added its book
    /// ends with something to tell: chapters left out, an RTFD's original
    /// kept, or the entries a playlist skipped. The book is in the library,
    /// so it is no error.
    static var bookImportedTitle: String {
        // Translators: Title of the library's alert as an import that added its book ends with something to tell, such as chapters left out. The book is in the library, so it is no error. Title case.
        InterfaceText.line("importProgress.bookImportedTitle", "Book Imported")
    }

    /// Follows what the import of one book had to tell, naming the books
    /// imported with it that the same is true of, by their files (B166):
    /// "The same applies to “02.wma” and “03.wma”."
    static func sameApplies(to fileNames: [String]) -> String {
        // Translators: Sentence of the library's alert after several books were imported together. It follows what was said of one of them, such as "Part of “01.wma” could not be decoded and is kept as silence.", and says that the same is true of the others. %@ is their file names in curly quotes, one or more, listed as a sentence lists them, such as "“02.wma”" or "“02.wma”, “03.wma”, and 4 more".
        InterfaceText.line("importProgress.sameApplies", "The same applies to \(CountWording.quotedNames(fileNames)).")
    }

    /// Ends the alert about books imported together when more of them have
    /// something to tell than it has room for, `count` more: "There are
    /// messages about 290 more books. The debug log names them."
    static func messages(aboutMoreBooks count: Int) -> String {
        // Translators: Last line of the library's alert after many books were imported together. The lines before it are messages about some of the books, such as "Part of “01.wma” could not be decoded and is kept as silence."; this line counts the books whose messages are left out. The debug log gives the names of those books, not the messages. %lld is how many books.
        InterfaceText.line("importProgress.messagesAboutMore", "There are messages about \(number: count) more books. The debug log names them.")
    }

    // MARK: - A Batch That Imported Nothing

    /// The title of the library's alert as a ZIP batch that brought no new
    /// book ends: nothing failed, so it is no error.
    static var nothingImportedTitle: String {
        // Translators: Title of the library's alert as a ZIP batch that brought no new book ends. Nothing failed, so it is no error. Title case.
        InterfaceText.line("importProgress.nothingImportedTitle", "Nothing Imported")
    }

    /// What the iPhone's alert under that title begins with when Try Again
    /// has brought nothing either (B318); the reason follows.
    static var failedAgain: String {
        // Translators: First sentence of the alert "Nothing Imported" on the iPhone, after the listener pressed Try Again and the import of the same file failed once more. The reason follows as a sentence of its own.
        InterfaceText.line("importProgress.failedAgain", "It failed again.")
    }

    /// The title of the library's alert as a ZIP batch that added at least
    /// one book ends having left something out: a file failed or the reader
    /// cancelled it. The books that came in are in the library, so it is no
    /// error, and the title says some files are not.
    static var someFilesNotImportedTitle: String {
        // Translators: Title of the library's alert as a ZIP batch that added at least one book ends having left some files out: a file failed or the batch was cancelled. Title case.
        InterfaceText.line("importProgress.someFilesNotImportedTitle", "Some Files Not Imported")
    }

    /// The title of the library's alert as a ZIP batch that added several
    /// books ends with something to tell about some of them (chapters or
    /// pages left out): the plural of `bookImportedTitle`, since its message
    /// opens "Imported 3 books, but ...".
    static var booksImportedTitle: String {
        // Translators: Title of the library's alert as a ZIP batch that added several books ends with something to tell about some of them, such as chapters left out. Title case.
        InterfaceText.line("importProgress.booksImportedTitle", "Books Imported")
    }

    /// The title of the library's alert as a ZIP batch that found books but
    /// added none ends with something to tell, or a TextMouth package brings
    /// nothing in: the library already held every book, so "Nothing
    /// Imported" would be no truer than "Book Imported".
    static var alreadyInLibraryTitle: String {
        // Translators: Title of the library's alert as a ZIP batch that found books but added none, or a TextMouth package (a .tmb file holding one book), because the library already held every book. Title case.
        InterfaceText.line("importProgress.alreadyInLibraryTitle", "Already in Library")
    }

    /// What the library's alert says, under `alreadyInLibraryTitle`, as a
    /// TextMouth package brings nothing in (B85): "“Dune” is already in your
    /// library." `title` is the title the package gives its book. Where the
    /// library lists the book under another, `listedTitle`, that is the name
    /// to look for: "“Harbor” is already in your library, as “Tide Tables”."
    static func alreadyInLibrary(_ title: String, listedAs listedTitle: String) -> String {
        guard title != listedTitle else {
            // Translators: What the library's alert says as a TextMouth package (a .tmb file holding one book) was chosen to import and nothing was imported, because the library already has the book. %@ is the book's title.
            return InterfaceText.line("importProgress.alreadyInLibrary", "“\(title)” is already in your library.")
        }
        // Translators: What the library's alert says as a TextMouth package (a .tmb file holding one book) was chosen to import and nothing was imported, because the library already has the book, under another title. %1$@ is the title the package gives the book and %2$@ the title the library lists it under.
        return InterfaceText.line("importProgress.alreadyInLibrary.listedAs", "“\(title)” is already in your library, as “\(listedTitle)”.")
    }

    /// The title of the library's alert as a ZIP batch ends with something
    /// to tell (`ZipImportResult.failureSummary`), so it is never the
    /// fallback "Error" of an alert with no title, and agrees with the
    /// message under it:
    /// - the batch found no book (`result.books` is empty): "Nothing
    ///   Imported", whether files failed or the batch was cancelled early;
    /// - it found books but the library took none, having them already:
    ///   "Already in Library";
    /// - books came in, but a file failed or the batch was cancelled:
    ///   "Some Files Not Imported";
    /// - books came in, all of them, and only some are incomplete:
    ///   "Book Imported" for one, "Books Imported" for several, as for a
    ///   single book imported with something to tell (`bookImportedTitle`).
    /// `addedBooks` counts the books the library took from the batch.
    static func zipAlertTitle(for result: ZipImportResult, addedBooks: Int) -> String {
        guard addedBooks > 0 else { return result.books.isEmpty ? nothingImportedTitle : alreadyInLibraryTitle }
        if !result.failures.isEmpty || result.cancellation != nil { return someFilesNotImportedTitle }
        return addedBooks > 1 ? booksImportedTitle : bookImportedTitle
    }

    /// How many kinds of file the alert of a batch that found no book names
    /// before counting the rest together as other files.
    static let namedFileKinds = 3

    /// What the library's alert says as a ZIP batch that brought no new
    /// book, and in which nothing failed, ends (`ZipImportResult
    /// .foundNoNewBook`): that its books were already in the library, or,
    /// when it found none, what the archive held instead
    /// (`noBooksFound(in:holding:)`). `subject` is the archive's name. Where
    /// one of its books may not be in the library after all, it says too why
    /// the archive stays (B254, B284).
    ///
    /// Until October 13, 2026 VoiceOver alone was told, and an
    /// announcement made while TextMouth had no window in front is never
    /// spoken, so an archive that took minutes to search could end with
    /// nothing said or shown at all.
    static func nothingImported(from subject: String, result: ZipImportResult) -> String {
        guard result.skippedDuplicates > 0 else { return noBooksFound(in: subject, holding: result.nonBookFiles) }
        let alreadyThere = noNewBooks(in: subject, alreadyInLibrary: result.skippedDuplicates)
        return result.skippedUnproven && !result.isFolder
            ? SentenceWording.joined([alreadyThere, ZipImportResult.originalKeptUnprovenSentence]) : alreadyThere
    }

    /// That the archive `subject` holds no book TextMouth reads, and what
    /// it holds instead, by kind, most files first: "No books were found in
    /// “Radio.zip”. It holds 176 .ogg files, which TextMouth does not
    /// import." Up to `namedFileKinds` kinds are named and the rest are
    /// counted together: "It holds 10 .jpg files, 3 .png files, 2 .gif
    /// files, and 4 other files, which TextMouth does not import." A file
    /// without an extension is "a file without an extension", and an
    /// archive of folders alone "holds no files".
    static func noBooksFound(in subject: String, holding files: NonBookFiles) -> String {
        let opening = noNewBooks(in: subject, alreadyInLibrary: 0)
        guard files.total > 0 else {
            return SentenceWording.joined([opening, holdsNoFiles])
        }
        // Translators: Sentence of the alert about an archive that holds no book: what it holds instead. %@ is the kinds of files it holds with their counts, such as "176 .ogg files" or "10 .jpg files, 3 .png files, and 4 other files".
        let holds = InterfaceText.line("importProgress.noBooksFound", "It holds \(kindsHeld(files)), which TextMouth does not import.")
        return SentenceWording.joined([opening, holds] + adviceSentences(for: files))
    }

    /// The sentence that a place of files holds none.
    private static var holdsNoFiles: String {
        // Translators: Sentence of the alert about an archive or folder that holds no book: it holds no files at all.
        InterfaceText.line("importProgress.holdsNoFiles", "It holds no files.")
    }

    /// The advice for the kinds of `files` that have some
    /// (`RefusedFormatAdvice`, FMT02), as the sentences to follow, or none
    /// when no kind has advice.
    private static func adviceSentences(for files: NonBookFiles) -> [String] {
        RefusedFormatAdvice.advice(for: files).map { [$0] } ?? []
    }

    /// That the folder `name`, chosen to import, holds no unpacked book and
    /// no audio tracks to import as one book, and what it holds instead, as
    /// `noBooksFound(in:holding:)` lists an archive's files (FR17): "“Harbor
    /// Notes” holds no unpacked book and no audio tracks to import as one book.
    /// It holds 1 .txt file."
    static func noBookInFolder(named name: String, holding files: NonBookFiles) -> String {
        // Translators: What the library says as a folder chosen to import holds no unpacked book and no audio tracks. %@ is the folder's name. A sentence about what it holds follows.
        let opening = InterfaceText.line("importProgress.noBookInFolder", "“\(name)” holds no unpacked book and no audio tracks to import as one book.")
        guard files.total > 0 else {
            return SentenceWording.joined([opening, holdsNoFiles])
        }
        // Translators: Sentence of the alert about a folder that holds no book: what it holds instead. %@ is the kinds of files it holds with their counts, such as "1 .txt file" or "10 .jpg files, 3 .png files, and 4 other files".
        let holds = InterfaceText.line("common.itHoldsValue", "It holds \(kindsHeld(files)).")
        return SentenceWording.joined([opening, holds] + adviceSentences(for: files))
    }

    /// The kinds of `files`, most first, as a sentence lists them: up to
    /// `namedFileKinds` named, and the rest counted together.
    private static func kindsHeld(_ files: NonBookFiles) -> String {
        let kinds = files.kinds
        var phrases = kinds.prefix(namedFileKinds).map { kind in
            kind.fileExtension.isEmpty
                // Translators: Part of a list of the kinds of file a place holds: how many files have no extension. %lld is the number of files.
                ? InterfaceText.line("importProgress.kindsHeld.extension", "\(number: kind.count) files without an extension")
                // Translators: Part of a list of the kinds of file a place holds: how many files have one extension. %1$lld is the number of files and %2$@ the extension without its dot, such as "ogg". The dot before the extension is part of the text.
                : InterfaceText.line("importProgress.kindsHeld.files", "\(number: kind.count) .\(kind.fileExtension) files")
        }
        let others = kinds.dropFirst(namedFileKinds).reduce(0) { $0 + $1.count }
        if others > 0 {
            // Translators: Last part of a list of the kinds of file a place holds: how many files of the kinds not named. %lld is the number of files.
            phrases.append(InterfaceText.line("importProgress.kindsHeld.other", "\(number: others) other files"))
        }
        return CountWording.list(phrases)
    }

    /// Announced once the import of one book has ended: "Finished importing
    /// “Moby Dick.epub”."
    static func finished(book subject: String) -> String {
        // Translators: VoiceOver announcement once the import of one book has ended. %@ is the book's file name.
        InterfaceText.line("importProgress.finished.oneBook", "Finished importing “\(subject)”.")
    }

    /// How many books imports brought in, where naming each would take long
    /// to hear: "Imported 12 books."
    static func imported(_ count: Int) -> String {
        // Translators: Sentence: how many books were imported. VoiceOver says it when several imports are told of together, and the alert about a ZIP batch that was cancelled shows it. %lld is the number of books.
        InterfaceText.line("zipImportResult.failureSummary.imported", "Imported \(number: count) books.")
    }

    /// What VoiceOver hears as an import ends that named a talking book's
    /// chapters from its audio (FMT63): "Named 15 of 17 chapters from the
    /// audio.", or, when the reader cancelled the naming, or the iPhone app
    /// left the screen during it (D4), that the book keeps its own names.
    static func chapterNaming(_ report: ChapterNamingReport) -> String {
        switch report.stopped {
        case .cancelled:
            // Translators: VoiceOver announcement as an import ends after the reader cancelled the naming of a talking book's chapters from its audio: the book was imported with the chapter names its own book gives.
            return InterfaceText.line("importProgress.chapterNamingCancelled", "Naming the chapters was cancelled. The book keeps its own chapter names.")
        case .leftTheScreen:
            // Translators: VoiceOver announcement on the iPhone as an import ends whose naming of a talking book's chapters from its audio stopped because TextMouth left the screen (the phone was locked, or another app was opened): the book was imported with the chapter names its own book gives.
            return InterfaceText.line("importProgress.chapterNamingLeftTheScreen", "Naming the chapters stopped when TextMouth left the screen. The book keeps its own chapter names.")
        case nil:
            // Translators: VoiceOver announcement as an import ends that named a talking book's chapters from its audio. %1$@ is how many chapters were given a name heard in the audio, with digit grouping, and %2$lld how many chapters were tried; "chapters" agrees with the second number.
            return InterfaceText.line("importProgress.chaptersNamed", "Named \(report.named.interfaceFormatted()) of \(number: report.heard) chapters from the audio.")
        }
    }

    /// Use the book's name in a refusal or progress message. A name
    /// consisting only of an extension is kept whole.
    static func displayName(ofFileNamed fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? fileName : stem
    }

    /// A correction file sent or picked without its audio. Keep the
    /// original translation key and quoted subject on both platforms.
    static func correctionFile(_ fileName: String) -> String {
        let name = "“\(displayName(ofFileNamed: fileName))”"
        // Translators: %1$@ is a quoted name without the extension. Keep .wv unchanged.
        return InterfaceText.line("phoneImport.correctionFile", "\(name) is a correction file. Choose it together with the .wv file of the same name.")
    }

    /// Announced as an import that ran long fails; the library's alert says
    /// why, in the same opening words (`ImportFailure.errorDescription`).
    static func failed(_ subject: String) -> String {
        // Translators: VoiceOver announcement as an import that ran long fails. %@ is the file's name. The library's alert says why.
        InterfaceText.line("importProgress.failed", "Could not import “\(subject)”.")
    }

    // MARK: - What VoiceOver Hears on Request

    /// What Speak Import Progress says with no import under way; with one,
    /// it says what VoiceOver reads for the overlay.
    static var noImportUnderWay: String {
        // Translators: What the Speak Import Progress command says when no import is under way.
        InterfaceText.line("importProgress.noImportUnderWay", "No import is under way.")
    }
}
