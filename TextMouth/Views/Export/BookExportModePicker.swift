import SwiftUI

/// The choice at the top of the Export screen, on the Mac and the iPhone (FR72): Share, which opens the share sheet
/// once the files are made, or Save to a Folder. A pop-up menu, so that VoiceOver reads it as one control, "Share or
/// save", with its value and a hint, as the Convert to choice is read. The model remembers the choice.
struct BookExportModePicker: View {
    /// The screen's state; the choice is read from and written to it.
    @ObservedObject var model: BookExportModel

    var body: some View {
        Picker(BookExportWording.modeLabel, selection: Binding(get: { model.mode }, set: { model.setMode($0) })) {
            ForEach(BookExportMode.allCases) { mode in
                Text(mode.name).tag(mode)
            }
        }
        .pickerStyle(.menu)
        .disabled(model.isExporting)
        .accessibilityLabel(BookExportWording.modeLabel)
        .accessibilityValue(model.mode.name)
        .accessibilityHint(BookExportWording.modeHint)
    }
}
