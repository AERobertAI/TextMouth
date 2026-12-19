import SwiftUI

/// The card at the top of the Library for a transcription that goes on with its sheet closed (DR27), after the export's
/// card: the sheet's title, its progress as one element with Cancel while it runs, and how it ended with Close once it
/// has. It shows nothing while no transcription has its card.
///
/// What it says is `PhoneTranscriptionCard`'s, which the Mac's test host tests. Each of its parts is an element of its
/// own in a container, so that Cancel stays within VoiceOver's reach; the progress changes as the transcription moves,
/// which VoiceOver reads when the person lands on it and does not announce. The end is announced once, by the
/// transcription itself (`TranscriptionJobCenter`).
struct PhoneTranscriptionProgressCard: View {
    /// The hub that holds the card.
    @ObservedObject var hub: PhoneTranscriptionHub
    /// Where VoiceOver's focus is asked to go, the Library's: the card's title takes it when its Cancel goes.
    let focus: AccessibilityFocusState<PhoneLibraryFocus?>.Binding

    /// The card of the app's hub.
    init(hub: PhoneTranscriptionHub = .shared, focus: AccessibilityFocusState<PhoneLibraryFocus?>.Binding) {
        self.hub = hub
        self.focus = focus
    }

    var body: some View {
        if let card = hub.card {
            VStack(alignment: .leading, spacing: 8) {
                Text(card.title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused(focus, equals: .transcriptionCard)
                if card.isRunning {
                    progressBar(card)
                    button(TranscriptionWording.cancelTitle, hint: TranscriptionWording.stopHint) { hub.cancelFromCard() }
                        .accessibilityFocused(focus, equals: .transcriptionCardStop)
                } else {
                    Text(card.status)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    button(TranscriptionWording.closeTitle, hint: PhoneTranscriptionWording.closeCardHint) { hub.closeCard() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A container, not one combined element: combining would fold the buttons into the status, out of
            // VoiceOver's reach.
            .accessibilityElement(children: .contain)
            // What the Library's focus helper scrolls to before it focuses the title (`PhoneListFocus.focus`).
            .id(PhoneLibraryFocus.transcriptionCard)
        }
    }

    /// The progress bar: one element, labelled Progress, whose value is the card's words, "40 percent, file 3 of 12".
    private func progressBar(_ card: PhoneTranscriptionCard) -> some View {
        Group {
            if let fraction = card.fraction {
                ProgressView(value: fraction, total: 1) { Text(TranscriptionWording.progressLabel) }
            } else {
                ProgressView { Text(TranscriptionWording.progressLabel) }
            }
        }
        .progressViewStyle(.linear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TranscriptionWording.progressLabel)
        .accessibilityValue(card.status)
    }

    /// A button of the card, titled, hinted, and borderless so that each keeps its own touch area in a list row.
    private func button(_ title: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderless)
            .accessibilityHint(hint)
    }
}
