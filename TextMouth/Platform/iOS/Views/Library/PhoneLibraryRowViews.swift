import SwiftUI

// The rows of the iPhone's Library list. Each takes only its row value, built
// by `PhoneLibraryRows`, and compares equal while the value does, so SwiftUI
// leaves a row alone until its words change: a row's label never changes
// under a listener while a book plays (the engineering review's F11). The
// closure a row runs its commands through is left out of the comparison: it
// acts on the list as it is when the command runs.
//
// Nothing here has run on iOS.

/// The Library's sections of rows. A SwiftUI `List` makes only the rows near
/// the screen when each row is one view, known by its `ForEach` (FU103): a
/// row that is a `switch`, or that carries its own `.id`, made every row
/// twice at each redraw. So each row is one stack around what `row` draws,
/// and the `ForEach` knows it by the identity VoiceOver's returns and the
/// rotors scroll to, `PhoneLibraryFocus.row`.
struct PhoneLibraryRowSections<Row: View>: View {
    /// The list's sections.
    let sections: [PhoneLibrarySection]
    /// The row typed to, drawn highlighted.
    let highlighted: PhoneRowID?
    /// Draws one row, and marks it for VoiceOver.
    @ViewBuilder let row: (PhoneRowValue) -> Row

    var body: some View {
        ForEach(sections) { section in
            Section {
                ForEach(section.rows, id: \.focusID) { value in
                    VStack(alignment: .leading, spacing: 0) { row(value) }
                        .listRowBackground(highlighted == value.id ? Color.accentColor.opacity(0.18) : nil)
                }
            } header: {
                if let header = section.header {
                    // Full contrast (`PhoneTextColor`); the heading's
                    // text style still scales.
                    Text(header)
                        .phoneSecondaryText()
                        .accessibilityAddTraits(.isHeader)
                }
            }
            // iOS 26's section index, for touch: the letter sections'.
            .sectionIndexLabel(section.indexLabel)
        }
    }
}

extension PhoneRowValue {
    /// What the row is known by in the list, and by VoiceOver's focus.
    var focusID: PhoneLibraryFocus { .row(id) }
}

/// A book's row: a button that opens the book, said in the Mac's words, with
/// its commands as named VoiceOver actions and as a context menu for touch.
struct PhoneBookRow: View, Equatable {
    /// The row's words and commands.
    let value: PhoneRowValue
    /// Nil outside Edit Mode. An unchecked book is distinct from an ordinary row.
    let selected: Bool?
    /// The first rotor action reports this count on request.
    let selectionCount: String?
    /// Opens the book or toggles its check.
    let open: () -> Void
    /// Runs one of the row's commands.
    let perform: (PhoneLibraryOffer.Action) -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                if let selected {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .accessibilityHidden(true)
                }
                if let symbol = value.formatSymbol {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                PhoneRowLines(title: value.title, detail: value.detail)
            }
        }
        // The Mac's label replaces the lines read together, title first.
        .accessibilityLabel(value.label)
        .accessibilityAddTraits(selected == true ? .isSelected : [])
        .accessibilityHint(BookRow.accessibilityHint(isEditMode: selected != nil, isEditSelected: selected == true))
        .phoneRowCommands(PhoneLibraryOffer.actions(on: value, editing: selected != nil, selectionCount: selectionCount),
                          on: value.id, perform: perform)
    }

    /// A change of mode or check must redraw the actions, trait and hint.
    nonisolated static func == (lhs: PhoneBookRow, rhs: PhoneBookRow) -> Bool {
        lhs.value == rhs.value && lhs.selected == rhs.selected && lhs.selectionCount == rhs.selectionCount
    }
}

/// A folder's row: a button that opens the folder, said in the Mac's words,
/// "Fiction, 12 books", with the folder's commands.
struct PhoneFolderRow: View, Equatable {
    /// The row's words and commands.
    let value: PhoneRowValue
    /// Edit Mode leaves information actions on this row.
    let editing: Bool
    /// Opens the folder.
    let open: () -> Void
    /// Runs one of the row's commands.
    let perform: (PhoneLibraryOffer.Action) -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                // For sight alone: the label says it's a folder by its count.
                Image(systemName: "folder")
                    .accessibilityHidden(true)
                PhoneRowLines(title: value.title, detail: value.detail)
            }
        }
        .accessibilityLabel(value.label)
        .accessibilityHint(FolderRow.accessibilityHint)
        .phoneRowCommands(PhoneLibraryOffer.actions(on: value, editing: editing), on: value.id, perform: perform)
    }

    /// Mode changes must refresh the rotor and menu too.
    nonisolated static func == (lhs: PhoneFolderRow, rhs: PhoneFolderRow) -> Bool {
        lhs.value == rhs.value && lhs.editing == rhs.editing
    }
}

/// A feed's row in the Feeds section (FR53): a button that opens the feed's
/// folder, said in the Mac's words, "The Tactile Atlas, Feed, 3 episodes, 1
/// downloaded, checked today at 3:05 PM", with the feed's commands.
struct PhoneFeedRow: View, Equatable {
    /// The row's words and commands.
    let value: PhoneRowValue
    /// Edit Mode leaves information actions on this row.
    let editing: Bool
    /// Opens the feed's folder.
    let open: () -> Void
    /// Runs one of the row's commands.
    let perform: (PhoneLibraryOffer.Action) -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                // For sight alone: the label says it's a feed by its note.
                Image(systemName: "dot.radiowaves.up.forward")
                    .accessibilityHidden(true)
                PhoneRowLines(title: value.title, detail: value.detail)
            }
        }
        .accessibilityLabel(value.label)
        .accessibilityHint(value.hint ?? FeedWording.feedRowHint)
        .phoneRowCommands(PhoneLibraryOffer.actions(on: value, editing: editing), on: value.id, perform: perform)
    }

    /// Mode changes must refresh the rotor and menu too.
    nonisolated static func == (lhs: PhoneFeedRow, rhs: PhoneFeedRow) -> Bool {
        lhs.value == rhs.value && lhs.editing == rhs.editing
    }
}

/// The row of a feed's item that is not downloaded (FR53): a button that
/// downloads it and opens it, said in the Mac's words, "Ep. 368, Not
/// Downloaded, July 17, 2026, 1 hour, 4 minutes", with the item's commands.
struct PhoneFeedItemRow: View, Equatable {
    /// The row's words and commands.
    let value: PhoneRowValue
    /// Edit Mode leaves information actions on this row.
    let editing: Bool
    /// Opens the item, downloading it first.
    let open: () -> Void
    /// Runs one of the row's commands.
    let perform: (PhoneLibraryOffer.Action) -> Void

    var body: some View {
        Button(action: open) {
            PhoneRowLines(title: value.title, detail: value.detail)
        }
        .accessibilityLabel(value.label)
        .accessibilityHint(value.hint ?? "")
        .phoneRowCommands(PhoneLibraryOffer.actions(on: value, editing: editing), on: value.id, perform: perform)
    }

    /// Mode changes must refresh the rotor and menu too.
    nonisolated static func == (lhs: PhoneFeedItemRow, rhs: PhoneFeedItemRow) -> Bool {
        lhs.value == rhs.value && lhs.editing == rhs.editing
    }
}

/// The one sentence a list shows where it has nothing: static text, read as
/// it is.
struct PhoneNoteRow: View {
    /// The sentence's row.
    let value: PhoneRowValue

    var body: some View {
        Text(value.title)
            .phonePrimaryText()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The Continue row (the spec, "The Continue row"): the Mac's Continue
/// button, which opens the book in reach, and beside it, for a sighted
/// helper, a Play button that VoiceOver passes over, since the magic tap does
/// the same.
struct PhoneContinueRowView: View, Equatable {
    /// The row's words.
    let value: PhoneContinueRow
    /// Opens the book's reader.
    let open: () -> Void
    /// Plays or pauses the book.
    let playPause: () -> Void

    var body: some View {
        HStack {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    // The system's label colors, not the button's tint (see
                    // `PhoneRowLines`).
                    Text(value.visibleTitle)
                        .font(.headline)
                        .phonePrimaryText()
                    if let time = value.timeText {
                        Text(time)
                            .font(.subheadline)
                            .phoneSecondaryText()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Two buttons in one row each need their own touch area.
            .buttonStyle(.borderless)
            .accessibilityLabel(value.label)
            .accessibilityHint(PhoneRowWording.continueHint)

            Button(action: playPause) {
                Image(systemName: value.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            // The Mac's Play button's words, for whatever reads it by name.
            .accessibilityLabel(PhoneAppWording.playButton(isPlaying: value.isPlaying))
            // Not in VoiceOver's order: the magic tap plays and pauses from
            // here (principle 9's named exception).
            .accessibilityHidden(true) // lint-ok: the spec's Continue row keeps Play out of VoiceOver's order
        }
    }

    /// Rows compare by their value alone.
    nonisolated static func == (lhs: PhoneContinueRowView, rhs: PhoneContinueRowView) -> Bool {
        lhs.value == rhs.value
    }
}

/// A row's two visible lines: the title, then the detail, at Dynamic Type
/// sizes. VoiceOver reads the row's own label instead.
private struct PhoneRowLines: View {
    /// The first line.
    let title: String
    /// The second line, or nil.
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The system's label colors, named as colors: inside a Button the
            // hierarchical `.primary`/`.secondary` styles are taken from the
            // button's tint, which drew the second line in light blue and
            // failed Apple's contrast audit.
            Text(title)
                .font(.headline)
                .phonePrimaryText()
            if let detail, !detail.isEmpty {
                // Full contrast too (`PhoneTextColor`): the audit found the
                // secondary color "nearly" enough, not enough. The title stays
                // distinct by its semibold headline font against this
                // regular, smaller one.
                Text(detail)
                    .font(.subheadline)
                    .fontWeight(.regular)
                    .phoneSecondaryText()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Gives a row `commands` twice over: as named VoiceOver actions, on the
    /// Actions rotor, and as a context menu for touch, in the same order
    /// under the same names (the spec, "Lists"). Apple's criteria ask for the
    /// context menu's commands as custom actions too, and a context menu
    /// alone is a touch and hold. Both name the key that runs a command on
    /// `row` while a hardware keyboard is connected (FR22).
    func phoneRowCommands(
        _ commands: [PhoneLibraryOffer.Command],
        on row: PhoneRowID,
        perform: @escaping (PhoneLibraryOffer.Action) -> Void
    ) -> some View {
        modifier(PhoneRowCommands(commands: commands, row: row, perform: perform))
    }
}

/// A row's commands as its VoiceOver actions and its context menu
/// (`View.phoneRowCommands(_:on:perform:)`), each named with the screen's
/// keys, read here so the names follow a changed key though the row compares
/// equal and is not drawn again.
private struct PhoneRowCommands: ViewModifier {
    /// The commands, in the order offered.
    let commands: [PhoneLibraryOffer.Command]
    /// The row they act on.
    let row: PhoneRowID
    /// Runs one of them.
    let perform: (PhoneLibraryOffer.Action) -> Void
    /// The Library's keys, none without a keyboard.
    @Environment(\.shortcutKeys) private var keys

    func body(content: Content) -> some View {
        content
            .accessibilityActions {
                ForEach(commands) { command in
                    Button(keys.title(command.title, naming: shortcut(of: command))) { perform(command.action) }
                }
            }
            .contextMenu {
                ForEach(commands) { command in
                    PhoneMenuItem(command.title, shortcut: shortcut(of: command), role: command.isDestructive ? .destructive : nil) {
                        perform(command.action.inMenu)
                    }
                }
            }
    }

    /// The action whose key runs `command` on this row, or nil.
    private func shortcut(of command: PhoneLibraryOffer.Command) -> ShortcutAction? {
        PhoneShortcuts.shortcut(
            for: command.action, on: row, in: keys, feedInFolder: { LibraryFeedFolders.shared.feedID(inFolder: $0) }
        )
    }
}
