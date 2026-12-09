import SwiftUI

/// A feed's description, or an episode's or article's notes, as formatted
/// text (FR78's phase 4): the locked-down web view the reader's Formatted
/// Text uses, showing the notes' Markdown with its structure and its web
/// links (`FormattedNotes`), on both apps. It stands where the sheets had a
/// read-only text area, under the same name for VoiceOver.
///
/// There is no place and no highlight: nothing is being read aloud. A web
/// link asks before it opens the browser, as a book's does.
///
/// Focus is as the text area's was: with `takesFocus`, keyboard focus, and
/// VoiceOver with it, starts in the text, on its first paragraph, once the
/// page is there; a person who moved elsewhere meanwhile is left there
/// (`FormattedTextCoordinator.focusFirstBlock()`). Without it, nothing
/// moves.
struct FormattedNotesArea: View {
    /// What is shown.
    let notes: FormattedNotes.Source
    /// Whether the text takes keyboard focus as it appears, so VoiceOver
    /// starts in it.
    var takesFocus = false
    /// Runs the web view.
    @StateObject private var coordinator = FormattedTextCoordinator()
    /// Whether the text's focus has been asked for.
    @State private var focusWasAsked = false
    /// Whether the app is active, in the background, or between the two.
    @Environment(\.scenePhase) private var scenePhase

    /// How long after the text appears its focus is asked for: once the
    /// sheet's own animation is over and the view is in its window, as the
    /// text area waited before it.
    static let focusDelay: Duration = .milliseconds(200)

    var body: some View {
        VStack(spacing: 0) {
            #if os(macOS)
            FormattedTextView(coordinator: coordinator)
            #else
            PhoneFormattedNotesView(coordinator: coordinator)
            #endif
            if let problem = coordinator.problem {
                Text(problem.line)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }
        }
        // Framed, as the text area was.
        .border(.separator)
        .formattedTextLinkQuestion(of: coordinator)
        // A page whose process the iPhone's system ended in the background
        // loads again once the app is active.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { coordinator.appBecameActive() }
        }
        // Again whenever the notes shown change (a feed refreshed under an
        // open Feed Info): the page is written from the new text.
        .task(id: notes) {
            let read = await FormattedNotes.load(notes)
            guard !Task.isCancelled else { return }
            coordinator.showText(read.chapter(named: notes.name), structure: read.structure, name: notes.name)
            // Focus is taken once, as the text appears; notes that change
            // later never pull it back.
            guard takesFocus, !focusWasAsked else { return }
            focusWasAsked = true
            try? await Task.sleep(for: Self.focusDelay)
            guard !Task.isCancelled else { return }
            coordinator.focusFirstBlock()
        }
    }
}
