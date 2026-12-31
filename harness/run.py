"""A benchmark run on droplets: lanes of one controller and a pool of
targets, all the same size, in the same region.

  - There are as many lanes as tools, and every controller has every tool.
    In repetition r, lane i runs tool (i + r) mod n for every case: over n
    repetitions each tool runs once on each lane (a Latin square), so a slow
    droplet does not slow one tool only.
  - A controller runs one scenario at a time; the lanes run at the same time.
    While a scenario runs, the lane's other targets are rebuilt from the
    fresh image. A fresh preview and first deploy each get clean targets.
  - With --reuse <run>, only tend runs, on the lanes it would have had, and the
    other tools' scenarios come from that run, marked with its id.
  - Jobs go repetition by repetition, so a run stopped early still covers
    every case evenly. results.json is rewritten after every scenario.

Output: results/<run-id>/results.json, with each scenario's result, the
static metrics of the implementations, tool versions and the environment;
tool output per step under results/<run-id>/logs/ (not committed).
"""
import datetime
import json
import os
import queue
import subprocess
import threading
import time
import traceback

from . import do, scenario, ssh, static, targets, tools
from .paths import RESULTS, ROOT, case_meta, config, list_cases

REMOTE = "/root/bench"
LOCK = threading.Lock()
CALIBRATE = ("python3 -c \"import time,hashlib;b=b'x'*1048576;h=hashlib.sha256();t=time.time();"
             "[h.update(b) for _ in range(400)];print(round(time.time()-t,3))\"")


def log(msg):
    with LOCK:
        print(f"{datetime.datetime.now():%H:%M:%S} {msg}", flush=True)


def _git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], text=True, capture_output=True).stdout.strip()


def hosts_of(case, cfg):
    """How many targets a scenario of case takes: a fleet case with roles
    names its hosts, a fleet_of case gets fleet_hosts, any other case one."""
    meta = case_meta(case)
    if "fleet" in meta:
        return len(meta["fleet"]["v1"])
    return cfg["fleet_hosts"] if "fleet_of" in meta else 1


class Lane:
    """One controller with every tool, its target pool and its jobs."""

    def __init__(self, index, run):
        self.i = index
        self.run = run
        self.cfg = run.cfg
        self.name = f"lane{index + 1}"
        self.controller = None
        self.pool = []
        self.ready = queue.Queue()
        self.installs = {}
        self.calibration = {}
        self.ok = False

    # --- droplets ---

    def provision(self):
        try:
            name = f"tb-ctrl-{self.i + 1}"
            c = do.find(name) or do.create(name, self.cfg["controller_size"])
            for _ in range(60):
                if c and c["ip"]:
                    break
                time.sleep(5)
                c = do.find(name)
            self.controller = c
            threads = [threading.Thread(target=self._target, args=(k,)) for k in range(self.cfg["pool_size"])]
            for t in threads:
                t.start()
            self._setup_controller()
            for t in threads:
                t.join()
            need = max(hosts_of(c, self.cfg) for c in self.run.single + self.run.fleet)
            self.ok = len(self.pool) >= need
            if not self.ok:
                log(f"{self.name}: only {len(self.pool)} targets came up")
        except Exception:
            log(f"{self.name}: provisioning failed:\n{traceback.format_exc()}")

    def _target(self, k):
        name = f"tb-tgt-{self.i + 1}-{k + 1}"
        try:
            d = do.find(name)
            if d is None:
                d = targets.create(name)
            else:
                targets.reset(d)
            out = ssh.ssh(targets.dest(d["ip"]), CALIBRATE, timeout=120, check=False).stdout.strip()
            with LOCK:
                self.pool.append(d)
                self.calibration[name] = out
            self.ready.put(d)
            log(f"{self.name}: target {name} ready ({d['ip']})")
        except Exception as e:
            log(f"{self.name}: target {name} failed: {e}")

    def _ctl(self, command, timeout=3600, check=True):
        return ssh.ssh(f"root@{self.controller['ip']}", command, timeout=timeout, check=check)

    def _setup_controller(self):
        ip = self.controller["ip"]
        ssh.wait_ssh(f"root@{ip}")
        self._ctl("cloud-init status --wait >/dev/null || true; "
                  "systemctl disable --now apt-daily.timer apt-daily-upgrade.timer droplet-agent-update.timer "
                  "man-db.timer >/dev/null 2>&1; "
                  "command -v uv >/dev/null || ~/.local/bin/uv --version >/dev/null 2>&1 || "
                  "(curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null 2>&1)")
        ssh.rsync(ROOT + "/", f"root@{ip}:{REMOTE}/",
                  excludes=["/.git", "/.tools", "/results", "/web", "/.state/user-data", "__pycache__"])
        self._ctl(f"chmod 600 {REMOTE}/.state/ssh/id_ed25519 && mkdir -p {REMOTE}/.tools/tend {REMOTE}/out")
        self.calibration[self.controller["name"]] = self._ctl(CALIBRATE, check=False).stdout.strip()
        for tool in self.run.tools:
            start = time.monotonic()
            if tool == "tend":
                # A single static binary: copying it is the whole install.
                ssh.rsync(os.path.join(ROOT, ".tools", "tend") + "/", f"root@{ip}:{REMOTE}/.tools/tend/")
                mb = self._ctl(f"du -sm {REMOTE}/.tools/tend | cut -f1").stdout.strip()
                info = {"version": tools.get("tend").version(), "footprint_mb": float(mb),
                        "install_seconds": round(time.monotonic() - start, 1)}
            else:
                self._ctl(f"rm -rf {REMOTE}/.tools/{tool}-*")
                out = self._ctl(f"cd {REMOTE} && PATH=$HOME/.local/bin:$PATH ./bench tools install --tool {tool}").stdout
                info = json.loads(out.strip().splitlines()[-1].split(" ", 1)[1])
                info["install_seconds_wall"] = round(time.monotonic() - start, 1)
            self.installs[tool] = info
        log(f"{self.name}: controller ready ({ip}), calibration {self.calibration}")

    # --- jobs ---

    def jobs(self):
        n = len(self.run.rotation)
        for rep in range(1, self.run.reps + 1):
            tool = self.run.rotation[(self.i + rep - 1) % n]
            if tool not in self.run.tools:
                continue
            for c in self.run.single:
                yield tool, c, rep, 1
            for c in self.run.fleet:
                yield tool, c, rep, hosts_of(c, self.cfg)

    def _take(self, n):
        """n ready targets, or None if the pool has shrunk below n."""
        hosts = []
        while len(hosts) < n:
            if len(self.pool) < n:
                for h in hosts:
                    self.ready.put(h)
                return None
            try:
                hosts.append(self.ready.get(timeout=60))
            except queue.Empty:
                continue
        return hosts

    def _rebuild(self, d):
        for attempt in range(4):
            try:
                targets.reset(d)
                self.ready.put(d)
                return
            except Exception as e:
                log(f"{self.name}: rebuild of {d['name']} failed (attempt {attempt + 1}): {e}")
                time.sleep(30 * (attempt + 1))
        log(f"{self.name}: dropping {d['name']} from the pool")
        with LOCK:
            self.pool.remove(d)

    def _pull(self, rdir, local):
        for attempt in range(4):
            p = subprocess.run(["rsync", "-a", "-e", "ssh " + " ".join(ssh.opts()),
                                f"root@{self.controller['ip']}:{rdir}/", local + "/"], capture_output=True)
            if p.returncode == 0:
                return True
            time.sleep(10 * (attempt + 1))
        return False

    def _phase(self, tool, case, rep, hosts, phase):
        ips = ",".join(h["ip"] for h in hosts)
        rdir = f"{REMOTE}/out/{tool}/{case}/rep{rep}/{phase}"
        cmd = (f"cd {REMOTE} && rm -rf {rdir} && mkdir -p {rdir} && ./bench scenario {tool} {case} {ips} "
               f"--phase {phase} --json {rdir}/result.json --logdir {rdir}/logs")
        p = self._ctl(cmd, timeout=self.cfg["step_timeout"] * 12, check=False)
        local = os.path.join(self.run.outdir, "logs", tool, case, f"rep{rep}", phase)
        os.makedirs(local, exist_ok=True)
        with open(os.path.join(local, "console.log"), "w") as f:
            f.write(p.stdout)
        pulled = self._pull(rdir, local)
        try:
            with open(os.path.join(local, "result.json")) as f:
                result = json.load(f)
        except (FileNotFoundError, json.JSONDecodeError):
            result = {"case": case, "tool": tool, "steps": [],
                      "error": ("" if pulled else "could not copy the result from the controller\n") + p.stdout[-3000:]}
        result["targets"] = [h["name"] for h in hosts]
        return result

    def _scenario(self, tool, case, rep, n, last):
        tag = f"{tool}/{case}/rep{rep}"
        # Never deploy to a host warmed by a dry run. Return its slot to the
        # queue only after a rebuild, even with a one-host pool or a fleet.
        phases = ["deploy"] if "fleet_of" in case_meta(case) else ["preview", "deploy"]
        preview = None
        for phase in phases:
            hosts = self._take(n)
            if hosts is None:
                self.run.missing(tool, case, rep, "target pool too small")
                return
            try:
                result = self._phase(tool, case, rep, hosts, phase)
            finally:
                if not last or phase == "preview":
                    for h in hosts:
                        threading.Thread(target=self._rebuild, args=(h,), daemon=True).start()
            if "error" in result:
                break
            if phase == "preview":
                preview = result
        if preview:
            result["steps"] = preview["steps"] + result["steps"]
            result["preview"] = {k: preview[k] for k in ("started", "hosts", "targets", "steal_pct")}
        result.update(rep=rep, lane=self.name, controller=self.controller["name"],
                      summary=scenario.summarize(result))
        self.run.save(result)
        bad = [k for k, v in (result.get("summary") or {}).items() if v is False]
        log(f"{self.name}: {tag} done" + (f", false: {', '.join(bad)}" if bad else "")
            + (", drift preview unassessed" if result["summary"].get("drift_detected", True) is None else "")
            + (f" ERROR: {result['error'][:200]}" if "error" in result else ""))

    def work(self):
        if not self.ok:
            return
        try:
            todo = list(self.jobs())
            for k, (tool, case, rep, n) in enumerate(todo):
                try:
                    self._scenario(tool, case, rep, n, last=k + 1 == len(todo))
                except Exception:
                    log(f"{self.name}: {tool}/{case}/rep{rep} crashed:\n{traceback.format_exc()}")
                    self.run.missing(tool, case, rep, "harness crash")
        except Exception:
            log(f"{self.name}: crashed:\n{traceback.format_exc()}")


def reusable(run_id, cases, reps, cfg, image):
    """An earlier run's Ansible and pyinfra scenarios, or an error if anything
    that goes into their numbers is different now."""
    with open(os.path.join(RESULTS, os.path.basename(run_id.rstrip("/")), "results.json")) as f:
        old = json.load(f)
    names = [t for t in tools.TOOL_NAMES if t != "tend"]
    why = []
    paths = ["harness/scenario.py", "harness/tools.py", "tools"]
    for c in cases:
        impl = case_meta(c).get("fleet_of", c)
        paths += [f"cases/{c}/case.json"] + [f"cases/{impl}/{p}" for p in ("spec.md", "verify.sh", "drift.sh", *names)]
    # against the working tree, so uncommitted changes count too
    p = subprocess.run(["git", "-C", ROOT, "diff", "--name-only", old["bench_commit"], "--", *sorted(set(paths))],
                       text=True, capture_output=True)
    changed = p.stdout.split() if p.returncode == 0 else [f"(git: {p.stderr.strip()})"]
    changed += _git("ls-files", "--others", "--exclude-standard", "--", *sorted(set(paths))).split()
    if changed:
        why.append("changed since: " + ", ".join(changed))
    if targets.PREP not in _git("show", f"{old['bench_commit']}:harness/targets.py"):
        why.append("the targets are prepared differently")
    if not old.get("separate_preview"):
        why.append("first deploy followed a preview on the same target")
    if old.get("bench_dirty"):
        why.append("it ran from uncommitted changes")
    for t in names:
        if (old["tools"].get(t) or {}).get("version") != cfg["tools"][t]["version"]:
            why.append(f"it has another version of {t}")
    env = old["environment"]
    for k in ("region", "image", "target_size", "controller_size", "fleet_hosts"):
        if env[k] != cfg[k]:
            why.append(f"another {k}")
    if (env.get("image_info") or {}).get("id") != image.get("id"):
        why.append("DigitalOcean has a newer build of the image")
    found = {(s["tool"], s["case"], s["rep"]): s for s in old["scenarios"] if "error" not in s}
    want = [(t, c, r) for r in range(1, reps + 1) for t in names for c in cases]
    if any(k not in found for k in want):
        why.append("it lacks some of the scenarios")
    if why:
        raise SystemExit(f"cannot reuse {old['id']}: {'; '.join(why)}. Do a full run instead.")
    # a run that itself reused scenarios names where they were measured
    return old, [{**found[k], "reused_from": found[k].get("reused_from", old["id"])} for k in want]


class Run:
    def __init__(self, a):
        self.cfg = config()
        if a.reps:
            self.cfg["reps"] = a.reps
        if a.pool_size:
            self.cfg["pool_size"] = a.pool_size
        self.reps = self.cfg["reps"]
        if a.reuse and a.tools:
            raise SystemExit("--reuse runs tend alone: leave --tools out")
        self.tools = ["tend"] if a.reuse else a.tools.split(",") if a.tools else list(tools.TOOL_NAMES)
        # the tools the lanes rotate through; a lane skips one that is not run
        self.rotation = list(tools.TOOL_NAMES) if a.reuse else self.tools
        cases = a.cases.split(",") if a.cases else list_cases()
        # the cases on one host first, then those that take several
        self.single = [c for c in cases if hosts_of(c, self.cfg) == 1]
        self.fleet = [c for c in cases if hosts_of(c, self.cfg) > 1]
        now = datetime.datetime.now(datetime.timezone.utc)
        self.id = now.strftime("%Y%m%d-%H%M") + (f"-{a.label}" if a.label else "")
        self.outdir = os.path.join(RESULTS, self.id)
        self.meta = {
            "id": self.id,
            "label": a.label,
            "started": now.isoformat(timespec="seconds"),
            "bench_commit": _git("rev-parse", "--short=12", "HEAD"),
            "bench_dirty": bool(_git("status", "--porcelain", "--", "cases", "harness", "tools", "bench.json")),
            "environment": {k: self.cfg[k] for k in ("region", "image", "target_size", "controller_size",
                                                      "pool_size", "fleet_hosts")},
            "separate_preview": True,
            "design": "latin-square: lane i runs tool (i + rep - 1) mod n",
            "reps": self.reps,
            "cases": self.single + self.fleet,
            "tools": {},
            "lanes": {},
            "missing": [],
            "case_meta": {c: case_meta(c) for c in self.single + self.fleet},
        }
        self.scenarios = []

    def save(self, result):
        with LOCK:
            dst = os.path.join(self.outdir, "scenarios", result["tool"], result["case"])
            os.makedirs(dst, exist_ok=True)
            with open(os.path.join(dst, f"rep{result['rep']}.json"), "w") as f:
                json.dump(result, f, indent=2)
            self.scenarios.append(result)
            self.write()

    def missing(self, tool, case, rep, why):
        with LOCK:
            self.meta["missing"].append({"tool": tool, "case": case, "rep": rep, "why": why})
            self.write()

    def write(self):
        """run.json and results.json, as they stand. Called with LOCK held."""
        with open(os.path.join(self.outdir, "run.json"), "w") as f:
            json.dump(self.meta, f, indent=1)
        with open(os.path.join(self.outdir, "results.json"), "w") as f:
            json.dump({**self.meta, "scenarios": self.scenarios}, f, indent=1)


def collect(outdir):
    """Rebuild results.json from run.json and the scenario files."""
    with open(os.path.join(outdir, "run.json")) as f:
        run = json.load(f)
    scenarios = []
    for dirpath, _, files in os.walk(os.path.join(outdir, "scenarios")):
        for fn in sorted(files):
            if fn.endswith(".json"):
                with open(os.path.join(dirpath, fn)) as f:
                    scenarios.append(json.load(f))
    run["scenarios"] = scenarios
    with open(os.path.join(outdir, "results.json"), "w") as f:
        json.dump(run, f, indent=1)
    return run


def main(a):
    r = Run(a)
    image = do.image_info()
    old = None
    if a.reuse:
        old, r.scenarios = reusable(a.reuse, r.single + r.fleet, r.reps, r.cfg, image)
        source = sorted({s["reused_from"] for s in r.scenarios})
        r.meta["reused"] = {"runs": source, "tools": [t for t in r.rotation if t not in r.tools]}
        log(f"reusing {len(r.scenarios)} scenarios measured in {', '.join(source)}")
    os.makedirs(r.outdir, exist_ok=True)
    ssh.write_ssh_config()
    do.ensure_key()
    if "tend" in r.tools:
        log("building tend")
        log(f"tend {tools.get('tend').install(ref=a.tend_ref, repo=a.tend_repo)}")
    r.meta["static"] = static.collect()
    r.meta["environment"]["image_info"] = image
    with LOCK:
        r.write()

    lanes = [l for l in (Lane(i, r) for i in range(len(r.rotation))) if any(l.jobs())]
    threads = [threading.Thread(target=l.provision) for l in lanes]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    if not all(l.ok for l in lanes):
        log("a lane failed to come up: stopping, since the rotation needs every lane")
    else:
        for l in lanes:
            r.meta["lanes"][l.name] = {"controller": l.controller["name"], "installs": l.installs,
                                       "calibration_sha256_400mb_s": l.calibration}
        for tool in r.rotation:
            r.meta["tools"][tool] = lanes[0].installs.get(tool, {}) if tool in r.tools else old["tools"][tool]
        threads = [threading.Thread(target=l.work) for l in lanes]
        for t in threads:
            t.start()
        for t in threads:
            t.join()

    expected = sum(1 for l in lanes for _ in l.jobs()) + sum(1 for s in r.scenarios if "reused_from" in s)
    done = sum(1 for s in r.scenarios if "error" not in s)
    with LOCK:
        r.meta["finished"] = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
        r.meta["completed"] = done
        r.meta["expected"] = expected
        r.write()
    log(f"{done}/{expected} scenarios completed; results in {os.path.relpath(r.outdir, ROOT)}/results.json")

    if not a.keep:
        for d in do.list_droplets(do.TAG):
            do.delete(d["id"])
        log("benchmark droplets deleted")
