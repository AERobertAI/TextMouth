import Foundation
import TextMouthBase
import TextMouthParsers

/// What the iPhone fixes and never shows, and the phone's navigation defaults.
///
/// The Mac's defaults are wrong for the phone: with the unit control mode at
/// None, the reader ignores a book's own unit, so choosing one would seem to do
/// nothing; and moving to the Trash, the default, has no Trash a person can open
/// on a phone. So `apply(to:config:)` sets them at every launch, before any
/// reader exists. It runs every launch rather than once, so that a config.json
/// brought from a Mac cannot bring the Mac's values back.
@MainActor
enum PhoneDefaults {
    /// The preference that holds the unit a text book moves by when it has
    /// none of its own.
    nonisolated static let textNavigationUnitKey = "phoneTextNavigationUnit"
    /// The preference that holds the unit an audiobook moves by when it has
    /// none of its own.
    nonisolated static let audioNavigationUnitKey = "phoneAudioNavigationUnit"
    /// A text book's unit until the listener chooses one: a sentence, so the
    /// first move never lands mid-sentence.
    nonisolated static let textNavigationUnitDefault = SkipUnit.sentence
    /// An audiobook's unit until the listener chooses one: 15 seconds, since an
    /// audiobook's text gives sentences nothing to stop at.
    nonisolated static let audioNavigationUnitDefault = SkipUnit.seconds15

    /// Keeps the shared reader in its one-menu mode. Phone controls resolve
    /// both directions themselves. The phone keeps removed books in
    /// Recently Deleted and uses no system Trash for other files. It keeps
    /// imported originals since it imports a copy. config.json is written only when
    /// something changed.
    static func apply(to settings: SettingsViewModel, config: ConfigService) {
        if settings.playbackNavigationUnitControlMode != .shared {
            settings.playbackNavigationUnitControlMode = .shared
        }
        var changed = config.config
        changed.moveToTrashInsteadOfDeleting = false
        changed.importDeleteBehavior = .keepOriginal
        guard changed != config.config else { return }
        config.config = changed
        config.saveToDisk()
    }

    // MARK: - The Braille Table in config.json

    /// The braille table config.json keeps for the table the preferences read
    /// as: that table when config.json accepts it (a bundled table the bundle
    /// has, or a Mac table's value), and empty otherwise. Before the iPhone
    /// bundled liblouis's tables (DR34), its preferences' default, the Mac's
    /// "en-ueb-g2.ctb", was refused when the file was read, repaired to empty
    /// with a log line at every launch, and written back as it was; writing
    /// empty, the file's "keep the current choice", kept it quiet. Now the
    /// default is the iPhone's own table too, and a table the bundle lacks is
    /// still written empty.
    static func configBrailleTable(for stored: String) -> String {
        BrailleTableCatalog.storableValue(stored) ?? ""
    }

    // MARK: - The Navigation Units

    /// The unit a text book with none of its own moves by.
    static func textNavigationUnit(in preferences: UserDefaults) -> SkipUnit {
        unitPreference(textNavigationUnitKey).read(from: preferences) ?? textNavigationUnitDefault
    }

    /// The unit an audiobook with none of its own moves by.
    static func audioNavigationUnit(in preferences: UserDefaults) -> SkipUnit {
        unitPreference(audioNavigationUnitKey).read(from: preferences) ?? audioNavigationUnitDefault
    }

    /// Keeps `unit` as what text books with none of their own move by.
    static func setTextNavigationUnit(_ unit: SkipUnit, in preferences: UserDefaults) {
        unitPreference(textNavigationUnitKey).write(unit, to: preferences)
    }

    /// Keeps `unit` as what audiobooks with none of their own move by.
    static func setAudioNavigationUnit(_ unit: SkipUnit, in preferences: UserDefaults) {
        unitPreference(audioNavigationUnitKey).write(unit, to: preferences)
    }

    /// The unit a book moves by: its own, else the one for its kind; and a unit
    /// the book does not offer falls to its kind's, then to the kind's built-in
    /// default, so an audiobook never starts on Sentence.
    ///
    /// - Parameters:
    ///   - ownRawValue: The book's own unit as its row keeps it, or nil.
    ///   - isAudio: Whether the book is an audiobook.
    ///   - offered: The units the book offers, as its reader lists them.
    static func navigationUnit(
        ownRawValue: String?,
        isAudio: Bool,
        offered: [SkipUnit],
        in preferences: UserDefaults
    ) -> SkipUnit {
        skipPair(isAudio: isAudio, offered: offered, in: preferences, localForward: ownRawValue).forward
    }

    /// Keep the original preference as the fallback for each direction.
    /// Changing one step never writes (or migrates) the opposite step.
    private static func key(isAudio: Bool, forward: Bool, secondary: Bool) -> String {
        let kind = isAudio ? audioNavigationUnitKey : textNavigationUnitKey
        let direction = forward ? "Forward" : "Backward" // l10n: no (preference key suffix)
        return kind + (secondary ? "Second" : "") + direction // l10n: no (preference key)
    }

    /// The lock screen uses the primary pair for each kind of book, with
    /// its original single unit as fallback in either direction.
    static let remoteCommandKeys = [
        textNavigationUnitKey, audioNavigationUnitKey,
        key(isAudio: false, forward: true, secondary: false),
        key(isAudio: false, forward: false, secondary: false),
        key(isAudio: true, forward: true, secondary: false),
        key(isAudio: true, forward: false, secondary: false),
    ]

    /// Change just one of the four steps for this kind of book.
    static func setStep(_ unit: SkipUnit, isAudio: Bool, forward: Bool, secondary: Bool, in preferences: UserDefaults) {
        let name = key(isAudio: isAudio, forward: forward, secondary: secondary)
        unitPreference(name).write(unit, to: preferences)
    }

    /// Resolve the pair against this book's capabilities. Settings passes the
    /// whole list for its kind, including Page for books that have pages.
    static func skipPair(
        isAudio: Bool, offered: [SkipUnit], in preferences: UserDefaults,
        secondary: Bool = false, localForward: String? = nil, localBackward: String? = nil
    ) -> PhoneSkipPair {
        let builtIn = isAudio ? audioNavigationUnitDefault : textNavigationUnitDefault
        let legacy = isAudio ? audioNavigationUnit(in: preferences) : textNavigationUnit(in: preferences)

        /// A stored Page in a book with no pages falls through in this direction only.
        func step(forward: Bool) -> SkipUnit {
            let key = Self.key(isAudio: isAudio, forward: forward, secondary: secondary)
            if let unit = unitPreference(key).read(from: preferences), offered.contains(unit) { return unit }
            if secondary {
                return forward ? SettingsPolicy.shiftSkipForwardUnit.defaultValue : SettingsPolicy.shiftSkipBackwardUnit.defaultValue
            }
            return offered.contains(legacy) ? legacy : builtIn
        }

        /// Ignore damaged and unavailable local values before asking the Mac's policy.
        func available(_ raw: String?) -> String? {
            guard let raw, let unit = SkipUnit(rawValue: raw), offered.contains(unit) else { return nil }
            return raw
        }

        // Older records with one unit keep it both ways. Two distinct saved
        // directions (including from a Mac) remain distinct.
        let pair = PlaybackSkipUnitPolicy.resolve(
            mode: secondary ? .none : .separate,
            localForwardRawValue: available(localForward ?? localBackward),
            localBackwardRawValue: available(localBackward ?? localForward),
            globalForward: step(forward: true), globalBackward: step(forward: false)
        )
        return PhoneSkipPair(forward: pair.forward, backward: pair.backward)
    }

    /// The unit kept under `key`, or nil when none is, or what is kept names no
    /// unit.
    private static func unitPreference(_ key: String) -> StoredPreference<SkipUnit?> {
        StoredPreference(
            key: key,
            read: { store, key in store.string(forKey: key).flatMap(SkipUnit.init(rawValue:)) },
            write: { unit, store, key in store.set(unit?.rawValue, forKey: key) }
        )
    }

    // MARK: - Book Content's Height

    /// The preference that holds how tall the reader's Book content stands
    /// (FR54): Settings' "Book content height" under Reading.
    nonisolated static let bookContentHeightKey = "phoneBookContentHeight"

    /// How tall Book content stands: Medium, its twelve lines, until the
    /// listener chooses, or when what is kept names no height.
    static func bookContentHeight(in preferences: UserDefaults) -> PhoneBookContentHeight {
        preferences.string(forKey: bookContentHeightKey).flatMap(PhoneBookContentHeight.init(rawValue:)) ?? .default
    }

    /// Keeps how tall Book content stands.
    static func setBookContentHeight(_ height: PhoneBookContentHeight, in preferences: UserDefaults) {
        preferences.set(height.rawValue, forKey: bookContentHeightKey)
    }

    // MARK: - Hide Skip Buttons from VoiceOver

    /// The preference that holds whether VoiceOver passes over Skip backward
    /// and Skip forward (FR54): Settings' switch under Reading.
    nonisolated static let hidesSkipsFromVoiceOverKey = "phoneHidesSkipsFromVoiceOver"

    /// Whether VoiceOver passes over the skips: off until the listener turns
    /// it on, so VoiceOver reaches them around Play.
    static func hidesSkipsFromVoiceOver(in preferences: UserDefaults) -> Bool {
        preferences.bool(forKey: hidesSkipsFromVoiceOverKey)
    }

    /// Keeps whether VoiceOver passes over the skips.
    static func setHidesSkipsFromVoiceOver(_ isOn: Bool, in preferences: UserDefaults) {
        preferences.set(isOn, forKey: hidesSkipsFromVoiceOverKey)
    }

    // MARK: - Shake to Restart the Sleep Timer

    /// The preference that holds whether shaking the iPhone soon after a
    /// sleep timer ends starts it again (FR55): Settings' switch under Sleep
    /// Timer.
    nonisolated static let shakeRestartsSleepTimerKey = "phoneShakeRestartsSleepTimer"

    /// Whether a shake soon after a sleep timer ends starts it again: on until
    /// the listener turns it off, so a missing preference reads as on.
    static func shakeRestartsSleepTimer(in preferences: UserDefaults) -> Bool {
        preferences.object(forKey: shakeRestartsSleepTimerKey) as? Bool ?? true
    }

    /// Keeps whether a shake starts an ended sleep timer again.
    static func setShakeRestartsSleepTimer(_ isOn: Bool, in preferences: UserDefaults) {
        preferences.set(isOn, forKey: shakeRestartsSleepTimerKey)
    }

    // MARK: - Download on Cellular

    /// The preference that holds whether a feed's episodes may download over
    /// cellular data (FR53, phase F3): Settings' switch under Feeds. It is
    /// this iPhone's own, never in config.json, which a Mac shares.
    nonisolated private static let cellular = StoredPreference.flag("phoneDownloadsFeedsOnCellular", default: false)
    nonisolated static let downloadsFeedsOnCellularKey = cellular.key

    /// Whether episodes may download over cellular data: off until the
    /// listener turns it on (the user's answer of November 27), so a missing
    /// preference reads as off, and downloads wait for Wi-Fi.
    nonisolated static func downloadsFeedsOnCellular(in preferences: UserDefaults) -> Bool {
        cellular.read(from: preferences)
    }

    /// Keeps whether episodes may download over cellular data.
    static func setDownloadsFeedsOnCellular(_ isOn: Bool, in preferences: UserDefaults) {
        cellular.write(isOn, to: preferences)
    }
}
