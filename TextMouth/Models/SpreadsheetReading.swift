import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Preference

/// Whether a spreadsheet says each column's name before its cells (FR58).
enum SpreadsheetPreferences {
    /// The switch: a cell is read after its column's name, as in "Amount: 40
    /// metres". Off until the listener turns it on, in Settings or in
    /// config.json, which mirrors it under the same name. It decides how a
    /// spreadsheet added from then on is read, and changing it has the
    /// library's read again (`LibraryViewModel.followColumnNamesSwitch`).
    static let namesColumns = StoredPreference.flag("namesSpreadsheetColumns", default: false)

    /// How far this device's library has followed the switch.
    static let progress = StoredPreference<ColumnNamesProgress>(
        key: "spreadsheetColumnNamesProgress",
        read: { store, key in
            let kept = store.dictionary(forKey: key) ?? [:]
            return ColumnNamesProgress(
                names: kept["names"] as? Bool ?? false,
                waiting: (kept["waiting"] as? [String] ?? []).compactMap(UUID.init(uuidString:))
            )
        },
        write: { progress, store, key in
            store.set(["names": progress.names, "waiting": progress.waiting.map(\.uuidString)] as [String: Any], forKey: key)
        }
    )

    /// How a book of `format` added now reads its tables, for its row
    /// (`Book.tableReading`): nil, as always, unless it is a spreadsheet and
    /// the switch in `store` is on.
    static func tableReading(ofNew format: BookFormat, in store: UserDefaults) -> TableReading? {
        format.isSpreadsheet && namesColumns.read(from: store) ? .columnNames : nil
    }
}

/// How far a device's library has followed the switch (FR58). Kept in the
/// preferences store so a pass that a quit stopped goes on at the next
/// launch; state and not a setting, so config.json never holds it.
///
/// The library is compared with the switch only when the switch changes,
/// never at every launch: a book's reading travels to the listener's other
/// devices, and two of them with the switch set apart would otherwise read
/// the same spreadsheets again and again.
struct ColumnNamesProgress: Equatable, Sendable {
    /// The switch as the library last began to follow it.
    var names = false
    /// The spreadsheets still to be read again for it: each one when a pass
    /// begins, and afterwards those that couldn't be read, such as one only
    /// in the cloud, which the next launch tries again. One whose file is
    /// damaged or gone leaves after that launch.
    var waiting: [UUID] = []
}

// MARK: - The Words

/// The words of the Spreadsheets settings, and of what changing them did.
enum SpreadsheetWording {
    /// The title of the settings.
    static var settingsTitle: String {
        // Translators: Title of the group in Settings about how spreadsheets are read.
        InterfaceText.line("spreadsheetSettings.title", "Spreadsheets")
    }

    /// The switch.
    static var namesColumns: String {
        // Translators: Label of the switch in Settings that has every cell of a spreadsheet read after the name of its column, as in "Amount: 40".
        InterfaceText.line("spreadsheetSettings.namesColumns", "Say column names before cells")
    }

    /// The switch's hint.
    static var namesColumnsHint: String {
        // Translators: Hint of the switch "Say column names before cells". The words in quotes are one row of a list of goods, read with the switch on and off: Product and Amount are the columns' names, Rope and 40 the cells. Translate them.
        InterfaceText.line("spreadsheetSettings.namesColumnsHint", "Reads a row as “Product: Rope, Amount: 40” instead of “Rope, 40”. Changing it reads your spreadsheets again and keeps your places in them.")
    }

    /// What a change of the switch did to the library's spreadsheets, once
    /// all are done; nil when it did nothing, as in a library without any.
    /// - Parameters:
    ///   - names: Whether the switch is now on.
    ///   - changed: How many now read as it says.
    ///   - kept: How many never will: the listener's own edited text, and
    ///     books locked with a password.
    ///   - waiting: How many couldn't be read, and wait for the next launch.
    static func outcome(names: Bool, changed: Int, kept: Int, waiting: Int) -> String? {
        var sentences: [String] = []
        if changed > 0 {
            sentences.append(names
                // Translators: Said after the switch "Say column names before cells" was turned on and the library's spreadsheets were read again. %lld is how many.
                ? InterfaceText.line("spreadsheetSettings.nowNamed", "\(number: changed) spreadsheets now say their column names.")
                // Translators: Said after the switch "Say column names before cells" was turned off and the library's spreadsheets were read again. %lld is how many.
                : InterfaceText.line("spreadsheetSettings.noLongerNamed", "\(number: changed) spreadsheets no longer say their column names."))
        }
        if kept > 0 {
            // Translators: Said after the switch "Say column names before cells" changed: spreadsheets that are still read as before. %lld is how many.
            sentences.append(InterfaceText.line("spreadsheetSettings.kept", "\(number: kept) spreadsheets stay as they were, because you edited their text or they have a password."))
        }
        if waiting > 0 {
            // Translators: Said after the switch "Say column names before cells" changed: spreadsheets that couldn't be read now, such as those only in the cloud. %lld is how many.
            sentences.append(InterfaceText.line("spreadsheetSettings.waiting", "\(number: waiting) spreadsheets couldn't be read now. TextMouth tries them again the next time it opens."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
