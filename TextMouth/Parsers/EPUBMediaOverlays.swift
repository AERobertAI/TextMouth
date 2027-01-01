import Foundation
import TextMouthArchives
import TextMouthBase
import ZIPFoundation

// MARK: - Narration

/// The publisher's narration of an EPUB 3 book, as its Media Overlays give
/// it (EPUB 3.3, section 9; FMT46): the stretches of audio that read the
/// book aloud, in the order they play, each with the words it reads, and
/// the headings of the book's navigation where the narration reaches them.
///
/// A document of the reading order names its overlay in the package
/// document. The overlay is a SMIL file, as a DAISY book's are
/// (`DAISYAudioSMILParser`), whose every `par` pairs an element of the text
/// with the stretch of audio that reads it. An element can be a word, a
/// sentence, a paragraph, or a whole document.
package struct EPUBNarration {
    /// Words the narration reads that lie in one paragraph of the text.
    package struct Passage: Equatable {
        /// The words, on one line. A space begins them where one stands
        /// between them and the words before them in the paragraph.
        package var text: String
        /// The paragraph's number, counted through the whole book.
        package var paragraph: Int
    }

    /// A place in the book's text: an element of one of its documents, both
    /// counted from 0 in reading order.
    package struct Place: Comparable, Hashable {
        var document: Int
        var element: Int

        package static func < (lhs: Place, rhs: Place) -> Bool {
            (lhs.document, lhs.element) < (rhs.document, rhs.element)
        }
    }

    /// One stretch of the narration's audio and the words it reads.
    package struct Phrase: Equatable {
        /// The stretch; its file is the audio file's path in the book.
        package var clip: DAISYPlaybackSequence.Clip
        /// Where the element it reads stands in the text; nil when the
        /// overlay names none that the book holds.
        package var place: Place?
        /// The element's words, divided where they cross into another
        /// paragraph. Empty for one that holds none to read, such as a
        /// page's number, and for one that the phrase before began, whose
        /// words that phrase has.
        package var passages: [Passage] = []
    }

    /// Whether the overlays name any recording. Those written for a
    /// synthesized voice name none, and such a book has no narration.
    package private(set) var namesRecordings = false
    /// Whether the book lacks an overlay, or a recording that one names, or
    /// holds the recording encrypted.
    private var lacksRecordings = false
    /// The phrases, in the order the overlays play them.
    package private(set) var phrases: [Phrase] = []
    /// The book's sections, in the order they play, each named by the
    /// heading that starts it; their clips' files are paths in the book.
    package private(set) var sections: [AudioSegment] = []
    /// How many letters and digits of the text the narration reads.
    package private(set) var narratedLetters = 0
    /// How many it leaves out, which the recording lacks. The book's
    /// contents, which its headings give, don't count.
    package private(set) var unnarratedLetters = 0
    /// The paragraphs it leaves out, each where the audiobook made of
    /// `sections` comes to it (FR113).
    package private(set) var unrecorded: [TranscriptPassage] = []

    /// The most letters that the pages a narration usually leaves out, such
    /// as the title and copyright pages, are taken to hold. It is a guess.
    private static let usuallyUnnarratedLetters = 5_000

    /// Whether the narration reads the book, not just a sample of it, from
    /// which an audiobook would lose the rest: at least half of the text, or
    /// all but those few pages, since a picture book's copyright page can
    /// hold more words than its story.
    package var readsTheBook: Bool {
        guard !phrases.isEmpty, narratedLetters > 0 || unnarratedLetters == 0 else { return false }
        return unnarratedLetters <= max(narratedLetters, Self.usuallyUnnarratedLetters)
    }

    /// Whether the narration leaves out enough for the listener to be told:
    /// more than it reads, or more than those few pages, or anything at all
    /// when the book lacks a recording, which may have read a short chapter.
    package var leavesMuchOut: Bool {
        unnarratedLetters > (lacksRecordings ? 0 : min(narratedLetters, Self.usuallyUnnarratedLetters))
    }

    // MARK: Reading

    /// An audio clip as an overlay writes it: the stretch it plays, and the
    /// element of the text it reads.
    private struct Reading {
        var clip: DAISYPlaybackSequence.Clip
        /// The path of the element's document, or nil when the book has none.
        var document: String?
        /// The element's ID; empty for the whole document.
        var element: String
    }

    /// What an overlay supplied the first time a chapter named it.
    /// A shared recording plays only once, but it still takes precedence
    /// over the original recording at every later occurrence (B494).
    private struct OverlayResult {
        var played = false
        var missing = false
    }

    /// Reads the narration of the EPUB at `url`, the book `title`, which
    /// names what is heard before the first heading. No audio is read.
    ///
    /// Only audio the book holds plays: a clip of a file it lacks, of one on
    /// the web, or of an encrypted one is passed over, and its words count
    /// as left out.
    /// - Throws: `EPUBNarrationError.referenceOutsideBook` when the package
    ///   document or an overlay names a file outside the book, and
    ///   `EPUBParserError` when the package document, an overlay, or a
    ///   narrated document can't be read, or a document of the reading order
    ///   is encrypted (B28).
    package init(ofBookAt url: URL, title: String) throws {
        let (archive, opfPath, opfData) = try EPUBParser.openPackage(at: url)
        let encryptedMembers = try EPUBParser.encryptedMembers(of: archive)
        let readings = try readings(
            in: archive, opfPath: opfPath, opfData: opfData, encryptedMembers: encryptedMembers
        )
        let navigation = EPUBParser.readNavigation(
            archive: archive, opfPath: opfPath, opfData: opfData, onlyFirstSource: true
        )
        // Paths are compared as the archive spells them (ST09).
        let targets = navigation.map { target in
            let path = opfData.fallbackPaths[target.path] ?? target.path
            return (path: archive.file(at: path)?.path, target: target)
        }

        // The documents of the reading order, then any other the overlays read.
        // A SMIL target can be a note in an appendix outside the reading
        // order. It supplies its recorded words alone, never a new passage.
        let spine = EPUBParser.readingOrderPaths(archive: archive, opfPath: opfPath, opfData: opfData)
        let linear = Set(spine.filter(\.linear).map(\.path))
        var listed: Set<String> = []
        let paths = (spine.map(\.path) + readings.compactMap(\.document)).filter { listed.insert($0).inserted }
        let elements = Dictionary(grouping: readings, by: \.document).mapValues { Set($0.map(\.element)) }
        let fragments = Dictionary(grouping: targets) { $0.path }.mapValues { Set($0.map { $0.target.fragment }) }
        var documents: [String: (number: Int, text: EPUBNarratedDocument)] = [:]
        var unread: [TranscriptPassage.Unread] = []
        var paragraphs = 0
        for (number, path) in paths.enumerated() {
            guard let text = try EPUBNarratedDocument(
                at: path, in: archive, encryptedMembers: encryptedMembers, narrated: elements[path] ?? [],
                alsoPlacing: fragments[path] ?? [], firstParagraph: paragraphs
            ) else { continue }
            documents[path] = (number, text)
            paragraphs = text.nextParagraph
            narratedLetters += text.narratedLetters
            guard linear.contains(path) else { continue }
            unnarratedLetters += text.unnarratedLetters
            unread += text.unreadParagraphs.map { (place: Place(document: number, element: $0.element), paragraph: $0) }
        }

        /// Where the element `id` of the document at `path` stands, and how
        /// many runs of words come before it there, or nil when the document
        /// holds no such element, or wasn't read.
        func position(of id: String, in path: String?) -> (place: Place, wordsBefore: Int)? {
            guard let document = path.flatMap({ documents[$0] }), let position = document.text.positions[id] else { return nil }
            return (Place(document: document.number, element: position.element), position.wordsBefore)
        }

        var last: Reading?
        var readsWords: [Bool] = []
        for reading in readings {
            var phrase = Phrase(clip: reading.clip, place: position(of: reading.element, in: reading.document)?.place)
            let words = reading.document.flatMap { documents[$0]?.text.passages[reading.element] } ?? []
            if reading.document != last?.document || reading.element != last?.element { phrase.passages = words }
            phrases.append(phrase)
            readsWords.append(!words.isEmpty)
            last = reading
        }
        let layout = Self.sections(
            of: phrases,
            headings: targets.compactMap { path, target in
                // A heading whose element is missing leads to the start of
                // its document, as in the book's text.
                (position(of: target.fragment, in: path) ?? position(of: "", in: path)).map {
                    Heading(title: target.heading.text, level: target.heading.level, place: $0.place, wordsBefore: $0.wordsBefore)
                }
            },
            bookTitle: title
        )
        sections = layout.sections
        let heard = zip(zip(phrases, readsWords), layout.places).map { phrase, place in
            TranscriptPassage.Heard(
                place: phrase.0.place, readsWords: phrase.1, stretch: phrase.0.clip, chapter: place.chapter, clip: place.clip
            )
        }
        unrecorded = TranscriptPassage.passages(of: unread, among: heard, openings: layout.openings)
    }

    /// The clips of every overlay, in the order they play: the overlays in
    /// the reading order of the documents that name them, each played once,
    /// though several documents may share one. Notes whether they name any
    /// (`namesRecordings`), and whether the book lacks any (`lacksRecordings`).
    private mutating func readings(
        in archive: IndexedArchive, opfPath: String, opfData: EPUBParser.OPFData, encryptedMembers: Set<String>
    ) throws -> [Reading] {
        /// Check the reference against the package boundary before
        /// redirecting a text link. Audio and SMIL keep their own paths.
        func file(_ reference: String, in path: String, textFallbacks: [String: String] = [:]) throws -> ArchiveEntry? {
            guard let named = try ParserUtilities.packagePath(
                of: reference, in: path, outside: EPUBNarrationError.referenceOutsideBook
            ) else { return nil }
            return archive.file(at: textFallbacks[named] ?? named)
        }

        var readings: [Reading] = []
        var results: [String: OverlayResult] = [:]

        /// Append the usable clips of this overlay once. An overlay for a
        /// synthesized voice may hold only text. A refusal or a parse error
        /// must still stop the narration, even if another overlay exists.
        func readOverlay(_ id: String) throws -> OverlayResult {
            guard let item = opfData.manifest[id], let overlay = try file(item.href, in: opfPath) else {
                return OverlayResult(missing: true)
            }
            if let result = results[overlay.path] { return result }
            var result = OverlayResult()
            let parser = DAISYAudioSMILParser(
                data: try EPUBParser.data(of: overlay, in: archive.archive), file: overlay.path,
                malformedXMLError: EPUBParserError.damagedFile, refusedXMLError: EPUBParserError.unsafeFile
            )
            for clip in try parser.parse() {
                namesRecordings = true
                guard let audio = try file(clip.file, in: overlay.path), !encryptedMembers.contains(audio.path) else {
                    result.missing = true
                    continue
                }
                let text = try file(clip.textSource, in: overlay.path, textFallbacks: opfData.fallbackPaths)
                guard !clip.hasNoLength else { continue }
                readings.append(Reading(
                    clip: DAISYPlaybackSequence.Clip(audioPath: audio.path, startTime: clip.startTime, endTime: clip.endTime),
                    document: text?.path, element: ParserUtilities.splitFragment(clip.textSource).fragment
                ))
                result.played = true
            }
            results[overlay.path] = result
            return result
        }

        for (index, id) in opfData.spineItemRefs.enumerated() {
            // Use one overlay per entry, preferring the replacement's.
            // Report losses from the one that plays, or from either
            // attempt if neither can supply a recording (B492, B494).
            var missing = false
            for candidate in [opfData.manifest[id]?.mediaOverlay, opfData.originalOverlays[index]] {
                guard let candidate, !candidate.isEmpty else { continue }
                let result = try readOverlay(candidate)
                if result.played {
                    missing = result.missing
                    break
                }
                missing = missing || result.missing
            }
            if missing { lacksRecordings = true }
        }
        return readings
    }

    // MARK: Sections

    /// A heading of the book's navigation, and where it leads in the text.
    private struct Heading {
        var title: String
        var level: Int
        var place: Place
        /// How many runs of its document's words come before it.
        var wordsBefore: Int
    }

    /// The longest pause, in seconds, that is heard between two phrases
    /// (`clipsHearingPauses(of:)`). What the overlays leave out for longer is
    /// taken for words of the recording that the book doesn't have, or for a
    /// silence that would sound like the end. The standard names no time:
    /// it has nothing between two phrases heard. Five seconds is the longest
    /// silence that ACX, where Audible's audiobooks are made, takes at a
    /// file's end.
    private static let longestPause: TimeInterval = 5

    /// The longest stretch, in seconds, that two phrases may share and be
    /// heard as one, with that stretch once.
    private static let longestOverlap: TimeInterval = 2

    /// The clip of each of `phrases`, played on through the pause after it to
    /// where the next phrase begins. Overlays often leave out the pauses
    /// between words, sentences, scenes, and chapters, and without them the
    /// words would run together.
    ///
    /// Only a stretch that no phrase of the book plays is a pause: anything
    /// else there is heard in its own place. After a break of more than
    /// `longestPause`, backward, or into another file, the narration goes
    /// straight on, as the overlays say.
    private static func clipsHearingPauses(of phrases: [Phrase]) -> [DAISYPlaybackSequence.Clip] {
        var clips = phrases.map(\.clip)
        // Where each stretch that no phrase plays begins, by its file and end.
        var pauseStarts: [String: [TimeInterval: TimeInterval]] = [:]
        for (file, played) in Dictionary(grouping: clips, by: \.audioPath) {
            var playedTo: TimeInterval?
            for clip in played.sortedStably(by: { $0.startTime < $1.startTime }) {
                if let playedTo, clip.startTime > playedTo {
                    pauseStarts[file, default: [:]][clip.startTime] = playedTo
                }
                playedTo = max(playedTo ?? 0, clip.endTime == 0 ? .infinity : clip.endTime)
            }
        }
        for (index, next) in clips.enumerated().dropFirst() {
            let end = clips[index - 1].endTime
            guard clips[index - 1].audioPath == next.audioPath, end != 0,
                  let pauseStart = pauseStarts[next.audioPath]?[next.startTime],
                  abs(pauseStart - end) <= DAISYAudioConverter.continuityTolerance,
                  next.startTime - end <= longestPause else { continue }
            clips[index - 1].endTime = next.startTime
        }
        return clips
    }

    /// The sections that `headings` start in `phrases`: each heading's begins
    /// at the first phrase that reads the text from the heading's place on,
    /// and plays up to where the next heading's begins.
    ///
    /// Of several headings that begin at one phrase, the last names the
    /// section, and those it lies under open it (a part's heading before its
    /// first chapter's). The others lead to text that nobody reads, such as
    /// a copyright page, and are left out. So is a heading that no phrase
    /// follows, and, where a phrase reads a whole chapter, every heading
    /// after the first in its words: the narration doesn't say when it
    /// reaches them. Phrases before the first heading make a section named
    /// after the book, so everything the overlays play is heard.
    ///
    /// The overlays may play a file's end before its beginning, so a section
    /// that starts earlier in its file than the one before it there is marked
    /// (`AudioSegment.goesBack`).
    /// - Returns: The sections; for each phrase the section that plays it and
    ///   which of that section's clips; and by a section's number the place
    ///   in the text of the first heading that begins there.
    private static func sections(
        of phrases: [Phrase], headings: [Heading], bookTitle: String
    ) -> (sections: [AudioSegment], places: [(chapter: Int, clip: Int)], openings: [Int: Place]) {
        // The phrases in the order of the text, and the headings beside
        // them: each heading takes the first phrase not before it.
        let inTextOrder = phrases.enumerated()
            .compactMap { number, phrase in phrase.place.map { (number: number, place: $0) } }
            .sortedStably { $0.place < $1.place }
        var headingsAt: [Int: [Heading]] = [:]
        var next = 0
        for heading in headings.sortedStably(by: { ($0.place, $0.wordsBefore) < ($1.place, $1.wordsBefore) }) {
            while next < inTextOrder.count, inTextOrder[next].place < heading.place { next += 1 }
            guard next < inTextOrder.count else { break }
            let phrase = inTextOrder[next]
            // Among the phrase's own words, only what begins where the first does.
            if let first = headingsAt[phrase.number]?.last, first.place == phrase.place, first.wordsBefore < heading.wordsBefore { continue }
            headingsAt[phrase.number, default: []].append(heading)
        }

        let starts = Set(headingsAt.keys).union(phrases.isEmpty ? [] : [0]).sortedStably()
        let clips = clipsHearingPauses(of: phrases)
        var lastStartInFile: [String: TimeInterval] = [:]
        var places: [(chapter: Int, clip: Int)] = []
        var openings: [Int: Place] = [:]
        let sections = zip(starts, starts.dropFirst() + [phrases.count]).enumerated().compactMap { number, span -> AudioSegment? in
            let (start, end) = span
            let headings = headingsAt[start] ?? []
            // The headings the section's own lies under, found from the
            // last one back: each is at a higher level than the one after it.
            var opening: [Heading] = []
            for heading in headings.reversed() where heading.level < opening.first?.level ?? .max {
                opening.insert(heading, at: 0)
            }
            openings[number] = opening.first?.place
            let own = opening.popLast()
            var section = AudioSegment(
                title: own?.title ?? bookTitle,
                clips: DAISYAudioConverter
                    .joiningContinuousClips(Array(clips[start..<end]), overlappingUpTo: longestOverlap, placing: { _, clip in
                        places.append((number, clip))
                    })
                    .map { AudioClip(file: $0.audioPath, startTime: $0.startTime, endTime: $0.endTime) },
                level: own?.level ?? AudioSegment.headingLevels.lowerBound,
                headingsBefore: opening.map { AudioSectionHeading(title: $0.title, level: $0.level) }
            )
            let first = clips[start]
            section?.goesBack = first.startTime < lastStartInFile[first.audioPath, default: 0]
            lastStartInFile[first.audioPath] = first.startTime
            return section
        }
        return (sections, places, openings)
    }

    // MARK: Audio

    /// Copies every audio file the narration plays from the EPUB at `url`
    /// into `directory`, and returns the name each was given there, by its
    /// path in the book: its own, or a numbered one when another file had it.
    /// - Throws: `ArchiveBudgetError` when the book is larger than an import
    ///   unpacks or the disk has room for, `EPUBParserError.damagedFile` for
    ///   a file that can't be unpacked, and the error writing threw.
    package func copyAudio(ofBookAt url: URL, to directory: URL) throws -> [String: String] {
        let provider = ArchiveFileProvider(archive: try EPUBParser.openArchive(at: url), holdingToDeclaredSizes: true)
        try ArchiveBudget().admit(provider.inspection, extractingInto: directory)
        var names: [String: String] = [:]
        var usedNames: Set<String> = []
        do {
            // Unlike a DAISY book's (`DAISYAudioConverter`), a missing track
            // stops the copy at once: no file of its name is looked for in
            // another folder, and the book has its text to fall back on.
            for path in phrases.lazy.map(\.clip.audioPath) where names[path] == nil {
                let name = DAISYAudioConverter.uniqueAudioFileName(
                    for: (path as NSString).lastPathComponent, usedFileNames: usedNames
                )
                usedNames.insert(name.lowercased())
                names[path] = name
                try provider.copyFile(at: path, to: directory.appendingPathComponent(name))
            }
        } catch DAISYParserError.malformedXML(let file, let reason) {
            // The provider names damage as a DAISY book's.
            throw EPUBParserError.damagedFile(file: file, reason: reason)
        }
        return names
    }
}

// MARK: - Errors

/// Why a book's narration isn't used, besides the damage an
/// `EPUBParserError` tells of.
package enum EPUBNarrationError: LocalizedError, LogDescribing, Equatable, SelfDescribingCase {
    /// The package document or an overlay, the book's file `file`, names
    /// `reference`, a file outside the book.
    case referenceOutsideBook(reference: String, file: String)

    package var errorDescription: String? {
        switch self {
        case let .referenceOutsideBook(reference, file):
            // Translators: EPUB narration error. %1$@: file path inside book. %2$@: external reference as written.
            return InterfaceText.line("epubNarrationError.referenceOutsideBook", "The file “\(file)” in this EPUB book refers to “\(reference)”, outside the book.")
        }
    }

    /// The error in English for the debug log, which stays English whatever
    /// language the interface speaks (FR34).
    package var logDescription: String {
        switch self {
        case let .referenceOutsideBook(reference, file):
            return "The file “\(file)” in this EPUB book refers to “\(reference)”, outside the book." // l10n: no (debug log)
        }
    }
}

/// The text Swift's reflection printed for each case, which the libraries'
/// own build no longer holds the metadata for (`SelfDescribingCase`).
extension EPUBNarrationError {
    package var description: String {
        switch self {
        case let .referenceOutsideBook(reference, file):
            return "referenceOutsideBook(reference: \(String(reflecting: reference)), file: \(String(reflecting: file)))"  // l10n: no (log text)
        }
    }
}
