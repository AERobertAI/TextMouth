# B23 and B24: French clause spacing, and decimals in each language (GPT-6.3 Astra)

Slug: `astra-b2324`. Issues: B23 and B24 (`issuelib show B23`, `issuelib show B24`), both assigned to you.
Branch: `fix/b23-b24-number-punctuation-astra`, made for you from local `main`.

## Items (one commit each, with its tests)

1. **B23.** Two lines that `TextMouth/Views/Feeds/FeedCommands.swift` joins after a word start with their own semicolon: `feed.unsubscribed.stays` ("; %@ stays") and `feed.unsubscribed.stay` ("; %@ stay"), at about lines 857 and 859. French translates them "; %@ reste" and "; %@ restent", so it can't put its no-break space before the `;`. The issue says other Unsubscribe announcements add a clause the same way: find them too.
   - Let the code join the two clauses with a translatable `"%1$@; %2$@"`. Each language gives its own separator; French puts U+202F or U+00A0 before the `;`, as its other lines do.
   - Translate the new line into all 24 languages with `Scripts/l10n/l10n.py`.
   - Remove the old fragments if nothing else uses them.
2. **B24, what is shown.** `SpeechService.pitchLabel` formats with a fixed point, so French and German show "1.2x" beside "Normal (1,0x)". Format with the interface language's own decimal mark: the one the app's interface language uses, not the Mac's region, if the two differ. Find how the app already formats numbers for the interface language, and reuse it.
3. **B24, what is typed.** `TimeEntry` and Go to Percent accept only a point, so a person who types "2,5" is refused.
   - Accept the interface language's decimal mark, and a point too, since a point is always typeable.
   - Never read "1,5" as 15.
   - A refusal still says why.
4. **Tests** for each, in the languages that differ (French, German, Brazilian Portuguese, Arabic), each failing with its fix undone. Say how you checked.

**The iPhone.** Each item applies to both apps. Say where the iPhone shows the pitch, and where it takes typed times and percents.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; both issues; `docs/developer/localization.md` (find it with `doclib find "decimal"` and `doclib find "no-break space"`); `Scripts/l10n/l10n.py --help`.

## Stop

Merge main with `--no-ff`; `make lint-tests`; `make lint-l10n`; both type-checks directly with `--wait 40` (`--platform macos --tests`, then `--platform ios --tests`); one train with `--areas settings,speech,feeds` and your classes; then end your turn as `outside.md` says. Report in at most 40 lines, with the documentation wording (edit no Markdown) and a changelog sentence for each app.
