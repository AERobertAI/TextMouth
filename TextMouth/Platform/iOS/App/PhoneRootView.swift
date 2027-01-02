import SwiftUI

/// The root of the iPhone app's window: the one navigation stack, bound to the
/// model's path, and what is presented over every screen, each slice's in a
/// modifier of its own file, so that this view is edited again only for its
/// first screen.
///
/// Its first screen is the Library at the top of the Folders view
/// (`PhoneLibraryView`), and a folder pushed on the path is the same view at
/// that folder.
struct PhoneRootView: View {
    /// The app's one model, whose path the stack binds to.
    @ObservedObject private var model: PhoneAppModel
    /// The owner of the readers. Only its own published values change, so this
    /// view never hears a reader's place move.
    @ObservedObject private var session: PhoneSession

    /// A root view over `model`. It doesn't observe the library, which
    /// publishes at every checkpoint of a playing book. Only the alert and
    /// recovery modifiers observe it (the slices' rule, from the engineering review's F11).
    init(model: PhoneAppModel) {
        self.model = model
        session = model.session
    }

    var body: some View {
        NavigationStack(path: $model.path) {
            PhoneLibraryView(model: model, location: Self.libraryTop)
                .navigationDestination(for: PhoneRoute.self) { route in
                    switch route {
                    case .reader:
                        PhoneReaderView(session: session)
                    case .folder(let path):
                        PhoneLibraryView(model: model, location: LibraryLocation(category: .folders, folderPath: path))
                    case .librarySearch:
                        // The app's one model, so the results are there
                        // again after a book, and after Back and return.
                        PhoneLibrarySearchView(model: model.librarySearch, rowLeft: $model.searchRowLeft)
                    case .settings:
                        // Preview Voice asks the audio session first, then
                        // pauses the book that plays, whichever reader it is
                        // in, and plays it on after.
                        PhoneSettingsView(
                            settings: model.settings,
                            pauseBookForPreview: { [session] in session.pauseBookForPreview() },
                            audioMayStart: { PhoneAudioSession.shared.audioMayStart() },
                            // The Feeds section's commands work on this library's feeds (FR53, phase F4).
                            library: model.library
                        )
                        .environmentObject(model.soundEffects)
                    }
                }
        }
        .modifier(PhoneLibraryErrorAlert(library: model.library))
        // Once for the app, over whichever screen shows.
        .modifier(PhoneIndexRecoveryPresenter(library: model.library, sheet: $model.indexRecoverySheet) { model.indexRecoverySheetClosed() })
        .phoneImportPresentations(model)
        .modifier(PhoneTemporaryBookQuestion(session: session))
        .phoneFeedPresentations(model)
        .phoneRecordingPresentations(model)
        .phoneAudioEditorPresentations()
        .phoneFileEditorPresentations()
        .phoneTranscriptionPresentations(model)
        .phoneReopening(model)
        .task {
            model.startAfterFirstWindow()
        }
    }

    /// Where the app opens: the top of the Folders view.
    private static let libraryTop = LibraryLocation(category: .folders, folderPath: "")
}

/// The Mac's alert for what the library reports, as ContentView shows it. The
/// modifier observes the library directly, so that a change of the
/// library redraws the alert alone, never the navigation stack under it.
private struct PhoneLibraryErrorAlert: ViewModifier {
    /// The library whose errors the alert says.
    @ObservedObject var library: LibraryViewModel

    func body(content: Content) -> some View {
        // Files another app sent that stay here, though not in the library (B274).
        let files = library.errorFiles
        content
            .alert(library.errorTitle ?? PhoneAppWording.errorTitle, isPresented: .droppingRepeats(library, \.showError)) {
                if files.isEmpty {
                    Button(CommonWording.ok, role: .cancel) {}
                } else {
                    Button(LibraryIndexRecoveryText.tryAgainTitle) { PhoneImportCopier.shared.tryAgain(files) }
                    Button(RecentlyDeletedWording.remove, role: .destructive) { PhoneImportCopier.shared.removeSentFiles(files) }
                    Button(PhoneImportWording.keep, role: .cancel) { PhoneImportCopier.shared.keepSentFiles() }
                }
            } message: {
                Text(PhoneImportWording.alertMessage(
                    library.errorMessage ?? PhoneAppWording.unknownError, keeping: files.map(\.lastPathComponent)
                ))
            }
    }
}

/// An alert over the navigation stack keeps its own data and actions,
/// but waits for the same turn as the library alert (B101, B115). Alerts
/// inside a sheet already have the screen through that sheet.
private struct PhoneAlertTurn<Content: View>: View {
    @Binding var requested: Bool
    /// What the alert is about, where the next question can follow an
    /// answer at once. Each then has a turn of its own, so that none is
    /// asked for while the alert before it still closes.
    var subject: AnyHashable?
    @ViewBuilder let content: (Binding<Bool>) -> Content
    @State private var id = UUID()
    @State private var hasTurn = false
    @State private var isVisible = false

    /// Subscribe only to changes of presenter. Observing all of the
    /// library here would redraw every screen at each playback checkpoint.
    var body: some View {
        let library = TextMouthAppDelegate.model.library
        content(Binding(
            get: { hasTurn && requested },
            set: { if !$0 && hasTurn { requested = false } }
        ))
        .onReceive(library.$phoneAlertPresenter) { owner in
            hasTurn = owner == id
        }
        .onAppear {
            isVisible = true
            if requested { library.requestPhoneAlert(id, showing: true) }
        }
        .onChange(of: requested) { _, showing in
            if isVisible { library.requestPhoneAlert(id, showing: showing) }
        }
        .onChange(of: subject) { answered, next in
            guard isVisible, answered != nil, next != nil else { return }
            library.requestPhoneAlert(id, showing: false)
            library.requestPhoneAlert(id, showing: true)
        }
        .onDisappear {
            isVisible = false
            library.requestPhoneAlert(id, showing: false)
        }
    }
}

extension View {
    /// A root alert whose buttons and message use the original payload.
    /// One that asks question after question says what each is about
    /// (`PhoneAlertTurn.subject`).
    func phoneAlert<Item, Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, presenting item: Item?, about subject: AnyHashable? = nil,
        @ViewBuilder actions: @escaping (Item) -> Actions,
        @ViewBuilder message: @escaping (Item) -> Message
    ) -> some View {
        PhoneAlertTurn(requested: isPresented, subject: subject) { turn in
            self.alert(title, isPresented: turn, presenting: item, actions: actions, message: message)
        }
    }

    /// A root alert with no separate payload, such as a Settings failure.
    func phoneAlert<Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>,
        @ViewBuilder actions: @escaping () -> Actions,
        @ViewBuilder message: @escaping () -> Message
    ) -> some View {
        PhoneAlertTurn(requested: isPresented) { turn in
            self.alert(title, isPresented: turn, actions: actions, message: message)
        }
    }
}

/// The root owns presentation independently of the list, whose first row
/// may be off screen or hidden by a reopened reader.
private struct PhoneIndexRecoveryPresenter: ViewModifier {
    @ObservedObject var library: LibraryViewModel
    @Binding var sheet: PhoneIndexRecovery
    let closed: () -> Void

    /// Swiping away the sheet takes exactly the Continue Reading path.
    func body(content: Content) -> some View {
        let presented = Binding(
            get: { sheet.isPresented(in: library) },
            set: { if !$0 { sheet.dismiss(in: library) } }
        )
        content.sheet(isPresented: presented, onDismiss: closed) {
            PhoneIndexRecoveryContents(library: library, sheet: $sheet)
        }
    }
}

/// Read the current failure inside the presentation, so Try Again can
/// replace the reason and saved copy while the sheet stays on screen.
private struct PhoneIndexRecoveryContents: View {
    @ObservedObject var library: LibraryViewModel
    @Binding var sheet: PhoneIndexRecovery
    /// Where VoiceOver's focus goes once the options have given way to the result.
    private enum Focus: Hashable, Sendable { case result }
    @AccessibilityFocusState private var focus: Focus?

    /// On success replace the options with a focusable, scrollable result.
    /// Closing this message cannot repeat the successful command.
    var body: some View {
        if let result = sheet.result {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(result.message)
                        .phoneWholeWords()
                        .accessibilityFocused($focus, equals: .result)
                    PhoneActionButton(title: CommonWording.close, action: close)
                        .keyboardShortcut(.phoneCancelButton)
                }
                .padding()
            }
            .phoneSheetEscape { close() }
            .onAppear { PhoneListFocus.focus(Focus.result, state: $focus) }
        } else if let recovery = library.indexRecovery {
            LibraryIndexRecoverySheet(
                recovery: recovery,
                onTryAgain: { sheet.choose(.tryAgain, in: library) },
                onRebuild: { sheet.choose(.rebuild, in: library) },
                onContinue: close,
                attempt: sheet.attempt
            )
        }
    }

    /// Dismiss only the presentation, leaving the library as it stands.
    private func close() {
        sheet.dismiss(in: library)
    }
}
