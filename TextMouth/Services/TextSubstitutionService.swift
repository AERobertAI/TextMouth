#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// One step up or down in the ordered rule list. Rules apply from the top
/// down, so moving a rule up makes it apply earlier.
enum SubstitutionRuleMoveDirection {
    case up
    case down

    /// The index one step from `index` in a list of `count` rules, or nil
    /// when there is no such step: the rule is already first (moving up) or
    /// last (moving down), or `index` is not a position in the list.
    func destination(from index: Int, count: Int) -> Int? {
        // Check `index` first so the step below can never overflow.
        guard index >= 0, index < count else { return nil }
        let destination = self == .up ? index - 1 : index + 1
        return destination >= 0 && destination < count ? destination : nil
    }
}

/// Result of applying substitutions: modified text + bidirectional offset mapping.
/// Uses OffsetMap internally for offset conversion, and exposes it for pipeline composition.
///
/// It holds no copy of the original text: nothing reads one, and a cached
/// speech would keep a source chapter alive by it (the audit's C17, M5).
struct TextTransformation {
    let modifiedText: String
    /// The offset map for this substitution stage (modified↔original).
    /// Exposed so it can be composed with other pipeline stages.
    let offsetMap: ComposedOffsetMap

    /// Each rule works in the previous rule's output coordinates. Retain the
    /// stages so subsequent edits cannot invalidate earlier breakpoints.
    init(modifiedText: String, offsetMaps: [OffsetMap]) {
        self.modifiedText = modifiedText
        self.offsetMap = ComposedOffsetMap(stages: offsetMaps)
    }

    /// Identity transformation (no changes).
    static func identity(_ text: String) -> TextTransformation {
        TextTransformation(modifiedText: text, offsetMaps: [])
    }

    /// Convert an offset in the modified text to the corresponding offset in the original text.
    func toOriginalOffset(_ modified: Int) -> Int {
        offsetMap.toOriginal(modified)
    }

    /// Convert an offset in the original text to the corresponding offset in the modified text.
    func toModifiedOffset(_ original: Int) -> Int {
        offsetMap.toModified(original)
    }
}

/// The literal matches of pronunciation rules and transcript corrections
/// within words. Both need the text's own UTF-16 ranges, even when changing
/// the case of a letter would change its length.
enum LiteralRuleSearch {
    /// Visit nonoverlapping matches in order. The caller has already made
    /// any allowances for different quotation marks and spaces.
    static func enumerate(_ pattern: String, in text: String, caseSensitive: Bool, visit: (NSRange) -> Void) {
        guard !pattern.isEmpty else { return }
        // A case-insensitive search beginning with a digit, even after
        // punctuation, can take 6” for 6", 6… for 6... and ²x for 2x.
        // Ask for it only for letters with case. Where numbers and letters
        // mix, verify each candidate by folding case alone. Swift equality
        // still recognizes an accent written as a separate combining mark.
        let ignoresCase = !caseSensitive && pattern.lowercased() != pattern.uppercased()
        let options: NSString.CompareOptions = ignoresCase ? [.caseInsensitive] : []
        let verify = ignoresCase && pattern.unicodeScalars.contains { $0.properties.numericType != nil }
        let expected = verify ? pattern.folding(options: .caseInsensitive, locale: nil) : nil
        let source = text as NSString
        var start = 0
        while start < source.length {
            let remaining = NSRange(location: start, length: source.length - start)
            let match = source.range(of: pattern, options: options, range: remaining)
            guard match.location != NSNotFound, match.length > 0 else { break }
            if let expected, source.substring(with: match).folding(options: .caseInsensitive, locale: nil) != expected {
                // A real match can start inside a rejected one, as the
                // second "2x2x" in "²x2x2x" does.
                start = NSMaxRange(source.rangeOfComposedCharacterSequence(at: match.location))
                continue
            }
            visit(match)
            start = NSMaxRange(match)
        }
    }
}

/// The substitution rules in force at one moment, each compiled and ready
/// to match: everything applying them reads, as values.
///
/// `TextSubstitutionService.substitutionPass` makes one from its rules, and
/// its `transform(_:)` applies one. Being `Sendable`, a pass carries the
/// rules off the main actor, where speech for a long chapter is prepared;
/// being `Equatable`, it tells a prepared chapter whether the rules it was
/// prepared with are still the ones in force (PERF02).
struct SubstitutionPass: Equatable, Sendable {
    /// How one rule finds its matches.
    enum Matcher: Equatable, Sendable {
        /// The pattern as literal text, found by `NSString`'s search.
        case literal
        /// A regular expression, with the template its matches are replaced
        /// by: a regex rule's own pattern and replacement, or a whole-word
        /// rule's literal pattern between word-boundary lookarounds and its
        /// replacement escaped to be taken literally.
        case expression(NSRegularExpression, template: String)
        /// A pattern that did not compile, which matches nothing.
        case nothing
    }

    /// One rule ready to match.
    struct CompiledRule: Equatable, Sendable {
        /// The rule as the user wrote it.
        let rule: SubstitutionRule
        /// How its matches are found.
        let matcher: Matcher
    }

    /// One match of a rule: the UTF-16 range it covers in the text it was
    /// found in, and the text to put there, with any group references of a
    /// regular expression already filled in.
    struct Replacement: Sendable {
        let range: NSRange
        let replacement: String

        /// A match in the joined spelling includes only the discretionary
        /// breaks inside it. Keep breaks at its edges for the next rule.
        func inMarkedText(using map: OffsetMap) -> Self {
            let start = map.toSource(range.location)
            let end = range.length == 0 ? start : map.toSource(NSMaxRange(range) - 1) + 1
            return Self(range: NSRange(location: start, length: end - start), replacement: replacement)
        }

        /// If only the breaks moved, align the letters one for one.
        /// At each boundary retain the marks both spellings have in common.
        func alignSoftHyphens(in original: Substring) -> OffsetMap? {
            var before = original.utf16.makeIterator(), after = replacement.utf16.makeIterator()
            var map = SpanReplacementMap(), cursor = 0
            map.mapsWholeSpans = true
            while true {
                var left = before.next(), right = after.next(), old = 0, new = 0
                while left == 0xAD { old += 1; left = before.next() }
                while right == 0xAD { new += 1; right = after.next() }
                guard left == right else { return nil }
                if old != new {
                    let kept = min(old, new)
                    map.replace(sourceRange: (cursor + kept)..<(cursor + old), withLength: new - kept)
                }
                guard left != nil else { return map.offsetMap }
                cursor += old + 1
            }
        }
    }

    /// A text that rules look in, with the folded copy that those of several
    /// words and those with an apostrophe or a double quotation mark share:
    /// made once, for the first of them, since an imported lexicon can hold
    /// thousands.
    struct SearchedText {
        let text: String
        /// The text with its apostrophes and double quotation marks straight and
        /// its spaces plain. The fold moves no offset, so a match stands at the
        /// same place in `text`.
        private(set) lazy var folded = text.foldingApostrophesAndSpaces()

        /// `text`, not folded yet.
        init(_ text: String) { self.text = text }
    }

    /// The rules, in the order they apply; empty while substitutions are off.
    let rules: [CompiledRule]

    /// No rules at all: what applies while substitutions are off.
    static let none = SubstitutionPass(rules: [])

    /// An explicit pattern needs the marked spelling. Rewriting the pattern
    /// could change a character class or leave a pattern empty.
    var readsSoftHyphens: Bool { rules.contains { $0.rule.pattern.hasSoftHyphens } }

    /// Restore the runs at their positions after equations, symbols and
    /// pauses. The earlier maps already count them on both sides.
    static func restoringSoftHyphens(in text: String, from map: OffsetMap) -> String {
        let marks = stride(from: 0, to: map.points.count - 1, by: 2).map { index in
            let first = map.points[index]
            let count = map.points[index + 1].cumulativeDelta - first.cumulativeDelta
            return Replacement(range: NSRange(location: first.targetPos, length: 0), replacement: String(repeating: "\u{AD}", count: count))
        }
        return applying(marks, to: text)?.text ?? text
    }

    /// Apply rules in order. When a rule can see a soft hyphen, keep
    /// both spellings and start the map in the marked one.
    func transform(_ text: String, marked: (text: String, map: OffsetMap)? = nil) -> TextTransformation {
        guard !rules.isEmpty else { return .identity(text) }

        // Apply rules sequentially and compose their coordinate maps. Sorting
        // all rules' breakpoints together mixes different intermediate texts.
        var current = SearchedText(marked?.text ?? text)
        var joined = SearchedText(text)
        var omissions = marked?.map ?? .identity
        var stages: [OffsetMap] = []

        for rule in rules {
            let edits: [Replacement]
            if omissions.hasChanges, !rule.rule.pattern.hasSoftHyphens {
                edits = replacements(of: rule, in: &joined).map { $0.inMarkedText(using: omissions) }
            } else {
                edits = replacements(of: rule, in: &current)
            }
            guard !edits.isEmpty else { continue }
            // A mark elsewhere must not change an ordinary rule's map.
            let changesMarks = rule.rule.replacement.hasSoftHyphens || (omissions.hasChanges && edits.contains {
                omissions.toTarget(NSMaxRange($0.range)) - omissions.toTarget($0.range.location) != $0.range.length
            })
            guard let stage = Self.applying(edits, to: current.text, keepMarkedSpans: changesMarks) else { continue }
            current = SearchedText(stage.text)
            stages.append(stage.offsetMap)
            if omissions.hasChanges || changesMarks {
                let plain = stage.text.joiningSoftHyphens
                joined = SearchedText(plain.text)
                omissions = plain.map
            }
        }
        if omissions.hasChanges {
            stages.append(omissions)
            current = joined
        }

        return TextTransformation(modifiedText: current.text, offsetMaps: stages)
    }

    /// Every match of `rule` in `searched`, in text order.
    func replacements(of rule: CompiledRule, in searched: inout SearchedText) -> [Replacement] {
        switch rule.matcher {
        case .literal:
            return Self.literalReplacements(of: rule.rule, in: &searched)
        case .expression(let regex, let template):
            let text = searched.text
            let fullRange = NSRange(location: 0, length: (text as NSString).length)
            return regex.matches(in: text, range: fullRange).map { match in
                Replacement(
                    range: match.range,
                    replacement: regex.replacementString(for: match, in: text, offset: 0, template: template)
                )
            }
        case .nothing:
            return []
        }
    }

    /// Every match of a plain rule's literal pattern in `searched`, each
    /// searched for after the one before, ignoring letter case unless the
    /// rule is case sensitive. An apostrophe, a double quotation mark, or a
    /// space in its words is any of its kinds: a keyboard types one, and a book
    /// can have another.
    private static func literalReplacements(of rule: SubstitutionRule, in searched: inout SearchedText) -> [Replacement] {
        var results: [Replacement] = []
        let folded = rule.pattern.foldingMarksInWords()
        let text = folded == nil ? searched.text : searched.folded
        LiteralRuleSearch.enumerate(folded ?? rule.pattern, in: text, caseSensitive: rule.caseSensitive) { match in
            results.append(Replacement(range: match, replacement: rule.replacement))
        }
        return results
    }

    /// `text` with one rule's `replacements` made, and the map between
    /// offsets in `text` and in the result; nil when none can be made.
    ///
    /// `replacements` are a rule's matches in `text`, in text order and not
    /// overlapping, as the matchers find them. Their ranges count UTF-16 code
    /// units, as `NSRegularExpression` and `NSString` report them. A range
    /// that does not convert to indices of `text` is left out, from the text
    /// and from the map alike, so an invalid Unicode range never shifts later
    /// offsets; a matcher that broke its promise of order is treated the same
    /// way rather than trapping.
    ///
    /// The result is built in one forward pass: the text between matches,
    /// then each replacement, appended in turn, with every range converted
    /// against `text`, which never changes, so finding where its UTF-16
    /// offsets fall is paid for once. Making the replacements in place, back
    /// to front, rescanned the changed text for every match on non-ASCII
    /// text, so time grew with the chapter's length times its matches
    /// (PERF01: 3.4 s for a chapter of a million UTF-16 units). Both make the
    /// same replacements: that pass changed only text after the range it
    /// converted next, and Foundation converts a range on Unicode scalar
    /// boundaries, so each range met the same characters there as it does
    /// here.
    static func applying(
        _ replacements: [Replacement],
        to text: String,
        keepMarkedSpans: Bool = false
    ) -> (text: String, offsetMap: OffsetMap)? {
        var result = ""
        // Most rules change little, so the result is about as long as `text`.
        result.reserveCapacity(text.utf8.count)
        var copiedUpTo = text.startIndex
        // After a replacement, a result offset plus the cumulative
        // difference in length gives its offset in the source.
        var madeReplacement = false
        var totalDelta = 0
        var points: [(targetPos: Int, cumulativeDelta: Int)] = []
        points.reserveCapacity(replacements.count)

        for replacement in replacements {
            guard let bounds = Range(replacement.range, in: text),
                  bounds.lowerBound >= copiedUpTo else { continue }
            result += text[copiedUpTo..<bounds.lowerBound]
            result += replacement.replacement
            copiedUpTo = bounds.upperBound
            madeReplacement = true

            let replacementLength = replacement.replacement.utf16Length
            let lengthChange = replacement.range.length - replacementLength
            let start = replacement.range.location - totalDelta
            // A mark can become several words, or a run of marks can
            // disappear inside a match. Keep both directions within it.
            if keepMarkedSpans {
                if let aligned = replacement.alignSoftHyphens(in: text[bounds]) {
                    for edge in aligned.points {
                        points.append((start + edge.targetPos, totalDelta + edge.cumulativeDelta))
                    }
                    totalDelta += lengthChange
                    continue
                }
                guard lengthChange != 0 else { continue }
                points.append((start, totalDelta))
            }
            totalDelta += lengthChange
            points.append((start + replacementLength, totalDelta))
        }

        guard madeReplacement else { return nil }
        result += text[copiedUpTo...]
        return (result, OffsetMap(points: points, mapsWholeSpans: keepMarkedSpans))
    }
}

/// Manages text substitution rules and applies them to text before TTS.
///
/// It also keeps the repeated-symbol settings (Text settings, Repeated
/// Symbols), which speech preparation applies just before the punctuation
/// pauses and these rules; see `repeatedSymbolRule`.
@MainActor
final class TextSubstitutionService: ObservableObject {
    @Published var rules: [SubstitutionRule] = []
    /// Whether the rules apply at all. A change made here is saved to the
    /// preferences store; a change made there by anyone else, such as the
    /// settings model applying an edit of config.json, is taken up here at
    /// once, and published, so open readers prepare their speech again.
    @Published var isEnabled: Bool = true {
        didSet { save(isEnabled, as: Self.enabledPreference) }
    }

    /// How speech reads a run of a repeated symbol. Saved and followed in
    /// the preferences store exactly as `isEnabled` is, and independent of
    /// it: switching the substitution rules off leaves this setting alone.
    @Published var repeatedSymbolStyle: RepeatedSymbolStyle {
        didSet { save(repeatedSymbolStyle, as: Self.repeatedSymbolStylePreference) }
    }

    /// The fewest symbols a run must have to be read as a count or left
    /// out, from 2 to 99, or -1 to read every symbol. A value set here is
    /// validated first, as `SettingsPolicy.repeatedSymbolThreshold` reads a
    /// stored one, then saved and followed like `isEnabled`; setting the
    /// value already in force publishes and saves nothing.
    var repeatedSymbolThreshold: Int {
        get { storedRepeatedSymbolThreshold }
        set {
            let validated = SettingsPolicy.repeatedSymbolThreshold.validated(newValue)
            guard validated != storedRepeatedSymbolThreshold else { return }
            storedRepeatedSymbolThreshold = validated
        }
    }

    /// The symbols that can form runs, each once, in the order the user
    /// listed them. A value set here keeps only its punctuation and symbols,
    /// each once, then is saved and followed like `isEnabled`; setting the
    /// set already in force publishes and saves nothing.
    var repeatedSymbolSet: String {
        get { storedRepeatedSymbolSet }
        set {
            let validated = SettingsPolicy.repeatedSymbolSet.validated(newValue)
            guard validated != storedRepeatedSymbolSet else { return }
            storedRepeatedSymbolSet = validated
        }
    }

    /// The validated threshold; use `repeatedSymbolThreshold`. Validation
    /// happens in that setter because a published property's own observer
    /// runs again when it assigns the property, so clamping there would
    /// publish twice.
    @Published private var storedRepeatedSymbolThreshold: Int {
        didSet { save(storedRepeatedSymbolThreshold, as: Self.repeatedSymbolThresholdPreference) }
    }

    /// The validated symbol set; use `repeatedSymbolSet`.
    @Published private var storedRepeatedSymbolSet: String {
        didSet { save(storedRepeatedSymbolSet, as: Self.repeatedSymbolSetPreference) }
    }

    /// The repeated-symbol settings in force, as speech preparation applies
    /// them. Built afresh from the three settings each time, so a reader
    /// preparing its next chapter always uses the current ones.
    var repeatedSymbolRule: RepeatedSymbolRule {
        RepeatedSymbolRule(style: repeatedSymbolStyle, threshold: repeatedSymbolThreshold, symbols: repeatedSymbolSet)
    }

    /// The substitution switch in the preferences store: on until the user
    /// turns it off. Every release has used its key, so the choice keeps
    /// loading; the settings model mirrors it in config.json through this
    /// same definition.
    nonisolated static let enabledPreference = StoredPreference.flag("substitutionsEnabled", default: true)

    /// The repeated-symbol style in the preferences store, saved as its raw
    /// value ("repeat", "count", or "omit"); `SettingsPolicy` supplies the
    /// key and the default, which an unsupported value also reads as.
    nonisolated static let repeatedSymbolStylePreference = StoredPreference<RepeatedSymbolStyle>(
        key: SettingsPolicy.repeatedSymbolStyle.key,
        read: { store, key in SettingsPolicy.repeatedSymbolStyle.value(fromRaw: store.object(forKey: key) as? String) },
        write: { style, store, key in store.set(style.rawValue, forKey: key) }
    )

    /// The repeated-symbol threshold in the preferences store, saved as a
    /// whole number and read through `SettingsPolicy.repeatedSymbolThreshold`.
    nonisolated static let repeatedSymbolThresholdPreference = StoredPreference<Int>(
        key: SettingsPolicy.repeatedSymbolThreshold.key,
        read: { store, _ in SettingsPolicy.repeatedSymbolThreshold.storedValue(in: store) },
        write: { threshold, store, key in
            store.set(SettingsPolicy.repeatedSymbolThreshold.validated(threshold), forKey: key)
        }
    )

    /// The repeated-symbol set in the preferences store, saved as text and
    /// read through `SettingsPolicy.repeatedSymbolSet`.
    nonisolated static let repeatedSymbolSetPreference = StoredPreference<String>(
        key: SettingsPolicy.repeatedSymbolSet.key,
        read: { store, _ in SettingsPolicy.repeatedSymbolSet.storedValue(in: store) },
        write: { symbols, store, key in store.set(SettingsPolicy.repeatedSymbolSet.validated(symbols), forKey: key) }
    )

    /// The keys of every preference this service keeps: the substitution
    /// switch and the three repeated-symbol settings. The settings model
    /// mirrors them all in config.json.
    nonisolated static var preferenceKeys: [String] {
        [
            enabledPreference.key,
            repeatedSymbolStylePreference.key,
            repeatedSymbolThresholdPreference.key,
            repeatedSymbolSetPreference.key,
        ]
    }

    /// The store this service's preferences are saved to and followed in:
    /// this process's preferences for the app's shared service, and for a
    /// test's own service only a store the test passes. Nil saves and
    /// follows nothing.
    private let preferences: UserDefaults?
    /// Reports changes to this service's preferences in `preferences`.
    private var storeObserver: PreferenceObserver?
    /// True while the service takes values from the store, which already
    /// holds them, so nothing is written back.
    private var isFollowingStore = false

    /// Cached compiled regexes keyed by rule ID
    private var regexCache: [UUID: NSRegularExpression] = [:]

    /// Cached compiled regexes for whole-word rules. Kept separate from
    /// `regexCache` because the underlying pattern is different (the
    /// stored pattern wrapped with Unicode-aware lookarounds), and we
    /// don't want a regex-mode rule's compiled form to be reused if the
    /// user toggles it through plain+wholeWord and back.
    private var wholeWordRegexCache: [UUID: NSRegularExpression] = [:]

    /// Whether the rules in use only stand in for substitutions.json, left
    /// unread because the library model found the data directory unavailable
    /// (FR02); they are replaced by the file's once the library is back.
    private(set) var rulesAwaitDataDirectory = false
    /// Hears when the data directory is available again.
    private var availabilitySubscription: AnyCancellable?

    /// Whether the rules in use stand in for substitutions.json, found only
    /// in the cloud (FR02 polish: several Macs): it was not read, since
    /// reading it here, on the main thread, would have waited on the
    /// network, and the sync service was asked for it. The standard rules
    /// stand in meanwhile, and nothing is saved over the file, which holds
    /// the user's own rules: it is read again when the app becomes active
    /// and before each save, and once it is on this Mac its rules replace
    /// the stand-ins, as when the data directory comes back.
    private(set) var rulesAwaitFileInCloud = false
    /// Whether the rules in use are the standard rules, standing in for a
    /// substitutions.json that isn't there: at a first launch, or on a new
    /// Mac whose library is in the cloud before the sync service has brought
    /// the file down (FR02 polish: several Macs). They are kept in memory
    /// only, and written once a rule changes, so that a file the sync service
    /// brings down meanwhile is taken up as it came rather than met by one of
    /// this Mac's own, which the sync service would keep beside it as a
    /// conflict copy. The file is looked for again as the app becomes active
    /// and before each save (`readFileThatArrived()`).
    private(set) var rulesStandInForMissingFile = false
    /// Whether the rules in use began as the standard ones, in place of a
    /// substitutions.json that wasn't there or couldn't be used. A rule they
    /// lack may then be one that file held, and the sync takes none for
    /// deleted, until a merge has put the other devices' rules among them
    /// (FR117). A save doesn't end this: the file it writes lacks them too.
    private(set) var rulesMayLackTheirOwn = false
    /// Reads substitutions.json: with dataless files left in the cloud,
    /// unless a test reads it otherwise.
    var readFile: SavedFile.Reader = SavedFile.readWithoutDownloading
    /// Hears when the app becomes active, to read a file that waited in the
    /// cloud again.
    private var activationSubscription: AnyCancellable?

    static let shared = TextSubstitutionService()

    /// The app's service: `isEnabled` and the repeated-symbol settings from
    /// this process's preferences, which it then follows, and the rules from
    /// substitutions.json, read again when the data directory comes back
    /// after it was unavailable, and when the app becomes active while the
    /// file waits in the cloud or isn't there yet.
    private init() {
        let preferences = TextMouthRuntime.current.preferences
        self.preferences = preferences
        isEnabled = Self.storedIsEnabled(in: preferences)
        repeatedSymbolStyle = Self.repeatedSymbolStylePreference.read(from: preferences)
        storedRepeatedSymbolThreshold = Self.repeatedSymbolThresholdPreference.read(from: preferences)
        storedRepeatedSymbolSet = Self.repeatedSymbolSetPreference.read(from: preferences)
        loadRules()
        followStore(in: preferences)
        availabilitySubscription = NotificationCenter.default
            .publisher(for: .dataDirectoryDidBecomeAvailable)
            .sink { [weak self] _ in self?.dataDirectoryBecameAvailable() }
        activationSubscription = NotificationCenter.default
            .publisher(for: PlatformApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.readFileWaitingInTheCloud()
                self?.readFileThatArrived()
            }
    }

    /// A service of the caller's own: for deterministic production-target
    /// tests, and for the rule editor's Test button, which shows what one
    /// rule does. It deliberately does not read or write the persisted rule
    /// file. Given a store, it saves and follows its preferences only there,
    /// reading the repeated-symbol settings from it; without one, it saves
    /// nothing and starts from the standard repeated-symbol settings, so
    /// changing a setting leaves nothing behind.
    init(
        rules: [SubstitutionRule],
        isEnabled: Bool = true,
        preferences: UserDefaults? = nil
    ) {
        self.preferences = preferences
        self.rules = rules
        self.isEnabled = isEnabled
        let standard = RepeatedSymbolRule.standard
        repeatedSymbolStyle = preferences.map { Self.repeatedSymbolStylePreference.read(from: $0) } ?? standard.style
        storedRepeatedSymbolThreshold = preferences.map { Self.repeatedSymbolThresholdPreference.read(from: $0) }
            ?? standard.threshold
        storedRepeatedSymbolSet = preferences.map { Self.repeatedSymbolSetPreference.read(from: $0) } ?? standard.symbols
        if let preferences {
            followStore(in: preferences)
        }
    }

    /// Whether substitutions are on as `preferences` records it: on unless
    /// the user turned them off.
    static func storedIsEnabled(in preferences: UserDefaults) -> Bool {
        enabledPreference.read(from: preferences)
    }

    /// Takes up each change to this service's preferences in `preferences`
    /// from then on.
    private func followStore(in preferences: UserDefaults) {
        storeObserver = PreferenceObserver(keys: Self.preferenceKeys, in: preferences) { [weak self] _ in
            self?.takePreferencesFromStore()
        }
    }

    /// Sets each preference to the store's value where someone else changed
    /// it there, writing nothing back. A preference that did not change is
    /// not set, so it publishes nothing.
    private func takePreferencesFromStore() {
        guard let preferences else { return }
        isFollowingStore = true
        defer { isFollowingStore = false }
        adopt(Self.enabledPreference, into: \.isEnabled, from: preferences)
        adopt(Self.repeatedSymbolStylePreference, into: \.repeatedSymbolStyle, from: preferences)
        adopt(Self.repeatedSymbolThresholdPreference, into: \.repeatedSymbolThreshold, from: preferences)
        adopt(Self.repeatedSymbolSetPreference, into: \.repeatedSymbolSet, from: preferences)
    }

    /// Sets the property at `keyPath` to `preference`'s value in `store`
    /// when the two differ.
    private func adopt<Value>(
        _ preference: StoredPreference<Value>,
        into keyPath: ReferenceWritableKeyPath<TextSubstitutionService, Value>,
        from store: UserDefaults
    ) {
        let stored = preference.read(from: store)
        if self[keyPath: keyPath] != stored {
            self[keyPath: keyPath] = stored
        }
    }

    /// Saves a preference changed through this service to the store, unless
    /// the change came from the store or the service keeps no store.
    private func save<Value>(_ value: Value, as preference: StoredPreference<Value>) {
        guard !isFollowingStore, let preferences else { return }
        preference.write(value, to: preferences)
    }

    // MARK: - Rule Management

    func addRule(_ rule: SubstitutionRule) {
        rules.append(rule)
        invalidateCache(for: rule.id)
        saveRules()
    }

    /// Saves an edited rule in its place. One that isn't in the list any more,
    /// since another device changed or deleted it while it was being edited
    /// (FR117), is added at the end: the edit is never dropped.
    func updateRule(_ rule: SubstitutionRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return addRule(rule) }
        rules[index] = rule
        invalidateCache(for: rule.id)
        saveRules()
    }

    /// Remove the rule and both compiled forms before saving the list.
    func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
        invalidateCache(for: id)
        saveRules()
    }

    func toggleRule(id: UUID) {
        if let index = rules.firstIndex(where: { $0.id == id }) {
            rules[index].isEnabled.toggle()
            saveRules()
        }
    }

    func moveRule(from source: IndexSet, to destination: Int) {
        rules.move(fromOffsets: source, toOffset: destination)
        saveRules()
    }

    /// Move the rule with `id` one step up or down and save the new order.
    ///
    /// One step swaps the rule with its neighbour, so every other rule keeps
    /// its place. Nothing changes, and nothing is saved, when the rule is
    /// unknown or already at that end of the list.
    ///
    /// - Returns: The rule's new index, or nil when it did not move.
    @discardableResult
    func moveRule(id: UUID, direction: SubstitutionRuleMoveDirection) -> Int? {
        guard let index = rules.firstIndex(where: { $0.id == id }),
              let destination = direction.destination(from: index, count: rules.count) else {
            return nil
        }
        rules.swapAt(index, destination)
        saveRules()
        return destination
    }

    // MARK: - Text Transformation

    /// Apply all enabled rules to the text, returning the modified text and an offset mapping.
    func transform(_ text: String) -> TextTransformation {
        let (joined, hyphens) = text.joiningSoftHyphens
        let pass = substitutionPass
        guard hyphens.hasChanges else { return pass.transform(joined) }
        if pass.readsSoftHyphens { return pass.transform(joined, marked: (text, hyphens)) }
        let result = pass.transform(joined)
        return TextTransformation(modifiedText: result.modifiedText, offsetMaps: [hyphens] + result.offsetMap.stages)
    }

    /// The rules in force now, each compiled and ready to apply: nothing
    /// while substitutions are off, and otherwise every enabled rule with a
    /// pattern, in order. A value, so speech can be prepared with it off the
    /// main actor, and so a prepared chapter can tell whether the rules it
    /// was prepared with are still the ones in force (PERF02).
    var substitutionPass: SubstitutionPass {
        guard isEnabled else { return .none }
        return SubstitutionPass(rules: rules.filter { $0.isEnabled && !$0.pattern.isEmpty }.map { compiled($0) })
    }

    /// `rule` ready to match: a regex rule with its own pattern, a whole-word
    /// rule with its literal pattern between word-boundary lookarounds, and
    /// any other rule as literal text. A pattern that does not compile
    /// matches nothing.
    private func compiled(_ rule: SubstitutionRule) -> SubstitutionPass.CompiledRule {
        let regex: NSRegularExpression?
        let template: String
        if rule.isRegex {
            // Only a regex rule interprets group references such as $1.
            template = rule.replacement
            regex = Self.cachedRegex(rule.pattern, for: rule, in: &regexCache)
        } else if rule.isWholeWordEffective {
            // A literal dollar sign or backslash in a pronunciation must survive.
            template = NSRegularExpression.escapedTemplate(for: rule.replacement)
            regex = Self.cachedRegex(Self.wholeWordPattern(rule.pattern), for: rule, in: &wholeWordRegexCache)
        } else {
            return SubstitutionPass.CompiledRule(rule: rule, matcher: .literal)
        }
        let matcher = regex.map { SubstitutionPass.Matcher.expression($0, template: template) }
        return SubstitutionPass.CompiledRule(rule: rule, matcher: matcher ?? .nothing)
    }

    /// Match a literal between Unicode word boundaries. A combining mark
    /// belongs to the preceding letter, and the literal itself can be
    /// punctuation such as "|", where a plain \b would fail. An apostrophe or
    /// a double quotation mark in the word is any of its kinds, as in a rule
    /// of no whole word. No space comes here, of any kind: a rule of several
    /// words is never a whole-word one (`SubstitutionRule.isWholeWordEffective`).
    private static func wholeWordPattern(_ literal: String) -> String {
        var escaped = NSRegularExpression.escapedPattern(for: literal)
        if literal.hasApostropheOrSpaceInWords {
            escaped = escaped.foldingApostrophesAndSpaces()
                .replacingOccurrences(of: "'", with: "['\u{2018}\u{2019}\u{02BC}]")
                .replacingOccurrences(of: "\"", with: "[\"\u{201C}-\u{201F}]")
        }
        return "(?<![\\p{L}\\p{N}\\p{M}_])\(escaped)(?![\\p{L}\\p{N}\\p{M}_])"
    }

    /// Build the escaped pattern only on a cache miss. Failed expressions
    /// still match nothing and leave no entry in either cache.
    private static func cachedRegex(
        _ pattern: @autoclosure () -> String, for rule: SubstitutionRule, in cache: inout [UUID: NSRegularExpression]
    ) -> NSRegularExpression? {
        if let cached = cache[rule.id] { return cached }
        let options: NSRegularExpression.Options = rule.caseSensitive ? [] : .caseInsensitive
        guard let regex = try? NSRegularExpression(pattern: pattern(), options: options) else { return nil }
        cache[rule.id] = regex
        return regex
    }

    /// A rule can change modes without changing its ID.
    private func invalidateCache(for id: UUID) {
        regexCache.removeValue(forKey: id)
        wholeWordRegexCache.removeValue(forKey: id)
    }

    // MARK: - Persistence

    /// Writes the rules to the substitutions file. A failure is reported to
    /// the failure center with a retry that saves the rules as they are
    /// then, and the next save that succeeds settles it (TODO S09); the
    /// retry writes on the main thread, so it waits while an operation holds
    /// the storage work, such as a move copying the file. While
    /// the file waits in the cloud, nothing is written over it
    /// (`saveWhileFileInCloud()`). While the standard rules stand in for a
    /// file that wasn't there, a file the sync service has brought down
    /// since is taken up instead, and nothing is written over its rules
    /// (`readFileThatArrived()`); otherwise this save is the first to write
    /// the file.
    ///
    /// A save made while a data-directory move copies the library is
    /// provisional (`StorageBoundary.isProvisionalSave(of:rewrite:)`): it
    /// writes the file where the move copies from, which the copy may have
    /// passed, so it does not settle an earlier failure, and the move saves
    /// the rules again once it has ended, in the moved library.
    func saveRules() {
        if readFileThatArrived() {
            return
        }
        guard !rulesAwaitFileInCloud else {
            saveWhileFileInCloud()
            return
        }
        let isProvisional = StorageBoundary.shared.isProvisionalSave(of: TextMouthPaths.substitutionsFile.lastPathComponent) { [weak self] in
            self?.saveRules()
        }
        do {
            try write(rules)
            if !isProvisional {
                PersistenceFailureCenter.shared.recordSuccess(.substitutions)
            }
            SyncCenter.shared.libraryDidChange()
        } catch {
            PersistenceFailureCenter.shared.recordFailure(
                .substitutions,
                path: TextMouthPaths.substitutionsFile.path,
                error: error,
                waitsForStorageWork: true
            ) { [weak self] _ in
                self?.saveRules()
            }
        }
    }

    /// Writes `rules` to the substitutions file, which then stands for itself.
    private func write(_ rules: [SubstitutionRule]) throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let encoder = StoredJSON.encoder([.prettyPrinted, .sortedKeys])
        try SavedFile.write(encoder.encode(rules), to: TextMouthPaths.substitutionsFile)
        rulesStandInForMissingFile = false
    }

    /// The rules for the sync (FR117); nil while other rules stand in for a
    /// file that waits in the cloud or in a library that isn't available.
    var rulesForSync: [SubstitutionRule]? {
        rulesAwaitDataDirectory || rulesAwaitFileInCloud ? nil : rules
    }

    /// Takes the rules a merge made of `start` (FR117), or, for nil, notes
    /// that it left them as they are. The file is written first, so the rules
    /// in use are never ones a quit would lose.
    /// - Returns: False, changing nothing, when the rules were changed since,
    ///   or when the file can't be written: the merge is then made again.
    func takeSynced(_ merged: [SubstitutionRule]?, from start: [SubstitutionRule]) -> Bool {
        guard rulesForSync == start else { return false }
        if let merged {
            do {
                try write(merged)
            } catch {
                DiagnosticLog.event(.storage, "SYNC_RULES: the text rules could not be written: \(error.localizedDescription)") // l10n: no (debug log text)
                return false
            }
            rules = merged
            clearCompiledRules()
            PersistenceFailureCenter.shared.recordSuccess(.substitutions)
        }
        rulesMayLackTheirOwn = false
        return true
    }

    /// A save asked for while substitutions.json waits in the cloud: the
    /// file is read again first. Once it is on this Mac, its rules replace
    /// the stand-ins, dropping the change made to them, and nothing is
    /// written; while it is still in the cloud, nothing may be written over
    /// it, so the change is reported unsaved, with a retry that tries again.
    private func saveWhileFileInCloud() {
        readFileWaitingInTheCloud()
        guard rulesAwaitFileInCloud else { return }
        let url = TextMouthPaths.substitutionsFile
        // Its retry writes on the main thread once the file is here, so it
        // waits while an operation holds the storage work, as a failed
        // save's does.
        PersistenceFailureCenter.shared.recordFailure(
            .substitutions,
            path: url.path,
            error: SavedFile.InCloudError(fileName: url.lastPathComponent),
            waitsForStorageWork: true
        ) { [weak self] _ in
            self?.saveRules()
        }
    }

    /// Reads substitutions.json into `rules`, with dataless files left in
    /// the cloud, so the read never waits on the network
    /// (`takeUp(_:of:)`). With no file, as at a first launch, or on a new
    /// Mac before the sync service has brought the file down, the standard
    /// rules stand in, unsaved, until a rule changes or the file arrives
    /// (`rulesStandInForMissingFile`). A file that can't be read or decoded
    /// is preserved beside itself, and the standard rules stand in for it
    /// until a save replaces it. A file only in the cloud is asked of the
    /// sync service and logged once, and the standard rules stand in,
    /// unsaved, until a read finds it on this Mac (`rulesAwaitFileInCloud`);
    /// reading it again while it waits leaves the rules standing in as they
    /// are.
    func loadRules() {
        // Nothing is read from a data directory the library model found
        // unavailable, and a file missing there is no first launch (FR02):
        // the standard rules stand in, unsaved, until the library is back.
        guard !TextMouthPaths.isDataDirectoryUnavailable else {
            rules = Self.defaultRules
            rulesAwaitDataDirectory = true
            rulesStandInForMissingFile = false
            return
        }
        rulesAwaitDataDirectory = false
        let url = TextMouthPaths.substitutionsFile
        takeUp(SavedFile.read(url, using: readFile), of: url)
    }

    /// Takes up what a read of substitutions.json at `url` found, as
    /// `loadRules()` describes: the file's rules, or the standard rules
    /// standing in for a file that isn't there, can't be used, or is only in
    /// the cloud. Rules already standing in for a file that wasn't there
    /// stay as they are when the file is found only in the cloud, a change
    /// made to them included, as rules standing in for a file waiting there
    /// do.
    ///
    /// - Returns: Whether the file's own rules are in use now.
    @discardableResult
    private func takeUp(_ read: SavedFile.Read, of url: URL) -> Bool {
        let wasWaitingInTheCloud = rulesAwaitFileInCloud
        let wasStandingInForMissingFile = rulesStandInForMissingFile
        rulesAwaitFileInCloud = false
        rulesStandInForMissingFile = false
        rulesMayLackTheirOwn = false
        switch read {
        case .missing:
            rules = Self.defaultRules
            rulesStandInForMissingFile = true
            rulesMayLackTheirOwn = true
        case .contents(let data):
            do {
                rules = try JSONDecoder().decode([SubstitutionRule].self, from: data)
                return true
            } catch {
                standInForUnusableRulesFile(url, bytes: data, because: error.localizedDescription)
            }
        case .unreadable(let reason):
            standInForUnusableRulesFile(url, bytes: nil, because: reason)
        case .inCloud:
            rulesAwaitFileInCloud = true
            guard !wasWaitingInTheCloud else { return false }
            if !wasStandingInForMissingFile {
                rules = Self.defaultRules
            }
            SavedFile.requestDownload(of: url)
            DiagnosticLog.event(
                .storage,
                "SUBSTITUTIONS_FILE: \(url.lastPathComponent) is only in the cloud, so it was not read; "
                    + "asked the sync service for it, and the standard rules stand in until it is on this Mac"
            )
        }
        return false
    }

    /// Looks for substitutions.json again while the standard rules stand in
    /// for it, unsaved, because it wasn't there (`rulesStandInForMissingFile`):
    /// as the app becomes active, and before a save. A file the sync service
    /// has brought down since is taken up as at launch: its rules replace the
    /// stand-ins, a change made to them dropped and no longer reported
    /// unsaved, as when the data directory comes back, since the file holds
    /// the user's own rules, which they never saw here. A file only in the
    /// cloud waits there, as one found so at launch does, and one that can't
    /// be used is preserved beside itself. While no file is there, nothing
    /// changes.
    ///
    /// - Returns: Whether the file's own rules are in use now, so that
    ///   nothing is to be written over them.
    @discardableResult
    func readFileThatArrived() -> Bool {
        guard rulesStandInForMissingFile, !rulesAwaitDataDirectory else { return false }
        let url = TextMouthPaths.substitutionsFile
        let read = SavedFile.read(url, using: readFile)
        guard read != .missing else { return false }
        let tookUpTheFile = takeUp(read, of: url)
        clearCompiledRules()
        guard tookUpTheFile else { return false }
        PersistenceFailureCenter.shared.withdraw(.substitutions)
        DiagnosticLog.event(
            .storage,
            "SUBSTITUTIONS_FILE: read \(rules.count) rules from the file the sync service brought here; "
                + "the standard rules stood in until now, unsaved"
        )
        return true
    }

    /// Puts the standard rules in place of substitutions.json at `url`,
    /// which can't be read or decoded for `reason`, such as one a write
    /// interrupted on another Mac cut short. The file is preserved beside
    /// itself first, holding `bytes` when they could be read, so the save
    /// that later replaces it loses none of the user's own rules, and one
    /// line says so.
    private func standInForUnusableRulesFile(_ url: URL, bytes: Data?, because reason: String) {
        SavedFile.preserveUnusable(
            url,
            bytes: bytes,
            because: reason,
            logging: "SUBSTITUTIONS_FILE",
            in: .storage,
            standIn: "the standard rules stand in" // l10n: no (written to the debug log)
        )
        rules = Self.defaultRules
        rulesMayLackTheirOwn = true
    }

    /// Reads substitutions.json again while its rules wait in the cloud, as
    /// the app becomes active and before a save. Once the file is on this
    /// Mac, its rules replace the stand-ins, and a change made to them is no
    /// longer reported unsaved, as when the data directory comes back: the
    /// file holds the user's own rules, which they never saw. While it is
    /// still in the cloud, nothing changes.
    func readFileWaitingInTheCloud() {
        guard rulesAwaitFileInCloud else { return }
        // A change made to the stand-ins is reported unsaved (never the
        // rules themselves): the file's rules replace them, so say so.
        let hadChanges = PersistenceFailureCenter.shared.outstandingFailures().contains { $0.subject == .substitutions }
        loadRules()
        guard !rulesAwaitFileInCloud else { return }
        if hadChanges {
            DiagnosticLog.event(
                .storage,
                "SUBSTITUTIONS_FILE: changes made to the standard rules while the file was in the cloud "
                    + "were dropped for the file's own rules"
            )
        }
        clearCompiledRules()
        PersistenceFailureCenter.shared.withdraw(.substitutions)
        DiagnosticLog.event(
            .storage,
            "SUBSTITUTIONS_FILE: read \(rules.count) rules now that the file is on this Mac"
        )
    }

    /// Reads substitutions.json once the data directory is back, when the
    /// rules in use only stood in for it (FR02). Changes made to the
    /// stand-ins meanwhile are dropped, with their unsaved-change notice:
    /// the file holds the user's own rules, which they never saw.
    func dataDirectoryBecameAvailable() {
        guard rulesAwaitDataDirectory, !TextMouthPaths.isDataDirectoryUnavailable else { return }
        loadRules()
        clearCompiledRules()
        PersistenceFailureCenter.shared.withdraw(.substitutions)
        // A file found only in the cloud said so as it was read.
        guard !rulesAwaitFileInCloud else { return }
        DiagnosticLog.event(
            .storage,
            "SUBSTITUTIONS_FILE: read \(rules.count) rules now that the library is available"
        )
    }

    /// Forgets every compiled rule, for rules replaced all at once.
    private func clearCompiledRules() {
        regexCache.removeAll()
        wholeWordRegexCache.removeAll()
    }

    func resetToDefaults() {
        rules = Self.defaultRules
        clearCompiledRules()
        saveRules()
    }

    // MARK: - Default Rules

    nonisolated static let defaultRules: [SubstitutionRule] = [
        // Common abbreviations
        SubstitutionRule(name: "Mr.", pattern: "\\bMr\\.", replacement: "Mister", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "Mrs.", pattern: "\\bMrs\\.", replacement: "Missus", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "Dr.", pattern: "\\bDr\\.", replacement: "Doctor", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "Prof.", pattern: "\\bProf\\.", replacement: "Professor", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "St.", pattern: "\\bSt\\.", replacement: "Saint", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "vs.", pattern: "\\bvs\\.", replacement: "versus", isRegex: true),
        SubstitutionRule(name: "etc.", pattern: "\\betc\\.", replacement: "etcetera", isRegex: true),
        SubstitutionRule(name: "e.g.", pattern: "\\be\\.g\\.", replacement: "for example", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "i.e.", pattern: "\\bi\\.e\\.", replacement: "that is", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)

        // Skip URLs
        SubstitutionRule(name: "Skip URLs", pattern: "https?://\\S+", replacement: "link", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)

        // Skip email addresses
        SubstitutionRule(name: "Skip emails", pattern: "\\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Z|a-z]{2,}\\b", replacement: "email address", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)

        // Footnote markers
        SubstitutionRule(name: "Skip footnote brackets", pattern: "\\[\\d+\\]", replacement: "", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
        SubstitutionRule(name: "Skip footnote parens", pattern: "\\(see note \\d+\\)", replacement: "", isRegex: true, caseSensitive: false), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)

        // Normalize dashes to pauses
        SubstitutionRule(name: "Em dash to pause", pattern: "—", replacement: " — ", isRegex: false), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)

        // Collapse repeated whitespace
        SubstitutionRule(name: "Collapse whitespace", pattern: "[ \\t]{3,}", replacement: "  ", isRegex: true), // l10n: no (a default rule, stored as written in the user's rules file; its words are spoken by the voice and stay English)
    ]
}
