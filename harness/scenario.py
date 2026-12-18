"""One benchmark scenario: one tool, one case, on freshly prepared host(s).

Single-host cases run these steps, in order, timing each tool run:

  check_fresh   dry run of v1 on the fresh host (tend plan, ansible --check,
                pyinfra --dry): can the tool preview a first deploy?
  apply_v1      first apply of v1, then verify.sh v1
  noop_v1       apply v1 again: nothing should change
  drift         drift.sh makes the hand edits the case describes (not timed)
  drift_check   dry run of v1: does the tool see the drift?
  drift_fix     apply v1, then verify.sh v1: is the drift undone?
  apply_v2      apply v2, the edited config, then verify.sh v2
  noop_v2       apply v2 again: nothing should change

A fleet case ({"fleet_of": "<case>"} in case.json) applies that case's v1 to
several hosts at once: apply_v1 then noop_v1, verifying every host.

Runs wherever the tool is installed: this machine while authoring, a
controller droplet during a benchmark run.
"""
import datetime
import json
import os

from . import ssh, tools
from .paths import case_dir, case_meta, config, impl_dir
from .targets import dest

TAIL = 80


def _tail(out, n=TAIL):
    lines = out.rstrip().splitlines()
    return "\n".join(lines[-n:])


def run_script(host, path, arg):
    """Run a case script on host as root. Returns (ok, output)."""
    with open(path) as f:
        body = f.read()
    p = ssh.ssh(dest(host), f"sudo bash -s -- {arg}", input=body, timeout=600, check=False)
    return p.returncode == 0, p.stdout


def verify(case, version, host):
    ok, out = run_script(host, os.path.join(case_dir(case), "verify.sh"), version)
    failures = [l for l in out.splitlines() if l.startswith("FAIL")]
    if not ok and not failures:
        failures = [_tail(out, 20)]
    return {"ok": ok, "failures": failures}


def drift(case, host):
    return run_script(host, os.path.join(case_dir(case), "drift.sh"), "v1")


class Scenario:
    def __init__(self, tool, case, hosts, logdir=None, timeout=None):
        self.tool = tools.get(tool)
        self.case = case
        self.hosts = hosts
        self.logdir = logdir
        self.timeout = timeout or config()["step_timeout"]
        self.steps = []
        meta = case_meta(case)
        self.impl_case = meta.get("fleet_of", case)
        self.fleet = "fleet_of" in meta

    def _log(self, name, out):
        if self.logdir:
            os.makedirs(self.logdir, exist_ok=True)
            with open(os.path.join(self.logdir, f"{name}.log"), "w") as f:
                f.write(out)

    def _step(self, name, kind, version, verify_after=None):
        impl = impl_dir(self.impl_case, self.tool.name, version)
        r = getattr(self.tool, kind)(impl, self.hosts, self.timeout)
        self._log(name, r["output"])
        step = {"name": name, "kind": kind, "version": version, "ok": r["ok"],
                "exit": r["exit"], "seconds": round(r["seconds"], 2), "changes": r["changes"]}
        if not r["ok"]:
            step["output_tail"] = _tail(r["output"])
        if verify_after and r["ok"]:
            results = [verify(self.impl_case, verify_after, h) for h in self.hosts]
            step["verify"] = {"ok": all(v["ok"] for v in results),
                              "failures": [f for v in results for f in v["failures"]]}
        self.steps.append(step)
        print(f"[{self.tool.name}/{self.case}] {name}: ok={step['ok']} "
              f"{step['seconds']}s changes={step['changes']}"
              + (f" verify={step['verify']['ok']}" if "verify" in step else ""), flush=True)
        return step

    def run(self):
        started = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
        if self.fleet:
            self._fleet()
        else:
            self._single()
        return {"case": self.case, "tool": self.tool.name, "tool_version": self.tool.version(),
                "hosts": self.hosts, "started": started, "steps": self.steps}

    def _fleet(self):
        a = self._step("apply_v1", "apply", "v1", verify_after="v1")
        if a["ok"]:
            self._step("noop_v1", "apply", "v1")

    def _single(self):
        host = self.hosts[0]
        self._step("check_fresh", "check", "v1")
        a = self._step("apply_v1", "apply", "v1", verify_after="v1")
        if not a["ok"]:
            return
        self._step("noop_v1", "apply", "v1")
        ok, out = drift(self.case, host)
        self._log("drift", out)
        self.steps.append({"name": "drift", "kind": "drift", "ok": ok,
                           **({} if ok else {"output_tail": _tail(out)})})
        c = self._step("drift_check", "check", "v1")
        c["detected"] = bool(c["ok"] and c["changes"])
        self._step("drift_fix", "apply", "v1", verify_after="v1")
        self._step("apply_v2", "apply", "v2", verify_after="v2")
        self._step("noop_v2", "apply", "v2")


def summarize(result):
    """Per-scenario pass/fail properties, for humans and agents."""
    s = {x["name"]: x for x in result["steps"]}
    out = {}
    if "apply_v1" in s:
        out["apply_v1"] = s["apply_v1"]["ok"] and s["apply_v1"].get("verify", {}).get("ok", False)
    if "noop_v1" in s:
        out["idempotent_v1"] = s["noop_v1"]["ok"] and s["noop_v1"]["changes"] == 0
    if "drift_check" in s:
        out["drift_detected"] = s["drift_check"].get("detected", False)
    if "drift_fix" in s:
        out["drift_fixed"] = s["drift_fix"]["ok"] and s["drift_fix"].get("verify", {}).get("ok", False)
    if "apply_v2" in s:
        out["apply_v2"] = s["apply_v2"]["ok"] and s["apply_v2"].get("verify", {}).get("ok", False)
    if "noop_v2" in s:
        out["idempotent_v2"] = s["noop_v2"]["ok"] and s["noop_v2"]["changes"] == 0
    if "check_fresh" in s:
        out["check_fresh"] = s["check_fresh"]["ok"]
    return out


def dump(result):
    return json.dumps(result, indent=2)
