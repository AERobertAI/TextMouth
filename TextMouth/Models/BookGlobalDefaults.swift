import Foundation

/// What saving a book's settings as the global defaults copies (FR71):
/// the one rule for both kinds of book, which the Mac's playback bar and
/// sheet and the iPhone's sheet all follow through
/// `ReaderViewModel.saveSettingsToGlobal()`.
///
/// - A text book's own voice, speed (words a minute), and pitch become the
///   defaults of every book without settings of its own.
/// - An audiobook's own speed, a multiple of normal (`Book.localWPM` holds it
///   for an audiobook, never words a minute), becomes the default speed of
///   every audiobook without one (`SettingsViewModel.defaultAudioSpeed`), and
///   its own pitch (`Book.localPitch`, the audio's pitch for an audiobook,
///   FR81) the default pitch of every audiobook without one
///   (`SettingsViewModel.defaultAudioPitch`). Its voice is not copied: an
///   audiobook has none.
///
/// Where the book keeps nothing of its own, what its feed, its folder, or the
/// Reading List has set for it is copied (FR23), so what the listener hears
/// becomes the default; a field is nil where neither sets one, and the global
/// default is then left as it is.
struct BookGlobalDefaults: Equatable {
    /// A text book's own voice identifier.
    var voiceID: String?
    /// A text book's own speed, in words a minute.
    var wordsPerMinute: Double?
    /// A text book's own pitch.
    var pitch: Double?
    /// An audiobook's own speed, as a multiple of normal, snapped to the
    /// grid every audio speed is on.
    var audioSpeed: Double?
    /// An audiobook's own pitch, as a multiple of its recording's, snapped
    /// to the same grid (FR81).
    var audioPitch: Double?

    /// What `book` would make the defaults: its own settings of the kind its
    /// format uses, else those of the nearest of `layers`, the places around
    /// it, and nothing of the other kind.
    init(of book: Book, around layers: [PlaybackLayer] = []) {
        let own = book.localVoiceSettings
        let speed = own.speed ?? layers.nearest(\.speed)?.value
        let pitch = own.pitch ?? layers.nearest(\.pitch)?.value
        if book.format.isAudio {
            audioSpeed = speed.map { AudioSpeed.normalized($0) }
            audioPitch = pitch.map { AudioPitch.normalized($0) }
        } else {
            voiceID = own.voiceID ?? layers.nearest(\.voiceID)?.value
            wordsPerMinute = speed
            self.pitch = pitch
        }
    }

    /// Whether the book has nothing but the global settings, so the command
    /// has nothing to do (the playback bar leaves its button out then).
    var isEmpty: Bool {
        voiceID == nil && wordsPerMinute == nil && pitch == nil && audioSpeed == nil && audioPitch == nil
    }

    /// Makes each setting the book has the global one, leaving the global
    /// settings it follows as they are. `settings` clamps
    /// each value to its own range as it takes it.
    @MainActor
    func apply(to settings: SettingsViewModel) {
        if let wordsPerMinute {
            settings.wordsPerMinute = wordsPerMinute
        }
        if let pitch {
            settings.pitchMultiplier = pitch
        }
        if let voiceID {
            settings.selectedVoiceID = voiceID
        }
        if let audioSpeed {
            settings.defaultAudioSpeed = audioSpeed
        }
        if let audioPitch {
            settings.defaultAudioPitch = audioPitch
        }
    }
}
