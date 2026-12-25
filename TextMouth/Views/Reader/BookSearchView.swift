import SwiftUI
import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// The words Search in Book speaks about a transcribed audiobook: what it says
/// when there is no transcript to search, where a chosen result took the
/// reader, and what Go Back says with nowhere to go back to. Kept in one
/// place so each sentence is pinned by a test. The enum itself is declared
/// with the search engine (`TextMouth/Search/BookSearchWording.swift`), with
/// the two lines its results give themselves.
extension BookSearchWording {
    /// Said instead of opening Search in Book for an audiobook whose
    /// transcript does not exist yet, naming the command that makes one; the
    /// iPhone's words say where its command is, in the reader's Book Actions
    /// (DR27).
    /// - Parameters:
    ///   - bookTitle: The book's title.
    ///   - isPhone: Whether the words are the iPhone's; a test passes either,
    ///     so both are pinned on the Mac.
    static func noTranscript(bookTitle: String, isPhone: Bool = ThisDevice.isPhone) -> String {
        if isPhone {
            // Translators: Said on the iPhone instead of opening Search in Book for an audiobook that has no transcript yet. %@ is the book's title. Transcribe Audio is the name of a command in Book Actions, a button of the iPhone's reader: keep both names the same as the command's and the button's.
            return InterfaceText.line("bookSearch.noTranscriptPhone", "\(bookTitle) has no transcript to search. Transcribe it first, with Transcribe Audio in Book Actions.")
        }
        // Translators: Said instead of opening Search in Book for an audiobook that has no transcript yet. %@ is the book's title. Transcribe Audio is the name of a command in the Book menu.
        return InterfaceText.line("bookSearch.noTranscript", "\(bookTitle) has no transcript to search. Transcribe it first, with Transcribe Audio.")
    }

    /// Said instead of opening Search in Book for a loaded audiobook with no
    /// transcript text to search, and why, never naming a command the book
    /// does not offer:
    /// - Without a transcript, `noTranscript(bookTitle:isPhone:)` names
    ///   Transcribe Audio, which a book in a package of its own
    ///   (`canTranscribe`) offers on the Mac and the iPhone alike; a book that
    ///   is not in one offers no command, and none is named.
    /// - With a transcript whose text is not shown, the reason is said in the
    ///   words that say it elsewhere: the cloud's (`TranscriptionWording`),
    ///   the stale transcript's and the held edit's (`BookTextEditWording`).
    ///   No command is named: the book's is then Retranscribe Audio…, which
    ///   replaces the transcript and is the cure only for a stale one, so
    ///   that reason says to transcribe it again and the others say what
    ///   to do instead. A reason the reader does not know is not guessed.
    /// - Parameters:
    ///   - bookTitle: The book's title.
    ///   - canTranscribe: Whether the book is in a package of its own, so
    ///     that it offers to transcribe its audio
    ///     (`LibraryAudioCommand.isTranscribable`).
    ///   - hasTranscript: Whether the book has a transcript, as the library's
    ///     rows and the Book menu know it (`TranscribedBooks`).
    ///   - withheld: Why its text is not shown, when the reader knows.
    ///   - isPhone: Whether the words are the iPhone's, which say where its
    ///     Transcribe Audio is (`noTranscript(bookTitle:isPhone:)`).
    static func noTextToSearch(
        bookTitle: String,
        canTranscribe: Bool,
        hasTranscript: Bool,
        withheld: TranscriptTextWithheld?,
        isPhone: Bool = ThisDevice.isPhone
    ) -> String {
        guard hasTranscript else {
            return canTranscribe
                ? noTranscript(bookTitle: bookTitle, isPhone: isPhone)
                // Translators: Said instead of opening Search in Book for an audiobook that has no transcript, where TextMouth cannot make one. %@ is the book's title.
                : InterfaceText.line("bookSearch.value", "\(bookTitle) has no transcript to search.")
        }
        switch withheld {
        case nil:
            // Translators: Said instead of opening Search in Book when a book's transcript text cannot be searched and no reason is known. %@ is the book's title.
            return InterfaceText.line("bookSearch.noTranscriptTextNow", "\(bookTitle) has no transcript text to search now.")
        case .transcriptInCloud?:
            return SentenceWording.joined([
                // Translators: Said instead of opening Search in Book when a book's transcript text cannot be searched and no reason is known. %@ is the book's title.
                InterfaceText.line("bookSearch.noTranscriptTextNow", "\(bookTitle) has no transcript text to search now."),
                TranscriptionWording.transcriptInCloud,
            ])
        case .textInCloud?:
            return SentenceWording.joined([
                // Translators: Said instead of opening Search in Book when a book's transcript text cannot be searched and no reason is known. %@ is the book's title.
                InterfaceText.line("bookSearch.noTranscriptTextNow", "\(bookTitle) has no transcript text to search now."),
                TranscriptionWording.textInCloud,
            ])
        case .audioChanged?:
            // Translators: Said instead of opening Search in Book when the book's audio changed after its transcript was made. %1$@ is the book's title and %2$@ is the reason, a whole sentence that ends with its own full stop.
            let because = InterfaceText.line("bookSearch.because.audioChanged", "\(bookTitle) has no transcript text to search now, because \(BookTextEditWording.transcriptStaleReason)")
            return SentenceWording.joined([because, transcribeAgainAdvice])
        case .editHeld(let refusal, let keptCopy)?:
            let why = BookTextEditWording.heldReason(refusal, forAudiobook: true)
            return SentenceWording.joined([
                // Translators: Said instead of opening Search in Book when the book's edited transcript text was held back. %1$@ is the book's title and %2$@ is the reason, a whole sentence that ends with its own full stop.
                InterfaceText.line("bookSearch.noTranscriptTextNowBecause", "\(bookTitle) has no transcript text to search now, because its edited text can't be used: \(why)"),
                BookTextEditWording.kept(keptCopy),
            ])
        }
    }

    /// The advice that follows a stale transcript's reason: Retranscribe
    /// Audio… makes the transcript again, on the Mac and the iPhone alike.
    private static var transcribeAgainAdvice: String {
        // Translators: Advice after the reason a book's transcript cannot be searched because its audio changed: make the transcript again.
        InterfaceText.line("bookSearch.transcribeAgainAdvice", "Transcribe it again, then search the new transcript.")
    }

    /// Said once the search sheet has closed after a result was chosen: the
    /// time the reader moved to and, when it names one, where that is.
    static func movedTo(time: TimeInterval, location: String?) -> String {
        guard let location else {
            // Translators: Announcement after the reader moved to a search result in a transcribed audiobook. %@ is the time moved to, spoken, such as "1 minute, 5 seconds".
            return InterfaceText.line("bookSearch.movedTo.toTime", "Moved to \(TimeFormatting.spoken(time)).")
        }
        // Translators: Announcement after the reader moved to a search result in a transcribed audiobook. %1$@ is the time moved to, spoken, and %2$@ is where that is, such as a chapter's title.
        return InterfaceText.line("bookSearch.movedTo.toTimeInChapter", "Moved to \(TimeFormatting.spoken(time)), \(location).")
    }

    /// Said by Go Back in a reader that has no saved position to return to.
    static var nothingToGoBackTo: String {
        // Translators: Announcement of Go Back when the reader has no saved position to return to.
        InterfaceText.line("bookSearch.nothingToGoBackTo", "No previous position to return to.")
    }

    /// The search field's hint when the book searched is a transcript.
    static var transcriptFieldHint: String {
        // Translators: VoiceOver hint of the search field in Search in Book when the book searched is a transcribed audiobook.
        InterfaceText.line("bookSearch.transcriptFieldHint", "Type to search the book's transcript")
    }

    /// The search field's label.
    static var fieldLabel: String {
        // Translators: Title and VoiceOver label of the search field in Search in Book.
        InterfaceText.line("bookSearch.fieldLabel", "Search text")
    }

    /// The search field's hint when the book searched is a text book.
    static var fieldHint: String {
        // Translators: VoiceOver hint of the search field in Search in Book when the book searched is a text book.
        InterfaceText.line("bookSearch.fieldHint", "Type to search within the book")
    }

    /// The Use Regex switch's label.
    static var regexLabel: String {
        // Translators: VoiceOver label of the Use Regex switch in Search in Book.
        InterfaceText.line("bookSearch.regexLabel", "Use regular expression")
    }

    /// The Use Regex switch's hint.
    static var regexHint: String {
        // Translators: VoiceOver hint of the Use Regex switch in Search in Book.
        InterfaceText.line("bookSearch.regexHint", "When enabled, search text is treated as a regular expression")
    }

    /// The Match Case checkbox's title and VoiceOver label, which Search
    /// Library's checkbox shares.
    static var matchCaseLabel: String {
        // Translators: Title and VoiceOver label of the checkbox in Search in Book and Search Library that makes a match need the search text's capital and small letters.
        InterfaceText.line("bookSearch.matchCaseLabel", "Match Case")
    }

    /// The Match Case checkbox's hint.
    static var matchCaseHint: String {
        // Translators: VoiceOver hint of the Match Case checkbox.
        InterfaceText.line("bookSearch.matchCaseHint", "When checked, matches must use the same upper and lower case")
    }

    /// The label of the list of results.
    static var resultsLabel: String {
        // Translators: VoiceOver label of the list of results in Search in Book.
        InterfaceText.line("bookSearch.resultsLabel", "Search results")
    }

    /// The hint of the button that closes the sheet.
    static var backToBookHint: String {
        // Translators: VoiceOver hint of the Back to Book button of Search in Book.
        InterfaceText.line("bookSearch.backToBookHint", "Close search and return to the book")
    }

    /// The sheet's heading and navigation title.
    static var sheetTitle: String {
        // Translators: Heading and navigation title of the Search in Book sheet, and the name of its command.
        InterfaceText.line("common.searchInBook", "Search in Book")
    }

    /// The button that closes the sheet.
    static var backToBookTitle: String {
        // Translators: Title of the button that closes the Search in Book sheet and returns to the book.
        InterfaceText.line("common.backToBook", "Back to Book")
    }

    /// The Use Regex switch's title.
    static var useRegexTitle: String {
        // Translators: Title of the switch in Search in Book that makes the search text a regular expression. Regex is short for regular expression.
        InterfaceText.line("bookSearch.useRegexTitle", "Use Regex")
    }

    /// The display picker's title.
    static var displayTitle: String {
        // Translators: Title of the picker in Search in Book that chooses how each result's position in the book is shown, as a percentage or as a time.
        InterfaceText.line("common.display", "Display")
    }

    /// The display picker's VoiceOver label.
    static var displayModeLabel: String {
        // Translators: VoiceOver label of the picker in Search in Book that chooses how each result's position is shown.
        InterfaceText.line("bookSearch.displayModeLabel", "Position display mode")
    }

    /// The name of the rotor that moves between results.
    static var resultsRotor: String {
        // Translators: Name of the VoiceOver rotor in Search in Book that moves between the search results.
        InterfaceText.line("bookSearch.resultsRotor", "Search Results")
    }

    /// A result row's hint.
    static var resultHint: String {
        // Translators: VoiceOver hint of a result's row in Search in Book.
        InterfaceText.line("bookSearch.resultHint", "Activate to navigate to this result")
    }

    /// The status line before anything is typed.
    static var statusIdle: String {
        // Translators: Status line of Search in Book before anything is typed.
        InterfaceText.line("bookSearch.statusIdle", "Enter a search term above.")
    }

    /// The status line while a search waits for typing to pause or runs.
    static var statusSearching: String {
        // Translators: Status line of Search in Book while a search waits for typing to pause or runs.
        InterfaceText.line("common.searching", "Searching…")
    }

    /// The status line of a finished search: "No matches", "1 match", "212 matches".
    static func statusFound(count: Int) -> String {
        guard count > 0 else {
            // Translators: Status line of Search in Book when a search found nothing.
            return InterfaceText.line("common.noMatches", "No matches")
        }
        // Translators: Status line of Search in Book when a search finished and lists every match. %lld is the number of matches.
        return InterfaceText.line("bookSearch.statusFound", "\(number: count) matches")
    }

    /// The status line of a search that stopped at the result limit.
    static func statusTruncated(shown: Int) -> String {
        // Translators: Status line of Search in Book when a search stopped at the result limit. %lld is the number of matches listed.
        InterfaceText.line("bookSearch.statusTruncated", "Showing the first \(number: shown) matches; refine your search")
    }

    /// A row's label when the match is placed by its position in the book as
    /// a percentage: "<context>, at 50.0 percent of book".
    static func percentLabel(_ context: String, percent: Double) -> String {
        let number = percent.interfaceFormatted(fractionDigits: 1)
        // Translators: VoiceOver label of a search result placed by percentage. %1$@ is the match with its context and place, and %2$@ is the percentage through the book with one decimal digit, such as 12.5.
        return InterfaceText.line("bookSearch.percentLabel", "\(context), at \(number) percent of book")
    }

    /// A row's label when the match is placed by an estimated time: "<context>,
    /// at 1 hour, 2 minutes into book".
    static func estimatedTimeLabel(_ context: String, spokenTime: String) -> String {
        // Translators: VoiceOver label of a search result placed by an estimated time. %1$@ is the match with its context and place, and %2$@ is the time into the book, spoken.
        InterfaceText.line("bookSearch.estimatedTimeLabel", "\(context), at \(spokenTime) into book")
    }
}

extension BookSearchResult {
    /// What the results' rotor calls the result: its context and location, including the exact transcript time. The text
    /// result's button adds the chosen position.
    var rotorLabel: String { timedLabel ?? contextAndLocation }
}

extension ListRotor where ID == String {
    /// The results, by their contexts and locations.
    static func searchResults(_ results: [BookSearchResult], proxy: ScrollViewProxy? = nil) -> Self {
        Self(name: BookSearchWording.resultsRotor, prepare: { proxy?.scrollTo($0) }) {
            results.map { ListRotorEntry(label: $0.rotorLabel, id: $0.id) }
        }
    }
}

struct BookSearchView: View {
    let totalCharacterCount: Int
    let totalWordCount: Int
    let currentWPM: Double
    /// The page markers in the very text being searched.
    let pages: BookPages
    let onNavigate: (Int, Int) -> Void  // chapterIndex, characterOffset
    /// Whether the book searched is a transcript, whose results are timed
    /// exactly: it shows no Display picker, and its rows give the time.
    private let isTimed: Bool
    @Environment(\.dismiss) private var dismiss

    /// Runs the searches: waits for typing to pause, works off the main
    /// actor, and reports each search's status.
    @StateObject private var model: BookSearchModel
    @FocusState private var isSearchFieldFocused: Bool

    /// - Parameters:
    ///   - chapterTexts: Text of each content unit, searched in order.
    ///   - chapterTitles: Title of each content unit, which names a match's
    ///     location in a book without headings.
    ///   - headings: Every heading in the book, used to name where each
    ///     match is.
    ///   - bookTitle: The book's title, so a content title that merely
    ///     repeats it is not offered as a match's location.
    ///   - announce: Speaks each completed search's status through VoiceOver.
    ///   - onNavigate: Opens a result, given its chapter index and UTF-16
    ///     character offset.
    init(
        chapterTexts: [String],
        chapterTitles: [String],
        headings: [Heading],
        bookTitle: String,
        totalCharacterCount: Int,
        totalWordCount: Int,
        currentWPM: Double,
        announce: @escaping @MainActor (String) -> Void,
        onNavigate: @escaping (Int, Int) -> Void
    ) {
        self.init(
            corpus: BookSearchCorpus(
                chapterTexts: chapterTexts,
                chapterTitles: chapterTitles,
                headings: headings,
                bookTitle: bookTitle
            ),
            totalCharacterCount: totalCharacterCount,
            totalWordCount: totalWordCount,
            currentWPM: currentWPM,
            announce: announce,
            onNavigate: onNavigate
        )
    }

    /// - Parameters:
    ///   - corpus: The book's text, titles, and headings to search, with the
    ///     timing of a transcribed audiobook's, whose results say when they
    ///     are heard.
    ///   - announce: Speaks each completed search's status through VoiceOver.
    ///   - onNavigate: Opens a result, given its chapter index and UTF-16
    ///     character offset.
    init(
        corpus: BookSearchCorpus,
        pages: BookPages = .none,
        totalCharacterCount: Int,
        totalWordCount: Int,
        currentWPM: Double,
        announce: @escaping @MainActor (String) -> Void,
        onNavigate: @escaping (Int, Int) -> Void
    ) {
        self.pages = pages
        self.totalCharacterCount = totalCharacterCount
        self.totalWordCount = totalWordCount
        self.currentWPM = currentWPM
        self.onNavigate = onNavigate
        isTimed = corpus.timing != nil
        // StateObject builds the model once each time the sheet opens; the
        // copies of the book passed in by later reader refreshes go unused.
        _model = StateObject(wrappedValue: BookSearchModel(corpus: corpus, announce: announce))
    }

    /// Where each result's row says its match is, as the display picker's
    /// segments name it.
    enum DisplayMode: String, CaseIterable {
        case percentage = "Percentage" // l10n: no (stored id: the raw value is kept; `title` is shown)
        case time = "Time" // l10n: no (stored id: the raw value is kept; `title` is shown)
        case page = "Page" // l10n: no (identifier only, the reader supplies the title)

        /// A transcript has exact times. As in Go To, one page alone
        /// cannot distinguish two places, so only offer Page for several.
        static func choices(isTimed: Bool, pages: BookPages) -> [Self] {
            guard !isTimed else { return [] }
            return pages.count > 1 ? allCases : [.percentage, .time]
        }

        /// The segment's name in the display picker, in the interface language.
        var title: String {
            switch self {
            case .percentage:
                // Translators: A segment of the display picker in Search in Book: each result's position is shown as a percentage of the book.
                return InterfaceText.line("common.percentage", "Percentage")
            case .time:
                // Translators: A segment of the display picker in Search in Book: each result's position is shown as an estimated time into the book.
                return InterfaceText.line("common.time", "Time")
            case .page:
                return ReaderPageWording.fieldLabel
            }
        }
    }

    /// Open `result`, and close the sheet: what a click, Space, Return, and
    /// VoiceOver's activation of a result's row all do.
    private func choose(_ result: BookSearchResult) {
        onNavigate(result.chapterIndex, result.characterOffset)
        dismiss()
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(BookSearchWording.sheetTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(BookSearchWording.backToBookTitle) { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityHint(BookSearchWording.backToBookHint)
            }
            .padding()

            // Search field, the status of its search, and options
            VStack(spacing: 8) {
                TextField(BookSearchWording.fieldLabel, text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($isSearchFieldFocused)
                    .accessibilityLabel(BookSearchWording.fieldLabel)
                    .accessibilityHint(isTimed ? BookSearchWording.transcriptFieldHint : BookSearchWording.fieldHint)
                    .modifier(InitialVoiceOverFocusModifier(
                        isTarget: true, returnsVoiceOverOnClose: true, takesKeyboard: { isSearchFieldFocused = true }
                    ))

                // Plain text right after the field, which VoiceOver reads in
                // place. Each completed search also announces it, so the
                // outcome is heard without leaving the field.
                Text(model.status.text)
                    .font(.callout)
                    .foregroundColor(model.status.isError ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack {
                    // Off by default, so the search ignores case, as it
                    // always did.
                    Toggle(BookSearchWording.matchCaseLabel, isOn: $model.matchCase)
                        .checkboxToggleStyle()
                        .accessibilityLabel(BookSearchWording.matchCaseLabel)
                        .accessibilityHint(BookSearchWording.matchCaseHint)

                    Toggle(BookSearchWording.useRegexTitle, isOn: $model.useRegex)
                        .checkboxToggleStyle()
                        .accessibilityLabel(BookSearchWording.regexLabel)
                        .accessibilityHint(BookSearchWording.regexHint)

                    Spacer()

                    BookSearchDisplayPicker(isTimed: isTimed, pages: pages, selection: $model.displayMode)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)

            Divider()

            // Results. When there are none, the status line says why.
            if model.results.isEmpty {
                Spacer()
            } else {
                resultList
                    // The status line above gives the count, which "N matches
                    // found" here would repeat, and misstate once the result
                    // limit is reached.
                    .accessibilityLabel(BookSearchWording.resultsLabel)
            }
        }
        .frame(width: 500, height: 450)
        .navigationTitle(BookSearchWording.sheetTitle)
        // Closing the sheet stops its search, so nothing is announced after
        // it is gone.
        .onDisappear { model.cancelSearch() }
    }

    /// The results, as a list whose rows are all made at once, or, once there are too many for that, as one that draws only the
    /// rows in view (B222).
    @ViewBuilder private var resultList: some View {
        #if os(macOS)
        if LongListRule.applies(rows: model.results.count, controlsInEach: 1) { longList } else { wholeList }
        #else
        wholeList
        #endif
    }

    /// The results in rows that all stay alive while the sheet is open, as the headings and bookmarks panels' do: LazyVStack
    /// recycles rows out of view, which can invalidate VoiceOver's current element and send its cursor back toward the top of a
    /// long list (TODO A10).
    private var wholeList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.results) { result in
                    // A native button exposes the same activation to
                    // keyboard, VoiceOver, braille, and pointer users.
                    Button {
                        choose(result)
                    } label: {
                        row(for: result)
                            .padding(.horizontal)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // A focused button presses on Space by itself.
                    // Return, which would otherwise look for a
                    // default button, chooses the result too, as it
                    // does a bookmark; a held key does not repeat.
                    .onKeyPress(keys: [.return], phases: .down) { _ in
                        choose(result)
                        return .handled
                    }
                    Divider()
                }
            }
        }
        .modifier(ListRotor.searchResults(model.results))
    }

    #if os(macOS)
    /// The height of a result's row in a long list: two lines of context and the line that says where it is.
    static let longListRowHeight: CGFloat = 64

    /// Hundreds of results, with the same words. VoiceOver stays in the field, as in a short list.
    private var longList: some View {
        LongList(
            items: model.results,
            id: \.id,
            rowHeight: Self.longListRowHeight,
            landing: LongListLanding(row: nil),
            rotorName: BookSearchWording.resultsRotor,
            rotorLabel: \.rotorLabel,
            describe: { result in
                LongListRow(
                    label: row(for: result).accessibilityDescription,
                    hint: BookSearchWording.resultHint,
                    ownPress: { choose(result) }
                )
            },
            row: { row(for: $0).padding(.horizontal) }
        )
    }
    #endif

    /// The row of `result`.
    private func row(for result: BookSearchResult) -> SearchResultRow {
        SearchResultRow(
            result: result,
            displayMode: model.displayMode,
            totalCharacterCount: totalCharacterCount,
            totalWordCount: totalWordCount,
            currentWPM: currentWPM,
            pages: pages
        )
    }
}

/// Both sheets offer the same modes. Keep the Mac's segmented control
/// and its spoken label. On iPhone the choice list returns to Display.
struct BookSearchDisplayPicker: View {
    let isTimed: Bool
    let pages: BookPages
    @Binding var selection: BookSearchView.DisplayMode

    /// A transcript's matches have exact times and need no control.
    var body: some View {
        let modes = BookSearchView.DisplayMode.choices(isTimed: isTimed, pages: pages)
        if !modes.isEmpty {
            ChoicePicker(BookSearchWording.displayTitle, selection: $selection, values: modes, named: \.title)
                #if os(macOS)
                .pickerStyle(.segmented)
                .accessibilityLabel(BookSearchWording.displayModeLabel)
                #endif
        }
    }
}

/// One result's row: its context, where it is, and its position, shown and
/// spoken. Internal so a test can read what it says.
struct SearchResultRow: View {
    let result: BookSearchResult
    let displayMode: BookSearchView.DisplayMode
    let totalCharacterCount: Int
    let totalWordCount: Int
    let currentWPM: Double
    /// Shared with Go To, including nonnumeric labels and front matter.
    var pages: BookPages = .none

    var body: some View {
        // Counted, so a test can tell that the list draws every row, not
        // only those in view (TODO A10).
        let _ = ViewBodyCounter.record("SearchResultRow")
        VStack(alignment: .leading, spacing: 4) {
            Text(result.contextSnippet)
                .font(.body)
                .lineLimit(2)

            HStack {
                if let locationTitle = result.locationTitle {
                    Text(locationTitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Text(positionText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(minWidth: 60, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint(BookSearchWording.resultHint)
    }

    private var percentage: Double {
        guard totalCharacterCount > 0 else { return 0 }
        return Double(result.globalOffset) / Double(totalCharacterCount) * 100
    }

    private var timeInSeconds: TimeInterval {
        guard totalCharacterCount > 0, currentWPM > 0 else { return 0 }
        let fraction = Double(result.globalOffset) / Double(totalCharacterCount)
        let totalSeconds = (Double(totalWordCount) / currentWPM) * 60
        return fraction * totalSeconds
    }

    /// Where the row shows the match: a transcript's exact time, or the
    /// page or estimate in the display mode chosen.
    var positionText: String {
        if let time = result.time { return TimeFormatting.format(time) }
        switch displayMode {
        case .percentage:
            // The region's percent format, with one decimal digit: "50.0%".
            return percentage.interfacePercent(fractionDigits: 1)
        case .time:
            return TimeFormatting.format(timeInSeconds)
        case .page:
            return pages.position(atChapter: result.chapterIndex, offset: result.characterOffset).label
        }
    }

    /// Spoken row label: the context and location, then the position: the
    /// exact time for a transcript's result, else the place in the
    /// selected display mode.
    var accessibilityDescription: String {
        if let timedLabel = result.timedLabel { return timedLabel }
        switch displayMode {
        case .percentage:
            return BookSearchWording.percentLabel(result.contextAndLocation, percent: percentage)
        case .time:
            return BookSearchWording.estimatedTimeLabel(result.contextAndLocation, spokenTime: TimeFormatting.spoken(timeInSeconds))
        case .page:
            return SentenceWording.commaJoined([result.contextAndLocation, positionText])
        }
    }
}
