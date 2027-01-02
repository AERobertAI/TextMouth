import Foundation

/// Folders that belong to this Mac rather than to the data directory: they
/// never sync, and they stay usable while the data directory is unavailable.
/// Under hosted tests they are inside the test sandbox (`TextMouthRuntime`).
package enum MachineLocalPaths {
    /// ~/Library/Application Support/com.textmouth.TextMouth. (Not
    /// ~/Library/Application Support/TextMouth, where the oldest releases
    /// kept their library and which the legacy migration still reads.)
    package static var root: URL {
        TextMouthRuntime.current.homeDirectory
            .appendingPathComponent("Library/Application Support/com.textmouth.TextMouth", isDirectory: true)
    }

    /// ~/Library/Logs/TextMouth: the diagnostic logs when Storage settings
    /// put them on this Mac, and while the data directory can't take them
    /// (`TextMouthPaths.logDestination`).
    package static var logs: URL {
        TextMouthRuntime.current.homeDirectory.appendingPathComponent(logsInHome, isDirectory: true)
    }

    /// How Storage settings, VoiceOver, and log lines name `logs`.
    package static let logsName = "~/" + logsInHome

    /// Where `logs` is inside the home directory.
    private static let logsInHome = "Library/Logs/TextMouth"

    /// Private readers stay on this device, outside the movable data directory.
    package static var temporaryBooks: URL {
        root.appendingPathComponent("Temporary Books", isDirectory: true)
    }

    /// The spelling used by imports and the one used by the protection
    /// cache, each with and without the system's /private.
    private static let temporaryPrefixes = Set(
        [temporaryBooks, temporaryBooks.standardizedFileURL].flatMap(DiagnosticLog.dataDirectoryPrefixes(of:))
    )

    /// A last check for callers with just a source path, including a row
    /// reconstructed from a package without passing its home.
    package static func isTemporarySource(_ path: String) -> Bool {
        !path.isEmpty && temporaryPrefixes.contains { path.hasPrefix($0) }
    }

    /// Copies of the books open in readers, so an open audiobook keeps
    /// playing when the sync service removes its download or the network
    /// goes away.
    package static var workingCopies: URL {
        root.appendingPathComponent("Working Copies", isDirectory: true)
    }

    /// Books' old text, each copied aside with the book's saved places as
    /// they were while a rebuild of its text moves them to the new text
    /// (T06's branch D, `PlaceSnapshot`): this Mac's own, never in the data
    /// directory, which a cloud library would upload.
    package static var placeSnapshots: URL {
        root.appendingPathComponent("Place Snapshots", isDirectory: true)
    }

    /// The text of each book being edited with Edit Text, as TextMouth last
    /// took or wrote it, kept with the book's places, from which each edit
    /// taken moves them (T06's branch E, `PlaceSnapshot`): this Mac's own,
    /// never in the data directory. It is apart from `placeSnapshots`, whose
    /// launch recovery finishes rebuilds' leftovers and removes any folder
    /// there without a record. Never nest one folder in the other.
    package static var editTextSnapshots: URL {
        root.appendingPathComponent("Edit Text Snapshots", isDirectory: true)
    }

    /// A book's text and its index as they were, kept from just before a
    /// re-read from Book Settings replaces them until the book's record
    /// holds the new reading (`RereadJournal`, FR33's review): this device's
    /// own, never in the data directory. A launch that finds one puts the
    /// book back as it was, so a re-read the system stopped half-way leaves
    /// no new text beside an old record. Apart from `placeSnapshots`, whose
    /// launch recovery removes any folder there without its own record.
    package static var rereadJournals: URL {
        root.appendingPathComponent("Reread Journals", isDirectory: true)
    }

    /// New readings of scans some of whose pages came back with less text,
    /// each kept until the listener says which text the book is to have
    /// (`HeldTextReading`, B225): this device's own, never in the data
    /// directory, and not a cache, since reading the pages again takes minutes.
    package static var heldTextReadings: URL {
        root.appendingPathComponent("Held Text Readings", isDirectory: true)
    }

    /// What is noted of the conversion of a library book while its converted
    /// files lie beside the files they were made from
    /// (`AudioConversionJournal`, FU107): this device's own, never in the data
    /// directory. A launch that finds a note removes what a stop left there.
    package static var conversionJournals: URL {
        root.appendingPathComponent("Conversion Journals", isDirectory: true)
    }

    /// A note of each book whose file TextMouth reads by itself at this
    /// moment (`ReadingNotes`, B298): this device's own, never in the data
    /// directory. A launch that finds one was ended by that reading, and
    /// leaves the book as it is. Not in the Caches folder, which the system
    /// may empty between the two.
    package static var readingNotes: URL {
        root.appendingPathComponent("Reading Notes", isDirectory: true)
    }

    /// Archives being extracted for import, while the data directory is on
    /// the startup volume.
    package static var archiveExtraction: URL {
        root.appendingPathComponent("Archive Extraction", isDirectory: true)
    }

    /// Packages being built by imports, while the data directory is on the
    /// startup volume.
    package static var importStaging: URL {
        root.appendingPathComponent("Import Staging", isDirectory: true)
    }

    /// The text of each edit under way in the iPhone's editor (FR84), kept
    /// while it is unsaved so that iOS ending the app loses none of it
    /// (`PhoneFileEditorDrafts`): this device's own, never in the data
    /// directory, which a cloud library would upload to every other device.
    package static var editorDrafts: URL {
        root.appendingPathComponent("Editor Drafts", isDirectory: true)
    }

    /// The books this Mac keeps downloaded (Keep on This Mac, `KeptBooks`):
    /// a choice of this Mac's own, which another Mac sharing the library
    /// never reads, so it is kept here rather than in the data directory.
    package static var keptBooks: URL {
        root.appendingPathComponent("Kept Books.json", isDirectory: false)
    }

    /// Whether this Mac keeps the reading list's books downloaded in a cloud
    /// library (`KeptBooks.keepsReadingListBooks`): a choice of this Mac's
    /// own, beside `keptBooks`, since another Mac sharing the library
    /// decides for itself.
    package static var keepReadingListBooks: URL {
        root.appendingPathComponent("Keep Reading List Books.json", isDirectory: false)
    }

    /// The conflict copies this Mac has told the listener about
    /// (`ConflictCopyMemory`), each once: a choice of this Mac's own, since
    /// another Mac sharing the library reports for itself.
    package static var conflictCopiesReported: URL {
        root.appendingPathComponent("Conflict Copies Reported.json", isDirectory: false)
    }

    #if os(macOS)
    /// Where the TextMouth that runs takes what `tmouth` asks of it
    /// (`AppChannel`, FR132): a folder only this user can open, with a
    /// socket in it. Another Mac sharing the library has its own.
    package static var terminalChannel: URL {
        root.appendingPathComponent("Terminal", isDirectory: true)
    }
    #endif

    /// The hidden staging folders data-directory moves have begun and not yet
    /// cleaned up (`MigrationStagingLeftovers`): a journal of this Mac's own,
    /// since the folders are on a volume that may be away, and a sweep at
    /// launch removes only what it lists.
    package static var moveLeftovers: URL {
        root.appendingPathComponent("Move Leftovers.json", isDirectory: false)
    }

    /// ~/Library/Caches/com.textmouth.TextMouth: what TextMouth can always
    /// make again from the data directory. Time Machine leaves the Caches
    /// folder out of backups, and macOS may empty it when the disk runs low.
    package static var caches: URL {
        TextMouthRuntime.current.homeDirectory
            .appendingPathComponent("Library/Caches/com.textmouth.TextMouth", isDirectory: true)
    }

    /// The braille tables unpacked from `BrailleTables.pack` at first use (`BrailleTableUnpacker`), one folder for each liblouis
    /// release: made again from the pack whenever a file is missing, so macOS or iOS may empty the Caches folder.
    package static var brailleTables: URL {
        caches.appendingPathComponent("BrailleTables", isDirectory: true)
    }

    /// The reading text of the large books this Mac opened lately
    /// (`ReadingTextCache`), each kept for a day after it was last used.
    package static var readingTextCache: URL {
        caches.appendingPathComponent("Reading Text", isDirectory: true)
    }

    /// What opening a transcribed audiobook last found each of its audio
    /// files to be, when it had to read one whole to tell that it still
    /// holds what was transcribed (`TranscriptAudioSecondLook`, B118): read
    /// again only after the file changes once more, and made again whenever
    /// macOS or iOS empties the Caches folder.
    package static var transcriptAudioChecks: URL {
        caches.appendingPathComponent("Transcript Audio Checks", isDirectory: true)
    }

    /// Why the analysis of an audiobook failed, how often, and what its files,
    /// TextMouth, and the system were then (`AudioAnalysisFailures`, B105):
    /// after some failures in a row, the launch leaves such a book alone until
    /// one of them changes.
    package static var audioAnalysisFailures: URL {
        caches.appendingPathComponent("Audio Analysis Failures", isDirectory: true)
    }

    /// Each EPUB's chapter-to-document map, kept for the formatted Book
    /// content (`FormattedDocumentMapCache`): found again from the book's
    /// file whenever macOS or iOS empties the Caches folder.
    package static var formattedDocumentMaps: URL {
        caches.appendingPathComponent("Formatted Documents", isDirectory: true)
    }

    /// Each book's reading text, kept for Search Library
    /// (`LibrarySearchTextStore`): made again by a search whenever a book's
    /// content.md changes, and by the next search when macOS empties the
    /// Caches folder.
    package static var librarySearchText: URL {
        caches.appendingPathComponent("Search Text", isDirectory: true)
    }
}
