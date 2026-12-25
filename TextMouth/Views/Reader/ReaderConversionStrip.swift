import SwiftUI

/// The strip in a reader while its book's audio is converted because somebody
/// pressed Play (FR118): how far the conversion has come, and Cancel, which
/// Command-Period presses too, and on the Mac Escape, as in the reader's
/// download view; an iPhone's Escape may be meant for a sheet over the reader.
/// It stands above the playback controls on the Mac, and above the book on
/// the iPhone.
///
/// The book and its controls stay as they are around it, so VoiceOver stays
/// on the Play button that asked for the conversion, and Pause is there for a
/// listener who no longer wants the book to start. VoiceOver reads the
/// progress when the listener lands on it; the reader announces the
/// milestones (`ReaderViewModel.conversionReached(_:)`).
struct ReaderConversionStrip: View {
    /// The conversions, which redraw this strip and nothing else of the reader.
    @ObservedObject var conversion: OggConversionProgress
    /// The reader's book.
    let bookID: UUID
    /// Cancels the conversion of the book.
    let onCancel: @MainActor () -> Void

    /// How far the book has come, in words, whether its turn has come or not.
    var status: String {
        conversion.underWay?.id == bookID
            ? OggConversionProgress.percentConverted(conversion.percent(of: bookID)) : OggConversionWording.inLine
    }

    var body: some View {
        if conversion.isAskedFor(bookID) {
            HStack(spacing: 12) {
                ProgressView(value: Double(conversion.percent(of: bookID)), total: 100) {
                    Text(OggConversionProgress.title)
                } currentValueLabel: {
                    Text(status)
                }
                .progressViewStyle(.linear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(OggConversionProgress.title)
                .accessibilityValue(status)
                Button(ReaderViewWording.cancelTitle, action: onCancel)
                    #if os(iOS)
                    .keyboardShortcut(.phoneCancelButton)
                    #else
                    .keyboardShortcut(.cancelAction)
                    #endif
                    .accessibilityHint(OggConversionWording.cancelHint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            // A container: combined, Cancel would be out of VoiceOver's reach.
            .accessibilityElement(children: .contain)
            .keepsWindowKeys(KeyBinding.cancelButtonKeys)
        }
    }
}

extension ReaderConversionStrip {
    /// The strip for the book `reader` shows.
    init(reader: ReaderViewModel) {
        let library = reader.libraryViewModel
        let bookID = reader.book.id
        self.init(conversion: library.oggConversion, bookID: bookID) { library.cancelConversion(ofBook: bookID) }
    }
}
