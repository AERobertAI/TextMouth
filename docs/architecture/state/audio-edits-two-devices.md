# Audio edits from another device
<!-- id: audio-edits-elsewhere; keys: B503, B512, editedElsewhere, two Macs, shared data folder, wayBack, catchUp; src: TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/AudioEditorModel+Editing.swift, TextMouth/Models/AudioEditList.swift, TextMouth/Models/AudioEditPlaces.swift -->

Part of [Audio edits](audio-edits.md).

Two Macs can have the editor open on one book of a shared data folder.

- A command looks at the list on the disk first, under the history's lock (`AudioEditSession.changeList`).
  If its edits aren't those the session knows (`AudioEditList.isUnchanged(since:)`; markers don't count, nor does an original that a save kept before it failed), the command does nothing and throws `AudioEditError.editedElsewhere`.
  The session takes the other edits over (`takeOver`), and `onTakenOver` gives the editor the way there, so its cursor and selection stay at their sound.
  After a save there is no such way, and the selection is cleared.
- Export, Copy, Punch In and a filter's preview change no list, so each looks by itself first (`AudioEditSession.requireAudioAsHeard`).
  After a save on the other Mac they would otherwise read the new file as if this session's edits still belonged to it.
- Save takes them over too (`catchUp`) and goes on, except in a book with sections, whose listener hears them first (DR30).
- A save moves places from the file that the book's row names, through every save since (`AudioEditPlaces.Edition`), not only through its own.
- `AudioEditedFile.wayBack` leads from the file to a list that has dropped one of its edits, as when a saved edit is undone and another made.
  A list from before 0.6.23 lacks it.
