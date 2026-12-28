import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Preference

/// Whether each cell of a table is read after its column's name: in a
/// spreadsheet (FR58), and in any other book whose table declares a header
/// (FR25). The names here are from when only spreadsheets had the switch.
enum SpreadsheetPreferences {
    /// The switch: a cell is read after its column's name, as in "Amount: 40
    /// metres". Off until the listener turns it on, in Settings or in
    /// config.json, which mirrors it under the same name. It decides how a
    /// book added from then on is read, and changing it has the library's
    /// read again (`LibraryViewModel.followColumnNamesSwitch`).
    static let namesColumns = StoredPreference.flag("namesSpreadsheetColumns", default: false)

    /// How far this device's library has followed the switch.
    static let progress: StoredPreference<ColumnNamesProgress> = .readingProgress(
        "spreadsheetColumnNamesProgress", readingKey: "names",
        read: { $0 as? Bool == true ? .columnNames : .commas },
        write: { $0 == .columnNames }
    )

    /// How a book of `format` added now reads its tables, for its row
    /// (`Book.tableReading`): nil, as always, unless its tables may name their
    /// columns and the switch in `store` is on.
    static func tableReading(ofNew format: BookFormat, in store: UserDefaults) -> TableReading? {
        format.mayNameColumns && namesColumns.read(from: store) ? .columnNames : nil
    }
}

/// The library's spreadsheets follow the switch.
extension TableReading: FollowedReading {
    static var switches: [StoredPreference<Bool>] { [SpreadsheetPreferences.namesColumns] }
    static var progress: StoredPreference<ColumnNamesProgress> { SpreadsheetPreferences.progress }

    static func chosen(in preferences: UserDefaults) -> TableReading {
        SpreadsheetPreferences.namesColumns.read(from: preferences) ? .columnNames : .commas
    }

    static func concerns(_ format: BookFormat) -> Bool { format.isSpreadsheet }

    func outcome(changed: Int, kept: Int, waiting: Int) -> String? {
        SpreadsheetWording.outcome(names: self == .columnNames, changed: changed, kept: kept, waiting: waiting)
    }

    /// The spreadsheet's present reading of its rows.
    static func present(in book: Book) -> TableReading { book.saysColumnNames ? .columnNames : .commas }

    /// The single column switch always chooses the whole table reading.
    func applyingChanges(since previous: TableReading, to reading: TableReading, of book: Book) -> TableReading { self }

    func record(in book: inout Book) { book.tableReading = self }

    func choice(for book: Book) -> TextRereadChoice { .tableReading(self) }
}

/// How far a device's library has followed the switch.
typealias ColumnNamesProgress = ReadingProgress<TableReading>

extension ReadingProgress where Reading == TableReading {
    init(names: Bool = false, waiting: [UUID] = []) {
        self.init(reading: names ? .columnNames : .commas, waiting: waiting)
    }

    /// The switch as the library last began to follow it.
    var names: Bool { reading == .columnNames }
}

// MARK: - The Words

/// The words of the switch and its group in Settings, and of what a change
/// of it did to the library's spreadsheets (`BookTableReading.outcome` says
/// it of the other books).
enum SpreadsheetWording {
    /// The title of the group.
    static var settingsTitle: String {
        // Translators: Title of the group in Settings about how spreadsheets, and the tables in other books, are read.
        InterfaceText.line("spreadsheetSettings.title", "Tables and Spreadsheets")
    }

    /// The switch.
    static var namesColumns: String {
        // Translators: Label of the switch in Settings that has every cell of a spreadsheet, and of a table in any other book, read after the name of its column, as in "Amount: 40".
        InterfaceText.line("spreadsheetSettings.namesColumns", "Say column names before cells")
    }

    /// The switch's hint.
    static var namesColumnsHint: String {
        // Translators: Hint of the switch "Say column names before cells". The words in quotes are one row of a list of goods, read with the switch on and off: Product and Amount are the columns' names, Rope and 40 the cells. Translate them. A table's header row is its first row, which names its columns.
        InterfaceText.line("spreadsheetSettings.namesColumnsHint", "Reads a row as “Product: Rope, Amount: 40” instead of “Rope, 40”, in spreadsheets and in tables with a header row. Changing it reads your spreadsheets and the books with such tables again, and keeps your places in them.")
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
            sentences.append(InterfaceText.line("spreadsheetSettings.waiting", "\(number: waiting) spreadsheets couldn't be read now. The next time TextMouth opens, it will try again."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
