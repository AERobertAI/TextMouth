import Foundation
import TextMouthBase

/// What happens to the original audio of a recording or of an edited
/// audiobook (the user's decisions of October 4): keep it, delete it and
/// edit in place, or delete it some days after the last edit.
///
/// An original is the audio as it was recorded or imported (`AudioOriginal`):
/// a recording's take, 16-bit PCM, kept in its package as `original-take.caf`
/// (`BookOrigin.originalTakeFileName`) from the moment it is saved as an
/// audiobook, and for an imported audiobook a copy of its file, kept from
/// just before edits are first written into it
/// (`AudioEditPackage.originalFile(forAudioFile:)`). While it is kept every
/// edit can be undone, and made again without a loss of quality; a
/// recording's costs about 345 MB an hour. The policy says how long it
/// stays: for good, not at all (edits then change the book's audio in
/// place), or for a number of days after the book's audio was last edited.
/// A global setting holds the policy for every book; a book's edit history
/// can hold one of its own, which wins (`AudioEditHistory.policyOverride`,
/// or, for a recording never edited, `BookOrigin.OriginalTake.policyOverride`).
/// The sweep that applies it is `AudioOriginalSweep`.
///
/// The global setting keeps the names it had when only recordings kept an
/// original (`recordingOriginalPolicy`, `recordingOriginalDays`), so the
/// preferences and config.json files already written keep their meaning.
enum AudioOriginalPolicy: Equatable, Sendable {
    /// Keep the original for good.
    case keep
    /// Keep no original: the book's audio is all there is, and edits change
    /// it in place.
    case delete
    /// Keep the original for this many days after the book's audio
    /// was last edited, then delete it.
    case deleteAfter(days: Double)

    /// The choice, as Settings and config.json name it, apart from the
    /// number of days.
    enum Choice: String, CaseIterable, Sendable {
        case keep
        case delete
        case deleteAfterDays
    }

    /// The global policy until the user picks another: keep the original
    /// for one day after saving.
    static let standard = AudioOriginalPolicy.deleteAfter(days: SettingsPolicy.recordingOriginalDays.defaultValue)

    /// The policy `choice` names, keeping the original `days` days when the
    /// choice is to delete it after some days.
    init(choice: Choice, days: Double) {
        switch choice {
        case .keep: self = .keep
        case .delete: self = .delete
        case .deleteAfterDays: self = .deleteAfter(days: days)
        }
    }

    /// The choice this policy is, apart from its number of days.
    var choice: Choice {
        switch self {
        case .keep: return .keep
        case .delete: return .delete
        case .deleteAfter: return .deleteAfterDays
        }
    }

    /// When an original whose book's audio was last edited at
    /// `lastEdited` is to be deleted: never for `keep`, at once for
    /// `delete`, and `days` days later for `deleteAfter`.
    func deletionDate(lastEdited: Date) -> Date? {
        switch self {
        case .keep:
            return nil
        case .delete:
            return lastEdited
        case .deleteAfter(let days):
            return lastEdited.addingTimeInterval(days * 24 * 60 * 60)
        }
    }

    /// Whether, at `now`, an original last edited at `lastEdited` is
    /// due to be deleted.
    func isDue(lastEdited: Date, now: Date) -> Bool {
        guard let deletion = deletionDate(lastEdited: lastEdited) else { return false }
        return now >= deletion
    }
}

// MARK: - The Policy a Book Follows

extension AudioOriginalPolicy {
    /// The policy a book's originals are kept under (FU29): the book's own
    /// choice; or else the setting in force where its audio was last edited
    /// or recorded, which travels with the book, so every device deletes
    /// its originals at the same time; or else `global`, this device's
    /// setting, for a book that records neither.
    static func effective(
        own: AudioOriginalPolicy?,
        atLastEdit: AudioOriginalPolicy?,
        global: AudioOriginalPolicy
    ) -> AudioOriginalPolicy {
        own ?? atLastEdit ?? global
    }
}

// MARK: - The Global Setting

extension SettingsPolicy {
    /// What happens to the original audio of recordings and edited
    /// audiobooks (Storage settings, Audio Editing picker): deleted some days
    /// after the last edit until the user picks another choice.
    static let recordingOriginalPolicy = EnumSettingRule(
        key: "recordingOriginalPolicy",
        defaultValue: AudioOriginalPolicy.Choice.deleteAfterDays
    )
    /// How many days an original is kept when it is deleted after some days
    /// (Storage settings, Audio Editing stepper): 1 to 365, and 1 until the
    /// user picks another number.
    static let recordingOriginalDays = NumericSettingRule(
        key: "recordingOriginalDays",
        range: 1...365,
        defaultValue: 1
    )
}

extension AudioOriginalPolicy {
    /// The global choice in the preferences store, saved as its raw value
    /// and read through `SettingsPolicy.recordingOriginalPolicy`, so a
    /// missing or unsupported value reads as the default. A write that
    /// shortens the policy notes the longer one for the originals kept
    /// under it (`noteForOlderBooks(changingTo:in:)`).
    static let choicePreference: StoredPreference<Choice> = StoredPreference(
        key: SettingsPolicy.recordingOriginalPolicy.key,
        read: { store, key in SettingsPolicy.recordingOriginalPolicy.value(fromRaw: store.object(forKey: key) as? String) },
        write: { choice, store, key in
            noteForOlderBooks(changingTo: AudioOriginalPolicy(choice: choice, days: daysPreference.read(from: store)), in: store)
            store.set(choice.rawValue, forKey: key)
        }
    )

    /// The global number of days in the preferences store, read and written
    /// through `SettingsPolicy.recordingOriginalDays`, so it is always
    /// within 1 to 365. A write that shortens the policy notes the longer
    /// one, as the choice's does.
    static let daysPreference: StoredPreference<Double> = StoredPreference(
        key: SettingsPolicy.recordingOriginalDays.key,
        read: { store, _ in SettingsPolicy.recordingOriginalDays.storedValue(in: store) },
        write: { days, store, key in
            let days = SettingsPolicy.recordingOriginalDays.validated(days)
            noteForOlderBooks(changingTo: AudioOriginalPolicy(choice: choicePreference.read(from: store), days: days), in: store)
            store.set(days, forKey: key)
        }
    )

    /// The store keys of the global policy.
    static var preferenceKeys: [String] {
        [choicePreference.key, daysPreference.key]
    }

    /// The global policy `store` holds.
    static func global(in store: UserDefaults) -> AudioOriginalPolicy {
        AudioOriginalPolicy(choice: choicePreference.read(from: store), days: daysPreference.read(from: store))
    }
}

// MARK: - The Originals of Older Books

/// Which policy an original follows when its book records none.
///
/// Every recording and every saved edit since TextMouth 0.6.5 records the
/// setting it was made under with its book (FU29), so a change of the setting
/// reaches only what is saved afterwards. A book last saved by an older
/// TextMouth records none, and followed whatever this device's setting was
/// when a sweep ran. The number of days is one adjustable row, so a listener
/// passes through every value on the way to the one they want, and choosing
/// "Keep for a number of days" begins at 1: a launch at that moment, or a
/// save that finished then, deleted for good the originals that every
/// setting before had kept.
///
/// So the longest-keeping setting this device has had is noted as the
/// setting is shortened, and the older books follow it. A change of the
/// setting then never deletes an original sooner than it would have been
/// deleted without the change, whatever was passed on the way.
extension AudioOriginalPolicy {
    /// The longest-keeping policy the older books' originals were kept
    /// under, as the JSON a book's own policy is written in; nil until the
    /// setting is first shortened. This device's own state, not a setting, so
    /// config.json never carries it. One that can't be read keeps the
    /// originals: none is deleted on a guess.
    static let olderBooksPreference = StoredPreference<AudioOriginalPolicy?>(
        key: "recordingOriginalPolicyOfOlderBooks",
        read: { store, key in
            guard let noted = store.object(forKey: key) else { return nil }
            return (noted as? String).flatMap { try? JSONDecoder().decode(AudioOriginalPolicy.self, from: Data($0.utf8)) } ?? .keep
        },
        write: { policy, store, key in
            guard let policy else { return store.removeObject(forKey: key) }
            guard let json = try? JSONEncoder().encode(policy) else { return }
            store.set(String(decoding: json, as: UTF8.self), forKey: key)
        }
    )

    /// The policy of an original whose book records none, the last of the
    /// three `effective(own:atLastEdit:global:)` looks at: the setting of
    /// this device, or the longer one it had before.
    ///
    /// In a synced library it is `keep`. Another device may have saved the
    /// book, under a setting this one doesn't know, and deleting the original
    /// here deletes it there too: an iPhone set to 1 day took the originals
    /// of every older book a Mac set to Keep shared with it. None is deleted
    /// on a guess. The store this device joined is asked for, not whether
    /// sync runs, which a launch's sweep comes before.
    static func forOlderBooks(in store: UserDefaults) -> AudioOriginalPolicy {
        guard SyncPreferences.storeID.read(from: store) == nil else { return .keep }
        return longest(in: store)
    }

    /// The longest-keeping setting this device has had: the one it has, or
    /// the one noted as the setting was shortened.
    private static func longest(in store: UserDefaults) -> AudioOriginalPolicy {
        let current = global(in: store)
        return olderBooksPreference.read(from: store).map(current.orLonger) ?? current
    }

    /// Notes the policy `store` holds now, just before the global policy
    /// becomes `new`, when `new` keeps originals for less time. What is
    /// noted only ever grows longer.
    private static func noteForOlderBooks(changingTo new: AudioOriginalPolicy, in store: UserDefaults) {
        let current = global(in: store)
        guard new.daysKept < current.daysKept else { return }
        let longest = longest(in: store)
        guard longest != olderBooksPreference.read(from: store) else { return }
        olderBooksPreference.write(longest, to: store)
    }

    /// Whichever of this policy and `other` keeps an original longer.
    private func orLonger(_ other: AudioOriginalPolicy) -> AudioOriginalPolicy {
        other.daysKept > daysKept ? other : self
    }

    /// How many days this policy keeps an original after the last edit:
    /// none for `delete`, and without end for `keep`.
    private var daysKept: Double {
        switch self {
        case .keep: return .infinity
        case .delete: return 0
        case .deleteAfter(let days): return days
        }
    }
}

// MARK: - A Book's Own Policy

/// A book's own policy is kept in its edit history (edits.json), or, for a
/// recording never edited, in its origin record (origin.json), as its choice
/// and, for a deletion after some days, the number of days:
/// `{"choice": "deleteAfterDays", "days": 3}`. A number of days the global
/// rule would not accept is brought within it as the record is read.
extension AudioOriginalPolicy: Codable {
    private enum CodingKeys: String, CodingKey {
        case choice
        case days
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let choice = try container.decode(Choice.self, forKey: .choice)
        let days = try container.decodeIfPresent(Double.self, forKey: .days) ?? SettingsPolicy.recordingOriginalDays.defaultValue
        self.init(choice: choice, days: SettingsPolicy.recordingOriginalDays.validated(days))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(choice, forKey: .choice)
        if case .deleteAfter(let days) = self {
            try container.encode(days, forKey: .days)
        }
    }
}

extension AudioOriginalPolicy.Choice: Codable {}
