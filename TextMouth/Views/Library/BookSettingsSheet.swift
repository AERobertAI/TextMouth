import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Book Settings (FR112): everything about one book in one sheet, the same on
/// the Mac and the iPhone, from the Library and from the reader. Under at most
/// four headings (`BookSettingsLayout`) stand how the book is read aloud, what
/// it is, what only its kind of file has, and the file.
///
/// Every choice counts at once, so the sheet has Done and no Cancel; on the Mac
/// Return and Escape press it. While the book is read again, or reloaded from
/// the web, the sheet stays open to say what came of it. Only the text fields
/// of Edit Details… wait for a Save, in a sheet of their own.
///
/// VoiceOver lands on the voice, or on an audiobook's speed, and goes back to
/// where the sheet was opened from as it closes.
struct BookSettingsSheet: View {
    typealias Row = BookSettingsLayout.Row
    /// What the sheet shows and changes.
    @StateObject private var model: BookSettingsModel
    /// Whether the web rows read the book again or reload it (FR67).
    @State private var webRowsAreBusy = false
    /// The sheet that is open over this one, and the one that was last.
    @State private var opened: Panel?
    @State private var lastOpened: Panel?
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    /// The row that VoiceOver is asked to go to.
    @AccessibilityFocusState private var focus: Row?
    /// Whether the list shows the row VoiceOver lands on.
    @State private var openingRow = VoiceOverLandingRow()
    /// Says that the details were saved, unless this sheet closed meanwhile.
    @State private var confirmations = SheetConfirmations()
    #endif

    /// A sheet that Book Settings opens.
    private enum Panel: Identifiable {
        case editDetails, keptCopies
        var id: Self { self }
        /// The row that opens it.
        var row: Row { self == .editDetails ? .editDetails : .keptCopies }
    }

    /// The sheet of `model`, which is made once.
    init(_ model: @autoclosure @escaping () -> BookSettingsModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        let _ = ViewBodyCounter.record("BookSettingsSheet")
        framed
            .countingPictures(of: model.openedBook, isReadingAgain: isBusy)
            .task { await model.load() }
            .task(id: isBusy) { if !isBusy { await model.countKeptCopies() } }
            .sheet(item: $opened, onDismiss: panelClosed, content: panel)
            // A preview still speaking stops, and the book it paused plays on.
            .onDisappear(perform: model.stopPreview)
    }

    /// Whether the book is being read again or reloaded, which the sheet stays
    /// open for.
    private var isBusy: Bool { model.shown.isReadingAgain || model.shown.isNaming || webRowsAreBusy }

    /// Closes the sheet, unless it has to stay open.
    private func close() {
        if !isBusy { dismiss() }
    }

    // MARK: - The Frame

    /// The parts, each under its heading, with the sheet's name and Done.
    private var framed: some View {
        #if os(iOS)
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    ForEach(model.shown.layout.sections) { section in
                        Section {
                            ForEach(section.rows, id: \.self, content: row)
                            if section.part == .file, let reader = model.reader {
                                PhoneRemovePasswordRow(reader: reader)
                            }
                        } header: {
                            Text(section.heading)
                                .phoneSecondaryText()
                                .phoneWholeWords()
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                }
                .voiceOverLands(on: landing, $focus, row: openingRow) {
                    if let landing { proxy.scrollTo(landing) }
                }
            }
            .phoneSheetEscape(perform: close)
            .navigationTitle(BookSettingsWording.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.done, isEnabled: !isBusy) { dismiss() }
            }
        }
        // A swipe down does not close the sheet while the book is read again.
        .interactiveDismissDisabled(isBusy)
        .onDisappear(perform: confirmations.close)
        #else
        PlaceSettingsFrame(
            title: BookSettingsWording.title(of: model.book.title), heading: BookSettingsWording.name,
            height: 600, isBusy: isBusy, onDone: close
        ) {
            ForEach(model.shown.layout.sections) { section in
                Text(section.heading).sectionHeading()
                ForEach(section.rows, id: \.self, content: row)
            }
        }
        #endif
    }

    // MARK: - The Rows

    /// The row `row` stands for: one or more, or none while there is nothing to
    /// show in it.
    @ViewBuilder
    private func row(_ row: Row) -> some View {
        switch row {
        case .ownSettings: ownSettings
        case .language: language
        case .voice: voice
        case .preview: preview
        case .slider(let slider): self.slider(slider)
        case .headingPause: PlaybackSlider(.headingPause(following: model.shown.globalHeadingPause), value: $model.headingPause)
        case .endOfBook: endOfBook
        case .saveToGlobal: saveToGlobal
        case .reset: reset
        case .whyReadOnly: Text(BookSettingsWording.whyReadOnly(isArticle: !isAudioBook)).rowText()
        case .inCloud: Label(LibraryBookInfo.cloudOnlyNote, systemImage: "cloud").rowText()
        case .fact(let detail): BookFact(detail: detail)
        case .editDetails: button(BookSettingsWording.editDetailsButton, opening: .editDetails)
        case .reread(let row): BookRereadRow(row: row, reread: model.reread)
        case .web: web
        case .narration: NarrationPicker(model: model.transcript)
        case .chapterNames: BookChapterNamesRows(model: model.chapterNames)
        case .pictures: BookPictureCountRow()
        case .keptOnAllDevices: KeptOnAllDevicesRows(book: model.openedBook, library: model.library)
        case .sealedText: SealedTextSwitch(book: model.book)
        case .keptCopies: keptCopies
        }
    }

    /// Whether the book is an audiobook.
    private var isAudioBook: Bool { model.openedBook.format.isAudio }

    /// Whose settings the rows below change, and the switch that lets the book
    /// keep its own (FR23): a listener hears them before changing anything.
    @ViewBuilder
    private var ownSettings: some View {
        Text(PlaybackScopeWording.changesAreFor(model.shown.owner)).rowText()
        PlaybackSwitch(
            label: PlaybackScopeWording.ownSwitch(nil, PlaybackKind(of: model.openedBook)),
            hint: PlaybackScopeWording.ownHint(nil), isOn: $model.keepsOwn
        )
    }

    /// The language the voices are listed for, or that there are no voices.
    @ViewBuilder
    private var language: some View {
        if model.hasNoVoices {
            Text(BookSettingsWording.noVoices).rowText()
        } else {
            ChoicePicker(ReaderViewWording.languageFilterLabel, selection: $model.language, choices: model.languageChoices)
                .popUpButton(ReaderViewWording.languageFilterLabel)
        }
    }

    /// The voice, where VoiceOver lands for a book read aloud.
    @ViewBuilder
    private var voice: some View {
        if !model.hasNoVoices {
            ChoicePicker(ReaderViewWording.selectVoiceLabel, selection: $model.voiceID, choices: model.voiceChoices)
                .popUpButton(ReaderViewWording.selectVoiceLabel)
                .accessibilityHint(model.openingHint ?? "")
                .modifier(landingMark(on: .voice))
        }
    }

    /// Speaks a sample in the voice, speed, and pitch chosen.
    @ViewBuilder
    private var preview: some View {
        if !model.hasNoVoices {
            button(ReaderViewWording.previewTitle, action: model.previewVoice)
                .accessibilityLabel(ReaderViewWording.previewLabel)
        }
    }

    /// One speed or pitch. An audiobook's speed is where VoiceOver lands: it
    /// says whose settings these are, a sentence of its own, before its own hint.
    private func slider(_ slider: PlaybackScopeSlider) -> some View {
        let row = Row.slider(slider)
        let owner = row == landing ? model.openingHint.map(SentenceWording.endingSentence) : nil
        let hints = [owner, slider.hint].compactMap { $0 }.filter { !$0.isEmpty }
        return PlaybackSlider(
            slider, words: slider.words(for: model.value(of: slider)), hint: SentenceWording.joined(hints),
            value: Binding(get: { model.value(of: slider) }, set: { model.set(slider, to: $0) }),
            identifier: row == landing ? voiceOverFocusID : "", mark: landingMark(on: row)
        )
    }

    /// What happens when the book ends: the book's own choice, or the one that
    /// counts for it, which the iPhone's list offers as Use Global Default and
    /// the Mac by a button while the book has its own.
    @ViewBuilder
    private var endOfBook: some View {
        #if os(iOS)
        ChoicePicker(
            ReaderViewWording.endOfBookLabel, selection: $model.ownEndOfBook,
            name: { _ in model.shown.endOfBook.title },
            options: { _ in
                EndOfBookBehavior.allCases.map { LabeledChoice<EndOfBookBehavior?>(id: $0, label: $0.title) }
                    + [LabeledChoice<EndOfBookBehavior?>(id: nil, label: ReaderViewWording.useGlobalDefaultTitle)]
            }
        )
        #else
        ChoicePicker(
            ReaderViewWording.endOfBookLabel,
            selection: Binding(get: { model.shown.endOfBook }, set: { model.ownEndOfBook = $0 }),
            values: EndOfBookBehavior.allCases, named: \.title
        )
        .pickerStyle(.menu)
        .accessibilityLabel(ReaderViewWording.endOfBookLabel)
        if model.shown.hasOwnEndOfBook {
            Button(ReaderViewWording.useGlobalDefaultTitle) { model.ownEndOfBook = nil }
                .accessibilityLabel(ReaderViewWording.useGlobalDefaultLabel)
        }
        #endif
    }

    /// Save to Global Settings, for a text book and an audiobook alike (FR71).
    private var saveToGlobal: some View {
        button(BookSettingsWording.saveButtonTitle, action: model.saveToGlobal)
            .accessibilityLabel(BookSettingsWording.saveLabel(isAudioBook: isAudioBook))
            .accessibilityHint(BookSettingsWording.saveHint(isAudioBook: isAudioBook))
    }

    /// Reset, dimmed while the book has nothing of its own, so that nothing
    /// comes or goes as settings change. An audiobook's names the global speed
    /// and pitch it goes to.
    private var reset: some View {
        let speed = model.shown.defaultAudioSpeed, pitch = model.shown.defaultAudioPitch
        return button(
            BookSettingsWording.resetButtonTitle(isAudioBook: isAudioBook, audioDefault: speed, pitchDefault: pitch), action: model.reset
        )
        .disabled(!model.shown.canReset)
        .accessibilityLabel(BookSettingsWording.resetLabel(isAudioBook: isAudioBook, audioDefault: speed, pitchDefault: pitch))
        .accessibilityHint(BookSettingsWording.resetHint(isAudioBook: isAudioBook, audioDefault: speed, pitchDefault: pitch))
    }

    /// A web page's Reading, its address, and Reload.
    private var web: some View {
        #if os(iOS)
        // The list drops a row that is scrolled away, which could then no
        // longer say that its work is over: here the sheet can be closed.
        BookWebRows(book: model.openedBook, library: model.library)
        #else
        BookWebRows(book: model.openedBook, library: model.library, isBusy: $webRowsAreBusy)
        #endif
    }

    /// A per-book opt-out lives in the package. Don't probe a cloud folder
    /// on the main thread or show the switch as on when Storage forbids it.
    private struct SealedTextSwitch: View {
        let book: Book
        @State private var enabled = false
        @State private var allowed = false
        @State private var busy = true
        @State private var failed = false

        /// Make the global choice explicit even with VoiceOver hints off.
        var body: some View {
            Toggle(ProtectionWording.keepBookText, isOn: Binding(
                get: { allowed && enabled }, set: change
            ))
            .disabled(!allowed || busy)
            .accessibilityHint(ProtectionWording.keepTextHint)
            .task(id: book.id) {
                allowed = SealedText.preference.read(from: TextMouthRuntime.current.preferences)
                enabled = await OffMainWork.run { [book] in SealedText.enabled(for: book) }
                busy = false
            }
            .alert(ProtectionWording.choiceFailed, isPresented: $failed) {
                Button(CommonWording.ok, role: .cancel) {}
            }
            if !busy && !allowed { Text(ProtectionWording.storageOff).rowText() }
        }

        /// Publish only a saved change. A failed removal can still have
        /// written the marker, so always read the result back.
        private func change(_ value: Bool) {
            busy = true
            Task {
                let result = await OffMainWork.run { [book] in
                    StorageBoundary.shared.perform(.textExtraction) { _ in
                        let saved = (try? SealedText.setEnabled(value, for: book)) != nil
                        return (saved, SealedText.enabled(for: book))
                    }
                }
                enabled = result.1
                failed = !result.0
                busy = false
            }
        }
    }

    /// Opens the book's kept copies, while it has any: "Kept Copies, 2, 1.3 MB".
    @ViewBuilder
    private var keptCopies: some View {
        if let copies = model.keptCopies {
            #if os(iOS)
            Button { open(.keptCopies) } label: {
                PhoneValueRow(name: KeptCopyWording.title, value: copies)
            }
            .accessibilityLabel(KeptCopyWording.title)
            .accessibilityValue(copies)
            .accessibilityFocused($focus, equals: .keptCopies)
            .disabled(isBusy)
            #else
            button(SentenceWording.commaJoined([KeptCopyWording.title, copies]), opening: .keptCopies)
            #endif
        }
    }

    /// A button titled `title`.
    private func button(_ title: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) { Text(title).rowText() }
    }

    /// A button titled `title` that opens `panel`, where VoiceOver comes back to.
    private func button(_ title: String, opening panel: Panel) -> some View {
        button(title) { open(panel) }
            .disabled(isBusy)
            #if os(iOS)
            .accessibilityFocused($focus, equals: panel.row)
            #endif
    }

    // MARK: - VoiceOver's Landing

    /// The row VoiceOver lands on as the sheet opens: the voice, or an
    /// audiobook's speed. None without any voice.
    private var landing: Row? {
        if isAudioBook { return .slider(.audioSpeed) }
        return model.hasNoVoices ? nil : .voice
    }

    /// What marks the control of `row`, if it is the one VoiceOver lands on.
    private func landingMark(on row: Row) -> some ViewModifier {
        #if os(iOS)
        PhoneLandingMark(focus: $focus, row: row, shown: openingRow, isTarget: row == landing)
        #else
        InitialVoiceOverFocusModifier(isTarget: row == landing, returnsVoiceOverOnClose: true)
        #endif
    }

    // MARK: - The Sheets Over This One

    /// Opens `panel`.
    private func open(_ panel: Panel) {
        lastOpened = panel
        opened = panel
    }

    /// What `panel` shows: the text fields of the book's details, or its kept
    /// copies.
    @ViewBuilder
    private func panel(_ panel: Panel) -> some View {
        switch panel {
        case .editDetails:
            #if os(iOS)
            PhoneBookDetailsEditor(book: model.book, library: model.library, info: model.info)
                .environment(\.bookDetailsConfirmations, confirmations)
            #else
            BookDetailsEditor(model: model)
            #endif
        case .keptCopies:
            #if os(iOS)
            PhoneKeptCopies(book: model.openedBook, library: model.library)
            #else
            KeptCopiesSheet(book: model.openedBook, library: model.library)
            #endif
        }
    }

    /// The sheet over this one has closed. Its row can have gone, with the last
    /// kept copy. On the Mac the closed sheet sees VoiceOver back itself.
    private func panelClosed() {
        guard let row = lastOpened?.row else { return }
        Task {
            if row == .keptCopies { await model.countKeptCopies() }
            #if os(iOS)
            if row != .keptCopies || model.keptCopies != nil { PhoneListFocus.focus(row, state: $focus) }
            #endif
        }
    }
}

#if os(iOS)
/// Marks the control that VoiceOver lands on as a list opens, and tells `shown`
/// when the list shows it.
private struct PhoneLandingMark: ViewModifier {
    let focus: AccessibilityFocusState<BookSettingsLayout.Row?>.Binding
    let row: BookSettingsLayout.Row
    let shown: VoiceOverLandingRow
    let isTarget: Bool

    func body(content: Content) -> some View {
        content.accessibilityFocused(focus, equals: row).voiceOverLandingRow(shown, isTarget: isTarget)
    }
}
#endif

/// Book Settings over its reader, which is its only input: the sheet draws
/// again when what it shows changes, and not with each of the reader's
/// publishes, about one a second while it plays (PERF30).
struct ReaderBookSettingsSheet: SheetOverOneReader {
    let viewModel: ReaderViewModel
    /// Pauses the book that plays for Preview Voice, on the iPhone.
    var pauseBook: VoicePreview.PauseBook?

    var body: some View {
        BookSettingsSheet(BookSettingsModel(
            book: viewModel.book, library: viewModel.libraryViewModel, settings: viewModel.settingsViewModel,
            reader: viewModel, pauseBook: pauseBook
        ))
    }
}
