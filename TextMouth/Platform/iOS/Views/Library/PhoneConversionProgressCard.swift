import SwiftUI

/// The card at the top of the Library while the audio of a book TextMouth
/// already has is converted to a format it plays (B146), as the Mac's Library
/// window shows it in its overlay: the title, how far the book has got, as
/// one element, and Cancel, which stops the conversion (FR118). It shows
/// nothing while nothing converts.
///
/// The progress changes as each track is converted, which VoiceOver reads
/// when the person lands on it and does not announce.
struct PhoneConversionProgressCard: View {
    /// The conversion, which redraws this card and nothing else of the list.
    @ObservedObject var progress: OggConversionProgress
    /// Cancels the conversion under way, in the app's library, as the
    /// import's card does.
    var onCancel: @MainActor () -> Void = { TextMouthAppDelegate.model.library.cancelConversionUnderWay() }

    var body: some View {
        if progress.isConverting {
            VStack(alignment: .leading, spacing: 8) {
                Text(OggConversionProgress.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ProgressView(value: Double(progress.percent), total: 100) {
                    Text(progress.spokenProgress)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .progressViewStyle(.linear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AudioEditorWording.progressLabel)
                .accessibilityValue(progress.spokenProgress)
                // Borderless, so that it keeps its own touch area in the row.
                Button(ReaderViewWording.cancelTitle, action: progress.cancelAction(perform: onCancel))
                    .buttonStyle(.borderless)
                    .accessibilityLabel(OggConversionWording.cancelButtonLabel)
                    .accessibilityHint(OggConversionWording.cancelHint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }
}
