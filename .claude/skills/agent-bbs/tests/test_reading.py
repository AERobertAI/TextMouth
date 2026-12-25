"""Tests for what the board shows a reader, and in which order (TL99).

Corrections and threads, rules in force, the short listings of `inbox`,
`read` and `watch`, open questions, and the word `post` has about an
addressee who won't read it. Each test has a temporary board of its own
(``BoardTestCase``, in test_bbs.py).
"""

from __future__ import annotations

import contextlib
import datetime as dt
import json
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import List

from test_bbs import NOON, SCRIPT, BoardTestCase, bbs, environment_without_board_override, git_environment

#: The last commit whose bbs.py knows neither corrections nor rules. Its script
#: stands in for the copies in older worktrees, which share the board.
PRE_LINKS_COMMIT = "bed2bc2e33daa4f284880d7905cec851858577ef"


def text_of(count: int) -> str:
    """Return a text of ``count`` words, "w1 w2 ...", without a sentence end."""
    return " ".join(f"w{number}" for number in range(1, count + 1))


class ReadingTestCase(BoardTestCase):
    """Base class with alpha, beta, gamma and the orchestrator on the board since an hour before NOON."""

    def setUp(self) -> None:
        """Register the agents; alpha claims TextMouth/Services/."""
        super().setUp()
        with self.clock(NOON - dt.timedelta(hours=1)):
            self.register("alpha", "TextMouth/Services/")
            for name in ("beta", "gamma", "orchestrator"):
                self.register(name)

    def post(self, sender: str, topic: str, *args: str) -> int:
        """Post a message and return its id."""
        return self.ok_json("post", sender, "--topic", topic, *args)["id"]


class CorrectionTests(ReadingTestCase):
    """post --corrects, `show`, and corrections written into a topic."""

    def test_a_correction_goes_where_the_corrected_post_went_and_answers_it(self) -> None:
        to_all = self.post("beta", "99 worlds: nothing lost")
        to_one = self.post("beta", "The limit is 5", "--to", "gamma")
        by_author = self.ok_json("post", "beta", "--corrects", str(to_all), "--topic", "They were one world")
        self.assertEqual((by_author["to"], by_author["reply_to"]), ("all", to_all))
        by_other = self.ok_json("post", "gamma", "--corrects", str(to_all), "--topic", "The dice were loaded")
        self.assertEqual(by_other["to"], "all", "everyone who got the first post gets its correction")
        self.assertEqual(
            self.ok_json("post", "beta", "--corrects", str(to_one), "--topic", "The limit is 6")["to"], "gamma"
        )

    def test_a_correction_needs_a_topic_of_its_own_and_an_existing_post(self) -> None:
        first = self.post("beta", "99 worlds: nothing lost")
        self.assertIn("needs --topic", self.fails("post", "beta", "--corrects", str(first), "--body", "x"))
        self.assertIn("no message #9", self.fails("post", "beta", "--corrects", "9", "--topic", "x"))

    def test_the_corrected_post_names_its_correction_before_its_own_topic(self) -> None:
        first = self.post("beta", "99 worlds: nothing lost")
        second = self.post("beta", "They were one world", "--corrects", str(first))
        text = self.ok("show", str(first))
        self.assertIn(f"corrected by #{second}: 99 worlds: nothing lost", text)
        self.assertLess(text.index("They were one world"), text.index("99 worlds: nothing lost"), "the newest first")
        self.assertIn(f"  Corrects #{first}: 99 worlds: nothing lost", self.ok("show", str(second)))

    def test_a_corrected_correction_leads_to_the_newest(self) -> None:
        first = self.post("beta", "Five are lost")
        second = self.post("beta", "Six are lost", "--corrects", str(first))
        third = self.post("beta", "None is lost", "--corrects", str(second))
        posts = {post["id"]: post for post in self.ok_json("read")}
        self.assertEqual(posts[first]["corrected_by"]["id"], third)
        self.assertEqual(posts[second]["corrected_by"]["id"], third)
        self.assertEqual([post["id"] for post in posts[third]["corrects"]], [second, first])
        self.assertNotIn("corrected_by", posts[third])

    def test_a_correction_written_into_the_topic_counts_too(self) -> None:
        """Older copies of the script have no --corrects, and agents wrote it like this before."""
        first = self.post("beta", "It lands twice")
        named = self.post("gamma", f"CORRECTION to my #{first}: once")
        self.assertEqual(self.ok_json("show", str(first))[0]["id"], named)
        second = self.post("beta", "34 tests must fail")
        reply = self.post("beta", "Correction: 31 tests, not 34", "--reply-to", str(second))
        self.assertEqual(self.ok_json("show", str(second))[0]["id"], reply)
        # A reply that only speaks of a correction corrects nothing, nor does a number that is no older post.
        third = self.post("beta", "A plan")
        self.post("gamma", "Your correction was right", "--reply-to", str(third))
        self.post("gamma", "Correction to #999: x")
        self.assertEqual([post["id"] for post in self.ok_json("show", str(third))], [third])

    def test_a_correction_in_a_channel_stays_there(self) -> None:
        self.ok("team", "create", "beta", "board", "--purpose", "p")
        first = self.post("beta", "Plan", "--to", "team:board")
        self.assertEqual(
            self.ok_json("post", "beta", "--corrects", str(first), "--topic", "New plan")["to"], "team:board"
        )
        self.assertIn(
            "a reply stays there", self.fails("post", "beta", "--corrects", str(first), "--topic", "x", "--to", "all")
        )

    def test_show_prints_every_post_named_whole_and_once(self) -> None:
        long = text_of(400)
        first = self.post("beta", "One", "--body", long)
        second = self.post("beta", "Two", "--corrects", str(first), "--body", long)
        text = self.ok("show", str(first), str(second))
        self.assertEqual(text.count("w400"), 2)
        self.assertEqual([post["id"] for post in self.ok_json("show", str(first), str(second))], [second, first])
        self.assertIn("no message #99", self.fails("show", str(first), "99"))


class TypedIdTests(ReadingTestCase):
    """A typed #ID joins the posts for `thread`."""

    def thread(self, message_id: int) -> List[int]:
        """Ids of the posts `thread` shows."""
        return [post["id"] for post in self.ok_json("thread", str(message_id))]

    def test_a_typed_id_joins_the_thread_from_either_end(self) -> None:
        question = self.post("beta", "Merge order?", "--to", "gamma", "--tag", "question")
        reply = self.post("gamma", "After B1", "--reply-to", str(question))
        public = self.post("orchestrator", "B1 is parked", "--body", f"(answer to #{question}).")
        self.post("alpha", "unrelated")
        self.assertEqual(self.thread(question), [question, reply, public])
        self.assertEqual(self.thread(public), [question, public])
        text = self.ok("thread", str(question))
        self.assertIn(f"Thread #{question}, 2 messages:", text)
        self.assertIn("1 more post is joined by a typed #ID:", text)

    def test_a_typed_id_changes_no_one_who_gets_the_post(self) -> None:
        question = self.post("beta", "Merge order?", "--to", "gamma")
        self.post("alpha", f"About #{question}", "--to", "orchestrator")
        self.assertEqual([post["id"] for post in self.ok_json("inbox", "gamma", "--peek")], [question])
        self.assertEqual(self.ok_json("inbox", "beta", "--peek"), [])

    def test_only_a_free_standing_number_of_an_older_post_counts(self) -> None:
        first = self.post("beta", "One")
        self.post("beta", f"See #{first}5, issue#{first}, &#{first}; and page.md#{first}, and #77")
        self.assertEqual(self.thread(first), [first])


class OlderCopyTests(ReadingTestCase):
    """The script of older worktrees on a board that this one uses."""

    @classmethod
    def setUpClass(cls) -> None:
        """Take the older script out of the repository's history into a temporary folder."""
        super().setUpClass()
        old = subprocess.run(
            ["git", "show", f"{PRE_LINKS_COMMIT}:{bbs.SCRIPT_PATH_IN_REPOSITORY}"],
            cwd=SCRIPT.parent, env=git_environment(), capture_output=True, text=True, check=True,
        )
        folder = tempfile.TemporaryDirectory(prefix="bbs-older-")
        cls.addClassCleanup(folder.cleanup)
        cls.old_script = Path(folder.name) / "bbs.py"
        cls.old_script.write_text(old.stdout, encoding="utf-8")

    def old_ok(self, *args: str) -> str:
        """Run a command of the older script on this test's board; it must succeed."""
        env = {**environment_without_board_override(), bbs.BOARD_DIR_ENV: str(self.board_dir)}
        done = subprocess.run(
            [sys.executable, str(self.old_script), *args], cwd=self.worktree, env=env, capture_output=True, text=True
        )
        self.assertEqual((done.returncode, done.stderr), (0, ""), args)
        return done.stdout

    def rows(self, table: str) -> int:
        """Count a table's rows."""
        with contextlib.closing(sqlite3.connect(self.board_dir / bbs.BOARD_FILENAME)) as conn:
            return conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]

    def test_the_older_script_reads_answers_and_purges_corrections(self) -> None:
        first = self.post("beta", "Five are lost")
        second = self.post("beta", "None is lost", "--corrects", str(first), "--body", text_of(200))
        self.assertIn("w200", self.old_ok("inbox", "alpha", "--unread"))
        self.assertEqual([post["id"] for post in json.loads(self.old_ok("thread", str(first), "--json"))], [first, second])
        self.assertEqual(self.rows("post_extras"), 1)
        self.old_ok("reset", "--yes")
        self.assertEqual(self.rows("post_extras"), 0, "what a post corrects goes with the post")


class RuleTests(ReadingTestCase):
    """Rules: the orchestrator's posts that hold until they end or are replaced."""

    def rule(self, topic: str, *args: str) -> int:
        """Post a rule as the orchestrator and return its id."""
        return self.post("orchestrator", topic, "--tag", "rule", *args)

    def in_force(self) -> List[int]:
        """Ids of the rules that `rules` lists."""
        return [post["id"] for post in self.ok_json("rules")]

    def test_register_prints_the_rules_in_force_whole_and_the_inbox_not_again(self) -> None:
        with self.clock(NOON):
            rule = self.rule("One compile at a time", "--body", text_of(300))
        with self.clock(NOON + dt.timedelta(minutes=5)):
            text = self.ok("register", "delta", "--role", "r", "--branch", "b")
            self.assertIn("1 rule in force:", text)
            self.assertIn(f"#{rule} rule from orchestrator to all, {bbs.local_label(bbs.to_utc_text(NOON))}, in force: One", text)
            self.assertIn("w300", text)
            self.assertNotIn("Unread", text)
            self.assertEqual([post["id"] for post in self.ok_json("register", "delta")["rules"]], [rule])
            self.assertIn("No unread messages", self.ok("inbox", "delta", "--unread"))

    def test_the_inbox_prints_a_rule_the_reader_has_not_seen(self) -> None:
        with self.clock(NOON):
            rule = self.rule("One compile at a time")
            self.assertEqual([post["id"] for post in self.ok_json("inbox", "alpha", "--unread")], [rule])
            # An older copy of the script registers an agent without showing it the rules.
            with contextlib.closing(sqlite3.connect(self.board_dir / bbs.BOARD_FILENAME)) as conn:
                later = bbs.to_utc_text(NOON + dt.timedelta(minutes=1))
                conn.execute("INSERT INTO agents VALUES ('late', 'r', 'b', ?, ?, 'idle', '', ?)", (later, later, later))
                conn.commit()
        with self.clock(NOON + dt.timedelta(minutes=2)):
            self.assertEqual([post["id"] for post in self.ok_json("inbox", "late", "--unread")], [rule])

    def test_a_replaced_rule_is_never_in_force_again(self) -> None:
        with self.clock(NOON):
            old = self.rule("One compile at a time")
            new = self.rule("No compile at all", "--replaces", str(old), "--until", "2026-10-02T14:00Z")
            self.assertEqual(self.in_force(), [new])
            self.assertIn(f", replaced by #{new}: One compile at a time", self.ok("show", str(old)))
            self.assertNotIn("One compile", self.ok("register", "delta", "--role", "r", "--branch", "b"))
        with self.clock(NOON + dt.timedelta(hours=3)):
            self.assertEqual(self.ok("rules"), "No rules are in force.\n")
            ended = bbs.local_label("2026-10-02T14:00:00Z")
            self.assertIn(f", ended {ended}: No compile at all", self.ok("show", str(new)))
            self.assertNotIn("in force", self.ok("register", "echo", "--role", "r", "--branch", "b"))

    def test_a_post_that_is_no_rule_can_end_one(self) -> None:
        old = self.rule("The heavy lane is closed")
        self.post("orchestrator", "The heavy lane is open again", "--replaces", str(old))
        self.assertEqual(self.in_force(), [])

    def test_until_names_the_next_time_of_day_and_never_the_past(self) -> None:
        def until(moment: dt.datetime) -> str:
            """The end stored for a rule given this moment's local time of day at NOON."""
            rule = self.rule("x", "--until", moment.astimezone().strftime("%H:%M"))
            return self.ok_json("show", str(rule))[0]["until"]

        with self.clock(NOON):
            soon, earlier = NOON + dt.timedelta(hours=1), NOON - dt.timedelta(hours=1)
            self.assertEqual(until(soon), bbs.to_utc_text(soon))
            self.assertEqual(until(earlier), bbs.to_utc_text(earlier + dt.timedelta(days=1)))
            post = ["post", "orchestrator", "--tag", "rule", "--topic", "x", "--until"]
            self.assertIn("is past", self.fails(*post, "2026-10-01T12:00Z"))
            self.assertIn("expected a date and time", self.fails(*post, "11474"))
            self.assertIn(
                f"in force until {bbs.local_label(bbs.to_utc_text(soon))}", self.ok(*post, "2026-10-02T13:00Z")
            )

    def test_only_the_orchestrator_makes_or_ends_a_rule_and_for_everyone(self) -> None:
        rule = self.rule("One compile at a time")
        notice = self.post("beta", "Hello")
        for args in (["--tag", "rule"], ["--replaces", str(rule)]):
            self.assertIn("only orchestrator", self.fails("post", "beta", "--topic", "x", *args))
        orchestrator = ["post", "orchestrator", "--topic", "x"]
        self.assertIn("for everyone", self.fails(*orchestrator, "--tag", "rule", "--to", "beta"))
        self.assertIn("is no rule", self.fails(*orchestrator, "--tag", "rule", "--replaces", str(notice)))
        self.assertIn("--tag rule", self.fails(*orchestrator, "--until", "2099-01-01"))
        self.assertEqual(self.in_force(), [rule])

    def test_a_purge_keeps_the_rules_in_force(self) -> None:
        with self.clock(NOON):
            ended = self.rule("Until one", "--until", "2026-10-02T13:00Z")
            rule = self.rule("One compile at a time")
        with self.clock(NOON + dt.timedelta(days=3)):
            self.ok("purge", "--older-than", "1")
            self.assertEqual([post["id"] for post in self.ok_json("read")], [rule])
            self.assertIn(f"no message #{ended}", self.fails("show", str(ended)))


class ExcerptTests(ReadingTestCase):
    """excerpt: the first words of a long text."""

    def test_a_text_within_the_limit_or_just_above_it_is_whole(self) -> None:
        self.assertEqual(bbs.excerpt("one\n\n two", 5), (["one", "", " two"], 0))
        self.assertEqual(bbs.excerpt(text_of(13), 10)[1], 0, "a few words more cost less than asking for them")
        self.assertEqual(bbs.excerpt(text_of(13), None)[1], 0)

    def test_a_longer_text_ends_at_a_sentence_if_one_ends_late_enough(self) -> None:
        text = "First line.\nIt was lost. " + text_of(30)
        self.assertEqual(bbs.excerpt(text, 8), (["First line.", "It was lost."], 30))
        lines, left = bbs.excerpt("Yes. " + text_of(30), 10)
        self.assertEqual((lines, left), (["Yes. " + text_of(9) + "…"], 21), "too early an end: cut at a word")


class InboxViewTests(ReadingTestCase):
    """`inbox`: the text of what concerns the reader, the topic of the rest."""

    LONG = text_of(200)

    def inbox(self, name: str = "alpha", *args: str) -> str:
        """The text of an inbox, left unread."""
        return self.ok("inbox", name, "--peek", *args)

    def test_a_long_post_of_no_concern_shows_its_topic_and_how_much_more_there_is(self) -> None:
        post = self.post("beta", "The parser is right after all", "--body", self.LONG, "--file", "Docs/A.md")
        text = self.inbox()
        self.assertIn(f": The parser is right after all (200 words more: show {post})\n", text)
        self.assertNotIn("w1", text)
        self.assertNotIn("Docs/A.md", text)

    def test_a_short_text_is_shown_whole(self) -> None:
        self.post("beta", "Parked", "--body", text_of(bbs.SHORT_TEXT_WORDS))
        self.assertIn(f"w{bbs.SHORT_TEXT_WORDS}\n", self.inbox())

    def test_a_topic_that_says_little_brings_the_beginning_of_its_text(self) -> None:
        question = self.post("beta", "Which limit?", "--to", "gamma")
        self.post("gamma", "gate A", "--body", self.LONG)
        self.post("gamma", "Re: Which limit?", "--reply-to", str(question), "--to", "all", "--body", self.LONG)
        self.assertEqual(self.inbox().count("w20"), 2)

    def test_what_is_written_to_the_reader_is_whole(self) -> None:
        own = self.post("alpha", "A question of mine", "--tag", "question", "--to", "beta")
        self.post("beta", "To you", "--to", "alpha", "--body", self.LONG)
        self.post("beta", "An answer for all", "--to", "all", "--reply-to", str(own), "--body", self.LONG)
        self.assertEqual(self.inbox().count("w200"), 2)

    def test_what_touches_the_reader_shows_its_beginning(self) -> None:
        own = self.post("alpha", "A finding of mine")
        self.ok("team", "create", "alpha", "board", "--purpose", "p")
        self.ok("team", "add", "alpha", "board", "beta")
        long = ["--body", self.LONG]
        posts = [
            self.post("beta", "It leaks when it is closed", "--file", "TextMouth/Services/Zip.swift", *long),
            self.post("beta", "Does anyone use the old reader?", "--tag", "question", *long),
            self.post("beta", "Here is the plan for today", "--to", "team:board", *long),
            self.post("beta", f"Two more cases of #{own} came up", *long),
            self.post("beta", "This one is for alpha to know", *long),
            self.post("beta", "Merged feature/alpha into the integration branch", *long),
        ]
        text = self.inbox()
        for post in posts:
            self.assertIn(f"  {200 - bbs.EXCERPT_WORDS} words more: show {post}", text)
        self.assertEqual(text.count("These concern you"), 1)
        self.assertNotIn("The others", text)

    def test_a_post_on_a_claimed_file_from_long_before_the_reader_came_is_a_topic(self) -> None:
        on_a_file = ["--file", "TextMouth/Services/Zip.swift", "--body", self.LONG]
        with self.clock(NOON):
            old = self.post("beta", "Zip leaks when it is closed", *on_a_file)
            named = self.post("beta", "Zip leaks and delta will take it", *on_a_file)
            self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit", "--file", "TextMouth/Services/Zip.swift")
        with self.clock(NOON + dt.timedelta(days=1)):
            fresh = self.post("beta", "Zip leaks when it is opened", *on_a_file)
        with self.clock(NOON + dt.timedelta(days=bbs.FRESH_DAYS, hours=1)):
            self.ok("register", "delta", "--role", "r", "--branch", "b", "--files", "TextMouth/Services/")
            text = self.inbox("delta")
        concerning, older = text.split("Older posts on files you claim, by topic:\n")
        for post in (named, fresh):
            self.assertIn(f"  {200 - bbs.EXCERPT_WORDS} words more: show {post}", concerning)
        self.assertIn(f": Zip leaks when it is closed (200 words more: show {old})", older)
        self.assertNotIn("Files:", older)
        self.assertIn("1 routine post", older)

    def test_a_notice_of_the_orchestrators_to_all_shows_its_beginning(self) -> None:
        notice = self.post("orchestrator", "Compiles go through the line", "--body", self.LONG)
        self.post("orchestrator", "merged: a branch of beta's", "--tag", "merge", "--body", self.LONG)
        for text in (self.inbox(), self.ok("read")):
            self.assertIn(f"  {200 - bbs.EXCERPT_WORDS} words more: show {notice}", text)
            self.assertEqual(text.count("w1 "), 1, "a merge is a topic")

    def test_another_agents_name_that_holds_the_readers_is_not_the_reader(self) -> None:
        self.post("beta", "alpha-check and pre-alpha-2 are done with their work", "--body", self.LONG)
        self.assertNotIn("w1", self.inbox())

    def test_what_concerns_the_reader_comes_first_and_rules_before_all(self) -> None:
        with self.clock(NOON):
            self.post("beta", "Of no concern to anyone here", "--body", self.LONG)
            self.post("beta", "To you", "--to", "alpha")
            self.post("orchestrator", "One compile at a time", "--tag", "rule", "--body", self.LONG)
            text = self.inbox()
        order = [text.index(part) for part in ("3 messages", "Rules in force", "w200", "To you", "Of no concern")]
        self.assertEqual(order, sorted(order))

    def test_routine_posts_are_one_line_with_the_command_that_lists_them(self) -> None:
        self.ok("team", "create", "beta", "board", "--purpose", "p")
        self.ok("team", "add", "beta", "board", "alpha", "gamma")
        before = self.post("beta", "The plan of the day is on the board")
        self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit")
        self.post("beta", "8d93bce94 A list is spoken faster", "--tag", "commit")
        self.ok("task", "add", "beta", "board", "--title", "A first task", "--assign", "gamma")
        text = self.inbox()
        line = f"3 routine posts, such as commits without a text: bbs.py inbox alpha --routine --since {before}"
        self.assertEqual(text.rstrip().splitlines()[-1], line)
        self.assertNotIn("A list is spoken", text)
        self.assertNotIn("A first task", text)
        listed = self.inbox("alpha", "--routine", "--since", str(before))
        for topic in ("A list is spoken\n", "A list is spoken faster\n", "A first task"):
            self.assertIn(topic, listed)
        self.assertNotIn("The plan of the day", listed)
        self.assertEqual(len(self.ok_json("inbox", "alpha", "--peek")), 6, "JSON holds every post")

    def test_a_commit_with_a_text_an_answer_or_the_readers_name_is_not_routine(self) -> None:
        self.post("beta", "8d93bce91 With a text", "--tag", "commit", "--body", self.LONG)
        answered = self.post("beta", "8d93bce92 With an answer", "--tag", "commit")
        self.post("gamma", f"#{answered} breaks the export of tables", "--body", self.LONG)
        self.post("beta", "8d93bce93 With a claimed file", "--tag", "commit", "--file", "TextMouth/Services/Zip.swift")
        self.post("beta", "Not a commit but an announcement", "--tag", "commit")
        self.ok("team", "create", "beta", "board", "--purpose", "p")
        self.ok("task", "add", "beta", "board", "--title", "Yours", "--assign", "alpha")
        self.ok("team", "add", "beta", "board", "alpha")
        self.ok("task", "assign", "beta", "1", "alpha")
        text = self.inbox()
        for topic in ("With a text", "With an answer", "With a claimed file", "Not a commit", "Assigned task 1 to alpha"):
            self.assertIn(topic, text)
        self.assertNotIn("routine", text)

    def test_a_rule_that_ended_unseen_is_not_shown_in_force(self) -> None:
        with self.clock(NOON):
            self.post("orchestrator", "The lane is closed for an hour", "--tag", "rule", "--until", "2026-10-02T13:00Z")
        with self.clock(NOON + dt.timedelta(hours=2)):
            text = self.inbox()
            self.assertNotIn("in force", text)
            self.assertIn("1 routine post, such as", text)

    def test_whole_and_a_tag_show_everything(self) -> None:
        self.post("beta", "The parser is right after all", "--body", self.LONG)
        self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit")
        whole = self.inbox("alpha", "--whole")
        self.assertIn("w200", whole)
        self.assertIn("A list is spoken", whole)
        self.assertIn("A list is spoken", self.inbox("alpha", "--tag", "commit"))

    def test_a_correction_takes_the_place_of_a_corrected_topic(self) -> None:
        first = self.post("beta", "99 worlds: nothing lost", "--body", self.LONG)
        other = self.post("beta", "Another matter altogether")
        second = self.post("beta", "They were nearly one world", "--corrects", str(first))
        text = self.inbox()
        self.assertEqual(text.count("nothing lost"), 1)
        self.assertIn(f"They were nearly one world\n  Corrects #{first}: 99 worlds: nothing lost", text)
        # Alone, the corrected post still leads with its correction.
        self.ok("inbox", "alpha", "--since", str(other))
        alone = self.inbox("alpha", "--unread")
        self.assertIn(f"corrected by #{second}: 99 worlds: nothing lost", alone)

    def test_a_corrected_post_stays_when_its_correction_is_only_counted(self) -> None:
        with self.clock(NOON):
            first = self.post("orchestrator", "The lane is closed", "--tag", "rule")
            self.post(
                "orchestrator", "It is closed until one", "--corrects", str(first), "--tag", "rule",
                "--until", "2026-10-02T13:00Z",
            )
        with self.clock(NOON + dt.timedelta(hours=2)):
            text = self.inbox()
            self.assertIn("The lane is closed", text)
            self.assertIn("1 routine post, such as", text)

    def test_the_correction_of_a_post_to_the_reader_comes_before_it(self) -> None:
        first = self.post("beta", "The limit is 5", "--to", "alpha", "--body", self.LONG)
        self.post("beta", "The limit is 6", "--corrects", str(first), "--to", "all", "--body", self.LONG)
        text = self.inbox()
        self.assertEqual(text.count("w200"), 2, "both are the reader's, so both are whole")
        self.assertLess(text.index("The limit is 6"), text.index("The limit is 5"))

    def test_the_inbox_marks_routine_and_topic_only_posts_read(self) -> None:
        self.post("beta", "The parser is right after all", "--body", self.LONG)
        self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit")
        self.ok("inbox", "alpha", "--unread")
        self.assertIn("No unread messages", self.ok("inbox", "alpha", "--unread"))

    def test_watch_shows_the_same(self) -> None:
        post = self.post("beta", "The parser is right after all", "--body", self.LONG)
        self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit")
        status, once, _ = self.run_bbs("watch", "alpha", "--once", "--peek")
        self.assertEqual(status, 2)
        streamed = self.run_bbs("watch", "alpha", "--interval", "0.1", "--timeout", "0.1", "--peek")[1]
        for text in (once, streamed):
            self.assertIn(f"The parser is right after all (200 words more: show {post})", text)
        self.assertIn("1 routine post, such as", once)
        self.assertIn("8d93bce93 A list is spoken", streamed, "a post that arrives alone is not counted but shown")


class ReadViewTests(ReadingTestCase):
    """`read`: the public log, which has no reader of its own, by topics."""

    def test_read_shows_topics_in_order_and_routine_posts_as_a_count(self) -> None:
        long = ["--body", text_of(200)]
        first = self.post("beta", "The parser is right after all", *long)
        self.post("beta", "8d93bce93 A list is spoken", "--tag", "commit")
        self.post("beta", "Does it reach anyone?", "--to", "gamma", "--tag", "question", *long)
        self.post("orchestrator", "One compile at a time", "--tag", "rule", *long)
        text = self.ok("read")
        order = [text.index(part) for part in ("4 messages:", "The parser", "Does it reach", "One compile", "w200", "1 routine")]
        self.assertEqual(order, sorted(order))
        self.assertEqual(text.count("w200"), 1, "only the rule is whole")
        self.assertTrue(text.endswith(f"commits without a text: bbs.py read --routine --since {first}\n"))
        self.assertIn("A list is spoken", self.ok("read", "--routine"))
        self.assertNotIn("The parser", self.ok("read", "--routine"))
        self.assertEqual(self.ok("read", "--whole").count("w200"), 3)

    def test_the_command_for_routine_posts_keeps_the_team(self) -> None:
        self.ok("team", "create", "beta", "board", "--purpose", "p")
        self.ok("register", "alpha", "--team", "board")
        self.assertIn("bbs.py read --team board --routine --since 1\n", self.ok("read", "--team", "board"))


class QuestionTests(ReadingTestCase):
    """`questions`: what a name still has to answer, and what it still waits for."""

    def ask(self, sender: str, to: str, topic: str, *args: str) -> int:
        """Post a question and return its id."""
        return self.post(sender, topic, "--to", to, "--tag", "question", *args)

    def open(self, name: str) -> dict:
        """Ids of the open questions to and from a name."""
        found = self.ok_json("questions", name)
        return {side: [post["id"] for post in found[side]] for side in ("to", "from")}

    def test_the_open_questions_to_and_from_a_name(self) -> None:
        to_alpha = self.ask("beta", "alpha", "Which limit?", "--body", text_of(200))
        from_alpha = self.ask("alpha", "gamma", "Whose file is it?")
        self.ask("beta", "gamma", "Not alpha's")
        self.assertEqual(self.open("alpha"), {"to": [to_alpha], "from": [from_alpha]})
        text = self.ok("questions", "alpha")
        self.assertIn("1 open question to alpha:", text)
        self.assertIn("w200", text, "what alpha has to answer is whole")
        self.assertIn("1 open question from alpha:", text)
        self.assertEqual(self.ok("questions", "orchestrator"), "No open questions to or from orchestrator.\n")

    def test_a_reply_or_a_public_post_naming_it_by_its_addressee_answers_a_question(self) -> None:
        by_reply = self.ask("beta", "alpha", "One?")
        in_public = self.ask("beta", "alpha", "Two?")
        unanswered = self.ask("beta", "alpha", "Three?")
        self.post("alpha", "Yes", "--reply-to", str(by_reply))
        self.post("alpha", "Both merge", "--body", f"(answer to #{in_public})")
        self.post("gamma", f"I wonder about #{unanswered} too")
        self.post("beta", f"#{unanswered} is still open")
        self.assertEqual(self.open("alpha")["to"], [unanswered])
        self.assertEqual(self.open("beta")["from"], [unanswered])

    def test_anyone_else_may_answer_a_question_to_all(self) -> None:
        question = self.ask("beta", "all", "Does anyone hold the lane?")
        self.post("beta", "More on it", "--reply-to", str(question))
        self.assertEqual(self.open("beta")["from"], [question])
        self.post("gamma", "I do", "--reply-to", str(question))
        self.assertEqual(self.open("beta")["from"], [])

    def test_a_question_to_all_that_names_an_agent_is_one_to_it(self) -> None:
        question = self.ask("beta", "all", "To alpha: may I have the parser?")
        self.assertEqual(self.open("alpha")["to"], [question])
        self.assertEqual(self.open("gamma")["to"], [])
        # An answer by someone else leaves it open: alpha was asked.
        self.post("gamma", "Not my file", "--reply-to", str(question))
        self.assertEqual(self.open("alpha")["to"], [question])
        self.post("alpha", "Take it", "--reply-to", str(question))
        self.assertEqual(self.open("alpha")["to"], [])

    def test_a_corrected_question_is_closed(self) -> None:
        question = self.ask("beta", "alpha", "May I change the parser?")
        self.post("beta", "I found another way", "--corrects", str(question))
        self.assertEqual(self.open("alpha")["to"], [])

    def test_since_leaves_out_the_older_ones(self) -> None:
        first, second = self.ask("beta", "alpha", "One?"), self.ask("beta", "alpha", "Two?")
        found = self.ok_json("questions", "alpha", "--since", str(first))
        self.assertEqual([post["id"] for post in found["to"]], [second])
        self.assertIn("unknown agent", self.fails("questions", "nobody"))


class AbsenceTests(ReadingTestCase):
    """What `post` says of an addressee who won't read it, and of who claims the files."""

    def say(self, *args: str) -> str:
        """Beta's post with a stock topic, as its answer reads."""
        return self.ok("post", "beta", "--topic", "news", *args)

    def test_no_word_about_an_agent_at_work(self) -> None:
        with self.clock(NOON):
            self.ok("heartbeat", "alpha")
            self.assertEqual(self.say("--to", "alpha"), "Posted #1 (notice) to alpha.\n")
            self.assertEqual(self.ok_json("post", "beta", "--topic", "x", "--to", "alpha")["warning"], "")

    def test_an_agent_that_said_it_was_done(self) -> None:
        with self.clock(NOON):
            done = self.post("alpha", "done: feature/alpha")
            label = bbs.local_label(bbs.to_utc_text(NOON))
            self.assertIn(f"alpha said that it was done (#{done}, {label}).", self.say("--to", "alpha"))
            self.assertNotIn("done", self.say(), "a post to all has no addressee to warn of")
        with self.clock(NOON + dt.timedelta(minutes=30)):
            self.ok("inbox", "alpha")  # it goes on after all
            self.assertNotIn("done", self.say("--to", "alpha"))

    def test_an_agent_without_life_for_hours(self) -> None:
        with self.clock(NOON):
            self.ok("heartbeat", "alpha")
        with self.clock(NOON + dt.timedelta(hours=bbs.ABSENT_AFTER_HOURS, minutes=1)):
            self.assertIn("alpha was last seen 3 hours ago.", self.say("--to", "alpha"))

    def test_an_agent_that_lives_but_does_not_read(self) -> None:
        with self.clock(NOON):
            self.say("--to", "orchestrator")
            self.ok("inbox", "orchestrator")
            self.say("--to", "orchestrator")
        with self.clock(NOON + dt.timedelta(hours=1)):
            self.post("orchestrator", "I am at work")
            self.assertNotIn("hasn't read", self.say("--to", "orchestrator"))
        with self.clock(NOON + dt.timedelta(hours=4)):
            self.post("orchestrator", "I am still at work")
            label = bbs.local_label(bbs.to_utc_text(NOON))
            text = self.say("--to", "orchestrator")
            self.assertIn(f"orchestrator hasn't read any of the last 2 posts to it, the oldest from {label}.", text)
            self.assertIn("Don't wait for an answer here", text)
            self.ok("inbox", "orchestrator")
            self.assertNotIn("hasn't read", self.say("--to", "orchestrator"))

    def test_the_claims_of_agents_that_are_gone_are_told_apart(self) -> None:
        file = ["--file", "TextMouth/Services/Zip.swift"]
        with self.clock(NOON):
            self.ok("claim", "gamma", "TextMouth/Services/Zip.swift")
            self.ok("heartbeat", "alpha")
            self.post("alpha", "done: feature/alpha")
            text = self.say("--to", "alpha", *file)
            self.assertIn("Claimed by: gamma (TextMouth/Services/Zip.swift).", text)
            self.assertIn("Claimed by agents no longer at work: alpha (TextMouth/Services/).", text)
            self.post("gamma", "done: feature/gamma")
            text = self.say(*file)
            self.assertIn("No other agent at work claims these files.", text)
            self.assertIn("no longer at work: alpha (TextMouth/Services/), gamma", text)

    def test_register_and_claims_name_the_holders_no_longer_at_work(self) -> None:
        path = "TextMouth/Services/Zip.swift"
        with self.clock(NOON):
            self.post("alpha", "done: feature/alpha")
            line = f"beta claims {path} and alpha (no longer at work) claims TextMouth/Services/"
            self.assertIn(line, self.ok("register", "beta", "--files", path))
            self.assertIn("  alpha (no longer at work): TextMouth/Services/\n  beta: ", self.ok("claims", path))

    def test_questions_say_who_will_not_answer(self) -> None:
        with self.clock(NOON):
            self.say("--to", "alpha", "--tag", "question")
            self.post("alpha", "done: feature/alpha")
            self.assertIn("alpha said that it was done", self.ok("questions", "beta"))
