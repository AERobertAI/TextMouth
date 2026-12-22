import Foundation

// MARK: - Reading a File

/// Reads a TTML file (.ttml) as timed text (FMT37): the W3C's Timed Text
/// Markup Language, with its profiles, such as IMSC, which streaming services
/// use, and its first name, DFXP.
///
///     <p begin="00:00:01" end="2.5s" ttm:agent="ana">First tone.</p>
///
/// Each paragraph is a cue, from the first moment any of its words is shown
/// to the last, and an agent named in the file's head is its voice, as a
/// WebVTT cue's is. A ruby annotation, which repeats a word in small print,
/// is left out, as an OpenDocument file's is.
///
/// A song's lyrics, as Apple's Video and Audio Asset Guide describes them,
/// write their times otherwise than the W3C (`TTMLClock.countsFromStart`), and
/// are read too. So are the transcripts Apple Podcasts makes, with the same
/// times: they mark each word, with no space before the next, and each
/// sentence, which is then a cue of its own.
///
/// The file is third-party data: it is never trusted, and the reader never
/// logs (its callers do, without the file's words).
package enum TTMLReader {
    /// The paragraphs of the TTML file whose bytes are `data`, as cues, with
    /// the count of those that could not be used (`TimedTextDocument`): one
    /// that nothing times, and one whose times do not read.
    /// - Parameters:
    ///   - maximumCues: the most cues the file may hold.
    ///   - maximumTextBytes: the most bytes of text they may hold together.
    ///   - keepingLines: whether a cue keeps its line breaks, and all of its
    ///     text, for a book.
    /// - Throws: `TimedTextError.notTimedText(.ttml)` when the file is no
    ///   TTML, or is damaged; `.noCues(.ttml)` when it times no text; and
    ///   `.tooManyCues` or `.tooLarge` as `TimedTextCueList.add(_:)` does.
    package static func read(
        _ data: Data, maximumCues: Int = TimedTextLimits.maximumCues,
        maximumTextBytes: Int = TimedTextLimits.maximumTextBytes, keepingLines: Bool = false
    ) throws -> TimedTextDocument {
        let document = TTMLDocument(
            data: data, cues: TimedTextCueList(format: .ttml, maximumCues: maximumCues, maximumTextBytes: maximumTextBytes),
            keepingLines: keepingLines
        )
        try document.read()
        return try document.cues.document()
    }

    /// The title the head of the TTML file `data` gives, and the language its
    /// root names; nil for each it does not give. Nothing after the head is
    /// read, and damage in it leaves what came before.
    package static func header(of data: Data) -> (title: String?, language: String?) {
        let document = TTMLDocument(
            data: data, cues: TimedTextCueList(format: .ttml, maximumCues: 0), keepingLines: false, readsHeadOnly: true
        )
        try? document.read()
        return (document.title, document.language)
    }
}

// MARK: - The Document

/// The reader of a TTML document's XML, which its base refuses when it is
/// damaged, nests too deeply, or declares a document type.
private final class TTMLDocument: OfficeXMLReader {
    /// The prefix each of TTML's namespaces is read as, and that of Apple
    /// Podcasts. The two of 2006 are those of the drafts that named the format
    /// DFXP, whose files are still about.
    private static let usualPrefixes: [String: String] = {
        var prefixes = ["http://podcasts.apple.com/transcript-ttml-internal": "podcasts"]
        for root in ["http://www.w3.org/ns/ttml", "http://www.w3.org/2006/10/ttaf1", "http://www.w3.org/2006/04/ttaf1"] {
            prefixes[root] = "tt"
            for (part, prefix) in ["metadata": "ttm", "parameter": "ttp", "styling": "tts", "style": "tts"] {
                prefixes[root + "#" + part] = prefix
            }
        }
        return prefixes
    }()

    /// The cues read.
    private(set) var cues: TimedTextCueList
    /// The document's title, as its head gives it.
    private(set) var title: String?
    /// The language its root names.
    private(set) var language: String?

    /// Whether the reading ends with the head.
    private let readsHeadOnly: Bool
    /// Whether a cue keeps its line breaks and all of its text.
    private let keepingLines: Bool

    /// What the file's times count.
    private var clock = TTMLClock([:])
    /// The name of each agent, by its ID.
    private var agentNames: [String: String] = [:]
    /// The IDs of the styles that make text a ruby annotation.
    private var rubyStyles: Set<String> = []
    /// The ID of the agent being defined.
    private var agent = ""
    /// Whether the name being read is an agent's full one.
    private var isFullName = false
    /// The text of the title or name being read; nil outside both.
    private var headText: String?

    /// The elements of the body that are open, the outermost first.
    private var open: [Element] = []
    /// The paragraph being read.
    private var paragraph: Paragraph?

    /// Prepares to read `data` into `cues`, an empty list, as
    /// `TTMLReader.read(_:maximumCues:maximumTextBytes:keepingLines:)` or
    /// `header(of:)` asks.
    init(data: Data, cues: TimedTextCueList, keepingLines: Bool, readsHeadOnly: Bool = false) {
        self.cues = cues
        self.keepingLines = keepingLines
        self.readsHeadOnly = readsHeadOnly
        super.init(
            data: data, file: "transcript.ttml", unreadable: TimedTextError.notTimedText(.ttml),
            usualPrefixes: Self.usualPrefixes
        )
    }

    override func startElement(_ name: String, attributes: [String: String]) {
        if depth == 1 {
            guard name == "tt:tt" else { return fail(unreadable) }
            clock = TTMLClock(attributes)
            // "" says that the language is not known.
            language = attributes["xml:lang"].flatMap { $0.isEmpty ? nil : $0 }
        } else if open.isEmpty, name != "tt:body" {
            startHeadElement(name, attributes: attributes)
        } else {
            startBodyElement(name, attributes: attributes)
        }
    }

    override func endElement(_ name: String) {
        if open.isEmpty { endHeadElement(name) } else { endBodyElement() }
    }

    override func characters(_ text: String) {
        headText?.append(text)
        guard paragraph != nil, let element = open.last else { return }
        if !text.allSatisfy(\.isWhitespace) {
            paragraph?.addWords(of: element)
            open[open.count - 1].hold(until: element.words.end)
        }
        paragraph?.text.append(decoded: text)
        // The names put in a paragraph can make it far longer than it is in
        // the file.
        do { try cues.checkRoom(for: paragraph?.text.byteCount ?? 0) } catch { fail(error) }
    }

    // MARK: The Head

    /// Reads the start of an element of the head: an agent, a name of it, the
    /// title, or a style.
    private func startHeadElement(_ name: String, attributes: [String: String]) {
        switch name {
        case "ttm:agent":
            agent = attributes["xml:id"] ?? ""
        case "ttm:name", "ttm:title":
            headText = ""
            isFullName = attributes["type"] == "full"
        case "tt:style":
            if isRubyAnnotation(attributes), let id = attributes["xml:id"] { rubyStyles.insert(id) }
        case "tt:layout":
            // A region's title is not the document's.
            skipSubtree()
        default:
            break
        }
    }

    /// Reads the end of an element of the head. An agent goes by its full
    /// name, or else by the first given.
    private func endHeadElement(_ name: String) {
        guard name == "ttm:name" || name == "ttm:title", let text = headText else { return }
        headText = nil
        if name == "ttm:title" {
            title = title ?? TimedTextCue.plainText(text)
        } else if isFullName || agentNames[agent] == nil {
            agentNames[agent] = Self.voiceName(text)
        }
    }

    /// `raw` as a speaker's name (`TimedTextCue.voiceName(_:)`), or "", which
    /// is nobody, when it takes over 20 bytes for each character a name may
    /// have, twice what the letters of a Hindi name take with their signs. A
    /// character can hold any number of accents, and a file writes a name
    /// once to put it before any number of its paragraphs.
    private static func voiceName(_ raw: String) -> String {
        let name = TimedTextCue.voiceName(raw)
        return name.utf8.count <= 20 * TimedTextLimits.maximumVoiceNameCharacters ? name : ""
    }

    /// Whether an element with `attributes`, or text in a style with them, is
    /// a ruby annotation, by its own word or by that of a style it names.
    private func isRubyAnnotation(_ attributes: [String: String]) -> Bool {
        if let ruby = attributes["tts:ruby"] { return ["text", "textContainer", "delimiter"].contains(ruby) }
        return attributes["style"]?.split(separator: " ").contains { rubyStyles.contains(String($0)) } == true
    }

    // MARK: The Body

    /// An element of the body that is open.
    private struct Element {
        /// When it begins, in milliseconds; nil when that cannot be told, and
        /// when it never does, being over by then.
        var begin: Int? = 0
        /// When it ends; `TimedTextCueList.openEnd` when nothing says.
        var end = TimedTextCueList.openEnd
        /// Whether it says so itself, not only an element around it.
        var givesEnd = false
        /// When the last of the words and elements in it is over; nil while it
        /// holds none.
        private(set) var lastEnd: Int?
        /// Whether it, an element around it, or what comes before it in a
        /// sequence gives a time.
        var isTimed = false
        /// The time its children's times count from: its own beginning and,
        /// when they play one after another, the end of the last one read.
        var origin: Int? = 0
        /// Whether its children play one after another, not together.
        var isSequence = false
        /// Whether Apple Podcasts marked it as a sentence.
        var isSentence = false
        /// The name of whoever speaks in it; "" for nobody.
        var voice = ""

        /// When words that stand right in it are shown: as long as it is, or
        /// for no time, after what comes before them, when its children play
        /// one after another (TTML2, 12.4).
        var words: (begin: Int?, end: Int) { isSequence ? (origin, origin ?? end) : (begin, end) }

        /// When it is over: at the end it gives, or else with the last thing
        /// in it, and at once when it holds nothing. `openEnd` when that
        /// cannot be told.
        var isOver: Int {
            guard let begin else { return TimedTextCueList.openEnd }
            return givesEnd ? end : lastEnd ?? begin
        }

        /// An element in this one, holding nothing yet and with no time of its
        /// own.
        func child() -> Element {
            var child = self
            (child.begin, child.givesEnd, child.lastEnd) = (nil, false, nil)
            return child
        }

        /// Notes that something in it is over at `end`.
        mutating func hold(until end: Int) {
            lastEnd = max(lastEnd ?? 0, end)
        }
    }

    /// A paragraph as it is read.
    private struct Paragraph {
        /// How deep it lies.
        let depth: Int
        /// Its text.
        var text = CueTextBuilder()
        /// The first moment a word of it is shown.
        private(set) var begin = Int.max
        /// The last.
        private(set) var end = 0
        /// Whether some of its words have no time, or none that reads.
        private(set) var isUntimed = false

        /// Notes that words stand in `element`: when they are shown, and who
        /// says them.
        mutating func addWords(of element: Element) {
            let words = element.words
            if element.isTimed, let start = words.begin {
                (begin, end) = (min(begin, start), max(end, words.end))
            } else {
                isUntimed = true
            }
            text.speak(element.voice)
        }
    }

    /// Reads the start of an element of the body. One that is not text (an
    /// image, an animation, metadata, another format's) is skipped whole.
    private func startBodyElement(_ name: String, attributes: [String: String]) {
        if name == "tt:br" { paragraph?.text.breakLine() }
        guard ["tt:body", "tt:div", "tt:p", "tt:span"].contains(name), !isRubyAnnotation(attributes) else {
            return skipSubtree()
        }
        if readsHeadOnly { return finishEarly() }
        open.append(element(attributes))
        if name == "tt:p", paragraph == nil { paragraph = Paragraph(depth: depth) }
        if attributes["podcasts:unit"] == "word" { paragraph?.text.append(decoded: " ") }
    }

    /// The element with `attributes`, timed within the one it stands in: its
    /// times count from that one's beginning, or from the end of the element
    /// before it, and it is over when that one is.
    private func element(_ attributes: [String: String]) -> Element {
        var element = open.last?.child() ?? Element()
        let given = attributes.filter { ["begin", "end", "dur"].contains($0.key) }
        let times = given.compactMapValues { clock.milliseconds($0) }
        element.isTimed = element.isTimed || !given.isEmpty
        if let origin = element.origin, times.count == given.count {
            let zero = clock.countsFromStart ? 0 : origin
            let begin = times["begin"].map { zero + $0 } ?? origin
            let latest = TimedTextLimits.maximumCueMilliseconds
            // The soonest of the ends counts.
            let ends = [times["end"].map { zero + $0 }, times["dur"].map { begin + $0 }].compactMap { $0 }
            element.end = ends.reduce(element.end) { min($0, $1, latest) }
            element.givesEnd = !ends.isEmpty
            if begin <= min(element.end, latest) { element.begin = begin }
        }
        element.origin = element.begin
        element.isSequence = attributes["timeContainer"] == "seq"
        element.isSentence = attributes["podcasts:unit"] == "sentence"
        if let agents = attributes["ttm:agent"] { element.voice = voice(ofAgents: agents) }
        return element
    }

    /// Reads the end of the element open last, and of the cue when it is a
    /// paragraph or a sentence. An element that nothing ends leaves no time
    /// for those after it in a sequence.
    private func endBodyElement() {
        let closed = open.removeLast()
        if let parent = open.indices.last {
            open[parent].hold(until: closed.isOver)
            if open[parent].isSequence {
                open[parent].origin = closed.isOver == TimedTextCueList.openEnd ? nil : closed.isOver
                open[parent].isTimed = closed.isTimed || closed.isOver != closed.begin
            }
        }
        let endsParagraph = paragraph?.depth == depth
        if endsParagraph || closed.isSentence { finishCue() }
        if endsParagraph { paragraph = nil }
    }

    /// Keeps the text of the paragraph read since it began, or since its last
    /// sentence, as a cue.
    private func finishCue() {
        guard var ended = paragraph else { return }
        paragraph = Paragraph(depth: ended.depth)
        let (text, voice, lastVoice, wasCut) = ended.text.finished(keepingLines: keepingLines)
        // White space alone is no cue.
        guard !text.isEmpty else { return }
        guard !ended.isUntimed else { return cues.passOver() }
        do {
            try cues.add(TimedTextCue(
                startMilliseconds: ended.begin, endMilliseconds: ended.end,
                text: text, voice: voice, lastVoice: lastVoice, isCutShort: wasCut
            ))
        } catch {
            fail(error)
        }
    }

    /// The names of the agents whose IDs `ids` lists, as one speaker's. A few
    /// say who speaks; the rest of a longer list are left out.
    private func voice(ofAgents ids: String) -> String {
        let names = ids.split(maxSplits: 8, whereSeparator: \.isWhitespace).prefix(8).compactMap { agentNames[String($0)] }
        return Self.voiceName(names.joined(separator: ", "))
    }
}

// MARK: - Times

/// What the times of a TTML file count, as the parameters on its root say, and
/// the time each stands for.
private struct TTMLClock {
    /// How many frames a second of the file's times counts.
    private let frameRate: Double
    /// How many frames are shown in a second: 29.97 where 30 are counted, in
    /// the video of North America and Japan.
    private let shownFrameRate: Double
    /// How many parts of a frame a sub-frame's number counts.
    private let subFrameRate: Double
    /// How many ticks a second has.
    private let tickRate: Double
    /// Whether clock times are the labels of a video's frames (SMPTE time),
    /// which run slow of the clock where fewer are shown than counted.
    private let countsLabels: Bool
    /// Whether two labels are left out each minute but the tenth, to make up
    /// for that.
    private let dropsLabels: Bool
    /// Whether every time counts from the start of the audio, wherever it
    /// stands, as in Apple's lyric files. The first time of a form only those
    /// have says so: minutes and seconds without hours (`01:02.5`), or
    /// seconds without a unit (`62.5`).
    private(set) var countsFromStart = false

    /// Reads the parameters among `attributes`, those of the document's root.
    /// One that is missing, or no number above 0, has the default TTML gives.
    init(_ attributes: [String: String]) {
        /// The numbers of the parameter `name`, a rate or a fraction's two.
        func numbers(_ name: String) -> [Double] {
            (attributes["ttp:" + name] ?? "").split { " :".contains($0) }.compactMap { Self.number($0) }.filter { $0 > 0 }
        }
        let rate = numbers("frameRate").first
        let multiplier = numbers("frameRateMultiplier")
        frameRate = rate ?? 30
        shownFrameRate = frameRate * (multiplier.first ?? 1) / (multiplier.dropFirst().first ?? 1)
        subFrameRate = numbers("subFrameRate").first ?? 1
        tickRate = numbers("tickRate").first ?? (rate == nil ? 1 : shownFrameRate * subFrameRate)
        countsLabels = attributes["ttp:timeBase"] == "smpte"
        dropsLabels = attributes["ttp:dropMode"] == "dropNTSC"
    }

    /// The milliseconds the time `text` stands for: a clock time, `00:01:02.5`
    /// or `00:01:02:12`, whose last field counts frames; an offset, a number
    /// and its unit: `62.5s`, `1500ms`, `48f`, `90000t`; or a lyric file's,
    /// `01:02.5` or `62.5`. Nil for anything else, and for a time past the
    /// latest a cue may have.
    mutating func milliseconds(_ text: String) -> Int? {
        let fields = text.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false)
        let lyricTime = fields.count == 2
            ? TimedTextTimestamp.milliseconds(text[...]).map { Double($0) / 1_000 } : Self.number(text[...])
        guard let seconds = lyricTime ?? (fields.count == 1 ? offsetTime(text) : clockTime(fields)),
              seconds * 1_000 <= Double(TimedTextLimits.maximumCueMilliseconds) else { return nil }
        if lyricTime != nil { countsFromStart = true }
        return Transcript.milliseconds(seconds)
    }

    /// The seconds of the clock time whose fields are `fields`: hours,
    /// minutes, seconds, and maybe frames, with their sub-frames after a ".".
    private func clockTime(_ fields: [Substring]) -> Double? {
        guard (3...4).contains(fields.count),
              let whole = TimedTextTimestamp.milliseconds(fields.prefix(3).joined(separator: ":")[...]) else { return nil }
        var frames = 0.0
        if let field = fields.dropFirst(3).first {
            let point = field.firstIndex(of: ".") ?? field.endIndex
            let parts = field[point...].dropFirst()
            guard let count = Self.number(field[..<point]),
                  let partCount = parts.isEmpty ? 0 : Self.number(parts) else { return nil }
            frames = count + partCount / subFrameRate
        }
        guard countsLabels else { return Double(whole) / 1_000 + frames / shownFrameRate }
        let minutes = whole / 60_000
        let dropped = dropsLabels ? 2 * (minutes - minutes / 10) : 0
        return (Double(whole) / 1_000 * frameRate + frames - Double(dropped)) / shownFrameRate
    }

    /// The seconds of the offset `text`.
    private func offsetTime(_ text: String) -> Double? {
        let unit = text.drop { $0.isNumber || $0 == "." }
        guard let count = Self.number(text[..<unit.startIndex]) else { return nil }
        switch unit {
        case "h": return count * 3_600
        case "m": return count * 60
        case "s": return count
        case "ms": return count / 1_000
        case "f": return count / shownFrameRate
        case "t": return count / tickRate
        default: return nil
        }
    }

    /// `text` as a number, when it is ASCII digits with at most one "." among
    /// them: no sign, no exponent.
    private static func number(_ text: Substring) -> Double? {
        guard text.utf8.allSatisfy({ TimedTextMarkup.Byte.isDigit($0) || $0 == TimedTextMarkup.Byte.period }) else { return nil }
        return Double(text)
    }
}
