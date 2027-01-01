# fix-spine on fix/0622-spine

Read fix-wave.md beside this file and B442.

1. B442. Preserve reading order with supported XHTML fallbacks, including chains and cycles. Respect working primary items, explicit duplicates and existing resource/navigation contracts. Test reachable content and reporting when no supported version is found. Own only EPUB parsing, navigation and related tests. Avoid shared HTML reading and DAISY helpers.
2. B488. Check the media type before treating a compressed Office member as a readable alternative.
   Include a JPEG to DOCX to XHTML example, genuine XML and HTML cases, and preserve SVG behavior.
   Continue on the current branch without moving its existing tip.
3. B492. Keep a playable overlay when a missing chapter is replaced by a readable alternative with no overlay of its own.
   Add a regression test for the original audio and the replacement text.
4. B494. Test an alternative with a text-only overlay file or one whose audio is missing.
   Keep the original when no playable clip comes from the alternative, preserving duplicate handling and the existing refusal rules.
