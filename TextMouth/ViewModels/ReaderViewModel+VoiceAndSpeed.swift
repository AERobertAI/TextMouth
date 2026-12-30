import SwiftUI
import AVFoundation
import TextMouthBase
import TextMouthParsers

// MARK: - Voice, Speed, Pitch, and Skip Sections

extension ReaderViewModel {

    // MARK: - Speed & Voice

    /// Words per minute added or removed by one text-book speed step.
    static let speechSpeedStep: Double = 25

    /// How far one step of a pitch slider moves a voice's pitch.
    static let speechPitchStep = SettingsPolicy.pitchStep

    /// Use the same step for keyboard commands, menus, and playback buttons.
    /// Audio multipliers and speech WPM are different units: audio books move
    /// by `AudioSpeed.coarseStep`, text books by `speechSpeedStep` WPM.
    func stepSpeed(forward: Bool) {
        let step = isAudioBook ? AudioSpeed.coarseStep : Self.speechSpeedStep
        adjustSpeed(delta: forward ? step : -step)
    }

    /// VoiceOver label for the playback bar's speed buttons, stating the
    /// exact step `stepSpeed(forward:)` applies in this book's unit.
    func speedStepButtonLabel(forward: Bool) -> String {
        if isAudioBook {
            return AudioSpeed.stepButtonLabel(increasing: forward, by: AudioSpeed.coarseStep)
        }
        return VoiceAndSpeedWording.speedStepLabel(forward: forward, wordsPerMinute: Int(Self.speechSpeedStep))
    }

    /// Adjust TTS speed by a delta (e.g. +25 or -25 WPM).
    /// For audio books, delegates to adjustAudioSpeed instead.
    func adjustSpeed(delta: Double) {
        if isAudioBook {
            adjustAudioSpeed(delta: delta)
            return
        }
        let newWPM = max(speechService.minimumWPM, min(speechService.wordsPerMinute + delta, speechService.maximumWPM))
        speechService.setSpeedRealtime(newWPM)
        let speed = speechService.wordsPerMinute
        keepPlaybackChoice(speed, as: \.speed, saying: VoiceAndSpeedWording.speedAnnouncement(wordsPerMinute: Int(speed)))
    }

    /// Set the pitch (multiplier 0.5-2.0) for this book, or for the place
    /// around it that keeps one (`keepPlaybackChoice(_:as:saying:)`).
    func adjustPitch(to newPitch: Double) {
        speechService.setPitchRealtime(newPitch)
        let pitch = speechService.pitchMultiplier
        keepPlaybackChoice(pitch, as: \.pitch, saying: VoiceAndSpeedWording.pitchAnnouncement(pitch))
    }

    /// Set the voice for this book, or for the place around it that keeps
    /// one, never the global voice. The next chapter, if already rendered
    /// ahead in the old voice, is rendered again in this one, and the voice
    /// is loaded ahead of Play.
    func setLocalVoice(_ voice: AVSpeechSynthesisVoice) {
        speechService.currentVoice = voice
        prepareCurrentVoice()
        keepPlaybackChoice(voice.identifier, as: \.voiceID, saying: VoiceAndSpeedWording.voiceChanged(to: voice.name))
    }

    /// Have the render queue load the voice speech uses now into the system
    /// synthesizer, ahead of Play: a session's first word otherwise waited
    /// 3 to 4.5 s while the voice loaded (PERF03). Each voice is loaded once
    /// per process, so asking again costs nothing. An audiobook speaks no
    /// chapters, so it loads nothing.
    func warmUpVoice() {
        guard !isAudioBook else { return }
        renderScheduler.warmUp(speechService.currentVoice)
    }

    /// Apply the voice, speed, and pitch set for this book, by the book itself
    /// or by a place around it (FR23), to the speech engine. Runs when the
    /// reader opens and again after global speech settings change, because
    /// both take priority over those. A voice
    /// that changed either way also brings the look-ahead up to date, and the
    /// voice in effect is loaded ahead of Play.
    ///
    /// Audio books store their playback multiplier in `localWPM`, so their
    /// saved speed must never reach the speech engine: 1.25 would clamp to
    /// the 50 WPM minimum and make "Where Am I?" speak at a crawl. Their
    /// `localPitch` is their audio's pitch (FR81), which must not reach it
    /// either: "Where Am I?" speaks in the voice's own pitch. A voice means
    /// the same thing for every format and is still applied.
    func applyLocalSpeechOverrides() {
        if !isAudioBook, let speed = playbackChoice(\.speed) {
            speechService.setSpeedRealtime(speed)
        }
        if !isAudioBook, let pitch = playbackChoice(\.pitch) {
            speechService.setPitchRealtime(pitch)
        }
        if let voice = chosenVoice {
            speechService.currentVoice = voice
        }
        prepareCurrentVoice()
    }

    /// Both ordinary chapters and a narrator's gaps use this language.
    var equationLanguage: String? { speechService.currentVoice.flatMap { InterfaceLanguage.carriedLanguage($0.language) } }

    /// Keep the next chapter in the effective voice, including one that
    /// arrived after the reader opened.
    /// When a new language changes the words of equations in this chapter,
    /// restart at the cursor, or wait for Resume if the listener paused.
    func prepareCurrentVoice() {
        let waiting = chapterSpeechCache.lookAheadSpeech?.inputs
        let needsLanguage = spokenEquations.present || waiting?.equations.isEmpty == false
        let language = needsLanguage ? equationLanguage : nil
        if spokenEquations.present, spokenEquations.language != language { speakChangedChapter() }
        // Speed and pitch are applied as the audio plays, so only a voice
        // other than the one the next chapter renders in makes the look-ahead
        // stale. Each speed or pitch step in Settings, which every playing
        // reader hears, leaves a look-ahead in the voice in effect alone
        // (PERF02). The global voice may have changed before this runs, so
        // the look-ahead's own voice is what is compared. A look-ahead whose
        // render still waits for the lead (`lookAheadWait`) has no voice yet.
        // It renders in the voice in effect when it falls due, but the words
        // for its equations already depend on the language.
        let stale = lookAheadWait != nil ? waiting?.equations.isEmpty == false && waiting?.language != language
            : lookAhead == nil || lookAhead?.signature.voiceIdentifier != speechService.currentVoice?.identifier
        if stale { refreshLookAhead() }
        warmUpVoice()
    }

    /// Persist all local voice settings (voice, speed, pitch) to library and bookInfo
    func saveLocalVoiceSettings() {
        libraryViewModel.updateLocalVoiceAndSpeed(
            bookID: book.id,
            voiceID: book.localVoiceID,
            wpm: book.localWPM,
            pitch: book.localPitch
        )
    }

    /// Gives the speech service the global speed, pitch, and voice for each
    /// of the three that neither this book nor a place around it sets. A text
    /// book only: an audiobook's speed is its player's (`audioSpeed`).
    private func applyGlobalSpeechSettingsWhereNoneIsChosen() {
        if playbackChoice(\.speed) == nil {
            speechService.setSpeedRealtime(settingsViewModel.wordsPerMinute)
        }
        if playbackChoice(\.pitch) == nil {
            speechService.setPitchRealtime(settingsViewModel.pitchMultiplier)
        }
        if chosenVoice == nil, let voice = settingsViewModel.selectedVoice {
            speechService.currentVoice = voice
        }
    }

    /// Applies the voice, speed, and pitch set for this book as they are now,
    /// and the global ones for those that are not, as a reader must when they
    /// change under it: the settings its record held, taken as the book
    /// opened (`takeNewerRecordedState(_:)`, risk 2), which may clear one the
    /// reader opened with, a place's (`followPlaybackPlaces(_:)`), and a
    /// Reset. An audiobook takes its speed and pitch as the reader takes them
    /// when it opens. Its voice can still read a gap in the narration.
    func applySpeechSettingsOfTheBook() {
        if isAudioBook {
            applyAudioSettingsOfTheBook()
            if let voice = chosenVoice ?? settingsViewModel.selectedVoice { speechService.currentVoice = voice }
            prepareCurrentVoice()
            return
        }
        applyGlobalSpeechSettingsWhereNoneIsChosen()
        applyLocalSpeechOverrides()
    }

    /// Gives an audiobook's reader and player the speed and pitch the book
    /// plays at (`audioSpeedInForce`, `audioPitchInForce`). It runs when the
    /// book's own settings or a place's change under
    /// the reader, on a Reset, and whenever the global settings change, so
    /// an open audiobook that follows the global speed takes a new one at
    /// once (a Save to Global Settings in another window, or an edit of
    /// config.json), as an open text book takes a new global speed; a book
    /// with a speed of its own keeps it, and the pitch likewise. Nothing is
    /// announced: whatever changed them says so. A text book has neither.
    func applyAudioSettingsOfTheBook() {
        guard isAudioBook else { return }
        let speed = audioSpeedInForce
        if speed != audioSpeed {
            audioSpeed = speed
            audioPlaybackService.setSpeed(speed)
        }
        let pitch = audioPitchInForce
        if pitch != audioPitch {
            audioPitch = pitch
            audioPlaybackService.setPitch(pitch)
        }
    }

    /// Speaks the chapter under way afresh, now that it says other words:
    /// from the cursor, or, paused, once it resumes.
    private func speakChangedChapter() {
        guard speechService.isActive else { return }
        if speechService.isPaused { restartPlaybackBackendOnNextResume = true }
        else { restartPlaybackAtCursor() }
    }

    // MARK: - Skip Sections

    /// The cuts in the current text, recomputed only when it or the choices
    /// change. An unmodified array of choices shares its storage across reads.
    var skippedSections: SkippedSections {
        let choices = book.skippedHeadings ?? []
        if let cached = cachedSkippedSections, cached.choices == choices { return cached.reach }
        let reach = SkippedSections(choices, in: content?.contentIndex)
        cachedSkippedSections = (choices, reach)
        return reach
    }

    /// What each row says, including lower headings when the list expands.
    /// Preserve any older ID that doesn't parse as a current heading.
    var skippedHeadingIDs: Set<String> {
        let ids = book.skippedHeadingIDs ?? []
        let resolved = skippedSections.headingIDs
        return ids.count == (book.skippedHeadings?.count ?? 0) ? resolved : resolved.union(ids)
    }

    /// Check whether a heading is marked as skipped
    func isHeadingSkipped(_ heading: Heading) -> Bool {
        skippedHeadingIDs.contains(heading.id)
    }

    /// Toggle the skip state for a heading section. A next chapter already
    /// rendered ahead is rendered again when the change alters what it says,
    /// or which chapter comes next.
    ///
    /// The chapter being spoken was prepared as it began, so for a section
    /// ahead in it speech starts afresh from the cursor: it once read the
    /// section VoiceOver had just called skipped. The section under way is
    /// read on, so that no place is lost.
    ///
    /// The skips are saved as the headings themselves (`SkippedHeading`,
    /// T06's branch B), each with the words at its start as the text reads
    /// now, by which a later text of the book can find it again, in the
    /// reader's copy of the book and in the library; their IDs, which the
    /// reader's filter matches, are written from them. Each is saved with
    /// what it takes out, too, which the time remaining leaves out (FU143).
    func toggleHeadingSkip(_ heading: Heading) {
        // A skipped heading is saved with its words (its label, and its ID),
        // which a protected book never lets into a record (FR41).
        guard !book.isPasswordProtected else {
            announceToVoiceOver(ProtectionWording.cannotSkipSections)
            return
        }
        let before = skippedSections
        let id = heading.id
        let owner = before.ownerByID[id] ?? id
        var choices = book.skippedHeadings ?? []
        var after: SkippedSections
        if let root = choices.first(where: { $0.id == owner }) {
            // A reread can have put another choice inside this one. Include
            // brings the whole section back, whichever row the listener used.
            choices.removeAll { $0.id == owner || before.ownerByID[$0.id] == owner }
            after = SkippedSections(choices, in: content?.contentIndex)
            announceToVoiceOver(VoiceAndSpeedWording.sectionIncluded(root.label))
        } else {
            let start = TextPlace(chapter: heading.chapterIndex, offset: heading.characterOffset)
            choices.append(SkippedHeading(heading, anchor: capturedAnchor(at: start), includesSubheadings: true))
            after = SkippedSections(choices, in: content?.contentIndex)
            after.dropChoicesCovered(by: id)
            announceToVoiceOver(VoiceAndSpeedWording.sectionSkipped(heading.text))
        }
        book.setSkippedHeadings(after.measured)
        cachedSkippedSections = (after.measured, after)
        libraryViewModel.updateSkippedHeadings(bookID: book.id, headings: after.measured)
        followSkipsAhead()

        // The choice may be behind the cursor, even in an earlier file.
        // Compare only what is still to start in the chapter already loaded.
        guard !isAudioBook, speechService.isActive,
              before.piecesAhead(of: cursorPlace) != after.piecesAhead(of: cursorPlace) else { return }
        finishingSkippedPiece = after.section(holding: cursorPlace).map { (cursorChapterPlay, $0) }
        speakChangedChapter()
    }

    /// Has what plays after this chapter follow the skips as they now are: a
    /// text book's audio rendered ahead, or an audiobook's file named ahead.
    func followSkipsAhead() {
        refreshLookAhead()
        nameFileAfterCurrentChapter()
    }

    /// Keeps what each skipped section takes out of the text now shown
    /// (`SkippedHeading.length`, FU143), in the library's row, whose time
    /// remaining goes by it, and in this reader's own copy of the book: as
    /// the text comes or is edited, and as another device's skips come. Each
    /// list is measured by itself, so neither replaces the other. A protected
    /// book's record says nothing of its text (FR41).
    func measureSkippedSections() {
        guard !book.isPasswordProtected, let index = content?.contentIndex else { return }
        // A trial copy tells whether there is anything to save.
        if var trial = libraryViewModel.bookByID(book.id), trial.measureSkippedSections(in: index) {
            libraryViewModel.updateBook(id: book.id) { _ = $0.measureSkippedSections(in: index) }
        }
        _ = book.measureSkippedSections(in: index)
    }
}

/// What a book skips in this edition (FU144). Only the choices are stored.
/// The reader and the exporter build the same ranges from the ordered index.
struct SkippedSections: Sendable {
    /// Includes the lower headings so the two lists and the pause rule agree.
    private(set) var headingIDs: Set<String>
    /// A covered row acts on the choice that covered it.
    private(set) var ownerByID: [String: String] = [:]
    /// One piece per heading, plus any opening carried from a previous file.
    /// Adjacent pieces stay separate so the listener can finish the one under way.
    private(set) var ranges: [Int: [Range<Int>]] = [:]
    /// The explicit choices with their lengths, in the order they were saved.
    private(set) var measured: [SkippedHeading]

    /// An older skip ends at any heading or file boundary. A new skip stays
    /// open until a peer or higher heading. Nothing inside can outlast it,
    /// so even after an edit puts skips inside one another we need no stack.
    init(_ skips: [SkippedHeading], in index: BookContentIndex?) {
        let ids = skips.map(\.id)
        headingIDs = Set(ids)
        measured = skips
        guard !skips.isEmpty, let index else { return }

        var choices: [String: Int] = [:], starts: Set<Int> = []
        for (i, id) in ids.enumerated() {
            // The first copy is the one SkippedHeading.inStep keeps on load.
            if choices[id] == nil { choices[id] = i }
            starts.insert(skips[i].chapterIndex)
            measured[i].forgetMeasure()
        }

        var parent: Int?
        for (chapter, entry) in index.chapters.enumerated() {
            guard parent != nil || starts.contains(chapter) else { continue }
            var owner = parent
            var start = 0
            let count = max(0, entry.characterCount)
            for stored in entry.headings {
                // Match the row from allHeadings. A persisted ID can be
                // stale even when the index's words and places are valid.
                let heading = Heading(level: stored.level, text: stored.text, chapterIndex: chapter,
                                      characterOffset: stored.characterOffset)
                let end = min(max(start, heading.characterOffset), count)
                if let owner { take(start..<end, in: chapter, for: owner) }
                start = end
                if let root = parent, heading.level <= skips[root].level { parent = nil }
                owner = parent ?? choices[heading.id]
                guard let owner else { continue }
                if skips[owner].includesSubheadings { parent = owner }
                headingIDs.insert(heading.id)
                ownerByID[heading.id] = ids[owner]
            }
            if let owner { take(start..<count, in: chapter, for: owner) }
        }
    }

    /// Charge this part of the chapter only to its outermost skip.
    private mutating func take(_ range: Range<Int>, in chapter: Int, for owner: Int) {
        guard !range.isEmpty else { return }
        ranges[chapter, default: []].append(range)
        measured[owner].take(range, in: chapter)
    }

    /// Only a fresh choice replaces the ones it covers. The pass already
    /// assigned all their words and rows to that choice.
    mutating func dropChoicesCovered(by id: String) {
        let owners = ownerByID
        measured.removeAll { $0.id != id && owners[$0.id] == id }
    }

    /// Parts beginning at or before the cursor have already started.
    func piecesAhead(of place: TextPlace) -> ArraySlice<Range<Int>> {
        (ranges[place.chapter] ?? []).drop { $0.lowerBound <= place.offset }
    }

    /// Look up a piece by its end. A page command may ask about thousands
    /// of successive pages in one chapter before it finds one to read.
    func section(holding place: TextPlace) -> Range<Int>? {
        guard let pieces = ranges[place.chapter] else { return nil }
        var low = 0, high = pieces.count
        while low < high {
            let middle = low + (high - low) / 2
            if pieces[middle].upperBound <= place.offset { low = middle + 1 }
            else { high = middle }
        }
        guard low < pieces.count, pieces[low].contains(place.offset) else { return nil }
        return pieces[low]
    }
}

/// Removes excluded heading ranges while preserving the source/filtered
/// offset relationship required by seeking and playback highlighting.
enum SkippedSectionFilter {
    /// Measure the same pieces that speech and navigation pass over.
    static func measured(_ skips: [SkippedHeading], in index: BookContentIndex) -> [SkippedHeading] {
        SkippedSections(skips, in: index).measured
    }

    /// The literal skips of a single chapter, without any other files.
    static func excludedRanges(
        textLength: Int,
        headings: [Heading],
        skippedIDs: Set<String>
    ) -> [Range<Int>] {
        guard !skippedIDs.isEmpty else { return [] }
        var ranges: [Range<Int>] = []
        let sorted = headings.sortedStably { $0.characterOffset < $1.characterOffset }
        for (i, heading) in sorted.enumerated() where skippedIDs.contains(heading.id) {
            let start = min(max(0, heading.characterOffset), textLength)
            let next = i + 1 < sorted.count ? sorted[i + 1].characterOffset : textLength
            let end = min(max(start, next), textLength)
            if start < end { ranges.append(start..<end) }
        }
        return ranges
    }

    /// Remove the literal skips of a single chapter and map the remaining words.
    static func apply(
        text: String,
        headings: [Heading],
        skippedIDs: Set<String>
    ) -> (text: String, offsetMap: OffsetMap) {
        let excludeRanges = excludedRanges(
            textLength: text.utf16Length,
            headings: headings,
            skippedIDs: skippedIDs
        )

        return removing(excludeRanges, from: text)
    }

    /// `text` without `ranges`, UTF-16 ranges of it, and the map between
    /// the two texts: what speech leaves out of a chapter, whether a
    /// skipped section or a picture's words the Pictures setting silences
    /// (`PictureLineFilter`). Ranges that do not overlap, as skipped
    /// sections never do, are each removed whole, in order; where two
    /// overlap, as a picture inside a skipped section does, the part
    /// already removed is not removed again.
    static func removing(_ ranges: [Range<Int>], from text: String) -> (text: String, offsetMap: OffsetMap) {
        guard !ranges.isEmpty else { return (text, .identity) }

        // An offset anywhere inside a deletion must lead to the first word
        // after it. Keeping both edges also lets a long list of subheadings
        // use the map's binary search when exporting each section.
        var result = ""
        var pos = 0
        var map = SpanReplacementMap()
        map.mapsWholeSpans = true
        let textLength = text.utf16Length

        for given in ranges.sortedStably(by: { $0.lowerBound < $1.lowerBound }) {
            // Only what lies after the text already removed, and inside the
            // text, is left to remove.
            let lower = min(max(given.lowerBound, pos), textLength)
            let upper = min(max(given.upperBound, lower), textLength)
            guard lower < upper else { continue }
            let range = lower..<upper
            if pos < range.lowerBound {
                let startIdx = text.index(atUTF16Offset: pos)
                let endIdx = text.index(atUTF16Offset: min(range.lowerBound, text.utf16Length))
                result += text[startIdx..<endIdx]
            }
            map.replace(sourceRange: range, withLength: 0)
            pos = range.upperBound
        }
        if pos < text.utf16Length {
            let startIdx = text.index(atUTF16Offset: pos)
            result += text[startIdx...]
        }
        return (result, map.points.isEmpty ? .identity : map.offsetMap)
    }
}

// MARK: - The Words

/// What VoiceOver hears, and the speed buttons are named, as the voice, the
/// speed, the pitch, and the skipped sections change.
enum VoiceAndSpeedWording {
    /// The label of a text book's speed button: "Increase speed by 25 words
    /// per minute".
    static func speedStepLabel(forward: Bool, wordsPerMinute: Int) -> String {
        if forward {
            // Translators: VoiceOver label of faster button in playback bar (text book). %lld: words per minute step.
            return InterfaceText.line("voiceAndSpeed.speedStepLabel.increase", "Increase speed by \(number: wordsPerMinute) words per minute")
        }
        // Translators: VoiceOver label of slower button in playback bar (text book). %lld: words per minute step.
        return InterfaceText.line("voiceAndSpeed.speedStepLabel.decrease", "Decrease speed by \(number: wordsPerMinute) words per minute")
    }

    /// Said after a text book's speed changes: "200 words per minute".
    static func speedAnnouncement(wordsPerMinute: Int) -> String {
        // Translators: Text book speed in announcements, playback bar, Voice Settings, and Export. %lld: words per minute.
        InterfaceText.line("common.countWordsPerMinute", "\(number: wordsPerMinute) words per minute")
    }

    /// Said after the pitch changes: "Pitch 1.2", the multiplier `pitch` to
    /// one decimal place as the interface locale writes it ("Tonhöhe 1,2" in
    /// Germany), as the pitch slider's own value writes it
    /// (`SpeechService.pitchLabel`).
    static func pitchAnnouncement(_ pitch: Double) -> String {
        let multiplier = pitch.interfaceFormatted(fractionDigits: 1)
        // Translators: Announced when voice pitch changes. %@: multiplier with one decimal, such as 1.2.
        return InterfaceText.line("voiceAndSpeed.pitchAnnouncement", "Pitch \(multiplier)")
    }

    /// Said after a voice is chosen for the book alone.
    static func voiceChanged(to name: String) -> String {
        // Translators: Announced after choosing a voice for open book. %@: voice name.
        InterfaceText.line("voiceAndSpeed.voiceChanged", "Voice changed to \(name)")
    }

    /// Said after the book's own voice, speed, and pitch are applied to the global settings.
    static var appliedAsGlobalDefaults: String {
        // Translators: Announced after applying open book's voice, speed, and pitch globally.
        InterfaceText.line("voiceAndSpeed.appliedAsGlobalDefaults", "Settings applied as global defaults")
    }

    /// Said after Save to Global Settings for an audiobook (FR71, FR81): the
    /// speed and pitch every audiobook without its own plays at afterwards,
    /// "Default audio settings: 1.5 times speed, 1.0 times pitch".
    static func defaultAudioSettings(speed: String, pitch: String) -> String {
        // Translators: Announced after saving audiobook speed and pitch as defaults. %1$@: speed, such as "1.5 times speed". %2$@: pitch, such as "1.0 times pitch".
        InterfaceText.line("voiceAndSpeed.defaultAudioSettings", "Default audio settings: \(speed), \(pitch)")
    }

    /// Said after an audiobook's Reset: the speed and pitch it plays at
    /// afterwards, the global ones (FR71, FR81), "Audio settings reset to
    /// 1.5 times speed, 1.0 times pitch".
    static func audioSettingsReset(speed: String, pitch: String) -> String {
        // Translators: Announced after resetting audiobook speed and pitch to defaults. %1$@: speed, such as "1.5 times speed". %2$@: pitch, such as "1.0 times pitch".
        InterfaceText.line("voiceAndSpeed.audioSettingsReset", "Audio settings reset to \(speed), \(pitch)")
    }

    /// Said after a skipped section is included again.
    static func sectionIncluded(_ heading: String) -> String {
        // Translators: Announced when skipped heading section is included again. %@: heading text.
        InterfaceText.line("voiceAndSpeed.sectionIncluded", "Section included: \(heading)")
    }

    /// Said after a section is set to be skipped.
    static func sectionSkipped(_ heading: String) -> String {
        // Translators: Announced when heading section is set to skip. %@: heading text.
        InterfaceText.line("voiceAndSpeed.sectionSkipped", "Section skipped: \(heading)")
    }
}
