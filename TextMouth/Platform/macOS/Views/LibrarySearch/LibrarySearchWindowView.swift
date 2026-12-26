import SwiftUI
import TextMouthSearch

/// What the Search Library window shows (LIBRARY-SEARCH-RESEARCH-2026-11-13.md,
/// section 6): a search field, the Match Case and Regular Expression
/// checkboxes, a status line VoiceOver reads in place and hears once when a
/// search ends, and the results, grouped by book.
///
/// The results are a list, as the Library's books are: each book's heading
/// over its matches, every match a row that speaks its context, where it
/// is, and its book's title, so a row heard alone still names its book. A
/// match opens with Return or a double-click (the list's primary action),
/// and with VoiceOver's default action; a book with more matches than the
/// list shows ends with a row that lists the rest. The Books rotor moves
/// from book to book, the Matches rotor from match to match. Escape closes
/// the window, whose results stay for the next time it opens.
struct LibrarySearchWindowView: View {
    /// The searches and their results, kept by the app while the window is
    /// closed.
    @ObservedObject var model: LibrarySearchModel
    /// Closes the window.
    let close: () -> Void

    /// Whether the search field has the keyboard.
    @FocusState private var isFieldFocused: Bool
    /// Whether the results have the keyboard.
    @FocusState private var areResultsFocused: Bool
    /// The row selected in the results: a match's row or a book's Show All
    /// row, by its ID.
    @State private var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(model.fieldPrompt, text: $model.query)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .accessibilityLabel(LibrarySearchWording.fieldLabel)
                .accessibilityHint(model.fieldHint)
                .modifier(InitialVoiceOverFocusModifier(isTarget: true))
                // Return takes the keyboard to the first result, ready for
                // the arrows and Return to open it.
                .onSubmit(selectFirstResult)

            // Plain text right after the field, which VoiceOver reads in
            // place; each finished search also announces it once.
            Text(model.statusLine)
                .font(.callout)
                .foregroundColor(model.status.isError ? .red : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            // Where to search (DR02) and whether feeds are searched (DR03):
            // a pop-up button and a checkbox, both reached by Tab; the
            // whole library without feeds until the listener chooses.
            HStack(spacing: 16) {
                Picker(LibrarySearchWording.searchIn, selection: $model.scope) {
                    ForEach(LibrarySearchScope.allCases, id: \.self) { scope in
                        Text(scope.title(showing: model.shownPlace)).tag(scope)
                    }
                }
                // Keep the checkbox reachable beside a long folder name.
                .accessibilityHint(LibrarySearchWording.searchInHint)
                .lineLimit(1)
                Toggle(LibrarySearchWording.includeFeeds, isOn: $model.includesFeeds)
                    .checkboxToggleStyle()
                    .accessibilityLabel(LibrarySearchWording.includeFeeds)
                    .accessibilityHint(LibrarySearchWording.includeFeedsHint)
                Spacer()
            }

            HStack(spacing: 16) {
                Toggle(BookSearchWording.matchCaseLabel, isOn: $model.matchCase)
                    .checkboxToggleStyle()
                    .accessibilityLabel(BookSearchWording.matchCaseLabel)
                    .accessibilityHint(BookSearchWording.matchCaseHint)
                Toggle(LibrarySearchWording.regexLabel, isOn: $model.useRegex)
                    .checkboxToggleStyle()
                    .accessibilityLabel(LibrarySearchWording.regexLabel)
                    .accessibilityHint(LibrarySearchWording.regexHint)
                Spacer()
                // Escape, as Search in Book's Back to Book has it.
                Button(LibrarySearchWording.closeButton, action: close)
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityHint(LibrarySearchWording.closeHint)
            }

            // While a search runs: how far it has got, and a way to stop it,
            // below the checkboxes, so nothing above moves when it shows.
            if case .searching(let tally) = model.status, tally.booksGiven > 0 {
                HStack {
                    ProgressView(value: Double(tally.booksDone), total: Double(tally.booksGiven))
                        .accessibilityLabel(LibrarySearchWording.progressLabel)
                    Button(model.stopTitle) { model.stopSearch() }
                        .keyboardShortcut(".", modifiers: .command)
                        .accessibilityHint(LibrarySearchWording.stopHint)
                }
            } else if let action = model.cloudAction {
                Button(action) { model.includeCloudText() }
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            results
        }
        .padding()
        .frame(minWidth: 520, idealWidth: 640, minHeight: 360, idealHeight: 520)
        // From the field too, where the keyboard is as the window opens.
        .escapeInFieldsPressesCancel()
        .onAppear {
            // The field takes the keyboard each time the window opens, its
            // last query still in it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isFieldFocused = true
            }
        }
    }

    // MARK: The Results

    /// The list of results, grouped by book, or nothing while there are
    /// none: the status line says why. Built from parts of its own, so the
    /// compiler type-checks each apart (as `ReaderView`'s body is built).
    @ViewBuilder
    private var results: some View {
        let sections = model.sections
        if sections.isEmpty {
            Spacer()
        } else {
            LibrarySearchResultsList(
                model: model,
                sections: sections,
                selection: $selection,
                isFocused: $areResultsFocused
            )
        }
    }

    /// Selects the first match and gives the results the keyboard, after
    /// Return in the search field; nothing while there are no results.
    private func selectFirstResult() {
        guard let first = model.sections.first(where: { !$0.rows.isEmpty })?.rows.first else { return }
        selection = first.id
        areResultsFocused = true
    }
}

/// The results: each book's section in a list with one selection, whose
/// Return and double-click open the selected match or list a book's rest,
/// with the Books and Matches rotors (`LibrarySearchRotors`, which the
/// iPhone's screen shares).
private struct LibrarySearchResultsList: View {
    /// The searches, which a row's action opens or lists more of.
    @ObservedObject var model: LibrarySearchModel
    /// What the list shows.
    let sections: [LibrarySearchSection]
    /// The selected row's ID.
    @Binding var selection: String?
    /// Whether the list has the keyboard.
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        List(selection: $selection) {
            ForEach(sections) { section in
                LibrarySearchSectionView(model: model, section: section)
            }
        }
        .focused(isFocused)
        .contextMenu(forSelectionType: String.self, menu: menu(for:), primaryAction: activate)
        .accessibilityLabel(LibrarySearchWording.resultsLabel)
        .modifier(LibrarySearchRotors(sections: sections))
    }

    /// The context menu of the selected rows: Open for a match.
    @ViewBuilder
    private func menu(for ids: Set<String>) -> some View {
        if let id = ids.first, let row = LibrarySearchWindowView.matchRow(id, in: sections) {
            Button(LibrarySearchWording.matchHint) { model.open(row) }
        }
    }

    /// What Return or a double-click on the selected row does: opens a
    /// match, or lists all of a book's matches.
    private func activate(_ ids: Set<String>) {
        guard let id = ids.first else { return }
        if let row = LibrarySearchWindowView.matchRow(id, in: sections) {
            model.open(row)
        } else if let section = sections.first(where: { $0.showAllRowID == id }) {
            model.showAllMatches(in: section.id)
        }
    }
}

/// One book's part of the results: its heading, its matches, and the row
/// after them.
private struct LibrarySearchSectionView: View {
    /// The searches, which a row's action opens or lists more of.
    @ObservedObject var model: LibrarySearchModel
    /// The book's part.
    let section: LibrarySearchSection

    var body: some View {
        Section {
            ForEach(section.rows) { row in
                LibrarySearchMatchRowView(row: row)
                    .tag(row.id)
                    .accessibilityAction(.default) { model.open(row) }
            }
            moreRow
        } header: {
            Text(section.group.heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The row after the book's matches: Show All while the list shows
    /// fewer than the book holds, or a note once even Show All lists fewer.
    @ViewBuilder
    private var moreRow: some View {
        switch section.more {
        case .nothing:
            EmptyView()
        case .showAll:
            Text(section.moreLabel)
                .foregroundColor(.accentColor)
                .tag(section.showAllRowID)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(LibrarySearchWording.showAllHint)
                .accessibilityAction(.default) { model.showAllMatches(in: section.id) }
        case .beyondShowAll:
            Text(section.moreLabel)
                .foregroundColor(.secondary)
        }
    }
}

extension LibrarySearchWindowView {
    /// The match row `id` names, if it names one.
    static func matchRow(_ id: String, in sections: [LibrarySearchSection]) -> LibrarySearchMatchRow? {
        for section in sections {
            if let row = section.rows.first(where: { $0.id == id }) { return row }
        }
        return nil
    }
}

/// One match's row: the match in its context, and where it is, shown, and
/// spoken with the book's title.
struct LibrarySearchMatchRowView: View {
    /// The row's match.
    let row: LibrarySearchMatchRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.match.contextSnippet)
                .lineLimit(2)
            if let location = row.placeLine {
                Text(location)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenLabel)
        .accessibilityHint(LibrarySearchWording.matchHint)
    }
}
