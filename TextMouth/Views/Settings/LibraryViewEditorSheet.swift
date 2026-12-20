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

    /// The folders of `library`, in tree order.
    static func choices(in library: Library) -> [LibraryFolderChoice] {
        library.folders.sortedTreeOrder().map { LibraryFolderChoice(id: $0.id, path: $0.fullPath) }
    }

    /// The name a description or the pop-up gives the folder `id` among
    /// `choices`: Library Root for nil, its path, or that it is no longer in
    /// the library.
    static func name(of id: UUID?, among choices: [LibraryFolderChoice]) -> String {
        guard let id else { return LibraryFolderOption.rootLabel }
        return choices.first { $0.id == id }?.path ?? LibraryViewEditorWording.missingFolder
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
    let folders: [LibraryFolderChoice]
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
            Form {
                nameSection
                // Keep Add Condition near Name. A new view already lists books.
                conditionsSection
                listsSection
                orderSection
                Section { Text(count()) }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Wording.cancel, systemImage: "xmark", action: leave)
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(Wording.save, systemImage: "checkmark", action: onSave)
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
            .onAppear { if initial == nil { initial = model.inputs } }
            .accessibilityAction(.escape) { leave() }
            .alert(PhoneFileEditorWording.discardTitle, isPresented: $asksToDiscard) {
                Button(AudioEditorWording.discardButton, role: .destructive, action: onCancel)
                Button(Wording.cancel, role: .cancel) {}
            }
            .alert(model.problem ?? "", isPresented: Binding(
                get: { model.problem != nil },
                set: { if !$0 { model.problem = nil } }
            )) {}
        }
        .interactiveDismissDisabled()
        #else
        VStack(spacing: 0) {
            Text(model.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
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
                Button(Wording.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(Wording.save, action: onSave)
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
            Picker(Wording.matchLabel, selection: $model.match) {
                ForEach(LibraryViewMatch.allCases, id: \.self) { match in
                    Text(Wording.matchName(match)).tag(match)
                }
            }
            .editorWidth(Self.popUpWidth + 120)
            if model.conditions.isEmpty {
                Text(Wording.noConditions)
                    .editorNote()
            }
            ForEach(Array(model.conditions.enumerated()), id: \.element.id) { index, draft in
                conditionRow(draft.id, number: index + 1)
            }
            addCondition
                .disabled(!model.canAddCondition)
                .help(model.canAddCondition ? "" : Wording.conditionLimitHint)
                .accessibilityHint(model.canAddCondition ? "" : Wording.conditionLimitHint)
        }
    }

    /// Pick the test immediately. Its new controls precede this menu,
    /// so one swipe back reaches a newly added value even on a long form.
    @ViewBuilder
    private var addCondition: some View {
        #if os(iOS)
        Menu(Wording.addCondition) {
            ForEach(LibraryViewCondition.Kind.allCases, id: \.self) { kind in
                Button(Wording.testName(kind)) {
                    guard let added = model.addCondition(kind) else { return }
                    let words = Self.conditionValue(added, folders: folders)
                    let number = model.conditions.count
                    let result = SentenceWording.labelled(Wording.conditionLabel(number), words)
                    PhoneAnnouncer.sayResult(
                        result, after: VoiceOverAnnouncer.afterSheetDelay,
                        isCurrent: model.stillShows(added, number: number)
                    )
                }
            }
        }
        .menuOrder(.fixed)
        #else
        Button(Wording.addCondition) { model.addCondition() }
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
                Picker(Wording.sortByLabel, selection: $model.sortField) {
                    ForEach(LibrarySortField.allCases, id: \.self) { field in
                        Text(field.title).tag(field)
                    }
                }
                .editorWidth(Self.popUpWidth + 120)
                Picker(Wording.orderLabel, selection: $model.sortAscending) {
                    Text(Wording.orderName(ascending: true)).tag(true)
                    Text(Wording.orderName(ascending: false)).tag(false)
                }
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
                TextField(Wording.limitFieldLabel, value: $model.limitCount, format: .number)
                    .numberEntry(width: 80)
                    .accessibilityLabel(Wording.limitFieldLabel)
                Stepper(Wording.limitFieldLabel, value: $model.limitCount, in: LibraryViewLimit.countRange)
                    .editorStepper(model.limitCount)
                    .accessibilityLabel(Wording.limitFieldLabel)
                Picker(Wording.chosenByLabel, selection: $model.limitChosenBy) {
                    ForEach(LibraryViewLimit.Order.allCases, id: \.self) { order in
                        Text(Wording.limitOrderName(order)).tag(order)
                    }
                }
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
    static func conditionValue(_ draft: LibraryViewConditionDraft, folders: [LibraryFolderChoice]) -> String {
        Wording.phrase(of: draft.condition) { LibraryFolderChoice.name(of: $0, among: folders) }
    }

    /// The row of the condition `id`, numbered `number` in every spoken
    /// label: its test and relation, Remove, then the value its test needs.
    private func conditionRow(_ id: UUID, number: Int) -> some View {
        let draft = binding(for: id)
        return conditionGroup {
            fields {
                Picker(Wording.conditionLabel(number), selection: draft.kind) {
                    ForEach(LibraryViewCondition.Kind.allCases, id: \.self) { kind in
                        Text(Wording.testName(kind)).tag(kind)
                    }
                }
                .conditionPicker()
                .accessibilityLabel(Wording.conditionLabel(number))
                #if os(iOS)
                .accessibilityValue(Self.conditionValue(draft.wrappedValue, folders: folders))
                #endif
                Picker(Wording.relationLabel(number), selection: draft.isNegated) {
                    Text(Wording.relationName(draft.wrappedValue.kind, isNegated: false)).tag(false)
                    Text(Wording.relationName(draft.wrappedValue.kind, isNegated: true)).tag(true)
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
            Picker(Wording.formatLabel(number), selection: draft.format) {
                ForEach(BookFormat.allCases, id: \.self) { format in
                    Text(format.displayName).tag(format)
                }
            }
            .conditionPicker()
            .accessibilityLabel(Wording.formatLabel(number))
        case .folder:
            fields {
                Picker(Wording.folderLabel(number), selection: draft.folderID) {
                    Text(LibraryFolderOption.rootLabel).tag(UUID?.none)
                    ForEach(folders) { folder in
                        Text(folder.path).tag(UUID?.some(folder.id))
                    }
                    // A folder no longer in the library stays chosen, named so.
                    if let missing = draft.wrappedValue.folderID, !folders.contains(where: { $0.id == missing }) {
                        Text(Wording.missingFolder).tag(UUID?.some(missing))
                    }
                }
                .conditionPicker()
                .accessibilityLabel(Wording.folderLabel(number))
                Toggle(Wording.subfoldersTitle, isOn: draft.includingSubfolders)
                    .accessibilityLabel(Wording.subfoldersLabel(number))
            }
        case .readingState:
            Picker(Wording.readingStateLabel(number), selection: draft.readingState) {
                ForEach(LibraryReadingState.allCases, id: \.self) { state in
                    Text(Wording.stateName(state)).tag(state)
                }
            }
            .conditionPicker()
            .accessibilityLabel(Wording.readingStateLabel(number))
        case .addedWithin, .openedWithin:
            fields {
                TextField(Wording.daysLabel(number), value: draft.days, format: .number)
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
        case .titleOrAuthorContains:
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
    private func binding(for id: UUID) -> Binding<LibraryViewConditionDraft> {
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
        accessibilityValue(value.formatted())
        #else
        labelsHidden()
        #endif
    }
}
