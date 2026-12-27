import Foundation

// MARK: - The List Table

/// What a Rich Text Format document's `\listtable` and `\listoverridetable`
/// say about the lists its paragraphs belong to (FMT47), and the count of
/// those paragraphs (FR125).
///
/// A paragraph names its list with `\lsN` (a list override) and its level
/// with `\ilvlN`. The override table maps `\lsN` to a list (`\listidN`), and
/// may start a level again or replace it; the list table gives each list's
/// levels. A Word document says the same in other words, so both are counted
/// by one counter (`DOCXListCounter`): a list is its abstract definition,
/// and an override its list instance.
struct RTFListTable {
    /// The most lists, and the most overrides, kept.
    private static let most = 10_000

    /// The lists by `\listid`, and the overrides by `\ls`.
    private var numbering = DOCXNumbering()
    /// The count of the paragraphs so far, begun at the first one.
    private var counter: DOCXListCounter?

    // MARK: Building

    /// A list or an override being read.
    private struct Entry {
        let isOverride: Bool
        /// `\listidN`: in a list, its own id; in an override, the list it names.
        var listID: Int?
        /// An override's `\lsN`.
        var number: Int?
        /// The levels, outermost first. A list gives each whole; an override
        /// may give only the number to start one from.
        var levels: [ListLevelOverride] = []
    }
    private var entry: Entry?

    /// Reads a control word of either table.
    mutating func read(_ word: String, _ parameter: Int?) {
        switch word {
        case "list", "listoverride":
            finishEntry()
            entry = Entry(isOverride: word == "listoverride")
        case "listid": entry?.listID = parameter
        case "ls": entry?.number = parameter
        case "lfolevel": beginLevel(ListLevelOverride())
        case "listlevel":
            // Arabic numbers until the level's own `\levelnfc` says.
            let level = ListLevelFormat(numFmt: "decimal")
            if entry?.isOverride == true {
                changeLevel { $0.level = level }
            } else {
                beginLevel(ListLevelOverride(level: level))
            }
        // Word 2000 and later write the second, which wins as the later one.
        case "levelnfc", "levelnfcn":
            changeLevel { $0.level?.numFmt = ListLevelFormat.name(ofCode: parameter ?? 0) }
        case "levelstartat":
            let start = min(max(parameter ?? 1, 0), ListLevelFormat.largestNumber)
            changeLevel { if $0.level == nil { $0.startOverride = start } else { $0.level?.start = start } }
        case "levelnorestart":
            changeLevel { $0.level?.restartAfter = parameter == 0 ? nil : 0 }
        default: break
        }
    }

    /// Begins a level of the list or override being read.
    private mutating func beginLevel(_ level: ListLevelOverride) {
        guard let entry, entry.levels.count < DOCXNumbering.levelIndexes.count else { return }
        self.entry?.levels.append(level)
    }

    /// Changes the level being read.
    private mutating func changeLevel(_ change: (inout ListLevelOverride) -> Void) {
        guard var level = entry?.levels.popLast() else { return }
        change(&level)
        entry?.levels.append(level)
    }

    /// Ends the table being read. The paragraphs after it are counted by it.
    mutating func finish() {
        finishEntry()
        counter = nil
    }

    /// Records the list or override being read, if it is named.
    private mutating func finishEntry() {
        defer { entry = nil }
        guard let entry, let listID = entry.listID.map(String.init) else { return }
        let levels = Dictionary(uniqueKeysWithValues: entry.levels.enumerated().map { ($0.offset, $0.element) })
        if !entry.isOverride {
            guard numbering.abstractNums.count < Self.most else { return }
            numbering.abstractNums[listID] = levels.compactMapValues(\.level)
            // A paragraph may name the list itself where no override does.
            if numbering.numIdToAbstractId[listID] == nil { numbering.numIdToAbstractId[listID] = listID }
        } else if let name = entry.number.map(String.init), numbering.numIdToAbstractId.count < 2 * Self.most {
            numbering.numIdToAbstractId[name] = listID
            numbering.levelOverrides[name] = levels
        }
    }

    // MARK: Asking

    /// The bullet or number of the next paragraph at `level` of override
    /// `ls`, which is counted, so each paragraph is asked about once. Nil when
    /// the tables do not know the override or the level, so that the caller
    /// decides another way.
    mutating func marker(ls: Int, level: Int) -> DOCXListMarker? {
        let name = String(ls)
        guard let format = numbering.levelFormat(numId: name, level: level) else { return nil }
        if counter == nil { counter = DOCXListCounter(numbering: numbering) }
        let marker = counter?.marker(numId: name, level: level)
        // A level of no numbers (255) shows none.
        return format.numFmt == "none" ? .bullet : marker
    }
}
