import SwiftUI

// MARK: - One Row

/// One re-read row: a button showing the row's name and the choice the book
/// is read with now, which VoiceOver reads as one element, the name as its
/// label and the choice as its value. Pressing it opens the row's choices in
/// the iPhone's list (`PhoneChoiceSheet`), the current one selected. Choosing
/// another closes the list, returns VoiceOver's focus to the row, and then
/// asks first, in the alert both apps show (`rereadConfirmation(of:)`); the
/// row is dimmed while its model takes no choice, as while the book is read
/// again.
struct PhoneBookRereadRow<Model: BookRereadChoosing>: View {
    /// What the row lists, the choice, and the re-read.
    @ObservedObject var model: Model
    /// Which of the sheet's rows this is, for VoiceOver's focus.
    let row: BookInfoRereadModel.Row
    /// The row's name, which VoiceOver speaks as its label.
    let label: String
    /// The row's hint, which VoiceOver speaks after its value.
    let hint: String
    /// The focus of the sheet's re-read rows, which this row returns to itself.
    let focusedRow: AccessibilityFocusState<BookInfoRereadModel.Row?>.Binding
    /// The row's choices, in groups, made when its list opens.
    let choices: @MainActor () -> [PhoneChoiceGroup<Model.Item>]

    /// Whether the list of choices is open.
    @State private var isChoosing = false
    /// The item chosen in the list, kept until the list has closed.
    @State private var chosen: Model.Item?

    /// Omit the hint while the row is dimmed, since it describes an action that is unavailable.
    var body: some View {
        let isEnabled = model.isEnabled
        PhoneValueRow(name: label, value: model.name(of: model.selection))
            .choiceButton(hint: isEnabled ? hint : "", isDisabled: !isEnabled) { isChoosing = true }
            .accessibilityFocused(focusedRow, equals: row)
            .sheet(isPresented: $isChoosing, onDismiss: choicesClosed) {
                PhoneChoiceSheet(title: label, groups: choices(), selected: model.selection) { chosen = $0 }
            }
            .rereadConfirmation(of: model)
    }

    /// The list of choices has closed. VoiceOver's focus returns to the row,
    /// as after every sheet of the iPhone app; then, once it has landed, the
    /// choice made, if any, goes to the model, which asks about another
    /// reading first, says why a book can't be read again now, or, for the
    /// choice already selected, changes nothing. The alert is asked for only
    /// after the list has gone, since a sheet that is still closing shows
    /// none.
    private func choicesClosed() {
        let item = chosen
        chosen = nil
        PhoneListFocus.focus(row, state: focusedRow)
        guard let item else { return }
        Task { @MainActor in
            try? await Task.sleep(for: PhoneBookRereadChoices.waitAfterListCloses)
            await model.choose(item)
        }
    }
}
