"""One benchmark scenario: one tool, one case, on freshly prepared host(s).

In a benchmark run the preview and the deploy use independently prepared
targets. Authoring can run both phases in one command on the same hosts.
Single-host cases time each tool command:

  check_fresh   dry run of v1 on the fresh host (tend plan, ansible --check,
                pyinfra --dry): can the tool preview a first deploy?
  apply_v1      first apply of v1, then verify.sh v1
  noop_v1       apply v1 again: nothing should change
  check_clean   dry run of v1 on the converged host: the baseline for
                drift_check (a dry run that always reports something would
                otherwise count as seeing drift)
  drift         drift.sh makes the hand edits the case describes (not timed);
                verify.sh v1 must then fail, or the drift is not real
  drift_check   dry run of v1: does the tool see more than on the clean host?
  drift_fix     apply v1, then verify.sh v1: is the drift undone?
  apply_v2      apply v2, the edited config, then verify.sh v2
  noop_v2       apply v2 again: nothing should change

A fleet case ({"fleet_of": "<case>"} in case.json) applies that case's v1 to
several hosts at once: apply_v1 then noop_v1, verifying every host.

A fleet case with roles ({"fleet": {...}} in case.json, see AUTHORING.md) has
implementations of its own and runs every step above, each as one command of
the tool for all its hosts. case.json names the hosts and their role in v1
and in v2, and the hosts that drift.sh edits. The tool gets them as
hosts.json; verify.sh and drift.sh run on each host with its name and the
whole list as arguments.

Runs wherever the tool is installed: this machine while authoring, a
controller droplet during a benchmark run.
"""
import datetime
import json
import os
import time

from . import ssh, tools
from .paths import case_dir, case_meta, config, impl_dir
from .targets import dest

TAIL = 80


def _tail(out, n=TAIL):
    lines = out.rstrip().splitlines()
    return "\n".join(lines[-n:])


def run_script(host, path, arg):
    """Run a case script on host as root, from a temporary file and with
    stdin closed (so no command in it can swallow the rest of the script).
    An ssh failure (exit 255) is retried, and raised if it persists: it is the
    harness's problem, not the tool's. Returns (ok, output)."""
    with open(path) as f:
        body = f.read()
    cmd = (f"f=$(mktemp); cat > $f; sudo bash $f {arg} </dev/null; rc=$?; rm -f $f; exit $rc")
    for attempt in range(4):
        p = ssh.ssh(dest(host), cmd, input=body, timeout=600, check=False)
        if p.returncode != 255:
            return p.returncode == 0, p.stdout
        time.sleep(5 * (attempt + 1))
    raise RuntimeError(f"ssh to {host} failed running {os.path.basename(path)}:\n{p.stdout}")


def steal(host=None):
    """CPU time counters (total, steal) of this machine or of host."""
    if host:
        line = ssh.ssh(dest(host), "head -1 /proc/stat", timeout=60, check=False).stdout
    else:
        with open("/proc/stat") as f:
            line = f.readline()
    v = [int(x) for x in line.split()[1:]] if line.startswith("cpu ") else []
    return (sum(v), v[7]) if len(v) > 7 else None


def steal_pct(a, b):
    if not a or not b or b[0] <= a[0]:
        return None
    return round(100 * (b[1] - a[1]) / (b[0] - a[0]), 2)


def inventory(case, version, hosts):
    """What hosts.json holds for a fleet case with roles: the hosts case.json
    names for this version, in its order, with the addresses given. None for
    any other case."""
    fleet = case_meta(case).get("fleet")
    if not fleet:
        return None
    if len(hosts) != len(fleet[version]):
        raise SystemExit(f"{case} needs {len(fleet[version])} hosts ({', '.join(h['name'] for h in fleet[version])}), "
                         f"got {len(hosts)}")
    return [{"name": h["name"], "address": a, "role": h["role"]} for h, a in zip(fleet[version], hosts)]


def script_args(version, inv, name):
    """The arguments of a fleet case's script on one host: the version, the
    host's name, and every host as name:address:role."""
    return " ".join([version, name, *(f"{h['name']}:{h['address']}:{h['role']}" for h in inv)])


def verify(case, version, host, args=None):
    ok, out = run_script(host, os.path.join(case_dir(case), "verify.sh"), args or version)
    failures = [l for l in out.splitlines() if l.startswith("FAIL")]
    if not ok and not failures:
        failures = [_tail(out, 20)]
    return {"ok": ok, "failures": failures}


def verify_all(case, version, hosts):
    """verify.sh on every host. Returns the results in the order of hosts; in
    a fleet case with roles each failure starts with the host's name."""
    inv = inventory(case, version, hosts)
    if not inv:
        return [verify(case, version, h) for h in hosts]
    out = []
    for h in inv:
        v = verify(case, version, h["address"], script_args(version, inv, h["name"]))
        out.append({"ok": v["ok"], "failures": [f"{h['name']}: {f}" for f in v["failures"]]})
    return out


def drift(case, host, args="v1"):
    return run_script(host, os.path.join(case_dir(case), "drift.sh"), args)


def drift_all(case, hosts):
    """The hand edits of a case: drift.sh on the host, or in a fleet case with
    roles on each host that case.json names under "drift". Returns (ok,
    output, visible): visible is whether verify.sh v1 then fails on every
    host that was edited."""
    inv = inventory(case, "v1", hosts)
    if not inv:
        ok, out = drift(case, hosts[0])
        return ok, out, (not verify(case, "v1", hosts[0])["ok"] if ok else None)
    ok, outs, visible = True, [], True
    for h in inv:
        if h["name"] not in case_meta(case)["fleet"]["drift"]:
            continue
        args = script_args("v1", inv, h["name"])
        o, out = drift(case, h["address"], args)
        outs.append(f"--- {h['name']} ---\n{out}")
        ok = ok and o
        visible = visible and o and not verify(case, "v1", h["address"], args)["ok"]
    return ok, "\n".join(outs), (visible if ok else None)


def drift_signal(clean, after):
    """Did a completed plan grow relative to its own clean baseline?"""
    if not all(step and step["ok"] and step.get("changes") is not None for step in (clean, after)):
        return None
    return after["changes"] > clean["changes"]


class Scenario:
    def __init__(self, tool, case, hosts, logdir=None, timeout=None):
        self.tool = tools.get(tool)
        self.case = case
        self.hosts = hosts
        self.logdir = logdir
        self.timeout = timeout or config()["step_timeout"]
        self.steps = []
        self.error = None
        meta = case_meta(case)
        self.impl_case = meta.get("fleet_of", case)
        self.fleet = "fleet_of" in meta
        inventory(case, "v1", hosts)  # a fleet case with roles: stop now if the hosts do not fit

    def _log(self, name, out):
        if self.logdir:
            os.makedirs(self.logdir, exist_ok=True)
            with open(os.path.join(self.logdir, f"{name}.log"), "w") as f:
                f.write(out)

    def _step(self, name, kind, version, verify_after=None):
        impl = impl_dir(self.impl_case, self.tool.name, version)
        inv = inventory(self.case, version, self.hosts)
        r = getattr(self.tool, kind)(impl, self.hosts, self.timeout, **({"inventory": inv} if inv else {}))
        self._log(name, r["output"])
        step = {"name": name, "kind": kind, "version": version, "ok": r["ok"],
                "exit": r["exit"], "seconds": round(r["seconds"], 2), "changes": r["changes"]}
        if not r["ok"]:
            step["output_tail"] = _tail(r["output"])
        if verify_after and r["ok"]:
            results = verify_all(self.impl_case, verify_after, self.hosts)
            step["verify"] = {"ok": all(v["ok"] for v in results),
                              "failures": [f for v in results for f in v["failures"]]}
        self.steps.append(step)
        print(f"[{self.tool.name}/{self.case}] {name}: ok={step['ok']} "
              f"{step['seconds']}s changes={step['changes']}"
              + (f" verify={step['verify']['ok']}" if "verify" in step else ""), flush=True)
        return step

    def run(self, phase="all"):
        if phase == "preview" and self.fleet:
            raise ValueError("a fleet_of case has no preview")
        started = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
        before = (steal(), [steal(h) for h in self.hosts])
        if not self.fleet and phase != "deploy":
            self._step("check_fresh", "check", "v1")
        if phase != "preview":
            self._deploy()
        after = (steal(), [steal(h) for h in self.hosts])
        return {"case": self.case, "tool": self.tool.name, "tool_version": self.tool.version(),
                "hosts": self.hosts, "started": started, "steps": self.steps,
                **({"error": self.error} if self.error else {}),
                "steal_pct": {"controller": steal_pct(before[0], after[0]),
                              "targets": [steal_pct(a, b) for a, b in zip(before[1], after[1])]}}

    def _deploy(self):
        a = self._step("apply_v1", "apply", "v1", verify_after="v1")
        if not a.get("verify", {}).get("ok"):
            return
        self._step("noop_v1", "apply", "v1")
        if self.fleet:
            return
        clean = self._step("check_clean", "check", "v1")
        ok, out, visible = drift_all(self.case, self.hosts)
        self._log("drift", out)
        self.steps.append({"name": "drift", "kind": "drift", "ok": ok, "visible": visible,
                           **({} if ok else {"output_tail": _tail(out)})})
        if not ok or not visible:
            self.error = "drift.sh failed" if not ok else "verify.sh could not see the drift"
            return
        c = self._step("drift_check", "check", "v1")
        # An interrupted dry run may have shown a diff before it stopped.
        # Without both counts we cannot say whether the plan grew.
        c["detected"] = drift_signal(clean, c)
        fixed = self._step("drift_fix", "apply", "v1", verify_after="v1")
        if not fixed.get("verify", {}).get("ok"):
            return
        edit = self._step("apply_v2", "apply", "v2", verify_after="v2")
        if edit.get("verify", {}).get("ok"):
            self._step("noop_v2", "apply", "v2")


def summarize(result):
    """Per-scenario properties. None means the pair of previews cannot be compared."""
    s = {x["name"]: x for x in result["steps"]}
    out = {}
    if "apply_v1" in s:
        out["apply_v1"] = s["apply_v1"]["ok"] and s["apply_v1"].get("verify", {}).get("ok", False)
    if "noop_v1" in s:
        out["idempotent_v1"] = s["noop_v1"]["ok"] and s["noop_v1"]["changes"] == 0
    if "check_clean" in s:
        out["clean_check_empty"] = s["check_clean"]["ok"] and s["check_clean"]["changes"] == 0
    if "drift_check" in s:
        out["drift_detected"] = s["drift_check"].get("detected")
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
