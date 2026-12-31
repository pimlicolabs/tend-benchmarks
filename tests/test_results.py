"""Regression tests for which observations the viewer counts."""
import unittest
from unittest.mock import patch

from harness import site


def step(name, *, ok=True, seconds=1.0, changes=0, **extra):
    return dict(name=name, ok=ok, seconds=seconds, changes=changes, **extra)


def summarize(*reps):
    return site._summarize([{"steps": steps} for steps in reps])["steps"]


class ResultsTest(unittest.TestCase):
    def test_apply_requires_a_passing_verification(self):
        for name in site.VERIFIED:
            with self.subTest(name=name):
                s = summarize([step(name, verify={"ok": True}, seconds=3)],
                              [step(name, verify={"ok": False})],
                              [step(name)], [step(name, ok=False)], [])
                self.assertEqual(s[name]["attempts"], 4)
                self.assertEqual(s[name]["n"], 1)
                self.assertEqual(s[name]["median"], 3)
                self.assertEqual(s[name]["stopped"], 1)

    def test_repeat_and_clean_preview_require_zero(self):
        for name in site.EMPTY:
            with self.subTest(name=name):
                s = summarize([step(name, changes=1)], [step(name, changes=None)],
                              [step(name, changes=0, ok=False)])
                self.assertEqual(s[name], {"median": None, "n": 0, "attempts": 3, "stopped": 1})

    def test_stopped_dry_run_does_not_disprove_drift_or_invalidate_repair(self):
        s = summarize([step("check_fresh", ok=False), step("check_clean"),
                       step("drift", visible=True), step("drift_check", ok=False, detected=False),
                       step("drift_fix", verify={"ok": True})])
        self.assertEqual(s["check_fresh"]["stopped"], 1)
        self.assertEqual(s["drift_check"]["stopped"], 1)
        self.assertNotIn("more_changes", s)
        self.assertEqual(s["drift_fix"]["n"], 1)

    def test_paired_changes_are_compared_within_repetitions(self):
        def pair(before, after, ok=True, visible=True):
            return [step("check_clean", changes=before, ok=ok), step("drift", visible=visible),
                    step("drift_check", changes=after)]
        s = summarize(pair(1, 2), pair(3, 3), pair(0, None), pair(0, 1, ok=False),
                      pair(0, 1, visible=False), [step("drift_check", changes=1)])
        self.assertEqual(s["more_changes"], {"n": 1, "attempts": 2, "stopped": 0})
        self.assertEqual(s["drift_check"]["n"], 6)
        self.assertEqual(s["check_clean"]["n"], 2)

    def test_short_fleet_only_contributes_attempted_steps(self):
        s = summarize(*[[step("apply_v1", verify={"ok": True}), step("noop_v1", seconds=t)]
                        for t in (4, 1, 3)])
        self.assertEqual(set(s), {"apply_v1", "noop_v1"})
        self.assertEqual(s["noop_v1"], {"median": 3, "min": 1, "max": 4,
                                       "n": 3, "attempts": 3, "stopped": 0})

    @patch("harness.site._git", return_value="cases/first/case.json\ncases/second/case.json")
    def test_publication_requires_the_whole_suite_even_after_a_successful_smoke(self, git):
        jobs = [dict(case=c, tool=t, rep=1) for c in ("first", "second") for t in site.TOOL_NAMES]
        r = dict(id="local", bench_commit="abcdef12345", reps=1, scenarios=jobs)
        site._check_coverage(r)
        for partial in (jobs[:3], jobs[1:] + [jobs[-1]], jobs[1:] + [dict(jobs[0], error="crashed")]):
            with self.assertRaisesRegex(ValueError, "partial suite"):
                site._check_coverage(dict(r, scenarios=partial))
