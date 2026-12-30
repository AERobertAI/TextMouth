import Foundation
import TextMouthBase

/// Decodes the fields of one JSON object that people, or other versions of
/// TextMouth, may have edited.
///
/// A missing or null field quietly takes its default. A field of the wrong
/// type, a number too large to represent, or a value its rule rejects is
/// replaced and logged once, instead of failing the whole object: one bad
/// field must never discard the fields around it.
///
/// The reading and repair routines are kept generic, as in StableSort: one
/// copy serves every record's keys and every field's validator. An index of
/// thousands of rows goes through them, so a field that is missing or fine
/// takes no step that only a repair needs.
struct LenientFields<Key: CodingKey> {
    /// The object being decoded.
    private let container: KeyedDecodingContainer<Key>
    /// Names the data in log lines, such as "config.json".
    private let source: String

    /// Owners that sync can keep the original value instead of saving
    /// the display fallback when decoding fails.
    private let keep: ((Key, JSONValue) -> Void)?

    /// Wraps `container`; `source` names the data in log lines.
    init(_ container: KeyedDecodingContainer<Key>, source: String, keep: ((Key, JSONValue) -> Void)? = nil) {
        self.keep = keep
        self.container = container
        self.source = source
    }

    /// Decodes `key` and returns it after `validate`.
    ///
    /// - Parameters:
    ///   - fallback: The value when the field is missing or null, and also
    ///     when it is unreadable unless `unreadableFallback` says otherwise.
    ///   - unreadableFallback: A separate replacement for an unreadable
    ///     field, for a field whose default would make the app do work the
    ///     file never asked for.
    ///   - supported: Describes the accepted values in log lines.
    ///   - validate: Maps a decoded value to a supported one.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func value<T: Decodable & Equatable>(
        _ key: Key,
        default fallback: T,
        ifUnreadable unreadableFallback: T? = nil,
        supported: String? = nil,
        validate: (T) -> T = { $0 }
    ) -> T {
        guard container.contains(key) else { return fallback }
        switch read(T.self, forKey: key) {
        case .missing:
            return fallback
        case .unreadable:
            let replacement = unreadableFallback ?? fallback
            log(key, "could not be read as \(T.self); using \(StoredValueRepair.describe(replacement))",
                supported: supported)
            return replacement
        case .decoded(let value):
            return repaired(value, forKey: key, supported: supported) { validate($0) } ?? fallback
        }
    }

    /// Decodes an optional `key`. `validate` returns nil to drop a value the
    /// field can never hold; a missing, null, or unreadable field is nil too.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func optionalValue<T: Decodable & Equatable>(
        _ key: Key,
        validate: (T) -> T?
    ) -> T? {
        guard container.contains(key) else { return nil }
        switch read(T.self, forKey: key) {
        case .missing:
            return nil
        case .unreadable:
            log(key, "could not be read as \(T.self); using no value", supported: nil)
            return nil
        case .decoded(let value):
            return repaired(value, forKey: key, supported: nil, validate: validate)
        }
    }

    // MARK: - Private

    /// What decoding one field produced.
    private enum Reading<Value> {
        case missing
        case unreadable
        case decoded(Value)
    }

    /// Decodes `key` without throwing. Missing and null fields are `.missing`;
    /// a wrong type or an unrepresentable number is `.unreadable`.
    private func read<T: Decodable>(_ type: T.Type, forKey key: Key) -> Reading<T> {
        do {
            guard let value = try container.decodeIfPresent(type, forKey: key) else { return .missing }
            return .decoded(value)
        } catch {
            if let keep, let raw = try? container.decode(JSONValue.self, forKey: key) { keep(key, raw) }
            return .unreadable
        }
    }

    /// Validates a decoded field, logging when validation changed it.
    private func repaired<T: Equatable>(
        _ value: T,
        forKey key: Key,
        supported: String?,
        validate: (T) -> T?
    ) -> T? {
        StoredValueRepair.validated(
            value,
            source: source,
            codingPath: container.codingPath + [key],
            supported: supported,
            validate: validate
        )
    }

    /// Logs one repair of `key`.
    private func log(_ key: Key, _ detail: String, supported: String?) {
        StoredValueRepair.log(
            source: source,
            codingPath: container.codingPath + [key],
            detail: detail,
            supported: supported
        )
    }
}

// MARK: - Settings fields

extension LenientFields {
    /// A `config.json` number validated by `rule`. A missing, null, or
    /// unreadable field is the rule's config default; any other number is
    /// validated, which keeps the unset value and clamps the rest.
    func number(_ key: Key, rule: NumericSettingRule) -> Double {
        value(key, default: rule.configDefault, supported: rule.supportedDescription,
              validate: rule.validatedConfigValue)
    }

    /// A `config.json` raw value for an enum-backed preference. A missing,
    /// unreadable, or unsupported value becomes "" ("not chosen yet"), so
    /// applying the file keeps the app's current choice.
    func rawChoice<Value>(_ key: Key, rule: EnumSettingRule<Value>) -> String {
        value(key, default: "", supported: rule.supportedDescription,
              validate: rule.validatedConfigRawValue)
    }

    /// An enum-typed field stored as its raw value: the rule's default when
    /// the field is missing, unreadable, or names no case.
    func choice<Value>(_ key: Key, rule: EnumSettingRule<Value>) -> Value {
        let defaultRawValue = rule.defaultValue.rawValue
        let rawValue = value(key, default: defaultRawValue, supported: rule.supportedDescription) {
            Value(rawValue: $0) == nil ? defaultRawValue : $0
        }
        return rule.value(fromRaw: rawValue)
    }

    /// A `config.json` switch that may be absent: nil when the field is
    /// missing, null, or unreadable, which leaves the preference as it is.
    /// Switches added to the file after it first shipped read this way, so a
    /// file from an earlier version never turns one back to its default.
    func optionalFlag(_ key: Key) -> Bool? {
        optionalValue(key) { (flag: Bool) in flag }
    }

    /// A `config.json` number validated by `rule` that may be absent: nil
    /// when the field is missing, null, or unreadable, which leaves the
    /// preference as it is; any other number is clamped into the rule's range.
    func optionalNumber(_ key: Key, rule: NumericSettingRule) -> Double? {
        optionalValue(key) { (number: Double) in rule.validatedConfigValue(number) }
    }

    /// A `config.json` whole-number threshold validated by `rule` that may
    /// be absent: nil when the field is missing, null, or not a whole
    /// number, which leaves the preference as it is; any negative number is
    /// the rule's off value, and any other is clamped into its range.
    func optionalThreshold(_ key: Key, rule: ThresholdSettingRule) -> Int? {
        optionalValue(key) { (threshold: Int) in rule.validated(threshold) }
    }

    /// A `config.json` set of characters validated by `rule` that may be
    /// absent: nil when the field is missing, null, or not text, which
    /// leaves the preference as it is; text keeps only the characters the
    /// rule admits, each once. Text left empty is kept as it is, and, like
    /// any empty text in the file, applying it keeps the current set.
    func optionalCharacterSet(_ key: Key, rule: CharacterSetSettingRule) -> String? {
        optionalValue(key) { (text: String) in rule.validated(text) }
    }

    /// A `config.json` object holding an entry for each case of `rule`'s enum
    /// that it sets, read entry by entry so that one unusable entry never
    /// discards the others.
    ///
    /// An entry that names no case, cannot be read, or holds a value the rule
    /// cannot use is logged and left out, which keeps that case's current
    /// value; a usable value is kept as TextMouth writes it. A missing or
    /// null field holds no entries, and so does one that is not an object,
    /// which is logged.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    func entries<Case, FileValue: Decodable & Equatable, Value>(
        _ key: Key,
        rule: KeyedSettingRule<Case, FileValue, Value>
    ) -> [String: FileValue] {
        guard let object = object(at: key) else { return [:] }
        var kept: [String: FileValue] = [:]
        for entry in object.allKeys {
            let path = container.codingPath + [key, entry]
            guard rule.names(entry.stringValue) else {
                StoredValueRepair.log(source: source, codingPath: path,
                                      detail: "names nothing TextMouth knows; ignoring it",
                                      supported: rule.supportedDescription)
                continue
            }
            guard let value = try? object.decode(FileValue.self, forKey: entry) else {
                StoredValueRepair.log(source: source, codingPath: path,
                                      detail: "could not be read as \(FileValue.self); keeping the current value",
                                      supported: rule.supportedDescription)
                continue
            }
            kept[entry.stringValue] = StoredValueRepair.validated(
                value,
                source: source,
                codingPath: path,
                supported: rule.supportedDescription,
                validate: rule.validatedConfigValue
            )
        }
        return kept
    }

    /// The JSON object at `key`, to read entry by entry: nil when the field
    /// is missing or null, and nil, logged, when it is not an object.
    private func object(at key: Key) -> KeyedDecodingContainer<AnyCodingKey>? {
        // decodeNil is true for null and throws for a missing field, so only
        // a field holding a value goes on.
        guard (try? container.decodeNil(forKey: key)) == false else { return nil }
        do {
            return try container.nestedContainer(keyedBy: AnyCodingKey.self, forKey: key)
        } catch {
            log(key, "could not be read as an object; using no entries", supported: nil)
            return nil
        }
    }
}

// MARK: - Saved book state fields

extension LenientFields {
    /// A chapter index or character offset every saved position has: 0 when
    /// the field is missing or unreadable (a number no `Int` can hold, for
    /// example), and never negative.
    func position(_ key: Key) -> Int {
        value(key, default: 0, validate: SettingsPolicy.validatedPosition)
    }

    /// An optional index or offset, never negative; nil when the field is
    /// missing or unreadable.
    func optionalPosition(_ key: Key) -> Int? {
        optionalValue(key) { SettingsPolicy.validatedPosition($0) }
    }

    /// A word or character count; nil when missing, unreadable, or negative.
    func count(_ key: Key) -> Int? {
        optionalValue(key, validate: SettingsPolicy.validatedCount)
    }
}

// MARK: - A field that reads as absent when damaged

/// An optional field of a stored record that decodes as nil when its value
/// cannot be read, as `LenientFields.optionalValue(_:validate:)` reads the
/// same field of a library row, and is left out of the file when nil. For a
/// record that decodes by synthesis, such as `BookMetadata`, whose other
/// fields stay strict: one damaged field must not discard the record around
/// it, and a hand-written decoder of every field would silently drop the next
/// field added. Declare it as
/// `@LenientOptional var textEncoding: String? = nil`.
@propertyWrapper
struct LenientOptional<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
    }

    // A keyed container reads and writes the field through the extensions
    // below, which are lenient and leave nil out. These stand for any other
    // container, which has no key to leave out.
    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Value?.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// A `LenientOptional` field: nil when it is missing, null, or cannot be
    /// read (the last logged as a repair).
    func decode<Value: Codable & Equatable & Sendable>(
        _ type: LenientOptional<Value>.Type,
        forKey key: Key
    ) throws -> LenientOptional<Value> {
        let fields = LenientFields(self, source: SettingsPolicy.bookStateSource)
        return LenientOptional(wrappedValue: fields.optionalValue(key) { (value: Value) in value })
    }
}

extension KeyedEncodingContainer {
    /// A `LenientOptional` field is left out of the file when it is nil, as an
    /// optional one is.
    mutating func encode<Value: Codable & Equatable & Sendable>(
        _ value: LenientOptional<Value>,
        forKey key: Key
    ) throws {
        try encodeIfPresent(value.wrappedValue, forKey: key)
    }
}

// MARK: - Repair log

/// Records every repair of a stored value in the debug log, so a preference
/// or a reading position that changed while loading can be traced to the
/// value that was on disk.
enum StoredValueRepair {
    /// Returns `validate(value)`, logging one line when validation changed it,
    /// and only then working out `codingPath`.
    @inline(never)
    @_semantics("optimize.sil.specialize.generic.never")
    static func validated<T: Equatable>(
        _ value: T,
        source: String,
        codingPath: @autoclosure () -> [CodingKey],
        supported: String? = nil,
        validate: (T) -> T?
    ) -> T? {
        let validated = validate(value)
        if validated != value {
            let replacement = validated.map { describe($0) } ?? "no value" // l10n: no (debug log text)
            log(source: source, codingPath: codingPath(),
                detail: "replaced unsupported value \(describe(value)) with \(replacement)",
                supported: supported)
        }
        return validated
    }

    /// Records one repair as a storage event in the debug log. Logging runs
    /// on a background queue, so this is safe from any thread and never
    /// blocks decoding.
    static func log(source: String, codingPath: [CodingKey], detail: String, supported: String? = nil) {
        var message = "STORED_VALUE_REPAIRED \(source) \(pathDescription(codingPath)): \(detail)"
        if let supported {
            message += " (supported: \(supported))"
        }
        DiagnosticLog.event(.storage, message)
    }

    /// A value as log lines show it: text is quoted, so an empty string is
    /// visible as "".
    static func describe<Value>(_ value: Value) -> String {
        String(reflecting: value)
    }

    /// Renders a coding path the way it reads in the file, for example
    /// `books[3].readingPosition.characterOffset`.
    static func pathDescription(_ codingPath: [CodingKey]) -> String {
        codingPath.reduce(into: "") { path, key in
            if let index = key.intValue {
                path += "[\(index)]"
            } else {
                path += path.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
    }
}
