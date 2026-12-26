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
///
/// Cancel takes the strip away, and VoiceOver, which may have been on it, goes
/// to Play if Play started the conversion. After any other, such as one that a
/// transcription asked for, the app doesn't move it (the user's decision of
/// December 25, 2026).
struct ReaderConversionStrip: View {
    /// The conversions, which redraw this strip and nothing else of the reader.
    @ObservedObject var conversion: OggConversionProgress
    /// The reader's book.
    let bookID: UUID
    /// Cancels the conversion of the book, given whether VoiceOver goes to
    /// Play next.
    let onCancel: @MainActor (_ goingToPlay: Bool) -> Void
    /// Takes VoiceOver to the reader's Play.
    let goToPlay: @MainActor () -> Void
    /// Whether Cancel was pressed on a conversion that Play started, so that
    /// VoiceOver goes to Play once the strip has gone: asked while VoiceOver's
    /// control is still leaving, it could be taken elsewhere after.
    @State private var endsAtPlay = false

    /// How far the book has come, in words, whether its turn has come or not.
    var status: String {
        conversion.underWay?.id == bookID
            ? OggConversionProgress.percentConverted(conversion.percent(of: bookID)) : OggConversionWording.inLine
    }

    /// What Cancel does.
    private func cancel() {
        // A key can reach a button while its strip is going away.
        guard conversion.isAskedFor(bookID) else { return }
        // Asked first: a cancelled conversion no longer tells who started it.
        let goingToPlay = conversion.isStartedByPlay(bookID)
        endsAtPlay = goingToPlay
        onCancel(goingToPlay)
    }

    /// Keep the iPhone's Command-Period with whichever screen is in front.
    @ViewBuilder
    private var cancelButton: some View {
        #if os(iOS)
        PhoneReaderKeyButton(title: ReaderViewWording.cancelTitle, shortcut: .phoneCancelButton, action: cancel)
        #else
        Button(ReaderViewWording.cancelTitle, action: cancel)
            .keyboardShortcut(.cancelAction)
        #endif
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
                cancelButton
                    .accessibilityHint(OggConversionWording.cancelHint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            // A container: combined, Cancel would be out of VoiceOver's reach.
            .accessibilityElement(children: .contain)
            .keepsWindowKeys(KeyBinding.cancelButtonKeys)
            .onDisappear {
                guard endsAtPlay else { return }
                endsAtPlay = false
                goToPlay()
            }
        }
    }
}

extension ReaderConversionStrip {
    /// The strip for the book `reader` shows, whose Play `goToPlay` takes
    /// VoiceOver to.
    init(reader: ReaderViewModel, goToPlay: @escaping @MainActor () -> Void) {
        let library = reader.libraryViewModel
        let bookID = reader.book.id
        self.init(conversion: library.oggConversion, bookID: bookID) { goingToPlay in
            library.cancelConversion(ofBook: bookID, goingToPlay: goingToPlay)
        } goToPlay: { [weak reader] in
            // A focus still waiting for a page of formatted text would pull VoiceOver back.
            reader?.formattedText?.focusWentElsewhere()
            goToPlay()
        }
    }

    /// The strip in the Mac's window of `reader`, where VoiceOver goes to Play
    /// as Control-Tab takes it there. Without VoiceOver the keyboard stays
    /// where it is. The iPhone's reader gives its own way (`PhoneReaderCloudGate`).
    init(reader: ReaderViewModel) {
        #if os(macOS)
        self.init(reader: reader) { [weak reader] in
            guard VoiceOverLanding.voiceOverRuns(), let window = reader?.hostWindow else { return }
            ReaderControlsFocus.place(in: window)
        }
        #else
        self.init(reader: reader) {}
        #endif
    }
}
