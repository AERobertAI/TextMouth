import AVFoundation
import Foundation

// MARK: - The Voice, Speed, and Pitch

/// The voice, speed, and pitch a text book is read with, which a speech
/// export (FMT43) speaks it into a file with: the book's own where it has
/// them, else its feed's or its folder's (FR23), else the global ones, chosen
/// as a reader chooses them when it opens the book
/// (`ReaderViewModel.applyLocalSpeechOverrides()` over what
/// `SpeechService.init(userDefaults:)` reads).
struct SpeechExportVoiceSettings: Equatable, Sendable {
    /// The identifier of the voice that speaks, or nil when no voice at all
    /// is installed to speak.
    var voiceIdentifier: String?
    /// The speed, in words per minute.
    var wordsPerMinute: Double
    /// The pitch multiplier; 1 is the voice's own pitch.
    var pitch: Double

    /// The preference holding the global voice's identifier: the key
    /// `SpeechService` reads at launch and writes when a voice is chosen
    /// (`selectVoice(_:)`), and the one the Settings model,
    /// `SettingsViewModel`, keeps its `selectedVoiceID` under.
    static let globalVoiceKey = "selectedVoiceID"

    /// Take the preferences before leaving the main actor. Only these values
    /// cross to the queue that waits for the voice service.
    static func global(in defaults: UserDefaults) -> Self {
        Self(
            voiceIdentifier: defaults.string(forKey: globalVoiceKey),
            wordsPerMinute: SettingsPolicy.wordsPerMinute.storedValue(in: defaults),
            pitch: SettingsPolicy.pitchMultiplier.storedValue(in: defaults)
        )
    }

    /// The voice, speed, and pitch `book` is read with, as a reader applies
    /// them:
    /// - the voice: the first installed of the book's own, those of the
    ///   places around it, and the global voice; else `fallback()`, the voice
    ///   `SpeechService` falls back to.
    /// - the speed: the book's own or the nearest place's when it is a
    ///   number, held to the speeds
    ///   Settings offers, as `SpeechService.setSpeedRealtime(_:)` holds it;
    ///   else the global speed, validated as Settings validates it. An
    ///   audiobook's speed is a playback rate, never words per minute,
    ///   so it is passed over, as a reader passes it over.
    /// - the pitch: the book's own or the nearest place's when it is a
    ///   number, held to the pitches
    ///   both speech engines take (`SpeechService.clampedPitch(_:)`); else
    ///   the global pitch, validated likewise. An audiobook's pitch is
    ///   its audio's (FR81), never a voice's, so it is passed over too, as a
    ///   reader passes it over (`applyLocalSpeechOverrides()`).
    /// - Parameters:
    ///   - book: The book.
    ///   - layers: The places around it with settings of their own, nearest
    ///     first (`PlaybackPlaces.layers(around:fromReadingList:)`).
    ///   - global: The global voice, speed, and pitch from preferences.
    ///   - isInstalled: Whether a voice with an identifier is installed;
    ///     tests pass their own.
    ///   - fallback: The identifier of the voice that speaks when neither
    ///     the book's voice nor the global one is installed, or nil when
    ///     there is none; tests pass their own.
    static func of(
        _ book: Book,
        around layers: [PlaybackLayer] = [],
        global: Self,
        isInstalled: (String) -> Bool = SpeechExportVoiceInfo.isInstalled,
        fallback: () -> String? = SpeechExportVoiceInfo.fallbackIdentifier
    ) -> SpeechExportVoiceSettings {
        // The book's voice comes first and the global one last; the first
        // of them installed speaks.
        let chosenVoices = layers.voiceIDs(for: book, global: global.voiceIdentifier)
        let speeds = SettingsPolicy.wordsPerMinute.range
        return SpeechExportVoiceSettings(
            voiceIdentifier: chosenVoices.first(where: isInstalled) ?? fallback(),
            wordsPerMinute: setting(
                book.format.isAudio ? [] : [book.localWPM, layers.nearest(\.speed)?.value],
                heldBy: { min(max($0, speeds.lowerBound), speeds.upperBound) },
                otherwise: global.wordsPerMinute
            ),
            pitch: setting(
                book.format.isAudio ? [] : [book.localPitch, layers.nearest(\.pitch)?.value],
                heldBy: SpeechService.clampedPitch,
                otherwise: global.pitch
            )
        )
    }

    /// The first of `chosen`, a book's own value and the nearest place's,
    /// that is a finite number, held by `hold`; otherwise the global
    /// preference (its default when nothing usable is stored).
    private static func setting(
        _ chosen: [Double?],
        heldBy hold: (Double) -> Double,
        otherwise global: Double
    ) -> Double {
        guard let value = chosen.compactMap({ $0 }).first(where: \.isFinite) else { return global }
        return hold(value)
    }
}

// MARK: - An Installed Voice

/// What a speech export needs to know of an installed voice: its name, for
/// the Export dialog and its refusals, and whether it is a Personal Voice,
/// which macOS speaks aloud but never into a file. It is read from the
/// voice's description alone: nothing here speaks, or asks to use a
/// Personal Voice.
struct SpeechExportVoiceInfo: Equatable, Sendable {
    /// The voice's identifier.
    let identifier: String
    /// The voice's name, as Settings and Book Settings show it.
    let name: String
    /// Whether the voice is a Personal Voice, one the user made of their own
    /// voice.
    let isPersonalVoice: Bool
    /// The installed voice supplies the language for equations.
    var language: String?

    /// The installed voice with `identifier`, or nil when no installed voice
    /// has it.
    static func installed(_ identifier: String) -> SpeechExportVoiceInfo? {
        guard let voice = AVSpeechSynthesisVoice(identifier: identifier) else { return nil }
        return SpeechExportVoiceInfo(
            identifier: voice.identifier,
            name: voice.name,
            isPersonalVoice: voice.voiceTraits.contains(.isPersonalVoice), language: voice.language
        )
    }

    /// Whether a voice with `identifier` is installed.
    static func isInstalled(_ identifier: String) -> Bool {
        installed(identifier) != nil
    }

    /// The identifier of the voice speech falls back to when no voice chosen
    /// is installed: the system's voice for US English, as
    /// `SpeechService.init(userDefaults:)` falls back; nil when there is
    /// none.
    static func fallbackIdentifier() -> String? {
        AVSpeechSynthesisVoice(language: "en-US")?.identifier
    }
}
