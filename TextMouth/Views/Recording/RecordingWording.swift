import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the Record window and its commands (FR04): what each
/// control shows, what VoiceOver speaks for it and a braille display shows,
/// and what the window announces. Every label, value, hint, and
/// announcement is made here, once, so the screen and VoiceOver always say
/// the same thing, and the tests check the words without a window.
///
/// Every sentence that names one of the window's controls interpolates the
/// control's own shown name, so a translation of the control and of the
/// sentence agree (FR34).
enum RecordingWording {

    // MARK: - The Window and Its Commands

    /// The window's title, which VoiceOver reads as the window's name, and
    /// the name of its buttons' group in the Shortcuts tab
    /// (`ShortcutAction.recordingWindowCategory`). The menu command that
    /// opens it, in the File and Library menus, is named by its action
    /// (`ShortcutAction.newRecording.title`).
    static var windowTitle: String {
        // Translators: Record window title (VoiceOver) and its Shortcuts settings group heading.
        InterfaceText.line("common.newRecording", "New Recording")
    }

    // MARK: - Microphone

    /// The microphone pop-up's label.
    static var microphoneLabel: String {
        // Translators: Label of Record window Microphone pop-up.
        InterfaceText.line("recording.microphoneLabel", "Microphone")
    }
    /// The microphone pop-up's hint. The iPhone's leaves out macOS's own
    /// input, which it has not.
    static func microphoneHint(isPhone: Bool = ThisDevice.isPhone) -> String {
        guard !isPhone else {
            // Translators: Hint of iPhone New Recording Microphone picker. Keep TextMouth.
            return InterfaceText.line("recording.microphoneHint.phone", "The microphone to record from. TextMouth remembers it.")
        }
        // Translators: Hint and tooltip of Record window Microphone pop-up. Keep TextMouth.
        return InterfaceText.line("recording.microphoneHint", "The microphone to record from. TextMouth remembers it; the input macOS uses elsewhere is unchanged.")
    }
    /// A Bluetooth headset's microphone on the iPhone when it records only
    /// in the narrow sound of a phone call (the hands-free profile), named
    /// plainly so nobody chooses it expecting more: "AirPods Pro, call
    /// quality".
    static func callQualityMicrophone(_ name: String) -> String {
        // Translators: iPhone Microphone picker entry for narrow call-quality Bluetooth microphone. %@: headset name.
        InterfaceText.line("recording.callQualityMicrophone", "\(name), call quality")
    }
    /// What the pop-up shows when no microphone is connected.
    static var noMicrophone: String {
        // Translators: Microphone pop-up text when no microphone is connected.
        InterfaceText.line("recording.noMicrophone", "No microphone connected")
    }

    // MARK: - Title and Folder

    /// The title field's label.
    static var titleLabel: String {
        // Translators: Field label (marker, recording, Edit Details) and Sort option (books and feed-only views).
        InterfaceText.line("common.title", "Title")
    }
    /// The title field's hint.
    static var titleHint: String {
        // Translators: Hint and tooltip of Title field in Record window.
        InterfaceText.line("recording.titleHint", "The audiobook's title in your library.")
    }
    /// The title a recording starts with: "Recording" and when the window
    /// opened or the last recording was saved, as New from Text names a
    /// paste.
    static func defaultTitle(at date: Date) -> String {
        TextImportPolicy.timestampedTitle(defaultTitleName, at: date)
    }

    /// The name a new recording's title starts with, before the date and time.
    private static var defaultTitleName: String {
        // Translators: Prefix of default recording title before date/time ("Recording 2026-10-04 06:30").
        InterfaceText.line("recording.defaultTitleName", "Recording")
    }

    /// The folder pop-up's label.
    static var folderLabel: String {
        // Translators: Record window pop-up label choosing destination library folder.
        InterfaceText.line("recording.folderLabel", "Save in")
    }
    /// The folder pop-up's hint.
    static var folderHint: String {
        // Translators: Hint of Save in pop-up in Record window.
        InterfaceText.line("recording.folderHint", "The library folder the recording is saved in.")
    }
    /// How the folder pop-up names the library folder at `path`: "Library"
    /// for the top of the library, otherwise its path from there, its
    /// folders separated as the library shows them.
    static func folderName(_ path: String) -> String {
        guard !path.isEmpty else {
            // Translators: Library menu, main/Settings tab title, shortcut group, top-level name (spoken and Record save-in).
            return InterfaceText.line("common.library", "Library")
        }
        let folders = path.split(separator: "/")
            .map { SentenceWording.isolatedInRTL(String($0)) }
            .joined(separator: " / ") // l10n: no (a folder path's separator, as the library shows it)
        // Translators: Folder entry in Record window Save in pop-up. %@: slash-separated path ("Fiction / Sci-Fi").
        return InterfaceText.line("recording.folderName", "Library / \(folders)")
    }

    // MARK: - Buttons

    /// The Record button's title.
    static var recordTitle: String {
        // Translators: Record window start button and its Shortcuts settings action.
        InterfaceText.line("common.record", "Record")
    }
    /// The Pause button's title while recording.
    static var pauseTitle: String {
        // Translators: Button pausing playback in reader or pausing recording in Record window.
        InterfaceText.line("common.pause", "Pause")
    }
    /// The same button's title while paused.
    static var resumeTitle: String {
        // Translators: Button in Record window; continues paused recording.
        InterfaceText.line("recording.resumeTitle", "Resume")
    }

    /// The Record button's hint, naming the microphone it records from and
    /// `key`, its shortcut in force (`withShortcut(_:_:)`).
    static func recordHint(device: String?, key: KeyBinding?) -> String {
        guard let device else {
            // Translators: Hint of Record button in Record window; no microphone connected.
            return withShortcut(InterfaceText.line("recording.recordHint.microphone", "Starts recording once a microphone is connected."), key)
        }
        // Translators: Hint of Record button in Record window. %@: microphone name.
        return withShortcut(InterfaceText.line("recording.recordHint.starts", "Starts recording from \(device)."), key)
    }
    /// The Pause button's hint while recording, naming `key`, its shortcut
    /// in force.
    static func pauseHint(key: KeyBinding?) -> String {
        // Translators: Hint of Record window Pause button. %@: resume button title.
        withShortcut(InterfaceText.line("recording.pauseHint", "Pauses the recording; \(resumeTitle) continues the same recording."), key)
    }
    /// The same button's hint while paused, naming `key`, its shortcut in
    /// force.
    static func resumeHint(key: KeyBinding?) -> String {
        // Translators: Hint of Resume button in Record window.
        withShortcut(InterfaceText.line("recording.resumeHint", "Continues the paused recording."), key)
    }
    /// The Stop button's hint, naming `key`, its shortcut in force.
    static func stopHint(key: KeyBinding?) -> String {
        // Translators: Hint of Stop button in Record window.
        withShortcut(InterfaceText.line("recording.stopHint", "Stops recording and saves it in your library as an audiobook."), key)
    }

    /// `hint`, then, as a sentence of its own, `key`, the button's shortcut
    /// in force, in words, as the Shortcuts tab says keys
    /// (`KeyBinding.accessibleDisplayString`), as in "Shortcut: Command +
    /// R."; `hint` alone while the button has no key, as when the user gave
    /// its key to another action. Since the keys became the user's to change
    /// (FR12's branch D), a hint naming the old fixed keys could name a key
    /// that does something else.
    private static func withShortcut(_ hint: String, _ key: KeyBinding?) -> String {
        guard let key else { return hint }
        // Translators: End of button hint in audio editor or Record window. %@: spoken key, such as "Shift + J".
        let shortcut = InterfaceText.line("common.shortcutValue", "Shortcut: \(key.accessibleDisplayString).")
        return SentenceWording.joined([hint, shortcut])
    }

    /// The button that opens the saved recording.
    static var openInReaderTitle: String {
        // Translators: Record window button opening saved recording in a reader window.
        InterfaceText.line("recording.openInReaderTitle", "Open in Reader")
    }
    /// Its hint, naming the book.
    static func openInReaderHint(title: String) -> String {
        // Translators: Hint of Record window Open in Reader button. %@: saved recording title.
        InterfaceText.line("recording.openInReaderHint", "Opens \(title) in a reader window.")
    }
    /// The button that tries a failed save again.
    static var saveAgainTitle: String {
        // Translators: Button in Record window; retries failed save.
        InterfaceText.line("recording.saveAgainTitle", "Save Again")
    }
    /// Its hint.
    static var saveAgainHint: String {
        // Translators: Hint of Save Again button in Record window.
        InterfaceText.line("recording.saveAgainHint", "Tries again to save the recording as an audiobook.")
    }
    /// The button that deletes a recording that could not be saved.
    static var discardTitle: String {
        // Translators: Record window button deleting an unsaved recording.
        InterfaceText.line("recording.discardTitle", "Discard Recording")
    }
    /// Its hint.
    static var discardHint: String {
        // Translators: Hint of Discard Recording button in Record window.
        InterfaceText.line("recording.discardHint", "Deletes the recording without saving it.")
    }
    /// The button that opens the Microphone privacy settings after a no.
    static var privacySettingsTitle: String {
        // Translators: Button in Record window; opens macOS Microphone settings.
        InterfaceText.line("recording.privacySettingsTitle", "Open Privacy Settings")
    }
    /// Its hint. On the iPhone the button opens TextMouth's own page of
    /// Settings, which holds the Microphone switch.
    static func privacySettingsHint(isPhone: Bool = ThisDevice.isPhone) -> String {
        guard !isPhone else {
            // Translators: Hint of Open Privacy Settings on iPhone. Match iOS names for Settings app and Microphone switch.
            return InterfaceText.line("recording.privacySettingsHint.phone", "Opens TextMouth's page in Settings, where Microphone can be turned on.")
        }
        // Translators: Hint of Open Privacy Settings in Record window. Match macOS System Settings and Microphone names.
        return InterfaceText.line("recording.privacySettingsHint", "Opens the Microphone privacy settings in System Settings.")
    }

    // MARK: - Markers

    /// The button that marks this moment of the take: the audio editor's
    /// command of the same name, so both say one thing.
    static var addMarkerTitle: String {
        ShortcutAction.editorAddMarker.title
    }
    /// Its hint.
    static var addMarkerHint: String {
        // Translators: Hint of Add Marker button while recording; markers start chapters.
        InterfaceText.line("recording.addMarkerHint", "Marks this moment. Each marker starts a chapter of the audiobook.")
    }
    /// Its hint in the Mac's Record window (FR60), naming `key`, the
    /// button's shortcut in force, as the hints of Record, Pause, and Stop
    /// name theirs; the hint alone while the button has no key.
    static func addMarkerHint(key: KeyBinding?) -> String {
        withShortcut(addMarkerHint, key)
    }
    /// Said as a moment is marked, as the audio editor says it: "Marker 2
    /// at 1 minute, 4 seconds."
    static func markerAdded(_ number: Int, at time: TimeInterval) -> String {
        AudioEditorWording.markerAdded(number, at: time)
    }
    /// No chapter can start at zero. Do not spend a marker number there.
    static var markerNeedsAudio: String {
        // Translators: Add Marker pressed before any audio arrived.
        InterfaceText.line("recording.markerNeedsAudio", "Record some audio before adding a marker.")
    }

    // MARK: - Elapsed Time

    /// The elapsed time's label.
    static var elapsedLabel: String {
        // Translators: Label of the time recorded so far in the Record window.
        InterfaceText.line("recording.elapsedLabel", "Elapsed")
    }
    /// The elapsed time as the screen shows it: "Elapsed: 1:04".
    static func elapsedText(_ seconds: TimeInterval) -> String {
        SentenceWording.labelled(elapsedLabel, TimeFormatting.format(seconds))
    }
    /// The elapsed time as VoiceOver speaks it: "1 minute, 4 seconds".
    static func elapsedValue(_ seconds: TimeInterval) -> String {
        TimeFormatting.spoken(seconds)
    }

    // MARK: - Level

    /// The level's label.
    static var levelLabel: String {
        // Translators: Label of microphone loudness in Record window.
        InterfaceText.line("recording.levelLabel", "Level")
    }

    /// How loud the microphone is, judged by its peak, for speech: the
    /// level a voice should reach is "good".
    enum Loudness: String, Equatable, Sendable {
        /// No sound at all reaches TextMouth: a muted microphone, or one
        /// macOS gives nothing.
        case silent
        /// Too quiet to be heard well.
        case quiet
        /// A voice at a good level.
        case good
        /// Loud, close to the most a recording can hold.
        case loud
        /// Too loud: peaks reach the top and are cut off.
        case tooLoud = "too loud" // l10n: no (an identifier tests compare; `word` is shown)

        /// The loudness as a word, shown and spoken after the level's figures.
        var word: String {
            switch self {
            case .silent:
                // Translators: Record window microphone loudness: no sound. Lowercase; follows figures.
                return InterfaceText.line("loudness.word.silent", "silent")
            case .quiet:
                // Translators: Record window microphone loudness: too quiet. Lowercase; follows figures.
                return InterfaceText.line("loudness.word.quiet", "quiet")
            case .good:
                // Translators: Record window microphone loudness: good voice level. Lowercase; follows figures.
                return InterfaceText.line("loudness.word.good", "good")
            case .loud:
                // Translators: Record window microphone loudness: near recording maximum. Lowercase; follows figures.
                return InterfaceText.line("loudness.word.loud", "loud")
            case .tooLoud:
                // Translators: Record window microphone loudness: peaks clipping. Lowercase; follows figures.
                return InterfaceText.line("loudness.word.tooLoud", "too loud")
            }
        }
    }

    /// How loud a peak of `peak` dBFS is: silent below −80, quiet below
    /// −36, good below −6, loud from −6 to −1, and too loud above −1.
    static func loudness(peak: Float) -> Loudness {
        guard peak.isFinite, peak >= -80 else { return .silent }
        switch peak {
        case ..<(-36): return .quiet
        case ..<(-6): return .good
        case ...(-1): return .loud
        default: return .tooLoud
        }
    }

    /// The level as the screen shows it: "Level: −12 dB peak, −24 dB
    /// average, good", or that nothing is measured while not recording.
    static func levelText(_ levels: RecordingLevels?) -> String {
        guard let levels else {
            // Translators: Record window level line when idle. %@: level label.
            return InterfaceText.line("recording.levelText.idle", "\(levelLabel): not recording")
        }
        let loudness = loudness(peak: levels.peak)
        guard loudness != .silent else {
            // Translators: Record window level line when silent. %@: level label.
            return InterfaceText.line("recording.levelText.silent", "\(levelLabel): silent")
        }
        // Translators: Record window level line while recording. %1$@: label. %2$@: peak decibels (with minus). %3$@: average decibels. %4$@: quality word ("good").
        return InterfaceText.line("recording.levelText.average", "\(levelLabel): \(decibels(levels.peak)) dB peak, \(decibels(levels.average)) dB average, \(loudness.word)")
    }

    /// The level as VoiceOver speaks it and a braille display shows it: the
    /// peak in words, and how loud that is, as "minus 12 decibels, good".
    static func levelValue(_ levels: RecordingLevels?) -> String {
        guard let levels else {
            // Translators: Spoken microphone level value in Record window when idle.
            return InterfaceText.line("recording.levelValue.idle", "Not recording")
        }
        let loudness = loudness(peak: levels.peak)
        guard loudness != .silent else {
            // Translators: Spoken microphone level value in Record window when silent.
            return InterfaceText.line("recording.levelValue.silent", "Silent")
        }
        return spokenLevel(levels.peak, loudness)
    }

    /// What VoiceOver says every few seconds when asked to announce the
    /// level: "Level minus 12 decibels, good".
    static func levelAnnouncement(_ levels: RecordingLevels?) -> String {
        guard let levels else {
            // Translators: Spoken microphone level when idle. %@: level label.
            return InterfaceText.line("recording.levelAnnouncement.idle", "\(levelLabel) not recording")
        }
        let loudness = loudness(peak: levels.peak)
        guard loudness != .silent else {
            // Translators: Spoken microphone level when silent. %@: level label.
            return InterfaceText.line("recording.levelAnnouncement.silent", "\(levelLabel) silent")
        }
        // Translators: Periodic spoken microphone level while recording. %1$@: level label. %2$@: level ("minus 12 decibels, good").
        return InterfaceText.line("recording.levelAnnouncement", "\(levelLabel) \(spokenLevel(levels.peak, loudness))")
    }

    /// Whether a peak of `peak` dBFS is digital silence: samples of zero, as
    /// a muted microphone, or one macOS gives nothing, delivers. Even a
    /// quiet room reads far above it.
    static func isDigitalSilence(peak: Float) -> Bool {
        !peak.isFinite || peak <= -120
    }

    /// What the window says, and VoiceOver announces, once a take has held
    /// nothing but silence for a few seconds.
    static func noSound(device: String) -> String {
        // Translators: Announced in Record window after seconds of silence. %@: microphone name.
        InterfaceText.line("recording.noSound", "No sound from \(device). Check that the microphone is on and not muted.")
    }

    /// A level in whole decibels as the screen shows it, with a true minus
    /// sign: "−12".
    private static func decibels(_ level: Float) -> String {
        let whole = Int(level.rounded())
        return whole < 0 ? "\u{2212}\(whole.magnitude.interfaceFormatted())" : whole.interfaceFormatted()
    }

    /// A level in whole decibels in words: "minus 12 decibels".
    private static func spokenDecibels(_ level: Float) -> String {
        let whole = Int(level.rounded())
        let magnitude = Int(whole.magnitude)
        guard whole < 0 else {
            // Translators: Spoken sound level, Record window. %lld: decibels.
            return InterfaceText.line("recording.spokenDecibels.positive", "\(number: magnitude) decibels")
        }
        // Translators: Spoken negative sound level, Record window. %lld: decibels below maximum.
        return InterfaceText.line("recording.spokenDecibels.minus", "minus \(number: magnitude) decibels")
    }

    /// A level in words and how loud it is: "minus 12 decibels, good".
    private static func spokenLevel(_ peak: Float, _ loudness: Loudness) -> String {
        // Translators: Spoken microphone level, Record window. %1$@: level in words ("minus 12 decibels"). %2$@: loudness rating ("good").
        InterfaceText.line("recording.spokenLevel", "\(spokenDecibels(peak)), \(loudness.word)")
    }

    // MARK: - Announcing the Level

    /// The level announcement switch's title.
    static func announceLevelTitle(seconds: Int) -> String {
        // Translators: Switch in Record window announcing microphone level. %lld: seconds between announcements.
        InterfaceText.line("recording.announceLevelTitle", "Announce level every \(number: seconds) seconds")
    }
    /// Its hint.
    static var announceLevelHint: String {
        // Translators: Hint and tooltip of Record window level-announcement switch.
        InterfaceText.line("recording.announceLevelHint", "VoiceOver speaks the level while recording. Over speakers, its speech can be recorded.")
    }
    /// The route needed for the phone to post a level, and the limit once VoiceOver has it.
    static var announceLevelPhoneHint: String {
        // Translators: Hint for automatic microphone level announcements on iPhone.
        InterfaceText.line("recording.announceLevelPhoneHint", "Keep headphones connected until speech ends. Announcements over speakers can be recorded.")
    }

    /// A skipped reading is explained once the microphone has stopped.
    static var levelSkipped: String {
        // Translators: iPhone recording status when level announcement was skipped to avoid recording speech.
        InterfaceText.line("recording.levelSkipped", "Level announcement skipped. Check your headphone connection.")
    }

    /// The stepper choosing how often.
    static var announceIntervalLabel: String {
        // Translators: Record window stepper for seconds between spoken level announcements.
        InterfaceText.line("recording.announceIntervalLabel", "Seconds between level announcements")
    }
    /// The stepper's text as the screen shows it: its label and the seconds.
    static func announceIntervalText(seconds: Int) -> String {
        SentenceWording.labelled(announceIntervalLabel, String(seconds)) // l10n: no (a count of seconds shown beside its label as figures, ungrouped like the stepper's own)
    }
    /// The stepper's value as VoiceOver speaks it: "10 seconds".
    static func announceIntervalValue(seconds: Int) -> String {
        CountWording.seconds(seconds)
    }
    /// The intervals the stepper offers, in seconds: the setting's
    /// (`SettingsPolicy.recordingLevelAnnouncementSeconds`).
    static var announceIntervals: ClosedRange<Int> {
        let range = SettingsPolicy.recordingLevelAnnouncementSeconds.range
        return Int(range.lowerBound)...Int(range.upperBound)
    }

    // MARK: - Status and Announcements

    /// What the window says while nothing is recording.
    static func ready(device: String?) -> String {
        guard let device else {
            // Translators: Status line in Record window; no microphone connected.
            return InterfaceText.line("recording.ready.microphone", "Connect a microphone to record.")
        }
        // Translators: Status line in Record window when idle. %@: microphone name.
        return InterfaceText.line("recording.ready.record", "Ready to record from \(device).")
    }
    /// What the window says, and VoiceOver announces before capture
    /// begins, when recording starts.
    static func recording(device: String) -> String {
        // Translators: Status line and announcement in Record window. %@: microphone name.
        InterfaceText.line("recording.recording", "Recording from \(device).")
    }
    /// What the window says, and VoiceOver announces, once paused.
    static var paused: String {
        // Translators: Record window status and announcement when paused.
        InterfaceText.line("recording.paused", "Paused.")
    }
    /// The status once a call, Siri, or another app took the microphone and
    /// the take was paused for it, said when the interruption ends: what
    /// happened, and how much is kept. The take resumes only when asked.
    static func pausedByInterruption(kept: TimeInterval) -> String {
        // Translators: iPhone status and announcement when interrupted while recording. %@: spoken recorded duration.
        InterfaceText.line("recording.pausedByInterruption", "A call or another app interrupted the recording. It's paused with \(TimeFormatting.spoken(kept)) kept.")
    }
    /// The status and announcement once the microphone in use went away
    /// mid-take on the iPhone, as AirPods put in their case do: the take is
    /// paused and kept, and Resume goes on with another microphone.
    static func pausedForLostMicrophone(_ name: String, kept: TimeInterval) -> String {
        // Translators: Status line and announcement on iPhone. %1$@: microphone name. %2$@: spoken duration ("12 minutes, 4 seconds"). %3$@: continue button title.
        InterfaceText.line("recording.pausedForLostMicrophone", "\(name) was disconnected, so the recording is paused with \(TimeFormatting.spoken(kept)) kept. \(resumeTitle) continues with another microphone.")
    }
    /// The status and announcement when Resume cannot start capture again
    /// yet, as during a call: the take stays paused.
    static var couldNotResume: String {
        // Translators: Status and announcement when a paused recording cannot resume (microphone busy).
        InterfaceText.line("recording.couldNotResume", "The recording can't continue yet: a call or another app is using the microphone. It stays paused.")
    }
    /// What VoiceOver announces before capture resumes.
    static var resuming: String {
        // Translators: Record window announcement before resuming.
        InterfaceText.line("recording.resuming", "Resuming.")
    }

    /// What starting or resuming a recording says when it paused books that
    /// were playing, so the microphone would not pick them up: "Paused the
    /// book that was playing." or "Paused 2 books that were playing."; nil
    /// when it paused none.
    static func pausedReaders(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        // Translators: Record window announcement. %lld: books paused. Singular omits the number.
        return InterfaceText.line("recording.pausedReaders", "Paused \(number: count) books that were playing.")
    }

    /// `sentence`, after the one saying `pausedReaders` books were paused,
    /// when any were: one announcement, so VoiceOver speaks both, the books'
    /// first.
    static func afterPausingReaders(_ pausedReaders: Int, _ sentence: String) -> String {
        guard let paused = Self.pausedReaders(pausedReaders) else { return sentence }
        return SentenceWording.joined([paused, sentence])
    }
    /// What the window says while saving, and VoiceOver announces when a
    /// save takes more than a moment.
    static var saving: String {
        // Translators: Status line and announcement in Record window while saving.
        InterfaceText.line("recording.saving", "Saving the recording…")
    }
    /// What VoiceOver announces once a recording is saved.
    static func savedAnnouncement(title: String) -> String {
        // Translators: Record window announcement after saving. %@: audiobook title.
        InterfaceText.line("recording.savedAnnouncement", "Saved Recording as \(title)")
    }
    /// What the window says once a recording is saved. When the book is
    /// missing audio or markers, speak the same status, including where to
    /// find the original. These two losses can happen together.
    static func saved(title: String, lacksSound: Bool = false, lacksMarkers: Bool = false) -> String {
        // Translators: Status line in Record window; ends with a period. %@: audiobook title.
        let saved = InterfaceText.line("recording.saved", "Saved Recording as \(title).")
        var sentences = [saved]
        if lacksSound {
            // Translators: Record window: after saved status, before original-kept line. Audiobook came out shorter.
            let missing = InterfaceText.line("recording.savedInPart", "Part of the recording is missing from the audiobook.")
            sentences += [missing, FFmpegImportWording.originalKeptInBook]
        }
        if lacksMarkers {
            // Translators: Warning after saving without all markers. %@: heading of recovered recordings.
            let warning = InterfaceText.line("recording.missingMarkers", "The audiobook is missing markers. You can find the recording with its markers under \(recoveredHeading).")
            sentences.append(warning)
        }
        return SentenceWording.joined(sentences)
    }
    /// What the window says, and VoiceOver announces, when a save failed.
    static func saveFailed(reason: String) -> String {
        // Translators: Status line and announcement in Record window. %1$@: reason sentence with period. %2$@: retry button title. %3$@: delete button title.
        InterfaceText.line("recording.saveFailed", "The recording couldn't be saved: \(reason) It is kept; choose \(saveAgainTitle) or \(discardTitle).")
    }
    /// What the window says, and VoiceOver announces, when the microphone
    /// TextMouth remembers is not connected when the window opens.
    static func rememberedMicrophoneMissing(fallback: String) -> String {
        // Translators: Record window announcement on open. %@: fallback microphone name.
        InterfaceText.line("recording.rememberedMicrophoneMissing", "The microphone TextMouth used last isn't connected, so recordings use \(fallback).")
    }
    /// What the window says, and VoiceOver announces, when a microphone
    /// connects while the window is open and recordings now use it: the one
    /// TextMouth remembers, back, or the first connected at all.
    static func microphoneConnectedAndChosen(_ name: String) -> String {
        // Translators: Announced in Record window when a new microphone connects and is chosen. %@: microphone name.
        InterfaceText.line("recording.microphoneConnectedAndChosen", "\(name) was connected, so recordings use it.")
    }
    /// What the window says, and VoiceOver announces, when microphones
    /// connect while the window is open and are added to the Microphone
    /// pop-up, recordings still using the one chosen.
    static func microphonesConnected(_ names: [String]) -> String {
        let list = CountWording.list(names)
        guard names.count != 1 else {
            // Translators: Announced in Record window when one microphone connects. %1$@: microphone name. %2$@: pop-up label.
            return InterfaceText.line("recording.microphonesConnected.wasChoose", "\(list) was connected; choose it in the \(microphoneLabel) pop-up to record from it.")
        }
        // Translators: Announced in Record window when several microphones connect. %1$@: name list. %2$@: pop-up label.
        return InterfaceText.line("recording.microphonesConnected.were", "\(list) were connected; choose one in the \(microphoneLabel) pop-up to record from it.")
    }
    /// What the window says, and VoiceOver announces, when the chosen
    /// microphone goes away while nothing is recording.
    static func microphoneDisconnected(_ name: String, fallback: String?) -> String {
        guard let fallback else {
            // Translators: Announced in Record window when the only microphone is unplugged. %@: microphone name.
            return InterfaceText.line("recording.microphoneDisconnected.connect", "\(name) was disconnected. Connect a microphone to record.")
        }
        // Translators: Announced in Record window when a microphone unplugs and another takes over. %1$@: old. %2$@: new.
        return InterfaceText.line("recording.microphoneDisconnected.recordings", "\(name) was disconnected, so recordings use \(fallback).")
    }
    /// What the window says when the recording was discarded.
    static var discarded: String {
        // Translators: Record window status after discarding a recording.
        InterfaceText.line("recording.discarded", "The recording was discarded.")
    }

    // MARK: - Recovered Recordings

    /// The heading of the takes recordings left behind, as a crash leaves
    /// one (`RecoveredTake`).
    static var recoveredHeading: String {
        // Translators: Heading of recovered recordings list in Record window.
        InterfaceText.line("recording.recoveredHeading", "Recovered recordings")
    }

    /// What the window says, and VoiceOver announces, when it finds takes
    /// left behind: how many, where they are listed, and what can be done
    /// with them.
    static func recoveredAnnouncement(count: Int) -> String {
        guard count != 1 else {
            // Translators: Record window announcement for one recovered recording. %@: list heading.
            return InterfaceText.line("recording.recoveredAnnouncement.discard", "Found a recording from before TextMouth last quit, under \(recoveredHeading). Save or discard it.")
        }
        // Translators: Record window announcement for recovered recordings. %1$lld: count. %2$@: list heading.
        return InterfaceText.line("recording.recoveredAnnouncement.recordings", "Found \(number: count) recordings from before TextMouth last quit, under \(recoveredHeading). Save or discard each.")
    }

    /// A take left behind as the list shows it and VoiceOver reads it: when
    /// it was recorded and how long it lasts, as "Recording of October 4,
    /// 2026 at 6:30 AM, 1 minute, 4 seconds", or that it holds no sound.
    static func recoveredTake(startedAt: Date, duration: TimeInterval?) -> String {
        let when = startedAt.interfaceFormatted(date: .long, time: .shortened)
        guard let duration, duration > 0 else {
            // Translators: Description of an empty recovered recording. %@: date and time recorded.
            return InterfaceText.line("recording.recoveredTake.which", "Recording of \(when), which holds no sound")
        }
        // Translators: Description of a recovered recording. %1$@: date and time recorded. %2$@: spoken duration ("1 minute, 4 seconds").
        return InterfaceText.line("recording.recoveredTake.withLength", "Recording of \(when), \(TimeFormatting.spoken(duration))")
    }

    /// The button that saves a take left behind.
    static var saveRecoveredTitle: String {
        // Translators: Button in Record window; saves a recovered recording.
        InterfaceText.line("recording.saveRecoveredTitle", "Save as Audiobook")
    }
    /// Its label, naming the take, since the list can hold several.
    static func saveRecoveredLabel(_ take: String) -> String {
        // Translators: VoiceOver label of save-recovered-recording button. %@: recording description, date and duration.
        InterfaceText.line("recording.saveRecoveredLabel", "Save as Audiobook: \(take)")
    }
    /// Its hint.
    static var saveRecoveredHint: String {
        // Translators: Hint of save-recovered-recording button. %@: folder pop-up label.
        InterfaceText.line("recording.saveRecoveredHint", "Saves this recording as an audiobook in the \(folderLabel) folder, titled by when it was recorded.")
    }
    /// The button that deletes a take left behind.
    static var discardRecoveredTitle: String {
        // Translators: Button discarding unsaved audio edits or deleting an unsaved/leftover recording.
        InterfaceText.line("common.discard", "Discard")
    }
    /// Its label, naming the take.
    static func discardRecoveredLabel(_ take: String) -> String {
        // Translators: VoiceOver label deleting one left-behind recording. %@: date/time and duration description.
        InterfaceText.line("recording.discardRecoveredLabel", "Discard: \(take)")
    }
    /// Its hint.
    static var discardRecoveredHint: String {
        // Translators: Hint of button deleting a left-behind recording.
        InterfaceText.line("recording.discardRecoveredHint", "Deletes this recording without saving it.")
    }
    /// What the window says, and VoiceOver announces, when a take left
    /// behind was discarded: "Discarded the recording of October 4, 2026 at
    /// 6:30 AM, 1 minute, 4 seconds."
    static func recoveredDiscarded(startedAt: Date, duration: TimeInterval?) -> String {
        let when = startedAt.interfaceFormatted(date: .long, time: .shortened)
        guard let duration, duration > 0 else {
            // Translators: Record window announcement after discarding an empty recording. %@: date and time recorded.
            return InterfaceText.line("recording.recoveredDiscarded.which", "Discarded the recording of \(when), which holds no sound.")
        }
        // Translators: Record window announcement after discarding a recording. %1$@: date and time recorded. %2$@: spoken duration ("1 minute, 4 seconds").
        return InterfaceText.line("recording.recoveredDiscarded.withLength", "Discarded the recording of \(when), \(TimeFormatting.spoken(duration)).")
    }

    // MARK: - Closing While Recording

    /// The question asked when the window closes while recording.
    static var closeWhileRecordingQuestion: String {
        // Translators: Alert title when closing Record window while recording.
        InterfaceText.line("recording.closeWhileRecordingQuestion", "Stop and save the recording?")
    }
    /// The question asked when the window closes with a recording that
    /// could not be saved yet.
    static var closeWithUnsavedQuestion: String {
        // Translators: Alert title when closing Record window with an unsaved recording.
        InterfaceText.line("recording.closeWithUnsavedQuestion", "Save the recording?")
    }
    /// What the question explains while recording.
    static var closeWhileRecordingExplanation: String {
        // Translators: Close-while-recording prompt text. %1$@: save button. %2$@: delete button. %3$@: keep-recording button.
        InterfaceText.line("recording.closeWhileRecordingExplanation", "Closing ends the recording. \(stopAndSaveButton) saves it as an audiobook, \(discardButton) deletes it, and \(CommonWording.cancel) keeps recording.")
    }
    /// What the question explains for a recording that could not be saved. The iPhone asks it too, and has no window.
    static var closeWithUnsavedExplanation: String {
        // Translators: Close-with-unsaved prompt text. %1$@: save button. %2$@: delete button. %3$@: button back to the recording's window or screen.
        InterfaceText.line("recording.closeWithUnsavedExplanation", "This recording isn't saved. \(CommonWording.save) tries again, \(discardButton) deletes it, and \(CommonWording.cancel) goes back to it.")
    }
    /// The first, default button while recording.
    static var stopAndSaveButton: String {
        // Translators: Default alert button when closing Record window mid-recording.
        InterfaceText.line("recording.stopAndSaveButton", "Stop and Save")
    }
    /// The button that deletes the recording.
    static var discardButton: String {
        // Translators: Button discarding unsaved audio edits or deleting an unsaved/leftover recording.
        InterfaceText.line("common.discard", "Discard")
    }
}
