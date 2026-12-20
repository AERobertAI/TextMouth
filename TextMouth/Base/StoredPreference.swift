import Foundation

// MARK: - A Preference in the Store

/// One preference its owner keeps in a preferences store: the key, and how
/// the owner reads and writes the value there.
///
/// An owner (the sound effects service, the substitution service, the
/// shortcut manager) defines one of these for each preference it saves and
/// does its own reading and writing through it. The settings model mirrors
/// those preferences in config.json through the same definitions, so each
/// key and stored form exists once, with its owner.
package struct StoredPreference<Value: Equatable & Sendable>: Sendable {
    /// The key in the preferences store.
    package let key: String
    /// Reads the value under the key, or the owner's default when the store
    /// holds nothing the owner can read there.
    private let readValue: @Sendable (_ store: UserDefaults, _ key: String) -> Value
    /// Writes a value under the key, in the form `readValue` reads back.
    private let writeValue: @Sendable (_ value: Value, _ store: UserDefaults, _ key: String) -> Void

    /// A preference saved under `key`. Each closure is given the key, so an
    /// owner names it only once.
    package init(
        key: String,
        read: @escaping @Sendable (_ store: UserDefaults, _ key: String) -> Value,
        write: @escaping @Sendable (_ value: Value, _ store: UserDefaults, _ key: String) -> Void
    ) {
        self.key = key
        readValue = read
        writeValue = write
    }

    /// The value `store` holds, as the owner reads it.
    package func read(from store: UserDefaults) -> Value {
        readValue(store, key)
    }

    /// Saves `value` to `store`, as the owner saves it.
    package func write(_ value: Value, to store: UserDefaults) {
        writeValue(value, store, key)
        PreferenceObserver.wrote(key)
    }
}

extension StoredPreference where Value == Bool {
    /// A switch saved as a Bool under `key`, reading as `defaultValue` until
    /// one is saved.
    package static func flag(_ key: String, default defaultValue: Bool) -> StoredPreference<Bool> {
        StoredPreference(
            key: key,
            read: { store, key in store.object(forKey: key) as? Bool ?? defaultValue },
            write: { value, store, key in store.set(value, forKey: key) }
        )
    }
}

// MARK: - Dictionaries Keyed by Enum Cases

extension Dictionary where Key: RawRepresentable, Key.RawValue == String {
    /// The entries keyed by their keys' raw values: the form the preferences
    /// store and config.json hold a value for each event or action in.
    package var keyedByRawValue: [String: Value] {
        Dictionary<String, Value>(uniqueKeysWithValues: map { ($0.key.rawValue, $0.value) })
    }

    /// The entries of `rawKeyed` whose keys name a case; an entry naming
    /// none, such as one a later version saved, is left out.
    package init(keyedByRawValue rawKeyed: [String: Value]) {
        self.init(uniqueKeysWithValues: rawKeyed.compactMap { rawKey, value in
            Key(rawValue: rawKey).map { ($0, value) }
        })
    }
}

// MARK: - Following Changes in the Store

/// Calls a handler on the main actor each time one of some keys changes in
/// a preferences store, whoever changed it: the key's owner, the settings
/// model applying config.json, or `defaults write`.
///
/// Writes through StoredPreference reach us directly. Key-value observing
/// still catches other writers, including other processes. Either can arrive
/// first, so each observer compares what its own store says now with what it
/// last told its handler. A main-thread write takes effect before it returns.
/// Background reports meet on the main queue and can share a newer value.
///
/// `@unchecked Sendable`: registrations and the handler are immutable,
/// UserDefaults is thread-safe, and all mutable state lives on the main actor.
package final class PreferenceObserver: NSObject, @unchecked Sendable {
    /// A delivery must not keep later observers alive. Iterating an array
    /// of weak references also lets a handler install another observer.
    private struct Watch {
        weak var observer: PreferenceObserver?
    }

    @MainActor private static var watches: [Watch] = []
    /// Raw property lists, with no entry for an absent key. Saving the
    /// owner's fallback for the first time is a change to the store.
    @MainActor private var last: [String: NSObject] = [:]

    /// The store being observed.
    private let store: UserDefaults
    /// The keys being observed.
    private let keys: [String]
    /// What to do about a change, given the key that changed.
    private let handler: @MainActor (_ key: String) -> Void

    /// Starts observing `keys` in `store`, calling `handler` with each key
    /// that changes.
    ///
    /// Key-value observing reads a dot in a key as a key path, so a key such
    /// as "sleepTimer.lastUsedDuration" cannot be observed this way.
    @MainActor
    package init(keys: [String], in store: UserDefaults, handler: @escaping @MainActor (_ key: String) -> Void) {
        assert(keys.allSatisfy { !$0.contains(".") }, "Key-value observing would read a dotted key as a key path")
        self.store = store
        self.keys = keys
        self.handler = handler
        super.init()
        for key in keys {
            last[key] = store.object(forKey: key) as? NSObject
            store.addObserver(self, forKeyPath: key, options: [], context: context)
        }
        Self.watches.removeAll { $0.observer == nil }
        Self.watches.append(Watch(observer: self))
    }

    deinit {
        for key in keys {
            store.removeObserver(self, forKeyPath: key, context: context)
        }
    }

    /// Marks this observer's own registrations: its address, which no other
    /// registration can share.
    private var context: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(self).toOpaque()
    }

    /// Different UserDefaults objects can share a suite. Ask each watcher
    /// of this key to read its own store, so separate suites stay separate.
    fileprivate static func wrote(_ key: String) {
        onMain {
            for watch in watches {
                guard let observer = watch.observer, observer.keys.contains(key) else { continue }
                observer.check(key)
            }
        }
    }

    /// Catch changes missed while the app was away. An observer released by
    /// its first handler must not receive the remaining keys.
    @MainActor package static func refresh() {
        for watch in watches {
            for key in watch.observer?.keys ?? [] {
                watch.observer?.check(key)
            }
        }
    }

    /// Read afresh for each handler: an earlier handler can change the same
    /// key. Remember it before calling out, so writing it back ends here.
    /// NSObject equality compares property lists by contents (isEqual).
    @MainActor private func check(_ key: String) {
        let current = store.object(forKey: key) as? NSObject
        guard current != last[key] else { return }
        last[key] = current
        handler(key)
    }

    /// Keep main-thread delivery synchronous, even inside another write.
    private static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// A late KVO report goes through the same comparison as a direct write.
    package override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        guard context == self.context, let key = keyPath else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
            return
        }
        Self.onMain { [weak self] in self?.check(key) }
    }
}
