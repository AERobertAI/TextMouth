import Foundation
import TextMouthBase

// PlaybackScope.swift: the voice, speed, and pitch that a feed, a folder, or
// the Reading List keeps of its own (FR23). They stand between a book's own
// settings and the global ones: `PlaybackPlaces` says which of them count for
// a book, and `LibraryViewModel.setPlaybackScope(_:of:)` saves them.

/// The two kinds of playback, whose settings are kept apart, since a speed
/// means something else in each.
enum PlaybackKind: String, CaseIterable, Sendable {
    /// A book read aloud by a voice: its speed is in words a minute.
    case speech
    /// A recording: its speed is a multiple of the recording's own.
    case audio

    /// The kind `book` plays as.
    init(of book: Book) {
        self = book.format.isAudio ? .audio : .speech
    }
}

/// A voice, a speed, and a pitch, each nil where it is left to the next place
/// out: what a book keeps of its own (`Book.localVoiceSettings`), or what a
/// place around it does for one kind (`PlaybackScope`).
struct PlaybackChoices: Codable, Hashable, Sendable {
    /// The voice's identifier. A recording has no use for one.
    var voiceID: String? {
        didSet { unreadable.choose(voiceID.map { .string($0) }, CodingKeys.voiceID) }
    }
    /// The speed: words a minute for a voice, a multiple for a recording.
    var speed: Double? {
        didSet { unreadable.choose(speed.map { .number($0) }, CodingKeys.speed) }
    }
    /// The pitch, as a multiple of the voice's or the recording's own.
    var pitch: Double? {
        didSet { unreadable.choose(pitch.map { .number($0) }, CodingKeys.pitch) }
    }
    /// What a later TextMouth saved here that this one can't use, kept until
    /// the listener chooses another.
    private(set) var unreadable = UnreadableFields()

    /// The given choices; no argument leaves all three to the next place out.
    init(voiceID: String? = nil, speed: Double? = nil, pitch: Double? = nil) {
        self.voiceID = voiceID
        self.speed = speed
        self.pitch = pitch
    }

    /// Whether nothing is chosen, so the next place out decides all three.
    var isEmpty: Bool { voiceID == nil && speed == nil && pitch == nil }

    /// These choices with the speed and the pitch brought into the range
    /// their kind has, as a book's own are (`SettingsPolicy`), and left out
    /// where they can't be one, as zero can't.
    func validated(for kind: PlaybackKind) -> PlaybackChoices {
        let validSpeed = speed.flatMap { SettingsPolicy.validatedLocalSpeed($0, isAudio: kind == .audio) }
        let validPitch = pitch.flatMap(SettingsPolicy.validatedLocalPitch)
        // Assigned only when they differ, so what is kept beside them stays.
        var valid = self
        if validSpeed != speed { valid.speed = validSpeed }
        if validPitch != pitch { valid.pitch = validPitch }
        return valid
    }

    // MARK: Coding

    /// The stored keys.
    private enum CodingKeys: String, CodingKey {
        case voiceID, speed, pitch
    }

    /// Reads saved choices. A key that is missing, or holds what this
    /// TextMouth can't use, reads as no choice; a value that is not an object
    /// is refused, and its scope then reads it as off (`PlaybackScope`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var kept = UnreadableFields()
        self.init(
            voiceID: try kept.read(String.self, .voiceID, in: container),
            speed: try kept.read(Double.self, .speed, in: container),
            pitch: try kept.read(Double.self, .pitch, in: container)
        )
        try kept.keepExtras(CodingKeys.self, from: decoder)
        // Last, as a choice set now would take the place of what was kept.
        unreadable = kept
    }

    /// Writes the choices made, and nothing for the others.
    func encode(to encoder: Encoder) throws {
        if let whole = unreadable.whole { return try whole.encode(to: encoder) }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try unreadable.write(voiceID, .voiceID, to: &container)
        try unreadable.write(speed, .speed, to: &container)
        try unreadable.write(pitch, .pitch, to: &container)
    }
}

/// The settings a feed, a folder, or the Reading List has of its own, for
/// each kind of playback apart. A kind that is present is switched on, even
/// with nothing chosen yet; a place with neither stores no scope at all, so a
/// library that doesn't use this is saved exactly as it was.
///
/// Read leniently, as `ListeningOptions` is: a damaged scope reads as off,
/// and never makes a feed's record or the library unreadable.
struct PlaybackScope: Codable, Hashable, Sendable {
    /// For books read aloud, or nil while that is switched off.
    var speech: PlaybackChoices? {
        didSet { unreadable.choose(speech.map { SyncValueCoding.json($0) }, CodingKeys.speech) }
    }
    /// For recordings, or nil while that is switched off.
    var audio: PlaybackChoices? {
        didSet { unreadable.choose(audio.map { SyncValueCoding.json($0) }, CodingKeys.audio) }
    }
    /// What a later TextMouth saved here that this one can't use.
    private(set) var unreadable = UnreadableFields()

    /// A scope with the kinds given switched on; no argument is one that is off.
    init(speech: PlaybackChoices? = nil, audio: PlaybackChoices? = nil) {
        self.speech = speech
        self.audio = audio
    }

    /// The choices for `kind`; nil is switched off.
    subscript(kind: PlaybackKind) -> PlaybackChoices? {
        get { kind == .audio ? audio : speech }
        set {
            switch kind {
            case .speech: speech = newValue
            case .audio: audio = newValue
            }
        }
    }

    /// Whether either kind is switched on.
    var isOn: Bool { speech != nil || audio != nil }

    /// The scope as a place stores it: nil when it is off and holds nothing
    /// of a later TextMouth's, so nothing is written for it.
    var stored: PlaybackScope? { isOn || !unreadable.isEmpty ? self : nil }

    // MARK: Coding

    /// The stored keys.
    private enum CodingKeys: String, CodingKey {
        case speech, audio
    }

    /// Reads a saved scope; a kind that can't be read is off.
    init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
            self.init()
            unreadable.whole = try JSONValue(from: decoder)
            return
        }
        var kept = UnreadableFields()
        self.init(
            speech: try kept.read(PlaybackChoices.self, .speech, in: container)?.validated(for: .speech),
            audio: try kept.read(PlaybackChoices.self, .audio, in: container)?.validated(for: .audio)
        )
        try kept.keepExtras(CodingKeys.self, from: decoder)
        unreadable = kept
    }

    /// Writes the kinds that are switched on.
    func encode(to encoder: Encoder) throws {
        if let whole = unreadable.whole { return try whole.encode(to: encoder) }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try unreadable.write(speech, .speech, to: &container)
        try unreadable.write(audio, .audio, to: &container)
    }
}
