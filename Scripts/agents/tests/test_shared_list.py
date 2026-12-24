"""Tests of the shared list of test parts (TL95): what a request may hold.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_shared_list.py
"""
import sys
import types
import unittest
from unittest import mock

import remote_case  # noqa: F401  (puts the scripts' folder on the path)
import shared_list  # noqa: E402

MINUTE = 60


def practice(name, takes=5, minutes=None):
    """A part that takes `takes` minutes, and says that it needs `minutes` (one more than it takes, unless given)."""
    return {"name": name, "kind": "practice", "minutes": minutes or int(takes) + 1, "request": {"seconds": takes * MINUTE}}


def names(count):
    """The names of `count` parts, in order: part-01's is "a01"."""
    return [f"a{number:02}" for number in range(1, count + 1)]


class RequestTests(unittest.TestCase):
    """What a request with a list may hold."""

    def refused(self, request, words):
        """Checks that `request` is refused for a reason with `words` in it."""
        with self.subTest(request=request), self.assertRaisesRegex(ValueError, words):
            shared_list.job_count(request, shared_list.parts(request))

    def test_a_request_without_a_list_has_no_parts_and_asks_for_a_mac(self):
        for request in ({}, {"classes": ["FooTests"], "shards": 3}, None, []):
            self.assertEqual(shared_list.parts(request), ())
        self.assertEqual(shared_list.runner_for(()), "xcode-27")

    def test_a_part_has_its_kinds_minutes_and_the_whole_request_unless_it_says_otherwise(self):
        request = {"list": [{"name": "speed", "kind": "speed"},
                            {"name": "phone-2", "kind": "iphone-tests", "minutes": 70, "request": {"ios_ui": True}, "slice": [2, 5]}]}
        self.assertEqual(shared_list.parts(request), (shared_list.Part("speed", "speed", shared_list.KINDS["speed"], {}, (1, 1)),
                                                      shared_list.Part("phone-2", "iphone-tests", 70, {"ios_ui": True}, (2, 5))))

    def test_a_mistyped_list_is_refused_with_the_reason(self):
        speed = {"name": "speed", "kind": "speed"}
        for entry, words in ((["speed"], "must be an object"), ({"kind": "speed"}, "with a name"), ({**speed, "name": "a/b"}, "no name"),
                             ({**speed, "name": "a--b"}, "no name"), ({**speed, "name": "x" * 41}, "no name"),
                             ({**speed, "kind": "sped"}, "not one of"), ({**speed, "minuets": 3}, "has no minuets"),
                             ({**speed, "minutes": 0}, "minutes must"), ({**speed, "minutes": True}, "minutes must"),
                             ({**speed, "minutes": shared_list.LIST_MINUTES + 1}, "minutes must"),
                             ({**speed, "request": {"classes": []}}, "takes no request"), ({"name": "a", "kind": "mac-tests"}, "needs"),
                             ({**speed, "slice": [3, 2]}, "slice must"), ({**speed, "slice": 2}, "slice must")):
            self.refused({"list": [entry]}, words)
        self.refused({"list": []}, "1 to 20 parts")
        self.refused({"list": [practice(name) for name in names(21)]}, "1 to 20 parts")
        self.refused({"list": [speed, speed]}, "same name")
        self.refused({"list": [speed], "classes": ["FooTests"]}, "runs nothing else")
        for jobs in (0, 6, "2", True):
            self.refused({"list": [speed], "list_jobs": jobs}, "list_jobs must")

    def test_a_list_asks_for_a_job_for_each_part_up_to_githubs_limit_unless_it_says_how_many(self):
        listed = shared_list.parts({"list": [practice(name) for name in names(9)]})
        self.assertEqual(shared_list.job_count({}, listed), 5)
        self.assertEqual(shared_list.job_count({}, listed[:2]), 2)
        self.assertEqual(shared_list.job_count({"list_jobs": 3}, listed), 3)

    def test_only_a_list_of_nothing_but_practice_runs_on_linux(self):
        self.assertEqual(shared_list.runner_for(shared_list.parts({"list": [practice("a")]})), "ubuntu-24.04")
        mixed = shared_list.parts({"list": [practice("a"), {"name": "speed", "kind": "speed"}]})
        self.assertEqual(shared_list.runner_for(mixed), "xcode-27")


class VoiceOverPartTests(unittest.TestCase):
    """The plan's look at the VoiceOver parts, whose bench is not in every commit."""

    def check(self, part, bench):
        """Has the plan check `part` in a commit whose bench is `bench` (None: it has none)."""
        with mock.patch.dict(sys.modules, {"runner_voiceover_focus": bench}):
            shared_list.check_voiceover(shared_list.parts({"list": [part]}))

    def bench(self, jobs):
        """A stand-in for the bench, for whose requests `jobs` Mac jobs are planned."""
        return types.SimpleNamespace(REQUEST_KEY="voiceover_focus",
                                     asked=lambda request: types.SimpleNamespace(jobs=lambda platform: jobs) if "voiceover_focus" in request else None)

    def test_a_voiceover_part_is_one_of_the_jobs_that_the_bench_would_have_had(self):
        part = {"name": "sheets", "kind": "voiceover", "request": {"voiceover_focus": {}}, "slice": [2, 4]}
        self.check(part, self.bench(4))
        with self.assertRaisesRegex(ValueError, "slice"):
            self.check(part, self.bench(3))
        with self.assertRaisesRegex(ValueError, "must hold voiceover_focus"):
            self.check({**part, "request": {"voiceover": {}}}, self.bench(4))
        with self.assertRaisesRegex(ValueError, "this commit has no VoiceOver bench"):
            self.check(part, None)


if __name__ == "__main__":
    unittest.main()
