import AppKit
import SwiftUI

/// Opens the system's sharing picker for the files an export just wrote (FR72), from the Export button: a menu of
/// AirDrop, Messages, Mail, and the other services, which the keyboard and VoiceOver operate as any menu. It sits
/// behind the button as an invisible view the picker is anchored to.
///
/// Opens once each time `files` becomes non-nil, and calls `finished` when the person has dismissed the picker without
/// choosing a service, or the chosen service has shared the files or failed to. Only then are the files removed, since a
/// service such as Mail reads them after the picker has closed.
struct BookExportSharePicker: NSViewRepresentable {
    /// The files to share; nil while nothing is to be.
    let files: [URL]?
    /// Called, on the main actor, once the files are done with.
    let finished: @MainActor () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        // Nothing for VoiceOver to find: the button it sits behind is the control.
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.finished = finished
        guard let files, !files.isEmpty else {
            context.coordinator.isOpen = false
            return
        }
        guard !context.coordinator.isOpen else { return }
        context.coordinator.isOpen = true
        // After this update, so the view is in its window when the picker is anchored to it.
        let coordinator = context.coordinator
        Task { @MainActor in
            coordinator.show(files, from: view)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Owns the picker and hears the services' ends. A service's callbacks are the main actor's in AppKit's interface;
    /// the picker's are not, so those hand what they hear to the main actor rather than assume they run there.
    @MainActor
    final class Coordinator: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
        /// What to call once the files are done with.
        var finished: @MainActor () -> Void = {}
        /// Whether a picker has been opened for the files now offered, so a redraw opens no second.
        var isOpen = false
        /// The picker on show, kept so it is not released while open.
        private var picker: NSSharingServicePicker?

        /// Shows the picker for `files`, anchored to `view`.
        func show(_ files: [URL], from view: NSView) {
            guard view.window != nil else {
                // No window to anchor to: nothing could be shared, so the files go.
                finished()
                return
            }
            let picker = NSSharingServicePicker(items: files)
            picker.delegate = self
            self.picker = picker
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        }

        /// The person chose a service, or dismissed the picker (`service` nil): the main actor hears which.
        nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            let dismissed = service == nil
            Task { @MainActor [weak self] in
                self?.pickerClosed(dismissed: dismissed)
            }
        }

        /// The picker has closed: it is let go, and with no service chosen the files are done with.
        private func pickerClosed(dismissed: Bool) {
            picker = nil
            if dismissed { finished() }
        }

        /// The chosen service is the one whose end is waited for.
        nonisolated func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
            self
        }

        /// The service has shared the files.
        func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
            finished()
        }

        /// The service could not share the files.
        func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
            finished()
        }
    }
}
