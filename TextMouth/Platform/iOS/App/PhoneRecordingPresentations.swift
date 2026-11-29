import SwiftUI

/// What recording presents over every iPhone screen (FR53, phases R1 and R2):
/// the New Recording screen, when the Add to Library sheet's New Recording…
/// asks for it, or launch finds recordings left behind
/// (`RecordingWindowController`). The Mac shows the same in a window of its
/// own; the phone has one window, so the root shows it as a sheet.
struct PhoneRecordingPresentations: ViewModifier {
    /// The app's model, whose library recordings are saved into.
    let model: PhoneAppModel
    /// Opens and closes the screen.
    @ObservedObject private var controller: RecordingWindowController

    /// The presentations over `model`.
    init(model: PhoneAppModel) {
        self.model = model
        controller = RecordingWindowController.shared
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $controller.screen, onDismiss: {
                controller.screenClosed()
            }, content: { screen in
                PhoneRecordSheet(model: screen.model) {
                    controller.close()
                }
                .onAppear {
                    controller.screenAppeared()
                }
            })
            .onAppear {
                // Joins the controller to the app, and looks once for
                // recordings a forced end of the app left behind.
                controller.install(on: model)
            }
    }
}

extension View {
    /// Recording's presentations, over this view.
    func phoneRecordingPresentations(_ model: PhoneAppModel) -> some View {
        modifier(PhoneRecordingPresentations(model: model))
    }
}
