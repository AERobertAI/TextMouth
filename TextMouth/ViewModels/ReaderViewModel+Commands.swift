import Foundation

extension ReaderViewModel {
    /// Whether this reader takes the command `notification` carries: one
    /// from its own window or from a sheet attached to it
    /// (`WindowCommandRouting`), so a key pressed in one book's window never
    /// acts in another's. The reader views use the same decision at delivery.
    func acceptsCommand(_ notification: Notification) -> Bool {
        WindowCommandRouting.accepts(notification, hostWindow: hostWindow)
    }

    /// Go to Spoken Passage (FR78): where this reader shows formatted text,
    /// the view comes to the place speech is at and keyboard focus, which
    /// VoiceOver follows, goes to the paragraph there; anywhere else (plain
    /// text, no text, an audiobook) the command says where it works. The
    /// Mac's Navigate menu and shortcut and the iPhone's Book Actions menu
    /// both come here.
    func goToSpokenPassage() {
        let shown = settingsViewModel.bookContentMode.shown(forAudiobook: isAudioBook)
        guard shown == .formatted, let formattedText else {
            VoiceOverAnnouncer.announce(BookContentWording.spokenPassageNeedsFormattedText, from: hostWindow)
            return
        }
        formattedText.goToSpokenPassage()
    }

    /// The place speech is at, as formatted text takes it.
    var placeInText: ReaderSpokenPlace {
        ReaderSpokenPlace(chapterIndex: currentChapterIndex, offset: currentCharacterOffset)
    }

    /// The listener's own command has moved speech, if it is no longer at
    /// `before`: a skip by any unit, or Next or Previous Heading. VoiceOver
    /// goes along where it is in this reader's formatted text
    /// (`FormattedTextCoordinator.commandMoved(to:)`), as the user asked for
    /// these commands and Go to Page (FR95). Other jumps leave it alone.
    func takeVoiceOverAlong(from before: ReaderSpokenPlace, toHeading: Bool = false) {
        if placeInText != before { formattedText?.commandMoved(to: placeInText, toHeading: toHeading) }
    }

    /// Go to Page, asked for from inside formatted text, has moved speech and
    /// closed its panel: VoiceOver goes back into the text, to the first
    /// paragraph of the page chosen. `sentence`, if there is one, is said
    /// before that paragraph.
    func returnIntoText(saying sentence: String? = nil) {
        let say: @MainActor () -> Void = { [weak self] in
            if let sentence { self?.announceToVoiceOver(sentence) }
        }
        guard let formattedText else { return say() }
        formattedText.goToSpokenPassage(at: placeInText, asASheetCloses: true, sayingFirst: say)
    }

    /// Play from VoiceOver's place (FR78): plays from the paragraph
    /// VoiceOver is on in this reader's formatted text, when the book is
    /// paused and the person has the setting on
    /// (`FormattedTextCoordinator.playFromVoiceOverPlace()`).
    ///
    /// Asked only where Play comes from wherever VoiceOver is: the Mac's
    /// Play / Pause key and menu command, and the iPhone's two-finger double
    /// tap. A press of the Play button itself is made with VoiceOver on the
    /// button, and a headphone's or the lock screen's Play from away, so
    /// both play as they always do. While Where Am I? has the book in hand,
    /// Play / Pause ends the announcement, as always.
    ///
    /// - Returns: Whether it played. False leaves Play / Pause to the caller.
    func playFromVoiceOverPlace() -> Bool {
        !isWhereAmIUnderWay && formattedText?.playFromVoiceOverPlace() == true
    }

    /// Play / Pause as the Mac's key and menu command ask for it: from
    /// VoiceOver's place when `playFromVoiceOverPlace()` plays, and
    /// otherwise as the Play button does (`togglePlayPause()`).
    func togglePlayPauseFromVoiceOverPlace() {
        if playFromVoiceOverPlace() { return }
        togglePlayPause()
    }
}
