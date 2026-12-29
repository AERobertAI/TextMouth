# Audio edits set aside
<!-- id: audio-edits-set-aside; keys: Start Over, Kept Copies, takes-set-aside, edits.json.set-aside, recorded or pasted sound, Put Back, FR127, B208; src: TextMouth/Services/AudioEditing/AudioEditSetAside.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Phone/KeptCopiesModel.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md); the edits in use are in [Audio edits](audio-edits.md).
A sound set aside can be the only recording of something the listener said, so no code deletes one that an edit may still need.

## What is set aside, and who lists it
<!-- id: audio-edits-set-aside-files; keys: AudioEditSetAside, found, copies, marker, track, digest, unreadable history, title of a track; src: TextMouth/Services/AudioEditing/AudioEditSetAside.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Phone/PhoneKeptCopy.swift -->

- Start Over writes a whole copy of edits.json beside it, and copies the takes those edits use to audioEdits/takes-set-aside.
  The copy's name holds the track's number and a digest of the bytes (`AudioEditPackage.marker(for:track:)`), so a changed copy names no track.
  Copies of TextMouth 0.6.19 and earlier have no track in their name; the edits that the next history lacks tell it, and none when several could be meant.
- Both sync with the book; a history that can't be read stays on its device (`StoreBackup.isDeviceCopy`).
- `AudioEditSetAside.found(in:isAwaitingVersion:)` lists them for Kept Copies, and changes and downloads nothing.
- Play (`AudioEditSession.preview`) renders into a folder of its own, and stops when the list closes or a book begins to play.
- Put Back (`AudioEditSession.putBack`) first proves that the edits fit the book's audio, by its checksum or a shared original.
  Then one locked step brings their sounds back, sets the edits in use aside, and replaces the history.

## When a sound may go
<!-- id: audio-edits-set-aside-hold; keys: Hold, References, permitsSyncRemoval, FU108, lockPackage, writing, delete a recording; src: TextMouth/Services/AudioEditing/AudioEditSetAside.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreUpdate.swift -->

- `AudioEditSetAside.hold(on:in:isAwaitingVersion:)` says why one can't: an edit in use names it, also an undone one; a kept copy names it; another device's changes may be on their way; or a history can't be read.
  A history that is damaged or newer than this TextMouth counts as needing every sound.
- It is asked again right before the deletion, and once more whether the histories are still the ones it read (`References.stillCurrent(in:)`).
- Whoever changes the histories or deletes takes holds the package's lock (`AudioEditHistoryStore.writing(in:bookFile:_:)`), which never waits: a second program is refused.
  TextMouth 0.6.19 and earlier don't know this lock.
- Sync asks `References.permitsSyncRemoval(of:in:retiring:)` before it takes a sound away, so the copy that this device's edits use stays.
  A different sound under the same name is kept beside the arriving one.
