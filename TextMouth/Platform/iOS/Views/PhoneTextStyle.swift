import SwiftUI
import TextMouthBase

/// The colors of the phone's words, in one place.
///
/// The iPhone interface spec (`IOS-INTERFACE-SPEC-2026-11-07.md`) has no
/// section on contrast. Its words on text sizes are "The layout" of the
/// reader ("At large text sizes, the grid becomes one column and the screen
/// scrolls") and "A book's row" ("What's visible"). Full contrast is a
/// decision outside the spec: question 2 of section 6 in
/// `humanQuestions/2026-11-08.md`, which the user has not answered.
///
/// Apple's accessibility audit finds iOS's secondary gray only "nearly"
/// enough contrast, and the tint a button draws its words in no better, so
/// the phone draws every word in the primary label color and tells the kinds
/// apart by font, weight, and position instead. The Library first did so for
/// its rows (`PhoneRowLines`). Every secondary word on the phone takes its
/// color from `secondary` here, so that if the user chooses the system's
/// gray after all, one line gives it back.
enum PhoneTextColor {
    /// Captions, details, values, and section headings: the words a design
    /// would draw in gray. To undo full contrast, make this `Color.secondary`.
    static let secondary = Color.primary

    /// The words of a button or of a row that is one, which iOS would draw in
    /// the tint. Kept apart from `secondary` because a tint fails the audit
    /// on its own account, whatever is decided about gray.
    static let primary = Color.primary

    /// Words that do nothing now (a dimmed button or row). iOS dims them, and
    /// a color named outright would hide that, so they keep the system's
    /// gray, which Apple's contrast check does not hold a disabled control to.
    /// **Unverified:** that the audit lets a disabled control's text pass.
    static let disabled = Color.secondary
}

/// Draws its words in `color` while the control is enabled, and in
/// `PhoneTextColor.disabled` while it is not, so that a color named outright
/// never hides that a row or button is dimmed.
private struct PhoneTextColored: ViewModifier {
    /// The color while enabled.
    let color: Color
    /// Whether the control the words are in is enabled.
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.foregroundStyle(isEnabled ? color : PhoneTextColor.disabled)
    }
}

/// Keep the two layout operations in one body. Otherwise every enclosing form,
/// list and sheet repeats both their types for each kind of wrapped label.
private struct PhoneWholeWords: ViewModifier {
    /// Leave the width to the row and take the full height of the spaced lines.
    func body(content: Content) -> some View {
        content.lineSpacing(1).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Draws secondary words (a caption, a detail, a value, a section
    /// heading) in `PhoneTextColor.secondary`. Named as a color, not as a
    /// hierarchical style: inside a button the hierarchical styles take the
    /// button's tint.
    func phoneSecondaryText() -> some View {
        modifier(PhoneTextColored(color: PhoneTextColor.secondary))
    }

    /// Draws the words of a button in `PhoneTextColor.primary`.
    func phonePrimaryText() -> some View {
        modifier(PhoneTextColored(color: PhoneTextColor.primary))
    }

    /// Gives words the height they need at any text size, and a little more, wrapped to as many lines as they need, never cut.
    /// At the largest size the sleep timer label's frame was 249.33 points for words measuring 249.25: an exact fit, which the
    /// accessibility audit read as clipped in some runs (trains 1123-0905, 1124-0007, 1124-0044) and not in others, and the
    /// Braille caption's was the same in train 1124-1128 and in the full suite of 0a5d1405b. Each line's extra point of spacing
    /// leaves the frame a few points taller than the words, so no rounding can cut them. Every row of the phone's Settings
    /// whose words wrap takes it (`PhoneReadableCaption`, the switch labels).
    func phoneWholeWords() -> some View {
        modifier(PhoneWholeWords())
    }
}

/// Words in the small type of the Mac's captions, with the height they need (`phoneWholeWords`): the caption of a row, which
/// VoiceOver and braille read where it stands when it is not a control's hint. A view of its own so a test hosts the real one.
struct PhoneReadableCaption: View {
    /// The accessibility identifier every caption carries, which VoiceOver never says: it tells the interface tests which
    /// texts are drawn in the caption font, so that `TextMouthUITestCase.measuredTextReason` measures a caption's words in
    /// that font and every other text in the body's, the larger. The UI tests spell the same words (`captionIdentifier`).
    static let accessibilityIdentifier = "phoneCaption"

    /// The caption's words.
    let words: String

    init(_ words: String) {
        self.words = words
    }

    var body: some View {
        Text(words)
            .font(.caption)
            .phoneSecondaryText()
            .phoneWholeWords()
            .accessibilityIdentifier(Self.accessibilityIdentifier)
    }
}

/// A button whose plain words are drawn in `PhoneTextColor.primary`, in place
/// of `Button(title, action:)`, which draws them in the tint. VoiceOver reads
/// the same label.
struct PhoneActionButton: View {
    /// The button's words.
    let title: String
    /// The button's role, if it has one.
    var role: ButtonRole?
    /// What pressing it does.
    let action: @MainActor () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title).phonePrimaryText()
        }
    }
}

/// The words of a menu that is a row of a list, as wide as the row.
///
/// A menu takes presses on its words alone. VoiceOver presses the middle of the row, which short words don't reach: under it
/// the menu of "Folders" never opened (run 50652592310).
struct PhoneMenuRowLabel: View {
    /// What the row is about.
    let title: String
    /// A second line, if the row has one.
    var detail: String?

    var body: some View {
        VStack(alignment: .leading) {
            Text(title).phonePrimaryText()
            if let detail { Text(detail).phoneSecondaryText() }
        }
        .phoneWholeWords()
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A row of a list or form that shows a name and its value, in place of
/// `LabeledContent(name, value:)`, whose value iOS draws in gray: the name
/// takes `PhoneTextColor.primary` (it is a button's label in a choice row),
/// and the value `PhoneTextColor.secondary`. At the accessibility text sizes
/// the value goes under the name.
struct PhoneValueRow: View {
    /// The row's name.
    let name: String
    /// The row's value.
    let value: String

    /// Whether the text size is one of the accessibility sizes.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            // Side by side, the name was broken in the middle of a word
            // ("dura-tion") beside its value at the largest size (the
            // simulator's screenshot): one above the other, each takes the
            // whole width.
            VStack(alignment: .leading, spacing: 4) {
                Text(name).phonePrimaryText()
                Text(value).phoneSecondaryText()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LabeledContent {
                Text(value).phoneSecondaryText()
            } label: {
                Text(name).phonePrimaryText()
            }
        }
    }

    /// The caller owns the list and return focus, so it can present the sheet above a scrolling list.
    /// Settings can give VoiceOver a fuller label than the name shown in the row.
    func choiceButton(label: String? = nil, hint: String, isDisabled: Bool, open: @escaping () -> Void) -> some View {
        Button(action: open) { self }
            .disabled(isDisabled)
            .accessibilityLabel(label ?? name)
            .accessibilityValue(value)
            .accessibilityHint(hint)
    }

    /// The row read as one element, "Address, https://…". Where the value is said otherwise than it is shown (a
    /// duration), `spokenValue` stands for it.
    func readAsOneElement(spokenValue: String? = nil) -> some View {
        accessibilityElement(children: .combine)
            .accessibilityLabel(SentenceWording.commaJoined([name, spokenValue ?? value]))
    }
}
