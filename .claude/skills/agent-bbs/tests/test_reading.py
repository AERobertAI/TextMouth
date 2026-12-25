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
