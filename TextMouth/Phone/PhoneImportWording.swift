import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// The words the iPhone's importing says that the Mac has no words for, each
/// from the spec's "Importing" and "New words, in one place": what VoiceOver
/// says as an import starts, what the progress card says while a file
/// downloads, and what is said when a download stalls, when an import was
/// stopped by TextMouth closing, and when a file is one the phone can't read.
///
/// Everything else an import says is the Mac's own, called where it lives:
/// `ImportProgressWording`, `ImportDecisionWording`, `AddToLibraryWording`,
/// and `ImportFailure`. Only the iPhone's views and tests use this type, so
/// nothing here changes the Mac.
enum PhoneImportWording {

    // MARK: - Names

    /// What a sentence calls the file or folder at `url`: its name without
    /// its extension, as the book's title will be ("Dune" for Dune.epub).
    /// A name that is only an extension, such as ".epub", is kept whole, so
    /// a sentence never names nothing.
    static func displayName(of url: URL) -> String {
        ImportProgressWording.displayName(ofFileNamed: url.lastPathComponent)
    }

    // MARK: - Starting

    /// Several files can make just one book. Count the selection until
    /// the downloads finish and the shared readers can tell us which.
    static func starting(_ urls: [URL]) -> String? {
        if urls.count > 1, urls.contains(where: {
            M3UPlaylist.isPlaylist($0) || CueSheet.isCueSheet($0)
                || $0.pathExtension.lowercased() == OwnAudioFormat.wavPack.companionExtension
                || RARVolumeNames.isLaterVolume($0.lastPathComponent)
        }) {
            // Translators: VoiceOver announces a selection containing related files before their download. %lld is at least two.
            return InterfaceText.line("phoneImport.startingFiles", "Importing \(number: urls.count) files")
        }
        // A page file chosen with its Kindle book is already known to
        // belong to it, before the first download or scratch copy.
        return importing(KindlePageFile.droppingPageFilesChosenWithTheirBooks(urls).map(displayName(of:)))
    }

    /// What VoiceOver says once, as the Add to Library sheet has closed or a
    /// file from another app arrives: "Importing Dune" for one item,
    /// "Importing 3 books" for several. Nil for no item, which says nothing.
    static func importing(_ names: [String]) -> String? {
        switch names.count {
        case 0: return nil
        case 1:
            // Translators: What VoiceOver says once as one file or folder starts to import on the iPhone. %@ is its name, as in "Importing Dune".
            return InterfaceText.line("phoneImport.importing", "Importing \(names[0])")
        default:
            // Translators: What VoiceOver says once as several files or folders start to import on the iPhone. %lld is how many, always two or more.
            return InterfaceText.line("phoneImport.importing.other", "Importing \(number: names.count) books")
        }
    }

    // MARK: - Downloading

    /// The progress card's line while a file that is only in iCloud comes
    /// down, before the shared import can read it: "Downloading “Dune”".
    static func downloading(_ name: String) -> String {
        // Translators: Line of the iPhone's import progress card while a file that is only in iCloud comes down. %@ is the file's name, as in "Downloading “Dune”".
        InterfaceText.line("phoneImport.downloading", "Downloading “\(name)”")
    }

    /// What VoiceOver says when a download made no progress for the copy's
    /// stall limit, and the copy was cancelled.
    static func downloadFailed(_ name: String) -> String {
        // Translators: What VoiceOver says when a file's download from iCloud stalled and the import was cancelled. %@ is the file's name.
        InterfaceText.line("phoneImport.downloadFailed", "“\(name)” couldn't be downloaded from iCloud. Check the connection, then add it again.")
    }

    // MARK: - An Import TextMouth's Closing Stopped

    /// How many names the sentence about stopped imports lists before it
    /// counts them instead, as the Mac's sentence about unanswered
    /// duplicates does (`DuplicateCopyWording.unansweredTrashed(titles:)`).
    static let namedStoppedImports = 3

    /// What VoiceOver says at the next launch when TextMouth closed while
    /// imports ran: "Importing “Dune” was stopped when TextMouth closed. Add
    /// it again." Two or three are named ("Importing “Dune” and “Emma” was
    /// stopped..."), and more are counted ("Importing 5 books was
    /// stopped..."), each ending "Add them again." unless `asksToAddAgain` is
    /// false, as over files still on the iPhone (B274). Nil for none.
    static func stoppedWhenClosed(_ names: [String], asksToAddAgain: Bool = true) -> String? {
        guard !names.isEmpty else { return nil }
        // Each case is a whole sentence, so a language may order it as it likes.
        let stopped: String
        if names.count <= namedStoppedImports {
            let list = CountWording.list(names.map { "“\($0)”" })
            // Translators: First sentence of what VoiceOver says at launch when TextMouth had closed during imports. %@ is the quoted names of one to three files, joined as a list, as in "“Dune” and “Emma”".
            stopped = InterfaceText.line("phoneImport.stoppedWhenClosed.importing", "Importing \(list) was stopped when TextMouth closed.")
        } else {
            // Translators: First sentence of what VoiceOver says at launch when TextMouth had closed during the import of four or more files. %lld is how many.
            stopped = InterfaceText.line("phoneImport.stoppedWhenClosed.books", "Importing \(number: names.count) books was stopped when TextMouth closed.")
        }
        guard asksToAddAgain else { return stopped }
        let again = names.count == 1
            // Translators: Last sentence of what VoiceOver says at launch when TextMouth had closed during the import of one file.
            ? InterfaceText.line("phoneImport.stoppedWhenClosed.again", "Add it again.")
            // Translators: Last sentence of what VoiceOver says at launch when TextMouth had closed during the import of several files.
            : InterfaceText.line("phoneImport.stoppedWhenClosed.them", "Add them again.")
        return SentenceWording.joined([stopped, again])
    }

    // MARK: - A Sent File That Stays (B274)

    /// What the library's alert says of `files`, by name, that another app
    /// sent and that the library doesn't have: `reason`, unless it is empty, and
    /// then where they are. Only `reason` for no files, as in every other alert.
    static func alertMessage(_ reason: String, keeping files: [String]) -> String {
        let stays = switch files.count {
        case 0: ""
        // Translators: In the alert about a file another app sent to the iPhone, which was not imported. The alert's buttons are Try Again, Remove and Keep. %@ is the file's name with its extension. Settings is TextMouth's Settings screen, and Storage its section of that name.
        case 1: InterfaceText.line("phoneImport.fileStays", "“\(files[0])” stays on this iPhone until it is imported or you remove it. Settings lists it under Storage.")
        // Translators: In the alert about several files other apps sent to the iPhone, which were not imported. The alert's buttons are Try Again, Remove and Keep. Settings is TextMouth's Settings screen, and Storage its section of that name.
        default: InterfaceText.line("phoneImport.filesStay", "The files stay on this iPhone until they are imported or you remove them. Settings lists them under Storage.")
        }
        return [reason, stays].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// What VoiceOver says once Remove has deleted the files named `names` (B325): "Deleted “Dune.epub” permanently.", or
    /// of several "Deleted 3 files permanently.", in the words of a book's removal. Nil for none.
    static func deleted(_ names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let isOne = names.count == 1
        return RemovalMode.deletePermanently.completionSentence(isOne ? RemovalText.quoted(first) : files(names.count), plural: !isOne)
    }

    /// The button that leaves such a file where it is.
    static var keep: String {
        // Translators: Button of the alert about a file that was not imported: leaves the file on the iPhone.
        InterfaceText.line("common.keep", "Keep")
    }

    /// The heading of such files in Settings, under Storage.
    static var notImportedHeading: String {
        // Translators: Heading in the iPhone's Settings, under Storage, over the files other apps sent that were not imported. Title case.
        InterfaceText.line("phoneImport.notImportedHeading", "Files Not Imported")
    }

    /// The hint of each of them there.
    static var notImportedHint: String {
        // Translators: Hint of a row in the iPhone's Settings that names a file that was not imported. Its press opens an alert.
        InterfaceText.line("phoneImport.notImportedHint", "Asks whether to import the file again or remove it.")
    }

    // MARK: - What the Phone Can't Import Yet

    /// The next step every refusal gives.
    static var refusalNextStep: String {
        // Translators: Last sentence of every refusal of a file the iPhone app can't import yet: the Mac can add it, and the book then comes to the iPhone.
        InterfaceText.line("phoneImport.refusalNextStep", "Add it on your Mac, then send the book here.")
    }

    /// The refusal of a file whose sound is in a codec TextMouth's FFmpeg
    /// does not decode and Apple's converter does (FMT55,
    /// `PhoneImportRefusal.undecodedSound`): "TextMouth can't convert the
    /// sound of “Clip.caf”: it is in a kind of audio it does not read. Add it
    /// on your Mac, then send the book here." The first sentence is the one
    /// every such file is told with (`FFmpegImportWording.soundNotDecoded`),
    /// which names the file itself, by its whole name, as a book of several
    /// tracks needs.
    static func undecodedSoundRefusal(fileName: String) -> String {
        SentenceWording.joined([FFmpegImportWording.soundNotDecoded(fileName: fileName), refusalNextStep])
    }

    /// The refusal of a Word document older than Word 6, which only textutil
    /// reads: "“Notes” is a Word document older than Word 6, which TextMouth
    /// on iPhone can't read. Add it on your Mac, then send the book here."
    static func wordOlderThanSixRefusal(_ name: String?) -> String {
        // Translators: First sentence of the refusal of a Word document older than Word 6, which the iPhone can't read. %@ is the file's quoted name, or "This file".
        let refusal = InterfaceText.line("phoneImport.wordOlderThanSixRefusal", "\(subject(name)) is a Word document older than Word 6, which TextMouth on iPhone can't read.")
        return SentenceWording.joined([refusal, refusalNextStep])
    }

    /// The Word identifier and version disagree. The Mac's converter
    /// can still read some such files (B87).
    static func conflictingWordVersionsRefusal(_ name: String?) -> String {
        // Translators: The Word file names two different file format versions. %@ is its quoted name, or "This file".
        let refusal = InterfaceText.line("phoneImport.conflictingWordVersionsRefusal", "\(subject(name)) lists two different versions of Word.")
        return SentenceWording.joined([refusal, refusalNextStep])
    }

    /// The refusal of a braille book that needs one of a Mac's own braille
    /// tables, `table` by its file name: "“Manuel” needs “fr-bfu-g2.ctb”,
    /// one of a Mac's own braille tables, which TextMouth on iPhone doesn't
    /// have. Add it on your Mac, then send the book here." The Mac has the
    /// table and reads the braille; the book it sends brings its text.
    static func macBrailleTableRefusal(_ name: String?, table: String) -> String {
        // Translators: First sentence of the refusal of a braille book that needs a braille table only a Mac has. %1$@ is the file's quoted name, or "This file". %2$@ is the table's file name, as in "fr-bfu-g2.ctb".
        let refusal = InterfaceText.line("phoneImport.macBrailleTableRefusal", "\(subject(name)) needs “\(table)”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have.")
        return SentenceWording.joined([refusal, refusalNextStep])
    }

    /// The refusal of a book's index file, such as a package document or a
    /// container, which stands for the book kept unpacked in its folder: the
    /// phone is given only the file chosen, so the folder is chosen instead:
    /// "“content” stands for a book kept unpacked in its folder, and TextMouth
    /// on iPhone can read only the file you choose. To add the book, choose its
    /// folder with Import Folder… instead." (FR79). The command is named as
    /// the Add to Library sheet names it.
    static func indexFileRefusal(_ name: String?) -> String {
        let folderChoice = AddToLibraryChoice.importFolder.title
        // Translators: Refusal of a book's index file, such as an EPUB's content.opf, chosen to add on the iPhone, which is given that one file and not the folder around it. %1$@ is the file's quoted name, or "This file". %2$@ is the name of the Add to Library choice that chooses a folder, "Import Folder…": keep it the same as that choice's name.
        return InterfaceText.line("phoneImport.indexFileRefusal", "\(subject(name)) stands for a book kept unpacked in its folder, and TextMouth on iPhone can read only the file you choose. To add the book, choose its folder with \(folderChoice) instead.")
    }

    /// Count missing entries and name one, even for a very long list.
    static func missingTracks(_ name: String?, count: Int, first: String) -> String {
        let folder = AddToLibraryChoice.importFolder.title
        // Translators: A list or CUE sheet is missing audio. %1$@ is the quoted list name, %2$@ a count such as 2 files, %3$@ the first missing file, %4$@ the Import Folder… command.
        return InterfaceText.line("phoneImport.missingTracks", "\(subject(name)) is missing \(files(count)), starting with “\(first)”. To add the whole book, choose all its files together or use \(folder)")
    }

    /// "3 files".
    private static func files(_ count: Int) -> String {
        // Translators: A count of files: those missing from a playlist or a CUE sheet, or those deleted from the iPhone.
        InterfaceText.line("common.countFiles", "\(number: count) files")
    }

    /// Only a lossy WavPack decode needs this advice.
    static func missingCorrection(_ file: String) -> String {
        let folder = AddToLibraryChoice.importFolder.title
        // Translators: %1$@ is a lossy WavPack recording. %2$@ is the name of its correction file if one was made. The ellipsis in %3$@ (Import Folder…) ends the sentence.
        return InterfaceText.line("phoneImport.missingCorrection", "“\(file)” is a lossy recording, so it was imported as AAC. If you also have “\(OwnAudioWording.companionName(of: file))”, you can get Apple Lossless: choose both files together or use \(folder)")
    }

    /// A refusal's subject: the name in quotation marks, or "This file"
    /// when no name is known.
    private static func subject(_ name: String?) -> String {
        guard let name, !name.isEmpty else {
            // Translators: Stands for a file's name at the start of a sentence about refusing it, when no name is known: "This file is in Ogg, which...".
            return InterfaceText.line("phoneImport.subject", "This file")
        }
        return "“\(name)”"
    }

    // MARK: - The Progress Card

    /// The lines the phone's progress card shows under the Mac's title,
    /// "Importing Books", at `now`: while a file is copied, "Downloading
    /// “Dune”" for one coming down from iCloud and otherwise the Mac's first
    /// step, "“Dune”, Reading the file"; once the shared import has it, the
    /// Mac's own lines (`ImportProgressState.lines(at:)`). Empty lines are
    /// left out.
    static func cardLines(copying copy: PhoneImportCopyRun.Status?, state: ImportProgressState, at now: Date) -> [String] {
        if let copy {
            return [copy.isDownloading ? downloading(copy.name) : ImportProgressWording.book(copy.name, step: .readingSource)]
        }
        return state.lines(at: now).filter { !$0.isEmpty }
    }

    /// What VoiceOver reads for the card, when it asks: the Mac's title,
    /// then each line as a sentence, as the Mac's overlay is read.
    static func cardSummary(copying copy: PhoneImportCopyRun.Status?, state: ImportProgressState, at now: Date) -> String {
        ImportProgressWording.spokenStatus(title: ImportProgressWording.title, lines: cardLines(copying: copy, state: state, at: now))
    }
}

/// The two Library cards available from Book Actions and Settings (FR106).
/// Keep only the command in an open menu. Read the card anew on activation.
@MainActor
enum PhoneProgressCommand: Hashable {
    case speakImport, speakDownload

    /// Match the Library's visibility rules, including a copy before the import starts.
    static func offered(importing: Bool, downloading: Bool) -> [Self] {
        var commands: [Self] = []
        if importing { commands.append(.speakImport) }
        if downloading { commands.append(.speakDownload) }
        return commands
    }

    /// The Mac's Library menu command that says the same.
    var shortcut: ShortcutAction {
        switch self {
        case .speakImport: .speakImportProgress
        case .speakDownload: .speakDownloadProgress
        }
    }

    /// The Mac's Library menu names.
    var title: String { shortcut.title }

    /// Wait for the menu to close before reading progress. A completed job gets
    /// the Mac's idle sentence, even if its last progress is still in memory.
    func announceAfterMenu(
        importing: @escaping @MainActor () -> Bool,
        copying: @escaping @MainActor () -> PhoneImportCopyRun.Status?,
        progress: ImportProgress,
        downloadStatus: @escaping @MainActor () -> String
    ) {
        PhoneAnnouncer.schedule(VoiceOverAnnouncer.afterSheetDelay) {
            let words: String
            switch self {
            case .speakImport:
                words = importing()
                    ? PhoneImportWording.cardSummary(copying: copying(), state: progress.state, at: Date())
                    : ImportProgressWording.noImportUnderWay
            case .speakDownload:
                words = downloadStatus()
            }
            VoiceOverAnnouncer.announce(words, priority: .low)
        }
    }
}

/// Hold only command identities while VoiceOver is on Progress or its list
/// is open. An active choice can finish without taking a row away mid-read.
@MainActor
struct PhoneProgressChoices {
    private var focused: [PhoneProgressCommand] = []
    private(set) var opened: [PhoneProgressCommand] = []

    /// The toolbar can follow new jobs until the listener opens its list.
    func commands(live: [PhoneProgressCommand]) -> [PhoneProgressCommand] {
        if !opened.isEmpty { return opened }
        return live.isEmpty ? focused : live
    }

    /// Observe the system's focus without asking it to move.
    mutating func focusChanged(_ hasFocus: Bool, live: [PhoneProgressCommand]) {
        focused = hasFocus ? commands(live: live) : []
    }

    /// Freeze the list as Book Actions does when its menu opens.
    mutating func open(live: [PhoneProgressCommand]) {
        opened = commands(live: live)
    }

    /// Subsequent openings get the jobs running then.
    mutating func close() {
        opened = []
    }
}
