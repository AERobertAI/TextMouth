import Foundation
import TextMouthBase

// SyncPlaybackValues.swift: how the voice, speed, and pitch that a feed, a
// folder, or the Reading List has of its own (FR23) sync. Pure, as the other
// values are: no file, no clock.

/// Each place has a key for each kind of playback, whose value is the choices
/// made there (`PlaybackChoices`, as an object), or null once that kind was
/// switched off.
///
/// A kind that is off has no key in a projection, so a library that doesn't
/// use any of this sends nothing about it, and `SyncMerge.changes` reports the
/// null only for one that was on. A TextMouth that doesn't know the keys
/// leaves them out, and learns them after its update from the next snapshot
/// another device writes, which holds every entry.
enum SyncPlaybackValues {
    /// The key of the choices that `place` has for `kind`.
    static func key(of place: PlaybackPlace, for kind: PlaybackKind) -> SyncKey {
        switch (place, kind) {
        case (.readingList, .speech): .readingListOption(.speechPlayback)
        case (.readingList, .audio): .readingListOption(.audioPlayback)
        case (.folder(let id), .speech): .folder(id, .speechPlayback)
        case (.folder(let id), .audio): .folder(id, .audioPlayback)
        case (.feed(let id), .speech): .feed(id, .speechPlayback)
        case (.feed(let id), .audio): .feed(id, .audioPlayback)
        }
    }

    /// The kind of playback whose choices `key` holds; nil for any other key.
    static func kind(of key: SyncKey) -> PlaybackKind? {
        switch key {
        case .readingListOption(.speechPlayback), .folder(_, .speechPlayback), .feed(_, .speechPlayback): .speech
        case .readingListOption(.audioPlayback), .folder(_, .audioPlayback), .feed(_, .audioPlayback): .audio
        default: nil
        }
    }

    // MARK: Reading a place

    /// The value of `kind` in `scope`: its choices, or null while it is off.
    static func value(of kind: PlaybackKind, in scope: PlaybackScope?, using encoder: JSONEncoder? = nil) -> JSONValue {
        scope?[kind].map { SyncValueCoding.json($0, using: encoder) } ?? .null
    }

    /// Whether this TextMouth can use all that `scope` holds. What a later one
    /// saved there travels neither way: the defaults that stand in for it here
    /// are nobody's choice.
    static func canSync(_ scope: PlaybackScope?) -> Bool {
        guard let scope else { return true }
        return scope.unreadable.isEmpty && PlaybackKind.allCases.allSatisfy { scope[$0]?.unreadable.isEmpty != false }
    }

    /// What `scope`, the settings of `place`, gives a projection: a value for
    /// each kind that is switched on.
    static func values(of scope: PlaybackScope?, at place: PlaybackPlace, using encoder: JSONEncoder? = nil) -> [SyncKey: JSONValue] {
        guard canSync(scope) else { return [:] }
        var values: [SyncKey: JSONValue] = [:]
        for kind in PlaybackKind.allCases where scope?[kind] != nil {
            values[key(of: place, for: kind)] = value(of: kind, in: scope, using: encoder)
        }
        return values
    }

    /// The keys that a projection leaves out because `scope` can't be used
    /// here, which must not read as switched off.
    static func unreadableKeys(of scope: PlaybackScope?, at place: PlaybackPlace) -> [SyncKey] {
        canSync(scope) ? [] : PlaybackKind.allCases.map { key(of: place, for: $0) }
    }

    // MARK: Writing a place

    /// Writes `value`, the choices for `kind`, to `scope`, which is left nil
    /// where nothing is on. A voice this device lacks is written too: a reader
    /// passes over it (`ReaderViewModel`), and it is right where it is
    /// installed. Returns false, changing nothing, for a value this TextMouth
    /// can't use, or where a later one's stand.
    @discardableResult
    static func set(_ kind: PlaybackKind, to value: JSONValue, in scope: inout PlaybackScope?) -> Bool {
        guard canSync(scope) else { return false }
        let choices = Self.choices(from: value, for: kind)
        guard choices != nil || value == .null else { return false }
        var changed = scope ?? PlaybackScope()
        changed[kind] = choices
        scope = changed.stored
        return true
    }

    /// The settings of `place` that `values` hold, as the place stores them.
    static func scope(of place: PlaybackPlace, in values: [SyncKey: JSONValue]) -> PlaybackScope? {
        var scope: PlaybackScope?
        for kind in PlaybackKind.allCases {
            if let value = values[key(of: place, for: kind)] { set(kind, to: value, in: &scope) }
        }
        return scope
    }

    /// `value` of `kind` as the projection and the applier compare it: read
    /// and written again, so that one differing only in what a later TextMouth
    /// added to it is the same value here (V04). One that can't be read is
    /// compared as it is.
    static func comparable(_ value: JSONValue, for kind: PlaybackKind) -> JSONValue {
        choices(from: value, for: kind).map { SyncValueCoding.json($0) } ?? value
    }

    /// The choices of `value` that this TextMouth knows, each in the range its
    /// kind has. What a later one keeps beside them is no choice a listener
    /// can make here, and is left out. Nil for null, and for a value with a
    /// choice that can't be read.
    private static func choices(from value: JSONValue, for kind: PlaybackKind) -> PlaybackChoices? {
        guard case .object = value, let read = SyncValueCoding.decode(PlaybackChoices.self, from: value),
              read.unreadable.fields.isEmpty else { return nil }
        return PlaybackChoices(voiceID: read.voiceID, speed: read.speed, pitch: read.pitch).validated(for: kind)
    }
}
