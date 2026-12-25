"""Tests of testkit.summarize_log's compile-error reader (TL74).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_testkit_errors.py

testkit.py's _COMPILE_ERROR must read plain and fatal compiler errors in Swift, C, Objective-C,
headers, and module.modulemap files so that a branch breaking the Mac build in C or Objective-C
produces ERROR lines that build-train.py can match against the branch's changed files.
"""
import unittest
from pathlib import Path

import testkit_path  # noqa: F401  (puts Scripts/test on the path)
import testkit  # noqa: E402

ROOT = Path("/Users/reader/TextMouth")


class CompileErrorTests(unittest.TestCase):
    """testkit.summarize_log captures located plain and fatal errors across Swift, C, Obj-C, headers, and module maps."""

    def test_c_objc_header_and_modulemap_errors_plain_and_fatal_are_reported(self):
        # Real Clang 21 / Swift diagnostic shapes from Xcode 27.2 builds.
        log = "\n".join([
            "/Users/reader/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:12:10: fatal error: 'missing.h' file not found",
            "/Users/reader/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:45:5: error: use of undeclared identifier 'bad'",
            "/Users/reader/TextMouth/Vendor/ObjCExceptionCatcher/ObjCExceptionCatcher.m:18:12: error: expected ';' after expression",
            "/Users/reader/TextMouth/Vendor/ObjCExceptionCatcher/include/ObjCExceptionCatcher.h:9:1: error: unknown type name 'Bogus'",
            "/Users/reader/TextMouth/TextMouthBraille/include/module.modulemap:3:12: error: header 'missing.h' not found",
            "/Users/reader/TextMouth/TextMouth/App.swift:7:1: error: cannot find 'nope' in scope",
            "/Users/reader/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:20:5: warning: unused variable 'x'",
            "/Users/reader/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:20:5: note: declared here",
            "** TEST FAILED **",
        ]) + "\n"
        summary = testkit.summarize_log(log, ROOT)
        self.assertFalse(summary.passed)
        self.assertEqual(summary.errors, (
            ("TextMouthBrailleLibrary.c", "12", "'missing.h' file not found"),
            ("TextMouthBrailleLibrary.c", "45", "use of undeclared identifier 'bad'"),
            ("ObjCExceptionCatcher.m", "18", "expected ';' after expression"),
            ("ObjCExceptionCatcher.h", "9", "unknown type name 'Bogus'"),
            ("module.modulemap", "3", "header 'missing.h' not found"),
            ("App.swift", "7", "cannot find 'nope' in scope"),
        ))
        formatted = testkit.format_summary(summary)
        self.assertIn("ERROR TextMouthBrailleLibrary.c:12: 'missing.h' file not found", formatted)
        self.assertIn("ERROR ObjCExceptionCatcher.m:18: expected ';' after expression", formatted)
        self.assertIn("ERROR ObjCExceptionCatcher.h:9: unknown type name 'Bogus'", formatted)
        self.assertIn("ERROR module.modulemap:3: header 'missing.h' not found", formatted)


if __name__ == "__main__":
    unittest.main()
