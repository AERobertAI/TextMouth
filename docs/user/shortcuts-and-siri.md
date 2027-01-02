# Shortcuts and Siri
<!-- id: shortcuts-and-siri; keys: Siri, Shortcuts app, App Intents, voice command, automation; src: TextMouth/Intents/AppActions.swift, TextMouth/Intents/TextMouthShortcuts.swift -->

TextMouth has seven actions in Apple's Shortcuts app on the Mac and the iPhone, and you can ask Siri for five of them.
The Shortcuts part of TextMouth's own Settings is something else: there you [change its keys](settings-shortcuts.md).

## What you can ask Siri
<!-- id: siri-phrases; keys: voice, phrase, hands free, sleep timer; src: TextMouth/Intents/TextMouthShortcuts.swift, TextMouth/Intents/SetSleepTimerIntent.swift, TextMouth/Intents/OpenBookIntent.swift, TextMouth/Intents/WhereAmIIntent.swift -->

- "Continue listening in TextMouth" plays the open book.
  With no book open, it opens the one you read last and plays it.
- "Pause TextMouth" pauses the book.
- "Set a sleep timer in TextMouth" asks for the minutes, from 1 to 480, and plays the book if it was paused.
- "Open a book in TextMouth" asks which book and opens it.
- "Where am I in TextMouth" tells you the book, the heading, the percentage and the time left.

Siri or Shortcuts says the answers, and TextMouth itself stays silent, so you hear each one once.
Continue Listening and Pause have no answer but the book and the silence.

## The actions in the Shortcuts app
<!-- id: shortcuts-actions; keys: Continue Listening, Set Sleep Timer, Open Book, Add to Library, Add from URL, automation, alarm; src: TextMouth/Intents/ContinueListeningIntent.swift, TextMouth/Intents/PauseIntent.swift, TextMouth/Intents/BookEntity.swift, TextMouth/Intents/AddToLibraryIntent.swift, TextMouth/Intents/AddFromURLIntent.swift -->

Search the actions there for TextMouth.

- Continue Listening ends once the book plays, so Set Sleep Timer can come next in the same shortcut.
- Open Book offers the 20 books you opened last, and finds any other as the Library's search does.
- Where Am I? and Set Sleep Timer also hand their sentence to the next step as text.
- Add to Library adds the files that the step before gives it.
- Add from URL adds the book or the page at a web address, by the rules of [Add from URL…](adding-books.md#add-from-url).
  It asks you first when the address isn't private (http) or is on your own network.
  On macOS 14, where an action can't ask, it adds nothing and says why.
- Both put the book in the library's top folder and open nothing.
  They say "Importing" and the name, and TextMouth tells you the end, as of any import.

## When an action can't do its work
<!-- id: shortcuts-refusals; keys: error, locked iPhone, 30 seconds, 20 seconds, password, call; src: TextMouth/Intents/AppActions.swift, TextMouth/Intents/ActionRefusal.swift -->

- It says why in TextMouth's own words, such as "No book is loaded." or, on an iPhone in a call, "Can't play: a call or another app is using the audio."
- It waits up to 20 seconds for your library and for a book to open.
- A locked iPhone asks you to unlock it for Open Book, Add to Library and Add from URL, and not for the others.
- An iPhone ends an action after about 30 seconds when TextMouth isn't on the screen.
  Fetch a large book with Add from URL… in TextMouth itself.
- Of a book with a password, Where Am I? leaves out the heading, since a shortcut can keep its answer or send it on.

## Send a web page to TextMouth
<!-- id: shortcuts-web-page; keys: share sheet, Safari, Show in Share Sheet, textmouth://add, URL scheme, link, open -a; src: TextMouth/Models/AddLink.swift, TextMouth/Views/Library/AddFromURLSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift; status: incomplete; issues: FR73 -->

TextMouth isn't in the share sheet by itself, but a shortcut of yours can be.

1. In the Shortcuts app, make a shortcut with TextMouth's action Add from URL.
2. Open the shortcut's details and turn on Show in Share Sheet.
   A new step at the top says what the shortcut takes; leave only URLs and Safari webpages in it.
3. In Add from URL, set the web address to Shortcut Input.

Apple's guide has the steps for the [iPhone](https://support.apple.com/guide/shortcuts/launch-a-shortcut-from-another-app-apd163eb9f95/ios) and the [Mac](https://support.apple.com/guide/shortcuts-mac/launch-a-shortcut-from-another-app-apd163eb9f95/mac).
On the Mac, the system wants a permission the first time.

A link does it too: `textmouth://add?url=ADDRESS`, with the page's address percent-encoded.
It brings TextMouth forward with Add from URL… filled in, and adds nothing until you choose Add.

- Over another sheet the link does nothing, as that may hold text you typed, and VoiceOver says "Close this first."
- The address begins with http:// or https://, has at most 2,048 characters and holds no name or password.
  For any other, the sheet opens empty and says "That address isn't a web address TextMouth can open."

On the Mac, `open -a TextMouth https://example.com/page` in Terminal fills in the sheet too.
