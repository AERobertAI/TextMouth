# search-marks on fix/0622-search-marks

Read wave.md beside this brief.

1. Fix FU146's search for a typed hyphen across U+2010, U+2011 and en dash on both apps.
   Cover forward and backward search, matching and original ranges including Unicode, and consistency with library search where applicable.
   Respect exact and regular expression modes.
2. Investigate the same issue's digit-led text rule and transcript matches and fix with regression coverage where the contract is clear.

Leave the other FU146 items open.
Stay out of metadata, EPUB parsing, the VoiceOver window code and picture caches.
