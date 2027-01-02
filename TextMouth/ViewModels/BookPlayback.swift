import AVFoundation
import Foundation
import TextMouthBase

// BookPlayback.swift: one book's voice, speed, and pitch, and what happens at
// its end, whether a reader has the book open or not (FR112). Book Settings
// reads and sets them through it, on both apps.

/// A book's voice, speed, and pitch, and what happens when it ends: what
/// counts for it now, and one way to change it.
///
/// A reader is one (`ReaderViewModel`): what changes there is heard at once.
/// A book that no reader has open is the other (`ClosedBookPlayback`): what
/// changes is kept where that reader would have kept it, so the book plays at
/// it once it is opened. The rules below are the same for both.
@MainActor
protocol BookPlayback: AnyObject {
    /// The book as it is now.
    var book: Book { get }
    /// The places around the book with settings of their own, nearest first
    /// (FR23).
    var playbackLayers: [PlaybackLayer] { get }
    /// The library that keeps the book and those places.
    var libraryViewModel: LibraryViewModel { get }
    /// The global settings, which count where nothing else is chosen.
    var settingsViewModel: SettingsViewModel { get }
    /// Finds an installed voice by its identifier.
    var voiceLookup: VoiceLookup { get }

    /// The voice that reads the book, or would.
    var voiceInUse: AVSpeechSynthesisVoice? { get }
    /// The speed or pitch the book plays at, or would.
    func value(of slider: PlaybackScopeSlider) -> Double
    /// Changes a speed or pitch, and says so.
    func set(_ slider: PlaybackScopeSlider, to value: Double)
    /// Changes the voice, and says so.
    func setLocalVoice(_ voice: AVSpeechSynthesisVoice)
    /// Gives the book a choice of its own for when it ends, or none.
    func setLocalEndOfBookBehavior(_ behavior: EndOfBookBehavior?)

    /// Saves `choices` as the book's own.
    func keepInTheBook(_ choices: PlaybackChoices)
    /// Plays at what is set for the book now, after that changed under it.
    func applySpeechSettingsOfTheBook()
    /// Has VoiceOver say `message`.
    func announceToVoiceOver(_ message: String)
}

// MARK: - What Counts

extension BookPlayback {
    /// The value of `choice` set for this book, by the book itself or by the
    /// nearest place around it; nil where the global setting counts.
    func playbackChoice<Value>(_ choice: KeyPath<PlaybackChoices, Value?>) -> Value? {
        book.localVoiceSettings[keyPath: choice] ?? playbackLayers.nearest(choice)?.value
    }

    /// The same priority applies when a voice is still on its way.
    var localVoiceIDs: [String] {
        playbackLayers.voiceIDs(for: book)
    }

    /// The voice set for this book, by the book itself or by the nearest
    /// place around it: the first of them that is installed here, since a
    /// voice chosen on another device may not be. Nil where the global voice
    /// counts. Found without making the main thread wait long on a speech
    /// service that does not answer; a voice it names later is applied when
    /// it does (`VoiceLookup.answeredLateNotification`).
    var chosenVoice: AVSpeechSynthesisVoice? {
        for identifier in localVoiceIDs {
            if let voice = voiceLookup.answeredVoice(.identifier(identifier)) { return voice }
        }
        return nil
    }

    /// The speed an audiobook plays at: its own, else that of the nearest
    /// place around it that sets one (FR23), else the global one (FR71).
    var audioSpeedInForce: Double {
        book.effectiveAudioSpeed(fallback: playbackLayers.nearest(\.speed)?.value ?? settingsViewModel.defaultAudioSpeed)
    }

    /// The pitch an audiobook plays at, found as its speed is (FR81).
    var audioPitchInForce: Double {
        book.effectiveAudioPitch(fallback: playbackLayers.nearest(\.pitch)?.value ?? settingsViewModel.defaultAudioPitch)
    }

    /// The rule in force at this book's end: its own end behavior, else the
    /// options of its feed or plain folder, else the global setting
    /// (`EndOfBookRule.resolve`). The reading list, for a book opened from
    /// it, is asked before this.
    var endOfBookRule: EndOfBookRule {
        EndOfBookRule.resolve(
            localRawValue: book.localEndOfBookBehavior,
            options: libraryViewModel.listeningOptions(of: book),
            global: settingsViewModel.endOfBookBehavior
        )
    }

    /// The effective end-of-book behavior for this book (per-book override,
    /// else its feed's or folder's choice, else the global default).
    var effectiveEndOfBookBehavior: EndOfBookBehavior {
        endOfBookRule.behavior
    }

    /// Whether this book has local voice/speed/pitch overrides
    var hasLocalSettings: Bool {
        book.hasLocalVoiceSettings
    }
}

// MARK: - What the Listener Changes

extension BookPlayback {
    /// The place that keeps what the listener changes; nil when the book
    /// does, which keeps a setting of its own already or lies in no place
    /// that has any.
    var playbackOwner: PlaybackLayer? {
        book.keepsOwnPlayback ? nil : playbackLayers.first
    }

    /// Keeps `value`, a voice, speed, or pitch just chosen, where it belongs
    /// (`playbackOwner`), and says `words`, naming the place when one around
    /// the book has settings of its own. A place that can keep nothing now
    /// leaves it to the book: a feed whose record is only in the cloud.
    func keepPlaybackChoice<Value>(
        _ value: Value, as choice: WritableKeyPath<PlaybackChoices, Value?>, saying words: String
    ) {
        let layersBefore = playbackLayers
        readRecordOfTheFeed()
        let kind = PlaybackKind(of: book)
        let keeper: PlaybackLayer?
        if let owner = playbackOwner, var scope = libraryViewModel.playbackScope(of: owner.place), scope[kind] != nil {
            scope[kind]?[keyPath: choice] = value
            // Every reader in that place follows it, this book's among them.
            libraryViewModel.setPlaybackScope(scope, of: owner.place)
            keeper = owner
        } else {
            var own = book.localVoiceSettings
            own[keyPath: choice] = value
            keepInTheBook(own)
            // A feed whose settings were switched off on another device: as its
            // record was read, the reader went back to the global settings.
            if playbackLayers != layersBefore { applySpeechSettingsOfTheBook() }
            keeper = nil
        }
        announceToVoiceOver(playbackLayers.isEmpty ? words : PlaybackScopeWording.said(words, for: keeper))
    }

    /// Has the record of the feed around this book read now, if TextMouth has
    /// just opened and it isn't yet, so that the feed can keep a change. The
    /// places are then the record's, not what the device remembered of them.
    private func readRecordOfTheFeed() {
        // Neither a book with its own settings nor the Reading List asks the feed.
        guard !book.keepsOwnPlayback, playbackLayers.first?.place != .readingList else { return }
        var feedID = book.feedLink?.feedID
        // A book of the listener's own can lie in a feed's folder.
        if feedID == nil, case .feed(let id) = playbackLayers.first?.place { feedID = id }
        if let feedID { libraryViewModel.feeds.store.readNow(feedID) }
    }

    /// Whether the book keeps settings of its own, as the switch in its
    /// settings shows while a place around it has some. Turning it on gives
    /// the book what it plays at now, so nothing changes until the listener
    /// changes something; turning it off lets it follow the place again.
    var keepsOwnPlayback: Bool {
        get { book.keepsOwnPlayback }
        set {
            guard newValue != keepsOwnPlayback else { return }
            guard newValue else { return removeOwnPlayback() }
            var own = book.localVoiceSettings
            if book.format.isAudio {
                own.speed = value(of: .audioSpeed)
                own.pitch = value(of: .audioPitch)
            } else {
                own = PlaybackChoices(voiceID: voiceInUse?.identifier, speed: value(of: .speed), pitch: value(of: .pitch))
            }
            keepInTheBook(own)
        }
    }

    /// Takes the book's own voice, speed, and pitch from it, saves that, and
    /// plays at what counts then. Nothing is said.
    func removeOwnPlayback() {
        keepInTheBook(PlaybackChoices())
        applySpeechSettingsOfTheBook()
    }

    /// Copy the settings this book has, its own or those of a place around it,
    /// to the global ones: a text book's voice, speed, and pitch, or an
    /// audiobook's speed and pitch (`BookGlobalDefaults`, the one rule for
    /// both kinds, FR71, FR81).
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
        BookGlobalDefaults(of: book, around: playbackLayers).apply(to: settingsViewModel)
        announceToVoiceOver(book.format.isAudio
            ? VoiceAndSpeedWording.defaultAudioSettings(
                speed: AudioSpeed.spokenLabel(for: settingsViewModel.defaultAudioSpeed),
                pitch: AudioPitch.spokenLabel(for: settingsViewModel.defaultAudioPitch)
            )
            : VoiceAndSpeedWording.appliedAsGlobalDefaults)
    }

    /// Whether the book has a setting other than the global one for Save to
    /// Global Settings to copy; the playback bar's button follows it.
    var canSaveSettingsToGlobal: Bool {
        !BookGlobalDefaults(of: book, around: playbackLayers).isEmpty
    }

    /// Reset this book to use global voice, speed, and pitch settings
    func resetToGlobalSettings() {
        removeOwnPlayback()
        // An audiobook follows the global speed and pitch again (FR71, FR81).
        announceToVoiceOver(book.format.isAudio
            ? VoiceAndSpeedWording.audioSettingsReset(
                speed: AudioSpeed.spokenLabel(for: value(of: .audioSpeed)),
                pitch: AudioPitch.spokenLabel(for: value(of: .audioPitch))
            )
            : BookSettingsWording.resetDone)
    }
}

// MARK: - An Open Book

extension ReaderViewModel: BookPlayback {
    var voiceLookup: VoiceLookup { speechService.voiceLookup }

    /// A voice still on its way leaves the one that speaks until it comes.
    var voiceInUse: AVSpeechSynthesisVoice? { speechService.currentVoice }

    func value(of slider: PlaybackScopeSlider) -> Double {
        switch slider {
        case .speed: speechService.wordsPerMinute
        case .pitch: speechService.pitchMultiplier
        case .audioSpeed: audioSpeed
        case .audioPitch: audioPitch
        }
    }

    func set(_ slider: PlaybackScopeSlider, to value: Double) {
        switch slider {
        case .speed: adjustSpeed(delta: value - speechService.wordsPerMinute)
        case .pitch: adjustPitch(to: value)
        case .audioSpeed: setAudioSpeed(value)
        case .audioPitch: setAudioPitch(value)
        }
    }

    func keepInTheBook(_ choices: PlaybackChoices) {
        book.localVoiceSettings = choices
        saveLocalVoiceSettings()
    }
}

/// The readers that are open, each held only as long as it lasts, so that Book
/// Settings in the Library changes the one that has its book open (FR112).
@MainActor
final class OpenReaders {
    /// A reader, unless it has gone.
    private struct Entry { weak var reader: ReaderViewModel? }
    /// Those that opened, the newest last.
    private var entries: [Entry] = []

    /// Notes that `reader` has opened.
    func add(_ reader: ReaderViewModel) {
        entries.append(Entry(reader: reader))
    }

    /// Notes that `reader` has closed.
    func remove(_ reader: ReaderViewModel) {
        entries.removeAll { $0.reader == nil || $0.reader === reader }
    }

    /// The reader that has the book `id` open: of two windows with the same
    /// book the one that plays, or else the newer one.
    func reader(of id: UUID) -> ReaderViewModel? {
        let readers = readers(of: id)
        return readers.last { $0.isPlaybackActivelyAdvancing } ?? readers.last
    }

    /// Every reader that has the book `id` open, the newest last.
    func readers(of id: UUID) -> [ReaderViewModel] {
        entries.compactMap(\.reader).filter { $0.book.id == id && !$0.hasClosed }
    }
}

// MARK: - A Closed Book

/// A book that no reader has open. What counts for it is what a reader would
/// find as it opened it, and a change is kept as that reader would have kept
/// it: in the book's record, or in the place around the book that keeps one.
@MainActor
final class ClosedBookPlayback: BookPlayback {
    let libraryViewModel: LibraryViewModel
    let settingsViewModel: SettingsViewModel
    let voiceLookup: VoiceLookup
    /// The book as it was at first, for when it leaves the library.
    private let firstBook: Book
    /// Whether it is seen in the Reading List, whose own settings then count.
    private let isFromReadingList: Bool

    init(
        _ book: Book, in library: LibraryViewModel, settings: SettingsViewModel,
        fromReadingList isFromReadingList: Bool = false, voiceLookup: VoiceLookup = .standard
    ) {
        firstBook = book
        libraryViewModel = library
        settingsViewModel = settings
        self.isFromReadingList = isFromReadingList
        self.voiceLookup = voiceLookup
    }

    var book: Book { libraryViewModel.bookByID(firstBook.id) ?? firstBook }

    var playbackLayers: [PlaybackLayer] {
        libraryViewModel.playbackScopes.places.layers(around: book, fromReadingList: isFromReadingList)
    }

    /// The voice a reader would open with: the one set for the book, the
    /// global one, or else US English.
    var voiceInUse: AVSpeechSynthesisVoice? {
        chosenVoice ?? settingsViewModel.selectedVoice ?? voiceLookup.answeredVoice(.language(SpeechService.fallbackVoiceLanguage))
    }

    func value(of slider: PlaybackScopeSlider) -> Double {
        switch slider {
        case .speed: playbackChoice(\.speed) ?? settingsViewModel.wordsPerMinute
        case .pitch: playbackChoice(\.pitch) ?? settingsViewModel.pitchMultiplier
        case .audioSpeed: audioSpeedInForce
        case .audioPitch: audioPitchInForce
        }
    }

    func set(_ slider: PlaybackScopeSlider, to value: Double) {
        // The nearest value a reader plays at.
        let value = switch slider {
        case .speed: SettingsPolicy.wordsPerMinute.validated(value)
        case .pitch: SpeechService.clampedPitch(value)
        case .audioSpeed: AudioSpeed.normalized(value)
        case .audioPitch: AudioPitch.normalized(value)
        }
        keepPlaybackChoice(
            value, as: slider.choice,
            saying: slider == .pitch ? VoiceAndSpeedWording.pitchAnnouncement(value) : slider.words(for: value)
        )
    }

    func setLocalVoice(_ voice: AVSpeechSynthesisVoice) {
        keepPlaybackChoice(voice.identifier, as: \.voiceID, saying: VoiceAndSpeedWording.voiceChanged(to: voice.name))
    }

    func setLocalEndOfBookBehavior(_ behavior: EndOfBookBehavior?) {
        libraryViewModel.updateEndOfBookBehavior(bookID: firstBook.id, behavior: behavior?.rawValue)
    }

    func keepInTheBook(_ choices: PlaybackChoices) {
        libraryViewModel.updateLocalVoiceAndSpeed(
            bookID: firstBook.id, voiceID: choices.voiceID, wpm: choices.speed, pitch: choices.pitch
        )
    }

    /// Nothing plays.
    func applySpeechSettingsOfTheBook() {}

    func announceToVoiceOver(_ message: String) {
        VoiceOverAnnouncer.announce(message)
    }
}
