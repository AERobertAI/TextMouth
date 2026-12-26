import SwiftUI
import TextMouthBase
import TextMouthExport
import TextMouthParsers

// MARK: - Wording

/// Every sentence the braille options of the Export dialog show or speak
/// (FMT22, Phase B), kept together so a test pins each one exactly. The
/// language, code, and contraction pop-ups keep the labels of the Braille
/// tab (`BrailleSettingsWording`), and its sentence for a refused Mac table,
/// and have hints of their own, which speak of the book rather than of
/// reading braille files; so does the braille file characters pop-up
/// (braillecodes), whose hint speaks of the BRF file being exported.
enum BrailleExportWording {
    /// What the language pop-up does, spoken after its label and value
    /// (October 20, 2026).
    static var languageHint: String {
        // Translators: The hint of the language pop-up in the Export dialog's braille options.
        InterfaceText.line("brailleExport.languageHint", "The language of the braille code the book is written in.")
    }
    /// What the braille code pop-up does, spoken after its label and value.
    static var codeHint: String {
        // Translators: The hint of the braille code pop-up in the Export dialog's braille options.
        InterfaceText.line("brailleExport.codeHint", "The braille code the book is written in.")
    }
    /// What the contraction pop-up does, spoken after its label and value.
    static var contractionHint: String {
        // Translators: The hint of the contraction pop-up in the Export dialog's braille options.
        InterfaceText.line("brailleExport.contractionHint", "Whether that code's braille is contracted.")
    }

    /// The label of the stepper that sets the cells in a line.
    static var cellsLabel: String {
        // Translators: The label of the stepper in the Export dialog's braille options that sets how many braille cells each line holds.
        InterfaceText.line("brailleExport.cellsLabel", "Cells per line")
    }
    /// What the cells stepper does.
    static var cellsHint: String {
        // Translators: The hint of the Cells per line stepper in the Export dialog's braille options.
        InterfaceText.line("brailleExport.cellsHint", "How many braille cells each line holds, from 18 to 80.")
    }
    /// The cells stepper's spoken value, such as "40 cells".
    static func cellsValue(_ count: Int) -> String {
        // Translators: The value of the Cells per line stepper in the Export dialog's braille options. %lld is the number of braille cells in a line.
        InterfaceText.line("brailleExport.cellsValue", "\(number: count) cells")
    }

    /// The label of the stepper that sets the lines on a page.
    static var linesLabel: String {
        // Translators: The label of the stepper in the Export dialog's braille options that sets how many lines each braille page holds.
        InterfaceText.line("brailleExport.linesLabel", "Lines per page")
    }
    /// What the lines stepper does.
    static var linesHint: String {
        // Translators: The hint of the Lines per page stepper in the Export dialog's braille options.
        InterfaceText.line("brailleExport.linesHint", "How many lines each braille page holds, from 4 to 50.")
    }
    /// The lines stepper's spoken value, such as "25 lines".
    static func linesValue(_ count: Int) -> String {
        // Translators: The value of the Lines per page stepper in the Export dialog's braille options. %lld is the number of lines on a page.
        InterfaceText.line("brailleExport.linesValue", "\(number: count) lines")
    }

    /// The label of the switch that numbers the pages.
    static var numbersLabel: String {
        // Translators: The label of the switch in the Export dialog's braille options that numbers the braille pages.
        InterfaceText.line("brailleExport.numbersLabel", "Braille page numbers")
    }
    /// What the page numbers switch does.
    static var numbersHint: String {
        // Translators: The hint of the Braille page numbers switch in the Export dialog's braille options.
        InterfaceText.line("brailleExport.numbersHint", "Whether each page's last line carries its braille page number.")
    }

    /// The label of the switch that shows print pages.
    static var printPagesLabel: String {
        // Translators: The label of the switch in the Export dialog's braille options that shows the page numbers of the printed book in the braille.
        InterfaceText.line("brailleExport.printPagesLabel", "Print page numbers")
    }
    /// What the print page numbers switch does.
    static var printPagesHint: String {
        // Translators: The hint of the Print page numbers switch in the Export dialog's braille options.
        InterfaceText.line("brailleExport.printPagesHint", "Whether the braille shows where each page of the printed book begins, for a book that has page numbers.")
    }

    /// The label of the pop-up that chooses the line end (BRF only).
    static var lineEndsLabel: String {
        // Translators: The label of the pop-up in the Export dialog's braille options that chooses how each line of a BRF file ends.
        InterfaceText.line("brailleExport.lineEndsLabel", "Line ends")
    }
    /// What the line ends pop-up does.
    static var lineEndsHint: String {
        // Translators: The hint of the Line ends pop-up in the Export dialog's braille options. CR LF is a technical name for a line end.
        InterfaceText.line("brailleExport.lineEndsHint", "CR LF suits most braille displays and embossers.")
    }
    /// The line end of carriage return and line feed, as the pop-up lists it.
    static let crlfName = "CR LF" // l10n: no (a line end's technical name, as a file format writes it)
    /// The line end of line feed alone, as the pop-up lists it.
    static let lfName = "LF" // l10n: no (a line end's technical name, as a file format writes it)

    /// The pop-up's name for `lineEnd`.
    static func name(of lineEnd: BrailleLineEnd) -> String {
        switch lineEnd {
        case .crlf: return crlfName
        case .lf: return lfName
        }
    }

    /// What the braille file characters pop-up does (BRF only; its label is
    /// `BrailleSettingsWording.fileCodeLabel`). A file in Eurobraille is read
    /// as written only by German-style embossers and software, and a PEF
    /// needs no such choice, so the hint points there for sharing
    /// (BRAILLE-CODES-RESEARCH-2026-10-25.md, section 8.9).
    static var fileCodeHint: String {
        // Translators: The hint of the braille file characters pop-up in the Export dialog's braille options. BRF and PEF are braille file formats, and North American Braille ASCII and Eurobraille are names of braille character codes.
        InterfaceText.line("brailleExport.fileCodeHint", "How the BRF writes each braille cell. Most braille displays and embossers read North American Braille ASCII; those set up for German read Eurobraille. To share with a reader elsewhere, export a PEF.")
    }

    /// What the options say when the Braille setting's table, `table`, is one
    /// of this Mac's that this Mac cannot use, and the export starts from
    /// the default table instead (review R4). The table is named as the
    /// refusal names it, by its display name, or by its file name when this
    /// Mac no longer offers it (review F6).
    static func startsFromDefault(replacing table: String) -> String {
        let name = BrailleTableCatalog.table(withID: table)?.displayName ?? BrailleTableSource.parse(table).fileName
        let defaultTable = BrailleTableCatalog.description(ofTableID: BrailleTableCatalog.defaultTableID)
        // Translators: Shown in the Export dialog's braille options when the table chosen in Settings can't be used. %1$@ is that table's name as macOS gives it and %2$@ the table the export starts from, in words such as "Unified English Braille, uncontracted".
        return InterfaceText.line("brailleExport.startsFromDefault", "TextMouth can't use the braille table chosen in Settings, \u{201C}\(name)\u{201D}, so this export starts from \(defaultTable).")
    }
}

// MARK: - The Table Pop-ups

/// The three pop-ups that choose a braille table, as the Braille tab of
/// Settings has them (FMT21, FMT22; the language since October 20, 2026):
/// the language, the braille code, and how far that code contracts. They
/// edit one table, by its stored value; the first chooses the table's
/// language, the second its code among that language's, and the third its
/// contraction, so each offers only what the tables have
/// (`BrailleSettingsChoice`). The Braille tab and Export's braille options
/// both draw these pop-ups, so the two can never differ (decision 4).
///
/// The bundled tables are taken at once. One of this Mac's is taken only
/// once its check passes (`MacBrailleTableCheck`, decision 5), made off the
/// main thread; while it runs the pop-ups show the choice and nothing else
/// waits. A table that fails is not taken: the pop-ups return to the table
/// in use, and VoiceOver hears the table's name and why.
///
/// Their labels are the Braille tab's. The pop-up style and size are the
/// caller's (a form draws them its way, the Export dialog as menus), and so
/// are the hints, since each place speaks of a different use of the table.
struct BrailleTablePickers: View {
    /// The table in use, by its stored value.
    @Binding var table: String
    /// The codes the pop-ups offer: the bundled tables' and this Mac's,
    /// unless a test shows its own (an empty list is the broken bundle,
    /// which draws nothing).
    let codes: [BrailleCode]
    /// What the language pop-up does.
    let languageHint: String
    /// What the code pop-up does.
    let codeHint: String
    /// What the contraction pop-up does.
    let contractionHint: String
    /// The languages of `codes`, in the order the language pop-up lists them.
    private let languages: [BrailleLanguage]

    /// One of this Mac's tables chosen and being checked, which the pop-ups
    /// show until its check ends; nil when none is.
    @State private var pending: String?

    /// What a chosen Mac table is checked with: the app's verdicts and
    /// temporary directory, unless a hosted test gives its own (review R8).
    @Environment(\.brailleTableCheck) private var checkContext

    /// Pop-ups for `table` among `codes`, with each pop-up's hint.
    init(
        table: Binding<String>,
        codes: [BrailleCode] = BrailleTableCatalog.offeredCodes,
        languageHint: String,
        codeHint: String,
        contractionHint: String
    ) {
        _table = table
        self.codes = codes
        self.languageHint = languageHint
        self.codeHint = codeHint
        self.contractionHint = contractionHint
        languages = BrailleTableCatalog.languages(of: codes)
    }

    /// The stored value the pop-ups show: the table being checked, else the table in use.
    private var shownID: String { pending ?? table }

    /// The table the pop-ups show, when one of the codes has it. The stored value is matched in the lists' own spelling, so
    /// one stored as another platform spells it (an iPhone's bare `fr-bfu-g2.ctb` on the Mac) still finds its table; the
    /// stored value itself is never changed (`BrailleSettingsChoice.table(ofStored:in:)`).
    private var currentTable: BrailleTable? {
        BrailleSettingsChoice.table(ofStored: shownID, in: codes)
    }

    /// The language the pop-up shows: the shown table's, else the first (so
    /// the pop-up never shows a selection it has no item for).
    private var currentLanguage: BrailleLanguage? {
        currentTable.flatMap { table in languages.first { $0.codes.contains { $0.tables.contains(table) } } }
            ?? languages.first
    }

    /// The code the pop-up shows: the shown table's, else the first of the
    /// language shown.
    private var currentCode: BrailleCode? {
        let codes = currentLanguage?.codes ?? []
        return currentTable.flatMap { table in codes.first { $0.tables.contains(table) } } ?? codes.first
    }

    /// The language pop-up's selection: the shown language's identifier.
    /// Choosing a language takes its default code's table, else its first
    /// code's, of the current contraction where it can.
    private var languageSelection: Binding<String> {
        Binding(
            get: { currentLanguage?.id ?? "" },
            set: { id in
                guard let language = languages.first(where: { $0.id == id }),
                      let chosen = BrailleSettingsChoice.table(in: language, matching: currentTable) else { return }
                choose(chosen)
            }
        )
    }

    /// The code pop-up's selection: the shown code's identifier. Choosing a
    /// code takes its table of the current contraction.
    private var codeSelection: Binding<String> {
        Binding(
            get: { currentCode?.id ?? "" },
            set: { id in
                guard let code = currentLanguage?.codes.first(where: { $0.id == id }),
                      let chosen = BrailleSettingsChoice.table(in: code, matching: currentTable) else { return }
                choose(chosen)
            }
        )
    }

    /// The contraction pop-up's selection: the identifier of the shown
    /// table, or of the code's first table when the shown table is another
    /// code's.
    private var tableSelection: Binding<String> {
        Binding(
            get: {
                guard let code = currentCode else { return "" }
                if let current = currentTable, code.tables.contains(current) { return current.id }
                return code.tables.first?.id ?? ""
            },
            set: { id in
                guard let chosen = currentCode?.tables.first(where: { $0.id == id }) else { return }
                choose(chosen)
            }
        )
    }

    var body: some View {
        if let language = currentLanguage, let code = currentCode {
            languagePicker
            codePicker(for: language)
            contractionPicker(for: code)
        }
    }

    /// The pop-up of languages, each by its name in the user's language.
    private var languagePicker: some View {
        Picker(BrailleSettingsWording.languageLabel, selection: languageSelection) {
            ForEach(languages) { language in
                Text(language.name).tag(language.id)
            }
        }
        .accessibilityLabel(BrailleSettingsWording.languageLabel)
        .accessibilityHint(languageHint)
    }

    /// The pop-up of `language`'s braille codes, each by its name.
    private func codePicker(for language: BrailleLanguage) -> some View {
        Picker(BrailleSettingsWording.codeLabel, selection: codeSelection) {
            ForEach(language.codes) { code in
                Text(code.name).tag(code.id)
            }
        }
        .accessibilityLabel(BrailleSettingsWording.codeLabel)
        .accessibilityHint(codeHint)
    }

    /// The pop-up of the contractions `code`'s tables have.
    private func contractionPicker(for code: BrailleCode) -> some View {
        Picker(BrailleSettingsWording.contractionLabel, selection: tableSelection) {
            ForEach(code.tables) { table in
                Text(table.contractionLabel).tag(table.id)
            }
        }
        .accessibilityLabel(BrailleSettingsWording.contractionLabel)
        .accessibilityHint(contractionHint)
    }

    /// Takes `chosen`: a bundled table at once, and one of this Mac's once
    /// its check passes (decision 5). The check of a table already checked
    /// this session answers at once; any other runs off the main thread
    /// while the pop-ups show the choice. A later choice replaces a pending
    /// one, whose verdict is then only kept. A refused table is not taken:
    /// the pop-ups return to the table in use, and VoiceOver hears why once
    /// the pop-up's menu has closed and VoiceOver has spoken the value
    /// (`VoiceOverAnnouncer.afterSheetCloses(_:)`).
    private func choose(_ chosen: BrailleTable) {
        // The table already shown is no choice, whichever way its stored value is spelled.
        guard !BrailleSettingsChoice.isShown(chosen, stored: shownID) else { return }
        guard chosen.source == .mac else {
            pending = nil
            table = chosen.id
            return
        }
        pending = chosen.id
        // Read now, as the choice is made, not once the task has begun.
        let context = checkContext
        BrailleTableChoiceChecks.shared.run {
            let verdict = await context.verdict(for: chosen.id)
            guard pending == chosen.id else { return }
            pending = nil
            switch verdict {
            case .usable:
                table = chosen.id
            case let .refused(refusal):
                let sentence = BrailleSettingsWording.refusal(ofTableNamed: chosen.displayName, because: refusal)
                VoiceOverAnnouncer.afterSheetCloses { VoiceOverAnnouncer.announce(sentence) }
            }
        }
    }
}

// MARK: - Where a Chosen Table Is Checked

/// What the pop-ups check a chosen Mac table with: the verdicts to keep it
/// in and the folder to make the check's working folder in, each the app's
/// own unless a hosted test gives its own through the environment
/// (`.environment(\.brailleTableCheck, ...)`, review R8). An environment
/// value reaches the pop-ups however late SwiftUI calls their bindings,
/// where a task-local bound around a click may not.
struct BrailleTableCheckContext: Sendable {
    /// The verdicts to keep the check in; nil for the session's.
    var verdicts: MacBrailleTableCheck.Verdicts?
    /// The folder the check's working folder is made in; nil for the
    /// temporary directory.
    var temporaryRoot: URL?

    /// The verdict for `tableID`, checked off the main thread as
    /// `MacBrailleTableCheck.verdictOffTheMainThread(for:)` does, with this
    /// context's verdicts and folder.
    func verdict(for tableID: String) async -> MacBrailleTableCheck.Verdict {
        await MacBrailleTableCheck.$verdicts.withValue(verdicts ?? MacBrailleTableCheck.verdicts) {
            await TextutilDocumentReader.$temporaryRoot.withValue(temporaryRoot ?? TextutilDocumentReader.temporaryRoot) {
                await MacBrailleTableCheck.verdictOffTheMainThread(for: tableID)
            }
        }
    }
}

/// The environment's key for `BrailleTableCheckContext`.
private struct BrailleTableCheckKey: EnvironmentKey {
    static let defaultValue = BrailleTableCheckContext()
}

extension EnvironmentValues {
    /// What the braille table pop-ups check a chosen Mac table with.
    var brailleTableCheck: BrailleTableCheckContext {
        get { self[BrailleTableCheckKey.self] }
        set { self[BrailleTableCheckKey.self] = newValue }
    }
}

// MARK: - Checks of Chosen Tables

/// The checks of Mac tables chosen in the pop-ups that are still running
/// (review R5): Export's options take a Mac table only once its check passes,
/// so an export started meanwhile waits for them (`BookExportModel.export`),
/// and writes with the table the pop-ups show once the check has passed, or
/// the one they returned to, never the one they just left. The Export
/// button's hint tells of the wait (`BookExportWording.exportWaitsHint`).
@MainActor
final class BrailleTableChoiceChecks: ObservableObject {
    /// The checks of the app's pop-ups, in Settings and in Export alike.
    static let shared = BrailleTableChoiceChecks()

    /// The checks running, by an identifier of their own.
    private var running: [UUID: Task<Void, Never>] = [:]

    /// Whether any check is running.
    @Published private(set) var isChecking = false

    /// Runs `work`, a choice's check and what follows it, as a task counted
    /// as running until it ends. The task cannot begin before it is counted:
    /// both are on the main actor, which this holds.
    func run(_ work: @escaping @MainActor () async -> Void) {
        let id = UUID()
        running[id] = Task { @MainActor in
            await work()
            self.running[id] = nil
            self.isChecking = !self.running.isEmpty
        }
        isChecking = true
    }

    /// How often `finished(unless:)` looks again, in seconds.
    static let waitInterval: TimeInterval = 0.02

    /// Returns once no check is running, a check started meanwhile included,
    /// or as soon as `cancellation` is cancelled (review F3): the export's
    /// Stop, or the dialog closing, ends the wait at once.
    func finished(unless cancellation: BookExportCancellation? = nil) async {
        while !running.isEmpty, cancellation?.isCancelled != true {
            try? await Task.sleep(nanoseconds: UInt64(Self.waitInterval * 1_000_000_000))
        }
    }
}

// MARK: - The Options View

/// The braille options of the Export dialog (FMT22, Phase B), shown under the
/// Convert to picker while BRF or PEF is chosen: the language, the braille
/// code and its contraction (the Braille tab's own pop-ups, so one of this
/// Mac's tables can be chosen here too), the cells in a line, the lines on a
/// page, whether pages are numbered, and, for a BRF only, the line end and
/// then the braille file characters, the code each cell is written in
/// (braillecodes): a PEF always ends a row with a line feed and writes
/// Unicode braille patterns. Every control has a label, a hint, and a
/// spoken value, and is reached by the keyboard.
struct BrailleExportOptionsView: View {
    /// The options the view sets.
    @Binding var options: BrailleExportOptions
    /// Whether the line end and the braille file characters are chosen
    /// here: a BRF's are, a PEF's are not.
    let choosesLineEnds: Bool
    /// The codes the table pop-ups offer (see `BrailleTablePickers`): every code exporting offers, the tables that write
    /// braille only among them (FR40), since an export only ever writes braille.
    var codes: [BrailleCode] = BrailleTableCatalog.exportCodes

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The dialog draws the pop-ups as menus at their own size, as it
            // draws its Convert to picker; the Braille tab leaves them to its
            // form.
            VStack(alignment: .leading, spacing: 6) {
                BrailleTablePickers(
                    table: $options.table,
                    codes: codes,
                    languageHint: BrailleExportWording.languageHint,
                    codeHint: BrailleExportWording.codeHint,
                    contractionHint: BrailleExportWording.contractionHint
                )
            }
            .pickerStyle(.menu)
            .fixedSize()
            // The setting's table could not be used: say so, until another
            // table is chosen here (review R4).
            if let replaced = options.replacedTable {
                Text(BrailleExportWording.startsFromDefault(replacing: replaced))
                    .fixedSize(horizontal: false, vertical: true)
            }
            stepperRow(
                label: BrailleExportWording.cellsLabel,
                hint: BrailleExportWording.cellsHint,
                value: BrailleExportWording.cellsValue(options.page.cellsPerLine),
                number: $options.page.cellsPerLine,
                range: BraillePageFormat.cellsPerLineRange
            )
            stepperRow(
                label: BrailleExportWording.linesLabel,
                hint: BrailleExportWording.linesHint,
                value: BrailleExportWording.linesValue(options.page.linesPerPage),
                number: $options.page.linesPerPage,
                range: BraillePageFormat.linesPerPageRange
            )
            Toggle(BrailleExportWording.numbersLabel, isOn: $options.page.numbersPages)
                .checkboxToggleStyle()
                .accessibilityHint(BrailleExportWording.numbersHint)
            Toggle(BrailleExportWording.printPagesLabel, isOn: $options.showsPrintPages)
                .checkboxToggleStyle()
                .accessibilityHint(BrailleExportWording.printPagesHint)
            // A BRF's own two pop-ups come last, the braille file characters
            // after the line ends, so every other control keeps its place in
            // the reading order.
            if choosesLineEnds {
                lineEndPicker
                fileCodePicker
            }
        }
    }

    /// A row of a visible label, a stepper, and its visible value. The
    /// stepper carries the label, value, and hint VoiceOver speaks; the two
    /// texts beside it are hidden from VoiceOver, which would otherwise read
    /// each twice.
    private func stepperRow(
        label: String,
        hint: String,
        value: String,
        number: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .accessibilityHidden(true)
            Stepper(value: number, in: range) {
                EmptyView()
            }
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityHint(hint)
            Text(value)
                .accessibilityHidden(true)
        }
    }

    /// The pop-up of line ends, CR LF and LF.
    private var lineEndPicker: some View {
        menuPopUp(
            label: BrailleExportWording.lineEndsLabel,
            hint: BrailleExportWording.lineEndsHint,
            selection: $options.lineEnd,
            choices: [BrailleLineEnd.crlf, .lf],
            name: BrailleExportWording.name(of:)
        )
    }

    /// The pop-up of braille file characters: the codes of
    /// `BrailleFileCode.all`, in that order, each listed by its name, which
    /// is also the pop-up's spoken value, so VoiceOver says "North American
    /// Braille ASCII, Braille file characters, pop-up button".
    private var fileCodePicker: some View {
        menuPopUp(
            label: BrailleSettingsWording.fileCodeLabel,
            hint: BrailleExportWording.fileCodeHint,
            selection: $options.fileCode,
            choices: BrailleFileCode.all,
            name: \.name
        )
    }

    /// A pop-up that sets `selection` to one of `choices`, each listed by
    /// `name`, drawn as a menu at its own size, as the dialog draws its
    /// Convert to picker, with `label` and `hint` for VoiceOver; the
    /// selected choice's name is its value. A BRF's two pop-ups share it, so
    /// they are drawn and spoken alike.
    private func menuPopUp<Choice: Hashable>(
        label: String,
        hint: String,
        selection: Binding<Choice>,
        choices: [Choice],
        name: @escaping (Choice) -> String
    ) -> some View {
        Picker(label, selection: selection) {
            ForEach(choices, id: \.self) { choice in
                Text(name(choice)).tag(choice)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }
}
