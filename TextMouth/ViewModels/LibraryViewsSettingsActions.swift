import Foundation

// MARK: - The Commands of One View

/// A command of the Library tab for one view (design section 7). A row's
/// VoiceOver actions, the list's context menu, and the buttons under the
/// list all ask `available(for:in:sortDiffers:)`, so the three never offer
/// different commands.
enum LibraryViewsSettingsCommand: Hashable {
    /// Opens the editor on a filter view.
    case edit
    /// Moves the view one place up the list.
    case moveUp
    /// Moves the view one place down the list.
    case moveDown
    /// Gives the view a visibility.
    case show(LibraryViewVisibility)
    /// Makes a custom copy of a filter view.
    case duplicate
    /// Deletes a custom view, asking first.
    case delete
    /// Gives a built-in filter view back its own name, filter, and sort,
    /// asking first.
    case restoreDefault

    /// The commands that apply to `view` in `list` now, in the order the
    /// menu offers them: Edit… for a filter view, the moves it can make, the
    /// visibilities it does not
    /// have (none for Folders, which is always offered), Duplicate for a
    /// filter view, Delete… for a custom one, and Restore Default… for a
    /// built-in filter view that differs from TextMouth's own, or whose sort
    /// shown is not its shipped one (`sortDiffers`). Duplicate is left out
    /// while the list has no room (`LibraryViewDefinitionList.canAdd`).
    static func available(
        for view: LibraryViewDefinition,
        in list: LibraryViewDefinitionList,
        sortDiffers: Bool
    ) -> [LibraryViewsSettingsCommand] {
        var commands: [LibraryViewsSettingsCommand] = []
        if view.kind == .filter {
            commands.append(.edit)
        }
        if let place = list.place(of: view.id) {
            if place.number > 1 { commands.append(.moveUp) }
            if place.number < place.count { commands.append(.moveDown) }
        }
        if view.id != .category(.folders) {
            commands += LibraryViewVisibility.allCases.filter { $0 != view.visibility }.map { LibraryViewsSettingsCommand.show($0) }
        }
        if view.kind == .filter, list.canAdd {
            commands.append(.duplicate)
        }
        if !view.isBuiltIn {
            commands.append(.delete)
        }
        if canRestore(view, sortDiffers: sortDiffers) {
            commands.append(.restoreDefault)
        }
        return commands
    }

    /// Whether Restore Default applies to `view`: a built-in filter view
    /// that differs from TextMouth's own, or shows a sort other than its
    /// shipped one (review of October 31, 2026, finding 9).
    static func canRestore(_ view: LibraryViewDefinition, sortDiffers: Bool) -> Bool {
        view.isBuiltIn && view.kind == .filter && (view.differsFromShipped || sortDiffers)
    }

    /// The command's name, as a VoiceOver action and a menu item.
    var title: String {
        switch self {
        case .edit: return LibraryViewEditorWording.editButton
        case .moveUp: return LibraryViewsSettingsWording.moveUpAction
        case .moveDown: return LibraryViewsSettingsWording.moveDownAction
        case .show(let visibility): return LibraryViewsSettingsWording.showAction(visibility)
        case .duplicate: return LibraryViewsSettingsWording.duplicateAction
        case .delete: return LibraryViewsSettingsWording.deleteAction
        case .restoreDefault: return LibraryViewsSettingsWording.restoreAction
        }
    }
}

// MARK: - What the Commands Do

/// What the Library tab's commands do to the views and to their sorts: the
/// views through the store, the sorts in the library's index, where every
/// view's sort is saved (design section 8). Each returns what VoiceOver
/// says after it, or nil when nothing changed. The tab calls these; the
/// tests call them with a store and a library of their own.
@MainActor
struct LibraryViewsSettingsActions {
    /// The views.
    let store: LibraryViewDefinitionStore
    /// The library, whose index keeps the views' sorts.
    let library: LibraryViewModel

    /// A row can finish at once, need an editor or need confirmation.
    /// Both interfaces use this decision before they show any question.
    enum Result {
        case edit(LibraryViewEditorModel)
        case askToDelete(LibraryViewDefinition)
        case askToRestore(LibraryViewDefinition)
        case report(String, selection: LibraryViewID)
    }

    /// Look the row up again when a menu or rotor action fires. An old
    /// menu cannot move the last row down or offer a now unavailable edit.
    func perform(_ command: LibraryViewsSettingsCommand, on id: LibraryViewID) -> Result? {
        guard let view = store.list.view(id), commands(for: view).contains(command) else { return nil }
        switch command {
        case .edit:
            return .edit(LibraryViewEditorModel(editing: view, sort: shownSortSetting(of: view)))
        case .moveUp, .moveDown:
            return move(view, by: command == .moveUp ? -1 : 1).map { .report($0, selection: id) }
        case .show(let visibility):
            return setVisibilitySaying(visibility, of: view).map { .report($0, selection: id) }
        case .duplicate:
            return duplicate(view).map { .report($0.announcement, selection: $0.id) }
        case .delete:
            return .askToDelete(view)
        case .restoreDefault:
            if let shipped = LibraryViewDefinition.shipped(id), store.list.isNameTaken(shipped.name, except: id) {
                return .report(LibraryViewsSettingsWording.restoreNameTaken(name: shipped.name), selection: id)
            }
            return .askToRestore(view)
        }
    }

    /// Whether `view` shows a sort other than the one TextMouth ships for
    /// it, by field and direction, which Restore Default gives back: so
    /// Unopened showing the sort carried over from No Folder differs too
    /// (review of October 31, 2026, finding 9).
    func sortDiffers(for view: LibraryViewDefinition) -> Bool {
        let shown = shownSortSetting(of: view)
        let shipped = view.defaultSortSetting.normalized
        return shown.sortField != shipped.sortField || shown.sortAscending != shipped.sortAscending
    }

    /// The sort `view` shows, as the Library window restores it, by the one
    /// function every window and list loads a sort with
    /// (`LibraryViewModel.sortState(at:)`), with its rules, such as
    /// Unopened's sort carried over from No Folder.
    func shownSortSetting(of view: LibraryViewDefinition) -> FolderSortSetting {
        library.sortState(at: LibraryLocation(view: view, folderPath: "")).setting
    }

    /// Copies and stale-action checks need the stored sort, including any
    /// newer field that this version can only display as Title.
    func storedSort(of view: LibraryViewDefinition) -> FolderSortSetting {
        library.library.sortSetting(at: LibraryLocation(view: view, folderPath: ""))
    }

    /// The commands that apply to `view` now.
    func commands(for view: LibraryViewDefinition) -> [LibraryViewsSettingsCommand] {
        LibraryViewsSettingsCommand.available(for: view, in: store.list, sortDiffers: sortDiffers(for: view))
    }

    /// Moves `view` one place up (-1) or down (+1), returning its new place
    /// to announce, "Reading List, 4 of 6".
    func move(_ view: LibraryViewDefinition, by offset: Int) -> String? {
        guard store.update({ $0.move(view.id, by: offset) }), let place = store.list.place(of: view.id) else { return nil }
        return LibraryViewsSettingsWording.placeAnnouncement(name: view.name, number: place.number, count: place.count)
    }

    /// Gives `view` `visibility`. Returns whether it changed; the pop-up
    /// says its new value itself.
    @discardableResult
    func setVisibility(_ visibility: LibraryViewVisibility, of view: LibraryViewDefinition) -> Bool {
        store.update { $0.setVisibility(visibility, of: view.id) }
    }

    /// Gives `view` `visibility` from a row's action or the context menu,
    /// which say nothing themselves: returns what to announce, "Feeds,
    /// hidden", or nil when nothing changed (review of October 31, 2026,
    /// finding 12).
    func setVisibilitySaying(_ visibility: LibraryViewVisibility, of view: LibraryViewDefinition) -> String? {
        guard setVisibility(visibility, of: view) else { return nil }
        return LibraryViewsSettingsWording.visibilityChanged(name: view.name, to: visibility)
    }

    /// Makes a custom copy of the filter view `view` right after it, always
    /// offered, with its filter and the sort it shows saved under the copy's
    /// key. Returns the copy's identity, to select it, and what to announce.
    func duplicate(_ view: LibraryViewDefinition) -> (id: LibraryViewID, announcement: String)? {
        guard view.kind == .filter, let filter = view.filter, store.list.canAdd else { return nil }
        let copy = LibraryViewDefinition(
            id: .custom(UUID()),
            name: store.list.copyName(for: view.name),
            visibility: .always,
            filter: filter
        )
        guard store.update({ $0.add(copy, after: view.id) }) else { return nil }
        if let key = copy.sortSettingsKey {
            library.setFolderSortSetting(storedSort(of: view), for: key)
        }
        guard let place = store.list.place(of: copy.id) else { return nil }
        return (copy.id, LibraryViewsSettingsWording.duplicated(name: copy.name, number: place.number, count: place.count))
    }

    /// Deletes the custom view `view` and the sort saved for it. Returns the
    /// view to select next, the one after it or else the one before, and
    /// what to announce.
    func delete(_ view: LibraryViewDefinition) -> (nextSelection: LibraryViewID?, announcement: String)? {
        let before = store.list.views
        guard let index = before.firstIndex(where: { $0.id == view.id }),
              store.update({ $0.delete(view.id) }) else {
            return nil
        }
        if let key = view.sortSettingsKey {
            library.removeSortSetting(for: key)
        }
        let after = store.list.views
        guard let next = after.indices.contains(index) ? Optional(after[index]) : after.last,
              let place = store.list.place(of: next.id) else {
            return (nil, LibraryViewsSettingsWording.deleted(name: view.name))
        }
        // The view now selected, which the controls under the list act on,
        // and its place (review of October 31, 2026, finding 13).
        return (next.id, LibraryViewsSettingsWording.deleted(
            name: view.name,
            selected: next.name,
            number: place.number,
            count: place.count
        ))
    }

    /// What Save in the editor did: found a problem, which the sheet shows
    /// and VoiceOver says, keeping it open; or saved the view, to select it,
    /// and what to say once the sheet has closed.
    enum SaveOutcome: Equatable {
        /// The draft has this problem; nothing was saved.
        case problem(String)
        /// The view was saved.
        case saved(id: LibraryViewID, announcement: String)
    }

    /// What the view editor's count says of `model`'s draft now, derived
    /// afresh, never through the list cache, so editing never evicts a
    /// Library window's lists, and ranked by the draft's own sort, so a limit
    /// chosen by First in the Sort counts what Save will show (review of
    /// October 31, 2026, finding 8).
    func countSentence(for model: LibraryViewEditorModel) -> String {
        let view = model.definition()
        let location = LibraryLocation(view: view, folderPath: "")
        let sort = LibrarySortState(restoring: model.sortSetting(from: shownSortSetting(of: view)))
        let rows = library.books(listedAt: location, context: library.filterContext(for: location), sortedBy: sort)
        let feeds = LibraryFeedsSectionRows.feeds(at: location, center: library.feeds).count
        return LibraryViewEditorWording.count(of: rows, feeds: feeds)
    }

    /// Saves the editor's draft (design section 7): when it has a problem,
    /// says which; otherwise adds the view at the end, or puts it in its
    /// place, and saves its sort under its key when the draft's differs
    /// from the sort the view shows.
    func save(_ model: LibraryViewEditorModel) -> SaveOutcome {
        if let problem = model.firstProblem(in: store.list) {
            return .problem(problem)
        }
        let view = model.definition()
        let isNew = model.original == nil
        let shown = shownSortSetting(of: view)
        store.update { list -> Bool in
            isNew ? list.add(view, after: nil) : list.replace(view)
        }
        let chosen = model.sortSetting(from: shown)
        if chosen != shown, let key = view.sortSettingsKey {
            library.setFolderSortSetting(storedSort(of: view).updatingSort(to: chosen), for: key)
        }
        guard isNew, let place = store.list.place(of: view.id) else {
            return .saved(id: view.id, announcement: LibraryViewEditorWording.saved(view.name))
        }
        return .saved(id: view.id, announcement: LibraryViewEditorWording.added(view.name, number: place.number, count: place.count))
    }

    /// Gives the built-in filter view `view` back its own name, filter, and
    /// sort. Returns what to announce: the view by its restored name, or,
    /// changing nothing, that another view has its shipped name (review of
    /// October 31, 2026, finding 5). Unopened's shipped sort is written
    /// under its key, so a sort chosen for the former No Folder cannot come
    /// back in its place (finding 9); any other view's saved sort is
    /// removed, which shows its shipped one.
    func restoreDefault(_ view: LibraryViewDefinition) -> OperationOutcome? {
        guard LibraryViewsSettingsCommand.canRestore(view, sortDiffers: sortDiffers(for: view)),
              let shipped = LibraryViewDefinition.shipped(view.id) else {
            return nil
        }
        if store.list.isNameTaken(shipped.name, except: view.id) {
            // Another view may have taken the name while the question
            // was open. This refusal must outlive the window.
            return .failure(LibraryViewsSettingsWording.restoreNameTaken(name: shipped.name))
        }
        store.update { $0.restoreDefault(view.id) }
        if let key = view.sortSettingsKey {
            if view.id == .category(.unopened) {
                library.setFolderSortSetting(view.defaultSortSetting, for: key)
            } else {
                library.removeSortSetting(for: key)
            }
        }
        let name = store.list.view(view.id)?.name ?? view.name
        return .success(LibraryViewsSettingsWording.restored(name: name))
    }
}
