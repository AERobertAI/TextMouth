# The reader's settings on the iPhone
<!-- id: iphone-reader-settings; keys: Book content height, Short, Medium, Tall, Hide skip buttons, Shake to restart the timer, Follow in Braille, Reading; src: TextMouth/Views/Settings/MiscellaneousSettingsView.swift, TextMouth/Phone/PhoneBookContentHeight.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Phone/PhoneDefaults.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift -->

Part of [TextMouth's documentation](../../README.md).
What each part of the reader does is in [The reader on the iPhone](reader-on-iphone.md), and every other setting in [Settings](settings.md).

## Under Reading
<!-- id: iphone-reader-settings-reading; keys: Move VoiceOver to the spoken paragraph, Highlight each word, Play from VoiceOver's place, Use the book's style, Book content height, Hide skip buttons, Sounds; src: TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Phone/PhoneBookContentHeight.swift, TextMouth/Models/BookContentWording.swift -->

- Move VoiceOver to the spoken paragraph, off.
  While VoiceOver is in the book's text, it moves on with the speech: in the formatted text, VoiceOver goes to each new paragraph; in the plain text, the text moves on under VoiceOver, as the switch's earlier name, Follow in Braille, did.
  Once VoiceOver leaves the text, it stays where you put it.
  Until you set it, it keeps what Follow in Braille was left at.
- Highlight each word, on: the formatted text marks the word being spoken as well as its sentence.
- Play from VoiceOver's place, off: see [Following the speech](reader-on-iphone.md#following-the-speech-and-a-long-chapters-parts).
  Its hint is "While the book is paused and VoiceOver is in formatted text, a two-finger double tap plays from VoiceOver's paragraph."
- Ask before opening web links, on: a web link in formatted text, or in a feed's description, asks before it opens your browser or mail app (see [Web links in formatted text](reader-on-iphone.md#web-links-in-formatted-text)).
  Its hint is "A web link in formatted text or in a feed's description asks before it opens your browser or mail app."
- Use the book's style, on: an EPUB, HTML, DAISY, or web archive book's own pages show in the publisher's fonts, colors, and layout (see [A book's own pages in formatted text](reader-on-iphone.md#a-books-own-pages-in-formatted-text)).
  Its caption names those four kinds of book and ends "What is read aloud stays the same."
- Book content height, Short, Medium, or Tall: about 6, 12, or 18 lines of text, Medium until you choose, and never more than 55% of the screen.
- Hide skip buttons from VoiceOver.
- Sounds, the short sounds for Where Am I?, Play, Pause, and the skips (see [Sound effects](reader-speech-problems.md#sound-effects)).

This iPhone keeps Move VoiceOver to the spoken paragraph for itself; Highlight each word, Play from VoiceOver's place, Ask before opening web links, and Use the book's style travel in config.json (see [Settings](settings.md#formatted-text-following-the-speech)).

## Under other headings
<!-- id: iphone-reader-settings-others; keys: Shake to restart the timer, restart-timer gesture, Add gesture step, Gesture time window, Text, Repeated Symbols; src: TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Views/Settings/MiscellaneousSettingsView.swift -->

- [Keep encrypted text for protected books](book-passwords.md#keeping-the-text-for-next-time), under Storage, is on at first.
- Shake to restart the timer, under Sleep Timer.
- Enable restart-timer gesture, under Sleep Timer, is off at first.
  Turn it on to [restart the timer from headphones](reader-media-and-sleep-timer.md#showing-setting-and-restarting-the-timer).
  Under Gesture pattern, choose the command for each step, as in "Step 1".
  To take it out, use the next button, "Remove step 1".
  Add gesture step follows the steps, then Current pattern and the Gesture time window slider, from half a second to ten seconds.
  You can have one to eight steps.
  VoiceOver stays on Add or on the next step's Remove button and reads the pattern.
  Remove the last step and focus goes to the step before it instead.
- [Pause between headings](book-information.md#pause-between-headings), under Playback between Rewind on Resume and Punctuation Pauses.
- Text, in its own section after Punctuation Pauses: the rules that change what the voice says, and Repeated Symbols (see [Text rules on the iPhone](settings.md#text-rules-on-the-iphone)).
