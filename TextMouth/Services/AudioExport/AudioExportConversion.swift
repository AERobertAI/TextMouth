import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers
import TextMouthSearch

// MARK: - What Is Asked

/// How an export writes an audiobook's audio in another format (FMT30): the
/// format, one of the audio editor's, and what becomes of a book of several
/// tracks. An export without one copies the audio as it is.
struct AudioExportConversion: Equatable, Sendable {
    /// The format of the files written.
    let format: AudioExportFormat
    /// Whether a book of tracks becomes one file, with its headings as
    /// chapters; otherwise each track is converted into a file of its own. A
    /// book of one file is one either way.
    var joinsTracks = true
    /// In a plan, the tracks and headings selected when the dialog opened.
    /// Nil for the picker's choice or a book stored in one file.
    var source: AudioExportSource?

    /// Whether `item`, a book's audio, becomes one file: every book but one
    /// whose tracks are converted each on its own.
    func makesOneFile(of item: BookExportItem) -> Bool {
        item.folderName == nil || joinsTracks
    }

    /// The name of the file of this format made of the file or book named
    /// `name`, which has no extension.
    func fileName(_ name: String) -> String {
        "\(name).\(format.fileExtension)"
    }
}

// MARK: - The Picker's Choices

extension AudioExportFormat {
    /// The `id` of the Convert audio to picker's first choice, the audio as it
    /// is.
    static let unchangedChoiceID = "audio-unchanged"

    /// The `id` of this format's choice in the picker.
    var choiceID: String { "audio-\(rawValue)" }

    /// The format whose choice has the `id` given; nil for any other choice.
    init?(choiceID: String) {
        guard let format = Self.allCases.first(where: { $0.choiceID == choiceID }) else { return nil }
        self = format
    }
}

// MARK: - What Is Converted

/// The audio of one exported file: an audiobook's one file, one of its
/// tracks, or all of them in the order the book plays them, with the headings
/// that begin in them.
struct AudioExportSource: Equatable, Sendable {
    /// One audio file.
    struct Track: Equatable, Sendable {
        /// Its path inside `folder`.
        let path: String
        /// The name of the plain copy and the title for a converted track.
        let name: String
        let title: String
        /// The book's picture candidates when this recording was offered.
        let coverFiles: [AudioExportCover.File]
        /// The item the listener was offered and the version of its contents.
        private let identity: BookExportService.ItemIdentity?
        // An in-place write can leave the size and modification date
        // unchanged. The status-change time still records the edit.
        private let stamp: ContentFileIdentity?

        /// Collect metadata without reading or downloading any sound.
        init(path: String, in folder: URL, name: String, title: String, coverFiles: [AudioExportCover.File] = []) {
            self.path = path
            self.name = name
            self.title = title
            self.coverFiles = coverFiles
            let url = folder.appendingPathComponent(path)
            (identity, stamp) = DatalessFiles.withoutDownloading {
                (BookExportService.ItemIdentity(ofItemAt: url), ContentFileIdentity(of: url))
            }
        }

        /// The same size for the dialog and the space check.
        var byteCount: Int64 { stamp?.byteCount ?? 0 }

        /// Refuse another recording at the old name, including a symlink
        /// or a different track now reachable under the same capitals.
        func check(at url: URL) throws {
            guard let current = BookExportService.ItemIdentity(ofItemAt: url),
                  let contents = ContentFileIdentity(of: url) else {
                throw AudioExportError.missingTrack(url.lastPathComponent)
            }
            guard current == identity, contents == stamp else {
                throw AudioExportError.changedSource(url.lastPathComponent)
            }
        }

        /// A one-file import may have kept a symbolic link. A plain
        /// copy of the link could be broken the moment it leaves the
        /// book's folder. Copy the same recording we checked for reading.
        func copy(at url: URL, to scratch: URL) throws {
            try check(at: url)
            let recording = url.resolvingSymlinksInPath()
            try FileManager.default.copyItem(at: recording, to: scratch)
            try check(at: url)
        }
    }

    /// One heading: its title, the number of the track it begins in, counted
    /// from 0, and its time there, in seconds.
    struct Heading: Equatable, Sendable {
        let title: String
        let track: Int
        let start: TimeInterval
    }

    /// The folder the tracks' paths start from.
    let folder: URL
    /// The files, in the order they are joined.
    let tracks: [Track]
    /// The headings, in the order the book lists them.
    let headings: [Heading]
    /// The file's title: the book's, or its track's.
    let title: String
    /// The details from the same record as the headings.
    var details = NamedDetails()
    /// The possible pictures in preference order. Read them only when
    /// writing a format that can hold the cover.
    var coverFiles: [AudioExportCover.File] { tracks.first?.coverFiles ?? [] }
    /// Only a joined file needs every named track.
    var missingTracks: [String] = []
    /// The size of what the export of this book still converts after this
    /// file, in bytes: its later tracks. The first track's check of the disk
    /// then answers for them all.
    var bytesToFollow: Int64 = 0
    /// How many more files may need their own copy of the cover.
    var tracksToFollow = 0

    /// Where `track` is.
    func url(of track: Track) -> URL {
        folder.appendingPathComponent(track.path)
    }

    /// Only one track without more headings in the index uses the
    /// file's embedded markers. A single later heading is a section.
    var usesEmbeddedChapters: Bool {
        tracks.count == 1 && headings.count < 2 && (headings.first?.start ?? 0) == 0
    }

    /// Each track by itself, with its own headings and the total size of
    /// the files after it. One pass backwards counts those bytes for every
    /// track without re-reading the book's folder and index for each file.
    func separateTracks() -> [AudioExportSource] {
        let byTrack = Dictionary(grouping: headings, by: \.track)
        var following: Int64 = 0
        var separate = tracks.enumerated().reversed().map { index, track in
            let own = (byTrack[index] ?? []).map { Heading(title: $0.title, track: 0, start: $0.start) }
            defer { following = following.clampedPlus(track.byteCount) }
            return AudioExportSource(
                folder: folder, tracks: [track], headings: own, title: track.title,
                details: details, bytesToFollow: following, tracksToFollow: tracks.count - index - 1
            )
        }
        separate.reverse()
        return separate
    }

    /// Verify the offered tracks before reading and again before delivery.
    /// The file may have changed or gone to the cloud during conversion.
    func check(access: MaintenanceFileAccess, cancellation: BookExportCancellation) throws {
        try cancellation.checkCancelled()
        guard !access.isInCloud(folder) else { throw AudioEditError.audioInCloud }
        if let missing = missingTracks.first {
            throw AudioExportError.missingTrack((missing as NSString).lastPathComponent)
        }
        for track in tracks {
            try cancellation.checkCancelled()
            let file = url(of: track)
            guard !access.isInCloud(file) else { throw AudioEditError.audioInCloud }
            try access.read(file) { try track.check(at: file) }
        }
    }
}

// MARK: - What Went Wrong

/// Why an audiobook's audio could not be converted, in the words the end of
/// the export says. The room a disk lacks is `SpeechExportError.notEnoughSpace`.
enum AudioExportError: LocalizedError, LogDescribing, Equatable {
    /// A track the book's record names is not in its folder: its file name.
    case missingTrack(String)
    /// The file or book is no longer the one offered to the listener.
    case changedSource(String)
    /// A file that can't be read as audio, or that TextMouth never decodes
    /// itself (Ogg): its file name.
    case unreadableTrack(String)
    /// The file would be larger than its format can hold: about how large.
    case tooLarge(format: AudioExportFormat, needed: Int64)
    /// The renderer failed, or wrote another length than the tracks have:
    /// why, for the debug log.
    case notConverted(String)

    var errorDescription: String? {
        switch self {
        case .missingTrack(let name):
            // Translators: Why an audiobook's audio could not be converted by an export: a track of the book isn't in its folder. %@ is the track's file name.
            return InterfaceText.line("audioExportError.missingTrack", "The track “\(name)” is missing from the book.")
        case .changedSource(let name):
            return AudioExportWording.changed(name)
        case .unreadableTrack(let name):
            // Translators: Why an audiobook's audio could not be converted by an export: one of its files can't be read as audio. %@ is the file's name. "Unchanged" is the first choice of the Convert audio to picker.
            return InterfaceText.line("audioExportError.unreadableTrack", "“\(name)” can't be converted. Export the audio unchanged instead.")
        case .tooLarge(let format, let needed):
            let most = (format.renderFormat.largestFile ?? .max).interfaceFileSize()
            // Translators: Why an audiobook's audio could not be converted by an export: the file would be larger than its format allows. %1$@ is the format, such as WAV, %2$@ the largest size, such as 4 GB, and %3$@ the size needed.
            return InterfaceText.line("audioExportError.tooLarge", "\(format.title) files hold at most \(most), and this one needs about \(needed.interfaceFileSize()). Choose another format.")
        case .notConverted:
            // Translators: Why an audiobook's audio could not be converted by an export, whatever the technical reason, which goes to the debug log.
            return InterfaceText.line("audioExportError.notConverted", "The audio couldn't be converted.")
        }
    }

    var logDescription: String {
        switch self {
        case .missingTrack: return "a track is missing" // l10n: no (debug log, stays English)
        case .changedSource: return "the offered audio changed" // l10n: no (debug log, stays English)
        case .unreadableTrack: return "a track can't be read as audio" // l10n: no (debug log, stays English)
        case .tooLarge(let format, let needed): return "too large for \(format.rawValue): \(needed) bytes" // l10n: no (debug log, stays English)
        case .notConverted(let reason): return "the audio couldn't be converted: \(reason)" // l10n: no (debug log, stays English)
        }
    }
}

/// An exported audio file that has not every chapter of its book: a format
/// holds only so many (`AudioExportFormat.mostChapters`), or the markers of a
/// WAV, AIFF, or CAF file could not be written.
struct BookExportChapterLoss: Equatable, Sendable {
    /// The exported file's name.
    let fileName: String
    /// How many chapters it has: the first ones.
    let kept: Int
    /// How many it was to have.
    let total: Int
}
