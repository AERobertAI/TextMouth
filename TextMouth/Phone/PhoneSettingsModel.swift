import AVFoundation
import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

// The decisions of the phone's Settings screen, in plain types the Mac's test
// host can run (the iPhone interface spec, under "Settings"): what the screen
// holds and in what order, what each control says, what each step does, and
// what is offered. `PhoneSettingsView`, on iOS, only reads them.

/// The Mac's words, which nearly every declaration below reads.
private typealias Words = PhoneSettingsVocabulary

// MARK: - Sections

/// The screen's sections, in the spec's order as its outside reviews left it
/// on November 7: Navigation, with the phone's units for each kind of book,
/// takes the place of the Mac's Skip Controls, and Reading, new, follows
/// Sleep Timer. The view draws them in this order, so a test of this list is
/// a test of the screen's.
enum PhoneSettingsSection: CaseIterable, Identifiable {
    case voice
    case navigation
    case rewindOnResume
    case playback
    case punctuationPauses
    /// The text rules, Repeated Symbols, and pronunciation lexicons (DR32): the Mac's Text tab, after the other
    /// setting of how text is prepared for the voice.
    case text
    case endOfBook
    /// The speed and pitch of every audiobook without its own (FR74, FR81),
    /// the Mac's Audiobooks group of its Playback tab.
    case audiobooks
    case sleepTimer
    case reading
    /// The braille code books are read with, and how braille files are read (FR32).
    case braille
    case times
    case pages
    /// Whether documents' headers and footers, and the comments on them, are
    /// read (DR15, DR16), before Tables and Spreadsheets as on the Mac.
    case documents
    /// Whether spreadsheets, and the tables of other books, say their column
    /// names (FR58, FR25), before Pictures as on the Mac.
    case tables
    /// Which descriptions of pictures are spoken, and the instructions to
    /// the language model that describes them, after Pages as on the Mac.
    case pictures
    /// The language of the speech model and its download, the Mac's Transcription group (FU54).
    case transcription
    /// How feeds refresh and what they download (FR53, phase F2), the Mac's
    /// Feeds tab, with the iPhone's own "Download on cellular".
    case feeds
    case removalBehavior
    case storage
    case library
    case titles
    case statistics
    case interfaceLanguage
    case about
    /// Syncing the library with the Mac through iCloud Drive (FR43), after About as the build plan puts it.
    case sync

    var id: Self { self }

    /// The section's heading, the Mac's name for the group where it has one.
    var title: String {
        switch self {
        case .voice: return Words.voice.title
        case .navigation: return Words.navigation.title
        case .rewindOnResume: return Words.rewindOnResume.title
        case .playback: return SettingsWording.playbackTab
        case .punctuationPauses: return Words.punctuationPauses.title
        case .text: return SettingsWording.textTab
        case .endOfBook: return Words.endOfBook.title
        case .audiobooks: return SettingsWording.audiobooksHeader
        case .sleepTimer: return Words.sleepTimer.title
        case .times: return ReaderTimeWording.settingSection
        case .pages: return ReaderPageWording.settingSection
        case .documents: return DocumentWording.settingsTitle
        case .tables: return SpreadsheetWording.settingsTitle
        case .pictures: return PictureWording.settingsTitle
        case .feeds: return FeedSettingsWording.tabTitle
        case .reading: return PhoneSettingsWording.readingSection
        case .braille: return BrailleSettingsWording.sectionHeader
        case .transcription: return TranscriptionWording.settingsSection
        case .removalBehavior: return Words.removalBehavior.title
        case .storage: return SettingsWording.storageTab
        case .library: return LibraryViewsSettingsWording.tabTitle
        case .titles: return LeadingArticleWording.sectionHeader
        case .statistics: return PhoneSettingsWording.statisticsSection
        case .interfaceLanguage: return InterfaceLanguagePickerWording.title
        case .about: return PhoneSettingsWording.aboutSection
        case .sync: return SyncWording.sectionTitle
        }
    }
}

// MARK: - Rows That Open Something

/// A row that opens something over the screen, or pushes something on it, so
/// VoiceOver's focus must come back to it afterwards: "Sheets and menus don't
/// return focus by themselves" (the spec, under "Focus on arrival and
/// return").
enum PhoneSettingsRow: Hashable, Identifiable {
    case language
    case voice
    case textNavigationUnit
    case audioNavigationUnit
    case rewindTo
    /// A step of the restart gesture's pattern (FR98), by its place in it from 0, whose row says "Step 1" for the first.
    case gestureStep(Int)
    /// Add step, under the gesture's steps: it opens nothing, but the list grows above it, and focus must stay with it.
    case addGestureStep
    case endOfBook
    case readingStatistics
    case sounds
    case interfaceLanguage
    /// The braille code, a table of one language's, books are read with (FR32).
    case brailleTable
    /// The braille file characters a BRF or BRL file is read in (FR32).
    case brailleFileCode
    /// How tall the reader's Book content stands (FR54).
    case bookContentHeight
    /// The "List and download" choice of every feed (FR53, phase F2), the Mac's pop-up menu as a sheet of its three choices.
    case feedItemPolicy
    /// Export Interface Text…, under Interface Language (FR39): the system's file exporter, which focus must come back from.
    case exportInterfaceText
    case shareLogs

    var id: Self { self }

    /// The words on the row, and the title of the sheet of choices it opens.
    var title: String {
        switch self {
        case .language: return Words.language.title
        case .voice: return Words.voice.title
        case .textNavigationUnit: return PhoneSettingsWording.textNavigationUnit
        case .audioNavigationUnit: return PhoneSettingsWording.audioNavigationUnit
        case .gestureStep(let index): return MiscellaneousSettingsWording.stepLabel(index + 1)
        case .addGestureStep: return MiscellaneousSettingsWording.addStepTitle
        case .rewindTo: return Words.rewindTo.title
        case .endOfBook: return Words.whenBookEnds.title
        case .readingStatistics: return PhoneSettingsWording.readingStatistics
        case .sounds: return SettingsWording.soundsTab
        case .interfaceLanguage: return InterfaceLanguagePickerWording.title
        case .brailleTable: return BrailleSettingsWording.codeLabel
        case .brailleFileCode: return BrailleSettingsWording.fileCodeLabel
        case .bookContentHeight: return PhoneSettingsWording.bookContentHeight
        case .feedItemPolicy: return FeedWording.listAndDownloadLabel
        case .exportInterfaceText: return InterfaceTextOverridesWording.exportTitle
        case .shareLogs: return PhoneSettingsWording.shareLogs
        }
    }

    /// What VoiceOver calls the row: the Mac's label where it has one of its
    /// own, as "Select voice" for the row showing "Voice".
    var label: String {
        switch self {
        case .language: return Words.voiceLanguage.title
        case .voice: return Words.selectVoice.title
        case .rewindTo: return Words.rewindOnResumeUnit.title
        case .endOfBook: return Words.endOfBookBehavior.title
        case .addGestureStep: return MiscellaneousSettingsWording.addStepLabel
        case .textNavigationUnit, .audioNavigationUnit, .sounds, .readingStatistics, .interfaceLanguage, .exportInterfaceText, .shareLogs,
             .brailleTable, .brailleFileCode, .bookContentHeight, .feedItemPolicy, .gestureStep:
            return title
        }
    }

    /// What the row does, when the spec gives a hint for it.
    var hint: String? {
        switch self {
        case .voice: return Words.selectVoiceHint.title
        case .sounds: return SoundEffectsSettingsWording.enableHint
        case .textNavigationUnit, .audioNavigationUnit: return PhoneSettingsWording.navigationUnitHint
        case .rewindTo: return Words.rewindToHint.title
        case .endOfBook: return Words.endOfBookHint.title
        case .addGestureStep: return MiscellaneousSettingsWording.addStepHint
        case .shareLogs: return PhoneSettingsWording.shareLogsHint
        case .interfaceLanguage: return InterfaceLanguagePickerWording.phoneHint
        case .brailleTable: return PhoneSettingsWording.brailleCodeHint
        case .brailleFileCode: return BrailleSettingsWording.fileCodeHint
        case .exportInterfaceText: return InterfaceTextOverridesWording.exportHint
        // The "List and download" row's hint is the sentence of the choice in force, which the screen gives it.
        case .language, .readingStatistics, .bookContentHeight, .feedItemPolicy, .gestureStep: return nil
        }
    }
}

// MARK: - The Restart Gesture's Steps

/// What adding or removing a step of the restart gesture's pattern leaves for
/// VoiceOver on the iPhone (FR98). The list grows above the button pressed, or
/// takes it away, and nothing on the screen says so by itself.
struct PhoneGestureStepChange: Equatable {
    /// The row VoiceOver's focus goes to, or nil where VoiceOver keeps its
    /// place by itself. Sent to another row it reads that row, which cuts the
    /// words off (iOS 27.2, GitHub run 50576715853).
    let focus: PhoneSettingsRow?
    /// The whole pattern as it is now, the line under the steps, to say once
    /// focus has landed (`PhoneTextRulesModel.sayOnceFocusIsBack`).
    let words: String

    /// Adds a step at the end of `pattern`. Focus stays on Add step, so a
    /// longer pattern takes one press for each step.
    @MainActor
    static func adding(to pattern: GesturePattern) -> PhoneGestureStepChange {
        pattern.addStep()
        return PhoneGestureStepChange(focus: .addGestureStep, words: pattern.summary)
    }

    /// Removes the step at `index` of `pattern`. VoiceOver stays on the button
    /// pressed, which is now the next step's, so several steps go with one
    /// press each. Only the last step's button goes with its step: focus then
    /// goes to the step that is last now.
    @MainActor
    static func removing(_ index: Int, from pattern: GesturePattern) -> PhoneGestureStepChange {
        pattern.removeStep(index)
        let last = pattern.pattern.count - 1
        return PhoneGestureStepChange(focus: index > last ? .gestureStep(last) : nil, words: pattern.summary)
    }
}

// MARK: - Sliders and Steppers

/// Existing phone controls use the shared adjustment under their original name.
typealias PhoneSettingsAdjustment = SettingsAdjustment

/// A setting changed in steps, by a slider or a stepper: what it says, and
/// what one step does.
///
/// The view makes each one a single adjustable element for VoiceOver, whose
/// flick up or down moves one step, so the step isn't left to the control: a
/// slider's flick commonly moves 10 percent otherwise (REPORTED, AppleVis, in
/// the spec's research).
struct SettingsAdjustment: Sendable {
    /// Which way a step goes.
    enum Direction: Sendable {
        case up
        case down
    }

    /// What VoiceOver calls the control, and the words shown beside its value.
    let label: String
    /// The Mac's caption: shown under the control, and said once, as its hint
    /// (the Mac's rule: "VoiceOver hears it once").
    let hint: String
    /// The values the control can reach: the Mac's, from `SettingsPolicy`.
    let range: ClosedRange<Double>
    /// The size of a step. The Mac spells its steps inline in its views, and
    /// `PhoneSettingsModelTests` pins these to them.
    let step: Double
    /// The value with its unit, as the control's value and on the screen.
    let words: @Sendable (Double) -> String

    /// The value one step from `value` in `direction`, on the control's grid
    /// of steps, and never outside its range. A value between two steps, as
    /// config.json can hold, moves to the nearer step in that direction, so
    /// no step is lost.
    func value(after value: Double, going direction: Direction) -> Double {
        // The count of steps is tidied before it is rounded, since a value
        // such as 1.1 isn't exactly a whole number of 0.1s from 0.5 in binary,
        // and rounding up a count of 6.000000000000001 would lose a step.
        let stepsFromTheBottom = Self.tidied((value - range.lowerBound) / step)
        let target = direction == .up
            ? stepsFromTheBottom.rounded(.down) + 1
            : stepsFromTheBottom.rounded(.up) - 1
        // The result is tidied too, so a step lands on 1.2, not on
        // 1.2000000000000002.
        let moved = Self.tidied(range.lowerBound + target * step)
        return min(max(moved, range.lowerBound), range.upperBound)
    }

    /// `value` to six decimal places, far finer than any step here.
    private static func tidied(_ value: Double) -> Double {
        (value * 1_000_000).rounded() / 1_000_000
    }

    /// Book Settings offers one more stop below None for the global pause.
    static func headingPause(following global: Double? = nil) -> Self {
        let range = SettingsPolicy.headingPauseSeconds.range
        return Self(
            label: SettingsWording.headingPause, hint: SettingsWording.headingPauseHint,
            range: global == nil ? range : SettingsPolicy.inheritHeadingPause...range.upperBound,
            step: SettingsPolicy.headingPauseStep, words: { SettingsWording.headingPauseValue($0, following: global) }
        )
    }

    /// New Recording uses the same five-second steps as the Mac.
    static var levelInterval: PhoneSettingsAdjustment {
        let limits = RecordingWording.announceIntervals
        return PhoneSettingsAdjustment(
            label: RecordingWording.announceIntervalLabel,
            hint: SpeechExportWording.rangeName(
                from: RecordingWording.announceIntervalValue(seconds: limits.lowerBound),
                through: RecordingWording.announceIntervalValue(seconds: limits.upperBound)
            ),
            range: SettingsPolicy.recordingLevelAnnouncementSeconds.range,
            step: 5,
            words: { RecordingWording.announceIntervalValue(seconds: Int($0.rounded())) }
        )
    }

    /// "Default speed": 50 to 650 words per minute, in steps of 25.
    static var defaultSpeed: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: Words.defaultSpeed.title,
            hint: Words.defaultSpeedCaption.title,
            range: SettingsPolicy.wordsPerMinute.range,
            step: 25,
            words: { SettingsWording.wordsPerMinuteValue(Int($0)) }
        )
    }

    /// "Default pitch": 0.5 to 2.0, in steps of a tenth, named as the Mac's
    /// reader and settings name it: "Normal (1.0x)", "1.5x".
    static var defaultPitch: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: Words.defaultPitch.title,
            hint: Words.defaultPitchCaption.title,
            range: SettingsPolicy.pitchMultiplier.range,
            step: SettingsPolicy.pitchStep,
            words: { SpeechService.pitchLabel($0) }
        )
    }

    /// "Default audio speed" (FR74): the player's 0.25 to 4 times, in its
    /// steps of 0.05, said as the reader's Audio speed slider says a speed:
    /// "1.25 times speed".
    static var defaultAudioSpeed: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: SettingsWording.defaultAudioSpeedLabel,
            hint: SettingsWording.defaultAudioSpeedExplanation,
            range: AudioSpeed.range,
            step: AudioSpeed.fineStep,
            words: { AudioSpeed.spokenLabel(for: $0) }
        )
    }

    /// "Default audio pitch" (FR81): half to twice, on the speed's steps,
    /// said as the reader's Audio pitch slider says a pitch: "1.25 times
    /// pitch".
    static var defaultAudioPitch: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: SettingsWording.defaultAudioPitchLabel,
            hint: SettingsWording.defaultAudioPitchExplanation,
            range: AudioPitch.range,
            step: AudioPitch.step,
            words: { AudioPitch.spokenLabel(for: $0) }
        )
    }

    /// "Minimum pause threshold": 5 to 600 seconds, in steps of 5.
    static var minimumPause: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: Words.minimumPauseThreshold.title,
            hint: Words.minimumPauseCaption.title,
            range: SettingsPolicy.rewindSmartThreshold.range,
            step: 5,
            words: { CountWording.seconds(Int($0)) }
        )
    }

    /// "Punctuation pause level": "Off", "Subtle", "Moderate", or "Heavy".
    static var punctuationPauseLevel: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: Words.punctuationPauseLevel.title,
            hint: Words.punctuationPauseCaption.title,
            range: SettingsPolicy.punctuationPauseLevel.range,
            step: 1,
            words: { level in
                let names: [PhoneSettingsVocabulary] = [.off, .subtle, .moderate, .heavy]
                // The setting's own accessor keeps the level in range; the bounds
                // here mean a level from anywhere names something rather than traps.
                return names[min(max(Int(level), 0), names.count - 1)].title
            }
        )
    }

    /// The editor and the phone's day stepper use the same whole days.
    /// Its caption explains when the selected original will be deleted.
    static func originalAudioDays(_ policy: AudioOriginalPolicy) -> PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: AudioEditingSettingsWording.daysLabel,
            hint: AudioEditingSettingsWording.explanation(policy),
            range: SettingsPolicy.recordingOriginalDays.range,
            step: 1,
            words: { AudioEditingSettingsWording.days(Int($0.rounded())) }
        )
    }

    /// "Fade out duration": "Off", or 1 to 10 seconds, as the Mac counts them.
    static var fadeOutDuration: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: Words.fadeOutDuration.title,
            hint: Words.fadeOutCaption.title,
            range: SettingsPolicy.sleepFadeOutDuration.range,
            step: 1,
            words: { PlaybackSettingsView.fadeOutText($0) }
        )
    }

    /// "Gesture time window" (FR98): the time the restart gesture's whole sequence may take, 0.5 to 10 seconds, in the
    /// half seconds of the Mac's slider.
    static var gestureWindow: PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: MiscellaneousSettingsWording.timeWindowLabel,
            hint: MiscellaneousSettingsWording.timeWindowExplanation,
            range: SettingsPolicy.restartTimerGestureWindow.range,
            step: 0.5,
            words: { CountWording.secondsToTheTenth($0) }
        )
    }

    // MARK: Feeds (FR53, phase F2)

    /// "Refresh feeds every": the Mac's 1 to 168 hours, an hour a step. Its
    /// hint is the iPhone's own, since iOS, not TextMouth, picks the moment
    /// of a refresh in the background.
    static var feedRefreshInterval: PhoneSettingsAdjustment {
        let wording = FeedThresholdWording.refreshInterval
        return PhoneSettingsAdjustment(
            label: wording.label,
            hint: PhoneSettingsWording.feedRefreshIntervalHint,
            range: range(of: SettingsPolicy.feedRefreshIntervalHours.range),
            step: 1,
            words: { wording.valuePhrase(Int($0)) }
        )
    }

    /// "How many of the newest": the Mac's 1 to 2,000, one a step, said with
    /// the Mac's noun for every feed's items ("5 items").
    static var feedNewestCount: PhoneSettingsAdjustment { feedNewestCount(noun: nil) }

    /// "How many of the newest" for a feed whose items are called `noun`, as
    /// Feed Settings says it (FR53, phase F4: "5 episodes"); nil words it for
    /// every feed, as Settings does.
    static func feedNewestCount(noun: FeedWording.ItemNoun?) -> PhoneSettingsAdjustment {
        PhoneSettingsAdjustment(
            label: FeedWording.newestCountLabel,
            hint: FeedWording.newestCountHint(noun: noun),
            range: range(of: SettingsPolicy.feedNewestCount.range),
            step: 1,
            words: { FeedWording.newestCountValue(Int($0), noun: noun) }
        )
    }

    /// "Delete downloads after playing": the Mac's 0 to 365 days, a day a
    /// step, 0 said as "at once".
    static var feedDeleteDownloadsDays: PhoneSettingsAdjustment {
        let wording = FeedThresholdWording.deleteDownloadsAfterPlaying
        return PhoneSettingsAdjustment(
            label: wording.label,
            hint: wording.hint,
            range: range(of: SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed.range),
            step: 1,
            words: { wording.valuePhrase(Int($0)) }
        )
    }

    /// A whole-number setting's range as a stepper's.
    private static func range(of whole: ClosedRange<Int>) -> ClosedRange<Double> {
        Double(whole.lowerBound)...Double(whole.upperBound)
    }
}

// MARK: - Switches

/// A setting that is on or off: what its switch says.
struct PhoneSettingsSwitch: Sendable {
    /// The words shown beside the switch.
    let title: String
    /// What VoiceOver calls the switch: the title, unless the Mac has a label
    /// of its own, as "Smart rewind mode" for "Smart mode".
    let label: String
    /// What the switch does, when the spec gives a hint for it.
    let hint: String?
    /// Whether the hint also stands under the switch for the eye, hidden from
    /// VoiceOver, which hears it once, as the hint (the Mac's rule).
    let showsHintAsCaption: Bool

    /// A switch called `label` by VoiceOver, or `title` when `label` is nil.
    init(title: String, label: String? = nil, hint: String? = nil, showsHintAsCaption: Bool = false) {
        self.title = title
        self.label = label ?? title
        self.hint = hint
        self.showsHintAsCaption = showsHintAsCaption
    }

    /// Under Rewind on Resume.
    static var smartMode: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: Words.smartMode.title,
            label: Words.smartRewindMode.title,
            hint: Words.smartModeHint.title
        )
    }

    /// Under Navigation.
    static var autoPlayAfterNavigation: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: Words.autoPlayAfterNavigation.title,
            hint: Words.autoPlayHint.title,
            showsHintAsCaption: true
        )
    }

    /// Under Sleep Timer.
    static var closeSleepTimerSheet: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: Words.closeSleepTimerSheet.title,
            hint: Words.closeSleepTimerSheetHint.title
        )
    }

    /// Under Sleep Timer: the phone's own (FR55).
    static var shakeToRestartTimer: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: PhoneSettingsWording.shakeToRestartTimer,
            hint: PhoneSettingsWording.shakeToRestartTimerHint,
            showsHintAsCaption: true
        )
    }

    /// Under Times.
    static var includeSpeedWithTimes: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: ReaderTimeWording.settingTitle,
            hint: ReaderTimeWording.settingHint,
            showsHintAsCaption: true
        )
    }

    /// Under Pages.
    static var showPageInReader: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: ReaderPageWording.showInReaderTitle,
            hint: ReaderPageWording.showInReaderHint,
            showsHintAsCaption: true
        )
    }

    /// Under Pages.
    static var sayPageInWhereAmI: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: ReaderPageWording.sayInWhereAmITitle,
            hint: ReaderPageWording.sayInWhereAmIHint,
            showsHintAsCaption: true
        )
    }

    /// Under Titles (FR121), in the Mac's own words.
    static var showNarratorInLibraryRows: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookDetailsWording.showsNarratorTitle,
            hint: BookDetailsWording.showsNarratorHint,
            showsHintAsCaption: true
        )
    }

    /// Under Documents (DR16), in the Mac's own words.
    static var readHeadersAndFooters: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: DocumentWording.readsHeadersAndFooters,
            hint: DocumentWording.readsHeadersAndFootersHint,
            showsHintAsCaption: true
        )
    }

    /// Under Documents (DR15), in the Mac's own words.
    static var readComments: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: DocumentWording.readsComments,
            hint: DocumentWording.readsCommentsHint,
            showsHintAsCaption: true
        )
    }

    /// The choice for slide headings under Documents (DR16).
    static var readSlideNumbers: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: DocumentWording.readsSlideNumbers,
            hint: DocumentWording.readsSlideNumbersHint,
            showsHintAsCaption: true
        )
    }

    /// Under Tables and Spreadsheets (FR58, FR25), in the Mac's own words.
    static var nameSpreadsheetColumns: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: SpreadsheetWording.namesColumns,
            hint: SpreadsheetWording.namesColumnsHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: Move VoiceOver to the spoken paragraph (FR78), which
    /// took Follow in Braille's place and serves both kinds of text.
    static var moveVoiceOverToSpokenParagraph: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookContentWording.moveVoiceOverTitle,
            hint: BookContentWording.moveVoiceOverHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: Highlight each word, in formatted text (FR78).
    static var highlightEachWord: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookContentWording.highlightEachWordTitle,
            hint: BookContentWording.highlightEachWordHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: Play from VoiceOver's place, in formatted text (FR78).
    static var playFromVoiceOverPlace: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookContentWording.playFromVoiceOverTitle,
            hint: BookContentWording.playFromVoiceOverPhoneHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: Ask before opening web links, in formatted text and
    /// in a feed's description (FR78's phase 4).
    static var askBeforeOpeningLinks: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookContentWording.askBeforeOpeningLinksTitle,
            hint: BookContentWording.askBeforeOpeningLinksHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: Use the book's style, in formatted text (FR78's
    /// phase 5).
    static var useBookStyle: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BookContentWording.useBookStyleTitle,
            hint: BookContentWording.useBookStyleHint,
            showsHintAsCaption: true
        )
    }

    /// Under Reading: the phone's own (FR54).
    static var hideSkipButtons: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: PhoneSettingsWording.hideSkipButtons,
            hint: PhoneSettingsWording.hideSkipButtonsHint,
            showsHintAsCaption: true
        )
    }

    /// Under Storage, independently of the audio editor's retention policy.
    static var keepConvertedOriginals: PhoneSettingsSwitch {
        PhoneSettingsSwitch(title: ConvertedOriginalWording.label, hint: ConvertedOriginalWording.hint)
    }

    /// Under Transcription: whether an import offers to transcribe the audiobook it added (the Mac's own words, DR27).
    static var offerTranscriptionAfterImport: PhoneSettingsSwitch {
        PhoneSettingsSwitch(title: TranscriptionWording.offerTitle, hint: TranscriptionWording.offerHint)
    }

    /// Under Braille: whether a new braille book's code is guessed (the Mac's own words, FR32).
    static var guessBrailleTable: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BrailleSettingsWording.guessLabel,
            hint: BrailleSettingsWording.guessHint,
            showsHintAsCaption: true
        )
    }

    /// The same page names and explanation as the Mac's Braille tab.
    static var printPageNumbers: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: BrailleSettingsWording.printPagesLabel,
            hint: BrailleSettingsWording.printPagesHint,
            showsHintAsCaption: true
        )
    }

    // MARK: Feeds (FR53, phase F2)

    /// Under Feeds: the Mac's "Refresh every feed when TextMouth opens".
    static var refreshFeedsAtLaunch: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: FeedSettingsWording.refreshAtLaunch,
            hint: FeedSettingsWording.refreshAtLaunchHint,
            showsHintAsCaption: true
        )
    }

    /// Under Feeds: the off value of the refresh interval, the Mac's "Only at
    /// launch and when I ask", which dims the hours.
    static var refreshFeedsOnlyWhenAsked: PhoneSettingsSwitch {
        let wording = FeedThresholdWording.refreshInterval
        return PhoneSettingsSwitch(title: wording.offTitle, hint: wording.offHint, showsHintAsCaption: true)
    }

    /// Under Feeds: the off value of the days before a played download is
    /// deleted, the Mac's "Never delete played downloads", which dims the days.
    static var neverDeletePlayedDownloads: PhoneSettingsSwitch {
        let wording = FeedThresholdWording.deleteDownloadsAfterPlaying
        return PhoneSettingsSwitch(title: wording.offTitle, hint: wording.offHint, showsHintAsCaption: true)
    }

    /// The Mac's automatic refresh alert and hint.
    static var feedAlert: PhoneSettingsSwitch {
        PhoneSettingsSwitch(title: FeedSettingsWording.refreshAlert, hint: FeedSettingsWording.refreshAlertHint)
    }

    /// Include the refusal in the label even when VoiceOver hints are off.
    static func feedNotifications(refused: Bool) -> PhoneSettingsSwitch {
        let title = PhoneSettingsWording.backgroundNotifications
        let label = refused ? SentenceWording.commaJoined([title, PhoneSettingsWording.notificationsOff]) : title
        return PhoneSettingsSwitch(title: title, label: label, hint: FeedSettingsWording.notificationsHint)
    }

    /// Under Feeds: the iPhone's own "Download on cellular" (FR53, phase F3).
    static var downloadFeedsOnCellular: PhoneSettingsSwitch {
        PhoneSettingsSwitch(
            title: PhoneSettingsWording.downloadOnCellular,
            hint: PhoneSettingsWording.downloadOnCellularHint,
            showsHintAsCaption: true
        )
    }

    /// Only the sync warning applies here. The Mac offers to keep files
    /// in the library folder and the iPhone uses Recently Deleted.
    static var confirmBeforeRemoving: PhoneSettingsSwitch {
        PhoneSettingsSwitch(title: Words.confirmBeforeRemoving.title, hint: RemovalWording.syncExplanation)
    }
}

// MARK: - A Number With an Off Value (FR53, phase F2)

/// One of the feed reader's number settings that has an off value, as the
/// phone draws it: a stepper for the number, dimmed while the setting is off,
/// and after it a switch for the off value. The rules are the Mac's
/// (`FeedThresholdControl`): the number shown while off is the last one, or
/// the default, and turning the switch off again restores it.
struct PhoneFeedThreshold: Sendable {
    /// The setting's range, off value, and default.
    let rule: ThresholdSettingRule

    /// Whether `value` switches the setting off.
    func isOff(_ value: Int) -> Bool {
        FeedThresholdControl.isOff(value, rule: rule)
    }

    /// The number the stepper shows for `value`: the value itself, or, while
    /// the setting is off, the number `remembered` from before it was turned
    /// off, or the default when there is none.
    func shownNumber(_ value: Int, remembered: Int?) -> Double {
        Double(FeedThresholdControl.shownNumber(value, remembering: remembered ?? rule.defaultValue, rule: rule))
    }

    /// The value to store for the stepper's `number`, validated as a stored
    /// one is, so it never leaves the range.
    func value(forNumber number: Double) -> Int {
        rule.validated(Int(number.rounded()))
    }

    /// The value to store as the switch becomes `off`: the off value, or the
    /// number `remembered`, the default when there is none.
    func value(off: Bool, remembered: Int?) -> Int {
        FeedThresholdControl.value(off: off, remembering: remembered ?? rule.defaultValue, rule: rule)
    }
}

// MARK: - Voices

/// What the Voice row offers, and what it says.
struct PhoneSettingsVoiceOffer {
    /// The voices to choose from, each by its identifier, in the order given.
    let choices: [PhoneChoice<String>]
    /// The row's value: the current voice, or the sentence for no voices.
    let rowValue: String
    /// Whether the row opens its sheet. It doesn't when there is nothing to
    /// choose: it stays in its place, dimmed, saying why, so nothing moves.
    let canOpen: Bool

    /// - Parameters:
    ///   - current: The voice chosen, or nil when it names no voice here.
    ///   - unoffered: What is said of a voice chosen that isn't here
    ///     (`SettingsViewModel.unofferedVoiceLabel`).
    ///   - forLanguage: The voices of the language chosen.
    ///   - installed: Every voice, of any language.
    ///   - hasListed: Whether the voices have been listed yet. Before the
    ///     first list arrives, an empty list means nothing, so the row still
    ///     opens, and its sheet fills as the list arrives.
    init(
        current: VoiceOption?,
        unoffered: String? = nil,
        forLanguage: [VoiceOption],
        installed: [VoiceOption],
        hasListed: Bool
    ) {
        let usableForLanguage = forLanguage.offered(onPhone: true)
        // A language with no voices of its own still offers the other
        // languages' voices. Saying none are installed would be false, and a
        // sheet with nothing in it would be a dead end.
        let offered = usableForLanguage.isEmpty ? installed.offered(onPhone: true) : usableForLanguage
        let hasNothingToOffer = hasListed && offered.isEmpty

        choices = offered.map { PhoneChoice(id: $0.identifier, label: $0.choiceLabel) }
        canOpen = !hasNothingToOffer
        rowValue = hasNothingToOffer ? BookSettingsWording.noVoices : current?.choiceLabel ?? unoffered ?? ""
    }
}

// MARK: - The Screen's Other Decisions

/// The screen's decisions that belong to no one row.
enum PhoneSettingsModel {
    // MARK: Language

    /// A language's name, as the Language row and its choices say it: "All"
    /// for the empty code, otherwise the name in `locale`, or the code itself
    /// when the system has no name for it.
    static func languageName(_ code: String, locale: Locale = InterfaceLanguage.current.locale) -> String {
        code.isEmpty ? Words.allLanguages.title : locale.localizedString(forLanguageCode: code) ?? code
    }

    /// The Language row's choices: "All", whose code is empty, then the
    /// languages offered, in the Mac's order.
    static func languageChoices(_ languages: [String], locale: Locale = InterfaceLanguage.current.locale) -> [PhoneChoice<String>] {
        ([""] + languages).map { PhoneChoice(id: $0, label: languageName($0, locale: locale)) }
    }

    /// Makes `code` the language chosen and offers its voices, as the Mac's
    /// Language picker does. The voice chosen stays, as on the Mac: a language
    /// only narrows what is offered.
    @MainActor
    static func chooseLanguage(_ code: String, in settings: SettingsViewModel) {
        settings.selectedLanguage = code
        settings.refreshVoices()
    }

    // MARK: Fixed Lists

    /// Settings includes Page for books that have pages. The reader filters
    /// it again against the actual book.
    static let textNavigationUnits = PlaybackSkipUnitPolicy.offered(isAudioBook: false, hasSeveralPages: true)
    static let audioNavigationUnits = PlaybackSkipUnitPolicy.offered(isAudioBook: true, hasSeveralPages: true)

    /// The two Settings rows and their four choices use the reader's defaults.
    @MainActor
    static func skipSteps(isAudio: Bool, secondary: Bool = false, in preferences: UserDefaults) -> PhoneSkipPair {
        PhoneDefaults.skipPair(
            isAudio: isAudio, offered: isAudio ? audioNavigationUnits : textNavigationUnits,
            in: preferences, secondary: secondary
        )
    }

    /// The forward choice for text books.
    @MainActor
    static func textNavigationUnit(in preferences: UserDefaults) -> SkipUnit {
        skipSteps(isAudio: false, in: preferences).forward
    }

    /// The forward choice for audiobooks.
    @MainActor
    static func audioNavigationUnit(in preferences: UserDefaults) -> SkipUnit {
        skipSteps(isAudio: true, in: preferences).forward
    }

    /// The Navigation unit for text books row's choices.
    static var textNavigationUnitChoices: [PhoneChoice<SkipUnit>] { choices(of: textNavigationUnits, titled: \.title) }

    /// The Navigation unit for audiobooks row's choices.
    static var audioNavigationUnitChoices: [PhoneChoice<SkipUnit>] { choices(of: audioNavigationUnits, titled: \.title) }

    /// All three leading article choices in the Mac's order.
    static var leadingArticleChoices: [PhoneChoice<LeadingArticles>] {
        choices(of: LeadingArticles.allCases, titled: LeadingArticleWording.name)
    }

    /// The deadline that will apply to future removals on this phone.
    static var retentionChoices: [PhoneChoice<BookRetention>] {
        choices(of: BookRetention.allCases, titled: RecentlyDeletedWording.duration)
    }

    /// The Rewind to row's choices, in the Mac's order.
    static var rewindChoices: [PhoneChoice<RewindUnit>] { choices(of: RewindUnit.allCases, titled: \.title) }

    /// The When book ends row's choices, in the Mac's order.
    static var endOfBookChoices: [PhoneChoice<EndOfBookBehavior>] { choices(of: EndOfBookBehavior.allCases, titled: \.title) }

    /// Book content's heights, shortest first (FR54).
    static var bookContentHeightChoices: [PhoneChoice<PhoneBookContentHeight>] {
        choices(of: PhoneBookContentHeight.allCases, titled: \.title)
    }

    /// A choice for each of `cases`, named by its localized title, as the
    /// Mac's pickers name them (a raw value is what is stored, never shown).
    private static func choices<Choice: Hashable>(of cases: [Choice], titled title: (Choice) -> String) -> [PhoneChoice<Choice>] {
        cases.map { PhoneChoice(id: $0, label: title($0)) }
    }

    // MARK: Braille

    /// The braille tables a braille file may be read with, in groups, one for each language, as the Mac's Braille tab groups
    /// its own (`BrailleTableCatalog.languages(of:)`: English first, then the others by their names in the interface
    /// language): every table that reads braille back, never one that only writes it (FR40). Each table is one choice, whose
    /// label is what VoiceOver reads for its row: the code, how far it contracts, and its language, such as "Unified English
    /// Braille, contracted (Grade 2), in English". `codes` is the codes offered, which a test may give its own.
    static func brailleTableGroups(
        codes: [BrailleCode] = BrailleTableCatalog.offeredCodes
    ) -> [PhoneChoiceGroup<String>] {
        BrailleTableCatalog.languages(of: codes).map { language in
            PhoneChoiceGroup(
                id: language.id,
                title: language.name,
                choices: language.codes.flatMap(\.tables).map { table in
                    PhoneChoice(id: table.id, label: BrailleTableCatalog.description(of: table, language: language.name))
                }
            )
        }
    }

    /// What the Braille code row says as its value: the table in use in words (`BrailleTableCatalog.description(ofTableID:)`),
    /// and its language, as its choice does.
    /// `stored` is the value as stored, which the lists may spell otherwise (a Mac's `mac:fr-bfu-g2.ctb`:
    /// `BrailleTableCatalog.listedID(forStored:)`), and a table that only writes braille is found among the export codes.
    static func brailleTableValue(_ stored: String) -> String {
        let id = BrailleTableCatalog.listedID(forStored: stored)
        guard let table = BrailleTableCatalog.table(withID: id) else { return stored }
        let language = BrailleTableCatalog.code(of: table)
            .map { BrailleTableCatalog.languageName($0.language, indexName: table.indexName, displayName: table.displayName) }
        return BrailleTableCatalog.description(of: table, language: language)
    }

    /// The choice of the Braille code list to mark as selected for the table in use, `stored`: the id of the row the list
    /// spells it with (`BrailleTableCatalog.listedID(forStored:)`), so a Mac's `mac:fr-bfu-g2.ctb` marks the pack's row.
    static func brailleTableSelection(_ stored: String) -> String {
        BrailleTableCatalog.listedID(forStored: stored)
    }

    /// Whether the table `stored` names only writes braille (FR40), which the Braille row says under it: it keeps working,
    /// and is not among the choices for reading.
    static func brailleTableWritesOnly(_ stored: String) -> Bool {
        BrailleTableCatalog.table(withID: BrailleTableCatalog.listedID(forStored: stored))?.isPrintOnly == true
    }

    /// The braille file characters row's choices: the codes an import may be set to, by name (`BrailleFileCode.importChoices`).
    static var brailleFileCodeChoices: [PhoneChoice<String>] {
        BrailleFileCode.importChoices.map { PhoneChoice(id: $0.id, label: $0.name) }
    }

    /// The name of the braille file characters `id` names, or `id` itself for a code this app does not know.
    static func brailleFileCodeName(_ id: String) -> String {
        BrailleFileCode.importChoice(withID: id)?.name ?? id
    }

    // MARK: Feeds (FR53, phase F2)

    /// The "List and download" row's choices: the Mac's three, each titled
    /// with the number in force, as the Mac's pop-up menu titles them
    /// ("Every item listed, newest 5 downloaded"). `noun` names one feed's
    /// items, for Feed Settings' own choice (FR53, phase F4: "Every episode
    /// listed, newest 5 downloaded"); nil words them for every feed.
    static func feedItemPolicyChoices(newestCount: Int, noun: FeedWording.ItemNoun? = nil) -> [PhoneChoice<FeedItemPolicy.Choice>] {
        FeedItemPolicy.Choice.allCases.map { choice in
            PhoneChoice(id: choice, label: FeedWording.itemPolicyTitle(choice, count: newestCount, noun: noun))
        }
    }

    // MARK: What Applies Now

    /// Whether Smart mode does anything now: not while nothing is rewound.
    /// The Mac hides the switch then. On the phone it stays in place, dimmed,
    /// since controls don't appear or vanish (the spec's fifth principle).
    static func isSmartModeAvailable(rewindUnit: RewindUnit) -> Bool {
        rewindUnit != .none
    }

    /// Whether the minimum pause does anything now: only while Smart mode
    /// does and is on. Dimmed otherwise, for the same reason.
    static func isMinimumPauseAvailable(rewindUnit: RewindUnit, smartMode: Bool) -> Bool {
        isSmartModeAvailable(rewindUnit: rewindUnit) && smartMode
    }

    // MARK: Preview

    /// What Preview Voice speaks, as the Mac's does: its sentence, in the
    /// voice chosen, at the default speed and pitch. Making one plays nothing.
    @MainActor
    static func previewUtterance(voiceID: String, wordsPerMinute: Double, pitch: Double) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: Words.previewSentence)
        utterance.voice = VoiceLookup.standard.answeredVoice(.identifier(voiceID))
        utterance.rate = SpeechService.rateForWPM(wordsPerMinute)
        utterance.pitchMultiplier = Float(SpeechService.clampedPitch(pitch))
        return utterance
    }
}

/// The Storage row's task identity. Reading the existing list revision is
/// constant time even during playback in a large library. A cloud download
/// can change what is here without changing the book's row at all.
struct PhoneConvertedOriginals: Equatable, Sendable {
    private let root: URL
    private let listRevision: Int
    private let cloudRevision: Int

    /// The list cache tracks moves, replacements and additions, but ignores
    /// changes to the reader's position.
    @MainActor
    init(library: LibraryViewModel, cloudRevision: Int, root: URL = TextMouthPaths.root) {
        self.root = root
        self.listRevision = library.listCache.listRevision
        self.cloudRevision = cloudRevision
    }

    /// Take a copy-on-write snapshot of the books only when the task runs.
    /// Filter and walk on the worker, never opening audio or following links.
    @concurrent
    func bytes(in books: [Book]) async throws -> Int64 {
        try DatalessFiles.withoutDownloading {
            var total: Int64 = 0
            var seen = Set<URL>()
            let base = root.resolvingSymlinksInPath()
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey]
            let properties = Array(keys)
            for book in books {
                try Task.checkCancellation()
                guard !book.isFeedItem, book.format.isAudio, FileImportService.namesManagedPackage(book) else { continue }
                let folder = book.fileLocation.packageDirectory(inDataDirectory: base)
                    .appendingPathComponent(ImportAudioConverter.keptOriginalsFolderName, isDirectory: true)
                guard seen.insert(folder).inserted, FileManager.default.fileExists(atPath: folder.path),
                      folder.resolvingSymlinksInPath().path == folder.path,
                      // As in Export, omit hidden metadata, including iCloud stand-ins.
                      let files = FileManager.default.enumerator(
                          at: folder, includingPropertiesForKeys: properties, options: .skipsHiddenFiles
                      )
                else { continue }
                for case let file as URL in files {
                    try Task.checkCancellation()
                    guard let values = try? file.resourceValues(forKeys: keys),
                          values.isRegularFile == true, values.isSymbolicLink != true,
                          let size = values.totalFileAllocatedSize else { continue }
                    total += Int64(size)
                }
            }
            return total
        }
    }
}

/// The switch must agree with iOS, including after a trip to Settings.
/// Only an explicit press may ask. An activation while the prompt closes
/// must never replace its answer with an older read.
@MainActor
final class PhoneFeedPermission: ObservableObject {
    @Published private(set) var authorization: FeedNotificationAuthorization?
    @Published private(set) var asking = false
    private var readID = UUID()

    /// Whether this switch can deliver words with the stored preference.
    func isOn(_ preference: Bool) -> Bool {
        preference && authorization == .allowed
    }

    /// Observe without asking, even if config.json already says on.
    func refresh(_ notifier: any FeedNotifying) async {
        guard !asking else { return }
        let id = UUID()
        readID = id
        let answer = await notifier.authorization()
        if id == readID { authorization = answer }
    }

    /// The system prompt may close before VoiceOver finishes its landing.
    /// Recheck each attempt without keeping the Settings screen alive.
    func announceRefusal() {
        guard authorization == .denied else { return }
        PhoneAnnouncer.sayResult(PhoneSettingsWording.notificationsOff) { [weak self] in
            self?.authorization == .denied
        }
    }

    /// Save the setting only when the listener can receive notifications.
    func enable(_ notifier: any FeedNotifying, save: (Bool) -> Void) async {
        guard !asking else { return }
        asking = true
        readID = UUID()
        let answer = await FeedArrivals.settingTurnedOn(notifier)
        authorization = answer
        save(answer == .allowed)
        asking = false
    }
}

extension PhoneSettingsWording {
    /// The phone combines all feeds from one background check.
    static var backgroundNotifications: String {
        // Translators: Switch in Feeds; may prompt for notification permission.
        InterfaceText.line("phoneFeed.backgroundNotifications", "Allow notifications about new episodes while TextMouth is in the background")
    }

    /// Spoken as part of the switch label and visible below the switch.
    static var notificationsOff: String {
        // Translators: Switch and caption in Feeds. Settings is the iPhone Settings app.
        InterfaceText.line("phoneFeed.notificationsOff", "Notifications for TextMouth are off in iPhone Settings.")
    }

    /// Direct link to the notification settings for this app.
    static var openNotificationSettings: String {
        // Translators: Button opening notification settings in iPhone Settings app.
        InterfaceText.line("phoneFeed.openNotificationSettings", "Open Notification Settings")
    }
}
