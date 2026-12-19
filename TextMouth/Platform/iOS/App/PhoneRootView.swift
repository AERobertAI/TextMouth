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
    /// publishes at every checkpoint of a playing book: only the alert's own
    /// modifier does (the slices' rule, from the engineering review's F11).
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
                        PhoneLibrarySearchView(model: model.librarySearch)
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
                    }
                }
        }
        .modifier(PhoneLibraryErrorAlert(library: model.library))
        .phoneImportPresentations(model)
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
/// one part of the root that observes the library, so that a change of the
/// library redraws the alert alone, never the navigation stack under it.
private struct PhoneLibraryErrorAlert: ViewModifier {
    /// The library whose errors the alert says.
    @ObservedObject var library: LibraryViewModel

    func body(content: Content) -> some View {
        content
            .alert(library.errorTitle ?? PhoneAppWording.errorTitle, isPresented: $library.showError) {
                Button(PhoneAppWording.errorDismiss, role: .cancel) {}
            } message: {
                Text(library.errorMessage ?? PhoneAppWording.unknownError)
            }
    }
}

/// An alert over the navigation stack keeps its own data and actions,
/// but waits for the same turn as the library alert (B101, B115). Alerts
/// inside a sheet already have the screen through that sheet.
private struct PhoneAlertTurn<Content: View>: View {
    @Binding var requested: Bool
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
        .onDisappear {
            isVisible = false
            library.requestPhoneAlert(id, showing: false)
        }
    }
}

extension View {
    /// A root alert whose buttons and message use the original payload.
    func phoneAlert<Item, Actions: View, Message: View>(
        _ title: String, isPresented: Binding<Bool>, presenting item: Item?,
        @ViewBuilder actions: @escaping (Item) -> Actions,
        @ViewBuilder message: @escaping (Item) -> Message
    ) -> some View {
        PhoneAlertTurn(requested: isPresented) { turn in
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
