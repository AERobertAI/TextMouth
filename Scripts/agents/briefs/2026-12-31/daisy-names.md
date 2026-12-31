# daisy-names on feature/0622-daisy-names

Read wave.md beside this brief.
This is the next part of B390, from feature/0622-author-list.
Stay on that base, without merging or rebasing.

1. Carry every author through DAISY metadata into imported books using the new NamedDetails authors parameter.
   Check OPF, NCC and DTBook, including unqualified names, names with commas and mixed contributor roles.
   Keep the original primary name and narrator behavior.
   Cover text and audio imports where the source names multiple authors.
2. Carry multiple PEF and BARD creators through the same field.
   Preserve compatibility and avoid a global refresh of unrelated formats.

Own the DAISY and braille parsers, their import paths in FileImportService and existing tests.
Leave EPUB code, app model, sync, views and other formats alone.
Ask the orchestrator for any additional hook.
Run the quick check with --since 7f9e2579f, then prepare the GitHub parts.
Use no library samples or real devices.
