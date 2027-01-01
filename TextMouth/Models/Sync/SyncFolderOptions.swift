import Foundation
import TextMouthBase

// SyncFolderOptions.swift: how the listening options that an ordinary folder
// has of its own (FR19) sync (FU140): what happens when a book of it ends,
// whether finished books are passed over, and where the next book opens.
// Pure, as the other values are: no file, no clock.

/// Each option of each folder has a key of its own, whose value is the choice
/// made there, or null once it was set back to "as in Settings". So two
/// devices that each change another option of one folder keep both changes.
///
/// An option that is as in Settings has no key in a projection, as a voice of
/// its own that is off has none (`SyncPlaybackValues`), so a library without
/// such options sends nothing about them. A TextMouth before these keys leaves
/// them out of another device's files, and keeps them in its own (`SyncOwnList`).
///
/// Until they traveled, each device had its own options for a folder. What a
/// device holds of them when it first records them goes out without a date
/// (`SyncStamp.isUndated`), as no choice made since, and a folder takes such
/// a choice only where it has none of its own. So where two devices had
/// chosen differently, each keeps its own until either is changed: that
/// choice then counts on every device.
enum SyncFolderOptions {
    /// The options this device has, by the key each syncs under. Only the Mac opens the next book in a window, so that choice
    /// stays among the Macs: an iPhone passes its entry on, and neither takes nor sends it.
    static let here: [SyncFolderField] = {
        #if os(macOS)
        [.continuation, .skipsFinished, .nextBookWindow]
        #else
        [.continuation, .skipsFinished]
        #endif
    }()

    /// The choice `options` hold for `field`, or null while it is as in Settings, or can't be read here.
    static func value(of field: SyncFolderField, in options: ListeningOptions?) -> JSONValue {
        guard let options, canSync(field, in: options) else { return .null }
        switch field {
        case .continuation: return options.continuation.map { .string($0.rawValue) } ?? .null
        case .skipsFinished: return options.skipsFinished == ListeningOptions.standard.skipsFinished ? .null : .bool(options.skipsFinished)
        case .nextBookWindow: return options.nextBookWindow.map { .string($0.rawValue) } ?? .null
        case .presence, .name, .parent, .speechPlayback, .audioPlayback: return .null
        }
    }

    /// Whether this TextMouth can read `field` in `options`. A later one's choice, which stays as it was saved, travels
    /// neither way: the default that stands in for it here is nobody's choice.
    static func canSync(_ field: SyncFolderField, in options: ListeningOptions?) -> Bool {
        guard let unreadable = options?.unreadable else { return true }
        switch unreadable.whole {
        case nil, .object?: return unreadable.fields[field.rawValue] == nil
        // Saved options that are no object read as the standard ones, whatever they said.
        default: return false
        }
    }

    /// What `folder` gives a projection: the choice of each option it has of its own.
    static func values(of folder: BookFolder) -> [SyncKey: JSONValue] {
        var values: [SyncKey: JSONValue] = [:]
        for field in here {
            let value = value(of: field, in: folder.listeningOptions)
            if value != .null { values[.folder(folder.id, field)] = value }
        }
        return values
    }

    /// The keys that a projection leaves out because `folder`'s option can't be read here, which must not read as set back.
    static func unreadableKeys(of folder: BookFolder) -> [SyncKey] {
        here.filter { !canSync($0, in: folder.listeningOptions) }.map { .folder(folder.id, $0) }
    }

    /// Writes `value` to `field` of `options`, which are left nil where all are as in Settings. Returns false, changing
    /// nothing, for a choice this TextMouth doesn't know, or where a later one's stands.
    @discardableResult
    static func set(_ field: SyncFolderField, to value: JSONValue, in options: inout ListeningOptions?) -> Bool {
        guard canSync(field, in: options) else { return false }
        var changed = options ?? .standard
        switch field {
        case .continuation:
            guard let choice: ReadingList.Continuation? = choice(value) else { return false }
            changed.continuation = choice
        case .skipsFinished:
            switch value {
            case .null: changed.skipsFinished = ListeningOptions.standard.skipsFinished
            case .bool(let skips): changed.skipsFinished = skips
            default: return false
            }
        case .nextBookWindow:
            guard let choice: NextBookWindow? = choice(value) else { return false }
            changed.nextBookWindow = choice
        case .presence, .name, .parent, .speechPlayback, .audioPlayback: return false
        }
        // What a later TextMouth saved there beside them is kept with the options.
        options = changed.isStandard && changed.unreadable.isEmpty ? nil : changed
        return true
    }

    /// Gives `folder`, whose row was made again, the choices that `values`, a baseline's, hold of its options.
    static func restore(_ folder: inout BookFolder, from values: [SyncKey: JSONValue]) {
        for field in here {
            if let value = values[.folder(folder.id, field)] { set(field, to: value, in: &folder.listeningOptions) }
        }
    }

    /// The choice that `value` names: `.some(nil)` for null, as in Settings, and nil for one this TextMouth doesn't know.
    private static func choice<Choice: RawRepresentable<String>>(_ value: JSONValue) -> Choice?? {
        if value == .null { return .some(nil) }
        return value.stringValue.flatMap(Choice.init(rawValue:)).map { .some($0) }
    }
}

extension SyncProjection {
    /// Whether this baseline says what the folders' listening options were. TextMouth 0.6.21 and earlier drop its note of
    /// that (`hasFolderOptions`), but not the options in it.
    var knowsFolderOptions: Bool { hasFolderOptions || values.keys.contains(where: \.isFolderOption) }
}

extension SyncKey {
    /// Whether the key is of a listening option of an ordinary folder that this device has (`SyncFolderOptions`).
    var isFolderOption: Bool {
        if case .folder(_, let field) = self { return SyncFolderOptions.here.contains(field) }
        return false
    }
}
