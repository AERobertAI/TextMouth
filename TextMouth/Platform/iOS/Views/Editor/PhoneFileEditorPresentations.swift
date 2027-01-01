import Combine
import SwiftUI
import UIKit

/// What the iPhone's editor presents over every screen (FR84): its one
/// screen, which covers everything until Save takes the text or Cancel
/// closes it. The Mac opens the text in another app; the phone has one
/// window, so the root shows the screen the hub publishes
/// (`PhoneFileEditorHub`), as it shows the audio editor's, and a menu only
/// hands its book to the hub. The Clean Up sheet shows the editor of its
/// rules over itself.
struct PhoneFileEditorPresentations: ViewModifier {
    /// Whether this is over the Clean Up sheet, and not the root.
    private let overCleanUpSheet: Bool
    /// What is presented.
    @ObservedObject private var hub: PhoneFileEditorHub

    /// The presentations of the app's hub, over the Clean Up sheet or the root.
    init(overCleanUpSheet: Bool) {
        self.overCleanUpSheet = overCleanUpSheet
        hub = PhoneFileEditorHub.shared
    }

    func body(content: Content) -> some View {
        content
            // The editor. It is closed only by its own Save and Cancel, which asks about changes first: the binding
            // never closes it.
            .fullScreenCover(item: editorScreen, onDismiss: hub.screenDismissed) { model in
                PhoneFileEditorView(model: model)
            }
    }

    /// The editor's screen, to read: the hub alone opens and closes it.
    private var editorScreen: Binding<PhoneFileEditorModel?> {
        Binding(get: { hub.screen(overCleanUpSheet: overCleanUpSheet) }, set: { _ in })
    }
}

extension View {
    /// The editor's presentations, over this view: the root, or the Clean Up
    /// sheet.
    func phoneFileEditorPresentations(overCleanUpSheet: Bool = false) -> some View {
        modifier(PhoneFileEditorPresentations(overCleanUpSheet: overCleanUpSheet))
    }
}

// MARK: - Joining the Hub to the App

/// Gives the editor's hub what the iPhone app has for it, once, at launch
/// (FR84): the session's readers, to pause the book that plays; the
/// reader's focus registry, to give VoiceOver's focus back to Book Actions;
/// the device's drafts, with the moment TextMouth goes to the background, to
/// keep an edit's unsaved changes through iOS ending the app; and, for a
/// manifest edited elsewhere, whether TextMouth is active, so that what a
/// look found is said only to someone there to hear it.
@MainActor
enum PhoneFileEditorWiring {
    /// The subscription to the editors that close, kept for the app's life.
    private static var closings: AnyCancellable?

    /// Joins the app's hub to `model`.
    static func install(on model: PhoneAppModel) {
        let hub = PhoneFileEditorHub.shared
        hub.confirmations = model.screenConfirmations
        let session = model.session
        // Paused and left paused: nobody types while a book speaks, and an edit taken would start its speech again.
        hub.pausePlayingBook = { [weak session] in _ = session?.pauseBookForPreview() }
        // Unsaved changes are kept on this device, and written before the app is in the background, where iOS may end
        // it without a word: the scene delegate holds a background task around these handlers.
        hub.drafts = .shared
        #if DEBUG
        // The interface test interrupts a large paste without asking a
        // keyboard to type megabytes. Only its private launch can do this.
        let environment = ProcessInfo.processInfo.environment
        if PhoneLaunchRequest.runsInSandbox(environment), environment["TEXTMOUTH_UI_LARGE_EDITOR_DRAFT"] == "1" {
            let text = String(repeating: "a", count: PhoneFileEditorLimits.largestTextBytes + 1)
            hub.drafts?.keep(text, openedDigest: "original", for: .interfaceText)
        }
        #endif
        model.lifeCycle.onDidEnterBackground { PhoneFileEditorHub.shared.keepDraftNow() }
        NewFromTextModel.install(on: model.lifeCycle)
        // What a look at a manifest edited elsewhere found is said while TextMouth is active, and kept until then
        // otherwise, as the Mac keeps it (`PackageFileEditing.announce`).
        let manifests = PhoneBookManifestEditing.shared
        manifests.isAppActive = { UIApplication.shared.applicationState == .active }
        model.lifeCycle.onDidBecomeActive { manifests.announcePending() }
        // An editor asked for in the reader's Book Actions gives focus back to Book Actions: covers don't return focus
        // by themselves, and the menu's item is no longer on screen. The Library's rows and Settings take their own.
        closings = hub.closed
            .filter { $0.origin == .reader }
            .sink { _ in
                PhoneFocusRegistry.shared.returnVoiceOver(to: .bookActions)
            }
        lookForTrackFolders(in: model.library)
    }

    /// The subscriptions that look for folders of tracks, kept for the
    /// app's life.
    private static var trackFolderLooks = Set<AnyCancellable>()

    /// Keeps the app's store of the audiobooks that play a folder of tracks
    /// (`TrackFolderBooks`) current on the iPhone, as the Mac's Library
    /// window does: looked for off the main thread as the app starts, as the
    /// number of books changes, and as TextMouth becomes active. A Library
    /// row offers Edit Manifest… by it.
    private static func lookForTrackFolders(in library: LibraryViewModel) {
        let look: @MainActor () -> Void = { [weak library] in
            guard let library else { return }
            Task { await TrackFolderBooks.shared.refresh(library.library.books) }
        }
        // The library sends the new value before storing it. Read the books a turn of the main queue later.
        library.libraryPublisher
            .map(\.books.count)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { look() } }
            .store(in: &trackFolderLooks)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { look() } }
            .store(in: &trackFolderLooks)
    }
}

// MARK: - The Reader's Book Actions

extension PhoneBookEditCommand {
    /// The items the reader's Book Actions menu shows for `reader`'s book
    /// (FR84): Edit Text… and Edit Manifest…, each only for a book the Mac
    /// offers its command for, and each opening the editor over the reader.
    @MainActor
    static func menuItems(for reader: ReaderViewModel) -> [UIMenuElement] {
        commands(for: reader).map { command in
            UIAction(title: command.title) { _ in
                // On the next turn, once the menu has begun to close.
                Task { @MainActor in
                    let library = reader.libraryViewModel
                    let book = library.bookByID(reader.book.id) ?? reader.book
                    await PhoneFileEditorHub.shared.perform(command, on: book, in: library, from: .reader)
                }
            }
        }
    }
}

// MARK: - Settings

/// The Edit Interface Text… button of the iPhone's Settings (FR84), beside
/// Export Interface Text…: the Mac's button, under the Mac's name. It opens
/// the person's own lines in the editor, and takes VoiceOver's focus back
/// as the editor closes.
struct PhoneEditInterfaceTextButton: View {
    /// Whether the button has VoiceOver's focus.
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        PhoneActionButton(title: InterfaceTextOverridesWording.editTitle) {
            Task { await PhoneFileEditorHub.shared.editInterfaceText() }
        }
        .accessibilityHint(PhoneFileEditorWording.editInterfaceTextHint)
        .accessibilityFocused($isFocused)
        .onReceive(PhoneFileEditorHub.shared.closed) { closing in
            guard closing.kind == .interfaceText else { return }
            PhoneListFocus.focus($isFocused)
        }
    }
}
