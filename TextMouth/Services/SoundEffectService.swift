#if os(macOS)
import AppKit
#else
import CallKit
import UIKit
#endif
import AVFoundation
import os
import TextMouthBase

/// Events that can have associated sound effects
enum SoundEvent: String, CaseIterable, Codable, Identifiable {
    case play = "Play" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case pause = "Pause" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case skipForward = "Skip Forward" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case skipBackward = "Skip Backward" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case whereAmIStart = "Where Am I (Start)" // l10n: no (stored id: config.json keeps it; `title` is shown)
    case whereAmIEnd = "Where Am I (End)" // l10n: no (stored id: config.json keeps it; `title` is shown)

    var id: String { rawValue }

    /// The event's name as the Sounds settings show and speak it. The raw
    /// value is what config.json stores and the debug log writes, and is
    /// never shown.
    var title: String {
        switch self {
        case .play:
            // Translators: Name of the playback event whose sound is chosen in Settings, Sound Effects: playing starts.
            return InterfaceText.line("common.play", "Play")
        case .pause:
            // Translators: Name of the playback event whose sound is chosen in Settings, Sound Effects: playing pauses.
            return InterfaceText.line("common.pauseEvent", "Pause")
        case .skipForward:
            // Translators: Name of the playback event whose sound is chosen in Settings, Sound Effects: skipping forward.
            return InterfaceText.line("common.skipForward", "Skip Forward")
        case .skipBackward:
            // Translators: Name of the playback event whose sound is chosen in Settings, Sound Effects: skipping backward.
            return InterfaceText.line("common.skipBackward", "Skip Backward")
        case .whereAmIStart:
            // Translators: Name of the event whose sound is chosen in Settings, Sound Effects: the Where Am I announcement starts. Where Am I is the name of a command.
            return InterfaceText.line("soundEvent.title.whereAmIStart", "Where Am I (Start)")
        case .whereAmIEnd:
            // Translators: Name of the event whose sound is chosen in Settings, Sound Effects: the Where Am I announcement ends. Where Am I is the name of a command.
            return InterfaceText.line("soundEvent.title.whereAmIEnd", "Where Am I (End)")
        }
    }
}

/// The file stem is also the stable config value. Names stay in score
/// order so each ascending cue sits next to its descending partner.
enum BundledSound: String, CaseIterable {
    case twoUp = "tm-twoUp" // l10n: no (resource and stored sound ID)
    case twoDown = "tm-twoDown" // l10n: no (resource and stored sound ID)
    case threeUp = "tm-threeUp" // l10n: no (resource and stored sound ID)
    case threeDown = "tm-threeDown" // l10n: no (resource and stored sound ID)
    case highUp = "tm-highUp" // l10n: no (resource and stored sound ID)
    case highDown = "tm-highDown" // l10n: no (resource and stored sound ID)
    case lowTone = "tm-lowTone" // l10n: no (resource and stored sound ID)
    case highTone = "tm-highTone" // l10n: no (resource and stored sound ID)
    case doubleTap = "tm-doubleTap" // l10n: no (resource and stored sound ID)
    case tripleTap = "tm-tripleTap" // l10n: no (resource and stored sound ID)
    case peak = "tm-peak" // l10n: no (resource and stored sound ID)
    case dip = "tm-dip" // l10n: no (resource and stored sound ID)

    /// Only a known resource name reaches the bundle lookup.
    var file: URL? { Bundle.main.url(forResource: rawValue, withExtension: "wav") }
}

/// Localized names for the picker and its spoken value.
enum BundledSoundWording {
    /// Describe the notes in order, independently of the event assigned.
    static func title(_ sound: BundledSound) -> String {
        switch sound {
        case .twoUp:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.twoUp", "Two notes up")
        case .twoDown:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.twoDown", "Two notes down")
        case .threeUp:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.threeUp", "Three notes up")
        case .threeDown:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.threeDown", "Three notes down")
        case .highUp:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.highUp", "High notes up")
        case .highDown:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.highDown", "High notes down")
        case .lowTone:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.lowTone", "Low tone")
        case .highTone:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.highTone", "High tone")
        case .doubleTap:
            // Translators: Name of a short sound effect in Settings: two quick identical tones. Never a touch gesture.
            return InterfaceText.line("sound.doubleTap", "Two beeps")
        case .tripleTap:
            // Translators: Name of a short sound effect in Settings: three quick identical tones. Never a touch gesture.
            return InterfaceText.line("sound.tripleTap", "Three beeps")
        case .peak:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.peak", "Up then down")
        case .dip:
            // Translators: Name of a short sound effect in Settings. Up means rising pitch and down means falling pitch.
            return InterfaceText.line("sound.dip", "Down then up")
        }
    }
}

// MARK: - Playing a Sound, Off the Main Thread

/// Fence the effects queue before the phone changes audio ownership.
/// The lock only protects bookkeeping. Never wait on audio under it (B07).
final class SoundEffectAccess: Sendable {
    static let shared = SoundEffectAccess()

    private struct State {
        var held = false
        var drains = 0
        var generation: UInt64 = 0
        var nextStopToken: UInt64 = 0
        var stopHandlers: [UInt64: @Sendable () async -> Void] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Keep new requests out for the entire recording hold.
    func setHeld(_ held: Bool) {
        state.withLock {
            $0.held = held
            if held { $0.generation &+= 1 }
        }
    }

    /// Cancel pending starts synchronously. The returned task completes
    /// only after every actor has stopped its players, including a start
    /// that passed its final permission check just before this call.
    func stopSounding() -> Task<Void, Never> {
        let handlers = state.withLock {
            $0.generation &+= 1
            $0.drains += 1
            return Array($0.stopHandlers.values)
        }
        return Task {
            for stop in handlers { await stop() }
            state.withLock { $0.drains -= 1 }
        }
    }

    /// The handler itself must await the player's stop.
    func registerStopHandler(_ handler: @escaping @Sendable () async -> Void) -> UInt64 {
        state.withLock {
            $0.nextStopToken &+= 1
            let token = $0.nextStopToken
            $0.stopHandlers[token] = handler
            return token
        }
    }

    /// Unregisters a previously registered stop callback.
    func unregisterStopHandler(_ token: UInt64) {
        state.withLock { _ = $0.stopHandlers.removeValue(forKey: token) }
    }

    /// Capture the current generation at request time and check it again
    /// immediately before playback. Nothing waits for a hold to end.
    func permission() -> (@Sendable () -> Bool)? {
        let snapshot = state.withLock { ($0.held || $0.drains > 0, $0.generation) }
        guard !snapshot.0 else { return nil }
        return { [state] in state.withLock { $0.generation == snapshot.1 } }
    }
}

/// Plays a sound effect's file, on the sound effects' own serial queue
/// (`SoundEffectService`), never on the main thread. A play may take as long
/// as the system's audio takes to start it, or never return: only that queue
/// waits for it.
protocol SoundEffectPlaying: Actor {
    /// Play the sound in the file at `url` at `volume`, from 0 to 1.
    func play(contentsOf url: URL, volume: Float, allowed: @Sendable () -> Bool) async
}

/// Plays sound effects through AVFoundation's `AVAudioPlayer` on both platforms,
/// on a serial queue of its own: the actor's executor (B07).
///
/// On iOS, playing through `AVAudioPlayer` uses the app's audio session
/// (mixing when idle) so cues follow media volume and AirPods or
/// headphone routing and stay audible in Silent Mode, unlike iOS System Sound
/// Services, and need no temporary files.
/// On the Mac, `AVAudioPlayer` is used because nothing ties it to the main thread.
/// AppKit's `NSSound`, which played the sounds before, is built on it
/// (`-[NSSound play]` calls `-[AVAudioPlayer play]`), and AppKit's thread
/// safety summary names no sound class as safe off the main thread. On
/// October 14, 2026, with Apple's Vorbis decoder stuck in AudioToolbox, the
/// pause sound's play waited for good on a lock in `AudioQueuePrime`, on the
/// main thread, and froze TextMouth's window.
actor SystemSoundEffectPlayer: SoundEffectPlaying {
    /// The serial queue every sound effect plays on.
    private let queue = DispatchSerialQueue(label: "TextMouth.soundEffects", qos: .userInitiated)

    /// Runs the actor's work, every play, on `queue`.
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    #if os(iOS)
    /// An effect holds its player until it ends or a recording stops it.
    private var sounding: [UUID: AVAudioPlayer] = [:]
    /// CallKit's initial call list may block. Read it only on this queue
    /// and use only whether a call is present, never any call details.
    private lazy var calls = CXCallObserver()
    /// The access gate whose recording holds stop any active players.
    private let access: SoundEffectAccess
    /// Token for removing the stop handler when this player is deallocated.
    private let stopToken = OSAllocatedUnfairLock<UInt64?>(initialState: nil)

    /// Creates a player whose active effects stop when `access` holds or stops.
    init(access: SoundEffectAccess = .shared) {
        self.access = access
        let token = access.registerStopHandler { [weak self] in
            await self?.stopAll()
        }
        stopToken.withLock { $0 = token }
    }

    deinit {
        if let token = stopToken.withLock({ $0 }) {
            access.unregisterStopHandler(token)
        }
    }

    /// Reserve the correct session before constructing the player.
    /// An actor hop can admit a recording, so recheck after the hop and
    /// again after file loading. A failed start gives back its use too.
    func play(contentsOf url: URL, volume: Float, allowed: @Sendable () -> Bool) async {
        guard allowed(), volume.isFinite, volume > 0 else { return }
        let id = UUID()
        let inCall = calls.calls.contains { !$0.hasEnded }
        guard await PhoneAudioSession.shared.beginCue(id, inCall: inCall, allowed: allowed) else { return }
        guard allowed(), let player = try? AVAudioPlayer(contentsOf: url), allowed() else {
            await PhoneAudioSession.shared.endCue(id)
            return
        }
        player.volume = volume
        guard player.play() else {
            await PhoneAudioSession.shared.endCue(id)
            return
        }
        sounding[id] = player
        // Our short PCM files have known finite durations. Give the
        // hardware a little headroom and bound the lifetime even if an
        // interruption prevents a completion delegate from being called.
        let lifetime = min(0.5, player.duration + 0.1)
        Task {
            try? await Task.sleep(for: .seconds(lifetime))
            sounding.removeValue(forKey: id)?.stop()
            await PhoneAudioSession.shared.endCue(id)
        }
    }

    /// Runs on the same serial executor as play. A caller awaiting this
    /// has joined every earlier synchronous player start and stop.
    private func stopAll() {
        for player in sounding.values { player.stop() }
        sounding.removeAll()
    }
    #else
    /// Keep the Mac's player lifetime and audio session behavior unchanged.
    private var sounding: [AVAudioPlayer] = []

    /// Release completed players on the next play, as before B49.
    func play(contentsOf url: URL, volume: Float, allowed: @Sendable () -> Bool) {
        sounding.removeAll { !$0.isPlaying }
        guard let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.volume = volume
        player.play()
        sounding.append(player)
    }
    #endif
}

/// Whether a sound effect's play is under way: handed to the sound queue,
/// and not yet returned from there. While one is, later sounds are dropped
/// rather than queued behind it, so a play that never returns holds back
/// nothing but sounds (B07).
struct SoundEffectGate: Equatable, Sendable {
    /// What becomes of a sound asked for.
    enum Decision: Equatable, Sendable {
        /// Nothing is under way: the sound plays, and is under way until it
        /// returns.
        case play
        /// A play under way for `seconds` has not returned, so the sound is
        /// dropped. `isFirstDrop` is true for the first sound dropped behind
        /// that play, the one the log reports.
        case drop(seconds: TimeInterval, isFirstDrop: Bool)
    }

    /// When the play under way was handed over, in seconds of system uptime,
    /// or nil while none is.
    private(set) var playHandedOverAt: TimeInterval?
    /// Whether a sound has been dropped behind the play under way.
    private(set) var hasDroppedASound = false

    /// Decide what becomes of a sound asked for at `now`, taking it as the
    /// play under way when it plays.
    mutating func ask(at now: TimeInterval) -> Decision {
        guard let handedOverAt = playHandedOverAt else {
            playHandedOverAt = now
            hasDroppedASound = false
            return .play
        }
        let isFirstDrop = !hasDroppedASound
        hasDroppedASound = true
        return .drop(seconds: max(0, now - handedOverAt), isFirstDrop: isFirstDrop)
    }

    /// The play under way has returned: the next sound plays.
    mutating func playReturned() {
        playHandedOverAt = nil
        hasDroppedASound = false
    }
}

/// Manages playback of short sound effects for UI events.
/// Uses macOS system sounds from /System/Library/Sounds/ by default.
///
/// A sound is handed to a serial queue of its own and played there
/// (`SoundEffectPlaying`), so the main thread never waits for the system's
/// audio. While a sound's play has not returned, later sounds are dropped,
/// never queued behind it, and the first one dropped is logged as
/// `SOUND_EFFECT_STUCK` (B07).
///
/// The three sound preferences live in the preferences store. The service
/// saves each change made through it there, and takes up every change made
/// there by anyone else: the settings model applying an edit of config.json,
/// which mirrors these preferences, or another copy of this service. Such a
/// change takes effect at once, because each sound reads the preferences as
/// it plays.
class SoundEffectService: ObservableObject {
    // MARK: - The Stored Preferences
    //
    // Every release has used these keys, so saved choices keep loading. The
    // settings model mirrors the preferences in config.json through these
    // same definitions.

    /// Whether sound effects play: on until the user turns them off.
    static let enabledPreference = StoredPreference.flag("soundEffectsEnabled", default: true)

    /// How loud sound effects play, saved as a Float and read like every
    /// numeric preference: any stored number, clamped to the slider's range
    /// (`SettingsPolicy.soundEffectsVolume`), or half volume when none is
    /// stored.
    static let volumePreference = StoredPreference<Float>(
        key: SettingsPolicy.soundEffectsVolume.key,
        read: { store, _ in Float(SettingsPolicy.soundEffectsVolume.storedValue(in: store)) },
        write: { volume, store, key in store.set(volume, forKey: key) }
    )

    /// The sound for each event, saved as JSON keyed by the events' names:
    /// the default assignments until any are saved. An event the saved
    /// assignments leave out plays no sound.
    static let assignmentsPreference = StoredPreference<[SoundEvent: String]>(
        key: "soundEffectAssignments",
        read: { store, key in
            guard let data = store.data(forKey: key),
                  let saved = try? JSONDecoder().decode([String: String].self, from: data) else {
                return SoundEffectService.defaultAssignments
            }
            return [SoundEvent: String](keyedByRawValue: saved)
        },
        write: { assignments, store, key in
            guard let data = try? JSONEncoder().encode(assignments.keyedByRawValue) else { return }
            store.set(data, forKey: key)
        }
    )

    /// The keys of all three sound preferences.
    static var preferenceKeys: [String] {
        [enabledPreference.key, volumePreference.key, assignmentsPreference.key]
    }

    @Published var soundsEnabled: Bool {
        didSet { save(soundsEnabled, as: Self.enabledPreference) }
    }
    @Published var assignments: [SoundEvent: String] {
        didSet {
            save(assignments, as: Self.assignmentsPreference)
            reportUnavailableSounds(previously: oldValue)
        }
    }
    @Published var volume: Float {
        didSet { save(volume, as: Self.volumePreference) }
    }

    /// The store holding the sound preferences.
    private let preferences: UserDefaults
    /// Reports changes to the sound preferences in the store.
    private var storeObserver: PreferenceObserver?
    /// True while the service takes values from the store, which already
    /// holds them, so nothing is written back.
    private var isFollowingStore = false

    /// Plays each sound handed over, on the sound queue.
    private let player: any SoundEffectPlaying
    /// The play under way, shared by the main thread, which hands sounds
    /// over, and the sound queue, which returns from them.
    private let gate = OSAllocatedUnfairLock(initialState: SoundEffectGate())

    /// Whether a sound's play is under way: handed to the sound queue and
    /// not yet returned. Later sounds are dropped meanwhile.
    var isPlayUnderWay: Bool {
        gate.withLock { $0.playHandedOverAt != nil }
    }

    #if os(macOS)
    /// Enumerate once. Even a name from a hand-edited config can only
    /// select an actual entry in this directory.
    private static let systemSoundsPath = "/System/Library/Sounds"
    private static let systemNames: [String] = {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: systemSoundsPath)) ?? []
        return files.filter { $0.hasSuffix(".aiff") }.map { String($0.dropLast(5)) }.sortedStably()
    }()
    #endif

    /// Loads the sound preferences from `preferences`, this process's
    /// preferences unless a test passes its own, and follows their changes
    /// there from then on. Missing values fall back to sounds on, half
    /// volume, and the default assignments. Sounds play through `player`:
    /// the system's, unless a test passes one that plays nothing aloud.
    ///
    /// Created on the main actor, where the service then follows the store,
    /// like the interface that uses it.
    @MainActor
    init(
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        player: any SoundEffectPlaying = SystemSoundEffectPlayer()
    ) {
        self.preferences = preferences
        self.player = player
        soundsEnabled = Self.enabledPreference.read(from: preferences)
        volume = Self.volumePreference.read(from: preferences)
        assignments = Self.assignmentsPreference.read(from: preferences)
        reportUnavailableSounds(previously: [:])
        storeObserver = PreferenceObserver(keys: Self.preferenceKeys, in: preferences) { [weak self] _ in
            self?.followStore()
        }
    }

    // MARK: - Saving and Following the Store

    /// Saves a preference changed through this service, unless the change
    /// came from the store.
    private func save<Value>(_ value: Value, as preference: StoredPreference<Value>) {
        guard !isFollowingStore else { return }
        preference.write(value, to: preferences)
    }

    /// Takes each sound preference from the store where it differs from the
    /// one in use, because someone else changed it there.
    private func followStore() {
        isFollowingStore = true
        defer { isFollowingStore = false }
        adopt(Self.enabledPreference, into: \.soundsEnabled)
        adopt(Self.volumePreference, into: \.volume)
        adopt(Self.assignmentsPreference, into: \.assignments)
    }

    /// Sets the property at `keyPath` to `preference`'s stored value when
    /// the two differ, so a preference that did not change publishes nothing.
    private func adopt<Value>(
        _ preference: StoredPreference<Value>,
        into keyPath: ReferenceWritableKeyPath<SoundEffectService, Value>
    ) {
        let stored = preference.read(from: preferences)
        if self[keyPath: keyPath] != stored {
            self[keyPath: keyPath] = stored
        }
    }

    /// The stored name of the choice of no sound, which config.json keeps as
    /// it is. Both devices store the same sentinel.
    static let noSound = "None" // l10n: no (stored id: config.json keeps it; `title(ofSound:)` is shown)

    /// Localize our choices and preserve the names supplied by macOS.
    static func title(ofSound name: String) -> String {
        if let sound = BundledSound(rawValue: name) { return BundledSoundWording.title(sound) }
        guard name == noSound else { return name }
        // Translators: Choice in a Sound Effects pop-up button of Settings: no sound plays for the event.
        return InterfaceText.line("common.none", "None")
    }

    /// Preserve the Mac's original defaults and give the phone three
    /// pairs with different rhythms and registers.
    static var defaultAssignments: [SoundEvent: String] {
        #if os(iOS)
        return phoneDefaults.mapValues(\.rawValue)
        #else
        [
            .play: "Pop", // l10n: no (stored id: the name of a system sound, as config.json keeps it)
            .pause: "Tink", // l10n: no (stored id: the name of a system sound, as config.json keeps it)
            .skipForward: "Tink", // l10n: no (stored id: the name of a system sound, as config.json keeps it)
            .skipBackward: "Tink", // l10n: no (stored id: the name of a system sound, as config.json keeps it)
            .whereAmIStart: "Glass", // l10n: no (stored id: the name of a system sound, as config.json keeps it)
            .whereAmIEnd: "Submarine" // l10n: no (stored id: the name of a system sound, as config.json keeps it)
        ]
        #endif
    }

    private static let phoneDefaults: [SoundEvent: BundledSound] = [
        .play: .twoUp, .pause: .twoDown,
        .skipForward: .threeUp, .skipBackward: .threeDown,
        .whereAmIStart: .highUp, .whereAmIEnd: .highDown,
    ]

    /// Report an unavailable choice once when the app loads or the event's
    /// assignment changes. A redraw, another config save or another cue
    /// should never repeat it. Quote even a name containing a line break.
    private func reportUnavailableSounds(previously old: [SoundEvent: String]) {
        for (event, name) in assignments where old[event] != name && name != Self.noSound {
            guard Self.soundFile(named: name) == nil else { continue }
            DiagnosticLog.event(
                .storage,
                "SOUND_EFFECT_UNAVAILABLE: soundEffectAssignments.\(event.rawValue) keeps \(String(reflecting: name)), using \(chosenSound(for: event)) here"
            )
        }
    }

    /// Resolve the choice for both the picker and the player, without
    /// rewriting a preference that may still work on the other device.
    /// Missing entries have always meant silence. A missing Mac default
    /// still has a corresponding bundle cue.
    func chosenSound(for event: SoundEvent) -> String {
        guard let name = assignments[event], name != Self.noSound else { return Self.noSound }
        if Self.soundFile(named: name) != nil { return name }
        if let local = Self.defaultAssignments[event], Self.soundFile(named: local) != nil { return local }
        return Self.phoneDefaults[event]?.rawValue ?? Self.noSound
    }

    /// `assignments` with every event named. An event they leave out plays
    /// no sound, so it is named None, as the Sounds settings show it.
    static func assignmentsNamingEveryEvent(_ assignments: [SoundEvent: String]) -> [SoundEvent: String] {
        Dictionary(uniqueKeysWithValues: SoundEvent.allCases.map { ($0, assignments[$0] ?? noSound) })
    }

    /// Play the sound effect for a given event, as the settings say: none
    /// while sounds are off or the event's sound is None.
    func play(for event: SoundEvent) {
        guard soundsEnabled else { return }
        let soundName = chosenSound(for: event)
        guard soundName != Self.noSound else { return }
        hand(soundName, for: "the \(event.rawValue) sound") // l10n: no (written to the debug log)
    }

    /// Save an explicit choice. The phone gives immediate feedback, even
    /// when the same choice is selected again. Store changes never preview.
    func choose(_ name: String, for event: SoundEvent) {
        guard soundsEnabled, Self.availableSounds().contains(name) else { return }
        assignments[event] = name
        #if os(iOS)
        if name != Self.noSound { previewSound(name) }
        #endif
    }

    /// Preview a sound by name, whether or not sounds are on.
    func previewSound(_ name: String) {
        hand(name, for: "the preview of \(name)") // l10n: no (written to the debug log)
    }

    /// Never ask iOS for a Mac path, even in the simulator.
    static func soundFile(named name: String) -> URL? {
        if let sound = BundledSound(rawValue: name) { return sound.file }
        #if os(macOS)
        guard systemNames.contains(name) else { return nil }
        let file = URL(fileURLWithPath: systemSoundsPath, isDirectory: true)
            .appendingPathComponent("\(name).aiff")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
        #else
        return nil
        #endif
    }

    /// Hand the sound named `name` to the sound queue to play at the volume
    /// set now, and return at once: the main thread never waits for it.
    ///
    /// While an earlier sound's play has not returned, this sound is dropped
    /// instead, never queued behind it, and the first sound dropped behind
    /// that play is logged.
    ///
    /// - Parameters:
    ///   - name: The sound's name, such as "Tink".
    ///   - purpose: What the sound was for, as the log names it.
    private func hand(_ name: String, for purpose: String) {
        guard let allowed = SoundEffectAccess.shared.permission(),
              let file = Self.soundFile(named: name) else { return }
        switch gate.withLock({ $0.ask(at: ProcessInfo.processInfo.systemUptime) }) {
        case .play:
            // Only Sendable values cross to the sound queue: the actor that
            // plays, the lock, and the file and volume.
            let player = self.player
            let gate = self.gate
            let volume = self.volume
            Task {
                await player.play(contentsOf: file, volume: volume, allowed: allowed)
                gate.withLock { $0.playReturned() }
            }
        case .drop(let seconds, let isFirstDrop):
            guard isFirstDrop else { return }
            DiagnosticLog.event(
                .playback,
                "SOUND_EFFECT_STUCK: dropped \(purpose); the sound before it has not returned from its play after "
                    + String(format: "%.1f", seconds) + " s, so sounds are dropped until it does"
            )
        }
    }

    /// The phone offers only bundle cues and silence. Keep the existing
    /// Mac choices first, in their familiar order.
    static func availableSounds() -> [String] {
        var sounds = [noSound]
        #if os(macOS)
        sounds += systemNames
        #endif
        return sounds + BundledSound.allCases.map(\.rawValue)
    }

    /// Restore all three preferences in the shared store.
    func resetToDefaults() {
        assignments = Self.defaultAssignments
        volume = Float(SettingsPolicy.soundEffectsVolume.defaultValue)
        soundsEnabled = true
    }
}
