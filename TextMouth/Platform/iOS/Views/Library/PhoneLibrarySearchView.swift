import SwiftUI
import TextMouthSearch

/// The iPhone's Search Library screen (DR01): the Mac's window as a screen
/// pushed over the Library, over the Mac's model, engine, limits, and words
/// (`LibrarySearchModel`, `LibrarySearchWording`).
///
/// VoiceOver's order: Back, the title "Search Library", the field ("Search
/// the library"), the status line, the Match Case and Regular Expression
/// switches, then, while a search runs, the progress bar ("Search progress")
/// and Stop, then the results: each book's heading, which the Headings
/// rotor reaches ("The Long Road, by Ines Okonkwo-Varga: 12 matches"), its
/// matches, each one button that reads the match in its context, where it
/// is, and its book ("…the garden window looked…, Chapter 3, in The Long
/// Road"), and "Show all 212 matches in The Long Road" when the list shows
/// fewer. The Books and Matches rotors are the Mac's (`LibrarySearchRotors`).
///
/// **What is said.** The status line holds each search's words for anyone
/// who flicks to it, and a search that ends says them once, after
/// VoiceOver's own speech (`PhoneAnnouncer`); nothing is said for the
/// results as they stream in.
///
/// **Where focus goes.** Only where the person's own step sends it:
/// - opening the screen with nothing typed puts the keyboard and VoiceOver
///   in the field, a moment later, unless they have already moved;
/// - Back from a book opened here returns to its result's row;
/// - Show All, whose row goes as the matches are listed, leaves focus on
///   the first match it added;
/// - when a search ends, focus that stood on Stop or the progress bar, both
///   gone, goes to the status line, which says how it ended.
/// Results arriving, a search ending, and a status changing move nothing
/// else.
///
/// **Leaving.** Back, or a book pushed over the screen, stops a search under
/// way, so nothing is said for a screen that is not showing; the query, the
/// options, and the results stay, and a search that leaving cut off runs
/// again when the screen shows (`LibrarySearchModel.screenClosed`).
///
/// Thin over the model and `PhoneLibrarySearchRows`, which the Mac's test
/// host tests. Unverified until a first run on a phone, and on the
/// hand-check list: that the rotors reach rows the list has not made yet,
/// and that focus lands in the field with the keyboard up.
struct PhoneLibrarySearchView: View {
    /// The app's searches and their results, kept while the screen is away.
    @ObservedObject var model: LibrarySearchModel

    /// Whether the field holds the keyboard.
    @FocusState private var fieldHasKeyboard: Bool
    /// The element VoiceOver's focus is on, by its name
    /// (`PhoneLibrarySearchElement`, or a row's ID), or nil when it is on
    /// none of the screen's own, as on Back.
    @AccessibilityFocusState private var focus: String?
    /// Whether the screen has appeared before: a later appearance is a
    /// return from a book.
    @State private var hasAppeared = false
    /// Whether the sheet of places to search shows (DR02).
    @State private var isChoosingScope = false
    /// The result's row left for its book, which focus returns to.
    @State private var rowLeft: String?
    /// The book whose Show All was pressed, with how many matches the list
    /// showed for it then, until its matches are listed.
    @State private var showAllAsked: (bookID: UUID, shownBefore: Int)?
    /// The list's scroller, kept for focus requests from outside its builder.
    @State private var scroller: ScrollViewProxy?

    var body: some View {
        let sections = model.sections
        ScrollViewReader { proxy in
            List {
                searchControls
                ForEach(sections) { section in
                    bookSection(section)
                }
            }
            // Scrolling the results puts the keyboard away, so it never
            // covers the rows being read or touched.
            .scrollDismissesKeyboard(.immediately)
            // Stop's key, the Mac's.
            .phoneButtonKey(model.stopTitle, PhoneShortcuts.stopSearch, isEnabled: model.status.isSearching) {
                model.stopSearch()
            }
            .modifier(LibrarySearchRotors(sections: sections))
            .voiceOverLands(on: model.query.isEmpty ? PhoneLibrarySearchElement.field : nil, $focus)
            .background(VoiceOverArrivalRunner {
                if model.query.isEmpty, focus == nil || focus == PhoneLibrarySearchElement.field {
                    fieldHasKeyboard = true
                }
            }.accessibilityHidden(true))
            .onAppear {
                scroller = proxy
                arrive()
            }
        }
        .navigationTitle(PhoneLibrarySearchVocabulary.title)
        .navigationBarTitleDisplayMode(.inline)
        // Leaving, by Back or for a book, stops the search.
        .onDisappear { model.screenClosed() }
        // While focus is on Stop or the progress, which go as the search
        // ends, the end is left to focus to say (`endLeftToFocus()`); and
        // the listener's own move off a Show All row they pressed.
        .onChange(of: focus) { old, new in
            model.focusReadsTheEnd = PhoneLibrarySearchElement.goesWhenTheSearchEnds(new)
            forgetShowAllIfMovedOff(old)
        }
        // An end of a search the model left to focus to say.
        .onChange(of: model.endsLeftToFocus) { _, _ in
            endLeftToFocus()
        }
        // Show All's matches, once they are listed.
        .onChange(of: sections.filter(\.group.showsAll).map(\.id)) { _, _ in
            showAllListed(in: sections)
        }
    }

    // MARK: Search in

    /// The Search in row: its name and the place searched, said as a
    /// button's label and value, opening the sheet of places. Focus comes
    /// back to the row as the sheet goes, which a sheet does not do by
    /// itself (`PhoneListFocus`).
    private var searchInRow: some View {
        let value = model.scope.title(showing: model.shownPlace)
        return Button {
            isChoosingScope = true
        } label: {
            PhoneValueRow(name: LibrarySearchWording.searchIn, value: value)
        }
        .accessibilityLabel(LibrarySearchWording.searchIn)
        .accessibilityValue(value)
        .accessibilityHint(LibrarySearchWording.searchInHint)
        .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.searchIn)
        .sheet(
            isPresented: $isChoosingScope,
            onDismiss: { PhoneListFocus.focus(PhoneLibrarySearchElement.searchIn, state: $focus) }
        ) {
            PhoneChoiceSheet(
                title: LibrarySearchWording.searchIn,
                choices: PhoneLibrarySearchChoices.scopes(showing: model.shownPlace),
                selected: model.scope
            ) { scope in
                model.scope = scope
            }
        }
    }

    // MARK: The field, the status, the switches, and Stop

    /// The field, the line that says what the search found, the two
    /// switches, and, while a search runs, how far it has got and Stop: the
    /// Mac's controls in the Mac's order. The progress and Stop come last,
    /// so nothing above them moves when they show.
    @ViewBuilder
    private var searchControls: some View {
        Section {
            TextField(model.fieldPrompt, text: $model.query)
                .focused($fieldHasKeyboard)
                .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.field)
                .accessibilityIdentifier(voiceOverFocusID)
                .accessibilityLabel(LibrarySearchWording.fieldLabel)
                .accessibilityHint(model.fieldHint)
                .submitLabel(.search)
                // A search is for words as they are written: no capital
                // letter or correction is put in the listener's text.
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .phonePrimaryText()
            // Plain text right after the field, which VoiceOver reads in
            // place; each finished search also says it (`PhoneAnnouncer`).
            // An invalid pattern says so in words, in the same color: red
            // alone would tell VoiceOver nothing.
            Text(model.statusLine).phoneWholeWords()
                .phoneSecondaryText()
                .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.status)
                // Named for the scroller, so focus sent here (`endLeftToFocus()`)
                // finds the line when the list is scrolled down.
                .id(PhoneLibrarySearchElement.status)
            Toggle(BookSearchWording.matchCaseLabel, isOn: $model.matchCase)
                .accessibilityHint(BookSearchWording.matchCaseHint)
                .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.matchCase)
                .phonePrimaryText()
            Toggle(LibrarySearchWording.regexLabel, isOn: $model.useRegex)
                .accessibilityHint(LibrarySearchWording.regexHint)
                .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.regularExpression)
                .phonePrimaryText()
            // Where to search (DR02) and whether feeds are searched (DR03):
            // a row that opens the phone's sheet of choices (no menu, which
            // does not give VoiceOver's focus back: `PhoneChoiceSheet`), and
            // a switch, each growing with the text size.
            searchInRow
            Toggle(isOn: $model.includesFeeds) {
                Text(LibrarySearchWording.includeFeeds).phonePrimaryText().phoneWholeWords()
            }
            .accessibilityHint(LibrarySearchWording.includeFeedsHint)
            if case .searching(let tally) = model.status, tally.booksGiven > 0 {
                ProgressView(value: Double(tally.booksDone), total: Double(tally.booksGiven))
                    .accessibilityLabel(LibrarySearchWording.progressLabel)
                    .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.progress)
                PhoneActionButton(title: model.stopTitle) { model.stopSearch() }
                    .accessibilityHint(LibrarySearchWording.stopHint)
                    .accessibilityFocused($focus, equals: PhoneLibrarySearchElement.stop)
            } else if let action = model.cloudAction {
                PhoneActionButton(title: action) { model.includeCloudText() }
            }
        }
    }

    // MARK: The results

    /// One book's part of the results: its heading, a button for each match
    /// listed, and the row after them.
    private func bookSection(_ section: LibrarySearchSection) -> some View {
        Section {
            ForEach(section.rows) { row in
                matchRow(row)
            }
            moreRow(of: section)
        } header: {
            Text(section.group.heading).phoneWholeWords()
                .phoneSecondaryText()
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// One match's row: a button that opens the book at the match, showing
    /// the match in its context and, under it, where it is, and read by the
    /// Mac's words, which end with the book's title, so a row is never
    /// heard without its book.
    private func matchRow(_ row: LibrarySearchMatchRow) -> some View {
        Button {
            open(row)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.match.contextSnippet).phonePrimaryText()
                if let location = row.placeLine {
                    Text(location).phoneSecondaryText().phoneWholeWords()
                }
            }
        }
        .accessibilityLabel(row.spokenLabel)
        .accessibilityHint(LibrarySearchWording.matchHint)
        .accessibilityFocused($focus, equals: row.id)
        .id(row.id)
    }

    /// The row after a book's matches: Show All while the list shows fewer
    /// than the book holds, or a note once even Show All lists fewer.
    @ViewBuilder
    private func moreRow(of section: LibrarySearchSection) -> some View {
        switch section.more {
        case .nothing:
            EmptyView()
        case .showAll:
            PhoneActionButton(title: section.moreLabel) { showAll(of: section) }
                .accessibilityHint(LibrarySearchWording.showAllHint)
                .accessibilityFocused($focus, equals: section.showAllRowID)
                .id(section.showAllRowID)
        case .beyondShowAll:
            Text(section.moreLabel)
                .phoneSecondaryText()
        }
    }

    // MARK: What a row does

    /// Opens `row`'s book at its match, in the reader's screen, pushed over
    /// this one; the row is remembered for focus to return to, and the
    /// keyboard is put down.
    private func open(_ row: LibrarySearchMatchRow) {
        rowLeft = row.id
        fieldHasKeyboard = false
        model.open(row)
    }

    /// Lists all of `section`'s book's matches, up to Search in Book's
    /// limit, remembering how many showed, for focus to go on from there
    /// once they are listed (`showAllListed(in:)`).
    private func showAll(of section: LibrarySearchSection) {
        showAllAsked = (section.id, section.rows.count)
        model.showAllMatches(in: section.id)
    }

    // MARK: Where focus goes

    /// On arrival and on every return: the search texts are prepared while
    /// the screen shows, and a search that leaving cut off runs again. A
    /// first arrival with nothing typed asks focus into the field; a return
    /// from a book sends it to the row left, while the list still holds it.
    private func arrive() {
        model.screenOpened()
        guard hasAppeared else {
            hasAppeared = true
            return
        }
        guard let left = rowLeft else { return }
        rowLeft = nil
        if let row = PhoneListFocus.row(left, in: PhoneLibrarySearchRows.ids(in: model.sections), fallback: nil) {
            requestFocus(row)
        }
    }

    /// A search ended, by Stop or of itself, with VoiceOver's focus on Stop
    /// or the progress, which go from under the listener with it: focus goes
    /// to the status line, which says how it ended, and which the model left
    /// unannounced so the words are said once
    /// (`LibrarySearchModel.focusReadsTheEnd`). Asked by the model as the
    /// search ends, so the move never waits on the control's removal.
    private func endLeftToFocus() {
        requestFocus(PhoneLibrarySearchElement.status)
    }

    /// VoiceOver's focus left `element`: when that was the Show All row the
    /// listener pressed, still showing while its book is searched, they
    /// moved on, and the matches it lists will not pull focus back
    /// (`PhoneLibrarySearchRows.movedOffShowAll`).
    private func forgetShowAllIfMovedOff(_ element: String?) {
        guard let asked = showAllAsked,
              PhoneLibrarySearchRows.movedOffShowAll(of: asked.bookID, leaving: element, in: model.sections) else { return }
        showAllAsked = nil
    }

    /// Once the book whose Show All was pressed lists all its matches, the
    /// Show All row is gone: focus goes to the first match it added
    /// (`PhoneLibrarySearchRows.rowAfterShowAll`), unless the listener
    /// moved off the row meanwhile (`forgetShowAllIfMovedOff(_:)`).
    private func showAllListed(in sections: [LibrarySearchSection]) {
        guard let asked = showAllAsked,
              let section = sections.first(where: { $0.id == asked.bookID && $0.group.showsAll }) else { return }
        showAllAsked = nil
        if let row = PhoneLibrarySearchRows.rowAfterShowAll(in: section, shownBefore: asked.shownBefore) {
            requestFocus(row)
        }
    }

    /// Sends VoiceOver's focus to `element` by the lists' one helper
    /// (`PhoneListFocus`): scrolled into being, then asked for a moment later.
    private func requestFocus(_ element: String) {
        guard let scroller else { return }
        PhoneListFocus.focus(element, proxy: scroller, state: $focus)
    }
}
