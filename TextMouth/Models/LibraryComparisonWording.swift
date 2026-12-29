import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Words of Compare Libraries (Phase 0 of the local-first design)

/// Every sentence of Compare Libraries and of Use This Library's account of
/// which copy is newer, built in one place so the sheet, VoiceOver, a braille
/// display, and the tests all read the same words. Each difference is one
/// full sentence that makes sense heard alone, as VoiceOver reads a list row
/// by row. Every sentence is whole in each case, or joined from whole
/// sentences by `SentenceWording.joined` (FR34).
enum LibraryComparisonWording {
    /// The sheet's title, and the command's.
    static var title: String {
        // Translators: Compare Libraries sheet title and Storage settings command name.
        InterfaceText.line("libraryComparison.title", "Compare Libraries")
    }

    /// The title the sheet speaks when it opens, naming what it compares.
    static var sheetLabel: String {
        // Translators: Spoken label when Compare Libraries sheet opens: title, then "results".
        InterfaceText.line("libraryComparison.sheetLabel", "Compare Libraries, results")
    }

    /// What the Storage settings button says to VoiceOver it does.
    static var buttonHint: String {
        // Translators: VoiceOver hint of the Compare Libraries button in Storage settings.
        InterfaceText.line("libraryComparison.buttonHint", "Chooses a folder with another copy of this library and lists what differs. Neither copy changes.")
    }

    /// What this copy and the other are called in a sentence.
    struct Names: Sendable {
        /// The library in use.
        var this: String
        /// The folder compared with it.
        var other: String

        /// The sheet's own names: "this copy" and "the other copy".
        static var sheet: Names {
            Names(
                // Translators: Compare Libraries name for active library, lowercase (like "Book only in this copy").
                this: InterfaceText.line("names.sheet.copy", "this copy"),
                // Translators: Compare Libraries name for compared folder, lowercase (like "Book only in the other copy").
                other: InterfaceText.line("names.sheet.other", "the other copy"))
        }
        /// The names Use This Library's confirmation uses, as it speaks of
        /// a library to switch to.
        static var useThisLibrary: Names {
            Names(
                // Translators: Use This Library confirmation name for active library, lowercase in a sentence.
                this: InterfaceText.line("names.useThisLibrary.current", "the library in use"),
                // Translators: Use This Library confirmation name for chosen folder's copy, lowercase in a sentence.
                other: InterfaceText.line("names.useThisLibrary.folder", "the copy in this folder"))
        }

        /// The name of `side`.
        func callSide(_ side: LibraryCopySide) -> String {
            side == .thisCopy ? this : other
        }
    }

    /// "on" or "off", for an option's value.
    static func onOrOff(_ value: Bool) -> String {
        value
            // Translators: Reading List option value in Compare Libraries sentence ("is on... and off..."). Lowercase.
            ? InterfaceText.line("libraryComparison.onOrOff.switchedOn", "on")
            // Translators: Reading List option value in Compare Libraries sentence ("is on... and off..."). Lowercase.
            : InterfaceText.line("libraryComparison.onOrOff.switchedOff", "off")
    }

    /// What a reading list book that neither copy's library holds is called.
    static var unknownBookTitle: String {
        // Translators: Compare Libraries phrase for Reading List book absent from both copies. Lowercase, in sentence.
        InterfaceText.line("libraryComparison.unknownBookTitle", "a book that is not in the library")
    }

    // MARK: Counts

    /// The count the list begins with, which VoiceOver reads first.
    /// - Parameter folder: The other copy's folder, by its path.
    /// - Parameter thisUnreadableRows: How many rows in this copy's index
    ///   could not be read (B97).
    /// - Parameter otherUnreadableRows: How many rows in the other copy's
    ///   index could not be read (B97).
    static func countSentence(
        differences: Int,
        unread: Int,
        thisUnreadableRows: Int = 0,
        otherUnreadableRows: Int = 0,
        folder: String
    ) -> String {
        let counted = differences == 0
            // Translators: Compare Libraries results, first sentence (no differences). %@: other copy's folder path.
            ? InterfaceText.line("libraryComparison.countSentence.noDifferences", "No differences between this library and the copy in \(folder).")
            // Translators: Compare Libraries results, first sentence. %1$lld: difference count. %2$@: other copy's folder path.
            : InterfaceText.line("libraryComparison.countSentence.differences", "\(number: differences) differences between this library and the copy in \(folder).")
        return SentenceWording.joined([counted]
            + unreadableBooksSentences(thisCopy: thisUnreadableRows, otherCopy: otherUnreadableRows)
            + (unread > 0 ? [unreadCountSentence(unread)] : []))
    }

    /// One sentence for each copy whose index holds books this TextMouth can't
    /// read, such as those a newer version added, with what that means for the
    /// list. Empty when it could read them all (B97).
    static func unreadableBooksSentences(thisCopy: Int, otherCopy: Int, names: Names = .sheet) -> [String] {
        [(thisCopy, names.this), (otherCopy, names.other)].filter { $0.0 > 0 }.map { count, copyName in
            // Translators: Compare Libraries and Use This Library: books unreadable by this version. %1$lld: book count. %2$@: lowercase copy name ("this copy").
            InterfaceText.line("libraryComparison.unreadableBooks", "\(number: count) books in \(copyName) couldn't be read, so the comparison may be missing differences.")
        }
    }

    /// What the files not read mean for the list.
    static func unreadCountSentence(_ count: Int) -> String {
        SentenceWording.joined([
            // Translators: Compare Libraries results: unread files. %lld: file count.
            InterfaceText.line("libraryComparison.unreadCountSentence.couldnt", "\(number: count) files couldn't be read, so the comparison may be missing differences."),
            // Translators: Compare Libraries results sentence following unread-file count.
            InterfaceText.line("libraryComparison.unreadCountSentence.listed", "They are listed after the differences."),
        ])
    }

    /// The sentence that opens the results when the library index of a copy
    /// could not be read, so nothing could be compared.
    static func nothingComparedSentence(folder: String) -> String {
        SentenceWording.joined([
            // Translators: Compare Libraries results, first sentence (other index unreadable). %@: other folder path.
            InterfaceText.line("libraryComparison.nothingCompared.because", "Nothing could be compared with the copy in \(folder), because a file the comparison needs couldn't be read."),
            // Translators: Compare Libraries results: unread files appear below.
            InterfaceText.line("libraryComparison.nothingComparedSentence.listed", "The files that couldn't be read are listed."),
        ])
    }

    /// What the sheet says while it works, naming the folder.
    static func comparingSentence(folder: String) -> String {
        SentenceWording.joined([
            // Translators: Compare Libraries progress, first sentence. %@: other copy's folder path.
            InterfaceText.line("libraryComparison.comparingSentence.copy", "Comparing this library with the copy in \(folder)."),
            // Translators: Compare Libraries progress: cloud files download first.
            InterfaceText.line("libraryComparison.comparingSentence.downloaded", "A library in the cloud can take a while: its cloud-only files are downloaded to this Mac to be read."),
            // Translators: Compare Libraries progress, last sentence.
            InterfaceText.line("libraryComparison.comparingSentence.nothing", "Nothing is changed."),
        ])
    }

    /// What is spoken now and then during a long comparison.
    static func progressSentence(seconds: Int) -> String {
        // Translators: Periodic VoiceOver announcement during Compare Libraries. %lld: elapsed seconds. "Escape": stop key.
        InterfaceText.line("libraryComparison.progressSentence", "Still comparing: \(number: seconds) seconds so far. Press Escape to stop.")
    }

    /// The label of the list of files that were not read.
    static var unreadListLabel: String {
        // Translators: Label of unread-files list in Compare Libraries.
        InterfaceText.line("libraryComparison.unreadListLabel", "Files not read")
    }

    /// What the sheet says when the folder holds another library.
    static func differentLibrarySentence(folder: String) -> String {
        // Translators: Compare Libraries message when folder holds a different library. %@: folder path.
        InterfaceText.line("libraryComparison.differentLibrarySentence", "The folder \(folder) holds a different library, so nothing was compared.")
    }

    /// What the sheet says once the listener stopped it.
    static var stoppedSentence: String {
        // Translators: Compare Libraries message after user stops comparing.
        InterfaceText.line("libraryComparison.stoppedSentence", "Comparing stopped. Nothing was changed.")
    }

    /// The folder panel's title, message, and prompt, for choosing the copy.
    static var panelTitle: String {
        // Translators: Folder panel title for choosing library copy to compare.
        InterfaceText.line("libraryComparison.panelTitle", "Choose the Copy to Compare")
    }
    static var panelMessage: String {
        // Translators: Folder panel message for choosing library copy to compare.
        InterfaceText.line("libraryComparison.panelMessage", "Choose the folder that holds another copy of this library. Nothing in it is changed.")
    }
    static var panelPrompt: String {
        // Translators: Folder panel button that starts comparing libraries.
        InterfaceText.line("libraryComparison.panelPrompt", "Compare")
    }

    /// The words for a button that copies every sentence of the results.
    static var copyLabel: String {
        // Translators: Compare Libraries button: copies results to clipboard.
        InterfaceText.line("libraryComparison.copyLabel", "Copy Results")
    }
    static var copyHint: String {
        // Translators: VoiceOver hint of Copy Results button in Compare Libraries.
        InterfaceText.line("libraryComparison.copyHint", "Copies the count and every difference as text, one to a line.")
    }
    /// What is announced once the results are on the clipboard.
    static var copiedSentence: String {
        // Translators: VoiceOver announcement after Compare Libraries results copy.
        InterfaceText.line("libraryComparison.copiedSentence", "Results copied to the clipboard.")
    }
    /// The Storage settings button that opens the sheet, and what VoiceOver calls it.
    static var buttonTitle: String {
        // Translators: Storage settings button opening Compare Libraries sheet. Keep ellipsis.
        InterfaceText.line("libraryComparison.buttonTitle", "Compare Libraries…")
    }
    static var stopHint: String {
        // Translators: VoiceOver hint of Stop button in Compare Libraries sheet.
        InterfaceText.line("libraryComparison.stopHint", "Stops comparing. Nothing in either copy has been changed.")
    }

    /// How many unread files the list names one by one.
    static let unreadListed = 20

    /// The sentence that ends a list of unread files cut short.
    static func moreUnreadSentence(_ count: Int) -> String {
        // Translators: Compare Libraries truncated unread-files list, last line. %lld: additional unread files.
        InterfaceText.line("libraryComparison.moreUnreadSentence", "And \(number: count) more files couldn't be read.")
    }

    // MARK: Rows

    /// The sentence for one difference, with `names` for the copies.
    static func sentence(for difference: LibraryDifference, names: Names = .sheet) -> String {
        switch difference {
        case .bookOnlyIn(let side, let book):
            let place = names.callSide(side)
            let phrase = bookPhrase(book)
            // Translators: Compare Libraries difference. %1$@: library copy. %2$@: book title (and author, if known).
            return InterfaceText.line("libraryComparison.sentence.bookOnlyIn", "Book only in \(place): \(phrase).")
        case .bookFiledDifferently(let book, let thisFolder, let otherFolder):
            let title = book.title
            let here = folderPhrase(thisFolder)
            let there = folderPhrase(otherFolder)
            // Translators: Compare Libraries difference. %1$@: book title. %2$@: this copy's location. %3$@: this copy. %4$@: other copy's location. %5$@: other copy.
            return InterfaceText.line("libraryComparison.sentence.bookFiledDifferently", "\(title) is filed \(here) in \(names.this) and \(there) in \(names.other).")
        case .positionNewer(let book, let side, let newer, let older):
            let title = book.title
            let newerSide = names.callSide(side)
            let newerPlace = placePhrase(newer)
            let olderName = names.callSide(side.opposite).capitalizedFirst
            // The older copy either has an older place or none at all.
            let olderWords = older.map { place in
                // Translators: Compare Libraries position difference, or Use This Library tie. %1$@: capitalized library copy. %2$@: place ("chapter 3, 41%") or unique changes.
                InterfaceText.line("libraryComparison.value", "\(olderName) has \(placePhrase(place)).")
            // Translators: Compare Libraries position difference, second sentence. %@: capitalized library copy.
            } ?? InterfaceText.line("libraryComparison.sentence.positionNewer.place", "\(olderName) has no place saved.")
            return SentenceWording.joined([
                // Translators: Compare Libraries position difference, first sentence. %1$@: book title. %2$@: newer copy. %3$@: place ("chapter 3, 41%").
                InterfaceText.line("libraryComparison.positionNewer.inLibrary", "Position in \(title): newer in \(newerSide), \(newerPlace)."),
                olderWords,
            ])
        case .positionDiffersAtOnce(let book, let this, let other):
            let title = book.title
            return SentenceWording.joined([
                // Translators: Compare Libraries position difference, first sentence (same save time). %@: book title.
                InterfaceText.line("libraryComparison.sentence.positionDiffersAtOnce", "Position in \(title): differs, and both were saved at the same time."),
                hasPair(names.this, placePhrase(this), names.other, placePhrase(other)),
            ])
        case .bookmarkOnlyIn(let side, let book, let bookmark):
            let number = String(bookmark.number)
            let title = book.title
            let place = names.callSide(side)
            let phrase = bookmarkPhrase(bookmark)
            // Translators: Compare Libraries difference. %1$@: bookmark number (ungrouped). %2$@: book title. %3$@: library copy. %4$@: place and note ("chapter 3, with no note").
            return InterfaceText.line("libraryComparison.sentence.bookmarkOnlyIn", "Bookmark \(number) in \(title): only in \(place), \(phrase).")
        case .bookmarkDiffers(let book, let this, let other):
            let number = String(this.number)
            let title = book.title
            return SentenceWording.joined([
                // Translators: Compare Libraries bookmark difference, first sentence. %1$@: bookmark number (ungrouped). %2$@: book title.
                InterfaceText.line("libraryComparison.sentence.bookmarkDiffers", "Bookmark \(number) in \(title): differs."),
                hasPair(names.this, bookmarkPhrase(this), names.other, bookmarkPhrase(other)),
            ])
        case .readingListBookOnlyIn(let side, let book, let place):
            let title = book.title
            let owner = names.callSide(side)
            let number = String(place)
            // Translators: Compare Libraries difference. %1$@: book title. %2$@: library copy. %3$@: list position (ungrouped).
            return InterfaceText.line("libraryComparison.sentence.readingListBookOnlyIn", "Reading list: \(title) is only on \(owner)'s list, at place \(number).")
        case .readingListOrderDiffers(let thisTitles, let otherTitles):
            return SentenceWording.joined([
                // Translators: Compare Libraries Reading List difference, first sentence (same books, different order).
                InterfaceText.line("libraryComparison.readingListOrderDiffers", "Reading list: the order differs."),
                hasPair(names.this, CountWording.list(thisTitles), names.other, CountWording.list(otherTitles)),
            ])
        case .readingListOptionDiffers(let label, let this, let other):
            // Translators: Compare Libraries difference. %1$@: option name. %2$@: this copy's value (on/off). %3$@: this copy. %4$@: other copy's value. %5$@: other copy.
            return InterfaceText.line("libraryComparison.readingListOptionDiffers", "Reading list: “\(label)” is \(this) in \(names.this) and \(other) in \(names.other).")
        case .folderOnlyIn(let side, let path):
            let place = names.callSide(side)
            // Translators: Compare Libraries difference. %1$@: library folder path. %2$@: library copy.
            return InterfaceText.line("libraryComparison.sentence.folderOnlyIn", "Folder “\(path)” is only in \(place).")
        case .folderPathDiffers(let thisPath, let otherPath):
            // Translators: Compare Libraries difference (same folder, two paths). %1$@: path here. %2$@: this copy. %3$@: other path. %4$@: other copy.
            return InterfaceText.line("libraryComparison.sentence.folderPathDiffers", "Folder “\(thisPath)” in \(names.this) is “\(otherPath)” in \(names.other).")
        }
    }

    /// "<this> has <a>; <other> has <b>." with each copy's name capitalized:
    /// the second sentence of a difference that two copies hold differently.
    private static func hasPair(_ this: String, _ thisValue: String, _ other: String, _ otherValue: String) -> String {
        let first = this.capitalizedFirst
        // Translators: Compare Libraries difference, second sentence. %1$@: this copy (capitalized). %2$@: its value. %3$@: other copy. %4$@: its value.
        return InterfaceText.line("libraryComparison.hasPair", "\(first) has \(thisValue); \(other) has \(otherValue).")
    }

    /// The sentence for one file that was not read, as the list ends with.
    /// A file not read is unread, never missing: nothing is known of it.
    static func sentence(for file: LibraryUnreadFile, names: Names = .sheet) -> String {
        let where_ = names.callSide(file.side)
        let what: String
        let consequence: String
        switch file.subject {
        case .identityMarker:
            // Translators: Unread file phrase in Compare Libraries ("Unread:"). %@: library copy.
            what = InterfaceText.line("libraryComparison.identityMarker.ofLibraryIn", "the identity marker of the library in \(where_)")
            // Translators: Compare Libraries unread-file consequence clause after a comma (identity marker).
            consequence = InterfaceText.line("libraryComparison.identityMarker.compared", "so TextMouth can't tell whether the two copies are one library, and compared nothing.")
        case .libraryIndex:
            // Translators: Unread file phrase in Compare Libraries ("Unread:"). %@: library copy.
            what = InterfaceText.line("libraryComparison.sentence.libraryIndex.inCopy", "the library index in \(where_)")
            // Translators: Compare Libraries unread-file consequence clause after a comma (library index). %@: library copy.
            consequence = InterfaceText.line("libraryComparison.sentence.libraryIndex.compared", "so nothing in \(where_) was compared.")
        case .record(_, let title):
            // Translators: Unread file phrase in Compare Libraries ("Unread:") and Use This Library. %1$@: book title. %2$@: library copy.
            what = InterfaceText.line("libraryComparison.record", "the record of \(title) in \(where_)")
            // Translators: Compare Libraries unread-file consequence clause after a comma (book record).
            consequence = InterfaceText.line("libraryComparison.sentence.record", "so its place and bookmarks there were taken from the library index alone.")
        }
        switch file.reason {
        case .notArrived(let seconds):
            // Translators: Compare Libraries unread file. %1$@: file name phrase. %2$lld: seconds waited. %3$@: consequence clause.
            return InterfaceText.line("libraryComparison.sentence.notArrived", "Unread: \(what) hasn't arrived from the cloud after \(number: seconds) seconds, \(consequence)")
        case .cannotBeRead(let reason):
            // The reason is a parser's or the system's own English sentence (question 3).
            // Translators: Compare Libraries unread file. %1$@: file name phrase. %2$@: English reason. %3$@: consequence clause.
            return InterfaceText.line("libraryComparison.sentence.cannotBeRead", "Unread: \(what) couldn't be read (\(reason)), \(consequence)")
        case .timeRanOut(let seconds):
            // Translators: Compare Libraries unread file. %1$@: file name phrase. %2$lld: total seconds waited. %3$@: consequence clause.
            return InterfaceText.line("libraryComparison.sentence.timeRanOut", "Unread: \(what) wasn't read, because TextMouth stopped waiting after \(number: seconds) seconds in all, \(consequence)")
        case .stillBeingFetched:
            // Translators: Compare Libraries unread file. %1$@: file name phrase. %2$@: consequence clause.
            return InterfaceText.line("libraryComparison.sentence.stillBeingFetched", "Unread: \(what) wasn't asked for again, because the drive hasn't answered an earlier read, \(consequence)")
        }
    }

    /// Why a file was not read, in a clause that follows "couldn't tell which
    /// copy is newer": "the library index in the copy in this folder couldn't
    /// be read (its contents are damaged)".
    static func shortReason(for file: LibraryUnreadFile, names: Names = .useThisLibrary) -> String {
        let where_ = names.callSide(file.side)
        let what: String
        switch file.subject {
        case .identityMarker:
            // Translators: Unread file phrase in Use This Library summary. %@: library copy.
            what = InterfaceText.line("libraryComparison.shortReason.identityMarker", "the identity marker of \(where_)")
        case .libraryIndex:
            // Translators: Unread file phrase in Use This Library summary. %@: library copy.
            what = InterfaceText.line("libraryComparison.shortReason.libraryIndex", "the library index of \(where_)")
        case .record(_, let title):
            // Translators: Unread file phrase in Compare Libraries ("Unread:") and Use This Library. %1$@: book title. %2$@: library copy.
            what = InterfaceText.line("libraryComparison.record", "the record of \(title) in \(where_)")
        }
        switch file.reason {
        case .notArrived(let seconds):
            // Translators: Unread file reason in Use This Library summary. %1$@: file phrase. %2$lld: seconds waited.
            return InterfaceText.line("libraryComparison.shortReason.notArrived", "\(what) hadn't arrived from the cloud after \(number: seconds) seconds")
        case .cannotBeRead(let reason):
            // The reason is a parser's or the system's own English sentence (question 3).
            // Translators: Unread file reason in Use This Library summary. %1$@: file phrase. %2$@: English reason.
            return InterfaceText.line("libraryComparison.shortReason.cannotBeRead", "\(what) couldn't be read: \(reason)")
        case .timeRanOut(let seconds):
            // Translators: Unread file reason in Use This Library summary. %1$@: file phrase. %2$lld: seconds waited.
            return InterfaceText.line("libraryComparison.shortReason.timeRanOut", "\(what) wasn't read within \(number: seconds) seconds")
        case .stillBeingFetched:
            // Translators: Unread file reason in Use This Library summary. %@: file phrase.
            return InterfaceText.line("libraryComparison.shortReason.stillBeingFetched", "\(what) wasn't asked for again, because the drive hasn't answered an earlier read")
        }
    }

    /// What Storage settings says while it compares the copy in a chosen
    /// folder with the library in use, to say which is newer.
    static var comparingForUseSentence: String {
        // Translators: Storage settings progress before Use This Library. "Stop Comparing": button name.
        InterfaceText.line("libraryComparison.comparingForUseSentence", "Comparing this library with the copy in the folder you chose, to say which is newer. This can take up to a minute; choose Stop Comparing to skip it.")
    }
    /// The button that stops that comparison.
    static var stopForUseLabel: String {
        // Translators: Storage settings button stopping Use This Library comparison.
        InterfaceText.line("libraryComparison.stopForUseLabel", "Stop Comparing")
    }

    // MARK: Pieces

    /// A book as a row names it: its title and, when known, its author.
    private static func bookPhrase(_ book: LibraryBookName) -> String {
        guard let author = book.author else { return book.title }
        let title = book.title
        // Translators: Book in Compare Libraries row or Duplicate Books group heading. %1$@: title. %2$@: author.
        return InterfaceText.line("common.valueByValue", "\(title) by \(author)")
    }

    /// Where a folder path puts a book: at the top of the library, or in the
    /// folder.
    private static func folderPhrase(_ path: String) -> String {
        path.isEmpty
            // Translators: Book location phrase in Compare Libraries sentence (not in any folder).
            ? InterfaceText.line("libraryComparison.folderPhrase.top", "at the top of the library")
            // Translators: Book location phrase in Compare Libraries sentence. %@: folder path.
            : InterfaceText.line("libraryComparison.folderPhrase.named", "in the folder “\(path)”")
    }

    /// A place as "chapter 3, 41%".
    static func placePhrase(_ place: LibraryPlaceName) -> String {
        let chapter = String(place.chapter)
        guard let percent = place.percent else {
            // Translators: Reading place phrase in Compare Libraries sentence. %@: chapter number (ungrouped).
            return InterfaceText.line("libraryComparison.placePhrase.byNumber", "chapter \(chapter)")
        }
        // Translators: Reading place phrase in Compare Libraries sentence. %1$@: chapter number (ungrouped). %2$lld: percent (0 to 100).
        return InterfaceText.line("libraryComparison.placePhrase.byNumberAndPercent", "chapter \(chapter), \(number: percent)%")
    }

    /// A bookmark's place and note: "chapter 3, with the note “Check this”".
    private static func bookmarkPhrase(_ bookmark: LibraryBookmarkName) -> String {
        let chapter = String(bookmark.chapter)
        if bookmark.note.isEmpty {
            // Translators: Bookmark phrase in Compare Libraries sentence (no note). %@: chapter number (ungrouped).
            return InterfaceText.line("libraryComparison.bookmarkPhrase.chapterNo", "chapter \(chapter), with no note")
        }
        let note = bookmark.note
        // Translators: Bookmark phrase in Compare Libraries sentence. %1$@: chapter number (ungrouped). %2$@: bookmark note.
        return InterfaceText.line("libraryComparison.bookmarkPhrase.chapter", "chapter \(chapter), with the note “\(note)”")
    }

    // MARK: Which Copy Is Newer

    /// What Use This Library says of the folder chosen, which holds another
    /// copy of the library in use: which copy has the newer places and
    /// what only each holds, from the same comparison Compare Libraries
    /// lists. It replaces the words "may not have its latest changes".
    ///
    /// - Parameter comparison: The result, or nil when it could not be made.
    /// - Parameter reason: Why it could not, in words, when `comparison` is nil.
    static func newerCopySentence(_ comparison: LibraryComparison?, reason: String?, names: Names = .useThisLibrary) -> String {
        // Translators: Use This Library summary, last sentence; cites "Compare Libraries" in Storage settings.
        let pointer = InterfaceText.line("libraryComparison.newerCopySentence.libraries", "Compare Libraries in Storage settings lists every difference.")
        // Translators: Use This Library summary, first sentence.
        let lead = InterfaceText.line("libraryComparison.newerCopySentence.another", "This folder holds another copy of the library TextMouth is using.")
        guard let comparison else {
            // The reason, when there is one, is the system's or a parser's English (question 3).
            let couldNotTell = reason.map { why in
                // Translators: Use This Library summary, second sentence (comparison failed). %@: English reason.
                InterfaceText.line("libraryComparison.newerCopySentence.couldntTell", "TextMouth couldn't tell which copy is newer (\(why)).")
            // Translators: Use This Library summary, second sentence (comparison failed, unknown reason).
            } ?? InterfaceText.line("libraryComparison.newerCopySentence.couldnt", "TextMouth couldn't tell which copy is newer.")
            return SentenceWording.joined([lead, couldNotTell, pointer])
        }
        let here = changesOnly(in: .thisCopy, comparison)
        let there = changesOnly(in: .otherCopy, comparison)
        // What could not be read, left out when everything was.
        let unread = unreadableBooksSentences(
            thisCopy: comparison.thisUnreadableRowCount, otherCopy: comparison.otherUnreadableRowCount, names: names
        ) + (comparison.unread.isEmpty ? [] : [
            // Translators: Use This Library summary: unread files. %lld: file count.
            InterfaceText.line("libraryComparison.newerCopySentence.incomplete", "TextMouth couldn't read \(number: comparison.unread.count) files, so this may be incomplete."),
        ])
        switch (here, there) {
        case (nil, nil) where comparison.differences.isEmpty:
            return SentenceWording.joined([lead,
                // Translators: Use This Library summary: copies match exactly.
                InterfaceText.line("libraryComparison.newerCopySentence.bookmarks", "It has the same books, places, bookmarks, reading list, and folders.")] + unread)
        case (nil, nil):
            return SentenceWording.joined([lead,
                // Translators: Use This Library summary: copies differ in other ways.
                InterfaceText.line("libraryComparison.newerCopySentence.differ", "Neither has newer places or books the other lacks, but they differ in other ways.")] + unread + [pointer])
        case (let here?, nil):
            return SentenceWording.joined([lead, isNewer(names.this, has: here)] + unread + [pointer])
        case (nil, let there?):
            return SentenceWording.joined([lead, isNewer(names.other, has: there)] + unread + [pointer])
        case (let here?, let there?):
            return SentenceWording.joined([lead,
                // Translators: Use This Library summary: both copies have unique changes.
                InterfaceText.line("libraryComparison.newerCopySentence.changes", "Neither is newer: each has changes the other lacks."),
                hasSentence(names.this, here), hasSentence(names.other, there)] + unread + [pointer])
        }
    }

    /// "<name> is the newer. It has <changes>." with the name capitalized.
    private static func isNewer(_ name: String, has changes: String) -> String {
        let capitalized = name.capitalizedFirst
        // Translators: Use This Library summary. %1$@: capitalized library copy. %2$@: unique changes ("newer places in 3 books and 2 books the other lacks").
        return InterfaceText.line("libraryComparison.isNewer", "\(capitalized) is the newer. It has \(changes).")
    }

    /// "<name> has <changes>." with the name capitalized.
    private static func hasSentence(_ name: String, _ changes: String) -> String {
        let capitalized = name.capitalizedFirst
        // Translators: Compare Libraries position difference, or Use This Library tie. %1$@: capitalized library copy. %2$@: place ("chapter 3, 41%") or unique changes.
        return InterfaceText.line("libraryComparison.value", "\(capitalized) has \(changes).")
    }

    /// What only `side` has, as a phrase such as "newer places in 3 books,
    /// 2 books the other lacks, and 1 bookmark the other lacks"; nil when it
    /// has nothing the other lacks.
    private static func changesOnly(in side: LibraryCopySide, _ comparison: LibraryComparison) -> String? {
        var parts: [String] = []
        let places = comparison.newerPositions(in: side)
        if places > 0 {
            // Translators: List item in Use This Library newer-copy summary. %lld: books with newer places here.
            parts.append(InterfaceText.line("libraryComparison.changesOnly.places", "newer places in \(number: places) books"))
        }
        let books = comparison.booksOnlyIn(side)
        if books > 0 {
            // Translators: List item in Use This Library newer-copy summary. %lld: books unique to this copy.
            parts.append(InterfaceText.line("libraryComparison.changesOnly.books", "\(number: books) books the other lacks"))
        }
        let bookmarks = comparison.bookmarksOnlyIn(side)
        if bookmarks > 0 {
            // Translators: List item in Use This Library newer-copy summary. %lld: bookmarks unique to this copy.
            parts.append(InterfaceText.line("libraryComparison.changesOnly.bookmarks", "\(number: bookmarks) bookmarks the other lacks"))
        }
        return parts.isEmpty ? nil : CountWording.list(parts)
    }
}

private extension String {
    /// The string with its first letter capitalized, the rest as it is.
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
