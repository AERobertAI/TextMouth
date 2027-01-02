"""TL88 / TL126 tests for Scripts/test/source_rules.py without Xcode."""
import contextlib
import io
import sys
import tempfile
import textwrap
import unittest
from unittest import mock
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "Scripts/test"))
import source_rules as rules

TESTS = ROOT / rules.TESTS


class SourceTree:
    """A small passing tree for the lint tests."""

    def write_sources(self):
        """Seed minimal passing stubs for every source rule."""
        self.write(f"{rules.TESTS}/SourceScanTestSupport.swift",
                   (TESTS / "SourceScanTestSupport.swift").read_text().replace("51", "1"))
        self.write("TextMouthiOSTests/Example.swift", "")
        self.write("TextMouthiOSUITests/Example.swift", "")
        # Exercise the remaining Swift-backed literal assertions in a tiny tree.
        self.examples = []
        for filename, method, variable in rules.LITERALS:
            test = (TESTS / filename).read_text()
            body = rules.test_body(test, method)
            path = rules.source_path(body, variable)
            self.write(f"{rules.TESTS}/{filename}", test)
            self.write(f"TextMouth/{path}", (ROOT / "TextMouth" / path).read_text())
            self.examples.append((method, path, "XCTAssertFalse(" + variable in body))
        for path, arguments in rules.IMPORT_ROUTES:
            self.write(f"TextMouth/{path}", "\n".join(arguments) + "\n")
        service_path, service_snippets = rules.QUEUED_INDEX_SERVICE
        self.write(f"TextMouth/{service_path}", "\n".join(service_snippets) + "\n")
        model_path, captions, questions = rules.QUEUED_INDEX_MODEL
        self.write(f"TextMouth/{model_path}", "\n".join([captions, *(line for pair in questions for line in pair)]) + "\n")
        for path in rules.IMPORT_ANSWER_PATHS:
            existing = (self.root / "TextMouth" / path).read_text() if (self.root / "TextMouth" / path).exists() else ""
            self.write(f"TextMouth/{path}", existing + "model.answerImportDecisionOffMain(choice)\n")
        self.write("TextMouth/Platform/iOS/App/PhoneRootView.swift", ".phoneRecordingPresentations(model)\n")
        self.write("TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift",
                   "row(for: .newRecording)\nRecordingWindowController.shared.requestNewRecording(inFolder: request.folderPath)\n")
        self.write("TextMouth/Platform/iOS/App/PhoneImportPresentations.swift",
                   "RecordingWindowController.shared.showRequested()\n")
        self.write("TextMouth/Platform/iOS/App/MagicTapWindow.swift",
                   "RecordingWindowController.shared.performMagicTap()\nKeptCopiesModel.stopWhatIsHeard()\nsession?.performMagicTap()\n")
        self.write(f"TextMouth/{rules.scroll_fields.CONTAINER}", "")
        self.write("TextMouth/Parsers/MarkupGuard.swift",
                   "onLargeStack { try requireDepth(of: SwiftSoup.parse(a)) }\n" * 3)
        self.write("TextMouth/Views/Settings/SettingsView.swift", "ForEach(SkipUnit.allCases) {}\n" * 4)
        self.write("TextMouth/Services/Pictures/PictureStub.swift", "struct PictureStub {}\n")
        existing_lib = (self.root / "TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift").read_text()
        self.write("TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift",
                   existing_lib + ".environment(\\.systemFocusOnArrival, true)\n" * 2)

    def write(self, path, text):
        """Add one source, possibly in a new subfolder."""
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")


class SourceRulesTests(SourceTree, unittest.TestCase):
    def setUp(self):
        """Keep each edited copy in its own folder."""
        folder = tempfile.TemporaryDirectory(prefix="astra-tl88-")
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        patcher = mock.patch.dict(rules.PINNED_CONCURRENCY, {"@unchecked Sendable": 0, "nonisolated(unsafe)": 0})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.write_sources()

    def run_lint(self, expected=0):
        """Check the exit code as well as what the agent would read."""
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            status = rules.main(self.root)
        self.assertEqual(status, expected, errors.getvalue())
        return errors.getvalue().splitlines()

    def test_swift_branch_sample(self):
        """The kept lines and their numbers match the original IOSBranchTests boundary sample."""
        text = textwrap.dedent("""\
            let a = PhoneSession()
            #if os(iOS)
            let b = PhoneSession()
            #else
            let c = 1 // PhoneSession
            #endif
            #if os(macOS)
            let d = 2
            #else
            let e = PhoneAppModel()
            #endif
        """)
        kept = list(rules.outside_ios(text))
        self.assertEqual([n for n, _ in kept], [1, 5, 8])
        self.assertEqual([line for _, line in kept], ["let a = PhoneSession()", "let c = 1", "let d = 2"])

    def test_branch_boundaries(self):
        """Honor nested exclusions, #elseif, comments, and both iPhone folders."""
        for folder in ("Phone", "Platform/iOS"):
            self.write(f"TextMouth/{folder}/View.swift", "PhoneView()")
        self.write("TextMouth/Shared.swift", """// PhoneView()
#if !os(iOS)
let ok = MyPhoneView()
#else
#if DEBUG
PhoneView()
#endif
#endif
#if DEBUG
#elseif os(iOS)
PhoneView()
#else
PhoneName()
#endif""")
        finding, = self.run_lint(1)
        self.assertIn("TextMouth/Shared.swift:13:", finding)
        self.assertIn("PhoneName inside #if os(iOS)", finding)

    def test_constructor_samples(self):
        """FeedCenter and ConfigService hand-constructions are caught in every Swift spelling."""
        samples = (
            ("makeFeedEngine(on:)", [1, 2, 3, 4], textwrap.dedent("""\
                let a = FeedCenter(environment: world.environment)
                let b = FeedCenter.init(environment: changed)
                let c = FeedCenter (environment : changed)
                let d = FeedCenter(
                    environment: changed
                )
                // FeedCenter(environment: in a comment)
                /// A doc comment naming FeedCenter(environment:).
                let e = MirrorFeedCenter(environment: changed)
                let f = FeedCenter.shared
                let g = make() // FeedCenter(environment: after code)
            """)),
            ("makeConfigService(fileURL:)", [1, 2, 3, 4, 7, 8, 9], textwrap.dedent("""\
                let a = ConfigService(fileURL: file)
                let b = ConfigService.init(fileURL: file)
                let c = ConfigService (fileURL : file)
                let d = ConfigService(
                    fileURL: file
                )
                let settings = Model(configService: .init(fileURL: file))
                let j: ConfigService = .init(fileURL: file)
                let k = ConfigService.init (fileURL: file)
                let l = other.init(fileURL: file)
                let m = Other(fileURL: file).init(fileURL: file)
                // ConfigService(fileURL: in a comment)
                /// A doc comment naming ConfigService(fileURL:).
                let e = MirrorConfigService(fileURL: file)
                let f = ConfigService.shared
                let g = ConfigService(fileOperations: counter.operations)
                let h = makeConfigService(fileURL: file)
                let i = make() // ConfigService(fileURL: after code)
            """)),
        )
        path = "TextMouthiOSTests/More/Example.swift"
        for helper, expected, text in samples:
            self.write(path, text)
            errors = self.run_lint(1)
            self.assertEqual([int(line.split(":")[1]) for line in errors], expected)
            self.assertTrue(all(line.startswith(path) and helper in line for line in errors))
            self.write(path, f"let value = {helper}")
            self.assertEqual(self.run_lint(), [])

    def test_exemptions_use_the_right_path(self):
        """Only config compares the full path. Engines compare the basename."""
        helper = "TextMouthProductionTests/ConfigServiceTestSupport.swift"
        self.write("TextMouthiOSUITests/FeedTestSupport.swift", "FeedCenter(environment: env)")
        self.write(helper, "ConfigService(fileURL: url)")
        self.assertEqual(self.run_lint(), [])
        other = f"TextMouthiOSUITests/{Path(helper).name}"
        self.write(other, "ConfigService(fileURL: url)")
        finding, = self.run_lint(1)
        self.assertIn(f"{other}:1:", finding)

    def test_import_ignores_spaces_and_names_the_missing_argument(self):
        """Removing an argument can still compile. Its call site should be reported."""
        self.assertEqual(self.run_lint(), [])
        self.write("TextMouth/Phone/PhoneNewFromText.swift", "// comment\naddingToReadingList:\n  fields.addsToReadingList")
        self.assertEqual(self.run_lint(), [])
        self.write("TextMouth/Phone/PhoneNewFromText.swift", "// comment\ncreateBook()")
        finding, = self.run_lint(1)
        self.assertIn("TextMouth/Phone/PhoneNewFromText.swift:1:", finding)
        self.assertIn("fields.addsToReadingList", finding)

    def test_moved_fixture_fails_closed(self):
        """A renamed literal-check method must never produce an empty pass."""
        fixture = rules.LITERALS[0][0]
        self.write(f"{rules.TESTS}/{fixture}", "func other() {}")
        finding, = self.run_lint(1)
        self.assertIn(fixture, finding)

    def test_missing_fixture_still_fails_the_working_tree_lint(self):
        """A missing Swift fixture fails the working tree lint."""
        fixture = rules.LITERALS[0][0]
        (self.root / rules.TESTS / fixture).rename(self.root / "Moved.swift")
        finding, = self.run_lint(1)
        self.assertIn(f"{rules.TESTS}/{fixture}:1:", finding)

    def test_literal_checks(self):
        """Break each remaining runtime-coupled literal assertion in its relevant file."""
        self.assertEqual(self.run_lint(), [])
        for method, path, negative in self.examples:
            self.write(f"TextMouth/{path}", "// PhoneLaunchRequest" if negative else "")
        errors = self.run_lint(1)
        for method, path, _ in self.examples:
            self.assertTrue(any(path in line and method in line for line in errors), method)

    def test_queued_import(self):
        """The service must ask, the model must check captions, and each step to the question must be in its function."""
        self.assertEqual(self.run_lint(), [])
        service_path, _ = rules.QUEUED_INDEX_SERVICE
        model_path, captions, questions = rules.QUEUED_INDEX_MODEL
        self.write(f"TextMouth/{service_path}", "")
        self.write(f"TextMouth/{model_path}", "\n".join(f"{question}\n{start}" for start, question in questions))
        findings = self.run_lint(1)
        self.assertTrue(any(f"TextMouth/{service_path}:1:" in f for f in findings))
        self.assertTrue(any(f"TextMouth/{model_path}:1:" in f and "captions.isEmpty" in f for f in findings))
        for start, _ in questions:
            self.assertTrue(any(f"TextMouth/{model_path}:" in f and start in f for f in findings), start)

    def test_sheet_answers(self):
        """A nearby automatic answer only excuses its own synchronous call."""
        path = "TextMouth/Platform/iOS/Services/PhoneImportCopier.swift"
        routes = "\n".join(rules.IMPORT_ROUTES[-1][1]) + "\n"
        answer = "model.answerImportDecisionOffMain(choice)\n"
        automatic = "PhoneImportQuestion.automaticAnswer(for: q)\nmodel.answerImportDecision(choice)\n"
        self.write(path, routes + answer + automatic)
        self.assertEqual(self.run_lint(), [])
        self.write(path, routes + automatic + " " * 300 + "model.answerImportDecision(choice)\nmodel.answerCurrentImportDecision()")
        missing, manual, current = self.run_lint(1)
        self.assertIn("restore", missing)
        self.assertIn(f"{path}:6:", manual)
        self.assertIn(f"{path}:7:", current)

    def test_record_screen_wiring(self):
        """Record screen presentation and Magic Tap ordering must hold."""
        self.assertEqual(self.run_lint(), [])
        self.write("TextMouth/Platform/iOS/App/MagicTapWindow.swift",
                   "session?.performMagicTap()\nRecordingWindowController.shared.performMagicTap()\nKeptCopiesModel.stopWhatIsHeard()\n")
        findings = self.run_lint(1)
        self.assertEqual(len(findings), 2)
        self.assertTrue(all("record-screen-wiring:" in f for f in findings))

    def test_a_text_field_in_a_scroll_view_is_found_through_the_names_that_lead_to_it(self):
        """B145: from the scroll view to its own view, to another file's, to that one's extension. A reason excuses it."""
        panel = """struct Panel: View {
    var body: some View {
        #if os(iOS)
        ScrollView(.vertical) { column }
        #else
        column
        #endif
    }
    private var column: some View { VStack { NameRow(name: $name) } }
}"""
        self.write("TextMouth/Views/Panel.swift", panel)
        self.write("TextMouth/Views/NameRow.swift", """struct NameRow: View {
    var body: some View { self.field.padding() }
    struct Mark: View { var body: some View { Text(mark) } }
}
extension NameRow {
    var field: some View { TextField(title, text: $name) }
}""")
        finding, = self.run_lint(1)
        self.assertTrue(finding.startswith("TextMouth/Views/Panel.swift:4: B145:"), finding)
        self.assertIn("(column > NameRow > field > TextField)", finding)
        self.write("TextMouth/Views/Panel.swift", panel.replace("{ column }\n", "{ column } // lint-ok:\n"))
        self.assertEqual(self.run_lint(1), [finding])
        self.write("TextMouth/Views/Panel.swift", panel.replace("{ column }\n", "{ column } // lint-ok: never shown\n"))
        self.assertEqual(self.run_lint(), [])

    def test_a_field_a_modifier_adds_is_found_and_the_kinds_of_field_are_named(self):
        """A modifier the app gives every view may put a field over what scrolls. Each kind of field counts."""
        self.write("TextMouth/Phone/Modifiers.swift", """extension View {
    func noted() -> some View { overlay { SecureField(title, text: $note) } }
}""")
        for content, way in (("Text(a).noted()", "noted > SecureField"), ("TextEditor(text: $a)", "TextEditor"),
                             ("Form { TextField(a, text: $a) }", "TextField"),
                             ("PhoneEditableTextArea(text: a, box: b) {}", "PhoneEditableTextArea")):
            self.write("TextMouth/Phone/Screen.swift", "struct Screen: View { var body: some View { ScrollView { %s } } }" % content)
            finding, = self.run_lint(1)
            self.assertIn(f"Screen.swift:1: B145: this ScrollView holds a text field ({way})", finding)

    def test_a_field_is_found_where_it_is_given_to_the_apps_own_code_that_scrolls_it(self):
        """B145: the audio editor's questions sat in the scroll view of a modifier in another file. A modifier built on such a
        one counts, and a container. The caller's own line is named, and a reason there excuses it."""
        self.write("TextMouth/Phone/Scrolling.swift", """extension View {
    func scrolling(_ wide: Bool = true) -> some View { ScrollView { frame(maxWidth: .infinity) } }
    func framed() -> some View { padding().scrolling() }
}
struct Scroller<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { ScrollView { content() } }
}
struct Page: View { var body: some View { ScrollView { if let content = model.content { Text(content) } } } }""")
        screen = "struct Screen: View {\n    var body: some View {\n        %s\n    }\n    var names: some View { List { NameRow() } }\n}"
        self.write("TextMouth/Phone/NameRow.swift", "struct NameRow: View { var body: some View { TextField(a, text: $a) } }")
        for scrolled, way in (("NameRow().scrolling(false)", "scrolling"), ("NameRow().framed()", "framed"),
                              ("Scroller { NameRow() }", "Scroller")):
            self.write("TextMouth/Phone/Screen.swift", screen % scrolled)
            finding, = self.run_lint(1)
            self.assertIn(f"Screen.swift:3: B145: this ScrollView holds a text field ({way} > NameRow > TextField)", finding)
            self.write("TextMouth/Phone/Screen.swift", screen % f"{scrolled} // lint-ok: only its list scrolls")
            self.assertEqual(self.run_lint(), [])
        # A view that gives them no field, and one beside a scroll view that shows nothing of its caller's.
        for view in ("Text(a).scrolling()", "Scroller { Text(a) }", "VStack { Page(); NameRow() }"):
            self.write("TextMouth/Phone/Screen.swift", screen % view)
            self.assertEqual(self.run_lint(), [], view)

    def test_fields_outside_a_scroll_view_pass(self):
        """The iPhone's lists and forms, the Mac's code, a sheet's field, and a type that is only named hold none."""
        field = "TextField(title, text: $name)"
        for path, code in (
            ("Phone/List.swift", f"List {{ {field} }}\nForm {{ {field} }}\nPhoneFieldScrollView {{ {field} }}"),
            ("Phone/Reader.swift", f"ScrollViewReader {{ proxy in List {{ {field} }} }}"),
            ("Phone/Sheet.swift", f"ScrollView {{ Text(a).sheet(isPresented: $asks) {{ {field} }}.padding() }}"),
            ("Phone/Words.swift", f"ScrollView {{ Text(a) // {field}\n}}"),
            ("Phone/Named.swift", "ScrollView { Text(Prompt.title) }"),
            ("Platform/macOS/Panel.swift", f"ScrollView {{ {field} }}"),
            ("Views/Shared.swift", f"\n#if os(macOS)\nScrollView {{ {field} }}\n#else\nText(a)\n#endif\n"),
        ):
            name = Path(path).stem
            self.write(f"TextMouth/{path}", f"struct {name}Screen: View {{ var body: some View {{ {code} }} }}")
        self.write("TextMouth/Phone/Prompt.swift", f"struct Prompt: View {{ var body: some View {{ {field} }} }}")
        self.assertEqual(self.run_lint(), [])

    def test_the_scroll_view_rule_needs_its_container(self):
        """A working tree without PhoneFieldScrollView fails: only a commit from before it is let pass, by the request."""
        (self.root / "TextMouth" / rules.scroll_fields.CONTAINER).unlink()
        finding, = self.run_lint(1)
        self.assertIn("PhoneFieldScrollView.swift:1: source rules: restore the missing Swift fixture", finding)

    def test_a_name_that_only_debug_builds_have_needs_the_condition(self):
        """A member and a type count, in a nested condition too. A name that Release builds have as well, or that the test
        declares itself, doesn't, nor does one in a comment or a string."""
        self.write("TextMouth/Fetch.swift", """struct Fetch {
#if DEBUG
var atStep = 0
var place = 0
#if os(iOS)
struct Probe {}
#endif
#else
var release = 0
#endif
func reach(place: Int) {}
}""")
        path, uses = f"{rules.TESTS}/Example.swift", """fetch.atStep = 1
_ = Probe()
fetch.place = fetch.release // fetch.atStep
log("fetch.atStep")"""
        self.write(path, uses)
        findings = self.run_lint(1)
        self.assertEqual([line.split(":")[1] for line in findings], ["1", "2"])
        self.assertIn(f"{path}:1: ", findings[0])
        self.assertIn("only Debug builds of the app have atStep", findings[0])
        self.write(path, f"#if DEBUG\n{uses}\n#endif")
        self.run_lint()
        self.write(path, f"struct Probe {{}}\nvar atStep = 0\n{uses}")
        self.run_lint()

    def test_concurrency_counts_and_confinement(self):
        """Declarations are found outside strings/comments, confinement is checked on the 3 lines above, and pins hold."""
        text = textwrap.dedent('''\
            /// Every variable is read and changed only under `lock`.
            final class Locked: @unchecked Sendable {}

            /// Holds one value, which never changes.
            final class Unexplained: @unchecked Sendable {}

            // Confined to saveQueue.
            nonisolated(unsafe) private static var pending = 0
            nonisolated(unsafe) private static var generation = 0

            /// Read on the main thread only.
            ///
            ///
            ///
            struct TooFarAbove: @unchecked Sendable {}

            /// Copied in blocks, by a factor of two.
            final class FalseFriends: @unchecked Sendable {}

            /// Its handler runs on the MainActor.
            @MainActor
            final class Observer: NSObject, @unchecked Sendable {}

            private static let lock = NSLock() // The lock that guards closed.
            nonisolated(unsafe) private static var closed: Set<String> = []

            /// A comment may mention @unchecked Sendable or nonisolated(unsafe).
            let quoted = "nonisolated(unsafe) and @unchecked Sendable, in a string // with slashes"

            nonisolated(unsafe) private var sameLine = 0 // Guarded by lock, but on its own line.
        ''')
        found = list(rules.declarations({"Sample.swift": text}))
        self.assertEqual([f"{p}:{n}: {k}" for p, n, k, _ in found], [
            "Sample.swift:2: @unchecked Sendable",
            "Sample.swift:5: @unchecked Sendable",
            "Sample.swift:8: nonisolated(unsafe)",
            "Sample.swift:9: nonisolated(unsafe)",
            "Sample.swift:15: @unchecked Sendable",
            "Sample.swift:18: @unchecked Sendable",
            "Sample.swift:22: @unchecked Sendable",
            "Sample.swift:25: nonisolated(unsafe)",
            "Sample.swift:30: nonisolated(unsafe)",
        ])
        self.assertEqual([n for _, n, _, explained in found if not explained], [5, 15, 18, 30])
        for comment in (
            "only under `lock`", "under stateLock", "an NSLock", "an OSAllocatedUnfairLock", "the lock-guarded count",
            "so the flag is locked", "Confined to bookInfoSaveQueue.", "on the main queue", "on the main actor",
            "@MainActor", "on the thread listing", "documented thread-safe", "a Mutex",
        ):
            self.assertTrue(rules.names_confinement(comment), comment)
        for comment in ("in blocks", "by a factor of two", "while unlocked", "every property is a constant", ""):
            self.assertFalse(rules.names_confinement(comment), comment)
        self.write("TextMouth/Sample.swift", text)
        errors = self.run_lint(1)
        unexplained = [line for line in errors if "name the lock" in line]
        pins = [line for line in errors if "update PINNED_CONCURRENCY" in line]
        self.assertEqual([int(line.split(":")[1]) for line in unexplained], [5, 15, 18, 30])
        self.assertEqual(len(pins), 2)
        self.write("TextMouth/Sample.swift", '// @unchecked Sendable\nlet label = "nonisolated(unsafe)"')
        self.assertEqual(self.run_lint(), [])

    def test_lazy_first_catches_speech_export_stores_old_form(self):
        """B376/TL123: the old `SpeechExportStore.kept(in:)` (19632c5aa) fails, and `firstResult(_:)` passes."""
        path = "TextMouth/Services/SpeechExport/SpeechExportStore.swift"
        old = """static func kept(in root: URL) -> SpeechExportKept? {
    guard BookExportService.ItemIdentity(ofItemAt: root)?.kind == S_IFDIR else { return nil }
    let keys = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    return keys.lazy.compactMap { SpeechExportStore(root: root, key: $0).kept }.first
}"""
        self.write(path, old)
        finding, = self.run_lint(1)
        self.assertTrue(finding.startswith(f"{path}:4: B376:"), finding)
        self.assertIn("firstResult(_:)", finding)
        self.write(path, old.replace("keys.lazy.compactMap { SpeechExportStore(root: root, key: $0).kept }.first",
                                     "keys.firstResult { SpeechExportStore(root: root, key: $0).kept }"))
        self.assertEqual(self.run_lint(), [])

    def test_lazy_first_catches_multiline_parens_conditions_and_places(self):
        """Multiline trailing closures, `(…)`, `if let … .first {`, `.last`, `[…]`, `.startIndex`, and local bindings fail."""
        path = "TextMouth/Search.swift"
        self.write(path, """func search() {
    _ = books.lazy.compactMap { book in
        uses.first { $0.contains(book.id) }.map { $0 }
    }.first
    if let refused = added.lazy.compactMap(refusal(of:)).first { use(refused) }
    if let stated = parsed.lazy.compactMap({ table(for: $0) }).first { use(stated) }
    _ = before.lazy.reversed().compactMap(\\.index).first
    _ = items.lazy.filter(ok).compactMap(parse).last
    _ = items.lazy.flatMap(\\.rows).last { $0.ok }
    _ = items.lazy.compactMap(parse)[start]
    _ = items.lazy.flatMap(\\.rows).startIndex
    let tables = members.lazy.flatMap(\\.tables)
    _ = (tables.compactMap(\\.indexName).first, tables.first)
}""")
        findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in findings], [2, 5, 6, 7, 8, 9, 10, 11, 13])
        self.assertTrue(all("firstResult(_:)" in line for line in findings))
        # A `// lint-ok:` comment excuses a line only when it gives a reason.
        self.write(path, "_ = items.lazy.compactMap(parse).first // lint-ok:\n")
        self.run_lint(1)
        self.write(path, "_ = items.lazy.compactMap(parse).first // lint-ok: intentional\n")
        self.assertEqual(self.run_lint(), [])

    def test_lazy_first_allows_forms_that_ask_once(self):
        """`for` loops, `.first(where:)`, `lazy.map`/`filter`, next-line `[…]`, and comments pass."""
        self.write("TextMouth/Once.swift", """func once() {
    for path in heard.lazy.compactMap(\\.document) { use(path) }
    for part in paragraphs.lazy.flatMap({ $0.split(whereSeparator: \\.isNewline) }) { use(part) }
    _ = rows.lazy.compactMap(\\.book).first(where: { $0.ok })
    _ = sections.lazy.flatMap(\\.rows).first { $0.id == id }
    if let x = (items.lazy.compactMap(parse).first { $0 > 0 }) { use(x) }
    _ = sequence(first: node) { $0.parent() }.lazy.compactMap { $0 as? Element }.first { $0.ok }
    _ = items.lazy.map(transform).first
    _ = items.lazy.filter(isGood).first
    let held = Set(keys.lazy.filter { $0.ok }.flatMap(\\.value))
    _ = held.first
    let kept = items.lazy.compactMap(parse)
    [1, 2].forEach { _ in }
    // items.lazy.compactMap(parse).first
    _ = "items.lazy.compactMap(parse).first"
}""")
        self.assertEqual(self.run_lint(), [])

    def test_quit_calls_refuses_direct_termination_and_allows_marked_lines(self):
        """Every direct quit or exit fails; comments and `quit-ok:` lines pass."""
        path = "TextMouth/App/BadQuit.swift"
        self.write(path, """func bad() {
    NSApp.terminate(nil)
    NSRunningApplication.current.terminate()
    app.perform(#selector(NSApplication.terminate(_:)))
    _exit(0)
    exit(1)
    // NSApp.terminate(nil)
    process.terminate() // quit-ok: child process
}""")
        findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in findings], [2, 3, 4, 5, 6])
        self.assertTrue(all("quit-while-held:" in line and "QuitRequest.ask()" in line for line in findings))
        self.write(path, "// NSApp.terminate(nil)\nQuitRequest.ask()\nprocess.terminate() // quit-ok: child process\n")
        self.assertEqual(self.run_lint(), [])

    def test_fixed_fonts_refuses_fixed_sizes_on_ios_and_skips_comments_and_strings(self):
        """A11Y-GOTO: .system(size:) and .custom(..., fixedSize:) fail under Platform/iOS/; comments, strings, and Mac pass."""
        path = "TextMouth/Platform/iOS/Views/FontSample.swift"
        self.write(path, '''Text("a").font(.system(.title3, design: .monospaced))
Text("b").font(.system(size: 14))
Text("c").font(.custom("Menlo", size: 14, relativeTo: .body))
// Text("d").font(.system(size: 20))
Text("e").font(.custom("Menlo",
                       fixedSize: 14))
/* outer /* inner .system(size: 1) */ still comment .system(size: 2) */
Text("g: .system(size: 9) and .custom(\\"X\\", fixedSize: 9)")
let raw = #"a "quoted" .system(size: 3)"#
let note = """
    .system(size: 12)
    """
Text("h").font(.body)
''')
        # Mac views are outside Platform/iOS/ and pass.
        self.write("TextMouth/Views/MacFont.swift", 'Text("m").font(.system(size: 14))\n')
        findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in findings], [2, 5])
        self.assertTrue(all(f"{path}:" in line and "fixed-fonts:" in line for line in findings))
        self.write(path, 'Text("a").font(.system(.title3, design: .monospaced))\nText("c").font(.custom("Menlo", size: 14, relativeTo: .body))\n')
        self.assertEqual(self.run_lint(), [])

    def test_scene_phase_refuses_code_uses_and_skips_comments_and_strings(self):
        """FR107: scenePhase in code fails anywhere in TextMouth/; comments and strings pass."""
        path = "TextMouth/Views/PhaseSample.swift"
        self.write(path, '// @Environment(\\.scenePhase)\nlet note = "scenePhase"\n@Environment(\\.scenePhase) var phase\n')
        finding, = self.run_lint(1)
        self.assertIn(f"{path}:3: scene-phase:", finding)
        self.assertIn("PhoneLifeCycle", finding)
        self.write(path, '// scenePhase\nlet note = "scenePhase"\n')
        self.assertEqual(self.run_lint(), [])

    def test_atomic_writes_refuses_direct_atomic_outside_allowed_files(self):
        """Foundation's .atomic fails outside the four allowed files; SavedFile.write and allowed files pass."""
        bad = "TextMouth/Services/DirectWrite.swift"
        self.write(bad, "try data.write(to: url, options: .atomic)\ntry data.write(to: url, options: [.atomic])\n")
        findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in findings], [1, 2])
        self.assertTrue(all("atomic-writes:" in line and "SavedFile.write" in line for line in findings))
        self.write(bad, "try SavedFile.write(data, to: url)\n")
        self.write("TextMouth/Base/SavedFile.swift", "try data.write(to: url, options: .atomic)\n")
        self.assertEqual(self.run_lint(), [])

    def test_markup_guard_refuses_direct_swiftsoup_and_unwrapped_guard_parses(self):
        """Direct SwiftSoup calls outside MarkupGuard and unwrapped parses inside it fail; comments and wrapped calls pass."""
        caller = "TextMouth/Parsers/Caller.swift"
        self.write(caller, """// SwiftSoup.parse(html)
let a = try SwiftSoup.parse(html)
let b = Parser.xmlParser()
let c = HTMLParser.parse(html)
let d = XmlTreeBuilder()
""")
        findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in findings], [2, 3, 5])
        self.assertTrue(all("markup-guard:" in line and "MarkupGuard" in line for line in findings))
        self.write(caller, "// SwiftSoup.parse(html)\nlet a = try MarkupGuard.parse(html)\nlet c = HTMLParser.parse(html)\n")
        self.assertEqual(self.run_lint(), [])
        self.write("TextMouth/Parsers/MarkupGuard.swift", "onLargeStack { try SwiftSoup.parse(a) }\n" * 3)
        finding, = self.run_lint(1)
        self.assertIn("MarkupGuard.swift:1: markup-guard:", finding)

    def test_skip_unit_pickers_allows_all_cases_in_settings_only(self):
        """Only SettingsView lists SkipUnit.allCases (4 pickers), and PlaybackControlsView uses navigationUnitChoices (3)."""
        other = "TextMouth/Views/Reader/OtherPicker.swift"
        self.write(other, "ForEach(SkipUnit.allCases) { _ in }\n")
        finding, = self.run_lint(1)
        self.assertIn(f"{other}:1: skip-unit-pickers:", finding)
        self.assertIn("navigationUnitChoices(keeping:)", finding)
        self.write(other, "ForEach(reader.navigationUnitChoices(keeping: unit)) { _ in }\n")
        self.assertEqual(self.run_lint(), [])

    def test_picture_privacy_refuses_network_and_cloud_in_picture_files(self):
        """Picture files may not name cloud models or networking APIs; unrelated files may."""
        pic = "TextMouth/Services/Pictures/PictureNet.swift"
        self.write(pic, "import Network\nlet s = URLSession.shared\n")
        findings = self.run_lint(1)
        self.assertEqual(len(findings), 2)
        self.assertTrue(all("picture-privacy:" in line for line in findings))
        self.write(pic, "struct PictureNet {}\n")
        self.write("TextMouth/Services/FeedFetch.swift", "let s = URLSession.shared\n")
        self.assertEqual(self.run_lint(), [])

    def test_system_focus_arrival_stays_confined_to_phone_library_edit_mode(self):
        """Only PhoneLibraryView.swift (2 sites) may set .environment(\\.systemFocusOnArrival)."""
        sheet = "TextMouth/Platform/iOS/Views/Settings/OtherSheet.swift"
        self.write(sheet, "List {}.environment(\\.systemFocusOnArrival, true)\n")
        finding, = self.run_lint(1)
        self.assertIn(f"{sheet}:1: system-focus-arrival:", finding)
        self.write(sheet, "List {}\n")
        self.assertEqual(self.run_lint(), [])

    def test_log_content_policy_catches_forbidden_values_and_direct_writers(self):
        """Q07, FR131: book text, rules, raw paths, titles, localized words, and direct writer calls fail; safe logs pass."""
        sample = "TextMouth/Sample.swift"
        self.write(sample, textwrap.dedent('''\
            func sample() {
                DiagnosticLog.trace(.playback, "chunk \\(speakText)")
                DiagnosticLog.trace(.playback, "chunk of \\(speakText.utf16Length) units")
                transitionLog(
                    .trace,
                    "CHUNK_START: \\(chapter.text.prefix(20))"
                )
                DiagnosticLog.event(.import, "IMPORT_FAILED: \\(book.title): \\(reason)")
                voiceOverFocusLog("window \\(window.title) is ready")
                DiagnosticLog.trace(.focus, "speakText and chapter.text are only words here")
                DiagnosticLog.event(.storage, "moved to \\(DiagnosticLog.loggablePath(book.filePath))")
                DiagnosticLog.event(.storage, "saved at \\(url.path)")
                DiagnosticLog.log(.trace, .playback, "rule \\(rule.pattern) applied")
                timerLog(.event, "START for \\(book.title)")
                let line = "EPUB_BROKEN: \\(modifiedText)"
                DiagnosticLog.event(.import, "waited \\(CountWording.seconds(4)) of \\(CountWording.englishSeconds(9))")
                DiagnosticLog.event(.storage, "AUDIO_EDITOR: \\(bookTitle): not saved")
                DiagnosticLog.log(.event, .storage, outcome.logLine(title: row.title))
            }
        '''))
        findings = self.run_lint(1)
        self.assertEqual(
            sorted((int(line.split(":")[1]), line.split("do not log ")[1].split(";")[0]) for line in findings),
            [
                (2, "speakText in DiagnosticLog.trace"),
                (4, ".text in transitionLog"),
                (6, ".text in a tagged line"),
                (9, ".title in voiceOverFocusLog"),
                (12, ".path in DiagnosticLog.event"),
                (13, ".pattern in DiagnosticLog.log"),
                (14, ".title in timerLog"),
                (15, "modifiedText in a tagged line"),
                (16, "CountWording.seconds in DiagnosticLog.event"),
                (17, "bookTitle in DiagnosticLog.event"),
                (18, ".title in DiagnosticLog.log"),
            ],
        )
        # Direct calls to the underlying log writers fail outside their owning files.
        self.write(sample, 'TextMouthPaths.appendLog(to: file, message: "hi")\nLogWriter.shared.append("hi")\n')
        writer_findings = self.run_lint(1)
        self.assertEqual([int(line.split(":")[1]) for line in writer_findings], [1, 2])
        self.assertTrue(all("log-content-policy:" in line for line in writer_findings))
        # Safe logs and the owning files pass.
        self.write(sample, textwrap.dedent('''\
            DiagnosticLog.trace(.playback, "chunk of \\(speakText.utf16Length) units")
            DiagnosticLog.event(.storage, "moved to \\(DiagnosticLog.loggablePath(book.filePath))")
            DiagnosticLog.event(.import, "IMPORT_FAILED: \\(book.title): \\(CountWording.englishSeconds(9))")
            DiagnosticLog.log(.event, .feeds, "FEED_ADDED: \\(feed.title)")
            DiagnosticLog.event(.storage, TranscriptionLog.started(bookTitle: book.diagnosticTitle, language: language))
            // DiagnosticLog.trace(.playback, "\\(speakText)")
        '''))
        self.write("TextMouth/Base/DiagnosticLogFileSink.swift", 'TextMouthPaths.appendLog(to: file, message: "hi")\n')
        self.write("TextMouth/Services/TextMouthPaths.swift", 'LogWriter.shared.append("hi")\n')
        self.assertEqual(self.run_lint(), [])
