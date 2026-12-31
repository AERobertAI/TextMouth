import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Wording shared by the recovery sheet and banner, kept in one place so the
/// two always describe the state the same way.
enum LibraryIndexRecoveryText {
    static var title: String {
        // Translators: Heading of the library index recovery sheet.
        InterfaceText.line("libraryIndexRecovery.title", "Library Index Could Not Be Read")
    }

    /// What the sheet says happened, in five sentences.
    static var summary: String {
        SentenceWording.joined([
            // Translators: Library index recovery sheet, first sentence.
            InterfaceText.line("libraryIndexRecovery.summary.settings", "TextMouth could not read its library index, the file that records your folders, sort settings, and the order of your books."),
            // Translators: Library index recovery sheet, second sentence.
            InterfaceText.line("libraryIndexRecovery.summary.temporary", "The library now shows a temporary list rebuilt from the books on disk."),
            // Translators: Library index recovery sheet, last sentence.
            InterfaceText.line("libraryIndexRecovery.summary.positions", "You can open and read books, and reading positions are still saved with each book, but changes to the library itself are not saved until you choose one of the options below."),
        ])
    }

    static var noCopy: String {
        SentenceWording.joined([
            // Translators: Recovery sheet, first sentence when no backup copy was saved.
            InterfaceText.line("libraryIndexRecovery.noCopy.unreadable", "TextMouth could not save a copy of the unreadable file."),
            // Translators: Recovery sheet, last sentence when no backup copy was saved.
            InterfaceText.line("libraryIndexRecovery.noCopy.changed", "The file itself has not been changed."),
        ])
    }

    // MARK: The Choices' Names

    /// Try Again's title, as the sheet's button shows it and sentences name it.
    static var tryAgainTitle: String {
        // Translators: Button retrying index read (name cited in text), cloud download, or library folder check.
        InterfaceText.line("common.tryAgain", "Try Again")
    }

    /// Rebuild Library Index's title, as the sheet's button shows it and sentences name it.
    static var rebuildTitle: String {
        // Translators: Recovery sheet button (also cited in sentences).
        InterfaceText.line("libraryIndexRecovery.rebuildTitle", "Rebuild Library Index")
    }

    /// Continue Reading's title.
    static var continueReadingTitle: String {
        // Translators: Library index recovery sheet button: close sheet and keep reading.
        InterfaceText.line("libraryIndexRecovery.continueReadingTitle", "Continue Reading")
    }

    /// Quit TextMouth's title.
    static var quitTitle: String {
        // Translators: Button quitting app (recovery/unavailable/another-Mac alerts); Quit menu name in shortcut conflict.
        InterfaceText.line("common.quitTextmouth", "Quit TextMouth")
    }

    /// The banner's button that brings the sheet back, as sentences name it.
    static var recoveryOptionsName: String {
        // Translators: Name of Recovery Options button cited in sentences.
        InterfaceText.line("libraryIndexRecovery.recoveryOptionsName", "Recovery Options")
    }

    /// The banner's button that brings the sheet back.
    static var recoveryOptionsTitle: String {
        // Translators: Library banner button reopening index recovery sheet. Keep three dots.
        InterfaceText.line("libraryIndexRecovery.recoveryOptionsTitle", "Recovery Options...")
    }

    static var showSavedCopyTitle: String {
        // Translators: Recovery sheet button: reveals saved copy of unreadable index in Finder.
        InterfaceText.line("libraryIndexRecovery.showSavedCopyTitle", "Show Saved Copy in Finder")
    }

    // MARK: The Sheet's Labels

    static var reasonLabel: String {
        // Translators: Recovery sheet label for why library index failed to load.
        InterfaceText.line("libraryIndexRecovery.reasonLabel", "Reason")
    }

    static var unreadableFileLabel: String {
        // Translators: Recovery sheet label for unreadable index (path on Mac, name on iPhone).
        InterfaceText.line("libraryIndexRecovery.unreadableFileLabel", "Unreadable file")
    }

    static var savedCopyLabel: String {
        // Translators: Recovery sheet label for saved copy of unreadable index (path on Mac, name on iPhone).
        InterfaceText.line("libraryIndexRecovery.savedCopyLabel", "Saved copy")
    }

    static var lastAttemptLabel: String {
        // Translators: Recovery sheet label for outcome of last Try Again or Rebuild Library Index.
        InterfaceText.line("libraryIndexRecovery.lastAttemptLabel", "Last attempt")
    }

    /// What Try Again does, and when it helps. On an iPhone nobody can reach
    /// the file itself, so the last sentence names updating TextMouth alone.
    static func tryAgain(isPhone: Bool = ThisDevice.isPhone) -> String {
        SentenceWording.joined([
            // Translators: Recovery sheet: Try Again description, first sentence.
            InterfaceText.line("libraryIndexRecovery.tryAgain.reads", "Reads the file again."),
            isPhone
                // Translators: iPhone recovery sheet: Try Again description, last sentence.
                ? InterfaceText.line("libraryIndexRecovery.tryAgain.updatingPhone", "Use this after updating TextMouth to the version that saved the file.")
                // Translators: Recovery sheet: Try Again description, last sentence.
                : InterfaceText.line("libraryIndexRecovery.tryAgain.restoring", "Use this after restoring the file from a backup, fixing its permissions, or updating TextMouth to the version that saved it."),
        ])
    }

    /// What Rebuild Library Index keeps and loses, and where the old data
    /// stays: it keeps the reading list and the sort settings the temporary
    /// library began with (FR09), and names those of them, `notKept`, that
    /// could not be read in the unreadable index, or came back from the sync
    /// without their episodes and articles. `leftOut` books and folders are
    /// not in the temporary library.
    static func rebuild(savedCopy: URL?, notKept: LibraryIndexArrangement = [], leftOut: Int = 0) -> String {
        var sentences = [
            // Translators: Rebuild Library Index description, first sentence.
            InterfaceText.line("libraryIndexRecovery.rebuild.temporary", "Saves the temporary library as the new index, with the reading list and the sort settings TextMouth could read."),
            // Translators: Rebuild Library Index description, second sentence.
            InterfaceText.line("libraryIndexRecovery.rebuild.placement", "Folder placement and manual order that were stored only in the unreadable index are lost from the library."),
        ]
        sentences += [notKept.notReadSentence(in: .unreadable), notKept.restoredFromSyncSentence].compactMap { $0 }
        if leftOut > 0 {
            // Translators: Rebuild Library Index description: what is not in it. %lld: count of books and folders.
            sentences.append(InterfaceText.line("libraryIndexRecovery.rebuild.leftOut", "Books and folders left out, because their files are only in the cloud or can't be read: \(number: leftOut). Once a book is downloaded, it is added the next time TextMouth opens."))
        }
        if let savedCopy {
            // Translators: Rebuild Library Index description, last sentence. %@: copy path (Mac) or name (iPhone).
            sentences.append(InterfaceText.line("libraryIndexRecovery.rebuild.saved", "The saved copy at \(LibraryIndexReadFailure.name(of: savedCopy)) keeps the old data."))
        } else {
            // Translators: Rebuild Library Index description, last sentence (no copy saved yet).
            sentences.append(InterfaceText.line("libraryIndexRecovery.rebuild.cannot", "TextMouth first saves a copy of the old file, and does not rebuild if it cannot."))
        }
        return SentenceWording.joined(sentences)
    }

    static var continueReading: String {
        SentenceWording.joined([
            // Translators: Recovery sheet: Continue Reading description, first sentence.
            InterfaceText.line("libraryIndexRecovery.continueReading.options", "Closes these options so you can keep reading."),
            // Translators: Continue Reading description, last sentence. %1$@: "Try Again". %2$@: "Rebuild Library Index". %3$@: "Recovery Options".
            InterfaceText.line("libraryIndexRecovery.continueReading.available", "The index is not changed until you choose \(tryAgainTitle) or \(rebuildTitle), which stay available from \(recoveryOptionsName) at the top of the library."),
        ])
    }

    static var quit: String {
        // Translators: Recovery sheet: Quit TextMouth description.
        InterfaceText.line("libraryIndexRecovery.quit", "Quits TextMouth without writing the library index, so you can restore the file and open TextMouth again.")
    }

    static var banner: String {
        SentenceWording.joined([
            // Translators: Library top banner (index unreadable), first sentence.
            InterfaceText.line("libraryIndexRecovery.banner.read", "The library index could not be read."),
            // Translators: Library top banner (index unreadable), last sentence.
            InterfaceText.line("libraryIndexRecovery.banner.temporary", "This is a temporary library, and library changes are not being saved."),
        ])
    }

    /// The Storage settings status while recovering.
    static var settingsStatus: String {
        // Translators: Storage settings status while library index is unreadable.
        InterfaceText.line("libraryIndexRecovery.settingsStatus", "Library index unreadable")
    }

    static var settingsExplanation: String {
        SentenceWording.joined([
            // Translators: Storage settings explanation (index unreadable), first sentence.
            InterfaceText.line("libraryIndexRecovery.settingsExplanation.changes", "The library index could not be read, so library changes are not being saved."),
            // Translators: Storage settings explanation (index unreadable), second sentence. %1$@: "Try Again". %2$@: "Rebuild Library Index". %3$@: "Recovery Options".
            InterfaceText.line("libraryIndexRecovery.settingsExplanation.choose", "Choose \(tryAgainTitle) or \(rebuildTitle) from \(recoveryOptionsName) at the top of the Library window."),
            // Translators: Storage settings explanation (index unreadable), last sentence.
            InterfaceText.line("libraryIndexRecovery.settings.rebuilding", "Until then, changing the location and rebuilding the directory are unavailable."),
        ])
    }

    // MARK: The Banner

    static var bannerHint: String {
        // Translators: VoiceOver hint of Recovery Options button at top of library.
        InterfaceText.line("libraryIndexRecovery.bannerHint", "Shows the choices for recovering the library index")
    }

    static var bannerLabel: String {
        // Translators: VoiceOver label of unreadable-index banner at top of library.
        InterfaceText.line("libraryIndexRecovery.bannerLabel", "Library index recovery")
    }
}

/// The choices offered when the library index cannot be read, shown as a
/// sheet over the library window. It reads in order with VoiceOver and a
/// braille display: a heading, what happened, the reason, the unreadable
/// file and its saved copy, then each choice as a labelled button followed
/// by a sentence saying what it does. Return chooses Try Again and Escape
/// chooses Continue Reading.
struct LibraryIndexRecoverySheet: View {
    let recovery: LibraryIndexRecovery
    let onTryAgain: () -> Void
    let onRebuild: () -> Void
    let onContinue: () -> Void
    var onQuit: (() -> Void)?

    #if os(iOS)
    /// Incremented for every failure, including a repeated one.
    var attempt = 0
    private enum Focus: Hashable, Sendable { case lastAttempt }
    @AccessibilityFocusState private var focus: Focus?
    @State private var confirmingRebuild = false
    #endif

    /// The Mac's window supplies its own width. The phone gives every
    /// sentence the width on offer and scrolls even at the largest size.
    var body: some View {
        #if os(iOS)
        ScrollViewReader { proxy in
            ScrollView { contents }
                .onChange(of: attempt) { _, count in
                    guard count > 0 else { return }
                    PhoneListFocus.focus(Focus.lastAttempt, proxy: proxy, state: $focus)
                }
        }
        .phoneSheetEscape { onContinue() }
        .alert(LibraryIndexRecoveryText.rebuildTitle, isPresented: $confirmingRebuild) {
            Button(CommonWording.cancel, role: .cancel) {}
            Button(LibraryIndexRecoveryText.rebuildTitle, role: .destructive, action: onRebuild)
        } message: {
            Text(rebuildDescription)
        }
        #else
        contents.frame(width: 560)
        #endif
    }

    /// The same warning on the sheet and before confirming a rebuild.
    private var rebuildDescription: String {
        LibraryIndexRecoveryText.rebuild(
            savedCopy: recovery.failure.quarantineURL,
            notKept: recovery.arrangementNotKept,
            leftOut: recovery.leftOut
        )
    }

    /// Keep the reading order and the choices together on both platforms.
    private var contents: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LibraryIndexRecoveryText.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                #if os(iOS)
                .phoneWholeWords()
                #else
                .modifier(InitialVoiceOverFocusModifier(isTarget: true))
                #endif

            paragraph(LibraryIndexRecoveryText.summary)

            detail(LibraryIndexRecoveryText.reasonLabel, recovery.failure.reason)
            detail(LibraryIndexRecoveryText.unreadableFileLabel, LibraryIndexReadFailure.name(of: recovery.failure.indexURL))
            if let savedCopy = recovery.failure.quarantineURL {
                detail(LibraryIndexRecoveryText.savedCopyLabel, LibraryIndexReadFailure.name(of: savedCopy))
                // Nothing on an iPhone can show a file in the app's own folder.
                #if os(macOS)
                Button(LibraryIndexRecoveryText.showSavedCopyTitle) {
                    NSWorkspace.shared.activateFileViewerSelecting([savedCopy])
                }
                #endif
            } else {
                paragraph(LibraryIndexRecoveryText.noCopy)
            }

            // The outcome of an attempt that did not end recovery, such as a
            // Try Again that still failed. VoiceOver also announces it.
            if let lastAttempt = recovery.lastAttempt {
                detail(LibraryIndexRecoveryText.lastAttemptLabel, lastAttempt.message)
                    #if os(iOS)
                    .accessibilityFocused($focus, equals: .lastAttempt)
                    .id(Focus.lastAttempt)
                    #endif
            }

            Divider()

            option(
                LibraryIndexRecoveryText.tryAgainTitle,
                description: LibraryIndexRecoveryText.tryAgain(),
                shortcut: .defaultAction,
                action: onTryAgain
            )
            option(
                LibraryIndexRecoveryText.rebuildTitle,
                description: rebuildDescription,
                action: requestRebuild
            )
            option(
                LibraryIndexRecoveryText.continueReadingTitle,
                description: LibraryIndexRecoveryText.continueReading,
                shortcut: .cancelAction,
                action: onContinue
            )
            if let onQuit {
                option(
                    LibraryIndexRecoveryText.quitTitle,
                    description: LibraryIndexRecoveryText.quit,
                    action: onQuit
                )
            }
        }
        .padding(24)
    }

    /// A listener navigating by buttons can skip the loss warning.
    /// Repeat it before the destructive action on the phone.
    private func requestRebuild() {
        #if os(iOS)
        confirmingRebuild = true
        #else
        onRebuild()
        #endif
    }

    /// Body text that wraps instead of being truncated.
    private func paragraph(_ text: String) -> some View {
        Text(text).wholeWords()
    }

    /// A labelled value, such as the reason or a file, read by VoiceOver as
    /// one element ("Reason, The file is empty."). The value can be selected
    /// and copied; Show Saved Copy in Finder reaches the saved copy without
    /// selecting or typing its path.
    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.headline)
                .wholeWords()
            Text(value)
                .textSelection(.enabled)
                .wholeWords()
        }
        .accessibilityElement(children: .combine)
    }

    /// One choice: its button, then the sentence saying what it does.
    private func option(
        _ title: String,
        description: String,
        shortcut: KeyboardShortcut? = nil,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            #if os(iOS)
            Button(action: action) {
                Text(title)
                    .phonePrimaryText()
                    .phoneWholeWords()
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(shortcut == .cancelAction ? .phoneCancelButton : shortcut)
            #else
            Button(title, action: action)
                .keyboardShortcut(shortcut)
            #endif
            Text(description)
                .font(.callout)
                #if os(iOS)
                .phoneSecondaryText()
                #else
                .foregroundColor(.secondary)
                #endif
                .wholeWords()
        }
    }
}

private extension View {
    /// Lets words wrap to as many lines as they need, never cut. On the
    /// iPhone they also get the spare room without which its accessibility
    /// audit calls them clipped in some runs (`phoneWholeWords()`).
    func wholeWords() -> some View {
        #if os(iOS)
        phoneWholeWords()
        #else
        fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

/// Shown at the top of the library while the index cannot be read, so the
/// state stays visible after the recovery sheet is closed and its options
/// stay one button away.
struct LibraryIndexRecoveryBanner: View {
    let onShowOptions: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .accessibilityHidden(true)
            Text(LibraryIndexRecoveryText.banner)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(LibraryIndexRecoveryText.recoveryOptionsTitle, action: onShowOptions)
                .accessibilityHint(LibraryIndexRecoveryText.bannerHint)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.15))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LibraryIndexRecoveryText.bannerLabel)
    }
}
