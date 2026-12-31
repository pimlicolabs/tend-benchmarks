"""Exercise the phase boundary without provisioning hosts."""
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from harness import run, scenario


class ScenarioTest(unittest.TestCase):
    @patch("harness.scenario.steal", return_value=None)
    def test_fresh_preview_only(self, steal):
        sc = scenario.Scenario("ansible", "firewall", ["target"])
        sc._step = Mock()
        sc.run("preview")
        sc._step.assert_called_once_with("check_fresh", "check", "v1")

    @patch("harness.scenario.steal", return_value=None)
    def test_failed_verification_stops_deployment(self, steal):
        sc = scenario.Scenario("pyinfra", "firewall", ["target"])
        sc._step = Mock(return_value={"ok": True, "verify": {"ok": False}})
        sc.run("deploy")
        sc._step.assert_called_once_with("apply_v1", "apply", "v1", verify_after="v1")

    @patch("harness.scenario.drift_all", return_value=(True, "", False))
    def test_invisible_drift_invalidates_the_trial(self, drift):
        sc = scenario.Scenario("tend", "firewall", ["target"])
        sc._step = Mock(return_value={"ok": True, "verify": {"ok": True}})
        sc._deploy()
        self.assertIsNotNone(sc.error)
        self.assertEqual(sc._step.call_count, 3)


class LaneTest(unittest.TestCase):
    def exercise(self, case, n):
        saved = []
        lane = run.Lane(0, SimpleNamespace(cfg={}, save=saved.append))
        lane.controller = {"name": "controller"}
        lane.pool = [{"name": str(i), "ip": str(i)} for i in range(n)]
        for host in lane.pool:
            lane.ready.put(host)
        phases = []

        def phase(tool, case, rep, hosts, phase):
            phases.append(phase)
            if phase == "preview":
                for h in hosts:
                    h["warm"] = True
                return dict(steps=[dict(name="check_fresh", ok=False)],
                            started="start", hosts=[], targets=[], steal_pct={})
            self.assertEqual(len(hosts), n)
            self.assertFalse(any(h.get("warm") for h in hosts))
            return {"steps": [dict(name="apply_v1", ok=True, verify={"ok": True})]}

        lane._phase = phase
        with patch("harness.run.targets.reset", side_effect=lambda h: h.pop("warm", None)), patch("harness.run.log"):
            lane._scenario("ansible", case, 1, n, last=True)
        self.assertEqual(len(saved), 1)
        self.assertTrue(saved[0]["summary"]["apply_v1"])
        return phases, saved[0]

    def test_rebuild_even_when_preview_stops_and_all_hosts_are_needed(self):
        for case, n in [("firewall", 1), ("fleet-roles", 3)]:
            with self.subTest(case=case):
                phases, result = self.exercise(case, n)
                self.assertEqual(phases, ["preview", "deploy"])
                self.assertFalse(result["summary"]["check_fresh"])
                self.assertEqual(result["preview"]["started"], "start")
                self.assertEqual([x["name"] for x in result["steps"]], ["check_fresh", "apply_v1"])

    def test_short_fleet_skips_previews(self):
        phases, result = self.exercise("fleet", 3)
        self.assertEqual(phases, ["deploy"])
        self.assertNotIn("preview", result)
