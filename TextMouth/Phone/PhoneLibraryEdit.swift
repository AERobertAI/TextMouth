import Foundation

/// One rendering of the Mac's edit bar over an iPhone list. Keep the books
/// in screen order, including when a reading list or a feed sets that order.
struct PhoneLibraryEdit {
    let listed: [UUID]
    let selected: [Book]
    let readingList: [ReadingListCommand]

    /// Both apps use the same selection and reading list rules. The phone
    /// has checks only, with no separate native List selection.
    init(books: [Book], checked: Set<UUID>, inList: Set<UUID>, atReadingList: Bool) {
        listed = books.map(\.id)
        selected = LibrarySelectionPolicy.selected(in: books, native: [], edit: checked)
        readingList = ReadingListCommand.editBarCommands(for: selected, inList: inList, atReadingList: atReadingList)
    }

    /// The value of Book Actions, reachable even at the end of a long list.
    var count: String {
        EditModeBar.accessibilityLabel(selectedCount: selected.count, totalCount: listed.count)
    }

    /// Select All becomes Deselect All only on a nonempty, fully checked list.
    var deselects: Bool {
        EditModeBar.offersDeselectAll(selectedCount: selected.count, totalCount: listed.count)
    }

    /// The name of the selection button, including the count where it applies.
    var selectAllLabel: String {
        EditModeBar.selectAllLabel(selectedCount: selected.count, totalCount: listed.count)
    }
}

extension PhoneLibraryRows {
    /// Toggle the toolbar's Edit button, or enter from a listed book's Select.
    func toggleEditing(selecting id: UUID? = nil) {
        if let id {
            guard contains(.book(id)) else { return }
            editSelection = [id]
        } else {
            editSelection = editSelection == nil ? [] : nil
        }
    }

    /// Whether Edit Mode took the activation, leaving ordinary taps to Open.
    /// Keep the same row identity and let its selected trait say the change.
    func toggleCheck(_ id: UUID) -> Bool {
        guard let editSelection else { return false }
        if contains(.book(id)) {
            self.editSelection = LibrarySelectionPolicy.toggled(editSelection, id: id)
        }
        return true
    }

    /// Check only books the button named, even if sync just added a row.
    func selectAll(_ bar: PhoneLibraryEdit) {
        guard editSelection != nil else { return }
        editSelection = bar.deselects ? [] : Set(bar.listed).intersection(listedBookIDs)
    }

    /// Done, a scrub, leaving this screen and backgrounding all discard the
    /// checks. Return whether a scrub was consumed before search or Back.
    @discardableResult
    func endEditing() -> Bool {
        guard editSelection != nil else { return false }
        editSelection = nil
        return true
    }
}
