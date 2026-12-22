import SwiftUI

/// The card at the top of the Library while the audio of a book TextMouth
/// already has is converted to a format it plays (B146), as the Mac's Library
/// window shows it in its overlay: the title, and how far the book has got,
/// as one element. It has no Cancel, as on the Mac: until the conversion ends
/// the book can't be played. It shows nothing while nothing converts.
///
/// The progress changes as each track is converted, which VoiceOver reads
/// when the person lands on it and does not announce.
struct PhoneConversionProgressCard: View {
    /// The conversion, which redraws this card and nothing else of the list.
    @ObservedObject var progress: OggConversionProgress

    var body: some View {
        if progress.isConverting {
            VStack(alignment: .leading, spacing: 8) {
                Text(OggConversionProgress.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ProgressView(value: Double(progress.current), total: Double(progress.total)) {
                    Text(progress.message)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .progressViewStyle(.linear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AudioEditorWording.progressLabel)
                .accessibilityValue(progress.message)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }
}
