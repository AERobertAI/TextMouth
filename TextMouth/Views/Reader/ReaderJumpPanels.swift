import SwiftUI
import TextMouthBase
import TextMouthParsers

// The reader's Go to Percent and Go to Time panels, which the status row's
// percent and time buttons open below it (`BookInfoBar`), and the validator
// of what is typed into them.

// MARK: - Jump-To Panels

/// Reads what is typed into Go to Percent's and Go to Time's fields, and
/// says why it will not do, as a sentence the panel shows and announces.
enum JumpInputValidator {
    /// A percent through the book, or why not.
    enum PercentResult: Equatable {
        case value(Double)
        case error(String)
    }

    /// A time on the book's clock, or why not.
    enum TimeResult: Equatable {
        case value(TimeInterval)
        case error(String)
    }

    /// A page of the book, or why not (PG03).
    enum PageResult: Equatable {
        /// The index in the book's `BookPages.breaks` of the page typed.
        case page(Int)
        case error(String)
    }

    /// Go to Page's field (PG03): the page `raw` names, as the book numbers
    /// its pages, spaces and line breaks around it ignored and case ignored
    /// ("XII" is page xii); a book without pages has none to name. A label used by more than one page ("2" on the
    /// plates and in the text) is taken at its first page after
    /// `currentIndex`, else at its first in the book, so asking again reaches
    /// the next one and then wraps. `currentIndex` is the index of the page
    /// holding the reading place, nil before the first page.
    static func page(_ raw: String, in pages: BookPages, currentIndex: Int?) -> PageResult {
        guard !pages.isEmpty else { return .error(ReaderPageWording.noPages) }
        let typed = cleanedPageInput(raw)
        guard !typed.isEmpty else { return .error(ReaderPageWording.emptyField) }
        let matches = pageIndices(named: typed, in: pages)
        // The first match after the current page, else the first in the book.
        if let index = matches.first(where: { $0 > (currentIndex ?? -1) }) ?? matches.first {
            return .page(index)
        }
        return .error(ReaderPageWording.noSuchPage(
            typed,
            first: pages.breaks.first?.label ?? "",
            last: pages.breaks.last?.label ?? "",
            count: pages.count
        ))
    }

    /// The indices in `pages.breaks`, in book order, of every page that
    /// `raw` names: its label is `raw` once invisible direction controls and
    /// surrounding spaces or line breaks are set aside and case is ignored.
    /// When nothing matches verbatim, Unicode decimal digits (such as
    /// Arabic-Indic "١٢" or Persian "۱۲") are normalized to ASCII so an Arabic
    /// keyboard reaches ASCII pages and an ASCII keyboard reaches Arabic pages.
    /// More than one index is a label the book uses twice. The one rule
    /// `page(_:in:currentIndex:)` takes its match by and
    /// `ReaderViewModel.occurrence(ofPageAt:)` counts them by, so the two
    /// cannot disagree about what a label names.
    static func pageIndices(named raw: String, in pages: BookPages) -> [Int] {
        let typed = cleanedPageInput(raw)
        let exact = pages.breaks.indices.filter {
            cleanedPageInput(pages.breaks[$0].label).caseInsensitiveCompare(typed) == .orderedSame
        }
        if !exact.isEmpty { return exact }
        let normalized = InterfaceLanguage.asciiDecimalDigits(typed)
        return pages.breaks.indices.filter {
            InterfaceLanguage.asciiDecimalDigits(cleanedPageInput(pages.breaks[$0].label))
                .caseInsensitiveCompare(normalized) == .orderedSame
        }
    }

    /// Drops invisible writing-direction controls and trims surrounding spaces
    /// and line breaks from a page label or typed Go to Page input.
    private static func cleanedPageInput(_ text: String) -> String {
        text.filter { !$0.isDirectionControl }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Go to Percent's field: a number from 0 to 100, spaces around it
    /// ignored, and one percent sign before or after it, as each language
    /// writes a percent ("47.5%", "47,5 %", Turkish "%47,5", Arabic "٤٧٫٥٪").
    static func percent(_ raw: String) -> PercentResult {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return .error(emptyPercent) }
        // Accept a point or the interface language's decimal mark, keeping the original input for a refusal.
        let number = withoutPercentSign(InterfaceLanguage.decimalInput(trimmed))
        // `Double` would read "1e2", "0x64", and "inf" as numbers too, which no one types for a percent.
        guard number.allSatisfy({ $0.isASCII && ($0.isNumber || ".+-".contains($0)) }), let value = Double(number) else {
            return .error(notANumber(trimmed))
        }
        guard (0...100).contains(value) else {
            return .error(percentOutOfRange)
        }
        return .value(value)
    }

    /// The percent signs a typed percent may carry: the ASCII sign, Arabic's,
    /// and the full-width and small forms Chinese and Japanese input give.
    private static let percentSigns: Set<Character> = ["%", "٪", "％", "﹪"] // l10n: no (percent signs a field reads)

    /// `text`, already trimmed, without one percent sign at its start or its
    /// end and the spaces between that sign and the number (French puts a
    /// narrow no-break space there); unchanged when it has none, so a sign in
    /// the middle, or a second one, still fails to read as a number.
    private static func withoutPercentSign(_ text: String) -> String {
        if let first = text.first, percentSigns.contains(first) {
            return String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if let last = text.last, percentSigns.contains(last) {
            return String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    // MARK: Words of the refusals

    /// What Go to Percent says to an empty field.
    static var emptyPercent: String {
        // Translators: Error when Go to Percent is submitted empty.
        InterfaceText.line("jumpInputValidator.emptyPercent", "Enter a percent.")
    }

    /// What Go to Percent says to text that is no number. `typed` is what was typed.
    static func notANumber(_ typed: String) -> String {
        // Translators: Error in Go to Percent when input is not a number. %@: user's text.
        InterfaceText.line("jumpInputValidator.notANumber", "\"\(typed)\" is not a number.")
    }

    /// What Go to Percent says to a number outside 0 to 100.
    static var percentOutOfRange: String {
        // Translators: Error when Go to Percent is out of range. %1$lld: 0. %2$lld: 100.
        InterfaceText.line("jumpInputValidator.percentOutOfRange", "Percent must be between \(number: 0) and \(number: 100).")
    }

    /// The jump button's title.
    static var jumpTitle: String {
        // Translators: Button in Go to Percent, Time, or Page panel.
        InterfaceText.line("jumpInputValidator.jumpTitle", "Jump")
    }

    /// What VoiceOver says for a refusal shown under a jump field.
    static func errorSpoken(_ message: String) -> String {
        // Translators: VoiceOver prefix for sheet error or jump-panel refusal. %@: reason sentence.
        InterfaceText.line("common.errorValue", "Error: \(message)")
    }

    /// How far past the end of a book's clock a typed time still names its
    /// end: half the tenth of a second an audiobook's places are counted
    /// in, so a total shown in whole seconds, or a length whose chapters
    /// sum a hair short of it, is never refused.
    static let lengthTolerance: TimeInterval = 0.05

    /// Go to Time's field (P08): the time `raw` names, typed or pasted as
    /// people write a time (`TimeEntry`: "1:02:03", "62:03", "3723",
    /// "12:04.3"), when it is no later than `length`, the end of the clock
    /// the book's places count on (`PlaceClock.length`: an audiobook's
    /// recording, a text book's reading time at its words per minute),
    /// within `lengthTolerance`; a time within it is the end. Otherwise why
    /// not, `count` naming the clock in the refusal. Hours too many for an
    /// integer are refused as no time at all, never trapping.
    static func time(_ raw: String, length: TimeInterval, count: ReaderTimeWording.Count) -> TimeResult {
        switch TimeEntry.reading(raw) {
        case .problem(let sentence):
            return .error(sentence)
        case .seconds(let seconds):
            guard length.isFinite, seconds <= length + lengthTolerance else {
                return .error(ReaderTimeWording.pastTheEnd(length, count))
            }
            return .value(min(seconds, length))
        }
    }
}

/// What Jump, or Return, does with what a jump panel's field holds
/// (`JumpFieldPanel`): nothing at all while the field holds the value it
/// started at, and otherwise the jump the panel makes, or its refusal.
///
/// A starting value names the reading position as every time and percent
/// is shown, so it misses the place itself by a little: a time drops its
/// fraction of a second, so at 2:13:05.7 Go to Time starts at "2:13:05",
/// and an audiobook finished at 9:41:07.4 at "9:41:07"; a percent is
/// rounded to a tenth. Taken as typed, Go to Time's moved the place back by
/// what the field leaves off, up to a second of an audiobook or about 8
/// words of a text book, or onto a heading starting in that second; it also
/// kept a Return position, said "Jumped to…", restarted a playing text
/// book's speech, and left a finished book short of its end (REV14). Go to
/// Percent's moved the place by up to 0.05 percent of the book.
///
/// Go to Page's field starts at the label of the page being read, which is
/// an answer like any other (`submitsUnchanged`): Return goes to the page's
/// first paragraph, as the user asked (B291), and where the book has several
/// pages of that label ("2" on the plates and again in the text), to the
/// next of them.
enum JumpFieldOutcome: Equatable {
    /// The field holds the value it started at: nothing moves and nothing
    /// is said, and the panel closes as Cancel closes it.
    case unchanged
    /// The place moved to what was typed, and the panel closes.
    case jumped
    /// What was typed was refused, for the reason given: the panel stays
    /// open, showing and announcing why.
    case refused(String)

    /// What taking `text` does, its field having started at `startingText`:
    /// `unchanged`, without calling `submit`, when the two are the same once
    /// spaces and line breaks around them are set aside, unless
    /// `submitsUnchanged` says the starting value is itself an answer;
    /// otherwise what `submit` makes of it, a jump (nil) or why not.
    @MainActor
    static func taking(
        _ text: String,
        startedAt startingText: String,
        submitsUnchanged: Bool = false,
        submit: @MainActor (String) -> String?
    ) -> JumpFieldOutcome {
        /// The text as the field's value, without what surrounds it.
        func value(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard value(text) != value(startingText) || submitsUnchanged else { return .unchanged }
        guard let problem = submit(text) else { return .jumped }
        return .refused(problem)
    }
}

/// Go to Percent's panel: one field, "Percent through the book", starting
/// at the reading position's percent, which jumps to the percent typed.
struct JumpToPercentPanel: View {
    @ObservedObject var viewModel: ReaderViewModel
    let onJump: (_ sentence: String?) -> Void
    let onCancel: () -> Void

    var body: some View {
        JumpFieldPanel(
            label: ReaderTimeWording.percentFieldLabel,
            hint: ReaderTimeWording.percentFieldHint,
            fieldWidth: 80,
            // The current percent, so the user can adjust it rather than
            // type from nothing.
            startingText: { viewModel.goToPercentStartingText },
            submit: viewModel.goToPercent(typed:),
            announce: viewModel.announceToVoiceOverAfterCurrentSpeech,
            onJump: onJump,
            onCancel: onCancel
        )
    }
}

/// Go to Time's panel (P08): one field taking a time typed or pasted as
/// people write it ("1:02:03", "62:03", "3723", "12:04.3"), starting at the
/// reading position's time on the book's clock. For an audiobook the field
/// is "Time in the recording" and counts the recording's own time, whatever
/// its speed, so a time from its chapter list, its show notes, the audio
/// editor, or any of the reader's own times lands where it says; for a text
/// book it is "Time at 500 words a minute", its own speed, as its times
/// always counted. It took the place of three whole-number fields, Hours,
/// Minutes, and Seconds, known to VoiceOver only by their placeholders,
/// which refused a pasted time and counted an audiobook's starting value
/// and limit at its speed while jumping on its recording.
struct JumpToTimePanel: View {
    @ObservedObject var viewModel: ReaderViewModel
    let onJump: (_ sentence: String?) -> Void
    let onCancel: () -> Void

    var body: some View {
        JumpFieldPanel(
            label: ReaderTimeWording.timeFieldLabel(viewModel.timeCount),
            hint: ReaderTimeWording.timeFieldHint,
            fieldWidth: 100,
            // The current time, so the user can adjust it rather than type
            // from nothing.
            startingText: { viewModel.goToTimeStartingText },
            submit: viewModel.goToTime(typed:),
            announce: viewModel.announceToVoiceOverAfterCurrentSpeech,
            onJump: onJump,
            onCancel: onCancel
        )
    }
}

/// Go to Page's panel (PG03): one field, "Page", taking a page as the book
/// numbers it ("12", "xii"), starting at the label of the page being read,
/// which jumps to the start of the page typed. Go to Page… pressed again
/// while the panel is open puts the keyboard back in the field
/// (`focusRequests`). Return on the starting label goes to the start of the
/// page being read, or to the next page of a label that several carry, so
/// that each of them can be reached from the panel (`submitsUnchanged`).
struct JumpToPagePanel: View {
    @ObservedObject var viewModel: ReaderViewModel
    /// How many times Go to Page… was asked for
    /// (`ReaderViewModel.goToPageRequests`); a change focuses the field.
    var focusRequests = 0
    let onJump: (_ sentence: String?) -> Void
    let onCancel: () -> Void

    var body: some View {
        JumpFieldPanel(
            label: ReaderPageWording.fieldLabel,
            // The book's pages, so the listener knows the range to type in.
            hint: ReaderPageWording.fieldHint(for: viewModel.bookPages),
            fieldWidth: 80,
            // The current page's label, so the user can adjust it rather
            // than type from nothing.
            startingText: { viewModel.goToPageStartingText },
            submit: viewModel.goToPage(typed:),
            announce: viewModel.announceToVoiceOverAfterCurrentSpeech,
            onJump: onJump,
            onCancel: onCancel,
            focusRequests: focusRequests,
            submitsUnchanged: true
        )
    }
}

/// One labelled field below the status row, as Go to Percent and Go to
/// Time each are: its name shown before it for the eye and spoken as the
/// field's own label, the field starting at a value and taking the keyboard
/// as the panel opens, Jump (Return) and Cancel (Escape), and what is wrong
/// with a refused answer shown under the field and announced, so it can be
/// corrected where it was typed. Jump on the value the field started at
/// closes the panel as Cancel does, with nothing moved or said
/// (`JumpFieldOutcome.unchanged`), except in Go to Page (`submitsUnchanged`).
///
/// ## A plain field
/// Earlier panels layered auto-focus per field, character filtering, an
/// arrow-key monitor, and accessibility overrides on their fields, an
/// overridden value among them, and VoiceOver called the fields "text"
/// rather than "edit text" (stripped by commit 6206c738, May 4). The
/// stripped fields then had no name a Tab user heard: a filled field speaks
/// no placeholder, and their unit words were separate text (REV13). So the
/// field has a label and a hint of its own, as the audio editor's prompt
/// field has (`AudioEditorPromptSheet`), and nothing else: never an
/// overridden value, so VoiceOver reads it as the edit text it is, its
/// value whatever is typed. Validation runs once, on submit.
struct JumpFieldPanel: View {
    /// The accessibility identifier of everything in a panel, by which
    /// VoiceOver is known to be in it.
    nonisolated static let accessibilityID = "jump-panel"

    /// The field's name, shown before it and spoken as its label.
    let label: String
    /// What the field takes, spoken as its hint.
    let hint: String
    /// How wide the field is drawn.
    let fieldWidth: CGFloat
    /// The value the field starts at, read as the panel opens.
    let startingText: @MainActor () -> String
    /// Takes what was typed: jumps and returns nil, or returns why it will
    /// not do.
    let submit: @MainActor (String) -> String?
    /// Announces a refusal to VoiceOver, which hears it even while its
    /// cursor stays in the field.
    let announce: @MainActor (String) -> Void
    /// Closes the panel after a jump, and has what the jump says said; nil
    /// where there was nothing to jump in, as before the book has loaded.
    let onJump: (_ sentence: String?) -> Void
    /// Closes the panel with nothing done.
    let onCancel: () -> Void
    /// A count that, when it changes, puts the keyboard back in the field:
    /// Go to Page… pressed again while its panel is open (PG03). The other
    /// panels leave it at 0.
    var focusRequests = 0
    /// Whether Jump on the value the field started at is an answer to submit,
    /// as Go to Page's label is. The other panels round the place they start
    /// at, so there it moves nothing (`JumpFieldOutcome.unchanged`).
    var submitsUnchanged = false

    /// What is typed in the field.
    @State private var text: String = ""
    /// What the field held as the panel opened (`startingText`), which Jump
    /// takes as no change (`JumpFieldOutcome.unchanged`).
    @State private var openingText: String = ""
    /// Inline error message shown after a refused submit. Cleared on the
    /// next submit that jumps, or as soon as the user edits the field.
    /// Empty means no error.
    @State private var errorMessage: String = ""
    /// Drives the field's focus as the panel opens: a plain Bool
    /// `@FocusState` on the one field, so VoiceOver still classifies it as
    /// a text field.
    @FocusState private var inputFocused: Bool
    /// The focus-after-animation delay, cancellable so a quick dismiss
    /// doesn't focus a vanishing view.
    @State private var focusTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // The field's name, for the eye; VoiceOver hears it once,
                // as the field's own label.
                Text(label)
                    .secondaryCaption()
                    .accessibilityHidden(true)
                TextField(label, text: $text)
                    .frame(width: fieldWidth)
                    .focused($inputFocused)
                    .onSubmit(take)
                    // Clear a stale error as soon as the user starts
                    // editing: it refers to the previous submit.
                    .onChange(of: text) { _, _ in
                        if !errorMessage.isEmpty { errorMessage = "" }
                    }
                    .accessibilityLabel(label)
                    .accessibilityHint(hint)
                Button(JumpInputValidator.jumpTitle, action: take)
                    .keyboardShortcut(.defaultAction)
                Button(CommonWording.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
            }
            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .accessibilityLabel(JumpInputValidator.errorSpoken(errorMessage))
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.05))
        .accessibilityIdentifier(Self.accessibilityID)
        .keepsWindowKeys(KeyBinding.buttonKeys)
        // The keyboard is in the field from the start.
        .escapeInFieldsPressesCancel()
        .onAppear {
            openingText = startingText()
            text = openingText
            errorMessage = ""

            // Focus the field after the panel-appearance animation (about
            // 150 ms) settles; an earlier focus change is reverted as
            // SwiftUI finalises the layout.
            focusTask?.cancel()
            focusTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                inputFocused = true
            }
        }
        .onDisappear {
            focusTask?.cancel()
            focusTask = nil
        }
        // Another request for this panel while it is open: the keyboard
        // goes back into the field.
        .onChange(of: focusRequests) { _, _ in
            inputFocused = true
        }
    }

    /// Takes what the field holds (`JumpFieldOutcome.taking`): the value it
    /// opened with closes the panel as Cancel does, with nothing moved or
    /// said, unless `submitsUnchanged` makes it an answer; anything else goes
    /// to `submit`, which closes the panel once it jumps, or shows and
    /// announces why not, keeping the panel open.
    ///
    /// What the jump says, "Jumped to page 12.", goes to `onJump`: VoiceOver
    /// leaves the panel as it closes, and its landing would cut words off that
    /// were said already (B343).
    private func take() {
        var outcome = JumpFieldOutcome.unchanged
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            outcome = .taking(text, startedAt: openingText, submitsUnchanged: submitsUnchanged, submit: submit)
        }
        switch outcome {
        case .unchanged:
            errorMessage = ""
            onCancel()
        case .jumped:
            errorMessage = ""
            onJump(said.isEmpty ? nil : said.map(\.message).joined(separator: " "))
        case .refused(let problem):
            errorMessage = problem
            VoiceOverAnnouncer.afterFieldSelectsItsText { announce(problem) }
        }
    }
}
