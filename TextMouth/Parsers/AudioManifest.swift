import Foundation
import TextMouthBase

// MARK: - Manifest

/// Optional JSON manifest for ZIP-based audio books.
/// Placed as manifest.json in the ZIP alongside audio files.
///
/// Every name in a manifest is a track's path relative to the folder that
/// holds the manifest (`AudioManifestLocation`). A book's tracks are
/// arranged by `tracks`, or, in a manifest without it, by `order` and
/// `chapters`, as every manifest arranged them before `tracks` existed
/// (`AudioTrackPlan`); a manifest with `segments`, as the DAISY converter
/// writes, plays stretches of its files as sections instead.
package struct AudioManifest: Codable {
    /// The language the narration is in, as the book it was made from writes
    /// it ("en", "de-AT", "English"), so that a later naming of its chapters
    /// knows it (FMT63). Written by the DAISY converter.
    package var language: String?
    /// Custom title for the audio book
    package var title: String?
    /// Author/artist
    package var author: String?
    /// The series the book belongs to (FU100); empty says it has none, and
    /// nil leaves the book's as it is.
    package var series: String?
    /// The book's number in the series, such as "2" or "2.5", as text
    /// however the file writes it; empty and nil as `series` has them.
    package var seriesNumber: String?
    /// Who reads the book aloud; empty and nil as `series` has them.
    package var narrator: String?
    /// Map of filename -> chapter title
    package var chapters: [String: String]?
    /// Ordered list of filenames (overrides alphabetical)
    package var order: [String]?
    /// Sub-file chapter segments for DAISY and other formats where
    /// chapters are defined as time ranges within audio files rather
    /// than whole-file boundaries. When present, this overrides the
    /// simple one-file-per-chapter model.
    package var segments: [AudioSegment]?
    /// The silence, in milliseconds from 0 to 60000, between one track's
    /// end and the next track's start while the book plays on; nil leaves
    /// the default.
    package var pauseBetweenTracksMs: Double?
    /// The book's tracks in the order they play, each with the title its
    /// heading shows and the pause after it, and the group headings over
    /// them. Tracks it leaves out follow, in Finder's order. Nil without
    /// the key.
    package var tracks: [AudioManifestEntry]?

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        title: String? = nil,
        author: String? = nil,
        language: String? = nil,
        series: String? = nil,
        seriesNumber: String? = nil,
        narrator: String? = nil,
        chapters: [String: String]? = nil,
        order: [String]? = nil,
        segments: [AudioSegment]? = nil,
        pauseBetweenTracksMs: Double? = nil,
        tracks: [AudioManifestEntry]? = nil
    ) {
        self.title = title
        self.author = author
        self.language = language
        self.series = series
        self.seriesNumber = seriesNumber
        self.narrator = narrator
        self.chapters = chapters
        self.order = order
        self.segments = segments
        self.pauseBetweenTracksMs = pauseBetweenTracksMs
        self.tracks = tracks
    }

    /// The keys of a manifest's object, as manifest.json spells them, in
    /// the order a problem lists them, the ones a person writes first.
    package enum CodingKeys: String, CodingKey, CaseIterable {
        case title, author, language, series, seriesNumber, narrator, tracks, pauseBetweenTracksMs, order, chapters, segments
    }

    /// The book's title as the manifest gives it, or nil when it gives none
    /// or only blank text (`"title": ""`, `"   "`), so a blank title falls
    /// back to the archive's or folder's name as a missing one does. What
    /// the import (`FileImportService.publishTracks`) and the reading side
    /// (`AudioBookParser`) take; the stored `title` keeps every byte.
    package var bookTitle: String? {
        title?.nonBlank
    }

    /// The book's author as the manifest gives it, or nil when it gives
    /// none or only blank text, so a blank author reads as
    /// `AuthorPlaceholder.unknownAuthor` as a missing one does. The stored `author`
    /// keeps every byte.
    package var bookAuthor: String? {
        author?.nonBlank
    }

    /// `known`, the details a book's row or its tracks' tags have, as this
    /// manifest changes them (FU100), read as every file's are
    /// (`NamedDetails`): the one rule for an import and for an edit taken
    /// later, so the two never disagree. A key the manifest leaves out
    /// changes nothing, and an empty one says the book has none. A number
    /// counts in its own series only, so another series given without one
    /// empties it, and one given for a book of no series isn't taken.
    package func details(over known: NamedDetails) -> NamedDetails {
        let before = NamedDetails.oneLine(known.series)
        let named = series.map(NamedDetails.oneLine) ?? before
        return NamedDetails(
            series: named, number: seriesNumber ?? (named == before ? known.seriesNumber : nil), narrators: [narrator ?? known.narrator]
        )
    }

    /// The pauses a manifest may give, in milliseconds: none at all, up to
    /// one minute.
    package static let pauseRangeMs: ClosedRange<Double> = 0...60_000

    /// The silence, in milliseconds, after each track of a book whose
    /// archive has a manifest, when neither the track nor
    /// `pauseBetweenTracksMs` gives one: a quarter of a second. A book
    /// without a manifest plays straight on from track to track, as it
    /// always has, since many audiobooks split a sentence across two tracks.
    package static let defaultPauseBetweenTracksMs: Double = 250

    /// The silence, in seconds, after `track`, an entry of `tracks` (nil for
    /// a track the list leaves out, or in a manifest without one), while the
    /// book plays on into the next track: the track's own `pauseAfterMs`,
    /// else `pauseBetweenTracksMs`, else the default. It is real time,
    /// whatever the playback speed. A pause outside the range, which only a
    /// manifest changed after its import can hold, is brought within it.
    package func pause(after track: AudioManifestTrack?) -> TimeInterval {
        let milliseconds = track?.pauseAfterMs ?? pauseBetweenTracksMs ?? Self.defaultPauseBetweenTracksMs
        let range = Self.pauseRangeMs
        let held = milliseconds.isFinite ? min(max(milliseconds, range.lowerBound), range.upperBound) : 0
        return held / 1000
    }

    /// Whether `tracks` arranges the book: it is present, and neither
    /// `order` nor `chapters` is, which arranged books before it. An import
    /// refuses a manifest that has both (`AudioManifestCheck`); one read
    /// later, imported before `tracks` existed, keeps the arrangement it
    /// was imported with.
    package var arrangesByTracks: Bool {
        tracks != nil && order == nil && chapters == nil
    }
}

// MARK: - Coding

extension AudioManifest {
    /// Read a manifest as manifest.json stores it. The keys every manifest
    /// has had are read as they always were, so a value of the wrong kind
    /// in one of them fails the whole manifest, which a read then takes for
    /// none (`read(inAudioFolder:)`). The details, `pauseBetweenTracksMs`
    /// and `tracks` are read only when they hold what they should, and as absent
    /// otherwise, so that a manifest read before they existed reads exactly
    /// as it did then. Writing is synthesized, and leaves out every key
    /// whose value is nil, so the manifests the DAISY converter writes are
    /// unchanged. An import checks every key before it reads the book, and
    /// refuses a manifest with any problem (`AudioManifestCheck`).
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        author = try container.decodeIfPresent(String.self, forKey: .author)
        language = try? container.decodeIfPresent(String.self, forKey: .language)
        series = try? container.decodeIfPresent(String.self, forKey: .series)
        // A person may write the number as one, without quotation marks.
        seriesNumber = (try? container.decodeIfPresent(String.self, forKey: .seriesNumber))
            ?? (try? container.decodeIfPresent(Double.self, forKey: .seriesNumber)).map(AudioManifestProblem.number)
        narrator = try? container.decodeIfPresent(String.self, forKey: .narrator)
        chapters = try container.decodeIfPresent([String: String].self, forKey: .chapters)
        order = try container.decodeIfPresent([String].self, forKey: .order)
        segments = try container.decodeIfPresent([AudioSegment].self, forKey: .segments)
        pauseBetweenTracksMs = try? container.decodeIfPresent(Double.self, forKey: .pauseBetweenTracksMs)
        tracks = try? container.decodeIfPresent([AudioManifestEntry].self, forKey: .tracks)
    }
}

// MARK: - The Tracks List

/// One entry of a manifest's `tracks` list: a track, or a group heading.
package enum AudioManifestEntry: Hashable, Sendable {
    /// A track the book plays.
    case track(AudioManifestTrack)
    /// A group heading: a level-1 heading at the start of the next track,
    /// over the tracks that follow, which then have level-2 headings.
    case heading(String)

    /// The keys of an entry's object, as manifest.json spells them.
    package enum CodingKeys: String, CodingKey, CaseIterable {
        case file, title, pauseAfterMs, heading
    }
}

/// A track a manifest's `tracks` list names.
package struct AudioManifestTrack: Hashable, Sendable {
    /// The track's path from the folder holding the manifest.
    package var file: String
    /// The title the track's heading shows; nil (or a blank title) shows
    /// its file's name without the extension.
    package var title: String? = nil
    /// The silence, in milliseconds from 0 to 60000, after the track while
    /// the book plays on; nil takes the manifest's `pauseBetweenTracksMs`.
    package var pauseAfterMs: Double? = nil

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(file: String, title: String? = nil, pauseAfterMs: Double? = nil) {
        self.file = file
        self.title = title
        self.pauseAfterMs = pauseAfterMs
    }
}

extension AudioManifestEntry: Codable {
    /// Read an entry as manifest.json stores it: a track's file as a
    /// string; or an object with `file`, and optionally `title` and
    /// `pauseAfterMs`; or an object with `heading`, a group heading.
    ///
    /// - Throws: a decoding error for an object with both `file` and
    ///   `heading`, or neither, or a value of the wrong kind; the manifest is
    ///   then read without its tracks list.
    package init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let file = try? single.decode(String.self) {
            self = .track(AudioManifestTrack(file: file))
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let file = try container.decodeIfPresent(String.self, forKey: .file)
        let heading = try container.decodeIfPresent(String.self, forKey: .heading)
        switch (file, heading) {
        case (let file?, nil):
            self = .track(AudioManifestTrack(
                file: file,
                title: try container.decodeIfPresent(String.self, forKey: .title),
                pauseAfterMs: try container.decodeIfPresent(Double.self, forKey: .pauseAfterMs)
            ))
        case (nil, let heading?):
            self = .heading(heading)
        default:
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "An entry of tracks names a file or a heading, never both or neither." // l10n: no (a parser's damage reason)
            ))
        }
    }

    /// Write an entry as it is read: a track with nothing but its file as
    /// the file's name, and anything else as an object holding only the
    /// keys that have values.
    package func encode(to encoder: Encoder) throws {
        switch self {
        case .heading(let heading):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(heading, forKey: .heading)
        case .track(let track) where track.title == nil && track.pauseAfterMs == nil:
            var single = encoder.singleValueContainer()
            try single.encode(track.file)
        case .track(let track):
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(track.file, forKey: .file)
            try container.encodeIfPresent(track.title, forKey: .title)
            try container.encodeIfPresent(track.pauseAfterMs, forKey: .pauseAfterMs)
        }
    }
}

// MARK: - Arranging the Tracks

/// A folder of tracks arranged as a book, as its manifest says: the tracks
/// in the order they play, each with the title its heading shows, the
/// group heading that begins at it, its heading's level, and the pause
/// after it. The one arrangement the parser makes chapters and headings
/// from, and the reader takes the pauses between tracks from
/// (`ChapterPauses.betweenTracks(of:inAudioFolder:)`).
///
/// A manifest's `tracks` list (`AudioManifest.arrangesByTracks`) gives the
/// order and the titles, and its group headings: each a level-1 heading at
/// the start of the next track listed, under which every track listed after
/// the first group heading has a level-2 heading, while those before it
/// keep level 1. A track the list leaves out follows the listed ones, in
/// Finder's order, with a level-1 heading of its own, outside any group.
/// Without the list, `order` and `chapters` arrange the book exactly as
/// they always have, every heading level 1; without a manifest, the tracks
/// play in Finder's order, each titled by its file's name.
package struct AudioTrackPlan: Equatable, Sendable {
    /// One track of the book, in the place it plays.
    package struct Track: Equatable, Sendable {
        /// The track's path from the folder holding the manifest, or from
        /// the book's audio folder when it has none.
        package let name: String
        /// The title its heading shows.
        package let title: String
        /// The group heading that begins at this track, a level-1 heading
        /// before the track's own; nil for a track that begins no group.
        package let groupHeading: String?
        /// The level of the track's own heading: 2 under a group heading, 1
        /// otherwise.
        package let level: Int
        /// The silence, in seconds, after the track while the book plays on
        /// into another (`AudioManifest.pause(after:)`): none without a
        /// manifest. Nothing follows the book's last track, so the pause
        /// after it is never kept (`ChapterPauses.betweenTracks`).
        package let pauseAfter: TimeInterval
    }

    /// The tracks, in the order the book plays them.
    package let tracks: [Track]

    /// `names`, the tracks of a book's folder, each spelled as `manifest`
    /// spells it (from the folder holding the manifest), arranged as
    /// `manifest` says; nil arranges them as a folder without a manifest.
    /// Each track is placed once: a name the manifest gives for a track the
    /// folder does not hold, or gives twice, is passed over, as is a group
    /// heading that is blank, and a group heading with no track listed
    /// after it before the next group heading gives way to that one. An
    /// import refuses every such manifest first (`AudioManifestCheck`);
    /// a manifest changed after the import is still read.
    package init(arranging names: [String], by manifest: AudioManifest?) {
        guard let manifest, let entries = manifest.tracks, manifest.arrangesByTracks else {
            // As every book was arranged before the tracks list, with the
            // manifest's pause, if it has one, after every track.
            let pause = manifest?.pause(after: nil) ?? 0
            tracks = AudioBookParser.orderedFileNames(names, manifestOrder: manifest?.order).map { name in
                Track(
                    name: name,
                    title: manifest?.chapters?[name] ?? Self.fileTitle(of: name),
                    groupHeading: nil,
                    level: 1,
                    pauseAfter: pause
                )
            }
            return
        }
        let available = Set(names)
        var listed: [Track] = []
        var placed = Set<String>()
        // The group heading waiting for the next track listed, and whether
        // a group has begun, after which every listed track is in one.
        var waitingHeading: String?
        var groupHasBegun = false
        for entry in entries {
            switch entry {
            case .heading(let heading):
                if let heading = heading.nonBlank {
                    waitingHeading = heading
                }
            case .track(let track):
                guard available.contains(track.file), placed.insert(track.file).inserted else { continue }
                if waitingHeading != nil {
                    groupHasBegun = true
                }
                listed.append(Track(
                    name: track.file,
                    title: track.title?.nonBlank ?? Self.fileTitle(of: track.file),
                    groupHeading: waitingHeading,
                    level: groupHasBegun ? 2 : 1,
                    pauseAfter: manifest.pause(after: track)
                ))
                waitingHeading = nil
            }
        }
        let leftOut = AudioBookParser.orderedFileNames(names.filter { !placed.contains($0) }).map { name in
            Track(name: name, title: Self.fileTitle(of: name), groupHeading: nil, level: 1, pauseAfter: manifest.pause(after: nil))
        }
        tracks = listed + leftOut
    }

    /// The title a track named `name` shows without one of its own: its
    /// file's name without the extension, whatever folder it is in, as
    /// every track without a title has always shown.
    package static func fileTitle(of name: String) -> String {
        ((name as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}

// MARK: - The Pauses Between Tracks

extension ChapterPauses {
    /// The pauses a multi-file audiobook's manifest puts between its tracks,
    /// the manifest's part as the source of the reader's pauses between
    /// chapters: for the chapters `index` records, whose files lie in the
    /// book's audio folder `folder`, each chapter's track arranged as the
    /// parser arranges it (`AudioTrackPlan`), so a pause follows the track
    /// the manifest gives it to, and none follows the last chapter, which
    /// nothing follows. None at all for a book without a manifest, which
    /// plays straight on as it always has, and for every other layout: a
    /// segmented book's sections and the chapters of one file are no
    /// tracks. Computed from the manifest whenever the book loads, never
    /// kept in the index, so a load from the index finds the same pauses.
    /// Reads the manifest from disk: call it off the main thread, as a
    /// book's load does.
    package static func betweenTracks(of index: BookContentIndex, inAudioFolder folder: URL) -> ChapterPauses {
        guard index.audioLayout == .multiFile, let found = AudioManifest.read(inAudioFolder: folder) else { return .none }
        // Every chapter plays one track, or the chapters are not tracks.
        let paths = index.chapters.compactMap(\.audioFilePath)
        guard !paths.isEmpty, paths.count == index.chapters.count else { return .none }
        let names = paths.map(found.location.name(ofTrackAt:))
        let plan = AudioTrackPlan(arranging: names, by: found.manifest)
        let pauseAfterTrack = Dictionary(plan.tracks.map { ($0.name, $0.pauseAfter) }) { first, _ in first }
        return ChapterPauses(afterEachChapter: names.indices.map { chapter in
            chapter == names.count - 1 ? 0 : pauseAfterTrack[names[chapter]] ?? 0
        })
    }
}

// MARK: - Reading a Manifest

extension AudioManifest {
    /// The name of a manifest's file.
    package static let fileName = "manifest.json"

    /// The bytes a UTF-8 byte order mark takes at the start of a file.
    private static let utf8ByteOrderMark = Data([0xEF, 0xBB, 0xBF])

    /// The manifest of the audiobook folder `folder`, found where
    /// `AudioManifestLocation.find(in:)` looks, and read as every read of
    /// the book reads it: nil when the folder has none, and when the one it
    /// has cannot be read or decoded, so that a book whose manifest went
    /// wrong after it was imported still opens, in Finder's order. An import
    /// checks the manifest before it reads the book, and refuses one that
    /// cannot be read, naming the problem (`AudioManifestCheck`).
    package static func read(inAudioFolder folder: URL) -> FoundAudioManifest? {
        guard let location = AudioManifestLocation.find(in: folder),
              let data = try? Data(contentsOf: location.url),
              let manifest = try? decoded(from: data) else { return nil }
        return FoundAudioManifest(manifest: manifest, location: location)
    }

    /// `data`, a manifest file's bytes, decoded as a manifest. A UTF-8 byte
    /// order mark at the start, which some editors write, is passed over,
    /// whatever the version of macOS's own JSON reader does with one.
    ///
    /// - Throws: the decoder's error when `data` does not hold a manifest.
    package static func decoded(from data: Data) throws -> AudioManifest {
        try JSONDecoder().decode(AudioManifest.self, from: withoutByteOrderMark(data))
    }

    /// `data` without the UTF-8 byte order mark it may start with.
    package static func withoutByteOrderMark(_ data: Data) -> Data {
        data.starts(with: utf8ByteOrderMark) ? data.dropFirst(utf8ByteOrderMark.count) : data
    }
}

/// A manifest found in an audiobook's folder, with where it was found,
/// which says how its names are spelled.
package struct FoundAudioManifest {
    /// The manifest.
    package let manifest: AudioManifest
    /// Where it lies in the audiobook's folder.
    package let location: AudioManifestLocation
}

// MARK: - Where the Manifest Lies

/// Where an audiobook folder's manifest.json lies, and so how the tracks it
/// names are spelled: by their paths from the folder holding the manifest.
///
/// The manifest is looked for at the folder's top level, where a ZIP of
/// tracks put beside a manifest by `zip` or by hand leaves it, and, when
/// none is there, inside the folder's one folder: Finder's Compress command
/// puts a folder's contents under the folder's name, so a manifest made
/// beside the tracks lands there.
package struct AudioManifestLocation: Equatable, Sendable {
    /// The manifest's file.
    package let url: URL
    /// The path from the audiobook's folder to the folder holding the
    /// manifest, ending in a slash: "Radio Dramas/" for a manifest inside a
    /// wrapper folder, or "" for one at the top level. A track the manifest
    /// names lies at this followed by its name.
    package let prefix: String

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(url: URL, prefix: String) {
        self.url = url
        self.prefix = prefix
    }

    /// The manifest of the audiobook folder `folder`: manifest.json at its
    /// top level; or, when there is none there and the top level holds
    /// exactly one visible folder and no visible file, manifest.json inside
    /// that folder. Hidden entries, and `__MACOSX`, where Finder keeps the
    /// resource forks of what it compressed, are not counted, as the tracks'
    /// discovery passes over them (`AudioBookParser.audioFiles(in:)`); a
    /// symbolic link is not a folder. Nil when neither place holds one.
    package static func find(in folder: URL) -> AudioManifestLocation? {
        let topLevel = folder.appendingPathComponent(AudioManifest.fileName)
        if topLevel.isExistingFile {
            return AudioManifestLocation(url: topLevel, prefix: "")
        }
        guard let wrapper = onlyVisibleFolder(in: folder) else { return nil }
        let inside = wrapper.appendingPathComponent(AudioManifest.fileName)
        guard inside.isExistingFile else { return nil }
        return AudioManifestLocation(url: inside, prefix: wrapper.lastPathComponent + "/")
    }

    /// Where a manifest written for the audiobook folder `folder`, which has
    /// none, goes so that `find(in:)` finds it (FR17): inside the folder's
    /// one folder, where Finder's Compress command would have put one, when
    /// the top level holds only that folder, so the manifest names the
    /// tracks by their own names; otherwise at the top level.
    package static func forNewManifest(in folder: URL) -> AudioManifestLocation {
        if let wrapper = onlyVisibleFolder(in: folder) {
            return AudioManifestLocation(
                url: wrapper.appendingPathComponent(AudioManifest.fileName),
                prefix: wrapper.lastPathComponent + "/"
            )
        }
        return AudioManifestLocation(url: folder.appendingPathComponent(AudioManifest.fileName), prefix: "")
    }

    /// The track at `path`, relative to the audiobook's folder, as the
    /// manifest names it: relative to the folder holding the manifest.
    /// Every track lies inside that folder; a path outside it, which none
    /// has, is given as it is.
    package func name(ofTrackAt path: String) -> String {
        path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// The path, relative to the audiobook's folder, of the track the
    /// manifest names `name`.
    package func path(ofTrackNamed name: String) -> String {
        prefix + name
    }

    /// The one visible entry of `folder`, when it is a folder; nil when
    /// `folder` holds any other visible entry, or none, or cannot be listed.
    private static func onlyVisibleFolder(in folder: URL) -> URL? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let visible = entries.filter { $0.lastPathComponent != "__MACOSX" }
        guard visible.count == 1, let only = visible.first,
              let values = try? only.resourceValues(forKeys: Set(keys)),
              values.isDirectory == true, values.isSymbolicLink != true else { return nil }
        return only
    }
}
