import Foundation
import TextMouthArchives
import TextMouthBase

// MARK: - Audio SMIL Parser

/// An audio clip extracted from a DAISY SMIL file
package struct DAISYAudioClip {
    package var file: String        // audio filename (relative path)
    package var startTime: Double   // seconds
    package var endTime: Double     // seconds; 0 when the SMIL gives no end (play to the end of the file)
    package var parID: String       // ID of the parent <par> element (for fragment lookup)
    /// Where the words the clip reads are: the source of the `text` element
    /// in its `par`, as the SMIL file writes it ("chapter1.xhtml#p3"), which
    /// an EPUB's narration takes its transcript from (FMT46); empty when the
    /// `par` names none.
    package var textSource = ""
    /// Whether the SMIL file ends the clip where it begins, or before. One
    /// that ends at 0 has the times of a clip that plays on to its file's end.
    package var hasNoLength = false
    /// A valid, explicit end at zero with a start at zero. A page link
    /// can mark this as silence even where the next file starts at zero.
    var isZeroMarker = false
}

extension DAISYAudioClip {
    /// The clip an `audio` element's `attributes` describe, or nil when it
    /// names no file. Reads DAISY 3's `clipBegin` and `clipEnd` and DAISY
    /// 2.02's `clip-begin` and `clip-end`, in any of the time syntaxes
    /// `DAISYAudioSMILParser.parseTime(_:)` knows; a missing begin is 0 and
    /// a missing end is 0, which plays to the end of the file. Shared by
    /// the SMIL files' clips and the NCX's label audio.
    init?(audioAttributes attributes: [String: String], parID: String = "") {
        guard let src = attributes["src"], !src.isEmpty else { return nil }
        let begin = attributes["clipBegin"] ?? attributes["clip-begin"]
        let end = attributes["clipEnd"] ?? attributes["clip-end"]
        let startTime = begin.flatMap(DAISYAudioSMILParser.timeValue)
        let endTime = end.flatMap(DAISYAudioSMILParser.timeValue)
        self.init(
            file: src,
            startTime: startTime ?? 0,
            endTime: endTime ?? 0,
            parID: parID
        )
        // An end without a number, such as an empty one, is no end.
        hasNoLength = end?.contains(where: \.isNumber) == true && self.endTime <= self.startTime
        isZeroMarker = (begin == nil || startTime == 0) && endTime == 0
    }
}

/// SAX parser for DAISY SMIL files that extracts audio clip references.
/// Handles both DAISY 2.02 (clip-begin="npt=SS.SSSs") and DAISY 3
/// (clipBegin="H:MM:SS.mmm") timing formats. Each clip records the ID
/// of its parent <par> element so callers can look up clips by SMIL fragment,
/// and every element with an ID records where playback reaches it among the
/// clips, so a navigation reference to any element, a `par`, a `seq`, or
/// the `text` inside a `par`, finds where its audio starts.
package class DAISYAudioSMILParser: DAISYSAXParser {
    package private(set) var audioClips: [DAISYAudioClip] = []

    /// Text-only groups, by the number of audio clips before them. A
    /// document that contains timed words too will be read just once.
    fileprivate private(set) var silent: [(source: String, before: Int)] = []

    /// ID of the nearest enclosing <par> (or <seq>) element, used to tag clips
    private var currentParID: String = ""

    /// For each element with an ID, the place in `audioClips` where playback
    /// reaches it: the first clip it plays, or the first after it when it
    /// plays none.
    private var clipPositionsByID: [String: Int] = [:]

    /// The IDs that actually play a zero marker. An empty element also
    /// points at the next clip, but cannot make that clip silent.
    fileprivate private(set) var zeroMarkerIDs: Set<String> = []

    /// The elements open at this point of the parse, innermost last: whether
    /// each is a par, where playback reaches it, and which IDs play
    /// together there. Other elements play their children in order.
    private var openElements: [(isPar: Bool, clipPosition: Int, ids: [String])] = []

    /// The `par` elements open at this point of the parse, innermost last:
    /// where the clips read inside each begin in `audioClips`, and the
    /// source of its `text`, once read. A `par` may name its text after its
    /// audio, so its clips are given the text as it closes.
    private var openPars: [(firstClip: Int, textSource: String, id: String?)] = []

    /// Only a DAISY 2.02 import with an NCC page list needs these links.
    /// A silent par has the next clip's position but not its words.
    fileprivate var pageIDs: Set<String> = []
    fileprivate private(set) var pageReferences = DAISYSMILReferences()

    /// Parse the file's audio clips in playback order.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   truncated or not well-formed; segment timing drawn from a partial
    ///   clip list would cut chapters short.
    package func parse() throws -> [DAISYAudioClip] {
        try parseDocument()
        return audioClips
    }

    /// Find the first audio clip whose parID matches the given SMIL fragment ID.
    /// Returns nil if no match (caller should fall back to first clip).
    package func clip(forFragment fragmentID: String) -> DAISYAudioClip? {
        guard !fragmentID.isEmpty else { return nil }
        return audioClips.first(where: { $0.parID == fragmentID })
    }

    /// Where in `audioClips` playback starts for the element whose ID is
    /// `fragmentID`: the first clip the element plays, the first its `par`
    /// plays when it lies directly in one, or the first clip after it when
    /// it plays none, which is `audioClips.count` when no clip in this file
    /// follows it. Nil for an empty ID or one no element has.
    package func clipPosition(forFragment fragmentID: String) -> Int? {
        guard !fragmentID.isEmpty else { return nil }
        return clipPositionsByID[fragmentID]
    }

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()

        // Where playback reaches this element: where its `par` begins, or
        // once everything before it has played.
        let clipPosition: Int
        if let parent = openElements.last, parent.isPar {
            clipPosition = parent.clipPosition
        } else {
            clipPosition = audioClips.count
        }
        var ids: [String] = []
        if let id = attributes["id"], !id.isEmpty, clipPositionsByID[id] == nil {
            clipPositionsByID[id] = clipPosition
            // A text may precede its audio. Decide when their par closes.
            if let parent = openElements.indices.last, openElements[parent].isPar {
                openElements[parent].ids.append(id)
            } else {
                ids.append(id)
            }
        }
        openElements.append((isPar: localName == "par", clipPosition: clipPosition, ids: ids))

        // Track the ID of <par> and <seq> elements so audio clips know
        // which SMIL fragment they belong to
        if localName == "par" || localName == "seq" {
            if let id = attributes["id"], !id.isEmpty {
                currentParID = id
            }
        }

        switch localName {
        case "par":
            openPars.append((firstClip: audioClips.count, textSource: "", id: attributes["id"]))
        case "text":
            if let source = attributes["src"], !source.isEmpty {
                guard let par = openPars.indices.last else {
                    silent.append((source, audioClips.count))
                    break
                }
                openPars[par].textSource = source
                if !pageIDs.isEmpty {
                    pageReferences.record(source, textID: attributes["id"], parID: openPars[par].id, limitingTo: pageIDs)
                }
            }
        case "audio":
            if let clip = DAISYAudioClip(audioAttributes: attributes, parID: currentParID) {
                audioClips.append(clip)
            }
        default:
            break
        }
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        guard let element = openElements.popLast() else { return }
        if audioClips.indices.contains(element.clipPosition), audioClips[element.clipPosition].isZeroMarker {
            zeroMarkerIDs.formUnion(element.ids)
        }
        guard element.isPar, let par = openPars.popLast() else { return }
        if par.firstClip == audioClips.count, !par.textSource.isEmpty {
            silent.append((par.textSource, par.firstClip))
        }
        // A clip of a `par` inside this one has its own text already.
        for clip in par.firstClip..<audioClips.count where audioClips[clip].textSource.isEmpty {
            audioClips[clip].textSource = par.textSource
        }
    }

    /// The metrics of a SMIL timecount (a number and the unit it counts in) and
    /// the seconds each is, longest first so that "ms" and "min" are not read
    /// as an "s" or an "m" after a number.
    private nonisolated static let timecountMetrics: [(suffix: String, seconds: Double)] = [
        ("ms", 0.001), ("min", 60), ("h", 3600), ("s", 1),
    ]

    /// Parse a DAISY time string to seconds.
    /// Supports these formats:
    ///   DAISY 2.02: "npt=SS.SSSs" (e.g. "npt=38.228s")
    ///   DAISY 3:    "H:MM:SS.mmm" (e.g. "0:02:43.650")
    ///   SMIL timecounts, a number and a metric: "500ms", "38.228s", "2min",
    ///   "1h"; a number alone is in seconds.
    /// Text that names no place in a recording is 0, as "soon", "-5", and the
    /// "inf", "nan", and "1e999" that Swift reads as numbers do.
    /// Kept as a pure internal operation so timing syntax can be regression
    /// tested without constructing XML that obscures which value was parsed.
    package nonisolated static func parseTime(_ timeStr: String) -> Double {
        timeValue(timeStr) ?? 0
    }

    /// Keep a real zero distinct from an unusable clock until the caller
    /// knows whether this is a page marker or a phrase with an open end.
    fileprivate nonisolated static func timeValue(_ timeStr: String) -> Double? {
        var cleaned = timeStr.trimmingCharacters(in: .whitespaces)

        // Strip DAISY 2.02 "npt=" prefix
        if cleaned.lowercased().hasPrefix("npt=") {
            cleaned = String(cleaned.dropFirst(4))
        }

        // A SMIL timecount: a number counted in hours, minutes, seconds, or
        // milliseconds. Anything else that ends in one of those letters, such
        // as a clock value with a trailing "s", is read as a clock below.
        let lowered = cleaned.lowercased()
        for (suffix, seconds) in timecountMetrics where lowered.hasSuffix(suffix) {
            let count = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            if let value = Double(count) { return placeInRecording(value * seconds) }
            break
        }
        if lowered.hasSuffix("s") {
            cleaned = String(cleaned.dropLast())
        }

        // Try parsing as plain seconds first (e.g. "38.228")
        if let seconds = Double(cleaned) {
            return placeInRecording(seconds)
        }

        // Parse H:MM:SS.mmm format
        let parts = cleaned.components(separatedBy: ":")
        if parts.count == 2 || parts.count == 3 {
            var hours: Double = 0
            var minutes: Double = 0
            var seconds: Double = 0

            if parts.count == 3 {
                hours = Double(parts[0]) ?? 0
                minutes = Double(parts[1]) ?? 0
                seconds = Double(parts[2]) ?? 0
            } else if parts.count == 2 {
                minutes = Double(parts[0]) ?? 0
                seconds = Double(parts[1]) ?? 0
            }

            let value = hours * 3600 + minutes * 60 + seconds
            // Preserve the old reading of a partial clock but never
            // infer explicit silence from a missing or damaged field.
            if value == 0 && !parts.allSatisfy({ Double($0) == 0 }) { return nil }
            return placeInRecording(value)
        }

        return nil
    }

    /// A recording has no negative, infinite or indeterminate time.
    private nonisolated static func placeInRecording(_ seconds: Double) -> Double? {
        seconds.isFinite && seconds >= 0 ? seconds : nil
    }
}

// MARK: - Navigation and Playback Order

/// A heading in a DAISY book's navigation (an NCX navPoint or an NCC
/// heading), and where its audio starts: a fragment of a SMIL file.
package struct DAISYNavigationReference: Equatable {
    /// The heading's title; empty for a label that is audio alone.
    package let title: String
    /// The SMIL file's path inside the package.
    package let smilPath: String
    /// The ID of the element in that file where the heading starts; empty
    /// for the start of the file.
    package let fragment: String
    /// The heading's level, 1 for the top (an NCC's `h1`, an NCX's
    /// outermost `navPoint`), as the book's navigation gives it.
    package let level: Int
    /// The audio of the heading's navigation label, which speaks its name
    /// (DAISY 3, Z39.86-2005 §8.5: "the audio presentation of the same
    /// information"), its file a path inside the package; nil when the
    /// label is text alone, as an NCC heading always is.
    package let labelAudio: DAISYPlaybackSequence.Clip?

    /// The reference to `target`, as the navigation file `navigationFile`
    /// writes it, made by the heading `title` at `level`. A `labelAudio`
    /// clip's file is named as `navigationFile` writes it, and is resolved
    /// from there.
    package init(
        title: String,
        target: String,
        in navigationFile: String,
        level: Int = 1,
        labelAudio: DAISYAudioClip? = nil
    ) {
        self.title = title
        self.level = level
        fragment = ParserUtilities.splitFragment(target).fragment
        smilPath = ParserUtilities.resolvedPackagePath(target, relativeTo: navigationFile, preserveFragment: false)
        self.labelAudio = labelAudio.map { clip in
            DAISYPlaybackSequence.Clip(
                audioPath: DAISYAudioConverter.resolvedAudioPath(for: clip, smilPath: navigationFile),
                startTime: clip.startTime,
                endTime: clip.endTime
            )
        }
    }
}

/// Every audio clip a DAISY book plays, in the order it plays them: each
/// SMIL file's clips in document order, the files in reading order. A
/// heading's section is the clips from where it starts up to where the
/// next heading starts, wherever those lie: playback runs on across `par`
/// and `seq` boundaries, audio files, and SMIL files alike.
package struct DAISYPlaybackSequence {
    /// One clip of the sequence.
    package struct Clip: Equatable {
        /// The audio file's path inside the package.
        package var audioPath: String
        /// Where the clip starts in its file, in seconds.
        package var startTime: Double
        /// Where the clip ends in its file, in seconds; 0 plays to the end
        /// of the file.
        package var endTime: Double
        /// A printed page can mark silence with an explicit 0 to 0 clip,
        /// distinct from a missing end ("play to the end of the file").
        var hasNoLength = false

        /// Whether the clip plays anything: it plays to its file's end, or
        /// ends after it starts. A SMIL file can hold a clip of no length,
        /// as for an element read in no time.
        package var playsSomething: Bool { !hasNoLength && (endTime == 0 || endTime > startTime) }
    }

    /// The clips, in the order the book plays them.
    package private(set) var clips: [Clip]
    /// Where each SMIL file's clips begin in `clips`, by the file's path.
    private let firstClipOfFile: [String: Int]
    /// The parsed SMIL files, by path.
    private let parsedFiles: [String: DAISYAudioSMILParser]

    /// The NCC labels by content file and fragment ID. A page points
    /// to its own text even when playback moves to the next clip.
    fileprivate private(set) var pageLabels: [String: DAISY202NCCParser.PageLabels] = [:]

    /// The sequence of the SMIL files at `paths`, in that order, from their
    /// parses in `parsedFiles`. A path without a parse holds no clips and
    /// is passed over; a path listed again adds nothing more.
    package init(playing paths: [String], parsedFiles: [String: DAISYAudioSMILParser]) {
        var clips: [Clip] = []
        var firstClipOfFile: [String: Int] = [:]
        for path in paths where firstClipOfFile[path] == nil {
            guard let parsed = parsedFiles[path] else { continue }
            firstClipOfFile[path] = clips.count
            clips += parsed.audioClips.map { clip in
                Clip(
                    audioPath: DAISYAudioConverter.resolvedAudioPath(for: clip, smilPath: path),
                    startTime: clip.startTime,
                    endTime: clip.endTime
                )
            }
        }
        self.clips = clips
        self.firstClipOfFile = firstClipOfFile
        self.parsedFiles = parsedFiles
    }

    /// Where in `clips` playback starts for `reference`: at its fragment,
    /// or, when the fragment names nothing in its SMIL file, at that file's
    /// first clip, as the converter has always fallen back. Nil when the
    /// reference's SMIL file is not in the sequence.
    package func position(of reference: DAISYNavigationReference) -> Int? {
        guard let first = firstClipOfFile[reference.smilPath],
              let parsed = parsedFiles[reference.smilPath] else { return nil }
        return first + (parsed.clipPosition(forFragment: reference.fragment) ?? 0)
    }

    /// Printed labels by the first phrase heard on each page. A page must
    /// name a real SMIL element, with no heading's fallback to clip zero.
    /// Do not open files just for a page. Only clips the book plays count.
    mutating func markPages(
        _ pages: [NCCPage], in navigationFile: String, archive: ArchiveFileProvider?
    ) -> [Int: [String]] {
        guard !pages.isEmpty else { return [:] }
        // The archive reader accepts a different case or an older filename
        // spelling. Map each ZIP member to its first use in playback once.
        var playedNames: [String: String] = [:]
        if let archive {
            for (path, first) in firstClipOfFile {
                guard let member = archive.memberPath(for: path) else { continue }
                if let earlier = playedNames[member], firstClipOfFile[earlier, default: .max] <= first { continue }
                playedNames[member] = path
            }
        }
        /// An exact match takes precedence, even in a ZIP containing
        /// two distinct SMIL files whose names differ only in case.
        func playedPath(_ requested: String) -> String? {
            if firstClipOfFile[requested] != nil { return requested }
            guard let member = archive?.memberPath(for: requested) else { return nil }
            return playedNames[member]
        }
        // Only a page pointing to an explicit zero-to-zero marker can
        // turn it into silence. A zero end elsewhere still plays to the
        // end of its track, as in a book with no page list.
        var targets: [(start: Int, label: String)] = []
        for (index, page) in pages.prefix(MarkdownPageMarker.maximumPagesPerBook).enumerated() {
            let href = page.href.trimmingCharacters(in: .whitespacesAndNewlines)
            let fragment = ParserUtilities.splitFragment(href).fragment
            guard let requested = try? DAISYPackageInventory.packagePath(of: href, in: navigationFile),
                  let path = playedPath(requested), let first = firstClipOfFile[path], let parsed = parsedFiles[path],
                  let position = parsed.clipPosition(forFragment: fragment)
            else { continue }
            let start = first + position
            if let source = parsed.pageReferences.textReferencesByID[fragment],
               let target = Self.textTarget(source, in: path, archive: archive), !target.id.isEmpty {
                pageLabels[target.document, default: [:]][target.id, default: []].append(page.label)
            }
            if parsed.zeroMarkerIDs.contains(fragment), clips.indices.contains(start) {
                clips[start].hasNoLength = true
            }
            targets.append((start, MarkdownPageMarker(label: page.label, ordinal: index + 1).label))
        }
        // A silent marker falls on the next audible phrase, even across a
        // section or file boundary. Walk a run of silent clips only once,
        // however many pages link to it and in whatever order.
        var afterSilence: [Int: Int] = [:]
        var next = clips.count
        for index in clips.indices.reversed() {
            if clips[index].playsSomething { next = index }
            else { afterSilence[index] = next }
        }
        var labels: [Int: [String]] = [:]
        for (start, label) in targets {
            let heard = afterSilence[start] ?? start
            guard heard < clips.count else { continue }
            labels[heard, default: []].append(label)
        }
        return labels
    }

    /// A page link and a clip find the same text even when a ZIP spells
    /// its name another way. Ignore references outside the package.
    fileprivate static func textTarget(
        _ source: String, in path: String, archive: ArchiveFileProvider?
    ) -> (document: String, id: String)? {
        guard let reference = try? DAISYPackageInventory.packagePath(of: source, in: path) else { return nil }
        return (archive?.memberPath(for: reference) ?? reference, ParserUtilities.splitFragment(source).fragment)
    }

    /// What a reference of the book's navigation makes in its audio
    /// (`placements(for:)`).
    package enum Placement: Equatable {
        /// A section: the clips from where the reference starts up to (not
        /// including) where the next reference in playback order starts, or
        /// to the end of the book.
        case section([Clip])
        /// A heading that begins where a later reference in navigation
        /// order begins, with no audio of its own (a part's heading followed
        /// at once by its first chapter's): it opens the section of that
        /// reference, given by its index among the references, before that
        /// reference's own heading.
        case opens(Int)
        /// Nothing: the reference's SMIL file is not in the sequence, or no
        /// clip remains after its start.
        case nothing
    }

    /// What each of `references` makes, in the same order: its section,
    /// when it is the last reference in navigation order to start at its
    /// place; the section it opens, when a later one starts there too; or
    /// nothing, when no audio follows its start.
    package func placements(for references: [DAISYNavigationReference]) -> [Placement] {
        let positions = references.map(position(of:))
        // Every place a section starts, in playback order, with where the
        // section starting there ends: where the next one starts.
        let starts = Set(positions.compactMap { $0 }).sortedStably()
        var endOfSectionAt: [Int: Int] = [:]
        for (index, start) in starts.enumerated() {
            endOfSectionAt[start] = index + 1 < starts.count ? starts[index + 1] : clips.count
        }
        // The last reference, in navigation order, starting at each place.
        var lastReferenceAt: [Int: Int] = [:]
        for (index, position) in positions.enumerated() {
            if let position { lastReferenceAt[position] = index }
        }
        return positions.enumerated().map { index, position in
            guard let position, let last = lastReferenceAt[position] else { return .nothing }
            let end = endOfSectionAt[position, default: clips.count]
            guard position < end else { return .nothing }
            return last == index ? .section(Array(clips[position..<end])) : .opens(last)
        }
    }
}

// MARK: - DAISY Audio Converter

/// What converting a DAISY talking book makes: its audio book's manifest, and
/// the language its package gives, which is the language of the audio.
package struct DAISYAudioConversion {
    /// The manifest of the audio book the conversion wrote.
    package var manifest: AudioManifest
    /// The package's `dc:language`, as the book writes it ("en", "de-AT");
    /// empty when it gives none.
    package var language: String
    /// The publisher's timed words, naming the copied tracks before conversion.
    package var phrases: [EPUBNarration.Phrase] = []
    /// The paragraphs of the book's text that no phrase reads, each where
    /// the manifest's sections come to it (FR113).
    package var unrecorded: [TranscriptPassage] = []
    /// The SMIL files the book names and lacks, whose sections are left out
    /// of the recording (B514).
    package var missingFiles: [String] = []
}

/// Converts DAISY audio books into TextMouth's multi-file audio format
/// by extracting audio files and generating a manifest.json with chapter
/// segments derived from the NCC/NCX heading structure and SMIL timing.
/// Each heading's segment holds every clip the heading plays, in order, up
/// to the next heading, however many audio files they lie in.
package enum DAISYAudioConverter {

    /// Convert a DAISY audio ZIP into a TextMouth audio book directory.
    /// Extracts audio files and creates a manifest.json with segments.
    /// Returns the path to the audio directory within the .tmb package.
    package static func convertToAudioBook(
        from provider: DAISYFileProvider,
        version: DAISYVersion,
        toDirectory audioDir: URL
    ) throws -> AudioManifest {
        try convert(from: provider, version: version, toDirectory: audioDir).manifest
    }

    /// Converts a DAISY book as `convertToAudioBook(from:version:toDirectory:)`
    /// does, and also reports the language its package gives, which the
    /// import needs to name chapters from the audio (FMT63). A nil folder
    /// asks for just the sections of a book with printed pages (PG14).
    package static func convert(
        from provider: DAISYFileProvider,
        version: DAISYVersion,
        toDirectory audioDir: URL?
    ) throws -> DAISYAudioConversion {
        switch version {
        case .daisy3:
            return try convertDAISY3Audio(from: provider, toDirectory: audioDir)
        case .daisy202:
            return try convertDAISY202Audio(from: provider, toDirectory: audioDir)
        }
    }

    /// Reread a previously converted book's page map on the clock that
    /// the older converter wrote, without extracting or opening its tracks.
    /// Use the import's limits on the listing and declared sizes, but
    /// require no free space for a second copy (PG14).
    package static func pageSections(in source: URL) throws -> [AudioSegment] {
        // Making a ZIP stand-in would unpack the whole recording.
        guard OwnArchives.kind(ofFileAt: source) == nil else { return [] }
        try UnlockedSources.refuseIfLocked(at: source)
        let archive = try UnlockedSources.openArchive(at: source)
        let limits = ArchiveLimits.current
        try PackageGuard.admit(archive, limits: PackageLimits(
            maximumEntries: limits.maximumEntries, maximumInflatedBytes: limits.audioArchiveExpansion
        ))
        let provider = try ArchiveFileProvider(wholeArchive: archive, holdingToDeclaredSizes: true)
        let files = provider.listFiles()
        let hasNCC = DAISYParser.nccPath(in: files) != nil
        // A segmented ZIP need not be DAISY. Finish its one check even
        // when it contains only a manifest and tracks.
        guard hasNCC || DAISYParser.ncxPath(in: files) != nil else { return [] }
        let result = try convert(from: provider, version: hasNCC ? .daisy202 : .daisy3, toDirectory: nil)
        return result.manifest.segments ?? []
    }

    /// Detect whether a DAISY package has audio content
    package static func hasAudio(in provider: DAISYFileProvider) -> Bool {
        let audioExtensions: Set<String> = ["mp3", "wav", "aac", "m4a", "ogg"]
        return provider.listFiles().contains { path in
            let ext = (path as NSString).pathExtension.lowercased()
            return audioExtensions.contains(ext)
        }
    }

    // MARK: - DAISY 3 Audio

    private static func convertDAISY3Audio(
        from provider: DAISYFileProvider,
        toDirectory audioDir: URL?
    ) throws -> DAISYAudioConversion {
        let allFiles = provider.listFiles()

        // Parse OPF for metadata and the reading order
        guard let opfPath = DAISYParser.opfPath(in: allFiles) else {
            throw DAISYParserError.missingContent("No OPF file found")
        }
        let opfResult = try DAISYOPFParser(path: opfPath, in: provider).parse()

        // Parse NCX for heading structure
        guard let ncxPath = DAISYParser.ncxPath(in: allFiles) else {
            throw DAISYParserError.missingContent("No NCX file found")
        }
        let ncx = try DAISYNCXParser(path: ncxPath, in: provider)
        let navPoints = try ncx.parse()

        let (segments, phrases, unrecorded, missing) = try sectionSegments(
            for: navPoints.map {
                DAISYNavigationReference(
                    title: $0.label, target: $0.contentSrc, in: ncxPath, level: $0.level, labelAudio: $0.labelAudio
                )
            },
            pages: ncx.pages, navigationFile: ncxPath,
            readingOrder: spineSMILPaths(of: opfResult, opfPath: opfPath),
            provider: provider,
            toDirectory: audioDir
        )

        return DAISYAudioConversion(
            manifest: AudioManifest(
                title: opfResult.title.isEmpty ? nil : opfResult.title,
                author: opfResult.author.isEmpty ? nil : opfResult.author,
                language: opfResult.language.nonBlank,
                segments: segments
            ),
            language: opfResult.language, phrases: phrases, unrecorded: unrecorded, missingFiles: missing
        )
    }

    /// The SMIL files a DAISY 3 package's spine lists, in reading order, as
    /// package paths. Z39.86-2005 §3.4: "A player must consult the spine
    /// when it reaches the end of a SMIL file to determine which file to
    /// render next."
    private static func spineSMILPaths(of opf: DAISYOPFResult, opfPath: String) -> [String] {
        opf.spineItemRefs
            .compactMap { opf.manifest[$0] }
            .filter { $0.mediaType.lowercased().contains("smil") || $0.href.lowercased().hasSuffix(".smil") }
            .map { ParserUtilities.resolvedPackagePath($0.href, relativeTo: opfPath, preserveFragment: false) }
    }

    // MARK: - DAISY 2.02 Audio

    private static func convertDAISY202Audio(
        from provider: DAISYFileProvider,
        toDirectory audioDir: URL?
    ) throws -> DAISYAudioConversion {
        let allFiles = provider.listFiles()

        // Find and parse ncc.html
        guard let nccPath = DAISYParser.nccPath(in: allFiles) else {
            throw DAISYParserError.missingContent("No ncc.html found")
        }
        let nccResult = try DAISY202NCCParser(path: nccPath, in: provider).parse()

        // A DAISY 2.02 player plays each SMIL file to its end, then returns
        // to the NCC for the next (DAISY 2.02 §2.3.5), and every SMIL file
        // begins with a heading the NCC lists (§2.3.4.1), so the headings'
        // own order is the reading order.
        let (segments, phrases, unrecorded, missing) = try sectionSegments(
            for: nccResult.headings.map {
                DAISYNavigationReference(title: $0.text, target: $0.href, in: nccPath, level: $0.level)
            },
            pages: nccResult.pages, navigationFile: nccPath,
            readingOrder: [],
            provider: provider,
            toDirectory: audioDir
        )

        return DAISYAudioConversion(
            manifest: AudioManifest(
                title: nccResult.title.isEmpty ? nil : nccResult.title,
                author: nccResult.author.isEmpty ? nil : nccResult.author,
                language: nccResult.language.nonBlank,
                segments: segments
            ),
            language: nccResult.language, phrases: phrases, unrecorded: unrecorded, missingFiles: missing
        )
    }

    // MARK: - Sections

    /// The segments the headings `references` start, in their order, each
    /// with every clip it plays up to the next heading in playback order
    /// (see `DAISYPlaybackSequence`). Each clip's audio file is copied into
    /// `audioDir` once, under its own name, or a numbered one when another
    /// file had that name. The book's other audio files are copied after them.
    ///
    /// A heading that starts where a later one in the navigation starts,
    /// such as a part's heading followed at once by its first chapter's,
    /// has no audio of its own: it opens the later heading's section,
    /// before that section's own heading (`AudioSegment.headingsBefore`).
    /// A heading whose SMIL file the package lacks is left out, as is one
    /// after whose start no audio remains, as a heading whose SMIL file
    /// holds no audio always was. Clips of no length are dropped, and clips
    /// that continue one another in a file are joined
    /// (`joiningContinuousClips(_:)`).
    ///
    /// Returned last, each once: the SMIL files that the headings and the
    /// reading order name and the package lacks (B514).
    ///
    /// - Parameter readingOrder: The SMIL files in the order the book is
    ///   read, such as a DAISY 3 spine. Used when it names every SMIL file
    ///   a heading starts in, so files no heading names play in their place;
    ///   otherwise, or when empty, the headings' own order is used.
    /// - Throws: `DAISYParserError.malformedXML` naming a damaged SMIL file, or
    ///   an audio file that a section plays and the book lacks (B189).
    package static func sectionSegments(
        for references: [DAISYNavigationReference],
        pages: [NCCPage],
        navigationFile: String,
        readingOrder: [String],
        provider: DAISYFileProvider,
        toDirectory audioDir: URL?
    ) throws -> ([AudioSegment], [EPUBNarration.Phrase], [TranscriptPassage], missing: [String]) {
        // A rereading of the navigation alone is finished if the book
        // lists no pages. The first import always needs the sections.
        guard audioDir != nil || !pages.isEmpty else { return ([], [], [], []) }
        let isDAISY202 = DAISYParser.isNCCFileName((navigationFile as NSString).lastPathComponent)
        let pageIDs: Set<String> = isDAISY202 && audioDir != nil
            ? Set(pages.prefix(MarkdownPageMarker.maximumPagesPerBook).map {
                ParserUtilities.splitFragment($0.href.trimmingCharacters(in: .whitespacesAndNewlines)).fragment
            })
            : []
        // Parse each SMIL file a heading starts in, once.
        var parsedFiles: [String: DAISYAudioSMILParser] = [:]
        var playable: [DAISYNavigationReference] = []
        // A heading with no link leads to the navigation file's folder, and
        // lacks no file.
        let noLink = ParserUtilities.resolvedPackagePath("", relativeTo: navigationFile)
        var absent: [String] = []
        func noteAbsent(_ path: String) {
            if path != noLink, !absent.contains(path) { absent.append(path) }
        }
        for reference in references {
            if try cachedAudioSMIL(at: reference.smilPath, in: provider, cache: &parsedFiles, pageIDs: pageIDs) != nil {
                playable.append(reference)
            } else {
                noteAbsent(reference.smilPath)
            }
        }

        // The reading order's files, parsed in turn, replace the headings'
        // order when they include every file a heading starts in.
        let headingOrder = playable.map(\.smilPath)
        var playbackOrder = headingOrder
        if !readingOrder.isEmpty {
            var readable: [String] = []
            for path in readingOrder {
                if try cachedAudioSMIL(at: path, in: provider, cache: &parsedFiles) != nil {
                    readable.append(path)
                } else {
                    noteAbsent(path)
                }
            }
            if Set(headingOrder).isSubset(of: readable) {
                playbackOrder = readable
            }
        }

        var sequence = DAISYPlaybackSequence(playing: playbackOrder, parsedFiles: parsedFiles)
        let labels = sequence.markPages(pages, in: navigationFile, archive: provider as? ArchiveFileProvider)
        // A new paged import can omit an explicit 0-to-0 marker. An
        // earlier import played it to the file's end. Keep that recording
        // intact on a rereading, with the label on the next real phrase.
        // Keep the earlier behaviour too if no link resolved to a page.
        let keepZeroEnds = audioDir == nil || labels.isEmpty
        func plays(_ clip: DAISYPlaybackSequence.Clip) -> Bool {
            clip.playsSomething || (keepZeroEnds && clip.endTime == 0)
        }
        var copiedAudioFileNamesByPath: [String: String] = [:]
        var usedAudioFileNames: Set<String> = []
        // The files the package holds, which a name clip must name: a label's
        // audio is the one clip of a book that no section need play.
        let packageFiles = Set(provider.listFiles())
        // Copy the audio file of `clip` into `audioDir`, once, and make the
        // manifest's clip that names the copy.
        func copiedClip(_ clip: DAISYPlaybackSequence.Clip) throws -> AudioClip {
            AudioClip(
                file: try copyAudioFile(
                    from: clip.audioPath,
                    provider: provider,
                    toDirectory: audioDir,
                    fileNamesBySourcePath: &copiedAudioFileNamesByPath,
                    usedFileNames: &usedAudioFileNames,
                    fileManager: .default
                ),
                startTime: clip.startTime,
                endTime: clip.endTime
            )
        }
        // The audio of `reference`'s label, copied, when it plays something
        // and the package holds its file.
        func labelClip(of reference: DAISYNavigationReference) throws -> AudioClip? {
            guard let clip = reference.labelAudio, clip.playsSomething, packageFiles.contains(clip.audioPath) else { return nil }
            return try copiedClip(clip)
        }
        // How many headings the book has kept so far, and `title` counted
        // as the next: a heading whose label is audio alone has no title of
        // its own, so it is named by its place among the book's headings,
        // and then by the audio, where the import can hear it.
        var headingCount = 0
        func countedTitle(_ title: String) -> String {
            headingCount += 1
            return title.isEmpty ? DAISYAudioWording.untitledSection(number: headingCount) : title
        }

        var segments: [AudioSegment] = []
        // Which section plays each clip of the sequence, and which of the
        // section's joined clips. One that no section plays has none.
        var played: [Int: (chapter: Int, clip: Int)] = [:]
        // The headings that open a later heading's section, by that heading's
        // index in `playable`, in the navigation's order.
        var openingReferences: [Int: [DAISYNavigationReference]] = [:]
        let placements = sequence.placements(for: playable)
        for (index, reference) in playable.enumerated() {
            switch placements[index] {
            case .nothing:
                continue
            case .opens(let later):
                openingReferences[later, default: []].append(reference)
            case .section(let section):
                // Keep a page's original start inside the joined clip. Its
                // file alone cannot tell us which visit to a track this is.
                let first = sequence.position(of: reference)
                var pageStarts: [AudioSegment.Page] = []
                let clips = try joiningContinuousClips(section, including: plays) { phrase, joined in
                    guard let first else { return }
                    played[first + phrase] = (segments.count, joined)
                    for name in labels[first + phrase] ?? [] {
                        pageStarts.append(.init(label: name, clipIndex: joined, startTime: section[phrase].startTime))
                    }
                }.map(copiedClip)
                // The clip that speaks the heading's name: its label's audio,
                // or else the narrator's first phrase at the heading. Every
                // heading's audio begins there: a DAISY 2.02 SMIL file begins
                // with its heading spoken (§2.3.4.1), and a navPoint points at
                // the start of its part of the book (Z39.86-2005 §8.3). Only
                // the first phrase, not the stretch it begins: a heading's
                // `par` can hold its whole section, minutes of phrases joined
                // into one stretch, of which only the first phrase or two
                // speak the heading.
                let nameClip = try labelClip(of: reference) ?? section.first(where: plays).map(copiedClip)
                // A heading that opens the section is named by its label's
                // audio alone: the narrator's first phrase at their shared
                // place is the section's own heading's name clip.
                let headingsBefore = try openingReferences[index, default: []].map { opening in
                    AudioSectionHeading(title: opening.title, level: opening.level, nameClip: try labelClip(of: opening))
                }
                // A section whose every clip lasts no time plays nothing, and
                // the headings that would open it go with it.
                guard var segment = AudioSegment(
                    title: reference.title,
                    clips: clips,
                    level: reference.level,
                    nameClip: nameClip,
                    headingsBefore: headingsBefore
                ) else { continue }
                // Counted in the order the book lists them: the headings
                // that open the section, then its own.
                for position in segment.headingsBefore.indices {
                    segment.headingsBefore[position].title = countedTitle(segment.headingsBefore[position].title)
                }
                segment.title = countedTitle(segment.title)
                segment.pages = pageStarts
                segments.append(segment)
            }
        }

        // A rereading uses the tracks already in the book's package.
        guard let audioDir else { return (segments, [], [], absent) }
        // Check the tracks the sections play before copying any extras.
        // A spare file from another folder can have the same name on disk.
        let missing = copiedAudioFileNamesByPath.filter { _, name in
            !FileManager.default.fileExists(atPath: audioDir.appendingPathComponent(name).path)
        }
        if let path = missing.keys.min() {
            throw DAISYParserError.malformedXML(file: path, reason: PackageDamage.missingFile)
        }
        try copyRemainingAudioFiles(from: provider, toDirectory: audioDir)
        let (phrases, unrecorded) = try narration(
            in: provider, order: playbackOrder, files: parsedFiles,
            tracks: copiedAudioFileNamesByPath, members: packageFiles,
            pageLabels: isDAISY202 ? sequence.pageLabels : nil, played: played
        )
        return (segments, phrases, unrecorded, absent)
    }

    /// Reads just the text named by the SMIL files that played. Keep the original
    /// phrase times even where the player joins clips. NCC labels alone are
    /// navigation, never a transcript. An unreadable text leaves its audio intact.
    /// Its paragraphs that no phrase reads take their places among the clips
    /// that `played` says the sections play, by the clip's number in the book.
    private static func narration(
        in provider: DAISYFileProvider, order: [String], files: [String: DAISYAudioSMILParser],
        tracks: [String: String], members: Set<String>, pageLabels: [String: DAISY202NCCParser.PageLabels]?,
        played: [Int: (chapter: Int, clip: Int)]
    ) throws -> ([EPUBNarration.Phrase], [TranscriptPassage]) {
        typealias Reading = (id: String, clip: DAISYPlaybackSequence.Clip)
        /// All text, with or without a recording, follows the same package
        /// links. An NCC contains the navigation, never the book's text.
        func target(_ source: String, in path: String) -> (document: String, id: String)? {
            guard !source.isEmpty,
                  let target = DAISYPlaybackSequence.textTarget(source, in: path, archive: provider as? ArchiveFileProvider),
                  members.contains(target.document),
                  ["xml", "html", "htm", "xhtml"].contains((target.document as NSString).pathExtension.lowercased()),
                  !DAISYParser.isNCCFileName((target.document as NSString).lastPathComponent) else { return nil }
            return target
        }
        var readings: [String: [Reading]] = [:]
        // Count every played clip, including effects and introductions
        // without text. A passage may fall on either side of one.
        var heard: [(document: String?, reading: Reading, place: (chapter: Int, clip: Int))] = []
        var silent: [(document: String, id: String, before: Int)] = []
        var visited = Set<String>()
        // The sequence numbers the clips of the same files in the same order.
        var number = -1
        for path in order where visited.insert(path).inserted {
            try ImportCancellation.throwIfCancelled()
            guard let file = files[path] else { continue }
            var boundaries: [Int] = []
            for clip in file.audioClips {
                if !file.silent.isEmpty { boundaries.append(heard.count) }
                number += 1
                guard !clip.hasNoLength, let track = tracks[resolvedAudioPath(for: clip, smilPath: path)] else { continue }
                let timing = DAISYPlaybackSequence.Clip(audioPath: track, startTime: clip.startTime, endTime: clip.endTime)
                let source = target(clip.textSource, in: path)
                let reading: Reading = (source?.id ?? "", timing)
                if let source { readings[source.document, default: []].append(reading) }
                if let place = played[number] { heard.append((source?.document, reading, place)) }
            }
            // Convert from all the SMIL clips to the ones actually played.
            // The file itself can be entirely silent.
            for group in file.silent {
                guard let words = target(group.source, in: path) else { continue }
                let before = group.before < boundaries.count ? boundaries[group.before] : heard.count
                silent.append((words.document, words.id, before))
            }
        }

        // A silent group can be the only text the SMIL names.
        guard !heard.isEmpty, !readings.isEmpty || !silent.isEmpty else { return ([], []) }

        // Parse each document once. A par may have several clips for a single
        // element. Give it one copy of its words, at the first clip, as in an EPUB media overlay.
        var phrases: [EPUBNarration.Phrase] = []
        var texts: [String: EPUBNarratedDocument] = [:]
        var paragraph = 0
        // A silent reference into a timed document already has its place
        // in the text. Only extra documents need the SMIL boundary.
        silent.removeAll { readings[$0.document] != nil }
        let groups = Dictionary(grouping: silent.indices) { silent[$0].document }
        for path in readings.keys.sorted() + groups.keys.sorted() {
            try ImportCancellation.throwIfCancelled()
            let targets = readings[path] ?? []
            guard let text = try ImportCancellation.attempt({
                try EPUBNarratedDocument(
                    html: TextFileDecoder.markupText(provider.readFile(at: path)),
                    narrated: Set(targets.map { $0.id }), alsoPlacing: Set((groups[path] ?? []).map { silent[$0].id }),
                    firstParagraph: paragraph,
                    source: pageLabels.map { .daisy202($0[path] ?? [:]) } ?? .dtbook
                )
            }) else { continue }
            paragraph = text.nextParagraph
            texts[path] = text
            var used = Set<String>()
            for target in targets {
                guard used.insert(target.id).inserted,
                      let words = text.passages[target.id], !words.isEmpty else { continue }
                phrases.append(EPUBNarration.Phrase(clip: target.clip, passages: words))
            }
        }

        // The text goes on from document to document as the book plays them.
        var numbers: [String: Int] = [:]
        var unread: [TranscriptPassage.Unread] = []
        for path in heard.lazy.compactMap(\.document) where numbers[path] == nil {
            let number = numbers.count
            numbers[path] = number
            unread += (texts[path]?.unreadParagraphs ?? []).map {
                (place: EPUBNarration.Place(document: number, element: $0.element), paragraph: $0)
            }
        }
        let recording = heard.map { document, reading, place in
            let text = document.flatMap { texts[$0] }
            return TranscriptPassage.Heard(
                place: text?.positions[reading.id].map {
                    EPUBNarration.Place(document: document.flatMap { numbers[$0] } ?? 0, element: $0.element)
                },
                readsWords: text?.passages[reading.id] != nil, stretch: reading.clip,
                chapter: place.chapter, clip: place.clip
            )
        }
        // An uncaptioned introduction can precede the first heading.
        let first = recording.firstResult { $0.chapter == 0 ? $0.place : nil }
        let openings = first.map { [0: $0] } ?? [:]
        // Each named section of a silent document starts a new group.
        // Keep its first reference, and any leading words with the first
        // section. A broken link alone cannot bring in a whole document.
        var sections: [Int: [EPUBNarratedDocument.UnreadParagraph]] = [:]
        for (document, indices) in groups {
            guard let text = texts[document] else { continue }
            var placed = Set<Int>()
            let starts = indices.compactMap { index -> (element: Int, group: Int)? in
                guard let start = text.positions[silent[index].id]?.element, placed.insert(start).inserted else { return nil }
                return (start, index)
            }.sortedStably { $0.element < $1.element }
            guard !starts.isEmpty else { continue }
            var section = 0
            for paragraph in text.unreadParagraphs {
                while section + 1 < starts.count, starts[section + 1].element <= paragraph.element { section += 1 }
                sections[starts[section].group, default: []].append(paragraph)
            }
        }
        // Separate documents can share a stop. Follow the SMIL, regardless
        // of which document we happened to parse first.
        var extra: [Int: [EPUBNarratedDocument.UnreadParagraph]] = [:]
        for index in silent.indices {
            if let words = sections[index] { extra[silent[index].before, default: []] += words }
        }
        // With no actual timed words, trust only the explicit SMIL groups.
        // Broken references alone must not turn a whole DTBook into notes.
        return (phrases, TranscriptPassage.passages(
            of: phrases.isEmpty ? [] : unread, among: recording, openings: openings, betweenPhrases: extra
        ))
    }

    /// How far apart, in seconds, the end of one clip and the start of the
    /// next in the same file may lie for the two to play as one. A SMIL
    /// file lists a clip per phrase, and producers write clip times to the
    /// millisecond, rounding one clip's end down and the next one's start
    /// up, or writing the same time in two forms ("0:01:04.065" and
    /// "npt=64.065s"). Fifty milliseconds is shorter than any syllable, so
    /// joining clips this close changes nothing a listener can hear, while
    /// playing them apart would add a seam between every phrase.
    package static let continuityTolerance: TimeInterval = 0.05

    /// `clips` with each run of clips that continue one another in the same
    /// file, within `continuityTolerance`, joined into one clip, so a
    /// section plays each stretch of a file in one go rather than phrase by
    /// phrase. A clip that plays to the end of its file continues into
    /// nothing. With an `overlap`, in seconds, a clip that starts no more than
    /// that before the one before it ends, and plays on past that end,
    /// continues it too, and what the two share is heard once. For each
    /// audible input clip, report its index and its place after joining.
    package static func joiningContinuousClips(
        _ clips: [DAISYPlaybackSequence.Clip], overlappingUpTo overlap: TimeInterval = 0,
        including plays: (DAISYPlaybackSequence.Clip) -> Bool = { _ in true },
        placing: (_ original: Int, _ joined: Int) -> Void = { _, _ in }
    ) -> [DAISYPlaybackSequence.Clip] {
        /// The longest overlap `clip` may have with `last` and continue it:
        /// more than the tolerance only when all of it was heard in `last`,
        /// and `clip` plays on past it.
        func longestOverlap(of clip: DAISYPlaybackSequence.Clip, with last: DAISYPlaybackSequence.Clip) -> TimeInterval {
            let playsOn = clip.endTime == 0 || clip.endTime > last.endTime
            return playsOn && clip.startTime >= last.startTime ? max(continuityTolerance, overlap) : continuityTolerance
        }

        var joined: [DAISYPlaybackSequence.Clip] = []
        for (index, clip) in clips.enumerated() where plays(clip) {
            if var last = joined.last,
               last.audioPath == clip.audioPath,
               last.endTime != 0,
               (-longestOverlap(of: clip, with: last)...continuityTolerance).contains(clip.startTime - last.endTime) {
                last.endTime = clip.endTime
                joined[joined.count - 1] = last
            } else {
                joined.append(clip)
            }
            placing(index, joined.count - 1)
        }
        return joined
    }

    // MARK: - Helpers

    /// The parsed SMIL file at `smilPath`, parsing it on first use so several
    /// headings that share a file share one parse. Returns nil when the
    /// package lacks the file, which callers skip as they always have.
    /// - Throws: `DAISYParserError.malformedXML` when the file is damaged.
    private static func cachedAudioSMIL(
        at smilPath: String,
        in provider: DAISYFileProvider,
        cache: inout [String: DAISYAudioSMILParser], pageIDs: Set<String> = []
    ) throws -> DAISYAudioSMILParser? {
        if let cached = cache[smilPath] { return cached }
        guard let data = try provider.readFileIfPresent(at: smilPath) else { return nil }
        let parser = DAISYAudioSMILParser(data: data, file: smilPath)
        parser.pageIDs = pageIDs
        _ = try parser.parse()
        cache[smilPath] = parser
        return parser
    }

    /// Resolve a clip reference exactly as manifest construction does. Internal
    /// visibility lets parser regression tests cover basename collisions.
    package static func resolvedAudioPath(for clip: DAISYAudioClip, smilPath: String) -> String {
        ParserUtilities.resolvedPackagePath(
            clip.file,
            relativeTo: smilPath,
            preserveFragment: false
        )
    }

    /// Copy a clip's file once and reuse the name for its other clips.
    private static func copyAudioFile(
        from sourcePath: String,
        provider: DAISYFileProvider,
        toDirectory audioDir: URL?,
        fileNamesBySourcePath: inout [String: String],
        usedFileNames: inout Set<String>,
        fileManager fm: FileManager
    ) throws -> String {
        if let existing = fileNamesBySourcePath[sourcePath] {
            return existing
        }

        let fileName = uniqueAudioFileName(
            for: (sourcePath as NSString).lastPathComponent,
            usedFileNames: usedFileNames
        )
        usedFileNames.insert(fileName.lowercased())
        fileNamesBySourcePath[sourcePath] = fileName

        // Even when rereading just the pages, give each track the same
        // unique name as on import so we can check all the clips against it.
        if let audioDir {
            try copyIfNeeded(sourcePath, from: provider, to: audioDir.appendingPathComponent(fileName), fileManager: fm)
        }
        return fileName
    }

    /// Copies the audio file at `path` to `destination`, unless a file is
    /// there already. A track that isn't at `path` is passed over here so
    /// `sectionSegments` can name the first missing path in sorted order. Anything
    /// else that keeps a track from being copied, whether a heading plays it
    /// or not, stops the conversion here and is told as what it is: a damaged
    /// track (B86), Cancel, or a full disk (B78).
    private static func copyIfNeeded(
        _ path: String, from provider: DAISYFileProvider, to destination: URL, fileManager: FileManager
    ) throws {
        guard !fileManager.fileExists(atPath: destination.path) else { return }
        try ImportCancellation.throwIfCancelled()
        do {
            try provider.copyFile(at: path, to: destination)
        } catch DAISYParserError.missingContent {
            // Checked once the sections have been copied.
        }
    }

    /// `baseName`, or the first numbered form of it that no other file has.
    /// `usedFileNames` holds the names given so far in lower case: most
    /// disks take "A.mp3" and "a.mp3" for one file, and the second would
    /// play the first's audio.
    static func uniqueAudioFileName(
        for baseName: String,
        usedFileNames: Set<String>
    ) -> String {
        guard usedFileNames.contains(baseName.lowercased()) else { return baseName }

        let nsBase = baseName as NSString
        let stem = nsBase.deletingPathExtension
        let ext = nsBase.pathExtension

        var index = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            if !usedFileNames.contains(candidate.lowercased()) {
                return candidate
            }
            index += 1
        }
    }

    /// Copy any audio files from the DAISY package that haven't been copied yet
    private static func copyRemainingAudioFiles(
        from provider: DAISYFileProvider,
        toDirectory audioDir: URL
    ) throws {
        let audioExtensions: Set<String> = ["mp3", "wav", "aac", "m4a", "ogg"]
        let fm = FileManager.default

        for path in provider.listFiles() {
            let ext = (path as NSString).pathExtension.lowercased()
            guard audioExtensions.contains(ext) else { continue }

            let fileName = (path as NSString).lastPathComponent
            try copyIfNeeded(path, from: provider, to: audioDir.appendingPathComponent(fileName), fileManager: fm)
        }
    }
}

// MARK: - Wording

/// The words a DAISY talking book's import makes for itself: the heading of
/// a section the book names only in audio. One type holds them so a test
/// pins every word, and the heading reads the same on screen, aloud, and in
/// braille.
enum DAISYAudioWording {
    /// A heading whose navigation label is audio alone: "Section 3", by its
    /// place among the book's headings. The import can later replace it
    /// with the name heard in the audio.
    static func untitledSection(number: Int) -> String {
        // Translators: Heading for audio-only named section in talking book at import. %@: position number, no grouping.
        InterfaceText.line("daisyAudio.untitledSection", "Section \(String(number))")
    }
}
