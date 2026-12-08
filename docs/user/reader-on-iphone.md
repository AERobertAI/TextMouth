# The reader on the iPhone
<!-- id: reader-on-iphone; keys: iPhone reader, Book content, Book Actions, Sleep Timer, Go To, skip buttons, long press, VoiceOver order; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

Part of [TextMouth's documentation](../../README.md).
The Mac's reader windows are in [Reader windows](reader-windows.md); this page says how the iPhone's reader is laid out and what VoiceOver reads there.

## What VoiceOver passes, in order
<!-- id: iphone-reader-order; keys: swipe order, controls, Book Actions, skips hidden, timer under Play; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

After Back and the title, VoiceOver passes these, one swipe each:

- Book content.
- Skip backward, Play, and Skip forward.
- The Sleep Timer, only while a timer runs: its value is the time left.
- Where Am I?, Navigation unit, and Speed.
- Add bookmark, Bookmarks, and Headings.
- Go To, Return, and Book Actions.
- Show text as, last.

Play is adjustable: swipe up or down on it to move forward or back by the navigation unit, which can be a heading, so the reader has no Previous Heading or Next Heading buttons.
Skip backward and Skip forward make the same moves.
Settings has a switch, Hide skip buttons from VoiceOver, which is off; turn it on and VoiceOver passes over the skips, which stay for touch, Voice Control, and Switch Control.

## Book content
<!-- id: iphone-reader-book-content; keys: text area, highlight, follow, scroll; src: TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookTextView.swift -->

Book content is one element holding the passage at the reading place, so one swipe passes the whole text.
VoiceOver's rotor moves through it by line, word, and character.
It is the main area of the screen, about twelve lines by default (see Settings for the reader, below) and never more than 55% of the height, so Play is on the first screen at any text size.

- The sentence being spoken has a yellow background, for sight; it changes nothing VoiceOver reads and moves no focus.
- While the book plays, the highlight moves with the speech once a second and the text scrolls to keep it in view.
  It holds still while VoiceOver's focus is in the text, unless Follow in Braille is on, and for 5 seconds after you scroll the text with a finger.
- While the book plays, a new passage replaces the text about every 10 seconds, under the same rules.

## Book Actions and the Sleep Timer
<!-- id: iphone-reader-book-actions; keys: menu, Sleep Timer, Reset Timer, Cancel Timer, shake, Search in Book, Voice, focus; src: TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneControlDescription.swift, TextMouth/Phone/PhoneShakeRestart.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Phone/PhoneReaderState.swift -->

- Book Actions is a menu: double tap it, then choose Search in Book, Sleep Timer, Voice, Book Info, or Export this book.
  Each opens its sheet, and when the sheet closes, VoiceOver's focus returns to Book Actions.
- In a text book, Go to Spoken Passage follows Export this book and opens no sheet: it takes VoiceOver to the paragraph being spoken (see Show text as, below).
- Edit Audio… follows Export this book, for the audiobooks whose Library row offers it and by the same rule; Describe Pictures…, for a book with pictures to describe, comes after them.
  Neither opens a sheet of the reader's.
  Edit Audio… closes the reader and opens the editor, and when the editor closes you are in the Library with VoiceOver's focus on the book's row; a book that was playing stays paused.
  See [Editing audio](editing-audio.md).
- While a timer runs, the Sleep Timer shows after Skip forward with the time left.
  Double tap it to open the Sleep Timer sheet, or choose one of its actions first:
  - Reset Timer starts it again at its full length and plays the book, and VoiceOver's focus stays on the control;
  - Cancel Timer stops it, and focus goes to Play.
- When a timer ends by itself, focus goes to Play, not to the top of the screen.
- Within a minute after a timer ends by itself, shaking the iPhone starts the same timer again and plays the book.
  This works anywhere a book is open while TextMouth is in front, and Settings' Shake to restart the timer switch, which is on, turns it off.
  A timer you cancelled is not restarted by a shake.

## Show text as
<!-- id: iphone-reader-show-text-as; keys: Formatted text, Plain text, Hidden, web view, paragraph, Go to Spoken Passage, page language; src: TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift; status: planned; issues: FR78 -->

Show text as is the last button on the screen, after Book Actions.
VoiceOver reads it as "Show text as, Plain text, button", and each double tap changes the value to the next of three: Plain text, Formatted text, Hidden, and back to Plain text.
Its choice is kept on this iPhone, not synced, and it is the same for every book.
Plain text, until you choose, is the text described under Book content above.

- Formatted text takes Book content's place, at the same height.
  VoiceOver reads it as a web page named Book content: one element to a paragraph, and each heading on the headings rotor.
  A page break reads as "Page 12, page break".
  The sentence being spoken has a light background and the word a darker one with an underline, so they differ without color, in light and dark mode and with Increase Contrast.
  They move with the speech, and the text scrolls to keep them in view.
  While VoiceOver is in the text, and for 5 seconds after you scroll it, the text holds still: it neither scrolls nor loads another chapter or another part of this one, and the highlights move on only while the speech stays in the part shown.
  Unlike the plain text, it holds still even with Follow in Braille on.
- Hidden removes Book content from the screen, so Play's row comes first.
  Nothing else moves, and VoiceOver stays on Show text as.
- When the book names its language, each paragraph and heading says it, so VoiceOver reads the book in a voice for that language.
  A book that names none says none, and VoiceOver reads it as it reads any text that names no language.
- With the book paused, double tapping a paragraph plays from its start.
  Without VoiceOver, tap a paragraph twice within 0.4 seconds.
- Go to Spoken Passage, in Book Actions, scrolls the text to the paragraph being spoken and puts VoiceOver on it.
  In plain text or Hidden it says "Go to Spoken Passage works in formatted text."
  Nothing else moves VoiceOver.
- An audiobook has no text to format: Show text as stays, and pressing it says "Plain text".
- While a book is loading, or locked behind a password, the plain text's words stand in place of formatted text.
- If the page can't be shown, it says "Formatted text can't be shown." under Book content, and if its highlight can't follow the speech in a chapter, "Formatted text can't follow the speech in this chapter."
  The book goes on playing, and Plain text shows it as before.

Not yet built (FR78): settings to move VoiceOver with the speech and to play from where VoiceOver is, so that today only the speech moves the highlight, never VoiceOver.
A long chapter shows a window of up to 200,000 characters around the place, without Previous part and Next part buttons.
Links, a book's own style and markup, and show notes in the page come in later phases.
The formatted text has not yet been tried on an iPhone with VoiceOver, so these are still to be checked by hand:
- whether the text holds still while VoiceOver is in it;
- whether a double tap on a paragraph plays from it, and a two-finger double tap plays and pauses from inside the text;
- whether Go to Spoken Passage puts VoiceOver on the paragraph;
- how many swipes it takes to go from the text to Play in a long chapter.

## Settings for the reader
<!-- id: iphone-reader-settings; keys: Book content height, Short, Medium, Tall, Hide skip buttons, Shake to restart the timer; src: TextMouth/Phone/PhoneBookContentHeight.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Phone/PhoneDefaults.swift -->

Settings has three rows for the reader:
- Book content height, Short, Medium, or Tall: about 6, 12, or 18 lines of text, Medium until you choose, and never more than 55% of the screen.
- Hide skip buttons from VoiceOver, under Reading.
- Shake to restart the timer, under Sleep Timer.

## Go To's value
<!-- id: iphone-reader-go-to-value; keys: page, time, Go To; src: TextMouth/Phone/PhoneReaderControls.swift -->

Go To reads the place it would start from, as the sheet's fields do: the page and then the time, as in "Page 112 of 300, 1:02:03".
A book of fewer than two pages leaves the page out, and a book still loading has no value.
VoiceOver reads it when you reach Go To and doesn't announce it as the place moves.

## Changing the voice
<!-- id: iphone-reader-voice-change; keys: voice, Voice sheet, speech restarts; src: TextMouth/Services/SpeechService.swift -->

A voice chosen while the book plays or is paused takes effect at once: speech goes on from the start of the word you were at, in the new voice, and if the book was paused, Play starts there.
