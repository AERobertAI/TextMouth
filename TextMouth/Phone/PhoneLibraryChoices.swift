import Foundation

/// What the iPhone Library's two choice sheets offer, Library view and Sort,
/// and what choosing does (the iPhone interface spec, "The Library's top",
/// items 4 and 10). The sheet itself is `PhoneChoiceSheet`; this decides its
/// rows, which is current, and the words, all of them the Mac's.
@MainActor
enum PhoneLibraryChoices {
    // MARK: - Library View

    /// The views the Library view sheet offers a screen showing `current`:
    /// exactly what the Mac's View pop-up offers, Feeds, and any view that
    /// lists feeds, among them once there is a feed to list (FR53).
    static func views(
        in library: LibraryViewModel,
        list: LibraryViewDefinitionList,
        current: LibraryViewID?,
        center: FeedCenter
    ) -> [PhoneChoice<LibraryViewID>] {
        library.offeredViews(in: list, current: current, center: center)
            .map { PhoneChoice(id: $0.id, label: $0.name) }
    }

    /// An old choice cannot reveal a view hidden while the sheet was up,
    /// nor silently switch to a new definition that reused its identifier.
    static func resolve(
        _ id: LibraryViewID, offeredIn before: LibraryViewDefinitionList,
        now list: LibraryViewDefinitionList, current: LibraryViewID, library: LibraryViewModel
    ) -> LibraryViewDefinition? {
        guard let original = before.view(id), list.view(id) == original else { return nil }
        return library.offeredViews(in: list, current: current, center: library.feeds).first { $0.id == id }
    }

    // MARK: - Sort

    /// The target as it stood when Sort opened. A fallback to a different
    /// view must never redirect an old command, especially Apply to Subfolders.
    struct SortOffer: Equatable {
        let location: LibraryLocation
        private let stored: FolderSortSetting
        var sort: LibrarySortState { LibrarySortState(restoring: stored) }
        let folderID: UUID?
        let hasSubfolders: Bool

        /// A path can be reused by a different folder after a sync.
        @MainActor
        init(at location: LibraryLocation, in library: LibraryViewModel) {
            self.location = location
            stored = library.library.sortSetting(at: location)
            folderID = library.library.folders.first { $0.fullPath == location.folderPath }?.id
            hasSubfolders = location.view.kind == .folders && !library.subfoldersOf(location.folderPath).isEmpty
        }

        /// Recheck the actual command too. Direction, for instance,
        /// becomes unavailable in Manual Order.
        @MainActor
        func permits(_ choice: SortChoice, at current: LibraryLocation, in library: LibraryViewModel) -> Bool {
            guard self == SortOffer(at: current, in: library),
                  location.folderPath.isEmpty || folderID != nil else { return false }
            return PhoneLibraryChoices.sortChoices(at: location, sort: sort, hasSubfolders: hasSubfolders)
                .contains { $0.id == choice && $0.isEnabled }
        }
    }

    /// One row of the Sort sheet.
    enum SortChoice: Hashable, Sendable {
        /// Sorts by this field.
        case field(LibrarySortField)
        /// Reverses the direction: the Mac's "Sort Descending" or "Sort
        /// Ascending".
        case reverseDirection
        /// Gives every subfolder this folder's sort.
        case applyToSubfolders
        /// The Reading List's one order.
        case readingListOrder
        /// Feeds are always listed by title.
        case feedsOrder
    }

    /// The Sort sheet's rows at `location`, whose sort is `sort`: the fields,
    /// then the direction, dimmed in Manual Order with the Mac's hint, then,
    /// in a folder with subfolders, Apply Sort to All Subfolders. The
    /// Reading List offers its one order alone.
    nonisolated static func sortChoices(
        at location: LibraryLocation,
        sort: LibrarySortState,
        hasSubfolders: Bool
    ) -> [PhoneChoice<SortChoice>] {
        guard !location.keepsItsOwnOrder else {
            return [PhoneChoice(id: .readingListOrder, label: ReadingListWording.orderName)]
        }
        if location.listsOnlyFeeds {
            return [PhoneChoice(
                id: .feedsOrder, label: LibraryViewPickerWording.feedsOrderName, hint: LibraryViewPickerWording.feedsOrderHint
            )]
        }
        var choices = LibrarySortField.allCases.map { PhoneChoice(id: SortChoice.field($0), label: $0.title) }
        choices.append(PhoneChoice(
            id: .reverseDirection,
            label: sort.directionCommandTitle,
            hint: sort.isDirectionCommandEnabled ? nil : LibrarySortState.manualOrderHasNoDirection,
            isEnabled: sort.isDirectionCommandEnabled
        ))
        if location.view.kind == .folders && hasSubfolders {
            choices.append(PhoneChoice(id: .applyToSubfolders, label: PhoneLibraryVocabulary.applySortToSubfolders))
        }
        return choices
    }

    /// The Sort row the sheet marks current at `location`.
    nonisolated static func currentSortChoice(at location: LibraryLocation, sort: LibrarySortState) -> SortChoice {
        if location.listsOnlyFeeds { return .feedsOrder }
        return location.keepsItsOwnOrder ? .readingListOrder : .field(sort.field)
    }

    /// The Sort button's spoken label, the Mac's: "Sort books by Title,
    /// ascending", or "Sort books by Reading List Order".
    nonisolated static func sortLabel(at location: LibraryLocation, sort: LibrarySortState) -> String {
        if location.listsOnlyFeeds { return LibraryViewPickerWording.feedsSortMenuLabel }
        return location.keepsItsOwnOrder ? ReadingListWording.sortMenuLabel : sort.menuAccessibilityLabel
    }

    /// Makes `choice` at `location`, through the Mac's one path that saves a
    /// sort, and returns what VoiceOver says once the sheet has closed: the
    /// Mac's "Sorted by Title, ascending", "All subfolders now sorted by
    /// Title, ascending", or "Sorted by Reading List Order".
    static func choose(_ choice: SortChoice, at location: LibraryLocation, in library: LibraryViewModel) -> String {
        switch choice {
        case .field(let field):
            return library.userChangedSort(.choose(field), at: location).changeAnnouncement
        case .reverseDirection:
            return library.userChangedSort(.reverseDirection, at: location).changeAnnouncement
        case .applyToSubfolders:
            let sort = library.sortState(at: location)
            library.applySortToSubfolders(sort.setting, from: location.folderPath)
            return sort.subfolderAnnouncement
        case .feedsOrder:
            return LibraryViewPickerWording.feedsOrderAnnouncement
        case .readingListOrder:
            return ReadingListWording.orderAnnouncement
        }
    }
}

/// A Settings row as the listener heard it. An external change can reuse
/// the same ID and a sort change does not touch the definition at all.
@MainActor
struct PhoneViewTarget {
    let view: LibraryViewDefinition
    private let sort: FolderSortSetting

    /// Capture both halves of the view before offering its commands.
    init(_ view: LibraryViewDefinition, in actions: LibraryViewsSettingsActions) {
        self.view = view
        sort = actions.storedSort(of: view)
    }

    /// A reordering alone does not change the target.
    func isCurrent(in actions: LibraryViewsSettingsActions) -> Bool {
        actions.store.list.view(view.id) == view && actions.storedSort(of: view) == sort
    }

    /// A disappearing menu can interrupt the new position. Retry only
    /// while the list still has the order and names the listener heard.
    static func announce(_ words: String, in store: LibraryViewDefinitionStore, confirmingIn screen: SheetConfirmations?) {
        let after = store.list
        let stillOpen = screen?.stillOpen
        PhoneAnnouncer.sayResult(words, after: VoiceOverAnnouncer.afterSheetDelay) { [weak store] in
            // Deletions and refusals survive even a change of list.
            guard let stillOpen else { return true }
            return stillOpen() && store?.list == after
        }
    }

    /// The shared dispatcher rechecks whether the command still applies.
    func perform(_ command: LibraryViewsSettingsCommand, in actions: LibraryViewsSettingsActions) -> LibraryViewsSettingsActions.Result? {
        guard isCurrent(in: actions) else { return nil }
        return actions.perform(command, on: view.id)
    }
}

/// A question authorizes exactly one answer, even if it is refused.
@MainActor
final class PhoneViewQuestion {
    enum Operation { case delete, restore }

    let target: PhoneViewTarget
    let operation: Operation
    private var answered = false

    /// Only the row dispatcher presents a question.
    init(_ operation: Operation, for target: PhoneViewTarget) {
        self.operation = operation
        self.target = target
    }

    /// Escape and interruptions withdraw the same permission as Cancel.
    func cancel() { answered = true }

    /// Consume before checking the view. Never announce a new Settings
    /// selection after deletion because this list has none.
    func confirm(in actions: LibraryViewsSettingsActions) -> OperationOutcome? {
        guard !answered else { return nil }
        answered = true
        guard target.isCurrent(in: actions) else { return .failure(PhoneLibraryEditWording.changed) }
        switch operation {
        case .delete:
            guard actions.delete(target.view) != nil else { return .failure(PhoneLibraryEditWording.changed) }
            return .success(LibraryViewsSettingsWording.deleted(name: target.view.name))
        case .restore:
            return actions.restoreDefault(target.view) ?? .failure(PhoneLibraryEditWording.changed)
        }
    }
}

/// Keep the opening row with its editor. A stale Save must not report
/// success or write a sort for a view that no longer exists.
struct PhoneViewDraft: Identifiable {
    let id: UUID
    let model: LibraryViewEditorModel
    private let target: PhoneViewTarget?
    private let openingFolders: Set<UUID>

    /// A new view has no row to replace.
    @MainActor
    init(_ model: LibraryViewEditorModel, target: PhoneViewTarget?, library: LibraryViewModel) {
        self.id = model.id
        self.model = model
        self.target = target
        openingFolders = Set(library.library.folders.map(\.id))
    }

    /// An already missing folder is a legal saved condition on the Mac.
    /// Refuse a newly missing one, even if another took its name.
    @MainActor
    func save(in actions: LibraryViewsSettingsActions) -> LibraryViewsSettingsActions.SaveOutcome {
        guard target?.isCurrent(in: actions) ?? (actions.store.list.view(.custom(id)) == nil) else {
            return .problem(PhoneLibraryEditWording.changed)
        }
        for draft in model.conditions where draft.kind == .folder {
            guard let id = draft.folderID,
                  !actions.library.library.folders.contains(where: { $0.id == id }) else { continue }
            let alreadyMissing = !openingFolders.contains(id) && model.original?.filter?.conditions.contains { condition in
                if case .folder(let old, _) = condition.test { return old == id }
                return false
            } == true
            if !alreadyMissing { return .problem(LibraryViewEditorWording.missingFolder) }
        }
        return actions.save(model)
    }
}
