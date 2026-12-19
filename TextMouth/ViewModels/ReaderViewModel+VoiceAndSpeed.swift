import SwiftUI
import AVFoundation
import TextMouthBase
import TextMouthParsers

// MARK: - Voice, Speed, Pitch, and Skip Sections

extension ReaderViewModel {

    // MARK: - Speed & Voice

    /// Words per minute added or removed by one text-book speed step.
    static let speechSpeedStep: Double = 25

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
        book.localWPM = speechService.wordsPerMinute
        saveLocalVoiceSettings()
        announceToVoiceOver(VoiceAndSpeedWording.speedAnnouncement(wordsPerMinute: Int(speechService.wordsPerMinute)))
    }

    /// Set pitch for this book (multiplier 0.5-2.0)
    func adjustPitch(to newPitch: Double) {
        speechService.setPitchRealtime(newPitch)
        book.localPitch = speechService.pitchMultiplier
        saveLocalVoiceSettings()
        announceToVoiceOver(VoiceAndSpeedWording.pitchAnnouncement(speechService.pitchMultiplier))
    }

    /// Set voice for this book only. The next chapter, if already rendered
    /// ahead in the old voice, is rendered again in this one, and the voice
    /// is loaded ahead of Play.
    func setLocalVoice(_ voice: AVSpeechSynthesisVoice) {
        speechService.currentVoice = voice
        book.localVoiceID = voice.identifier
        saveLocalVoiceSettings()
        refreshLookAhead()
        warmUpVoice()
        announceToVoiceOver(VoiceAndSpeedWording.voiceChanged(to: voice.name))
    }

    /// Have the render queue load the voice speech uses now into the system
    /// synthesizer, ahead of Play: a session's first word otherwise waited
    /// 3 to 4.5 s while the voice loaded (PERF03). Each voice is loaded once
    /// per process, so asking again costs nothing. An audiobook speaks no
    /// chapters, so it loads nothing.
    func warmUpVoice() {
        guard !isAudioBook else { return }
        _ = Self.wordDictionaryWarmUp
        renderScheduler.warmUp(speechService.currentVoice)
    }

    /// Start once, when the first text reader opens. Waiting until rendered
    /// playback missed direct speech and a chapter's middle could be in
    /// another language. A cold lookup took up to 106 ms on the main thread.
    private static let wordDictionaryWarmUp: Void = warmWordDictionaries { sample in
        _ = sample.snappedWordStart(at: sample.utf16Length - 1)
    }

    /// Load each script's dictionary off the main thread. The samples are
    /// separate because a mixed passage can use a different dictionary.
    static func warmWordDictionaries(lookup: @escaping @Sendable (String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let samples = [
                "他终于明白了", "私は学生です", "ฉันรักประเทศไทย", // l10n: no (dictionary samples)
                "ຂ້ອຍຮັກປະເທດລາວ", "ខ្ញុំស្រឡាញ់ប្រទេសកម្ពុជា", "ကျွန်တော်မြန်မာစာဖတ်သည်", // l10n: no (dictionary samples)
            ]
            for sample in samples { lookup(sample) }
        }
    }

    /// Apply this book's saved voice, speed, and pitch overrides to the speech
    /// engine. Runs when the reader opens and again after global speech
    /// settings change, because per-book overrides take priority. A voice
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
        if !isAudioBook, let localWPM = book.localWPM {
            speechService.setSpeedRealtime(localWPM)
        }
        if !isAudioBook, let localPitch = book.localPitch {
            speechService.setPitchRealtime(localPitch)
        }
        // Found without making the main thread wait long on a speech service that does not answer; a voice it names
        // later is applied when it does (`VoiceLookup.answeredLateNotification`).
        if let localVoiceID = book.localVoiceID,
           let voice = speechService.voiceLookup.answeredVoice(.identifier(localVoiceID)) {
            speechService.currentVoice = voice
        }
        // Speed and pitch are applied as the audio plays, so only a voice
        // other than the one the next chapter renders in makes the look-ahead
        // stale: each speed or pitch step in Settings, which every playing
        // reader hears, leaves a look-ahead in the voice in effect alone
        // (PERF02). The global voice may have changed before this runs, so
        // the look-ahead's own voice is what is compared. A look-ahead whose
        // render still waits for the lead (`lookAheadWait`) has no voice yet:
        // it renders in the voice in effect when it falls due, so no step
        // makes it stale.
        let lookAheadVoiceIsCurrent = lookAheadWait != nil || lookAhead.map {
            $0.signature.voiceIdentifier == speechService.currentVoice?.identifier
        } ?? false
        if !lookAheadVoiceIsCurrent {
            refreshLookAhead()
        }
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

    /// Copy this book's own settings to the global ones: a text book's voice,
    /// speed, and pitch, or an audiobook's speed and pitch
    /// (`BookGlobalDefaults`, the one rule for both kinds, FR71, FR81).
    ///
    /// VoiceOver hears that the settings were applied, not that they were
    /// saved (TODO A09): the settings model saves them to config.json itself,
    /// and a save that fails is reported to `PersistenceFailureCenter`, whose
    /// banner in the Library window announces it, so no second message is
    /// needed here. An audiobook's announcement names the global audio speed
    /// and pitch afterwards (FR71, FR81): the book's own, now saved, or, for
    /// one it keeps none of and so had nothing to save, the one it already
    /// follows.
    func saveSettingsToGlobal() {
        // An audiobook's multiplier is never copied into the words-a-minute
        // setting: the rule puts it in the audio default beside it.
        BookGlobalDefaults(of: book).apply(to: settingsViewModel)
        // The sheets that name the speed a reset goes to follow the reader's
        // announcements, which a change of the global settings alone makes
        // none of (`ReaderSnapshot`).
        objectWillChange.send()
        announceToVoiceOver(isAudioBook
            ? VoiceAndSpeedWording.defaultAudioSettings(
                speed: AudioSpeed.spokenLabel(for: settingsViewModel.defaultAudioSpeed),
                pitch: AudioPitch.spokenLabel(for: settingsViewModel.defaultAudioPitch)
            )
            : VoiceAndSpeedWording.appliedAsGlobalDefaults)
    }

    /// Whether the book has a setting of its own for Save to Global Settings
    /// to copy; the playback bar's button and the sheets' follow it.
    var canSaveSettingsToGlobal: Bool {
        !BookGlobalDefaults(of: book).isEmpty
    }

    /// Reset this book to use global voice, speed, and pitch settings
    func resetToGlobalSettings() {
        book.clearLocalVoiceSettings()
        libraryViewModel.updateLocalVoiceAndSpeed(
            bookID: book.id,
            voiceID: nil,
            wpm: nil,
            pitch: nil
        )
        if isAudioBook {
            // The book follows the global speed and pitch again (FR71, FR81).
            applyAudioSettingsOfTheBook()
            announceToVoiceOver(VoiceAndSpeedWording.audioSettingsReset(
                speed: AudioSpeed.spokenLabel(for: audioSpeed),
                pitch: AudioPitch.spokenLabel(for: audioPitch)
            ))
            return
        }
        // Apply global settings: the book keeps none of its own now.
        applyGlobalSpeechSettingsWhereTheBookKeepsNone()
        refreshLookAhead()
        warmUpVoice()
        announceToVoiceOver(BookSettingsWording.resetDone)
    }

    /// Gives the speech service the global speed, pitch, and voice for each
    /// of the three this book keeps no setting of its own for. A text book
    /// only: an audiobook's speed is its player's (`audioSpeed`).
    private func applyGlobalSpeechSettingsWhereTheBookKeepsNone() {
        if book.localWPM == nil {
            speechService.setSpeedRealtime(settingsViewModel.wordsPerMinute)
        }
        if book.localPitch == nil {
            speechService.setPitchRealtime(settingsViewModel.pitchMultiplier)
        }
        if book.localVoiceID == nil, let voice = settingsViewModel.selectedVoice {
            speechService.currentVoice = voice
        }
    }

    /// Applies this book's voice, speed, and pitch as they are now, and the
    /// global ones for those it keeps none of, as a reader must when the
    /// book's own settings change under it: the settings its record held,
    /// taken as the book opened (`takeNewerRecordedState(_:)`, risk 2), which
    /// may clear one the reader opened with. An audiobook takes its own
    /// speed and pitch, or the global ones, as the reader takes them when it
    /// opens.
    func applySpeechSettingsOfTheBook() {
        if isAudioBook {
            applyAudioSettingsOfTheBook()
            return
        }
        applyGlobalSpeechSettingsWhereTheBookKeepsNone()
        applyLocalSpeechOverrides()
    }

    /// Gives an audiobook's reader and player the speed and pitch the book
    /// plays at: its own, or the global audio speed or pitch when it keeps
    /// none (FR71, FR81). It runs when the book's own settings change under
    /// the reader, on a Reset, and whenever the global settings change, so
    /// an open audiobook that follows the global speed takes a new one at
    /// once (a Save to Global Settings in another window, or an edit of
    /// config.json), as an open text book takes a new global speed; a book
    /// with a speed of its own keeps it, and the pitch likewise. Nothing is
    /// announced: whatever changed them says so. A text book has neither.
    func applyAudioSettingsOfTheBook() {
        guard isAudioBook else { return }
        let speed = book.effectiveAudioSpeed(fallback: settingsViewModel.defaultAudioSpeed)
        if speed != audioSpeed {
            audioSpeed = speed
            audioPlaybackService.setSpeed(speed)
        }
        let pitch = book.effectiveAudioPitch(fallback: settingsViewModel.defaultAudioPitch)
        if pitch != audioPitch {
            audioPitch = pitch
            audioPlaybackService.setPitch(pitch)
        }
    }

    /// Whether this book has local voice/speed/pitch overrides
    var hasLocalSettings: Bool {
        book.hasLocalVoiceSettings
    }

    // MARK: - Skip Sections

    /// Set of heading IDs marked as "skip" for this book
    var skippedHeadingIDs: Set<String> {
        Set(book.skippedHeadingIDs ?? [])
    }

    /// Check whether a heading is marked as skipped
    func isHeadingSkipped(_ heading: Heading) -> Bool {
        skippedHeadingIDs.contains(heading.id)
    }

    /// Toggle the skip state for a heading section. A next chapter already
    /// rendered ahead is rendered again when the change alters what it says,
    /// or which chapter comes next.
    ///
    /// The skips are saved as the headings themselves (`SkippedHeading`,
    /// T06's branch B), each with the words at its start as the text reads
    /// now, by which a later text of the book can find it again, in the
    /// reader's copy of the book and in the library; their IDs, which the
    /// reader's filter matches, are written from them.
    func toggleHeadingSkip(_ heading: Heading) {
        // A skipped heading is saved with its words (its label, and its ID),
        // which a protected book never lets into a record (FR41).
        guard !book.isPasswordProtected else {
            announceToVoiceOver(ProtectionWording.cannotSkipSections)
            return
        }
        var skipped = book.skippedHeadings ?? []
        if skipped.contains(where: { $0.id == heading.id }) {
            skipped.removeAll { $0.id == heading.id }
            announceToVoiceOver(VoiceAndSpeedWording.sectionIncluded(heading.text))
        } else {
            let start = TextPlace(chapter: heading.chapterIndex, offset: heading.characterOffset)
            skipped.append(SkippedHeading(heading, anchor: capturedAnchor(at: start)))
            announceToVoiceOver(VoiceAndSpeedWording.sectionSkipped(heading.text))
        }
        book.setSkippedHeadings(skipped)
        libraryViewModel.updateSkippedHeadings(bookID: book.id, headings: skipped)
        refreshLookAhead()
    }
}

/// Removes excluded heading ranges while preserving the source/filtered offset
/// relationship required by seeking and playback highlighting. Speech
/// preparation applies it to each chapter with the chapter's own headings
/// (`ChapterSpeechInputs.prepare()`).
enum SkippedSectionFilter {
    /// The ranges, in UTF-16 offsets of a chapter's text, that skipped
    /// headings take out: each skipped heading's section, from the heading to
    /// the next heading (or the chapter's end). Empty when nothing is skipped.
    /// `apply` removes them from the speech, and the page commands (PG02) use
    /// them to pass over a page that begins inside one.
    static func excludedRanges(
        textLength: Int,
        headings: [Heading],
        skippedIDs: Set<String>
    ) -> [Range<Int>] {
        guard !skippedIDs.isEmpty, !headings.isEmpty else { return [] }

        // Build ranges to exclude
        var excludeRanges: [Range<Int>] = []
        let sortedHeadings = headings.sortedStably { $0.characterOffset < $1.characterOffset }
        for (i, heading) in sortedHeadings.enumerated() {
            guard skippedIDs.contains(heading.id) else { continue }
            let start = min(max(0, heading.characterOffset), textLength)
            let end: Int
            if i + 1 < sortedHeadings.count {
                end = min(max(start, sortedHeadings[i + 1].characterOffset), textLength)
            } else {
                end = textLength
            }
            if start < end { excludeRanges.append(start..<end) }
        }
        return excludeRanges
    }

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

        // Build filtered text and offset map by tracking deletions.
        // Each excluded range shifts all subsequent target positions by the range's length.
        var result = ""
        var pos = 0
        var cumulativeDelta = 0
        var points: [(targetPos: Int, cumulativeDelta: Int)] = []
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
            // Record the deletion: at the current target position, delta increases
            // by the number of characters removed in this range.
            let deletedCount = range.upperBound - range.lowerBound
            cumulativeDelta += deletedCount
            let targetPos = range.lowerBound - (cumulativeDelta - deletedCount)
            points.append((targetPos: targetPos, cumulativeDelta: cumulativeDelta))

            pos = range.upperBound
        }
        if pos < text.utf16Length {
            let startIdx = text.index(atUTF16Offset: pos)
            result += text[startIdx...]
        }
        return (result, OffsetMap(points: points))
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
            // Translators: VoiceOver label of the playback bar's button that raises a text book's speed. %lld is the size of one step in words per minute.
            return InterfaceText.line("voiceAndSpeed.speedStepLabel.increase", "Increase speed by \(number: wordsPerMinute) words per minute")
        }
        // Translators: VoiceOver label of the playback bar's button that lowers a text book's speed. %lld is the size of one step in words per minute.
        return InterfaceText.line("voiceAndSpeed.speedStepLabel.decrease", "Decrease speed by \(number: wordsPerMinute) words per minute")
    }

    /// Said after a text book's speed changes: "200 words per minute".
    static func speedAnnouncement(wordsPerMinute: Int) -> String {
        // Translators: Announcement of a text book's new speed after it changed. %lld is the speed in words per minute.
        InterfaceText.line("common.countWordsPerMinute", "\(number: wordsPerMinute) words per minute")
    }

    /// Said after the pitch changes: "Pitch 1.2", the multiplier `pitch` to
    /// one decimal place as the interface locale writes it ("Tonhöhe 1,2" in
    /// Germany), as the pitch slider's own value writes it
    /// (`SpeechService.pitchLabel`).
    static func pitchAnnouncement(_ pitch: Double) -> String {
        let multiplier = pitch.interfaceTenths()
        // Translators: Announcement of the voice's new pitch after it changed. %@ is the pitch multiplier with one decimal, such as 1.2.
        return InterfaceText.line("voiceAndSpeed.pitchAnnouncement", "Pitch \(multiplier)")
    }

    /// Said after a voice is chosen for the book alone.
    static func voiceChanged(to name: String) -> String {
        // Translators: Announcement after a voice was chosen for the open book. %@ is the voice's name.
        InterfaceText.line("voiceAndSpeed.voiceChanged", "Voice changed to \(name)")
    }

    /// Said after the book's own voice, speed, and pitch are applied to the global settings.
    static var appliedAsGlobalDefaults: String {
        // Translators: Announcement after the open book's own voice, speed, and pitch were applied as the global settings.
        InterfaceText.line("voiceAndSpeed.appliedAsGlobalDefaults", "Settings applied as global defaults")
    }

    /// Said after Save to Global Settings for an audiobook (FR71, FR81): the
    /// speed and pitch every audiobook without its own plays at afterwards,
    /// "Default audio settings: 1.5 times speed, 1.0 times pitch".
    static func defaultAudioSettings(speed: String, pitch: String) -> String {
        // Translators: Announcement after an audiobook's own speed and pitch were saved as the ones every audiobook without its own plays at. %1$@ is that speed as VoiceOver says it, such as "1.5 times speed"; %2$@ is that pitch, such as "1.0 times pitch".
        InterfaceText.line("voiceAndSpeed.defaultAudioSettings", "Default audio settings: \(speed), \(pitch)")
    }

    /// Said after an audiobook's Reset: the speed and pitch it plays at
    /// afterwards, the global ones (FR71, FR81), "Audio settings reset to
    /// 1.5 times speed, 1.0 times pitch".
    static func audioSettingsReset(speed: String, pitch: String) -> String {
        // Translators: Announcement after an audiobook's own speed and pitch were removed, so it plays at the speed and pitch every audiobook without its own plays at, which may not be the normal ones. %1$@ is that speed as VoiceOver says it, such as "1.5 times speed"; %2$@ is that pitch, such as "1.0 times pitch".
        InterfaceText.line("voiceAndSpeed.audioSettingsReset", "Audio settings reset to \(speed), \(pitch)")
    }

    /// Said after a skipped section is included again.
    static func sectionIncluded(_ heading: String) -> String {
        // Translators: Announcement after a heading's section that was skipped is read again. %@ is the heading's text.
        InterfaceText.line("voiceAndSpeed.sectionIncluded", "Section included: \(heading)")
    }

    /// Said after a section is set to be skipped.
    static func sectionSkipped(_ heading: String) -> String {
        // Translators: Announcement after a heading's section is set to be skipped. %@ is the heading's text.
        InterfaceText.line("voiceAndSpeed.sectionSkipped", "Section skipped: \(heading)")
    }
}
