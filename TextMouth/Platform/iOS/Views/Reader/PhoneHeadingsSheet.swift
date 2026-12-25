import SwiftUI
import TextMouthParsers

/// The phone's Headings sheet (the iPhone interface spec, "The Headings
/// sheet"): the title, Back to Book, Current Heading, Show levels, Display,
/// then a row for each heading, with focus landing on the current one.
///
/// Thin over `PhoneHeadingsModel`, which decides every word and choice. The
/// sheet follows the reader's skipped headings alone (`skipped`): the rows are
/// built when the sheet opens and again only for a change the listener makes,
/// here or on another device (B214), so nothing focusable changes while the
/// book plays.
struct PhoneHeadingsSheet: View {
    /// The reader whose headings the sheet lists, goes to, and skips.
    let reader: ReaderViewModel
    /// What the sheet leaves to say once it has closed.
    let farewell: PhoneSheetFarewell
    /// Tells the session the book was moved here, so it counts as opened
    /// (`PhoneReaderModel.noteJumped`).
    let noteJumped: @MainActor () -> Void

    /// What the sheet offers, at the place it opened at.
    @State private var model: PhoneHeadingsModel
    /// The rows, built when the sheet opens and after each change.
    @State private var rows: [PhoneHeadingsRow]
    /// The IDs of the headings the reader skips, republished only when they change.
    @StateObject private var skipped: ReaderSnapshot<Set<String>>
    /// The row VoiceOver lands on as the sheet opens: the current heading's, else the first. Fixed at the opening, so
    /// that the book playing on into another heading moves nothing.
    private let openingFocus: Focus?
    /// Whether the list shows that row, so that VoiceOver is asked for it only then.
    @State private var openingRow = VoiceOverLandingRow()
    /// The list of choices open over the sheet, if any.
    @State private var choosing: Choosing?
    /// Where VoiceOver's focus is asked to go.
    @AccessibilityFocusState private var focus: Focus?
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// A sheet over `reader`, farewell words kept in `farewell`.
    init(reader: ReaderViewModel, farewell: PhoneSheetFarewell, noteJumped: @escaping @MainActor () -> Void) {
        self.reader = reader
        self.farewell = farewell
        self.noteJumped = noteJumped
        // The rows are there from the first drawing, so that the list can scroll to the current one and the system can
        // land VoiceOver on it as the sheet appears: rows made later, in a task, came after both (B104: VoiceOver stood
        // on the title 12 times of 12).
        let model = PhoneHeadingsModel(reader: reader)
        let rows = model.rows(for: reader)
        _model = State(initialValue: model)
        _rows = State(initialValue: rows)
        _skipped = StateObject(wrappedValue: ReaderSnapshot(of: reader) { $0.skippedHeadingIDs })
        openingFocus = model.initialFocusID(in: rows).map(Focus.heading)
    }

    /// What VoiceOver's focus can be asked to land on.
    enum Focus: Hashable, Sendable {
        /// The Show levels row.
        case levels
        /// The Display row.
        case display
        /// A heading's row, by the heading's ID.
        case heading(String)
    }

    /// Which list of choices is open over the sheet.
    enum Choosing: String, Identifiable {
        /// Show levels' choices.
        case levels
        /// The display's choices.
        case display

        /// The list itself, for `sheet(item:)`.
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    filters
                    headingRows
                }
                .modifier(ListRotor.headings(rows, heading: \.heading, target: Focus.heading, proxy: proxy))
                // The list makes only the rows on screen, so the opening row is scrolled into being before VoiceOver
                // is to land on it.
                .onAppear { reveal(openingFocus, with: proxy) }
                .voiceOverLands(on: openingFocus, $focus, row: openingRow) { reveal(openingFocus, with: proxy) }
                .toolbar {
                    PhoneSheetButton(title: PhoneHeadingsVocabulary.backToBook, hint: PhoneHeadingsVocabulary.backToBookHint) {
                        dismiss()
                    }
                    // In the bar, where it is at hand however far down the list the listener has gone.
                    if !rows.isEmpty {
                        ToolbarItem(placement: PhoneSheetButtonPlacement.placement) {
                            Button { goToCurrentHeading(with: proxy) } label: {
                                Label(HeadingNavigatorView.currentHeadingTitle, systemImage: "scope")
                            }
                            .accessibilityHint(HeadingNavigatorView.currentHeadingHint, naming: .goToCurrentHeading)
                        }
                    }
                }
                // Around the bar's buttons, whose hints name the sheet's keys.
                .phoneShortcuts(shortcuts(with: proxy))
            }
            .navigationTitle(PhoneHeadingsVocabulary.title)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $choosing, onDismiss: returnFocusFromChoices) { choosing in
                choices(for: choosing)
            }
        }
        .phoneSheetEscape { dismiss() }
        // A skip made in this sheet is in its rows already (`toggleSkip(_:)`).
        .onChange(of: skipped.value) { _, _ in showSkippedHeadings() }
    }

    /// Scrolls the list to `row`, if there is one, so that the list makes it.
    private func reveal(_ row: Focus?, with proxy: ScrollViewProxy) {
        if let row { proxy.scrollTo(row, anchor: .center) }
    }

    // MARK: Current Heading

    /// Brings the list and VoiceOver to the heading being read (FR119). Where the
    /// book has played on into another since, the rows are made anew.
    private func goToCurrentHeading(with proxy: ScrollViewProxy) {
        let current = PhoneHeadingsModel(reader: reader).currentHeadingIDs
        if current != model.currentHeadingIDs {
            model.currentHeadingIDs = current
            rows = model.rows(for: reader)
        }
        guard let id = model.initialFocusID(in: rows), let row = rows.first(where: { $0.id == id }) else { return }
        reveal(row.focus, with: proxy)
        PhoneListFocus.focus(row.focus, named: row.label, state: $focus)
    }

    /// The sheet's one key; none reaches the reader under it.
    private func shortcuts(with proxy: ScrollViewProxy) -> PhoneShortcuts {
        PhoneShortcuts(kind: .headings, actions: PhoneShortcuts.headings, available: { !rows.isEmpty && choosing == nil }) { _ in
            { goToCurrentHeading(with: proxy) }
        }
    }

    // MARK: The filters

    /// Show levels, in a book of more than one level, and Display: each a
    /// row opening its list of choices.
    @ViewBuilder
    private var filters: some View {
        Section {
            if model.showsLevelFilter {
                PhoneActionButton(title: HeadingNavigatorView.levelFilterLabel) { open(.levels) }
                    .accessibilityValue(model.levelFilterValue)
                    .accessibilityHint(HeadingNavigatorView.levelFilterHint)
                    .accessibilityFocused($focus, equals: .levels)
                    .id(Focus.levels)
            }
            PhoneActionButton(title: PhoneHeadingsVocabulary.displayLabel) { open(.display) }
                .accessibilityValue(model.displayValue)
                .accessibilityFocused($focus, equals: .display)
                .id(Focus.display)
        }
    }

    /// The list of choices `choosing` names, each closing it as it's made.
    @ViewBuilder
    private func choices(for choosing: Choosing) -> some View {
        switch choosing {
        case .levels:
            PhoneChoiceSheet(
                title: HeadingNavigatorView.levelFilterLabel,
                choices: model.levelChoices,
                selected: model.maximumLevel
            ) { level in
                model.maximumLevel = level
                rows = model.rows(for: reader)
            }
        case .display:
            PhoneChoiceSheet(
                title: PhoneHeadingsVocabulary.displayTitle,
                choices: PhoneHeadingsModel.displayChoices,
                selected: model.displayMode
            ) { mode in
                model.displayMode = mode
                rows = model.rows(for: reader)
            }
        }
    }

    /// Opens the list of choices `list`, noting it for the return of focus.
    private func open(_ list: Choosing) {
        lastChoosing = list
        choosing = list
    }

    /// Puts focus back on the row whose list of choices just closed, a
    /// moment after it has gone, as every sheet's return does.
    private func returnFocusFromChoices() {
        let target: Focus = lastChoosing == .levels ? .levels : .display
        PhoneListFocus.focus(target, state: $focus)
    }

    /// The list of choices last opened, kept for the return of focus, since
    /// `choosing` is nil by the time the sheet's `onDismiss` runs.
    @State private var lastChoosing: Choosing?

    // MARK: The headings

    /// A row for each heading the filter shows, or the Mac's sentence for a
    /// book without headings.
    @ViewBuilder
    private var headingRows: some View {
        Section {
            if model.headings.isEmpty {
                Text(PhoneHeadingsVocabulary.empty)
            } else {
                // Known by the list's own identity: with an `.id` on the row, the list would make every row as it opens (B221).
                ForEach(rows, id: \.focus) { row in
                    headingRow(row)
                }
            }
        }
    }

    /// One heading's row: a button that goes to it, read by the Mac's
    /// label, with the one action Skip Section or Include Section, and a
    /// context menu of the same for touch.
    private func headingRow(_ row: PhoneHeadingsRow) -> some View {
        Button {
            go(to: row.heading)
        } label: {
            HStack {
                Text(row.heading.text)
                    .padding(.leading, CGFloat(max(row.heading.level - 1, 0) * 12))
                    .strikethrough(row.isSkipped)
                    .phonePrimaryText()
                Spacer()
                Text(row.infoText)
                    .phoneSecondaryText()
            }
        }
        .accessibilityLabel(row.label)
        .accessibilityHint(PhoneHeadingsVocabulary.rowHint)
        .accessibilityAddTraits(row.isCurrent ? .isSelected : [])
        .accessibilityAction(named: row.toggleSkipActionName) { toggleSkip(row.heading) }
        .contextMenu {
            Button(row.toggleSkipActionName) { toggleSkip(row.heading) }
        }
        .accessibilityFocused($focus, equals: .heading(row.id))
        .voiceOverLandingRow(openingRow, isTarget: Focus.heading(row.id) == openingFocus)
    }

    // MARK: What the rows do

    /// Goes to `heading`, keeping the Return place, as the Mac's sheet does,
    /// and closes the sheet; what the move says is said once it has closed,
    /// by "What a move says", with anything else the jump said.
    private func go(to heading: Heading) {
        let playsAfterJump = reader.isPlaybackActivelyAdvancing || reader.settingsViewModel.autoPlayOnNavigate
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            reader.navigateToHeading(heading)
        }
        let own = PhoneHeadingsModel.jumpAnnouncement(
            arrivingAt: heading,
            in: model.headings,
            isAudioBook: reader.isAudioBook,
            playsAfterJump: playsAfterJump
        )
        farewell.keep([own].compactMap { $0 } + said.map(\.message))
        noteJumped()
        dismiss()
    }

    /// Skips `heading`'s section, or includes it again, as the Mac's row
    /// does, and says the Mac's words a moment later; the row's label
    /// changes, since the listener asked.
    private func toggleSkip(_ heading: Heading) {
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            reader.toggleHeadingSkip(heading)
        }
        showSkippedHeadings()
        PhoneAnnouncer.say(inOrder: said.map(\.message))
    }

    /// Makes the rows anew where the headings the reader skips aren't those
    /// they show. Each row keeps its identity, so VoiceOver stays on its own.
    private func showSkippedHeadings() {
        let now = reader.skippedHeadingIDs
        guard model.skippedHeadingIDs != now else { return }
        model.skippedHeadingIDs = now
        rows = model.rows(for: reader)
    }
}

private extension PhoneHeadingsRow {
    /// What the sheet's list, its rotor and VoiceOver's landing know the row by.
    var focus: PhoneHeadingsSheet.Focus { .heading(id) }
}
