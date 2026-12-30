import SwiftUI
import TextMouthParsers
import TextMouthBase

/// A folder a Folder condition can name, as the editor's folder pop-up
/// lists it: by its identity, which survives renaming and moving it, and
/// its path, as the Move dialog names it.
struct LibraryFolderChoice: Identifiable, Equatable {
    /// The folder's identity.
    let id: UUID
    /// Its path, such as "Fiction/Short".
    let path: String
}

/// Share the folder order and name index across every condition. Typing a
/// letter in Name redraws the draft, but never changes this snapshot.
final class LibraryFolderChoices {
    private let load: () -> [LibraryFolderChoice]
    // A library without folder conditions need never sort its folders.
    // Preserve the first match for a repeated ID, as the old lookup did.
    private lazy var folders = load()
    private lazy var paths = folders.dictionaryKeepingFirst { ($0.id, $0.path) }

    /// Keep the source array as it stood when the list of views was drawn.
    init(in library: Library) {
        load = { [folders = library.folders] in
            folders.sortedTreeOrder().map { LibraryFolderChoice(id: $0.id, path: $0.fullPath) }
        }
    }

    /// A snapshot already in tree order.
    init(_ folders: [LibraryFolderChoice]) {
        load = { folders }
    }

    /// Share one list across the Mac pickers or the phone's open sheets.
    private lazy var ordered: [LabeledChoice<UUID?>] = {
        var choices = [LabeledChoice<UUID?>(id: nil, label: LibraryFolderOption.rootLabel)]
        choices.reserveCapacity(folders.count + 1)
        for folder in folders {
            choices.append(LabeledChoice(id: folder.id, label: folder.path))
        }
        return choices
    }()

    /// Only a missing selection needs an extra item, distinct from Root.
    func options(selected: UUID?) -> [LabeledChoice<UUID?>] {
        guard let selected, paths[selected] == nil else { return ordered }
        return ordered + [LabeledChoice<UUID?>(id: selected, label: LibraryViewEditorWording.missingFolder)]
    }

    /// The name in a description or on a closed row.
    func name(of id: UUID?) -> String {
        guard let id else { return LibraryFolderOption.rootLabel }
        return paths[id] ?? LibraryViewEditorWording.missingFolder
    }
}

/// The sheet that makes and changes a view (the design of October 30, 2026,
/// LIBRARY-VIEWS-RESEARCH-2026-10-30.md, section 7): its name, what it
/// lists, its conditions, its sort and limit, and a live count of what it
/// lists, over the Settings window. Every control has a spoken label naming
/// its condition, every pop-up a bounded width, and Return saves and Escape
/// cancels. The Library tab checks and saves the draft.
struct LibraryViewEditorSheet: View {
    /// The draft.
    @ObservedObject var model: LibraryViewEditorModel
    /// The folders a Folder condition can name.
    let folders: LibraryFolderChoices
    /// What the draft lists now, as the count says it, worked out by the
    /// tab with the draft's own sort (review of October 31, 2026, finding 8).
    let count: () -> String
    /// Closes the sheet, changing nothing.
    let onCancel: () -> Void
    /// Asks the tab to check and save the draft.
    let onSave: () -> Void

    /// The sheet's size, within the Settings window.
    static let size = CGSize(width: 620, height: 520)
    /// The widest any pop-up grows.
    static let popUpWidth: CGFloat = 220

    /// The wording, named once.
    private typealias Wording = LibraryViewEditorWording

    #if os(iOS)
    private enum Anchor { case addCondition }
    @State private var asksToDiscard = false
    @State private var initial: LibraryViewEditorModel.Inputs?

    /// The phone presents the draft full screen, like Edit Text. The
    /// keyboard's Escape, VoiceOver escape and Cancel ask the same question.
    private func leave() {
        if model.needsDiscardConfirmation(since: initial) { asksToDiscard = true } else { onCancel() }
    }
    #endif

    var body: some View {
        #if os(iOS)
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    nameSection
                    // Keep Add Condition near Name. A new view already lists books.
                    conditionsSection
                    listsSection
                    orderSection
                    Section { Text(count()) }
                }
                // An insertion pushes its own opener down, sometimes
                // offscreen. Bring it back before the focus request lands.
                .onChange(of: model.conditions.count) { before, after in
                    if after > before { proxy.scrollTo(Anchor.addCondition) }
                }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonWording.cancel, systemImage: "xmark", action: leave)
                        .keyboardShortcut(.phoneCancelButton)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonWording.save, systemImage: "checkmark", action: onSave)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            .onAppear { if initial == nil { initial = model.inputs } }
            .alert(PhoneFileEditorWording.discardTitle, isPresented: $asksToDiscard) {
                Button(AudioEditorWording.discardButton, role: .destructive, action: onCancel)
                Button(CommonWording.cancel, role: .cancel) {}
            }
            .alert(model.problem ?? "", isPresented: .droppingRepeats(
                get: { model.problem != nil },
                set: { if !$0 { model.problem = nil } }
            )) {}
        }
        .phoneSheetEscape(perform: leave)
        .interactiveDismissDisabled()
        #else
        VStack(spacing: 0) {
            Text(model.title)
                .sectionHeading()
                .padding()
            Form {
                nameSection
                listsSection
                conditionsSection
                orderSection
                Section {
                    Text(count())
                }
            }
            .formStyle(.grouped)
            .checkboxToggleStyle()
            .textFieldStyle(.roundedBorder)
            Divider()
            HStack {
                if let problem = model.problem {
                    Text(problem)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(CommonWording.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(CommonWording.save, action: onSave)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        #endif
    }

    // MARK: - Sections

    /// The name.
    private var nameSection: some View {
        Section {
            #if os(iOS)
            let problem = model.nameProblem(in: LibraryViewDefinitionStore.shared.list)
            TextField(Wording.nameLabel, text: $model.name)
                .accessibilityLabel(problem.map { SentenceWording.labelled(Wording.nameLabel, $0) } ?? Wording.nameLabel)
            #else
            TextField(Wording.nameLabel, text: $model.name)
                .accessibilityLabel(Wording.nameLabel)
            #endif
        }
    }

    /// What the view lists: a checkbox per kind, under what conditions test.
    private var listsSection: some View {
        Section(Wording.listsLabel) {
            Text(Wording.listsCaption)
                .font(.caption)
                .editorNote()
                .fixedSize(horizontal: false, vertical: true)
            ForEach(LibraryViewItemKind.allCases, id: \.self) { kind in
                Toggle(Wording.kindName(kind), isOn: Binding(
                    get: { model.lists.contains(kind) },
                    set: { isOn in
                        if isOn {
                            model.lists.insert(kind)
                        } else {
                            model.lists.remove(kind)
                        }
                    }
                ))
            }
        }
    }

    /// Match, the conditions, and Add Condition.
    private var conditionsSection: some View {
        Section(Wording.conditionsHeader) {
            ChoicePicker(Wording.matchLabel, selection: $model.match, values: LibraryViewMatch.allCases, named: Wording.matchName)
                .editorWidth(Self.popUpWidth + 120)
            if model.conditions.isEmpty {
                Text(Wording.noConditions)
                    .editorNote()
            }
            // A new kind replaces only its value controls. The same
            // draft ID keeps the sheet presenter and its focus alive.
            ForEach(Array(model.conditions.enumerated()), id: \.element.id) { index, draft in
                conditionRow(draft.id, number: index + 1)
            }
            addCondition
                .disabled(!model.canAddCondition)
                .help(model.canAddCondition ? "" : Wording.conditionLimitHint)
                .accessibilityHint(model.canAddCondition ? "" : Wording.conditionLimitHint)
        }
    }

    /// Adding and changing a test offer exactly the same kinds.
    private var conditionChoices: [LabeledChoice<LibraryViewCondition.Kind>] {
        LibraryViewCondition.Kind.allCases.map { LabeledChoice(id: $0, label: Wording.testName($0)) }
    }

    /// Add Condition has no current selection. The new controls precede
    /// its button, so one step back reaches the new value, which is said.
    @ViewBuilder
    private var addCondition: some View {
        #if os(iOS)
        PhoneChoiceRow(
            title: Wording.addCondition, value: "", choices: { conditionChoices }, selected: nil, waitsForDismissal: true
        ) { kind in
            guard let added = model.addCondition(kind) else { return }
            let number = model.conditions.count
            PhoneAnnouncer.sayResult(
                Self.saidAdded(added, number: number, folders: folders), after: VoiceOverAnnouncer.afterSheetDelay,
                isCurrent: model.stillShows(added, number: number)
            )
        }
        .id(Anchor.addCondition)
        #else
        Button(Wording.addCondition) {
            guard let added = model.addCondition() else { return }
            VoiceOverAnnouncer.announce(Self.saidAdded(added, number: model.conditions.count, folders: folders))
        }
        #endif
    }

    /// One feed's latest, the sort, and the limit.
    private var orderSection: some View {
        Section {
            // Dimmed, its hint saying why, while no episode or article is
            // listed (review of October 31, 2026, finding 6).
            Toggle(Wording.onePerFeedTitle, isOn: $model.onePerFeed)
                .disabled(!model.onePerFeedApplies)
                .accessibilityHint(model.onePerFeedApplies ? Wording.onePerFeedHint : Wording.onePerFeedUnavailableHint)
                .help(model.onePerFeedApplies ? Wording.onePerFeedHint : Wording.onePerFeedUnavailableHint)
            if model.lists == [.feeds] {
                Text(Wording.feedsOnlySortNote)
                    .editorNote()
            } else {
                ChoicePicker(Wording.sortByLabel, selection: $model.sortField, values: LibrarySortField.allCases, named: \.title)
                    .editorWidth(Self.popUpWidth + 120)
                ChoicePicker(
                    Wording.orderLabel, selection: $model.sortAscending,
                    values: [true, false], named: Wording.orderName(ascending:)
                )
                .editorWidth(Self.popUpWidth + 120)
                .disabled(model.sortField == .manual)
                .help(model.sortField == .manual ? LibrarySortState.manualOrderHasNoDirection : "")
                .accessibilityHint(model.sortField == .manual ? LibrarySortState.manualOrderHasNoDirection : "")
            }
            // Dimmed with its field and Chosen By, its hint saying why, while
            // the view lists feeds alone (review finding 6).
            Toggle(Wording.limitTitle, isOn: $model.limitIsOn)
                .disabled(!model.limitApplies)
                .accessibilityHint(model.limitApplies ? "" : Wording.limitUnavailableHint)
                .help(model.limitApplies ? "" : Wording.limitUnavailableHint)
            fields {
                TextField(Wording.limitFieldLabel, value: $model.limitCount, format: .interfaceNumber)
                    .numberEntry(width: 80)
                    .accessibilityLabel(Wording.limitFieldLabel)
                Stepper(Wording.limitFieldLabel, value: $model.limitCount, in: LibraryViewLimit.countRange)
                    .editorStepper(model.limitCount)
                    .accessibilityLabel(Wording.limitFieldLabel)
                ChoicePicker(
                    Wording.chosenByLabel, selection: $model.limitChosenBy,
                    values: LibraryViewLimit.Order.allCases, named: Wording.limitOrderName
                )
                .editorWidth(Self.popUpWidth + 100)
            }
            .disabled(!model.limitIsOn || !model.limitApplies)
        }
    }

    /// A row on the Mac becomes separate Form rows on a narrow screen.
    @ViewBuilder
    private func fields<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(iOS)
        content()
        #else
        HStack(content: content)
        #endif
    }

    /// Keep each Mac condition together. The phone needs the Form to
    /// lay out and activate each control independently.
    @ViewBuilder
    private func conditionGroup<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(iOS)
        content()
        #else
        VStack(alignment: .leading, spacing: 6, content: content)
        #endif
    }

    // MARK: - A Condition

    /// The first control reads the complete condition on the phone. Its
    /// individual values remain independently editable on following rows.
    static func conditionValue(_ draft: LibraryViewConditionDraft, folders: LibraryFolderChoices) -> String {
        Wording.phrase(of: draft.condition, folderName: folders.name(of:))
    }

    /// What VoiceOver says of the condition `draft`, just added.
    static func saidAdded(_ draft: LibraryViewConditionDraft, number: Int, folders: LibraryFolderChoices) -> String {
        SentenceWording.labelled(Wording.conditionLabel(number), conditionValue(draft, folders: folders))
    }

    /// The row of the condition `id`, numbered `number` in every spoken
    /// label: its test and relation, Remove, then the value its test needs.
    private func conditionRow(_ id: UUID, number: Int) -> some View {
        let draft = binding(for: id)
        return conditionGroup {
            fields {
                ChoicePicker(
                    Wording.conditionLabel(number), selection: draft.kind, choices: conditionChoices,
                    spokenValue: Self.conditionValue(draft.wrappedValue, folders: folders)
                )
                .conditionPicker()
                .accessibilityLabel(Wording.conditionLabel(number))
                ChoicePicker(Wording.relationLabel(number), selection: draft.isNegated, values: [false, true]) {
                    Wording.relationName(draft.wrappedValue.kind, isNegated: $0)
                }
                .conditionPicker()
                .accessibilityLabel(Wording.relationLabel(number))
                #if os(macOS)
                Spacer(minLength: 0)
                #endif
                Button(Wording.removeTitle) { model.removeCondition(id) }
                    .accessibilityLabel(Wording.removeLabel(number))
            }
            valueControls(draft, number: number)
        }
    }

    /// The control the condition's test needs for its value, if any.
    @ViewBuilder
    private func valueControls(_ draft: Binding<LibraryViewConditionDraft>, number: Int) -> some View {
        switch draft.wrappedValue.kind {
        case .format:
            ChoicePicker(Wording.formatLabel(number), selection: draft.format, values: BookFormat.allCases, named: \.displayName)
                .conditionPicker()
                .accessibilityLabel(Wording.formatLabel(number))
        case .folder:
            fields {
                ChoicePicker(
                    Wording.folderLabel(number), selection: draft.folderID,
                    name: folders.name(of:), options: folders.options(selected:)
                )
                .conditionPicker()
                .accessibilityLabel(Wording.folderLabel(number))
                Toggle(Wording.subfoldersTitle, isOn: draft.includingSubfolders)
                    .accessibilityLabel(Wording.subfoldersLabel(number))
            }
        case .readingState:
            ChoicePicker(
                Wording.readingStateLabel(number), selection: draft.readingState,
                values: LibraryReadingState.allCases, named: Wording.stateName
            )
            .conditionPicker()
            .accessibilityLabel(Wording.readingStateLabel(number))
        case .addedWithin, .openedWithin:
            fields {
                TextField(Wording.daysLabel(number), value: draft.days, format: .interfaceNumber)
                    .numberEntry(width: 70)
                    .accessibilityLabel(Wording.daysLabel(number))
                Stepper(Wording.daysLabel(number), value: draft.days, in: LibraryViewCondition.dayRange)
                    .editorStepper(draft.wrappedValue.days)
                    .accessibilityLabel(Wording.daysLabel(number))
                #if os(macOS)
                Text(Wording.daysCaption)
                    .accessibilityHidden(true)
                #endif
            }
        case .titleOrAuthorContains, .seriesContains, .narratorContains:
            TextField(Wording.textLabel(number), text: draft.text)
                .editorWidth(Self.popUpWidth + 160)
                .accessibilityLabel(Wording.textLabel(number))
        case .inReadingList, .hasNewItems, .subscribed:
            EmptyView()
        }
    }

    /// A binding to the condition `id`, found by its identity each time, so
    /// a row removed while SwiftUI still draws it reads its last value
    /// rather than another row's, and never an index out of range.
    func binding(for id: UUID) -> Binding<LibraryViewConditionDraft> {
        let fallback = model.conditions.first { $0.id == id } ?? .newCondition()
        return Binding(
            get: { model.conditions.first { $0.id == id } ?? fallback },
            set: { changed in
                if let index = model.conditions.firstIndex(where: { $0.id == id }) {
                    model.conditions[index] = changed
                }
            }
        )
    }
}

private extension View {
    /// Match the other Settings captions at every text size.
    @ViewBuilder
    func editorNote() -> some View {
        #if os(iOS)
        phoneSecondaryText()
        #else
        foregroundColor(.secondary)
        #endif
    }

    /// The iPhone form can use the full width of a row.
    @ViewBuilder
    func editorWidth(_ width: CGFloat) -> some View {
        #if os(iOS)
        self
        #else
        frame(maxWidth: width)
        #endif
    }

    /// The Mac has compact pop-ups. A phone Form shows the full label.
    @ViewBuilder
    func conditionPicker() -> some View {
        #if os(iOS)
        self
        #else
        labelsHidden().frame(maxWidth: LibraryViewEditorSheet.popUpWidth)
        #endif
    }

    /// Leave room for large numbers on the phone, beside the Mac stepper otherwise.
    @ViewBuilder
    func numberEntry(width: CGFloat) -> some View {
        #if os(iOS)
        keyboardType(.numberPad)
        #else
        frame(width: width)
        #endif
    }

    /// On a separate row, say the current value with the stepper.
    @ViewBuilder
    func editorStepper(_ value: Int) -> some View {
        #if os(iOS)
        accessibilityValue(value.interfaceFormatted())
        #else
        labelsHidden()
        #endif
    }
}
