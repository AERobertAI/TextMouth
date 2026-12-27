import Foundation
import TextMouthBase

/// Parses audio files into DocumentContent for the reader.
/// For single audio files: extracts chapter markers if available (M4B), otherwise single chapter.
/// For multi-file audio books (from ZIP): each file becomes a chapter.
package enum AudioBookParser {

    /// For audio books, 10 characters = 1 second of audio.
    /// All time calculations use this constant to convert character offsets
    /// to/from seconds: the placeholders here, the content index's inferred
    /// lengths, and the reader's clock (`ReaderViewModel.audioCharsPerSecond`
    /// names it), so it lives with the parsers, below them all (FR76).
    package static let audioCharsPerSecond: Double = 10.0

    /// How many placeholder characters stand for `duration` seconds of
    /// audio: `audioCharsPerSecond` a second, at least 1,
    /// and at most `BookContentIndex.maximumCharacterCount`, the most the
    /// index accepts on every reopen. A file's header can claim any length,
    /// so the count is worked out and bounded as a `Double` before it
    /// becomes an `Int`: no length traps (`Int(_:)` does on infinity, NaN,
    /// and from about 9.2e17 seconds on), and none builds a placeholder
    /// gigabytes long. A length that is not a finite number above zero
    /// gets 1.
    package static func placeholderLength(for duration: TimeInterval) -> Int {
        guard duration.isFinite, duration > 0 else { return 1 }
        let characters = duration * audioCharsPerSecond
        return max(1, Int(min(characters, Double(BookContentIndex.maximumCharacterCount))))
    }

    package static func time(forCharacterOffset offset: Int) -> TimeInterval {
        Double(offset) / audioCharsPerSecond
    }

    package static func characterOffset(forTime time: TimeInterval) -> Int {
        Int(time * audioCharsPerSecond)
    }

    /// Respect an explicit order without repeating a file when a manifest lists
    /// it twice; append unlisted files in Finder-style numeric order.
    package static func orderedFileNames(_ names: [String], manifestOrder: [String]? = nil) -> [String] {
        let alphabetical = names.sortedStably { $0.localizedStandardCompare($1) == .orderedAscending }
        guard let manifestOrder, !manifestOrder.isEmpty else { return alphabetical }
        let available = Set(names)
        var seen = Set<String>()
        let requested = manifestOrder.filter { available.contains($0) && seen.insert($0).inserted }
        let requestedSet = Set(requested)
        return requested + alphabetical.filter { !requestedSet.contains($0) }
    }

    /// Which tracks a scan of a folder takes. The import's scans run before
    /// the conversion and must find every file the import converts; a
    /// package's scans run after it, so a file of a converted format there is
    /// not one the book plays.
    package enum TrackScan: Equatable {
        /// A folder being imported, or the staged copy about to be
        /// converted: every format the import accepts
        /// (`BookFormat.audio.fileExtensions`), those it converts included.
        case importing
        /// A book's own folder of tracks (loading the reader, re-analysis, a
        /// manifest edit, the library's checks): the formats TextMouth plays
        /// as they are, and Ogg, which the library still converts
        /// (`BookFormat.packageTrackExtensions`), and of the other converted
        /// formats only TextMouth's own CAF (`isOwnCAF(atPath:)`).
        /// A stray .aifc, .au, .ac3, or CAF of another origin, left by an
        /// older ZIP import, is not a track: taking it would fail the whole
        /// book, or decode it in TextMouth's process and shift the chapters
        /// after it under the listener's places and bookmarks.
        case package
    }

    /// Whether the CAF at `relativePath`, its path from the folder being
    /// scanned, is one TextMouth wrote itself, by its name and its place.
    /// TextMouth writes CAF files in several places, and two of them can
    /// lie inside a folder a scan reads:
    ///
    /// - A recording's original take, `PackageFileNames.originalTakeFileName`, at
    ///   the package's root (the scan's top level when it reads the
    ///   package).
    /// - A punch-in's take, `<ID>.caf` in `AudioEditPackage.takesFolder`
    ///   (`audioEdits/takes`), also at the package's root.
    ///
    /// The rest are written outside every package, so no scan meets them:
    /// the audio editor's processed stretches and silence
    /// (`AudioFilterProcessor`, `AudioEditComposition`) and its clips
    /// (`AudioEditorModel`) go to this Mac's scratch folder (their
    /// temporary files are hidden besides), and a recording's take in
    /// progress (`RecordingTakeFiles`) to the recordings folder until it is
    /// kept as the original take above.
    ///
    /// A CAF of the same name elsewhere (inside a subfolder, say) is a stray.
    package static func isOwnCAF(atPath relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts == [PackageFileNames.originalTakeFileName] { return true }
        guard parts.count == 3,
              parts[0] == PackageFileNames.audioEditsFolderName,
              parts[1] == PackageFileNames.audioEditTakesFolderName else { return false }
        return (parts[2] as NSString).pathExtension.lowercased() == PackageFileNames.recordingTakeExtension
    }

    /// Find the same playable candidates during import and reader loading.
    /// ZIPs commonly contain a wrapper folder; AppleDouble sidecars and symbolic
    /// links inside the folder are not chapters, even when their names have an
    /// audio extension. The folder itself may be a symbolic link: whoever named
    /// it chose to read what it leads to, so it is read as that folder
    /// (`resolvingALinkedFolder(_:)`), while the links inside it stay unfollowed.
    /// - Parameter scan: which formats are tracks (`TrackScan`). Every app
    ///   caller passes it, so each says whether it runs before the import's
    ///   conversion or on a package; the default, the import's list, is what
    ///   this function always did, and is only what older callers (and
    ///   tests) that name no scan rely on.
    package static func audioFiles(in directory: URL, scan: TrackScan = .importing) throws -> [URL] {
        let extensions = Set(BookFormat.audio.fileExtensions)
        let packageExtensions = BookFormat.packageTrackExtensions
        return try regularFiles(in: directory) { file in
            let fileExtension = file.pathExtension.lowercased()
            switch scan {
            case .importing:
                return extensions.contains(fileExtension)
            case .package:
                // A format played as it is; or a CAF of TextMouth's own,
                // known by its place, so its path is worked out for a CAF only.
                return packageExtensions.contains(fileExtension)
                    || (fileExtension == PackageFileNames.recordingTakeExtension
                        && isOwnCAF(atPath: relativeName(of: file, in: directory)))
            }
        }
    }

    /// The regular files in `directory`, at any depth, that `accepts` takes,
    /// in Finder's order by their paths from it: the one walk that finds a
    /// book's tracks (`audioFiles(in:scan:)`) and the cue sheets beside them
    /// (`CueSheetArrangement`), so both pass over the same things. Hidden
    /// files, Finder's `__MACOSX` folder, and symbolic links inside the
    /// folder are passed over; the folder itself may be a link, which is read
    /// as the folder it leads to (`resolvingALinkedFolder(_:)`).
    /// - Parameter excludesAll: Stop at the first regular file that rules
    ///   out the entire selection, returning nothing without sorting.
    /// - Throws: `AudioParseError.noAudioFiles` when the folder cannot be
    ///   walked at all, or the error the walk met.
    package static func regularFiles(
        in directory: URL, unless excludesAll: (URL) -> Bool = { _ in false }, accepting accepts: (URL) -> Bool
    ) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey]
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: resolvingALinkedFolder(directory),
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else { throw AudioParseError.noAudioFiles }

        var files: [URL] = []
        for case let file as URL in enumerator {
            let values = try file.resourceValues(forKeys: keys)
            // A link is neither a regular file nor entered as a folder, so
            // the guard below passes it over. The skip is for Finder's
            // metadata folder alone (`skipFinderMetadataFolder`).
            if enumerator.skipFinderMetadataFolder(file, isDirectory: values.isDirectory) { continue }
            guard values.isRegularFile == true else { continue }
            if excludesAll(file) { return [] }
            if accepts(file) { files.append(file) }
        }
        if let enumerationError { throw enumerationError }
        return files.sortedStably {
            relativeName(of: $0, in: directory).localizedStandardCompare(
                relativeName(of: $1, in: directory)
            ) == .orderedAscending
        }
    }

    /// `directory` as the folder to walk: the folder a symbolic link leads to
    /// when `directory` is itself a link, since the file manager's enumerator
    /// refuses a link ("couldn't be opened", as if the folder were damaged),
    /// and `directory` as it is otherwise, its spelling kept (a path through
    /// /var stays one). A link that leads nowhere is returned as it is, and
    /// the enumerator reports it.
    package static func resolvingALinkedFolder(_ directory: URL) -> URL {
        let isLink = (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        return isLink ? directory.resolvingSymlinksInPath() : directory
    }

    /// The path from `directory` of each track `audioFiles(in:scan:)` finds
    /// there, in Finder's order: "Disc 2/03.mp3".
    package static func trackPaths(in directory: URL, scan: TrackScan = .importing) throws -> [String] {
        try audioFiles(in: directory, scan: scan).map { relativeName(of: $0, in: directory) }
    }

    /// Manifest filenames are relative to the audio directory, so tracks with
    /// the same basename on different discs remain distinct.
    package static func relativeName(of file: URL, in directory: URL) -> String {
        // Foundation may return /private/var for a directory supplied as /var.
        // Compare canonical paths before removing the base-directory prefix.
        let basePath = directory.resolvingSymlinksInPath().path
        return String(file.resolvingSymlinksInPath().path.dropFirst(basePath.count + 1))
    }

    /// Where the chapters of a book of one audio file came from
    /// (`parseFile(url:prober:fallbackChapters:)`).
    package enum ChapterSource: Equatable, Sendable {
        /// The file's own chapter markers, which always win.
        case file
        /// A podcast episode's chapters kept beside the file (FMT25), taken
        /// because the file has none of its own.
        case podcastChapters
        /// None: the book is one chapter, the whole file. Any podcast's
        /// chapters given for it begin past its end.
        case wholeFile
    }

    /// Parse a single audio file. Extracts chapters from M4B metadata if
    /// available, or takes a podcast's chapters kept beside it
    /// (`parseFile(url:prober:fallbackChapters:)`).
    /// - Parameters:
    ///   - prober: checks that the file plays and measures it; the app's
    ///     AVFoundation probe unless a test stands in for it.
    ///   - fallbackChapters: a podcast episode's chapters, kept beside its
    ///     audio (FMT25), for a file without chapters of its own.
    /// - Throws: `AudioParseError.unplayableFile` naming the file when it
    ///   cannot be played (see `AudioMediaProbe`).
    package static func parse(
        url: URL,
        prober: AudioMediaProber = .avFoundation,
        fallbackChapters: PodcastChapters? = nil
    ) async throws -> DocumentContent {
        try await parseFile(url: url, prober: prober, fallbackChapters: fallbackChapters).content
    }

    /// The title a book of the one audio file at `url` takes: the title its
    /// tags give (`metadataTitle`), or its file's name without the
    /// extension. A list of places read from the file by hand titles the
    /// sound before its first place the same way
    /// (`FileChapterReaders.placedChapters`).
    package static func bookTitle(metadataTitle: String?, of url: URL) -> String {
        metadataTitle ?? url.deletingPathExtension().lastPathComponent
    }

    /// Parse a single audio file, saying where its chapters came from.
    /// Extracts chapters from M4B metadata if available. A file without
    /// any takes `fallbackChapters`, a podcast episode's chapters kept
    /// beside it (FMT25), when they fit it
    /// (`PodcastChapters.bookChapters(fileDuration:)`): each is a chapter
    /// with one heading, as each of the file's own is. The file's own
    /// chapters always win.
    /// - Parameters:
    ///   - prober: checks that the file plays and measures it; the app's
    ///     AVFoundation probe unless a test stands in for it.
    ///   - fallbackChapters: a podcast episode's chapters, kept beside its
    ///     audio, for a file without chapters of its own; nil for none.
    /// - Throws: `AudioParseError.unplayableFile` naming the file when it
    ///   cannot be played (see `AudioMediaProbe`).
    package static func parseFile(
        url: URL,
        prober: AudioMediaProber = .avFoundation,
        fallbackChapters: PodcastChapters? = nil
    ) async throws -> (content: DocumentContent, chapterSource: ChapterSource) {
        // One file in, one duration out.
        let totalSeconds = try await playableDurations(
            of: [(name: url.lastPathComponent, url: url)],
            prober: prober
        )[0]

        // Try to extract metadata
        let metadata = await AudioFileMetadata.metadata(of: url)
        let title = bookTitle(metadataTitle: metadata.title, of: url)
        let author = metadata.artist ?? AuthorPlaceholder.unknownAuthor

        // Try to extract chapter markers, or take a podcast's chapters
        let (chapters, source) = await markers(of: url, lasting: totalSeconds, fallback: fallbackChapters)

        if chapters.isEmpty {
            // Single chapter for the whole file
            // Use a placeholder text with duration info for character-based position tracking
            let placeholderLength = placeholderLength(for: totalSeconds)
            let placeholderText = String(repeating: " ", count: max(1, placeholderLength))

            let chapter = Chapter(
                title: title,
                text: placeholderText,
                headings: [Heading(level: 1, text: title, chapterIndex: 0, characterOffset: 0)]
            )
            return (DocumentContent(title: title, author: author, chapters: [chapter]), source)
        } else {
            // Multiple chapters, from metadata or from a podcast's chapters
            var parsedChapters: [Chapter] = []
            for (index, ch) in chapters.enumerated() {
                let chDuration = ch.duration > 0 ? ch.duration : 1
                let placeholderLength = placeholderLength(for: chDuration)
                let placeholderText = String(repeating: " ", count: max(1, placeholderLength))

                let heading = Heading(level: 1, text: ch.title, chapterIndex: index, characterOffset: 0)
                parsedChapters.append(Chapter(
                    title: ch.title,
                    text: placeholderText,
                    headings: [heading]
                ))
            }
            return (DocumentContent(title: title, author: author, chapters: parsedChapters), source)
        }
    }

    /// The chapters of the one audio file at `url`, lasting `fileDuration`
    /// seconds, and where they came from: the file's own chapter markers,
    /// which always win; without any, those of `fallback`, a podcast's
    /// chapters, that fit the file (`PodcastChapters.bookChapters(fileDuration:)`);
    /// and none when neither gives any.
    private static func markers(
        of url: URL,
        lasting fileDuration: TimeInterval,
        fallback: PodcastChapters?
    ) async -> (chapters: [(title: String, startTime: TimeInterval, duration: TimeInterval)], source: ChapterSource) {
        let own = await AudioFileMetadata.chapters(of: url)
        if !own.isEmpty {
            return (own, .file)
        }
        let podcast = fallback?.bookChapters(fileDuration: fileDuration) ?? []
        return (podcast, podcast.isEmpty ? .wholeFile : .podcastChapters)
    }

    /// Parse a directory of audio files as a multi-chapter audio book.
    /// Files are ordered alphabetically unless a manifest.json is found, at
    /// the directory's top level or inside its one folder
    /// (`AudioManifest.read(inAudioFolder:)`); the manifest names tracks by
    /// their paths from the folder holding it, and arranges them
    /// (`AudioTrackPlan`). Each track is a chapter, which opens with the
    /// group heading the manifest begins there, if any, then the track's
    /// own heading, both at the chapter's start.
    /// - Parameter prober: checks that each file plays and measures it,
    ///   probing each file once; the app's AVFoundation probe unless a test
    ///   stands in for it.
    /// - Parameter replaced: paths from `url` of files that are still in the
    ///   folder but are not the book's tracks any more: a track an audio
    ///   edit's save has written anew under another name, which stays until
    ///   the book's record names the new file (B239).
    /// - Returns: the book's content, one file path per heading (for a
    ///   section of several clips, its first clip's file), and, for a
    ///   manifest with sections, the sections as the book plays them: a
    ///   clip's end slightly past its file's end is moved back to that end
    ///   (see `endTolerance(forFileLasting:)`).
    /// - Throws: `AudioParseError.unplayableFile` naming the first file, in
    ///   playing order, that cannot be played; `.invalidSegment` for a
    ///   manifest clip with a missing file or impossible times; and, for a
    ///   clip whose times do not fit its file, the section errors
    ///   `boundedSegments(_:fileDurations:)` describes.
    package static func parseDirectory(
        url: URL,
        prober: AudioMediaProber = .avFoundation,
        leavingOut replaced: Set<String> = []
    ) async throws -> (content: DocumentContent, filePaths: [String], segments: [AudioSegment]?) {
        let audioFiles = try Self.audioFiles(in: url, scan: .package)
            .filter { replaced.isEmpty || !replaced.contains(relativeName(of: $0, in: url)) }

        guard !audioFiles.isEmpty else {
            throw AudioParseError.noAudioFiles
        }
        // Each track's path from `url`, in Finder's order, as the files are.
        let paths = audioFiles.map { relativeName(of: $0, in: url) }

        // The manifest, wherever it lies, names each track by its path from
        // the folder holding it; each name it gives is turned into the
        // track's path from `url`, as the tracks are named here.
        let found = AudioManifest.read(inAudioFolder: url)
        let manifest = found?.manifest
        let pathOfTrack = { (name: String) in found?.location.path(ofTrackNamed: name) ?? name }
        let nameOfTrack = { (path: String) in found?.location.name(ofTrackAt: path) ?? path }

        let overallTitle = manifest?.bookTitle ?? url.lastPathComponent
        let overallAuthor = manifest?.bookAuthor ?? AuthorPlaceholder.unknownAuthor

        // If manifest has segments (DAISY-style sub-file chapters), use those
        // instead of the one-file-per-chapter model. Their clips name files
        // from the manifest's folder too.
        if let segments = manifest?.segments, !segments.isEmpty {
            let result = try await parseSegmentedAudio(
                segments: segments.map { segment in
                    segment.mappingClips { clip in
                        var located = clip
                        located.file = pathOfTrack(clip.file)
                        return located
                    }
                },
                audioDir: url,
                availableFiles: Set(paths),
                title: overallTitle,
                author: overallAuthor,
                prober: prober
            )
            return (content: result.content, filePaths: result.filePaths, segments: result.segments)
        }

        // The tracks in the order the book plays them, each with its title
        // and headings, as the manifest arranges them; each is found again
        // by its path from `url`, as every track the plan places is one of
        // the folder's.
        let filesByPath = Dictionary(uniqueKeysWithValues: zip(paths, audioFiles))
        let plan = AudioTrackPlan(arranging: paths.map(nameOfTrack), by: manifest)
        let tracks = plan.tracks.compactMap { planned -> (planned: AudioTrackPlan.Track, name: String, url: URL)? in
            let path = pathOfTrack(planned.name)
            return filesByPath[path].map { (planned: planned, name: path, url: $0) }
        }

        // Every track is checked and measured before any becomes a heading,
        // so a damaged track fails the whole book, by its name in the book.
        let durations = try await playableDurations(of: tracks.map { (name: $0.name, url: $0.url) }, prober: prober)

        var chapters: [Chapter] = []
        var filePaths: [String] = []
        for (index, (track, duration)) in zip(tracks, durations).enumerated() {
            let placeholderText = String(repeating: " ", count: max(1, placeholderLength(for: duration)))
            chapters.append(Chapter(
                title: track.planned.title,
                text: placeholderText,
                headings: Self.headings(of: track.planned, chapterIndex: index)
            ))
            filePaths.append(track.url.path)
        }

        let content = DocumentContent(title: overallTitle, author: overallAuthor, chapters: chapters)
        return (content: content, filePaths: filePaths, segments: nil)
    }

    /// The headings at the start of the chapter, number `chapterIndex`,
    /// that plays `track`: the group heading the manifest begins there, at
    /// level 1, then the track's own heading at its level. Both are at the
    /// chapter's start, the group heading first, which every list of the
    /// book's headings keeps.
    package static func headings(of track: AudioTrackPlan.Track, chapterIndex: Int) -> [Heading] {
        var headings: [Heading] = []
        if let group = track.groupHeading {
            headings.append(Heading(level: 1, text: group, chapterIndex: chapterIndex, characterOffset: 0))
        }
        headings.append(Heading(level: track.level, text: track.title, chapterIndex: chapterIndex, characterOffset: 0))
        return headings
    }

    /// The headings at the start of the chapter, number `chapterIndex`,
    /// that plays `segment`: the headings that begin with it (a part's
    /// heading whose first chapter starts where the part does), then its
    /// own, each at the level the book gave it (a DAISY book's h1 to h6, or
    /// its depth in the navigation), and level 1 for a section imported
    /// before sections had levels. All are at the chapter's start, in the
    /// book's order, as a track's group heading and its own are.
    ///
    /// A heading with the title and level of a later one is left out, the
    /// section's own heading kept last: at one place the two would be one
    /// heading (`Heading.id`), which the reader's list of headings keys by
    /// identity and would trap on. A book's navigation can list a heading
    /// twice, and a manifest can be edited by hand.
    package static func headings(of segment: AudioSegment, chapterIndex: Int) -> [Heading] {
        let all = (segment.headingsBefore.map { ($0.title, $0.level) } + [(segment.title, segment.level)]).map { title, level in
            Heading(level: level, text: title, chapterIndex: chapterIndex, characterOffset: 0)
        }
        // From the end, each heading's identity is kept the first time.
        var later = Set<String>()
        let kept = all.reversed().filter { later.insert($0.id).inserted }
        return Array(kept.reversed())
    }

    /// Parse segmented audio where chapters are time ranges within audio files.
    /// Each segment plays one or more clips, each a file + start/end time, in
    /// order. Segments referencing the same file become chapters that share
    /// the underlying audio, with playback controlled by clip start/end
    /// times. Returns the segments as the book plays them (see
    /// `boundedSegments(_:fileDurations:)`).
    private static func parseSegmentedAudio(
        segments: [AudioSegment],
        audioDir: URL,
        availableFiles: Set<String>,
        title: String,
        author: String,
        prober: AudioMediaProber
    ) async throws -> (content: DocumentContent, filePaths: [String], segments: [AudioSegment]) {
        // Every clip of every section, in the order the book plays them.
        let clips = segments.flatMap(\.clips)

        // Only reference discovered in-package media. A manifest cannot
        // escape the package or introduce negative/non-finite clip ranges.
        // Every clip is checked before any file is opened, so a path the
        // manifest made up never reaches AVFoundation.
        for clip in clips {
            guard availableFiles.contains(clip.file),
                  clip.startTime.isFinite, clip.startTime >= 0,
                  clip.endTime.isFinite, clip.endTime >= 0,
                  clip.endTime == 0 || clip.endTime > clip.startTime else {
                throw AudioParseError.invalidSegment
            }
        }

        // Check and measure each file the clips play from. A file that
        // several clips share is probed once, and they share its length.
        let measured = try await playableDurations(
            of: clips.map { (name: $0.file, url: audioDir.appendingPathComponent($0.file)) },
            prober: prober
        )
        let fileDurations = Dictionary(zip(clips.map(\.file), measured)) { first, _ in first }

        // Fit every clip to its file before any section becomes a heading.
        let bounded = try boundedSegments(segments, fileDurations: fileDurations)

        var chapters: [Chapter] = []
        var filePaths: [String] = []
        var remainingPages = MarkdownPageMarker.maximumPagesPerBook

        for (index, segment) in bounded.segments.enumerated() {
            // A section starts in its first clip's file.
            let filePath = audioDir.appendingPathComponent(segment.file).path

            // A section lasts as long as its clips together, and each clip
            // a positive time: it starts before its file ends, and any end
            // other than 0 ("play to the end of the file") lies after its
            // start and within the file.
            let duration = segment.clips.reduce(0) { total, clip in
                let end = clip.endTime == 0 ? fileDurations[clip.file, default: 0] : clip.endTime
                return total + (end - clip.startTime)
            }

            let placeholderLength = placeholderLength(for: max(1, duration))
            let placeholderText = String(repeating: " ", count: max(1, placeholderLength))
            let pages = segment.pageBreaks(characterCount: placeholderLength, duration: duration, limit: remainingPages)
            remainingPages -= pages.count

            chapters.append(Chapter(
                title: segment.title,
                text: placeholderText,
                headings: Self.headings(of: segment, chapterIndex: index),
                pages: pages
            ))
            filePaths.append(filePath)
        }

        // Moved ends are recorded only once the whole book has parsed, so
        // a book refused for another reason leaves no misleading record.
        for clamped in bounded.clampedFiles {
            clamped.log(bookTitle: title)
        }

        let content = DocumentContent(title: title, author: author, chapters: chapters)
        return (content: content, filePaths: filePaths, segments: bounded.segments)
    }

    // MARK: - Section Bounds

    /// The tag that starts the debug-log line recording sections whose ends
    /// ran past their file's end and were moved back to it.
    package static let clampLogTag = "AUDIO_SEGMENT_CLAMPED"

    /// Seconds any section may end past the measured end of its file.
    package static let endToleranceSeconds: TimeInterval = 1

    /// The share of its file's length a section may end past the file's
    /// end, on top of `endToleranceSeconds`.
    package static let endToleranceFraction = 0.01

    /// How far past the measured end of a file lasting `fileDuration`
    /// seconds a section may claim to end and still be accepted, with its
    /// end moved back to the file's end: one second plus one percent of the
    /// file.
    ///
    /// DAISY producers time each clip against the recording before it is
    /// encoded, and DAISY audio is mostly MP3. Encoding adds a delay before
    /// the audio and padding after it (LAME, the usual MP3 encoder, delays
    /// by 576 samples and pads to a whole frame; AAC encoders commonly
    /// prime with 2,112 samples, per Apple's TN2258), and decoders may trim
    /// them again. A clip's end can therefore lie past the encoded file's
    /// measured end by up to about a tenth of a second at the low sample
    /// rates audiobooks use, and by more where a producer rounds clip times
    /// up. The DAISY Consortium's own validator accepts audio whose
    /// duration differs from the book's declared timing by up to half a
    /// second (DAISY Pipeline 2, daisy202-validator, option
    /// timeToleranceMs, default 500: "The duration of the audio files can
    /// deviate from the duration declared in the DAISY 2.02 fileset by
    /// this many milliseconds"). One second is twice that. The one percent
    /// covers timing that drifts along a long file, as clip times computed
    /// from a nominal bit rate or sample rate do: 36 seconds over an hour.
    /// An end beyond that is not padding but navigation made for other
    /// audio, such as an end an hour past the end of a ten-minute file.
    package static func endTolerance(forFileLasting fileDuration: TimeInterval) -> TimeInterval {
        endToleranceSeconds + endToleranceFraction * fileDuration
    }

    /// `segments` as the book will play them, each clip checked against the
    /// measured length of its file (`fileDurations`, by the file's path in
    /// the audio folder; it holds every file a clip names). The first
    /// problem in book order is thrown, naming the section and the clip's
    /// file:
    ///
    /// - Every clip must start before its file ends; otherwise
    ///   `AudioParseError.sectionStartsPastEnd`.
    /// - A clip may end past its file's end by up to
    ///   `endTolerance(forFileLasting:)`, which covers encoder padding. Its
    ///   end is then moved back to exactly the file's end, and the move is
    ///   reported once per file in `clampedFiles`. An end further out is
    ///   `AudioParseError.sectionEndsPastEnd`. An end of 0 keeps its
    ///   meaning, "play to the end of the file", in a section of one clip.
    ///   In a section of several it becomes the file's measured end, so
    ///   every clip has a known length and playback can tell where in the
    ///   section each clip begins.
    /// - Within one file, each section must start at or after the start of
    ///   the section before it in that file; otherwise
    ///   `AudioParseError.sectionStartsBeforeEarlierSection`. A section
    ///   starts where its first clip does. Navigation in
    ///   reading order never goes back within a file, so a section that
    ///   does was timed against other audio or names the wrong file, and
    ///   the listener would hear the book out of order. Sections may
    ///   overlap, though: books converted from DAISY before a heading could
    ///   play several clips end a heading at the last clip of its file in
    ///   its SMIL file when the next heading plays from another file, so a
    ///   later heading in the first file can start inside it. Overlap
    ///   repeats audio but never loses any, and refusing it would refuse
    ///   such books. The later clips of a section are not
    ///   compared: a section may return to an earlier part of a file, as a
    ///   note recorded at the end of a file interrupts the text before it.
    ///   Nor is a section the book itself plays there (`AudioSegment.goesBack`).
    private static func boundedSegments(
        _ segments: [AudioSegment],
        fileDurations: [String: TimeInterval]
    ) throws -> (segments: [AudioSegment], clampedFiles: [ClampedFile]) {
        var bounded: [AudioSegment] = []
        // In the order the files' first clips were moved back.
        var clampedFiles: [ClampedFile] = []
        // The latest section so far in each file. As starts go back within a
        // file only where the book says so, it is what the next one is held to.
        var latestSectionInFile: [String: (name: AudioSectionName, start: TimeInterval)] = [:]

        for (index, segment) in segments.enumerated() {
            let name = AudioSectionName(title: segment.title, number: index + 1)
            let playsSeveralClips = segment.clips.count > 1

            let playable = try segment.mappingClips { clip in
                // Every file a clip names was measured before any section
                // is bounded, so the default never applies.
                let fileDuration = fileDurations[clip.file, default: 0]
                guard clip.startTime < fileDuration else {
                    throw AudioParseError.sectionStartsPastEnd(
                        section: name, file: clip.file, start: clip.startTime, fileDuration: fileDuration
                    )
                }

                var fitted = clip
                if clip.endTime > fileDuration {
                    guard clip.endTime <= fileDuration + endTolerance(forFileLasting: fileDuration) else {
                        throw AudioParseError.sectionEndsPastEnd(
                            section: name, file: clip.file, end: clip.endTime, fileDuration: fileDuration
                        )
                    }
                    fitted.endTime = fileDuration
                    let overshoot = clip.endTime - fileDuration
                    if let place = clampedFiles.firstIndex(where: { $0.file == clip.file }) {
                        clampedFiles[place].sectionCount += 1
                        clampedFiles[place].largestOvershoot = max(clampedFiles[place].largestOvershoot, overshoot)
                    } else {
                        clampedFiles.append(ClampedFile(
                            file: clip.file, fileDuration: fileDuration, sectionCount: 1, largestOvershoot: overshoot
                        ))
                    }
                } else if clip.endTime == 0, playsSeveralClips {
                    fitted.endTime = fileDuration
                }
                return fitted
            }

            if let earlier = latestSectionInFile[segment.file], segment.startTime < earlier.start, !segment.goesBack {
                throw AudioParseError.sectionStartsBeforeEarlierSection(
                    section: name, file: segment.file, start: segment.startTime,
                    earlierSection: earlier.name, earlierStart: earlier.start
                )
            }
            latestSectionInFile[segment.file] = (name: name, start: segment.startTime)
            bounded.append(playable)
        }
        return (segments: bounded, clampedFiles: clampedFiles)
    }

    /// The sections of one file whose ends ran past the file's measured
    /// end, within the tolerance, and were moved back to it.
    private struct ClampedFile {
        /// The file's path inside the book's audio folder.
        let file: String
        /// How long the file plays, in seconds.
        let fileDuration: TimeInterval
        /// How many of its sections were moved back.
        var sectionCount: Int
        /// The furthest any of them ran past the file's end, in seconds.
        var largestOvershoot: TimeInterval

        /// Record the move as an import event, in the console and the debug
        /// log, as the single line `AUDIO_SEGMENT_CLAMPED: <book>: <file>:
        /// moved 2 sections' ends back to the file's measured end of
        /// 600.000 s, from up to 0.400 s past it`. A line break in the book's
        /// title or the file's name becomes a space, so the entry stays on
        /// one line.
        func log(bookTitle: String) {
            let ends = sectionCount == 1 ? "1 section's end" : "\(sectionCount) sections' ends"
            let distance = sectionCount == 1 ? "from" : "from up to"
            DiagnosticLog.event(
                .import,
                "\(AudioBookParser.clampLogTag): \(bookTitle): \(file): moved \(ends) back to "
                    + "the file's measured end of " + String(format: "%.3f", fileDuration) + " s, "
                    + "\(distance) " + String(format: "%.3f", largestOvershoot) + " s past it"
            )
        }
    }

    /// How long each of `files` plays, in the same order, as `prober`
    /// measures it. Each distinct file is probed once, however many times
    /// it is listed. `name` is how an error names the file: its path inside
    /// the book's audio folder, or a single book's file name.
    /// - Throws: `AudioParseError.unplayableFile` naming the first listed
    ///   file that cannot be played.
    private static func playableDurations(
        of files: [(name: String, url: URL)],
        prober: AudioMediaProber
    ) async throws -> [TimeInterval] {
        let outcomes = await prober.probeEach(files.map(\.url))
        return try zip(files, outcomes).map { file, outcome in
            try outcome.mapError { AudioParseError.unplayableFile(file: file.name, problem: $0) }.get()
        }
    }
}

// MARK: - Errors

package enum AudioParseError: LocalizedError, Equatable, SelfDescribingCase {
    case invalidDuration
    case noAudioFiles
    case unsupportedFormat
    case invalidSegment
    /// The audio file `file` cannot be played, because of `problem`. `file`
    /// is the file's path inside the book's audio folder ("Disc 2/03.mp3"),
    /// or a single-file book's file name.
    case unplayableFile(file: String, problem: AudioMediaProblem)
    /// The section `section` starts `start` seconds into its file `file`
    /// (its path inside the book's audio folder), at or after the end of
    /// that file, which plays for `fileDuration` seconds.
    case sectionStartsPastEnd(section: AudioSectionName, file: String, start: TimeInterval, fileDuration: TimeInterval)
    /// The section `section` ends `end` seconds into its file `file`,
    /// further past the end of that file (`fileDuration` seconds) than
    /// encoder padding explains (`AudioBookParser.endTolerance`).
    case sectionEndsPastEnd(section: AudioSectionName, file: String, end: TimeInterval, fileDuration: TimeInterval)
    /// The section `section` starts `start` seconds into its file `file`,
    /// before `earlierSection`, which comes earlier in the book and starts
    /// `earlierStart` seconds into the same file.
    case sectionStartsBeforeEarlierSection(
        section: AudioSectionName,
        file: String,
        start: TimeInterval,
        earlierSection: AudioSectionName,
        earlierStart: TimeInterval
    )

    /// Whether the error refuses a valid file for the form of its samples
    /// (`AudioMediaProblem.unsupportedSamples`, B15), which no word of damage
    /// may describe.
    package var refusesAValidFile: Bool {
        if case .unplayableFile(_, .unsupportedSamples) = self { return true }
        return false
    }

    /// What a listener can do about a section that does not fit its file:
    /// the sentence that ends every such message.
    package static var mismatchAdvice: String {
        // Translators: Last sentence of an import failure: a section of a segmented audiobook does not fit the audio file it names, so the book's navigation (its manifest or headings) does not match its audio.
        InterfaceText.line("audioParseError.mismatchAdvice", "The book's navigation does not match its audio; get a fresh copy and import it again.")
    }

    package var errorDescription: String? {
        switch self {
        case .invalidDuration:
            // Translators: Why an audio book could not be imported: the length of its audio could not be measured.
            return InterfaceText.line("audioParseError.invalidDuration", "Could not determine audio duration.")
        case .noAudioFiles:
            // Translators: Why an audio book could not be imported: none of the files in it is an audio file TextMouth reads.
            return InterfaceText.line("audioParseError.noAudioFiles", "No supported audio files found.")
        case .unsupportedFormat:
            // Translators: Why an audio file could not be imported: TextMouth does not read its audio format.
            return InterfaceText.line("audioParseError.unsupportedFormat", "Unsupported audio format.")
        case .invalidSegment:
            // Translators: Why an audio book could not be imported: one of its sections names a file that is not there, or a start and end time that do not make a range.
            return InterfaceText.line("audioParseError.invalidSegment", "An audio section refers to a missing file or an invalid time range.")
        case .unplayableFile(let file, let problem):
            // Damage is described as it is for every other kind of book; a valid file whose samples
            // cannot be decoded is told its form instead (B15).
            return problem.sentence(file: file, container: .audiobook)
        // Times are written as they are spoken ("1 hour, 3 minutes"), which
        // reads the same on screen, aloud, and in braille; "1:03:00" can be
        // heard as a time of day.
        case .sectionStartsPastEnd(let section, let file, let start, let fileDuration):
            return SentenceWording.joined([
                // Translators: First sentence of why an audiobook could not be imported: a section starts after the end of its audio file. %1$@ is the section, such as "heading “Tide Tables”" or "untitled heading 3" (a masculine noun phrase in English, without its article); %2$@ is how far into the file it starts and %4$@ how long the file is, both spoken times; %3$@ is the file's name.
                InterfaceText.line("audioParseError.sectionStartsPastEnd", "The \(section.phrase) starts \(TimeFormatting.spoken(start)) into “\(file)”, which is only \(TimeFormatting.spoken(fileDuration)) long."),
                Self.mismatchAdvice,
            ])
        case .sectionEndsPastEnd(let section, let file, let end, let fileDuration):
            return SentenceWording.joined([
                // Translators: First sentence of why an audiobook could not be imported: a section ends after the end of its audio file. %1$@ is the section, such as "heading “Tide Tables”" or "untitled heading 3" (a masculine noun phrase in English, without its article); %2$@ is how far into the file it ends and %4$@ how long the file is, both spoken times; %3$@ is the file's name.
                InterfaceText.line("audioParseError.sectionEndsPastEnd", "The \(section.phrase) ends \(TimeFormatting.spoken(end)) into “\(file)”, which is only \(TimeFormatting.spoken(fileDuration)) long."),
                Self.mismatchAdvice,
            ])
        case .sectionStartsBeforeEarlierSection(let section, let file, let start, let earlierSection, let earlierStart):
            return SentenceWording.joined([
                // Translators: First sentence of why an audiobook could not be imported: a section starts before another section that comes earlier in the book and is in the same audio file. %1$@ and %4$@ are sections, such as "heading “Tide Tables”" or "untitled heading 3" (masculine noun phrases in English, without their article); %2$@ and %5$@ are how far into the file each starts, spoken times; %3$@ is the file's name.
                InterfaceText.line("audioParseError.startsBeforeEarlierSection", "The \(section.phrase) starts \(TimeFormatting.spoken(start)) into “\(file)”, before the earlier \(earlierSection.phrase), which starts \(TimeFormatting.spoken(earlierStart)) in."),
                Self.mismatchAdvice,
            ])
        }
    }
}

/// Each case's own text, as Swift's reflection printed it before the libraries were built without its metadata
/// (`SelfDescribingCase`). `AudioAnalysisFailures` tells one refusal of a book from another by it, and logs it (B105):
/// without it every case printed as the type's bare name.
extension AudioParseError {
    package var description: String {
        switch self {
        case .invalidDuration: return "invalidDuration"  // l10n: no (log text)
        case .noAudioFiles: return "noAudioFiles"  // l10n: no (log text)
        case .unsupportedFormat: return "unsupportedFormat"  // l10n: no (log text)
        case .invalidSegment: return "invalidSegment"  // l10n: no (log text)
        case .unplayableFile(let file, let problem):
            return "unplayableFile(file: \(String(reflecting: file)), problem: \(String(reflecting: problem)))"  // l10n: no (log text)
        case .sectionStartsPastEnd(let section, let file, let start, let fileDuration):
            return "sectionStartsPastEnd(section: \(String(reflecting: section)), file: \(String(reflecting: file)), "  // l10n: no (log text)
                + "start: \(start), fileDuration: \(fileDuration))"  // l10n: no (log text)
        case .sectionEndsPastEnd(let section, let file, let end, let fileDuration):
            return "sectionEndsPastEnd(section: \(String(reflecting: section)), file: \(String(reflecting: file)), "  // l10n: no (log text)
                + "end: \(end), fileDuration: \(fileDuration))"  // l10n: no (log text)
        case .sectionStartsBeforeEarlierSection(let section, let file, let start, let earlierSection, let earlierStart):
            return "sectionStartsBeforeEarlierSection(section: \(String(reflecting: section)), "  // l10n: no (log text)
                + "file: \(String(reflecting: file)), start: \(start), "  // l10n: no (log text)
                + "earlierSection: \(String(reflecting: earlierSection)), earlierStart: \(earlierStart))"  // l10n: no (log text)
        }
    }
}

extension AudioParseError: LogDescribing {
    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34). Times are spoken in English
    /// ("1 hour, 3 minutes") and sections named by their English phrase.
    package var logDescription: String {
        let advice = "The book's navigation does not match its audio; get a fresh copy and import it again." // l10n: no (debug log)
        switch self {
        case .invalidDuration: return "Could not determine audio duration." // l10n: no (debug log)
        case .noAudioFiles: return "No supported audio files found." // l10n: no (debug log)
        case .unsupportedFormat: return "Unsupported audio format." // l10n: no (debug log)
        case .invalidSegment: return "An audio section refers to a missing file or an invalid time range." // l10n: no (debug log)
        case .unplayableFile(let file, let problem):
            return problem.logSentence(file: file, container: .audiobook)
        case .sectionStartsPastEnd(let section, let file, let start, let fileDuration):
            return "The \(section.logPhrase) starts \(Self.logSpoken(start)) into “\(file)”, " // l10n: no (debug log)
                + "which is only \(Self.logSpoken(fileDuration)) long. \(advice)" // l10n: no (debug log)
        case .sectionEndsPastEnd(let section, let file, let end, let fileDuration):
            return "The \(section.logPhrase) ends \(Self.logSpoken(end)) into “\(file)”, " // l10n: no (debug log)
                + "which is only \(Self.logSpoken(fileDuration)) long. \(advice)" // l10n: no (debug log)
        case .sectionStartsBeforeEarlierSection(let section, let file, let start, let earlierSection, let earlierStart):
            return "The \(section.logPhrase) starts \(Self.logSpoken(start)) into “\(file)”, " // l10n: no (debug log)
                + "before the earlier \(earlierSection.logPhrase), which starts " // l10n: no (debug log)
                + "\(Self.logSpoken(earlierStart)) in. \(advice)" // l10n: no (debug log)
        }
    }

    /// `seconds` spoken in English for the debug log, as `TimeFormatting.spoken`
    /// says it in English ("1 hour, 3 minutes, 45 seconds"), whatever language
    /// the interface speaks.
    private static func logSpoken(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, let total = Int(exactly: max(seconds, 0).rounded(.towardZero)) else {
            return "an unknown time" // l10n: no (debug log)
        }
        // Each unit with its count; zero units are left out, except a lone "0 seconds".
        let units = [(total / 3600, "hour"), ((total % 3600) / 60, "minute"), (total % 60, "second")] // l10n: no (debug log)
        var parts = units.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" } // l10n: no (debug log)
        if parts.isEmpty { parts = ["0 seconds"] } // l10n: no (debug log)
        return parts.joined(separator: ", ") // l10n: no (debug log)
    }
}

/// How an error names one section of a segmented audiobook: by the title
/// its heading shows, or, for a heading without a title, by its place
/// among the book's headings. User-facing text calls sections headings,
/// never chapters.
package struct AudioSectionName: Equatable, Sendable, CustomDebugStringConvertible {
    /// The section's title, as the manifest gives it.
    package let title: String
    /// The section's place among the book's headings, counting from 1.
    package let number: Int

    /// The name as a log line and a test's failure print it: the type's name and each field, written here because the
    /// libraries hold no reflection metadata to print them from.
    package var debugDescription: String {
        "\(String(reflecting: Self.self))(title: \(String(reflecting: title)), number: \(number))"  // l10n: no (log text)
    }

    /// The name as it reads after "the": `heading “Tide Tables”`, or
    /// `untitled heading 3` for a blank title. A title's line breaks become
    /// spaces, so the message stays one line.
    package var phrase: String {
        guard !oneLineTitle.isEmpty else {
            // Translators: How an error names a section of an audiobook whose heading has no title, in a sentence such as "The untitled heading 3 starts …". %@ is the heading's place among the book's headings, from 1, an identifier written without digit grouping. A masculine noun phrase in English, without its article, starting with a lowercase letter.
            return InterfaceText.line("audioSectionName.phrase.untitled", "untitled heading \(String(number))")
        }
        // Translators: How an error names a section of an audiobook by its heading's title, in a sentence such as "The heading “Tide Tables” starts …". %@ is the title. A masculine noun phrase in English, without its article, starting with a lowercase letter.
        return InterfaceText.line("audioSectionName.phrase.heading", "heading “\(oneLineTitle)”")
    }

    /// `phrase` in English for the debug log (FR34).
    package var logPhrase: String {
        oneLineTitle.isEmpty ? "untitled heading \(number)" : "heading “\(oneLineTitle)”" // l10n: no (debug log)
    }

    /// The title with its line breaks made spaces and its ends trimmed.
    private var oneLineTitle: String {
        title.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
