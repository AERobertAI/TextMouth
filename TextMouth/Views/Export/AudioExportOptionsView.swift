import SwiftUI

/// The option under the Audio checkbox of the Export dialog while an audiobook
/// of several tracks is converted (FMT30): whether they become one file. A
/// checkbox on the Mac, a switch in the iPhone's list.
struct AudioExportOptionsView: View {
    /// The dialog's model, which keeps the choice.
    @ObservedObject var model: BookExportModel

    var body: some View {
        Toggle(AudioExportWording.joinLabel, isOn: $model.joinsTracks)
            .checkboxToggleStyle()
            .accessibilityHint(AudioExportWording.joinHint)
    }
}
