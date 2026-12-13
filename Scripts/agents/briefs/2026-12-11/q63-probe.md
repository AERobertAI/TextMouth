# q63probe (Fable): why the module tests print PDFTextRecognitionError as a raw number

Slug: `q63probe`. Issue: Q63 (read `Issues/Q63.md`). Read-only: you change no file in the repository, commit nothing, and request no train. Scratch files go under your scratchpad only.

## Why

In make check on December 13, 2026 (03:47), two Vision tests in TextMouthModuleTests failed with `caught error: "PDFTextRecognitionError(rawValue: 521281192128)"` and `"(rawValue: 521281193856)"`. `PDFTextRecognitionError` (`TextMouth/Parsers/PDFTextRecognizer.swift`) is an enum whose cases carry a reason in words, so the log lost Vision's words; the cause was found only in the system log. The Fable window is nearly spent (the user wants it spent to 0), and this is a contained question that reading the code can settle.

## Your task

1. Find how TextMouthModuleTests sees `PDFTextRecognitionError` (which module compiles it there, `package` access, any second declaration, any bridging through `NSError` or a `@objc`/C type of the same name), and why XCTest's "caught error" printed `TypeName(rawValue: N)` with numbers 1,728 apart.
2. Say the smallest fix that makes such a failure print the reason (for example `CustomStringConvertible` on the enum, or the test catching and formatting the error), and the test that would prove it.
3. Post the cause and the fix to the orchestrator on the board as soon as you have them (`--to orchestrator --tag finding`): your usage may end at any time.

You may compile a small stand-alone Swift sample in your scratchpad to confirm a theory (`swiftc` under `python3 -I -B Scripts/agents/run_locked.py q63probe swiftc ...` from the main checkout, so it takes the heavy lock), but no repository build, no test run, nothing on an iPhone simulator.

## Report

At most 12 lines: the cause, with file and line; the fix; the test; how sure you are, and what you did not verify.
