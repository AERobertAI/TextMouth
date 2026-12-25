import SwiftUI

/// Which element of the New Recording screen VoiceOver's focus is asked onto.
enum PhoneRecordElement: Hashable, Sendable {
    /// The Microphone row, where the screen opens, and where its list of
    /// microphones returns.
    case microphone
    /// The Save in row, where its list of folders returns.
    case folder
    /// One of the recordings left behind, by its file: the first is where a
    /// screen launch opened on them starts.
    case recovered(URL)

    /// Only a launch recovering a take starts anywhere other than Microphone.
    static func opening(_ recovered: URL?) -> Self {
        recovered.map(Self.recovered) ?? .microphone
    }
}

/// The iPhone's New Recording screen (FR53, phases R1 and R2), a sheet over
/// the Mac's `RecordingWindowModel`, in the Mac's words (`RecordingWording`).
///
/// VoiceOver's order: the heading "New Recording", then Close; the recordings
/// left behind, when there are any, under their own heading; Microphone,
/// Title, and Save in; Record, which becomes Pause and then Resume, Stop,
/// which saves the audiobook, and Add Marker; the elapsed time and the level;
/// the level switch and interval, the sentence saying what is happening; and, once saved, Open in Reader.
///
/// - **Automatic levels are opt-in.** The elapsed time is an
///   element whose value VoiceOver reads when the listener moves to it. The
///   level is a button whose value is the level, and pressing it says the
///   level on a suitable route. Each change of state is said once,
///   through the model's announcements.
/// - **The screen is redrawn once a second at most while recording.** The
///   recorder reads the time and level ten times a second; only the drawn
///   meter, which VoiceOver never meets, follows that (`PhoneRecordLevelMeter`).
///   The rest follows the model's once-a-second readings and the recorder's
///   changes of state, so VoiceOver's elements are not rebuilt under it.
/// - **Choices are lists of the app's own** (`PhoneChoiceSheet`), never a
///   menu, which would not return VoiceOver's focus.
/// - **A recording left behind** is one element: pressing it saves it as an
///   audiobook, and its Discard is in the Actions rotor (and a swipe).
/// - **The magic tap** (a two-finger double tap) does what the first button
///   does: Record, Pause, or Resume. The app's window hears it
///   (`MagicTapWindow`), as it hears the one that plays a book.
/// - **Closing** asks first while a take is under way or unsaved, in the
///   Mac's question, and the sheet cannot be swiped away then.
struct PhoneRecordSheet: View {
    /// What the screen shows and does.
    @ObservedObject var model: RecordingWindowModel
    /// Where the recorder is, kept here so the buttons follow each change of
    /// its state at once, without the screen observing its every reading.
    @State private var recorderState: RecordingService.State
    /// Takes the sheet away, once nothing would be lost.
    let onClose: @MainActor () -> Void

    /// The recorder, whose state the buttons read as the screen is drawn.
    private var service: RecordingService { model.service }

    /// Where VoiceOver's focus is asked to go.
    @AccessibilityFocusState private var focus: PhoneRecordElement?
    @State private var openingRow = VoiceOverLandingRow()
    private var openingFocus: PhoneRecordElement { .opening(model.recoveredTakeFocusedAtOpen) }
    /// Whether the list of microphones is showing.
    @State private var isChoosingMicrophone = false
    /// Whether the list of folders is showing.
    @State private var isChoosingFolder = false
    /// Whether the question asked before closing is showing.
    @State private var isAskingToClose = false

    /// The screen for `model`, which `onClose` takes away.
    init(model: RecordingWindowModel, onClose: @escaping @MainActor () -> Void) {
        self.model = model
        _recorderState = State(initialValue: model.service.state)
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if !model.recoveredTakes.isEmpty {
                        recoveredSection
                    }
                    detailsSection
                    controlsSection
                    statusSection
                }
                // The recorder publishes its state as it is about to change:
                // keeping the new state redraws the buttons once it has.
                .phoneShortcuts(recordingShortcuts)
                .onReceive(model.service.$state) { recorderState = $0 }
                .navigationTitle(RecordingWording.windowTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // A take starting, ending, or being saved is waited out.
                    PhoneSheetButton(title: PhoneAppWording.close, isEnabled: !model.isSettling) { close() }
                }
                // A take is never lost to a swipe: Close asks first.
                .interactiveDismissDisabled(model.closeNeed != .nothing || model.isSettling)
                .sheet(isPresented: $isChoosingMicrophone, onDismiss: {
                    PhoneListFocus.focus(PhoneRecordElement.microphone, proxy: proxy, state: $focus)
                }) {
                    PhoneChoiceSheet(
                        title: RecordingWording.microphoneLabel,
                        choices: model.devices.map { PhoneChoice(id: $0.id, label: $0.name) },
                        selected: model.selectedDeviceID
                    ) { id in
                        model.chooseDevice(id)
                    }
                }
                .sheet(isPresented: $isChoosingFolder, onDismiss: {
                    PhoneListFocus.focus(PhoneRecordElement.folder, proxy: proxy, state: $focus)
                }) {
                    PhoneChoiceSheet(
                        title: RecordingWording.folderLabel,
                        choices: model.folders.map { PhoneChoice(id: $0, label: RecordingWording.folderName($0)) },
                        selected: model.folderPath
                    ) { path in
                        model.folderPath = path
                    }
                }
                .alert(
                    closeQuestion?.title ?? "",
                    isPresented: $isAskingToClose,
                    presenting: closeQuestion
                ) { question in
                    closeAnswers(to: question)
                } message: { question in
                    Text(question.explanation)
                }
                .onAppear { proxy.scrollTo(openingFocus) }
                .voiceOverLands(on: openingFocus, $focus, row: openingRow) { proxy.scrollTo(openingFocus) }
            }
        }
        .phoneSheetEscape(perform: close)
    }

    // MARK: - Recordings Left Behind

    /// The takes recordings left behind, first on the screen, under their
    /// heading. Each is one element named for when it was recorded and how
    /// long it lasts.
    private var recoveredSection: some View {
        Section {
            ForEach(model.recoveredTakes) { recovered in
                recoveredRow(recovered)
                    .accessibilityFocused($focus, equals: .recovered(recovered.id))
                    .voiceOverLandingRow(openingRow, isTarget: openingFocus == .recovered(recovered.id))
                    .id(PhoneRecordElement.recovered(recovered.id))
            }
        } header: {
            Text(RecordingWording.recoveredHeading)
                .phoneSecondaryText()
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// One take left behind. Pressing it saves it as an audiobook, and
    /// Discard is its swipe action, which VoiceOver lists in the Actions
    /// rotor. A take that holds no sound cannot be saved, so pressing it
    /// discards it, and its label says so.
    @ViewBuilder
    private func recoveredRow(_ recovered: RecoveredTake) -> some View {
        let take = RecordingWording.recoveredTake(startedAt: recovered.startedAt, duration: recovered.duration)
        if recovered.take == nil {
            Button(role: .destructive) {
                model.discardRecovered(recovered)
            } label: {
                Text(RecordingWording.discardRecoveredLabel(take))
                    .phonePrimaryText()
                    .phoneWholeWords()
            }
            .disabled(!model.canHandleRecoveredTakes)
            .accessibilityLabel(RecordingWording.discardRecoveredLabel(take))
            .accessibilityHint(RecordingWording.discardRecoveredHint)
        } else {
            Button {
                Task { await model.saveRecovered(recovered) }
            } label: {
                Text(RecordingWording.saveRecoveredLabel(take))
                    .phonePrimaryText()
                    .phoneWholeWords()
            }
            .disabled(!model.canHandleRecoveredTakes)
            .accessibilityLabel(RecordingWording.saveRecoveredLabel(take))
            .accessibilityHint(RecordingWording.saveRecoveredHint)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(RecordingWording.discardRecoveredTitle, role: .destructive) {
                    model.discardRecovered(recovered)
                }
                .disabled(!model.canHandleRecoveredTakes)
            }
        }
    }

    // MARK: - Microphone, Title, and Folder

    /// The Microphone row, the Title field, and the Save in row.
    private var detailsSection: some View {
        Section {
            Button {
                isChoosingMicrophone = true
            } label: {
                PhoneValueRow(name: RecordingWording.microphoneLabel, value: microphoneName)
            }
            // It cannot change while a take is under way.
            .disabled(model.devices.isEmpty || service.isRecording || service.state == .starting || model.isSaving)
            .accessibilityLabel(RecordingWording.microphoneLabel)
            .accessibilityValue(microphoneName)
            .accessibilityHint(RecordingWording.microphoneHint())
            .accessibilityFocused($focus, equals: .microphone)
            .voiceOverLandingRow(openingRow, isTarget: openingFocus == .microphone)
            .id(PhoneRecordElement.microphone)

            TextField(RecordingWording.titleLabel, text: $model.title)
                .submitLabel(.done)
                .disabled(model.isSaving)
                .accessibilityLabel(RecordingWording.titleLabel)
                .accessibilityHint(RecordingWording.titleHint)

            Button {
                isChoosingFolder = true
            } label: {
                PhoneValueRow(name: RecordingWording.folderLabel, value: RecordingWording.folderName(model.folderPath))
            }
            .disabled(model.isSaving)
            .accessibilityLabel(RecordingWording.folderLabel)
            .accessibilityValue(RecordingWording.folderName(model.folderPath))
            .accessibilityHint(RecordingWording.folderHint)
            .accessibilityFocused($focus, equals: .folder)
            .id(PhoneRecordElement.folder)
        }
    }

    /// The name of the microphone a recording uses, or that none is connected.
    private var microphoneName: String {
        model.selectedDevice?.name ?? RecordingWording.noMicrophone
    }

    // MARK: - Record, Stop, Add Marker, Time, and Level

    /// Record (which becomes Pause, then Resume), Stop, Add Marker, the
    /// elapsed time, and the level.
    private var controlsSection: some View {
        Section {
            PhoneActionButton(title: primary.title) {
                Task { await model.recordOrTogglePause() }
            }
            .accessibilityHint(primary.hint, naming: primary.action)
            .disabled(!primary.isEnabled)

            PhoneActionButton(title: RecordingWording.stopTitle) {
                Task { await model.stop() }
            }
            .accessibilityHint(RecordingWording.stopHint(key: nil), naming: .recordingStop)
            .disabled(!model.canStop)

            PhoneActionButton(title: RecordingWording.addMarkerTitle) {
                Task { await model.addMarker() }
            }
            .accessibilityHint(RecordingWording.addMarkerHint, naming: .recordingAddMarker)
            .disabled(!model.canAddMarker)

            // Read when the listener moves to it; never spoken by itself.
            Text(RecordingWording.elapsedText(model.elapsed))
                .monospacedDigit()
                .phonePrimaryText()
                .accessibilityLabel(RecordingWording.elapsedLabel)
                .accessibilityValue(RecordingWording.elapsedValue(model.elapsed))

            // Its value is the level; pressing it says the level as it is now.
            Button {
                model.speakCurrentLevel()
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(RecordingWording.levelText(model.levels))
                        .phonePrimaryText()
                        .phoneWholeWords()
                    // For sight alone: the words above say the same.
                    PhoneRecordLevelMeter(service: model.service)
                }
            }
            .accessibilityLabel(RecordingWording.levelLabel)
            .accessibilityValue(RecordingWording.levelValue(model.levels))

            // Also reachable with spoken hints turned off or on a braille display.
            if model.skippedLevel {
                PhoneReadableCaption(RecordingWording.levelSkipped)
            }
            PhoneSwitchRow(
                item: PhoneSettingsSwitch(
                    title: RecordingWording.announceLevelTitle(seconds: model.levelAnnouncementInterval),
                    hint: RecordingWording.announceLevelPhoneHint,
                    showsHintAsCaption: true
                ),
                isOn: $model.announcesLevel
            )
            // Like the Mac, keep the interval adjustable even with the switch off.
            PhoneStepperRow(
                adjustment: .levelInterval,
                value: Binding(
                    get: { Double(model.levelAnnouncementInterval) },
                    set: { model.levelAnnouncementInterval = Int($0.rounded()) }
                )
            )
        }
    }

    /// The controller clears its screen as dismissal begins. A queued
    /// action belongs only to the recording sheet that received the key.
    private var acceptsRecordingKeys: Bool {
        RecordingWindowController.shared.screen?.model === model
            && !isChoosingFolder && !isChoosingMicrophone && !isAskingToClose
    }

    /// The two keys for the primary button never substitute for each
    /// other. Pause cannot accidentally start a fresh recording.
    private var recordingShortcuts: PhoneShortcuts {
        PhoneShortcuts(kind: .recording, actions: PhoneShortcuts.recording, available: {
            acceptsRecordingKeys
        }) { action in
            guard canRun(action) else { return nil }
            return {
                Task { @MainActor in
                    guard canRun(action) else { return }
                    switch action {
                    case .recordingRecord: await model.record()
                    case .recordingPauseOrResume: await model.togglePause()
                    case .recordingStop: await model.stop()
                    case .recordingAddMarker: await model.addMarker()
                    default: break
                    }
                }
            }
        }
    }

    /// The service may have stopped before the task gets its turn.
    private func canRun(_ action: ShortcutAction) -> Bool {
        Self.enabled(action, onScreen: acceptsRecordingKeys, canRecord: model.canRecord, canPause: model.canPause,
                     canStop: model.canStop, canMark: model.canAddMarker)
    }

    /// Match each key to its own button, including the two primary states.
    static func enabled(_ action: ShortcutAction, onScreen: Bool, canRecord: Bool,
                        canPause: Bool, canStop: Bool, canMark: Bool) -> Bool {
        guard onScreen else { return false }
        return switch action {
        case .recordingRecord: canRecord
        case .recordingPauseOrResume: canPause
        case .recordingStop: canStop
        case .recordingAddMarker: canMark
        default: false
        }
    }

    /// The first button as it stands.
    private var primary: PrimaryButton {
        Self.primary(in: recorderState, device: model.selectedDevice?.name, canRecord: model.canRecord)
    }

    /// The first button's title, its hint, the action whose keys do the same
    /// now, which end the hint (B200), and whether it can be pressed.
    typealias PrimaryButton = (title: String, hint: String, action: ShortcutAction, isEnabled: Bool)

    /// The first button in the recorder's `state`: Record while nothing
    /// records, Pause while recording, and Resume while paused, each with the
    /// Mac's hint. `device` is the microphone's name.
    static func primary(in state: RecordingService.State, device: String?, canRecord: Bool) -> PrimaryButton {
        switch state {
        case .recording:
            return (RecordingWording.pauseTitle, RecordingWording.pauseHint(key: nil), .recordingPauseOrResume, true)
        case .paused:
            return (RecordingWording.resumeTitle, RecordingWording.resumeHint(key: nil), .recordingPauseOrResume, true)
        default:
            return (RecordingWording.recordTitle, RecordingWording.recordHint(device: device, key: nil), .recordingRecord, canRecord)
        }
    }

    // MARK: - What Is Happening

    /// The sentence saying what is happening, in words, and what can be done
    /// once a take has ended: open the saved book, save again or discard a
    /// take that could not be saved, or open Settings after a no.
    private var statusSection: some View {
        Section {
            Text(model.status)
                .phonePrimaryText()
                .phoneWholeWords()
            switch model.phase {
            case .saved:
                PhoneActionButton(title: RecordingWording.openInReaderTitle) {
                    model.openInReader()
                }
            case .saveFailed:
                PhoneActionButton(title: RecordingWording.saveAgainTitle) {
                    Task { await model.saveAgain() }
                }
                .accessibilityHint(RecordingWording.saveAgainHint)
                PhoneActionButton(title: RecordingWording.discardTitle, role: .destructive) {
                    Task { await model.discard() }
                }
                .accessibilityHint(RecordingWording.discardHint)
            case .recordingControls, .saving:
                EmptyView()
            }
            if model.offersPrivacySettings {
                PhoneActionButton(title: RecordingWording.privacySettingsTitle) {
                    model.openPrivacySettings()
                }
                .accessibilityHint(RecordingWording.privacySettingsHint())
            }
        }
    }

    // MARK: - Closing

    /// The question closing needs answered first, now; nil when it needs none.
    private var closeQuestion: CloseQuestion? {
        CloseQuestion(need: model.closeNeed)
    }

    /// Close: asks first while a take is under way or could not be saved,
    /// and otherwise takes the sheet away.
    private func close() {
        // The scrub and Escape must also wait out a disabled Close button.
        guard !model.isSettling, !isAskingToClose else { return }
        if closeQuestion == nil {
            onClose()
        } else {
            isAskingToClose = true
        }
    }

    /// The answers to the close question, the Mac's three: the save answer,
    /// which stops and saves the take, Discard, which deletes it, and Cancel,
    /// which keeps recording. The sheet goes once the take is dealt with; a
    /// save that fails leaves it open to say why.
    @ViewBuilder
    private func closeAnswers(to question: CloseQuestion) -> some View {
        Button(question.saveButton) {
            Task {
                await model.stopAndSave()
                if model.closeNeed == .nothing { onClose() }
            }
        }
        Button(RecordingWording.discardButton, role: .destructive) {
            Task {
                await model.discard()
                if model.closeNeed == .nothing { onClose() }
            }
        }
        Button(RecordingWording.cancelButton, role: .cancel) {}
    }
}

/// The drawn level meter of the New Recording screen, for sighted helpers:
/// the one part of the screen that follows the recorder's ten readings a
/// second, in a view of its own so nothing else is redrawn with it. VoiceOver
/// never meets it (`RecordingLevelMeter` is hidden from it): the Level
/// button's words say the same.
private struct PhoneRecordLevelMeter: View {
    /// The recorder, whose levels are drawn.
    @ObservedObject var service: RecordingService

    var body: some View {
        RecordingLevelMeter(levels: service.isRecording ? service.levels : nil)
    }
}
