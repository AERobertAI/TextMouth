import Foundation
import TextMouthBase

/// A stored whole number checked by one of the app's rules (`ThresholdSettingRule`), which stays in the app, above
/// TextMouthBase, where `StoredPreference` is (FR76).
extension StoredPreference where Value == Int {
    /// A whole number saved under `rule`'s key, read and written through the
    /// rule, so every reader of the store sees a validated value: the rule's
    /// default until one is saved, its off value for any negative one, and a
    /// value clamped into its range otherwise.
    static func threshold(_ rule: ThresholdSettingRule) -> StoredPreference<Int> {
        StoredPreference(
            key: rule.key,
            read: { store, _ in rule.storedValue(in: store) },
            write: { value, store, key in store.set(rule.validated(value), forKey: key) }
        )
    }
}
