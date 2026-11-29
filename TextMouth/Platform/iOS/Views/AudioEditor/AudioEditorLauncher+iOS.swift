// The iPhone's way into the audio editor (FR53, phase E1). The steps of
// opening are shared with the Mac (`AudioEditorLauncher.open`, in
// AudioEditorOpening.swift); what the phone does at each step is the hub's
// (`PhoneAudioEditorHub`, `AudioEditorLauncher.Services.phone(_:)`).
import UIKit

extension AudioEditorLauncher {
    /// The app's way in, as shared views call it on either platform: opens
    /// the editor on `book`, in `library`. A phone has one window, so
    /// `window` only names where the request came from; the editor's screen
    /// is presented over everything by the root.
    static func edit(_ book: Book, in library: LibraryViewModel, from window: PlatformWindow?) {
        let hub = PhoneAudioEditorHub.shared
        Task {
            _ = await open(book, in: library, from: window, controller: hub, services: .phone(hub))
        }
    }
}
