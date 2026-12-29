import Foundation

/// One stretch of one audio file, the unit a segmented audiobook's
/// sections are made of. A DAISY book's synchronization files list one per
/// phrase; the DAISY converter joins the phrases that follow one another in
/// a file, so a clip is usually all that a section plays of that file.
package struct AudioClip: Hashable, Sendable {
    /// The audio file's path, relative to the book's audio folder.
    package var file: String
    /// Where the clip starts in its file, in seconds.
    package var startTime: Double
    /// Where the clip ends in its file, in seconds; 0 plays to the end of
    /// the file.
    package var endTime: Double
    /// The editor cut the entire clip. Equal times alone cannot say
    /// this since zero at the start of a file means play the whole file.
    package var empty: Bool? = nil

    /// This clip, cut away, in a file that lasts `duration`. A cut up to
    /// the end leaves its join there, and times summed over several edits
    /// can miss the length by a last bit.
    package func joined(within duration: Double) -> AudioClip {
        var clip = self
        clip.startTime = min(startTime, duration)
        clip.endTime = clip.startTime
        return clip
    }
}

/// A section of a segmented audiobook, such as a DAISY book's heading: its
/// title and the clips it plays, one after another. Most sections play one
/// stretch of one file. A section whose narration continues into other
/// files, or skips from place to place within one, plays several clips.
///
/// `file`, `startTime`, and `endTime` describe the first clip, as they
/// described a section's only clip before a section could hold several,
/// so code and manifests that know one clip per section keep working.
package struct AudioSegment: Hashable, Sendable {
    /// The section's title, which its heading shows.
    package var title: String
    /// The clips the section plays, in order. Never empty: every way of
    /// making a section gives it at least one clip, and none removes one.
    package private(set) var clips: [AudioClip]
    /// The level of the section's heading, from 1 to 6, as the heading
    /// levels of a text book run: a DAISY 2.02 book's `h1` to `h6`, or a
    /// DAISY 3 book's depth in its navigation. 1 for every section made
    /// without a level, which includes every section imported before
    /// sections had one.
    package private(set) var level: Int = AudioSegment.headingLevels.lowerBound
    /// The audio that speaks the section's name, when the book has it: its
    /// navigation label's audio, where a DAISY 3 book gives one, or else
    /// the narrator's first phrase at its heading. Kept so that the name
    /// can be heard again later, without the DAISY files; nothing plays or
    /// reads it yet.
    package var nameClip: AudioClip?
    /// The name the book itself gave the section, kept when the import
    /// replaced it with the name heard in the audio (`title`): what a later
    /// step puts back to use the book's own names (FMT63). Nil for a section
    /// whose title is the book's, which is every section but those the import
    /// named from their audio, and every section imported before it could.
    package var bookTitle: String?
    /// The name heard in the audio that replaced `bookTitle`, so that a name
    /// typed over it in manifest.json is told apart and left alone (FMT63,
    /// D3). Nil where nothing was heard, and for a book named before it was kept.
    package var heardTitle: String?
    /// The headings that begin where the section begins, before its own, in
    /// the book's order: a part's heading whose first chapter starts at the
    /// part's very start, so that the part has no audio of its own. Empty
    /// for most sections, and for every section imported before sections
    /// kept them.
    package var headingsBefore: [AudioSectionHeading] = []
    /// Whether the book itself plays this section where it stands, though it
    /// starts earlier in its file than the section before it there, as an
    /// EPUB's overlays may. Without the mark, such a section is refused, as
    /// navigation made for another recording
    /// (`AudioParseError.sectionStartsBeforeEarlierSection`).
    package var goesBack = false
    /// The printed pages that begin in this section. A clip and a time in
    /// its file survive track renaming and let an open-ended earlier clip
    /// take its measured length before the reader counts tenths (PG14).
    package var pages: [Page] = []

    /// A DAISY page as the manifest keeps it. A repeated stretch of the
    /// same file can occur at different places, so keep the clip's index.
    package struct Page: Codable, Hashable, Sendable {
        package var label: String
        package var clipIndex: Int
        package var startTime: TimeInterval
    }

    /// The levels a heading may have: those HTML and Markdown define, which
    /// the book's content index accepts (`BookContentIndex.headingLevels`).
    package static let headingLevels = BookContentIndex.headingLevels

    /// `level` brought within `headingLevels`: a DAISY book may nest its
    /// navigation deeper than six levels, and a manifest edited by hand may
    /// hold any number.
    package static func clampedLevel(_ level: Int) -> Int {
        min(max(level, headingLevels.lowerBound), headingLevels.upperBound)
    }

    /// A section that plays one clip: `file` from `startTime` to `endTime`
    /// seconds, where an end of 0 plays to the end of the file.
    package init(title: String, file: String, startTime: Double, endTime: Double) {
        self.title = title
        clips = [AudioClip(file: file, startTime: startTime, endTime: endTime)]
    }

    /// A section that plays `clips` in order, or nil when there are none:
    /// even an emptied section keeps its clips. `level` (brought within
    /// `headingLevels`) and `nameClip` are the heading's level and the
    /// clip that speaks its name, and `headingsBefore` the headings that
    /// begin with it, where the book gives them.
    package init?(
        title: String,
        clips: [AudioClip],
        level: Int = AudioSegment.headingLevels.lowerBound,
        nameClip: AudioClip? = nil,
        headingsBefore: [AudioSectionHeading] = []
    ) {
        guard !clips.isEmpty else { return nil }
        self.title = title
        self.clips = clips
        self.level = Self.clampedLevel(level)
        self.nameClip = nameClip
        self.headingsBefore = headingsBefore
    }

    /// The first clip's audio file, relative to the book's audio folder.
    package var file: String { clips[0].file }

    /// Where the first clip starts in its file, in seconds.
    package var startTime: Double { clips[0].startTime }

    /// Where the first clip ends in its file, in seconds; 0 plays to the
    /// end of the file.
    package var endTime: Double { clips[0].endTime }

    /// This section with each clip replaced by what `transform` makes of
    /// it, in the same order. Even an empty clip keeps its position.
    package func mappingClips(_ transform: (AudioClip) throws -> AudioClip) rethrows -> AudioSegment {
        var mapped = self
        mapped.clips = try clips.map(transform)
        return mapped
    }

    /// Count the time the listener actually hears before a page, using the
    /// clips after their ends have been fitted to their files. For each
    /// clip, remember its start once, even when thousands of pages share it.
    package func pageBreaks(characterCount: Int, duration: TimeInterval, limit: Int) -> [PageBreak] {
        guard !pages.isEmpty, limit > 0, characterCount > 0 else { return [] }
        var elapsed: TimeInterval = 0
        let starts = clips.map { clip in
            defer { elapsed += clip.endTime - clip.startTime }
            return elapsed
        }
        var breaks: [PageBreak] = []
        for page in pages {
            guard clips.indices.contains(page.clipIndex), PageBreak.isAudioPageLabel(page.label) else { continue }
            let clip = clips[page.clipIndex]
            // An empty clip has only its join, and its pages stand there.
            let collapsed = clip.empty == true
            guard collapsed || page.startTime >= clip.startTime && (clip.endTime == 0 || page.startTime < clip.endTime)
            else { continue }
            let time = starts[page.clipIndex] + (collapsed ? 0 : page.startTime - clip.startTime)
            // A page just inside a closed clip passed the file-time
            // check above. Adding earlier clips can round it up to the
            // chapter's end. Keep it at the last reachable position.
            let roundedToEnd = clip.endTime > 0 && time == duration
            guard time >= 0, collapsed || roundedToEnd || time < duration,
                  time < AudioBookParser.time(forCharacterOffset: BookContentIndex.maximumCharacterCount)
            else { continue }
            // Compensate for floating-point subtraction at an exact tenth.
            // A final partial tenth belongs to the last reachable position.
            let offset = min(characterCount - 1, AudioBookParser.characterOffset(forTime: time + 1e-9))
            breaks.append(PageBreak(label: page.label, characterOffset: offset))
            if breaks.count == limit { break }
        }
        return breaks
    }
}

/// A heading that begins where a section of a segmented audiobook begins,
/// before the section's own heading (`AudioSegment.headingsBefore`): a
/// part's heading whose first chapter starts at the part's very start, as a
/// DAISY book's navigation can point both at one place. The part then has
/// no audio of its own, so its heading opens its first chapter's section,
/// as a group heading of a manifest's tracks opens its first track.
package struct AudioSectionHeading: Hashable, Sendable {
    /// The heading's title.
    package var title: String
    /// The heading's level, from 1 to 6, as a section's (`AudioSegment.level`).
    package private(set) var level: Int
    /// The audio that speaks the heading's name, when the book has it: its
    /// navigation label's audio. Kept, as a section's `nameClip` is, so the
    /// name can be heard again later; nothing plays or reads it yet.
    package var nameClip: AudioClip?

    /// A heading titled `title` at `level` (brought within
    /// `AudioSegment.headingLevels`), whose name `nameClip` speaks where
    /// the book gives one.
    package init(title: String, level: Int, nameClip: AudioClip? = nil) {
        self.title = title
        self.level = AudioSegment.clampedLevel(level)
        self.nameClip = nameClip
    }
}

// MARK: - Coding

extension AudioClip: Codable {
    /// The keys of a clip in manifest.json.
    private enum CodingKeys: String, CodingKey {
        case file, startTime, endTime, empty
    }

    /// The times as manifest.json holds them. A cut clip has its place under
    /// `empty`. Versions before 0.6.20 don't know that key: they refuse a
    /// book with a clip that ends where it starts, and play the whole file
    /// from zero to zero. So its times are the millisecond before the cut.
    package var stored: (startTime: Double, endTime: Double, empty: Double?) {
        guard empty == true else { return (startTime, endTime, nil) }
        let start = max(0, startTime - 0.001)
        return (start, start + 0.001, startTime)
    }

    /// Read a clip. Anything but a number under `empty` counts as absent.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        file = try container.decode(String.self, forKey: .file)
        startTime = try container.decode(Double.self, forKey: .startTime)
        endTime = try container.decode(Double.self, forKey: .endTime)
        if let join = try? container.decodeIfPresent(Double.self, forKey: .empty) {
            (startTime, endTime, empty) = (join, join, true)
        }
    }

    /// Write a clip that plays exactly as every version has.
    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(file, forKey: .file)
        try container.encode(stored.startTime, forKey: .startTime)
        try container.encode(stored.endTime, forKey: .endTime)
        try container.encodeIfPresent(stored.empty, forKey: .empty)
    }
}

extension AudioSegment: Codable {
    /// The keys of a section in manifest.json.
    private enum CodingKeys: String, CodingKey {
        case title, file, startTime, endTime, clips, level, nameClip, headingsBefore, bookTitle, heardTitle, goesBack, pages
    }

    /// Read a section as manifest.json stores it. `clips`, when present
    /// and not empty, lists every clip. Otherwise `file`, `startTime`, and
    /// `endTime` give the only one, as in every manifest written before a
    /// section could hold several clips. `level`, `nameClip`,
    /// `headingsBefore`, and `goesBack` are read only when they hold what they
    /// should, and as absent otherwise (level 1, no name clip, no heading
    /// before, not going back), so a
    /// manifest written before they existed, or with something else under
    /// those names, reads as it did then.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        if let listed = try container.decodeIfPresent([AudioClip].self, forKey: .clips), !listed.isEmpty {
            clips = listed
        } else {
            clips = [AudioClip(
                file: try container.decode(String.self, forKey: .file),
                startTime: try container.decode(Double.self, forKey: .startTime),
                endTime: try container.decode(Double.self, forKey: .endTime)
            )]
        }
        level = container.headingLevel(forKey: .level)
        nameClip = try? container.decodeIfPresent(AudioClip.self, forKey: .nameClip)
        headingsBefore = (try? container.decodeIfPresent([AudioSectionHeading].self, forKey: .headingsBefore)) ?? []
        bookTitle = try? container.decodeIfPresent(String.self, forKey: .bookTitle)
        heardTitle = try? container.decodeIfPresent(String.self, forKey: .heardTitle)
        goesBack = (try? container.decodeIfPresent(Bool.self, forKey: .goesBack)) ?? false
        pages = container.readableAudioPages(Page.self, forKey: .pages)
    }

    /// Write a section for manifest.json: its first clip as `file`,
    /// `startTime`, and `endTime`, where every manifest has kept a
    /// section's clip, and, for several clips or a cut-away clip, every clip
    /// under `clips`. A playable one-clip section is written exactly as it
    /// always was, and a reader that knows one clip per section still finds
    /// the first clip of every section. Likewise `level` is written only
    /// for a section deeper than level 1, and `nameClip`, `headingsBefore`,
    /// `bookTitle`, and `goesBack` only for a section that has them, so the
    /// manifest of a book without them is unchanged.
    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encode(file, forKey: .file)
        try container.encode(clips[0].stored.startTime, forKey: .startTime)
        try container.encode(clips[0].stored.endTime, forKey: .endTime)
        if clips.count > 1 || clips.first?.empty == true {
            try container.encode(clips, forKey: .clips)
        }
        try container.encodeHeadingLevel(level, forKey: .level)
        try container.encodeIfPresent(nameClip, forKey: .nameClip)
        if !headingsBefore.isEmpty {
            try container.encode(headingsBefore, forKey: .headingsBefore)
        }
        try container.encodeIfPresent(bookTitle, forKey: .bookTitle)
        try container.encodeIfPresent(heardTitle, forKey: .heardTitle)
        if goesBack {
            try container.encode(goesBack, forKey: .goesBack)
        }
        if !pages.isEmpty {
            try container.encode(pages, forKey: .pages)
        }
    }
}

extension AudioSectionHeading: Codable {
    /// The keys of a heading in manifest.json, the names a section gives
    /// the same values.
    private enum CodingKeys: String, CodingKey {
        case title, level, nameClip
    }

    /// Read a heading as manifest.json stores it: its `title`, which it
    /// must have, and its `level` and `nameClip`, read as a section's are.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        level = container.headingLevel(forKey: .level)
        nameClip = try? container.decodeIfPresent(AudioClip.self, forKey: .nameClip)
    }

    /// Write a heading for manifest.json as a section writes the same
    /// values: `level` only when deeper than level 1, and `nameClip` only
    /// when there is one.
    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(title, forKey: .title)
        try container.encodeHeadingLevel(level, forKey: .level)
        try container.encodeIfPresent(nameClip, forKey: .nameClip)
    }
}

extension KeyedDecodingContainer {
    /// Read page targets in a manifest or breaks in a saved chapter.
    /// Advance before decoding each entry so a bad page loses only
    /// itself and cannot trap the decoder at that entry.
    func readableAudioPages<Page: Decodable>(_ type: Page.Type, forKey key: Key) -> [Page] {
        guard var entries = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var pages: [Page] = []
        while !entries.isAtEnd, entries.currentIndex < MarkdownPageMarker.maximumPagesPerBook {
            guard let entry = try? entries.superDecoder() else { break }
            if let page = try? type.init(from: entry) { pages.append(page) }
        }
        return pages
    }
}

// MARK: - A Heading's Level in manifest.json

private extension KeyedDecodingContainer {
    /// The heading level stored under `key`, brought within
    /// `AudioSegment.headingLevels`, or 1 when it is absent or not a whole
    /// number, so a manifest written before levels, or edited by hand,
    /// still reads.
    func headingLevel(forKey key: Key) -> Int {
        AudioSegment.clampedLevel((try? decodeIfPresent(Int.self, forKey: key)) ?? AudioSegment.headingLevels.lowerBound)
    }
}

private extension KeyedEncodingContainer {
    /// Write `level` under `key` only when it is deeper than level 1, the
    /// level a reader takes for a missing one.
    mutating func encodeHeadingLevel(_ level: Int, forKey key: Key) throws {
        if level != AudioSegment.headingLevels.lowerBound {
            try encode(level, forKey: key)
        }
    }
}
