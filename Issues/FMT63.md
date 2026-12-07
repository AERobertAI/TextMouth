---
id: FMT63
title: Audio-only DAISY books: chapter names transcribed from their audio, at import
kind: format
status: open
priority: P2
platform: both
assignee: formats
created: 2026-12-06
updated: 2026-12-06
found-by: orchestrator
branch: research/formats-dec7
merged:
reason:
related: FR80
docs:
labels:
---

## Description

User, December 6, 2026: "support for ... talking only audio DAISY books (for these mainly allowing the transcribing of the chapter names specifically maybe when first importing)".
TextMouth already reads DAISY 2.02 and 3, with their SMIL audio (`TextMouth/Parsers/DAISYParser*.swift`); what an audio-only book shows for its chapters is to be measured first.
Samples named in the user's paste (unverified): A Light Man (`https://dl.daisy.org/samples/202toc-only/light-man.zip`) and Climbing the Highest Mountain (`https://dl.daisy.org/samples/202toc-only/mountains_skip.zip`), both "TOC only" DAISY 2.02, from the DAISY Consortium's sample files page (`https://daisy.org/info-help/document-archive/sample-files/`).
Transcription runs on the device (`TextMouth/Services/TranscriptionEngine.swift`); FR80 has the facts about Apple's cloud model.

## Comments
