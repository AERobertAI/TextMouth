import SwiftUI

extension PhoneLibraryView {
    /// This button never moves. Its label counts checked books even when
    /// the search keyboard obscures the bottom toolbar.
    func editButton(_ bar: PhoneLibraryEdit?) -> some View {
        let editing = bar != nil
        return Button {
            searchFieldFocused = false
            rows.toggleEditing()
        } label: {
            Label(editing ? LibraryListWording.done : LibraryListWording.edit,
                  systemImage: editing ? "checkmark.circle.fill" : "checkmark.circle")
        }
        .accessibilityLabel(bar?.counted(LibraryListWording.exitEditMode) ?? LibraryListWording.enterEditMode)
        .accessibilityHint(editing ? "" : LibraryListWording.entersEditMode)
    }

    /// Replace the ordinary bar with four system icons. No overlay covers
    /// a row and a four-finger tap near the bottom reaches Book Actions.
    @ViewBuilder
    func editButtons(_ bar: PhoneLibraryEdit) -> some View {
        Button {
            rows.selectAll(bar)
        } label: {
            Label(bar.deselects ? LibrarySubviewWording.deselectAll : LibrarySubviewWording.selectAll,
                  systemImage: bar.deselects ? "square" : "checkmark.square")
        }
        .accessibilityLabel(bar.selectAllLabel)
        .disabled(bar.listedBooks.isEmpty)
        sortButton
        Button {
            moveSelection(bar)
        } label: {
            Label(PhoneFolderVocabulary.move, systemImage: "folder")
        }
        .accessibilityLabel(bar.moveLabel)
        .accessibilityHint(bar.moveHint)
        .accessibilityFocused($focus, equals: .moveSelection)
        .accessibilityIdentifier(PhoneLibraryFocus.moveSelection.barIdentifier)
        .disabled(bar.selected.isEmpty)

        Menu {
            ForEach(bar.readingList) { command in
                PhoneMenuItem(ReadingListWording.editBarLabel(command.kind, count: command.books.count), shortcut: command.shortcut) {
                    changeReadingList(command)
                }
                .accessibilityHint(ReadingListWording.editBarHint(command.kind))
                .disabled(command.books.isEmpty)
            }
            if let title = bar.exportTitle {
                Button(title) {
                    switch rows.checkedFiles(bar.selected) {
                    case .success(let books): open(.exportSelection(books), from: .bookActions)
                    case .failure(let refusal): PhoneLibraryEdit.announceResult(refusal.message)
                    }
                }
            }
            if SyncCenter.shared.status.isOn {
                let commands = library.cloudCommands.syncedSelectionCommands(for: bar.selected, in: library)
                if !commands.isEmpty {
                    Divider()
                    ForEach(commands) { command in
                        Button(command.title) { performSelectionCommand(command, for: bar.selected) }
                    }
                }
            }
            Divider()
            let mixed = PhoneLibraryRemoval.mixedTitle(for: bar.selected)
            PhoneMenuItem(mixed ?? bar.removal.menuTitle, spoken: mixed ?? bar.removal.accessibilityLabel,
                          shortcut: .removeFromLibrary, role: .destructive) {
                withCheckedFiles(bar, moving: false) { books in
                    askToRemove(books)
                }
            }
            .disabled(bar.selected.isEmpty)
        } label: {
            Label(PhoneReaderWording.bookActions, systemImage: "ellipsis.circle")
        }
        .accessibilityLabel(bar.counted(PhoneReaderWording.bookActions))
        .accessibilityFocused($focus, equals: .bookActions)
        .accessibilityIdentifier(PhoneLibraryFocus.bookActions.barIdentifier)
    }

    /// Refuse a stale or unavailable selection before showing a sheet.
    /// The same check runs on confirmation, when it matters most.
    func moveSelection(_ bar: PhoneLibraryEdit) {
        withCheckedFiles(bar, moving: true) { books in
            let move = PhoneFolderSheetModel(
                task: .moveBooks(books), library: library, operations: rows.checkingMoves(.calling(library, announceMove: false)),
                ownerSaysAfterClosing: { sayAfterSheet = $0 }
            )
            open(.moveSelection(move), from: .moveSelection)
        }
    }

    /// Validate files again immediately before a batch operation.
    func withCheckedFiles(_ bar: PhoneLibraryEdit, moving: Bool, perform: ([Book]) -> Void) {
        switch rows.checkedFiles(bar.selected, moving: moving) {
        case .failure(let refusal):
            PhoneLibraryEdit.announceResult(refusal.message, from: nil)
        case .success(let books):
            perform(books)
        }
    }

    /// One shared call changes membership, starts any requested downloads
    /// and says what changed. Never replay a menu after membership changed.
    func changeReadingList(_ command: ReadingListCommand) {
        let performed = rows.changeReadingList(command) { current in
            switch current.kind {
            case .add:
                library.addToReadingList(current.books, announcingFrom: nil, announce: PhoneLibraryEdit.announceResult)
            case .remove:
                library.removeFromReadingList(current.books, announcingFrom: nil, announce: PhoneLibraryEdit.announceResult)
            }
        }
        if !performed { PhoneLibraryEdit.announceResult(PhoneLibraryEditWording.changed, from: nil) }
    }

    /// One report per answer. The library's error alert reads the whole
    /// report on partial failure. On success let the question close first.
    func removeSelection(_ request: PhoneLibraryRemoval) {
        library.whenReadyForRemoval(of: request.books, checking: {
            if rows.stillAsks(request, syncIsOn: SyncCenter.shared.maySendRemovals(from: library)),
               request.sharing?.stillHolds(for: request.books, in: library) != false { return true }
            library.presentAlert(PhoneLibraryEditWording.changed)
            return false
        }) {
            let outcome = rows.removeConfirmed(
                request, syncIsOn: SyncCenter.shared.maySendRemovals(from: library),
                remove: { library.removeBooksAndDeleteReturningOutcome($0) }
            )
            switch outcome {
            case .failure: library.presentFailure(of: outcome)
            case .success(let report):
                if let report { PhoneLibraryEdit.announceResult(report, from: nil) }
            }
        }
    }
}
