import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of the audio editor window (FR04), shared by its controls,
/// VoiceOver's announcements, the braille display, and the tests, so each
/// says the same thing the same way. Lengths and times are spoken through
/// `AudioEditWording.duration`, which keeps the tenths an edit needs; the
/// screen shows them as clock times (`clock(_:)`), which a braille display
/// reads in few cells.
///
/// Every sentence is localized whole (FR34): numbers that name a thing (a
/// marker's or a chapter's number) are written without digit grouping, and
/// counts are plural strings.
enum AudioEditorWording {
    // MARK: - Opening the Editor

    /// The command that opens the editor: the library row's context menu
    /// item and VoiceOver action, and the reader's Book menu item.
    static var editAudioCommand: String {
        // Translators: Library context menu, VoiceOver action, and reader Book menu item.
        InterfaceText.line("audioEditor.editAudioCommand", "Edit Audio…")
    }

    /// The window's title: the book, and the track of a book of several.
    static func windowTitle(book: String, track: String?) -> String {
        guard let track else {
            // Translators: Audio editor window title. %@: book title.
            return InterfaceText.line("audioEditor.windowTitle.bookTitle", "Edit Audio: \(book)")
        }
        // Translators: Audio editor window title (multi-track book). %1$@: book title. %2$@: track name.
        return InterfaceText.line("audioEditor.windowTitle.bookTitleTrack", "Edit Audio: \(book), \(track)")
    }

    /// Said when Edit Audio… is chosen for something that is not an
    /// audiobook kept in a package of its own.
    static var notAnAudiobook: String {
        // Translators: Error when Edit Audio… is used on a non-audiobook.
        InterfaceText.line("audioEditor.notAnAudiobook", "Only an audiobook's audio can be edited.")
    }

    /// Said when Edit Audio… reaches an episode in its feed's folder, which
    /// is not editable (FR11): it is never offered for one.
    static var feedEpisodeNotEditable: String {
        // Translators: Error when Edit Audio… is used on a podcast feed episode.
        InterfaceText.line("audioEditor.feedEpisodeNotEditable", "An episode in its feed can't be edited.")
    }

    /// Said when the book's editor is open already: it comes forward.
    static func alreadyOpen(book: String) -> String {
        // Translators: Announcement when Edit Audio… focuses an open editor. %@: book title.
        InterfaceText.line("audioEditor.alreadyOpen", "The audio editor for \(book) is already open.")
    }

    /// Said as the book's reader is closed before the editor opens.
    static func closingReader(book: String) -> String {
        // Translators: Announcement when reader closes to open audio editor. %@: book title.
        InterfaceText.line("audioEditor.closingReader", "Closing the reader of \(book), since editing changes its audio.")
    }

    /// Said when the book's reader did not close.
    static func readerStillOpen(book: String) -> String {
        // Translators: Audio editor open error. %@: book title. "Edit Audio": command name.
        InterfaceText.line("audioEditor.readerStillOpen", "\(book) is open in a reader. Close it, then choose Edit Audio again.")
    }

    /// The question asked for a book of several tracks.
    static func chooseTrackQuestion(book: String) -> String {
        // Translators: Prompt before editing a multi-track book. %@: book title.
        InterfaceText.line("audioEditor.chooseTrackQuestion", "Which track of \(book) do you want to edit?")
    }

    /// What the track question explains.
    static var chooseTrackExplanation: String {
        // Translators: Explains the question about which track of a book to edit.
        InterfaceText.line("audioEditor.chooseTrackExplanation", "Edits one track at a time, listed by chapter name.")
    }

    /// The track pop-up's label.
    static var trackLabel: String {
        // Translators: Pop-up label for choosing which book audio track to edit.
        InterfaceText.line("audioEditor.trackLabel", "Track")
    }

    /// Said for a book of several tracks with none found.
    static func noTracks(book: String) -> String {
        // Translators: Error when a multi-track book has no audio file to edit. %@: book title.
        InterfaceText.line("audioEditor.noTracks", "No audio files were found in \(book).")
    }

    /// The question asked when the book's edit history can't be read.
    static func historyUnusableQuestion(book: String) -> String {
        // Translators: Prompt when saved audio edit history is unreadable. %@: book title.
        InterfaceText.line("audioEditor.historyUnusableQuestion", "The edit history of \(book) couldn't be read.")
    }

    /// What starting over does to a history that can't be read: every track's
    /// edits and markers go, recordings stay, and a copy of the history is made
    /// first, which a full disk may not have allowed yet (FU110).
    static var historyUnusableExplanation: String {
        // Translators: Explains Start Over for unreadable history. Markers: audio marks; recordings: punch-in takes.
        let explanation = InterfaceText.line("audioEditor.historyUnusableExplanation", "Start over to edit the audio as it is now. The edits and markers of every track of this book are removed. Your recordings stay in the book's package, and a copy of the old history is kept there first.")
        return SentenceWording.joined([explanation, keptIsListed])
    }

    /// Where the listener finds what starting over keeps (FR127).
    private static var keptIsListed: String {
        // Translators: Last sentence of the audio editor's Start Over questions. Book Settings, Kept Copies: screen names.
        InterfaceText.line("audioEditor.keptIsListed", "What is kept is listed in Book Settings under Kept Copies.")
    }

    /// The question asked when saved edits no longer fit the book's audio.
    static func editsDoNotFitQuestion(book: String) -> String {
        // Translators: Prompt when saved audio edits no longer fit. %@: book title.
        InterfaceText.line("audioEditor.editsDoNotFitQuestion", "Saved edits of \(book) no longer fit its audio.")
    }

    /// What starting over does to edits that no longer fit: what goes, and
    /// what stays, the user's recordings among it.
    static var editsDoNotFitExplanation: String {
        // Translators: Explains Start Over when edits don't fit. Markers: audio marks; sound: punch-in takes.
        let explanation = InterfaceText.line("audioEditor.editsDoNotFitExplanation", "The audio file may have been changed by another program. Start over to edit the audio as it is now, without the old edits and markers. A copy of them, with any sound you recorded for them, stays in the book's package.")
        return SentenceWording.joined([explanation, keptIsListed])
    }

    /// The button that starts over with an empty history.
    static var startOverButton: String {
        // Translators: Button to reset unreadable edit history in audio editor.
        InterfaceText.line("audioEditor.startOverButton", "Start Over")
    }

    /// The title of the alert saying the editor couldn't open.
    static var openFailedTitle: String {
        // Translators: Title of the alert saying the audio editor couldn't open.
        InterfaceText.line("audioEditor.openFailedTitle", "The audio can't be edited")
    }

    /// Why the editor couldn't open: the engine's own sentence after the
    /// book's name.
    static func openFailed(book: String, reason: String) -> String {
        SentenceWording.joined([
            // Translators: Audio editor open error; reason follows. %@: book title.
            InterfaceText.line("audioEditor.openFailed", "The audio of \(book) couldn't be opened for editing."),
            reason
        ])
    }

    // MARK: - Time

    /// `seconds` as a clock time, to the tenth of a second when there is
    /// one: "12:04.3", "1:02:03", "0:00", with the region's digits and
    /// decimal mark. The screen and the braille display show times this way;
    /// VoiceOver speaks them in words.
    static func clock(_ seconds: TimeInterval) -> String {
        // A time beyond a million hours is no time in any audio, and would
        // overflow the whole numbers below.
        guard seconds.isFinite, seconds >= 0, seconds < 3.6e9 else { return "--:--" } // l10n: no (a placeholder of punctuation for a time that is no time)
        let tenths = Int((seconds * 10).rounded())
        return (tenths / 10).interfaceClock(tenths: tenths % 10)
    }

    /// `seconds` in words, to the tenth: "12 minutes, 4.3 seconds".
    static func spoken(_ seconds: TimeInterval) -> String {
        AudioEditWording.duration(seconds)
    }

    /// The time display's label.
    static var positionLabel: String {
        // Translators: Reader position label in speech refusal report; audio editor cursor time label.
        InterfaceText.line("common.position", "Position")
    }

    /// The time display as it shows: "12:04.3 of 48:00".
    static func positionText(_ cursor: TimeInterval, of duration: TimeInterval) -> String {
        // Translators: Archive extracted size or audio editor cursor/length (spoken or clock). %1$@: done/cursor. %2$@: total/length.
        InterfaceText.line("common.valueOfValue", "\(clock(cursor)) of \(clock(duration))")
    }

    /// The time display as VoiceOver speaks it: "12 minutes, 4.3 seconds of
    /// 48 minutes".
    static func positionValue(_ cursor: TimeInterval, of duration: TimeInterval) -> String {
        // Translators: Archive extracted size or audio editor cursor/length (spoken or clock). %1$@: done/cursor. %2$@: total/length.
        InterfaceText.line("common.valueOfValue", "\(spoken(cursor)) of \(spoken(duration))")
    }

    /// The label of the line repeating the last announcement, so a braille
    /// display can read it again.
    static var messageLabel: String {
        // Translators: Label of audio editor's last-announcement line (for braille).
        InterfaceText.line("audioEditor.messageLabel", "Last message")
    }

    /// The status line's label.
    static var statusLabel: String {
        // Translators: Label of audio editor status line and data directory status row in Storage settings.
        InterfaceText.line("common.status", "Status")
    }

    /// The chapter the cursor is in, as the status line says it: "in
    /// chapter 3: Tide Tables".
    static func inChapter(number: Int, title: String) -> String {
        // Translators: Audio editor status part. %1$@: chapter number (no digit grouping). %2$@: title.
        InterfaceText.line("audioEditor.inChapter", "in chapter \(String(number)): \(title)")
    }

    /// The status line made of its parts, in order: "12 minutes, 4.3
    /// seconds of 48 minutes; in chapter 3: Tide Tables". Semicolons keep
    /// the parts apart from the commas inside a spoken time.
    static func status(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { text, next in
            // Translators: Joins text-recognition error groups, status-line parts (distinct from time commas), or filter clauses. %1$@: first. %2$@: next.
            InterfaceText.line("common.valueSemicolonValue", "\(text); \(next)")
        }
    }

    // MARK: - Listening and Moving

    /// The status line's first part while the audio plays.
    static var playing: String {
        // Translators: Audio editor status line part while playing.
        InterfaceText.line("audioEditor.playing", "Playing")
    }

    /// Said as playing pauses: where.
    static func paused(at time: TimeInterval) -> String {
        // Translators: Audio editor pause announcement. %@: time in words ("12 minutes, 4 seconds").
        InterfaceText.line("audioEditor.paused", "Paused at \(spoken(time)).")
    }

    /// Said as Play starts again from the start, the cursor having been at
    /// the end.
    static var playingFromStart: String {
        // Translators: Audio editor Play announcement when starting from start after end.
        InterfaceText.line("audioEditor.playingFromStart", "Playing from the start.")
    }

    /// Said as Stop goes back to where playing began.
    static func stopped(backAt time: TimeInterval) -> String {
        // Translators: Audio editor Stop announcement. %@: playback start time in words.
        InterfaceText.line("audioEditor.stopped", "Stopped. Back at \(spoken(time)).")
    }

    /// Said when Stop is pressed with nothing playing.
    static var notPlaying: String {
        // Translators: Audio editor Stop announcement when nothing is playing.
        InterfaceText.line("audioEditor.notPlaying", "Nothing is playing.")
    }

    /// Said when Play is pressed before the edited audio is ready, or after
    /// it couldn't be made ready.
    static var notReadyToPlay: String {
        // Translators: Audio editor Play error when edited audio is not ready.
        InterfaceText.line("audioEditor.notReadyToPlay", "The audio isn't ready to play yet.")
    }

    /// Said as playing reaches the end of the audio.
    static var endOfAudio: String {
        // Translators: Audio editor announcement when playback reaches the end.
        InterfaceText.line("audioEditor.endOfAudio.withoutTime", "End of the audio.")
    }

    /// Said as Go to End lands there: how long the audio is.
    static func endOfAudio(_ duration: TimeInterval) -> String {
        // Translators: Audio editor Go to End announcement. %@: audio length in words.
        InterfaceText.line("audioEditor.endOfAudio.atTime", "End of the audio, at \(spoken(duration)).")
    }

    /// Said as Go to Start lands there.
    static var startOfAudio: String {
        // Translators: Audio editor Go to Start announcement.
        InterfaceText.line("audioEditor.startOfAudio", "Start of the audio.")
    }

    /// Said when a step back can go no further.
    static var atStart: String {
        // Translators: Audio editor announcement when stepping back hits the start.
        InterfaceText.line("audioEditor.atStart", "Already at the start.")
    }

    /// Said when a step forward can go no further.
    static var atEnd: String {
        // Translators: Audio editor announcement when stepping forward hits the end.
        InterfaceText.line("audioEditor.atEnd", "Already at the end.")
    }

    /// Why a time typed can't be gone to.
    static func afterTheEnd(_ duration: TimeInterval) -> String {
        // Translators: Audio editor Go to Time error (past end). %@: audio length in words.
        InterfaceText.line("audioEditor.afterTheEnd", "That's after the end of the audio, at \(spoken(duration)).")
    }

    /// Said by the chapter commands for audio without chapter markers.
    static var noChapters: String {
        // Translators: Audio editor chapter command announcement (no chapters).
        InterfaceText.line("audioEditor.noChapters", "This audio has no chapter markers.")
    }

    /// Said when no chapter marker follows the cursor.
    static var noChapterAfter: String {
        // Translators: Audio editor Next Chapter announcement (none after cursor).
        InterfaceText.line("audioEditor.noChapterAfter", "No chapter marker after the cursor.")
    }

    /// Said when no chapter marker comes before the cursor.
    static var noChapterBefore: String {
        // Translators: Audio editor Previous Chapter announcement (none before cursor).
        InterfaceText.line("audioEditor.noChapterBefore", "No chapter marker before the cursor.")
    }

    /// Said as the cursor lands on a chapter marker: "Chapter 3: Tide
    /// Tables, at 12 minutes, 4 seconds."
    static func chapter(number: Int, title: String, at time: TimeInterval) -> String {
        // Translators: Audio editor announcement at chapter marker. %1$@: chapter number (no digit grouping). %2$@: title. %3$@: time in words.
        InterfaceText.line("audioEditor.chapter", "Chapter \(String(number)): \(title), at \(spoken(time)).")
    }

    /// Said as the cursor lands where the sound after a pause begins.
    static func afterPause(_ pause: AudioEditorPause) -> String {
        // Translators: Audio editor announcement at sound after pause. %1$@: pause length in words. %2$@: start time in words.
        InterfaceText.line("audioEditor.afterPause", "After a pause of \(spoken(pause.duration)), at \(spoken(pause.end)).")
    }

    /// Said when no pause follows the cursor.
    static var noPauseAfter: String {
        // Translators: Audio editor Next Pause announcement (none after cursor).
        InterfaceText.line("audioEditor.noPauseAfter", "No pause after the cursor.")
    }

    /// Said when no pause comes before the cursor.
    static var noPauseBefore: String {
        // Translators: Audio editor Previous Pause announcement (none before cursor).
        InterfaceText.line("audioEditor.noPauseBefore", "No pause before the cursor.")
    }

    /// Said while the pauses are still being found.
    static var findingPauses: String {
        // Translators: Audio editor notice: pause command used while finding pauses.
        InterfaceText.line("audioEditor.findingPauses", "Still finding the pauses. Try again in a moment.")
    }

    /// Said when the pauses couldn't be found.
    static func pausesFailed(_ reason: String) -> String {
        SentenceWording.joined([
            // Translators: Audio editor error when pauses fail; reason follows.
            InterfaceText.line("audioEditor.pausesFailed", "The pauses couldn't be found."),
            reason
        ])
    }

    // MARK: - Go to Time

    /// Go to Time's sheet title.
    static var goToTimeTitle: String {
        // Translators: Title of the audio editor's Go to Time sheet.
        InterfaceText.line("audioEditor.goToTimeTitle", "Go to Time")
    }

    /// The label of a field taking a time.
    static var timeFieldLabel: String {
        // Translators: Search display segment (estimated time); speech refusal time label; audio editor field label.
        InterfaceText.line("common.time", "Time")
    }

    /// The button that goes to the time typed.
    static var goButton: String {
        // Translators: Audio editor Go to Time sheet: submit button.
        InterfaceText.line("audioEditor.goButton", "Go")
    }

    /// How a field's problem is read: "Problem: Seconds must be less than
    /// 60."
    static func problemLabel(_ problem: String) -> String {
        // Translators: VoiceOver label for a field error. %@: problem sentence.
        InterfaceText.line("audioEditor.problemLabel", "Problem: \(problem)")
    }

    /// A label and its value as one line: "Chain: highpass=f=80".
    static func labeled(_ label: String, _ value: String) -> String {
        // Translators: Label and value, shortcut group and action, or authorless reader title. %1$@: label/group/prefix. %2$@: value/action/title.
        InterfaceText.line("common.valueColonValue", "\(label): \(value)")
    }

    // MARK: - The Selection

    /// The selection as the status line says it, in clock times, which a
    /// braille display shows in few cells: "selection from 11:58 to
    /// 12:04.3, 6.3 seconds".
    static func selectionPart(_ range: AudioTimeRange) -> String {
        // Translators: Audio editor status part. %1$@: start ("11:58"). %2$@: end ("11:58"). %3$@: length in words.
        InterfaceText.line("audioEditor.selectionPart", "selection from \(clock(range.start)) to \(clock(range.end)), \(spoken(range.duration))")
    }

    /// The selection said in full, in words, as Speak Selection says it.
    static func selectionSentence(_ range: AudioTimeRange) -> String {
        // Translators: Speak Selection announcement. %1$@: start. %2$@: end. %3$@: length (all in words).
        InterfaceText.line("audioEditor.selectionSentence", "Selection from \(spoken(range.start)) to \(spoken(range.end)); \(spoken(range.duration)) long.")
    }

    /// Said as a selection is made: how long it is.
    static func selected(_ range: AudioTimeRange) -> String {
        // Translators: Audio editor selection announcement. %@: length in words.
        InterfaceText.line("audioEditor.selected", "Selected \(spoken(range.duration)).")
    }

    /// Said as In is marked, with the selection it makes, if any.
    static func markedIn(at time: TimeInterval, selection: AudioTimeRange?) -> String {
        // Translators: Mark In announcement; selection may follow. %@: time in words.
        let marked = InterfaceText.line("audioEditor.markedIn", "In at \(spoken(time)).")
        return SentenceWording.joined([marked] + (selection.map { [selected($0)] } ?? []))
    }

    /// Said as Out is marked, with the selection it makes, if any.
    static func markedOut(at time: TimeInterval, selection: AudioTimeRange?) -> String {
        // Translators: Mark Out announcement; selection may follow. %@: time in words.
        let marked = InterfaceText.line("audioEditor.markedOut", "Out at \(spoken(time)).")
        return SentenceWording.joined([marked] + (selection.map { [selected($0)] } ?? []))
    }

    /// Said as Select Chapter selects a chapter.
    static func selectedChapter(number: Int, title: String, length: TimeInterval) -> String {
        // Translators: Select Chapter announcement. %1$@: number (no digit grouping). %2$@: title. %3$@: length in words.
        InterfaceText.line("audioEditor.selectedChapter", "Selected chapter \(String(number)): \(title), \(spoken(length)).")
    }

    /// Said as Select Chapter selects the audio before the first marker.
    static func selectedBeforeFirstChapter(_ length: TimeInterval) -> String {
        // Translators: Select Chapter announcement (before first chapter). %@: length in words.
        InterfaceText.line("audioEditor.selectedBeforeFirstChapter", "Selected the \(spoken(length)) before chapter 1.")
    }

    /// Said as Select All selects everything.
    static func selectedAll(_ duration: TimeInterval) -> String {
        // Translators: Audio editor Select All announcement. %@: audio length in words.
        InterfaceText.line("audioEditor.selectedAll", "Selected all \(spoken(duration)).")
    }

    /// Said when a command needs a selection and there is none.
    static var noSelection: String {
        // Translators: Announced by audio editor, Speak Info, or Open Selected Book when nothing is selected.
        InterfaceText.line("common.nothingIsSelected", "Nothing is selected.")
    }

    /// Said as the selection is cleared.
    static var selectionCleared: String {
        // Translators: Said as the audio editor's selection is cleared.
        InterfaceText.line("audioEditor.selectionCleared", "Selection cleared.")
    }

    // MARK: - Markers

    /// A marker as the list and the announcements name it: "Marker 3" or
    /// "Marker 3, Intro".
    static func markerName(_ number: Int, named name: String) -> String {
        guard !name.isEmpty else { return markerSubject(number) }
        // Translators: Named marker in audio editor list and announcements. %1$@: number (no digit grouping). %2$@: user name.
        return InterfaceText.line("audioEditor.markerName", "Marker \(String(number)), \(name)")
    }

    /// Said as a marker is dropped.
    static func markerAdded(_ number: Int, at time: TimeInterval) -> String {
        // Translators: Audio editor announcement. %1$@: marker number (no digit grouping). %2$@: time in words.
        InterfaceText.line("audioEditor.markerAdded", "Marker \(String(number)) at \(spoken(time)).")
    }

    /// Said as the cursor goes to a marker, and its row's label.
    static func marker(_ number: Int, named name: String, at time: TimeInterval) -> String {
        // Translators: Announcement and list row label. %1$@: marker name ("Marker 3" or "Marker 3, Intro"). %2$@: time in words.
        InterfaceText.line("audioEditor.marker", "\(markerName(number, named: name)), at \(spoken(time)).")
    }

    /// Said as a marker is named, or its name taken away.
    static func markerRenamed(_ number: Int, named name: String) -> String {
        name.isEmpty
            // Translators: Audio editor announcement (marker name cleared). %@: number (no digit grouping).
            ? InterfaceText.line("audioEditor.markerRenamed.name", "Marker \(String(number)) has no name now.")
            // Translators: Audio editor announcement. %1$@: marker number (no digit grouping). %2$@: user name.
            : InterfaceText.line("audioEditor.markerRenamed.named", "Marker \(String(number)) named \(name).")
    }

    /// Said as a marker is deleted.
    static func markerDeleted(_ number: Int, named name: String) -> String {
        // Translators: Audio editor announcement. %@: marker name ("Marker 3" or "Marker 3, Intro").
        InterfaceText.line("audioEditor.markerDeleted", "\(markerName(number, named: name)) deleted.")
    }

    /// A marker as its row's buttons and name field name it: "Marker 3".
    static func markerSubject(_ number: Int) -> String {
        // Translators: Marker label in audio editor list and speech. %@: number (no digit grouping).
        InterfaceText.line("audioEditor.markerSubject", "Marker \(String(number))")
    }

    /// A pause's row in the list: "Pause 2, 1.3 seconds, at 1 minute, 4.2
    /// seconds".
    static func pauseRow(_ number: Int, _ pause: AudioEditorPause) -> String {
        // Translators: Audio editor pause list row. %1$@: pause ("Pause 2"). %2$@: length. %3$@: start (in words).
        InterfaceText.line("audioEditor.pauseRow", "\(pauseSubject(number)), \(spoken(pause.duration)), at \(spoken(pause.start))")
    }

    /// A pause as its row's buttons name it: "Pause 2".
    static func pauseSubject(_ number: Int) -> String {
        // Translators: Pause label in audio editor list and buttons. %@: number (no digit grouping).
        InterfaceText.line("audioEditor.pauseSubject", "Pause \(String(number))")
    }

    /// The marker list's title.
    static var markersTitle: String {
        // Translators: Title of audio editor's markers and pauses list.
        InterfaceText.line("audioEditor.markersTitle", "Markers and Pauses")
    }

    /// The heading of the markers in the list.
    static var markersHeading: String {
        // Translators: Heading of the markers in the audio editor's list.
        InterfaceText.line("audioEditor.markersHeading", "Markers")
    }

    /// The heading of the pauses in the list.
    static var pausesHeading: String {
        // Translators: Heading of the pauses in the audio editor's list.
        InterfaceText.line("audioEditor.pausesHeading", "Pauses")
    }

    /// Shown when no marker has been dropped.
    static var noMarkers: String {
        // Translators: Empty state in audio editor list. "Add Marker": command name.
        InterfaceText.line("audioEditor.noMarkers", "No markers yet. Add Marker drops one at the cursor.")
    }

    /// Shown when the audio has no pauses.
    static var noPauses: String {
        // Translators: Empty state in audio editor list when no pauses exist.
        InterfaceText.line("audioEditor.noPauses", "No pauses were found.")
    }

    /// The button that goes to a marker or a pause.
    static var goToButton: String {
        // Translators: Context menu/VoiceOver action on bookmarks and headings; button on audio markers/pauses.
        InterfaceText.line("common.goTo", "Go To")
    }

    /// The button that selects a pause.
    static var selectButton: String {
        // Translators: Select audio pause button; row edit-mode menu item; keyboard key name ("Command + Select").
        InterfaceText.line("common.select", "Select")
    }

    /// The button that keeps a new name.
    static var saveNameButton: String {
        // Translators: Button that keeps the new name typed for a marker.
        InterfaceText.line("audioEditor.saveNameButton", "Save Name")
    }

    /// The label of a marker's name field.
    static var nameFieldLabel: String {
        // Translators: Name field label for filter preset, audio marker, and Library view editor.
        InterfaceText.line("common.name", "Name")
    }

    /// A button of a row's, named with the row's subject, so VoiceOver
    /// tells one row's Delete from the next: "Delete Marker 3".
    static func rowButton(_ title: String, _ subject: String) -> String {
        // Translators: VoiceOver row button ("Delete Marker 3"). %1$@: button name. %2$@: row subject.
        InterfaceText.line("audioEditor.rowButton", "\(title) \(subject)")
    }

    // MARK: - Editing

    /// The audio's new length, after an edit: "Now 12 minutes, 27.5 seconds
    /// long."
    static func nowLong(_ duration: TimeInterval) -> String {
        // Translators: Ends an audio editor edit announcement. %@: new length in words.
        InterfaceText.line("audioEditor.nowLong", "Now \(spoken(duration)) long.")
    }

    /// Said when a command would change the audio while another change, a
    /// save, or an export is under way.
    static var stillWorking: String {
        // Translators: Audio editor error while another edit, save, or export runs.
        InterfaceText.line("audioEditor.stillWorking", "Still working on the last change.")
    }

    /// Said when a command other than the punch-in's own is chosen while it
    /// records.
    static var stillRecording: String {
        // Translators: Audio editor error when another command runs during punch-in.
        InterfaceText.line("audioEditor.stillRecording", "Recording. Stop the recording first.")
    }

    /// Said as Cut cuts.
    static func cut(_ length: TimeInterval, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Audio editor Cut announcement. %@: cut length in words.
            InterfaceText.line("audioEditor.cut", "Cut \(spoken(length))."),
            nowLong(duration)
        ])
    }

    /// Said by Cut when the selection is all of the audio.
    static var cutIsEverything: String {
        // Translators: Audio editor Cut error: whole audio selected.
        InterfaceText.line("audioEditor.cutIsEverything", "A cut can't remove all of the audio.")
    }

    /// Said as Copy copies.
    static func copied(_ length: TimeInterval) -> String {
        // Translators: Audio editor Copy announcement. %@: copied length in words.
        InterfaceText.line("audioEditor.copied", "Copied \(spoken(length)).")
    }

    /// Said when the selection is too long to copy.
    static var copyTooLong: String {
        // Translators: Audio editor Copy error: selection too long.
        InterfaceText.line("audioEditor.copyTooLong", "Copy at most 10 minutes at a time.")
    }

    /// Said by Paste with nothing cut or copied.
    static var nothingToPaste: String {
        // Translators: Audio editor Paste error: nothing cut or copied.
        InterfaceText.line("audioEditor.nothingToPaste", "Nothing has been cut or copied.")
    }

    /// Said by Paste when the audio cut was too long to keep.
    static var cutTooLongToPaste: String {
        // Translators: Audio editor Paste error: cut audio too long to keep.
        InterfaceText.line("audioEditor.cutTooLongToPaste", "Too long to keep for pasting. To move it, paste right after cutting.")
    }

    /// Said when the disk is too full to keep audio for Paste.
    static var diskTooFullToKeepClip: String {
        // Translators: Audio editor Copy or Cut error: disk too full to keep clip.
        InterfaceText.line("audioEditor.diskTooFullToKeepClip", "The disk is too full to keep this audio for pasting.")
    }

    /// Said as Paste pastes, at the cursor or over a selection `replaced`
    /// seconds long.
    static func pasted(_ length: TimeInterval, replacing replaced: TimeInterval?, now duration: TimeInterval) -> String {
        let pasted = replaced.map {
            // Translators: Audio editor Paste over selection. %1$@: pasted length. %2$@: replaced length (both in words).
            InterfaceText.line("audioEditor.pasted.over", "Pasted \(spoken(length)) over \(spoken($0)).")
        // Translators: Audio editor Paste announcement (at cursor). %@: length in words.
        } ?? InterfaceText.line("audioEditor.pasted.alone", "Pasted \(spoken(length)).")
        return SentenceWording.joined([pasted, nowLong(duration)])
    }

    /// Said as a Paste right after a Cut, at the cut's own place, puts the
    /// audio back.
    static func pastedBack(_ length: TimeInterval) -> String {
        // Translators: Announcement when Paste after Cut restores audio in place. %@: length in words.
        InterfaceText.line("audioEditor.pastedBack", "Pasted \(spoken(length)) back where they were cut.")
    }

    /// Said as a Paste right after a Cut moves the audio.
    static func moved(_ length: TimeInterval, to time: TimeInterval) -> String {
        // Translators: Announcement when Paste after Cut moves audio. %1$@: moved length. %2$@: target time (both in words).
        InterfaceText.line("audioEditor.moved", "Moved \(spoken(length)) to \(spoken(time)).")
    }

    /// Said by Trim to Selection when the selection is all of the audio.
    static var selectionIsEverything: String {
        // Translators: Audio editor Trim to Selection error: whole audio selected.
        InterfaceText.line("audioEditor.selectionIsEverything", "The selection is all the audio; nothing to trim.")
    }

    /// Said as Trim to Selection trims.
    static func trimmed(keeping length: TimeInterval) -> String {
        // Translators: Audio editor Trim to Selection announcement. %@: kept length in words.
        InterfaceText.line("audioEditor.trimmed", "Trimmed to the selection: \(spoken(length)) kept.")
    }

    /// The name Undo and Redo give the two trims of a Trim to Selection.
    static var trimToSelectionName: String {
        // Translators: Audio editor shortcut action and Undo/Redo edit name (deletes audio outside selection).
        InterfaceText.line("common.trimToSelection", "Trim to Selection")
    }

    /// Said as silence is inserted.
    static func insertedSilence(_ length: TimeInterval, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Audio editor announcement. %@: inserted silence length in words.
            InterfaceText.line("audioEditor.insertedSilence", "Inserted \(spoken(length)) of silence."),
            nowLong(duration)
        ])
    }

    /// Said as a chapter marker is set.
    static func chapterSet(_ title: String, at time: TimeInterval) -> String {
        // Translators: Audio editor announcement. %1$@: chapter marker title. %2$@: time in words.
        InterfaceText.line("audioEditor.chapterSet", "Chapter marker “\(title)” set at \(spoken(time)).")
    }

    /// Said as a chapter marker is renamed.
    static func chapterRenamed(_ title: String) -> String {
        // Translators: Audio editor announcement. %@: new chapter marker title.
        InterfaceText.line("audioEditor.chapterRenamed", "Chapter marker renamed “\(title)”.")
    }

    /// Said as a chapter marker is removed.
    static func chapterRemoved(_ title: String) -> String {
        // Translators: Audio editor announcement. %@: removed chapter marker title.
        InterfaceText.line("audioEditor.chapterRemoved", "Chapter marker “\(title)” removed.")
    }

    /// Undo's button title: "Undo Cut 2.5 Seconds".
    static func undoTitle(_ name: String) -> String {
        // Translators: Audio editor Undo button title. %@: edit name ("Cut 2.5 Seconds").
        InterfaceText.line("audioEditor.undoTitle", "Undo \(name)")
    }

    /// Redo's button title.
    static func redoTitle(_ name: String) -> String {
        // Translators: Audio editor Redo button title. %@: edit name ("Cut 2.5 Seconds").
        InterfaceText.line("audioEditor.redoTitle", "Redo \(name)")
    }

    /// Said as Undo undoes.
    static func undid(_ name: String, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Audio editor Undo announcement. %@: edit name ("Cut 2.5 Seconds").
            InterfaceText.line("audioEditor.undid", "Undid \(name)."),
            nowLong(duration)
        ])
    }

    /// Said as Redo redoes.
    static func redid(_ name: String, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Audio editor Redo announcement. %@: edit name ("Cut 2.5 Seconds").
            InterfaceText.line("audioEditor.redid", "Redid \(name)."),
            nowLong(duration)
        ])
    }

    /// Said by Redo with nothing undone.
    static var nothingToRedo: String {
        // Translators: Audio editor Redo announcement when nothing was undone.
        InterfaceText.line("audioEditor.nothingToRedo", "There's nothing to redo.")
    }

    // MARK: - Insert Silence and Chapter Markers

    /// Insert Silence's sheet title.
    static var insertSilenceTitle: String {
        // Translators: Title of the audio editor's Insert Silence sheet.
        InterfaceText.line("audioEditor.insertSilenceTitle", "Insert Silence")
    }

    /// Insert Chapter Marker's sheet title.
    static var insertChapterTitle: String {
        // Translators: Title of the audio editor's Insert Chapter Marker sheet.
        InterfaceText.line("audioEditor.insertChapterTitle", "Insert Chapter Marker")
    }

    /// The label of the silence's length field.
    static var lengthFieldLabel: String {
        // Translators: Label for silence length field and audio length in Audio Info.
        InterfaceText.line("audioEditor.length", "Length")
    }

    /// The label of a chapter marker's title field.
    static var titleFieldLabel: String {
        // Translators: Field label (marker, recording, Edit Details) and Sort option (books and feed-only views).
        InterfaceText.line("common.title", "Title")
    }

    /// What the silence's length field takes, its examples written for the
    /// region, so each is one the field takes.
    static var silenceExplanation: String {
        let seconds = 2.5.interfaceFormatted(fractionDigits: 1)
        // Translators: Insert Silence field help. %1$@: localized seconds ("2.5"). %2$@: minutes and seconds ("1:30").
        return InterfaceText.line("audioEditor.silenceExplanation", "Length of silence to insert: seconds (\(seconds)) or minutes and seconds (\(clock(90))).")
    }

    /// What the chapter marker's title field takes.
    static var chapterExplanation: String {
        // Translators: Audio editor Insert Chapter Marker sheet: title field explanation.
        InterfaceText.line("audioEditor.chapterExplanation", "Title for a chapter marker at the cursor. One already there is renamed.")
    }

    /// The button that inserts.
    static var insertButton: String {
        // Translators: Submit button in Insert Silence and Insert Chapter Marker sheets.
        InterfaceText.line("audioEditor.insertButton", "Insert")
    }

    /// Why a silence of no length, less than one sample, can't be inserted.
    static var silenceTooShort: String {
        // Translators: Audio editor Insert Silence error: zero length.
        InterfaceText.line("audioEditor.silenceTooShort", "Silence must be longer than zero.")
    }

    /// Why a silence of more than a day can't be inserted.
    static var silenceTooLong: String {
        // Translators: Audio editor Insert Silence error: longer than a day.
        InterfaceText.line("audioEditor.silenceTooLong", "Silence can last at most a day.")
    }

    /// Why a blank title can't be a chapter marker's.
    static var chapterNeedsTitle: String {
        // Translators: Audio editor Insert Chapter Marker error: blank title.
        InterfaceText.line("audioEditor.chapterNeedsTitle", "A chapter marker needs a title.")
    }

    /// Why a chapter marker can't be set where the audio ends.
    static var chapterAtTheEnd: String {
        // Translators: Audio editor Insert Chapter Marker announcement and sheet error (cursor at end).
        InterfaceText.line("audioEditor.chapterAtTheEnd", "A chapter marker can't be at the very end of the audio.")
    }

    /// The title Insert Chapter Marker offers: "Chapter 4".
    static func defaultChapterTitle(_ number: Int) -> String {
        chapterSubject(number)
    }

    /// The heading of the chapter markers in the list.
    static var chaptersHeading: String {
        // Translators: Heading of the chapter markers in the audio editor's list.
        InterfaceText.line("audioEditor.chaptersHeading", "Chapter Markers")
    }

    /// The button that removes a chapter marker.
    static var removeButton: String {
        // Translators: Button/action removing marker, bookmark, voice overrides, book/folder, or view filter.
        InterfaceText.line("common.remove", "Remove")
    }

    /// A chapter marker's row in the list: "Chapter 3: Tide Tables, at 12
    /// minutes, 4 seconds".
    static func chapterRow(_ number: Int, title: String, at time: TimeInterval) -> String {
        // Translators: Audio editor chapter list row. %1$@: chapter number (no digit grouping). %2$@: title. %3$@: time in words.
        InterfaceText.line("audioEditor.chapterRow", "Chapter \(String(number)): \(title), at \(spoken(time))")
    }

    /// A chapter marker as its row's buttons and title field name it:
    /// "Chapter 3".
    static func chapterSubject(_ number: Int) -> String {
        // Translators: Audio editor chapter label and default title. %@: chapter number (no digit grouping).
        InterfaceText.line("audioEditor.chapterSubject", "Chapter \(String(number))")
    }

    // MARK: - Punch In

    /// Punch In's title while it records.
    static var stopRecordingTitle: String {
        // Translators: Audio editor Punch In button title while recording.
        InterfaceText.line("audioEditor.stopRecordingTitle", "Stop Recording")
    }

    /// The microphone pop-up's label.
    static var microphoneLabel: String {
        // Translators: Audio editor Punch In microphone pop-up label.
        InterfaceText.line("audioEditor.microphoneLabel", "Microphone for Punch In")
    }

    /// The microphone pop-up's hint.
    static var microphoneHint: String {
        // Translators: Hint of the audio editor's microphone pop-up.
        InterfaceText.line("audioEditor.microphoneHint", "The microphone Punch In records from. TextMouth remembers it, apart from macOS's input.")
    }

    /// Shown in the microphone pop-up with none connected.
    static var noMicrophoneItem: String {
        // Translators: Audio editor microphone pop-up item when none is connected.
        InterfaceText.line("audioEditor.noMicrophoneItem", "No microphone")
    }

    /// Said by Punch In with no microphone connected.
    static var noMicrophone: String {
        // Translators: Audio editor Punch In error: no microphone connected.
        InterfaceText.line("audioEditor.noMicrophone", "No microphone is connected. Connect one to punch in.")
    }

    /// Said before the count-in: what will be recorded, from where, and how
    /// it ends.
    static func punchInStarting(_ punch: AudioEditorPunchIn) -> String {
        guard let range = punch.range else {
            // Translators: Punch In at cursor. %1$@: time in words. %2$@: microphone. Quoted names: controls.
            return InterfaceText.line("audioEditor.punchInStarting.insert", "Recording to insert at \(spoken(punch.place)), from \(punch.microphone), after the beep. Punch In or Stop ends it; Clear Selection discards it.")
        }
        // Translators: Punch In over selection. %1$@: length. %2$@: start (in words). %3$@: microphone. Quoted: controls.
        return InterfaceText.line("audioEditor.punchInStarting.over", "Recording over \(spoken(range.duration)) at \(spoken(punch.place)), from \(punch.microphone), after the beep. Punch In or Stop ends it; Clear Selection discards it.")
    }

    /// The status line's part while a punch-in gets ready.
    static var punchInStartingStatus: String {
        // Translators: Audio editor status line part before punch-in starts.
        InterfaceText.line("audioEditor.punchInStartingStatus", "Getting ready to record")
    }

    /// The status line's part while a punch-in records: the time recorded
    /// and the level.
    static func punchInStatus(elapsed: TimeInterval, level: String) -> String {
        // Translators: Audio editor punch-in status. %1$@: recorded time in words. %2$@: input level.
        InterfaceText.line("audioEditor.punchInStatus", "Recording, \(spoken(elapsed)), level \(level)")
    }

    /// Said as a take under way is discarded.
    static var punchInDiscarded: String {
        // Translators: Audio editor announcement: punch-in recording discarded.
        InterfaceText.line("audioEditor.punchInDiscarded", "Recording discarded.")
    }

    /// Said as a take replaces the selection.
    static func punchedIn(_ length: TimeInterval, replacing replaced: TimeInterval, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Punch-in replace announcement. %1$@: replaced length. %2$@: new length (both in words).
            InterfaceText.line("audioEditor.punchedIn", "Replaced \(spoken(replaced)) with \(spoken(length)) of new recording, which is selected."),
            nowLong(duration)
        ])
    }

    /// Said as a take is inserted at the cursor.
    static func recordingInserted(_ length: TimeInterval, now duration: TimeInterval) -> String {
        SentenceWording.joined([
            // Translators: Punch-in insert announcement. %@: recorded length in words.
            InterfaceText.line("audioEditor.recordingInserted", "Inserted \(spoken(length)) of new recording, which is selected."),
            nowLong(duration)
        ])
    }

    // MARK: - Apply Filter

    /// Apply Filter's sheet title.
    static var filterTitle: String {
        // Translators: Audio editor Undo/Redo edit name and filter sheet title.
        InterfaceText.line("common.applyFilter", "Apply Filter")
    }

    /// The preset pop-up's label.
    static var presetLabel: String {
        // Translators: Audio editor Apply Filter sheet: filter preset pop-up label.
        InterfaceText.line("audioEditor.presetLabel", "Filter")
    }

    /// The label of the line showing a preset's chain.
    static var chainLabel: String {
        // Translators: Label of filter-chain field in preset editor and Apply Filter.
        InterfaceText.line("common.chain", "Chain")
    }

    /// The label of the choice of what to filter.
    static var applyToLabel: String {
        // Translators: Audio editor Apply Filter sheet: scope picker label (selection or whole file).
        InterfaceText.line("audioEditor.applyToLabel", "Apply to")
    }

    /// The button that plays the processed sound.
    static var previewButton: String {
        // Translators: Audio editor Apply Filter sheet: preview button.
        InterfaceText.line("audioEditor.previewButton", "Preview")
    }

    /// The button that stops a preview.
    static var stopPreviewButton: String {
        // Translators: Audio editor Apply Filter sheet: stop preview button.
        InterfaceText.line("audioEditor.stopPreviewButton", "Stop Preview")
    }

    /// Shown when there are no presets.
    static var noPresets: String {
        // Translators: Apply Filter empty state. "Storage settings" and "Audio Editing": tab and group names.
        InterfaceText.line("audioEditor.noPresets", "No filter presets. Add some in Storage settings, under Audio Editing.")
    }

    /// How the choice of what to filter names `target`.
    static func targetTitle(_ target: AudioEditorFilterTarget) -> String {
        switch target {
        case .selection:
            // Translators: Audio editor Apply Filter scope choice (selected audio).
            return InterfaceText.line("audioEditor.targetTitle.selection", "Selection")
        case .wholeFile:
            // Translators: Audio editor Apply Filter scope choice (all audio).
            return InterfaceText.line("audioEditor.targetTitle.wholeFile", "Whole File")
        }
    }

    /// Said as a preview begins.
    static func previewingFilter(_ name: String) -> String {
        // Translators: Audio editor filter preview announcement. %@: preset name.
        InterfaceText.line("audioEditor.previewingFilter", "Previewing \(name).")
    }

    /// Said as Apply previews first, as "Preview filters before applying"
    /// asks.
    static func previewingBeforeApplying(_ name: String) -> String {
        // Translators: Audio editor Apply preview announcement. %@: preset name. "Apply": button name.
        InterfaceText.line("audioEditor.previewingBeforeApplying", "Previewing \(name) first. Choose Apply again to apply it.")
    }

    /// Apply's hint while a press would preview first
    /// (`AudioEditorModel.applyWouldPreview`).
    static var applyPreviewsFirstHint: String {
        // Translators: Audio editor Apply button hint when press previews first.
        InterfaceText.line("audioEditor.applyPreviewsFirstHint", "Plays a preview; choose Apply again to apply.")
    }

    /// Apply's hint while a press applies.
    static var applyHint: String {
        // Translators: Audio editor Apply button hint when press applies the filter.
        InterfaceText.line("audioEditor.applyHint", "Applies the filter.")
    }

    /// Said when there is nothing after the cursor to preview.
    static var nothingToPreview: String {
        // Translators: Audio editor filter preview error: no audio after cursor.
        InterfaceText.line("audioEditor.nothingToPreview", "There's no audio after the cursor to preview.")
    }

    /// Said as a filter begins.
    static func applyingFilter(_ name: String) -> String {
        // Translators: Audio editor announcement when applying a filter. %@: filter preset name.
        InterfaceText.line("audioEditor.applyingFilter", "Applying \(name).")
    }

    /// Said as a filter has been applied, to a selection `length` seconds
    /// long, or to the whole file for nil.
    static func appliedFilter(_ name: String, to length: TimeInterval?, now duration: TimeInterval) -> String {
        let applied = length.map {
            // Translators: Audio editor announcement. %1$@: filter preset name. %2$@: selection length in words.
            InterfaceText.line("audioEditor.appliedFilter.toSelection", "Applied \(name) to \(spoken($0)).")
        // Translators: Audio editor announcement after filtering all audio. %@: filter preset name.
        } ?? InterfaceText.line("audioEditor.appliedFilter.toAllAudio", "Applied \(name) to all of the audio.")
        return SentenceWording.joined([applied, nowLong(duration)])
    }

    // MARK: - Saving and Exporting

    /// A format a save or an export writes, by name: the name Export lists
    /// it by (`AudioExportFormat.title`).
    static func formatName(_ format: AudioRenderFormat) -> String {
        switch format {
        case .aacM4A: return AudioExportFormat.m4a.title
        case .aacM4B: return AudioExportFormat.m4b.title
        case .alacM4A: return AudioExportFormat.appleLossless.title
        case .flac: return AudioExportFormat.flac.title
        case .pcmCAF: return AudioExportFormat.caf.title
        case .pcmWAV: return AudioExportFormat.wav.title
        case .pcmAIFF: return AudioExportFormat.aiff.title
        case .mp3: return AudioExportFormat.mp3.title
        }
    }

    /// Said by Save with nothing to save.
    static var nothingToSave: String {
        // Translators: Audio editor Save announcement (already up to date).
        InterfaceText.line("audioEditor.nothingToSave", "Nothing to save: the book's audio holds every edit.")
    }

    /// The save's sheet title.
    static var savingTitle: String {
        // Translators: Title of audio editor save progress sheet.
        InterfaceText.line("audioEditor.savingTitle", "Saving")
    }

    /// What a save writes, said as it begins and shown in its sheet.
    static func savingDetail(_ duration: TimeInterval, format: String?) -> String {
        guard let format else {
            // Translators: Save progress announcement and sheet text. %@: audio length in words.
            return InterfaceText.line("audioEditor.savingDetail.book", "Saving \(spoken(duration)) of audio into the book.")
        }
        // Translators: Save progress announcement and sheet text. %1$@: length in words. %2$@: format ("M4A (AAC)").
        return InterfaceText.line("audioEditor.savingDetail.format", "Saving \(spoken(duration)) of audio as \(format), the format this book keeps.")
    }

    /// Said when a save or an export writes a format with no place for
    /// chapter markers: "WAV files can't hold chapter markers, so its 3
    /// chapter markers are left out of this file."
    static func chaptersLeftOut(_ count: Int, format: String) -> String {
        // Translators: Save or export notice: format lacks chapters. %1$@: format name ("WAV"). %2$lld: marker count.
        InterfaceText.line("audioEditor.chaptersLeftOut", "\(format) files can't hold chapter markers, so its \(number: count) chapter markers are left out of this file.")
    }

    /// Said after a save or an export whose audio was written but whose
    /// chapter markers could not be (FMT11): "Its 3 chapter markers couldn't
    /// be written into the file, so it has none."
    static func chapterMarkersNotWritten(_ count: Int) -> String {
        // Translators: Save or export notice: chapter markers not written. %lld: marker count.
        InterfaceText.line("audioEditor.chapterMarkersNotWritten", "Its \(number: count) chapter markers couldn't be written into the file, so it has none.")
    }

    /// Put truncation first, before the file name, duration or label result.
    /// For a refused marker list keep the original message and count only
    /// the listener's markers, excluding any automatic opening chapter.
    static func reporting(_ loss: AudioEditRenderer.ChapterLoss?, markers: Int, result: String) -> String {
        guard let loss else { return result }
        if loss.kept == 0 {
            return SentenceWording.joined([result, chapterMarkersNotWritten(markers)])
        }
        return SentenceWording.joined([chaptersLeftOut(loss.total - loss.kept), result])
    }

    /// Says that `count` chapters found no room in a file saved, exported, or
    /// imported.
    static func chaptersLeftOut(_ count: Int) -> String {
        // Translators: First sentence after saving or exporting audio. %lld: chapter markers beyond the format's limit.
        InterfaceText.line("audioEditor.chapterLimit", "\(number: count) chapter markers were left out because the file reached its chapter limit.")
    }

    /// Said as a save ends: the new length, and a new file name when the
    /// format's extension changed it.
    static func saved(_ duration: TimeInterval, renamedTo file: String?) -> String {
        // Translators: Audio editor save done announcement. %@: new audio length in words.
        let saved = InterfaceText.line("audioEditor.saved.book", "Saved. The book's audio is now \(spoken(duration)) long.")
        guard let file else { return saved }
        return SentenceWording.joined([
            saved,
            // Translators: Save done announcement (format changed). %@: new file name.
            InterfaceText.line("audioEditor.saved.format", "Its file is now “\(file)”, since TextMouth can't write its old format.")
        ])
    }

    /// Said after stopping a save before it replaced the book.
    static var saveCancelled: String {
        // Translators: The audio editor kept the pending edits after the save was cancelled.
        InterfaceText.line("audioEditor.saveCancelled", "Save cancelled. Your edits are still in the editor.")
    }

    /// Said when a save fails.
    static func saveFailed(_ reason: String) -> String {
        SentenceWording.joined([
            // Translators: Audio editor save error; reason follows.
            InterfaceText.line("audioEditor.saveFailed", "The edits couldn't be saved."),
            reason
        ])
    }

    /// The export's sheet title while it runs.
    static var exportingTitle: String {
        // Translators: Title of audio editor export progress sheet.
        InterfaceText.line("audioEditor.exportingTitle", "Exporting")
    }

    /// What an export writes, said as it begins and shown in its sheet.
    static func exportingDetail(_ duration: TimeInterval, format: String, file: String) -> String {
        // Translators: Export progress announcement and sheet text. %1$@: length in words. %2$@: format. %3$@: file name.
        InterfaceText.line("audioEditor.exportingDetail", "Exporting \(spoken(duration)) of audio as \(format) to “\(file)”.")
    }

    /// Said as an export ends.
    static func exported(file: String) -> String {
        // Translators: Audio editor export done announcement. %@: file name.
        InterfaceText.line("audioEditor.exported.alone", "Exported “\(file)”.")
    }

    /// Said as an export ends that wrote its label file beside the audio
    /// (FMT06).
    static func exported(file: String, labels: String) -> String {
        // Translators: Export done announcement. %1$@: audio file name. %2$@: label file name.
        InterfaceText.line("audioEditor.exported.labels", "Exported “\(file)” and its labels, “\(labels)”.")
    }

    /// Said as an export ends whose audio was written but whose label file
    /// could not be, for `reason`.
    static func exported(file: String, labelsFailed reason: String) -> String {
        SentenceWording.joined([
            // Translators: Export done announcement (labels failed); reason follows. %@: audio file name.
            InterfaceText.line("audioEditor.exported.couldnt", "Exported “\(file)”, but its labels couldn't be written."),
            reason
        ])
    }

    /// The Export Audio checkbox that writes the markers as labels too, and
    /// its hint (FMT06).
    static var exportLabelsToggle: String {
        // Translators: Checkbox in Export Audio sheet. Audacity: audio editor name.
        InterfaceText.line("audioEditor.exportLabelsToggle", "Also write the markers as Audacity labels")
    }

    static var exportLabelsHint: String {
        // Translators: Hint of Audacity labels checkbox. Audacity: audio editor name.
        InterfaceText.line("audioEditor.exportLabelsHint", "Writes chapter markers and markers beside the audio, in an Audacity label file of the same name.")
    }

    /// The checkbox's hint while the audio has no marker of either kind to
    /// write.
    static var exportLabelsNothingHint: String {
        // Translators: Hint of Audacity labels checkbox when audio has no markers.
        InterfaceText.line("audioEditor.exportLabelsNothingHint", "No chapter markers or markers, so no label file would be written.")
    }

    /// Said as an export ends that was asked for labels but had no marker to
    /// write.
    static func exportedWithoutLabels(file: String) -> String {
        // Translators: Export done announcement (no markers for labels). %@: file name.
        InterfaceText.line("audioEditor.exportedWithoutLabels", "Exported “\(file)”. It has no markers, so no label file was written.")
    }

    /// Said when an export fails.
    static func exportFailed(_ reason: String) -> String {
        SentenceWording.joined([
            // Translators: Audio editor export error; reason sentence follows.
            InterfaceText.line("audioEditor.exportFailed", "The audio couldn't be exported."),
            reason
        ])
    }

    /// Said at each quarter of a long save or export.
    static func percentDone(_ percent: Int) -> String {
        // Translators: Progress/volume percentage in Where Am I?, audio export, move bar, sound effects. %lld: 0 to 100.
        InterfaceText.line("common.countPercent", "\(number: percent) percent")
    }

    /// The label of the progress bar.
    static var progressLabel: String {
        // Translators: Stats settings section heading; audio editor save/export progress bar label.
        InterfaceText.line("common.progress", "Progress")
    }

    /// Export's sheet title.
    static var exportTitle: String {
        // Translators: Title of the audio editor's Export Audio sheet.
        InterfaceText.line("audioEditor.exportTitle", "Export Audio")
    }

    /// The format pop-up's label.
    static var formatLabel: String {
        // Translators: Book Settings audiobook row; Export audio format pop-up; Library view filter condition.
        InterfaceText.line("common.format", "Format")
    }

    /// The button that asks where to export to.
    static var exportButton: String {
        // Translators: Export command in menus, reader toolbar, audio editor shortcut, and Export Audio sheet.
        InterfaceText.line("common.export", "Export…")
    }

    /// What Export… does.
    static var exportButtonHint: String {
        // Translators: Hint of the audio editor's Export… button.
        InterfaceText.line("audioEditor.exportButtonHint", "Exports to a file you choose; the book's own file is unchanged.")
    }

    // MARK: - Reverting

    /// Revert's confirmation question.
    static var revertQuestion: String {
        // Translators: Audio editor Revert to Original confirmation question.
        InterfaceText.line("audioEditor.revertQuestion", "Revert to the original audio?")
    }

    /// What reverting does, with how many edits it undoes and how many
    /// markers it deletes.
    static func revertExplanation(_ count: Int, markers: Int = 0) -> String {
        // Translators: Revert to Original confirmation detail. %lld: undone edit count.
        let undone = InterfaceText.line("audioEditor.revertExplanation.another", "\(number: count) edits are undone. Redo brings them back until you make another edit.")
        guard markers > 0 else { return undone }
        return SentenceWording.joined([
            undone,
            // Translators: Revert to Original confirmation detail. %lld: deleted marker count.
            InterfaceText.line("audioEditor.revertExplanation.markers", "The \(number: markers) markers are deleted, and Redo doesn't bring them back.")
        ])
    }

    /// The button that reverts.
    static var revertButton: String {
        // Translators: Audio editor Revert to Original confirmation button.
        InterfaceText.line("audioEditor.revertButton", "Revert")
    }

    /// Said as Revert to Original ends, having undone `count` edits and
    /// deleted `markers` markers.
    static func reverted(_ count: Int, markers: Int = 0) -> String {
        // Translators: Revert to Original announcement. %lld: undone edit count.
        let reverted = InterfaceText.line("audioEditor.reverted.original", "Reverted to the original audio. Redo brings back the \(number: count) edits.")
        guard markers > 0 else { return reverted }
        return SentenceWording.joined([
            reverted,
            // Translators: Revert to Original announcement (markers deleted). %lld: marker count.
            InterfaceText.line("audioEditor.reverted.markers", "The \(number: markers) markers are deleted.")
        ])
    }

    /// Said by Revert to Original with nothing to undo.
    static var nothingToRevert: String {
        // Translators: Audio editor Revert to Original announcement (no edits).
        InterfaceText.line("audioEditor.nothingToRevert", "Nothing to revert: no edit can be undone.")
    }

    /// Said by Revert to Original when no original is kept.
    static var revertNoOriginal: String {
        // Translators: Audio editor Revert to Original error (no original kept).
        InterfaceText.line("audioEditor.revertNoOriginal", "No original is kept, so it can't be reverted. Undo takes back edits since the last save.")
    }

    // MARK: - Audio Info

    /// Audio Info's sheet title.
    static var infoTitle: String {
        // Translators: Title of the audio editor's Audio Info sheet.
        InterfaceText.line("audioEditor.infoTitle", "Audio Info")
    }

    /// The labels of Audio Info's facts.
    static var lengthLabel: String {
        // Translators: Label for silence length field and audio length in Audio Info.
        InterfaceText.line("audioEditor.length", "Length")
    }

    static var fileLabel: String {
        // Translators: Book Settings heading (file details); file name label in Audio Info.
        InterfaceText.line("audioEditor.fileLabel", "File")
    }

    static var savedAsLabel: String {
        // Translators: Audio editor Audio Info: saved file format label.
        InterfaceText.line("audioEditor.savedAsLabel", "Saved as")
    }

    static var editsLabel: String {
        // Translators: Label of edit count in audio editor Audio Info sheet.
        InterfaceText.line("audioEditor.editsLabel", "Edits")
    }

    static var originalLabel: String {
        // Translators: Picker label in Storage settings (Audio Editing) and Audio Info row label.
        InterfaceText.line("common.originalAudio", "Original audio")
    }

    /// The original policy pop-up's label.
    static var policyLabel: String {
        // Translators: Audio editor Audio Info: book's original audio pop-up label.
        InterfaceText.line("audioEditor.policyLabel", "Original audio for this book")
    }

    /// The policy pop-up's first choice: the global setting, named.
    static func useGlobal(_ global: AudioOriginalPolicy) -> String {
        // Translators: Pop-up choice or checkbox following global setting (Feed/Folder/Reading List/Audio Info). %@: global value.
        InterfaceText.line("common.useTheGlobalSettingValue", "Use the global setting (\(AudioEditingSettingsWording.choiceTitle(global.choice)))")
    }

    /// How the policy pop-up names `choice`.
    static func choiceTitle(_ choice: AudioEditorPolicyChoice, global: AudioOriginalPolicy) -> String {
        switch choice {
        case .global: return useGlobal(global)
        case .keep: return AudioEditingSettingsWording.choiceTitle(.keep)
        case .delete: return AudioEditingSettingsWording.choiceTitle(.delete)
        case .deleteAfterDays: return AudioEditingSettingsWording.choiceTitle(.deleteAfterDays)
        }
    }

    /// The edits, as Audio Info says them: "No edits", "3 edits, all
    /// saved", "3 edits, not all saved".
    static func edits(_ count: Int, unsaved: Bool) -> String {
        guard count > 0 else {
            return unsaved
                // Translators: Audio editor Audio Info edits value (none, unsaved).
                ? InterfaceText.line("audioEditor.edits.noNot", "No edits, not saved")
                // Translators: Audio editor Audio Info edits value (none).
                : InterfaceText.line("audioEditor.edits.noEdits", "No edits")
        }
        return unsaved
            // Translators: Audio editor Audio Info edits value. %lld: edit count.
            ? InterfaceText.line("audioEditor.edits.notAll", "\(number: count) edits, not all saved")
            // Translators: Audio editor Audio Info edits value. %lld: edit count.
            : InterfaceText.line("audioEditor.edits.allSaved", "\(number: count) edits, all saved")
    }

    /// Whether the original is kept, as Audio Info says it.
    static func originalStatus(kept: Bool, deletedAt: Date?) -> String {
        if kept {
            // Translators: Audio editor Audio Info: original audio status (kept).
            return InterfaceText.line("audioEditor.originalStatus.kept", "Kept")
        }
        if let deletedAt {
            // Translators: Audio Info original audio status. %@: deletion date (long form).
            return InterfaceText.line("audioEditor.originalStatus.deleted", "Deleted on \(deletedAt.interfaceFormatted(date: .long, time: .omitted))")
        }
        // Translators: Audio editor Audio Info: original audio status (not kept).
        return InterfaceText.line("audioEditor.originalStatus.notKept", "Not kept")
    }

    /// Said as the book's own policy changes: what it does now.
    static func policyChanged(_ policy: AudioOriginalPolicy?, global: AudioOriginalPolicy) -> String {
        switch policy {
        case nil:
            return SentenceWording.joined([
                // Translators: Announcement: book follows global original policy; detail follows.
                InterfaceText.line("audioEditor.policyChanged.nil", "This book follows the global setting now."),
                AudioEditingSettingsWording.explanation(global)
            ])
        case .keep?:
            // Translators: Announcement: book's original audio set to Keep.
            return InterfaceText.line("audioEditor.policyChanged.keep", "This book keeps its original audio until the book is removed.")
        case .delete?:
            // Translators: Announcement: book's original audio set to Don't keep.
            return InterfaceText.line("audioEditor.policyChanged.delete", "This book keeps no original audio: saved edits change its audio in place, and can't be undone after.")
        case .deleteAfter(let days)?:
            // Translators: Announcement: book's original audio set to days. %lld: days.
            return InterfaceText.line("audioEditor.policyChanged.deleteAfter", "This book keeps its original audio for \(number: Int(days.rounded())) days after it was saved or last edited.")
        }
    }

    // MARK: - Closing

    /// The question asked as a window with unsaved edits closes.
    static func closeQuestion(book: String) -> String {
        // Translators: Audio editor close prompt for unsaved edits. %@: book title.
        InterfaceText.line("audioEditor.closeQuestion", "Save the edits to “\(book)”?")
    }

    /// What its answers do.
    static var closeExplanation: String {
        // Translators: Audio editor close prompt: explains what Discard does.
        InterfaceText.line("audioEditor.closeExplanation", "Not in the book's audio yet. Discard undoes them; next time you edit this book, Redo brings them back until you make another edit.")
    }

    /// The close question's button that discards the edits.
    static var discardButton: String {
        // Translators: Button discarding unsaved audio edits or deleting an unsaved/leftover recording.
        InterfaceText.line("common.discard", "Discard")
    }

    /// Said when the window can't close while work is under way.
    static var closeWhileWorking: String {
        // Translators: Audio editor close error while busy (edit, save, or export).
        InterfaceText.line("audioEditor.closeWhileWorking", "Still working. Close once the change is done.")
    }

    /// Said when the window can't close while a punch-in records.
    static var closeWhileRecording: String {
        // Translators: Audio editor close error during punch-in. "Clear Selection": command name.
        InterfaceText.line("audioEditor.closeWhileRecording", "Recording. Stop or discard it with Clear Selection, then close.")
    }

    /// Said when Discard can't reach the audio as saved.
    static var discardKept: String {
        // Translators: Audio editor Discard error: saved audio unreachable, edits stay.
        InterfaceText.line("audioEditor.discardKept", "The book's audio holds edits its history lost, so they stay, to save or undo next time you edit this book.")
    }

    // MARK: - Quitting

    /// What the question about an editor's unsaved edits explains as
    /// TextMouth quits.
    static var quitExplanation: String {
        // Translators: Quit prompt for unsaved audio edits: explains Discard and Cancel.
        InterfaceText.line("audioEditor.quitExplanation", "TextMouth is quitting and the book's audio doesn't hold these edits yet. Discard undoes them; next time you edit this book, Redo brings them back until you make another edit. Cancel keeps TextMouth open.")
    }

    /// What the question about unsaved edits explains as the editor's book
    /// is removed (B273).
    static var removalExplanation: String {
        // Translators: Book removal prompt for unsaved audio edits: explains Cancel.
        InterfaceText.line("audioEditor.removalExplanation", "You are removing this book, and its audio doesn't hold these edits yet. Cancel keeps the book.")
    }

    /// Said, in the editor of `book`, when TextMouth can't quit while its
    /// work is under way.
    static func quitWhileWorking(book: String) -> String {
        // Translators: Quit error while audio editor is busy. %@: book title.
        InterfaceText.line("audioEditor.quitWhileWorking", "“\(book)” is still working. Quit once the change is done.")
    }

    /// Said, in the editor of `book`, when TextMouth can't quit while a
    /// punch-in records there.
    static func quitWhileRecording(book: String) -> String {
        // Translators: Quit error during punch-in. %@: book title. "Clear Selection": command name.
        InterfaceText.line("audioEditor.quitWhileRecording", "“\(book)” is recording. Stop or discard it with Clear Selection, then quit.")
    }

    // MARK: - The Commands

    /// The names of the editor's groups of buttons, as headings.
    static var listenHeading: String {
        // Translators: Audio editor Listen and Move buttons heading.
        InterfaceText.line("audioEditor.listenHeading", "Listen and Move")
    }

    /// The heading of the selection's and the markers' buttons.
    static var selectHeading: String {
        // Translators: Audio editor Select and Mark buttons heading.
        InterfaceText.line("audioEditor.selectHeading", "Select and Mark")
    }

    /// The heading of the saving buttons.
    static var fileHeading: String {
        // Translators: Audio editor Save and Export buttons heading.
        InterfaceText.line("audioEditor.fileHeading", "Save and Export")
    }

    /// What `action`'s button does, as its hint says, before its shortcut;
    /// empty for an action that isn't the editor's.
    static func explanation(of action: ShortcutAction) -> String {
        switch action {
        case .editorPlayPause:
            // Translators: Hint of the audio editor's Play or Pause button.
            return InterfaceText.line("audioEditor.explanation.editorPlayPause", "Plays from the cursor, or pauses.")
        case .editorStop:
            // Translators: Hint of the audio editor's Stop button.
            return InterfaceText.line("audioEditor.explanation.editorStop", "Stops playing, and goes back to where playing began.")
        case .editorSkipBack:
            // Translators: Hint of the audio editor's Skip Back button.
            return InterfaceText.line("audioEditor.explanation.editorSkipBack", "Moves the cursor back one second.")
        case .editorSkipForward:
            // Translators: Hint of the audio editor's Skip Forward button.
            return InterfaceText.line("audioEditor.explanation.editorSkipForward", "Moves the cursor forward one second.")
        case .editorSkipBackLong:
            // Translators: Hint of the audio editor's Skip Back Long button.
            return InterfaceText.line("audioEditor.explanation.editorSkipBackLong", "Moves the cursor back ten seconds.")
        case .editorSkipForwardLong:
            // Translators: Hint of the audio editor's Skip Forward Long button.
            return InterfaceText.line("audioEditor.explanation.editorSkipForwardLong", "Moves the cursor forward ten seconds.")
        case .editorSkipBackShort:
            // Translators: Hint of the audio editor's Skip Back Short button.
            return InterfaceText.line("audioEditor.explanation.editorSkipBackShort", "Moves the cursor back a tenth of a second.")
        case .editorSkipForwardShort:
            // Translators: Hint of the audio editor's Skip Forward Short button.
            return InterfaceText.line("audioEditor.explanation.editorSkipForwardShort", "Moves the cursor forward a tenth of a second.")
        case .editorGoToStart:
            // Translators: Hint of the audio editor's Go to Start button.
            return InterfaceText.line("audioEditor.explanation.editorGoToStart", "Moves the cursor to the start of the audio.")
        case .editorGoToEnd:
            // Translators: Hint of the audio editor's Go to End button.
            return InterfaceText.line("audioEditor.explanation.editorGoToEnd", "Moves the cursor to the end of the audio.")
        case .editorGoToTime:
            // Translators: Hint of the audio editor's Go to Time button.
            return InterfaceText.line("audioEditor.explanation.editorGoToTime", "Moves the cursor to a time you type.")
        case .editorPreviousChapter:
            // Translators: Hint of the audio editor's Previous Chapter button.
            return InterfaceText.line("audioEditor.explanation.editorPreviousChapter", "Moves the cursor to the previous chapter marker.")
        case .editorNextChapter:
            // Translators: Hint of the audio editor's Next Chapter button.
            return InterfaceText.line("audioEditor.explanation.editorNextChapter", "Moves the cursor to the next chapter marker.")
        case .editorPreviousPause:
            // Translators: Hint of the audio editor's Previous Pause button.
            return InterfaceText.line("audioEditor.explanation.editorPreviousPause", "Moves the cursor to the end of the previous pause.")
        case .editorNextPause:
            // Translators: Hint of the audio editor's Next Pause button.
            return InterfaceText.line("audioEditor.explanation.editorNextPause", "Moves the cursor to the end of the next pause.")
        case .editorWhereAmI:
            // Translators: Hint of the audio editor's Where Am I button.
            return InterfaceText.line("audioEditor.explanation.editorWhereAmI", "Says where the cursor is, in which chapter, and what is selected.")
        case .editorMarkIn:
            // Translators: Hint of the audio editor's Mark In button.
            return InterfaceText.line("audioEditor.explanation.editorMarkIn", "Marks the selection's start at the cursor.")
        case .editorMarkOut:
            // Translators: Hint of the audio editor's Mark Out button.
            return InterfaceText.line("audioEditor.explanation.editorMarkOut", "Marks the selection's end at the cursor.")
        case .editorSelectToPreviousPause:
            // Translators: Hint of the audio editor's Select to Previous Pause button.
            return InterfaceText.line("audioEditor.editorSelectToPreviousPause", "Selects from the end of the previous pause to the cursor.")
        case .editorSelectToNextPause:
            // Translators: Hint of the audio editor's Select to Next Pause button.
            return InterfaceText.line("audioEditor.explanation.editorSelectToNextPause", "Selects from the cursor to the end of the next pause.")
        case .editorSelectChapter:
            // Translators: Hint of the audio editor's Select Chapter button.
            return InterfaceText.line("audioEditor.explanation.editorSelectChapter", "Selects the chapter the cursor is in.")
        case .editorSelectAll:
            // Translators: Hint of the audio editor's Select All button.
            return InterfaceText.line("audioEditor.explanation.editorSelectAll", "Selects all of the audio.")
        case .editorClearSelection:
            // Translators: Hint of the audio editor's Clear Selection button.
            return InterfaceText.line("audioEditor.explanation.editorClearSelection", "Clears the selection.")
        case .editorSpeakSelection:
            // Translators: Hint of the audio editor's Speak Selection button.
            return InterfaceText.line("audioEditor.explanation.editorSpeakSelection", "Says where the selection starts and ends, and how long it is.")
        case .editorPlaySelection:
            // Translators: Hint of the audio editor's Play Selection button.
            return InterfaceText.line("audioEditor.explanation.editorPlaySelection", "Plays the selection, and stops at its end.")
        case .editorAddMarker:
            // Translators: Hint of the audio editor's Add Marker button.
            return InterfaceText.line("audioEditor.explanation.editorAddMarker", "Drops a marker at the cursor, even while the audio plays.")
        case .editorShowMarkers:
            // Translators: Hint of the audio editor's Show Markers button.
            return InterfaceText.line("audioEditor.explanation.editorShowMarkers", "Lists markers, chapter markers, and pauses, to go to, name, select, or delete.")
        case .editorUndo:
            // Translators: Hint of the audio editor's Undo button.
            return InterfaceText.line("audioEditor.explanation.editorUndo", "Undoes the newest edit.")
        case .editorRedo:
            // Translators: Hint of the audio editor's Redo button.
            return InterfaceText.line("audioEditor.explanation.editorRedo", "Redoes the edit undone last.")
        case .editorCut:
            // Translators: Hint of the audio editor's Cut button. "Paste": command name.
            return InterfaceText.line("audioEditor.explanation.editorCut", "Cuts the selection out, and keeps it for Paste.")
        case .editorCopy:
            // Translators: Hint of the audio editor's Copy button. "Paste": command name.
            return InterfaceText.line("audioEditor.explanation.editorCopy", "Copies the selection for Paste.")
        case .editorPaste:
            // Translators: Hint of the audio editor's Paste button.
            return InterfaceText.line("audioEditor.explanation.editorPaste", "Pastes at the cursor, or over the selection. Right after a cut, it moves the audio.")
        case .editorTrimToSelection:
            // Translators: Hint of the audio editor's Trim to Selection button.
            return InterfaceText.line("audioEditor.explanation.editorTrimToSelection", "Keeps only the selection.")
        case .editorInsertSilence:
            // Translators: Hint of the audio editor's Insert Silence button.
            return InterfaceText.line("audioEditor.explanation.editorInsertSilence", "Inserts a silence of a length you type at the cursor.")
        case .editorInsertChapter:
            // Translators: Hint of the audio editor's Insert Chapter Marker button.
            return InterfaceText.line("audioEditor.explanation.editorInsertChapter", "Sets a chapter marker at the cursor, with a title you type.")
        case .editorApplyFilter:
            // Translators: Hint of the audio editor's Apply Filter button.
            return InterfaceText.line("audioEditor.explanation.editorApplyFilter", "Runs a filter preset over the selection or the whole file.")
        case .editorPunchIn:
            // Translators: Hint of the audio editor's Punch In button. "Stop": button name.
            return InterfaceText.line("audioEditor.explanation.editorPunchIn", "Records over the selection, or at the cursor, after a beep. Again, or Stop, ends it.")
        case .editorSave:
            // Translators: Hint of the audio editor's Save button.
            return InterfaceText.line("audioEditor.explanation.editorSave", "Saves the edits into the book's audio file, in the format the book keeps.")
        case .editorExport:
            // Translators: Hint of the audio editor's Export button.
            return InterfaceText.line("audioEditor.explanation.editorExport", "Exports to a file outside the library, in a format you choose.")
        case .editorRevert:
            // Translators: Hint of the audio editor's Revert to Original button. "Redo": command name.
            return InterfaceText.line("audioEditor.explanation.editorRevert", "Undoes every edit, back to the original; Redo brings them back.")
        case .editorInfo:
            // Translators: Hint of the audio editor's Audio Info button.
            return InterfaceText.line("audioEditor.explanation.editorInfo", "Shows length, file, and edits; sets what happens to the original audio.")
        default: return ""
        }
    }

    /// A button's hint: what it does, then its shortcuts in force.
    static func hint(for action: ShortcutAction, bindings: [KeyBinding]) -> String {
        SentenceWording.joined([explanation(of: action), shortcutSentence(bindings)])
    }

    /// The shortcuts of a command in words, each as the Shortcuts tab says
    /// it (`KeyBinding.accessibleDisplayString`, from the one table of key
    /// names, `KeyBinding.keyNames`): "Shortcut: Shift + J.", "Shortcuts: J
    /// or Comma.", "No shortcut."
    static func shortcutSentence(_ bindings: [KeyBinding]) -> String {
        guard !bindings.isEmpty else {
            // Translators: Ends an audio editor button hint when there is no shortcut.
            return InterfaceText.line("audioEditor.shortcutSentence.none", "No shortcut.")
        }
        // The keys are named in the region's own list style: "J or Comma",
        // and "J, Comma, or Period" in English.
        let names = bindings.map(\.accessibleDisplayString).formatted(.list(type: .or, width: .standard).locale(InterfaceLanguage.current.locale))
        return bindings.count == 1
            // Translators: End of button hint in audio editor or Record window. %@: spoken key, such as "Shift + J".
            ? InterfaceText.line("common.shortcutValue", "Shortcut: \(names).")
            // Translators: Ends an audio editor button hint. %@: shortcut list ("J or Comma").
            : InterfaceText.line("audioEditor.shortcutSentence.shortcuts", "Shortcuts: \(names).")
    }
}
