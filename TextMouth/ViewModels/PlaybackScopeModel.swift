import Combine
import Foundation
import TextMouthBase

// PlaybackScopeModel.swift: what Feed Info, Folder Settings, and the Reading
// List's settings show and change of a place's own voice, speed, and pitch
// (FR23), on both apps. `PlaybackScopeControls` draws it.

/// A speed or a pitch that a place can have of its own, as its slider: one
/// place for the words, limits, and steps, which are those of the same slider
/// in a book's own sheet and in Settings.
enum PlaybackScopeSlider: CaseIterable, Hashable, Sendable {
    /// The speed and the pitch of a book read aloud.
    case speed, pitch
    /// The speed and the pitch of a recording.
    case audioSpeed, audioPitch

    /// The sliders of `kind`, in the order they stand.
    static func of(_ kind: PlaybackKind) -> [PlaybackScopeSlider] {
        allCases.filter { $0.kind == kind }
    }

    /// The kind of playback the slider is for.
    var kind: PlaybackKind {
        switch self {
        case .speed, .pitch: .speech
        case .audioSpeed, .audioPitch: .audio
        }
    }

    /// Where a place keeps the slider's value.
    var choice: WritableKeyPath<PlaybackChoices, Double?> {
        switch self {
        case .speed, .audioSpeed: \.speed
        case .pitch, .audioPitch: \.pitch
        }
    }

    /// The global setting the slider's value stands in for, and its limits.
    var rule: NumericSettingRule {
        switch self {
        case .speed: SettingsPolicy.wordsPerMinute
        case .pitch: SettingsPolicy.pitchMultiplier
        case .audioSpeed: SettingsPolicy.defaultAudioSpeed
        case .audioPitch: SettingsPolicy.defaultAudioPitch
        }
    }

    /// How far one step moves the slider.
    @MainActor
    var step: Double {
        switch self {
        case .speed: PhoneVoiceModel.speedStep
        case .pitch: PhoneVoiceModel.pitchStep
        case .audioSpeed: AudioSpeed.fineStep
        case .audioPitch: AudioPitch.step
        }
    }

    /// What VoiceOver calls the slider.
    var label: String {
        switch self {
        case .speed: ReaderViewWording.speedTitle
        case .pitch: ReaderViewWording.pitchTitle
        case .audioSpeed: BookSettingsWording.audioSpeedLabel
        case .audioPitch: BookSettingsWording.audioPitchLabel
        }
    }

    /// The slider's hint: the step, for the two whose value doesn't make it
    /// plain, as in a book's own sheet.
    var hint: String {
        switch self {
        case .speed, .pitch: ""
        case .audioSpeed: AudioSpeed.stepHint(AudioSpeed.fineStep)
        case .audioPitch: AudioPitch.stepHint(AudioPitch.step)
        }
    }

    /// `value` as VoiceOver says it: "200 words per minute".
    func words(for value: Double) -> String {
        switch self {
        case .speed: PlaybackControlsWording.wordsPerMinute(Int(value))
        case .pitch: SpeechService.pitchLabel(value)
        case .audioSpeed: AudioSpeed.spokenLabel(for: value)
        case .audioPitch: AudioPitch.spokenLabel(for: value)
        }
    }
}

/// The voice, speed, and pitch one place has of its own, for the controls
/// that show and change them. Every value is read from the library each time,
/// so a change made while reading, or on another device, shows; every change
/// is saved as it is made.
///
/// Switching a kind on chooses nothing yet, so nothing sounds different: each
/// control shows what already counts there and where it is set, "200 words per
/// minute, the global setting", until the listener chooses.
@MainActor
final class PlaybackScopeModel: ObservableObject {
    /// The feed, the folder, or the Reading List the settings are of.
    let place: PlaybackPlace
    /// The library, which reads and saves them.
    let library: LibraryViewModel
    /// The global settings, which count where no place chooses.
    @Published private var globals: [PlaybackKind: PlaybackChoices]
    /// The installed voices, in the catalog's order: a list of the model's
    /// own, so a slider's every step doesn't describe them all again.
    @Published var voices: [PhoneVoiceOption]
    /// The language the listener chose to list voices of; nil until they do.
    @Published private var chosenLanguage: String?
    /// Whether books lost settings of their own here, so that the button that
    /// did it stays, dimmed, under VoiceOver's cursor.
    @Published private(set) var hasRemovedAny = false
    /// What each kind had when it was switched off here, given back if it is
    /// switched on again before the sheet closes: a switch pressed by mistake
    /// loses nothing.
    private var setAside: [PlaybackKind: PlaybackChoices] = [:]
    /// Says something once the question it answers has closed; tests listen.
    var announceAfterClosing: @MainActor (String) -> Void = { VoiceOverAnnouncer.announceAfterSheetCloses($0, from: nil) }
    /// Where the installed voices are listed.
    private let catalog: VoiceCatalog

    /// The settings of `place` in `library`; `defaults` holds the global ones,
    /// and `catalog` the installed voices.
    init(place: PlaybackPlace, library: LibraryViewModel, defaults: UserDefaults, catalog: VoiceCatalog = .shared) {
        self.place = place
        self.library = library
        self.catalog = catalog
        voices = Self.voices(in: catalog)
        globals = Self.globals(in: defaults)
        // Settings can stay open beside the sheet, and may save from any queue.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .receive(on: DispatchQueue.main)
            .map { _ in Self.globals(in: defaults) }
            .removeDuplicates()
            .assign(to: &$globals)
        catalog.didList.map { Self.voices(in: catalog) }.assign(to: &$voices)
        catalog.loadIfNeeded()
    }

    /// The global voice, speed, and pitch that `defaults` holds, for each
    /// kind of playback.
    private nonisolated static func globals(in defaults: UserDefaults) -> [PlaybackKind: PlaybackChoices] {
        var globals: [PlaybackKind: PlaybackChoices] = [
            .speech: PlaybackChoices(voiceID: defaults.string(forKey: SpeechExportVoiceSettings.globalVoiceKey))
        ]
        for slider in PlaybackScopeSlider.allCases {
            globals[slider.kind, default: PlaybackChoices()][keyPath: slider.choice] = slider.rule.storedValue(in: defaults)
        }
        return globals
    }

    /// The voices of `catalog` a place can be given: on the iPhone no Personal
    /// Voice, which the app can't speak with there.
    private static func voices(in catalog: VoiceCatalog) -> [PhoneVoiceOption] {
        catalog.voices.map(PhoneVoiceOption.init).filter { !ThisDevice.isPhone || !$0.isPersonalVoice }
    }

    // MARK: - The Switches

    /// The kinds of playback the sheet offers a switch for: `offered`, what
    /// the place's items are, and any it already has settings for.
    func kinds(offering offered: [PlaybackKind]) -> [PlaybackKind] {
        PlaybackKind.allCases.filter { offered.contains($0) || isOn($0) }
    }

    /// What the place has chosen for `kind`; nil while that is switched off.
    private func own(_ kind: PlaybackKind) -> PlaybackChoices? {
        library.playbackScope(of: place)?[kind]
    }

    /// Whether the place has settings of its own for `kind`.
    func isOn(_ kind: PlaybackKind) -> Bool {
        own(kind) != nil
    }

    /// Switches the place's own settings for `kind` on or off.
    func setOn(_ kind: PlaybackKind, _ isOn: Bool) {
        guard isOn != self.isOn(kind) else { return }
        let switchedOff = own(kind)
        var scope = library.playbackScope(of: place) ?? PlaybackScope()
        scope[kind] = isOn ? setAside[kind] ?? PlaybackChoices() : nil
        setAside[kind] = switchedOff
        library.setPlaybackScope(scope, of: place)
    }

    /// Saves what `edit` makes of the place's choices for `kind`; does
    /// nothing while that is switched off.
    private func change(_ kind: PlaybackKind, _ edit: (inout PlaybackChoices) -> Void) {
        guard var scope = library.playbackScope(of: place), var choices = scope[kind] else { return }
        edit(&choices)
        scope[kind] = choices
        library.setPlaybackScope(scope, of: place)
    }

    // MARK: - The Speeds and Pitches

    /// The value of `slider` that counts in the place, and where it is set.
    private func inForce(_ slider: PlaybackScopeSlider) -> (value: Double, isOwn: Bool, layer: PlaybackLayer?) {
        if let value = own(slider.kind)?[keyPath: slider.choice] { return (value, true, nil) }
        if let outer = library.playbackLayers(outside: place, for: slider.kind).nearest(slider.choice) {
            return (outer.value, false, outer.layer)
        }
        return (globals[slider.kind]?[keyPath: slider.choice] ?? slider.rule.defaultValue, false, nil)
    }

    /// Where `slider` stands: at the place's own value, or at the one that
    /// counts while it has none.
    func value(of slider: PlaybackScopeSlider) -> Double {
        inForce(slider).value
    }

    /// The value as VoiceOver says it, with where it is set while the place
    /// has none: "200 words per minute, the global setting".
    func words(of slider: PlaybackScopeSlider) -> String {
        let (value, isOwn, layer) = inForce(slider)
        let words = slider.words(for: value)
        return isOwn ? words : PlaybackScopeWording.value(words, setBy: layer)
    }

    /// Makes `value` the place's own, once `slider` moves from where it is.
    func set(_ slider: PlaybackScopeSlider, to value: Double) {
        guard value != self.value(of: slider) else { return }
        change(slider.kind) { $0[keyPath: slider.choice] = value }
    }

    // MARK: - The Voice

    /// The place's own voice, by its identifier; nil where it has none, and
    /// the voice set further out reads.
    var voiceID: String? {
        get { own(.speech)?.voiceID }
        set {
            guard newValue != voiceID else { return }
            change(.speech) { $0.voiceID = newValue }
        }
    }

    /// Whether the installed voices are known: until they are, the voice
    /// chosen can't be told from one that isn't installed.
    var knowsVoices: Bool { catalog.isLoaded }

    /// The installed voice that reads where the place has none of its own,
    /// and the place that sets it; no voice where none was chosen or the one
    /// chosen is not installed, and the system's own reads.
    private var outerVoice: (voice: PhoneVoiceOption?, layer: PlaybackLayer?) {
        for layer in library.playbackLayers(outside: place, for: .speech) {
            // One that isn't installed here is passed over, as a reader does.
            if let voice = voices.first(where: { $0.identifier == layer.choices.voiceID }) { return (voice, layer) }
        }
        return (voices.first { $0.identifier == globals[.speech]?.voiceID }, nil)
    }

    /// The language the voices are listed for, by its two letters, or "" for
    /// every one: the voice's that reads here, until the listener chooses.
    var language: String {
        get {
            let reads = voices.first { $0.identifier == voiceID } ?? outerVoice.voice
            return chosenLanguage ?? PhoneVoiceModel.openingLanguage(currentVoiceLanguage: reads?.language)
        }
        set { chosenLanguage = newValue }
    }

    /// The Language choices, as a book's own sheet has them.
    var languageChoices: [PhoneChoice<String>] {
        PhoneVoiceModel(installed: voices, selectedLanguage: language).languageChoices()
    }

    /// The Voice choices: first no voice of the place's own, naming the one
    /// that reads then, and after it the voices of `language`. The place's
    /// own is always among them, so the control never stands on nothing.
    var voiceChoices: [PhoneChoice<String?>] {
        let (outer, layer) = outerVoice
        let unset = PlaybackScopeWording.unsetVoice(outer?.name ?? PlaybackScopeWording.systemVoice, setBy: layer)
        var choices = [PhoneChoice<String?>(id: nil, label: unset)]
        if let voiceID, !voices.contains(where: { $0.identifier == voiceID }) {
            choices.append(PhoneChoice(id: voiceID, label: PlaybackScopeWording.missingVoice))
        }
        let language = self.language
        for voice in voices where voice.language.hasPrefix(language) || voice.identifier == voiceID {
            choices.append(PhoneChoice(id: voice.identifier, label: voice.choiceLabel))
        }
        return choices
    }

    // MARK: - Books With Settings of Their Own

    /// The books that don't follow the place's settings, as its question
    /// names them, so that what was asked about is what is removed.
    struct Exceptions: Equatable {
        /// The books, by ID.
        let bookIDs: Set<UUID>
        /// How many of each sort there are: "2 books, 5 episodes".
        let count: String
    }

    /// The books here that keep settings of their own; nil while none does,
    /// unless some have just lost them here, when the count says "0 books".
    var exceptions: Exceptions? {
        let books = library.booksKeepingTheirOwn(in: place)
        guard !books.isEmpty || hasRemovedAny else { return nil }
        return Exceptions(bookIDs: Set(books.map(\.id)), count: CountWording.listItems(of: books))
    }

    /// Takes the settings the books of `exceptions` keep of their own from
    /// them, and says how many lost any once the question has closed.
    func removeOwnSettings(of exceptions: Exceptions) {
        let removed = library.removeOwnPlayback(ofBooks: exceptions.bookIDs)
        guard !removed.isEmpty else { return }
        hasRemovedAny = true
        announceAfterClosing(PlaybackScopeWording.removed(CountWording.listItems(of: removed)))
    }
}

extension PlaybackKind {
    /// The kinds of playback a feed's items have, by what they are called: a
    /// feed that mixes episodes and articles has both.
    static func kinds(of noun: FeedWording.ItemNoun) -> [PlaybackKind] {
        switch noun {
        case .episode: [.audio]
        case .article: [.speech]
        case .item: allCases
        }
    }
}
